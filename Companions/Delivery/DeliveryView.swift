import AppKit
import SwiftUI

private let ocean = Color(nsColor: .init(name: nil) { appearance in
    if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
        return NSColor(srgbRed: 0.4, green: 0.84, blue: 0.85, alpha: 1)
    }
    return NSColor(srgbRed: 0.01, green: 0.38, blue: 0.42, alpha: 1)
})

private func sizeLabel(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct DeliveryView: View {
    @ObservedObject var reader: Inspector
    private var hasInput: Bool { reader.original != nil || reader.destination != nil }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 20)
            HStack(spacing: 14) {
                input(manifest: true)
                Image(systemName: "arrow.left.arrow.right").font(.title3).foregroundStyle(.tertiary)
                input(manifest: false)
            }
            if let error = reader.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.orange).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let text = reader.progress {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(text).monospacedDigit().foregroundStyle(.secondary)
                        Button("Cancel") { reader.cancel() }.keyboardShortcut(.cancelAction)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !hasInput {
                    introduction
                } else if reader.rows.isEmpty {
                    ContentUnavailableView(reader.comparing ? "Both lists are empty" : "No visible files", systemImage: "folder", description:
                        Text("There is no file content to verify. Choose a folder with visible, locally stored files."))
                } else {
                    workspace
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 15)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(ocean)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(LinearGradient(colors: [Color(red: 0.12, green: 0.67, blue: 0.68),
                                                    Color(red: 0.02, green: 0.31, blue: 0.44)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("Delivery check").font(.system(size: 23, weight: .bold))
                Text("Compare the files you received with the original list.").foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if reader.demoMode {
                Text("Example").font(.callout.weight(.medium)).padding(.vertical, 5).padding(.horizontal, 9)
                    .foregroundStyle(ocean).background(ocean.opacity(0.12), in: Capsule())
            }
            if hasInput || reader.error != nil {
                Button("Clear") { reader.clear() }
            }
            Button("Save manifest…", systemImage: "square.and.arrow.down") { reader.saveAs() }
                .help("Save names, sizes and SHA-256 checksums for the checked folder.")
                .disabled(!reader.canSave)
                .keyboardShortcut("s", modifiers: .command)
        }
    }

    private func input(manifest: Bool) -> some View {
        let source = manifest ? reader.original : reader.destination
        let action = manifest ? "Open manifest…" : "Check folder…"
        return HStack(spacing: 12) {
            Image(systemName: manifest ? "doc.text" : "folder").font(.system(size: 19, weight: .medium))
                .frame(width: 34, height: 36).foregroundStyle(manifest ? .indigo : ocean)
            VStack(alignment: .leading, spacing: 4) {
                Text(source?.label ?? (manifest ? "Original manifest" : "Folder to check"))
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(source?.label ?? action)
                if let source {
                    HStack(spacing: 10) {
                        Text(source.value.files.count == 1 ? "1 file" : "\(source.value.files.count.formatted()) files")
                        Divider().frame(height: 12)
                        Text(sizeLabel(source.value.totalBytes))
                    }.monospacedDigit().foregroundStyle(.secondary).font(.callout)
                } else {
                    Text(manifest ? "Optional for a new delivery" : "Include visible subfolders")
                        .foregroundStyle(.secondary).font(.callout).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !manifest && reader.canSave {
                Button { reader.recheck() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Check this folder again").accessibilityLabel("Check this folder again")
                    .keyboardShortcut("r", modifiers: .command)
            }
            Button(source == nil ? action : "Replace…") { reader.choose(manifest: manifest) }
                .fixedSize().disabled(reader.progress != nil)
                .accessibilityLabel(action)
        }
        .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 74)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)))
    }

    private var introduction: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal").font(.system(size: 42, weight: .light)).foregroundStyle(ocean)
            Text("Make sure every file arrived").font(.system(size: 21, weight: .semibold))
            Text("Before sending, choose a folder and save its manifest separately. On the receiving Mac, open that manifest and check the unpacked folder.")
                .frame(maxWidth: 452).multilineTextAlignment(.center).lineSpacing(3).foregroundStyle(.secondary)
            Button("Try an example", systemImage: "play.circle") { reader.example() }.controlSize(.large)
            Text("Inspect a print delivery with four differences.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var workspace: some View {
        VStack(spacing: 13) {
            HStack(spacing: 10) {
                if !reader.query.isEmpty || reader.filter != nil {
                    Text("\(reader.visible.count.formatted()) of \(reader.rows.count.formatted()) rows")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                } else if reader.comparing {
                    let count = reader.differences
                    Image(systemName: count > 0 ? "square.stack.3d.up" : "checkmark.circle.fill")
                        .foregroundStyle(ocean).font(.title3)
                    Text(count == 0 ? "All visible files match" : count == 1 ? "1 difference" : "\(count.formatted()) differences")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                } else {
                    Text(reader.original == nil ? "Files in this folder" : "Expected files").font(.title3.bold())
                }
                Spacer()
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a path", text: $reader.query).textFieldStyle(.plain)
                    if !reader.query.isEmpty {
                        Button { reader.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }.padding(.vertical, 7).padding(.horizontal, 9).frame(width: 224)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .top, spacing: 0) {
                if reader.comparing {
                    VStack(alignment: .leading, spacing: 4) {
                        filter(nil)
                        Divider().padding(.vertical, 4)
                        ForEach([DeliveryKind.missing, .changed, .relocated, .added, .identical], id: \.self) { kind in
                            filter(kind)
                        }
                    }.padding(10).frame(width: 170)
                    Divider()
                }
                files
                Divider()
                details.frame(width: 278)
            }.background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)))
        }.padding(.vertical, 18)
    }

    private func filter(_ kind: DeliveryKind?) -> some View {
        let current = reader.filter == kind
        let count = kind.map { reader.totals[$0, default: 0] } ?? reader.rows.count
        let name = kind?.label ?? "All rows"
        return Button {
            reader.filter = kind
            reader.selection = reader.visible.first?.id
        } label: {
            HStack(spacing: 7) {
                Image(systemName: kind?.symbol ?? "square.stack").frame(width: 17).foregroundStyle(kind?.color ?? ocean)
                Text(name).fontWeight(current ? .semibold : .regular)
                Spacer(minLength: 0)
                Text(count.formatted()).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }.frame(height: 32).padding(.horizontal, 8).contentShape(Rectangle())
                .background(current ? ocean.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityLabel("\(name), \(count)").accessibilityAddTraits(current ? .isSelected : [])
    }

    private var files: some View {
        let visible = reader.visible
        return VStack(spacing: 0) {
            HStack {
                Text("Relative path")
                Spacer()
                Text("Size")
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 18).frame(height: 36)
            Divider()
            if visible.isEmpty {
                VStack(spacing: 10) {
                    Text("No matching files").foregroundStyle(.secondary)
                    Button("Show all") { reader.filter = nil; reader.query = "" }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(visible) { change in
                                fileRow(change).id(change.id)
                            }
                        }.padding(9)
                    }
                    .focusable()
                    .onMoveCommand { direction in
                        guard direction == .down || direction == .up else { return }
                        let next: Int
                        if let index = visible.firstIndex(where: { $0.id == reader.selection }) {
                            next = index + (direction == .down ? 1 : -1)
                        } else {
                            next = direction == .down ? 0 : visible.count - 1
                        }
                        if visible.indices.contains(next) { reader.selection = visible[next].id }
                    }
                    .onChange(of: reader.selection, initial: true) { _, value in
                        if let value { proxy.scrollTo(value) }
                    }
                }
            }
        }
    }

    private func fileRow(_ change: DeliveryChange) -> some View {
        let selected = reader.selection == change.id
        return Button {
            reader.selection = change.id
        } label: {
            HStack(spacing: 9) {
                if reader.comparing {
                    Image(systemName: change.kind.symbol).frame(width: 17)
                        .foregroundStyle(change.kind.color).accessibilityLabel(change.kind.label)
                }
                Text(change.path).lineLimit(1).truncationMode(.middle).fontWeight(selected ? .semibold : .regular)
                    .help(change.path)
                Spacer(minLength: 1)
                if let file = change.after ?? change.before {
                    Text(sizeLabel(file.size)).font(.callout.monospacedDigit())
                        .lineLimit(1).frame(width: 82, alignment: .trailing)
                }
            }
            .frame(height: 37).padding(.horizontal, 9).contentShape(Rectangle())
            .background(selected ? ocean.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var details: some View {
        ScrollView {
            if let row = reader.selected {
                VStack(alignment: .leading, spacing: 12) {
                    if reader.comparing {
                        Label(row.kind.label, systemImage: row.kind.symbol).font(.headline)
                        switch row.kind {
                        case .relocated: Text("One file at a new path has the same size and checksum.")
                        case .changed: Text("The file at this path has different contents.")
                        case .added: Text("The manifest has no entry for this path.")
                        case .missing: Text("This path is absent from the checked folder.")
                        case .identical: Text("The path, size and checksum agree.")
                        }
                        Divider()
                    }
                    if reader.original != nil, let before = row.before { detail(before, label: "Manifest") }
                    if reader.destination != nil, let after = row.after,
                       !reader.comparing || row.kind != .identical {
                        detail(after, label: "Folder")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(17).textSelection(.enabled)
            } else {
                Text("Select a file to inspect its checksum.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
        }.id(reader.selection)
    }

    private func detail(_ file: DeliveryFile, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.callout.weight(.medium)).foregroundStyle(ocean)
                Spacer()
                Text(file.size == 1 ? "1 byte" : "\(file.size.formatted()) bytes").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(file.path).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            Text(file.sha256)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock")
            Text("Local SHA-256 check").fontWeight(.medium)
            Divider().frame(height: 13)
            Text("Hidden items and symbolic links are skipped.")
            Spacer()
            if let date = reader.checkedAt {
                Text("Checked \(date.formatted(date: .omitted, time: .standard))").monospacedDigit().fixedSize()
            }
            if let saved = reader.saved {
                Label("Saved \(saved)", systemImage: "checkmark").lineLimit(1).truncationMode(.middle).help(saved)
            }
        }.font(.callout).foregroundStyle(.secondary)
    }
}
