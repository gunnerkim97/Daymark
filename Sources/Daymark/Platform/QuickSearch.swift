import AppKit
import SwiftUI
import DaymarkCore

/// The keyboard shortcut and the Today menu open the same palette as ⌘K.
/// Querying never activates the main app. A confirmed action does.
@MainActor
final class QuickSearchController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    func toggle(model: Workspace, open: @escaping () -> Bool) {
        if panel != nil { close(); return }
        guard !model.isPreview, let screen = NSScreen.screens.first(where: {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        }) ?? NSScreen.main else { return }
        let frame = Self.placement(in: screen.visibleFrame)
        let palette = CapturePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        palette.isFloatingPanel = true
        palette.level = .floating
        palette.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        palette.hidesOnDeactivate = false
        palette.isReleasedWhenClosed = false
        palette.isOpaque = false
        palette.hasShadow = true
        palette.backgroundColor = .clear
        palette.appearance = NSApp.appearance
        palette.title = "Search Daymark"
        palette.delegate = self
        let root = QuickSearchView(size: frame.size, prepare: { [weak self, weak palette] in
            guard let self, let palette, self.panel === palette else { return false }
            self.close()
            return open()
        }, cancel: { [weak self] in self?.close() }).environmentObject(model)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        palette.contentView = host
        palette.setFrame(frame, display: false)
        panel = palette
        palette.makeKeyAndOrderFront(nil)
    }

    static func placement(in screen: NSRect) -> NSRect {
        let w = min(680, max(1, screen.width - 28))
        let h = min(488, max(1, screen.height - 28))
        return NSRect(x: screen.midX - w / 2, y: screen.maxY - (screen.height - h) * 0.31 - h,
                      width: w, height: h).integral
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let previous = notification.object as? NSPanel, panel === previous else { return }
        Task { @MainActor [weak self] in
            await Task.yield()
            if !previous.isKeyWindow, self?.panel === previous, previous.attachedSheet == nil { self?.close() }
        }
    }

    func close() {
        guard let old = panel else { return }
        panel = nil
        old.delegate = nil
        old.orderOut(nil)
        old.contentView = nil
    }
}

struct QuickSearchView: View {
    let size: CGSize
    var initial = ""
    var scope: WorkspaceSearch.Kind?
    var linkedOnly = false
    let prepare: () -> Bool
    let cancel: () -> Void
    var body: some View {
        CommandPalette(initial: initial, scope: scope, linkedOnly: linkedOnly, floating: size,
                       prepare: prepare, cancel: cancel)
            .frame(width: size.width, height: size.height)
            .foregroundStyle(.ink).tint(.brand)
            .background(.canvas, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1).allowsHitTesting(false)
            }
    }
}
