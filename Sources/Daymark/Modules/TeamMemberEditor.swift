import SwiftUI
import DaymarkCore

struct TeamMemberEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var draft: TeamMember
    @State private var connection: UUID?
    @State private var adding = false
    @State private var confirm = false
    @State private var issue: String?
    private let original: TeamMember?
    private let saved: (TeamMember) -> Void

    init(member: TeamMember? = nil, role: AgentRole = .planner, saved: @escaping (TeamMember) -> Void = { _ in }) {
        original = member
        _draft = State(initialValue: member ?? TeamMember(name: "", role: role, profileID: UUID()))
        _connection = State(initialValue: member?.profileID)
        self.saved = saved
    }

    private var profiles: [AgentProfile] { model.items(AgentProfile.self) }
    private var chosen: AgentProfile? { profiles.first { $0.id == connection } }
    private var ready: Bool {
        chosen != nil && !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !draft.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                TeamSymbol(role: draft.role)
                Text(original == nil ? "New member" : "Edit member").font(.title2.bold())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .bottom, spacing: 12) {
                        field("Name") {
                            TextField("e.g. Story editor", text: $draft.name).focused($nameFocused)
                                .accessibilityLabel("Member name")
                        }
                        field("Role") {
                            Picker("Role", selection: $draft.role) {
                                ForEach(AgentRole.allCases, id: \.self) { role in
                                    Label(role.label, systemImage: role.symbol).tag(role)
                                }
                            }.labelsHidden().frame(width: 150, alignment: .leading)
                                .onChange(of: draft.role) { old, new in
                                    if draft.brief.isEmpty || draft.brief == old.example { draft.brief = new.example }
                                }
                        }
                    }
                    profilePicker
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Reusable request").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                            Spacer()
                            if draft.brief != draft.role.example {
                                Button("Use role example") { draft.brief = draft.role.example }
                                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.brand)
                            }
                        }
                        TextField("What should this member do on each assignment?", text: $draft.brief, axis: .vertical)
                            .lineLimit(2...6).accessibilityLabel("Reusable request")
                    }
                    field("Working instructions") {
                        TextField("Optional preferences, constraints or audience", text: $draft.instructions, axis: .vertical)
                            .lineLimit(2...6).accessibilityLabel("Working instructions")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Summary focus", selection: $draft.summary) {
                            ForEach(TeamSummary.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        Text(draft.summary.instruction).foregroundStyle(.mutedInk).font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.textFieldStyle(.roundedBorder).padding(4)
            }
            if let issue { Text(issue).font(.system(size: 12)).foregroundStyle(.coral).lineLimit(3) }
            HStack(spacing: 10) {
                if let original {
                    Button("Remove…", role: .destructive) { confirm = true }
                        .confirmationDialog("Remove \(original.name) from your team?", isPresented: $confirm, titleVisibility: .visible) {
                            Button("Remove member", role: .destructive) { remove(original) }
                            Button("Cancel", role: .cancel) {}
                        } message: { Text("Existing runs and connections stay in Agents.") }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add member" : "Save", action: save)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!ready)
            }
        }
        .padding(22).frame(width: 514, height: 484)
        .onAppear {
            if connection == nil && profiles.count == 1 { connection = profiles.first?.id }
            nameFocused = original == nil
        }
        .sheet(isPresented: $adding) {
            AgentConnectionEditor(profile: AgentProfile(provider: .llamaCpp)) { profile in connection = profile.id }
        }
    }

    private var profilePicker: some View {
        field("Connection") {
            HStack(spacing: 10) {
                if !profiles.isEmpty {
                    Picker("Connection", selection: $connection) {
                        Text("Choose a connection").tag(nil as UUID?)
                        if let connection, chosen == nil {
                            Text("Connection removed").tag(Optional(connection))
                        }
                        ForEach(profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }.labelsHidden().lineLimit(1)
                    IconButton("New connection", "plus") { adding = true }
                } else {
                    Button("New connection…", systemImage: "plus") { adding = true }
                    Text("Choose a local model, API or coding tool.")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
            }
            if let chosen {
                TagFlow {
                    InfoTag(chosen.modelLabel, symbol: "cpu", color: .iris, dense: true)
                    InfoTag(chosen.destination, symbol: chosen.provider.teamIcon, color: .mutedInk, dense: true)
                }
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            content()
        }
    }

    private func save() {
        guard let connection, ready else { return }
        draft.profileID = connection
        do {
            let member = try TeamService(database: model.db).save(draft, replacing: original)
            model.reload()
            saved(member)
            dismiss()
        } catch { issue = error.localizedDescription }
    }

    private func remove(_ member: TeamMember) {
        do {
            try TeamService(database: model.db).remove(member)
            model.reload()
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

extension AgentProvider {
    var teamIcon: String { isCLI ? "terminal" : isLocal ? "desktopcomputer" : "cloud" }
}

struct TeamSymbol: View {
    let role: AgentRole
    var size: CGFloat = 32
    private var color: Color {
        switch role {
        case .planner: return .brand
        case .assistant: return .iris
        case .researcher: return .tide
        case .reviewer: return .amber
        case .writer: return .good
        }
    }
    var body: some View {
        Image(systemName: role.symbol).foregroundStyle(color)
            .font(.system(size: size * 0.49, weight: .medium))
            .frame(width: size, height: size)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.3))
            .accessibilityHidden(true)
    }
}
