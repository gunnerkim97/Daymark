import DaymarkCore
import SwiftUI

struct TrialsWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var results = false

    var body: some View {
        if let trial = model.nextTrial(results: results) {
            TrialData(trial: trial) { report in
                if glance { compact(report) }
                else { board(report) }
            }
        } else if results, let current = model.nextTrial(results: false) {
            GlanceRecord("Finish a trial", detail: "Reveal after grading", symbol: "eye.slash", color: .iris) {
                model.go(.trials, id: current.id)
            }.frame(maxHeight: .infinity)
        } else if results {
            GlanceRecord("Import pairs", detail: "Try a local harness", symbol: "square.and.arrow.down", color: .iris) {
                model.go(.trials, section: .trialImport)
            }.frame(maxHeight: .infinity)
        } else {
            GlanceRecord("New trial", detail: "Compare your answers", symbol: "plus", color: .iris) {
                model.go(.trials, section: .trialNew)
            }.frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private func compact(_ report: TrialReport) -> some View {
        let ready = report.cases(.outcome(.ready))
        if results {
            GlanceLabel("Challenger losses", value: "\(report.cases(.outcome(.loss)).count)",
                        symbol: "arrow.down.right", color: .coral) {
                model.openTrial(report, filter: .outcome(.loss))
            }
        } else if report.trial.phase == .grading && ready.isEmpty {
            GlanceRecord("Reveal results", detail: "Check grades first", symbol: "eye", color: .iris) {
                model.go(.trials, id: report.trial.id)
            }
        } else {
            let draft = report.trial.phase == .draft
            let filter: TrialFilter = draft ? .incomplete : .outcome(.ready)
            GlanceLabel(draft ? "Incomplete pairs" : "Ready to grade", value: "\(report.cases(filter).count)",
                        symbol: draft ? "rectangle.split.2x1" : "eye.slash", color: .iris) {
                model.openTrial(report, filter: filter)
            }
        }
    }

    private func board(_ report: TrialReport) -> some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 9) {
                Button { model.go(.trials, id: report.trial.id) } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: report.trial.plan.title).fontWeight(.semibold).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !results { InfoTag(report.trial.phase.label, color: .iris, dense: true) }
                        else { Image(systemName: "chevron.right").foregroundStyle(.mutedInk) }
                    }.frame(height: 23).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open trial")
                Divider()
                HStack(alignment: .top, spacing: 22) {
                    if results { outcomes(report) }
                    else { queue(report) }
                    if area.size.width >= 410 {
                        if results {
                            VStack(spacing: 7) {
                                Text("Coverage").font(.callout).foregroundStyle(.mutedInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                item(.all, report, .mutedInk)
                                item(.decisive, report, .iris)
                                item(.incomplete, report, .amber)
                            }
                        } else {
                            VStack(spacing: 7) {
                                Text("Incomplete pairs").font(.callout).foregroundStyle(.mutedInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                item(.outcome(.missing), report, .amber)
                                item(.outcome(.failed), report, .coral)
                                item(.outcome(.changed), report, .amber)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if results {
                    Button("Inspect changed checks", systemImage: "checklist") {
                        model.go(.trials, id: report.trial.id)
                    }.buttonStyle(.link)
                } else { action(report) }
            }.frame(height: 200, alignment: .top)
        }
    }

    private func queue(_ report: TrialReport) -> some View {
        VStack(spacing: 7) {
            Text("Review queue").font(.callout).foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            item(.outcome(.ready), report, .iris)
            item(report.trial.phase == .grading ? .reviewed : .all, report, .good)
            item(.incomplete, report, .amber)
        }
    }

    private func outcomes(_ report: TrialReport) -> some View {
        VStack(spacing: 7) {
            Text("Challenger").font(.callout).foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            item(.outcome(.win), report, .good)
            item(.outcome(.loss), report, .coral)
            item(.outcome(.tie), report, .mutedInk)
        }
    }

    private func item(_ filter: TrialFilter, _ report: TrialReport, _ color: Color) -> some View {
        let count = report.cases(filter).count
        return Button { model.openTrial(report, filter: filter) } label: {
            HStack(spacing: 6) {
                Text(filter.label).lineLimit(1)
                Spacer(minLength: 2)
                CountWithUnit(count, "case", "cases", largest: report.rows.count)
                    .foregroundStyle(color).fontWeight(.medium)
            }.frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help("See \(filter.label.lowercased())")
    }

    @ViewBuilder private func action(_ report: TrialReport) -> some View {
        if report.trial.phase == .grading, let next = report.cases(.outcome(.ready)).first {
            Button("Review case \(next.index + 1)", systemImage: "arrow.right.circle") {
                model.go(.trials, id: report.trial.id, section: .trialCase(next.id))
            }.buttonStyle(.link)
        } else {
            Button(report.trial.phase == .draft ? "Open draft" : "Review before reveal", systemImage: "arrow.right.circle") {
                model.go(.trials, id: report.trial.id)
            }.buttonStyle(.link)
        }
    }
}
