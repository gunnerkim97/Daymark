import SwiftUI
import DaymarkCore

struct SearchActionPanel: View {
    @EnvironmentObject private var model: Workspace
    let hit: WorkspaceSearch.Hit
    var prepare: () -> Bool = { true }
    let back: () -> Void
    @State private var changed = false

    var body: some View {
        let subject = SearchActions(hit, in: model)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Button("Results", systemImage: "chevron.left", action: back)
                    .keyboardShortcut(.cancelAction).help("Return to search results (Esc)")
                Spacer()
                if subject != nil {
                    InfoTag(hit.kind.name, symbol: hit.kind.image, color: hit.kind.tint)
                }
            }
            if let subject {
                let compact = subject.actions.count > 10
                identity(subject)
                LazyVGrid(columns: [.init(.flexible(), spacing: 10), .init(.flexible())], spacing: compact ? 5 : 8) {
                    ForEach(subject.actions) { item in
                        SearchActionButton(action: item, compact: compact) {
                            model.tick()
                            guard model.revision == subject.revision,
                                  let updated = SearchActions(hit, in: model),
                                  let action = updated.actions.first(where: { $0.id == item.id }),
                                  action.title == item.title else {
                                changed = true
                                return
                            }
                            if prepare() { action.perform() }
                        }
                    }
                }
                // Rebind letter shortcuts to the refreshed subject after a concurrent edit.
                .id(subject.revision)
                Spacer(minLength: 0)
                Divider()
                HStack(spacing: 7) {
                    if changed {
                        Label("This result changed. Check the actions and try again.", systemImage: "arrow.clockwise")
                            .foregroundStyle(.amber)
                    } else {
                        Label("Press a letter or choose an action.", systemImage: "keyboard")
                        Spacer()
                        Text("Esc to go back")
                    }
                }.foregroundStyle(.mutedInk).font(.callout)
            } else {
                Spacer()
                EmptyPanel("Result unavailable", symbol: "magnifyingglass",
                           message: "This item was removed or its module was turned off.")
                Spacer()
            }
        }.padding(18).frame(width: 570, height: 440, alignment: .topLeading)
    }

    private func identity(_ subject: SearchActions) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(subject.title.isEmpty ? "Untitled" : subject.title).font(.system(size: 19, weight: .semibold))
                .tracking(-0.2).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(subject.title)
            if !subject.facts.isEmpty {
                HStack(spacing: 7) {
                    ForEach(subject.facts) { fact in
                        InfoTag(fact.title, symbol: fact.symbol, color: fact.color, dense: true).help(fact.title)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SearchActionButton: View {
    let action: SearchActions.Action
    let compact: Bool
    let perform: () -> Void
    @State private var hovered = false
    var body: some View {
        let primary = action.key == "o"
        let key = primary ? "↩" : String(action.key).uppercased()
        Button(action: perform) {
            HStack(spacing: 9) {
                Image(systemName: action.symbol).foregroundStyle(action.color).frame(width: 23)
                Text(action.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Text(key).font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
                    .frame(width: 23, height: 20)
                    .background(Color.mutedInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
            }.padding(.horizontal, 11)
                .frame(maxWidth: .infinity).frame(height: compact ? 36 : 42)
                .background(hovered || primary ? Color.brand.opacity(hovered ? 0.14 : 0.08) : .canvas,
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.mutedInk.opacity(hovered ? 0.35 : 0.14)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .keyboardShortcut(primary ? .return : KeyEquivalent(action.key), modifiers: [])
            .onHover { hovered = $0 }
            .accessibilityLabel(action.title)
            .accessibilityHint(primary ? "Return" : key)
    }
}
