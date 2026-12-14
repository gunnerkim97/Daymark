// Optional, process-level diagnostics for large repeated retrievals. All
// samples are retained in query order, including the first search and stalls.
import DaymarkCore
import Foundation

struct SearchSweep {
    private var wall = [Double]()
    private var readings = [[Int]]()

    static func count() throws -> Int {
        let option = ProcessInfo.processInfo.environment["DAYMARK_ANN_SWEEPS"] ?? "1"
        guard let count = Int(option), (1...5).contains(count) else {
            throw DaymarkError("Choose 1 through 5 ANN sweeps.")
        }
        return count
    }

    private static func counters() throws -> [Int] {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else {
            throw DaymarkError("Could not read process resource counters.")
        }
        func us(_ value: timeval) -> Int { value.tv_sec * 1_000_000 + Int(value.tv_usec) }
        return [us(usage.ru_utime), us(usage.ru_stime), usage.ru_minflt,
                usage.ru_majflt, usage.ru_nvcsw + usage.ru_nivcsw]
    }

    mutating func measure<T>(_ instrument: Bool, _ search: () throws -> T) throws -> T {
        let before = instrument ? try Self.counters() : []
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try search()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if instrument {
            let after = try Self.counters()
            readings.append([Int(elapsed)] + zip(after, before).map(-))
        }
        wall.append(Double(elapsed) / 1_000_000)
        return result
    }

    var percentiles: [String: Double] { timing(wall) }

    var diagnostic: [String: Any] {
        var report: [String: Any] = percentiles
        report["max_ms"] = wall.max()
        report["wall_ms"] = wall.reduce(0, +)
        report["process_cpu_ms"] = Double(readings.reduce(0) { $0 + $1[1] + $1[2] }) / 1000
        report["major_faults"] = readings.reduce(0) { $0 + $1[4] }
        report["columns"] = ["wall_ns", "user_us", "system_us", "minor_faults", "major_faults", "switches"]
        report["rows"] = readings
        return report
    }
}
