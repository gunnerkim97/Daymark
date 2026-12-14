import SwiftUI
import DaymarkCore

extension MemoryCollection.Status {
    var tint: Color {
        switch self {
        case .new: .good
        case .changed: .tide
        case .ambiguous, .unchecked: .amber
        case .missing: .coral
        case .same: .mutedInk
        }
    }
}

struct MemoryCollectionScanNote: View {
    @ObservedObject var session: MemoryCollectionSession
    let plan: MemoryCollection.Plan
    @State private var details = false

    var body: some View {
        Button {
            details = true
        } label: {
            if plan.incomplete {
                InfoTag("Partial scan", symbol: "exclamationmark.triangle", color: .amber)
            } else if plan.skipped > 0 {
                InfoTag("\(plan.skipped) skipped", symbol: "info.circle", color: .mutedInk)
            } else {
                InfoTag("Scan details", symbol: "info.circle", color: .memoryInk)
            }
        }.buttonStyle(.plain).help("What this scan included")
            .popover(isPresented: $details, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Folder inspection").font(.headline)
                    ForEach(MemoryCollection.Status.allCases, id: \.self) { status in
                        let count = plan.rows.filter { $0.status == status }.count
                        if count > 0 {
                            Button {
                                details = false
                                session.filter(status)
                            } label: {
                                HStack(spacing: 10) {
                                    measurement(status.rawValue, count)
                                    Image(systemName: "chevron.right").font(.caption).frame(width: 10)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(.brand)
                                .accessibilityLabel("Show \(count) files with status \(status.rawValue)")
                        }
                    }
                    Divider()
                    measurement("Skipped items", plan.skipped).padding(.trailing, 20)
                    if plan.limited {
                        Text("The scan reached a size, count or depth limit. Move files outside this folder and choose it again to compare a smaller set.")
                            .foregroundStyle(.amber)
                    }
                    if plan.unavailable > 0 {
                        Text("Some items were unreadable. Check local file access before choosing this folder again.").foregroundStyle(.amber)
                    }
                    Text("Daymark skips unsupported formats, hidden and sensitive items, some generated folders, links and unavailable copies. A skipped folder counts once.")
                        .foregroundStyle(.mutedInk)
                    Text("Limits are 120 files, 6 MB inspected, 2 MB per file, 4,000 entries and 16 levels.")
                        .foregroundStyle(.mutedInk)
                }.font(.callout).fixedSize(horizontal: false, vertical: true).padding(16).frame(width: 314)
            }
    }

    private func measurement(_ title: String, _ count: Int) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            Text(count.formatted()).monospacedDigit().fontWeight(.medium)
        }
    }
}

struct MemoryCollectionRows: View {
    @ObservedObject var session: MemoryCollectionSession
    let plan: MemoryCollection.Plan
    @FocusState private var searching: Bool

    var body: some View {
        let rows = session.visible
        let available = rows.filter(\.selectable)
        VStack(alignment: .leading, spacing: 10) {
            filters
            if plan.incomplete {
                Label("Partial scan. Unchecked files keep their saved copies.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber)
            }
            let hidden = session.selected.count - rows.filter { session.selected.contains($0.id) }.count
            if hidden > 0 {
                Button {
                    session.showSelection()
                } label: {
                    Label(hidden == 1 ? "1 selected file outside this filter" : "\(hidden) selected files outside this filter",
                          systemImage: "eye.slash")
                }.buttonStyle(.plain).font(.callout).foregroundStyle(.amber)
                    .help("Show all selected files")
            }
            if !session.selected.isEmpty, let issue = plan.issue(selecting: session.selected) {
                MemoryNotice(issue)
            }
            if rows.isEmpty {
                empty
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        // Keep the headings in the same viewport so numbers
                        // align whether the scrollbar takes up space or not.
                        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                            Section {
                                ForEach(rows) { row in
                                    file(row).id(row.id)
                                    Divider()
                                }
                            } header: {
                                VStack(spacing: 8) {
                                    columns(available)
                                    Divider()
                                }.padding(.top, 2).background(.canvas)
                            }
                        }
                    }.id(session.status?.rawValue ?? session.section.rawValue)
                    .onAppear {
                        if let id = session.lastViewed, rows.contains(where: { $0.id == id }) {
                            scroll.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }.padding(.horizontal, 17).padding(.top, 13)
    }

    private var filters: some View {
        HStack(spacing: 12) {
            if let status = session.status {
                Button("All files", systemImage: "chevron.left") { session.filter(nil) }
                InfoTag("\(status.rawValue) \(session.visible.count)", color: status.tint)
                    .monospacedDigit()
            } else {
                Picker("Show files", selection: $session.section) {
                    ForEach(MemoryCollectionSession.Section.allCases, id: \.self) { section in
                        Text("\(section.rawValue) \(session.count(section))").tag(section)
                    }
                }.labelsHidden().pickerStyle(.segmented).monospacedDigit().fixedSize()
                    .accessibilityLabel("File groups")
            }
            HStack(spacing: 6) {
                Button("Find a file", systemImage: "magnifyingglass") { searching = true }
                    .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.mutedInk)
                    .help("Find a file by relative path").keyboardShortcut("f", modifiers: .command)
                TextField("Find a file", text: $session.term).textFieldStyle(.plain)
                    .focused($searching).accessibilityLabel("Filter by relative path")
                if !session.term.isEmpty {
                    Button("Clear path filter", systemImage: "xmark.circle.fill") { session.term = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.mutedInk)
                }
            }.font(.callout).padding(.horizontal, 8).frame(height: 26)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? Color.brand : .line))
        }
    }

    private var empty: some View {
        Group {
            if plan.rows.isEmpty {
                EmptyPanel("No readable files", symbol: "doc.text.magnifyingglass",
                           message: "Choose a smaller local folder of UTF-8 text or code. Check the scan details for limits and skipped items.")
            } else if !session.term.isEmpty {
                EmptyPanel("No matching files", symbol: "magnifyingglass", message: "Clear the filter or choose another file group.")
            } else if session.section == .ready {
                EmptyPanel("No updates available", symbol: "checkmark.circle", message: "Look in All for unchanged files or in Issues for items that need attention.")
            } else if session.section == .picked {
                EmptyPanel("Nothing selected", symbol: "checklist", message: "Choose files in Available. You’ll review your selection before saving.")
            } else {
                EmptyPanel("No issues to check", symbol: "checkmark.circle", message: "Issues shows missing files, uncertain matches and files Daymark couldn’t verify.")
            }
        }
    }

    private func columns(_ available: [MemoryCollection.Row]) -> some View {
        HStack(spacing: 8) {
            if !available.isEmpty {
                Button("Select available") { session.selectVisible() }
                    .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(.brand)
                    .disabled(available.allSatisfy { session.selected.contains($0.id) })
                    .help("Select every available file matching this filter")
            } else { Text("File") }
            Spacer(minLength: 4)
            Text("Status").frame(width: 90, alignment: .trailing)
            Text("Bytes").frame(width: 75, alignment: .trailing)
            Color.clear.frame(width: 12, height: 1)
        }.padding(.horizontal, 7).font(.callout).foregroundStyle(.mutedInk)
    }

    private func file(_ row: MemoryCollection.Row) -> some View {
        let selected = session.selected.contains(row.id)
        let relative = row.relativeName
        let name = String(relative.split(separator: "/").last ?? "")
        let parent = String(relative.dropLast(name.count).dropLast())
        return HStack(spacing: 9) {
            if row.selectable {
                Toggle("Select \(relative)", isOn: Binding(get: { selected }, set: { _ in session.toggle(row) }))
                    .labelsHidden().toggleStyle(.checkbox).frame(width: 17)
                    .accessibilityLabel("Select \(relative)")
            } else {
                Image(systemName: row.status == .same ? "equal.circle" : "minus.circle")
                    .foregroundStyle(.mutedInk).frame(width: 17).accessibilityHidden(true)
            }
            Button {
                session.inspect(row)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        if !parent.isEmpty {
                            Text(verbatim: parent).font(.caption).foregroundStyle(.mutedInk).lineLimit(1).truncationMode(.middle)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    InfoTag(row.status.rawValue, color: row.status.tint, dense: true)
                        .frame(width: 90, alignment: .trailing)
                    Text(row.bytes.formatted()).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                        .frame(width: 75, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 12)
                }.frame(height: parent.isEmpty ? 39 : 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Inspect \(relative)")
            .accessibilityLabel("Inspect \(relative), \(row.status.rawValue), \(row.bytes.formatted()) bytes")
        }.padding(.horizontal, 7)
            .background(selected ? Color.memoryInk.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
