import Foundation

/// How far the actual finish may move in either direction without changing
/// the booked return. Readiness before the end of setup is impossible.
public struct ReturnFlexibility: Sendable, Equatable {
    public let early: TimeInterval
    public let late: TimeInterval
    public var either: TimeInterval { min(early, late) }

    fileprivate init(setupEnd: Date, ready: Date, latest: Date, booked: Date) {
        early = max(0, min(ready.timeIntervalSince(setupEnd), latest.timeIntervalSince(booked)))
        late = max(0, booked.timeIntervalSince(ready))
    }
}

extension ReturnWindow {
    public var flexibility: ReturnFlexibility? {
        guard actualReady == nil, fits else { return nil }
        return .init(setupEnd: launch.end, ready: ready, latest: latest, booked: check.start)
    }
}

extension ReturnPair {
    public var flexibility: ReturnFlexibility {
        .init(setupEnd: launch.end, ready: ready, latest: latest, booked: check.start)
    }
}

extension ReturnOptions {
    /// Maximize the smaller allowance, keeping the earliest pair on a tie.
    /// This is meaningful only when the finish is still an estimate.
    public var mostFlexible: ReturnPair? {
        guard request.replacing?.actualReady == nil else { return nil }
        var best: ReturnPair?
        var margin: TimeInterval = -1
        for row in rows {
            for pair in row.pairs {
                let allowance = pair.flexibility.either
                if allowance > margin {
                    best = pair
                    margin = allowance
                }
            }
        }
        return best
    }
}
