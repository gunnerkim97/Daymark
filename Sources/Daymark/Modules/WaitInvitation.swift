import SwiftUI
import DaymarkCore

struct WaitInvitation: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: WaitBoard
    let item: WaitItem
    @State private var access: WaitAccess?
    @State private var failure: String?
    @State private var copied = false

    private var current: Bool {
        guard let access else { return false }
        return model.waitBoards.first(where: { $0.id == board.id })?.revision == access.revision
    }
    var body: some View {
        WaitFrame(title: "One-use report ticket", failure: failure, action: access == nil ? "Issue ticket" : "Done", save: issue) {
            Text(verbatim: item.title).font(.headline)
            if let access {
                if current {
                    Text("Save this ticket now. Daymark keeps only its fingerprint. Anyone with this invitation and tool access can read the delivery state and leave one report.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: json(access)).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).panel()
                    Button(copied ? "Copied" : "Copy invitation", systemImage: "doc.on.doc") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        copied = pasteboard.setString(json(access), forType: .string)
                    }
                    Text("Share privately. Clipboard history or a synced clipboard can keep a copy.")
                        .font(.callout).foregroundStyle(.mutedInk)
                } else { Text("The board changed. Close this sheet and review the current ticket.") }
            } else {
                Text("A worker with this ticket can check the delivery state, see whether a delivery can be reported and leave a single update.")
                Text("The ticket gives no access to names, work, worker messages or other delivery IDs. A report waits for you to review it.")
                if item.acceptingReports { Label("Issuing a new ticket immediately revokes the old one.", systemImage: "exclamationmark.triangle").foregroundStyle(.amber) }
                Text("You choose how to share the ticket. Daymark sends nothing.").font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }

    private func json(_ access: WaitAccess) -> String {
        let fields = ["board": access.board.uuidString, "delivery": access.delivery.uuidString,
                      "ticket": access.ticket.uuidString]
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    private func issue() {
        guard access == nil else { dismiss(); return }
        do {
            access = try WaitService(model.db).issue(item.id, on: board)
            model.reload()
        } catch { failure = error.localizedDescription }
    }
}
