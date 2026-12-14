import DaymarkCore
import SwiftUI

/// Save questions on this Mac, separately from the agent log. Every visit
/// starts with just the saved prompts. Checking is a local, cancellable read.
struct MemoryFollowingPage: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var shelf: MemoryShelf
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    @State private var mode: Mode = .list
    @State private var text = ""
    @State private var category: MemoryClass?
    @State private var budget: MemoryBudget = .normal
    @State private var editing: MemoryFollow?
    @State private var results = [UUID: Outcome]()
    @State private var review: MemoryFollowReview?
    @State private var job: Job?
    @State private var remove: MemoryFollow?
    @State private var manage = false
    @State private var failure: String?
    @State private var notice: String?
    @State private var version: String?
    @State private var filter = false
    @FocusState private var focused: Bool

    enum Mode { case list, form, result }
    private enum Outcome {
        case ready(MemoryFollowReview)
        case unavailable

        var needsReview: Bool {
            switch self {
            case .unavailable: true
            case .ready(let item): item.reset != nil || item.changed > 0
            }
        }
    }

    private struct Job: Identifiable {
        enum Action {
            case compare(String, MemoryClass?, MemoryBudget, MemoryFollow?)
            case check([MemoryFollow])
            case accept(MemoryFollowReview)
            case remove(MemoryFollow)
        }
        let id = UUID()
        let action: Action
        var writing: Bool {
            switch action {
            case .accept, .remove: true
            default: false
            }
        }
    }

    private var all: [MemoryFollow] { model.items(MemoryFollow.self) }
    private var saved: [MemoryFollow] {
        all.filter { $0.project == desk.project }.sorted {
            $0.accepted == $1.accepted ? $0.id.uuidString < $1.id.uuidString : $0.accepted > $1.accepted
        }
    }
    private var key: String {
        "\(desk.project?.uuidString ?? "workspace")-\(model.revision)-\(shelf.revision)"
    }
    private var current: [UUID: Outcome] { version == key ? results : [:] }
    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var loading: Bool { shelf.updating && shelf.overview == nil }
    private var available: Bool { !loading && !clean.isEmpty && clean.utf8.count <= 4096 && job == nil }

    private var nextTransition: Date? {
        let cached = current.values.compactMap { item -> Date? in
            if case .ready(let value) = item { return value.nextTransition }
            return nil
        }
        return (cached + [review?.nextTransition].compactMap { $0 }).min()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let failure { MemoryNotice(failure) }
            if loading && mode != .result { ProgressView("Refreshing sources").controlSize(.small) }
            if let notice, mode == .list {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(.tide)
            }
            switch mode {
            case .list: listing
            case .form: editor
            case .result:
                if let review, version == key {
                    MemoryFollowChanges(review: review, busy: job != nil, back: back) { edit(review.previous) } accept: {
                        begin(.accept(review))
                    }
                    .id(review.id)
                } else {
                    MemoryNotice("The workspace changed. Check the current evidence before continuing.")
                    Button("Back to questions") { back() }
                }
            }
        }
        .onAppear {
            if let draft = desk.followDraft {
                desk.followDraft = nil
                edit(nil)
                text = draft.question
                category = draft.category
                budget = draft.budget
            }
        }
        .onChange(of: key) {
            guard job?.writing != true else { return }
            job = nil
            results = [:]
            filter = false
            version = nil
            if mode == .result {
                review = nil
                failure = nil
            }
        }
        .task(id: nextTransition) {
            guard let at = nextTransition else { return }
            do {
                while at > Date() {
                    try await Task.sleep(for: .seconds(min(300, max(0.05, at.timeIntervalSinceNow))))
                }
                try Task.checkCancellation()
                if job?.writing != true { job = nil }
                version = nil
                filter = false
                review = nil
                results = [:]
            } catch { }
        }
        .task(id: job?.id) {
            if let job { await execute(job) }
        }
        .confirmationDialog("Stop following this question?", isPresented: Binding(
            get: { remove != nil }, set: { if !$0 { remove = nil } }
        ), presenting: remove) { item in
            Button("Stop following", role: .destructive) { begin(.remove(item)) }
        } message: { _ in
            Text("This deletes the question and its saved comparison from this Mac. Your sources stay in place.")
        }
    }

    private var listing: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Following").font(.title3.weight(.semibold))
                InfoTag(saved.count.formatted(), color: .memoryInk, dense: true)
                Spacer(minLength: 3)
                if !all.isEmpty {
                    IconButton("Manage all saved questions", "tray.full") { manage.toggle() }
                }
                Button("New question", systemImage: "plus") { edit(nil) }.buttonStyle(.borderedProminent)
            }.disabled(job != nil)
            if manage {
                MemoryFollowRemoval(questions: all, busy: job != nil, done: { manage = false }) { remove = $0 }
            }
            if saved.isEmpty && !manage {
                VStack(spacing: 12) {
                    Image(systemName: "text.magnifyingglass").font(.system(size: 28)).foregroundStyle(.memoryInk)
                    Text("Which decisions might change?").font(.headline)
                    Text("Follow a topic such as materials for the next print run. Come back to see which sources changed or started to disagree.")
                        .multilineTextAlignment(.center).foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360)
                    Button("Try a question") { edit(nil) }
                }.frame(maxWidth: .infinity, minHeight: 216).panel()
            } else if !manage {
                HStack(spacing: 12) {
                    if job != nil {
                        ProgressView().controlSize(.small)
                        Text("\(current.count) of \(saved.count) checked").monospacedDigit()
                        Spacer()
                        if job?.writing == false { Button("Stop") { job = nil } }
                    } else {
                        Button("Check all", systemImage: "arrow.clockwise") { begin(.check(saved)) }.disabled(loading)
                        Spacer()
                        if !current.isEmpty {
                            Toggle("Needs review (\(current.values.filter(\.needsReview).count))", isOn: $filter)
                                .toggleStyle(.checkbox)
                        }
                    }
                }
                let rows = saved.filter { !filter || current[$0.id]?.needsReview == true }
                if rows.isEmpty && job == nil {
                    Text("No changes in the checked questions.").foregroundStyle(.mutedInk)
                }
                VStack(spacing: 11) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider() }
                        question(item, outcome: current[item.id])
                    }
                }.panel().disabled(job != nil)
            }
            Label("Checks run on this Mac when you ask. No messages or agent briefings are sent.",
                  systemImage: "lock").foregroundStyle(.mutedInk).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func question(_ item: MemoryFollow, outcome: Outcome?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                open(item)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: item.question).lineLimit(2).fontWeight(.medium)
                            .multilineTextAlignment(.leading).help(item.question)
                        Text(item.accepted, format: .dateTime.month().day().hour().minute())
                            .foregroundStyle(.mutedInk).font(.callout)
                            .accessibilityLabel("Last accepted \(item.accepted.formatted())")
                        if let category = item.category {
                            InfoTag(category.title, color: category.color, dense: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        switch outcome {
                        case .none: Text("Check").foregroundStyle(.memoryInk)
                        case .unavailable: Text("Retry").foregroundStyle(.amber)
                        case .ready(let value):
                            if value.reset != nil { Text("Review").foregroundStyle(.amber) }
                            else if value.changed == 0 { Text("No change").foregroundStyle(.mutedInk) }
                            else {
                                HStack(spacing: 4) {
                                    Text(value.changed.formatted()).fontWeight(.semibold)
                                    Text(value.changed == 1 ? "change" : "changes")
                                        .frame(width: 51, alignment: .leading)
                                }.foregroundStyle(.tide)
                            }
                        }
                    }.font(.callout).monospacedDigit().frame(width: 87, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(loading)
            Menu {
                Button("Edit question", systemImage: "pencil") { edit(item) }
                Button("Stop following…", systemImage: "trash", role: .destructive) { remove = item }
            } label: { Image(systemName: "ellipsis.circle").frame(width: 24, height: 25) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Question options")
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconButton("Back to questions", "chevron.left") { back() }
                Text(editing == nil ? "Follow a question" : "Edit question").font(.headline)
                Spacer(minLength: 0)
                InfoTag(desk.project == nil ? "All projects" : "This project", color: .memoryInk)
            }
            TextField("What should I check again?", text: $text, axis: .vertical)
                .lineLimit(2...5).textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit { preview() }
            if compact {
                MemoryCategoryPicker(category: $category)
                MemoryBudgetMenu(selection: $budget)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { MemoryCategoryPicker(category: $category); Spacer(); MemoryBudgetMenu(selection: $budget) }
                    VStack(alignment: .leading) { MemoryCategoryPicker(category: $category); MemoryBudgetMenu(selection: $budget) }
                }
            }
            Divider()
            Text("Preview the current evidence. Saving keeps this question, its filters and fingerprints of selected claims in the workspace and in full backups. No copies of passages are saved here.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if text.utf8.count > 4096 { MemoryNotice("Shorten the question to 4,096 UTF-8 bytes.") }
            HStack {
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { job = nil }
                }
                Spacer()
                Button("Preview evidence", systemImage: "text.magnifyingglass") { preview() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(!available)
            }
        }.panel()
            .onAppear { focused = true }
            .onChange(of: text) { cancelEditedPreview() }
            .onChange(of: category) { cancelEditedPreview() }
            .onChange(of: budget) { cancelEditedPreview() }
    }

    private func cancelEditedPreview() {
        guard case .compare(let input, let kind, let span, _) = job?.action else { return }
        if input != clean || kind != category || span != budget { job = nil }
    }

    private func begin(_ action: Job.Action) {
        guard job == nil else { return }
        notice = nil
        failure = nil
        if case .check = action {
            results = [:]
            filter = false
            version = key
        }
        job = Job(action: action)
    }

    private func open(_ item: MemoryFollow) {
        text = item.question
        category = item.category
        budget = item.budget
        editing = item
        begin(.compare(text, category, budget, item))
    }

    private func edit(_ previous: MemoryFollow?) {
        let resuming = mode == .result
        job = nil
        editing = previous
        if !resuming {
            text = previous?.question ?? ""
            category = previous?.category
            budget = previous?.budget ?? .normal
        }
        mode = .form
        manage = false
        review = nil
        failure = nil
        notice = nil
    }

    private func back() {
        guard job?.writing != true else { return }
        job = nil
        mode = .list
        notice = nil
        failure = nil
        review = nil
        manage = false
        editing = nil
    }

    private func preview() {
        guard available else { return }
        begin(.compare(clean, category, budget, editing))
    }

    private func execute(_ currentJob: Job) async {
        let requestKey = key, project = desk.project
        func valid() -> Bool { !Task.isCancelled && job?.id == currentJob.id && key == requestKey }
        defer { if job?.id == currentJob.id { job = nil } }
        do {
            switch currentJob.action {
            case .compare(let text, let category, let budget, let previous):
                let next = try await model.memoryJob {
                    try await $0.checkFollow(text, project: project, category: category, budget: budget, replacing: previous)
                }
                guard valid() else { return }
                version = requestKey
                if let previous, next.reset != .question { results[previous.id] = .ready(next) }
                review = next
                mode = .result
            case .check(let items):
                for item in items {
                    guard valid() else { return }
                    do {
                        let next = try await model.memoryJob { try await $0.checkFollow(item) }
                        guard valid() else { return }
                        results[item.id] = .ready(next)
                    } catch {
                        guard valid() else { return }
                        results[item.id] = .unavailable
                    }
                }
            case .remove(let item):
                try await model.memoryJob { try $0.stopFollowing(item) }
                guard !Task.isCancelled else { return }
                remove = nil
                manage = all.count > 1 && manage
                results = [:]
                filter = false
                notice = "Stopped following the question."
                model.reload()
            case .accept(let next):
                _ = try await model.memoryJob { try $0.acceptFollow(next) }
                guard !Task.isCancelled else { return }
                mode = .list
                version = nil
                review = nil
                editing = nil
                filter = false
                results = [:]
                notice = next.previous == nil ? "Question saved." : "Comparison updated."
                model.reload()
            }
        } catch {
            guard job?.id == currentJob.id, !Task.isCancelled else { return }
            failure = error.localizedDescription
            if currentJob.writing {
                review = nil
                mode = .list
                results = [:]
                filter = false
                model.reload()
            }
        }
    }
}
