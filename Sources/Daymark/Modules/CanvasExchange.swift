import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

private let canvasFileType = UTType(filenameExtension: "canvas") ?? .json

struct CanvasImportSheet: View {
    @EnvironmentObject private var model: Workspace
    let save: CanvasSave
    @State private var review: CanvasInterchange.Review?
    @State private var title: String
    @State private var arrange = false
    @State private var loading = false
    @State private var problem = ""

    init(review: CanvasInterchange.Review? = nil, save: @escaping CanvasSave) {
        self.save = save
        _review = State(initialValue: review)
        _title = State(initialValue: review?.board.title ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Import JSON Canvas", systemImage: "square.and.arrow.down")
                .font(.title3.weight(.semibold))
            if !problem.isEmpty {
                Text(problem).foregroundStyle(.coral).font(.callout).lineLimit(3).help(problem)
            }
            if let review {
                let board = arrange ? review.board.arranged() : review.board
                TextField("Canvas name", text: $title).textFieldStyle(.roundedBorder)
                CanvasExchangeSummary(board: board, summary: "Creates a new canvas of sticky notes. Your other boards stay intact.")
                Toggle("Arrange cards to avoid overlap", isOn: $arrange)
                    .disabled(board.cards.count < 2)
                if review.externalCards > 0 {
                    Label("Paths and URLs become plain text. Daymark leaves their files and websites closed.", systemImage: "link")
                }
                if review.groups > 0 {
                    Label("Groups become cards with their names. Background images stay in the original file.", systemImage: "rectangle.3.group")
                }
                if review.simplifiedArrows > 0 {
                    Label("Plain and double-ended lines become single arrows from start to end.", systemImage: "arrow.right")
                }
                if review.repositioned, !arrange {
                    Label("The layout was recentered to fit Daymark.", systemImage: "viewfinder")
                }
                CanvasFormActions(title: "Import canvas", enabled: !loading && (1...100).contains(title.trimmingCharacters(in: .whitespacesAndNewlines).count)) {
                    var copy = board
                    copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(copy, nil, "Canvas imported")
                }
            } else {
                Text("Choose a .canvas file up to 2 MB. Review the layout here before saving a new board.")
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Up to 96 cards and 192 arrows", systemImage: "square.on.square")
                    Label("640 characters per card and 40 per arrow", systemImage: "textformat.size")
                    Label("One card size and five sticky note colors", systemImage: "paintpalette")
                    Label("Files and links stay as plain text", systemImage: "lock")
                }.foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading).panel()
                HStack {
                    if loading { ProgressView().controlSize(.small) }
                    CanvasFormActions(title: "Choose file…", enabled: !loading, submit: choose)
                }
            }
        }
        .font(.callout)
    }

    private func choose() {
        guard !model.isPreview, model.enabled(.canvas) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [canvasFileType, .json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Review"
        panel.message = "Preview a JSON Canvas file. Existing boards stay intact."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loading = true
        problem = ""
        Task { @MainActor in
            defer { loading = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try CanvasInterchange.read(url) }.value
                title = result.board.title
                review = result
            } catch { problem = error.localizedDescription }
        }
    }
}

struct CanvasExportSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: CanvasBoard
    @State private var includeTitles = false
    @State private var problem = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Export JSON Canvas", systemImage: "square.and.arrow.up").font(.title3.weight(.semibold))
            CanvasExchangeSummary(board: board, summary: "A readable .canvas file with this layout, sticky text and arrow labels.")
            CanvasSourceView(board: board) { cards in
                let records = cards.compactMap(\.record)
                let titles = includeTitles ? Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.title) }) : [:]
                VStack(alignment: .leading, spacing: 12) {
                    if cards.contains(where: { $0.card.reference != nil }) {
                        Toggle("Include linked titles", isOn: $includeTitles).disabled(records.isEmpty)
                        if includeTitles, !records.isEmpty {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(records) { record in
                                        Label(record.title, systemImage: record.id.kind.symbol)
                                            .lineLimit(2).help(record.title)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(height: min(105, CGFloat(records.count * 36))).panel(padding: 10)
                        }
                        Text(includeTitles
                             ? "Only visible titles are shared. Missing and disabled records keep a type label."
                             : "Linked records appear as type labels such as Task or Note.")
                            .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                    Label("Record IDs, dates, source bodies and saved versions stay private.", systemImage: "lock")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    if !problem.isEmpty {
                        Text(problem).foregroundStyle(.coral).lineLimit(3).help(problem)
                    }
                    HStack {
                        if saving { ProgressView().controlSize(.small) }
                        CanvasFormActions(title: "Choose location…", enabled: !saving && model.enabled(.canvas)) {
                            export(titles: titles)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 72)
        }
        .font(.callout).disabled(saving)
    }

    private func export(titles: [WorkReference: String]) {
        guard !model.isPreview, model.enabled(.canvas) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [canvasFileType]
        panel.nameFieldStringValue = "Daymark.canvas"
        panel.message = "Choose a private location. This text file can be opened by anyone with access."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard model.enabled(.canvas), titles.keys.allSatisfy({ model.enabled($0.kind.module) }) else {
            problem = "An included module was disabled. Review the export again."
            return
        }
        saving = true
        let workspace = model.db.url
        let snapshot = board
        Task { @MainActor in
            defer { saving = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CanvasInterchange.export(snapshot, titles: titles, to: file, separateFrom: workspace)
                }.value
                dismiss()
                model.toast("Canvas exported")
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct CanvasExchangeSummary: View {
    let board: CanvasBoard
    let summary: String
    var body: some View {
        HStack(spacing: 14) {
            CanvasOverview(board: board).frame(width: 150, height: 104)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    InfoTag(board.cards.count == 1 ? "1 card" : "\(board.cards.count) cards",
                            symbol: "square.on.square", color: .tide)
                    InfoTag(board.arrows.count == 1 ? "1 arrow" : "\(board.arrows.count) arrows",
                            symbol: "arrow.right", color: .iris)
                }
                Text(summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
