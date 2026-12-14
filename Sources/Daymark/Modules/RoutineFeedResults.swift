import SwiftUI
import DaymarkCore

struct RoutineSourceSummary: View {
    let job: Routine
    var includeFilters = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(job.sources.enumerated()), id: \.offset) { index, source in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if job.sources.count > 1 {
                        Text("\(index + 1)").font(.caption.weight(.medium)).monospacedDigit().frame(width: 15)
                    }
                    Label(job.action == .githubStars ? "@" + source : source,
                          systemImage: job.action == .githubStars ? "person" : "globe")
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(.mutedInk)
            }
            if includeFilters, let filters = job.feedRule {
                if !filters.include.isEmpty {
                    badges(filters.matchAll ? "Keep all" : "Keep any", items: filters.include, tint: .tide)
                }
                if !filters.exclude.isEmpty { badges("Exclude", items: filters.exclude, tint: .coral) }
                if !filters.languages.isEmpty { badges("Languages", items: filters.languages, tint: .iris) }
                if filters.maximum < 100 { InfoTag("Up to \(filters.maximum) per check", symbol: "number", dense: true) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func badges(_ label: String, items: [String], tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(label).font(.callout).foregroundStyle(.mutedInk).frame(width: 77, alignment: .leading)
            TagFlow(gap: 5) {
                ForEach(items, id: \.self) { term in InfoTag(term, color: tint, dense: true) }
            }
        }
    }
}

struct RoutineFeedStats: View {
    let reports: [RoutineSourceReport]
    @State private var expanded = false
    private var errors: Int { reports.filter { $0.issue != nil }.count }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 8) {
                ForEach(reports) { source in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(verbatim: source.label).fontWeight(.medium).lineLimit(1).help(source.label)
                            Spacer()
                            if source.issue == nil {
                                Text("\(source.kept) of \(source.count) kept").monospacedDigit()
                                    .foregroundStyle(.mutedInk).fixedSize()
                            }
                        }
                        if let issue = source.issue {
                            Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if source.kept < source.count {
                            TagFlow(gap: 5) {
                                if source.filtered > 0 { InfoTag("\(source.filtered) filtered", color: .mutedInk, dense: true) }
                                if source.matchedBefore > 0 { InfoTag("\(source.matchedBefore) seen", color: .mutedInk, dense: true) }
                                if source.duplicates > 0 { InfoTag("\(source.duplicates) repeated", color: .mutedInk, dense: true) }
                                if source.beyondLimit > 0 { InfoTag("\(source.beyondLimit) over limit", color: .amber, dense: true) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(.top, 6)
        } label: {
            HStack(spacing: 7) {
                Text("Source details").font(.callout.weight(.medium))
                InfoTag("\(reports.reduce(0) { $0 + $1.count }) items", color: .mutedInk, dense: true)
                if errors > 0 { InfoTag("\(errors) failed", color: .coral, dense: true) }
            }
        }.font(.callout).onAppear { if errors > 0 { expanded = true } }
    }
}

struct RoutineFeedResults: View {
    let result: RoutineFeedPreview
    @Binding var showSkipped: Bool

    var body: some View {
        let count = result.kept.count
        let rows = result.items.filter { ($0.decision == .keep) != showSkipped }
        VStack(alignment: .leading, spacing: 11) {
            RoutineFeedStats(reports: result.reports)
            Picker("Preview selection", selection: $showSkipped) {
                Text("Keep \(count)").tag(false)
                Text("Skip \(result.items.count - count)").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if rows.isEmpty {
                let title = showSkipped ? "Nothing skipped" : "Nothing to save"
                let detail = showSkipped ? "No entries were removed in this sample." :
                    result.errors == result.reports.count ? "Review the source errors and try again." :
                    "Try changing the filters. Empty checks don’t create a note."
                EmptyPanel(title, symbol: "tray", message: detail).frame(height: 133)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { item in
                        VStack(alignment: .leading, spacing: 7) {
                            TagFlow(gap: 5) {
                                let source = result.reports[item.sourceIndex]
                                InfoTag(source.label, symbol: source.label.hasPrefix("@") ? "star" : "globe",
                                        color: .tide, dense: true)
                                if let language = item.article.language {
                                    InfoTag(language, color: .iris, dense: true)
                                }
                                if showSkipped {
                                    InfoTag(item.decision.label, color: .amber, dense: true)
                                }
                                if let phrase = item.phrase {
                                    InfoTag(phrase, symbol: "text.magnifyingglass", color: .mutedInk, dense: true)
                                }
                            }
                            Text(verbatim: item.article.title)
                                .font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            if !item.article.detail.isEmpty {
                                Text(verbatim: item.article.detail).foregroundStyle(.mutedInk)
                                    .font(.callout).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                            if let link = item.article.website {
                                Link(destination: link) {
                                    Label(link.host ?? "Open article", systemImage: "arrow.up.right")
                                        .font(.callout).foregroundStyle(.brand)
                                }.help(link.absoluteString)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    }
                }
            }
        }
    }
}
