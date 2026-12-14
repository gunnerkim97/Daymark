import SwiftUI
import DaymarkCore

/// Project the same clipped text used by AgentService without attaching
/// anything else from a historical task, note or sibling response.
struct AgentThreadHistory: View {
    let available: AgentThreadContext
    @Binding var limit: Int?
    private var history: AgentThreadContext { available.selecting(limit) }
    private var choice: Binding<Int> {
        Binding(get: { history.runs.count }, set: { limit = $0 })
    }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Included history").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if available.runs.count > 1 {
                HStack(spacing: 8) {
                    Text("Include the last").fontWeight(.medium)
                    Picker("Exchanges to include", selection: choice) {
                        ForEach(1...available.runs.count, id: \.self) { Text("\($0)").tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                        .frame(width: CGFloat(available.runs.count) * 34)
                        .accessibilityLabel("Number of recent requests and answers to include")
                    Text(history.runs.count == 1 ? "exchange" : "exchanges")
                        .foregroundStyle(.mutedInk)
                }
            }
            Text(scope).font(.system(size: 12)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(history.exchanges.enumerated()), id: \.element.id) { index, entry in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 7) {
                                Text("Request \(index + 1)").fontWeight(.semibold)
                                if entry.promptClipped { excerpt }
                            }
                            if !entry.prompt.isEmpty {
                                passage(entry.prompt)
                            } else {
                                Text("No request was recorded.").foregroundStyle(.mutedInk)
                            }
                            Divider()
                            HStack(spacing: 7) {
                                Text(entry.agent).fontWeight(.semibold).foregroundStyle(.iris).lineLimit(1)
                                    .help(entry.agent)
                                if entry.answerClipped { excerpt }
                            }
                            passage(entry.answer)
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
                            .padding(.horizontal, 1)
                    }
                }
            }.id(history.runs.count)
        }.padding(16).frame(width: 434, height: 382)
    }
    private var excerpt: some View {
        InfoTag("Excerpt", symbol: "scissors", color: .amber, dense: true).fixedSize()
    }
    private var scope: String {
        switch history.boundary {
        case .beginning: return "Each exchange includes a request and its answer. Replies remember your choice."
        case .older: return "Only the last four exchanges on this branch are included."
        case .limited: return "Earlier exchanges stay excluded from this branch. Check task and note attachments separately."
        case .removed: return "Earlier history is unavailable. Only the exchanges below will be included."
        }
    }
    private func passage(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 13)).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AgentHistoryControl: View {
    let history: AgentThreadContext?
    @Binding var limit: Int?
    let remove: () -> Void
    @State private var preview = false

    var body: some View {
        HStack(spacing: 9) {
            if let history, let previous = history.runs.last {
                Button { preview = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrowshape.turn.up.left").foregroundStyle(.brand)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(previous.title).lineLimit(1).font(.system(size: 12.5, weight: .medium))
                            Text(count(history.selecting(limit).runs.count)).font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 3)
                        Text("Review").font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                    }.multilineTextAlignment(.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Choose how much history to include\n\(previous.title)")
                    .popover(isPresented: $preview) { AgentThreadHistory(available: history, limit: $limit) }
            } else {
                Label("History unavailable. Remove it to continue.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.coral).font(.callout)
                Spacer()
            }
            IconButton("Remove conversation history", "xmark", action: remove)
        }.padding(.leading, 10).padding(.trailing, 3).padding(.vertical, 5)
            .background(.wash, in: RoundedRectangle(cornerRadius: 9))
    }

    private func count(_ number: Int) -> String {
        number == 1 ? "Includes one request and answer" : "Includes \(number) requests and answers"
    }
}
