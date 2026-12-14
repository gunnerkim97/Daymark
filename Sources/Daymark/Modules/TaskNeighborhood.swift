import SwiftUI
import DaymarkCore

struct TaskNeighborhood: View {
    @EnvironmentObject private var model: Workspace
    let center: WorkItem
    let chain: [UUID]
    @State private var previousOffset = 0
    @State private var nextOffset = 0
    private let step = 4
    private let nodeHeight: CGFloat = 77
    private let gap: CGFloat = 9

    var body: some View {
        let graph = model.dependencies
        let left = center.waitsFor
        let right = graph.unlocks(center.id).map(\.id)
        let prior = page(left, previousOffset)
        let next = page(right, nextOffset)
        GeometryReader { geo in
            ScrollView {
                if geo.size.width >= 736 {
                    let width = geo.size.width
                    let bridge: CGFloat = width > 895 ? 46 : 29
                    let middle = max(232, min(320, width * 0.30))
                    let side = floor((width - middle) / 2 - bridge)
                    let height = max(231, CGFloat(max(prior.count, next.count)) * (nodeHeight + gap) - gap)
                    VStack(alignment: .leading, spacing: 13) {
                        HStack(spacing: 0) {
                            heading(left, before: true).frame(width: side)
                            Text("Selected task").font(.system(size: 13, weight: .semibold)).foregroundStyle(.mutedInk)
                                .frame(width: middle + bridge * 2)
                            heading(right, before: false).frame(width: side)
                        }
                        HStack(spacing: 0) {
                            neighbors(prior, before: true).frame(width: side)
                            paths(prior, before: true, height: height).frame(width: bridge, height: height)
                            target.frame(width: middle)
                            paths(next, before: false, height: height).frame(width: bridge, height: height)
                            neighbors(next, before: false).frame(width: side)
                        }.frame(minHeight: height)
                        legend
                    }.padding(.vertical, 8).frame(width: width)
                } else {
                    VStack(spacing: 12) {
                        heading(left, before: true)
                        neighbors(prior, before: true)
                        Image(systemName: "arrow.down").foregroundStyle(.mutedInk).accessibilityHidden(true)
                        target
                        Image(systemName: "arrow.down").foregroundStyle(.mutedInk).accessibilityHidden(true)
                        heading(right, before: false)
                        neighbors(next, before: false)
                        legend
                    }.padding(.vertical, 7)
                }
            }
        }
    }

    private var legend: some View {
        Text("Choose a linked task to center it. Use ⌘[ to retrace your steps.")
            .font(.callout).foregroundStyle(.mutedInk)
            .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 9)
    }

    private func page(_ values: [UUID], _ offset: Int) -> [UUID] {
        let safe = min(offset, max(0, (values.count - 1) / step * step))
        return Array(values.dropFirst(safe).prefix(step))
    }

    private func heading(_ ids: [UUID], before: Bool) -> some View {
        let offset = before ? $previousOffset : $nextOffset
        let start = min(offset.wrappedValue, max(0, (ids.count - 1) / step * step))
        return HStack(spacing: 6) {
            Text(before ? "Requires" : "Unlocks").font(.system(size: 13, weight: .semibold))
            if ids.count <= step {
                InfoTag(String(ids.count), color: .mutedInk, dense: true)
            } else {
                Text("\(start + 1)–\(min(ids.count,start + step)) of \(ids.count)").font(.caption).foregroundStyle(.mutedInk)
            }
            Spacer(minLength: 0)
            if ids.count > step {
                IconButton("Previous links", "chevron.left") { offset.wrappedValue = max(0, start - step) }.disabled(start == 0)
                IconButton("Next links", "chevron.right") { offset.wrappedValue = start + step }.disabled(start + step >= ids.count)
            }
        }.frame(height: 29)
    }

    @ViewBuilder private func neighbors(_ ids: [UUID], before: Bool) -> some View {
        if ids.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: before ? "checkmark.circle" : "flag")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(before ? Color.good : .mutedInk)
                Text(before ? "No prerequisites" : "No dependent tasks").font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity).frame(height: 86)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.line, style: StrokeStyle(lineWidth: 1, dash: [5,4])))
        } else {
            VStack(spacing: gap) {
                ForEach(ids, id: \.self) { id in
                    if let item = model.dependencies.items[id] {
                        TaskMapNode(item: item, prominent: before && chain.dropLast().last == item.id, height: nodeHeight)
                    } else {
                        Button { model.editTask(center) } label: {
                            Label("Missing task", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(.coral)
                                .frame(maxWidth: .infinity).frame(height: nodeHeight)
                                .background(.coral.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
                        }.buttonStyle(.plain).help("Edit links on the selected task")
                    }
                }
            }
        }
    }

    private var target: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TaskMapState(item: center)
                Spacer(minLength: 2)
                Text(Display.minutes(center.duration)).font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
            }
            Text(center.title).font(.system(size: 16, weight: .semibold)).lineLimit(3).help(center.title)
                .fixedSize(horizontal: false, vertical: true)
            if !center.steps.isEmpty {
                let done = center.steps.filter(\.isDone).count
                ProgressView(value: Double(done), total: Double(center.steps.count))
                    .tint(.brand).accessibilityLabel("Checklist").accessibilityValue("\(done) of \(center.steps.count)")
                Text("\(done) of \(center.steps.count) steps").foregroundStyle(.mutedInk).font(.caption)
            }
            TagFlow(gap: 6) {
                if let day = center.day {
                    InfoTag(day.formatted(.dateTime.month(.abbreviated).day()), symbol: "calendar", color: .brand, dense: true)
                }
                if let date = center.deadline {
                    InfoTag("Due " + date.formatted(.dateTime.month(.abbreviated).day()), symbol: "flag.fill", color: .amber, dense: true)
                }
                if center.day == nil && center.deadline == nil {
                    InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true)
                }
            }
            Divider()
            HStack {
                TaskCheck(task: center)
                Button(center.isDone ? "Reopen" : "Complete") { model.toggle(center) }
                    .buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                if model.enabled(.focus) && !center.isDone {
                    IconButton("Focus on this task", "timer") { model.go(.focus, id: center.id) }
                }
                IconButton("Edit task", "pencil") { model.editTask(center) }
            }
        }.padding(16).background(.paper, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.brand.opacity(0.72), lineWidth: 1.5))
            .shadow(color: .brand.opacity(0.06), radius: 4, y: 2)
    }

    private func paths(_ ids: [UUID], before: Bool, height: CGFloat) -> some View {
        let graph = model.dependencies
        let marked = chain.dropLast().last
        let colors = ids.map { id -> Color in
            guard let task = graph.items[id] else { return .coral }
            if before && id == marked { return .iris }
            return task.isDone ? .good : .mutedInk.opacity(0.52)
        }
        return Canvas { context, size in
            for (index, color) in colors.enumerated() {
                let y = height * 0.5 + (CGFloat(index) - CGFloat(colors.count - 1) / 2) * (nodeHeight + gap)
                let a = CGPoint(x: 0, y: before ? y : height / 2)
                let b = CGPoint(x: size.width - 4, y: before ? height / 2 : y)
                var line = Path()
                line.move(to: a)
                line.addCurve(to: b, control1: CGPoint(x: size.width * 0.58, y: a.y),
                              control2: CGPoint(x: size.width * 0.42, y: b.y))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                var arrow = Path()
                arrow.move(to: CGPoint(x: b.x - 2, y: b.y - 3.5))
                arrow.addLine(to: CGPoint(x: b.x + 3, y: b.y))
                arrow.addLine(to: CGPoint(x: b.x - 2, y: b.y + 3.5))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(color))
            }
        }.accessibilityHidden(true)
    }
}
