import DaymarkCore
import SwiftUI

struct WorkshopEditor: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: WorkshopSession
    let close: () -> Void
    let finished: (UUID) -> Void
    @State private var confirming = false

    var body: some View {
        Group {
            if session.revision == model.revision && model.workshopAvailable {
                content
                    .task(id: session.request) { await session.build(model) }
                    .sheet(isPresented: $confirming) {
                        if let review = session.review {
                            WorkshopConfirmation(review: review, saved: session.saved == session.recipe,
                                                 cancel: { confirming = false }, approve: approve)
                        }
                    }
            } else {
                VStack(spacing: 16) {
                    EmptyPanel("Your workspace changed", symbol: "arrow.clockwise",
                               message: "Rebuild to use the latest notes and tasks. One-time edits and exclusions will reset.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Recipes", action: close)
                        Button("Rebuild preview") { session.refresh(model) }.buttonStyle(.borderedProminent)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.onChange(of: model.revision) { _, revision in
            confirming = false
            if revision != session.revision { session.clearPreview() }
        }
    }

    private var content: some View {
        GeometryReader { area in
            let wide = area.size.width >= 810 && area.size.height >= 454
            VStack(alignment: .leading, spacing: 12) {
                ModuleToolbar {
                    IconButton("Back to recipes", "chevron.left", action: close)
                    TextField("Recipe name", text: $session.recipe.name)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Recipe name")
                    Button(session.saved == session.recipe ? "Saved" : "Save recipe") { session.save(model) }
                        .help("Save rules only. Task edits belong to this run.")
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(session.saved == session.recipe || (try? session.recipe.validate()) == nil)
                    if let next = session.stage.next {
                        Button("Next", systemImage: "arrow.right") { session.stage = session.stage.next ?? .review }
                            .buttonStyle(.borderedProminent).help("Continue to \(next.title)")
                            .keyboardShortcut(.return, modifiers: [.command])
                    } else {
                        let n = session.review?.selected.count ?? 0
                        Button(n == 0 ? "Create tasks…" : "Create \(n)…") { confirming = true }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: [.command])
                            .disabled(session.working || !(1...WorkshopPlan.approvalLimit).contains(n))
                            .accessibilityLabel("Review creation of \(n) tasks")
                    }
                }
                if !wide { WorkshopFlow(session: session, vertical: false) }
                HStack(alignment: .top, spacing: 16) {
                    if wide { WorkshopFlow(session: session, vertical: true).frame(width: 207) }
                    PageScroll {
                        VStack(alignment: .leading, spacing: 13) {
                            if let issue = session.issue {
                                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                            }
                            if let catalog = session.catalog {
                                switch session.stage {
                                case .notes: WorkshopNotes(session: session, catalog: catalog)
                                case .actions: WorkshopActions(session: session)
                                case .route: WorkshopRoutes(session: session, catalog: catalog)
                                case .review:
                                    if let plan = session.plan {
                                        WorkshopReviewPanel(session: session, plan: plan)
                                    }
                                }
                            }
                            if session.working && (session.catalog == nil || session.stage == .review) {
                                ProgressView("Reading local notes…").frame(maxWidth: .infinity, minHeight: 180)
                            }
                        }.padding(.bottom, 16)
                    }.id(session.stage)
                }
            }
        }
    }

    private func approve(_ selected: Set<String>) {
        confirming = false
        do { finished(try session.approve(in: model, selected: selected).id) }
        catch { model.report(error) }
    }
}

private struct WorkshopFlow: View {
    @ObservedObject var session: WorkshopSession
    let vertical: Bool

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(WorkshopStage.allCases) { stage in
                if vertical && stage != .notes {
                    HStack(spacing: 0) {
                        Rectangle().fill(.line).frame(width: 2, height: 47).padding(.leading, 24)
                            .frame(height: 15)
                        Spacer()
                    }.accessibilityHidden(true).allowsHitTesting(false)
                }
                step(stage)
            }
        }.panel(padding: vertical ? 11 : 5)
    }

    private func step(_ stage: WorkshopStage) -> some View {
        let active = session.stage == stage
        return Button { session.stage = stage } label: {
            HStack(spacing: vertical ? 10 : 6) {
                Image(systemName: stage.symbol).font(.system(size: vertical ? 15 : 13, weight: .medium))
                    .foregroundStyle(stage.color)
                    .frame(width: vertical ? 32 : 17, height: vertical ? 32 : 19)
                    .background(stage.color.opacity(vertical ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 5) {
                    Text(stage.title).font(.system(size: 13, weight: active ? .semibold : .medium))
                    if vertical {
                        Text(detail(stage)).font(.callout.monospacedDigit()).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }
                if vertical {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk)
                        .opacity(active ? 1 : 0)
                }
            }.frame(maxWidth: .infinity, minHeight: vertical ? 65 : 32)
                .padding(.horizontal, vertical ? 9 : 0)
                .background(active ? stage.color.opacity(0.095) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? stage.color.opacity(0.36) : .clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help("Step \(stage.rawValue + 1) of 4. \(stage.title). \(detail(stage))")
            .accessibilityValue(detail(stage))
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func detail(_ stage: WorkshopStage) -> String {
        switch stage {
        case .notes:
            let n = session.selectedNotes.count
            return n == 1 ? "1 note" : "\(n) notes"
        case .actions:
            guard let n = session.plan?.proposals.count else { return "Find actions" }
            return n == 1 ? "1 action" : "\(n) actions"
        case .route:
            let n = session.recipe.branches.count
            return n == 0 ? "One destination" : n == 1 ? "1 tag rule" : "\(n) tag rules"
        case .review:
            guard let n = session.review?.selected.count else { return "Check tasks" }
            return n == 1 ? "1 selected" : "\(n) selected"
        }
    }
}

struct WorkshopConfirmation: View {
    let review: WorkshopReview
    let saved: Bool
    let cancel: () -> Void
    let approve: (Set<String>) -> Void

    var body: some View {
        let tasks = review.selected
        let linked = tasks.filter { $0.proposal.actionID != nil }.count
        VStack(alignment: .leading, spacing: 15) {
            Text(tasks.count == 1 ? "Create 1 task?" : "Create \(tasks.count) tasks?")
                .font(.system(size: 19, weight: .semibold))
            Text("Save these tasks without scheduling them. Their titles and any owners, deadlines or tags shown in Review will become part of Tasks.")
                .fixedSize(horizontal: false, vertical: true)
            if linked > 0 {
                Label(linked == 1 ? "Link 1 action in its meeting note." : "Link \(linked) actions in their meeting notes.",
                      systemImage: "link").foregroundStyle(.tide)
            }
            if !saved {
                Label("The recipe itself won’t be saved.", systemImage: "info.circle").foregroundStyle(.mutedInk)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(tasks) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.output.title).lineLimit(2).help(row.output.title)
                            Spacer(minLength: 10)
                            Text(Display.minutes(row.output.destination.minutes))
                                .monospacedDigit().foregroundStyle(.mutedInk)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(height: min(172, CGFloat(tasks.count) * 39)).panel(padding: 12)
            HStack {
                Text(Display.minutes(review.minutes)).monospacedDigit().foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Create in Tasks") { approve(Set(tasks.map(\.id))) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(23).frame(width: 470)
    }
}
