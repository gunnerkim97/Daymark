import AppKit
import DaymarkCore
import PDFKit

/// One vector PDF. Print, save and preview all use these same immutable bytes.
struct PaperReturnDocument: Sendable {
    let proof: PaperReturnProof
    let bytes: Data

    static func offset(_ stock: PaperChecklist.Stock) -> CGPoint {
        let size = stock.points
        let block = PaperReturnLayout.block
        return CGPoint(x: (size.width - block.width) / 2, y: (size.height - block.height) / 2)
    }

    init(_ proof: PaperReturnProof) throws {
        self.proof = proof
        let output = NSMutableData()
        var bounds = CGRect(origin: .zero, size: proof.page.stock.points)
        let metadata = [kCGPDFContextCreator: "Daymark", kCGPDFContextTitle: "Field checklist"] as CFDictionary
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &bounds, metadata) else {
            throw DaymarkError("Couldn’t prepare a PDF for this page.")
        }
        let offset = Self.offset(proof.page.stock)
        context.beginPDFPage(nil)
        context.saveGState()
        context.translateBy(x: offset.x, y: bounds.height - offset.y)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        ChecklistPainter(pdf: context).draw(proof)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
        context.endPDFPage()
        context.closePDF()
        bytes = output as Data
    }

    @MainActor func thumbnail() -> NSImage? {
        guard let document = PDFDocument(data: bytes), let page = document.page(at: 0) else { return nil }
        let size = proof.page.stock.points
        return withExtendedLifetime(document) {
            page.thumbnail(of: NSSize(width: size.width * 1.6, height: size.height * 1.6), for: .mediaBox)
        }
    }
}

private struct ChecklistPainter {
    let pdf: CGContext
    let ink = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.18, alpha: 1)
    let slate = NSColor(srgbRed: 0.30, green: 0.36, blue: 0.44, alpha: 1)
    let accent = NSColor(srgbRed: 0.02, green: 0.34, blue: 0.33, alpha: 1)

    func draw(_ proof: PaperReturnProof) {
        let page = proof.page, layout = page.layout
        for center in PaperReturnLayout.points {
            for (ring, side) in PaperReturnLayout.rings.enumerated() {
                pdf.setFillColor(gray: ring == 1 ? 1 : 0.02, alpha: 1)
                pdf.fill(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
            }
        }
        label("DAYMARK", 24, -5, 109, 9, .bold, accent)
        label("PAPER RETURN", 335, -5, 149, 9, .medium, slate, trailing: true)
        label(page.day.formatted(.dateTime.weekday(.wide).month(.wide).day()), 11, 30, 277, 22, .semibold, ink)
        label(page.day.formatted(.dateTime.year()) + "   /   " + (layout.count == 1 ? "1 task" : "\(layout.count) tasks"),
              12, 64, 235, 11, .medium, slate)
        code(layout.headerBits, rect: PaperReturnLayout.header, columns: PaperReturnLayout.columns)
        label(page.label, 300, 65, 198, 10, .medium, slate, trailing: true, mono: true)
        line(90, dark: true)
        label("Mark completed tasks with a dark pen. Keep all four corner squares visible when scanning.",
              12, 99, 485, 10, .regular, slate)
        for index in 0..<PaperReturnLayout.capacity {
            let bounds = PaperReturnLayout.box(index)
            if index < layout.count {
                pdf.setStrokeColor(gray: 0.05, alpha: 1)
                pdf.stroke(bounds, width: 1.5)
                label(String(format: "%02d", index + 1), 51, bounds.midY - 6, 20, 10, .medium, slate, trailing: true, mono: true)
                title(proof.titles[index], center: bounds.midY)
                code(layout.stampBits(index), rect: PaperReturnLayout.stamp(index), columns: 6)
            } else if index == layout.count {
                label("Notes", 12, bounds.midY - 7, 145, 11, .medium, slate)
            }
            line(bounds.midY + 21.5, dark: index + 1 == layout.count)
        }
        label("Scan the whole page in Paper return. Notes stay on paper.", 12, 649, 330, 10, .medium, slate)
        label(page.label, 357, 649, 140, 10, .semibold, ink, trailing: true, mono: true)
    }

    private func code(_ bits: [Bool], rect: CGRect, columns: Int) {
        let cell = PaperReturnLayout.pitch
        pdf.setFillColor(gray: 0.02, alpha: 1)
        for i in bits.indices where bits[i] {
            pdf.fill(CGRect(x: rect.minX + Double(i % columns) * cell, y: rect.minY + Double(i / columns) * cell,
                            width: cell, height: cell))
        }
    }

    private func line(_ y: CGFloat, dark: Bool = false) {
        pdf.setStrokeColor(gray: dark ? 0.42 : 0.82, alpha: 1)
        pdf.setLineWidth(dark ? 0.85 : 0.5)
        pdf.move(to: CGPoint(x: 12, y: y))
        pdf.addLine(to: CGPoint(x: 497, y: y))
        pdf.strokePath()
    }

    private func title(_ value: String, center: CGFloat) {
        let font = NSFont.systemFont(ofSize: 12.3, weight: .medium)
        let firstLine = (value as NSString).size(withAttributes: [.font: font]).width <= 382
        let height: CGFloat = firstLine ? 17 : 33
        let box = CGRect(x: 82, y: center - height / 2, width: 382, height: height)
        pdf.saveGState()
        pdf.clip(to: box)
        (value as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: font, .foregroundColor: ink])
        pdf.restoreGState()
    }

    private func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                       _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor,
                       trailing: Bool = false, mono: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = trailing ? .right : .left
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        (text as NSString).draw(in: CGRect(x: x, y: y, width: width, height: size * 1.6),
                                 withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }
}
