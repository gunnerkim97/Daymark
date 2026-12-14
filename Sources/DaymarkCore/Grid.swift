import Foundation

public struct WidgetGrid: Sendable {
    public let columns: Int
    public let gap: Double
    public let unit: Double
    public let rows: [[Slot]]
    public struct Slot: Sendable, Identifiable {
        public let index: Int
        public var span: Int
        public var id: Int { index }
    }

    /// Place in the user's reading order. A wide tile takes two columns.
    /// Distribute spare cells at row ends without changing the order.
    public init(width: Double, spans: [Int], gap: Double = 16, expandLast: Bool = false) {
        let columns = max(1, min(4, Int((max(0, width) + gap) / (270 + gap))))
        self.columns = columns
        self.gap = gap
        self.unit = max(0, (width - Double(columns - 1) * gap) / Double(columns))
        var rows = [[Slot]]()
        var row = [Slot]()
        var used = 0
        for (index, wanted) in spans.enumerated() {
            let span = min(columns, max(1, wanted))
            if used + span > columns {
                if used < columns { row[row.count - 1].span += columns - used }
                rows.append(row)
                row = []
                used = 0
            }
            row.append(Slot(index: index, span: span))
            used += span
        }
        if !row.isEmpty {
            if expandLast && row.count == 1 {
                row[0].span = columns
            } else if columns - used <= row.count {
                for i in 0..<(columns - used) { row[i].span += 1 }
            }
            rows.append(row)
        }
        self.rows = rows
    }

    public func width(for slot: Slot) -> Double {
        Double(slot.span) * unit + Double(slot.span - 1) * gap
    }
}
