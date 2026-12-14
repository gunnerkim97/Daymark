import AppKit
import DaymarkCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PaperPlanSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var first: Date
    @State private var count = 1
    @State private var options = PaperPlan.Options()
    @State private var style = PaperDocument.Style()
    @State private var document: PaperDocument?
    @State private var index = 0
    @State private var image: NSImage?
    @State private var error: String?
    @State private var previewing = false
    @State private var saved: String?
    @State private var ready: Settings?
    private struct Settings: Equatable {
        let first: Date
        let count: Int
        let options: PaperPlan.Options
        let style: PaperDocument.Style
        let tasks, plans: UUID?
        let showTasks, showBrief: Bool
    }
    init(day: Date) { _first = State(initialValue: Calendar.current.startOfDay(for: day)) }

    private var settings: Settings {
        let tasks = model.enabled(.tasks)
        let briefing = model.enabled(.briefing)
        return Settings(first: first, count: count, options: options, style: style,
                        tasks: tasks ? model.stamp(WorkItem.self) : nil,
                        plans: briefing ? model.stamp(BriefPlan.self) : nil,
                        showTasks: tasks, showBrief: briefing)
    }

    var body: some View {
        let request = settings
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "doc.richtext").foregroundStyle(.brand)
                Text("Print a plan").font(.title3.weight(.semibold))
                Spacer()
                if saved == nil, model.canUsePaper {
                    Button("Make a scannable checklist", systemImage: "doc.viewfinder") {
                        dismiss()
                        model.go(.paperReturn, date: first, section: .newPaper)
                    }.font(.callout).buttonStyle(.plain).foregroundStyle(.brand)
                        .help("Choose tasks for a separate sheet you can scan in Paper return")
                }
                if let saved { InfoTag(saved, symbol: "checkmark", color: .good).frame(maxWidth: 240) }
            }
            HStack(alignment: .top, spacing: 18) {
                if !previewing { controls }
                proof.busy(ready != request)
            }.frame(height: 394)
            Divider()
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let error { Text(error).font(.caption).foregroundStyle(.coral).lineLimit(2).help(error) }
                Button("Print…", systemImage: "printer") { printPlan() }
                    .disabled(!canOutput).keyboardShortcut("p")
                Button("Save PDF…") { save() }.disabled(!canOutput)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s")
            }
        }.padding(18).frame(width: 566).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .task(id: request) {
                ready = nil
                error = nil
                saved = nil
                let tasks = request.showTasks ? model.tasks : []
                let plans = request.showBrief ? model.items(BriefPlan.self) : []
                let job = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let plan = PaperPlan(first: request.first, count: request.count, tasks: tasks,
                                         plans: plans, options: request.options)
                    try Task.checkCancellation()
                    return try PaperDocument(plan: plan, style: request.style)
                }
                do {
                    let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                    try Task.checkCancellation()
                    index = 0
                    document = value
                    image = value.preview(0, scale: 1.5)
                    ready = request
                } catch is CancellationError { return }
                catch {
                    if !Task.isCancelled {
                        document = nil
                        image = nil
                        self.error = error.localizedDescription
                        ready = request
                    }
                }
            }
    }

    private var canOutput: Bool { ready == settings && document != nil && image != nil && !model.isPreview }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker("Start", selection: $first, displayedComponents: .date)
                .datePickerStyle(.compact).frame(maxWidth: .infinity, alignment: .leading)
            Picker("Range", selection: $count) {
                Text("One day").tag(1)
                Text("Seven days").tag(7)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Divider()
            Text("Include").fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 8) {
                if model.enabled(.briefing) {
                    Toggle("Intention", isOn: $options.intention).disabled(options.hideTitles)
                }
                if model.enabled(.tasks) {
                    if model.enabled(.briefing) { Toggle("Priorities", isOn: $options.priorities) }
                    Toggle("Planned tasks", isOn: $options.tasks)
                    Toggle("Deadlines on the due date", isOn: $options.deadlines)
                    Toggle("Completed items", isOn: $options.completed)
                    Toggle("Hide names and intention", isOn: $options.hideTitles)
                }
            }.font(.callout)
            Divider()
            HStack {
                Picker("Paper", selection: $style.stock) {
                    ForEach(PaperDocument.Size.allCases, id: \.self) { size in Text(size.rawValue).tag(size) }
                }.fixedSize()
            }
            Toggle("Gray ink", isOn: $style.grayscale)
            Toggle("Dot grid for notes", isOn: $style.grid)
            Spacer(minLength: 0)
            Text("Local tasks only. Long titles may be shortened. Check the preview before sharing.")
                .fixedSize(horizontal: false, vertical: true).font(.caption).foregroundStyle(.mutedInk)
        }.frame(width: 226, height: 394, alignment: .topLeading)
    }

    private var proof: some View {
        VStack(spacing: 8) {
            if let image {
                if previewing {
                    ScrollView(.vertical) {
                        Image(nsImage: image).resizable().scaledToFit().frame(width: 502)
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 2).padding(7)
                    }
                } else {
                    Button { previewing = true } label: {
                        Image(nsImage: image).resizable().scaledToFit()
                            .shadow(color: .black.opacity(0.12), radius: 5, y: 2).padding(4)
                    }.buttonStyle(.plain).help("Enlarge preview").accessibilityLabel("Enlarge preview")
                }
                HStack(spacing: 8) {
                    IconButton("Previous page", "chevron.left") { move(-1) }.disabled(index == 0)
                    Text("\(index + 1) of \(document?.pages.count ?? 0)").font(.callout).monospacedDigit()
                    IconButton("Next page", "chevron.right") { move(1) }
                        .disabled(index + 1 >= (document?.pages.count ?? 0))
                    Divider().frame(height: 16)
                    IconButton(previewing ? "Return to settings" : "Enlarge preview",
                               previewing ? "minus.magnifyingglass" : "plus.magnifyingglass") {
                        previewing.toggle()
                    }
                }
            } else if error != nil { Text("Preview unavailable").foregroundStyle(.mutedInk) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func move(_ delta: Int) {
        guard let document, document.pages.indices.contains(index + delta) else { return }
        index += delta
        image = document.preview(index, scale: 1.5)
    }

    private func save() {
        guard canOutput, let document else { return }
        let picker = NSSavePanel()
        picker.nameFieldStringValue = "Daymark-" + BriefPlan(day: first).dayKey + ".pdf"
        picker.allowedContentTypes = [.pdf]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try document.bytes.write(to: url, options: .atomic)
            saved = "Saved " + url.lastPathComponent
            self.error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func printPlan() {
        guard canOutput, let document else { return }
        guard let pdf = PDFDocument(data: document.bytes),
              let action = pdf.printOperation(for: nil, scalingMode: .pageScaleDownToFit, autoRotate: false) else {
            error = "Could not open the print dialog."
            return
        }
        action.showsPrintPanel = true
        action.run()
    }
}

private extension View {
    func busy(_ busy: Bool) -> some View {
        self.opacity(busy ? 0 : 1).disabled(busy)
            .overlay { if busy { ProgressView().controlSize(.small) } }
    }
}
