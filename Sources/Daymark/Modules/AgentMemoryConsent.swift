import SwiftUI
import DaymarkCore

struct AgentMemoryControl: View {
    let options: AgentMemoryOptions
    @Binding var include: Bool
    @State private var manage = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.iris)
            VStack(alignment: .leading, spacing: 2) {
                Text("Project memory").font(.system(size: 12.5, weight: .semibold))
                Text(options.projectName ?? "Attach a task from an allowed project")
                    .font(.system(size: 12)).lineLimit(1).foregroundStyle(.mutedInk)
                    .help(options.projectName ?? "Enable Tasks and Projects as Memory sources, then attach a task in a project.")
            }.frame(maxWidth: .infinity, alignment: .leading)
            if options.approved {
                Toggle("Include", isOn: $include).toggleStyle(.switch).controlSize(.small)
                    .help("Include a reviewed project briefing in this request only")
            }
            Button(options.approved ? "Manage" : "Review access") { manage = true }
                .help("Review project access for this specific connection and model")
        }.padding(.horizontal, 11).padding(.vertical, 7)
            .background(.iris.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .sheet(isPresented: $manage) {
                AgentMemoryConsent(options: options) { include = true }
            }
    }
}

struct AgentDestination: View {
    let profile: AgentProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                InfoTag(profile.provider.label, symbol: profile.provider.isCLI ? "terminal" : "cpu", color: .iris)
                Text(profile.name).font(.headline).lineLimit(1).help(profile.name)
                Spacer(minLength: 0)
                Text(profile.modelLabel).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    .truncationMode(.middle).help(profile.modelLabel)
            }
            Text(verbatim: profile.provider.isCLI ? "Uses the active CLI account and its current settings." : profile.endpoint)
                .font(.system(size: 12)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

struct AgentMemoryConsent: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let options: AgentMemoryOptions
    let approved: () -> Void
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Project memory").font(.title2.bold())
                Spacer()
                InfoTag(options.approved ? "Approved" : "Off", symbol: options.approved ? "checkmark.shield" : "lock",
                        color: options.approved ? .good : .mutedInk)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    AgentDestination(profile: options.profile).panel(padding: 14)
                    if let project = options.projectName {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(project, systemImage: "folder").font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Daymark will find evidence for tasks in this project. You’ll review the message before sending it to this connection.")
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Text("Estimated token limit").foregroundStyle(.mutedInk)
                                Spacer()
                                Text(options.budget.rawValue.formatted()).monospacedDigit().fontWeight(.semibold)
                            }
                        }.panel(padding: 14)
                        if options.allowsTools {
                            Label("Allowed CLI and MCP clients can read excerpts. Clients with model access can also send them after a matching preview.",
                                  systemImage: "terminal")
                                .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Eligible sources").font(.headline)
                            TagFlow {
                                ForEach(options.providers) { source in InfoTag(source.label, color: .tide, dense: true) }
                            }
                            Text("Only approved versions of diary entries and runs are eligible.")
                                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Label("Choose a project task", systemImage: "checklist").font(.headline)
                        Text("Enable Tasks and Projects in Memory, then attach a task in an allowed project. Private and excluded tasks cannot start a briefing.")
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
                    }
                    if options.savedGrants > (options.approved ? 1 : 0) {
                        Button("Revoke all projects for this connection", role: .destructive) { revoke(nil) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 3)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if let project = options.projectID {
                    if options.approved {
                        Button("Revoke this project", role: .destructive) { revoke(project) }
                    } else {
                        Button("Approve for this project", systemImage: "checkmark.shield", action: allow)
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }.padding(22).frame(width: 486, height: options.projectID == nil ? 335 : 546)
    }

    private func allow() {
        do {
            try AgentService(database: model.db).approveBriefings(options)
            model.reload()
            approved()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func revoke(_ project: UUID?) {
        do {
            try AgentService(database: model.db).revokeBriefings(profileID: options.profile.id, projectID: project)
            model.reload()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
