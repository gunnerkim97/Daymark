use super::*;

fn fixture(q: &str, c: &str, s: &str) -> EvidenceCheck {
    check(q, c, &[s.into()], &[]).unwrap()
}

#[test]
fn estimates_and_conditional_actions_do_not_prove_outcomes() {
    for (q, a, s) in [
        (
            "How much did I pay for parts?",
            "$53",
            "The mechanic quoted $53 for parts.",
        ),
        ("What did I end up paying?", "$60", "Initial estimate $60."),
        (
            "배송비로 얼마를 결제했어?",
            "5000원",
            "배송비 견적은 5000원이다.",
        ),
        ("실제로 얼마를 냈지?", "3만원", "예상 비용은 3만원이다."),
        (
            "Did Eli attend the demo?",
            "Eli attended the demo.",
            "Eli might attend the demo.",
        ),
        ("민지도 왔어?", "민지도 왔어.", "민지는 일찍 갈 수도 있대."),
        (
            "반납했어?",
            "카메라를 반납했어.",
            "카메라는 내일 반납할 예정이다.",
        ),
        (
            "Who covered the early Monday shift?",
            "Aya covered the shift.",
            "Aya covered Monday afternoon.",
        ),
        (
            "금요일 오전 근무는 누구야?",
            "민지",
            "금요일 오후 근무는 민지.",
        ),
    ] {
        let r = fixture(q, a, s);
        assert!(r.issues.contains(&"detail"), "{q} {a} {r:?}");
    }
    let linked = check(
        "Did Morgan collect the parcel?",
        "Morgan collected it.",
        &[
            "Morgan can collect it if the shop is open.".into(),
            "Parcel left on counter.".into(),
        ],
        &[],
    )
    .unwrap();
    assert!(linked.issues.contains(&"detail"));
    let clipped = check(
        "How much did we spend?",
        "$60",
        &["$60".into()],
        &["Initial estimate $60.".into()],
    )
    .unwrap();
    assert!(clipped.issues.contains(&"detail"));
}

#[test]
fn plans_quotes_and_reports_of_actual_events_remain_answerable() {
    for (q, a, s) in [
        (
            "How much was I quoted?",
            "$53",
            "The mechanic quoted $53 for parts.",
        ),
        ("What did I pay?", "$60", "I was quoted $48 and paid $60."),
        (
            "What was the quote and how much did I pay?",
            "$53",
            "The quote was $53.",
        ),
        (
            "Did I pay?",
            "The estimate was $55.",
            "The estimate was $55.",
        ),
        ("견적이 얼마야?", "3만원", "예상 견적은 3만원이다."),
        (
            "결제한 금액은?",
            "5000원",
            "견적은 4000원이었는데 5000원을 결제했다.",
        ),
        (
            "Did she attend?",
            "She attended.",
            "She was scheduled and eventually attended.",
        ),
        (
            "민지도 왔어?",
            "민지도 왔어.",
            "민지는 못 올 수도 있다고 했지만 결국 왔다.",
        ),
        (
            "참가 계획은?",
            "민지는 참가할 예정입니다.",
            "민지는 참가할 예정입니다.",
        ),
        (
            "Who had the early Monday afternoon shift?",
            "Aya",
            "Aya covered Monday afternoon.",
        ),
        (
            "Who had the early Monday shift?",
            "Aya",
            "Aya took Monday morning. Jo worked Monday afternoon.",
        ),
        (
            "월요일 오후 근무는 누구야?",
            "민지",
            "월요일 오후 근무는 민지.",
        ),
    ] {
        let r = fixture(q, a, s);
        assert!(r.issues.is_empty(), "{q} {a} {r:?}");
    }
    let linked = check(
        "Did Morgan collect the parcel?",
        "Morgan collected it.",
        &[
            "Morgan can collect it if the shop is open.".into(),
            "Update: Morgan picked it up.".into(),
        ],
        &[],
    )
    .unwrap();
    assert!(linked.issues.is_empty());
}

#[test]
fn literal_english_and_korean_answers() {
    for (q, a, s) in [
        ("Who hosts Atlas?", "Mira hosts Atlas.", "Mira hosts Atlas."),
        ("Who is the owner?", "Rita", "The owner is Rita."),
        (
            "담당자는 누구인가요?",
            "김서연입니다.",
            "담당자는 김서연입니다.",
        ),
        (
            "장비 TC-803은 어느 날 반납하나요?",
            "화요일",
            "장비 TC-803은 화요일에 반납한다.",
        ),
        (
            "Is the event confirmed?",
            "The event is not confirmed.",
            "The event is not confirmed.",
        ),
        (
            "회의 장소가 어디예요?",
            "푸른별관",
            "회의 장소는 푸른별관입니다.",
        ),
    ] {
        let report = fixture(q, a, s);
        assert!(report.is_direct, "{a} / {report:?}")
    }
}

#[test]
fn equivalent_formats_and_paraphrases_do_not_veto_supported_answers() {
    for (q, a, s) in [
        ("What is the length?", "1.5 km", "The path is 1,500 m long."),
        (
            "How long is the film?",
            "90 minutes",
            "It runs for 1.5 hours.",
        ),
        (
            "인쇄 비용은 얼마인가요?",
            "2만 5천 원입니다.",
            "인쇄비는 ₩25,000입니다.",
        ),
        ("참가비는?", "십이만 원", "참가비는 120,000원이다."),
        (
            "What is the fee?",
            "$120,000",
            "The fee is 120 thousand dollars.",
        ),
        ("What is the tax rate?", "2.5%", "The rate is 2.50 percent."),
        ("When do we start?", "3 pm", "오후 세 시에 시작합니다."),
        (
            "날짜는 언제인가요?",
            "2026년 4월 7일",
            "Opening date April 7th, 2026.",
        ),
        ("When does it open?", "April 7", "Opening date 2026-04-07."),
        ("When is delivery?", "Tuesday", "화요일에 도착합니다."),
        ("When is lunch?", "14:30", "Lunch at 2:30pm."),
        (
            "담당자는 누구인가요?",
            "지연입니다.",
            "지연이가 담당합니다.",
        ),
        (
            "Who is the owner?",
            "Seoyeon is the owner.",
            "김서연이 담당자입니다.",
        ),
        (
            "Which one is correct?",
            "The red one.",
            "The red folder is correct.",
        ),
        ("How many people?", "Three people.", "3명입니다."),
        (
            "How many seats are free?",
            "No seats are free.",
            "No seats are free.",
        ),
        (
            "Where is B-52?",
            "It is in the depot.",
            "Ｂ‑５２ is in the depot.",
        ),
        (
            "담당자는 누구예요?",
            "담당자는 Mina입니다.",
            "담당자 Mina가 신청합니다.",
        ),
        (
            "Where's the meeting?",
            "Café Soleil.",
            "Elena confirms the venue is Café Soleil.",
        ),
    ] {
        let r = fixture(q, a, s);
        assert!(r.issues.is_empty(), "{a} / {s} / {r:?}");
    }
}

#[test]
fn catches_wrong_literals_and_roles() {
    for (q, a, s, issue) in [
        (
            "When is TA-21 due?",
            "Friday.",
            "TA-21B is due on Friday.",
            "identifier",
        ),
        (
            "담당자 코드는?",
            "AC-302",
            "담당자 코드는 AC-302C이다.",
            "identifier",
        ),
        ("가격은?", "15,000원", "비용은 1,500원입니다.", "number"),
        ("인쇄비는?", "120달러", "인쇄비는 120원이다.", "unit"),
        ("How much?", "10%", "10 dollars", "unit"),
        ("How far?", "7 kilometers", "7 meters", "number"),
        (
            "How many copies?",
            "Three copies",
            "The count is pending.",
            "number",
        ),
        (
            "When is the event?",
            "Thursday.",
            "The event is on Tuesday.",
            "date",
        ),
        (
            "Where will the reading take place?",
            "The reading is at 17:00 on Friday.",
            "Elena moved the Atlas reading to Café Soleil on Friday.",
            "date",
        ),
        ("날짜는?", "2025년 5월 12일", "전시 장소는 서울", "date"),
        ("시간은?", "오전 9시", "오후 아홉 시에 만나요.", "date"),
        (
            "전시 날짜는?",
            "2025년 5월 12일",
            "전시는 2026-05-12 시작",
            "date",
        ),
        (
            "Who hosts Atlas?",
            "Alex hosts Atlas.",
            "Mira hosts Atlas.",
            "subject",
        ),
        (
            "담당자는 누구인가요?",
            "담당자는 김철수입니다.",
            "박영희가 담당자입니다.",
            "subject",
        ),
        (
            "진행자는 누구인가요?",
            "관객이 필요해요.",
            "관객이 필요해요.",
            "detail",
        ),
        (
            "Who hosts the concert?",
            "It needs an audience.",
            "The concert needs an audience.",
            "detail",
        ),
        (
            "Who is the author?",
            "Dana",
            "Dana is the producer.",
            "detail",
        ),
        (
            "Does the event need tickets?",
            "The event requires tickets.",
            "The event doesn't require tickets.",
            "polarity",
        ),
        (
            "인증이 필요한가요?",
            "방문자 인증이 필요합니다.",
            "방문자 인증이 필요하지 않습니다.",
            "polarity",
        ),
    ] {
        let r = fixture(q, a, s);
        assert!(r.issues.contains(&issue), "{q} / {a} / {s} / {r:?}");
        assert!(!r.is_direct);
    }
}

#[test]
fn context_preserves_negative_and_identifier_boundaries() {
    let clipped =
        |q: &str, c: &str, text: &str, s: &str| check(q, c, &[text.into()], &[s.into()]).unwrap();
    let r = clipped(
        "Is a pass required?",
        "A pass is required.",
        "required",
        "A pass is not required. A badge is available.",
    );
    assert!(r.issues.contains(&"polarity"));
    let r = clipped(
        "Is a pass required?",
        "A pass is required.",
        "A pass is required",
        "A pass is required. Parking is not available.",
    );
    assert!(r.issues.is_empty(), "{r:?}");
    let r = clipped(
        "When is AB-9 due?",
        "Tuesday.",
        "AB-9",
        "AB-90 is due Tuesday.",
    );
    assert!(r.issues.contains(&"identifier"));
    let r = clipped("누가 담당하나요?", "서진", "서진", "김서연이 담당합니다.");
    assert_eq!(r.issues, vec!["quote"]);
    let r = clipped("Who?", "Café", "Café", "Cafe\u{0301}");
    assert_eq!(r.issues, vec!["quote"]);
}

#[test]
fn uncertain_linked_or_cross_language_answers_require_review() {
    let r = check(
        "Where is Atlas?",
        "Atlas is in Boston.",
        &[
            "Atlas is in the lab.".into(),
            "The lab is in Boston.".into(),
        ],
        &[],
    )
    .unwrap();
    assert_eq!(r.cautions, vec!["linked"]);
    for (q, a, s, reason) in [
        (
            "Who owns the kit?",
            "Joon.",
            "준이가 담당자입니다.",
            "crossLanguage",
        ),
        (
            "Where is the kit?",
            "The kit is in storage.",
            "The kit might be in storage.",
            "uncertainty",
        ),
        (
            "Where is the kit?",
            "Paris",
            "Paris is lovely.",
            "unrelated",
        ),
        (
            "When is the event?",
            "A location was selected.",
            "A location was selected.",
            "detail",
        ),
        (
            "Who didn't attend?",
            "Hana",
            "Hana did not attend.",
            "polarity",
        ),
    ] {
        let r = fixture(q, a, s);
        assert!(
            r.issues.is_empty() && !r.is_direct && r.cautions.contains(&reason),
            "{a} {r:?}"
        );
    }
}

#[test]
fn repeating_a_true_statement_about_another_role_subject_or_unit_is_not_an_answer() {
    for (question, evidence, issue) in [
        (
            "When does the silver studio open?",
            "The copper studio opens Tuesday.",
            "subject",
        ),
        (
            "Which day is the Cedar team meeting?",
            "The Oak team meets on Friday.",
            "subject",
        ),
        (
            "When does Project Moon start?",
            "Project Sunrise starts on Tuesday.",
            "subject",
        ),
        (
            "나래 프로젝트는 언제 시작하나요?",
            "한빛 프로젝트는 월요일에 시작합니다.",
            "subject",
        ),
        (
            "별빛 스튜디오는 언제 문을 여나요?",
            "샛별 스튜디오는 화요일에 문을 엽니다.",
            "subject",
        ),
        (
            "How many pages were printed?",
            "We printed 40 copies.",
            "unit",
        ),
        (
            "How many people are coming?",
            "The bus has 25 seats.",
            "unit",
        ),
        ("몇 명인가요?", "좌석은 23석입니다.", "unit"),
        ("몇 부를 준비했어요?", "15명이 참석합니다.", "unit"),
        ("Who is the host?", "Evan is the author.", "detail"),
        ("발표자는 누구인가요?", "김민주가 담당자입니다.", "detail"),
    ] {
        let r = fixture(question, evidence, evidence);
        assert!(r.issues.contains(&issue), "{question} {evidence}: {r:?}");
    }
}

#[test]
fn explicit_targets_do_not_prevent_partial_answers_or_equivalent_conversions() {
    for (q, a, s) in [
        (
            "What time is the studio open?",
            "The studio opens at 17:00.",
            "The old studio opens at 5 p.m.",
        ),
        (
            "How many hours is the trip?",
            "The trip takes 48 hours.",
            "It takes two days.",
        ),
        (
            "How many copies do 10 guests need?",
            "40 copies.",
            "We need 40 copies.",
        ),
        (
            "Who is the author and who is the host?",
            "The author is Evan.",
            "Evan is the author.",
        ),
        (
            "When do we need AX-5 and BC-4?",
            "AX-5 is due on Wednesday.",
            "AX-5 is due on Wednesday.",
        ),
        (
            "누가 진행하나요?",
            "민지가 진행합니다.",
            "민지가 진행합니다.",
        ),
        (
            "등록비는 얼마인가요?",
            "십이만원입니다.",
            "참가비는 12만원입니다.",
        ),
        ("비용은?", "2만5천원", "2만 5천 원"),
        (
            "Do we need permission?",
            "Permission is required.",
            "The location is not confirmed. Permission is required.",
        ),
        ("How much?", "12", "The length is 12 km."),
        (
            "Where is the new studio?",
            "The studio is in the west hall.",
            "The renovated studio is in the west hall.",
        ),
    ] {
        let report = fixture(q, a, s);
        assert!(report.issues.is_empty(), "{q} {a} {s} {report:?}");
    }
}

#[test]
fn clock_questions_distinguish_dates_part_of_day_and_partial_coverage() {
    for (question, answer) in [
        (
            "What time does the exhibit open?",
            "The exhibit opens on Tuesday.",
        ),
        ("What is the start time?", "April 3, 2026."),
        ("금요일 몇 시에 시작하나요?", "금요일입니다."),
        ("몇시인가요?", "2026년 5월 1일에 열립니다."),
        ("개장 시간은?", "화요일에 개장합니다."),
    ] {
        let result = fixture(question, answer, answer);
        assert!(
            result.issues.contains(&"detail"),
            "{question} {answer} {result:?}"
        );
    }
    for (question, answer) in [
        ("What time does it start?", "Friday at 3 p.m."),
        ("What time does it start?", "Friday before lunch."),
        ("What time does it start?", "Tuesday morning."),
        ("What day and what time does it start?", "Tuesday."),
        (
            "What time and where is the event?",
            "The event is at the library on Monday.",
        ),
        ("When will it arrive?", "Wednesday."),
        ("도착 시간은?", "금요일 오후 두 시에 도착합니다."),
        ("몇 시에 시작하나요?", "토요일 저녁에 시작합니다."),
        ("몇시인가요?", "월요일 점심 전에 만나요."),
        ("날짜와 시작 시간은?", "2026년 5월 1일입니다."),
        ("몇 시이고 장소는 어디인가요?", "화요일 과학관입니다."),
        ("몇 개인가요?", "26개입니다."),
        ("How many prints?", "34 prints."),
    ] {
        let report = fixture(question, answer, answer);
        assert!(report.issues.is_empty(), "{question} {answer} {report:?}");
    }
}

#[test]
fn equivalent_denials_and_quantity_bounds_can_be_reviewed() {
    for (q, c, s) in [
        (
            "Do we have to pay for parking?",
            "No, there is no charge for parking.",
            "Parking is free of charge.",
        ),
        (
            "Is recording permitted?",
            "Recording this lecture is prohibited.",
            "Recording this lecture is not allowed.",
        ),
        (
            "Must I register?",
            "Registration is not required.",
            "Registration is optional.",
        ),
        (
            "출품료를 따로 내야 하나요?",
            "출품료는 따로 내지 않아도 됩니다.",
            "출품료는 무료입니다.",
        ),
        (
            "상영관에서 통화해도 되나요?",
            "상영관에서 통화는 금지됩니다.",
            "상영관에서 통화할 수 없습니다.",
        ),
        (
            "How many rolls per group?",
            "Each group can take up to 24 rolls.",
            "Each group can take no more than two dozen rolls.",
        ),
        ("How many envelopes?", "12 envelopes.", "A dozen envelopes."),
        ("볼펜이 몇 자루야?", "36자루입니다.", "볼펜 세 다스를 샀다."),
        (
            "몇 개가 남았나요?",
            "남은 것이 없어요.",
            "남은 것이 없어요.",
        ),
        (
            "When is the counter open?",
            "The counter opens on Monday.",
            "The counter opens on Monday.",
        ),
        (
            "How many badges are left?",
            "8 badges are available.",
            "There are 8 badges left.",
        ),
    ] {
        let result = fixture(q, c, s);
        assert!(result.issues.is_empty(), "{q} {c} {s} {result:?}");
    }
}

#[test]
fn wrong_relation_and_tentative_counts_are_not_answers() {
    for (q, c, s) in [
        (
            "What time of day is rehearsal?",
            "Rehearsal is on Monday.",
            "Rehearsal is on Monday.",
        ),
        (
            "At what time does class end?",
            "Class ends at 09:00.",
            "Class starts at 09:00.",
        ),
        (
            "Which day does the park open?",
            "The park closes on Monday.",
            "The park closes on Monday.",
        ),
        (
            "독서실은 몇 시에 닫나요?",
            "오전 9시에 닫습니다.",
            "독서실은 오전 9시에 문을 엽니다.",
        ),
        (
            "How many raffle tickets remain?",
            "45 tickets remain.",
            "We sold 45 raffle tickets.",
        ),
        (
            "표가 몇 장 팔렸나요?",
            "15장이 판매됐습니다.",
            "15장이 남았습니다.",
        ),
        (
            "How many volunteers?",
            "The head count is pending.",
            "The head count is pending.",
        ),
        (
            "몇 명이 참석하나요?",
            "참석 인원은 아직 미정입니다.",
            "참석 인원은 아직 미정입니다.",
        ),
        (
            "How much is the rental fee?",
            "The rental fee is $30.",
            "The refundable deposit is $30.",
        ),
    ] {
        let result = fixture(q, c, s);
        assert!(result.issues.contains(&"detail"), "{q} {c} {s} {result:?}");
    }
    assert!(
        fixture("How many apples?", "23 apples.", "Two dozen apples.")
            .issues
            .contains(&"number")
    );
}

#[test]
fn claims_must_use_the_requested_row_or_subject() {
    for (q, answer, unsupported, supported) in [
        (
            "What did Rosa choose?",
            "Green tea.",
            "Rosa: black tea, Sam: green tea.",
            "Rosa: green tea, Sam: black tea.",
        ),
        (
            "누가 어떤 도구를 골랐지?",
            "정현에게 붓통을 주세요.",
            "세나는 붓통, 정현은 자작나무 상자, 민호는 연필.",
            "세나는 연필, 정현은 붓통, 민호는 자작나무 상자.",
        ),
        (
            "재우가 예약한 자리는?",
            "창가",
            "준호는 창가, 재우는 복도.",
            "준호는 창가, 재우는 창가.",
        ),
        (
            "How long did Luna run?",
            "23 minutes.",
            "Unlike Luna, Felix ran 23 minutes.",
            "Unlike Felix, Luna ran 23 minutes.",
        ),
        (
            "수국은 몇 cm 컸어?",
            "12cm",
            "장미는 12cm 자랐다. 수국과 달리 햇빛이 잘 든다.",
            "수국은 12cm 자랐다. 장미와 달리 햇빛이 잘 든다.",
        ),
        (
            "책장 높이는 몇 cm야?",
            "54cm",
            "책장이랑 달리 선반은 높이가 54cm다.",
            "선반이랑 달리 책장은 높이가 54cm다.",
        ),
        (
            "유리 상자는 몇 kg이야?",
            "유리 상자는 6kg입니다.",
            "종이상자는 6kg이다.",
            "유리상자는 6kg이다.",
        ),
    ] {
        let bad = fixture(q, answer, unsupported);
        assert!(bad.issues.contains(&"subject"), "{q} {bad:?}");
        let good = fixture(q, answer, supported);
        assert!(good.issues.is_empty(), "{q} {good:?}");
    }
}

#[test]
fn assignment_checks_preserve_ambiguous_or_linked_answers() {
    for (q, answer, source) in [
        (
            "How far did Theo run?",
            "250 m",
            "Mila: 250 m, Theo: 0.25 km.",
        ),
        ("What did Lynn order?", "Tea.", "Lynn: mint tea, Alex: tea."),
        (
            "What did Lynn order?",
            "Tea.",
            "Lynn: coffee, Alex: tea. Lynn changed to tea.",
        ),
        (
            "How far did Lynn run?",
            "1500 m",
            "Lynn: 1500 m, Alex: 1 km.",
        ),
        (
            "How far did Lynn run?",
            "1000 m",
            "Lynn: 1 km, Alex: 1000 m.",
        ),
        (
            "Which drinks?",
            "Lynn ordered cocoa and Alex ordered tea.",
            "Lynn: cocoa, Alex: tea.",
        ),
        (
            "수영장 매점에 뭐가 있어?",
            "우유",
            "카운터는 물, 냉장고는 우유.",
        ),
        (
            "보관 상자는 몇 kg이야?",
            "보관 상자는 6kg입니다.",
            "보관용 종이상자는 6kg이다.",
        ),
        (
            "How long did Felix run?",
            "23 minutes.",
            "Unlike Felix, Luna took a break. Felix ran 23 minutes.",
        ),
        (
            "How long did Felix and Luna run?",
            "23 minutes.",
            "Unlike Felix, Luna ran 23 minutes.",
        ),
    ] {
        let r = fixture(q, answer, source);
        assert!(r.issues.is_empty(), "{q} {r:?}");
    }
    let linked = check(
        "누구한테 뭘 전할까?",
        "가을에게 양말을 주세요.",
        &[
            "가을은 장갑, 봄이는 양말.".into(),
            "두 사람이 물건을 서로 바꾸기로 했다.".into(),
        ],
        &[],
    )
    .unwrap();
    assert!(linked.issues.is_empty(), "{linked:?}");
}

#[test]
fn handling_does_not_identify_a_creator_or_grant_access() {
    for (q, answer, unsupported, supported) in [
        (
            "Who painted the mural?",
            "Lea painted the mural.",
            "Lea inspected the mural.",
            "Lea painted the mural and inspected it.",
        ),
        (
            "Who built the stage?",
            "Leo",
            "Leo delivered the stage.",
            "Leo delivered the stage he built.",
        ),
        (
            "Who will take the pictures?",
            "Ari is the photographer.",
            "Ari will email the pictures.",
            "Our photographer Ari will email the pictures.",
        ),
        (
            "벽화를 누가 그렸나요?",
            "수진입니다.",
            "수진이 벽화를 점검했다.",
            "수진이 그린 벽화를 점검했다.",
        ),
        (
            "친구들 사진은 누가 찍기로 했지?",
            "보라가 찍기로 했어.",
            "보라가 사진을 공유했다.",
            "보라가 사진을 찍기로 했고 앨범을 공유했다.",
        ),
        (
            "May visitors enter the gallery?",
            "Visitors may enter.",
            "The gallery passed inspection.",
            "The gallery passed inspection and reopened to visitors.",
        ),
        (
            "관람객도 수영장을 이용할 수 있어?",
            "관람객도 이용 가능합니다.",
            "수영장 정기 점검 완료.",
            "수영장 점검 완료. 관람객도 이용 가능하다.",
        ),
    ] {
        let bad = fixture(q, answer, unsupported);
        assert!(bad.issues.contains(&"detail"), "{q} {bad:?}");
        let good = fixture(q, answer, supported);
        assert!(good.issues.is_empty(), "{q} {good:?}");
    }
}

#[test]
fn distinguish_chronology_from_sort_order_and_counts_from_measurements() {
    let entries = "Alphabetical directory of visits. Dates were not recorded.";
    let entries_ko = "가나다순으로 민아, 선영, 영진. 방문 날짜는 기록하지 않았다.";
    for (q, answer, text, issue) in [
        (
            "Which visit happened first?",
            "April Lake.",
            entries,
            "detail",
        ),
        ("누가 맨 처음 왔어?", "선영", entries_ko, "detail"),
        (
            "음료가 몇 리터야?",
            "음료 18리터",
            "음료 18병을 주문했다.",
            "unit",
        ),
        ("무게는 몇 kg야?", "32kg", "사과 32상자를 받았다.", "unit"),
        (
            "How many litres of juice?",
            "18 litres",
            "We ordered 18 bottles.",
            "unit",
        ),
    ] {
        let r = fixture(q, answer, text);
        assert!(r.issues.contains(&issue), "{q} {r:?}");
    }
    for (q, answer, text) in [
        (
            "Which visit happened first?",
            "April Lake.",
            "The alphabetical list has no dates. The first visit was April Lake.",
        ),
        ("가나다순으로 첫 이름은?", "민아", entries_ko),
        (
            "음료가 몇 리터야?",
            "음료 18리터",
            "음료 18병을 주문했다. 모두 18리터다.",
        ),
        ("무게는 몇 kg야?", "32kg", "사과 2상자, 무게 32kg."),
        (
            "How many litres of juice?",
            "18 litres",
            "We ordered 18 bottles, one litre each.",
        ),
        ("음료가 몇 병이야?", "음료 18병", "음료 18병을 주문했다."),
    ] {
        let r = fixture(q, answer, text);
        assert!(r.issues.is_empty(), "{q} {r:?}");
    }
}
