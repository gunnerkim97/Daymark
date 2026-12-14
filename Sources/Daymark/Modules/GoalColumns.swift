import SwiftUI
import DaymarkCore

/// Use the same numeric stops in the live measures, the timeline inspection
/// and the check-in log. Include earlier readings so scrubbing a date keeps
/// the slash, target and unit in place even when a value gains a digit.
struct GoalColumns {
    private let latest: CGFloat
    private let goal: CGFloat
    private let unit: CGFloat

    init(_ progress: GoalProgress) {
        let history = progress.goal.checkIns.lazy.flatMap(\.readings).map(\.amount).max() ?? 0
        let largest = progress.readings.reduce(history) { max($0, $1.values.max() ?? $1.current) }
        self.init(targets: progress.goal.targets, largest: largest)
    }

    init(targets: [OutcomeGoal.Target], largest: Int? = nil) {
        let largest = largest ?? targets.lazy.map(\.baseline).max() ?? 0
        let numeric = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let label = NSFont.systemFont(ofSize: 12)
        func measured(_ text: String, _ font: NSFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
        }

        latest = min(105, measured(largest.formatted(), numeric))
        goal = min(105, measured((targets.map(\.target).max() ?? 0).formatted(), numeric))
        unit = min(94, targets.map { measured($0.label, label) }.max() ?? 0)
    }

    func value(_ amount: Int, for target: OutcomeGoal.Target, separator: String? = "/") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(amount.formatted()).frame(width: latest, alignment: .trailing)
            if let separator {
                Text(separator).foregroundStyle(.mutedInk)
                Text(target.target.formatted()).frame(width: goal, alignment: .trailing)
            }
            if unit > 0 {
                Text(target.label).font(.system(size: 12)).foregroundStyle(.mutedInk)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .frame(width: unit, alignment: .leading).help(target.label)
            }
        }
        .font(.system(size: 13, weight: .medium)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.72)
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(separator == nil
            ? "\(amount.formatted()) \(target.label)"
            : "\(amount.formatted()) \(separator == "/" ? "of" : "to") \(target.target.formatted()) \(target.label)")
    }
}
