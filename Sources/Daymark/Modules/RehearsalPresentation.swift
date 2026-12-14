import SwiftUI
import CryptoKit
import DaymarkCore

extension Color {
    static var rehearsal: Color { .adaptive(0xA1326A, 0xFC9DC9) }
}

extension RehearsalIndex.Scope {
    var label: String {
        switch self {
        case .all: return "All cards"
        case .due: return "Due"
        case .upcoming: return "Upcoming"
        case .checkSource: return "Check source"
        case .proposals: return "Proposals"
        case .paused: return "Paused"
        }
    }

    var tint: Color {
        switch self {
        case .all: return .ink
        case .due: return .rehearsal
        case .upcoming: return .tide
        case .checkSource: return .amber
        case .proposals: return .iris
        case .paused: return .mutedInk
        }
    }

    var symbol: String {
        switch self {
        case .all: return ModuleID.rehearsal.symbol
        case .due: return "play.circle"
        case .upcoming: return "calendar"
        case .checkSource: return "exclamationmark.triangle"
        case .proposals: return "tray"
        case .paused: return "pause.circle"
        }
    }
}

extension RehearsalCard.Rating {
    var label: String {
        switch self {
        case .again: return "Again"
        case .good: return "Got it"
        case .easy: return "Easy"
        }
    }

    var tint: Color {
        switch self {
        case .again: return .coral
        case .good: return .brand
        case .easy: return .good
        }
    }
}

extension Workspace {
    /// Local preferences never copy a private deck name. Canonically
    /// equivalent spellings match the same deck in Swift and here.
    private func deckKey(_ deck: String) -> String {
        let bytes = Data(deck.precomposedStringWithCanonicalMapping.utf8)
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    func rehearsalCount(in deck: String?) -> Int {
        let specific = deck.flatMap { prefs.rehearsalDeckLimits?[deckKey($0)] }
        return min(50, max(1, specific ?? prefs.rehearsalLimit ?? 5))
    }

    func saveRehearsalLimit(_ limit: Int, in deck: String?) {
        guard enabled(.rehearsal), (1...50).contains(limit) else { return }
        if let deck {
            var limits = prefs.rehearsalDeckLimits ?? [:]
            limits[deckKey(deck)] = limit
            prefs.rehearsalDeckLimits = limits
        } else { prefs.rehearsalLimit = limit }
    }

    func editRehearsal(_ operation: (RehearsalService) throws -> RehearsalService.Change,
                       message: String) throws -> RehearsalService.Change {
        guard enabled(.rehearsal) else { throw DaymarkError("Turn on Rehearsal to edit cards.") }
        let change = try operation(RehearsalService(database: db))
        reload()
        toast(message) { [weak self] in
            guard let self, self.enabled(.rehearsal) else { return }
            self.write { try RehearsalService(database: $0).undo(change) }
        }
        return change
    }
}

/// The widget, page and command palette share an immutable snapshot. Avoid
/// loading any notes for an empty or entirely standalone deck.
@MainActor
final class RehearsalCache {
    private struct Stamp: Equatable {
        let cards: UUID?
        let notes: UUID?
        let day: Date
    }

    private var cache: (Stamp, RehearsalIndex)?
    private var building: (Stamp, Task<RehearsalIndex, Never>)?

    func read(in model: Workspace, revision: Int) async throws -> RehearsalIndex {
        try await model.prepareSearchRecords(RehearsalCard.self, for: revision)
        let cards = model.items(RehearsalCard.self)
        let linked = cards.contains { $0.prompt.passage != nil }
        if linked { try await model.prepareSearchRecords(Note.self, for: revision) }
        let stamp = Stamp(cards: model.stamp(RehearsalCard.self), notes: linked ? model.stamp(Note.self) : nil,
                          day: Calendar.current.startOfDay(for: model.now))
        if let cache, cache.0 == stamp { return cache.1 }
        if let building, building.0 == stamp { return await building.1.value }
        let notes = linked ? model.items(Note.self) : []
        let task = Task.detached(priority: .userInitiated) {
            RehearsalIndex(cards: cards, notes: notes, now: stamp.day)
        }
        building = (stamp, task)
        let index = await task.value
        if building?.0 == stamp {
            cache = (stamp, index)
            building = nil
        }
        return index
    }
}

struct RehearsalSnapshot<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    @State private var snapshot: (Stamp, RehearsalIndex)?
    @State private var issue: String?
    @ViewBuilder let content: (RehearsalIndex) -> Content

    private struct Stamp: Equatable {
        let revision: Int
        let day: Date
    }

    var body: some View {
        let stamp = Stamp(revision: model.revision, day: Calendar.current.startOfDay(for: model.now))
        Group {
            if let snapshot, snapshot.0 == stamp {
                content(snapshot.1)
            } else if let issue {
                Text(issue).foregroundStyle(.coral)
            } else {
                ProgressView("Checking cards…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task(id: stamp) {
            do {
                let index = try await model.rehearsalCache.read(in: model, revision: stamp.revision)
                guard !Task.isCancelled, stamp.revision == model.revision else { return }
                issue = nil
                snapshot = (stamp, index)
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }
}

/// Build the visible and spoken question entirely from the front. The
/// answer, source title, surrounding notes and deck name stay out of it.
struct RehearsalQuestion: View {
    let prompt: RehearsalPrompt
    private var front: Text {
        guard let blank = prompt.blank,
              let range = Range(NSRange(location: blank.location, length: 5), in: prompt.front) else {
            return Text(verbatim: prompt.front)
        }
        return Text(verbatim: String(prompt.front[..<range.lowerBound])) +
            Text(verbatim: "_____").foregroundColor(.rehearsal).bold() +
            Text(verbatim: String(prompt.front[range.upperBound...]))
    }

    var body: some View {
        front.accessibilityLabel(prompt.blank == nil ? prompt.front : prompt.front.replacingOccurrences(of: "_____", with: "blank"))
    }
}

struct RehearsalPassageLabel: View {
    let source: RehearsalPassage
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "text.quote").foregroundStyle(Color.rehearsal)
            Text(source.title).fontWeight(.medium).lineLimit(1).help(source.title)
            InfoTag(source.position, color: .tide, dense: true).fixedSize()
        }
        .font(.system(size: 12))
    }
}

struct RehearsalPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.paper)
            .padding(.horizontal, 15).frame(height: 34)
            .background(Color.brand.opacity(configuration.isPressed ? 0.78 : 1),
                        in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}
