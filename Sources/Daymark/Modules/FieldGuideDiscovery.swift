import SwiftUI
import DaymarkCore

struct GuideLibrary: View {
    @State private var linked = false

    private var relation: LibraryConnection? {
        var note = Note(title: "Cover")
        var idea = Note(title: "Paper")
        note.tags = ["print"]
        idea.tags = ["print"]
        if linked { note.links = [idea.id] }
        return LibraryIndex(notes: [note, idea]).related(to: note.id).first
    }

    var body: some View {
        let connection = relation
        let suggested = connection?.isSuggestion == true
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                GuideCaption("Example notes", "books.vertical")
                Spacer()
                Toggle("Link notes", isOn: $linked).toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 7) {
                node("Cover")
                VStack(spacing: 7) {
                    Image(systemName: suggested ? "number" : "link").foregroundStyle(.tide)
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: 108, y: 0))
                    }.stroke(Color.tide, style: StrokeStyle(lineWidth: 1.5, dash: suggested ? [5, 4] : []))
                        .frame(width: 108, height: 1)
                    Text(suggested ? "Same tag" : "Linked").font(.caption).foregroundStyle(.mutedInk)
                }.frame(maxWidth: .infinity)
                node("Paper")
            }.accessibilityElement(children: .combine)
                .accessibilityLabel("Cover and Paper. " + (connection?.reason ?? ""))
        }
    }

    private func node(_ title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "doc.text").foregroundStyle(.tide).font(.system(size: 16))
            Text(title).fontWeight(.medium)
            Text("#print").font(.system(size: 11.5)).foregroundStyle(.mutedInk)
        }.frame(width: 91, height: 68)
            .background(Color.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.tide.opacity(0.19)))
    }
}

struct GuideResearch: View {
    @State private var cited = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Interview notes", "doc.text")
                Spacer()
                Button(cited ? "Remove citation" : "Cite") { cited.toggle() }
                    .controlSize(.small)
            }
            HStack(spacing: 9) {
                Capsule().fill(.amber).frame(width: 3, height: 26)
                Text("“I catch the first ferry at dawn.”")
                    .padding(.horizontal, 4).background(Color.amber.opacity(0.13))
            }
            HStack(spacing: 6) {
                Text("Answer").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                Text("Open with a sunrise crossing.").lineLimit(1)
                if cited { Text("[1]").fontWeight(.semibold).foregroundStyle(.brand) }
            }.accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).frame(height: 32)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 7))
        }.font(.system(size: 13))
    }
}

struct GuideConnections: View {
    let query: String
    @State private var selected: AgentProvider = .geminiCLI

    private var group: AgentProviderGroup {
        AgentProviderGroup.allCases.first { $0.providers.contains(selected) } ?? .tool
    }

    private var advice: String {
        switch selected {
        case .geminiCLI:
            if let id = Self.preset(in: query) {
                return "Set up gemini in Terminal. Check that your account can use \(id) before starting a run."
            }
            return "Set up gemini in Terminal. Choose an available preset like Neon or Carbon, or use the tool’s default."
        case .antigravity:
            return "Sign in with agy login in Terminal. Run agy models to check which models your account can use."
        case .codex:
            return "Use codex login status in Terminal to check which account will receive requests."
        case .claude:
            return "Check your account with claude auth status in Terminal. Use a version that supports restricted mode."
        case .compatible:
            return "Enter the full API base URL, including its version. Use HTTPS for a remote endpoint."
        case .gemini, .openAI, .anthropic:
            return "Use your provider key and a chat model ID. Keys stay in Keychain. Your provider may charge for requests."
        case .llamaCpp, .omlx, .ollama, .lmStudio:
            return "Start your server, then check its address in Daymark. The default is \(selected.defaultEndpoint)."
        case .external:
            return "Use daymarkctl to report work from a separate tool."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Picker("Connection type", selection: Binding(get: { group }, set: { group in
                if let first = group.providers.first { selected = group == .tool ? .geminiCLI : first }
            })) {
                ForEach(AgentProviderGroup.allCases, id: \.self) { category in
                    Text(category.title).tag(category)
                }
            }.labelsHidden().pickerStyle(.segmented)
            HStack(spacing: 5) {
                ForEach(group.providers, id: \.self) { provider in
                    let chosen = selected == provider
                    Button {
                        selected = provider
                    } label: {
                        InfoTag(provider.label, color: chosen ? group.tint : .mutedInk, dense: true)
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(chosen ? group.tint : .clear))
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            Text(advice).font(.system(size: 12.5))
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: query, initial: true) { _, value in
                if let provider = Self.match(value) { selected = provider }
            }
    }

    private static func preset(in query: String) -> String? {
        AgentProvider.geminiCLI.suggestedModels.first { model in
            guard let name = model.split(separator: "-").last else { return false }
            return query.localizedCaseInsensitiveContains(String(name))
        }
    }

    private static func match(_ query: String) -> AgentProvider? {
        let query = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nil }
        let providers = AgentProviderGroup.allCases.flatMap(\.providers)
        if let exact = providers.filter({ query.contains($0.label.lowercased()) })
            .max(by: { $0.label.count < $1.label.count }) { return exact }
        if query.contains("gemini") || preset(in: query) != nil { return query.contains("api") ? .gemini : .geminiCLI }
        if query.contains("api") || query.contains("cloud") { return .openAI }
        if query.contains("server") || query.contains("local") { return .llamaCpp }
        return providers.first { $0.label.lowercased().hasPrefix(query) }
    }
}

struct GuideRoutine: View {
    @State private var weekdays = true

    private func exampleWeek() -> [Bool] {
        let calendar = Calendar(identifier: .gregorian)
        guard let start = calendar.date(from: DateComponents(year: 2027, month: 1, day: 4)) else { return [] }
        let schedule = weekdays ? RoutineSchedule.weekdays(minute: 510) : .daily(minute: 510)
        return (0..<7).map { index in
            guard let date = calendar.date(byAdding: .day, value: index, to: start),
                  let next = try? schedule.next(after: date, calendar: calendar) else { return false }
            return calendar.isDate(date, inSameDayAs: next)
        }
    }

    var body: some View {
        let week = exampleWeek()
        let labels = ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"]
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                GuideCaption("08:30 plan", "sunrise")
                Spacer()
                Picker("Example schedule", selection: $weekdays) {
                    Text("Daily").tag(false)
                    Text("Weekdays").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 181)
            }
            HStack(spacing: 6) {
                ForEach(week.indices, id: \.self) { index in
                    let active = week[index]
                    VStack(spacing: 7) {
                        Text(labels[index]).font(.system(size: 11.5, weight: .medium))
                        Image(systemName: active ? "sun.max.fill" : "minus")
                            .font(.system(size: 14, weight: .medium)).frame(height: 18)
                    }.frame(maxWidth: .infinity, minHeight: 60)
                        .foregroundStyle(active ? Color.amber : .mutedInk)
                        .background(active ? Color.amber.opacity(0.11) : .wash, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(labels[index] + (active ? " scheduled" : " off"))
                }
            }
        }
    }
}

struct GuideLayouts: View {
    @State private var choice = 0
    var body: some View {
        let options = Array(DashboardLayout.starters.prefix(3))
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(options.indices, id: \.self) { index in
                    Button {
                        choice = index
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: choice == index ? "checkmark.circle.fill" : "circle")
                            Text(options[index].name).lineLimit(1)
                        }.font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(choice == index ? Color.brand : .mutedInk)
                            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
                            .background(choice == index ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(choice == index ? .isSelected : [])
                }
            }.frame(width: 147)
            if options.indices.contains(choice) {
                let prefs = options[choice].applying(to: Preferences())
                geometry(prefs)
            }
        }
    }

    private func geometry(_ prefs: Preferences) -> some View {
        let widgets = prefs.widgets
        let grid = WidgetGrid(width: 842, spans: widgets.map { prefs.wideWidgets.contains($0) ? 2 : 1 })
        return Grid(alignment: .leading, horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(grid.rows.indices, id: \.self) { index in
                GridRow {
                    ForEach(grid.rows[index]) { slot in
                        let module = widgets[slot.index]
                        RoundedRectangle(cornerRadius: 8)
                            .fill(module.color.opacity(0.1))
                            .overlay {
                                HStack(spacing: 5) {
                                    Image(systemName: module.symbol).foregroundStyle(module.color)
                                    if slot.span > 1 {
                                        Text(module.widgetTitle).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    }
                                }
                            }.gridCellColumns(slot.span)
                    }
                    let unused = grid.columns - grid.rows[index].reduce(0) { $0 + $1.span }
                    if unused > 0 { Color.clear.gridCellColumns(unused) }
                }
            }
        }.accessibilityElement(children: .combine)
            .accessibilityLabel(widgets.map(\.widgetTitle).joined(separator: ", "))
    }
}

struct GuideBackups: View {
    let query: String
    private enum Format: String, CaseIterable {
        case backup = "Backup", json = "Workspace JSON", csv = "Tasks CSV"

        var symbol: String {
            switch self {
            case .backup: return "externaldrive"
            case .json: return "doc.text"
            case .csv: return "tablecells"
            }
        }

        var title: String {
            switch self {
            case .backup: return "Keep a full database copy"
            case .json: return "Move your work"
            case .csv: return "Open tasks in a spreadsheet"
            }
        }

        var detail: String {
            switch self {
            case .backup: return "Includes settings, agent history and routines. Keys stay in Keychain."
            case .json: return "Includes notes, linked tasks, projects and research. Preserve links by importing them together."
            case .csv: return "Includes checklists and project names. Project descriptions and milestones stay out of the CSV."
            }
        }
    }
    @State private var format = Format.backup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Example format", selection: $format) {
                ForEach(Format.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 12) {
                Image(systemName: format.symbol).font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.tide).frame(width: 50, height: 55)
                    .background(Color.tide.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(format.title).font(.system(size: 13.5, weight: .semibold))
                    Text(format.detail).font(.system(size: 12.5))
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: query, initial: true) { _, value in
            if value.localizedCaseInsensitiveContains("csv") { format = .csv }
            else if value.localizedCaseInsensitiveContains("json") { format = .json }
            else if value.localizedCaseInsensitiveContains("backup") { format = .backup }
        }
    }
}
