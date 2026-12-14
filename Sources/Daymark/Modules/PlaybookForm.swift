import SwiftUI
import DaymarkCore

struct PlaybookForm: View {
    let book: Playbook
    let template: PromptTemplate
    @Binding var values: [String: String]
    let edit: () -> Void
    let copy: () -> Void
    let delete: () -> Void

    private var preview: AttributedString {
        var output = AttributedString()
        var length = 0
        for part in template.parts {
            if length > AgentService.promptLimit {
                output.append(AttributedString("…"))
                break
            }
            switch part {
            case .text(let text): length += text.count; output.append(AttributedString(text))
            case .field(let field):
                let answer = values[field.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                length += answer.count
                let placeholder = answer.isEmpty
                var segment = AttributedString(placeholder ? "[\(field.name)]" : String(answer.prefix(4000)))
                let color: Color = placeholder ? .brand : ((try? field.checked(answer)) == nil ? .coral : .good)
                segment.foregroundColor = color
                segment.backgroundColor = color.opacity(0.11)
                segment.font = .system(size: 14, weight: .semibold)
                output.append(segment)
            }
        }
        return output
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(book.title).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                        TagFlow {
                            InfoTag(book.role.label, symbol: book.role.symbol, color: .iris)
                            let count = template.fields.count
                            InfoTag(count == 0 ? "Ready to use" : count == 1 ? "1 input" : "\(count) inputs",
                                    symbol: count == 0 ? "checkmark" : "square.and.pencil", color: .tide)
                        }
                    }
                    Spacer(minLength: 0)
                    if book.isExample {
                        Button("Customize", action: copy)
                    } else {
                        Button("Edit", action: edit)
                        Menu {
                            Button("Duplicate…", action: copy)
                            Divider()
                            Button("Delete playbook…", role: .destructive, action: delete)
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("Playbook actions")
                    }
                }
                if !template.fields.isEmpty {
                    VStack(spacing: 11) {
                        ForEach(template.fields) { field in input(field) }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Prompt preview").font(.subheadline.weight(.semibold)).foregroundStyle(.mutedInk)
                        Spacer()
                        if (try? template.fill(values)) != nil {
                            InfoTag("Ready", symbol: "checkmark", color: .good, dense: true)
                        } else {
                            let needed = template.fields.filter { (try? $0.checked(values[$0.name] ?? "")) == nil }.count
                            if needed > 0 {
                                InfoTag("\(needed) to fill", symbol: "square.and.pencil", color: .brand, dense: true)
                            }
                        }
                    }.frame(height: 20)
                    Text(preview).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if template.fields.allSatisfy({ (try? $0.checked(values[$0.name] ?? "")) != nil }),
                       (try? template.fill(values)) == nil {
                        Text("Shorten the filled prompt to fit the request limit.").foregroundStyle(.coral)
                    }
                }.panel(padding: 16)
            }.padding(21).frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func input(_ field: PromptTemplate.Field) -> some View {
        let placeholder: String = switch field.kind {
        case .date: "YYYY-MM-DD"
        case .number: "Whole number"
        case .text: "Enter text"
        }
        let text = values[field.name] ?? ""
        let value = Binding<String>(get: { values[field.name] ?? "" }, set: { values[field.name] = String($0.prefix(4001)) })
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(field.name).fontWeight(.medium).lineLimit(3).frame(width: 112, alignment: .leading).help(field.name)
                TextField(placeholder, text: value, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder).accessibilityLabel(field.name)
            }
            if !text.isEmpty, (try? field.checked(text)) == nil {
                Text(field.kind == .date ? "Enter a valid date in YYYY-MM-DD format." :
                     field.kind == .number ? "Enter a whole number from 1 to 999,999." : "Use 1 to 4,000 characters.")
                    .foregroundStyle(.coral).font(.caption).padding(.leading, 120)
            }
        }
    }
}
