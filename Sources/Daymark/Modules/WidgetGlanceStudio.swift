import DaymarkCore
import SwiftUI

extension WidgetGlance {
    @ViewBuilder var studio: some View {
        switch item.module {
        case .canvas:
            if let board = model.preferredCanvas(model.items(CanvasBoard.self)) {
                GlanceRecord(board.title, detail: board.cards.count == 1 ? "1 card" : "\(board.cards.count) cards",
                             symbol: "square.stack", color: item.color) { model.go(.canvas, id: board.id) }
            } else { prompt("Start a canvas") }
        case .proposals:
            let queue = ChangeProposal.sorted(model.items(ChangeProposal.self).filter { $0.state == .pending })
            if queue.isEmpty { prompt("Review proposals") }
            else {
                GlanceLabel("Pending", value: queue.count.formatted(), symbol: "doc.text.magnifyingglass",
                            color: item.color) { model.go(.proposals) }
            }
        case .proofs: proofs
        case .tables:
            let books = model.items(TableWorkbook.self)
            if let book = books.first(where: { !$0.findings.isEmpty }), let finding = book.findings.first {
                Button { model.go(.tables, id: book.id, section: .tableFinding(finding.id, finding.group)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(finding.title).fontWeight(.semibold).lineLimit(1)
                        HStack(spacing: 8) {
                            InfoTag(finding.query.statistic.title, color: .tide, dense: true)
                            Spacer(minLength: 0)
                            Text(finding.total).font(.system(size: 18, weight: .semibold)).limitTableNumber()
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(finding.query.title)
            } else { prompt(books.isEmpty ? "Explore a CSV" : "Pin a finding") }
        case .rehearsal:
            RehearsalSnapshot { index in
                if index.rows.isEmpty { prompt("New card", section: .rehearsalNew) }
                else {
                    GlanceLabel("Cards due", value: index.cards(.due).count.formatted(), symbol: "rectangle.stack",
                                color: item.color) { model.go(.rehearsal, section: .rehearsalScope(.due)) }
                }
            }
        case .desks:
            if let desk = model.recentDesks.first {
                GlanceRecord(desk.title, detail: "Review before opening", symbol: "macwindow", color: item.color) {
                    model.go(.desks, id: desk.id)
                }
            } else { prompt("New desk", section: .deskNew) }
        case .show: show
        case .questions:
            if !model.enabled(.agents) {
                Button("Open Settings") { model.go(.settings, section: .modules) }
            } else if model.questionIndex.byID.isEmpty {
                prompt("How questions work", section: .questionGuide)
            } else {
                HStack(spacing: 9) {
                    GlanceCount("Open", model.questionIndex.waiting.count, color: .amber) {
                        model.go(.questions, section: .questions(.waiting))
                    }
                    GlanceCount("Replied", model.questionIndex.outbox.count, color: .brand) {
                        model.go(.questions, section: .questions(.outbox))
                    }
                }
            }
        case .drafts:
            DraftGlance(session: model.privateDraft) { model.go(.drafts) }
        case .listening:
            let recordings = model.items(ListeningRecording.self)
            if let recording = recordings.first(where: { !$0.open.isEmpty }), let clip = recording.open.first {
                GlanceRecord(clip.title, detail: clip.span.label, symbol: clip.symbol, color: clip.tint) {
                    model.go(.listening, id: recording.id, section: .listeningClip(clip.id))
                }
            } else { prompt(recordings.isEmpty ? "Add local audio" : "Browse recordings") }
        case .transforms:
            if let rule = model.items(TransformRule.self).first {
                GlanceRecord(rule.name, detail: "Choose rows to transform", symbol: "tablecells", color: .tide) {
                    model.go(.transforms, id: rule.id)
                }
            } else { prompt("Paste rows", section: .transformPaste) }
        case .writing:
            if let book = model.items(Manuscript.self).first {
                if let next = book.draft.nextSection {
                    GlanceRecord(next.title, detail: "Continue writing", symbol: "pencil", color: item.color) {
                        model.go(.writing, id: book.id, section: .writingSection(next.id))
                    }
                } else {
                    GlanceRecord(book.draft.title, detail: "Preview Markdown", symbol: "doc.text", color: item.color) {
                        model.go(.writing, id: book.id, section: .writingCheck)
                    }
                }
            } else { prompt("New manuscript", section: .writingNew) }
        default: prompt("Open " + item.module.title)
        }
    }

    @ViewBuilder private var proofs: some View {
        let proofs = model.items(VisualProof.self)
        let issues = proofs.flatMap { proof in
            proof.issues.map { (proof: proof, issue: $0, state: $0.state(at: proof.current)) }
        }
        if let row = issues.first(where: { $0.state == .check }) ?? issues.first(where: { $0.state == .open }) {
            GlanceRecord(row.proof.title, detail: row.state == .check ? "Verify a change" : "Review an issue",
                         symbol: "viewfinder", color: item.color) {
                model.go(.proofs, id: row.proof.id, section: .proofIssue(row.issue.id))
            }
        } else { prompt(proofs.isEmpty ? "Review a screenshot" : "Open proofs") }
    }

    @ViewBuilder private var show: some View {
        if let live = model.liveShow {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let timeline = ShowTimeline(live: live, at: model.showNow)
                if let slot = timeline.current {
                    let detail = timeline.remaining.map { ShowText.duration($0) + ($0 < 0 ? " over" : " left") } ?? "Live"
                    GlanceRecord(slot.beat.cue.title, detail: detail, symbol: "timer", color: item.color) {
                        model.go(.show, id: live.orderID, section: .showCue(slot.beat.cue.id))
                    }
                } else { prompt("Open live show") }
            }
        } else if let order = model.featuredShow {
            if let schedule = try? order.plan.schedule() {
                GlanceRecord(schedule.title, detail: ShowText.date(schedule.start), symbol: "calendar", color: item.color) {
                    model.go(.show, id: order.id)
                }
            } else { prompt("Review local times") }
        } else { prompt("New running order", section: .newShow) }
    }
}

/// Never display source text, replacements or model output on the dashboard.
private struct DraftGlance: View {
    @ObservedObject var session: PrivateDraftSession
    let open: () -> Void
    var body: some View {
        GlanceRecord(session.active ? session.stage.label : "Start a draft",
                     detail: session.active ? "Step \(session.stage.step + 1) of 4" : "Protect private details",
                     symbol: "lock", color: .tide, action: open)
    }
}
