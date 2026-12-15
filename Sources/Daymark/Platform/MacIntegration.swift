import AppKit
import Carbon.HIToolbox
import SwiftUI
import ServiceManagement
import DaymarkCore

/// Register only the selected system shortcuts. No event tap, accessibility access or
/// global keystroke stream is needed for this command.
@MainActor
final class CaptureShortcut: ObservableObject {
    static let shared = CaptureShortcut(1, "mac.quickCapture", ["Off", "⌃ ⌥ Space", "⌃ ⌥ N", "⌃ ⇧ D"],
                                       [(kVK_Space, controlKey | optionKey), (kVK_ANSI_N, controlKey | optionKey), (kVK_ANSI_D, controlKey | shiftKey)])
    static let search = CaptureShortcut(2, "mac.quickSearch", ["Off", "⌃ ⌥ K", "⌃ ⇧ Space", "⌥ ⇧ K"],
                                       [(kVK_ANSI_K, controlKey | optionKey), (kVK_Space, controlKey | shiftKey), (kVK_ANSI_K, optionKey | shiftKey)])
    private let key: String
    private let id: UInt32
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x44594D4B
    @Published private(set) var choice = 0
    @Published private(set) var problem: String?
    var show: (() -> Void)?
    let choices: [String]
    private let codes: [(Int, Int)]

    private init(_ id: UInt32, _ key: String, _ choices: [String], _ keys: [(Int, Int)]) {
        self.id = id
        self.key = key
        self.choices = choices
        self.codes = [(0, 0)] + keys
    }

    func activate() {
        guard handler == nil else { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            guard status == noErr, hotKey.signature == 0x44594D4B, [1, 2].contains(hotKey.id) else { return OSStatus(eventNotHandledErr) }
            let search = hotKey.id == 2
            Task { @MainActor in (search ? CaptureShortcut.search : CaptureShortcut.shared).show?() }
            return noErr
        }, 1, &event, nil, &handler)
        guard result == noErr else { problem = "macOS couldn’t register a shortcut handler."; return }
        set(UserDefaults.standard.integer(forKey: key))
        Self.search.set(UserDefaults.standard.integer(forKey: Self.search.key))
    }

    func set(_ value: Int) {
        guard codes.indices.contains(value), Self.shared.handler != nil else { return }
        problem = nil
        guard value != choice else { return }
        var next: EventHotKeyRef?
        if value != 0 {
            let combo = codes[value]
            let status = RegisterEventHotKey(UInt32(combo.0), UInt32(combo.1), EventHotKeyID(signature: signature, id: id),
                                             GetApplicationEventTarget(), 0, &next)
            guard status == noErr else { problem = "This shortcut is unavailable. Choose another combination."; return }
        }
        if let registration { UnregisterEventHotKey(registration) }
        registration = next
        UserDefaults.standard.set(value, forKey: key)
        choice = value
    }
}

struct MacSettings: View {
    @EnvironmentObject var model: Workspace
    @State private var syncing = false
    @ObservedObject private var sync = DeviceSync.shared
    @ObservedObject private var search = CaptureShortcut.search
    @ObservedObject private var shortcut = CaptureShortcut.shared
    @State private var login = false
    @State private var needsApproval = false
    @State private var problem: String?
    private var packaged: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("On this Mac").font(.headline)
            HStack {
                Button("Sync devices…", systemImage: "arrow.triangle.2.circlepath") { syncing = true }
                    .disabled(model.isPreview || !sync.available)
                Text(sync.summary).font(.callout).foregroundStyle(.mutedInk)
            }.sheet(isPresented: $syncing) { DeviceSyncSettings() }
            Picker("Search Daymark from any app", selection: Binding(get: { search.choice }, set: { search.set($0) })) {
                ForEach(search.choices.indices, id: \.self) { i in Text(search.choices[i]).tag(i) }
            }.fixedSize().disabled(model.isPreview)
            Text("Use ⌘K in Daymark. Set a shortcut here to search without switching apps. Escape returns to your previous window.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let issue = search.problem { Text(issue).foregroundStyle(.coral) }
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
    var isVisible: Bool { panel?.isVisible == true }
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
