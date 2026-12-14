import Foundation

/// Upright grayscale pixels, row-major, top left first. Bound both memory
/// and work before classification. No scanned image is a workspace record.
public struct PaperRaster: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) throws {
        guard (350...2400).contains(width), (350...2400).contains(height),
              max(width, height) >= 510, pixels.count == width * height else {
            throw DaymarkError("Use a clearer scan of the whole sheet. Include all four target squares.")
        }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Bound the set of possible targets before trying orientations. Printed
    /// rings make connected dark components with a dark dot inside a white
    /// channel. The full geometric and checksum tests still run afterwards.
    func targets() throws -> [CGPoint] {
        let step = max(1, pixels.count / 16_383)
        let sample = stride(from: 0, to: pixels.count, by: step).map { pixels[$0] }.sorted()
        let limit = UInt8(max(55, Int(sample[sample.count * 4 / 5]) * 61 / 100))
        let largest = min(152, max(width, height) / 11)
        // At full scale the 22 pt ring covers about 1/1,700 of
        // the raster. Reject small glyphs such as slashed zeroes
        // before reaching the bounded candidate set. This leaves
        // room for a page occupying a quarter of the photograph.
        let smallestRing = pixels.count / 8_400
        var results = [CGPoint]()
        var image = pixels
        var open = [Int]()
        for start in image.indices {
            if start % 65536 == 0 { try Task.checkCancellation() }
            guard image[start] < limit else { continue }
            open.removeAll(keepingCapacity: true)
            open.append(start)
            image[start] = 255
            var left = width, right = 0, top = height, bottom = 0, area = 0
            while let index = open.popLast() {
                if area % 65536 == 0 { try Task.checkCancellation() }
                let x = index % width, y = index / width
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                area += 1
                if x > 0, image[index - 1] < limit { open.append(index - 1); image[index - 1] = 255 }
                if x + 1 < width, image[index + 1] < limit { open.append(index + 1); image[index + 1] = 255 }
                if y > 0, image[index - width] < limit { open.append(index - width); image[index - width] = 255 }
                if y + 1 < height, image[index + width] < limit { open.append(index + width); image[index + width] = 255 }
            }
            let w = right - left + 1, h = bottom - top + 1
            guard area >= smallestRing, min(w, h) >= 11, max(w, h) <= largest, min(w, h) * 2 >= max(w, h),
                  (20...78).contains(area * 100 / (w * h)) else { continue }
            let x = (left + right) / 2, y = (top + bottom) / 2
            guard pixels[y * width + x] < limit else { continue }
            // A small white moat separates the central dot from the ring.
            var axes = 0
            for (offset, radius) in [(1,w), (-1,w), (width,h), (-width,h)] {
                var white = false
                for delta in 1...(radius / 2 - 1) {
                    let index = y * width + x + delta * offset
                    if pixels[index] > limit { white = true }
                    else if white { axes += 1; break }
                }
            }
            guard axes == 4 else { continue }
            results.append(CGPoint(x: Double(left + right + 1) * 0.5, y: Double(top + bottom + 1) * 0.5))
            if results.count > 16 { return [] }
        }
        return results
    }

    /// Place four approximate taps on the visible target centres in printed
    /// reading order. The user can refine a corner, never bypass validation.
    public func read(corners: [CGPoint]? = nil) throws -> PaperScan {
        if let corners {
            guard let initial = PaperProjection(corners, width: width, height: height) else { throw Self.unreadable }
            if let scan = check(initial) { return scan }
            // The Mac shows the whole page at once. A tap can easily be
            // a couple of display pixels away from a tiny printed center.
            // Only search inside those four squares and recheck everything.
            let reader = PaperSampler(image: self, geometry: initial)
            let adjusted = PaperReturnLayout.points.compactMap(reader.refine)
            guard let geometry = PaperProjection(adjusted, width: width, height: height),
                  let scan = check(geometry) else { throw Self.unreadable }
            return scan
        }
        let candidates = try targets()
        guard candidates.count >= 4 else { throw Self.unreadable }
        var scan: PaperScan?
        for left in candidates.indices {
            try Task.checkCancellation()
            for right in candidates.indices where left != right {
                let a = candidates[left], b = candidates[right]
                guard hypot(a.x - b.x, a.y - b.y) >= 320 else { continue }
                for lower in candidates.indices where lower != left && lower != right {
                    for last in candidates.indices where last != left && last != right && last != lower {
                        guard let geometry = PaperProjection([a,b,candidates[lower],candidates[last]], width: width, height: height),
                              let result = check(geometry) else { continue }
                        guard scan == nil else { throw DaymarkError("This image contains more than one checklist. Scan just one page.") }
                        scan = result
                    }
                }
            }
        }
        guard let scan else { throw Self.unreadable }
        return scan
    }

    private static let unreadable = DaymarkError("Couldn’t verify this checklist. Include all four targets and the entire code. Use a flat, well-lit page.")

    private func check(_ geometry: PaperProjection) -> PaperScan? {
        let reader = PaperSampler(image: self, geometry: geometry)
        guard PaperReturnLayout.points.allSatisfy(reader.isTarget),
              let layout = reader.layout() else { return nil }
        var boxes = [PaperScan.Box]()
        for slot in 0..<layout.count {
            guard reader.aligned(slot, on: layout), let box = reader.box(slot) else { return nil }
            boxes.append(box)
        }
        return PaperScan(layout: layout, boxes: boxes, corners: geometry.corners)
    }
}

public struct PaperScan: Sendable {
    public enum Mark: String, Sendable {
        case marked = "Marked"
        case uncertain = "Unclear"
        case blank = "Blank"
    }

    public struct Box: Sendable {
        public static let width = 90
        public let mark: Mark
        public let pixels: [UInt8]
    }

    public let layout: PaperReturnLayout
    public let boxes: [Box]
    public let corners: [CGPoint]
    public func count(_ mark: Mark) -> Int { boxes.filter { $0.mark == mark }.count }
}

private struct PaperSampler {
    let image: PaperRaster
    let geometry: PaperProjection

    private func sample(_ x: Double, _ y: Double) -> Int {
        let p = geometry.project(x, y)
        guard p.x >= 0, p.y >= 0, p.x < Double(image.width), p.y < Double(image.height) else { return -1 }
        return Int(image.pixels[Int(p.y) * image.width + Int(p.x)])
    }

    private func average(_ x: Double, _ y: Double) -> Int {
        var total = 0
        for dx in [-0.72, 0, 0.72] {
            for dy in [-0.72, 0, 0.72] {
                let value = sample(x + dx, y + dy)
                guard value >= 0 else { return -1 }
                total += value
            }
        }
        return total / 9
    }

    /// Correlate the center, white channel and black ring against
    /// their printed sizes. Offsets are measured in layout points. Both
    /// scores are means so an all-white or all-black crop cannot win.
    func refine(_ center: CGPoint) -> CGPoint? {
        var best: CGPoint?
        var score = 55
        for dy in -6...6 {
            trial: for dx in -6...6 {
                let x = center.x + Double(dx), y = center.y + Double(dy)
                var dark = 0, light = 0
                for j in -5...5 {
                    for i in -5...5 {
                        let value = sample(x + Double(2 * i), y + Double(2 * j))
                        if value < 0 { continue trial }
                        let radius = max(abs(i), abs(j))
                        if radius < 2 || radius > 3 { dark += value } else { light += value }
                    }
                }
                let contrast = light / 40 - dark / 81
                if contrast > score {
                    score = contrast
                    best = geometry.project(x, y)
                }
            }
        }
        return best
    }

    func isTarget(_ center: CGPoint) -> Bool {
        var dark = [average(center.x, center.y)], light = [Int]()
        for (x, y) in [(1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0)] {
            for distance in [5.0, 13.0] { light.append(average(center.x + x * distance, center.y + y * distance)) }
            dark.append(average(center.x + x * 9, center.y + y * 9))
        }
        return dark.min()! >= 0 && light.min()! > dark.max()! + 45
    }

    private func cells(_ rect: CGRect, columns: Int, count: Int) -> [Int] {
        let pitch = PaperReturnLayout.pitch
        return (0..<count).map { index in
            average(rect.minX + pitch * (Double(index % columns) + 0.5),
                    rect.minY + pitch * (Double(index / columns) + 0.5))
        }
    }

    func layout() -> PaperReturnLayout? {
        let values = cells(PaperReturnLayout.header, columns: PaperReturnLayout.columns, count: 176)
        guard let low = values.min(), low >= 0, let high = values.max(), high - low > 65 else { return nil }
        let middle = (low + high) / 2
        return PaperReturnLayout.decode(values.map { $0 < middle })
    }

    func aligned(_ slot: Int, on layout: PaperReturnLayout) -> Bool {
        let values = cells(PaperReturnLayout.stamp(slot), columns: 6, count: 12)
        let expected = layout.stampBits(slot)
        let dark = values.indices.filter { expected[$0] }.map { values[$0] }
        let light = values.indices.filter { !expected[$0] }.map { values[$0] }
        return dark.min()! >= 0 && light.min()! > dark.max()! + 40
    }

    /// Normalize against adjacent paper on four sides and require four
    /// distinct printed edges. The original pixels, including those edges,
    /// are retained in memory so the person can compare every suggestion.
    func box(_ slot: Int) -> PaperScan.Box? {
        let bounds = PaperReturnLayout.box(slot)
        var pixels = [UInt8]()
        let n = PaperScan.Box.width
        pixels.reserveCapacity(n * n)
        for j in 0..<n {
            for i in 0..<n {
                let x = bounds.midX + (Double(i) + 0.5) / 3 - 15
                let y = bounds.midY + (Double(j) + 0.5) / 3 - 15
                let value = sample(x, y)
                guard value >= 0 else { return nil }
                pixels.append(UInt8(value))
            }
        }
        func intensity(_ x: Int, _ y: Int) -> Int { Int(pixels[n * y + x]) }
        var paper = [Int](), outline = [[Int]](repeating: [], count: 4)
        for p in 18..<72 {
            paper += [intensity(p, 3), intensity(p, 86), intensity(3, p), intensity(86, p)]
            outline[0].append((7...16).map { intensity(p, $0) }.min()!)
            outline[1].append((73...82).map { intensity(p, $0) }.min()!)
            outline[2].append((7...16).map { intensity($0, p) }.min()!)
            outline[3].append((73...82).map { intensity($0, p) }.min()!)
        }
        let light = paper.sorted()[paper.count * 3 / 4]
        let dark = outline.flatMap { $0 }.sorted()[54]
        guard light >= 95, light - dark >= 64, outline.allSatisfy({ values in
            values.filter { $0 < light - (light - dark) / 4 }.count >= 35
        }) else { return nil }
        let threshold = light - (light - dark) * 34 / 100
        let faint = light - max(18, (light - dark) * 16 / 100)
        var strong = 0, weak = 0, lowX = n, highX = 0, lowY = n, highY = 0
        for y in 20..<70 {
            for x in 20..<70 {
                let value = intensity(x,y)
                if value < faint { weak += 1 }
                if value < threshold {
                    strong += 1
                    lowX = min(lowX, x)
                    highX = max(highX, x)
                    lowY = min(lowY, y)
                    highY = max(highY, y)
                }
            }
        }
        let mark: PaperScan.Mark
        if weak <= 9 { mark = .blank }
        else if strong >= 110 && max(highX - lowX, highY - lowY) >= 23 && strong < 2000 { mark = .marked }
        else { mark = .uncertain }
        return PaperScan.Box(mark: mark, pixels: pixels)
    }
}
