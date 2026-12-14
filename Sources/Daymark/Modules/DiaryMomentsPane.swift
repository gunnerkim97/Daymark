import SwiftUI
import DaymarkCore

extension DiaryMoment {
    var tint: Color {
        switch kind {
        case .completed, .highlight: return .good
        case .focus: return .iris
        case .planned, .nextStep: return .brand
        case .intention: return .amber
        case .entry: return .diaryInk
        }
    }
    var symbol: String {
        switch kind {
        case .completed: return "checkmark"
        case .planned: return "calendar"
        case .focus: return "timer"
        case .intention: return "sunrise"
        case .highlight: return "star"
        case .nextStep: return "arrow.forward"
        case .entry: return "book"
        }
    }
}

struct DiarySourceLabel: View {
    let value: DiaryMoment
    var showDate = false
    var full = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A fixed label column keeps clocks aligned across every group
            // and every selected source, regardless of how long its tag is.
            HStack(alignment: .top, spacing: 6) {
                InfoTag(value.label, symbol: value.symbol, color: value.tint, dense: true)
                    .frame(width: 93, alignment: .leading)
                let layout = full ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                layout {
                    if showDate {
                        Text(verbatim: value.dayKey)
                            .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                            .fixedSize().frame(height: 18, alignment: .center)
                    }
                    if value.time != nil || value.duration != nil {
                        HStack(spacing: 6) {
                            if let time = value.time {
                                Text(verbatim: time).font(.callout).foregroundStyle(.mutedInk)
                                    .monospacedDigit().frame(width: 39, alignment: .leading)
                            }
                            if let duration = value.duration {
                                InfoTag(duration, color: .mutedInk, dense: true).monospacedDigit()
                            }
                        }.frame(minHeight: 18)
                    }
                    if full && value.shortened { InfoTag("Excerpt", color: .mutedInk, dense: true) }
                }
            }
            Text(verbatim: value.text).font(.system(size: 13)).lineLimit(full ? nil : 2)
                .lineSpacing(1).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .help(value.text)
            if let reason = value.reason {
                Text(reason).font(.caption).foregroundStyle(.mutedInk)
            }
        }
    }
}

struct DiaryMomentsPane: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var book: DiaryNotebook
    let timeline: DiaryTimeline
    let review: () -> Void
    @State private var limits = [String: Int]()

    var body: some View {
        return VStack(spacing: 11) {
            HStack(spacing: 8) {
                Text("Moments").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                if book.selected.isEmpty {
                    Text("Pick up to 10").font(.callout).foregroundStyle(.mutedInk)
                } else {
                    Button("Clear") { book.selected = [] }.buttonStyle(.plain).foregroundStyle(.mutedInk)
                    Button("Review \(book.selected.count)", action: review).fixedSize()
                }
            }.frame(height: 24).padding(.horizontal, 2)
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 11) {
                    block("Happened", .good, "checkmark.circle", timeline.happened,
                          "Completed tasks, recorded focus and highlights appear here.")
                    block("Planned", .brand, "calendar", timeline.planned,
                          "Open tasks, intentions and next steps appear here.")
                    block("Looking back", .diaryInk, "clock.arrow.circlepath", timeline.earlier,
                          "Return to earlier entries and related work as you write.")
                }.padding(.bottom, 12)
            }.id(book.key)
        }
        .onChange(of: book.key) { limits = [:] }
    }

    private func block(_ title: String, _ color: Color, _ symbol: String,
                       _ items: [DiaryMoment], _ empty: String) -> some View {
        let limit = limits[title] ?? 2
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                Spacer()
                if !items.isEmpty {
                    Text(items.count.formatted()).foregroundStyle(.mutedInk).monospacedDigit()
                }
            }
            if items.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(items.prefix(limit)) { item in row(item) }
                if items.count > 2 {
                    HStack {
                        if limit < items.count {
                            Button(items.count <= 20 ? "Show all \(items.count)" : "Show more") {
                                limits[title] = limit + 20
                            }
                        }
                        if limit > 2 { Button("Show fewer") { limits[title] = 2 } }
                    }.buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 15)
    }

    private func row(_ moment: DiaryMoment) -> some View {
        let selected = book.selected.contains { $0.link == moment.link }
        return HStack(alignment: .top, spacing: 8) {
            Button {
                if selected { book.selected.removeAll { $0.id == moment.id } }
                else if book.selected.count < DiarySubmission.limit {
                    book.selected.removeAll { $0.id == moment.id }
                    book.selected.append(moment)
                } else { model.toast("Pick up to 10 moments") }
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(selected ? .brand : .mutedInk)
                        .frame(height: 18).accessibilityHidden(true)
                    DiarySourceLabel(value: moment, showDate: moment.dayKey != book.key)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(selected ? "Selected" : "Available")
                .accessibilityHint("Choose for writing suggestions")
            Menu {
                Button("Open source", systemImage: "arrow.up.right") {
                    if book.checkpoint(in: model) { moment.link.open(in: model) }
                }
                Button("Add fact to draft", systemImage: "plus") {
                    let caption = moment.dayKey != book.key && moment.kind != .entry ? moment.dayKey + "\n" : ""
                    do { try book.append(caption + moment.statement, moments: [moment], in: model) }
                    catch { model.report(error) }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.mutedInk)
                .accessibilityLabel("Actions for \(moment.label)").help("Open or add this source")
        }
    }
}
