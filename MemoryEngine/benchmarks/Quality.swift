// Small, inspectable retrieval benchmark. Each item supplies one source,
// one direct probe and one independently worded information need. This
// tests retrieval of the labeled row, never the truth of the source.
import DaymarkCore
import Foundation

private struct Item {
    let source: String
    let query: String
    let paraphrase: String

    init(_ source: String, _ query: String, _ paraphrase: String) {
        self.source = source
        self.query = query
        self.paraphrase = paraphrase
    }
}

private let english = [
    Item("The first print test reflected bright light. The editor selected cotton paper for the next proof.",
         "cotton paper", "Which material did we choose to reduce glare on the pages?"),
    Item("Technical review approved SQLite with write-ahead logging for offline access.",
         "SQLite", "Where is data stored when the device loses its network connection?"),
    Item("The ferry operator only accepts cash for the final crossing.",
         "ferry operator", "What payment method works on the last boat?"),
    Item("The coordinator moved the interview to Thursday morning because the journalist was ill.",
         "journalist", "When is the postponed conversation with the reporter?"),
    Item("A stale file path caused the nightly backup to fail. Relinking the archive fixed the problem.",
         "backup fail", "Why did the overnight copy stop working?"),
    Item("The field kit must include spare batteries for the camera and the audio recorder.",
         "spare batteries", "What should we carry in case the recording equipment loses power?"),
    Item("Use the accessible entrance along the south wall when the elevator is out of service.",
         "south wall", "How can wheelchair users enter while the lift is broken?"),
    Item("The exhibit opens on Saturday at noon. Volunteers should arrive an hour early for setup.",
         "volunteers setup", "When must helpers arrive before the museum event begins?"),
    Item("The team rejected the cloud transcription service because the recordings contained private names.",
         "cloud transcription", "Why was sending the interviews to an external speech provider ruled out?"),
    Item("The client prefers the weekly status report in a short email with three bullets.",
         "weekly status", "How should we communicate progress to the customer?"),
    Item("The financial controller approved reimbursement for taxi receipts up to forty dollars.",
         "taxi receipts", "How much can I claim back for a cab ride?"),
    Item("The publisher requires an ISBN before the book can enter distribution.",
         "ISBN", "Which identifier is mandatory to ship the new volume to stores?"),
    Item("Please remove the narrator's phone number from the public transcript before sharing it.",
         "phone number", "Which contact detail must be redacted in the published interview?"),
    Item("The research review combined repeated comments by participant to avoid counting one speaker twice.",
         "counting speaker", "How did the analysis prevent duplicate respondents?"),
    Item("The lab stores frozen samples in a locked freezer on the second floor.",
         "locked freezer", "Where do we keep specimens below zero?"),
    Item("The maintenance technician found a leak in the supply pipe under the kitchen sink.",
         "kitchen sink", "What caused water to collect beneath the faucet?"),
    Item("The illustrator delivered vector artwork so the poster can be enlarged without losing sharpness.",
         "vector artwork", "Why will scaling up the image preserve the crisp edges?"),
    Item("The manager asked for an extra proofreader to check the Korean subtitles before release.",
         "Korean subtitles", "Who should review the translated captions?"),
    Item("The archive uses a checksum to detect damage to a file during transfer.",
         "checksum", "How do we verify a copied document is intact?"),
    Item("The planning session reserves ninety minutes for a quiet drafting block before lunch.",
         "quiet drafting", "How long can I write without interruptions this morning?"),
    Item("Designers removed the background music because the speaker's voice was difficult to hear.",
         "background music", "What improvement made the narration easier to understand?"),
    Item("The bookshop will stock a maximum of twenty signed copies during the launch.",
         "signed copies", "How many autographed books can the store take?"),
    Item("Two agents attempted to edit the same configuration file at once. We now assign exclusive ownership.",
         "exclusive ownership", "What prevented parallel workers from overwriting each other's settings?"),
    Item("The rehearsal ran twelve minutes late. The producer cut the final question period in half.",
         "rehearsal late", "Which segment was shortened to recover time in the performance?")
]

// Additional cases fixed before choosing a ranking change. Keep these
// separate from development scores when reporting the final configuration.
private let heldOut = [
    Item("Ren asked us to keep the second Tuesday available for the editorial retrospective.",
         "editorial retrospective", "Which day did Ren set aside for discussing the last issue?"),
    Item("The team moved build artifacts to an internal mirror after the package registry outage.",
         "registry outage", "Where can we find compiled packages when the registry is unavailable?"),
    Item("The grant budget covers rail travel but excludes overnight lodging.",
         "rail travel", "Will the grant cover a hotel stay?"),
    Item("The speaker canceled the opening keynote after a flight delay.",
         "opening keynote", "Why was the first talk removed from the schedule?"),
    Item("Studio members should borrow the color calibration device from Mika.",
         "calibration device", "Who has the monitor calibration equipment?"),
    Item("Media interviews can be recorded only after every guest gives written consent.",
         "written consent", "Do we need permission to tape the interviews?"),
    Item("The November release dropped support for the legacy file format.",
         "legacy file", "When did we stop opening the old document type?"),
    Item("The vendor agreed to send ten replacement chairs before the opening night.",
         "replacement chairs", "What did the vendor promise to deliver ahead of the premiere?"),
    Item("A West Coast customer prefers appointments in the early afternoon due to the time difference.",
         "West Coast", "What time of day works for the California client?"),
    Item("We left the audit trail enabled because support staff use it to investigate accidental changes.",
         "audit trail", "Why are edits logged for the help desk?"),
    Item("The trial batch of ceramic cups cracked during shipping due to inadequate padding.",
         "ceramic cups", "What caused the mugs to break in transit?"),
    Item("Accounting needs the signed expense sheet by the last business day of each month.",
         "expense sheet", "When should I submit my signed expenses to accounting?"),
    Item("The exhibition guide must use high contrast and a minimum type size of fourteen points.",
         "minimum type", "How large should the text be in the exhibition guide?"),
    Item("Pat requested plain text instead of PDF attachments for screen reader access.",
         "Pat requested", "Which format does Pat prefer for accessible documents?"),
    Item("During the archive migration, duplicate photos were detected by comparing their original checksums.",
         "duplicate photos", "How did the migration identify identical images?"),
    Item("Workshop registration closes once thirty participants have signed up.",
         "workshop registration", "How many people can attend the workshop?"),
    Item("The field team found an alternate hiking trail around the damaged bridge.",
         "damaged bridge", "What detour did the crew take on foot?"),
    Item("Unused tickets must be returned to the box office to receive a refund.",
         "unused tickets", "How can I get money back if I miss the performance?"),
    Item("The mailing list uses double opt-in to prevent additions without permission.",
         "mailing list", "Why do newsletter subscribers need to confirm their address?"),
    Item("The next planning cycle starts with a review of unresolved accessibility reports.",
         "planning cycle", "Which accessibility work should we revisit first?"),
    Item("A local printer can deliver proof copies within three days of receiving the final artwork.",
         "proof copies", "How long will it take the printer to produce the samples?"),
    Item("The shared calendar shows a rehearsal on Friday with the lighting crew.",
         "lighting crew", "When do technicians practice the stage cues?"),
    Item("Editors must include the corrected photo credit in any subsequent printing.",
         "photo credit", "Who needs to update the photographer attribution in the next edition?"),
    Item("The contractor stored spare keys in a locked cabinet near the service desk.",
         "spare keys", "Where is the extra set of keys kept?")
]

private let korean = [
    Item("연락처가 포함된 원본 녹음은 외부 서비스에 보내지 않습니다.", "녹음", "원본 녹음은"),
    Item("사진 촬영 일정을 목요일 오전으로 변경했습니다.", "목요일", "촬영 일정"),
    Item("오프라인 열람을 위해 기기에 자료를 저장했습니다.", "오프라인", "자료 저장"),
    Item("인터뷰 원고에서 전화번호를 삭제했습니다.", "전화번호", "원고 전화번호"),
    Item("새 인쇄물의 종이는 빛 반사가 적은 재질을 골랐습니다.", "인쇄물", "종이 반사"),
    Item("예산 회의에서 교통비와 숙박비 한도를 정했습니다.", "숙박비", "예산 한도"),
    Item("작업자가 동시에 같은 문서를 수정해서 충돌이 발생했습니다.", "충돌", "문서 수정"),
    Item("서점에 보낼 서명본을 스무 권 준비했습니다.", "서명본", "서점 준비")
]

private struct Results {
    var found = 0
    var top1 = 0
    var top3 = 0
    var top10 = 0
    var reciprocal = 0.0
    var missing = [Int]()
    var times = [Double]()
    mutating func measure(expected: Int, _ work: () throws -> [Int]) rethrows {
        let start = DispatchTime.now().uptimeNanoseconds
        let ranked = try work()
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        if !ranked.isEmpty { found += 1 }
        if ranked.first == expected { top1 += 1 } else { missing.append(expected) }
        if ranked.prefix(3).contains(expected) { top3 += 1 }
        if let r = ranked.prefix(10).firstIndex(of: expected) {
            top10 += 1
            reciprocal += 1.0 / Double(r + 1)
        }
    }
    var result: [String: Any] {
        ["any_hit": found, "top1_correct": top1, "top3_contains": top3, "top10_contains": top10,
         "missed_at_1": missing, "mrr_at_10": reciprocal / Double(times.count), "latency": timing(times)]
    }
}

func evaluateQuality(_ engine: Engine, useHoldout: Bool) throws -> [String: Any] {
    var combined = [String: Any]()
    for (language, examples) in [("English", english), ("EnglishHoldout", heldOut), ("Korean", korean)] {
        if !useHoldout && language == "EnglishHoldout" { continue }
        try engine.call("reset")
        var notes = [Note]()
        var rows = [SampleEdge]()
        for (index, item) in examples.enumerated() {
            let body = item.source
            let vectors = language.hasPrefix("English") ? [try engine.vector(body)] : []
            notes.append(Note(title: "Sample \(index)", body: body))
            rows.append(SampleEdge(id: "\(index)", subject: "a\(index)", predicate: "records",
                                   object: "b\(index)", text: body, vectors: vectors))
        }
        try engine.call("apply", rows: rows)
        try engine.call("compact")
        let map = Dictionary(uniqueKeysWithValues: notes.enumerated().map { ($0.element.id, $0.offset) })
        for kind in ["direct", "reworded"] {
            var old = Results(), lexical = Results(), semantic = Results(), fused = Results()
            for (index, item) in examples.enumerated() {
                let q = kind == "direct" ? item.query : item.paraphrase
                try old.measure(expected: index) {
                    let page = try RecallSearch.find(q, notes: notes, limit: 10)
                    return page.items.map { hit in
                        let id = map[hit.citation.noteID]!
                        precondition(notes[id].body.contains(hit.citation.quote))
                        return id
                    }
                }
                func search(_ text: String, vector: [Float]? = nil) throws -> [Int] {
                    let hits = try engine.call("search", query: text, vector: vector, hops: 0, limit: 10).hits ?? []
                    return hits.map { hit in
                        let id = Int(hit.id)!
                        precondition(examples.indices.contains(id))
                        return id
                    }
                }
                try lexical.measure(expected: index) { try search(q) }
                if language.hasPrefix("English") {
                    let v = try engine.vector(q)
                    try semantic.measure(expected: index) { try search("", vector: v) }
                    try fused.measure(expected: index) { try search(q, vector: v) }
                }
            }
            var report: [String: Any] = ["count": examples.count, "RecallSearch": old.result, "BM25": lexical.result]
            if language.hasPrefix("English") {
                report["cosine"] = semantic.result
                report["hybrid"] = fused.result
            }
            combined[language + "_" + kind] = report
        }
    }
    return combined
}
