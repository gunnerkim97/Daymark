import SwiftUI
import DaymarkCore

struct DraftPreview: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: PrivateDraftSession
    let exchange: DraftExchange
    @State private var showOriginal = false
    private var submission: DraftExchange.Submission? { session.submission }
    private var profiles: [AgentProfile] {
        guard model.enabled(.agents), !session.example else { return [] }
        return model.items(AgentProfile.self).filter { !$0.provider.isCLI && $0.provider != .external }
    }
    private var stale: Bool {
        guard let submission else { return false }
        return !profiles.contains(submission.profile)
    }

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 785
            VStack(alignment: .leading, spacing: 12) {
                options(narrow)
                HStack(alignment: .top, spacing: 15) {
                    if (!narrow || showOriginal), let document = session.document {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Original").font(.system(size: 15, weight: .semibold))
                                Spacer()
                                InfoTag("Local", symbol: "lock", color: .tide)
                            }
                            Divider()
                            PrivateDraftEditor(text: .constant(document.source), label: "Original text", editable: false,
                                               masks: document.ranges)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }.panel().frame(width: narrow ? nil : proxy.size.width * 0.36)
                    }
                    if !narrow || !showOriginal { request }
                }
                if narrow && showOriginal {
                    Button("Show request", systemImage: "arrow.right") { showOriginal = false }
                } else {
                    Text(disclosure).foregroundStyle(stale ? Color.coral : .mutedInk).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Toggle("I checked the complete request", isOn: $session.checkedMessage)
                            .toggleStyle(.checkbox).disabled(stale)
                        Spacer(minLength: 5)
                        Button(actionName, systemImage: actionSymbol) { session.proceed(in: model) }
                            .buttonStyle(.borderedProminent).fixedSize()
                            .disabled(!session.checkedMessage || stale)
                    }.frame(minHeight: 30)
                }
            }
        }
    }

    private func options(_ compact: Bool) -> some View {
        HStack(spacing: 10) {
            if session.example {
                InfoTag("More courteous", symbol: "pencil", color: .brand)
                if compact { InfoTag("Offline example", color: .iris) }
            } else {
                Picker("Edit", selection: Binding(get: { session.edit }, set: { edit in
                    session.preview(edit, destination: submission?.profile)
                })) {
                    ForEach(PrivateDraft.Edit.allCases, id: \.self) { edit in Text(edit.label).tag(edit) }
                }.labelsHidden().fixedSize()
                Menu {
                    Button("Manual copy", systemImage: "doc.on.doc") { session.preview() }
                    if !profiles.isEmpty {
                        Section("HTTP connections") {
                            ForEach(profiles) { profile in
                                Button(profile.name, systemImage: profile.provider.isLocal ? "desktopcomputer" : "cloud") {
                                    session.preview(destination: profile)
                                }
                            }
                        }
                    }
                    if model.enabled(.agents) {
                        Divider()
                        Button("Manage connections…", systemImage: "gearshape") {
                            model.go(.agents, section: .connections)
                        }
                    }
                } label: {
                    Label(submission?.profile.name ?? "Manual copy", systemImage: submission == nil ? "doc.on.doc" : "network")
                        .lineLimit(1).truncationMode(.middle)
                }.frame(minWidth: 125, maxWidth: 245, alignment: .leading).help("Choose an HTTP connection or copy the request yourself")
            }
            Spacer(minLength: 0)
            if compact {
                Button(showOriginal ? "Request" : "Original", systemImage: "rectangle.split.2x1") { showOriginal.toggle() }
                    .fixedSize()
            } else if !session.example {
                InfoTag("Fresh request", symbol: "square.and.pencil", color: .mutedInk)
            }
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Complete request").font(.system(size: 15, weight: .semibold))
                Spacer()
                InfoTag("\(exchange.tokens.count) protected", symbol: "shield", color: .tide)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if let submission {
                        VStack(alignment: .leading, spacing: 5) {
                            InfoTag(submission.profile.provider.label, color: .tide, dense: true)
                            Text(verbatim: submission.profile.modelLabel).fontWeight(.medium)
                            Text(verbatim: submission.endpoint.absoluteString)
                                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.mutedInk)
                        }.fixedSize(horizontal: false, vertical: true)
                        Divider()
                    }
                    Text(message).font(.system(size: 13, design: .monospaced))
                        .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 7)
            }.id(exchange.tokens.first)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
    }

    /// Color the literal wire markers. No abbreviated tokens or removed
    /// instructions in the outgoing request.
    private var message: AttributedString {
        var value = AttributedString("")
        var rest = exchange.message[...]
        while let start = rest.firstIndex(of: "⟦"), let end = rest[start...].firstIndex(of: "⟧") {
            value += AttributedString(String(rest[..<start]))
            var marker = AttributedString(String(rest[start...end]))
            marker.foregroundColor = .tide
            marker.backgroundColor = Color.tide.opacity(0.09)
            value += marker
            rest = rest[rest.index(after: end)...]
        }
        value += AttributedString(String(rest))
        return value
    }

    private var actionName: String {
        if session.example { return "Use example reply" }
        return submission == nil ? "Copy request" : "Send request"
    }
    private var actionSymbol: String {
        if session.example { return "play.circle" }
        return submission == nil ? "doc.on.doc" : "paperplane"
    }
    private var disclosure: String {
        if stale { return "This connection changed or was removed. Choose a destination again." }
        if session.example { return "This example uses a built-in response. Nothing leaves this window." }
        if submission == nil {
            return "Unmarked text can identify people. Clipboard managers may keep a copy. Use a fresh chat, then paste its reply here."
        }
        return "Unmarked text can identify people. Agents, tools and full backups retain access to this masked request and reply. Servers may forward requests. Charges may apply."
    }
}
