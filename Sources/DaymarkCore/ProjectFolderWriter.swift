import Foundation

/// Only links created here point to files. Imported task and note text is
/// literal Markdown content, never a live remote image or HTML element.
struct ProjectFolderWriter {
    private struct Page {
        let title: String
        let file: String

        init(number: Int, title: String) {
            self.title = ProjectFolderWriter.inline(title)
            var stem = ""
            for char in title.unicodeScalars {
                if CharacterSet.alphanumerics.contains(char) {
                    guard stem.utf8.count + char.utf8.count <= 72 else { break }
                    stem.unicodeScalars.append(char)
                } else if !stem.isEmpty && !stem.hasSuffix("-") {
                    stem.append("-")
                }
            }
            while stem.hasSuffix("-") { stem.removeLast() }
            file = String(format: "%03d", number) + (stem.isEmpty ? "" : "-" + stem) + ".md"
        }

        func link(folder: String) -> String {
            // The generated filename contains only letters, digits, hyphens
            // and an extension. Keep Unicode readable in plain-text editors.
            "[\(title)](\(folder)/\(file))"
        }
    }

    private let plan: ProjectFolderReview
    private let projects: [Page]
    private let notes: [ProjectFolderReview.LinkedNote]
    private let notePages: [Page]
    private let taskTitles: [UUID: String]
    private let noteIndex: [UUID: [Int]]

    init(plan: ProjectFolderReview, selectedNotes: [ProjectFolderReview.LinkedNote]) throws {
        var validate = ArchiveContent()
        validate.projects = plan.groups.compactMap(\.project)
        validate.tasks = plan.groups.flatMap { $0.open + $0.completed }
        validate.notes = selectedNotes.map(\.note)
        try validate.validate()
        self.plan = plan
        projects = plan.groups.enumerated().map { Page(number: $0.offset + 1, title: $0.element.title) }
        notes = selectedNotes
        notePages = notes.enumerated().map { Page(number: $0.offset + 1, title: $0.element.title) }
        taskTitles = Dictionary(uniqueKeysWithValues: validate.tasks.map { ($0.id, Self.inline($0.title)) })
        var lookup = [UUID: [Int]]()
        for (index, entry) in selectedNotes.enumerated() {
            for link in entry.links { lookup[link.id, default: []].append(index) }
        }
        noteIndex = lookup
    }

    func preview(_ id: UUID?) throws -> String {
        guard let index = plan.groups.firstIndex(where: { $0.id == id }) else {
            throw DaymarkError("Choose a project from this review.")
        }
        return try projectText(group: plan.groups[index], page: projects[index], limit: ArchiveIO.maximumBytes)
    }

    func write(to parent: URL) throws -> URL {
        let manager = FileManager.default
        let token = UUID().uuidString
        let staging = parent.appendingPathComponent(".Daymark-\(token)", isDirectory: true)
        let label = "Daymark projects \(Self.day(plan.capturedAt)) \(token.prefix(8))"
        let output = parent.appendingPathComponent(label, isDirectory: true)
        func folder(_ url: URL) throws {
            try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        let items = staging.appendingPathComponent("Projects", isDirectory: true)
        let library = staging.appendingPathComponent("Notes", isDirectory: true)
        var remaining = ArchiveIO.maximumBytes
        func write(_ text: String, to url: URL) throws {
            guard text.utf8.count <= remaining else { throw Self.tooLarge }
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            remaining -= text.utf8.count
        }
        try folder(staging)
        do {
            try folder(items)
            if !notes.isEmpty { try folder(library) }
            var index = "# Daymark projects\n\nSaved \(Self.day(plan.capturedAt))\n\n"
            index += "| Project | Open |"
            if plan.withCompleted { index += " Completed |" }
            index += " Minutes left |\n| --- | ---: |" + (plan.withCompleted ? " ---: |" : "") + " ---: |\n"
            for (i, group) in plan.groups.enumerated() {
                let page = projects[i]
                let minutes = group.open.reduce(0) { $0 + $1.duration }
                index += "| \(page.link(folder: "Projects")) | \(group.openCount) |"
                if plan.withCompleted { index += " \(group.completedCount) |" }
                index += " \(minutes) |\n"
                guard index.utf8.count <= remaining else { throw Self.tooLarge }
                try write(projectText(group: group, page: page, limit: remaining), to: items.appendingPathComponent(page.file))
            }
            if !notes.isEmpty { index += "\n## Selected notes\n\n" }
            for (i, entry) in notes.enumerated() {
                let page = notePages[i]
                index += "- \(page.link(folder: "Notes"))\n"
                guard index.utf8.count <= remaining else { throw Self.tooLarge }
                try write(Self.noteText(entry), to: library.appendingPathComponent(page.file))
            }
            try write(index, to: staging.appendingPathComponent("Index.md"))
            try manager.moveItem(at: staging, to: output)
            return output
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
    }

    private static let tooLarge = DaymarkError("The folder exceeds 64 MB. Choose fewer projects or notes.")

    private static func day(_ value: Date) -> String {
        AgentUsageReport.dayKey(value, calendar: Calendar(identifier: .gregorian))
    }

    /// Escape special Markdown characters in labels, including table
    /// separators, image markers, link brackets and angle brackets.
    private static func inline(_ text: String) -> String {
        let special = CharacterSet(charactersIn: "\\\u{60}*_{}[]()<>|!#~=:$&")
        var result = ""
        for scalar in text.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                result += " "
            } else {
                if special.contains(scalar) { result += "\\" }
                result.unicodeScalars.append(scalar)
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func literal(_ text: String) -> String {
        // Indentation also protects text containing embedded fence delimiters.
        var result = "    "
        for character in text {
            if character.isNewline { result += "\n    " }
            else { result.append(character) }
        }
        return result
    }

    static func noteText(_ entry: ProjectFolderReview.LinkedNote) -> String {
        let note = entry.note
        var text = "[All projects](../Index.md)\n\n# \(inline(note.title))\n\n"
        if !note.tags.isEmpty { text += "- **Tags**  \(note.tags.map(inline).joined(separator: ", "))\n" }
        text += "\n## Linked tasks\n\n"
        for link in entry.links {
            let page = Page(number: link.page, title: link.project)
            text += "- \(inline(link.title)) in \(page.link(folder: "../Projects"))\n"
        }
        if entry.shared { text += "\nThis note also refers to tasks outside this folder.\n" }
        if let decision = note.decision, let state = entry.decisionState {
            text += "\n## Decision\n\n"
            text += "- **Topic**  \(inline(decision.topic))\n"
            text += "- **Revision**  \(decision.number)\n"
            text += "- **Status**  \(state.rawValue.capitalized)\n"
            if let review = decision.reviewOn { text += "- **Review on**  \(day(review))\n" }
        }
        if let url = note.sourceURL { text += "\n## Source\n\n\(literal(url))\n" }
        if !note.body.isEmpty { text += "\n## Text\n\n\(literal(note.body))\n" }
        return text
    }

    private func projectText(group: ProjectFolder.Group, page: Page, limit: Int) throws -> String {
        var contents = "[All projects](../Index.md)\n\n# \(page.title)\n\n"
        if let project = group.project {
            if !project.details.isEmpty { contents += Self.literal(project.details) + "\n\n" }
            let marks = (project.milestones ?? []).filter { plan.withCompleted || !$0.isDone }.sorted { $0.day < $1.day }
            if !marks.isEmpty {
                contents += "## Milestones\n\n"
                for mark in marks {
                    contents += "- \(mark.isDone ? "[x]" : "[ ]") **\(Self.inline(mark.title))**\n"
                    contents += "  - Target  \(Self.day(mark.day))\n"
                    if let id = mark.taskID, let title = taskTitles[id] { contents += "  - Task  \(title)\n" }
                    guard contents.utf8.count <= limit else { throw Self.tooLarge }
                }
                contents += "\n"
            }
        }
        contents += "## Open tasks\n\n"
        if group.open.isEmpty { contents += "No open tasks.\n\n" }
        for task in group.open + group.completed {
            if task.id == group.completed.first?.id { contents += "## Completed tasks\n\n" }
            contents += try taskText(task, limit: limit - contents.utf8.count)
        }
        return contents
    }

    private func taskText(_ task: WorkItem, limit: Int) throws -> String {
        var text = "### \(Self.inline(task.title))\n\n"
        if let completed = task.completedAt { text += "- **Completed**  \(Self.day(completed))\n" }
        if let date = task.day {
            text += "- **Planned**  \(Self.day(date))"
            if let clock = task.minute { text += String(format: "  %02d:%02d", clock / 60, clock % 60) }
            text += "\n"
        }
        if let date = task.deadline { text += "- **Deadline**  \(Self.day(date))\n" }
        text += "- **Estimate**  \(task.duration) min\n"
        if task.priority > 0 { text += "- **Priority**  \(["None", "Low", "Medium", "High"][task.priority])\n" }
        if !task.tags.isEmpty { text += "- **Tags**  \(task.tags.map(Self.inline).joined(separator: ", "))\n" }
        if let part = task.part { text += "- **Sequence**  \(part.label)\n" }
        if !task.isDone && task.progress != .todo { text += "- **Progress**  \(task.progressLabel)\n" }
        if task.repetition != .never { text += "- **Repeat**  \(Self.repeatText(task))\n" }
        for prerequisite in task.waitsFor {
            text += "- **Waits for**  \(taskTitles[prerequisite] ?? "Task outside this export")\n"
        }
        for index in noteIndex[task.id] ?? [] {
            text += "- **Linked note**  \(notePages[index].link(folder: "../Notes"))\n"
            guard text.utf8.count <= limit else { throw Self.tooLarge }
        }
        if !task.steps.isEmpty {
            text += "\n"
            for step in task.steps {
                text += "- \(step.isDone ? "[x]" : "[ ]") \(Self.inline(step.title))\n"
                guard text.utf8.count <= limit else { throw Self.tooLarge }
            }
        }
        if plan.withTaskNotes && !task.notes.isEmpty {
            text += "\n#### Task notes\n\n\(Self.literal(task.notes))\n"
        }
        text += "\n"
        guard text.utf8.count <= limit else { throw Self.tooLarge }
        return text
    }

    private static func repeatText(_ task: WorkItem) -> String {
        guard let rule = task.recurrence, rule.isCustom else { return task.repeatLabel }
        var line = rule.every == 1 ? task.repetition.rawValue.capitalized :
            "Every \(rule.every) \(task.repetition.units)"
        if !rule.month.needsWeekday && !rule.weekdays.isEmpty {
            line += " on " + rule.weekdays.map { $0.rawValue.capitalized }.joined(separator: ", ")
        }
        if rule.basis == .completion { line += " after completion" }
        switch rule.month {
        case .sameDay: break
        case .lastDay: line += " on the last day"
        case .firstWeekday: line += " on the first weekday"
        case .lastWeekday: line += " on the last weekday"
        case .first, .second, .third, .fourth, .last:
            if let weekday = rule.weekdays.first {
                line += " on the " + rule.month.rawValue + " " + weekday.rawValue.capitalized
            }
        }
        if let until = rule.until { line += " through \(day(until))" }
        if let remaining = rule.remaining { line += " (\(remaining) remaining)" }
        return line
    }
}
