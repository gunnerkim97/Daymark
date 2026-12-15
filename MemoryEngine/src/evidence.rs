//! Stateless checks for answers to memory questions. Exact anchors can
//! disprove a claim. Matching words cannot establish entailment, so leave
//! paraphrases, uncertain readings and source conflicts for the verifier.
mod attribution;
mod language;
mod outcomes;
mod relations;
mod specificity;
#[cfg(test)]
mod tests;
mod values;

use super::{Error, Result};
use language::{Words, korean, negative, role, stop, tentative, term};
use serde::Serialize;
use std::collections::BTreeMap;
use values::Values;

#[derive(Debug, Serialize, Default)]
pub struct EvidenceCheck {
    pub issues: Vec<&'static str>,
    pub cautions: Vec<&'static str>,
    pub is_direct: bool,
}

fn asks_person(q: &Words) -> bool {
    q.any(|w| {
        matches!(w, "who" | "whose" | "누가" | "누구" | "이름")
            || w.starts_with("누구")
            || w.starts_with("누군")
    }) || (q.any(|w| w == "name") && q.any(|w| role(w).is_some()))
}

// “When?” permits a weekday. “At what time?” asks for more. Preserve a
// partial answer to a compound question, and leave flexible timing such
// as “after lunch” for review.
fn asks_clock_only(q: &Words) -> bool {
    let time_of_day = q.words.windows(3).any(|w| w == ["time", "of", "day"]);
    if asks_person(q)
        || (!time_of_day && q.any(|w| w == "day"))
        || q.any(|w| {
            matches!(
                w,
                "where"
                    | "why"
                    | "date"
                    | "weekday"
                    | "place"
                    | "venue"
                    | "location"
                    | "and"
                    | "or"
                    | "날짜"
                    | "요일"
                    | "장소"
                    | "위치"
                    | "비용"
                    | "그리고"
                    | "또는"
                    | "언제"
                    | "며칠"
            ) || w.starts_with("어디")
                || w.starts_with("얼마")
        })
    {
        return false;
    }
    time_of_day
        || q.words.windows(2).any(|pair| {
            let (a, b) = (pair[0].as_str(), pair[1].as_str());
            matches!(
                (a, b),
                ("what" | "which", "time" | "hour")
                    | (
                        "start"
                            | "end"
                            | "closing"
                            | "opening"
                            | "arrival"
                            | "departure"
                            | "meeting",
                        "time"
                    )
                    | (
                        "시작" | "끝" | "종료" | "도착" | "출발" | "개장",
                        "시간" | "시각"
                    )
            ) || a == "몇" && b.starts_with("시") && !b.starts_with("시간")
        })
        || q.any(|w| w == "시각" || w.starts_with("몇시") && !w.starts_with("몇시간"))
}

fn part_of_day(w: &str) -> bool {
    matches!(
        w,
        "morning"
            | "afternoon"
            | "evening"
            | "night"
            | "dawn"
            | "dusk"
            | "sunrise"
            | "sunset"
            | "breakfast"
            | "lunch"
            | "lunchtime"
            | "dinner"
            | "tonight"
            | "overnight"
            | "midday"
            | "midnight"
            | "noon"
            | "am"
            | "pm"
            | "all-day"
    ) || [
        "아침", "낮", "점심", "저녁", "밤", "오전", "오후", "새벽", "정오", "자정", "일몰", "일출",
        "퇴근", "출근", "종일",
    ]
    .iter()
    .any(|word| w.starts_with(word))
}

// Compare modifiers in the same noun slot. Require a shared head such
// as “studio” and a concrete label on each side. An unmatched modifier
// without a competing label is a caution, not proof of a mismatch.
fn labels(t: &Words) -> BTreeMap<(&str, bool), (&str, bool)> {
    let mut labels = BTreeMap::new();
    for (i, w) in t.words.iter().enumerate() {
        let head = term(w);
        if !matches!(
            head,
            "project"
                | "team"
                | "show"
                | "podcast"
                | "room"
                | "group"
                | "site"
                | "branch"
                | "event"
                | "meeting"
                | "department"
                | "workshop"
                | "studio"
                | "building"
                | "class"
                | "hall"
                | "office"
                | "theatre"
                | "program"
                | "행사"
                | "회의"
                | "회의실"
                | "부서"
                | "공연"
                | "지점"
                | "사무실"
                | "스튜디오"
                | "연습실"
                | "강의실"
                | "극장"
                | "건물"
                | "수업"
        ) {
            continue;
        }
        for (before, idx) in [(true, i.checked_sub(1)), (false, Some(i + 1))] {
            let Some(label) = idx.and_then(|n| t.words.get(n)) else {
                continue;
            };
            let named = t.names.contains(label);
            if stop(label)
                || role(label).is_some()
                || (!before && !named)
                || label.chars().count() < 2
                || !label.chars().all(char::is_alphabetic)
            {
                continue;
            }
            let definite = i
                .checked_sub(2)
                .and_then(|n| t.words.get(n))
                .is_some_and(|w| matches!(w.as_str(), "the" | "a" | "an" | "our" | "this"));
            let general = matches!(
                label.as_str(),
                "old"
                    | "new"
                    | "previous"
                    | "current"
                    | "latest"
                    | "other"
                    | "same"
                    | "former"
                    | "next"
                    | "main"
                    | "first"
                    | "last"
                    | "final"
                    | "original"
                    | "어느"
                    | "현재"
                    | "모든"
                    | "새로운"
                    | "기존"
                    | "마지막"
                    | "이번"
                    | "이전"
                    | "다음"
                    | "다른"
                    | "해당"
                    | "무슨"
                    | "어떤"
            );
            let concrete = !general && (named || definite && before || label.starts_with(korean));
            labels
                .entry((head, before))
                .or_insert((label.as_str(), concrete));
        }
    }
    labels
}

fn topic(t: &Words, s: &Words, check: &mut EvidenceCheck) {
    let source = s.terms();
    let alternatives = labels(s);
    for (slot, (label, specific)) in labels(t) {
        if source.contains(term(label)) {
            continue;
        }
        let Some(&(other, competing)) = alternatives.get(&slot) else {
            continue;
        };
        let related = label
            .chars()
            .zip(other.chars())
            .take_while(|(a, b)| a == b)
            .count()
            >= 4;
        if specific && competing && !related {
            check.issues.push("subject")
        } else {
            check.cautions.push("subject")
        }
    }
}

// Check roles even for a verbatim extract. A sentence describing the
// audience or schedule of a show doesn't supply its host.
fn person_detail(q: &Words, c: &Words, s: &Words, cross: bool, check: &mut EvidenceCheck) {
    if !asks_person(q) {
        return;
    }
    let source = s.terms();
    let question = q.terms();
    let answer = c.terms();
    let audience = s.any(|w| {
        matches!(
            w,
            "audience"
                | "viewers"
                | "listeners"
                | "fans"
                | "attendees"
                | "시청자"
                | "청중"
                | "관객"
                | "청취자"
                | "독자"
                | "대상"
        )
    });
    let mut requested = q.words.iter().filter_map(|w| role(w)).peekable();
    let asks_role = requested.peek().is_some();
    let missing_role = asks_role && !requested.clone().any(|r| source.contains(r));
    let substitutes_role =
        asks_role && c.any(|w| role(w).is_some()) && !requested.any(|r| answer.contains(r));
    if missing_role {
        if audience || (s.any(|w| role(w).is_some()) && !cross) {
            check.issues.push("detail");
        } else {
            check.cautions.push("detail")
        }
    } else if substitutes_role && !cross && !c.any(negative) {
        check.issues.push("detail")
    }
    let possible_name = |w: &str| {
        !question.contains(w)
            && role(w).is_none()
            && !matches!(
                w,
                "by" | "person"
                    | "called"
                    | "named"
                    | "answer"
                    | "according"
                    | "source"
                    | "맡고"
                    | "있다"
                    | "입니다"
            )
    };
    if !answer.iter().any(|w| possible_name(w)) {
        check.cautions.push("detail")
    }
    if cross {
        return;
    }
    for w in &c.names {
        if possible_name(term(w))
            && !source.contains(term(w))
            && (answer.len() == 1 || s.names.iter().any(|n| possible_name(term(n))))
        {
            check.issues.push("subject");
            break;
        }
    }
    // A short Korean name on either side of a role label or a bare answer.
    // Avoid treating every Korean topic noun as a personal name.
    if c.ko && s.ko && q.any(|w| role(w).is_some()) {
        let candidates = answer
            .iter()
            .copied()
            .filter(|w| {
                possible_name(w) && (2..=4).contains(&w.chars().count()) && w.chars().all(korean)
            })
            .collect::<Vec<_>>();
        if let [name] = candidates.as_slice()
            && !source.contains(name)
            && !s
                .words
                .iter()
                .any(|w| w.starts_with(name) || name.starts_with(w) && w.chars().count() > 1)
        {
            check.issues.push("subject")
        }
    }
}

// Reattach clipped context. Stop at sentence boundaries, with decimal
// points and dates left intact. Only expand the sentences containing the
// quoted text, never the remainder of a selected source.
fn context<'a>(quote: &str, passage: &'a str, check: &mut EvidenceCheck) -> Option<&'a str> {
    let mut matches = passage.match_indices(quote);
    let start = matches.next()?.0;
    if matches.next().is_some() {
        check.cautions.push("coverage")
    }
    let end = start + quote.len();
    let boundary = |i: usize, c: char| {
        matches!(c, '\n' | '?' | '!' | '。' | '？' | '！' | ';')
            || (c == '.'
                && passage[i + 1..]
                    .chars()
                    .next()
                    .is_none_or(char::is_whitespace))
    };
    let from = passage[..start]
        .char_indices()
        .rev()
        .find(|&(i, c)| boundary(i, c))
        .map_or(0, |(i, c)| i + c.len_utf8());
    let to = if quote
        .trim_end()
        .ends_with(['.', '!', '?', '。', '！', '？', ';'])
    {
        end
    } else {
        passage[end..]
            .char_indices()
            .find(|&(i, c)| boundary(end + i, c))
            .map_or(passage.len(), |(i, _)| end + i)
    };
    Some(passage[from..to].trim())
}

pub(crate) fn check(
    question: &str,
    claim: &str,
    quotes: &[String],
    passages: &[String],
) -> Result<EvidenceCheck> {
    let valid = |s: &str, max| s.len() <= max && !s.trim().is_empty() && !s.contains('\0');
    if !(1..=8).contains(&quotes.len())
        || (!passages.is_empty() && passages.len() != quotes.len())
        || !valid(question, 8192)
        || !valid(claim, 8192)
        || quotes.iter().chain(passages).any(|s| !valid(s, 16384))
    {
        return Err(Error(
            "Use a question and claim up to 8 KiB and one to eight paired excerpts up to 16 KiB each.",
        ));
    }
    let mut result = EvidenceCheck::default();
    let mut contexts = Vec::new();
    for (i, quote) in quotes.iter().enumerate() {
        let Some(passage) = passages.get(i) else {
            contexts.push(quote.as_str());
            continue;
        };
        let Some(sentence) = context(quote, passage, &mut result) else {
            result.issues.push("quote");
            return Ok(result);
        };
        contexts.push(sentence)
    }
    let q = Words::parse(question);
    let c = Words::parse(claim);
    let s = Words::excerpts(contexts.iter().copied());
    let cited = (!passages.is_empty()).then(|| Words::excerpts(quotes.iter().map(String::as_str)));
    let quoted = cited.as_ref().unwrap_or(&s);
    let source = s.terms();
    let answer = c.terms();
    let question_terms = q.terms();
    let cross = c.different_language(&s) || q.different_language(&s);
    if cross {
        result.cautions.push("crossLanguage")
    }
    if quotes.len() > 1 {
        result.cautions.push("linked")
    }
    if answer.is_empty() || !answer.is_subset(&quoted.terms()) {
        result.cautions.push("coverage")
    }
    if !question_terms.is_empty() && question_terms.is_disjoint(&source) {
        result.cautions.push("unrelated")
    }
    if !cross {
        for w in &q.names {
            if !source.contains(term(w)) && !q.words.first().is_some_and(|t| t == w) {
                result.cautions.push("subject")
            }
        }
        if quotes.len() == 1 {
            topic(&q, &s, &mut result);
            topic(&c, &s, &mut result);
        }
    }
    let source_values = Values::parse(&s.words);
    let claim_values = Values::parse(&c.words);
    let asked = Values::parse(&q.words);
    if !asked.codes.is_subset(&source_values.codes) {
        if asked.codes.is_disjoint(&source_values.codes) {
            result.issues.push("identifier")
        } else {
            result.cautions.push("detail")
        }
    }
    claim_values.compare(&source_values, &mut result.issues, &mut result.cautions);
    if asks_clock_only(&q) && claim_values.calendar_only() && !c.any(part_of_day) {
        result.issues.push("detail")
    }
    if let Some(unit) = values::requested_unit(&q.words)
        && (source_values.wrong_unit(unit) || claim_values.wrong_unit(unit))
    {
        result.issues.push("unit")
    }
    if q.any(|w| {
        matches!(w, "when" | "date" | "언제" | "날짜" | "며칠" | "요일") || w.starts_with("언제")
    }) && (!source_values.has_date() || !claim_values.has_date())
    {
        result.cautions.push("detail")
    }
    if q.any(|w| matches!(w, "many" | "much" | "얼마" | "몇") || w.starts_with("얼마"))
        && (!source_values.has_number() || !claim_values.has_number())
    {
        result.cautions.push("detail")
    }
    specificity::inspect(&q, &c, &s, &mut result);
    // A bare measurement such as "12 cm" looks English to the script
    // detector. The subject comes from the question and citation.
    if let [context] = contexts.as_slice()
        && !q.different_language(&s)
    {
        attribution::inspect(&q, &c, &s, context, &claim_values, &mut result);
    }
    outcomes::inspect(
        &q,
        &c,
        &s,
        &asked,
        &claim_values,
        &source_values,
        &mut result,
    );
    relations::inspect(&q, &c, &s, &claim_values, &source_values, &mut result);
    person_detail(&q, &c, &s, cross, &mut result);
    if s.any(tentative) && !c.any(tentative) {
        result.cautions.push("uncertainty")
    }
    if relations::negated(&s) != relations::negated(&c) {
        // A bare answer often omits a negative ("Who didn't attend?" /
        // "Hana"). Multi-source conflicts and paraphrases need review.
        let simple = contexts.len() == 1
            && ![". ", "! ", "? ", "\n", ";"]
                .iter()
                .any(|sep| contexts[0].contains(sep));
        let yes_no =
            c.words.len() == 1 && c.any(|w| matches!(w, "yes" | "no" | "예" | "네" | "아니요"));
        if simple
            && !cross
            && !q.any(negative)
            && !s.any(relations::waiver)
            && !c.any(relations::waiver)
            && (yes_no || answer.intersection(&source).count() >= 2)
            && !s.any(|w| matches!(w, "but" | "only" | "instead" | "아니라" | "하지만" | "대신"))
        {
            result.issues.push("polarity")
        } else {
            result.cautions.push("polarity")
        }
    }
    for codes in [&mut result.issues, &mut result.cautions] {
        codes.sort_unstable();
        codes.dedup()
    }
    result.is_direct = result.issues.is_empty()
        && result.cautions.is_empty()
        && !c.words.is_empty()
        && quoted
            .words
            .windows(c.words.len())
            .any(|slice| slice == c.words);
    Ok(result)
}
