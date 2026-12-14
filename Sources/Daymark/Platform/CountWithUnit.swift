import SwiftUI

/// Keep digits on a common trailing edge even when only one row has
/// a singular unit. Supply the largest value to align a preceding action.
struct CountWithUnit: View {
    let count: Int
    let singular: String
    let plural: String
    let largest: Int?

    init(_ count: Int, _ singular: String, _ plural: String, largest: Int? = nil) {
        self.count = count
        self.singular = singular
        self.plural = plural
        self.largest = largest
    }

    var body: some View {
        let unit = count == 1 ? singular : plural
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            ZStack(alignment: .trailing) {
                if let largest { Text("\(largest)").hidden() }
                Text("\(count)")
            }.monospacedDigit()
            ZStack(alignment: .leading) {
                Text(plural).hidden()
                Text(unit)
            }
        }.fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) \(unit)")
    }
}
