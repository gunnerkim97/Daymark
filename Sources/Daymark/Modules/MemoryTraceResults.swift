import SwiftUI
import DaymarkCore

struct MemoryTraceResults: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    let from: String
    let to: String
    let bound: Int
    @State private var routes: MemoryRoutes?
    @State private var failure: String?
    @State private var second = false
    @State private var refresh = UUID()
    let trust: MemoryRouteTrust
    let forward: Bool
    @Binding var alternate: Bool

    private func warning(_ steps: [MemoryPathStep]) -> String? {
        var flags = [String]()
        if steps.contains(where: { $0.contested }) { flags.append("disputed") }
        if steps.contains(where: { !$0.fact.trust.established }) { flags.append("unreviewed") }
        if steps.contains(where: { $0.fact.negated }) { flags.append("denied") }
        guard !flags.isEmpty else { return nil }
        return "Check the evidence for " + flags.formatted(.list(type: .and)) + " claims before relying on this path."
    }

    var body: some View {
        Group {
            if let failure {
                MemoryNotice(failure)
                Button("Try again") { refresh = UUID() }
            } else if let routes {
                result(routes)
            } else {
                ProgressView("Following current relationships").frame(maxWidth: .infinity, minHeight: 156)
            }
        }
        .task(id: "\(desk.project?.uuidString ?? "workspace")/\(refresh)") {
            routes = nil
            failure = nil
            let scope = desk.project, start = from, end = to, hops = bound
            let level = trust, directed = forward, compare = alternate
            do {
                let found = try await model.memoryJob {
                    try $0.routes(from: start, to: end, project: scope, hops: hops, trust: level,
                                  forward: directed, alternate: compare)
                }
                try Task.checkCancellation()
                second = false
                routes = found
                if let deadline = found.nextTransition {
                    while deadline > Date() {
                        try await Task.sleep(for: .seconds(min(300, max(0.05, deadline.timeIntervalSinceNow))))
                    }
                    try Task.checkCancellation()
                    routes = nil
                    refresh = UUID()
                }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    @ViewBuilder private func result(_ routes: MemoryRoutes) -> some View {
        switch routes.primary.state {
        case .limited:
            MemoryNotice("The search reached its review limit. A path may still exist. Try fewer steps, a smaller project or a different filter.")
        case .noMatch:
            EmptyPanel("No matching path", symbol: "point.3.connected.trianglepath.dotted",
                       message: "Check the direction, allowed claims, maximum steps and project. Only current relationships from approved sources are included.")
                .frame(minHeight: 186).panel()
        case .found:
            let selected = second ? routes.alternate ?? routes.primary : routes.primary
            let steps = selected.steps
            if let start = steps.first {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(second ? "Different records" : "Shortest path").font(.headline)
                        Spacer()
                        if !alternate {
                            Button("Compare paths") { alternate = true }
                                .help("Check for a second path that shares no claims or source records with this one")
                        }
                        InfoTag(steps.count == 1 ? "1 step" : "\(steps.count) steps", color: .memoryInk)
                    }
                    if let other = routes.alternate {
                        comparison(first: routes.primary, other: other)
                    }
                    if let warning = warning(steps) { MemoryNotice(warning) }
                    VStack(spacing: 0) {
                        MemoryTraceStop(entity: start.from, number: 1)
                        ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                            MemoryTraceLink(step: step) { desk.inspect(step.fact) }
                            MemoryTraceStop(entity: step.to, number: index + 2)
                        }
                    }
                    Text("Arrows follow the original claims. A path cannot establish a new fact between the two names.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.panel()
            }
        }
    }

    @ViewBuilder private func comparison(first: MemoryRoute, other: MemoryRoute) -> some View {
        switch other.state {
        case .noMatch:
            MemoryNotice("No second path with separate records was found for this route and these filters.",
                         symbol: "doc.on.doc", color: .memoryInk)
        case .limited:
            MemoryNotice("The second search reached its review limit. A route with separate records may still exist.")
        case .found:
            VStack(alignment: .leading, spacing: 8) {
                choice(first, label: "First", active: false)
                choice(other, label: "Second", active: true)
                Text("The paths share no claims or source records. One record could still be a copy of another.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choice(_ route: MemoryRoute, label: String, active: Bool) -> some View {
        let middle = route.steps.dropLast().map(\.to.name)
        let names = middle.isEmpty ? "Direct" : "Via " + middle.formatted(.list(type: .and))
        return Button {
            second = active
        } label: {
            HStack(spacing: 9) {
                Image(systemName: second == active ? "checkmark.circle.fill" : "circle")
                    .frame(width: 17).foregroundStyle(second == active ? Color.memoryInk : .mutedInk)
                Text(label).fontWeight(.medium).frame(width: 55, alignment: .leading)
                Text(verbatim: names).lineLimit(2).multilineTextAlignment(.leading).help(names)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(route.steps.count.formatted()).monospacedDigit().frame(width: 24, alignment: .trailing)
                Text(route.steps.count == 1 ? "step" : "steps").frame(width: 37, alignment: .leading)
                    .foregroundStyle(.mutedInk)
            }.font(.callout).padding(9).background(.memoryInk.opacity(second == active ? 0.095 : 0.035),
                                                    in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(second == active ? .isSelected : [])
    }
}

private struct MemoryTraceStop: View {
    @EnvironmentObject private var desk: MemoryDesk
    let entity: MemoryEntity
    let number: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(number.formatted()).monospacedDigit().font(.callout.weight(.semibold))
                .foregroundStyle(.memoryInk).frame(width: 30, height: 30)
                .background(.memoryInk.opacity(0.105), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entity.name).font(.system(size: 15, weight: .semibold)).lineLimit(3).help(entity.name)
                Label(entity.kind.rawValue.capitalized, systemImage: entity.kind.atlasSymbol)
                    .font(.caption).foregroundStyle(entity.kind.atlasColor)
            }
            Spacer(minLength: 0)
            Button("Timeline") {
                desk.open(.timeline)
                desk.entity = entity
            }.help("Follow \(entity.name) through time")
        }.padding(.vertical, 5)
    }
}

struct MemoryTraceLink: View {
    let step: MemoryPathStep
    let inspect: () -> Void
    private var fact: MemoryFact { step.fact }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 4) {
                Rectangle().frame(width: 2)
                Image(systemName: step.reversed ? "arrow.up" : "arrow.down")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.memoryInk)
                Rectangle().frame(width: 2)
            }.foregroundStyle(.memoryInk.opacity(0.32)).frame(width: 30).accessibilityHidden(true)
            Button(action: inspect) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 9) {
                        Text(fact.atlasStatement).fontWeight(.medium).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk)
                    }
                    TagFlow {
                        InfoTag(fact.trust.label, symbol: fact.trust.atlasSymbol, color: fact.trust.tint, dense: true)
                        if step.contested { InfoTag("Disputed", color: .coral, dense: true) }
                        if fact.negated { InfoTag("Denied", color: .coral, dense: true) }
                        if step.reversed { InfoTag("Read upward", symbol: "arrow.up", color: .memoryInk, dense: true) }
                    }
                    if let evidence = fact.evidence.first {
                        Text(verbatim: evidence.previewText).font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 10) {
                        Text(fact.evidence.first?.title ?? "Evidence").font(.caption).lineLimit(1)
                            .foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        HStack(spacing: 5) {
                            Text(fact.evidenceCount.formatted()).monospacedDigit()
                            Text(fact.evidenceCount == 1 ? "source" : "sources").frame(width: 49, alignment: .leading)
                        }.font(.callout.weight(.medium)).foregroundStyle(.memoryInk).fixedSize()
                    }
                }.padding(12).background(.memoryInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Inspect evidence and review this claim")
                .accessibilityHint("Opens original evidence and review actions")
                .padding(.vertical, 8)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
