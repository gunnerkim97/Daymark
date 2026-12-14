import Foundation
import SQLite3

/// Read only a private snapshot of a trusted VACUUM INTO backup. Opening the
/// user's selected path via Database would update modes and enable journaling.
enum ArchiveBackup {
    static func decode(_ bytes: Data) throws -> ArchiveContent {
        let invalid = DaymarkError("Choose a complete Daymark SQLite backup created with Save backup.")
        guard bytes.starts(with: Data("SQLite format 3\0".utf8)) else { throw invalid }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("Snapshot.sqlite")
        try bytes.write(to: copy, options: .withoutOverwriting)
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(copy.absoluteString + "?mode=ro&immutable=1", &handle,
                                    SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        defer { if let handle { sqlite3_close_v2(handle) } }
        guard status == SQLITE_OK, let handle else { throw invalid }
        sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, Int32(ArchiveIO.maximumBytes))
        sqlite3_limit(handle, SQLITE_LIMIT_COLUMN, 128)
        sqlite3_limit(handle, SQLITE_LIMIT_ATTACHED, 0)
        let setup = "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA temp_store=MEMORY;"
        guard sqlite3_exec(handle, setup, nil, nil, nil) == SQLITE_OK else { throw invalid }
        func statement(_ sql: String) throws -> OpaquePointer {
            var result: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &result, nil) == SQLITE_OK, let result else { throw invalid }
            return result
        }
        // Accept only the ordinary records table and its known support objects.
        let table = try statement("""
        SELECT sql FROM sqlite_schema WHERE name='records' AND type='table'
        AND NOT EXISTS(SELECT 1 FROM sqlite_schema WHERE
          type IN ('view','trigger')
          OR (type='table' AND name NOT IN ('records','sqlite_sequence','sqlite_stat1','sqlite_stat4'))
          OR (type='index' AND name NOT IN ('sqlite_autoindex_records_1','records_recent')))
        """)
        defer { sqlite3_finalize(table) }
        guard sqlite3_step(table) == SQLITE_ROW, let ddl = sqlite3_column_text(table, 0),
              sqlite3_column_bytes(table, 0) <= 1024 else { throw invalid }
        let schema = String(cString: ddl).lowercased().filter { !$0.isWhitespace }
        guard schema == "createtablerecords(seqintegerprimarykeyautoincrement,kindtextnotnull,idtextnotnull,jsontextnotnull,unique(kind,id))"
        else { throw invalid }
        try BackupInventory.checkIntegrity(handle)
        let rows = try statement("""
        SELECT kind,id,json FROM records NOT INDEXED
        WHERE kind IN ('project','task','note','reflection','focus','researchQuestion',
                       'taskView','taskTemplate','playbook','diaryEntry','workHours','briefPlan','taskHandoff','habit','person','outcomeGoal','canvasBoard','rehearsalCard','transformRule','manuscript','showOrder','listeningRecording') ORDER BY seq DESC
        """)
        defer { sqlite3_finalize(rows) }
        let decoder = ArchiveIO.archiveDecoder()
        var result = ArchiveContent()
        var totalBytes = 0
        while true {
            switch sqlite3_step(rows) {
            case SQLITE_DONE: return result
            case SQLITE_ROW: break
            default: throw invalid
            }
            guard result.count < ArchiveIO.maximumRecords,
                  let type = sqlite3_column_text(rows, 0), let raw = sqlite3_column_text(rows, 1),
                  sqlite3_column_bytes(rows, 1) == 36,
                  let id = UUID(uuidString: String(cString: raw)),
                  let json = sqlite3_column_blob(rows, 2) else { throw invalid }
            let count = Int(sqlite3_column_bytes(rows, 2))
            totalBytes += count
            guard totalBytes <= ArchiveIO.maximumBytes else { throw invalid }
            let data = Data(bytes: json, count: count)
            func read<T: Record>(_ kind: T.Type) throws -> T {
                guard let row = try? decoder.decode(T.self, from: data), row.id == id else { throw invalid }
                return row
            }
            switch String(cString: type) {
            case Project.kind: result.projects.append(try read(Project.self))
            case WorkItem.kind: result.tasks.append(try read(WorkItem.self))
            case Note.kind: result.notes.append(try read(Note.self))
            case DailyRecord.kind: result.reflections.append(try read(DailyRecord.self))
            case FocusSession.kind: result.focusHistory.append(try read(FocusSession.self))
            case ResearchQuestion.kind: result.questions.append(try read(ResearchQuestion.self))
            case TaskViewRule.kind: result.taskViews.append(try read(TaskViewRule.self))
            case Playbook.kind: result.playbooks.append(try read(Playbook.self))
            case TriageTemplate.kind: result.taskTemplates.append(try read(TriageTemplate.self))
            case WorkHours.kind: result.workingHours.append(try read(WorkHours.self))
            case DiaryEntry.kind: result.diary.append(try read(DiaryEntry.self))
            case BriefPlan.kind: result.briefings.append(ArchiveBrief(try read(BriefPlan.self)))
            case OutcomeGoal.kind: result.goals.append(try read(OutcomeGoal.self))
            case TransformRule.kind: result.transforms.append(try read(TransformRule.self).privateCopy)
            case RehearsalCard.kind: result.rehearsal.append(try read(RehearsalCard.self))
            case Manuscript.kind: result.manuscripts.append(try read(Manuscript.self))
            case ShowOrder.kind: result.shows.append(try read(ShowOrder.self))
            case PersonRecord.kind: result.people.append(try read(PersonRecord.self))
            case Habit.kind: result.habits.append(try read(Habit.self))
            case ListeningRecording.kind: result.listening.append(try read(ListeningRecording.self))
            case CanvasBoard.kind: result.canvases.append(try read(CanvasBoard.self))
            case TaskHandoff.kind: result.bookmarks.append(try read(TaskHandoff.self))
            default: throw invalid
            }
        }
    }
}
