import SwiftUI

struct FieldGuide: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection: FieldGuideTopic
    @State private var search = ""
    @FocusState private var searching: Bool

    init(initial: FieldGuideTopic = .capture) {
        _selection = State(initialValue: initial)
    }

    private var matches: [FieldGuideTopic] { FieldGuideTopic.matches(search) }

    var body: some View {
        let topics = matches
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                DaymarkSymbol(size: 24)
                Text("Daymark Guide").font(.system(size: 16, weight: .semibold)).tracking(-0.25)
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    Button { searching = true } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                    }.buttonStyle(.plain).accessibilityLabel("Find a guide").help("Find a guide (⌘F)")
                        .keyboardShortcut("f", modifiers: .command)
                    TextField("Search guides", text: $search).textFieldStyle(.plain)
                        .focused($searching)
                        .onKeyPress(.upArrow) { move(in: topics, by: -1); return .handled }
                        .onKeyPress(.downArrow) { move(in: topics, by: 1); return .handled }
                        .onSubmit { searching = false }
                    if !search.isEmpty {
                        Button { search = ""; searching = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.mutedInk)
                        }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    } else {
                        Text("⌘F").font(.system(size: 11)).foregroundStyle(.mutedInk)
                            .accessibilityHidden(true)
                    }
                }.frame(width: 176, height: 28).padding(.horizontal, 9)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color.brand : .line, lineWidth: searching ? 1.5 : 1))
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).padding(.leading, 4)
            }.padding(.horizontal, 16).frame(height: 55)
            Divider()
            if topics.isEmpty {
                VStack(spacing: 14) {
                    EmptyPanel("No matching guide", symbol: "magnifyingglass",
                               message: "Try a task like “capture” or a topic like “calendar”.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show all guides") { search = ""; searching = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ScrollViewReader { proxy in
                            ScrollView { sidebar(topics) }
                                .onChange(of: selection, initial: true) { proxy.scrollTo(selection) }
                                .onChange(of: topics) { proxy.scrollTo(selection) }
                        }
                        Divider()
                        navigation(topics)
                    }.frame(width: 165).background(.sidebar)
                    Divider()
                    detail(selection).id(selection)
                }
            }
        }
        .onChange(of: search) { _, _ in
            let results = matches
            if let first = results.first, !results.contains(selection) || first.hasName(search) {
                selection = first
            }
        }
        .frame(width: 594, height: 508).foregroundStyle(.ink)
        .background(.canvas).tint(.brand)
    }

    private func navigation(_ topics: [FieldGuideTopic]) -> some View {
        let position = topics.firstIndex(of: selection) ?? 0
        return HStack(spacing: 8) {
            IconButton("Previous guide", "chevron.up") { move(in: topics, by: -1) }
                .disabled(position == 0)
            Text("\(position + 1) of \(topics.count)")
                .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
            IconButton("Next guide", "chevron.down") { move(in: topics, by: 1) }
                .disabled(position == topics.count - 1)
        }.frame(height: 54)
    }

    private func sidebar(_ topics: [FieldGuideTopic]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if search.isEmpty {
                section("Plan", topics: [.capture, .board, .planning, .briefing, .forecast, .projects])
                section("Work", topics: [.focus, .review])
                section("Explore", topics: [.library, .meetings, .research, .map])
                section("Delegate", topics: [.agents, .playbooks, .compare])
                section("Collect", topics: [.routines, .reading])
                section("Workspace", topics: [.dashboard, .recovery])
            } else {
                section(topics.count == 1 ? "1 match" : "\(topics.count) matches", topics: topics)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 9).padding(.bottom, 12)
    }

    private func section(_ title: String, topics: [FieldGuideTopic]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.mutedInk)
                .padding(.leading, 9).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            ForEach(topics) { topic in
                GuideRow(topic: topic, active: selection == topic) {
                    selection = topic
                    searching = false
                }.id(topic)
            }
        }.padding(.top, 13)
    }

    private func detail(_ topic: FieldGuideTopic) -> some View {
        let blocked = topic.unavailable(in: model)
        return VStack(alignment: .leading, spacing: 0) {
            Text(topic.title).font(.system(size: 20, weight: .semibold))
                .tracking(-0.4).accessibilityAddTraits(.isHeader)
                .padding(.bottom, 12)
            GuideExample(topic: topic, query: search)
                .frame(maxWidth: .infinity, minHeight: 104, maxHeight: 104)
                .panel(padding: 14).padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(topic.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 9) {
                        Text(String(index + 1)).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(topic.module.color).frame(width: 21, height: 21)
                            .background(topic.module.color.opacity(0.11), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).font(.system(size: 13.5, weight: .semibold))
                            Text(step.body).font(.system(size: 13)).foregroundStyle(.mutedInk)
                                .lineSpacing(1).fixedSize(horizontal: false, vertical: true)
                        }.padding(.top, 2)
                    }.accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 8)
            Divider()
            HStack(spacing: 8) {
                if let blocked {
                    InfoTag("\(blocked.title) is off", symbol: "power", color: .amber)
                } else {
                    Label("Examples stay in this guide", systemImage: "hand.raised")
                        .font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                Button {
                    topic.open(in: model)
                } label: {
                    HStack(spacing: 6) {
                        Text(blocked == nil ? topic.openTitle : "Open Modules")
                        Image(systemName: "arrow.up.right").imageScale(.small)
                    }
                }.buttonStyle(.borderedProminent)
            }.padding(.top, 13)
        }.padding(.horizontal, 19).padding(.vertical, 17)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func move(in topics: [FieldGuideTopic], by delta: Int) {
        guard let index = topics.firstIndex(of: selection) else { return }
        let target = index + delta
        if topics.indices.contains(target) { selection = topics[target] }
    }
}

private struct GuideRow: View {
    let topic: FieldGuideTopic
    let active: Bool
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: topic.symbol).frame(width: 17)
                    .foregroundStyle(active ? Color.brand : .mutedInk)
                Text(topic.name).font(.system(size: 13, weight: active ? .semibold : .regular))
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .foregroundStyle(active ? Color.brand : .ink)
            .background(active ? Color.brand.opacity(0.12) : hovered ? Color.mutedInk.opacity(0.08) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
