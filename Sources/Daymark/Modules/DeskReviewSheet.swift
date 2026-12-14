import SwiftUI
import DaymarkCore

struct DeskReviewSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var session: DeskSession
    @State private var selected = Set<UUID>()
    @State private var rows = [DeskResource.Review]()
    @State private var useTarget = false
    @State private var layout = false
    @State private var home = false
    @State private var pending = true
    @State private var running = false
    @State private var result: DeskSession.Result?
    @State private var error: String?

    init(_ session: DeskSession) {
        _session = State(initialValue: session)
        _useTarget = State(initialValue: session.targetTitle != nil)
        _layout = State(initialValue: session.layout != nil)
        _home = State(initialValue: session.targetTitle == nil && session.layout != nil)
    }
    private var desk: WorkDesk { session.desk }
    private var canOpen: Bool { !running && !pending && (!selected.isEmpty || useTarget || layout || home) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "rectangle.stack").foregroundStyle(desk.tint.color).font(.title3)
                Text(desk.title).font(.title3.weight(.semibold)).lineLimit(1)
                Spacer()
                if result == nil {
                    IconButton("Check again", "arrow.clockwise") { Task { await check() } }.disabled(pending || running)
                }
            }
            if let result {
                Label("\(result.opened.count) opened", systemImage: "checkmark.circle").foregroundStyle(.good)
                Label("\(result.skipped.count) could not open", systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                ScrollView {
                    ForEach(rows.filter { result.skipped.contains($0.id) }) { row in
                        Text(row.entry.title).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.panel()
                Text("Check the file or default app. Continue to apply any Daymark selections.").foregroundStyle(.mutedInk)
                HStack {
                    Spacer()
                    Button("Continue") { finish() }.keyboardShortcut(.defaultAction)
                }
            } else {
                choices.disabled(running || pending)
                if let error {
                    Text(error).foregroundStyle(.coral).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Checked files open in their default apps. Folders open in Finder. Websites contact the hosts shown. No other windows close.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if running { ProgressView().controlSize(.small) }
                    else { Text(selected.count == 1 ? "1 external item selected" : "\(selected.count) external items selected").font(.callout).foregroundStyle(.mutedInk) }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                    Button("Open selection") { launch() }.buttonStyle(.borderedProminent).disabled(!canOpen)
                }
            }
        }.padding(20).frame(width: 545, height: 495).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .interactiveDismissDisabled(running)
            .task { await check() }
    }
    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            if desk.start != nil || desk.layout != nil {
                VStack(alignment: .leading, spacing: 9) {
                    if let ref = desk.start {
                        if let title = session.targetTitle, model.enabled(ref.kind.module) {
                            Toggle(isOn: $useTarget) {
                                HStack {
                                    InfoTag(ref.kind.label, symbol: ref.kind.symbol, color: ref.kind.tint, dense: true)
                                    Text(title).lineLimit(1).help(title)
                                }
                            }.toggleStyle(.checkbox)
                        } else { Text("Starting point unavailable").foregroundStyle(.mutedInk) }
                    }
                    if desk.layout != nil {
                        if let value = session.layout {
                            HStack {
                                Toggle(isOn: $layout) {
                                    HStack {
                                        InfoTag("Layout", symbol: "square.grid.2x2", color: .brand, dense: true)
                                        Text(value.name).lineLimit(1)
                                    }
                                }.toggleStyle(.checkbox)
                                Spacer()
                                if !useTarget { Toggle("Go to Dashboard", isOn: $home).toggleStyle(.checkbox).controlSize(.small) }
                            }
                        } else { Text("Layout unavailable").foregroundStyle(.mutedInk) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
            }
            HStack {
                Text("Files and websites").font(.headline)
                Spacer()
                if !rows.isEmpty {
                    Button("Select ready") { selected = Set(rows.filter { $0.status == .ready }.map(\.id)) }
                        .controlSize(.small).disabled(!rows.contains { $0.status == .ready })
                    Button("Clear") { selected.removeAll() }.controlSize(.small).disabled(selected.isEmpty)
                }
            }
            if pending { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if rows.isEmpty {
                Text("This desk only changes your Daymark view.").foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(rows) { row in
                            Toggle(isOn: Binding(get: { selected.contains(row.id) }, set: { value in
                                if value { selected.insert(row.id) } else { selected.remove(row.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Image(systemName: row.entry.kind.symbol).foregroundStyle(desk.tint.color)
                                        Text(row.entry.title).lineLimit(1).help(row.entry.title)
                                        Spacer(minLength: 4)
                                        if row.entry.kind == .website, let host = row.url?.host {
                                            InfoTag(host, color: .tide, dense: true)
                                        }
                                        InfoTag(row.status.title, color: row.status == .ready ? .good : row.available ? .amber : .coral, dense: true)
                                    }
                                    Text(verbatim: row.target).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.mutedInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !row.available {
                                        Text("Choose this item again in Edit desk.").font(.callout).foregroundStyle(.coral)
                                    }
                                }
                            }.toggleStyle(.checkbox).disabled(!row.available)
                            if row.id != rows.last?.id { Divider() }
                        }
                    }.padding(.trailing, 6)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 12)
            }
        }
    }

    private func check() async {
        pending = true
        error = nil
        selected.removeAll()
        let values = desk.resources
        let review = await Task.detached(priority: .userInitiated) { values.map { $0.review() } }.value
        guard !Task.isCancelled else { return }
        rows = review
        pending = false
    }
    private func launch() {
        guard canOpen else { return }
        running = true
        error = nil
        Task { @MainActor in
            defer { running = false }
            do {
                let outcome = try await session.start(resources: rows, selected: selected, apply: layout,
                                                      useTarget: useTarget, goHome: home && !useTarget)
                if outcome.skipped.isEmpty { finish() }
                else { result = outcome }
            } catch { self.error = error.localizedDescription }
        }
    }
    private func finish() {
        dismiss()
        let chosen = session, apply = layout, visit = useTarget, dashboard = home && !useTarget
        Task { @MainActor in
            await Task.yield()
            chosen.finish(apply: apply, useTarget: visit, goHome: dashboard)
        }
    }
}
