//! Guard against importing a number from an explicitly different kind
//! of quantity, or a subject from a different definite noun phrase.
use super::{EvidenceCheck, Words, stop, values};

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
    if different && !matches {
        result.issues.push("unit")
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
