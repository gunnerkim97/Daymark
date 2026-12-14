import SwiftUI
import DaymarkCore

struct GoalsWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var creating = false
    @State private var checking: GoalProgress?
    var body: some View {
        GoalData { values in
            let list = values.filter { !$0.goal.archived }
            if let progress = list.first {
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.go(.goals, id: progress.id) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                GoalGauge(progress: progress, size: 52)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(progress.goal.title).font(.headline).lineLimit(2).help(progress.goal.title)
                                    Text(progress.dayLabel).font(.callout).foregroundStyle(.mutedInk)
                                }.multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            if progress.ratio != nil {
                                GoalTrace(progress: progress, compact: true).frame(maxHeight: 66)
                            } else {
                                Text("Review unavailable measures").font(.callout).foregroundStyle(.mutedInk)
                            }
                            HStack {
                                InfoTag(progress.state.title, symbol: progress.state.symbol, color: progress.state.color, dense: true)
                                Spacer()
                                Text("\(progress.reached) of \(progress.readings.count) met").font(.caption).foregroundStyle(.mutedInk)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    HStack {
                        Button("All goals", systemImage: "arrow.up.right") { model.go(.goals) }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                        Spacer()
                        if progress.today >= progress.goal.start {
                            Button("Check in") { checking = progress }.controlSize(.small)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "target").foregroundStyle(.iris).font(.title)
                    Text("Choose a long-term goal").font(.headline)
                    Button("New goal", systemImage: "plus") { creating = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.sheet(isPresented: $creating) { GoalEditor() }
            .sheet(item: $checking) { value in GoalCheckIn(progress: value) }
    }
}
