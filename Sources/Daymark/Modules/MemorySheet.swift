import SwiftUI
import DaymarkCore

struct MemorySheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    let panel: MemoryPanel

    var body: some View {
        Group {
            if case .practice = panel, model.enabled(.memory) {
                MemoryPracticeSheet()
            } else if case .settings = panel {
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
                case .intervals(let id, let around): MemoryIntervalSheet(claim: id, around: around)
                case .impact(let claim): MemoryImpactSheet(claim: claim)
                case .receipt(let id): MemoryReceiptView(id: id)
                case .entry: MemoryEntryForm()
                case .files: MemoryImportForm()
                case .vectors: MemoryVectorReview()
                case .export: MemoryExportForm()
                case .resolve: MemoryAliasList()
                case .source(let key): MemorySourceView(key: key)
                case .practice, .settings, .copies: EmptyView()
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
    @State private var display: MemoryReceiptCheck?
    @State private var failure: String?
    @State private var selected: MemoryFact?
    @State private var showsOutcomes = false
    @State private var outcomes: MemoryOutcomeReview?
    private enum Tab { case original, changes, compare }
    @State private var tab: Tab?
    @State private var refresh = 0
    @State private var loaded: String?

    private var key: String {
        "\(id)-\(desk.project?.uuidString ?? "")-\(shelf.revision)-\(model.revision)-\(refresh)"
    }

    var body: some View {
        MemorySheetFrame("Retrieval details", error: failure) {
            if loaded == key, let display {
                let view = Binding(get: { tab ?? (display.remaining.changed ? Tab.changes : .original) }, set: { tab = $0 })
                HStack(spacing: 12) {
                    Picker("View", selection: view) {
                        Text("Briefing").tag(Tab.original)
                        Text("Changes (\(display.updated + display.unavailable))").tag(Tab.changes)
                        Text("Compare").tag(Tab.compare)
                    }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Retrieval details")
                    Spacer(minLength: 0)
                    Button("Check again", systemImage: "arrow.clockwise") { refresh &+= 1 }
                        .help("Check current sources again")
                        .keyboardShortcut("r", modifiers: .command)
                }
                if let outcomes {
                    HStack {
                        Label("Worker outcomes", systemImage: "checklist").font(.headline)
                        Spacer()
                        Text("\(outcomes.pending) proposed").monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                        Button("Review") { showsOutcomes = true }.accessibilityLabel("Review worker outcomes")
                    }.panel(padding: 12)
                }
                switch view.wrappedValue {
                case .compare:
                    MemoryCompareBriefing(receipt: display.remaining.receipt) { selected = $0 }.id(key)
                case .changes:
                    MemoryReceiptChanges(check: display) { selected = $0 }
                case .original:
                    MemoryBriefingView(result: display.remaining) { selected = $0 }
                    if let project = display.remaining.receipt.project,
                       model.memoryPolicy?.providers.contains(.projects) == true {
                        Button("Review priorities for this project", systemImage: "slider.horizontal.3") {
                            desk.editPriorities(in: project, receipt: id)
                        }.help("Compare future session briefings using the current sources in this project")
                    }
                }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 170)
            } else {
                Button("Try again") { refresh &+= 1 }
            }
        }
        .task(id: key) {
            display = nil
            outcomes = nil
            failure = nil
            let project = desk.project, receipt = id, request = key
            do {
                let (check, group) = try await model.memoryJob { service in
                    let check = try service.checkReceipt(receipt, project: project)
                    let group = check.remaining.receipt.session ? try service.outcomes(session: receipt, project: project) : nil
                    return (check, group)
                }
                guard !Task.isCancelled, request == key else { return }
                display = check
                outcomes = group
                loaded = request
            } catch { if !Task.isCancelled, request == key { failure = error.localizedDescription } }
        }
        .sheet(isPresented: $showsOutcomes, onDismiss: { refresh &+= 1 }) {
            MemoryOutcomeSheet(session: id).frame(width: 536, height: 485)
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
        .sheet(item: $selected) { fact in MemorySheet(panel: .fact(fact.id)) }
    }
}
