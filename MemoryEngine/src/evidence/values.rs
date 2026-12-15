//! Literal anchors for answers. Keep codes whole, and compare unambiguous
//! quantities as exact fixed-point values. Unsupported formats remain a
//! reason for review rather than permission to round.
use std::collections::BTreeSet;

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(super) enum Date {
    Day(u32, u32, Option<u32>),
    Weekday(usize),
    Clock(u32, u32, bool), // True for an ambiguous twelve-hour reading.
}

impl Date {
    fn agrees(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Day(m, d, y), Self::Day(month, day, year)) => {
                m == month && d == day && (y.is_none() || y == year)
            }
            (Self::Clock(h, m, unspecified), Self::Clock(hour, minute, vague)) => {
                m == minute && (h == hour || ((*unspecified || *vague) && h % 12 == hour % 12))
            }
            _ => self == other,
        }
    }
    fn comparable(&self, other: &Self) -> bool {
        std::mem::discriminant(self) == std::mem::discriminant(other)
    }
}

#[derive(Default)]
pub(super) struct Values {
    pub codes: BTreeSet<String>,
    pub dates: BTreeSet<Date>,
    pub amounts: BTreeSet<(i128, &'static str)>,
    raw: BTreeSet<(i128, i128)>,
    pub ambiguous: bool,
    relative_time: bool,
}

const SCALE: i128 = 1_000_000_000;
const DIGITS: [char; 9] = ['일', '이', '삼', '사', '오', '육', '칠', '팔', '구'];

fn cardinal(s: &str) -> Option<i128> {
    const EN: [&str; 21] = [
        "zero",
        "one",
        "two",
        "three",
        "four",
        "five",
        "six",
        "seven",
        "eight",
        "nine",
        "ten",
        "eleven",
        "twelve",
        "thirteen",
        "fourteen",
        "fifteen",
        "sixteen",
        "seventeen",
        "eighteen",
        "nineteen",
        "twenty",
    ];
    if let Some(i) = EN.iter().position(|&v| s == v) {
        return Some(i as i128);
    }
    match s {
        "한" | "하나" => return Some(1),
        "두" | "둘" => return Some(2),
        "세" | "셋" => return Some(3),
        "네" | "넷" => return Some(4),
        "다섯" => return Some(5),
        "여섯" => return Some(6),
        "일곱" => return Some(7),
        "여덟" => return Some(8),
        "아홉" => return Some(9),
        "열" => return Some(10),
        _ => {}
    }
    let mut total = 0;
    let mut section = 0;
    let mut digit = None;
    let mut last = 10_000;
    if s.is_empty() || s.len() > 48 {
        return None;
    }
    for ch in s.chars() {
        match ch {
            '만' if total == 0 => {
                total = (section + digit.take().unwrap_or(0)).max(1) * 10_000;
                section = 0;
                last = 10_000;
            }
            '십' | '백' | '천' => {
                let factor = if ch == '십' {
                    10
                } else if ch == '백' {
                    100
                } else {
                    1000
                };
                if factor >= last {
                    return None;
                }
                section += digit.take().unwrap_or(1) * factor;
                last = factor;
            }
            _ if digit.is_none() => {
                digit = Some((DIGITS.iter().position(|&k| k == ch)? + 1) as i128)
            }
            _ => return None,
        }
    }
    Some(total + section + digit.unwrap_or(0))
}

// Nine fractional places, with room for time/unit conversions. Never
// compare a prefix of a longer number or truncate excess decimal places.
fn decimal(s: &str) -> Option<i128> {
    let unsigned = s.strip_prefix('-').unwrap_or(s);
    let (integral, fraction) = unsigned.split_once('.').unwrap_or((unsigned, ""));
    if unsigned.len() > 25 || fraction.len() > 9 || !fraction.bytes().all(|c| c.is_ascii_digit()) {
        return None;
    }
    if integral.contains(',') {
        let mut groups = integral.split(',');
        if groups.next()?.len() > 3 || !groups.all(|g| g.len() == 3) {
            return None;
        }
    }
    let whole = integral.replace(',', "").parse::<i128>().ok()?;
    let part = if fraction.is_empty() {
        0
    } else {
        fraction.parse::<i128>().ok()? * 10i128.pow((9 - fraction.len()) as u32)
    };
    let scaled = whole.checked_mul(SCALE)?.checked_add(part)?;
    Some(if s.starts_with('-') { -scaled } else { scaled })
}

pub(super) fn unit(s: &str) -> Option<(&'static str, i128)> {
    Some(match s {
        "원" | "won" | "krw" | "₩" => ("krw", 1),
        "달러" | "usd" | "dollar" | "dollars" | "$" => ("usd", 1),
        "%" | "percent" | "퍼센트" => ("percent", 1),
        "초" | "seconds" | "second" | "sec" => ("time", 1),
        "분" | "minutes" | "minute" | "min" => ("time", 60),
        "시간" | "hours" | "hour" | "hr" => ("time", 3600),
        "일" | "days" | "day" => ("time", 86_400),
        "주" | "weeks" | "week" => ("time", 604_800),
        "mm" | "밀리미터" => ("length", 1),
        "cm" | "센티미터" => ("length", 10),
        "m" | "meter" | "meters" | "metre" | "metres" | "미터" => ("length", 1000),
        "km" | "kilometre" | "kilometres" | "kilometer" | "kilometers" | "킬로미터" => {
            ("length", 1_000_000)
        }
        "g" | "그램" | "gram" | "grams" => ("weight", 1),
        "kg" | "킬로그램" | "kilograms" | "kilogram" => ("weight", 1000),
        "ml" | "밀리리터" | "millilitres" | "milliliters" => ("volume", 1),
        "l" | "liter" | "liters" | "litre" | "litres" | "리터" => ("volume", 1000),
        "명" | "사람" | "people" | "persons" | "person" | "guests" | "attendees"
        | "participants" => ("person", 1),
        "부" | "copies" | "copy" => ("copy", 1),
        "장" | "sheets" | "sheet" => ("sheet", 1),
        "석" | "seats" | "seat" => ("seat", 1),
        "페이지" | "page" | "pages" => ("page", 1),
        "개" | "items" => ("", 1),
        _ => return None,
    })
}

// Only take a unit explicitly requested by a question word. A quantity
// elsewhere in the question can be background information.
pub(super) fn requested_unit(words: &[String]) -> Option<&'static str> {
    let mut request = None;
    for (i, word) in words.iter().enumerate() {
        let candidate = if matches!(word.as_str(), "many" | "much" | "몇" | "in") {
            words.get(i + 1).map(String::as_str)
        } else {
            word.strip_prefix("몇")
        };
        // Keep normal tokenization intact for names ending in 야 or 이.
        // Strip a conversational ending only after a quantity question
        // word, and only if it leaves a recognized unit ("몇 리터야?").
        let Some((label, _)) = candidate.and_then(|word| {
            unit(word).or_else(|| {
                ["이야", "야", "인지", "였지", "이었지", "일까"]
                    .iter()
                    .find_map(|suffix| word.strip_suffix(suffix).and_then(unit))
            })
        }) else {
            continue;
        };
        if label.is_empty() {
            continue;
        }
        if request.is_some_and(|r| r != label) {
            return None;
        }
        request = Some(label);
    }
    request
}

/// Korean quantity words can join a unit even when the numeral is
/// written out ("십이만원") or appears before the token ("12만원").
pub(super) fn joined_unit(word: &str, after_number: bool) -> Option<(&str, &str)> {
    for suffix in [
        "시간", "달러", "다스", "원", "명", "부", "개", "분", "시", "초", "주",
    ] {
        if let Some(n) = word.strip_suffix(suffix)
            && ((after_number && multiplier(n).is_some())
                || (!n.is_empty()
                    && cardinal(n).is_some()
                    && (n.chars().count() > 1
                        || matches!(
                            n,
                            "한" | "두" | "세" | "네" | "열" | "십" | "백" | "천" | "만"
                        ))))
        {
            return Some((n, suffix));
        }
    }
    None
}

pub(super) fn unit_suffix(s: &str) -> bool {
    matches!(s, "am" | "pm") || unit(s).is_some()
}

fn month(s: &str) -> Option<u32> {
    let months = [
        "january",
        "february",
        "march",
        "april",
        "may",
        "june",
        "july",
        "august",
        "september",
        "october",
        "november",
        "december",
    ];
    months
        .iter()
        .position(|m| s == *m || s == &m[..3])
        .map(|n| (n + 1) as u32)
}

fn day(m: u32, d: u32, y: Option<u32>, count: usize) -> Option<(Date, usize)> {
    ((1..=12).contains(&m) && (1..=31).contains(&d)).then_some((Date::Day(m, d, y), count))
}

fn date(words: &[String], i: usize) -> Option<(Date, usize)> {
    let at = |n| words.get(i + n).map(String::as_str).unwrap_or_default();
    let s = at(0);
    let days = [
        "monday",
        "tuesday",
        "wednesday",
        "thursday",
        "friday",
        "saturday",
        "sunday",
        "월요일",
        "화요일",
        "수요일",
        "목요일",
        "금요일",
        "토요일",
        "일요일",
    ];
    if let Some(n) = days
        .iter()
        .position(|&x| x == s || (x.is_ascii() && &x[..3] == s))
    {
        return Some((Date::Weekday(n % 7), 1));
    }
    if s.starts_with(|c: char| c.is_ascii_digit()) {
        if s.contains(['-', '/', '.']) {
            let fields = s.split(['-', '/', '.']).collect::<Vec<_>>();
            if fields.len() == 3 && fields[0].len() == 4 {
                return day(
                    fields[1].parse().ok()?,
                    fields[2].parse().ok()?,
                    Some(fields[0].parse().ok()?),
                    1,
                );
            }
        }
        if at(1) == "년" && at(3) == "월" && at(5) == "일" {
            return day(
                at(2).parse().ok()?,
                at(4).parse().ok()?,
                Some(s.parse().ok()?),
                6,
            );
        }
        if at(1) == "월" && at(3) == "일" {
            return day(s.parse().ok()?, at(2).parse().ok()?, None, 4);
        }
    }
    if let Some(m) = month(s).or_else(|| month(at(1))) {
        let d = if month(s).is_some() { at(1) } else { s };
        let d = ["th", "st", "nd", "rd"]
            .iter()
            .find_map(|suffix| d.strip_suffix(suffix))
            .unwrap_or(d);
        let y = if at(2).len() == 4 {
            at(2).parse().ok()
        } else {
            None
        };
        return day(m, d.parse().ok()?, y, 2 + usize::from(y.is_some()));
    }
    let before = i
        .checked_sub(1)
        .and_then(|j| words.get(j))
        .map(String::as_str)
        .unwrap_or_default();
    let (mut h, min, mut size) = if let Some((h, m)) = s.split_once(':') {
        (h.parse::<u32>().ok()?, m.parse::<u32>().ok()?, 1)
    } else if matches!(at(1), "시" | "am" | "pm" | "o'clock") {
        let h = s
            .parse::<u32>()
            .ok()
            .or_else(|| cardinal(s).and_then(|v| u32::try_from(v).ok()))?;
        if at(1) == "시" && at(3) == "분" {
            (h, at(2).parse::<u32>().ok()?, 4)
        } else {
            (
                h,
                0,
                if matches!(at(1), "시" | "o'clock") {
                    2
                } else {
                    1
                },
            )
        }
    } else {
        return None;
    };
    let am = at(size) == "am" || before == "오전";
    let pm = at(size) == "pm" || before == "오후";
    if h > 23 || min > 59 || ((am || pm) && h > 12) {
        return None;
    }
    let ambiguous = !am && !pm && (1..=12).contains(&h);
    if am || pm {
        h = h % 12 + if pm { 12 } else { 0 }
    }
    if matches!(at(size), "am" | "pm") {
        size += 1
    }
    Some((Date::Clock(h, min, ambiguous), size))
}

fn multiplier(text: &str) -> Option<i128> {
    match text {
        "dozen" | "다스" => Some(12),
        "천" | "thousand" => Some(1000),
        "만" => Some(10_000),
        "million" => Some(1_000_000),
        "억" => Some(100_000_000),
        _ => None,
    }
}

impl Values {
    pub fn wrong_unit(&self, label: &str) -> bool {
        !self.ambiguous
            && !self.amounts.is_empty()
            && self
                .amounts
                .iter()
                .all(|&(_, unit)| !unit.is_empty() && label != unit)
    }

    pub fn parse(words: &[String]) -> Self {
        let mut out = Self::default();
        let mut i = 0;
        while i < words.len() {
            let word = &words[i];
            out.relative_time |= matches!(
                word.as_str(),
                "tomorrow"
                    | "yesterday"
                    | "today"
                    | "before"
                    | "after"
                    | "earlier"
                    | "later"
                    | "midnight"
                    | "noon"
                    | "midday"
                    | "내일"
                    | "어제"
                    | "오늘"
                    | "모레"
                    | "그제"
                    | "이전"
                    | "이후"
                    | "다음날"
                    | "정오"
                    | "자정"
                    | "전"
                    | "후"
            );
            if let Some((value, consumed)) = date(words, i) {
                out.dates.insert(value);
                i += consumed;
                continue;
            }
            let before = i
                .checked_sub(1)
                .and_then(|j| words.get(j))
                .map(String::as_str)
                .unwrap_or_default();
            let next = words.get(i + 1).map(String::as_str).unwrap_or_default();
            i += 1;
            let mut number = decimal(word);
            if number.is_none() {
                if word.bytes().any(|b| b.is_ascii_digit()) {
                    if word.bytes().any(|c| c.is_ascii_alphabetic()) {
                        out.codes.insert(word.clone());
                    } else {
                        out.ambiguous = true;
                    }
                    continue;
                }
                if word == "a" && next == "dozen" {
                    number = Some(SCALE)
                } else if let Some(n) = cardinal(word) {
                    if unit(next).is_none()
                        && multiplier(next).is_none()
                        && (word == "one" || (!word.is_ascii() && word.chars().count() == 1))
                    {
                        continue;
                    }
                    number = Some(n * SCALE)
                }
            }
            let Some(mut amount) = number else { continue };
            if let Some(scale) = multiplier(next) {
                i += 1;
                amount = match amount.checked_mul(scale) {
                    Some(v) => v,
                    None => {
                        out.ambiguous = true;
                        continue;
                    }
                };
                // A mixed Korean numeral such as 2만 5천.
                if scale >= 10_000
                    && words.get(i + 1).is_some_and(|w| w == "천")
                    && let Some(n) = words
                        .get(i)
                        .and_then(|v| decimal(v))
                        .filter(|n| (0..10 * SCALE).contains(n))
                    && let Some(v) = amount.checked_add(n * 1000)
                {
                    amount = v;
                    i += 2
                }
            }
            let after = words.get(i).map(String::as_str).unwrap_or_default();
            let (label, factor) = unit(after)
                .or_else(|| unit(before).filter(|&(u, _)| matches!(u, "krw" | "usd")))
                .unwrap_or(("", 1));
            if let Some(normal) = amount.checked_mul(factor) {
                out.amounts.insert((normal, label));
                out.raw.insert((normal, amount));
            } else {
                out.ambiguous = true
            }
        }
        out
    }

    pub fn has_number(&self) -> bool {
        !self.amounts.is_empty() || self.ambiguous
    }
    pub fn has_date(&self) -> bool {
        !self.dates.is_empty()
    }

    pub fn calendar_only(&self) -> bool {
        self.has_date()
            && !self.has_number()
            && !self.relative_time
            && !self
                .dates
                .iter()
                .any(|date| matches!(date, Date::Clock(..)))
    }

    pub fn compare(
        &self,
        source: &Values,
        issues: &mut Vec<&'static str>,
        warnings: &mut Vec<&'static str>,
    ) {
        if !self.codes.is_subset(&source.codes) {
            issues.push("identifier")
        }
        // Prevent a pathological excerpt with thousands of distinct
        // literals from triggering quadratic comparison work.
        if self.dates.len() + self.amounts.len() > 256
            || source.dates.len() + source.amounts.len() > 1024
        {
            warnings.extend(["date", "number"]);
            return;
        }
        for date in &self.dates {
            if source.dates.iter().any(|v| date.agrees(v)) {
                continue;
            }
            let different_granularity = source
                .dates
                .iter()
                .any(|d| matches!((date, d), (Date::Weekday(_), Date::Day(..))));
            if !source.ambiguous
                && !source.relative_time
                && (source.dates.iter().any(|v| date.comparable(v)) || !different_granularity)
            {
                issues.push("date")
            } else {
                warnings.push("date")
            }
        }
        for &(value, label) in &self.amounts {
            if source.amounts.contains(&(value, label)) {
                continue;
            }
            if source.ambiguous || self.ambiguous {
                warnings.push("number");
                continue;
            }
            if label.is_empty()
                && source.dates.iter().any(|v| match *v {
                    Date::Day(m, d, y) => [m, d, y.unwrap_or_default()]
                        .iter()
                        .any(|&n| n > 0 && i128::from(n) * SCALE == value),
                    Date::Clock(h, m, _) => [h, m].iter().any(|&n| i128::from(n) * SCALE == value),
                    Date::Weekday(_) => false,
                })
            {
                warnings.push("date");
                continue;
            }
            if label.is_empty() && source.raw.iter().any(|&(_, raw)| raw == value)
                || (self
                    .raw
                    .iter()
                    .any(|(v, n)| *v == value && source.amounts.contains(&(*n, "")))
                    && !label.is_empty())
            {
                warnings.push("unit");
            } else if source.amounts.iter().any(|&(n, _)| n == value)
                || (!label.is_empty()
                    && !source.amounts.is_empty()
                    && !source
                        .amounts
                        .iter()
                        .any(|&(_, u)| u == label || u.is_empty()))
            {
                issues.push("unit")
            } else {
                issues.push("number")
            }
        }
        if self.ambiguous {
            warnings.push("number")
        }
    }
}
