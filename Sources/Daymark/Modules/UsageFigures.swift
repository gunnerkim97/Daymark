import SwiftUI

/// Both usage views keep the same order and give each figure equal space.
/// Use two rows before a long price or token count can lose its last digits.
struct UsageFigures: View {
    struct Figure: View {
        let title: String
        let amount: String
        let detail: String
        init(_ title: String, _ amount: String, _ detail: String) {
            self.title = title
            self.amount = amount
            self.detail = detail
        }
        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                Text(amount).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.68).help(amount)
                Text(detail).font(.system(size: 12)).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
        }
    }

    let runs: Figure
    let tokens: Figure
    let other: Figure
    let cost: Figure

    var body: some View {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        let widest = [runs, tokens, other, cost].map {
            ($0.amount as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                runs
                tokens
                other
                cost
            }.frame(minWidth: max(432, 4 * ceil(widest * 0.9) + 36))
            VStack(spacing: 15) {
                HStack(alignment: .top, spacing: 12) {
                    runs
                    tokens
                }
                HStack(alignment: .top, spacing: 12) {
                    other
                    cost
                }
            }
        }
    }
}
