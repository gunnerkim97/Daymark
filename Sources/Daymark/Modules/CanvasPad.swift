import AppKit
import SwiftUI

/// The board and its cards receive local document events only. Measure drag
/// deltas in window coordinates so a card can follow the cursor while the
/// frame of the receiving view itself is moving.
struct CanvasPad: NSViewRepresentable {
    enum Input {
        case pan(CGSize)
        case magnify(CGFloat, CGPoint)
        case click(point: CGPoint, twice: Bool)
        case drag(origin: CGPoint, translation: CGSize, ended: Bool)
    }
    var card = false
    let act: (Input) -> Void
    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateNSView(_ view: Surface, context: Context) {
        view.act = act
        view.card = card
    }

    final class Surface: NSView {
        var card = false
        var act: ((Input) -> Void)?
        private var start: (window: CGPoint, local: CGPoint)?
        private var previous: CGPoint?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }

        override func mouseDown(with event: NSEvent) {
            let point = event.locationInWindow
            start = (point, convert(point, from: nil))
            previous = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let point = event.locationInWindow
            let origin = card ? start.window : (previous ?? start.window)
            let delta = CGSize(width: point.x - origin.x, height: origin.y - point.y)
            guard previous != nil || hypot(delta.width, delta.height) >= 3 else { return }
            previous = point
            if card { act?(.drag(origin: start.local, translation: delta, ended: false)) }
            else { act?(.pan(delta)) }
        }

        override func mouseUp(with event: NSEvent) {
            defer { start = nil; previous = nil }
            guard let start else { return }
            if previous == nil {
                act?(.click(point: start.local, twice: event.clickCount == 2))
            } else if card {
                let point = event.locationInWindow
                let delta = CGSize(width: point.x - start.window.x, height: start.window.y - point.y)
                act?(.drag(origin: start.local, translation: delta, ended: true))
            }
        }
        override func scrollWheel(with event: NSEvent) {
            let force: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
            if event.modifierFlags.contains(.command) {
                act?(.magnify(exp(max(-1, min(1, event.scrollingDeltaY * force * 0.008))),
                              convert(event.locationInWindow, from: nil)))
            } else {
                act?(.pan(.init(width: event.scrollingDeltaX * force, height: event.scrollingDeltaY * force)))
            }
        }
        override func magnify(with event: NSEvent) {
            act?(.magnify(max(0.6, min(1.65, 1 + event.magnification)), convert(event.locationInWindow, from: nil)))
        }
    }
}
