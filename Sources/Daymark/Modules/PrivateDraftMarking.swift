import SwiftUI
import DaymarkCore

struct DraftMarking: View {
    @ObservedObject var session: PrivateDraftSession
    let document: PrivateDraft
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var mode = Mode.details

    private enum Mode { case original, details, hints }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 748
            VStack(alignment: .leading, spacing: 12) {
                if compact {
                    Picker("View", selection: $mode) {
                        Text("Original").tag(Mode.original)
                        Text("Protected (\(session.count))").tag(Mode.details)
                        Text("Suggestions (\(session.hints.count))").tag(Mode.hints)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    if mode == .original { original }
                    else { details(compact: true) }
                } else {
                    HStack(alignment: .top, spacing: 15) {
                        original
                        details(compact: false).frame(width: min(356, proxy.size.width * 0.36))
                    }
                }
                HStack(spacing: 10) {
                    if let repeatRange = session.repeatRange {
                        Button {
                            mode = .original
                            selection = repeatRange
                        } label: {
                            Label("Select an unprotected repeat", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.coral)
                        }.buttonStyle(.plain).help("A marked detail also appears in unmarked text. Select the next occurrence.")
                    } else {
                        Label(session.example ? "Example uses four protected details." : "Check names and other identifying context.",
                              systemImage: session.example ? "play.circle" : "eye")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button("Preview request", systemImage: "arrow.right") { session.preview() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!session.canPreview).buttonStyle(.borderedProminent).fixedSize()
                }.frame(minHeight: 31)
            }
            .onAppear { if compact { mode = .original } }
            .onChange(of: compact) { _, small in
                if small { mode = .original }
                else if mode == .original { mode = .details }
            }
        }
    }

    private var original: some View {
        let matches = (try? document.occurrences(of: selection)) ?? []
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Original").font(.system(size: 15, weight: .semibold))
                Spacer()
                InfoTag("\(session.count) protected", symbol: "lock", color: .tide)
            }
            Text("Select a name, amount or other detail. Use Shift and arrow keys for a precise selection.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            PrivateDraftEditor(text: .constant(document.source), label: "Select a private detail", editable: false,
                               masks: document.ranges, selection: $selection, focus: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 8) {
                Button("Protect selection", systemImage: "lock") { mark(selection) }
                    .keyboardShortcut("m", modifiers: [.command, .control]).disabled(matches.isEmpty)
                    .help("Protect the current selection  ⌃⌘M")
                if matches.count > 1 {
                    Button("Protect all \(matches.count)") { mark(selection, all: true) }
                        .help("Protect every unmarked match, including matches within words")
                } else if selection.length > 0, matches.isEmpty {
                    Text("Select one unmarked detail").foregroundStyle(.mutedInk).font(.callout)
                        .lineLimit(1)
                }
            }
        }.panel()
    }

    private func details(compact: Bool) -> some View {
        let showingHints = mode == .hints
        let rows = showingHints ? session.hints : document.ranges
        return VStack(alignment: .leading, spacing: 12) {
            if !compact {
                Picker("Details", selection: Binding(get: { showingHints }, set: { mode = $0 ? .hints : .details })) {
                    Text("Protected (\(session.count))").tag(false)
                    Text("Suggestions (\(session.hints.count))").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
            }
            Text(showingHints ? "Links, email addresses and numbers found on this Mac. Check for anything missing."
                 : "Each occurrence gets its own marker. Choose a row to locate it in the original.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if rows.isEmpty {
                EmptyPanel(showingHints ? "No suggestions" : "No protected details",
                           symbol: showingHints ? "magnifyingglass" : "lock.open",
                           message: showingHints ? "Select any sensitive text in the original."
                           : "Mark at least one detail in the original to continue.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(rows.enumerated()), id: \.element) { index, range in
                            let title = (document.source as NSString).substring(with: range)
                            HStack(spacing: 7) {
                                Button {
                                    selection = range
                                    if compact { mode = .original }
                                } label: {
                                    HStack(spacing: 9) {
                                        if showingHints {
                                            Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                                        } else {
                                            Text("\(index + 1)").monospacedDigit().font(.system(size: 12, weight: .semibold))
                                                .frame(width: 23, height: 23).foregroundStyle(.tide)
                                                .background(Color.tide.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                                        }
                                        Text(verbatim: title).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                        Spacer(minLength: 0)
                                    }.frame(minHeight: 32).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityHint("Select in original")
                                if showingHints {
                                    IconButton("Protect this detail", "plus.circle") { mark(range) }
                                } else {
                                    IconButton("Remove protection", "xmark") { session.remove(range) }
                                }
                            }.padding(.horizontal, 7).padding(.vertical, 3)
                                .background(selection == range ? Color.tide.opacity(0.1) : .canvas,
                                            in: RoundedRectangle(cornerRadius: 9))
                        }
                    }.padding(.trailing, 5)
                }
            }
            if session.example {
                Button("Restore example marks", systemImage: "arrow.counterclockwise") {
                    session.clear()
                    session.tryExample()
                    selection = NSRange(location: 0, length: 0)
                }.controlSize(.small)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    private func mark(_ range: NSRange, all: Bool = false) {
        session.protect(range, allMatches: all)
        selection = NSRange(location: NSMaxRange(range), length: 0)
    }
}
