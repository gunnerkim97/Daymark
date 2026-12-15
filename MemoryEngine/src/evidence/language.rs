//! Lexical normalization for evidence only. Keep these rules separate
//! from the persistent retrieval index and its versioned tokenizer.
use super::values;
use std::collections::BTreeSet;
use unicode_normalization::UnicodeNormalization;

pub(super) fn korean(c: char) -> bool {
    matches!(c, '가'..='힣')
}

// Keep the stem of names and nouns with a case marker. Never trim generic
// final syllables from a two-syllable word (민주, 회의, 용인, …).
fn bare(word: &str) -> &str {
    if !word.starts_with(korean) {
        return word;
    }
    for ending in [
        "이었습니다",
        "였습니다",
        "이었어요",
        "이었어",
        "인가요",
        "입니까",
        "입니다",
        "이네요",
        "이에요",
        "예요",
        "이었다",
        "였다",
        "이다",
        "으로는",
        "에서는",
        "에게는",
        "에서",
        "에게",
        "으로",
        "부터",
        "까지",
        "에는",
        "은",
        "는",
        "이",
        "가",
        "을",
        "를",
        "의",
        "에",
        "와",
        "과",
        "로",
    ] {
        if let Some(base) = word.strip_suffix(ending)
            && (base.chars().count() >= 2
                || matches!(
                    base,
                    "년" | "월"
                        | "일"
                        | "시"
                        | "분"
                        | "초"
                        | "명"
                        | "석"
                        | "장"
                        | "원"
                        | "개"
                        | "부"
                        | "주"
                        | "만"
                        | "천"
                        | "억"
                ))
        {
            return base;
        }
    }
    word
}

#[derive(Default)]
pub(super) struct Words {
    pub(super) words: Vec<String>,
    pub(super) names: BTreeSet<String>,
    pub(super) ko: bool,
    en: bool,
}

impl Words {
    fn push(&mut self, s: &str) {
        if s.is_empty() {
            return;
        }
        // Separate 20kg / 3pm, but keep identifiers such as P-22B intact.
        if let Some(i) = s.find(|c: char| c.is_ascii_alphabetic()) {
            let (n, suffix) = s.split_at(i);
            if !n.is_empty()
                && n.bytes().all(|c| c.is_ascii_digit() || b".,:".contains(&c))
                && values::unit_suffix(&suffix.to_lowercase())
            {
                self.push(n);
                self.push(suffix);
                return;
            }
        }
        let word = bare(s).to_lowercase();
        if word.starts_with(korean) {
            let after_number = self
                .words
                .last()
                .is_some_and(|w| w.ends_with(|c: char| c.is_ascii_digit()));
            if let Some((n, suffix)) = values::joined_unit(&word, after_number) {
                self.words.extend([n.to_owned(), suffix.to_owned()]);
                return;
            }
        }
        let word = word.strip_suffix("'s").map(str::to_owned).unwrap_or(word);
        self.ko |= word.starts_with(korean) && word.chars().count() > 1;
        self.en |= word.len() > 1 && word.bytes().all(|c| c.is_ascii_alphabetic());
        if s.chars().next().is_some_and(|c| c.is_ascii_uppercase())
            && s.bytes().all(|c| c.is_ascii_alphabetic())
            && !stop(&word)
        {
            self.names.insert(word.clone());
        }
        self.words.push(word);
    }

    pub(super) fn parse(text: &str) -> Self {
        let mut out = Self::default();
        let mut word = String::new();
        let mut chars = text.nfkc().peekable();
        let mut prev = ' ';
        while let Some(c) = chars.next() {
            let next = chars.peek().copied().unwrap_or(' ');
            if c == '.' && matches!(prev, 'a' | 'A' | 'p' | 'P') && matches!(next, 'm' | 'M') {
                continue;
            }
            let inside = match c {
                '‑' | '‐' | '-' | '_' => {
                    prev.is_ascii_alphanumeric() && next.is_ascii_alphanumeric()
                }
                '.' | ',' | ':' | '/' => prev.is_ascii_digit() && next.is_ascii_digit(),
                '\'' | '’' => prev.is_ascii_alphabetic() && next.is_ascii_alphabetic(),
                _ => c.is_alphanumeric(),
            };
            if !inside || korean(c) != korean(prev) {
                out.push(&word);
                word.clear();
            }
            if inside || (matches!(c, '-' | '−') && next.is_ascii_digit()) {
                word.push(match c {
                    '−' | '‑' | '‐' => '-',
                    '’' => '\'',
                    _ => c,
                });
            } else if matches!(c, '₩' | '$' | '%') {
                out.push(&c.to_string())
            }
            prev = c;
        }
        out.push(&word);
        out
    }

    pub(super) fn excerpts<'a>(parts: impl Iterator<Item = &'a str>) -> Self {
        let mut out = Self::default();
        for part in parts {
            let text = Self::parse(part);
            // A numeral at the end of one citation must not consume a unit
            // or month at the beginning of a different citation.
            if !out.words.is_empty() {
                out.words.push(String::new())
            }
            out.words.extend(text.words);
            out.names.extend(text.names);
            out.ko |= text.ko;
            out.en |= text.en;
        }
        out
    }

    pub(super) fn terms(&self) -> BTreeSet<&str> {
        self.words
            .iter()
            .map(|w| term(w))
            .filter(|w| !w.is_empty() && !stop(w))
            .collect()
    }

    pub(super) fn different_language(&self, other: &Self) -> bool {
        (self.ko && !other.ko && other.en) || (other.ko && !self.ko && self.en)
    }

    pub(super) fn any(&self, f: impl Fn(&str) -> bool) -> bool {
        self.words.iter().any(|s| f(s))
    }
}

pub(super) fn stop(s: &str) -> bool {
    matches!(
        s,
        "a" | "an"
            | "the"
            | "of"
            | "on"
            | "at"
            | "to"
            | "for"
            | "in"
            | "from"
            | "by"
            | "and"
            | "are"
            | "is"
            | "it"
            | "its"
            | "was"
            | "were"
            | "i"
            | "my"
            | "me"
            | "our"
            | "we"
            | "you"
            | "your"
            | "did"
            | "does"
            | "do"
            | "what"
            | "when"
            | "where"
            | "how"
            | "who"
            | "which"
            | "that"
            | "this"
            | "please"
            | "tell"
            | "there"
            | "has"
            | "have"
            | "will"
            | "be"
            | "been"
            | "can"
            | "would"
            | "could"
            | "should"
            | "name"
            | "은"
            | "는"
            | "과"
            | "와"
            | "이"
            | "가"
            | "을"
            | "를"
            | "의"
            | "에서"
            | "에"
            | "으로"
            | "로"
            | "그"
            | "내"
            | "우리"
            | "뭐야"
            | "무엇"
            | "누가"
            | "누구"
            | "언제"
            | "알려"
            | "알려줘"
            | "입니다"
            | "이다"
            | "이름"
    )
}

pub(super) fn role(s: &str) -> Option<&'static str> {
    Some(match s {
        "host" | "hosts" | "hosted" | "hosting" | "hostess" | "presenter" | "moderator"
        | "emcee" | "mc" | "호스트" | "사회자" | "진행자" | "진행" => "host",
        "organizer" | "organised" | "organized" | "organizes" | "organiser" | "주최자" | "주최" => {
            "organizer"
        }
        "owner" | "owns" | "assignee" | "assigned" | "responsible" | "담당자" | "담당"
        | "책임자" | "소유자" => "owner",
        "author" | "wrote" | "written" | "writer" | "저자" | "작가" | "작성자" => "author",
        "producer" | "produced" | "제작자" | "제작" => "producer",
        "speaker" | "발표자" | "연사" => "speaker",
        _ if s.starts_with("진행하")
            || s.starts_with("진행한")
            || s.starts_with("진행합")
            || s.starts_with("진행했") =>
        {
            "host"
        }
        _ if s.starts_with("담당하")
            || s.starts_with("담당한")
            || s.starts_with("담당합")
            || s.starts_with("맡았") =>
        {
            "owner"
        }
        _ => return None,
    })
}

pub(super) fn term(word: &str) -> &str {
    if let Some(r) = role(word) {
        return r;
    }
    match word {
        "requires" | "required" | "requiring" | "needs" | "needed" | "need" => "require",
        "approves" | "approved" | "approval" => "approve",
        "confirmed" | "confirms" => "confirm",
        "starts" | "started" | "begins" | "begin" => "start",
        "returns" | "returned" => "return",
        "방송" | "프로그램" | "show" | "programme" | "program" => "show",
        "podcast" | "팟캐스트" => "podcast",
        "team" | "팀" => "team",
        "project" | "프로젝트" => "project",
        _ if word.starts_with(korean) => {
            for suffix in [
                "합니다",
                "합니까",
                "하지",
                "해야",
                "해야만",
                "하여",
                "하나요",
                "하다",
                "한가요",
                "했나요",
                "했습니다",
                "했다",
                "한다",
                "하였음",
            ] {
                if let Some(stem) = word.strip_suffix(suffix).filter(|w| w.chars().count() >= 2) {
                    return stem;
                }
            }
            word
        }
        _ => word.strip_suffix("'s").unwrap_or(word),
    }
}

pub(super) fn negative(s: &str) -> bool {
    matches!(
        s,
        "no" | "never"
            | "not"
            | "without"
            | "neither"
            | "cannot"
            | "unapproved"
            | "unconfirmed"
            | "unnecessary"
            | "forbidden"
            | "prohibited"
            | "banned"
            | "disallowed"
            | "denied"
            | "rejected"
            | "안"
            | "못"
            | "금지"
            | "불필요"
            | "미승인"
            | "미확정"
            | "불가"
    ) || s.ends_with("n't")
        || [
            "않",
            "없",
            "아니",
            "아닙",
            "아님",
            "못했",
            "못하",
            "불필요",
            "불가능",
            "금지",
        ]
        .iter()
        .any(|v| s.starts_with(v))
        || s.contains("지않")
        || s.contains("필요없")
}

pub(super) fn tentative(s: &str) -> bool {
    matches!(
        s,
        "possibly"
            | "maybe"
            | "tentative"
            | "perhaps"
            | "might"
            | "probably"
            | "pending"
            | "proposed"
            | "unconfirmed"
            | "draft"
            | "미정"
            | "보류"
            | "미확정"
            | "추정"
            | "검토"
            | "가안"
            | "예상"
            | "잠정"
    ) || s.starts_with("검토중")
        || s.starts_with("확정되지")
}
