import SwiftUI

/// Keep unmodified transport keys local to a focused waveform. A search
/// field, text editor or other window retains ordinary typing and shortcuts.
struct ListeningPad: NSViewRepresentable {
    enum Input {
        case range(CGFloat, CGFloat, ended: Bool)
        case step(Int)
        case play, mark, start, end, loop, clear
    }
    let perform: (Input) -> Void

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.focusRingType = .exterior
        return view
    }

    func updateNSView(_ view: Surface, context: Context) { view.performInput = perform }

    final class Surface: NSView {
        var performInput: ((Input) -> Void)?
        private var origin: CGFloat?
        override var acceptsFirstResponder: Bool { true }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            origin = convert(event.locationInWindow, from: nil).x
        }
        override func mouseDragged(with event: NSEvent) {
            if let origin { performInput?(.range(origin, convert(event.locationInWindow, from: nil).x, ended: false)) }
        }
        override func mouseUp(with event: NSEvent) {
            if let origin { performInput?(.range(origin, convert(event.locationInWindow, from: nil).x, ended: true)) }
            origin = nil
        }
        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.intersection([.control, .option, .command]).isEmpty else {
                super.keyDown(with: event)
                return
            }
            let step = event.modifierFlags.contains(.shift) ? 100 : 1_000
            if event.keyCode == 123 { performInput?(.step(-step)); return }
            if event.keyCode == 124 { performInput?(.step(step)); return }
            guard !event.isARepeat else { return }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case " ": performInput?(.play)
            case "m": performInput?(.mark)
            case "i": performInput?(.start)
            case "o": performInput?(.end)
            case "l": performInput?(.loop)
            case "\u{1b}": performInput?(.clear)
            default: super.keyDown(with: event)
            }
        }
    }
}
