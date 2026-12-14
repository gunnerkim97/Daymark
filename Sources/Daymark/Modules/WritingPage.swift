import SwiftUI
import DaymarkCore

struct WritingPage: View {
    @EnvironmentObject var model: Workspace

    var body: some View {
        WritingStudio(room: model.writingRoom)
            .onChange(of: model.location, initial: true) { _, location in model.writingRoom.route(location) }
            .onDisappear { _ = model.writingRoom.flush() }
    }
}

private struct WritingStudio: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession

    var body: some View {
        GeometryReader { space in
            VStack(spacing: 12) {
                if let book = room.manuscript, let draft = room.draft, let section = room.section {
                    WritingToolbar(room: room, draft: draft, width: space.size.width)
                    if let failure = room.failure {
                        HStack {
                            Label("Unsaved changes", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.coral)
                            Text(failure).lineLimit(2).help(failure)
                            Spacer()
                            Button("Retry") { room.flush() }
                        }.font(.callout).panel(padding: 10)
                    } else if room.recovered {
                        HStack {
                            InfoTag("Recovered copy", symbol: "doc.on.doc", color: .amber)
                            Text("Another editor made a change. Both manuscripts are saved.").lineLimit(2)
                            Spacer()
                        }.font(.callout).panel(padding: 10)
                    }
                    switch room.mode {
                    case .draft:
                        WritingDesk(room: room, draft: draft, section: section, width: space.size.width)
                    case .read:
                        WritingReader(room: room, book: book)
                    case .compile:
                        WritingCompile(room: room, book: book, width: space.size.width)
                    case .versions:
                        WritingVersions(room: room, book: book, width: space.size.width)
                    case .review:
                        WritingReviewPage(room: room, book: book, section: section, width: space.size.width)
                    }
                } else {
                    WritingWelcome { room.present(.new) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.prefs.disabled) {
            if !model.enabled(.agents), room.mode == .review { room.show(.draft) }
            if !model.enabled(.library), room.side == .sources { room.side = nil }
        }
        .sheet(item: $room.form, onDismiss: {
            if model.page == .writing, model.location.section == .writingNew {
                model.location = Location(page: .writing, id: room.manuscript?.id)
            }
        }) { form in
            switch form {
            case .pin(let pinned): WritingSourcePicker(room: room, replacing: pinned)
            default: WritingDetails(room: room, form: form)
            }
        }
        .alert(item: $room.confirmation) { item in
            Alert(title: Text(item.title), message: Text(item.message),
                  primaryButton: .destructive(Text(item.button), action: item.action), secondaryButton: .cancel())
        }
    }
}

struct ManuscriptArtwork: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.writingInk.opacity(0.09))
                .frame(width: 79, height: 95).rotationEffect(.degrees(-12)).offset(x: -11)
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "text.quote").font(.system(size: 18, weight: .medium)).foregroundStyle(.writingInk)
                ForEach(0..<4, id: \.self) { row in
                    Capsule().fill(Color.writingInk.opacity(row == 1 ? 0.5 : 0.2))
                        .frame(width: row == 3 ? 33 : 53, height: 3)
                }
            }.padding(14).background(.paper, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.writingInk.opacity(0.3)))
                .rotationEffect(.degrees(5)).offset(x: 8)
            Image(systemName: "pencil").font(.system(size: 40, weight: .regular)).foregroundStyle(.writingInk)
                .offset(x: 43, y: 23)
        }.frame(height: 107).accessibilityHidden(true)
    }
}

private struct WritingWelcome: View {
    let start: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            ManuscriptArtwork()
            VStack(spacing: 8) {
                Text("Start with one section").font(.system(size: 26, weight: .semibold, design: .serif))
                Text("Draft beside exact passages from your Library. Compare versions, then export Markdown with a bibliography.")
                    .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 354)
            }
            Button("New manuscript", systemImage: "plus", action: start)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut("n", modifiers: [.command, .option])
            InfoTag("Private on this Mac", symbol: "lock", color: .writingInk)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }
}

private struct WritingToolbar: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let draft: ManuscriptDraft
    let width: CGFloat

    var body: some View {
        ModuleToolbar {
            Menu {
                ForEach(model.items(Manuscript.self)) { book in
                    Button {
                        room.open(book)
                    } label: {
                        Label(book.draft.title, systemImage: room.manuscript?.id == book.id ? "checkmark" : "doc.text")
                    }
                }
                Divider()
                Button("New manuscript…", systemImage: "plus") { room.present(.new) }
                Button("Manuscript details…", systemImage: "pencil") { room.present(.details) }
                Button("Save version…", systemImage: "clock.badge.checkmark") { room.present(.version) }
                Divider()
                Button("Delete manuscript…", systemImage: "trash", role: .destructive) { room.removeBook() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "text.book.closed").foregroundStyle(.writingInk)
                    Text(verbatim: draft.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                }
            }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(draft.title + "\nSwitch manuscripts or edit details")
            if room.mode == .draft {
                if width >= 790 {
                    IconButton("New manuscript", "plus") { room.present(.new) }
                    Divider().frame(height: 18)
                }
                sideButton(.outline, "Outline", symbol: "sidebar.left")
                if model.enabled(.library) { sideButton(.sources, "Sources", symbol: "text.quote") }
                Divider().frame(height: 18)
                modeButton(.read, "Read", symbol: "book")
                modeButton(.versions, "Versions", symbol: "clock.arrow.circlepath")
                if model.enabled(.agents) {
                    modeButton(.review, "Review", symbol: "person.2")
                        .overlay(alignment: .topTrailing) {
                            if let review = room.review, review.proposal != nil || review.expires > Date() {
                                Circle().fill(review.proposal == nil ? Color.amber : .good)
                                    .frame(width: 6, height: 6).offset(x: 3, y: 2).allowsHitTesting(false)
                            }
                        }
                        .help(room.review?.proposal != nil ? "Read the proposed rewrite" : "Invite a section review")
                }
                Button("Compile", systemImage: "square.and.arrow.up") { room.show(.compile) }
                    .keyboardShortcut("e", modifiers: [.option, .command])
                    .buttonStyle(.borderedProminent).help("Review the exact Markdown before saving")
                    .fixedSize()
            } else {
                if room.mode != .compile {
                    Button("Compile", systemImage: "square.and.arrow.up") { room.show(.compile) }.fixedSize()
                }
                Button("Back to draft", systemImage: "pencil") { room.show(.draft) }
                    .keyboardShortcut(.cancelAction).buttonStyle(.borderedProminent).fixedSize()
            }
        }
    }

    private func modeButton(_ target: WritingSession.Mode, _ text: String, symbol: String) -> some View {
        Button { room.show(target) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                if width >= 850 { Text(text) }
            }.font(.system(size: 13, weight: .medium)).frame(minWidth: 24, minHeight: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.ink).help(text).accessibilityLabel(text).fixedSize()
    }

    private func sideButton(_ side: WritingSession.Side, _ title: String, symbol: String) -> some View {
        let both = width >= WritingDesk.triple
        let two = width >= WritingDesk.double
        let active = both ? (side == .outline ? !room.hideOutline : !room.hideSources) :
            (room.side == side || (two && side == .outline && room.side == nil && !room.hideOutline))
        return Button {
            if both {
                if side == .outline { room.hideOutline.toggle() } else { room.hideSources.toggle() }
            } else if active {
                if side == .outline { room.hideOutline = true }
                room.side = nil
            } else {
                if side == .outline { room.hideOutline = false }
                room.side = side
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                if width >= 970 { Text(title) }
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 7).frame(minHeight: 28)
            .foregroundStyle(active ? Color.writingInk : .mutedInk)
            .background(active ? Color.writingInk.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize().accessibilityLabel(title)
            .accessibilityValue(active ? "Visible" : "Hidden")
            .help((active ? "Hide " : "Show ") + title.lowercased())
    }
}

struct WritingDesk: View {
    static let triple: CGFloat = 900
    static let double: CGFloat = 700
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let draft: ManuscriptDraft
    let section: ManuscriptSection
    let width: CGFloat

    var body: some View {
        let narrow = width < Self.double
        let wide = width >= Self.triple
        let library = model.enabled(.library)
        let sources = library && (wide ? !room.hideSources : room.side == .sources)
        let outline = wide ? !room.hideOutline : (room.side == .outline || (!narrow && room.side == nil && !room.hideOutline))
        HStack(alignment: .top, spacing: 12) {
            if outline {
                WritingOutline(room: room, draft: draft, narrow: narrow)
                    .frame(width: narrow ? nil : min(238, max(181, width * 0.207)))
            }
            if !narrow || (!outline && !sources) {
                WritingPaper(room: room, draft: draft, section: section, narrow: narrow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if sources {
                WritingShelf(room: room, draft: draft, narrow: narrow)
                    .frame(width: narrow ? nil : min(294, max(221, width * 0.244)))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
