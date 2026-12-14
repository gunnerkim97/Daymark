#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor enum ProofFixture {
    /// A self-contained pretend rail ticket. It is drawn only for hidden
    /// fixtures, never captured from the screen or sourced from a user file.
    static func ticket(updated: Bool, long: Bool = false) throws -> ProofRaster {
        let width = 840, height = 430
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw DaymarkError("Ticket fixture missing") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let ink = NSColor(srgbRed: 0.11, green: 0.22, blue: 0.23, alpha: 1)
        let sea = NSColor(srgbRed: 0.02, green: 0.37, blue: 0.36, alpha: 1)
        let lead = NSColor(srgbRed: 0.34, green: 0.42, blue: 0.43, alpha: 1)
        let mint = NSColor(srgbRed: 0.87, green: 0.94, blue: 0.90, alpha: 1)
        let orange = NSColor(srgbRed: 0.95, green: 0.52, blue: 0.30, alpha: 1)
        func label(_ text: String, _ x: Int, _ y: Int, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium) {
            let font = NSFont.systemFont(ofSize: size, weight: weight)
            let top = CGFloat(height - y) - font.boundingRectForFont.height
            (text as NSString).draw(at: NSPoint(x: CGFloat(x), y: top), withAttributes: [.font: font, .foregroundColor: color])
        }
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ r: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: height - y - h, width: w, height: h), xRadius: r, yRadius: r).fill()
        }
        fill(0, 0, 840, 430, 0, mint)
        fill(34, 28, 772, 374, 24, .white)
        fill(34, 28, 772, 88, 24, sea)
        fill(34, 76, 772, 40, 0, sea)
        fill(68, 53, 36, 36, 18, orange)
        fill(73, 65, 26, 4, 2, .white)
        fill(73, 73, 26, 4, 2, .white)
        label("Coast Rail", 119, 48, 27, .white, .semibold)
        label(long ? "편도 승차권" : "ONE WAY", 661, 56, 17, .white, .semibold)
        label(long ? "서울" : "Seoul", 72, 135, 36, ink, .semibold)
        label(long ? "강릉" : "Gangneung", 566, 135, 36, ink, .semibold)
        label("08:30", 73, 190, 24, lead)
        label("10:28", 568, 190, 24, lead)
        fill(238, 170, 268, 3, 1, mint)
        for x in [238, 497] { fill(x, 164, 14, 14, 7, sea) }
        label("1 h 58 min", 328, 180, 17, lead)
        fill(68, 253, 707, 2, 0, mint)
        label(long ? "탑승일" : "Departure date", 72, 274, 18, lead)
        label(long ? (updated ? "1월 16일 금요일" : "1월 16일 금…") : updated ? "Friday, 16 January" : "Friday, 16 Jan…", 72, 305, 24, ink, .semibold)
        label(long ? "좌석" : "Seat", 356, 274, 18, lead)
        label("8A", 356, 305, 24, ink, .semibold)
        fill(552, 293, 220, 62, 16, sea)
        label(long ? "승차권 보기" : "View ticket", 600, 303, 22, .white, .semibold)
        NSGraphicsContext.restoreGraphicsState()
        guard let output = bitmap.cgImage else { throw DaymarkError("Could not draw ticket") }
        return try ProofRaster(bitmap: output)
    }

    @discardableResult
    static func install(_ model: Workspace, long: Bool = false) throws -> VisualProof {
        guard model.isPreview else { throw DaymarkError("Use only a hidden test workspace.") }
        let source = try ticket(updated: false, long: long)
        let proof = VisualProof(title: long ? "강릉행 열차 예매 완료 화면과 승차권 표시 미리보기" : "Coast Rail ticket",
                                locale: long ? "ko-KR" : "en-GB", appearance: .light,
                                original: source.version(name: "Original", scale: 1))
        let item = WorkItem(title: "Show the complete date on tickets")
        try model.db.storeTask(item)
        let issue = VisualProof.Issue(title: long ? "날짜 표시가 잘려 탑승하는 날의 요일과 월을 읽기 어려워요" : "Departure date is clipped",
                                      expected: "Keep the weekday, day and full month visible on one line.", version: proof.original.id,
                                      region: .init(x: 62, y: 300, width: 245, height: 57), taskID: item.id)
        let pin = VisualProof.Issue(title: "Align the station names", expected: "Set both labels on the same baseline.",
                                    version: proof.original.id, region: .init(x: 551, y: 131, width: 235, height: 63))
        let first = try proof.adding(issue).adding(pin)
        let service = ProofService(database: model.db)
        try service.replace(nil, with: first, image: source.image)
        let revision = try ticket(updated: true, long: long)
        let second = try first.revising(revision.version(name: "Revision 2", scale: 1), locale: proof.locale, appearance: .light)
        let next = VisualProof.Issue(title: "Center the button label", expected: "Use equal space on both sides.",
                                     version: second.current.id, region: .init(x: 557, y: 299, width: 210, height: 51))
        let after = try second.adding(next).reviewing(pin.id, verdict: .accepted, note: "Both names line up.")
        try service.replace(first, with: after, image: revision.image)
        model.reload()
        return after
    }
    static func pane(_ name: String, model: Workspace) -> (AnyView, CGSize)? {
        if name == "proofWidget" { return (AnyView(WidgetCard(module: BoardItem(.proofs))), NSSize(width: 292, height: 270)) }
        if name == "proofNew" { return (AnyView(ProofImport { _ in }), .zero) }
        guard let proof = model.items(VisualProof.self).first, let issue = proof.firstIssue else { return nil }
        switch name {
        case "proofMark": return (AnyView(ProofMarker(proof: proof, region: issue.region) { _ in }), .zero)
        case "proofBrief": return (AnyView(ProofBriefSheet(proof: proof, selection: issue.id)), .zero)
        case "proofTask": return (AnyView(ProofTaskChooser(proof: proof, issue: issue)), .zero)
        case "proofImport": return (AnyView(ProofImport(previous: proof, fixture: try? ticket(updated: false)) { _ in }), .zero)
        default: return nil
        }
    }
}
#endif
