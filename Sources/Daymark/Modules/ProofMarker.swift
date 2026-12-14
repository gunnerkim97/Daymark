import SwiftUI
import DaymarkCore

struct ProofMarker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let proof: VisualProof
    let moving: VisualProof.Issue?
    let onSave: (UUID) -> Void
    @State private var x: String
    @State private var y: String
    @State private var width: String
    @State private var height: String
    @State private var title = ""
    @State private var expected = ""
    @State private var failure: String?

    init(proof: VisualProof, region: ProofRegion, moving: VisualProof.Issue? = nil, onSave: @escaping (UUID) -> Void) {
        self.proof = proof
        self.moving = moving
        self.onSave = onSave
        _x = State(initialValue: String(region.x))
        _y = State(initialValue: String(region.y))
        _width = State(initialValue: String(region.width))
        _height = State(initialValue: String(region.height))
    }

    private var region: ProofRegion? {
        let value = ProofRegion(x: Int(x) ?? -1, y: Int(y) ?? -1, width: Int(width) ?? 0, height: Int(height) ?? 0)
        return value.fits(width: proof.current.width, height: proof.current.height) ? value : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(moving == nil ? "Mark an issue" : "Move pin").font(.title3.weight(.semibold))
                Spacer()
                Text(proof.current.name).lineLimit(1).foregroundStyle(.mutedInk)
            }
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(.wash)
                    if let region {
                        ProofAsset(version: proof.current, region: region)
                            .frame(width: 185, height: 115)
                    } else { Text("Outside image").foregroundStyle(.coral) }
                }.frame(width: 200, height: 130)
                VStack(alignment: .leading, spacing: 9) {
                    Text("\(proof.current.width) × \(proof.current.height) pixels").font(.headline).monospacedDigit()
                    HStack { field("Left", $x); field("Top", $y) }
                    HStack { field("Width", $width); field("Height", $height) }
                }
            }.panel(padding: 12)
            if let moving {
                Text(moving.title).font(.headline)
                Text("The original stays in the comparison. Changing this revision’s pin requires a fresh review.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("What needs attention?", text: $title)
                TextField("Expected result", text: $expected, axis: .vertical).lineLimit(3...4)
            }
            if let failure { Text(failure).foregroundStyle(.coral).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(moving == nil ? "Add pin" : "Move pin") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(region == nil || (moving == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.padding(20).frame(width: 515).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }

    private func field(_ name: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.mutedInk)
            TextField(name, text: value).monospacedDigit()
        }
    }

    private func save() {
        guard let region else { return }
        do {
            let issue = moving ?? .init(title: title, expected: expected, version: proof.current.id, region: region)
            let next = try moving == nil ? proof.adding(issue) : proof.moving(issue.id, to: region)
            if model.changeProof(proof, to: next, notice: moving == nil ? "Issue added" : "Pin moved") {
                onSave(issue.id)
                dismiss()
            } else { failure = "Close this draft and review the latest revision." }
        } catch { failure = error.localizedDescription }
    }
}
