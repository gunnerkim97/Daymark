import AppKit
import SwiftUI
import DaymarkCore

/// The panel borrows the workspace's session and owns no timer. A nonactivating
/// window lets a person pause it while the insertion point stays in their work.
@MainActor
final class MiniFocusController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var compact = false
    private var selected: UUID?
    private var host: NSHostingView<AnyView>?
    private weak var workspace: Workspace?
    private var open: ((UUID?) -> Void)?
    private var lastOrigin: NSPoint?

    func present(_ model: Workspace, task: UUID?, open: @escaping (UUID?) -> Void) {
        guard model.enabled(.focus), !model.isPreview else { return }
        self.open = open
        workspace = model
        model.tick()
        if let panel {
            if let task, model.currentSession == nil, selected != task {
                selected = task
                updateView()
            }
            position(panel)
            panel.orderFrontRegardless()
            return
        }
        selected = task
        let bounds = NSRect(origin: .zero, size: MiniFocus.size(compact))
        let panel = NSPanel(contentRect: bounds, styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Mini Focus"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        let content = NSHostingView(rootView: AnyView(EmptyView()))
        content.sizingOptions = []
        host = content
        panel.contentView = content
        self.panel = panel
        updateView()
        position(panel, initial: true)
        panel.orderFrontRegardless()
    }

    func closeIfNeeded(_ model: Workspace) {
        if !model.enabled(.focus) { panel?.close() }
    }

    private func updateView() {
        guard let workspace else { return }
        host?.rootView = AnyView(MiniFocus(taskID: selected, compact: compact,
            resize: { [weak self] in self?.resize() },
            open: { [weak self] task in self?.open?(task) })
            .environmentObject(workspace).tint(.brand).foregroundStyle(.ink))
    }

    private func resize() {
        guard let panel else { return }
        let old = panel.frame
        compact.toggle()
        let size = panel.frameRect(forContentRect: NSRect(origin: .zero, size: MiniFocus.size(compact))).size
        let frame = NSRect(x: old.maxX - size.width, y: old.maxY - size.height, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        updateView()
        position(panel)
    }

    private func position(_ panel: NSPanel, initial: Bool = false) {
        guard let fallback = NSScreen.main ?? NSScreen.screens.first else { return }
        let size = panel.frame.size
        let visible = fallback.visibleFrame
        let first = NSPoint(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 24)
        let proposed = initial ? (lastOrigin ?? first) : panel.frame.origin
        panel.setFrameOrigin(Self.position(proposed, size: size,
                                           screens: NSScreen.screens.map(\.visibleFrame), fallback: visible))
    }

    /// Keep every control accessible if the screen that held the panel goes away.
    static func position(_ origin: NSPoint, size: NSSize, screens: [NSRect], fallback: NSRect) -> NSPoint {
        let proposed = NSRect(origin: origin, size: size)
        let bounds = screens.first { $0.contains(NSPoint(x: proposed.midX, y: proposed.maxY - 14)) }
            ?? screens.first { $0.intersects(proposed) } ?? fallback
        return NSPoint(x: max(bounds.minX, min(bounds.maxX - size.width, origin.x)),
                       y: max(bounds.minY, min(bounds.maxY - size.height, origin.y)))
    }

    func refreshPosition() { if let panel { position(panel) } }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPanel, closed === panel else { return }
        lastOrigin = closed.frame.origin
        host = nil
        open = nil
        panel = nil
        selected = nil
    }
}
