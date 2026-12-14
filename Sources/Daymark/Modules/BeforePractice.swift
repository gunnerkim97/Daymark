import DaymarkCore
import SwiftUI

/// An isolated demonstration of the production tag matcher.
struct GuideBefore: View {
    @State private var similar = false
    @State private var checked = false
    var body: some View {
        let tag = similar ? "printer" : "print"
        let task = TaskCapture("Check jacket #\(tag)").task
        let matches = BeforeCondition.tag("print").matches(task)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: task.title).fontWeight(.semibold)
                Spacer()
                Picker("Tag", selection: $similar) {
                    Text("#print").tag(false)
                    Text("#printer").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
            }
            HStack(spacing: 8) {
                Image(systemName: !matches ? "minus" : checked ? "checkmark.circle.fill" : "checkmark.shield")
                    .foregroundStyle(.beforeInk)
                Text(!matches ? "No check for this tag" : checked ? "Checked on this task" : "Check the spine on a folded sample.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if matches {
                    Button(checked ? "Undo" : "Checked") { checked.toggle() }.controlSize(.small)
                }
            }.padding(10).background(Color.beforeInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }
    }
}
