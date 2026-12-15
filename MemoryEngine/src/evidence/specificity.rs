//! Guard against importing a number from an explicitly different kind
//! of quantity, or a subject from a different definite noun phrase.
use super::{EvidenceCheck, Words, korean, negative, stop, values};

fn descriptors(text: &Words) -> impl Iterator<Item = (&str, &str)> {
    text.words.windows(3).filter_map(|w| {
        let (d, a, b) = (w[0].as_str(), w[1].as_str(), w[2].as_str());
        let specific = !matches!(
            a,
            "new"
                | "old"
                | "next"
                | "last"
                | "current"
                | "same"
                | "other"
                | "original"
                | "previous"
                | "latest"
                | "first"
                | "final"
                | "main"
                | "scheduled"
                | "earlier"
                | "newest"
                | "remaining"
                | "entire"
                | "only"
        );
        (matches!(d, "the" | "our" | "this")
            && specific
            && !stop(a)
            && !stop(b)
            && a.len() >= 3
            && b.len() >= 3
            && a.bytes().chain(b.bytes()).all(|c| c.is_ascii_alphabetic()))
        .then_some((a, b))
    })
}

fn physical(unit: &str) -> bool {
    matches!(
        unit,
        "weight" | "length" | "volume" | "time" | "krw" | "usd"
    )
}

fn plural(w: &str) -> bool {
    w.len() > 2
        && w.ends_with('s')
        && !w.ends_with("ss")
        && w.bytes().all(|b| b.is_ascii_alphabetic())
}

// Korean counters are often written with a particle attached ("12줄을").
// They establish a count, not a physical measure. A second quantity in
// the passage could be the requested measurement, so defer mixed cases.
fn counted_items(s: &Words) -> bool {
    let mut counts = 0;
    for (i, word) in s.words.iter().enumerate() {
        if !word.bytes().any(|c| c.is_ascii_digit()) {
            continue;
        }
        let Some(counter) = s.words.get(i + 1) else {
            return false;
        };
        let bare = counter
            .strip_suffix(['은', '는', '이', '가', '을', '를'])
            .unwrap_or(counter);
        if word.parse::<u64>().is_err()
            || !matches!(
                bare,
                "줄" | "행"
                    | "권"
                    | "병"
                    | "벌"
                    | "대"
                    | "묶음"
                    | "상자"
                    | "자루"
                    | "rows"
                    | "crates"
                    | "boxes"
                    | "bottles"
                    | "bundles"
                    | "packets"
            )
        {
            return false;
        }
        counts += 1;
    }
    counts > 0 && !s.any(|w| values::unit(w).is_some_and(|(kind, _)| physical(kind)))
}

// A measurement may have been taken for a differently qualified item.
// Look for a repeated Korean modifier + noun pair in both question and
// claim, with only a different compound ending in that noun in the source.
// Keep spacing variants and clipped answers for review.
fn other_compound(q: &Words, c: &Words, s: &Words) -> bool {
    let noun = |w: &str| (2..=6).contains(&w.chars().count()) && w.chars().all(korean) && !stop(w);
    q.words.windows(2).take(32).any(|pair| {
        let (label, head) = (pair[0].as_str(), pair[1].as_str());
        noun(label)
            && noun(head)
            && !matches!(
                label,
                "어느" | "무슨" | "어떤" | "이번" | "다른" | "마지막" | "지금" | "현재"
            )
            && c.words.windows(2).any(|a| a == pair)
            && !s.any(|w| w == head || w.contains(label))
            && s.any(|w| w.ends_with(head) && w.chars().all(korean))
    })
}

fn alphabetical(w: &str) -> bool {
    matches!(w, "alphabetical" | "alphabetically") || w.starts_with("가나다순")
}

fn ordinal(w: &str) -> bool {
    matches!(
        w,
        "first" | "last" | "earliest" | "latest" | "처음" | "마지막" | "최초" | "첫"
    )
}

fn dates_missing(s: &Words) -> bool {
    s.words.iter().enumerate().any(|(i, w)| {
        matches!(
            w.as_str(),
            "dates" | "date" | "time" | "날짜" | "일자" | "시각"
        ) && s.words[i.saturating_sub(1)..(i + 4).min(s.words.len())]
            .iter()
            .any(|w| negative(w))
    })
}

pub(super) fn inspect(q: &Words, c: &Words, s: &Words, result: &mut EvidenceCheck) {
    // The claim repeats the question's descriptor, but the matching
    // noun in its citation is qualified differently. E.g. the amber
    // route and the purple route. Avoid unqualified or clipped answers.
    let terms = s.terms();
    for (label, noun) in descriptors(q).take(24) {
        if !terms.contains(label)
            && c.words.windows(2).any(|w| w[0] == label && w[1] == noun)
            && descriptors(s).any(|(other, head)| noun == head && label != other)
        {
            result.issues.push("subject");
            break;
        }
    }
    if q.any(|w| matches!(w, "and" | "or" | "그리고" | "또는")) {
        return;
    }
    // An alphabetized index with the dates explicitly missing does not
    // establish the sequence of events. A question about the index itself
    // or an explicit order in the source is still answerable.
    if q.any(ordinal)
        && !q.any(alphabetical)
        && !q.any(|w| matches!(w, "list" | "index" | "order" | "목록" | "색인" | "순서"))
        && s.any(alphabetical)
        && !s.any(ordinal)
        && dates_missing(s)
        && !c.any(negative)
    {
        result.issues.push("detail")
    }
    let wanted = values::requested_unit(&q.words);
    let count = wanted.is_none() && q.words.windows(2).any(|w| w[0] == "many" && plural(&w[1]));
    if !count && !wanted.is_some_and(physical) {
        return;
    }
    let mut matches = false;
    let mut different = false;
    for w in c.words.windows(2) {
        if w[0].parse::<u64>().is_err() {
            continue;
        }
        let unit = values::unit(&w[1]).map(|(unit, _)| unit);
        if count {
            matches |= unit.is_none() && plural(&w[1]);
            different |= unit.is_some_and(physical);
        } else {
            matches |= unit == wanted;
            different |= unit.is_none() && plural(&w[1]);
        }
    }
    if different && !matches || matches && wanted.is_some_and(physical) && counted_items(s) {
        result.issues.push("unit")
    }
    if matches
        && matches!(wanted, Some("length" | "volume" | "weight"))
        && !s.words.iter().any(String::is_empty)
        && other_compound(q, c, s)
    {
        result.issues.push("subject")
    }
}

#[test]
fn adjacent_qualifiers_and_quantity_types() {
    use super::check;
    for (question, answer, passage, blocked) in [
        (
            "Is the purple route closed?",
            "The purple route is closed.",
            "The amber route is closed.",
            true,
        ),
        (
            "Is the new route closed?",
            "The new route is closed.",
            "The amber route is closed.",
            false,
        ),
        (
            "How many boxes did we ship?",
            "82 kg",
            "We shipped 82 kg.",
            true,
        ),
        (
            "좌석 길이는 몇 cm인가요?",
            "We have 16 chairs.",
            "We have 16 chairs.",
            true,
        ),
        (
            "How many hours did we drive?",
            "3 hours",
            "We drove for 3 hours.",
            false,
        ),
        (
            "How many postcards did we sell?",
            "9 postcards",
            "We sold 9 postcards.",
            false,
        ),
    ] {
        let result = check(question, answer, &[passage.into()], &[]).unwrap();
        assert_eq!(!result.issues.is_empty(), blocked, "{question} {result:?}");
    }
}
