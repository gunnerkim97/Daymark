import Foundation

/// Unit coordinates centered on the starting point. Labels
/// retain their native point size when the camera zooms.
public struct MemoryAtlasPoint: Sendable, Equatable {
    public let x: Double
    public let y: Double

    /// Higher cosine always lies on a smaller circle. Angular separation
    /// exists only for readability. A perfect match keeps a visible gutter.
    public static func radius(cosine: Double) -> Double {
        0.55 + 0.45 * sqrt(1 - min(1, max(0, cosine)))
    }

    public static func similarity(_ matches: [MemoryNeighbor]) -> [Self] {
        let count = max(1, matches.count)
        return [Self(x: 0, y: 0)] + matches.enumerated().map { i, item in
            // Leave the vertical diameter free for scale labels. Up to
            // six ranks fit in two facing sets of three callouts.
            let right = (count + 1) / 2
            let side = i < right ? right : count - right
            let slot = i < right ? i : i - right
            let start = i < right ? 0.0 : Double.pi
            let angle = start + (Double(slot) - Double(side - 1) / 2) * .pi / Double(side)
            let r = radius(cosine: item.match.semantic)
            return Self(x: cos(angle) * r, y: sin(angle) * r)
        }
    }
}

public extension MemoryAtlasScene {
    /// A one-shot spring layout. Start with separated slots. Swap neighboring
    /// assignments to shorten paths, then relax the links inside each slot.
    /// Keeping the hub pinned gives selection changes a stable frame.
    func positions() -> [MemoryAtlasPoint] {
        let n = entities.count
        let index = Dictionary(uniqueKeysWithValues: entities.enumerated().map { ($1.id, $0) })
        let pairs = tree.compactMap { relation -> (Int, Int)? in
            guard let a = index[relation.subject.id], let b = index[relation.object.id], a != b else { return nil }
            return (a, b)
        }
        if n == 1 { return [.init(x: 0, y: 0)] }
        if n == 2 {
            let sign = pairs.first?.0 == 1 ? 1.0 : -1.0
            return [.init(x: 0.72 * sign, y: 0.13 * sign), .init(x: -0.72 * sign, y: -0.13 * sign)]
        }
        typealias V = SIMD2<Double>
        var slots = [V.zero]
        for i in 0..<(n - 1) {
            let phase: Double
            switch n {
            case 3: phase = 0.56
            case 5: phase = .pi / 4
            default: phase = 0.04
            }
            let a = phase + 2 * Double.pi * Double(i) / Double(n - 1)
            let horizontal = n == 5 ? 1.17 : 1.0
            slots.append(V(cos(a) * horizontal, sin(a)))
        }
        func cost(_ points: [V]) -> Double {
            var value = 0.0
            for (a, b) in pairs {
                let delta = points[b] - points[a]
                value += (delta * delta).sum() - 0.09 * delta.x
            }
            return value
        }
        var best = cost(slots)
        for _ in 0..<3 {
            var modified = false
            for i in 1..<(n - 1) {
                for j in (i + 1)..<n {
                    slots.swapAt(i, j)
                    let candidate = cost(slots)
                    if candidate < best - 1e-6 {
                        best = candidate
                        modified = true
                    } else {
                        slots.swapAt(i, j)
                    }
                }
            }
            if !modified { break }
        }
        var positions = slots
        var velocity = Array(repeating: V.zero, count: n)
        for tick in 0..<18 {
            var force = Array(repeating: V.zero, count: n)
            for i in 0..<(n - 1) {
                for j in (i + 1)..<n {
                    let delta = positions[j] - positions[i]
                    let square = max(0.08, (delta * delta).sum())
                    let repulsion = delta * (0.014 / (square * sqrt(square)))
                    force[i] -= repulsion
                    force[j] += repulsion
                }
            }
            for (i, j) in pairs {
                let delta = positions[j] - positions[i]
                let distance = sqrt((delta * delta).sum())
                let attraction = delta * (0.18 * (distance - 0.78))
                force[i] += attraction
                force[j] -= attraction
            }
            let cooling = 1 - Double(tick) / 20
            for i in 1..<n {
                let home = (slots[i] - positions[i]) * 0.38
                velocity[i] = velocity[i] * 0.5 + (force[i] + home) * cooling
                let next = positions[i] + velocity[i]
                for axis in 0..<2 {
                    let origin = slots[i][axis]
                    let low = max(-1, origin - 0.09), high = min(1, origin + 0.09)
                    positions[i][axis] = min(high, max(low, next[axis]))
                }
            }
        }
        return positions.map { MemoryAtlasPoint(x: $0.x, y: $0.y) }
    }
}
