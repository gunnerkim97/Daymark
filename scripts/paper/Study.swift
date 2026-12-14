import AppKit
import DaymarkCore

/// End-to-end synthetic optical study. Every run creates a different page
/// token per sheet. Never load a user file or workspace. For simulated
/// photos the decoder sees JPEG bytes alone. Blank tests use the PDF.
@main struct PaperStudy {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Field.sqlite"))
        let service = PaperReturnService(database: db)
        let titles = [
            "Place accessible signs at the entrance", "안내 데스크 앞 전시 안내문을 최종 검토하기",
            "Read the final caption", "Leave the new copies at the studio",
            String(repeating: "A long title with details at the end / ", count: 12),
            "Close the curtains", "Check the lights", "Inspect transport labels",
            "박물관 안내용 표시하기", "Sweep the floor", "Greet the curator",
            "Place museum lock tags in their designated shelving slots"
        ]
        let tasks = titles.map { WorkItem(title: $0) }
        for task in tasks { try db.storeTask(task) }
        let settings = [(0.0,0.0,0.0), (4.0,0.05,20.0), (-7.0,0.06,50.0), (174.0,0.05,30.0), (9.0,-0.09,70.0)]
        let expected: [PaperScan.Mark] = [.marked, .uncertain, .blank]
        var accepted = 0, rejected = 0, wrong = 0
        for stock in PaperChecklist.Stock.allCases {
            let proof = try service.proof(day: Date(), stock: stock, tasks: tasks)
            let marked = try PaperReturnMarking.marked(proof)
            for height in [750, 980, 1320, 1880] {
                for (angle, skew, shadow) in settings {
                    try autoreleasepool {
                        let jpeg = try photo(marked, height: height, angle: angle, skew: skew, shadow: shadow)
                        let image = try PaperReturnFile.decode(jpeg)
                        let start = ProcessInfo.processInfo.systemUptime
                        guard let scan = try? image.read() else {
                            print(stock, height, angle, "rejected")
                            rejected += 1
                            return
                        }
                        let elapsed = ProcessInfo.processInfo.systemUptime - start
                        let correct = scan.layout == proof.page.layout && scan.boxes.count == tasks.count &&
                            scan.boxes.enumerated().allSatisfy { index, box in box.mark == expected[index % expected.count] }
                        if correct { accepted += 1 } else { wrong += 1 }
                        print(stock, height, angle, correct ? "correct" : "mismatch", String(format: "%.3f s", elapsed))
                    }
                }
            }
        }
        print("Accepted correctly", accepted, "Rejected", rejected, "Wrong", wrong)
        guard wrong == 0, rejected == 0, accepted == 40 else {
            throw DaymarkError("Check the optical results before release.")
        }

        // Every page length gets its own token. Repeated zeroes test
        // whether ring-shaped text can crowd out the four real targets.
        var sparse = tasks
        sparse[0] = WorkItem(title: String(repeating: "00000000 ", count: 12))
        try db.storeTask(sparse[0])
        var blankPages = 0, blankRows = 0
        for stock in PaperChecklist.Stock.allCases {
            for length in 1...PaperReturnLayout.capacity {
                try autoreleasepool {
                    let proof = try service.proof(day: Date(), stock: stock, tasks: Array(sparse.prefix(length)))
                    let pdf = try PaperReturnDocument(proof)
                    let empty = try PaperReturnFile.decode(pdf.bytes).read()
                    guard empty.layout == proof.page.layout, empty.count(.blank) == length else {
                        throw DaymarkError("A blank checklist didn’t match the original.")
                    }
                    blankPages += 1
                    blankRows += length
                }
            }
        }
        print("Verified", blankPages, "blank PDF pages and", blankRows, "empty boxes.")
    }

    private static func photo(_ source: PaperRaster, height: Int, angle: Double, skew: Double, shadow: Double) throws -> Data {
        let width = height * 4 / 5
        let h = Double(height), w = Double(width)
        let ww = Double(source.width), hh = Double(source.height)
        let s = sin(angle * .pi / 180), c = cos(angle * .pi / 180)
        var pixels = [UInt8](repeating: 220, count: width * height)
        // Independently inverse-map a rotated, foreshortened page. Add
        // graded light loss and deterministic pixel noise before encoding.
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / h - w / h * 0.5
                let v = Double(y) / h - 0.5
                let divisor = 1 + skew * 2 * v
                let dx = 1.26 * (c * u + s * v) / divisor
                let dy = 1.26 * (c * v - s * u) / divisor
                let i = Int(dx * hh + ww * 0.5)
                let j = Int(dy * hh + hh * 0.5)
                guard (0..<source.width).contains(i), (0..<source.height).contains(j) else { continue }
                let darken = Double(y) / h * shadow
                let noise = ((x * 997 + y * 173 + x * y) % 13) - 6
                let value = Double(source.pixels[j * source.width + i])
                pixels[y * width + x] = UInt8(clamping: Int((245 - darken) * value / 255) + noise + 3)
            }
        }
        guard let cg = PaperReturnFile.bitmap(pixels, width: width, height: height),
              let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else {
            throw DaymarkError("Couldn’t encode a synthetic page.")
        }
        return jpeg
    }
}
