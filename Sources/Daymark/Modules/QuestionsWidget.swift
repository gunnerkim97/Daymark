import SwiftUI
import DaymarkCore

struct QuestionsWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let index = model.questionIndex
        if !model.enabled(.agents) {
            VStack(spacing: 12) {
                EmptyPanel("Agents is off", symbol: "bubble.left", message: "Enable Agents to exchange questions with local workers.")
                    .frame(height: 95)
                Button("Open Settings") { model.go(.settings) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if index.byID.isEmpty {
            VStack(spacing: 10) {
                EmptyPanel("Ask once, answer together", symbol: ModuleID.questions.symbol,
                           message: "Set up a shared choice for workers on this Mac.").frame(height: 93)
                Button("See how it works") { model.go(.questions, section: .questionGuide) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 10) {
                HStack {
                    metric(index.waiting.count, "Open", .waiting, .amber)
                    Divider().frame(height: 30)
                    metric(index.outbox.count, "Replied", .outbox, .brand)
                    Divider().frame(height: 30)
                    metric(index.history.count, "History", .history, .mutedInk)
                }.frame(height: 45)
                if index.waiting.isEmpty {
                    VStack(spacing: 10) {
                        Label("No open questions", systemImage: "checkmark.circle").font(.headline).foregroundStyle(.good)
                        if let first = index.outbox.first {
                            Button("Check delivery") { model.go(.questions, id: first.id, section: .questions(.outbox)) }
                        } else { Button("Review history") { model.go(.questions, section: .questions(.history)) } }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.canvas, in: RoundedRectangle(cornerRadius: 11))
                } else {
                    GeometryReader { area in
                        let cols = area.size.width >= 512 ? 2 : 1
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 8) {
                            ForEach(index.waiting.prefix(cols * 2)) { group in
                                Button { model.go(.questions, id: group.first.id) } label: {
                                    HStack(spacing: 7) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(group.first.heading).fontWeight(.medium).lineLimit(1)
                                            Text(group.posts.count == 1 ? group.first.agent : "\(group.posts.count) workers")
                                                .font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        QuestionWorkers(posts: group.posts, small: true)
                                    }.padding(.horizontal, 10).frame(height: 61).contentShape(Rectangle())
                                        .background(.canvas, in: RoundedRectangle(cornerRadius: 11))
                                }.buttonStyle(.plain).help("Review \(group.first.heading)")
                            }
                        }
                    }
                }
            }
        }
    }
    private func metric(_ value: Int, _ label: String, _ scope: QuestionShelf, _ color: Color) -> some View {
        Button { model.go(.questions, section: .questions(scope)) } label: {
            VStack(spacing: 2) {
                Text(value.formatted()).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(value > 0 ? color : .mutedInk)
                Text(label).font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show \(scope.rawValue.lowercased())")
    }
}
