/// A zero-based column and half-height row in a dashboard grid.
public struct WidgetPosition: Codable, Hashable, Sendable {
    public var column: Int
    public var row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }
}

extension WidgetMosaic {
    public var positions: [Int: WidgetPosition] {
        Dictionary(uniqueKeysWithValues: bands.flatMap(\.tiles).map { ($0.index, $0.position) })
    }

    /// Reserve saved cells before fitting new cards into vacancies. In a manual
    /// layout, spare columns stay empty even when the last card could stretch.
    public init(width: Double, sizes: [WidgetSize], positions: [Int: WidgetPosition], expandLast: Bool = false) {
        guard !positions.isEmpty else {
            self.init(width: width, sizes: sizes, expandLast: expandLast)
            return
        }
        let grid = WidgetGrid(width: width, spans: [], gap: Self.gap)
        var board = Board(columns: grid.columns, count: sizes.count)
        var pending = [Int]()
        for (index, size) in sizes.enumerated() {
            guard let position = positions[index], board.insert(index, size, at: position) else {
                pending.append(index)
                continue
            }
        }
        for index in pending { board.fit(index, sizes[index]) }
        self.init(board: board, unit: grid.unit)
    }

    /// Snap the top-left corner of the dragged card, in grid coordinates.
    public func target(for index: Int, x: Double, y: Double) -> WidgetPosition {
        guard let tile = bands.lazy.flatMap(\.tiles).first(where: { $0.index == index }) else {
            return WidgetPosition(column: 0, row: 0)
        }
        guard x.isFinite, y.isFinite else { return tile.position }
        let column = max(0, min(Double(columns - tile.size.columns), x / (unit + Self.gap)))
        let row = min(Double(lastTargetRow), max(0, y / Self.pitch))
        return WidgetPosition(column: Int(column.rounded()), row: Int(row.rounded()))
    }

    /// Only cards underneath the drop move. Exchange their block with the
    /// source where it fits, preserving the relative positions of smaller cards.
    public func placing(_ index: Int, at position: WidgetPosition) -> WidgetMosaic {
        let tiles = bands.flatMap(\.tiles)
        guard let source = tiles.first(where: { $0.index == index }) else { return self }
        let destination = WidgetPosition(
            column: max(0, min(columns - source.size.columns, position.column)),
            row: min(lastTargetRow, max(0, position.row))
        )
        guard destination != source.position else { return self }

        var board = Board(columns: columns, count: tiles.count)
        guard board.insert(index, source.size, at: destination) else { return self }
        var displaced = [Tile]()
        for tile in tiles where tile.index != index {
            if !board.insert(tile.index, tile.size, at: tile.position) { displaced.append(tile) }
        }
        for tile in displaced {
            let swap = WidgetPosition(column: source.column + tile.column - destination.column,
                                      row: source.row + tile.row - destination.row)
            if board.insert(tile.index, tile.size, at: swap) { continue }
            if board.insert(tile.index, tile.size, at: source.position) { continue }
            board.fit(tile.index, tile.size, near: tile.position)
        }
        return WidgetMosaic(board: board, unit: unit)
    }

    private var lastTargetRow: Int {
        guard let last = bands.last else { return 0 }
        return min(last.start + last.rows + 1, Board.limit(for: bands.reduce(0) { $0 + $1.tiles.count }))
    }

    private init(board: Board, unit: Double) {
        self.columns = board.columns
        self.unit = unit
        self.bands = board.bands
    }

    private struct Board {
        let columns: Int
        let limit: Int
        private var occupied = [Int: Int]() // One bit per column in each occupied half-row.
        private var tiles = [Tile]()
        private var firstRow = [WidgetSize: Int]()

        init(columns: Int, count: Int) {
            self.columns = columns
            self.limit = Self.limit(for: count)
        }

        /// Bound corrupt saved coordinates and repeated moves past the end.
        /// Allow space even if every card is Tall with an equally tall gap.
        static func limit(for count: Int) -> Int { max(256, count * 2 * WidgetSize.tall.rows) }

        mutating func insert(_ index: Int, _ size: WidgetSize, at position: WidgetPosition) -> Bool {
            let span = min(columns, size.columns)
            guard (0...limit).contains(position.row), (0...(columns - span)).contains(position.column) else {
                return false
            }
            let mask = ((1 << span) - 1) << position.column
            let rows = position.row..<(position.row + size.rows)
            guard rows.allSatisfy({ occupied[$0, default: 0] & mask == 0 }) else { return false }
            for row in rows { occupied[row, default: 0] |= mask }
            tiles.append(Tile(index: index, column: position.column, row: position.row, span: span, size: size))
            return true
        }

        /// First-fit in reading order for new cards. For a displaced card
        /// search out from its original row, preferring nearby columns.
        mutating func fit(_ index: Int, _ size: WidgetSize, near origin: WidgetPosition? = nil) {
            var choices = Array(0...max(0, columns - size.columns))
            if let origin { choices.sort { abs($0 - origin.column) < abs($1 - origin.column) } }
            // Cells are only filled, so rejected rows stay full for this size.
            let row = origin?.row ?? firstRow[size, default: 0]
            for distance in 0...limit {
                for column in choices {
                    if insert(index, size, at: WidgetPosition(column: column, row: row + distance)) {
                        if origin == nil { firstRow[size] = row + distance }
                        return
                    }
                    if origin != nil, distance > 0, distance <= row,
                       insert(index, size, at: WidgetPosition(column: column, row: row - distance)) { return }
                }
            }
            assertionFailure("The row limit must leave space for every widget")
        }

        /// Split only where no card crosses the boundary. Keep any leading
        /// empty rows in the following band so its offsets include the gap.
        var bands: [Band] {
            let ordered = tiles.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
            var result = [Band](), current = [Tile]()
            var start = 0, bottom = 0
            for tile in ordered {
                if !current.isEmpty, tile.row >= bottom {
                    result.append(Band(start: start, rows: bottom - start, tiles: current))
                    current = []
                    start = bottom
                }
                current.append(tile)
                bottom = max(bottom, tile.row + tile.size.rows)
            }
            if !current.isEmpty { result.append(Band(start: start, rows: bottom - start, tiles: current)) }
            return result
        }
    }
}

private extension WidgetMosaic.Tile {
    var position: WidgetPosition { WidgetPosition(column: column, row: row) }
}
