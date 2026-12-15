//! A matching number alone cannot distinguish an opening time from
//! a closing time, or tickets sold from tickets left.
use super::{EvidenceCheck, Values, Words, negative, tentative};

pub(super) fn negated(text: &Words) -> bool {
    text.words.iter().enumerate().any(|(i, w)| {
        if !negative(w) {
            return false;
        }
        // Quantifier bounds are not denials (“no more than 30”).
        let bound = matches!(w.as_str(), "no" | "not")
            && text.words.get(i + 1).is_some_and(|w| {
                matches!(
                    w.as_str(),
                    "more" | "fewer" | "less" | "later" | "earlier" | "greater" | "longer"
                )
            })
            && text.words.get(i + 2).is_some_and(|w| w == "than");
        !bound
    })
}

// “No fee” and “free” have opposite surface polarity. Their equivalence
// still depends on context, so defer the decision to the reviewer.
pub(super) fn waiver(w: &str) -> bool {
    matches!(
        w,
        "optional"
            | "voluntary"
            | "free"
            | "complimentary"
            | "waived"
            | "exempt"
            | "선택"
            | "자율"
            | "무료"
            | "무상"
            | "면제"
    ) || ["무료", "무상", "면제", "선택사항"]
        .iter()
        .any(|s| w.starts_with(s))
}

fn opening(w: &str) -> bool {
    matches!(
        w,
        "open"
            | "opens"
            | "opened"
            | "opening"
            | "start"
            | "starts"
            | "started"
            | "starting"
            | "begin"
            | "begins"
            | "began"
            | "beginning"
            | "연다"
            | "엽니다"
            | "열어요"
            | "열어"
            | "열리나요"
            | "여나요"
    ) || w.starts_with("개장")
        || w.starts_with("시작")
}
fn closing(w: &str) -> bool {
    matches!(
        w,
        "close"
            | "closes"
            | "closed"
            | "closing"
            | "end"
            | "ends"
            | "ended"
            | "ending"
            | "finish"
            | "finishes"
            | "finished"
    ) || ["닫", "마감", "폐장", "종료", "끝나", "끝납", "끝났"]
        .iter()
        .any(|s| w.starts_with(s))
}
fn sold(w: &str) -> bool {
    matches!(w, "sold" | "purchased" | "bought" | "sales")
        || w.starts_with("판매")
        || w.starts_with("팔린")
        || w.starts_with("팔렸")
}
fn left(w: &str) -> bool {
    matches!(
        w,
        "left" | "remain" | "remains" | "remaining" | "unsold" | "available" | "잔여" | "잔량"
    ) || ["남아", "남은", "남았", "남습", "남나"]
        .iter()
        .any(|s| w.starts_with(s))
}

fn count_request(q: &Words) -> bool {
    !q.any(|w| {
        matches!(
            w,
            "and"
                | "or"
                | "where"
                | "when"
                | "who"
                | "그리고"
                | "또는"
                | "장소"
                | "시간"
                | "언제"
                | "누가"
        )
    }) && (q.words.windows(2).any(|w| w == ["how", "many"])
        || q.any(|w| w.starts_with("몇") || matches!(w, "수량" | "인원" | "개수" | "인원수")))
}
fn pending(w: &str) -> bool {
    tentative(w)
        || matches!(
            w,
            "undecided"
                | "tbd"
                | "unknown"
                | "later"
                | "awaiting"
                | "unsettled"
                | "추후"
                | "미결정"
                | "협의"
                | "조율"
        )
        || [
            "미정",
            "예정",
            "검토",
            "조율",
            "협의",
            "확인중",
            "결정되지",
            "정해지",
            "논의",
        ]
        .iter()
        .any(|s| w.starts_with(s))
}

type Cue = fn(&str) -> bool;

pub(super) fn inspect(
    q: &Words,
    c: &Words,
    s: &Words,
    claim: &Values,
    source: &Values,
    result: &mut EvidenceCheck,
) {
    if count_request(q)
        && !claim.has_number()
        && !source.has_number()
        && !claim.has_date()
        && !source.has_date()
        && (c.any(pending) || s.any(pending))
        && !c.any(|w| matches!(w, "no" | "none" | "nobody" | "nothing") || w.starts_with("없"))
    {
        result.issues.push("detail");
    }
    if negated(c) || negated(s) || negated(q) {
        return;
    }
    let pairs: [(bool, Cue, Cue); 3] = [
        (source.has_date(), opening, closing),
        (source.has_number(), sold, left),
        (
            source.has_number(),
            |w| matches!(w, "rent" | "rental" | "대여료" | "임대료" | "이용료"),
            |w| matches!(w, "deposit" | "보증금" | "예치금"),
        ),
    ];
    for (applies, a, b) in pairs {
        if !applies {
            continue;
        }
        let (first, second) = (s.any(a), s.any(b));
        // If both predicates occur in the evidence, matching the value to
        // its specific clause needs semantic review.
        if first == second {
            if first {
                result.cautions.push("detail")
            }
            continue;
        }
        let opposite = if first { b } else { a };
        let same = if first { a } else { b };
        if (c.any(opposite) && !c.any(same))
            || (q.any(opposite)
                && !q.any(same)
                && !q.any(|w| matches!(w, "and" | "or" | "그리고" | "또는")))
        {
            result.issues.push("detail");
        }
    }
}
