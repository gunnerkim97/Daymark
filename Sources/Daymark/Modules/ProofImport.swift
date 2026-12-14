import SwiftUI
import DaymarkCore
import UniformTypeIdentifiers

struct ProofImport: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let previous: VisualProof?
    let saved: (UUID) -> Void
    @State private var title = ""
    @State private var scale = 1
    @State private var locale = ""
    @State private var appearance = VisualProof.Appearance.original
    @State private var label = ""
    @State private var confirmed = false
    @State private var result: ProofRaster?
    @State private var preview: NSImage?
    @State private var busy = false
    @State private var error: String?

    init(previous: VisualProof? = nil, fixture: ProofRaster? = nil, saved: @escaping (UUID) -> Void) {
        self.previous = previous
        self.saved = saved
        _title = State(initialValue: previous?.title ?? "")
        _scale = State(initialValue: previous?.current.scale ?? 1)
        _appearance = State(initialValue: previous?.appearance ?? .original)
        _locale = State(initialValue: previous?.locale ?? "")
        _label = State(initialValue: previous.map { "Revision \($0.versions.count + 1)" } ?? "Original")
        if let fixture {
            _result = State(initialValue: fixture)
            _preview = State(initialValue: NSImage(data: fixture.image.png))
        }
    }

    private var issue: String? {
        if let previous, let result {
            if result.width * previous.original.scale != previous.original.width * scale ||
                result.height * previous.original.scale != previous.original.height * scale {
                return "Check the scale. The new image must match the original layout size."
            }
        }
        return nil
    }
    private var valid: Bool {
        !busy && result != nil && issue == nil && !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (previous == nil || confirmed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(previous == nil ? "New proof" : "Add revision").font(.title3.weight(.semibold))
                Spacer()
                Button("Choose image…", systemImage: "photo") { choose() }.disabled(busy)
            }
            if previous == nil { TextField("Screen or design name", text: $title) }
            else { Text(title).font(.headline).lineLimit(1).help(title) }
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(.wash)
                    if busy { ProgressView().controlSize(.small) }
                    else if let preview { Image(nsImage: preview).resizable().scaledToFit().padding(7) }
                    else {
                        VStack(spacing: 9) {
                            Image(systemName: "rectangle.dashed").font(.title)
                            Text("PNG or JPEG").font(.headline)
                            Text("Up to 32 MB").font(.callout)
                        }.foregroundStyle(.mutedInk)
                    }
                }.frame(width: 228, height: 145)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Version name").font(.callout).foregroundStyle(.mutedInk)
                    TextField("Original", text: $label)
                    if let result {
                        InfoTag("\(result.width) × \(result.height) px", symbol: "rectangle", color: .tide)
                    }
                    Text("Image scale").font(.callout).foregroundStyle(.mutedInk)
                    Picker("Image scale", selection: $scale) {
                        ForEach(1...3, id: \.self) { Text("\($0)×").tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }.panel(padding: 12)
            if let previous {
                ProofVariantTags(proof: previous)
                Toggle("I checked the language, appearance and layout against this version.", isOn: $confirmed)
                    .toggleStyle(.checkbox)
            } else {
                HStack(spacing: 12) {
                    TextField("Language, e.g. ko-KR", text: $locale)
                    Picker("Appearance", selection: $appearance) {
                        ForEach(VisualProof.Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.fixedSize()
                }
            }
            if let message = issue ?? error {
                Text(message).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("A local PNG copy goes into this workspace and its full backups. The original stays in place.", systemImage: "internaldrive")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button(previous == nil ? "Create proof" : "Add revision") { save() }
                    .buttonStyle(.borderedProminent).disabled(!valid)
            }
        }.padding(20).frame(width: 536).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .interactiveDismissDisabled(busy)
            .onChange(of: scale) { confirmed = false; error = nil }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Preview"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        result = nil
        preview = nil
        error = nil
        confirmed = false
        Task { @MainActor in
            defer { busy = false }
            do {
                let raster = try await Task.detached(priority: .userInitiated) { try ProofRaster(file: url) }.value
                preview = NSImage(data: raster.image.png)
                result = raster
            } catch { self.error = error.localizedDescription }
        }
    }
    private func save() {
        guard valid, let result else { return }
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let name = label, factor = scale
                let next = await Task.detached { result.version(name: name, scale: factor) }.value
                let after = try previous?.revising(next, locale: locale, appearance: appearance)
                    ?? VisualProof(title: title, locale: locale, appearance: appearance, original: next)
                try await model.attachProof(previous, to: after, copy: result.image)
                saved(after.id)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
