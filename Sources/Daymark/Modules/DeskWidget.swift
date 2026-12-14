import SwiftUI
import DaymarkCore

struct DeskWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        let desks = model.recentDesks
        if desks.isEmpty {
            VStack(spacing: 9) {
                EmptyPanel("Set up a desk", symbol: ModuleID.desks.symbol,
                           message: "Collect your files, websites and a starting point.")
                    .frame(height: 100)
                Button("New desk", systemImage: "plus") { model.go(.desks, section: .deskNew) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { viewport in
                let limit = viewport.size.width >= 512 ? 6 : 3
                let columns = Array(repeating: GridItem(.flexible(), spacing: 22), count: limit / 3)
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(desks.prefix(limit)) { desk in row(desk) }
                }
            }
        }
    }

    private func row(_ desk: WorkDesk) -> some View {
        Button { model.go(.desks, id: desk.id) } label: {
            HStack(spacing: 10) {
                DeskGlyph(desk: desk, small: true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(desk.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 12) {
                        if let ref = desk.start {
                            Label(ref.kind.label, systemImage: ref.kind.symbol).lineLimit(1)
                        } else if desk.layout != nil {
                            Label("Layout", systemImage: "square.grid.2x2")
                        }
                        if !desk.resources.isEmpty {
                            Text(desk.resources.count == 1 ? "1 item" : "\(desk.resources.count) items")
                                .monospacedDigit().fixedSize()
                        }
                    }.font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.mutedInk)
            }.frame(height: 52).padding(.horizontal, 9).contentShape(Rectangle())
                .background(Color.canvas, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).help("Review \(desk.title)").accessibilityHint("Choose what to open")
    }
}
