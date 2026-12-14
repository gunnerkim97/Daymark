import SwiftUI
import DaymarkCore

struct MemoryProjectPicker: View {
    @EnvironmentObject private var model: Workspace
    @Binding var selected: UUID?
    var body: some View {
        if let policy = model.memoryPolicy, policy.providers.contains(.projects), model.enabled(.projects) {
            Picker("Project", selection: $selected) {
                Text("No project").tag(nil as UUID?)
                ForEach(model.projects.filter { !policy.exclusions.contains(.init($0)) }) {
                    Text($0.name).tag(Optional($0.id))
                }
            }
        }
    }
}

struct MemoryEntryForm: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    @State private var subject = ""
    @State private var predicate = ""
    @State private var object = ""
    @State private var explanation = ""
    @State private var kind = MemoryClass.semantic
    @State private var project: UUID?
    @State private var negative = false
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(86400)
    @State private var limitStart = false
    @State private var limitEnd = false
    @State private var failure: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    private var allowed: Bool { model.memoryPolicy?.providers.contains(.statements) == true }

    var body: some View {
        MemorySheetFrame("Add memory", busy: busy, error: failure) {
            if allowed {
                HStack {
                    Picker("Kind", selection: $kind) {
                        ForEach(MemoryClass.allCases, id: \.self) { value in
                            Label(value.title, systemImage: value.symbol).tag(value)
                        }
                    }
                    MemoryProjectPicker(selected: $project)
                }
                VStack(alignment: .leading, spacing: 12) {
                    field("Subject", placeholder: "Harbor launch", value: $subject).focused($focused)
                    HStack {
                        field("Relationship", placeholder: "has owner", value: $predicate)
                        Menu("Examples") {
                            ForEach(["has owner", "uses", "prefers", "chose", "requires", "avoid", "plans to", "depends on"], id: \.self) { word in
                                Button(word) { predicate = word }
                            }
                        }.fixedSize()
                    }
                    field("Value", placeholder: "Mina", value: $object)
                    Toggle("Deny this relationship", isOn: $negative)
                    if !subject.isEmpty && !predicate.isEmpty && !object.isEmpty {
                        Divider()
                        Text((negative ? "Denied   " : "") + [subject, predicate, object].joined(separator: " "))
                            .fontWeight(.medium).foregroundStyle(.memoryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.panel()
                TextField("Why this matters or how you know", text: $explanation, axis: .vertical)
                    .lineLimit(3...10).textFieldStyle(.roundedBorder)
                dateLine("Starts", selected: $limitStart, value: $start)
                dateLine("Ends", selected: $limitEnd, value: $end)
                Text("Your entry will be labeled as a statement. It can appear in approved briefings and exports.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                MemoryNotice("Enable Memory entries in the source settings to add statements.", symbol: "hand.raised", color: .memoryInk)
            }
        } actions: {
            Button("Cancel") { dismiss() }
            Spacer()
            if allowed {
                Button("Save memory") { save() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled([subject, predicate, object].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            } else { Button("Settings") { desk.panel = .settings } }
        }
        .onAppear { project = desk.project; focused = true }
    }

    private func field(_ name: String, placeholder: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(.mutedInk).frame(width: 94, alignment: .leading)
            TextField(name, text: value, prompt: Text(placeholder)).labelsHidden().textFieldStyle(.roundedBorder)
        }
    }

    private func dateLine(_ title: String, selected: Binding<Bool>, value: Binding<Date>) -> some View {
        HStack {
            Toggle(title, isOn: selected)
            Spacer()
            DatePicker(title, selection: value).labelsHidden().disabled(!selected.wrappedValue)
        }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try MemoryEntry(subject: subject, predicate: predicate, object: object, category: kind,
                                            details: explanation, projectID: project,
                                            starts: limitStart ? start : nil, ends: limitEnd ? end : nil, negated: negative)
                try await model.memoryJob { try $0.add(value) }
                model.reload()
                desk.project = project
                dismiss()
                model.toast("Added memory")
            } catch { failure = error.localizedDescription }
        }
    }
}
