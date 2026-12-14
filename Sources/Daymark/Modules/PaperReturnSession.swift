import AppKit
import DaymarkCore
import SwiftUI

/// The full raster is retained only for manual alignment. Once recognized,
/// the view keeps the small box crops. Nothing enters the database until
/// a separately reviewed group is confirmed.
@MainActor
final class PaperReturnSession: ObservableObject {
    enum Phase { case reading, align, choose, confirm, finished, unavailable }
    @Published private(set) var phase = Phase.reading
    @Published private(set) var failure: String?
    @Published private(set) var review: PaperReturnReview?
    @Published private(set) var image: PaperScan?
    @Published private(set) var alignment: PaperRaster?
    @Published private(set) var selected = Set<UUID>()
    @Published private(set) var plan: PaperReturnPlan?
    @Published private(set) var latestBatch: PaperChecklist.Batch?
    @Published var completed = Date()
    @Published var showAll = true
    private var file: URL?
    private let expected: UUID?
    private var started = false
    private var generation = UUID()
    private var operation: Task<Void, Never>?
    private weak var model: Workspace?

    init(file: URL, expected: UUID?) {
        self.file = file
        self.expected = expected
    }

    #if DEBUG
    init(preview: PaperScan, review: PaperReturnReview, model: Workspace) {
        file = nil
        expected = review.page.id
        self.model = model
        started = true
        accept(preview)
    }

    init(align: PaperRaster, review: PaperReturnReview, model: Workspace) {
        file = nil
        expected = review.page.id
        self.model = model
        alignment = align
        phase = .align
        started = true
    }
    #endif

    func start(_ model: Workspace) {
        guard !started, let file else { return }
        self.file = nil
        self.model = model
        started = true
        guard model.canUsePaper else { reject("Enable Paper return and Tasks first."); return }
        let ticket = UUID()
        generation = ticket
        phase = .reading
        operation = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                let raster = try PaperReturnFile.read(file)
                let result = try? raster.read()
                try Task.checkCancellation()
                return (raster, result)
            }
            do {
                let (raster, result) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard let self, self.generation == ticket else { return }
                if let result { self.accept(result) }
                else { self.alignment = raster; self.phase = .align }
            } catch {
                guard let self, self.generation == ticket else { return }
                self.reject("Choose one clear JPEG, PNG, HEIC, TIFF or single-page PDF up to 40 MiB.")
            }
        }
    }

    func align(_ corners: [CGPoint]) {
        guard phase == .align, let alignment else { return }
        do { accept(try alignment.read(corners: corners)) }
        catch { failure = error.localizedDescription }
    }

    private func accept(_ scan: PaperScan) {
        guard let model, model.canUsePaper else { reject("Tasks or Paper return is unavailable."); return }
        guard expected == nil || expected == scan.layout.token else {
            reject("This is a different page. Open its matching code or read the scan from All pages.")
            return
        }
        do {
            let snapshot = try model.paperService.review(scan.layout.token)
            try snapshot.validate(scan)
            alignment = nil
            review = snapshot
            image = scan
            failure = nil
            selected = []
            phase = .choose
        } catch { reject(error.localizedDescription) }
    }

    func stop() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        file = nil
        review = nil
        image = nil
        alignment = nil
        selected = []
        plan = nil
        latestBatch = nil
    }

    private func reject(_ message: String) {
        stop()
        failure = message
        phase = .unavailable
    }

    func refresh() {
        guard let model, model.canUsePaper else { reject("Tasks or Paper return is unavailable."); return }
        guard let review else { return }
        do {
            let current = try model.paperService.review(review.page.id)
            guard current != review else { return }
            guard current.page.waiting else {
                reject("This sheet was closed or completed elsewhere.")
                return
            }
            self.review = current
            selected = []
            plan = nil
            latestBatch = nil
            failure = "A task or page changed. Check the refreshed rows and choose again."
            phase = .choose
        } catch { reject(error.localizedDescription) }
    }

    func selectable(_ row: PaperReturnReview.Row) -> Bool {
        guard let image, let review, review.page.waiting, image.boxes.indices.contains(row.index),
              review.rows.indices.contains(row.index), review.rows[row.index] == row else { return false }
        return row.status == .ready && image.boxes[row.index].mark != .blank
    }

    func toggle(_ row: PaperReturnReview.Row) {
        guard phase == .choose, selectable(row) else { return }
        failure = nil
        if !selected.insert(row.id).inserted { selected.remove(row.id) }
    }

    func preview() {
        guard phase == .choose, let model, let review, let image else { return }
        do {
            plan = try model.paperService.plan(review, scan: image, selected: selected, completed: completed)
            phase = .confirm
            failure = nil
        } catch {
            failure = error.localizedDescription
            refresh()
        }
    }

    func back() {
        guard phase == .confirm else { return }
        plan = nil
        failure = nil
        phase = .choose
    }

    func confirm() {
        guard phase == .confirm, let plan, let model, model.canUsePaper else { return }
        do {
            let batch = try model.paperService.apply(plan, approved: true)
            latestBatch = batch
            selected = []
            self.plan = nil
            failure = nil
            phase = .finished
            review = try? model.paperService.review(plan.page.id)
            if review == nil { image = nil }
            model.reload()
        } catch {
            back()
            failure = error.localizedDescription
            refresh()
        }
    }

    var more: Bool {
        guard let review else { return false }
        return review.rows.contains(where: selectable)
    }

    func chooseMore() {
        guard phase == .finished, more else { return }
        failure = nil
        selected = []
        showAll = false
        completed = Date()
        phase = .choose
    }

    func undo() {
        guard phase == .finished, let latestBatch, let review, let model else { return }
        do {
            try model.paperService.undo(latestBatch, on: review)
            self.latestBatch = nil
            self.review = try model.paperService.review(review.page.id)
            self.failure = nil
            phase = .choose
            model.reload()
        } catch {
            failure = error.localizedDescription
            refresh()
        }
    }
}
