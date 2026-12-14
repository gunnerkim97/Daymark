import AppKit
import DaymarkCore
import PDFKit

/// A native vector document. Paper and the on-screen proof use exactly
/// the same bytes. A print job never consults the live workspace.
struct PaperDocument {
    enum Size: String, CaseIterable {
        case a4 = "A4", letter = "US Letter"
        var points: CGSize {
            self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792)
        }
    }
    struct Page {
        let day: PaperPlan.Day
        let entries: ArraySlice<PaperPlan.Entry>
        let continued: Bool
        let hasMore: Bool
    }
    struct Style: Equatable {
        var stock = Size.a4
        var grayscale = false
        var grid = false
    }
    let style: Style
    let pages: [Page]
    let bytes: Data

    init(plan: PaperPlan, style: Style) throws {
        self.style = style
        let dimensions = style.stock.points
        var pages = [Page]()
        for day in plan.days {
            var start = 0
            repeat {
                let capacity = start == 0 ? (style.stock == .a4 ? 10 : 9) : (style.stock == .a4 ? 17 : 15)
                let end = min(start + capacity, day.agenda.count)
                pages.append(Page(day: day, entries: day.agenda[start..<end],
                                  continued: start > 0, hasMore: end < day.agenda.count))
                start = end
            } while start < day.agenda.count
        }
        guard !pages.isEmpty, pages.count <= 200 else {
            throw DaymarkError("Choose a shorter date range or fewer tasks. A plan can contain up to 200 pages.")
        }
        self.pages = pages
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: dimensions)
        let info = [kCGPDFContextCreator: "Daymark", kCGPDFContextTitle: "Daily plan"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, info) else {
            throw DaymarkError("Could not create the PDF.")
        }
        let painter = PaperPainter(style: style)
        for (index, page) in pages.enumerated() {
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: 0, y: dimensions.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            painter.draw(page, position: index + 1, total: pages.count)
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        bytes = data as Data
    }

    func preview(_ index: Int, scale: CGFloat) -> NSImage? {
        guard pages.indices.contains(index), let pdf = PDFDocument(data: bytes),
              let page = pdf.page(at: index) else { return nil }
        let size = style.stock.points
        let requested = NSSize(width: size.width * scale, height: size.height * scale)
        return withExtendedLifetime(pdf) { page.thumbnail(of: requested, for: .mediaBox) }
    }
}

private struct PaperPainter {
    let style: PaperDocument.Style
    let ink = NSColor(srgbRed: 0.105, green: 0.134, blue: 0.193, alpha: 1)
    let slate = NSColor(srgbRed: 0.305, green: 0.355, blue: 0.443, alpha: 1)
    let rule = NSColor(srgbRed: 0.795, green: 0.823, blue: 0.874, alpha: 1)
    private var accent: NSColor { style.grayscale ? ink : NSColor(srgbRed: 0.16, green: 0.29, blue: 0.75, alpha: 1) }
    private var tint: NSColor {
        style.grayscale ? NSColor(white: 0.955, alpha: 1) : NSColor(srgbRed: 0.935, green: 0.955, blue: 1, alpha: 1)
    }
    private var w: CGFloat { style.stock.points.width }
    private var h: CGFloat { style.stock.points.height }
    private let x: CGFloat = 40
    private var span: CGFloat { w - 2 * x }

    func draw(_ page: PaperDocument.Page, position: Int, total: Int) {
        let day = page.day
        rect(.init(origin: .zero, size: style.stock.points), .white)
        mark(at: CGPoint(x: x, y: 36))
        text("DAYMARK", x + 25, 39, 92, 10, .semibold, accent, tracking: 1.25)
        let pageTag = page.continued ? "DAILY PLAN   /   CONTINUED" : "DAILY PLAN"
        text(pageTag, w - x - 200, 39, 200, 9, .semibold, slate, alignment: .right, tracking: 1.1)
        text(day.id.formatted(.dateTime.weekday(.wide)), x, 65, span * 0.62, 31, .bold, ink)
        text(day.id.formatted(.dateTime.month(.wide).day().year()), x + span * 0.54, 80, span * 0.46,
             14, .medium, slate, alignment: .right)
        line(x, 114, w - x, 114, ink, width: 1)
        var y: CGFloat = 132
        if !page.continued {
            rect(NSRect(x: x, y: y, width: span, height: 60), tint, radius: 8)
            text("INTENTION", x + 14, y + 10, span - 30, 8.5, .bold, accent, tracking: 1.0)
            if !day.intention.isEmpty {
                text(day.intention, x + 14, y + 25, span - 28, 11.5, .medium, ink, lines: 2)
            } else {
                line(x + 14, y + 43, w - x - 14, y + 43)
            }
            y += 79
            heading("Priorities", right: "Choose up to three", y: y)
            y += 26
            for index in 0..<3 {
                let entry = day.priorities.indices.contains(index) ? day.priorities[index] : nil
                rect(NSRect(x: x, y: y + 3, width: 18, height: 18), tint, radius: 6)
                text("\(index + 1)", x, y + 6, 18, 9.5, .semibold, accent, alignment: .center)
                if let entry {
                    text(entry.title, x + 28, y + 4, span - 54, 11.5, .medium, entry.completed ? slate : ink)
                }
                box(w - x - 14, y + 5, checked: entry?.completed == true)
                line(x + 28, y + 23, w - x - 24, y + 23)
                y += 28
            }
            y += 16
        }
        let duration = day.minutes == 0 ? "" : Display.minutes(day.minutes) + " planned"
        heading(page.continued ? "Schedule continued" : "Schedule", right: duration, y: y)
        y += 25
        let minimum = page.continued ? 0 : 5
        for row in 0..<max(page.entries.count, minimum) {
            if row < page.entries.count {
                entry(page.entries[page.entries.startIndex + row], y: y)
            } else { box(x + 66, y + 8, checked: false) }
            line(x, y + 29, w - x, y + 29)
            y += 33
        }
        y += 15
        if page.hasMore {
            text("Schedule continues on page \(position + 1)", x, y, span, 10.5, .medium, slate)
            y += 20
        }
        let end = h - 71
        if end - y >= 46 {
            heading("Notes", right: "", y: y)
            y += 21
            if style.grid {
                while y + 13 <= end {
                    y += 13
                    var column = x
                    while column < w - x {
                        rect(NSRect(x: column, y: y, width: 1.2, height: 1.2), rule, radius: 0.6)
                        column += 13
                    }
                }
            } else {
                while y + 23 <= end {
                    y += 23
                    line(x, y, w - x, y)
                }
            }
        }
        line(x, h - 53, w - x, h - 53, ink, width: 0.8)
        text(day.id.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()),
             x, h - 42, span / 2, 9.5, .medium, slate)
        text("\(position)  /  \(total)", w - x - 100, h - 42, 100, 9.5, .semibold, slate, alignment: .right)
    }

    private func entry(_ entry: PaperPlan.Entry, y: CGFloat) {
        let stamp = entry.minute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        let dateLabel = stamp ?? (entry.planned ? "Any time" : "Due")
        text(dateLabel, x, y + 8, 57, stamp == nil ? 10 : 11.5, .semibold, stamp == nil ? slate : accent)
        box(x + 66, y + 8, checked: entry.completed)
        var trailing = w - x
        if entry.planned {
            text(Display.minutes(entry.duration), trailing - 58, y + 9, 58, 10, .medium, slate, alignment: .right)
            trailing -= 61
        }
        if entry.due && entry.planned {
            rect(NSRect(x: trailing - 31, y: y + 6, width: 31, height: 17), tint, radius: 4)
            text("Due", trailing - 31, y + 9, 31, 9, .semibold, accent, alignment: .center)
            trailing -= 38
        }
        text(entry.title, x + 89, y + 8, trailing - x - 90, 11, .regular, entry.completed ? slate : ink)
    }

    private func mark(at point: CGPoint) {
        rect(NSRect(origin: point, size: NSSize(width: 18, height: 18)), accent, radius: 5)
        rect(NSRect(x: point.x + 9.6, y: point.y + 3, width: 5, height: 5), .white, radius: 2.5)
        for offset: CGFloat in [10, 13] {
            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: point.x + 3, y: point.y + offset))
            wave.curve(to: NSPoint(x: point.x + 15, y: point.y + offset),
                       controlPoint1: NSPoint(x: point.x + 7, y: point.y + offset - 3.4),
                       controlPoint2: NSPoint(x: point.x + 11, y: point.y + offset + 3.4))
            wave.lineWidth = 1
            NSColor.white.setStroke()
            wave.stroke()
        }
    }
    private func heading(_ label: String, right: String, y: CGFloat) {
        text(label, x, y, span / 2, 14, .semibold, ink)
        text(right, x + span / 2, y + 3, span / 2, 10, .medium, slate, alignment: .right)
    }
    private func box(_ x: CGFloat, _ y: CGFloat, checked: Bool) {
        let shape = NSBezierPath(roundedRect: .init(x: x, y: y, width: 12, height: 12), xRadius: 3, yRadius: 3)
        color(slate).setStroke()
        shape.lineWidth = 0.85
        shape.stroke()
        if checked {
            line(x + 2, y + 6, x + 5, y + 9, accent, width: 1.4)
            line(x + 5, y + 9, x + 10, y + 3, accent, width: 1.4)
        }
    }
    private func color(_ value: NSColor) -> NSColor {
        guard style.grayscale, let mono = value.usingColorSpace(.genericGray) else { return value }
        return mono
    }
    private func line(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                      _ tone: NSColor? = nil, width: CGFloat = 0.6) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: y))
        path.line(to: NSPoint(x: x2, y: y2))
        path.lineWidth = width
        color(tone ?? rule).setStroke()
        path.stroke()
    }
    private func rect(_ frame: NSRect, _ tone: NSColor, radius: CGFloat = 0) {
        color(tone).setFill()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
    }
    private func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
                      _ weight: NSFont.Weight, _ tone: NSColor, alignment: NSTextAlignment = .left,
                      tracking: CGFloat = 0, lines: Int = 1) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = lines > 1 ? .byWordWrapping : .byTruncatingTail
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        (value as NSString).draw(with: CGRect(x: x, y: y, width: width, height: size * 1.35 * CGFloat(lines)),
                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: font, .foregroundColor: color(tone),
                                              .paragraphStyle: style, .kern: tracking])
    }
}
