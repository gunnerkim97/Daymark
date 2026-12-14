import SwiftUI
import DaymarkCore

extension VisualProof.State {
    var color: Color {
        switch self {
        case .accepted: return .good
        case .open: return .coral
        case .check: return .amber
        }
    }
    var glyph: String {
        switch self {
        case .accepted: return "checkmark.circle"
        case .open: return "circle.dotted"
        case .check: return "eye"
        }
    }
}

extension VisualProof {
    var firstIssue: Issue? {
        issues.first { $0.state(at: current) == .check } ?? issues.first { $0.state(at: current) == .open } ?? issues.first
    }
    func ordinal(_ issue: Issue) -> Int { 1 + (issues.firstIndex(where: { $0.id == issue.id }) ?? 0) }
}

extension Workspace {
    @discardableResult
    func changeProof(_ proof: VisualProof, to value: VisualProof, notice: String) -> Bool {
        guard enabled(.proofs), write({ db in try ProofService(database: db).replace(proof, with: value) }) else { return false }
        toast(notice) { [weak self] in
            self?.write { db in try ProofService(database: db).replace(value, with: proof) }
        }
        return true
    }
    func attachProof(_ old: VisualProof?, to updated: VisualProof, copy: ProofImage) async throws {
        guard enabled(.proofs) else { throw DaymarkError("Enable Proofs to keep a screenshot.") }
        let service = ProofService(database: db)
        try await Task.detached(priority: .userInitiated) {
            try service.replace(old, with: updated, image: copy)
        }.value
        reload()
        toast(old == nil ? "Proof saved" : "Revision added") { [weak self] in
            self?.write { db in try ProofService(database: db).replace(updated, with: old) }
        }
    }
}

struct ProofNumber: View {
    let number: Int
    let state: VisualProof.State
    var body: some View {
        Text("\(number)").font(.system(size: number > 99 ? 9 : 11, weight: .bold).monospacedDigit())
            .foregroundStyle(.white).frame(width: 22, height: 22)
            .background { Circle().fill(state.color).brightness(-0.20) }
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5)).shadow(color: .black.opacity(0.15), radius: 2, y: 1)
    }
}

struct ProofAsset: View {
    let version: VisualProof.Version
    var region: ProofRegion? = nil
    @EnvironmentObject private var model: Workspace
    @State private var loaded: UUID?
    @State private var bitmap: CGImage?
    @State private var failure: String?
    var body: some View {
        Group {
            if loaded == version.id, let bitmap {
                if let region {
                    if let crop = bitmap.cropping(to: CGRect(x: region.x, y: region.y, width: region.width, height: region.height)) {
                        Image(decorative: crop, scale: 1).resizable().interpolation(.none).scaledToFit()
                    } else { Image(systemName: "rectangle.slash").foregroundStyle(.coral) }
                } else { Image(decorative: bitmap, scale: 1).resizable().interpolation(.high).scaledToFit() }
            } else if let failure {
                Text(failure).font(.callout).foregroundStyle(.coral).multilineTextAlignment(.center)
            } else { ProgressView().controlSize(.small) }
        }.task(id: version.id) {
            let service = ProofService(database: model.db)
            failure = nil
            loaded = nil
            bitmap = nil
            do {
                let value = try await Task.detached(priority: .userInitiated) { try service.image(for: version) }.value
                guard !Task.isCancelled else { return }
                bitmap = value
                loaded = version.id
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

struct ProofVariantTags: View {
    let proof: VisualProof
    var body: some View {
        HStack(spacing: 7) {
            InfoTag("\(proof.current.width) × \(proof.current.height) px", symbol: "rectangle", color: .mutedInk)
            InfoTag("\(proof.current.scale)×", color: .mutedInk)
            if proof.appearance != .original {
                InfoTag(proof.appearance.title, symbol: proof.appearance == .dark ? "moon" : "sun.max", color: .iris)
            }
            if !proof.locale.isEmpty { InfoTag(proof.locale, symbol: "globe", color: .tide) }
        }
    }
}
