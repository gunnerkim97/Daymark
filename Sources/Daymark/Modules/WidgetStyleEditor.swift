import DaymarkCore
import SwiftUI

private struct WidgetPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var widgetPreviewOnly: Bool {
        get { self[WidgetPreviewKey.self] }
        set { self[WidgetPreviewKey.self] = newValue }
    }
}

struct WidgetStyleEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var original: WidgetAppearance
    @State private var draft: WidgetAppearance
    @State private var issue: String?
    @State private var zoomed = false

    private let applied: ((UUID) -> Void)?

    init(_ item: BoardItem, in prefs: Preferences, preview: DashboardStyle? = nil, applied: ((UUID) -> Void)? = nil) {
        self.applied = applied
        let snapshot = WidgetAppearance(item, in: prefs)
        _original = State(initialValue: snapshot)
        var choice = snapshot
        if let preview, prefs.styleChoices(item).contains(preview) { choice.style = preview }
        _draft = State(initialValue: choice)
    }

    var body: some View {
        let item = draft.item
        let module = item.module
        let options = model.prefs.styleChoices(item)
        let choices = model.prefs.sizes(item)
        let enabled = model.prefs.available(item) && model.prefs.board.contains(item)
            && options.contains(draft.style) && choices.contains(draft.size)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label {
                    Text(item.isPin ? item.noun + " widget" : module.title + " widget")
                        .font(.title2.bold()).lineLimit(1)
                } icon: {
                    Image(systemName: item.symbol).foregroundStyle(item.color).font(.title3)
                }
                Spacer(minLength: 8)
                if options.count > 1 {
                    Picker("Widget style", selection: $draft.style) {
                        ForEach(options) { style in
                            Text(style.choice(for: module)).tag(style)
                        }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        .help(draft.size.rows == 4 ? "Choose which view appears first" : "Choose a widget view")
                } else if draft.hasCompanion {
                    InfoTag(draft.style.choice(for: module), color: item.color)
                }
            }.frame(height: 25)
            WidgetSizePicker(choices: choices, selection: $draft.size)
            HStack(spacing: 10) {
                Text(description).font(.system(size: 13)).foregroundStyle(.mutedInk)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if draft.size.rows == 4 {
                    Button(zoomed ? "Fit preview" : "Zoom in") { zoomed.toggle() }
                        .controlSize(.small).fixedSize()
                }
            }.frame(height: 33)
            Group {
                if enabled {
                    WidgetPreview(draft: draft, zoomed: zoomed)
                } else {
                    EmptyPanel("Widget unavailable", symbol: module.symbol,
                               message: "Reopen the editor after turning the related modules on.")
                }
            }.frame(maxWidth: .infinity).frame(height: 271)
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout).lineLimit(2) }
            HStack {
                Toggle("Show on dashboard", isOn: $draft.visible).disabled(!enabled)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    do {
                        try model.changeWidget(original, to: draft)
                        if let notice = model.notice, notice.undo != nil { applied?(notice.id) }
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!enabled || draft == original || issue != nil)
            }
        }.padding(22).frame(width: 564).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }

    private var description: String {
        let module = draft.item.module
        if draft.size.rows == 4 {
            let first = draft.style.choice(for: module)
            let second = model.prefs.styles(draft.item).first { $0 != draft.style }?.choice(for: module)
                ?? draft.item.detailTitle
            let width = draft.wide ? " Uses two columns when space allows." : " Switch views to choose which appears first."
            return draft.item.isPin ? "Includes \(second) below your pinned \(draft.item.noun.lowercased())." :
                "\(first) above \(second).\(width)"
        }
        if draft.size == .glance && draft.style == .month {
            return "See the current week and open a day in Planner. Underlines mark days with work."
        }
        if draft.hasCompanion {
            return "Resize either view separately. To combine them, Control-click a widget title on the dashboard."
        }
        if draft.size == .glance {
            if draft.style == .progress { return "Choose a stage to browse its matching tasks. Open any task to edit it." }
            if module == .tasks && !draft.item.isPin { return "Check off the next task or add one when the list is clear." }
            if module == .focus && draft.style == .standard { return "Start or pause a session without opening Focus." }
            return "Two Glance widgets fit in the height of one Standard widget."
        }
        if draft.size == .wide { return "Uses two columns when available and fits one in a narrow window." }
        if draft.item.isPin { return "Follow this \(draft.item.noun.lowercased()) as it changes in your workspace." }
        return draft.style.explanation(for: module)
    }
}

private struct WidgetSizePicker: View {
    let choices: [WidgetSize]
    @Binding var selection: WidgetSize

    var body: some View {
        HStack(spacing: 6) {
            ForEach(choices) { size in
                let selected = size == selection
                Button { selection = size } label: {
                    VStack(spacing: 3) {
                        WidgetShape(size: size).frame(width: 32, height: 24)
                        Text(size.title).font(.system(size: 12, weight: .medium))
                    }.frame(maxWidth: .infinity).frame(height: 56)
                        .foregroundStyle(selected ? Color.brand : .mutedInk)
                        .background(selected ? Color.brand.opacity(0.08) : .paper, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.brand : .line,
                                                                                lineWidth: selected ? 1.5 : 1))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityLabel(size.title).accessibilityValue(size.footprint).help(size.footprint)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Widget size")
    }
}

private struct WidgetShape: View {
    let size: WidgetSize
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(.foreground.opacity(0.13))
            RoundedRectangle(cornerRadius: 3).strokeBorder(.foreground, lineWidth: 1.3)
        }
        .frame(width: size.columns == 2 ? 31 : 17, height: size.rows == 4 ? 23 : size.rows == 2 ? 15 : 8)
        .accessibilityHidden(true)
    }
}

/// Canvas resolves the actual widget in an inert symbol. Preview controls
/// cannot take focus, open records, start a timer or change any settings.
private struct WidgetPreview: View {
    @EnvironmentObject private var model: Workspace
    let draft: WidgetAppearance
    let zoomed: Bool

    var body: some View {
        let size = draft.size
        let width = draft.wide ? 620.0 : 302.0
        let scale = zoomed ? min(1, 500 / width) : min(1, 520 / width, 271 / size.height)
        Group {
            if zoomed && size.rows == 4 {
                ScrollView { sample(width, scale: scale) }
                    .scrollIndicators(.visible)
            } else {
                sample(width, scale: scale)
            }
        }.frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview of \(title) at \(size.title) size")
    }

    private var title: String {
        if draft.item.isPin { return draft.item.title(in: model) ?? "Source unavailable" }
        return draft.style.cardTitle(for: draft.item.module, size: draft.size)
    }

    private func sample(_ width: Double, scale: Double) -> some View {
        Canvas { context, _ in
            if let sample = context.resolveSymbol(id: draft.style) {
                context.scaleBy(x: scale, y: scale)
                context.draw(sample, at: .zero, anchor: .topLeading)
            }
        } symbols: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: draft.item.symbol(for: draft.style)).foregroundStyle(draft.item.color)
                        .font(.system(size: 15, weight: .medium)).frame(width: 19, height: 21)
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Text("Preview").font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                WidgetBody(item: draft.item, style: draft.style, size: draft.size)
            }.panel().frame(width: width, height: draft.size.height)
                .environment(\.widgetPreviewOnly, true).tag(draft.style)
        }.id(draft.style.id + draft.size.id)
            .frame(width: width * scale, height: draft.size.height * scale)
            .allowsHitTesting(false)
    }
}
