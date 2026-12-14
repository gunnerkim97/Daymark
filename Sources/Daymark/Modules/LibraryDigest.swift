import SwiftUI
import DaymarkCore

struct LibraryDigest: View {
    let digest: NoteDigest

    var body: some View {
        switch digest {
        case let .tasks(groups, minutes):
            VStack(alignment: .leading, spacing: 16) {
                ForEach(groups, id: \.kind) { group in
                    DigestTaskGroup(group: group, minutes: group.kind == .planned ? minutes : nil)
                }
            }
        case let .reading(articles, repositories, firstRun):
            LazyVStack(alignment: .leading, spacing: 10) {
                let noun = repositories ? "repositories" : "headlines"
                DigestHeading(title: (firstRun ? "Recent " : "New ") + noun, count: articles.count,
                              symbol: repositories ? "star.fill" : "newspaper", color: repositories ? .amber : .tide)
                ForEach(articles.indices, id: \.self) { index in
                    DigestArticle(article: articles[index])
                }
            }
        }
    }
}

private struct DigestHeading: View {
    let title: String
    let count: Int
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 2)
                .background(color.opacity(0.1), in: Capsule())
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

private struct DigestTaskGroup: View {
    let group: NoteDigest.Group
    let minutes: Int?

    private var style: (symbol: String, color: Color) {
        switch group.kind {
        case .planned: return ("calendar", .brand)
        case .finished: return ("checkmark.circle.fill", .good)
        case .remaining: return ("circle.dashed", .amber)
        case .tomorrow: return ("sunrise.fill", .iris)
        case .deadlines: return ("flag.fill", .coral)
        }
    }

    var body: some View {
        let timed = group.rows.contains { $0.minute != nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DigestHeading(title: group.kind.title, count: group.count, symbol: style.symbol, color: style.color)
                Spacer(minLength: 4)
                if let minutes {
                    Label(Display.minutes(minutes), systemImage: "clock")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.mutedInk)
                        .accessibilityLabel("\(minutes) minutes scheduled")
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(.wash.opacity(0.65))
            if group.rows.isEmpty {
                Text(group.kind.empty).font(.system(size: 13)).foregroundStyle(.mutedInk)
                    .padding(13)
            }
            ForEach(group.rows, id: \.taskID) { row in
                Divider()
                DigestTaskRow(row: row, showTime: timed)
            }
            if group.rows.count < group.count {
                Text("Showing the first \(group.rows.count) tasks.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).padding(12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.line, lineWidth: 0.8).allowsHitTesting(false))
    }
}

private struct DigestTaskRow: View {
    @EnvironmentObject private var model: Workspace
    let row: NoteDigest.Row
    let showTime: Bool
    @State private var hovered = false

    var body: some View {
        if model.enabled(.tasks), let item = model.item(WorkItem.self, id: row.taskID) {
            Button { model.editTask(item) } label: { content(linked: true) }
                .buttonStyle(.plain)
                .help("Open task “\(item.title)”")
                .onHover { hovered = $0 }
        } else {
            content(linked: false).textSelection(.enabled)
        }
    }

    private func content(linked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if let minute = row.minute {
                Text(Display.time(minute))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(row.status == .finished ? Color.good : .brand)
                    .frame(width: 45, alignment: .leading)
                    .accessibilityLabel("\(row.status == .finished ? "Completed at" : "Scheduled for") \(Display.time(minute))")
            } else if showTime {
                Text("Any time").font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(width: 45, alignment: .leading)
            }
            Text(verbatim: row.title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hovered && linked ? Color.brand : .ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.status == .overdue {
                InfoTag("Overdue", color: .coral, dense: true).fixedSize()
            } else if row.status == .dueToday {
                InfoTag("Due today", color: .amber, dense: true).fixedSize()
            }
            if let duration = row.duration {
                Text(Display.minutes(duration)).monospacedDigit().foregroundStyle(.mutedInk)
                    .font(.system(size: 12)).fixedSize().accessibilityLabel("\(duration) minutes")
            }
            if linked {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovered ? Color.brand : .mutedInk)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .background(hovered && linked ? Color.brand.opacity(0.06) : .clear)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct DigestArticle: View {
    let article: NoteDigest.Article
    @State private var hovered = false

    var body: some View {
        if let website = article.website {
            Link(destination: website) { card(host: website.host) }
                .buttonStyle(.plain).help("Open \(website.absoluteString)")
                .onHover { hovered = $0 }
        } else {
            card(host: nil).textSelection(.enabled)
        }
    }

    private func card(host: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if host != nil || article.source != nil || article.language != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    TagFlow(gap: 5) {
                        if let host { InfoTag(host, symbol: "globe", color: .tide, dense: true) }
                        if let source = article.source, source != host {
                            let profile = source.hasPrefix("@")
                            InfoTag(source, symbol: profile ? "star" : "dot.radiowaves.left.and.right", color: .mutedInk, dense: true)
                        }
                        if let language = article.language { InfoTag(language, symbol: "chevron.left.forwardslash.chevron.right", color: .iris, dense: true) }
                    }
                    Spacer(minLength: 0)
                    if host != nil {
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.brand).accessibilityHidden(true)
                    }
                }
            }
            Text(verbatim: article.title)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(hovered ? Color.brand : .ink)
            if !article.detail.isEmpty {
                Text(verbatim: article.detail)
                    .font(.system(size: 13)).lineSpacing(2).foregroundStyle(.mutedInk)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(hovered ? Color.brand.opacity(0.05) : .canvas.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(hovered ? Color.brand.opacity(0.55) : .line, lineWidth: 0.8).allowsHitTesting(false))
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
