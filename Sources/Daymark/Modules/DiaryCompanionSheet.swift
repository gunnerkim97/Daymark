import SwiftUI
import DaymarkCore

struct DiaryCompanionSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var book: DiaryNotebook
    let timeline: DiaryTimeline
    var inserted: () -> Void
    @StateObject private var writer = DiaryWriter()
    @State private var raw = false
    @State private var showMaterial = false
    #if DEBUG
    var previewName: String?
    #endif

    private var profiles: [AgentProfile] {
        guard model.enabled(.agents) else { return [] }
        return model.items(AgentProfile.self).filter { $0.provider != .external }
    }

    private var profile: AgentProfile? { profiles.first { $0.id == writer.profileID } }

    private var title: String {
        switch writer.stage {
        case .choose: return "Choose a starting point"
        case .model: return "Choose a model"
        case .pending: return "Waiting for suggestions"
        case .preview: return "Preview the request"
        case .suggestions: return writer.submission == nil ? "Writing prompts" : "Suggested lines"
        case .edit: return "Make it yours"
        case .sampleResult: return "Example diary draft"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if writer.stage != .choose && writer.stage != .pending {
                    IconButton("Back", "chevron.left") { raw = false; showMaterial = false; writer.back() }
                }
                Text(title).font(.title2.bold()).lineLimit(1)
                Spacer()
                if writer.sample {
                    InfoTag("Offline example", symbol: "book", color: .diaryInk)
                } else {
                    Text(book.key).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
            Group {
                switch writer.stage {
                case .choose: choose
                case .model: destination
                case .preview: if let request = writer.submission { preview(request) }
                case .pending: pending
                case .suggestions: ideas
                case .edit: review
                case .sampleResult: sample
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let issue = writer.issue {
                Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3).help(issue)
            }
            Divider()
            controls
        }
        .padding(20).frame(width: 550, height: 484).interactiveDismissDisabled(writer.stage == .pending)
        .onAppear {
            let current = Set(timeline.all.map(\.link.fingerprint))
            writer.start(book.key, selected: book.selected.filter { current.contains($0.link.fingerprint) })
            #if DEBUG
            if let previewName, model.isPreview {
                DiaryFixture.prepare(writer, preview: previewName, in: model)
            }
            #endif
        }
        .onDisappear { writer.cancel(in: model) }
        .onChange(of: writer.choices) {
            if !writer.sample { book.selected = writer.choices }
        }
        .onChange(of: model.prefs.disabled) {
            writer.cancel(in: model)
            dismiss()
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Select the material for your prompts. Leave everything unchecked for a general prompt on this Mac.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            HStack {
                InfoTag("\(writer.choices.count) of 10 selected", symbol: "checkmark.square", color: .tide)
                if !writer.choices.isEmpty {
                    Button("Clear") { writer.choices.removeAll() }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                Spacer()
                Button("Try an example") { writer.example() }
                    .help("Explore an invented day with a built-in reply. No model runs or entry changes.")
            }
            if timeline.all.isEmpty {
                EmptyPanel("Start with a question", symbol: "text.bubble",
                           message: "You can write on a quiet day too. Choose Local prompts for three starting points.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        group("Happened", timeline.happened)
                        group("Planned", timeline.planned)
                        group("Looking back", timeline.earlier)
                    }.padding(2)
                }
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ items: [DiaryMoment]) -> some View {
        if !items.isEmpty {
            Text(title).font(.headline).padding(.top, 5)
            ForEach(items) { item in
                let number = writer.choices.firstIndex(where: { $0.link == item.link })
                Button { writer.toggle(item) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        if let number {
                            Text("\(number + 1)").monospacedDigit().fontWeight(.semibold)
                                .frame(width: 23, height: 23).foregroundStyle(.paper)
                                .background(.brand, in: Circle())
                        } else {
                            Image(systemName: "circle").font(.title3).foregroundStyle(.mutedInk).frame(width: 23, height: 23)
                        }
                        DiarySourceLabel(value: item, showDate: item.dayKey != book.key, full: true)
                        Spacer(minLength: 0)
                    }.padding(10).background(number == nil ? Color.canvas : Color.brand.opacity(0.08),
                                             in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(number.map { "Selection \($0 + 1)" } ?? "Available")
            }
        }
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 16) {
            if profiles.isEmpty {
                EmptyPanel("Connect an assistant", symbol: "bubble.left.and.bubble.right",
                           message: "Choose a local server, an API or a signed-in coding tool in Agents.")
                    .frame(maxWidth: .infinity, maxHeight: 140)
                if model.enabled(.agents) {
                    Button("Open Connections") {
                        dismiss()
                        model.go(.agents, section: .connections)
                    }.frame(maxWidth: .infinity)
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
                    GridRow {
                        Text("Connection").foregroundStyle(.mutedInk)
                        Picker("Connection", selection: $writer.profileID) {
                            Text("Choose a connection").tag(Optional<UUID>.none)
                            ForEach(profiles) { value in
                                Text(verbatim: value.name).tag(Optional(value.id))
                            }
                        }.labelsHidden()
                    }
                    GridRow {
                        Text("Suggest").foregroundStyle(.mutedInk)
                        Picker("Suggest", selection: $writer.style) {
                            ForEach(DiaryStyle.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                    GridRow {
                        Text("Language").foregroundStyle(.mutedInk)
                        Picker("Language", selection: $writer.language) {
                            ForEach(DiaryLanguage.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                }.padding(.top, 6)
                if let profile { DiaryDestination(profile: profile) }
                ScrollView {
                    Text("Only selected moments and the displayed instructions enter the request. Daymark records the status, connection, model and reported usage in Agents. The message and reply stay out of that history.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func preview(_ request: DiarySubmission) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if writer.sample {
                Text("This uses two invented tasks. No model will run.")
                    .foregroundStyle(.mutedInk)
            } else {
                DiaryDestination(profile: request.profile)
            }
            Picker("Review material", selection: $showMaterial) {
                Text("Full message").tag(false)
                Text("Selected records (\(request.sources.count))").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if showMaterial {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(request.sources.enumerated()), id: \.element.id) { index, source in
                            HStack(alignment: .top, spacing: 12) {
                                Text("[\(index + 1)]").monospacedDigit().fontWeight(.medium).foregroundStyle(.mutedInk)
                                DiarySourceLabel(value: source, showDate: true, full: true)
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 10)
                        }
                    }.padding(1)
                }
            } else {
                ScrollView {
                    Text(verbatim: request.message).font(.system(size: 12, design: .monospaced)).lineSpacing(2)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(11)
                }.scrollIndicators(.visible).background(.paper, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.line).allowsHitTesting(false))
            }
            if !writer.sample {
                let note = request.profile.provider.isCLI
                    ? "The coding tool can add context and retain the message. Account charges or limits may apply."
                    : "The provider may retain this material and charge for the request. Local servers can also forward requests."
                Text(note).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Toggle("Send this message once to the connection shown", isOn: $writer.acknowledged)
                    .toggleStyle(.checkbox)
            }
        }
    }

    private var pending: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.regular)
            if let profile = writer.submission?.profile {
                Text(verbatim: profile.name).font(.headline).lineLimit(2)
                Text(verbatim: profile.modelLabel).foregroundStyle(.mutedInk).lineLimit(2)
            }
            Text("You can cancel, but the provider may already have received your request.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(maxWidth: 330)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: 10) {
            if writer.submission == nil {
                Label("Created on this Mac without a model", systemImage: "desktopcomputer")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else {
                HStack {
                    Text("Compare each line to its sources before using it.").foregroundStyle(.mutedInk)
                    Spacer()
                    Button(raw ? "Suggestions" : "View reply") { raw.toggle() }.fixedSize()
                }
            }
            ScrollView {
                if raw {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Showing up to 24,000 characters.").font(.callout).foregroundStyle(.mutedInk)
                        Text(verbatim: writer.rawReply).textSelection(.enabled).lineSpacing(3)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(writer.suggestions) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(verbatim: item.words).font(.system(size: 16, design: .serif))
                                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                                HStack {
                                    if item.warning {
                                        InfoTag("Check the reply", symbol: "exclamationmark.triangle", color: .amber)
                                    } else if !item.references.isEmpty {
                                        ForEach(item.references.prefix(3), id: \.self) { index in
                                            InfoTag("Source \(index)", color: .tide, dense: true)
                                        }
                                    }
                                    Spacer()
                                    Button("Review") { writer.edit(item) }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                        }
                    }.padding(2)
                }
            }
            if !writer.rawReply.isEmpty {
                Text(writer.sample ? "This example stays in this sheet and leaves your diary unchanged." :
                         "Suggestions stay in this sheet until you add them to a draft. The list shows up to eight lines.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Edit the wording before adding it below your writing.").foregroundStyle(.mutedInk)
            TextEditor(text: $writer.editing).font(.system(size: 16, design: .serif)).lineSpacing(3)
                .scrollContentBackground(.hidden).padding(9).background(.paper, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line).allowsHitTesting(false))
                .accessibilityLabel("Suggested paragraph").frame(minHeight: 92, maxHeight: 126)
            if writer.chosen?.warning == true {
                Text("The reply was shortened or its source labels did not match. Check the wording carefully.")
                    .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(writer.evidence) { source in
                        DiarySourceLabel(value: source, showDate: true, full: true)
                            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
                    }
                }.padding(1)
            }
            if writer.submission != nil && !writer.sample {
                Toggle("I checked the wording and dates", isOn: $writer.acknowledged).toggleStyle(.checkbox)
            }
        }
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: writer.editing).font(.system(size: 17, design: .serif)).lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading).panel()
            Text("This example stays in the window. Your diary is unchanged.")
                .foregroundStyle(.mutedInk)
        }
    }

    private var controls: some View {
        HStack {
            if writer.stage == .pending {
                Button("Cancel request") { writer.cancel(in: model) }.keyboardShortcut(.cancelAction)
            } else {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Spacer()
            switch writer.stage {
            case .choose:
                Button("Local prompts") { writer.local() }
                if model.enabled(.agents) {
                    Button("Ask a model…") { writer.stage = .model; writer.issue = nil }
                        .buttonStyle(.borderedProminent).disabled(writer.choices.isEmpty)
                }
            case .model:
                Button("Preview request") { writer.preview(profile) }.buttonStyle(.borderedProminent).disabled(profile == nil)
            case .preview:
                if writer.sample {
                    Button("Use example reply") { writer.exampleResponse() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Send request") { writer.suggest(in: model) }.buttonStyle(.borderedProminent)
                        .disabled(!writer.acknowledged || model.isPreview || !model.enabled(.agents))
                }
            case .edit:
                Button(writer.sample ? "Preview example" : "Add to draft") {
                    if writer.sample { writer.stage = .sampleResult }
                    else {
                        do {
                            try book.append(writer.editing, moments: writer.evidence, in: model)
                            inserted()
                            dismiss()
                        } catch { writer.issue = error.localizedDescription }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(writer.editing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          (!writer.sample && writer.submission != nil && !writer.acknowledged))
            default: EmptyView()
            }
        }
    }
}

private struct DiaryDestination: View {
    let profile: AgentProfile
    @State private var details = false
    var body: some View {
        let location = profile.provider.isCLI ? profile.destination : profile.endpoint
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                InfoTag(profile.provider.label, color: .iris)
                Text(verbatim: profile.name).lineLimit(1).fontWeight(.medium).help(profile.name)
                Spacer(minLength: 4)
                Button("Details") { details = true }
                    .buttonStyle(.plain).foregroundStyle(.brand).fixedSize().font(.callout)
                    .popover(isPresented: $details) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Connection").font(.headline)
                                Text(verbatim: profile.name)
                                Text("Model").font(.headline)
                                Text(verbatim: profile.modelLabel)
                                Text("Destination").font(.headline)
                                Text(verbatim: location)
                            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(14)
                        }.frame(width: 344, height: 236)
                    }
            }
            HStack {
                Text("Model").foregroundStyle(.mutedInk).frame(width: 51, alignment: .leading)
                Text(verbatim: profile.modelLabel).lineLimit(1).help(profile.modelLabel)
            }.font(.callout)
            HStack {
                Text(profile.provider.isCLI ? "Client" : "Server").foregroundStyle(.mutedInk).frame(width: 51, alignment: .leading)
                Text(verbatim: location).lineLimit(1).help(location)
            }.font(.callout)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
    }
}
