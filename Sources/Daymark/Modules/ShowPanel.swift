import SwiftUI
import DaymarkCore

@MainActor
final class ShowPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var lastOrigin: NSPoint?

    func present(_ model: Workspace, open: @escaping () -> Void) {
        guard !model.isPreview, model.enabled(.show), model.liveShow != nil else { return }
        if let panel {
            refreshPosition()
            panel.orderFrontRegardless()
            return
        }
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: ShowPanel.size),
                            styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Run of show"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: ShowPanel(open: open)
            .environmentObject(model).tint(.brand).foregroundStyle(.ink))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(lastOrigin ?? NSPoint(x: screen.maxX - panel.frame.width - 22,
                                                      y: screen.maxY - panel.frame.height - 22))
        }
        refreshPosition()
        panel.orderFrontRegardless()
    }

    func refreshPosition() {
        guard let panel, let fallback = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(MiniFocusController.position(panel.frame.origin, size: panel.frame.size,
                                                         screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback))
    }

    func closeIfNeeded(_ model: Workspace) {
        if let panel, model.liveShow == nil { panel.close() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPanel, closed === panel else { return }
        lastOrigin = closed.frame.origin
        panel = nil
    }
}

struct ShowPanel: View {
    static let size = CGSize(width: 324, height: 226)
    @EnvironmentObject private var model: Workspace
    let open: () -> Void

    var body: some View {
        Group {
            if let live = model.liveShow {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let timeline = ShowTimeline(live: live, at: model.showNow)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            ShowStatus(live: live)
                            Text(live.run.schedule.title).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                            Spacer(minLength: 2)
                            IconButton("Open current cue", "arrow.up.forward.app", action: open)
                        }
                        HStack {
                            Text(live.current.cue.title).font(.system(size: 17, weight: .semibold))
                                .lineLimit(2).help(live.current.cue.title)
                            Spacer(minLength: 0)
                            ShowCounter(remaining: timeline.remaining ?? 0, compact: true)
                                .frame(maxWidth: 110, alignment: .trailing)
                        }.frame(height: 52)
                        HStack(spacing: 7) {
                            Text(timeline.next == nil ? "Final cue" : "Next").foregroundStyle(.mutedInk)
                            if let next = timeline.next {
                                Text(next.beat.cue.title).lineLimit(1).help(next.beat.cue.title)
                            }
                        }.frame(height: 17)
                        HStack(spacing: 6) {
                            if let anchor = timeline.deadline {
                                Label(anchor.title, systemImage: anchor.cueID == nil ? "flag.fill" : "lock.fill")
                                    .foregroundStyle(.iris).lineLimit(1).help(anchor.title)
                                Text(ShowText.time(anchor.time, from: live.run.schedule.start)).monospacedDigit()
                                Spacer(minLength: 0)
                                InfoTag(ShowText.difference(anchor.difference), color: anchor.late > 0 ? .coral : .good, dense: true)
                                    .fixedSize().monospacedDigit()
                            } else {
                                Label("Expected finish", systemImage: "flag")
                                Spacer()
                                Text(ShowText.time(timeline.end, from: live.run.schedule.start)).monospacedDigit()
                            }
                        }.padding(.horizontal, 9).frame(height: 32)
                            .background(.wash, in: RoundedRectangle(cornerRadius: 8))
                        HStack {
                            Text("Cue \(live.index + 1) of \(live.run.schedule.rows.count)").foregroundStyle(.mutedInk)
                                .monospacedDigit().font(.callout)
                            Spacer()
                            ShowControls(live: live, next: timeline.next, mini: true)
                        }.frame(height: 28)
                    }.padding(.horizontal, 14)
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.paper)
    }
}
