import Foundation
import DaymarkCore

extension MemoryEvidence {
    /// Short previews describe structured fields in ordinary language.
    /// The inspector and the literal context keep the original field value.
    var fieldSummary: String? {
        if source.kind == Project.kind, location == "archived" {
            switch quote {
            case "true": return "Archived in Projects"
            case "false": return "Listed as active in Projects"
            default: return nil
            }
        }
        if source.kind == WorkItem.kind, UUID(uuidString: quote) != nil {
            switch location {
            case "projectID": return "From this task’s project selection"
            case "prerequisites": return "From this task’s prerequisites"
            default: return nil
            }
        }
        return nil
    }

    var previewText: String { fieldSummary ?? quote }
}
