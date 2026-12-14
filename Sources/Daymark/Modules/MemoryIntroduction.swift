import SwiftUI
import DaymarkCore

struct MemoryIntroduction: View {
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 22) {
                VStack(alignment: .leading, spacing: 13) {
                    InfoTag("Off", symbol: "lock", color: .mutedInk)
                    Text("Pick up where you left off")
                        .font(.system(size: compact ? 22 : 26, weight: .bold))
                        .tracking(-0.55)
                    Text("Find an earlier decision, check the reason behind it or give an agent a short briefing with sources.")
                        .foregroundStyle(.mutedInk).lineSpacing(3).frame(maxWidth: 420, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 9) { actions }.fixedSize()
                        VStack(alignment: .leading, spacing: 9) { actions }
                    }.controlSize(.large).padding(.top, 4)
                }
                Spacer(minLength: 0)
                if !compact {
                    MemoryMark().frame(width: 247, height: 180).accessibilityHidden(true)
                        .padding(.trailing, 22)
                }
            }.padding(compact ? 4 : 16).panel()
            let columns = compact ? 1 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 13) {
                feature("link", .tide, "Trace a claim", "See the supporting words and the version they came from.")
                feature("arrow.triangle.branch", .coral, "Resolve disagreements", "Compare both sources before choosing which account to keep.")
                feature("hand.raised", .iris, "Decide what agents see", "Share a project or keep memory entirely to yourself.")
            }
            Label("Memory starts empty. Diary entries and agent runs each need your approval.", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.mutedInk).padding(.horizontal, 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { fileActions }.fixedSize()
                VStack(alignment: .leading, spacing: 10) { fileActions }
            }
            MemoryFollowCleanup()
        }
    }

    @ViewBuilder private var fileActions: some View {
        Button("Manage saved copies", systemImage: "externaldrive") {
            desk.panel = .copies(nil)
        }.help("Review or remove copies without enabling Memory")
        Button("Compare exports…", systemImage: "rectangle.on.rectangle.angled") {
            desk.comparingExports = true
        }.help("Open two exported files or a temporary example without enabling Memory")
    }

    @ViewBuilder private var actions: some View {
        Button("Choose sources", systemImage: "plus") { desk.panel = .settings }
            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        Button("Try Memory", systemImage: "book") { desk.panel = .practice }
            .help("Use a temporary gallery project without enabling Memory")
    }

    private func feature(_ symbol: String, _ color: Color, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(color)
                .frame(width: 33, height: 33).background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.headline)
            Text(text).foregroundStyle(.mutedInk).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: compact ? 0 : 126, alignment: .topLeading).panel()
    }
}

struct MemoryMark: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.51, y: size.height * 0.49)
            let satellites: [(Double, Double, Color, String)] = [
                (0.14, 0.20, .tide, "text.quote"), (0.85, 0.21, .iris, "checkmark"),
                (0.19, 0.82, .amber, "calendar"), (0.83, 0.78, .good, "bookmark.fill")
            ]
            for r in [74.0, 91.0] {
                let frame = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                context.stroke(Path(ellipseIn: frame), with: .color(.memoryInk.opacity(0.16)), style: .init(lineWidth: 1, dash: [2, 4]))
            }
            for (x, y, color, icon) in satellites {
                let position = CGPoint(x: size.width * x, y: size.height * y)
                var line = Path()
                line.move(to: center)
                line.addQuadCurve(to: position, control: .init(x: center.x, y: position.y))
                context.stroke(line, with: .color(color.opacity(0.48)), lineWidth: 1.5)
                let rect = CGRect(x: position.x - 19, y: position.y - 19, width: 38, height: 38)
                let circle = Path(ellipseIn: rect)
                context.fill(circle, with: .color(.paper))
                context.fill(circle, with: .color(color.opacity(0.12)))
                context.draw(Text(Image(systemName: icon)).font(.system(size: 14, weight: .medium)).foregroundColor(color), at: position)
            }
            let box = CGRect(x: center.x - 32, y: center.y - 32, width: 64, height: 64)
            context.fill(Path(roundedRect: box, cornerRadius: 18), with: .color(.memoryInk))
            context.draw(Text(Image(systemName: "brain.head.profile")).font(.system(size: 29)).foregroundColor(.paper), at: center)
        }
    }
}
