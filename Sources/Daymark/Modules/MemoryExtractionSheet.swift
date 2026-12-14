import SwiftUI
import DaymarkCore

struct MemoryExtractionSheet: View {
    let fact: MemoryFact
    let didSave: () -> Void
    @StateObject private var flow = MemoryExtractionFlow()

    var body: some View {
        MemoryExtractionContent(fact: fact, flow: flow, didSave: didSave)
    }
}

struct MemoryExtractionContent: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let fact: MemoryFact
    @ObservedObject var flow: MemoryExtractionFlow
    let didSave: () -> Void

    private var profiles: [AgentProfile] {
        guard model.enabled(.agents) else { return [] }
        return model.items(AgentProfile.self).filter { $0.provider != .external }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    private var profile: AgentProfile? { profiles.first { $0.id == flow.profileID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            Divider()
            Group {
                if flow.rechecking {
                    ProgressView("Checking access")
                } else {
                    content
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if flow.stage == .suggestions, flow.review?.categoryConflict(keeping: flow.kept) == true {
                Label("These sources describe the same link. Edit their categories to match or keep just one.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 19).padding(.vertical, 8)
            } else if let message = flow.problem {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 19).padding(.vertical, 8)
            }
            Divider()
            HStack(spacing: 10) { actions }.disabled(flow.rechecking)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 18).padding(.vertical, 13)
        }.frame(width: 514, height: 456).background(.canvas)
            .interactiveDismissDisabled(flow.sending)
            .onAppear { flow.start(database: model.db.url, fact: fact) }
            .onDisappear { flow.stop() }
            .onChange(of: model.revision) { flow.changed() }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            if flow.canGoBack && flow.stage != .sources {
                IconButton("Back", "chevron.left") { flow.back() }.disabled(flow.busy)
            }
            Text(flow.stage.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 5)
            if flow.busy && !flow.sending { ProgressView().controlSize(.small) }
            if !flow.sending {
                switch flow.stage {
                case .passages, .sources, .related: InfoTag("On this Mac", symbol: "lock", color: .tide)
                case .suggestions:
                    if let count = flow.review?.rows.count, count > 1 {
                        resultPager(count)
                    }
                    InfoTag("Unverified", symbol: "questionmark.circle", color: .amber)
                case .edit: InfoTag("Unverified", symbol: "questionmark.circle", color: .amber)
                default: EmptyView()
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.mutedInk)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close").accessibilityLabel("Close")
            }
        }.padding(.horizontal, 19).frame(height: 50)
    }

    private func resultPager(_ count: Int) -> some View {
        HStack(spacing: 6) {
            Button("Previous suggestion", systemImage: "chevron.left") { flow.position -= 1 }
                .disabled(flow.position == 0).help("Previous suggestion").keyboardShortcut("[", modifiers: .command)
            Text("\(flow.position + 1) of \(count)").monospacedDigit().font(.callout)
                .accessibilityLabel("Suggestion \(flow.position + 1) of \(count)")
            Button("Next suggestion", systemImage: "chevron.right") { flow.position += 1 }
                .disabled(flow.position + 1 >= count).help("Next suggestion").keyboardShortcut("]", modifiers: .command)
        }.labelStyle(.iconOnly).disabled(flow.busy)
    }

    @ViewBuilder private var content: some View {
        switch flow.stage {
        case .passages:
            if profiles.isEmpty {
                VStack(spacing: 12) {
                    EmptyPanel("Connect a model in Agents", symbol: "rectangle.connected.to.line.below",
                               message: "Choose a local server, a cloud provider or a signed-in coding tool in Connections. Nothing has been sent.")
                    if model.enabled(.agents) {
                        Button("Open connections") {
                            dismiss()
                            model.go(.agents, section: .connections)
                        }
                    }
                }
            } else { MemoryExtractionPicker(flow: flow) }
        case .sources:
            MemoryExtractionPicker(flow: flow)
        case .related:
            MemoryExtractionRelatedList(flow: flow)
        case .preview:
            if let request = flow.request { MemoryExtractionPreview(request: request) }
        case .waiting:
            VStack(spacing: 14) {
                ProgressView()
                Text(flow.request?.profile.name ?? "Waiting for a reply").font(.headline)
                Text("You can stop waiting. The provider may already have received the selected passages.")
                    .font(.callout).foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(width: 300)
            }
        case .suggestions:
            if let review = flow.review { MemoryExtractionResults(flow: flow, review: review) }
        case .edit:
            if let item = flow.edit {
                // A text field can read its binding while the editor is
                // disappearing. Never force unwrap a cleared selection.
                MemoryExtractionEdit(item: Binding(get: { flow.edit ?? item }, set: { next in
                    if flow.stage == .edit, flow.edit?.id == next.id { flow.edit = next }
                }))
            }
        case .saving:
            ProgressView("Saving for review")
        case .unavailable:
            EmptyPanel("Open a current source", symbol: "lock", message: "This sheet no longer has access to the material it was displaying.")
        }
    }

    @ViewBuilder private var actions: some View {
        switch flow.stage {
        case .passages:
            if !profiles.isEmpty {
                Picker("Connection", selection: $flow.profileID) {
                    Text("Choose a connection").tag(nil as UUID?)
                    ForEach(profiles) { profile in
                        Text(verbatim: profile.name).tag(Optional(profile.id))
                    }
                }.labelsHidden().frame(maxWidth: 245, alignment: .leading)
                Spacer(minLength: 4)
                Button("Preview request") { if let profile { flow.preview(profile) } }
                    .disabled(profile == nil || flow.selected.isEmpty || flow.busy)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else { close }
        case .sources:
            Text("Only sources in the same project scope appear.").font(.callout).foregroundStyle(.mutedInk)
            Spacer()
            if flow.canGoBack { Button("Back") { flow.back() } }
            else { close }
        case .related:
            Text("\(flow.selected.count) of \(MemoryExtraction.passageLimit) selected")
                .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
            Spacer()
            Button("Review selections") {
                flow.back()
                flow.onlySelected = true
            }.disabled(flow.selected.isEmpty || flow.busy || !flow.canGoBack)
        case .preview:
            Toggle("Allow this request once", isOn: $flow.approved).toggleStyle(.checkbox)
            Spacer()
            Button("Send request") { flow.send() }.buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!flow.approved || flow.busy || model.isPreview)
        case .waiting:
            Button("Stop waiting") { flow.cancelRequest() }.keyboardShortcut(.cancelAction)
        case .suggestions:
            if let review = flow.review, !review.rows.isEmpty {
                Text("\(flow.kept.count) selected").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                Spacer()
                Button("Discard") { dismiss() }
                Button("Save for review") {
                    flow.save {
                        model.reload()
                        dismiss()
                        didSave()
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled(flow.kept.isEmpty || flow.busy || review.categoryConflict(keeping: flow.kept))
            } else { close }
        case .edit:
            Button("Cancel edit") { flow.back() }.disabled(flow.busy)
            Spacer()
            Button("Check changes") { flow.finishEditing() }
                .buttonStyle(.borderedProminent)
                .disabled(flow.busy || flow.edit.map { MemoryExtraction.issue($0) != nil } != false)
        case .saving: Text("Checking current versions").font(.callout).foregroundStyle(.mutedInk)
        case .unavailable: close
        }
    }

    private var close: some View { Button("Done") { dismiss() } }
}
