import DaymarkCore
import SwiftUI

struct WidgetStyleEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var original: WidgetAppearance
    @State private var draft: WidgetAppearance
    @State private var issue: String?

    private let applied: ((UUID) -> Void)?

    init(_ item: BoardItem, in prefs: Preferences, applied: ((UUID) -> Void)? = nil) {
        self.applied = applied
        let snapshot = WidgetAppearance(item, in: prefs)
        _original = State(initialValue: snapshot)
        _draft = State(initialValue: snapshot)
    }

    var body: some View {
        let item = draft.item
        let module = item.module
        let options = model.prefs.styles(item)
        let enabled = options.count > 1 && options.contains(draft.style)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label {
                    Text("\(module.title) widget").font(.title2.bold())
                } icon: {
                    Image(systemName: module.symbol).foregroundStyle(module.color).font(.title3)
                }
                Spacer(minLength: 8)
                Picker("Width", selection: $draft.wide) {
                    Text("Compact").tag(false)
                    Text("Wide").tag(true)
                }.pickerStyle(.segmented).fixedSize()
                    .help("Wide uses two columns when space allows")
            }
            Picker("Widget style", selection: $draft.style) {
                ForEach(options) { style in
                    Text(style.choice(for: module)).tag(style)
                }
            }.pickerStyle(.segmented).labelsHidden()
            Text(draft.style.explanation(for: module))
                .font(.system(size: 13)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if enabled {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Image(systemName: module.symbol).foregroundStyle(module.color)
                                .font(.system(size: 15, weight: .medium)).frame(width: 19, height: 21)
                            Text(draft.style.title(for: module)).font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Text("Preview").font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }
                        // Canvas renders the actual SwiftUI widget at full contrast.
                        // Symbols can't take focus, navigate or modify workspace records.
                        GeometryReader { area in
                            Canvas { context, _ in
                                if let sample = context.resolveSymbol(id: draft.style) {
                                    context.draw(sample, at: .zero, anchor: .topLeading)
                                }
                            } symbols: {
                                draft.style.content(for: module)
                                    .frame(width: area.size.width, height: 200, alignment: .top)
                                    .tag(draft.style)
                            }.id(draft.style)
                        }.frame(height: 200).allowsHitTesting(false).accessibilityHidden(true)
                    }.panel().frame(width: draft.wide ? 520 : 302)
                } else {
                    EmptyPanel("Style unavailable", symbol: module.symbol,
                               message: "Reopen the editor after turning the related modules on.")
                        .frame(height: 271)
                }
            }.frame(maxWidth: .infinity)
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
}
