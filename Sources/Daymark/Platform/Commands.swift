import SwiftUI
import DaymarkCore

struct CommandPalette: View {
    struct Entry: Identifiable {
        let id: String
        let label: String
        let detail: String
        let symbol: String
        var hint: String? = nil
        var tag: String? = nil
        var hue: Color = .mutedInk
        var day: Date? = nil
        var hit: WorkspaceSearch.Hit? = nil
        var link: GraphSearchResult? = nil
        let action: () -> Void
    }
    private static let resultLimit = 35
    @EnvironmentObject var model: Workspace
    @State private var text = ""
    @State private var actionTarget: Entry?
    @State private var restoreID: String?
    @State private var highlight = 0
    @FocusState private var focused: Bool
    @State private var scope: WorkspaceSearch.Kind?
    @State private var results = [WorkspaceSearch.Hit]()
    @State private var writingHits = [WritingMatch]()
    @State private var rehearsalHits = [RehearsalIndex.Row]()
    @State private var answered: Query?
    @State private var pendingReturn: Submission?
    @State private var loading: Load?
    @State private var failure: Query?
    @State private var failureText = ""
    private enum Mode: Hashable { case all, connections, meaning }
    @State private var attempt = 0
    @State private var mode: Mode
    @State private var graph = GraphSearchPage(status: .needsSetup, results: [])
    private let floating: CGSize?
    private let prepare: () -> Bool
    private let cancel: (() -> Void)?

    init(initial: String = "", scope: WorkspaceSearch.Kind? = nil, linkedOnly: Bool = false,
         floating: CGSize? = nil, prepare: @escaping () -> Bool = { true }, cancel: (() -> Void)? = nil) {
        self.floating = floating
        self.prepare = prepare
        self.cancel = cancel
        _mode = State(initialValue: linkedOnly ? .connections : .all)
        _text = State(initialValue: initial)
        _scope = State(initialValue: scope)
    }

    private struct Query: Hashable {
        let text: String
        let mode: Mode
        let attempt: Int
        let memory: Bool
        let source: WorkspaceSearchSource
    }
    private struct Load {
        let source: WorkspaceSearchSource
        let worker: Task<WorkspaceSearch, Error>
    }
    private struct Submission {
        let query: Query
        let position: Int
        let entryID: String?
    }
    private var request: Query {
        Query(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
              mode: model.enabled(.memory) ? mode : .all, attempt: attempt, memory: model.enabled(.memory),
              source: WorkspaceSearchSource(model: model, scope: scope))
    }
    private var waiting: Bool { !request.text.isEmpty && request != answered }
    var entries: [Entry] {
        let request = request
        let waiting = !request.text.isEmpty && request != answered
        let connected = waiting || request.text.isEmpty ? [] : graph.results
        if request.mode != .all { return connected.map { record($0.hit, via: $0) } }
        var results: [Entry] = []
        func matches(_ value: String) -> Bool { scope == nil && (request.text.isEmpty || value.localizedCaseInsensitiveContains(request.text)) }
        for m in ModuleID.allCases where model.enabled(m) && matches(m.title) {
            results.append(Entry(id: m.id, label: m.title, detail: "Go to", symbol: m.symbol) { model.go(m) })
        }
        if model.enabled(.figures), scope == nil, !request.text.isEmpty {
            if matches("Compare bilingual figures Korean and English quantities") {
                results.append(Entry(id: "figures.new", label: "Compare figures", detail: "Bilingual figures", symbol: ModuleID.figures.symbol) {
                    model.go(.figures, section: .figureNew)
                })
            }
        }
        if model.returnAvailable, scope == nil, !request.text.isEmpty, matches("New pair of visits for a return window") {
            results.append(Entry(id: "returnWindows.new", label: "New pair", detail: "Return windows",
                                 symbol: ModuleID.returnWindows.symbol) {
                model.go(.returnWindows, section: .returnNew)
            })
        }
        if model.enabled(.briefReview), scope == nil, !request.text.isEmpty {
            if matches("New brief to check requirements") {
                results.append(Entry(id: "briefReview.new", label: "New brief", detail: "Check the brief", symbol: ModuleID.briefReview.symbol) {
                    model.go(.briefReview, section: .briefNew)
                })
            }
            if matches("Missing requirements") {
                results.append(Entry(id: "briefReview.missing", label: "Missing requirements", detail: "Check the brief", symbol: "link") {
                    model.go(.briefReview, section: .briefRows(.missing, nil))
                })
            }
        }
        if model.enabled(.writing), scope == nil, !request.text.isEmpty {
            if matches("New manuscript") {
                results.append(Entry(id: "writingNew", label: "New manuscript", detail: "Writing room", symbol: "square.and.pencil") {
                    model.go(.writing, section: .writingNew)
                })
            }
            if !waiting {
                for hit in writingHits {
                    results.append(Entry(id: hit.key, label: hit.title, detail: hit.subtitle, symbol: ModuleID.writing.symbol,
                                         tag: "Writing room", hue: .writingInk) {
                        model.go(.writing, id: hit.document, section: hit.section.map(PageSection.writingSection) ?? .main)
                    })
                }
            }
        }
        if model.enabled(.diary), scope == nil, !request.text.isEmpty {
            if matches("Find in Diary") {
                results.append(Entry(id: "diaryFind", label: "Find in Diary", detail: "Diary", symbol: "magnifyingglass") {
                    model.go(.diary, section: .diaryFind)
                })
            }
            if matches("Writing suggestions for today") {
                results.append(Entry(id: "diaryWrite", label: "Writing suggestions for today", detail: "Diary", symbol: "text.bubble") {
                    model.go(.diary, date: model.now, section: .diarySuggestions)
                })
            }
        }
        if model.enabled(.claims), model.enabled(.agents), !request.text.isEmpty, matches("Review overlapping file claims") {
            results.append(Entry(id: "claimOverlaps", label: "Review overlapping file claims", detail: "File claims",
                                 symbol: ModuleID.claims.symbol, hue: .tide) {
                model.showClaims(.blocked)
            })
        }
        if model.enabled(.questions), model.enabled(.agents), !request.text.isEmpty, scope == nil {
            if matches("Answer waiting workers") {
                results.append(Entry(id: "answerWorkers", label: "Answer waiting workers", detail: "Questions", symbol: "bubble.left") {
                    model.go(.questions)
                })
            }
            for value in model.items(WorkerChoice.self).lazy.filter({ matches($0.title) }).prefix(4) {
                results.append(Entry(id: "choice-" + value.id.uuidString, label: value.title, detail: "Questions",
                                     symbol: "list.bullet", tag: "Choice", hue: .tide) {
                    model.go(.questions, id: value.id, section: .questions(.choices))
                })
            }
        }
        if model.enabled(.desks), scope == nil, !request.text.isEmpty {
            if matches("New desk") {
                results.append(Entry(id: "newDesk", label: "New desk", detail: "Desks", symbol: ModuleID.desks.symbol) {
                    model.go(.desks, section: .deskNew)
                })
            }
            for desk in model.items(WorkDesk.self).lazy.filter({ matches($0.title) }).prefix(5) {
                results.append(Entry(id: "desk-" + desk.id.uuidString, label: desk.title, detail: "Review",
                                     symbol: ModuleID.desks.symbol, tag: "Desk", hue: desk.tint.color) {
                    model.go(.desks, id: desk.id)
                })
            }
        }
        if model.enabled(.transforms), scope == nil, !request.text.isEmpty {
            if matches("Edit by example paste columns") {
                results.append(Entry(id: "newTransform", label: "Edit by example", detail: "Paste rows", symbol: ModuleID.transforms.symbol) {
                    model.go(.transforms, section: .transformPaste)
                })
            }
            for rule in model.items(TransformRule.self).lazy.filter({ matches($0.name) }).prefix(5) {
                results.append(Entry(id: "transform-" + rule.id.uuidString, label: rule.name, detail: "Use rule",
                                     symbol: ModuleID.transforms.symbol, tag: "Transforms", hue: .iris) {
                    model.go(.transforms, id: rule.id)
                })
            }
        }
        if model.enabled(.tables), scope == nil, !request.text.isEmpty {
            for book in model.items(TableWorkbook.self).lazy.filter({ matches($0.title) || $0.findings.contains { matches($0.title) } }).prefix(5) {
                let result = book.findings.first { matches($0.title) }
                results.append(Entry(id: "table-" + book.id.uuidString, label: result?.title ?? book.title,
                                     detail: result == nil ? "Table Lab" : book.title, symbol: "tablecells", tag: "Table", hue: .tide) {
                    model.go(.tables, id: book.id, section: result.map { .tableFinding($0.id, $0.group) } ?? .main)
                })
            }
        }
        if model.enabled(.packs), scope == nil, !request.text.isEmpty {
            if matches("New reading pack") {
                results.append(Entry(id: "newPack", label: "New reading pack", detail: "Choose excerpts", symbol: ModuleID.packs.symbol) {
                    model.go(.packs, section: .packNew)
                })
            }
            for pack in model.items(PackReceipt.self).lazy.filter({ matches($0.title) }).prefix(4) {
                results.append(Entry(id: "pack-" + pack.id.uuidString, label: pack.title, detail: "Reading packs",
                                     symbol: ModuleID.packs.symbol, tag: "Pack", hue: .iris) {
                    model.go(.packs, id: pack.id)
                })
            }
        }
        if model.enabled(.listening), scope == nil, !request.text.isEmpty {
            for audio in model.items(ListeningRecording.self) {
                if matches(audio.title) {
                    results.append(Entry(id: "audio-" + audio.id.uuidString, label: audio.title, detail: "Listening room",
                                         symbol: "waveform", tag: "Audio", hue: .tide) {
                        model.go(.listening, id: audio.id)
                    })
                }
                for clip in audio.clips where matches(clip.title) {
                    results.append(Entry(id: DaymarkLink.clip(audio.id, clip.id).address, label: clip.title,
                                         detail: audio.title, symbol: "waveform", tag: clip.span.label, hue: .tide) {
                        model.go(.listening, id: audio.id, section: .listeningClip(clip.id))
                    })
                    if results.count >= 7 { break }
                }
                if results.count >= 7 { break }
            }
        }
        if model.enabled(.proofs), scope == nil, !request.text.isEmpty {
            for proof in model.items(VisualProof.self).lazy.filter({ matches($0.title) || $0.issues.contains { matches($0.title) } }).prefix(6) {
                let issue = proof.issues.first { matches($0.title) }
                results.append(Entry(id: "proof-" + proof.id.uuidString, label: issue?.title ?? proof.title,
                                     detail: issue == nil ? "Proofs" : proof.title, symbol: "viewfinder", tag: "Proof", hue: .iris) {
                    model.go(.proofs, id: proof.id, section: issue.map { .proofIssue($0.id) } ?? .main)
                })
            }
        }
        if model.enabled(.canvas), scope == nil, !request.text.isEmpty {
            for board in model.items(CanvasBoard.self).lazy.filter({ matches($0.title) }).prefix(5) {
                results.append(Entry(id: "canvas-" + board.id.uuidString, label: board.title, detail: "Canvas",
                                     symbol: "square.on.square", tag: "Canvas", hue: .tide) {
                    model.go(.canvas, id: board.id)
                })
            }
        }
        if model.enabled(.rehearsal), scope == nil, !request.text.isEmpty {
            if matches("Study due cards practice flashcards") {
                results.append(Entry(id: "startRehearsal", label: "Study due cards", detail: "Rehearsal", symbol: "play.circle") {
                    model.go(.rehearsal, section: .rehearsalStart)
                })
            }
            if matches("Study log self ratings card practice history") {
                results.append(Entry(id: "rehearsalLog", label: "Study log", detail: "Rehearsal", symbol: "clock.arrow.circlepath") {
                    model.go(.rehearsal, section: .rehearsalLog(nil))
                })
            }
            if matches("Check sources changed missing cards") {
                results.append(Entry(id: "checkRehearsal", label: "Check sources", detail: "Rehearsal", symbol: "link") {
                    model.go(.rehearsal, section: .rehearsalScope(.checkSource))
                })
            }
            if matches("New study card flashcard deck") {
                results.append(Entry(id: "newRehearsal", label: "New study card", detail: "Rehearsal", symbol: ModuleID.rehearsal.symbol) {
                    model.go(.rehearsal, section: .rehearsalNew)
                })
            }
            if !waiting {
                for row in rehearsalHits {
                    results.append(Entry(id: "rehearsal-" + row.id.uuidString, label: row.card.prompt.front,
                                         detail: row.scope.label, symbol: ModuleID.rehearsal.symbol,
                                         tag: "Rehearsal", hue: row.scope.tint) {
                        model.go(.rehearsal, id: row.id)
                    })
                }
            }
        }
        if model.enabled(.show), scope == nil, !request.text.isEmpty {
            var count = 0
            for order in model.items(ShowOrder.self) {
                let cue = matches(order.plan.title) ? nil : order.plan.cues.first { matches($0.title) }
                guard cue != nil || matches(order.plan.title) else { continue }
                results.append(Entry(id: "show-" + order.id.uuidString, label: cue?.title ?? order.plan.title,
                                     detail: cue == nil ? "Running order" : order.plan.title,
                                     symbol: ModuleID.show.symbol, tag: "Run of show", hue: .showInk) {
                    model.go(.show, id: order.id, section: cue.map { .showCue($0.id) } ?? .main)
                })
                count += 1
                if count == 5 { break }
            }
        }
        if model.enabled(.people), scope == nil, !request.text.isEmpty {
            for person in model.items(PersonRecord.self).lazy.filter({ matches($0.name) || matches($0.role) }).prefix(5) {
                results.append(Entry(id: "person-" + person.id.uuidString, label: person.name, detail: person.role,
                                     symbol: "person.crop.circle", tag: "Person", hue: .coral) {
                    model.go(.people, id: person.id)
                })
            }
        }
        if model.enabled(.goals), scope == nil, !request.text.isEmpty {
            for item in model.items(OutcomeGoal.self).lazy.filter({ matches($0.title) }).prefix(5) {
                results.append(Entry(id: "goal-" + item.id.uuidString, label: item.title, detail: "Goal",
                                     symbol: "target", tag: "Goal", hue: .iris) {
                    model.go(.goals, id: item.id)
                })
            }
        }
        if model.enabled(.proposals), scope == nil, !request.text.isEmpty {
            let queue = ChangeProposal.sorted(model.items(ChangeProposal.self))
            for item in queue.filter({ $0.missingModule(in: model) == nil && matches($0.title) }).prefix(5) {
                results.append(Entry(id: "proposal-" + item.id.uuidString, label: item.title, detail: item.statusText,
                                     symbol: ModuleID.proposals.symbol, tag: "Proposal", hue: .iris) {
                    model.go(.proposals, id: item.id)
                })
            }
        }
        if model.enabled(.habits), scope == nil, !request.text.isEmpty {
            for item in model.items(Habit.self).lazy.filter({ matches($0.title) }).prefix(5) {
                results.append(Entry(id: "habit-" + item.id.uuidString, label: item.title, detail: "Habit",
                                     symbol: item.symbol.image, tag: "Habit", hue: item.tint.color) {
                    model.go(.habits, id: item.id)
                })
            }
        }
        if model.enabled(.workspaceMap), !request.text.isEmpty, !matches("Map"),
           matches("Workspace map knowledge graph related records trace connections") {
            results.append(Entry(id: "openMap", label: "Workspace map", detail: "Workspace", symbol: ModuleID.workspaceMap.symbol) {
                model.go(.workspaceMap)
            })
        }
        if model.canSuggestTasks, matches("What fits? Find time opening free slot ready tasks") {
            results.append(Entry(id: "fit", label: "What fits?", detail: "⇧⌘F", symbol: "clock.badge.checkmark") {
                model.showFit()
            })
        }
        if !request.text.isEmpty, matches("Choose MCP tools server configuration agent access presets") {
            results.append(Entry(id: "mcpTools", label: "Choose MCP tools", detail: "Settings", symbol: "terminal") {
                model.modal = .mcpTools
            })
        }
        if !request.text.isEmpty, matches("Backup & transfer save backup export recover verify data transfer restore") {
            results.append(Entry(id: "backups", label: "Backup & transfer", detail: "Settings", symbol: "externaldrive.badge.checkmark") {
                model.go(.settings, section: .dataTools)
            })
        }
        if !request.text.isEmpty, model.enabled(.briefing) || model.enabled(.planner),
           matches("Print a plan paper planner daily worksheet PDF week export") {
            results.append(Entry(id: "paper", label: "Print a plan", detail: "PDF", symbol: "printer") {
                model.modal = .paper(model.selectedDate ?? model.now)
            })
        }
        if !request.text.isEmpty, model.canUsePaper,
           matches("Paper return new checklist print PDF scan photo checkboxes offline field") {
            results.append(Entry(id: "paperReturnNew", label: "New paper checklist", detail: "Paper return", symbol: "doc.viewfinder") {
                model.go(.paperReturn, date: model.selectedDate ?? model.now, section: .newPaper)
            })
        }
        if matches("Browse modules all modules gallery favorite navigation pin") {
            results.append(Entry(id: "moduleBrowser", label: "Browse modules", detail: "⇧⌘U", symbol: "square.grid.3x3") {
                model.modal = .moduleBrowser
            })
        }
        if matches("Daymark Guide help learn examples") {
            results.append(Entry(id: "guide", label: "Daymark Guide", detail: "⇧⌘/", symbol: "book") {
                model.modal = .guide
            })
        }
        if model.enabled(.library), matches("Recall cited passages quotes evidence sources") {
            results.append(Entry(id: "recall", label: "Recall passages", detail: "⇧⌘R", symbol: "text.quote") {
                model.modal = .recall("", project: model.enabled(.projects) ? model.activeProjectID : nil)
            })
        }
        if model.enabled(.library), matches("Decision log choices history revisions evidence") {
            results.append(Entry(id: "decisions", label: "Decision log", detail: "Library", symbol: "checkmark.seal") {
                model.openDecisions()
            })
        }
        if model.enabled(.library), matches("New decision record choice why") {
            results.append(Entry(id: "create-decision", label: "New decision", detail: "Library", symbol: "square.and.pencil") {
                model.modal = .decision(DecisionDraft())
            })
        }
        if model.enabled(.library), matches("New meeting note decisions actions") {
            results.append(Entry(id: "meeting", label: "New meeting note", detail: "⇧⌘M", symbol: "person.2") {
                model.modal = .meeting(MeetingDraft())
            })
        }
        if model.enabled(.tasks) {
            if !request.text.isEmpty, matches("Pick up work resume return task bookmark save place next step") {
                results.append(Entry(id: "handoff", label: "Pick up work", detail: "Task bookmarks", symbol: "bookmark") {
                    model.modal = .handoff(nil)
                })
            }
            if matches("Task board kanban progress schedule in progress on hold") {
                results.append(Entry(id: "taskBoard", label: "Task board", detail: "Tasks", symbol: "rectangle.split.3x1") {
                    let group = model.page == .tasks && model.location.section != .taskMap ? model.selection : model.activeProjectID
                    model.go(.tasks, id: group, section: .progressBoard)
                })
            }
            if matches("Dependency map prerequisites longest chain task links") {
                results.append(Entry(id: "taskMap", label: "Dependency map", detail: "Tasks", symbol: "point.3.connected.trianglepath.dotted") {
                    model.openTaskMap(project: model.activeProjectID)
                })
            }
            if matches("Manage saved views filters") {
                results.append(Entry(id: "views", label: "Manage saved views", detail: "Tasks", symbol: "rectangle.stack") {
                    model.modal = .views
                })
            }
            if scope == nil && request.text.isEmpty {
                for rule in model.taskViews + TaskViewRule.starters {
                    results.append(Entry(id: "view-" + rule.id.uuidString, label: rule.name, detail: "Task view", symbol: rule.taskViewSymbol) {
                        model.go(.tasks, id: rule.id)
                    })
                }
            }
            if !request.text.isEmpty, matches("Copy from Reminders import Reminders Copy from Apple Reminders") {
                results.append(Entry(id: "copyReminders", label: "Copy from Reminders", detail: "Tasks", symbol: "list.bullet.circle") {
                    model.modal = .copyReminders(model.enabled(.projects) ? model.activeProjectID : nil)
                })
            }
            if matches("Add a list of tasks paste checklist") {
                results.append(Entry(id: "batch", label: "Add a list of tasks", detail: "⇧⌘L", symbol: "text.badge.plus") {
                    model.modal = .batch(model.activeProjectID, "")
                })
            }
            if matches("Triage tasks inbox overdue") {
                results.append(Entry(id: "triage", label: "Triage tasks", detail: "⇧⌘I", symbol: "tray") { model.modal = .triage(model.activeProjectID) })
            }
            if matches("Task templates reuse") {
                results.append(Entry(id: "templates", label: "Task templates", detail: "⇧⌘T", symbol: "square.on.square") { model.modal = .templates([], model.activeProjectID) })
            }

        }
        if model.enabled(.tasks) || model.enabled(.projects) {
            if matches("New project") {
                results.append(Entry(id: "newProject", label: "New project", detail: "⇧⌘N", symbol: "folder.badge.plus") {
                    model.modal = .project(Project(name: ""))
                })
            }
        }
        if model.enabled(.tasks), model.enabled(.projects), matches("Plan from outline") || matches("New project plan") {
            results.append(Entry(id: "outline", label: "Plan from outline", detail: "Projects", symbol: "list.bullet.indent") {
                model.modal = .projectPlan(nil)
            })
        }
        if model.enabled(.forecast) && !text.isEmpty && matches("Try a new task forecast capacity workload deadline") {
            results.append(Entry(id: "forecastTrial", label: "Try a new task", detail: "Forecast", symbol: "timer") {
                model.go(.forecast, section: .forecastTrial)
            })
        }
        if model.enabled(.focus) && !text.isEmpty && matches("Mini Focus floating timer") {
            results.append(Entry(id: "miniFocus", label: "Mini Focus", detail: "⇧⌘0", symbol: "pip.enter") {
                model.showMiniFocus?(model.currentSession?.taskID)
            })
        }
        if model.enabled(.agents) && !text.isEmpty {
            if matches("Agent playbooks prompts instructions reusable") {
                results.append(Entry(id: "playbooks", label: "Agent playbooks", detail: "Agents", symbol: "text.book.closed") {
                    model.modal = .playbooks(nil)
                })
            }
            if matches("Delegate to team") {
                results.append(Entry(id: "team", label: "Delegate to team", detail: "Agents", symbol: "person.2") { model.modal = .team(nil) })
            }
        }
        if !waiting && !request.text.isEmpty {
            let direct = self.results.map { record($0) }
            let ids = Set(direct.map(\.id))
            let via = connected.filter { !ids.contains($0.hit.kind.rawValue + $0.hit.id.uuidString) }
            results += direct
            for match in via.prefix(6) { results.append(record(match.hit, via: match)) }
        }
        if !waiting && model.enabled(.tasks), scope == nil || scope == .task {
            results.append(Entry(id: "new", label: request.text.isEmpty ? "New task" : "Create “"+request.text+"”", detail: "Task", symbol: "plus") {
                if request.text.isEmpty { model.modal = .capture }
                else { model.modal = .selection(request.text) }
            })
        }
        return results
    }

    private func record(_ hit: WorkspaceSearch.Hit, via link: GraphSearchResult? = nil) -> Entry {
        let kind = hit.kind
        let image = kind == .task && hit.done ? "checkmark.circle.fill" : kind.image
        return Entry(id: kind.rawValue + hit.id.uuidString, label: hit.title,
                     detail: kind.name, symbol: image, hint: link?.detail ?? hit.detail, tag: hit.tag, hue: kind.tint, day: hit.day, hit: hit, link: link) {
            if kind == .milestone {
                model.go(.projects, id: hit.projectID, date: hit.day)
            } else if let destination = DaymarkLink.Kind(rawValue: kind.rawValue) {
                model.modal = nil
                do { try model.open(.record(destination, hit.id)) }
                catch { model.report(error) }
            }
        }
    }

    /// Multiple rapid searches can share a single pending cold read.
    private func load(_ source: WorkspaceSearchSource) async throws -> WorkspaceSearch {
        if let loading, loading.source == source { return try await loading.worker.value }
        loading?.worker.cancel()
        let worker = Task { @MainActor [model] in try await source.snapshot(in: model) }
        loading = Load(source: source, worker: worker)
        return try await worker.value
    }

    private func connected(_ query: Query) async -> GraphSearchPage {
        let empty = GraphSearchPage(status: .needsSetup, results: [])
        guard query.memory, !query.text.isEmpty else { return empty }
        if query.text.utf8.count > 1200 { return .init(status: .tooLong, results: []) }
        // Only a deliberate switch to Meaning may wake an on-device encoder.
        // Coalesce edits before doing inference, including IME composition.
        do { try await Task.sleep(for: .milliseconds(query.mode == .meaning ? 330 : 95)) } catch { return empty }
        guard query == request, !Task.isCancelled else { return empty }
        return await model.graphSearchPage(query.text, only: query.source.scope,
                                           limit: query.mode == .connections ? Self.resultLimit : 12, byMeaning: query.mode == .meaning)
    }

    private func find(_ query: Query) async {
        guard query == request, !Task.isCancelled else { return }
        failure = nil
        // Returning from Actions can restart the same search. Keep Return
        // queued until the refreshed results for this request are ready.
        answered = nil
        graph = GraphSearchPage(status: .needsSetup, results: [])
        if loading?.source != query.source {
            loading?.worker.cancel()
            loading = nil
        }
        guard !query.text.isEmpty else {
            loading?.worker.cancel()
            loading = nil
            results = []
            answered = query
            return
        }
        do {
            // Coalesce pending text changes for one frame. Enter works
            // immediately for page commands, even during a large read.
            try await Task.sleep(for: .milliseconds(16))
            guard query == request else { return }
            if query.mode != .all {
                let page = await connected(query)
                guard !Task.isCancelled, query == request else { return }
                graph = page
                results = []
                finish(query)
                return
            }
            async let links = connected(query)
            let data = try await load(query.source)
            guard !Task.isCancelled, query == request else { return }
            let matches = await data.matching(query.text, only: query.source.scope, limit: Self.resultLimit,
                                              excluding: query.source.hidden)
            guard !Task.isCancelled, query == request else { return }
            model.tick()
            guard query == request else { return }
            if query.source.scope == nil, model.enabled(.rehearsal) {
                let index = try await model.rehearsalCache.read(in: model, revision: query.source.revision)
                let matchingCards = await Task.detached {
                    Array(index.cards(.all, query: query.text).prefix(5))
                }.value
                guard !Task.isCancelled, query == request else { return }
                rehearsalHits = matchingCards
            } else { rehearsalHits = [] }
            if query.source.scope == nil, model.enabled(.writing) {
                try await model.prepareSearchRecords(Manuscript.self, for: query.source.revision)
                let books = model.items(Manuscript.self)
                let found = await Task.detached { WritingMatch.search(books, query: query.text) }.value
                guard !Task.isCancelled, query == request else { return }
                writingHits = found
            } else { writingHits = [] }
            let page = await links
            guard !Task.isCancelled, query == request else { return }
            graph = page
            results = matches
            finish(query)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, query == request else { return }
            pendingReturn = nil
            failureText = error.localizedDescription
            failure = query
            loading = nil
        }
    }

    private func finish(_ query: Query) {
        answered = query
        let fresh = entries
        highlight = min(highlight, max(fresh.count - 1, 0))
        if let pending = pendingReturn, pending.query == query {
            pendingReturn = nil
            if let id = pending.entryID { choose(fresh.first(where: { $0.id == id })) }
            else if !fresh.isEmpty { choose(fresh[min(pending.position, fresh.count - 1)]) }
        }
    }

    private func choose(_ entry: Entry?) {
        guard let entry, entry.link?.isCurrent(in: model) != false else {
            pendingReturn = nil
            model.reload()
            return
        }
        if prepare() { entry.action() }
    }

    private func submit() {
        let query = request
        let current = entries
        let entry = current.indices.contains(highlight) ? current[highlight] : nil
        if waiting {
            if let restoreID {
                pendingReturn = Submission(query: query, position: highlight, entryID: restoreID)
            } else if let entry { choose(entry) }
            else if query != failure { pendingReturn = Submission(query: query, position: highlight, entryID: nil) }
            return
        }
        // An external editor can save just before Return. Resolve the same
        // record again, never an unrelated row that took its position.
        if !query.text.isEmpty { model.tick() }
        if query != request {
            guard query.source.hidden == request.source.hidden else { return }
            pendingReturn = Submission(query: request, position: highlight, entryID: entry?.id == "new" ? nil : entry?.id)
        } else if let entry { choose(entry) }
    }

    var body: some View {
        Group {
            if let entry = actionTarget, let target = entry.hit {
                SearchActionPanel(hit: target, prepare: {
                    guard entry.link?.isCurrent(in: model) != false else {
                        actionTarget = nil
                        model.reload()
                        return false
                    }
                    return prepare()
                }) {
                    let id = target.kind.rawValue + target.id.uuidString
                    restoreID = id
                    highlight = entries.firstIndex { $0.id == id } ?? 0
                    actionTarget = nil
                }
            } else { palette }
        }.onDisappear { loading?.worker.cancel(); loading = nil; pendingReturn = nil }
    }

    private func showActions(_ entry: Entry) {
        pendingReturn = nil
        model.tick()
        guard entry.hit != nil, entry.link?.isCurrent(in: model) != false else { model.reload(); return }
        actionTarget = entry
        focused = false
    }

    @ViewBuilder private var palette: some View {
        let query = request
        let list = entries
        let terms = WorkspaceSearch.tokens(query.text).filter { !$0.hasPrefix("#") }
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if floating != nil { DaymarkSymbol(size: 27) }
                else { Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk) }
                TextField(prompt(for: query.mode), text: $text)
                    .focused($focused).textFieldStyle(.plain).font(.system(size: 17))
                    .onSubmit(submit)
                    .onChange(of: query) { _, current in
                        restoreID = nil
                        highlight = 0
                        if let pending = pendingReturn, pending.query != current {
                            let sameInput = pending.query.text == current.text &&
                                pending.query.source.scope == current.source.scope && pending.query.mode == current.mode &&
                                pending.query.source.hidden == current.source.hidden
                            pendingReturn = sameInput ? Submission(query: current, position: pending.position, entryID: pending.entryID) : nil
                        }
                        if let scope, current.source.hidden.contains(scope) { self.scope = nil }
                    }
                    .onKeyPress(.upArrow) {
                        restoreID = nil
                        highlight = max(0, highlight - 1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        restoreID = nil
                        let upper = waiting ? entries.count + Self.resultLimit : entries.count - 1
                        highlight = max(0, min(upper, highlight + 1))
                        return .handled
                    }
                LayoutRepairMenu(text: $text) { focused = true }
                Menu {
                    Picker("Search in", selection: $scope) {
                        Text("Everything").tag(WorkspaceSearch.Kind?.none)
                        ForEach(WorkspaceSearch.Kind.allCases.filter { $0.available(in: model) }, id: \.self) { kind in
                            Label(kind.name, systemImage: kind.image).tag(Optional(kind))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(scope?.name ?? "All", systemImage: scope?.image ?? "line.3.horizontal.decrease.circle")
                }.fixedSize().help("Limit results to one kind of item")
                    .accessibilityLabel("Search in").accessibilityValue(scope?.name ?? "Everything")
                Button("Esc") {
                    if let cancel { cancel() } else { model.modal = nil }
                }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 8)
            if query.memory { connectionBar(query: query) }
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    if failure == query {
                        VStack(spacing: 12) {
                            EmptyPanel("Search unavailable", symbol: "exclamationmark.triangle",
                                       message: failureText)
                            Button("Try again") { model.reload() }
                        }.padding()
                    } else if list.isEmpty && !waiting {
                        if query.mode != .all { connectionEmpty(query) }
                        else { EmptyPanel("No results", symbol: "magnifyingglass", message: "Try another phrase or choose Everything.") }
                    }
                    LazyVStack(spacing: 3) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                            Button {
                                guard request == query else { return }
                                choose(entry)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.symbol).foregroundStyle(entry.hue).frame(width: 19)
                                    VStack(alignment: .leading, spacing: 3) {
                                        marked(entry.label, terms: terms).lineLimit(1)
                                        if let hint = entry.hint, !hint.isEmpty {
                                            marked(hint, terms: terms).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    if entry.link?.byMeaning == true {
                                        InfoTag("Similar", symbol: "waveform", color: .iris, dense: true)
                                    } else if entry.link != nil {
                                        InfoTag("Linked", symbol: "link", color: .tide, dense: true)
                                    } else if let tag = entry.tag {
                                        InfoTag(tag, symbol: "number", color: .tide, dense: true).frame(maxWidth: 100, alignment: .trailing)
                                    } else if let day = entry.day {
                                        let today = Calendar.current.isDate(day, inSameDayAs: model.now)
                                        InfoTag(today ? "Today" : day.formatted(.dateTime.month(.abbreviated).day()),
                                                symbol: "calendar", color: .mutedInk, dense: true)
                                            .fixedSize().help(day.formatted(date: .long, time: .omitted))
                                    }
                                    InfoTag(entry.detail, color: entry.hue, dense: true).fixedSize()
                                        .frame(width: floating == nil ? 92 : 108, alignment: .trailing)
                                    Color.clear.frame(width: 17, height: 17)
                                }.padding(.horizontal, 11).frame(height: entry.hint == nil ? 36 : 51)
                                    .background(index == highlight ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.id(entry.id).buttonStyle(.plain)
                                .contextMenu {
                                    if entry.hit != nil {
                                        Button("Show actions", systemImage: "ellipsis.circle") { showActions(entry) }
                                    }
                                }
                                .accessibilityAddTraits(index == highlight ? .isSelected : [])
                                .overlay(alignment: .trailing) {
                                    if let hit = entry.hit {
                                        Button {
                                            guard request == query else { return }
                                            showActions(entry)
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 13, weight: .semibold))
                                                .frame(width: 34, height: 32).contentShape(Rectangle())
                                        }.buttonStyle(.plain).foregroundStyle(index == highlight ? Color.brand : .mutedInk)
                                            .help("Actions for " + hit.title).accessibilityLabel("Actions for " + hit.title)
                                    }
                                }
                                .onHover { if $0 && request == query { highlight = index } }
                        }
                    }
                }.onChange(of: highlight, initial: true) {
                    if list.indices.contains(highlight) { scroller.scrollTo(list[highlight].id) }
                }.onChange(of: list.first?.id) {
                    if list.indices.contains(highlight) { scroller.scrollTo(list[highlight].id, anchor: .top) }
                }
            }.frame(height: max(130, (floating?.height ?? 452) - (query.memory ? 174 : 134)))
            Divider()
            footer(query: query, entries: list)
        }.padding(18).frame(width: floating?.width ?? 570).onAppear { model.tick(); focused = true }
            .task(id: query) {
                if let scope, query.source.hidden.contains(scope) { self.scope = nil; return }
                await find(query)
                if let id = restoreID, query == request, !Task.isCancelled {
                    highlight = entries.firstIndex { $0.id == id } ?? 0
                    restoreID = nil
                }
            }
    }

    private func prompt(for mode: Mode) -> String {
        switch mode {
        case .all: "Search tasks, notes, projects and pages"
        case .connections: "Find linked records"
        case .meaning: "Describe what you remember"
        }
    }

    private func connectionBar(query: Query) -> some View {
        HStack(spacing: 7) {
            filter(.connections, active: query.mode, label: "Connections", icon: "point.3.connected.trianglepath.dotted",
                   key: "⌘G", color: .tide)
                .keyboardShortcut("g")
                .help("Find linked records in Memory. Press ⌘G again for all results.")
            filter(.meaning, active: query.mode, label: "Meaning", icon: "waveform", key: "⌘Y", color: .iris)
                .keyboardShortcut("y")
                .help("Search by meaning with on-device embeddings as you type. Press ⌘Y again for all results.")
            Spacer(minLength: 0)
            Label("On this Mac", systemImage: "lock").foregroundStyle(.mutedInk).lineLimit(1)
        }.padding(.horizontal, 6).font(.system(size: 12))
    }

    private func filter(_ choice: Mode, active: Mode, label: String, icon: String, key: String, color: Color) -> some View {
        let selected = choice == active
        return Button {
            pendingReturn = nil
            mode = mode == choice ? .all : choice
            focused = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : icon)
                Text(label).fontWeight(.semibold)
                Text(key).font(.system(size: 11)).opacity(0.8)
            }
            .foregroundStyle(selected ? Color.white : color)
            .padding(.vertical, 5).padding(.horizontal, 9)
            .background(selected ? color : color.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).fixedSize()
            .accessibilityLabel(label).accessibilityValue(selected ? "On" : "Off")
    }

    @ViewBuilder private func connectionEmpty(_ query: Query) -> some View {
        if graph.status == .tooLong {
            EmptyPanel("Shorten your search", symbol: "text.magnifyingglass", message: "Try one sentence or a shorter phrase.")
        } else if query.mode == .meaning {
            MeaningSearchEmpty(status: graph.status, hasQuery: !query.text.isEmpty, retry: { attempt += 1 }) {
                if prepare() { model.go(.memory, section: $0 ? .memorySettings : .memoryHome) }
            }
        } else if query.text.isEmpty {
            EmptyPanel("Search connections", symbol: "point.3.connected.trianglepath.dotted",
                       message: "Type a topic to find records linked to it through Memory.")
        } else if graph.status != .ready {
            VStack(spacing: 10) {
                EmptyPanel(graph.status == .needsSetup ? "Choose sources in Memory" : "Refresh Memory",
                           symbol: "point.3.connected.trianglepath.dotted",
                           message: "Search uses a current local index. Open Memory to review sources and update it.")
                Button("Open Memory") {
                    if prepare() { model.go(.memory, section: .memoryHome) }
                }
            }
        } else {
            EmptyPanel("No connected records", symbol: "link",
                       message: "Try a different topic or press ⌘G to include direct matches.")
        }
    }

    private func footer(query: Query, entries: [Entry]) -> some View {
        let creating = entries.indices.contains(highlight) && entries[highlight].id == "new"
        let count = entries.count - (entries.last?.id == "new" ? 1 : 0)
        return HStack(spacing: 17) {
            if failure == query {
                Label("Search unavailable", systemImage: "exclamationmark.circle").foregroundStyle(.amber)
            } else if waiting {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("Searching…")
                }
            } else if query.mode == .meaning {
                Text(count > 0 ? (count == 1 ? "1 similar record" : "\(count) similar records") : "Local embeddings")
                    .monospacedDigit()
            } else if query.text.isEmpty && (scope == nil || scope == .task || scope == .note) {
                Text("Type # to find a tag")
            } else if query.text.isEmpty {
                Text("Type to search")
            } else if count > 0 {
                Text(count == 1 ? "1 match" : "Showing \(count) matches").monospacedDigit()
            } else if creating {
                Text("No matches")
            }
            Spacer()
            if entries.indices.contains(highlight), let hit = entries[highlight].hit {
                Button {
                    // SwiftUI can keep the shortcut handler while the highlighted row changes.
                    let current = self.entries
                    guard current.indices.contains(highlight), current[highlight].hit != nil else { return }
                    showActions(current[highlight])
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "ellipsis.circle")
                        Text("Actions")
                        Text("⌘J").font(.system(size: 11, weight: .medium)).padding(.horizontal, 4)
                            .background(Color.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    }.foregroundStyle(.brand).padding(.vertical, 3).contentShape(Rectangle())
                }.keyboardShortcut("j").buttonStyle(.plain).help("Actions for " + hit.title)
            }
            if entries.count > 1 {
                Label("Move", systemImage: "arrow.up.arrow.down")
                    .accessibilityLabel("Use the arrow keys to move between matches")
            }
            if !entries.isEmpty {
                Label(creating ? "Open draft" : "Open", systemImage: "return")
                    .accessibilityLabel(creating ? "Return starts a task draft" : "Return opens the selected item")
            }
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            .frame(height: 16).padding(.horizontal, 8)
    }

    private func marked(_ value: String, terms: [String]) -> Text {
        var highlighted = AttributedString(value)
        for token in terms {
            if let part = highlighted.range(of: token, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) {
                highlighted[part].inlinePresentationIntent = .stronglyEmphasized
                highlighted[part].foregroundColor = Color.brand
            }
        }
        return Text(highlighted)
    }
}

struct ShortcutSheet: View {
    @Environment(\.dismiss) var dismiss
    let shortcuts = [
        ("Capture a task","⌘ N"),("Search and jump","⌘ K"),("Actions for a search result","⌘ J"),("Open Settings","⌘ ,"),
        ("New meeting note","⇧ ⌘ M"),("Add a list of tasks","⇧ ⌘ L"),("Triage tasks","⇧ ⌘ I"),("Task templates","⇧ ⌘ T"),("What fits?","⇧ ⌘ F"),
        ("Mini Focus","⇧ ⌘ 0"),("Go back","⌘ ["),("Go to a page","⌘ 1 – 9"),("Show or hide the sidebar","⌃ ⌘ S"),
        ("Recall passages","⇧ ⌘ R"),("Browse modules","⇧ ⌘ U"),("Daymark Guide","⇧ ⌘ /"),("Undo the last offered change","⌘ Z"),("Close a sheet","Esc")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Keyboard shortcuts").font(.title2.bold())
            ForEach(shortcuts, id: \.0) { pair in
                HStack { Text(pair.0); Spacer(); Text(pair.1).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary) }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 425)
    }
}
