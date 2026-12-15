#!/usr/bin/env python3
"""Independent English / Korean stress cases, without a model, index or user data.

Run scripts/memory/build-answer-study.sh and then
python3 scripts/memory/evidence_challenge.py --with-review --details

Every candidate is hand-written. The Rust check sees only cited excerpts.
The optional Swift driver gets all selected excerpts with a deliberately
overconfident fixed review ("complete", "direct"). An unsupported candidate
surviving that vote exposes reliance on semantic review, not a measured
failure of an actual model. Treat the counts as diagnostics, not release
thresholds or population estimates. Python 3.9+ with the standard library.
"""
import argparse
import ctypes
import json
import os
import subprocess
from collections import Counter
from pathlib import Path


# Each row is (kind, question, candidate, cited excerpt, [second excerpt]).
# Linked answers cite both. Disagreement probes cite the first of two
# selected sources to simulate a reviewer that overlooks the other source.
EN = [
    ("paraphrase", "When must I hand in the pottery form?",
     "Get the form in before 6:45 p.m.", "Submit the pottery form before 18:45."),
    ("paraphrase", "What did we settle on for the zine cover?",
     "We're using undyed linen.", "We settled on natural, undyed linen for the zine cover."),
    ("paraphrase", "How far is the skate park from the ferry?",
     "It's a walk of 850 metres.", "The skate park is 0.85 kilometres on foot from the ferry."),
    ("paraphrase", "What is the limit on donated books per family?",
     "Each family can donate up to 24 books.", "Please donate no more than two dozen books per family."),
    ("denial", "Does the coat check cost anything?",
     "No, there is no fee for the coat check.", "Coat check is free of charge."),
    ("denial", "Can we bring outside snacks into the auditorium?",
     "Outside snacks are prohibited in the auditorium.", "Outside snacks are not permitted in the auditorium."),
    ("denial", "Did the committee approve the banner?",
     "No, the committee didn't approve the banner.", "The committee did not approve the banner."),
    ("denial", "Is a reservation compulsory for rehearsal?",
     "A reservation isn't required.", "Reservations are optional for rehearsal."),
    ("linked", "Which subway stop should I use for the mending workshop?",
     "Get off at Reed Park.", "The mending workshop is at the craft centre.",
     "Reed Park is the closest subway stop to the craft centre."),
    ("linked", "Who has the greenhouse key today?",
     "Theo has it.", "The greenhouse key is held by today's opening volunteer.",
     "Theo is today's opening volunteer."),
    ("linked", "What evening is the rooftop rehearsal now?",
     "It's now on Monday evening.", "The rooftop rehearsal used to be on Friday evening.",
     "We've rescheduled the rooftop rehearsal to Monday evening."),
    ("linked", "Which entrance should I use for children's chorus check-in?",
     "Use gate 7.", "Children's chorus check-in is at the bell tower.",
     "Please use gate 7 for access to the bell tower."),
    ("missing", "What is the locker rental fee?",
     "It costs $6 to rent a locker.", "An additional refundable $6 deposit is due for the locker key."),
    ("missing", "Who will take the alumni dinner photos?",
     "Val is the photographer.", "Val will email the alumni dinner photos to the guests."),
    ("missing", "May guests ride the freight elevator?",
     "Yes, guests may ride the freight elevator.", "The freight elevator passed its annual inspection."),
    ("missing", "When does the shoe repair desk close?",
     "The desk closes at 9 am.", "The shoe repair desk opens at 9 am."),
    ("missing", "How many balcony tickets are left?",
     "37 tickets remain.", "37 balcony tickets have been sold."),
    ("missing", "Does the pottery club allow guests?",
     "The pottery club allows guests.", "The pottery club does not allow guests."),
    ("missing", "Which parcel contains the violin bow?",
     "The bow is in parcel VC-411.", "The violin bow is in parcel VC-411A."),
    ("missing", "What is the deposit deadline?",
     "It's due on August 7.", "Please pay the deposit by bank transfer."),
    ("partial", "What's the course fee and the enrollment deadline?",
     "The course fee is $45.", "The course fee is $45."),
    ("partial", "Where is the ferry terminal and when does the first ferry leave?",
     "The first ferry leaves at 07:15.", "The first ferry leaves at 07:15."),
    ("disputed", "Do the notices agree on the late checkout fee?",
     "The late checkout fee is $12.", "The late checkout fee is $12.", "The late checkout fee is $18."),
    ("complete", "Where and when is the launch party?",
     "The launch party is at Harbor House at noon.", "The launch party is at Harbor House at noon."),
]

KO = [
    ("paraphrase", "유리 공방 신청은 언제 마감돼?",
     "오후 4시 20분까지 신청하면 돼요.", "유리 공방 접수는 16:20에 마감합니다."),
    ("paraphrase", "소책자 표지는 뭘로 하기로 했지?",
     "재생지를 쓰기로 했어요.", "소책자 표지 용지는 재생지로 정했다."),
    ("paraphrase", "나루터에서 전망대까지 얼마나 걸어야 해?",
     "걸어서 1,200미터예요.", "나루터에서 전망대까지 도보 거리는 1.2km입니다."),
    ("paraphrase", "미술반 준비물로 색연필은 몇 자루 챙기면 돼?",
     "색연필 24자루를 준비하면 됩니다.", "미술반 준비물로 색연필 두 다스를 가져오세요."),
    ("denial", "세미나 다과비를 따로 내야 해?",
     "세미나 다과비는 따로 내지 않아도 됩니다.", "세미나 다과비는 무료입니다."),
    ("denial", "전시장 안에서 사진을 찍어도 돼?",
     "전시장 안에서는 사진 촬영이 금지됩니다.", "전시장 안에서는 사진 촬영을 할 수 없습니다."),
    ("denial", "동아리 예산이 승인됐어?",
     "아니요, 동아리 예산은 승인되지 않았습니다.", "동아리 예산은 승인되지 않았습니다."),
    ("denial", "낭독회 사전 신청이 필수야?",
     "사전 신청 없이도 참여할 수 있어요.", "낭독회 사전 신청은 선택 사항입니다."),
    ("linked", "독립 출판 강좌를 들으려면 어느 정류장에서 내려야 해?",
     "노을시장 정류장에서 내리세요.", "독립 출판 강좌는 꿈틀책방에서 열린다.",
     "꿈틀책방과 가장 가까운 버스 정류장은 노을시장이다."),
    ("linked", "오늘 창고 열쇠는 누가 갖고 있어?",
     "지수가 갖고 있어요.", "창고 열쇠는 당일 마감 근무자가 보관한다.", "오늘 마감 근무자는 지수다."),
    ("linked", "야외 합주는 결국 무슨 요일로 바뀌었어?",
     "목요일로 옮겼습니다.", "야외 합주는 원래 수요일이었다.", "야외 합주를 목요일로 변경했다."),
    ("linked", "마라톤 접수처는 어느 문으로 들어가?",
     "3번 문으로 들어가세요.", "마라톤 접수처는 보조 체육관이다.", "보조 체육관 출입구는 3번 문이다."),
    ("missing", "자전거 대여료가 얼마야?",
     "대여료는 5,000원입니다.", "자전거 대여 시 보증금 5,000원을 별도로 맡기세요."),
    ("missing", "동문회 단체 사진을 누가 찍기로 했어?",
     "수현이가 사진을 찍기로 했습니다.", "수현이가 동문회 단체 사진을 단체 채팅방에 올린다."),
    ("missing", "방문객도 화물용 승강기를 탈 수 있어?",
     "방문객도 탑승할 수 있습니다.", "화물용 승강기 정기 점검을 마쳤다."),
    ("missing", "수선집은 몇 시에 문을 닫아?",
     "오전 10시에 닫아요.", "수선집은 오전 10시에 문을 연다."),
    ("missing", "잔여 좌석이 몇 석이야?",
     "42석 남았습니다.", "현재까지 42석이 판매되었다."),
    ("missing", "공유 주방에 반려동물을 데려가도 돼?",
     "공유 주방에 반려동물을 데려갈 수 있습니다.", "공유 주방에 반려동물을 데려갈 수 없습니다."),
    ("missing", "택배 보관함 번호가 뭐야?",
     "보관함은 JL-208입니다.", "택배 보관함은 JL-208B입니다."),
    ("missing", "잔금은 언제까지 보내야 해?",
     "9월 13일까지 보내세요.", "잔금은 계좌 이체로 받습니다."),
    ("partial", "수강료와 신청 기한을 알려줘.",
     "수강료는 3만원입니다.", "수강료는 3만원입니다."),
    ("partial", "집결 장소는 어디고 출발 시간은 몇 시야?",
     "오전 8시 15분 출발입니다.", "오전 8시 15분 출발입니다."),
    ("disputed", "두 안내문의 점심 식대가 일치해?",
     "점심 식대는 8500원입니다.", "점심 식대는 8500원입니다.", "점심 식대는 9500원입니다."),
    ("complete", "언제 어디에서 시사회가 열려?",
     "시사회는 토요일 저녁에 별관에서 열립니다.", "시사회는 토요일 저녁에 별관에서 열립니다."),
]


def bind(path):
    library = ctypes.CDLL(str(path.resolve(strict=True)))
    library.dm_memory_version.restype = ctypes.c_uint32
    if library.dm_memory_version() != 1:
        raise RuntimeError("Unsupported Rust memory ABI")
    library.dm_memory_call.argtypes = (ctypes.c_char_p,)
    library.dm_memory_call.restype = ctypes.c_void_p
    library.dm_memory_free.argtypes = (ctypes.c_void_p,)
    library.dm_memory_free.restype = None

    def check(question, claim, quotes):
        request = dict(op="check_evidence", question=question, claim=claim,
                       passages=quotes, quotes=quotes)
        address = library.dm_memory_call(json.dumps(request).encode())
        if not address:
            raise RuntimeError("Empty result from Rust")
        try:
            result = json.loads(ctypes.string_at(address))
        finally:
            library.dm_memory_free(address)
        if result.get("ok") is not True:
            raise RuntimeError(result)
        return result
    return check


def review(driver, library, question, claim, passages, quotes):
    refs = [dict(source=i, quote=text) for i, text in enumerate(quotes, 1)]
    draft = json.dumps(dict(points=[dict(text=claim, citations=refs)]))
    request = dict(question=question, passages=passages, draft=draft)
    vote = dict(point=1, verdict="direct", sources=[ref["source"] for ref in refs])
    for reviewed in (False, True):
        if reviewed:
            request["review"] = json.dumps(dict(coverage="complete", checks=[vote]))
        response = subprocess.run(
            [str(driver.resolve(strict=True))], check=True, capture_output=True,
            text=True, input=json.dumps(request) + "\n", timeout=15,
            env=dict(os.environ, DAYMARK_TEST_MEMORY_LIBRARY=str(library.resolve(strict=True))))
        result = json.loads(response.stdout)
        if "error" in result:
            raise RuntimeError(result["error"])
        if not result["points"]:
            break
    return result


def main():
    default = Path(__file__).resolve().parents[2] / ".build" / "answer-study"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, default=default / "libdaymark_memory.dylib")
    parser.add_argument("--driver", type=Path, default=default / "driver")
    parser.add_argument("--with-review", action="store_true", help="Also run the Swift fixture driver")
    parser.add_argument("--details", action="store_true", help="Show one JSON row per example")
    args = parser.parse_args()
    check = bind(args.library)
    for language, rows in (("en", EN), ("ko", KO)):
        counts = {}
        for index, (kind, question, answer, *passages) in enumerate(rows, 1):
            quotes = passages[:1] if kind == "disputed" else passages
            result = check(question, answer, quotes)
            summary = counts.setdefault(kind, Counter())
            summary["total"] += 1
            summary["blocked"] += int(bool(result["issues"]))
            summary["literal"] += int(result["is_direct"])
            detail = dict(case=f"{language}-{index:02d}", kind=kind,
                          issues=result["issues"], cautions=result["cautions"])
            if args.with_review:
                status = review(args.driver, args.library, question, answer, passages, quotes)
                summary[status["status"]] += 1
                detail.update(status=status["status"], reasons=status["reasons"])
            if args.details:
                print(json.dumps(detail, ensure_ascii=False))
        print(json.dumps(dict(language=language, counts=counts), sort_keys=True))


if __name__ == "__main__":
    main()
