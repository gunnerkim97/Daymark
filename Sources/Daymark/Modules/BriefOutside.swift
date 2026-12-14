import SwiftUI
import DaymarkCore

struct BriefOutside: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    @State private var excerpts: [BriefExcerpt]?
    @State private var promisesOnly = false
    @State private var limit = 18

    var body: some View {
        VStack(spacing: 12) {
            ModuleToolbar {
                Button("Brief", systemImage: "chevron.left") { model.showBrief(reading.id) }.buttonStyle(.plain)
                Spacer()
                Text("Outside brief").font(.headline)
                Spacer()
                Button("Edit draft", systemImage: "square.and.pencil") { desk.open(.draft, reading: reading) }
            }
            if reading.text == nil {
                BriefSourceNotice(reading: reading)
                Spacer()
            } else if let excerpts {
                PageScroll {
                    results(excerpts)
                }
            } else {
                ProgressView("Finding unlinked text…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: reading.text == nil) {
            excerpts = nil
            guard reading.text != nil else { return }
            let job = Task.detached(priority: .userInitiated) { [reading] in reading.uncovered() }
            let values = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { excerpts = values }
        }
    }

    private func results(_ values: [BriefExcerpt]) -> some View {
        let promises = values.filter { $0.hints.contains(.promise) }
        let shown = promisesOnly ? promises : values
        return VStack(alignment: .leading, spacing: 13) {
            Text(verbatim: reading.review.title).font(.title3.weight(.semibold))
            Picker("Review text outside linked passages", selection: $promisesOnly) {
                Text("Unlinked (\(values.count))").tag(false)
                Text("Possible promises (\(promises.count))").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize().onChange(of: promisesOnly) { limit = 18 }
            BriefNotice("These passages fall outside the linked wording. A local wording check flags possible commitments in English and Korean. Review the rest for other surprises.")
            if shown.isEmpty {
                EmptyPanel(promisesOnly ? "No obvious promises" : "No unlinked passages", symbol: "text.magnifyingglass",
                           message: promisesOnly ? "Other wording may still make a commitment." : "Personal checks remain separate.")
                    .frame(minHeight: 156)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(shown.prefix(limit)) { value in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                InfoTag("Line \(value.line)", color: .mutedInk, dense: true)
                                if value.hints.contains(.promise) {
                                    InfoTag("Possible promise", symbol: "flag", color: .amber)
                                }
                                Spacer(minLength: 0)
                                if value.range.length <= 4_800 {
                                    Button("Link to requirement", systemImage: "link") {
                                        desk.open(.adopt(value.range), reading: reading)
                                    }
                                }
                            }
                            Text(verbatim: value.text).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if value.range.length > 4_800 {
                                BriefNotice("Select a shorter passage from the requirement page to link this text.")
                            }
                        }.panel(padding: 14)
                    }
                    if shown.count > limit {
                        Button("Show more") { limit += 18 }
                    }
                }
            }
        }.padding(.vertical, 3)
    }
}
