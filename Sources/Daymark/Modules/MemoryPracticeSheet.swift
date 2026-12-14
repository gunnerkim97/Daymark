import SwiftUI
import DaymarkCore

/// This view has no Workspace. It can only make choices about the exercise.
struct MemoryPracticeSheet: View {
    #if DEBUG
    var observed: ((MemoryPractice) -> Void)?
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var options = MemoryPractice.Options()
    @State private var page = 0
    @State private var result: MemoryPractice?
    @State private var issue: String?
    @State private var raw = false
    @State private var retry = 0
    private struct Request: Equatable {
        let options: MemoryPractice.Options
        let attempt: Int
    }
    private var request: Request { Request(options: options, attempt: retry) }
    private var shown: MemoryPractice? { result?.options == options ? result : nil }

    var body: some View {
        MemorySheetFrame("Try Memory", busy: shown == nil && issue == nil, error: issue) {
            Picker("Exercise", selection: $page) {
                Text("1   Follow the links").tag(0)
                Text("2   Review a suggestion").tag(1)
                Text("3   Next briefing").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if let shown {
                switch page {
                case 0: trace(shown)
                case 1: review(shown)
                default: briefing(shown)
                }
            } else if issue == nil {
                ProgressView("Preparing temporary examples").frame(maxWidth: .infinity, minHeight: 140)
            }
        } actions: {
            Picker("Example language", selection: $options.korean) {
                Text("English").tag(false)
                Text("한국어").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 149)
            Spacer()
            if issue != nil {
                Button("Try again") { retry += 1 }
            } else {
                if page > 0 { Button("Back") { page -= 1 }.keyboardShortcut(.leftArrow, modifiers: [.command]) }
                Button(page == 2 ? "Done" : "Continue") {
                    if page == 2 { dismiss() } else { page += 1 }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(shown == nil)
            }
        }
        .task(id: request) {
            let start = request
            issue = nil
            do {
                let updated = try await MemoryPractice.run(start.options)
                if !Task.isCancelled, start == request {
                    result = updated
                    #if DEBUG
                    observed?(updated)
                    #endif
                }
            } catch {
                if !Task.isCancelled, start == request {
                    issue = "The local example could not run. Check the installation and available disk space."
                }
            }
        }
        .onChange(of: page) { raw = false }
    }

    @ViewBuilder private func trace(_ sample: MemoryPractice) -> some View {
        Text("Which glass does the exhibition need?").font(.headline)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 3) {
                node("photo.on.rectangle", sample.exhibit, .memoryInk)
                arrow("uses", linked: true)
                node("photo", sample.print, .iris)
                arrow("requires", linked: options.includeCare)
                node(options.includeCare ? "square.on.square" : "questionmark",
                     options.includeCare ? sample.care : "Unknown", options.includeCare ? .tide : .mutedInk)
            }.accessibilityElement(children: .combine)
            Divider()
            quotation("Installation", sample.installationQuote)
            if options.includeCare { quotation("Care note", sample.careQuote) }
            else { Label("No path to the glass without the care note.", systemImage: "link.badge.plus").foregroundStyle(.mutedInk) }
        }.panel(padding: 12)
        Toggle("Include the care note", isOn: $options.includeCare)
        Label("This example uses temporary records and the local graph. Your workspace and settings stay untouched.",
              systemImage: "lock.shield").font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }

    private func node(_ symbol: String, _ text: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(color)
                .frame(width: 33, height: 33).background(color.opacity(0.12), in: Circle())
            Text(verbatim: text).font(.callout.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity)
    }

    private func arrow(_ relation: String, linked: Bool) -> some View {
        VStack(spacing: 2) {
            Text(linked ? relation : "Excluded").font(.caption)
            Image(systemName: linked ? "arrow.right" : "minus").imageScale(.medium)
        }.foregroundStyle(linked ? Color.mutedInk : .amber).frame(width: 65).padding(.bottom, 11)
    }

    private func quotation(_ title: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.mutedInk).frame(width: 74, alignment: .leading)
            Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func review(_ sample: MemoryPractice) -> some View {
        HStack {
            Text("What should the next worker know?").font(.headline)
            Spacer()
            InfoTag("Example", symbol: "book", color: .iris, dense: true)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                InfoTag("Worker suggestion", symbol: "person", color: .tide)
                InfoTag(sample.proposal.category.title, color: .memoryInk)
            }
            Text(verbatim: sample.proposal.object.name).font(.system(size: 15, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Picker("Decision", selection: $options.decision) {
                Text("Later").tag(MemoryPractice.Decision.later)
                Text("Confirm").tag(MemoryPractice.Decision.confirm)
                Text("Reject").tag(MemoryPractice.Decision.reject)
            }.pickerStyle(.segmented).labelsHidden()
            switch sample.options.decision {
            case .later: status("clock", "Stays in Review. The next briefing leaves it out.", .mutedInk)
            case .confirm: status("checkmark.circle", "Confirmed for this example. It can now appear in a briefing.", .good)
            case .reject: status("minus.circle", "Kept in history and left out of the next briefing.", .coral)
            }
        }.panel()
        Text("This suggestion is part of the exercise. No model is running. Real workers also need your permission to submit suggestions.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }

    private func status(_ icon: String, _ message: String, _ color: Color) -> some View {
        Label(message, systemImage: icon).font(.callout).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func briefing(_ sample: MemoryPractice) -> some View {
        HStack(spacing: 8) {
            Text("Next briefing").font(.headline)
            Spacer()
            InfoTag("\(sample.next.facts.count) claims", color: .memoryInk, dense: true)
            InfoTag("≈ \(sample.next.receipt.estimatedTokens) tokens", color: .mutedInk, dense: true)
        }.monospacedDigit()
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(sample.next.facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 { Divider() }
                HStack(spacing: 8) {
                    Text("\(index + 1)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.memoryInk)
                        .frame(width: 23, height: 23).background(Color.memoryInk.opacity(0.1), in: Circle())
                    Group {
                        if fact.predicate.rawValue == "has_status" {
                            HStack(spacing: 6) {
                                Text(verbatim: fact.subject.name)
                                InfoTag(fact.object.name, symbol: "folder", color: .mutedInk, dense: true)
                            }
                        } else if fact.id == sample.proposal.id {
                            Text(verbatim: fact.object.name)
                        } else {
                            Text(verbatim: fact.evidence.first?.quote ?? fact.statement)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    InfoTag(fact.trust.label, color: fact.trust.tint, dense: true).fixedSize()
                }
            }
        }.panel(padding: 12)
        if sample.included {
            status("checkmark.circle", "Your confirmation added the installation date to the next briefing.", .good)
        } else {
            status("minus.circle", "The suggestion about the installation date stayed out.", .mutedInk)
        }
        DisclosureGroup("Exact context prepared for the next worker", isExpanded: $raw) {
            Text(verbatim: sample.next.context).font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }
    }
}
