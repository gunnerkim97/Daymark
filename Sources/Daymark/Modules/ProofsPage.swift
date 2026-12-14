import SwiftUI
import DaymarkCore

struct ProofsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: UUID?
    @State private var pin: UUID?
    @State private var displayed: UUID?
    @State private var showImport = false
    @State private var previous: VisualProof?
    @State private var request: VisualProof?
    @State private var deleting: VisualProof?
    @State private var draft: Draft?

    private struct Draft: Identifiable {
        let id = UUID()
        let proof: VisualProof
        let region: ProofRegion
        var moving: VisualProof.Issue?
    }

    var body: some View {
        let list = model.items(VisualProof.self)
        let chosen = list.first { $0.id == selected } ?? list.first
        VStack(alignment: .leading, spacing: 13) {
            if let proof = chosen {
                ModuleToolbar {
                    Picker("Proof", selection: Binding(get: { proof.id }, set: { id in
                        selected = id
                        pin = nil
                        displayed = nil
                    })) {
                        ForEach(list) { row in Text(row.title).lineLimit(1).tag(row.id) }
                    }.labelsHidden().frame(maxWidth: 320, alignment: .leading)
                    Spacer(minLength: 4)
                    Button("Add revision…", systemImage: "plus.rectangle.on.rectangle") { show(previous: proof) }
                    Button("New proof…", systemImage: "plus") { show() }.buttonStyle(.borderedProminent)
                    Menu {
                        Button("Prepare review request…", systemImage: "text.alignleft") { request = proof }
                            .disabled(proof.count(.accepted) == proof.issues.count)
                        let size = ByteCountFormatter.string(fromByteCount: Int64(proof.storage), countStyle: .file)
                        Text("\(proof.versions.count) images, \(size)")
                        Divider()
                        Button("Delete proof…", systemImage: "trash", role: .destructive) { deleting = proof }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Proof options")
                }
                GeometryReader { frame in
                    let issue = proof.issues.first { $0.id == pin } ?? proof.firstIssue
                    let wide = frame.size.width >= 820
                    HStack(alignment: .top, spacing: 15) {
                        if wide {
                            queue(proof, chosen: issue).frame(width: min(295, frame.size.width * 0.28))
                        }
                        PageScroll {
                            VStack(alignment: .leading, spacing: 13) {
                                if !wide && !proof.issues.isEmpty { compactList(proof, chosen: issue) }
                                surface(proof, issue: issue, height: min(445, max(205, frame.size.height * 0.39)))
                                if let issue {
                                    ProofReview(proof: proof, issue: issue) { region in
                                        draft = Draft(proof: proof, region: region, moving: issue)
                                    }.id(issue.id)
                                } else { tips }
                            }.padding(.bottom, 18)
                        }.id(proof.id)
                    }
                }
            } else { welcome }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: model.pageVisit, initial: true) { _, visit in
                let route = visit.location
                selected = route.id
                if case .proofIssue(let id) = route.section { pin = id } else { pin = nil }
                displayed = nil
            }
            .sheet(isPresented: $showImport) {
                ProofImport(previous: previous) { id in
                    if selected != id { pin = nil }
                    selected = id
                    displayed = nil
                }
            }
            .sheet(item: $request) { proof in ProofBriefSheet(proof: proof, selection: pin ?? proof.firstIssue?.id) }
            .sheet(item: $draft) { value in
                ProofMarker(proof: value.proof, region: value.region, moving: value.moving) { id in pin = id; displayed = nil }
            }
            .confirmationDialog("Delete proof?", isPresented: Binding(get: { deleting != nil },
                set: { if !$0 { deleting = nil } }), presenting: deleting) { proof in
                    Button("Delete proof", role: .destructive) {
                        if model.write({ db in try ProofService(database: db).replace(proof, with: nil) }) {
                            selected = nil
                            pin = nil
                            displayed = nil
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { proof in
                    Text("Permanently remove “\(proof.title)”, its local images, issues and reviews? Linked tasks and source files will stay in place.")
                }
    }

    private func show(previous: VisualProof? = nil) {
        self.previous = previous
        showImport = true
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            Image(systemName: "viewfinder").font(.system(size: 37)).foregroundStyle(.iris)
            Text("Review a screenshot").font(.title3.weight(.semibold))
            Text("Pin a detail that needs work. When a revision arrives, compare the two areas and decide whether the change is ready.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(maxWidth: 350)
            Button("New proof…", systemImage: "plus") { show() }.buttonStyle(.borderedProminent)
        }.padding(.vertical, 52).frame(maxWidth: .infinity).panel()
    }

    private var tips: some View {
        Label("Drag over a detail on the current image, or use Add pin to enter pixel coordinates.", systemImage: "rectangle.dashed")
            .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func surface(_ proof: VisualProof, issue: VisualProof.Issue?, height: CGFloat) -> some View {
        let current = proof.current
        let view = proof.versions.first { $0.id == displayed } ?? current
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if proof.versions.count > 1 {
                    Picker("Displayed revision", selection: Binding(get: { view.id }, set: { displayed = $0 })) {
                        ForEach(proof.versions.reversed()) { item in Text(item.name).tag(item.id) }
                    }.labelsHidden().frame(maxWidth: 188, alignment: .leading)
                } else { Text(view.name).font(.headline).lineLimit(1) }
                if view.id == current.id {
                    InfoTag("Current", color: .good, dense: true)
                } else {
                    Button("Back to current") { displayed = nil }.controlSize(.small)
                }
                Spacer()
                Button("Add pin", systemImage: "plus.viewfinder") {
                    let width = max(1, current.width / 4), height = max(1, current.height / 4)
                    draft = Draft(proof: proof, region: .init(x: (current.width - width) / 2, y: (current.height - height) / 2,
                                                              width: width, height: height))
                }.disabled(view.id != current.id)
            }
            ProofBoard(proof: proof, issue: issue, version: view, select: { pin = $0 }) {
                draft = Draft(proof: proof, region: $0)
            }.frame(height: height)
            if view.id == current.id {
                ProofVariantTags(proof: proof)
            } else {
                Text("Viewing history. The review below applies to the current revision.")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
        }.panel(padding: 13)
    }

    private func compactList(_ proof: VisualProof, chosen: VisualProof.Issue?) -> some View {
        HStack {
            Text("Issues").font(.headline)
            Picker("Issue", selection: Binding(get: { chosen?.id ?? proof.id }, set: { id in pin = id; displayed = nil })) {
                ForEach(proof.issues) { item in Text("\(proof.ordinal(item)). \(item.title)").tag(item.id) }
            }.labelsHidden()
            if let chosen {
                let state = chosen.state(at: proof.current)
                InfoTag(state.title, symbol: state.glyph, color: state.color)
            }
        }
    }

    private func queue(_ proof: VisualProof, chosen: VisualProof.Issue?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Issues").font(.headline)
                Spacer()
                Text("\(proof.count(.accepted)) of \(proof.issues.count) accepted").foregroundStyle(.mutedInk).font(.callout)
            }.padding(.horizontal, 3)
            if proof.issues.isEmpty {
                Text("Your numbered pins will appear here.").foregroundStyle(.mutedInk).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading).panel()
            }
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(proof.issues) { issue in
                        let selected = chosen?.id == issue.id
                        let state = issue.state(at: proof.current)
                        Button { pin = issue.id; displayed = nil } label: {
                            VStack(alignment: .leading, spacing: 9) {
                                HStack(alignment: .top, spacing: 9) {
                                    ProofNumber(number: proof.ordinal(issue), state: state)
                                    Text(issue.title).font(.headline).lineLimit(2).padding(.top, 3)
                                    Spacer(minLength: 0)
                                }
                                HStack {
                                    InfoTag(state.title, symbol: state.glyph, color: state.color, dense: true)
                                    if issue.taskID != nil && model.enabled(.tasks) {
                                        InfoTag("Task", symbol: "link", color: .brand, dense: true)
                                    }
                                }
                            }.padding(12)
                                .background(selected ? Color.brand.opacity(0.06) : Color.paper, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.brand.opacity(0.65) : Color.line))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).multilineTextAlignment(.leading).help(issue.title)
                    }
                }.padding(2)
            }
        }
    }
}
