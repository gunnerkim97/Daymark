import SwiftUI
import DaymarkCore

/// Which saved formatter should I use on the next table? No example text
/// or working data from an earlier session appears on the Dashboard.
struct TransformWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        let rules = model.items(TransformRule.self)
        if rules.isEmpty {
            VStack(spacing: 12) {
                TransformIllustration()
                Text("Show one label to format a column.").font(.callout)
                    .multilineTextAlignment(.center).foregroundStyle(.mutedInk)
                HStack {
                    Button("Paste rows…") { model.go(.transforms, section: .transformPaste) }
                    Button("Try example") { model.go(.transforms, section: .transformSample) }
                }.controlSize(.regular)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { viewport in
                let columns = viewport.size.width >= 520 ? 2 : 1
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns), spacing: 9) {
                    ForEach(rules.prefix(columns * 3)) { rule in
                        Button { model.go(.transforms, id: rule.id) } label: {
                            HStack(spacing: 10) {
                                TransformRuleGlyph(count: rule.pattern.fields.count)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: rule.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                    columnNames(rule.pattern)
                                }
                                Spacer(minLength: 2)
                                Image(systemName: "arrow.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
                            }.frame(height: 54).padding(.horizontal, 10)
                                .background(.canvas, in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Use \(rule.name) on another table").accessibilityHint("Choose rows to transform")
                    }
                }
            }
        }
    }

    private func columnNames(_ pattern: TransformPattern) -> some View {
        let names = pattern.fields.reduce(into: [String]()) { result, field in
            if !result.contains(field.column) { result.append(field.column) }
        }
        return HStack(spacing: 4) {
            ForEach(names.prefix(2), id: \.self) { name in
                Text(verbatim: name).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 4))
            }
            if names.count > 2 { Text("+\(names.count - 2)").fixedSize() }
            if names.count == 1, pattern.fields.count > 1 { Text("\(pattern.fields.count) parts").fixedSize() }
        }.font(.system(size: 11.5)).foregroundStyle(.mutedInk)
    }
}

struct TransformRuleGlyph: View {
    let count: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<min(count, 4), id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5).fill(i.isMultiple(of: 2) ? Color.iris : Color.tide)
                    .frame(width: [16, 11, 13, 8][i], height: 2.5)
            }
        }.frame(width: 33, height: 33)
            .background(Color.iris.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

struct TransformIllustration: View {
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("Hana").foregroundStyle(.iris).frame(width: 61, height: 25)
                    .background(Color.iris.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                Text("007").monospacedDigit().foregroundStyle(.tide).frame(width: 61, height: 25)
                    .background(Color.tide.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            }
            Canvas { context, area in
                for i in 0..<2 {
                    var line = Path()
                    let y: CGFloat = i == 0 ? 12.5 : 47.5
                    let width = area.width
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addCurve(to: CGPoint(x: width, y: 30),
                                  control1: CGPoint(x: width * 0.46, y: y), control2: CGPoint(x: width * 0.48, y: 30))
                    context.stroke(line, with: .color((i == 0 ? Color.iris : Color.tide).opacity(0.62)), lineWidth: 1.35)
                }
            }.frame(width: 38, height: 60)
            HStack(spacing: 5) {
                Text("Hana").foregroundStyle(.iris)
                Text("/").foregroundStyle(.mutedInk)
                Text("007").monospacedDigit().foregroundStyle(.tide)
            }.frame(width: 103, height: 36)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
        }.font(.system(size: 13, weight: .semibold)).fixedSize()
            .accessibilityElement(children: .ignore).accessibilityLabel("Example combining Hana and 007 into one label")
    }
}

struct TransformTokens: View {
    let pattern: TransformPattern
    var showSpaces = false

    var body: some View {
        TagFlow(gap: 5) {
            ForEach(pattern.fields.indices, id: \.self) { i in
                let field = pattern.fields[i]
                if !field.before.isEmpty { separator(field.before) }
                HStack(spacing: 6) {
                    Text(verbatim: field.column).fontWeight(.medium).lineLimit(1)
                    if field.part != .whole {
                        Text(field.part.title).font(.caption).lineLimit(1).fixedSize()
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.paper, in: RoundedRectangle(cornerRadius: 5))
                    }
                }.font(.system(size: 12.5))
                    .foregroundStyle(i.isMultiple(of: 2) ? Color.iris : .tide)
                    .padding(.horizontal, 8).frame(height: 25)
                    .background((i.isMultiple(of: 2) ? Color.iris : .tide).opacity(0.095), in: RoundedRectangle(cornerRadius: 7))
                    .help("\(field.column)  \(field.part.title)")
            }
            if !pattern.suffix.isEmpty { separator(pattern.suffix) }
        }
    }
    private func separator(_ raw: String) -> some View {
        let allSpaces = raw.allSatisfy(\.isWhitespace)
        let label = raw.count == 1 ? "Space" : "\(raw.count) spaces"
        let visible = showSpaces ? raw.replacingOccurrences(of: " ", with: "␣") : raw
        return Text(verbatim: allSpaces ? label : visible)
            .font(.system(size: 11.5, weight: .medium, design: allSpaces ? .default : .monospaced))
            .foregroundStyle(.mutedInk)
            .frame(height: 25)
            .help(raw.replacingOccurrences(of: " ", with: "␣"))
    }
}

struct TransformAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.paper)
            .padding(.horizontal, 13).frame(height: 32)
            .background(enabled ? Color.brand.opacity(configuration.isPressed ? 0.78 : 1) : .mutedInk.opacity(0.52),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
    }
}
