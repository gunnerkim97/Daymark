import SwiftUI
import DaymarkCore

struct MemorySheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    let panel: MemoryPanel

    var body: some View {
        Group {
            if case .settings = panel {
                MemorySettingsForm(saved: model.memoryPolicy)
            } else if case .copies(let key) = panel, model.enabled(.memory) {
                MemoryStorageSheet(source: key)
            } else if !model.enabled(.memory) || model.memoryPolicy?.enabled != true {
                MemorySheetFrame("Memory is off") {
                    MemoryNotice("Choose sources before opening this view.")
                }
            } else {
                switch panel {
                case .fact(let id): MemoryInspector(id: id)
                case .receipt(let id): MemoryReceiptView(id: id)
                case .entry: MemoryEntryForm()
                case .files: MemoryImportForm()
                case .vectors: MemoryVectorReview()
                case .export: MemoryExportForm()
                case .resolve: MemoryAliasList()
                case .source(let key): MemorySourceView(key: key)
                case .settings, .copies: EmptyView()
                }
            }
        }
        .frame(width: 536, height: 485)
        .onChange(of: model.revision) {
            if !model.enabled(.memory) { dismiss() }
        }
    }
}

struct MemorySheetFrame<Content: View, Actions: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let busy: Bool
    let error: String?
    let content: Content
    let actions: Actions

    init(_ title: String, busy: Bool = false, error: String? = nil,
         @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.busy = busy
        self.error = error
        self.content = content()
        self.actions = actions()
    }
    init(_ title: String, busy: Bool = false, error: String? = nil,
         @ViewBuilder content: () -> Content) where Actions == EmptyView {
        self.init(title, busy: busy, error: error, content: content) { EmptyView() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.mutedInk)
                }.accessibilityLabel("Close").help("Close").buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 21).frame(height: 52)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            if let error {
                MemoryNotice(error).padding(.horizontal, 18).padding(.bottom, 10)
            }
            if Actions.self != EmptyView.self {
                Divider()
                HStack(spacing: 10) { actions }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 19).padding(.vertical, 13)
            }
        }.disabled(busy).interactiveDismissDisabled(busy)
    }
}

struct MemoryReceiptView: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let id: UUID
    @State private var display: MemoryBriefing?
    @State private var failure: String?
    @State private var selected: MemoryFact?

    var body: some View {
        MemorySheetFrame("Retrieval details", error: failure) {
            if let display {
                MemoryBriefingView(result: display) { selected = $0 }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 170)
            }
        }
        .task(id: shelf.revision) {
            display = nil
            failure = nil
            let project = desk.project, key = id
            do { display = try await model.memoryJob { try $0.explain(key, project: project) } }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .sheet(item: $selected) { fact in MemorySheet(panel: .fact(fact.id)) }
    }
}
