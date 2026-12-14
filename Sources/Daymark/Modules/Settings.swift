import SwiftUI
import DaymarkCore
import UniformTypeIdentifiers

struct SettingsPage: View {
    @EnvironmentObject var model: Workspace
    private let sections: [(String, PageSection)] = [
        ("Modules", .modules), ("Appearance", .appearance), ("This Mac", .thisMac),
        ("Calendar", .calendars), ("Data & tools", .dataTools)
    ]
    private var tab: String {
        if model.selection != nil { return "Data & tools" }
        return sections.first { $0.1 == model.location.section }?.0 ?? "Modules"
    }
    private var tabBinding: Binding<String> {
        Binding(get: { tab }, set: { choice in
            guard let section = sections.first(where: { $0.0 == choice }) else { return }
            model.location = Location(page: .settings, section: section.1)
        })
    }
    private enum ModuleState: String, CaseIterable {
        case all = "All", enabled = "On", disabled = "Off"
    }
    @State private var moduleQuery = ""
    @State private var moduleState = ModuleState.all
    @FocusState private var findingModule: Bool
    @State private var confirm = false
    @State private var discardPrivateDraft = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ModuleToolbar {
                Picker("Settings", selection: tabBinding) {
                    ForEach(sections.map { $0.0 }, id: \.self) { Text($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 532, alignment: .leading)
            }
            if tab == "Modules" { moduleControls }
            PageScroll {
                VStack(alignment: .leading, spacing: 17) {
                    switch tab {
                    case "Modules": modules
                    case "Appearance": appearance
                    case "This Mac": MacSettings(); BackgroundSettings()
                    case "Calendar": CalendarIntegrationSettings()
                    default: data
                    }
                }.padding(.bottom, 20).frame(maxWidth: 960).frame(maxWidth: .infinity, alignment: .leading)
            }.id(tab == "Modules" ? moduleMatches : [])
        }
    }

    private var moduleControls: some View {
        HStack(spacing: 12) {
            CatalogField(prompt: "Find a module", query: $moduleQuery, focused: $findingModule)
                .frame(maxWidth: 320)
            Picker("Module status", selection: $moduleState) {
                ForEach(ModuleState.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 144)
            Spacer(minLength: 0)
            Button("Edit widgets…") { model.modal = .board }.fixedSize()
        }
    }

    private var moduleMatches: [ModuleID] {
        let term = moduleQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return ModuleID.features.filter { module in
            if moduleState == .enabled && !model.enabled(module) { return false }
            if moduleState == .disabled && model.enabled(module) { return false }
            return term.isEmpty || module.title.localizedStandardContains(term)
                || module.explanation.localizedStandardContains(term)
        }
    }

    var modules: some View {
        let matches = moduleMatches
        let extrasByModule = Dictionary(grouping: model.prefs.visibleBoard.filter { !$0.isMain }, by: \.module)
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Turning a module off keeps saved records.")
                Spacer()
                Text(matches.count == 1 ? "1 module" : "\(matches.count) modules").monospacedDigit()
            }.font(.callout).foregroundStyle(.mutedInk)
            if matches.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "square.grid.3x3").font(.title).foregroundStyle(.mutedInk)
                    Text(moduleQuery.isEmpty && moduleState == .disabled ? "All modules are on" :
                         moduleQuery.isEmpty ? "All modules are off" : "No matching modules").font(.headline)
                    Button("Show all") { moduleQuery = ""; moduleState = .all }
                }.frame(maxWidth: .infinity, minHeight: 175).panel()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 296), spacing: 16)], spacing: 16) {
                ForEach(matches) { m in
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Image(systemName: m.symbol).foregroundStyle(m.color).frame(width: 19)
                            Text(m.title).font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Toggle(m.title, isOn: Binding(get: { model.enabled(m) }, set: { on in
                                if on { model.prefs.disabled.remove(m) }
                                else if m == .drafts && model.privateDraft.active { discardPrivateDraft = true }
                                else { model.prefs.disabled.insert(m) }
                            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                                .disabled(m == .focus && model.currentSession != nil)
                        }
                        Text(m == .focus && model.currentSession != nil ? "Finish your current session before turning off Focus." : m.explanation).foregroundStyle(.mutedInk).font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true).frame(minHeight: 51, alignment: .topLeading)
                        ModulePreview(module: m).frame(height: 69)
                            .saturation(model.enabled(m) ? 1 : 0)
                            .opacity(model.enabled(m) ? 1 : 0.58)
                        HStack {
                            let extras = extrasByModule[m]?.count ?? 0
                            if model.enabled(m) {
                                Toggle(extras > 0 ? "Main widget" : "Dashboard", isOn: Binding(get: { !model.prefs.hiddenWidgets.contains(m) }, set: { visible in
                                    if visible { model.prefs.hiddenWidgets.remove(m) } else { model.prefs.hiddenWidgets.insert(m) }
                                }))
                            } else {
                                Label("Hidden while off", systemImage: "eye.slash")
                                    .foregroundStyle(.mutedInk).help("Turning this module back on restores your widget choices.")
                            }
                            Spacer()
                            if extras > 0 {
                                Button { model.modal = .board } label: {
                                    InfoTag("\(extras)", symbol: "square.stack", color: m.color, dense: true)
                                }.buttonStyle(.plain).help("Manage additional widgets")
                            }
                            Button("Open", systemImage: "arrow.up.right") { model.go(m) }.buttonStyle(.plain).foregroundStyle(.brand)
                        }.disabled(!model.enabled(m))
                    }.panel()
                }
            }
        }
        .confirmationDialog("Discard the open private draft and turn off Private drafts?",
                            isPresented: $discardPrivateDraft, titleVisibility: .visible) {
            Button("Discard and turn off", role: .destructive) { model.prefs.disabled.insert(.drafts) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the original and the local key to restore it. Masked runs stay in Agents.")
        }
    }
    var appearance: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Appearance").font(.headline)
            Picker("Colors", selection: $model.prefs.appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }.pickerStyle(.segmented).frame(maxWidth: 430, alignment: .leading)
            Picker("Navigation", selection: $model.prefs.layout) {
                ForEach(NavigationLayout.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }.pickerStyle(.segmented).frame(maxWidth: 455, alignment: .leading)
            Text("Automatic moves navigation to the top in a narrow window.").foregroundStyle(.mutedInk)
            Toggle("Show the date on the dashboard", isOn: $model.prefs.showDate)
            Divider()
            Text("Work sessions").font(.headline)
            Stepper("Daily planning capacity    \(Display.minutes(model.prefs.dailyMinutes))", value: $model.prefs.dailyMinutes, in: 30...1440, step: 30)
            Stepper("Default focus time    \(model.prefs.focusMinutes) minutes", value: $model.prefs.focusMinutes, in: 1...240)
            Toggle("Task reminders and focus notifications", isOn: Binding(get: { model.prefs.alerts }, set: {
                if $0 { model.requestAlerts() } else { model.prefs.alerts = false; model.scheduleFocusAlert() }
            }))
            HStack {
                Button("Daymark Guide", systemImage: "book") { model.modal = .guide }
                Button("Keyboard shortcuts") { model.modal = .shortcuts }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
    var data: some View {
        VStack(alignment: .leading, spacing: 15) {
            ArchiveSettings()
            VStack(alignment: .leading, spacing: 12) {
                Text("Local workspace").font(.headline)
                Text(model.db.url.path).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.db.url]) }
                Divider()
                if let pack = model.items(ExamplePack.self).first {
                    Button("Remove sample project…", role: .destructive) { confirm = true }
                        .confirmationDialog("Remove the example records, including any changes to them?", isPresented: $confirm) {
                            Button("Remove examples", role: .destructive) { model.write { try pack.remove(from: $0) } }
                        }
                } else { Button("Try a sample project…") { model.modal = .examples } }
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
            MCPAccessCard()
        }
    }
}

/// Small schematic examples, separated from charts reporting actual counts.
struct ModulePreview: View {
    let module: ModuleID
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(module.color.opacity(0.065))
            if module == .focus { FocusHorizon(fraction: 0.15) }
            else {
                Canvas { ctx, size in
                    let w = size.width, h = size.height
                    let c = module.color
                    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ alpha: Double = 1) {
                        ctx.fill(Path(ellipseIn: CGRect(x: w*x-r, y: h*y-r, width: 2*r, height: 2*r)), with: .color(c.opacity(alpha)))
                    }
                    func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ opacity: Double) {
                        ctx.fill(Path(roundedRect: CGRect(x: w*x,y: h*y,width: w*width,height: h*height), cornerRadius: 3), with: .color(c.opacity(opacity)))
                    }
                    switch module {
                    case .canvas:
                        for i in 0...1 {
                            let y = CGFloat(i) * 0.40 + 0.29
                            var path = Path()
                            path.move(to: CGPoint(x: w * 0.36, y: h * 0.5))
                            path.addCurve(to: CGPoint(x: w * 0.64, y: h * y),
                                          control1: CGPoint(x: w * 0.50, y: h * 0.5),
                                          control2: CGPoint(x: w * 0.50, y: h * y))
                            ctx.stroke(path, with: .color(c.opacity(0.65)), lineWidth: 1.3)
                            bar(0.64, y - 0.13, 0.25, 0.26, i == 0 ? 0.26 : 0.56)
                        }
                        bar(0.11, 0.37, 0.25, 0.26, 0.85)
                    case .desks:
                        for i in 0..<3 {
                            let y = 0.13 + CGFloat(i) * 0.27
                            bar(0.12, y, 0.14, 0.18, 0.22)
                            bar(0.32, y + 0.01, [0.44, 0.30, 0.37][i], 0.065, 0.87)
                            bar(0.32, y + 0.12, 0.16, 0.04, 0.50)
                            dot(0.83, y + 0.08, min(w, h) * 0.045)
                        }
                    case .writing:
                        bar(0.09, 0.14, 0.21, 0.72, 0.12)
                        for i in 0..<3 {
                            let y = 0.23 + CGFloat(i) * 0.20
                            dot(0.14, y, min(w, h) * 0.025, 0.8)
                            bar(0.18, y - 0.023, 0.09, 0.05, 0.53)
                        }
                        bar(0.37, 0.16, 0.41, 0.11, 0.88)
                        for i in 0..<4 {
                            bar(0.37, 0.37 + CGFloat(i) * 0.12, i == 3 ? 0.28 : 0.49, 0.048, 0.40)
                        }
                        bar(0.64, 0.46, 0.19, 0.10, 0.76)
                    case .claims:
                        for i in 0..<4 {
                            bar(0.1 + CGFloat(i) * 0.21, 0.1, 0.17, 0.16, i == 0 ? 0.75 : 0.28)
                        }
                        for i in 0..<3 {
                            let y = 0.39 + CGFloat(i) * 0.2
                            bar(0.1, y, 0.29, 0.06, 0.7)
                            bar(0.49, y, 0.16, 0.06, 0.33)
                            bar(0.74, y, 0.04, 0.06, 0.7)
                            bar(0.86, y, 0.04, 0.06, 0.7)
                        }
                    case .questions:
                        bar(0.11, 0.14, 0.19, 0.12, 0.88)
                        bar(0.62, 0.14, 0.25, 0.12, 0.36)
                        for i in 0..<2 {
                            let y = 0.38 + CGFloat(i) * 0.24
                            bar(0.11, y, 0.76, 0.18, 0.11)
                            bar(0.16, y + 0.06, i == 0 ? 0.38 : 0.47, 0.06, 0.70)
                            dot(0.76, y + 0.09, min(w, h) * 0.055)
                        }
                    case .drafts:
                        bar(0.11, 0.14, 0.46, 0.11, 0.82)
                        bar(0.69, 0.10, 0.20, 0.19, 0.22)
                        for i in 0..<4 {
                            bar(0.11 + 0.20 * CGFloat(i), 0.45, 0.18, 0.13, i < 3 ? 0.77 : 0.13)
                        }
                        bar(0.11, 0.74, 0.28, 0.10, 0.63)
                        bar(0.72, 0.70, 0.17, 0.17, 0.31)
                    case .workshop:
                        bar(0.17, 0.20, 0.025, 0.60, 0.38)
                        for i in 0..<4 {
                            let y = 0.20 + CGFloat(i) * 0.20
                            dot(0.18, y, min(w, h) * 0.055, i == 2 ? 1 : 0.66)
                            bar(0.27, y - 0.04, 0.21, 0.08, 0.55)
                        }
                        bar(0.55, 0.14, 0.34, 0.72, 0.13)
                        for i in 0..<3 {
                            let y = 0.26 + CGFloat(i) * 0.20
                            bar(0.60, y, 0.07, 0.08, 0.88)
                            bar(0.70, y, 0.14, 0.08, 0.56)
                        }
                    case .transforms:
                        for i in 0..<3 {
                            let y = 0.14 + CGFloat(i) * 0.26
                            bar(0.11, y, 0.12, 0.17, 0.30)
                            bar(0.29, y, 0.42 - CGFloat(i) * 0.07, 0.075, 0.84)
                            bar(0.29, y + 0.12, 0.25, 0.055, 0.44)
                            dot(0.84, y + 0.085, min(w, h) * 0.039)
                        }
                    case .figures:
                        bar(0.10, 0.13, 0.32, 0.11, 0.88)
                        for i in 0..<3 {
                            let y = 0.36 + CGFloat(i) * 0.20
                            bar(0.10, y, [0.31, 0.40, 0.24][i], 0.075, 0.50)
                            bar(0.60, y, 0.08, 0.075, i == 0 ? 0.92 : 0.36)
                            bar(0.80, y, 0.08, 0.075, i == 1 ? 0.92 : 0.36)
                        }
                    case .briefReview:
                        for i in 0..<3 {
                            let x = 0.42 + 0.18 * CGFloat(i)
                            bar(x, 0.13, 0.12, 0.13, i == 1 ? 0.88 : 0.42)
                        }
                        for i in 0..<3 {
                            let y = 0.39 + 0.19 * CGFloat(i)
                            bar(0.10, y, 0.22, 0.08, 0.70)
                            for j in 0..<3 {
                                bar(0.47 + 0.18 * CGFloat(j), y, 0.07, 0.08, i == j ? 0.25 : 0.70)
                            }
                        }
                    case .paperReturn:
                        bar(0.12, 0.11, 0.22, 0.13, 0.84)
                        bar(0.44, 0.15, 0.39, 0.07, 0.34)
                        for i in 0..<3 {
                            let y = 0.37 + CGFloat(i) * 0.19
                            bar(0.12, y, 0.11, 0.12, 0.32)
                            bar(0.30, y + 0.02, 0.30, 0.07, 0.69)
                            bar(0.72, y + 0.02, 0.14, 0.07, 0.46)
                        }
                    case .tables:
                        for i in 0..<3 {
                            let y = 0.19 + CGFloat(i) * 0.22
                            bar(0.13, y, 0.16, 0.13, 0.26)
                            bar(0.34, y, 0.53 - CGFloat(i) * 0.14, 0.13, i == 0 ? 0.92 : 0.58)
                        }
                    case .packs:
                        bar(0.11, 0.10, 0.34, 0.11, 0.79)
                        dot(0.83, 0.16, min(w, h) * 0.055)
                        for i in 0..<3 {
                            let y = 0.33 + CGFloat(i) * 0.20
                            bar(0.11, y, 0.20, 0.12, 0.17)
                            bar(0.36, y + 0.02, 0.32, 0.07, 0.62)
                            bar(0.76, y, 0.12, 0.12, 0.32)
                        }
                    case .updates:
                        bar(0.10, 0.11, 0.47, 0.11, 0.83)
                        for row in 0..<3 {
                            let y = 0.37 + CGFloat(row) * 0.22
                            bar(0.10, y - 0.04, 0.32, 0.08, 0.35)
                            for column in 0..<3 {
                                let x = 0.55 + CGFloat(column) * 0.15
                                if row == column { dot(x, y, min(w, h) * 0.060) }
                                else { bar(x - 0.04, y - 0.015, 0.08, 0.03, 0.36) }
                            }
                        }
                    case .before:
                        bar(0.10, 0.10, 0.35, 0.10, 0.85)
                        bar(0.78, 0.10, 0.12, 0.10, 0.76)
                        for i in 0..<3 {
                            let y = 0.34 + CGFloat(i) * 0.20
                            dot(0.15, y + 0.04, min(w, h) * 0.055)
                            bar(0.26, y, 0.40 - CGFloat(i) * 0.07, 0.08, 0.57)
                            bar(0.77, y, 0.10, 0.08, 0.36)
                        }
                    case .waits:
                        for i in 0..<3 {
                            let y = 0.17 + CGFloat(i) * 0.28
                            dot(0.16, y + 0.05, min(w, h) * 0.058)
                            bar(0.27, y, 0.34 - CGFloat(i) * 0.05, 0.10, 0.76)
                            bar(0.72, y, 0.16, 0.10, i == 1 ? 0.48 : 0.95)
                        }
                    case .trials:
                        for x: CGFloat in [0.10, 0.54] {
                            bar(x, 0.12, 0.36, 0.38, 0.16)
                            bar(x + 0.05, 0.20, 0.18, 0.07, 0.75)
                            bar(x + 0.05, 0.33, 0.25, 0.06, 0.48)
                        }
                        for y: CGFloat in [0.64, 0.82] {
                            bar(0.10, y, 0.38, 0.08, 0.54)
                            dot(0.64, y + 0.04, min(w, h) * 0.055)
                            dot(0.82, y + 0.04, min(w, h) * 0.055)
                        }
                    case .days:
                        bar(0.10, 0.12, 0.36, 0.10, 0.86)
                        bar(0.65, 0.11, 0.24, 0.12, 0.40)
                        for row in 0..<2 {
                            let y = 0.37 + CGFloat(row) * 0.29
                            dot(0.15, y + 0.08, min(w, h) * 0.060)
                            for i in 0..<6 {
                                let selected = (2...5).contains(i)
                                bar(0.26 + CGFloat(i) * 0.108, y, 0.09, 0.17, selected ? 0.76 : 0.17)
                            }
                        }
                    case .planB:
                        bar(0.10, 0.10, 0.42, 0.09, 0.86)
                        bar(0.70, 0.09, 0.20, 0.12, 0.43)
                        bar(0.44, 0.29, 0.016, 0.61, 0.56)
                        for row in 0..<2 {
                            let y = 0.38 + CGFloat(row) * 0.29
                            bar(0.10, y, 0.24, 0.17, 0.85)
                            bar(0.51, y, 0.18, 0.17, row == 0 ? 0.20 : 0.69)
                            bar(0.72, y, 0.18, 0.17, row == 1 ? 0.20 : 0.69)
                        }
                    case .returnWindows:
                        bar(0.10, 0.11, 0.40, 0.09, 0.84)
                        bar(0.67, 0.11, 0.24, 0.09, 0.33)
                        bar(0.10, 0.34, 0.14, 0.16, 0.83)
                        for i in 0..<5 { bar(0.27 + CGFloat(i) * 0.09, 0.41, 0.048, 0.025, 0.40) }
                        bar(0.72, 0.34, 0.12, 0.16, 0.95)
                        bar(0.58, 0.57, 0.33, 0.045, 0.55)
                        bar(0.10, 0.73, 0.34, 0.13, 0.57)
                        bar(0.58, 0.73, 0.33, 0.13, 0.77)
                    case .dispatch:
                        bar(0.10, 0.10, 0.48, 0.11, 0.80)
                        bar(0.62, 0.10, 0.29, 0.11, 0.26)
                        bar(0.16, 0.37, 0.02, 0.46, 0.38)
                        for index in 0..<3 {
                            let y = 0.36 + CGFloat(index) * 0.23
                            dot(0.17, y, min(w, h) * 0.066)
                            bar(0.30, y - 0.04, index == 0 ? 0.38 : 0.26, 0.08, 0.77)
                            bar(0.77, y - 0.04, 0.13, 0.08, 0.43)
                        }
                    case .watchlist:
                        bar(0.10, 0.11, 0.47, 0.09, 0.86)
                        bar(0.69, 0.10, 0.21, 0.12, 0.44)
                        for x: CGFloat in [0.10, 0.52] {
                            bar(x, 0.30, 0.38, 0.41, 0.13)
                            bar(x + 0.04, 0.40, 0.28, 0.06, 0.44)
                            bar(x + 0.04, 0.53, x < 0.5 ? 0.18 : 0.30, 0.09, 0.87)
                        }
                        bar(0.70, 0.78, 0.20, 0.11, 0.71)
                    case .memory:
                        for i in 0..<3 {
                            let x = 0.10 + CGFloat(i) * 0.28
                            bar(x, 0.12, 0.23, 0.32, i == 0 ? 0.78 : 0.26)
                        }
                        for y: CGFloat in [0.57, 0.77] {
                            dot(0.16, y + 0.04, min(w, h) * 0.05)
                            bar(0.26, y, 0.40, 0.09, 0.68)
                            bar(0.77, y, 0.11, 0.09, 0.42)
                        }
                    case .diary:
                        bar(0.10, 0.15, 0.48, 0.09, 0.76)
                        for i in 0..<7 {
                            let x = 0.10 + CGFloat(i) * 0.117
                            bar(x, 0.36, 0.095, 0.30, i == 6 ? 0.95 : 0.16)
                            if i == 0 || i == 3 || i == 4 { dot(x + 0.0475, 0.52, min(w, h) * 0.034) }
                        }
                        bar(0.10, 0.77, 0.37, 0.07, 0.65)
                    case .listening:
                        let heights: [CGFloat] = [2, 4, 7, 3, 2, 5, 8, 6, 4, 2, 7, 3, 1, 2, 4, 3]
                        for (i, peak) in heights.enumerated() {
                            bar(0.10 + CGFloat(i) * 0.05, 0.32 - peak * 0.026, 0.031, peak * 0.052, i < 7 ? 0.95 : 0.46)
                        }
                        for y: CGFloat in [0.60, 0.78] {
                            bar(0.10, y, 0.16, 0.08, 0.95)
                            bar(0.33, y, y < 0.7 ? 0.56 : 0.34, 0.45 * 0.18, 0.46)
                        }
                    case .proofs:
                        bar(0.12, 0.13, 0.52, 0.13, 0.8)
                        bar(0.67, 0.13, 0.21, 0.13, 0.33)
                        for i in 0..<3 {
                            let y = 0.36 + CGFloat(i) * 0.19
                            bar(0.12, y, 0.10, 0.12, 0.8)
                            bar(0.28, y, i == 1 ? 0.35 : 0.48, 0.12, 0.34)
                        }
                    case .goals:
                        let r = min(w, h) * 0.32
                        let center = CGPoint(x: w * 0.32, y: h * 0.5)
                        for ratio: CGFloat in [1, 0.65, 0.3] {
                            let d = r * ratio
                            ctx.stroke(Path(ellipseIn: CGRect(x: center.x - d, y: center.y - d, width: d * 2, height: d * 2)),
                                       with: .color(c.opacity(0.84)), lineWidth: 2.2)
                        }
                        for row in 0..<3 {
                            let y = 0.22 + CGFloat(row) * 0.22
                            bar(0.59, y, 0.32, 0.12, 0.13)
                            bar(0.59, y, [0.24, 0.16, 0.28][row], 0.12, 0.8)
                        }
                    case .rehearsal:
                        bar(0.12, 0.10, 0.19, 0.09, 0.82)
                        bar(0.67, 0.10, 0.19, 0.09, 0.48)
                        bar(0.23, 0.29, 0.54, 0.40, 0.32)
                        bar(0.17, 0.34, 0.66, 0.40, 0.28)
                        bar(0.12, 0.39, 0.76, 0.43, 0.15)
                        bar(0.19, 0.50, 0.36, 0.07, 0.70)
                        bar(0.19, 0.66, 0.18, 0.05, 0.48)
                        dot(0.75, 0.61, min(w, h) * 0.09)
                    case .show:
                        bar(0.10, 0.18, 0.38, 0.10, 0.60)
                        for i in 0..<4 {
                            bar(0.60 + CGFloat(i) * 0.08, 0.15, 0.06, 0.21, 0.85)
                        }
                        bar(0.10, 0.48, 0.32, 0.16, 0.72)
                        bar(0.44, 0.48, 0.21, 0.16, 0.30)
                        bar(0.67, 0.48, 0.23, 0.16, 0.72)
                        dot(0.13, 0.81, 2.6)
                        bar(0.21, 0.78, 0.41, 0.06, 0.55)
                    case .people:
                        for i in 0..<7 {
                            let height: CGFloat = [0.23,0.12,0.05,0.18,0.10,0.14,0.05][i]
                            bar(0.11 + CGFloat(i) * 0.115, 0.38 - height, 0.085, height, i == 0 ? 0.95 : 0.49)
                        }
                        for y: CGFloat in [0.56,0.79] {
                            dot(0.16, y, 4)
                            bar(0.26, y - 0.04, y < 0.7 ? 0.42 : 0.32, 0.08, 0.66)
                            bar(0.75, y - 0.06, 0.13, 0.12, 0.31)
                        }
                    case .proposals:
                        for i in 0..<3 {
                            let y = 0.16 + CGFloat(i) * 0.245
                            dot(0.16, y + 0.067, 2.7, i == 1 ? 0.25 : 0.95)
                            bar(0.25, y, 0.26, 0.135, 0.26)
                            bar(0.57, y, i == 2 ? 0.22 : 0.315, 0.135, i == 1 ? 0.4 : 0.88)
                        }
                    case .habits:
                        for x in 0..<7 {
                            for y in 0..<4 {
                                let filled = ((x * 3 + y * 5) % 7) > 1
                                bar(0.12 + CGFloat(x) * 0.112, 0.14 + CGFloat(y) * 0.19,
                                    0.084, 0.14, filled ? 0.82 : 0.17)
                            }
                        }
                    case .forecast:
                        for i in 0..<7 {
                            let x = 0.11 + CGFloat(i) * 0.115
                            let busy = [0.29, 0.47, 0.21, 0.31, 0.12, 0.05, 0.09][i]
                            bar(x, 0.19, 0.087, 0.63 - busy, 0.83)
                            bar(x, 0.82 - busy, 0.087, busy, 0.27)
                            dot(x + 0.043, 0.91, 1.4, 0.55)
                        }
                    case .workspaceMap:
                        for i in 0..<3 {
                            let y = CGFloat(i)*0.28+0.22
                            var path = Path()
                            path.move(to: CGPoint(x: w*0.23, y: h*0.50))
                            path.addCurve(to: CGPoint(x: w*0.55, y: h*y),
                                          control1: CGPoint(x: w*0.43, y: h*0.50),
                                          control2: CGPoint(x: w*0.35, y: h*y))
                            ctx.stroke(path, with: .color(c.opacity(0.46)), lineWidth: 1.6)
                            dot(0.55, y, 3)
                            bar(0.62,y-0.045,[0.21,0.27,0.14][i],0.09,0.54)
                        }
                        dot(0.22,0.50,8)
                    case .briefing:
                        for i in 0..<3 {
                            let y = 0.22 + CGFloat(i)*0.27
                            dot(0.16,y,4,i == 0 ? 1 : 0.37)
                            bar(0.23,y-0.045,[0.47,0.31,0.37][i],0.09,i == 0 ? 0.85 : 0.44)
                        }
                        bar(0.74,0.62,0.15,0.2,0.52)
                    case .review:
                        for (i, v) in [0.38,0.52,0.31,0.7,0.46,0.61,0.8].enumerated() {
                            bar(0.11+CGFloat(i)*0.115,0.9-v,0.078,v,i == 6 ? 1 : 0.46)
                        }
                    case .library:
                        for p in [CGPoint(x: 0.18,y: 0.4),CGPoint(x: 0.34,y: 0.79),CGPoint(x: 0.69,y: 0.25),CGPoint(x: 0.82,y: 0.72)] {
                            var line = Path(); line.move(to: CGPoint(x: w/2, y: h/2)); line.addLine(to: CGPoint(x: w*p.x,y: h*p.y))
                            ctx.stroke(line, with: .color(c.opacity(0.5)),lineWidth: 1.5); dot(p.x,p.y,5,0.8)
                        }
                        dot(0.5,0.5,8)
                    case .planner:
                        for i in 0...4 { bar(0.11+CGFloat(i)*0.165,0.13,0.003,0.72,0.2) }
                        bar(0.13,0.22,0.29,0.2,0.75); bar(0.46,0.5,0.31,0.18,0.5); bar(0.79,0.26,0.1,0.33,0.9)
                    case .research:
                        let center = CGPoint(x: w * 0.23, y: h * 0.5)
                        ctx.stroke(Path(ellipseIn: CGRect(x: center.x - 17, y: center.y - 17, width: 34, height: 34)),
                                   with: .color(c.opacity(0.13)), lineWidth: 4)
                        var ring = Path()
                        ring.addArc(center: center, radius: 17, startAngle: .degrees(-90), endAngle: .degrees(153), clockwise: false)
                        ctx.stroke(ring, with: .color(c), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        ctx.draw(Text("?").font(.system(size: 18, weight: .semibold)).foregroundColor(c), at: center)
                        bar(0.41,0.22,0.46,0.08,0.72)
                        bar(0.41,0.39,0.31,0.08,0.45)
                        bar(0.40,0.57,0.38,0.22,0.12)
                        bar(0.42,0.64,0.33,0.08,0.68)
                    case .projects:
                        for i in 0...4 { bar(0.12+CGFloat(i)*0.19,0.12,0.007,0.76,0.18) }
                        for (i, start) in [0.12,0.31,0.5].enumerated() {
                            let y = 0.18+CGFloat(i)*0.25
                            bar(start,y,0.36,0.13,0.55)
                            dot(start+0.37,y+0.065,5)
                        }
                    case .routines:
                        bar(0.13,0.49,0.74,0.03,0.36)
                        for i in 0...4 { dot(0.14+CGFloat(i)*0.18,0.5,6,i < 3 ? 1 : 0.3) }
                    default:
                        for i in 0...2 {
                            let y = CGFloat(i)*0.255+0.24
                            dot(0.13,y,4,i == 0 ? 1 : 0.54)
                            bar(0.19,y-0.045,[0.38,0.52,0.26][i],0.09,i == 0 ? 0.85 : 0.44)
                            if module == .agents { bar(0.78,y-0.045,0.13,0.09,0.5) }
                        }
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}
