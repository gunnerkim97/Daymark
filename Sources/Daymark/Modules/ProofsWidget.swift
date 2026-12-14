import SwiftUI
import DaymarkCore

struct ProofsWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var creating = false
    private struct Row: Identifiable {
        let proof: VisualProof
        let issue: VisualProof.Issue
        let number: Int
        var id: UUID { issue.id }
        var state: VisualProof.State { issue.state(at: proof.current) }
    }
    private func open(_ row: Row) {
        model.go(.proofs, id: row.proof.id, section: .proofIssue(row.id))
    }
    var body: some View {
        let proofs = model.items(VisualProof.self)
        let rows = proofs.flatMap { proof in proof.issues.enumerated().map { Row(proof: proof, issue: $1, number: $0 + 1) } }
        let verify = rows.filter { $0.state == .check }
        let remaining = rows.filter { $0.state == .open }
        let queue = verify + remaining
        VStack(alignment: .leading, spacing: 10) {
            if !queue.isEmpty {
                HStack(spacing: 8) {
                    metric(verify, title: "Verify", state: .check)
                    metric(remaining, title: "Open", state: .open)
                }
                ForEach(queue.prefix(3)) { row in
                    Button { open(row) } label: {
                        HStack(spacing: 9) {
                            ProofNumber(number: row.number, state: row.state)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.issue.title).font(.system(size: 13, weight: .medium))
                                Text(row.proof.title).font(.callout).foregroundStyle(.mutedInk)
                            }.lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.frame(minHeight: 35).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.issue.expected)
                }
                Spacer(minLength: 0)
            } else if let proof = proofs.first {
                Spacer()
                Image(systemName: "viewfinder").font(.title).foregroundStyle(.iris)
                Text(rows.isEmpty ? "Mark a region to start" : "All issues accepted").font(.headline)
                Button(proof.title) { model.go(.proofs, id: proof.id) }.lineLimit(1)
                Spacer()
            } else {
                Spacer()
                Label("Review a screenshot", systemImage: "viewfinder").font(.headline)
                Button("New proof", systemImage: "plus") { creating = true }
                Spacer()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .sheet(isPresented: $creating) { ProofImport { model.go(.proofs, id: $0) } }
    }

    private func metric(_ list: [Row], title: String, state: VisualProof.State) -> some View {
        Button { if let row = list.first { open(row) } } label: {
            HStack(spacing: 6) {
                Text("\(list.count)").font(.system(size: 18, weight: .semibold)).monospacedDigit()
                Text(title).font(.callout.weight(.medium))
            }.foregroundStyle(state.color).frame(maxWidth: .infinity).frame(height: 40)
                .background(state.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).disabled(list.isEmpty).help("Open the first issue in \(title)")
    }
}
