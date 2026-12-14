//! Deterministic term analysis for BM25. Asian scripts get overlapping
//! character pairs, so a Korean word can still match before a particle.
//! This is a lexical index. Semantic signals require provider vectors.
use std::collections::HashMap;
use unicode_normalization::UnicodeNormalization;

/// Change this together with MemoryCatalog.lexicalVersion whenever
/// document analysis changes. It lives in the CRC-protected text arena.
pub(crate) const TAG: &[u8; 8] = b"\0DMterm2";

const MAX_WORD: usize = 320;
pub(crate) const QUERY_TERMS: usize = 128;

fn bigrams(c: char) -> bool {
    matches!(c as u32,
        0xac00..=0xd7a3 | 0x1100..=0x11ff | 0x3130..=0x318f |
        0x3040..=0x30ff | 0x3400..=0x9fff | 0x20000..=0x2fa1f)
}

// Ordinary postings contain only letters and digits. A term with an
// internal ASCII hyphen or underscore occupies a separate key. Keep its
// components as well so prose and prefix searches still have the same
// vocabulary. Width folding happens before this test.
fn is_label(text: &str) -> bool {
    text.len() <= MAX_WORD
        && text.contains(['-', '_'])
        && text.bytes().any(|c| c.is_ascii_alphabetic())
        && text.bytes().any(|c| c.is_ascii_digit())
        && text
            .split(['-', '_'])
            .all(|part| !part.is_empty() && part.bytes().all(|c| c.is_ascii_alphanumeric()))
}

fn emit_label(label: &mut String, term: &mut impl FnMut(&str)) {
    if is_label(label) {
        term(label);
    }
    label.clear();
}

pub(crate) fn analyze(text: &str, mut term: impl FnMut(&str)) {
    let mut word = String::new();
    let mut asian = false;
    let mut label = String::new();
    fn emit(word: &mut String, asian: bool, term: &mut impl FnMut(&str)) {
        if word.is_empty() {
            return;
        }
        if asian {
            let mut chars = word.char_indices().map(|(i, _)| i);
            if let (Some(mut a), Some(mut b), Some(c)) = (chars.next(), chars.next(), chars.next())
            {
                for end in std::iter::once(c)
                    .chain(chars)
                    .chain(std::iter::once(word.len()))
                {
                    term(&word[a..end]);
                    a = b;
                    b = end;
                }
            }
        }
        if word.len() <= MAX_WORD {
            term(word);
        }
        word.clear();
    }
    for c in text.nfkc().flat_map(char::to_lowercase) {
        if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
            // Retain one byte over the cap so an overlong label never
            // turns into an apparent full match on its prefix.
            if label.len() <= MAX_WORD {
                label.push(c);
            }
        } else {
            emit_label(&mut label, &mut term);
        }
        let inside = c.is_alphanumeric();
        let east = bigrams(c);
        if !inside || east != asian {
            emit(&mut word, asian, &mut term);
        }
        if inside {
            word.push(c);
        }
        asian = east;
    }
    emit(&mut word, asian, &mut term);
    emit_label(&mut label, &mut term);
}

pub(crate) fn frequencies<'a>(
    texts: impl IntoIterator<Item = &'a str>,
) -> (HashMap<String, u32>, u32) {
    let mut result: HashMap<String, u32> = HashMap::new();
    let mut length = 0;
    for text in texts {
        analyze(text, |key| {
            if let Some(count) = result.get_mut(key) {
                *count += 1;
            } else {
                result.insert(key.to_owned(), 1);
            }
            length += 1;
        });
    }
    (result, length)
}

pub(crate) fn query_terms(text: &str) -> Vec<String> {
    // A standalone identifier is a literal request. Resolving its own
    // posting first prevents short siblings from filling the BM25 pool.
    if text.contains(['-', '_', '－', '＿']) {
        let folded: String = text.trim().nfkc().flat_map(char::to_lowercase).collect();
        if is_label(&folded) {
            return vec![folded];
        }
    }
    let mut words = Vec::new();
    analyze(text, |v| {
        if words.len() < QUERY_TERMS && !words.iter().any(|w: &String| w == v) {
            words.push(v.to_owned());
        }
    });
    // For natural questions a candidate matching just "the" should
    // not outrank one supported by a real vector. Leave very short
    // identifiers and all-function-word titles searchable.
    if words.len() >= 3 && words.iter().any(|word| !function_word(word)) {
        words.retain(|word| !function_word(word));
    }
    words
}

fn function_word(word: &str) -> bool {
    matches!(
        word,
        "a" | "an"
            | "the"
            | "and"
            | "or"
            | "of"
            | "from"
            | "at"
            | "on"
            | "for"
            | "as"
            | "by"
            | "to"
            | "into"
            | "in"
            | "with"
            | "after"
            | "before"
            | "through"
            | "while"
            | "during"
            | "about"
            | "it"
            | "its"
            | "this"
            | "that"
            | "these"
            | "those"
            | "i"
            | "me"
            | "my"
            | "you"
            | "your"
            | "our"
            | "we"
            | "us"
            | "they"
            | "them"
            | "their"
            | "what"
            | "why"
            | "when"
            | "which"
            | "who"
            | "where"
            | "how"
            | "can"
            | "could"
            | "would"
            | "should"
            | "must"
            | "does"
            | "do"
            | "did"
            | "done"
            | "was"
            | "were"
            | "is"
            | "am"
            | "are"
            | "be"
            | "has"
            | "have"
            | "had"
            | "will"
    )
}

#[derive(Clone, Copy)]
pub(crate) struct Weight {
    boosted: f64,
    slope: f64,
}

impl Weight {
    pub fn new(documents: u64, tokens: u64, df: usize) -> Self {
        let average = tokens as f64 / documents.max(1) as f64;
        let idf = ((documents as f64 + 1.) / (df as f64 + 0.5)).ln();
        Self {
            boosted: idf * 2.2,
            slope: 0.9 / average.max(1e-12),
        }
    }

    /// k1 = 1.2, b = 0.75. Each term occurs once per posting list.
    #[inline]
    pub fn score(self, count: u32, length: u32) -> f64 {
        let f = f64::from(count);
        self.boosted * f / (f + 0.3 + self.slope * f64::from(length))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn korean_and_width_forms_produce_exact_terms() {
        assert_eq!(query_terms("회의"), ["회의"]);
        assert_eq!(
            query_terms("회의에서"),
            ["회의", "의에", "에서", "회의에서"]
        );
        assert_eq!(query_terms("ＴＹＰＥ설계 검토"), ["type", "설계", "검토"]);
        assert_eq!(query_terms("일정"), ["일정"]);
        assert_eq!(frequencies(["회의 회의"]).0["회의"], 2);
    }
    #[test]
    fn term_weights_use_frequency_length_and_rarity() {
        let rare = Weight::new(100, 2000, 1);
        assert!(rare.score(1, 12) > Weight::new(100, 2000, 8).score(1, 12));
        assert!(rare.score(2, 12) > rare.score(1, 12));
        assert!(rare.score(1, 12) > rare.score(1, 24));
        assert!((rare.score(1, 20) - (101f64 / 1.5).ln()).abs() < 1e-10);
    }

    #[test]
    fn question_words_do_not_drown_out_the_topic() {
        assert_eq!(
            query_terms("Where did we archive the diagram?"),
            ["archive", "diagram"]
        );
        assert_eq!(query_terms("The Who"), ["the", "who"]);
        assert_eq!(query_terms("as it is"), ["as", "it", "is"]);
    }

    #[test]
    fn labels_keep_components_but_distinguish_separators_and_suffixes() {
        let (index, _) = frequencies(["태그 ＣＲ－５１은 CR_51 and cr-51-006.", "a-2-b"]);
        for key in ["cr-51", "cr_51", "cr-51-006", "a-2-b"] {
            assert_eq!(index[key], 1);
        }
        assert_eq!(index["cr"], 3);
        assert_eq!(index["51"], 3);
        assert_eq!(query_terms("  ＣＲ－５１ "), ["cr-51"]);
        assert_eq!(query_terms("cr_51"), ["cr_51"]);
        assert!(query_terms("Find CR-51").contains(&"cr-51".to_string()));
        assert_eq!(query_terms("2026-12-15"), ["2026", "12", "15"]);
        assert_eq!(query_terms("uses_storage"), ["uses", "storage"]);
        let large = "r".repeat(MAX_WORD - 2) + "-11";
        let (invalid, _) = frequencies([large.as_str(), "a--2 b-3_ -c-4 c__4"]);
        assert!(!invalid.contains_key(&large[..MAX_WORD]));
        assert!(!invalid.keys().any(|key| key.contains(['-', '_'])));
    }
}
