//! Distinguish a proposal from its outcome. Require an explicit competing
//! statement. Missing words alone do not disprove a paraphrase.
use super::{EvidenceCheck, Values, Words, relations::negated, tentative, values::Date};

fn estimate(w: &str) -> bool {
    matches!(
        w,
        "quote" | "quoted" | "estimate" | "estimated" | "quotation" | "예상" | "예상가"
    ) || w.starts_with("견적")
}

fn paid(w: &str) -> bool {
    matches!(
        w,
        "paid" | "spent" | "charged" | "debited" | "receipt" | "영수증"
    ) || [
        "결제했",
        "지불했",
        "지출했",
        "결제한",
        "지불한",
        "지출한",
        "냈",
    ]
    .iter()
    .any(|p| w.starts_with(p))
}

fn conditional(s: &Words) -> bool {
    s.any(|w| {
        tentative(w)
            || matches!(
                w,
                "planned" | "plans" | "scheduled" | "hopes" | "intends" | "계획" | "예정"
            )
    }) || (s.any(|w| matches!(w, "if" | "unless"))
        && s.any(|w| matches!(w, "can" | "may" | "could" | "will" | "would")))
        || s.words
            .windows(2)
            .any(|w| w[0] == "수도" && w[1].starts_with("있") && !w[1].starts_with("있었"))
}

fn attendance(w: &str) -> bool {
    matches!(
        w,
        "attended" | "came" | "went" | "arrived" | "joined" | "visited" | "participated"
    ) || ["왔", "갔", "들렀", "참석했", "참가했", "도착했"]
        .iter()
        .any(|p| w.starts_with(p))
}

fn transfer(w: &str) -> bool {
    matches!(
        w,
        "collected" | "picked" | "delivered" | "received" | "returned" | "shipped"
    ) || ["가져갔", "받았", "수령했", "배송했", "반납했"]
        .iter()
        .any(|p| w.starts_with(p))
}

fn morning(w: &str) -> bool {
    matches!(w, "morning" | "dawn" | "오전" | "아침" | "새벽" | "조조")
}

fn later(w: &str) -> bool {
    matches!(w, "afternoon" | "evening" | "오후" | "저녁")
}

pub(super) fn inspect(
    q: &Words,
    c: &Words,
    s: &Words,
    asked: &Values,
    claim: &Values,
    source: &Values,
    result: &mut EvidenceCheck,
) {
    if negated(s) {
        return;
    }
    let single = !q.any(|w| matches!(w, "and" | "or" | "그리고" | "또는"));
    let payment = q.any(paid)
        || (q.any(|w| w == "did") && q.any(|w| matches!(w, "pay" | "spend")))
        || (q.words.windows(2).any(|w| w == ["end", "up"])
            && q.any(|w| matches!(w, "paying" | "spending")));
    if claim.has_number()
        && s.any(estimate)
        && !s.any(paid)
        && !c.any(estimate)
        && (c.any(paid) || single && payment && !q.any(estimate))
    {
        result.issues.push("detail")
    }
    // E.g. an invitation or a conditional pickup window cannot establish
    // attendance or collection. An actual update in any link needs review.
    if conditional(s) && !conditional(c) && !conditional(q) {
        for occurred in [attendance as fn(&str) -> bool, transfer] {
            if c.any(occurred)
                && !s.any(occurred)
                && !s.any(|w| matches!(w, "done" | "completed" | "완료"))
            {
                result.issues.push("detail")
            }
        }
    }
    // A short reply can omit the shift qualifier. Compare the requested
    // shift with the evidence on that weekday, preserving mixed accounts.
    if single
        && q.any(|w| matches!(w, "shift" | "근무" | "근무조" | "당번"))
        && asked
            .dates
            .intersection(&source.dates)
            .any(|d| matches!(d, Date::Weekday(_)))
        && !s.any(|w| matches!(w, "early" | "이른"))
    {
        let early = q.any(morning) || q.any(|w| matches!(w, "early" | "이른"));
        if (early && !q.any(later) && s.any(later) && !s.any(morning))
            || (q.any(later) && !early && s.any(morning) && !s.any(later))
        {
            result.issues.push("detail")
        }
    }
}
