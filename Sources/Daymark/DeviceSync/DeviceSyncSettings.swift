import SwiftUI
#if os(macOS)
import DaymarkSync
import AppKit
#else
import UIKit
#endif

extension DeviceSync {
    var summary: String {
        if busy { return "Starting…" }
        if issue != nil || status.problem != nil { return "Check connection" }
        if group == nil { return "Off" }
        guard active else { return "Paused" }
        if status.peerCount == 0 { return "Waiting for devices" }
        if status.sharedKinds.isEmpty { return "No shared categories" }
        return status.peerCount == 1 ? "1 device connected" : "\(status.peerCount) devices connected"
    }
}

struct DeviceSyncSettings: View {
    @ObservedObject private var sync = DeviceSync.shared
    @Environment(\.dismiss) private var dismiss
    @State private var kinds = Set<String>()
    @State private var invitation = ""
    @State private var copied = false
    @State private var leave = false
    @State private var comparison: SyncConflict?
    @State private var confirmCopy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Label(sync.summary, systemImage: "arrow.triangle.2.circlepath")
                            .font(.headline).foregroundStyle(sync.active ? Color.teal : .secondary)
                        Spacer()
                        if let group = sync.group {
                            Text(String(group.uuidString.prefix(8))).font(.system(.caption, design: .monospaced))
                        }
                    }
                    Text("Keep Daymark open on the same local network. Changes travel directly between paired devices. On iPhone and iPad, sync resumes when you return to Daymark.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if sync.active {
                        LabeledContent("Updates sent", value: String(sync.status.sent)).monospacedDigit()
                        LabeledContent("Changes received", value: String(sync.status.received)).monospacedDigit()
                        if let date = sync.status.lastChange {
                            LabeledContent("Last exchange") { Text(date, style: .time) }
                        }
                        if sync.status.peerCount > 0 {
                            LabeledContent("In common") {
                                Text(SharedRecord.allCases.filter { sync.status.sharedKinds.contains($0.rawValue) }
                                    .map(\.title).joined(separator: ", ")).multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    if let message = sync.issue ?? sync.status.problem {
                        Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        if sync.group != nil {
                            Button("Reconnect") { sync.start(sync.allowed) }
                        }
                    }
                }
                if !sync.status.conflicts.isEmpty {
                    Section("Choose between edits") {
                        ForEach(sync.status.conflicts) { conflict in
                            Button {
                                comparison = conflict
                            } label: {
                                Label(SharedRecord.label(conflict.kind, conflict.current ?? conflict.alternate),
                                      systemImage: "arrow.triangle.branch").lineLimit(2)
                            }
                        }
                    }
                }
                Section {
                    ForEach(SharedRecord.allCases) { kind in
                        Toggle(isOn: Binding(get: { kinds.contains(kind.id) }, set: { enabled in
                            if enabled { kinds.insert(kind.id) } else { kinds.remove(kind.id) }
                        })) { Label(kind.title, systemImage: kind.symbol) }
                    }
                    if sync.group != nil, sync.enabled, kinds != sync.allowed {
                        Button("Apply sharing changes") { sync.start(kinds) }.disabled(kinds.isEmpty)
                    }
                } header: { Text("Share both ways") } footer: {
                    Text("Select categories on both devices. This includes existing records, unresolved versions, future edits and deletions. Turning a category off leaves copies already received. Private diary entries are optional. Drafts, credentials and agent runs stay on this device.")
                }
                if sync.group == nil {
                    Section {
                        Button("Create a private group", systemImage: "plus.circle") {
                            sync.createOrJoin(nil, kinds: kinds)
                        }.disabled(kinds.isEmpty)
                    } header: { Text("On the first device") }
                    Section {
                        SecureField("Paste the invitation", text: $invitation)
                        Button("Join and start syncing") {
                            sync.createOrJoin(invitation, kinds: kinds)
                            invitation = ""
                        }.disabled(kinds.isEmpty || invitation.isEmpty)
                    } header: { Text("On another device") } footer: {
                        Text("Use a private channel to transfer the invitation. Compare the eight characters shown beside the connection status on both devices.")
                    }
                } else {
                    Section {
                        Button(copied ? "Copied invitation" : "Copy invitation", systemImage: "doc.on.doc") {
                            confirmCopy = true
                        }
                        if sync.enabled {
                            Button("Pause sync") { sync.pause(leave: false) }
                        } else {
                            Button("Resume sync") { sync.start(kinds) }.disabled(kinds.isEmpty)
                        }
                        Button("Leave group…", role: .destructive) { leave = true }
                    } header: { Text("Manage devices") } footer: {
                        Text("Anyone with the invitation can join. To remove a device, leave this group on the devices you trust, then create a new one and pair them again.")
                    }
                }
            }.formStyle(.grouped).disabled(sync.busy || !sync.available)
                .navigationTitle("Sync devices")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 530, height: 540)
        #endif
        .onAppear { kinds = sync.allowed }
        .onChange(of: sync.group) { kinds = sync.allowed; copied = false }
        .sheet(item: $comparison) { SyncComparison(conflict: $0, sync: sync) }
        .confirmationDialog("Leave this sync group?", isPresented: $leave) {
            Button("Leave group", role: .destructive) { sync.pause(leave: true) }
        } message: { Text("This removes the saved invitation from this device. Existing records remain on all devices.") }
        .confirmationDialog("Copy the private invitation?", isPresented: $confirmCopy) {
            Button("Copy invitation") { copy() }
        } message: { Text("Anyone with this clipboard value can read and change the categories you share. Send it only to your own devices.") }
    }

    private func copy() {
        do {
            let value = try sync.invitation()
            #if os(macOS)
            let board = NSPasteboard.general
            board.clearContents()
            copied = board.setString(value, forType: .string)
            let revision = board.changeCount
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(120))
                if board.changeCount == revision { board.clearContents() }
                copied = false
            }
            #else
            UIPasteboard.general.setItems([["public.utf8-plain-text": value]],
                                          options: [.expirationDate: Date().addingTimeInterval(120)])
            copied = true
            #endif
        } catch { sync.issue = error.localizedDescription }
    }
}

private struct SyncComparison: View {
    let conflict: SyncConflict
    let sync: DeviceSync
    @Environment(\.dismiss) private var dismiss
    @State private var choosing: Bool?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("These edits happened independently. Keep a copy of anything you need from the other version before choosing.")
                        .foregroundStyle(.secondary)
                    version("Current", data: conflict.current, alternate: false)
                    Divider()
                    version("Other edit", data: conflict.alternate, alternate: true)
                }.padding()
            }.navigationTitle("Compare edits")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 510, height: 495)
        #endif
        .confirmationDialog("Apply this choice to paired devices?", isPresented: Binding(
            get: { choosing != nil }, set: { if !$0 { choosing = nil } }
        ), presenting: choosing) { value in
            Button("Use this version", role: .destructive) {
                sync.resolve(conflict, alternate: value)
                dismiss()
            }
        }
    }

    private func version(_ title: String, data: Data?, alternate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                ForEach(object.keys.sorted(), id: \.self) { key in
                    if let value = object[key] {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key).font(.caption).foregroundStyle(.secondary)
                            Text(String(describing: value)).textSelection(.enabled)
                        }
                    }
                }
            } else { Text("Deleted") }
            Button(data == nil ? "Keep deletion" : "Keep this version") { choosing = alternate }
                .buttonStyle(.bordered)
        }
    }
}
