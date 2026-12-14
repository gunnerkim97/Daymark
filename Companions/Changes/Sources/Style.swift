import SwiftUI

extension Color {
    static let ocean = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ?
            NSColor(srgbRed: 0.33, green: 0.82, blue: 0.82, alpha: 1) :
            NSColor(srgbRed: 0.0, green: 0.36, blue: 0.41, alpha: 1)
    })
    static let ochre = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ?
            NSColor(srgbRed: 1, green: 0.74, blue: 0.48, alpha: 1) :
            NSColor(srgbRed: 0.55, green: 0.29, blue: 0.03, alpha: 1)
    })
    static let ink = Color(nsColor: .labelColor)
    static let paper = Color(nsColor: .textBackgroundColor)
    static let field = Color(nsColor: .windowBackgroundColor)
    static let rule = Color.primary.opacity(0.11)
}

extension ChangeFilter {
    var color: Color {
        switch self {
        case .changes, .revised: .ocean
        case .added: Color(nsColor: .systemIndigo)
        case .absent: .ochre
        case .same: .secondary
        }
    }
}

extension View {
    func tile(_ color: Color = .paper, radius: CGFloat = 12) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.rule, lineWidth: 0.75) }
    }
}

struct Tag: View {
    let text: String
    var tint: Color = .ocean
    init(_ text: String, _ tint: Color = .ocean) {
        self.text = text
        self.tint = tint
    }
    var body: some View {
        Text(verbatim: text).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
            .help(text)
    }
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 17).fill(Color.ocean.gradient)
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 29, weight: .medium)).foregroundStyle(Color.paper)
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }
}

struct FileButton: View {
    @ObservedObject var reader: Reader
    let side: Side
    var large = false
    var body: some View {
        let file = reader.files.value(side)
        Button { reader.choose(side) } label: {
            HStack(spacing: large ? 15 : 9) {
                Image(systemName: file == nil ? "folder.badge.plus" : "doc.text")
                    .font(.system(size: large ? 22 : 17, weight: .medium))
                    .frame(width: large ? 30 : 22)
                    .foregroundStyle(Color.ocean)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(side.rawValue).font(.system(size: large ? 15 : 12, weight: .semibold))
                        if let file {
                            Text(file.snapshot.rows.count.formatted()).monospacedDigit()
                                .foregroundStyle(.secondary).font(.caption)
                                .help("Exported relationships")
                        }
                    }
                    Text(file?.name ?? "Choose export…")
                        .font(large ? .body : .callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, large ? 19 : 12)
            .frame(height: large ? 80 : 48)
            .contentShape(Rectangle()).tile(radius: large ? 14 : 10)
        }
        .buttonStyle(.plain)
        .help(file?.name ?? "Select a Daymark Memory export")
        .disabled(reader.loading)
    }
}

struct Entrance: View {
    @ObservedObject var reader: Reader
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Mark()
            Text("What changed?").font(.system(size: 34, weight: .bold))
                .padding(.top, 20)
            Text("Compare two Memory exports from the same Daymark workspace. See revised decisions, follow their sources and find relationships that appear in just one file.")
                .font(.system(size: 16)).lineSpacing(3).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            HStack(spacing: 12) {
                FileButton(reader: reader, side: .earlier, large: true)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                FileButton(reader: reader, side: .later, large: true)
            }
            .padding(.vertical, 25)
            HStack(spacing: 10) {
                if reader.loading {
                    ProgressView().controlSize(.small)
                    Text("Comparing files…").foregroundStyle(.secondary)
                } else if reader.files.earlier != nil || reader.files.later != nil {
                    Button("Clear selection") { reader.clear() }
                    Text("Choose the second file to continue.").foregroundStyle(.secondary)
                } else {
                    Button("Try an example", systemImage: "book.pages") { reader.demo() }
                        .controlSize(.large).buttonStyle(.borderedProminent)
                    Text("A print decision in River Atlas").foregroundStyle(.secondary)
                }
            }
            Divider().padding(.vertical, 21)
            Label("In Daymark, open Memory and choose Export relationships for the same project twice, at different times.",
                  systemImage: "square.and.arrow.up")
            Label("Each file can include private passages. The comparison stays in memory on this Mac.",
                  systemImage: "lock")
                .padding(.top, 9)
        }
        .font(.callout)
        .frame(maxWidth: 630, alignment: .leading)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
