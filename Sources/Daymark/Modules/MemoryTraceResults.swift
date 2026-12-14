import SwiftUI
import DaymarkCore

struct MemoryTraceResults: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    let from: String
    let to: String
    let bound: Int
    @State private var steps: [MemoryPathStep]?
    @State private var failure: String?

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
            if let failure { MemoryNotice(failure) }
            else if let steps {
                if let start = steps.first {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Shortest path").font(.headline)
                            Spacer()
                            InfoTag(steps.count == 1 ? "1 step" : "\(steps.count) steps", color: .memoryInk)
                        }
                        if let warning = warning(steps) { MemoryNotice(warning) }
                        VStack(spacing: 0) {
                            MemoryTraceStop(entity: start.from, number: 1)
                            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                                MemoryTraceLink(step: step) { desk.inspect(step.fact) }
                                MemoryTraceStop(entity: step.to, number: index + 2)
                            }
                        }
                        Text("Arrows follow the original claims. The path shows how the names are connected. It cannot establish a new fact between them.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }.panel()
                } else {
                    EmptyPanel("No path in this scope", symbol: "point.3.connected.trianglepath.dotted",
                               message: bound < 16 ? "Try allowing more steps or check the project filter and approved sources." : "Check the project filter and approved sources.")
                        .frame(minHeight: 186).panel()
                }
            } else {
                ProgressView("Following current relationships").frame(maxWidth: .infinity, minHeight: 156)
            }
        }
        .task(id: desk.project) {
            steps = nil
            failure = nil
            let scope = desk.project, start = from, end = to, hops = bound
            do {
                steps = try await model.memoryJob { try $0.trace(from: start, to: end, project: scope, hops: hops) }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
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
                        Text(verbatim: evidence.quote).font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 10) {
                        Text(fact.evidence.first?.title ?? "Evidence").font(.caption).lineLimit(1)
                            .foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        Text(fact.evidenceCount == 1 ? "1 source" : "\(fact.evidenceCount.formatted()) sources")
                            .font(.callout.weight(.medium)).monospacedDigit()
                            .foregroundStyle(.memoryInk).fixedSize()
                    }
                }.padding(12).background(.memoryInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Inspect evidence and review this claim")
                .accessibilityHint("Opens original evidence and review actions")
                .padding(.vertical, 8)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
