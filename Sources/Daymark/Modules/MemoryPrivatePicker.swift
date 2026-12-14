import SwiftUI
import DaymarkCore

struct MemoryPrivatePicker: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Binding var change: MemoryAccessChange?
    @State private var category: MemoryProvider = .diary
    @State private var values: [MemoryPrivateChoice]?
    @State private var failure: String?
    @State private var preview: MemoryPermission?
    @State private var offset = 0
    private let length = 30
    private var enabled: [MemoryProvider] {
        MemoryProvider.allCases.filter {
            $0.individual && model.memoryPolicy?.providers.contains($0) == true &&
            ModuleID(rawValue: $0.requiredModule).map(model.enabled) == true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Approvals across the workspace").font(.headline)
            if enabled.isEmpty {
                MemoryNotice("Allow selected diary entries or selected agent runs in settings. No entries will be added until you choose them here.", symbol: "lock", color: .memoryInk)
                Button("Memory settings") { desk.panel = .settings }
            } else {
                HStack {
                    Picker("Category", selection: $category) {
                        ForEach(enabled) { item in Text(item.label).tag(item) }
                    }.labelsHidden().fixedSize()
                    Spacer()
                    if let values { MemoryPager(offset: $offset, rows: values.count, page: length) }
                }
                Text(category == .diary ?
                     "Allow the saved title and writing for one day. An edit makes that day private again." :
                     "Allow the title, status, output, summaries and any permitted task link. A run title can contain the first 90 characters of your prompt.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if let failure { MemoryNotice(failure) }
                if let values, let policy = model.memoryPolicy {
                    if values.isEmpty { Text("There are no saved items to choose from.").foregroundStyle(.mutedInk) }
                    ForEach(values.prefix(length)) { row in
                        Divider()
                        choice(row, policy: policy)
                        if preview == row.permission {
                            MemoryApprovalPanel(permission: row.permission).id(row.permission.revision)
                        }
                    }
                } else if failure == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 150) }
            }
        }.panel()
        .onChange(of: enabled, initial: true) { _, choices in
            if !choices.contains(category), let first = choices.first { category = first }
        }
        .onChange(of: category) { offset = 0 }
        .task(id: "\(model.revision)-\(category.rawValue)-\(offset)") {
            failure = nil
            values = nil
            preview = nil
            guard enabled.contains(category) else { return }
            let type = category, start = offset, count = length + 1
            do {
                let rows = try await model.memoryJob { try $0.privateChoices(type, limit: count, offset: start) }
                values = rows
                if rows.isEmpty && start > 0 { offset = 0 }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
    private func choice(_ row: MemoryPrivateChoice, policy: MemoryPolicy) -> some View {
        let saved = policy.approved.first { $0.source == row.permission.source }
        let selected = row.hasRequiredAssignment && saved == row.permission && !policy.exclusions.contains(row.permission.source)
        let stale = saved != nil && !selected
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).fontWeight(.medium).lineLimit(2)
                HStack(spacing: 8) {
                    Text(row.date).font(.caption).foregroundStyle(.mutedInk)
                    if stale {
                        Button("Revoke old approval") {
                            change = .init(title: "Revoke the earlier approval?",
                                           detail: "Remove the earlier approval and exclude this item from Memory.",
                                           policy: policy.excluding(row.permission.source))
                        }.buttonStyle(.link).font(.callout)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            InfoTag(!row.hasRequiredAssignment ? "Missing link" : selected ? "Allowed" : stale ? "Changed" : "Private",
                    color: selected ? .good : stale ? .amber : .mutedInk, dense: true)
            Button(preview == row.permission ? "Hide" : "Preview") {
                preview = preview == row.permission ? nil : row.permission
            }.frame(width: 75, alignment: .trailing).help("Inspect this version locally before granting access")
            Button(selected ? "Revoke" : "Allow") {
                if selected {
                    change = .init(title: "Revoke this approval?",
                                   detail: "The original stays in its module. The next index will omit the approved text and any proposals that need it.",
                                   policy: policy.excluding(row.permission.source))
                } else {
                    var warning = "Allow the saved version of “\(row.title)” to appear in memory, including search, exports and briefings?"
                    if row.permission.source.kind == AgentRun.kind {
                        warning += "\n\nThe title can include your prompt. Output and activity summaries may quote private material."
                    }
                    if policy.indexOnLoopback { warning += "\n\nText can go to \(policy.embedding.service.endpoint) automatically." }
                    if policy.allowTools { warning += "\n\nClients with memory access can read matching evidence within their scope." }
                    change = .init(title: "Approve this version?", detail: warning, policy: policy.allow(row.permission))
                }
            }.frame(width: 74, alignment: .trailing)
                .disabled(!row.hasRequiredAssignment)
                .help(row.hasRequiredAssignment ? "Review access for this version" : "The linked task or project is missing")
        }
    }
}
