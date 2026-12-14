import SwiftUI
import DaymarkCore

/// A window owns one unsaved draft. The only state a transport task captures
/// is its own run identifier and a database connection. There is no task or
/// note context and no restoration map in AgentRun.
@MainActor
final class PrivateDraftSession: ObservableObject {
    enum Stage: Equatable {
        case compose, marking, preview, waiting, paste, review

        var step: Int {
            switch self {
            case .compose: return 0
            case .marking: return 1
            case .preview, .waiting: return 2
            case .paste, .review: return 3
            }
        }
        var label: String {
            switch self {
            case .compose: return "Writing"
            case .marking: return "Protect details"
            case .preview: return "Check the request"
            case .waiting: return "Awaiting reply"
            case .paste: return "Check the reply"
            case .review: return "Review wording"
            }
        }
    }

    @Published private(set) var stage = Stage.compose
    @Published private(set) var generation = UUID()
    @Published var text = ""
    @Published private(set) var document: PrivateDraft?
    @Published private(set) var hints: [NSRange] = []
    @Published private(set) var repeatRange: NSRange?
    @Published private(set) var edit = PrivateDraft.Edit.courteous
    @Published private(set) var example = false
    @Published private(set) var exchange: DraftExchange?
    @Published private(set) var submission: DraftExchange.Submission?
    @Published private(set) var runID: UUID?
    @Published private(set) var issue: String?
    @Published private(set) var review: DraftExchange.Review?
    @Published private(set) var kept = Set<Int>()
    @Published var pasted = ""
    @Published var checkedMessage = false
    @Published var showValues = false {
        didSet { if !showValues { checkedMeaning = false } }
    }
    @Published var checkedMeaning = false
    @Published var showChanges = false
    private var pending: Task<Void, Never>?
    private var service: AgentService?

    var active: Bool { stage != .compose || !text.isEmpty }
    var count: Int { document?.ranges.count ?? 0 }
    var canPreview: Bool { stage == .marking && count > 0 && repeatRange == nil }
    var canCopy: Bool { stage == .review && showValues && checkedMeaning && review != nil }

    func dismissIssue() { issue = nil }

    func editOriginal(_ value: String) {
        guard stage == .compose else { return }
        text = value
        if let document, !document.source.utf8.elementsEqual(value.utf8) {
            self.document = nil
            hints = []
            repeatRange = nil
            example = false
        }
        issue = nil
    }

    func start() {
        guard stage == .compose else { return }
        do {
            let doc = try PrivateDraft(text)
            text = doc.source
            if let document, document.source.utf8.elementsEqual(doc.source.utf8) { install(document) }
            else { install(doc); example = false }
            stage = .marking
        } catch { issue = error.localizedDescription }
    }

    /// Both sides of this example are authored locally. Only this exact
    /// sample can use an example reply. The user's own text has no simulator.
    func tryExample() {
        guard !active else { return }
        do {
            let doc = try Self.sample()
            text = doc.source
            install(doc)
            example = true
            stage = .marking
        } catch { issue = error.localizedDescription }
    }

    private static func sample() throws -> PrivateDraft {
        var draft = try PrivateDraft("""
        Hi Hana,

        Can you get the revised bid of ₩840,000 from Jae by Friday?
        Let me know if the price has changed.
        """)
        for item in ["Hana", "₩840,000", "Jae", "Friday"] {
            try draft.protect((draft.source as NSString).range(of: item))
        }
        return draft
    }

    private func install(_ draft: PrivateDraft) {
        document = draft
        repeatRange = draft.exposedRepeat
        hints = draft.suggestions()
        issue = nil
    }

    func protect(_ range: NSRange, allMatches: Bool = false) {
        guard stage == .marking, var draft = document else { return }
        do {
            try draft.protect(range, allMatches: allMatches)
            install(draft)
        } catch { issue = error.localizedDescription }
    }

    func remove(_ range: NSRange) {
        guard stage == .marking, var draft = document else { return }
        draft.remove(range)
        install(draft)
    }

    func preview(_ change: PrivateDraft.Edit? = nil, destination: AgentProfile? = nil) {
        guard stage == .marking || stage == .preview, let document else { return }
        checkedMessage = false
        do {
            let chosen = example ? .courteous : change ?? edit
            let exchange = try document.preview(chosen)
            if example {
                guard document == (try Self.sample()) else {
                    throw DaymarkError("Restore the four example details to use the example reply. Choose Back to edit the draft yourself.")
                }
            }
            let next = try (example ? nil : destination).map { try exchange.submission(to: $0) }
            edit = chosen
            self.exchange = exchange
            submission = next
            stage = .preview
            issue = nil
        } catch {
            resetExchange()
            stage = .marking
            issue = error.localizedDescription
        }
    }

    func back() {
        switch stage {
        case .compose, .waiting: return
        case .marking:
            stage = .compose
        case .preview, .paste, .review:
            stage = .marking
            resetExchange()
        }
        issue = nil
    }

    private func resetExchange() {
        exchange = nil
        submission = nil
        runID = nil
        review = nil
        pasted = ""
        kept.removeAll()
        showChanges = false
        showValues = false
        checkedMessage = false
        checkedMeaning = false
    }

    func clear() {
        stopWaiting()
        resetExchange()
        document = nil
        text = ""
        hints = []
        repeatRange = nil
        issue = nil
        edit = .courteous
        generation = UUID()
        example = false
        stage = .compose
    }

    func agentsOff() {
        guard submission != nil else { return }
        if stage == .waiting { stopWaiting() }
        if stage == .preview {
            resetExchange()
            stage = .marking
            issue = "Agents is off. Preview a new request for manual exchange."
        } else {
            submission = nil
            runID = nil
        }
    }

    /// No default or keyboard action can send a request. An explicit click
    /// must follow the on-screen destination and complete message review.
    func proceed(in model: Workspace) {
        guard stage == .preview, checkedMessage, model.enabled(.drafts), let exchange else { return }
        checkedMessage = false
        issue = nil
        if example {
            guard let document, let sample = try? Self.sample(), sample == document, submission == nil else { return }
            // The example deliberately changes one preposition. Its marker
            // remains valid, so only a human reading the sentence can catch it.
            pasted = exchange.block.replacingOccurrences(of: "Can you get", with: "Could you please request")
                .replacingOccurrences(of: " by ", with: " after ")
                .replacingOccurrences(of: "Let me know", with: "I’d appreciate an update")
            stage = .paste
            checkReply()
            return
        }
        guard !model.isPreview else {
            issue = "Real requests and clipboard changes are unavailable in previews."
            return
        }
        if let submission {
            guard model.enabled(.agents) else { agentsOff(); return }
            do {
                let worker = AgentService(database: model.db)
                let id = try worker.prepareDraft(submission).id
                service = worker
                runID = id
                stage = .waiting
                model.reload()
                pending = Task { [weak self, weak model] in
                    do {
                        let result = try await worker.execute(id)
                        guard !Task.isCancelled, let self, self.runID == id, self.stage == .waiting else { return }
                        self.pending = nil
                        self.service = nil
                        model?.reload()
                        if result.status == .completed {
                            self.pasted = result.output
                            self.stage = .paste
                            self.checkReply()
                        } else {
                            self.failedRequest(result.summary)
                        }
                    } catch {
                        guard !Task.isCancelled, let self, self.runID == id, self.stage == .waiting else { return }
                        self.pending = nil
                        self.service = nil
                        model?.reload()
                        self.failedRequest("The request stopped. Check the run in Agents before trying again.")
                    }
                }
            } catch {
                model.reload()
                issue = error.localizedDescription
            }
        } else {
            guard Self.writeClipboard(exchange.message) else { issue = "Couldn’t copy this request."; return }
            stage = .paste
            model.toast("Masked request copied")
        }
    }

    func stopWaiting() {
        guard stage == .waiting else { return }
        pending?.cancel()
        if let runID, let service { _ = try? service.cancel(runID) }
        pending = nil
        service = nil
        failedRequest("Request stopped. The provider may have received the masked message.")
    }

    private func failedRequest(_ problem: String) {
        resetExchange()
        stage = .marking
        issue = problem
    }

    #if DEBUG
    func fixtureReply(_ reply: String, in model: Workspace) {
        guard stage == .preview, model.isPreview else { return }
        pasted = reply
        stage = .paste
        checkReply()
    }
    #endif

    func checkReply() {
        guard stage == .paste, let exchange else { return }
        do {
            review = try exchange.check(pasted)
            kept.removeAll()
            showValues = false
            checkedMeaning = false
            stage = .review
            issue = nil
        } catch {
            review = nil
            issue = error.localizedDescription
        }
    }

    func chooseOriginal(_ id: Int, keep: Bool) {
        guard stage == .review, review?.changes.contains(where: { $0.id == id }) == true else { return }
        if keep { kept.insert(id) } else { kept.remove(id) }
        checkedMeaning = false
    }

    func copyResult(in model: Workspace) {
        guard canCopy, model.enabled(.drafts), let review, !model.isPreview else { return }
        let output = review.combining(keepOriginal: kept).map(\.text).joined()
        guard Self.writeClipboard(output) else { issue = "Couldn’t copy this draft."; return }
        showValues = false
        issue = nil
        model.toast("Restored draft copied to this Mac")
    }

    private static func writeClipboard(_ value: String) -> Bool {
        let board = NSPasteboard.general
        let item = NSPasteboardItem()
        guard item.setString(value, forType: .string) else { return false }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects([item])
    }
}
