import SwiftUI
import DaymarkCore

struct PackDraft: Identifiable {
    let id = UUID()
    var name = ""
    var clips = [PackClip]()
}

struct PacksPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var draft: PackDraft?
    @State private var query = ""
    @State private var preview: PackReceipt?
    @State private var deleting: PackReceipt?
    private var changed: Bool { model.location.section == .packChanges }

    var body: some View {
        let shelf = model.packShelf
        Group {
            if let id = model.selection, let row = shelf.rows.first(where: { $0.id == id }) {
                PackDetail(row: row, edit: { draft = PackDraft(name: row.pack.title + " copy", clips: row.pack.clips) },
                           preview: { preview = row.pack }, remove: { deleting = row.pack })
                    .id(row.id)
            } else if shelf.rows.isEmpty {
                VStack(spacing: 16) {
                    EmptyPanel("Give an agent a reading list", symbol: "books.vertical",
                               message: "Choose exact passages, preview the reader and check citations in the reply.")
                        .frame(height: 118)
                    create.buttonStyle(.borderedProminent)
                    Text("Start with a note, a task title, a saved reply or a Table Lab finding.")
                        .foregroundStyle(.mutedInk).font(.callout).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                index(shelf)
            }
        }
        .sheet(item: $draft) { PackComposer(initial: $0) }
        .sheet(item: $preview) { PackReaderPreview(receipt: $0) }
        .onChange(of: model.location, initial: true) { _, location in
            guard location.page == .packs else { return }
            if location.section == .packNew {
                model.location = Location(page: .packs)
                draft = PackDraft()
            }
        }
        .confirmationDialog("Delete this reading pack and its saved answer?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible,
                            presenting: deleting) { pack in
            Button("Delete local copy", role: .destructive) {
                do {
                    try pack.update(in: model.db, answer: nil)
                    model.reload()
                    model.location = Location(page: .packs)
                } catch { model.report(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Exported files, client copies and original sources will remain.") }
    }

    private var create: some View {
        Button("New pack", systemImage: "plus") { draft = PackDraft() }.fixedSize()
    }

    private func index(_ shelf: PackShelf) -> some View {
        let rows = (changed ? shelf.changed : shelf.rows).filter { row in
            query.isEmpty || row.pack.title.localizedStandardContains(query)
        }
        return VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Picker("Show", selection: Binding(get: { changed }, set: {
                    model.location = Location(page: .packs, section: $0 ? .packChanges : .main)
                })) {
                    Text("All packs").tag(false)
                    Text("To check (\(shelf.changed.count))").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                TextField("Find a pack", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 222)
                create.buttonStyle(.borderedProminent)
            }
            if rows.isEmpty {
                VStack(spacing: 14) {
                    EmptyPanel(query.isEmpty ? "No missing or changed excerpts" : "No matching packs", symbol: "books.vertical",
                               message: "Open a saved pack to review its sources.").frame(height: 115)
                    Button("All packs") { query = ""; model.location = Location(page: .packs) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                PageScroll {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 336), spacing: 16)], spacing: 16) {
                        ForEach(rows) { row in card(row) }
                    }.padding(.bottom, 10)
                }
            }
        }
    }

    private func card(_ row: PackShelf.Row) -> some View {
        let pack = row.pack
        return VStack(alignment: .leading, spacing: 14) {
            Button { model.go(.packs, id: pack.id) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(pack.createdAt.formatted(date: .abbreviated, time: .shortened), systemImage: "lock")
                            .font(.callout).foregroundStyle(.mutedInk)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                    }
                    Text(pack.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        ForEach(Array(row.reviews.enumerated()), id: \.offset) { _, value in
                            RoundedRectangle(cornerRadius: 3).fill(value.tint).frame(height: 7)
                        }
                    }.accessibilityLabel("\(pack.clips.count) excerpts, \(row.changed) to check")
                    HStack {
                        InfoTag(pack.clips.count == 1 ? "1 excerpt" : "\(pack.clips.count) excerpts", symbol: "text.quote", color: .iris)
                        if row.changed > 0 {
                            InfoTag("\(row.changed) to check", symbol: "exclamationmark.circle", color: .amber)
                        } else if row.reviews.contains(.hidden) {
                            InfoTag("Source off", color: .mutedInk)
                        } else {
                            InfoTag("Text present", symbol: "checkmark", color: .good)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(pack.title)
            Divider()
            HStack {
                Button("Preview reader") { preview = pack }
                Spacer()
                Button(pack.answer.isEmpty ? "Check reply" : "Saved reply") { model.go(.packs, id: pack.id, section: .packAnswer) }
            }.buttonStyle(.plain).foregroundStyle(.brand)
        }.panel()
    }
}

extension PackClip.Match {
    var tint: Color {
        switch self {
        case .hidden: .mutedInk
        case .missing, .removed, .earlier: .amber
        case .retained: .tide
        case .same: .iris
        }
    }
}
