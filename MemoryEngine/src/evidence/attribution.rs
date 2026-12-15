//! Retain associations that disappear in a bag of words. Only veto a
//! single-source claim when the citation contains a competing assignment.
use super::{EvidenceCheck, Values, Words, asks_person, korean, relations::negated, stop};

// Read short, parallel entries such as "Ada: blue, Theo: green" and
// "지현은 파랑, 정우는 초록". Preserve the topic marker before tokenization.
// Reject mixed prose or repeated keys rather than guessing the boundary.
fn assignment(row: &str) -> Option<(String, Words)> {
    let row = row.trim();
    let (owner, value) = if let Some(pair) = row.split_once([':', '：']) {
        pair
    } else {
        let (name, rest) = row.split_once(char::is_whitespace)?;
        let stem = name.strip_suffix(['은', '는'])?;
        if !stem.chars().all(korean) {
            return None;
        }
        (stem, rest)
    };
    let owner = owner.trim().to_lowercase();
    if !(2..=24).contains(&owner.chars().count())
        || !owner.chars().all(char::is_alphabetic)
        || stop(&owner)
        || !(1..=4).contains(&value.split_whitespace().count())
    {
        return None;
    }
    let value = Words::parse(value);
    (!value.terms().is_empty()).then_some((owner, value))
}

fn swapped_value(q: &Words, c: &Words, s: &Words, context: &str, claim: &Values) -> bool {
    if !context.contains([',', ';', '，']) || negated(q) || negated(c) || negated(s) {
        return false;
    }
    // Never split a decimal or grouped number into apparent rows.
    if context
        .as_bytes()
        .windows(3)
        .any(|w| matches!(w[1], b'.' | b',') && w[0].is_ascii_digit() && w[2].is_ascii_digit())
    {
        return false;
    }
    let answer = c.terms();
    let question = q.terms();
    for list in context.split(['.', '\n', '!', '?', '。']) {
        if !list.contains([',', ';', '，']) {
            continue;
        }
        let Some(rows) = list
            .split([',', ';', '，'])
            .take(13)
            .map(assignment)
            .collect::<Option<Vec<_>>>()
        else {
            continue;
        };
        if !(2..=12).contains(&rows.len()) {
            continue;
        }
        let mut subjects = rows
            .iter()
            .filter(|(key, _)| answer.contains(key.as_str()) || question.contains(key.as_str()));
        let Some((target, own)) = subjects.next() else {
            continue;
        };
        if subjects.next().is_some() || s.words.iter().filter(|w| *w == target).count() != 1 {
            continue;
        }
        // A unit conversion can legitimately match another entry exactly.
        // Bounds and approximate dates also need semantic review.
        if claim.has_date()
            || (claim.has_number() && claim.amounts.is_subset(&Values::parse(&own.words).amounts))
        {
            continue;
        }
        let own = own.terms();
        if own.is_subset(&answer) {
            continue;
        }
        // A term used in several entries ("tea" in "black tea", "green
        // tea") cannot identify a different entry on its own.
        if rows.iter().any(|(key, value)| {
            let other = value.terms();
            key != target && other.is_subset(&answer) && !other.is_subset(&own)
        }) {
            return true;
        }
    }
    false
}

// "Unlike X, Y took 30 minutes" gives no duration for X. Only intervene
// when X occurs solely in the comparison, never in a measured clause.
fn comparison_only(q: &Words, s: &Words) -> bool {
    if q.any(|w| {
        matches!(
            w,
            "unlike" | "달리" | "비교" | "차이" | "compared" | "and" | "or" | "그리고" | "또는"
        )
    }) {
        return false;
    }
    let requested = q.terms();
    for pair in s.words.windows(2) {
        let (left, right) = (pair[0].as_str(), pair[1].as_str());
        let candidate = if right == "달리" {
            ["이랑", "랑", "와", "과"]
                .iter()
                .find_map(|suffix| left.strip_suffix(suffix))
                .unwrap_or(left)
        } else if left == "unlike" && s.names.contains(right) {
            right
        } else {
            continue;
        };
        if candidate.chars().count() >= 2
            && requested.contains(candidate)
            && s.words.iter().filter(|w| w.starts_with(candidate)).count() == 1
        {
            return true;
        }
    }
    false
}

// Moving, posting or checking an item does not identify its creator.
// Require an explicit competing activity. If the source also mentions
// creation (possibly in another form), leave the attribution for review.
fn creation(t: &Words) -> bool {
    let makers = [
        "maker",
        "manufacture",
        "manufactured",
        "manufacturer",
        "produce",
        "build",
        "built",
        "builder",
        "create",
        "created",
        "creator",
        "painted",
        "paint",
        "painter",
        "draw",
        "drew",
        "artist",
        "sewed",
        "sewn",
        "stitched",
        "sew",
        "stitch",
        "photographed",
        "photographer",
        "작곡가",
        "사진가",
        "촬영자",
        "그린",
    ];
    let verbs = [
        "제작했",
        "제작한",
        "만든",
        "만들",
        "촬영",
        "찍었",
        "찍기",
        "찍은",
        "찍어",
        "그렸",
        "썼",
    ];
    t.any(|w| {
        matches!(super::role(w), Some("producer" | "author"))
            || makers.contains(&w)
            || verbs.iter().any(|p| w.starts_with(p))
    }) || t.any(|w| {
        matches!(
            w,
            "photo" | "photos" | "photograph" | "photographs" | "pictures" | "picture"
        )
    }) && t.any(|w| matches!(w, "take" | "took" | "taken" | "shot" | "shoot"))
}

fn created_or_credited(t: &Words) -> bool {
    let credits = [
        "made",
        "make",
        "making",
        "by",
        "credited",
        "designed",
        "designer",
        "craft",
        "crafted",
        "handmade",
        "handcrafted",
        "seamstress",
        "tailor",
        "original",
        "own",
        "his",
        "her",
        "their",
        "직접",
        "공예가",
    ];
    creation(t) || t.any(|w| credits.contains(&w))
}

fn handled(t: &Words) -> bool {
    let verbs = [
        "delivered",
        "brought",
        "shipped",
        "returned",
        "transported",
        "emailed",
        "email",
        "forwarded",
        "shared",
        "posted",
        "uploaded",
        "checked",
        "checks",
        "inspected",
        "inspects",
        "repaired",
        "repairs",
    ];
    let stems = [
        "배달", "운반", "보냈", "전달", "올린", "올렸", "공유", "전송", "검수", "점검", "수리",
    ];
    t.any(|w| verbs.contains(&w) || stems.iter().any(|p| w.starts_with(p)))
}

pub(super) fn inspect(
    q: &Words,
    c: &Words,
    s: &Words,
    context: &str,
    claim: &Values,
    result: &mut EvidenceCheck,
) {
    if s.words.len() > 512 {
        return;
    }
    if swapped_value(q, c, s, context, claim)
        || (claim.has_number() || claim.has_date()) && comparison_only(q, s)
    {
        result.issues.push("subject")
    }
    if asks_person(q)
        && creation(q)
        && !handled(q)
        && handled(s)
        && !created_or_credited(s)
        && !negated(q)
        && !negated(c)
        && !negated(s)
        && !q.any(|w| matches!(w, "and" | "or" | "그리고" | "또는"))
    {
        result.issues.push("detail")
    }
}
