import SwiftUI
import DaymarkCore

private enum SessionPeriod: String, CaseIterable {
    case all = "All dates", week = "Last 7 days", month = "Last 30 days"
    var days: Int? { self == .all ? nil : self == .week ? 7 : 30 }
}

struct UsageImportHistory: View {
    let records: [UsageImportRecord]
    let now: Date
    @State private var provider: AgentProvider?
    @State private var period = SessionPeriod.all
    @State private var selected: String?
    @State private var limit = 7

    var body: some View {
        let tools = Set(records.map(\.provider)).sorted { $0.label < $1.label }
        let report = UsageImportSummary(records, provider: provider, lastDays: period.days, now: now)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Recorded tokens").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Picker("Tool", selection: $provider) {
                        Text("All tools").tag(AgentProvider?.none)
                        ForEach(tools, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }.labelsHidden().fixedSize()
                    Picker("Period", selection: $period) {
                        ForEach(SessionPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                if report.days.isEmpty {
                    EmptyPanel("No measurements", symbol: "calendar", message: "Choose a different period or tool.")
                        .frame(height: 115)
                    HStack {
                        Spacer()
                        Button("Show all dates and tools") { provider = nil; period = .all }
                        Spacer()
                    }
                } else {
                    HStack(spacing: 14) {
                        metric("Total", value: report.total, color: .brand)
                        metric("Input", value: report.input)
                        metric("Output", value: report.output)
                        metric("Active days", value: report.days.count)
                    }
                }
            }.panel()
            if !report.days.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Model families").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("Tokens").font(.system(size: 12)).foregroundStyle(.mutedInk)
                    }
                    familyRows(report)
                }.panel()
                daily(report)
            }
            Text("Only measured tokens are shown. Session files can include Daymark runs. Check the provider for plan limits and charges.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 3)
        }
        .onChange(of: tools) { if let provider, !tools.contains(provider) { self.provider = nil } }
        .onChange(of: provider) { resetDays() }
        .onChange(of: period) { resetDays() }
    }

    private func resetDays() {
        selected = nil
        limit = 7
    }

    private func metric(_ title: String, value: Int, color: Color = .ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            Text(value.formatted()).font(.system(size: 21, weight: .semibold))
                .monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
                .help(value.formatted())
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func familyRows(_ report: UsageImportSummary) -> some View {
        let ordered = report.byFamily.sorted { a, b in
            a.value == b.value ? a.key.label < b.key.label : a.value > b.value
        }
        return ForEach(ordered, id: \.key) { family, count in
            let color = sessionTint(family.provider)
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    InfoTag(family.provider.label, color: color, dense: true)
                    if family != .codex {
                        Text([.otherGemini, .otherClaude].contains(family) ? "Other" : family.label)
                            .fontWeight(.medium).lineLimit(1)
                    }
                }.frame(width: 158, alignment: .leading)
                bar(count, max: report.total, color: color)
                number(count)
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel(family == .codex ? family.label : "\(family.provider.label), \(family.label)")
                .accessibilityValue("\(count.formatted()) tokens")
        }
    }

    private func daily(_ report: UsageImportSummary) -> some View {
        let peak = report.byDay.values.max() ?? 1
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Daily totals").font(.system(size: 15, weight: .semibold))
                InfoTag("UTC", symbol: "clock", color: .mutedInk, dense: true)
                Spacer()
                Text("Tokens").font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(report.days.prefix(limit), id: \.self) { day in
                    let count = report.byDay[day] ?? 0
                    let open = selected == day
                    Button {
                        selected = open ? nil : day
                    } label: {
                        HStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: open ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold)).frame(width: 12)
                                    .foregroundStyle(.mutedInk)
                                Text(verbatim: day).fontWeight(.medium).monospacedDigit()
                            }.frame(width: 158, alignment: .leading)
                            bar(count, max: peak, color: open ? .brand : .tide)
                            number(count)
                        }.frame(minHeight: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(open ? "Hide \(day) details" : "Show \(day) details")
                        .accessibilityLabel("\(day) UTC").accessibilityValue("\(count.formatted()) tokens")
                        .accessibilityAddTraits(open ? .isSelected : [])
                    if open {
                        let detail = UsageImportSummary(records, provider: provider, day: day)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Fact(label: "Input tokens", value: detail.input.formatted(), symbol: "tray.and.arrow.down")
                                Fact(label: "Output tokens", value: detail.output.formatted(), symbol: "tray.and.arrow.up")
                            }
                            familyRows(detail)
                        }.padding(12).background(.canvas, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            if report.days.count > limit {
                Button("Show more days") { limit += 30 }.buttonStyle(.link)
            }
        }.panel()
    }

    private func bar(_ count: Int, max: Int, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.wash)
                Capsule().fill(color).frame(width: proxy.size.width * CGFloat(count) / CGFloat(max))
            }
        }.frame(height: 7).accessibilityHidden(true)
    }

    private func number(_ count: Int) -> some View {
        Text(count.formatted()).monospacedDigit().fontWeight(.medium)
            .lineLimit(1).minimumScaleFactor(0.65).frame(width: 120, alignment: .trailing)
    }
}
