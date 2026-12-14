import SwiftUI
import DaymarkCore

struct MemoryApprovalPanel: View {
    @EnvironmentObject private var model: Workspace
    let permission: MemoryPermission
    @State private var data: MemoryApprovalPreview?
    @State private var failure: String?
    @State private var offset = 0
    private let length = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let value = data {
                HStack {
                    Text("Source preview").font(.headline)
                    Spacer()
                    let remaining = max(0, value.passages.count - offset)
                    MemoryPager(offset: $offset, rows: remaining, page: length)
                    Text("\(value.passages.count) total").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
                TagFlow {
                    InfoTag("Local preview", symbol: "eye", color: .memoryInk)
                    InfoTag(value.toolScopeMatches ? "Within tool scope" : "Outside tool scope",
                            symbol: "wrench", color: value.toolScopeMatches ? .amber : .mutedInk)
                    if value.automaticIndexing { InfoTag("Automatic server indexing", color: .amber) }
                }
                if let project = value.projectName {
                    Label(project, systemImage: "folder").font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Index title").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                Text(verbatim: value.title).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                ForEach(Array(value.passages.dropFirst(offset).prefix(length))) { part in
                    Divider()
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: part.evidence.location).font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                        Spacer(minLength: 4)
                        InfoTag(part.evidence.trust.label, color: part.evidence.trust.tint, dense: true)
                    }
                    if let task = part.linkedTask {
                        Label(task, systemImage: "checklist").fixedSize(horizontal: false, vertical: true)
                    }
                    Text(verbatim: part.evidence.quote).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text("Shows the title and source passages the current settings would admit. Approval applies to this whole version, including every page. This preview changes nothing and sends nothing.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else if let failure {
                MemoryNotice(failure)
            } else {
                ProgressView("Checking the saved version").frame(maxWidth: .infinity)
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.memoryInk.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            .task(id: model.revision) {
                data = nil
                failure = nil
                offset = 0
                let snapshot = permission
                do {
                    let preview = try await model.memoryJob { try $0.approvalPreview(snapshot) }
                    try Task.checkCancellation()
                    data = preview
                } catch {
                    if !Task.isCancelled { failure = "This version can’t be previewed. Check for edits, private text or unavailable linked records." }
                }
            }
    }
}
