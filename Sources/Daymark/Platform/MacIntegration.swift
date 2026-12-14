import AppKit
import Carbon.HIToolbox
import SwiftUI
import ServiceManagement
import DaymarkCore

/// Register a single system shortcut. No event tap, accessibility access or
/// global keystroke stream is needed for this command.
@MainActor
final class CaptureShortcut: ObservableObject {
    static let shared = CaptureShortcut()
    private let key = "mac.quickCapture"
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x44594D4B
    @Published private(set) var choice = 0
    @Published private(set) var problem: String?
    var show: (() -> Void)?
    let choices = ["Off", "⌃ ⌥ Space", "⌃ ⌥ N", "⌃ ⇧ D"]
    private let codes: [(Int, Int)] = [(0, 0), (kVK_Space, controlKey | optionKey), (kVK_ANSI_N, controlKey | optionKey), (kVK_ANSI_D, controlKey | shiftKey)]

    func activate() {
        guard handler == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            guard status == noErr, hotKey.signature == 0x44594D4B, hotKey.id == 1 else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor in CaptureShortcut.shared.show?() }
            return noErr
        }, 1, &event, nil, &handler)
        guard result == noErr else { problem = "macOS couldn’t register a shortcut handler."; return }
        set(UserDefaults.standard.integer(forKey: key))
    }

    func set(_ value: Int) {
        guard codes.indices.contains(value), handler != nil else { return }
        if let registration { UnregisterEventHotKey(registration); self.registration = nil }
        problem = nil
        choice = 0
        UserDefaults.standard.set(0, forKey: key)
        guard value != 0 else { return }
        let combo = codes[value]
        let code = RegisterEventHotKey(UInt32(combo.0), UInt32(combo.1),
                                       EventHotKeyID(signature: signature, id: 1),
                                       GetApplicationEventTarget(), 0, &registration)
        guard code == noErr else { problem = "This shortcut is unavailable. Choose another combination."; return }
        UserDefaults.standard.set(value, forKey: key)
        choice = value
    }
}

struct MacSettings: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject private var shortcut = CaptureShortcut.shared
    @State private var login = false
    @State private var needsApproval = false
    @State private var problem: String?
    private var packaged: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("On this Mac").font(.headline)
            Picker("Quick capture from any app", selection: Binding(get: { shortcut.choice }, set: { shortcut.set($0) })) {
                ForEach(shortcut.choices.indices, id: \.self) { i in Text(shortcut.choices[i]).tag(i) }
            }.fixedSize().disabled(model.isPreview || !model.enabled(.tasks))
            Text("The shortcut works while Daymark is running, even with the window closed.").foregroundStyle(.mutedInk)
            if let issue = shortcut.problem { Text(issue).foregroundStyle(.coral) }
            Toggle("Keep Today in the menu bar", isOn: Binding(
                get: { model.prefs.showMenuBar == true },
                set: { model.prefs.showMenuBar = $0 }
            ))
            Text("Check your next time block or capture a task. An active focus timer always appears.").foregroundStyle(.mutedInk)
            if model.enabled(.agents) {
                Toggle("Show active agents in the menu bar", isOn: Binding(
                    get: { model.prefs.showAgentMenuBar == true },
                    set: { model.prefs.showAgentMenuBar = $0 }
                ))
                Text("A raised hand counts agents waiting for you. A running timer keeps its place.")
                    .foregroundStyle(.mutedInk)
            }
            Toggle("Open Daymark when I log in", isOn: Binding(get: { login }, set: { enabled in
                Task { @MainActor in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() }
                        problem = nil
                    } catch { problem = error.localizedDescription }
                    update()
                }
            })).disabled(!packaged || model.isPreview)
            if needsApproval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if !packaged { Text("Launch the packaged app to manage login items.").foregroundStyle(.mutedInk) }
            if let problem { Text(problem).foregroundStyle(.coral) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel().onAppear(perform: update)
    }
    func update() {
        guard packaged && !model.isPreview else { return }
        let status = SMAppService.mainApp.status
        login = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }
}

final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A small nonactivating panel lets the user save a thought and continue
/// typing in the current application immediately.
@MainActor
final class CaptureController {
    private var panel: NSPanel?
    func present(model: Workspace, open: @escaping (WorkItem, String?) -> Void) {
        if let panel, panel.isVisible { close(); return }
        let rect = NSRect(x: 0, y: 0, width: 530, height: 230)
        let panel = CapturePanel(contentRect: rect, styleMask: [.nonactivatingPanel, .fullSizeContentView, .titled], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.appearance = NSApp.appearance
        let view = QuickCapture(onClose: { [weak self] in self?.close() }, onDetails: { [weak self] item, name in
            self?.close()
            open(item, name)
        }).environmentObject(model)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.minSize, .maxSize, .intrinsicContentSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.center()
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }
    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

struct BackgroundSettings: View {
    @EnvironmentObject var model: Workspace
    @State private var enabled = false
    @State private var approval = false
    @State private var changing = false
    @State private var issue: String?
    @Environment(\.scenePhase) var phase
    private var service: SMAppService { SMAppService.agent(plistName: "app.daymark.scheduler.plist") }
    private var packaged: Bool { Bundle.main.bundleURL.pathExtension == "app" && !model.isPreview }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Background routines").font(.headline)
            Toggle("Check schedules when Daymark is closed", isOn: Binding(get: { enabled }, set: setEnabled))
                .disabled(changing || !packaged || (!enabled && !model.enabled(.routines)))
            Text("While you’re logged in and your Mac is awake, macOS can check saved plans, wrap-ups, feeds and GitHub stars about once a minute. Model requests wait until Daymark opens.").foregroundStyle(.mutedInk)
            if !packaged {
                Text("Install Daymark in Applications to use the background service.").foregroundStyle(.mutedInk)
            } else if approval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            } else if !model.enabled(.routines) { Text("Checks are paused because Routines is off.").foregroundStyle(.amber) }
            if let issue { Text(issue).foregroundStyle(.coral).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onAppear(perform: update).onChange(of: phase) { update() }
    }
    func setEnabled(_ requested: Bool) {
        guard packaged else { return }
        changing = true
        Task { @MainActor in
            do {
                if requested { try service.register() } else { try await service.unregister() }
                issue = nil
            } catch { issue = error.localizedDescription }
            update()
            changing = false
        }
    }
    func update() {
        guard packaged else { return }
        approval = service.status == .requiresApproval
        enabled = approval || service.status == .enabled
    }
}
