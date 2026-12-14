import SwiftUI
import DaymarkCore

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let darkMode = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = darkMode ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

extension ShapeStyle where Self == Color {
    static var ink: Color { Color.adaptive(0x222634, 0xF2F3F7) }
    static var mutedInk: Color { Color.adaptive(0x5F687B, 0xA6AFC0) }
    static var brand: Color { Color.adaptive(0x385FDB, 0x8CA7FF) }
    static var canvas: Color { Color.adaptive(0xF6F7FB, 0x181A20) }
    static var paper: Color { Color.adaptive(0xFFFFFF, 0x22252D) }
    static var line: Color { Color.adaptive(0xE3E6EE, 0x353A46) }
    static var wash: Color { Color.adaptive(0xEFF2F8, 0x30343E) }
    static var sidebar: Color { Color.adaptive(0xEDF0F7, 0x1C1F26) }
    static var good: Color { Color.adaptive(0x147656, 0x57CA9D) }
    static var amber: Color { Color.adaptive(0x98590B, 0xF2B766) }
    static var iris: Color { Color.adaptive(0x7C55CA, 0xBA9DFD) }
    static var coral: Color { Color.adaptive(0xB14344, 0xF58886) }
    static var tide: Color { Color.adaptive(0x047286, 0x52C3DA) }
}

extension Color {
    static func project(_ tint: String) -> Color {
        switch tint {
        case "green": return .good
        case "purple": return .iris
        case "orange": return .amber
        case "red": return .coral
        case "teal": return .tide
        default: return .brand
        }
    }
}

extension View {
    func panel(padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .background(.paper, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.line.opacity(0.9), lineWidth: 0.8).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.025), radius: 4, y: 2)
    }
}

/// Use at the outer page edge only. A traditional macOS scroller sits in
/// the shell's trailing margin, keeping the card edges flush with the toolbar.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        GeometryReader { area in
            ScrollView {
                content().frame(width: area.size.width, alignment: .topLeading)
            }
        }
    }
}

struct ModuleToolbar<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 10, content: content).frame(minHeight: 36)
    }
}

struct IconButton: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false
    init(_ label: String, _ symbol: String, action: @escaping () -> Void) {
        self.label = label; self.symbol = symbol; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovered ? Color.ink : .mutedInk)
                .frame(width: 28, height: 28)
                .background(hovered ? Color.mutedInk.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).help(label)
        .onHover { hovered = $0 }
    }
}

struct EmptyPanel: View {
    let title: String
    let symbol: String
    let message: String
    init(_ title: String, symbol: String, message: String) {
        self.title = title; self.symbol = symbol; self.message = message
    }
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 24, weight: .regular)).foregroundStyle(.brand).padding(.bottom, 2)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink)
            Text(message).font(.system(size: 13)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 330)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DaymarkSymbol: View {
    var size: CGFloat = 30
    var body: some View {
        Canvas { ctx, full in
            ctx.scaleBy(x: full.width / 100, y: full.height / 100)
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerRadius: 26, style: .continuous),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.37, green: 0.57, blue: 1), Color(red: 0.18, green: 0.27, blue: 0.78)]), startPoint: .zero, endPoint: CGPoint(x: 96, y: 96)))
            let sun = Path(ellipseIn: CGRect(x: 49, y: 18, width: 31, height: 31))
            ctx.fill(sun, with: .color(Color(red: 1, green: 0.83, blue: 0.47)))
            for i in 0...1 {
                var wave = Path()
                let y = CGFloat(i * 17)
                wave.move(to: CGPoint(x: 19, y: 52 + y))
                wave.addCurve(to: CGPoint(x: 81, y: 51 + y), control1: CGPoint(x: 35, y: 33 + y), control2: CGPoint(x: 55, y: 75 + y))
                ctx.stroke(wave, with: .color(.white.opacity(i == 0 ? 1 : 0.75)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

enum Display {
    static func minutes(_ duration: Int) -> String {
        let parts = (duration / 60, duration % 60)
        return parts.0 == 0 ? "\(parts.1)m" : (parts.1 == 0 ? "\(parts.0)h" : "\(parts.0)h \(parts.1)m")
    }
    static func time(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
