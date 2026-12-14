import AppKit
import SwiftUI

@MainActor final class DeliveryApplication: NSObject, NSApplicationDelegate {
    let reader = Inspector()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = NSHostingView(rootView: DeliveryView(reader: reader))
        view.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 714),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Daymark Delivery"
        window.contentView = view
        window.contentMinSize = NSSize(width: 896, height: 600)
        window.setContentSize(NSSize(width: 1080, height: 714))
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()
        self.window = window
        installMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            bar.addItem(item)
            return submenu
        }

        let main = menu("Daymark Delivery")
        main.addItem(withTitle: "About Daymark Delivery", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        main.addItem(.separator())
        main.addItem(withTitle: "Hide Daymark Delivery", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        main.addItem(withTitle: "Quit Daymark Delivery", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        file.addItem(withTitle: "Check Folder…", action: #selector(earlier), keyEquivalent: "o").target = self
        let later = file.addItem(withTitle: "Open Manifest…", action: #selector(later), keyEquivalent: "o")
        later.keyEquivalentModifierMask = [.command, .shift]
        later.target = self
        file.addItem(withTitle: "Try an Example", action: #selector(example), keyEquivalent: "").target = self
        file.addItem(withTitle: "Clear Comparison", action: #selector(clear), keyEquivalent: "k").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        for (label, key) in [("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a")] {
            let selector = label == "Select All" ? "selectAll:" : label.lowercased() + ":"
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    @objc private func earlier() { reader.choose(manifest: false) }
    @objc private func later() { reader.choose(manifest: true) }
    @objc private func clear() { reader.clear() }
    @objc private func example() { reader.example() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main enum Boot {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = DeliveryApplication()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
