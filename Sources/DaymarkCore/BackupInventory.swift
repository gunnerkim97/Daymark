import Foundation
import CryptoKit
import SQLite3

/// Full backups contain more than the import allowlist. The receipt uses a
/// fixed vocabulary. Neither a custom record kind nor a filename can leak into it.
public enum BackupCategory: String, CaseIterable, Codable, Sendable {
    case tasks, projects, notes, research, reflections, focus, briefings, bookmarks, habits, people, goals, canvases, transforms, rehearsal, hours
    case diary, diaryDrafts
    case desks, tables, proofs, views, templates, playbooks, connections, runs, proposals, routines, usage, preferences, layouts, other
    case shows, liveShow, workerQuestions, manuscripts, writingHistory
    case listening, listeningFiles, packs, memory, watchlist, dispatch, updates, days, planB
    case workshop
    case paperReturn
    case before, trials, waits
    case figures
    case briefReview
    case returnWindows

    public var portable: ArchiveSection? {
        switch self {
        case .figures: return nil
        case .returnWindows: return nil
        case .briefReview: return nil
        case .paperReturn, .trials, .waits: return nil
        case .tasks: return .tasks
        case .projects: return .projects
        case .notes: return .notes
        case .research: return .research
        case .reflections: return .reflections
        case .focus: return .focus
        case .diary: return .diary
        case .diaryDrafts: return nil
        case .briefings: return .briefings
        case .bookmarks: return .bookmarks
        case .habits: return .habits
        case .listening: return .listening
        case .listeningFiles, .packs, .memory, .watchlist, .dispatch, .updates, .before, .days, .planB: return nil
        case .workshop: return nil
        case .canvases: return .canvases
        case .goals: return .goals
        case .transforms: return .transforms
        case .rehearsal: return .rehearsal
        case .shows: return .shows
        case .manuscripts: return .manuscripts
        case .liveShow, .workerQuestions, .writingHistory: return nil
        case .people: return .people
        case .hours: return .hours
        case .views: return .views
        case .templates: return .templates
        case .playbooks: return .playbooks
        case .desks, .tables, .proofs, .connections, .runs, .proposals, .routines, .usage, .preferences, .layouts, .other: return nil
        }
    }

    init(kind: String) {
        switch kind {
        case WorkItem.kind: self = .tasks
        case Project.kind: self = .projects
        case Note.kind: self = .notes
        case ResearchQuestion.kind: self = .research
        case DailyRecord.kind: self = .reflections
        case FocusSession.kind: self = .focus
        case DiaryEntry.kind: self = .diary
        case DiaryDraft.kind: self = .diaryDrafts
        case BriefPlan.kind: self = .briefings
        case TaskHandoff.kind: self = .bookmarks
        case ChangeProposal.kind: self = .proposals
        case Habit.kind: self = .habits
        case ListeningRecording.kind: self = .listening
        case PackReceipt.kind: self = .packs
        case DecisionAudience.kind: self = .updates
        case BeforeRule.kind: self = .before
        case WaitBoard.kind: self = .waits
        case BlindTrial.kind: self = .trials
        case TogetherPlan.kind: self = .days
        case PlanB.kind: self = .planB
        case ReturnWindow.kind: self = .returnWindows
        case DispatchPlan.kind: self = .dispatch
        case FigureReview.kind: self = .figures
        case BriefReview.kind, BriefVersion.kind, BriefAccess.kind: self = .briefReview
        case PaperChecklist.kind, PaperReturnAccess.kind: self = .paperReturn
        case WatchEntry.kind, WatchCopy.kind: self = .watchlist
        case MemoryPolicy.kind, MemoryFollow.kind, MemoryPriorities.kind, MemoryResolution.kind, MemoryOriginReview.kind, MemoryEntry.kind, MemoryFile.kind,
             MemoryCollectionLink.kind, MemoryHandoff.kind, MemoryAlias.kind, "agentMemoryGrant": self = .memory
        case ListeningMedia.kind, ListeningCaptions.kind: self = .listeningFiles
        case CanvasBoard.kind: self = .canvases
        case OutcomeGoal.kind: self = .goals
        case TransformRule.kind: self = .transforms
        case WorkshopRecipe.kind, WorkshopRun.kind: self = .workshop
        case RehearsalCard.kind: self = .rehearsal
        case WorkerQuestion.kind, WorkerChoice.kind: self = .workerQuestions
        case ShowOrder.kind: self = .shows
        case ShowLive.kind: self = .liveShow
        case Manuscript.kind: self = .manuscripts
        case ManuscriptVersion.kind, WritingReview.kind: self = .writingHistory
        case PersonRecord.kind: self = .people
        case WorkHours.kind: self = .hours
        case TableWorkbook.kind, TableSource.kind: self = .tables
        case WorkDesk.kind: self = .desks
        case VisualProof.kind, ProofImage.kind: self = .proofs
        case TaskViewRule.kind: self = .views
        case TriageTemplate.kind: self = .templates
        case Playbook.kind: self = .playbooks
        case "agentProfile", "teamMember": self = .connections
        case "agentRun", "agentHookCursor", "workerSummary": self = .runs
        case "routine", "routineRun", "readingReceipt": self = .routines
        case "meterTarget", "usageImport": self = .usage
        case "preferences": self = .preferences
        case "dashboardLayout": self = .layouts
        default: self = .other
        }
    }
}

extension SHA256.Digest {
    var backupHex: String { map { String(format: "%02x", $0) }.joined() }
}

struct BackupInventory: Codable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let count: Int
        let digest: String
    }
    let entries: [BackupCategory: Entry]

    /// Only read our own workspace or a snapshot we have just generated.
    /// User-selected SQLite files always pass through ArchiveBackup first.
    static func scan(_ file: URL, copy: Bool) throws -> BackupInventory {
        let failure = DaymarkError("Daymark could not read the database. Check its location and try again.")
        var raw: OpaquePointer?
        let path = copy ? file.absoluteString + "?mode=ro&immutable=1" : file.path
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | (copy ? SQLITE_OPEN_URI : 0)
        let status = sqlite3_open_v2(path, &raw, flags, nil)
        defer { if let raw { sqlite3_close_v2(raw) } }
        guard status == SQLITE_OK, let handle = raw else { throw failure }
        sqlite3_busy_timeout(handle, 3000)
        let setup = "PRAGMA trusted_schema = OFF; PRAGMA query_only = ON;"
        guard sqlite3_exec(handle, setup, nil, nil, nil) == SQLITE_OK else { throw failure }
        if copy { try checkIntegrity(handle) }

        // A single ordered statement sees one SQLite snapshot. Hash the actual
        // bytes so edits with unchanged record counts also appear in the report.
        var statement: OpaquePointer?
        let sql = "SELECT kind,id,json FROM records ORDER BY kind,id"
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw failure
        }
        defer { sqlite3_finalize(statement) }
        var hashes = [BackupCategory: SHA256]()
        var counts = [BackupCategory: Int]()
        while true {
            try Task.checkCancellation()
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let key = sqlite3_column_text(statement, 0) else { throw failure }
            let group = BackupCategory(kind: String(cString: key))
            counts[group, default: 0] += 1
            var hash = hashes[group] ?? SHA256()
            for column in 0...Int32(2) {
                guard let bytes = sqlite3_column_blob(statement, column) else { throw failure }
                let count = sqlite3_column_bytes(statement, column)
                withUnsafeBytes(of: count.bigEndian) { hash.update(bufferPointer: $0) }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: bytes, count: Int(count)))
            }
            hashes[group] = hash
        }
        return BackupInventory(entries: Dictionary(uniqueKeysWithValues: hashes.map { key, hash in
            (key, Entry(count: counts[key, default: 0], digest: hash.finalize().backupHex))
        }))
    }

    /// With a one-error limit, SQLite returns exactly one 'ok' row on success.
    static func checkIntegrity(_ handle: OpaquePointer) throws {
        let failure = DaymarkError("The SQLite integrity check failed. Try another complete Daymark backup.")
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "PRAGMA integrity_check(1)", -1, &raw, nil) == SQLITE_OK,
              let statement = raw else { throw failure }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let result = sqlite3_column_text(statement, 0),
              String(cString: result) == "ok", sqlite3_step(statement) == SQLITE_DONE else { throw failure }
    }
}
