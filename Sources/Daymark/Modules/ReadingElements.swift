import AppKit
import SwiftUI
import DaymarkCore

struct ReadingCopyButton: View {
    let title: String
    let value: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc") {
            let board = NSPasteboard.general
            board.clearContents()
            copied = board.setString(value, forType: .string)
        }.buttonStyle(.plain).foregroundStyle(copied ? Color.good : .brand)
            .font(.system(size: 12, weight: .medium)).disabled(value.isEmpty)
            .task(id: copied) {
                if copied {
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copied = false }
                }
            }
    }
}

struct ReadingCode: View {
    let language: String?
    let code: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label(language ?? "Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer()
                ReadingCopyButton(title: "Copy code", value: code).fixedSize()
            }.padding(.horizontal, 12).frame(height: 33).background(.wash)
            ScrollView(.horizontal) {
                let displayed = code.last?.isNewline == true ? String(code.dropLast()) : code
                Text(verbatim: displayed).font(.system(size: 13, design: .monospaced))
                    .lineSpacing(3).textSelection(.enabled).fixedSize().padding(12)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.background(.canvas).clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line).allowsHitTesting(false))
    }
}

struct ReadingTable: View {
    let labels: ReadingLabels
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid.frame(minWidth: CGFloat(header.count * 105))
            ScrollView(.horizontal) {
                grid.frame(width: CGFloat(header.count * 150))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line).allowsHitTesting(false))
    }

    private var grid: some View {
        VStack(spacing: 0) {
            row(header, isHeader: true).background(.wash)
            ForEach(rows.indices, id: \.self) { index in
                Divider()
                row(rows[index], isHeader: false)
            }
        }
    }

    private func row(_ values: [String], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(values.indices, id: \.self) { index in
                labels.label(values[index]).lineSpacing(2)
                    .font(.system(size: isHeader ? 12 : 13, weight: isHeader ? .semibold : .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .accessibilityLabel(isHeader ? values[index] : "\(header[index]), \(values[index])")
                    .accessibilityAddTraits(isHeader ? .isHeader : [])
            }
        }
    }
}

struct ReadingSource: View {
    let text: String
    @State private var history = [Substring]()

    var body: some View {
        let current = history.last ?? ReadingDocument.sourcePage(text[...])
        let hasNext = current.endIndex < current.base.endIndex
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                if !history.isEmpty || hasNext {
                    IconButton("Previous page", "chevron.left") { if !history.isEmpty { history.removeLast() } }
                        .disabled(history.isEmpty)
                    Text("Page \(history.count + 1)").monospacedDigit().font(.system(size: 12, weight: .medium))
                    IconButton("Next page", "chevron.right") {
                        history.append(ReadingDocument.sourcePage(current.base[current.endIndex...]))
                    }.disabled(!hasNext)
                }
                Spacer()
                ReadingCopyButton(title: "Copy source", value: text)
            }
            Text(verbatim: String(current)).textSelection(.enabled).font(.system(size: 13, design: .monospaced))
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
