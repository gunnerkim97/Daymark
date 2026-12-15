import Foundation

/// One row is half the height of a standard widget, including its share of the gutter.
/// Store these stable keys in layouts, even when a narrow window reduces the column span.
public enum WidgetSize: String, CaseIterable, Sendable, Identifiable {
    case glance, standard, wide, tall, large

    public var id: String { rawValue }
    public var columns: Int { self == .wide || self == .large ? 2 : 1 }
    public var rows: Int {
        switch self {
        case .glance: return 1
        case .standard, .wide: return 2
        case .tall, .large: return 4
        }
    }
    public var height: Double { Double(rows) * WidgetMosaic.pitch - WidgetMosaic.gap }
}

/// Automatic layouts pack cards in reading order. Manual layouts may leave cells
/// empty. Each band can be rendered lazily by the dashboard.
public struct WidgetMosaic: Sendable {
    public struct Tile: Sendable, Identifiable {
        public let index: Int
        public let column: Int
        public let row: Int
        public let span: Int
        public let size: WidgetSize
        public var id: Int { index }
    }

    public struct Band: Sendable, Identifiable {
        public let start: Int
        public let rows: Int
        public let tiles: [Tile]
        public var height: Double { Double(rows) * pitch - gap }
        public var id: Int { start }
    }

    public static let gap = 16.0
    public static let pitch = (271 + gap) / 2
    public let columns: Int
    public let unit: Double
    public let bands: [Band]
    public var height: Double {
        guard let last = bands.last else { return 0 }
        return Double(last.start + last.rows) * Self.pitch - Self.gap
    }
    public func x(_ tile: Tile) -> Double { Double(tile.column) * (unit + Self.gap) }
    public func y(_ tile: Tile) -> Double { Double(tile.row) * Self.pitch }
    public func width(_ tile: Tile) -> Double { Double(tile.span) * (unit + Self.gap) - Self.gap }

    /// A permanent scrollbar takes space inside the grid. Preserve the same
    /// positions and breakpoint as when the same window has fewer cards.
    public func fitting(width: Double) -> WidgetMosaic {
        WidgetMosaic(columns: columns, unit: max(0, (width - Double(columns - 1) * Self.gap) / Double(columns)),
                     bands: bands)
    }

    private init(columns: Int, unit: Double, bands: [Band]) {
        self.columns = columns
        self.unit = unit
        self.bands = bands
    }

    public init(width: Double, sizes: [WidgetSize], expandLast: Bool = false) {
        let grid = WidgetGrid(width: width, spans: sizes.map(\.columns), gap: Self.gap, expandLast: expandLast)
        columns = grid.columns
        unit = grid.unit
        // Preserve existing layouts exactly, including spare cells on the final row.
        if let rows = sizes.first?.rows, sizes.allSatisfy({ $0.rows == rows }) {
            bands = grid.rows.enumerated().map { row, slots in
                var column = 0
                let tiles = slots.map { slot in
                    defer { column += slot.span }
                    return Tile(index: slot.index, column: column, row: row * rows,
                                span: slot.span, size: sizes[slot.index])
                }
                return Band(start: row * rows, rows: rows, tiles: tiles)
            }
            return
        }
        let spans = Self.pack(sizes, columns: grid.columns)
        var levels = Array(repeating: 0, count: columns)
        var start = 0, tiles = [Tile](), result = [Band]()
        for (index, size) in sizes.enumerated() {
            let row = levels.min()!
            let column = levels.firstIndex(of: row)!
            let span = spans[index]
            tiles.append(Tile(index: index, column: column, row: row, span: span, size: size))
            for x in column..<(column + span) { levels[x] += size.rows }
            if index == sizes.count - 1 || levels.allSatisfy({ $0 == levels[0] }) {
                let bottom = levels.max()!
                result.append(Band(start: start, rows: bottom - start, tiles: tiles))
                tiles = []
                start = bottom
            }
        }
        bands = result
    }

    /// Place each card in the leftmost shortest column. Try all widths from
    /// its requested span up to the next occupied column. Two paths reaching
    /// the same relative column heights have identical future options, so
    /// keep only the cheaper one. There are at most four columns, each at
    /// most four half-rows above the lowest. A full-width path always fits.
    private static func pack(_ sizes: [WidgetSize], columns: Int) -> [Int] {
        if columns == 1 { return Array(repeating: 1, count: sizes.count) }
        struct Step {
            let cost: Int
            let previous: Int
            let span: Int
            let levels: [Int]
        }
        var history = [[Step(cost: 0, previous: 0, span: 0, levels: Array(repeating: 0, count: columns))]]
        for size in sizes {
            var next = [Step](), seen = [[Int]: Int]()
            for (parent, step) in history.last!.enumerated() {
                let left = step.levels.firstIndex(of: 0)!
                let available = step.levels[left...].prefix(while: { $0 == 0 }).count
                guard available >= size.columns else { continue }
                for width in size.columns...available {
                    var levels = step.levels
                    for x in left..<(left + width) { levels[x] = size.rows }
                    let base = levels.min()!
                    if base > 0 { for x in levels.indices { levels[x] -= base } }
                    let extra = width - size.columns
                    let cost = step.cost + 10 * extra * size.rows + extra * extra
                    let candidate = Step(cost: cost, previous: parent, span: width, levels: levels)
                    if let index = seen[levels] {
                        if cost < next[index].cost { next[index] = candidate }
                    } else {
                        seen[levels] = next.count
                        next.append(candidate)
                    }
                }
            }
            history.append(next)
        }
        let last = history.last!
        func score(_ path: Step) -> Int {
            let bottom = path.levels.max()!
            let spare = path.levels.reduce(0) { $0 + bottom - $1 }
            return path.cost + 12 * spare
        }
        var best = last.indices.min { score(last[$0]) < score(last[$1]) }!
        var spans = [Int]()
        for layer in history.dropFirst().reversed() {
            spans.append(layer[best].span)
            best = layer[best].previous
        }
        return spans.reversed()
    }
}
