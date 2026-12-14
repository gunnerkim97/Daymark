import SwiftUI
import DaymarkCore

enum RoutineFeedPage: String, CaseIterable {
    case sources = "Sources", filters = "Filters", preview = "Preview", schedule = "Schedule"
}

struct RoutineFeedInput: Equatable {
    struct Phrases: Equatable {
        var values: [String]
        var pending = ""
        var result: [String] { values + RoutineFeedRule.phrases(pending) }

        mutating func commit() {
            var seen = Set<String>()
            values = result.filter { seen.insert($0.lowercased()).inserted }
            pending = ""
        }
    }

    var keep: Phrases
    var exclude: Phrases
    var languages: Phrases
    var all: Bool
    var maximumText: String
    var maximum: Int { Int(maximumText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }

    init(_ rule: RoutineFeedRule) {
        keep = Phrases(values: rule.include)
        exclude = Phrases(values: rule.exclude)
        languages = Phrases(values: rule.languages)
        all = rule.matchAll
        maximumText = String(rule.maximum)
    }

    var rule: RoutineFeedRule {
        RoutineFeedRule(include: keep.result, exclude: exclude.result, languages: languages.result,
                        matchAll: all, maximum: maximum)
    }
}

private struct RoutinePhraseField: View {
    let title: String
    let placeholder: String
    @Binding var phrases: RoutineFeedInput.Phrases
    let tint: Color
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium))
                .frame(width: 74, height: 31, alignment: .leading)
            TagFlow(gap: 5) {
                ForEach(Array(phrases.values.enumerated()), id: \.offset) { index, phrase in
                    Button {
                        guard phrases.values.indices.contains(index), phrases.values[index] == phrase else { return }
                        phrases.values.remove(at: index)
                    } label: {
                        InfoTag(phrase, symbol: "xmark", color: tint)
                    }.buttonStyle(.plain).accessibilityLabel("Remove \(phrase)").help("Remove \(phrase)")
                }
                TextField(phrases.values.isEmpty ? placeholder : "Add another", text: $phrases.pending)
                    .textFieldStyle(.plain).focused($focused).accessibilityLabel(title)
                    .frame(width: phrases.values.isEmpty ? 310 : 113, height: 20, alignment: .leading)
                    .onSubmit { phrases.commit() }
                    .onChange(of: phrases.pending) { _, value in
                        if value.last == "," || value.last == "，" || value.contains(where: \.isNewline) {
                            phrases.commit()
                        }
                    }
                    .onChange(of: focused) { _, now in if !now { phrases.commit() } }
            }.padding(.horizontal, 7).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.brand : .line).allowsHitTesting(false))
                .contentShape(Rectangle()).onTapGesture { focused = true }
        }
    }
}

struct RoutineFeedEditor<Schedule: View>: View {
    @EnvironmentObject private var model: Workspace
    @Binding var job: Routine
    @Binding var input: RoutineFeedInput
    @Binding var page: RoutineFeedPage
    let sample: RoutineFeedBatch?
    @ViewBuilder let schedule: () -> Schedule
    @State private var receipt: Receipt?
    @State private var result: RoutineFeedPreview?
    @State private var loading: Task<Void, Never>?
    @State private var issue: String?
    @State private var showSkipped = false
    @FocusState private var focused: Int?

    private struct Receipt {
        let id = UUID()
        let data: RoutineFeedBatch
        let date: Date
    }

    private struct Query: Equatable {
        let receiptID: UUID?
        let page: RoutineFeedPage
        let rule: RoutineFeedRule
    }

    private var repositories: Bool { job.action == .githubStars }
    private var invalidSource: String? {
        do { _ = try job.checkedSources(); return nil }
        catch { return error.localizedDescription }
    }
    private var invalidRule: String? {
        do { _ = try input.rule.validated(for: job.action); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Digest settings", selection: $page) {
                ForEach(RoutineFeedPage.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    switch page {
                    case .sources: sources
                    case .filters: filters
                    case .preview: preview
                    case .schedule: schedule()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 3).padding(.vertical, 5)
            }.id(page)
        }
        .onAppear {
            if let sample, receipt == nil {
                receipt = Receipt(data: sample, date: Date())
            }
        }
        .onChange(of: job.sources) { _, _ in invalidate() }
        .onChange(of: job.action) { _, _ in invalidate() }
        .onDisappear { loading?.cancel() }
        .task(id: Query(receiptID: receipt?.id, page: page, rule: input.rule)) {
            guard page == .preview, let receipt, invalidRule == nil else { return }
            let rule = input.rule
            result = nil
            do {
                let matched = try await Task.detached(priority: .userInitiated) {
                    try receipt.data.preview(using: rule)
                }.value
                guard !Task.isCancelled else { return }
                result = matched
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    private func invalidate() {
        loading?.cancel()
        loading = nil
        receipt = nil
        result = nil
        issue = nil
        showSkipped = false
    }

    /// A click is the only operation that can start a download. Switching
    /// tabs, previewing existing data and changing a filter all stay local.
    private func check() {
        guard loading == nil, invalidSource == nil, invalidRule == nil else { return }
        let service = RoutineService(database: model.db)
        var draft = job
        draft.filters = input.rule
        issue = nil
        result = nil
        receipt = nil
        showSkipped = false
        loading = Task {
            do {
                let batch = try await service.readFeeds(draft)
                guard !Task.isCancelled else { return }
                receipt = Receipt(data: batch, date: Date())
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
            loading = nil
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(repositories ? "Public GitHub profiles" : "Public RSS or Atom feeds").font(.headline)
                Spacer()
                InfoTag("\(job.sources.count) of \(Routine.sourceLimit)", color: .mutedInk, dense: true)
            }
            Text(repositories ? "Enter usernames without @. Each check reads the latest 100 public stars per person." :
                 "Enter public HTTPS addresses without tokens or passwords. Daymark checks up to 100 items per feed.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ForEach(job.sources.indices, id: \.self) { index in sourceRow(index) }
            HStack {
                Button(repositories ? "Add profile" : "Add feed", systemImage: "plus") {
                    let next = job.sources.count
                    job.sources.append("")
                    focused = next
                }.disabled(job.sources.count >= Routine.sourceLimit)
                Spacer()
                Button("Set filters", systemImage: "line.3.horizontal.decrease.circle") { page = .filters }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
            if let invalidSource, !job.sources.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                warning(invalidSource)
            }
            Divider().padding(.vertical, 2)
            Label("One Library note per check", systemImage: "doc.text").fontWeight(.medium)
            Text("Duplicate links appear once. The first check keeps up to \((1...100).contains(input.maximum) ? min(input.maximum, 20) : 20) items. No new matches means no new note.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sourceRow(_ index: Int) -> some View {
        HStack(spacing: 9) {
            Text(String(index + 1)).monospacedDigit().font(.system(size: 12, weight: .medium))
                .foregroundStyle(.mutedInk).frame(width: 17)
            TextField(repositories ? "GitHub username" : "https://example.org/feed.xml",
                      text: Binding(get: { job.sources.indices.contains(index) ? job.sources[index] : "" },
                                    set: { value in
                                        if job.sources.indices.contains(index) { job.sources[index] = value }
                                    }))
                .focused($focused, equals: index)
                .accessibilityLabel((repositories ? "GitHub profile " : "Feed address ") + String(index + 1))
                .onSubmit { if index + 1 < job.sources.count { focused = index + 1 } }
            if job.sources.count > 1 {
                IconButton("Remove source \(index + 1)", "xmark") {
                    if job.sources.indices.contains(index) { job.sources.remove(at: index) }
                }
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Matching phrases").font(.headline)
                Spacer()
                Picker("Phrase matching", selection: $input.all) {
                    Text("Any phrase").tag(false)
                    Text("All phrases").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 218)
            }
            RoutinePhraseField(title: "Keep", placeholder: repositories ? "editor, markdown, 작업" : "climate, cities, 서울",
                               phrases: $input.keep, tint: .tide)
            RoutinePhraseField(title: "Exclude", placeholder: "sponsored, weekly roundup",
                               phrases: $input.exclude, tint: .coral)
            if repositories {
                RoutinePhraseField(title: "Language", placeholder: "Swift, Rust, C++",
                                   phrases: $input.languages, tint: .iris)
            }
            if let invalidRule { warning(invalidRule) }
            Text((repositories ? "Checks names, descriptions and topics. Languages match exactly. " :
                  "Checks headlines and short excerpts. ") + "Add phrases with Return or a comma. Exclusions win.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("Keep up to")
                TextField("1–100", text: $input.maximumText)
                    .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 55)
                    .accessibilityLabel("Maximum items per digest")
                Stepper("Item limit", value: Binding(get: { max(1, min(100, input.maximum)) },
                                                      set: { input.maximumText = String($0) }), in: 1...100)
                    .labelsHidden()
                Text("per run")
                Spacer()
                Button("Preview", systemImage: "eye") { page = .preview }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
            Text("Items beyond this limit are skipped. New sources start with at most 20 items.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var preview: some View {
        if let invalid = invalidSource ?? invalidRule {
            warning(invalid)
            Button(invalidSource == nil ? "Edit filters" : "Edit sources") {
                page = invalidSource == nil ? .filters : .sources
            }
        } else {
            HStack(spacing: 10) {
                if let receipt {
                    Text("Sample from \(receipt.date.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.mutedInk).font(.callout)
                } else {
                    Text("Try this digest").font(.headline)
                }
                Spacer()
                if let loading {
                    ProgressView().controlSize(.small)
                    Button("Cancel check") { loading.cancel(); invalidate() }
                } else {
                    Button(receipt == nil ? "Check sources" : "Refresh", systemImage: "arrow.clockwise") { check() }
                        .disabled(sample != nil)
                }
            }
            if let issue { warning(issue) }
            if let receipt, let current = model.item(Routine.self, id: job.id), receipt.data.predates(current) {
                Label("This routine ran after the sample was loaded. Refresh to check for new items.",
                      systemImage: "clock.arrow.circlepath").foregroundStyle(.amber).font(.callout)
            }
            if let result {
                RoutineFeedResults(result: result, showSkipped: $showSkipped)
            } else if receipt == nil {
                RoutineSourceSummary(job: job, includeFilters: false)
                Label(repositories ? "Sends each username to api.github.com." : "Contacts each listed feed and its HTTPS redirects.",
                      systemImage: "network")
                Text("No history or notes are saved. Once a sample is loaded, changing filters recalculates the preview on this Mac.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
            .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
