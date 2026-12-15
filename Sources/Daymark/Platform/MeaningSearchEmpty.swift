import SwiftUI
import DaymarkCore

/// Keep setup failures distinct from a genuine empty result. Search never
/// starts an index rebuild or a model download on a person's behalf.
struct MeaningSearchEmpty: View {
    let status: MemoryGraphSearch.Status
    let hasQuery: Bool
    let retry: () -> Void
    let openMemory: (Bool) -> Void

    private var message: (String, String, Bool?) {
        guard hasQuery else {
            return ("Search by meaning", "Describe a task, project, note, question or routine. Daymark compares your words with indexed passages on this Mac.", nil)
        }
        switch status {
        case .needsSetup:
            return ("Choose sources in Memory", "Enable Memory and select the kinds of records you want to search.", true)
        case .localModelRequired:
            return ("Choose an on-device model", "Use Apple English, Apple Korean or Qwen3 on this Mac. The search panel never sends what you type to a server.", true)
        case .vectorsPending:
            return ("No indexed passages yet", "Check indexing progress and the sources selected for your embedding model.", false)
        case .unsupportedLanguage:
            return ("Try a different language", "Your current model cannot read this query. For searches across English and Korean, choose Qwen3 on this Mac.", true)
        case .modelUnavailable:
            return ("Model unavailable", "Check that the selected model is installed on this Mac. You can still use regular search.", true)
        case .unavailable:
            return ("Check the Memory index", "The index is busy, missing or out of date. Review its sources and refresh it in Memory.", false)
        case .unsupportedKind:
            return ("Choose a different filter", "Search tasks, projects, notes, research questions or routines by meaning.", nil)
        case .ready, .tooLong:
            return ("No similar records", "Try another description or press ⌘Y to include literal matches and links.", nil)
        }
    }

    var body: some View {
        let (title, detail, settings) = message
        VStack(spacing: 10) {
            EmptyPanel(title, symbol: "waveform", message: detail)
            HStack {
                if [.vectorsPending, .unavailable, .modelUnavailable].contains(status) {
                    Button("Try again", action: retry)
                }
                if let settings {
                    Button(settings ? "Memory settings" : "Open Memory") { openMemory(settings) }
                }
            }
        }
    }
}
