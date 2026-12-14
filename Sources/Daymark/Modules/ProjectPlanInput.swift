import SwiftUI
import DaymarkCore

struct ProjectPlanInput: View {
    @EnvironmentObject private var model: Workspace
    @Binding var name: String
    @Binding var color: String
    @Binding var text: String
    @Binding var literal: Bool
    @Binding var link: Bool
    let source: String?
    let message: String?
    let canAsk: Bool
    let ask: () -> Void
    @FocusState private var focus: Field?
    @State private var syntax = false
    private enum Field { case goal, outline }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var agentOption: Bool { canAsk && source == nil && empty && model.enabled(.agents) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Project name or goal").font(.headline)
                    Spacer()
                    colors
                }
                TextField("What do you want to accomplish?", text: $name)
                    .focused($focus, equals: .goal).onSubmit { focus = .outline }
                    .font(.system(size: 16, weight: .medium)).textFieldStyle(.plain)
                    .accessibilityLabel("Project name or goal")
            }.panel(padding: 13)
            if let source {
                HStack(spacing: 8) {
                    InfoTag(source, symbol: "bubble.left", color: .iris)
                    Spacer(minLength: 8)
                    Toggle("Keep a link to this run", isOn: $link).fixedSize()
                        .help("Save just the run reference with this project")
                }
                if let message { Text(message).foregroundStyle(.mutedInk).font(.callout).lineLimit(2) }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("Task outline").font(.headline)
                    Button { syntax = true } label: { Image(systemName: "questionmark.circle") }
                        .buttonStyle(.plain).foregroundStyle(.mutedInk).accessibilityLabel("Outline format")
                        .popover(isPresented: $syntax) { syntaxGuide }
                    Spacer()
                    if text.isEmpty && source == nil {
                        Button("Try an example") { example() }.buttonStyle(.link).foregroundStyle(.brand)
                    } else if !empty {
                        let count = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.count
                        Text(count == 1 ? "1 line" : "\(count) lines")
                            .font(.callout).foregroundStyle(count > ProjectPlan.limit ? Color.coral : .mutedInk)
                    }
                }
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Type or paste one task per line.").foregroundStyle(.mutedInk)
                            .padding(.horizontal, 15).padding(.vertical, 11).allowsHitTesting(false)
                    }
                    TextEditor(text: $text).scrollContentBackground(.hidden).font(.system(size: 14)).lineSpacing(4)
                        .padding(10).focused($focus, equals: .outline).accessibilityLabel("Task outline")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focus == .outline ? Color.brand : .line))
            }
            if agentOption {
                HStack(spacing: 14) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 16)).foregroundStyle(.iris)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Start with a suggestion").font(.system(size: 13, weight: .semibold))
                        Text("Review a request with just your goal in Agents.")
                            .font(.callout).foregroundStyle(.mutedInk)
                    }
                    Spacer(minLength: 0)
                    Button("Ask an agent…", action: ask)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Choose a connection and review the prompt before running")
                }.padding(13).background(.iris.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
            }
            if text.contains("[") {
                Toggle("Keep estimates and links as literal text", isOn: $literal)
                    .help("Leave brackets in task titles and use 30-minute estimates")
            } else {
                Text("Edit estimates, link tasks and add milestones in the next step.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.onAppear { if name.isEmpty { focus = .goal } }
    }

    private var colors: some View {
        HStack(spacing: 7) {
            ForEach(ProjectPlan.colors, id: \.self) { tint in
                Button { color = tint } label: {
                    Circle().fill(Color.project(tint)).frame(width: 15, height: 15)
                        .overlay {
                            if tint == color {
                                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.paper)
                            }
                        }.frame(width: 18, height: 18).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tint.capitalized)
                    .accessibilityLabel(tint.capitalized).accessibilityAddTraits(tint == color ? .isSelected : [])
            }
        }
    }

    private var syntaxGuide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste a task list").font(.headline)
            Text("Add up to 24 lines. Plain titles start at 30 minutes. You can change everything before saving.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                InfoTag("[45m]", symbol: "clock", color: .tide)
                Text("Estimate 45 minutes.")
            }
            HStack(spacing: 8) {
                InfoTag("[after 1,2]", symbol: "link", color: .amber)
                Text("Wait for tasks 1 and 2.")
            }
            Text("Print the proof [45m] [after 1,2]")
                .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .padding(9).background(.wash, in: RoundedRectangle(cornerRadius: 8))
        }.padding(16).frame(width: 316)
    }

    static let sampleName = "Publish a photo essay"
    static let sampleText = """
        Choose five photographs [25m]
        Check the interview transcript [30m]
        Write captions [45m] [after 1,2]
        Send a proof to the editor [15m] [after 3]
        """

    private func example() {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = Self.sampleName }
        literal = false
        text = Self.sampleText
        focus = .outline
    }
}
