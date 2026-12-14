import XCTest
@testable import DaymarkCore

final class PlaybookTests: XCTestCase {
    private func store() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("test.sqlite"))
    }

    func testStartersHaveDurableUniqueKeysAndTypedInputs() throws {
        XCTAssertEqual(Set(Playbook.examples.map(\.id)).count, Playbook.examples.count)
        for book in Playbook.examples {
            XCTAssertEqual(try book.validated(), book)
            let input = try PromptTemplate(book.body)
            var values = [String: String]()
            for field in input.fields {
                switch field.kind {
                case .text: values[field.name] = "Proofs"
                case .number: values[field.name] = "30"
                case .date: values[field.name] = "2028-02-29"
                }
            }
            let result = try book.request(values: values)
            XCTAssertFalse(result.prompt.contains("{{"))
            XCTAssertEqual(result.role, book.role)
            XCTAssertTrue(result.noteIDs.isEmpty)
            XCTAssertNil(result.profileID)
            XCTAssertNil(result.taskID)
        }
    }

    func testRejectsMalformedAndAmbiguousTokens() throws {
        for value in ["{{}}", "{{Goal", "Goal}}", "{{label}} {{label:date}}", "{{Minutes:int}}", "{{::}}",
                      "{{bad\nlabel}}", "{{a=b}}", "{{{{name}}", "{{x}}}}", "{{:text}}", "{{a}}{{b}}{{c}}{{d}}{{e}}{{f}}{{g}}{{h}}{{i}}"] {
            XCTAssertThrowsError(try PromptTemplate(value))
        }
        let plain = try PromptTemplate("An ordinary {note}")
        XCTAssertEqual(try plain.fill([:]), "An ordinary {note}")
        XCTAssertThrowsError(try plain.fill(["Extra": "value"]))
    }

    func testNamedInputsExpandOnceWithoutInterpolatingNewText() throws {
        let template = try PromptTemplate("{{ 값 }}{{단위:text}} or {{값}}")
        XCTAssertEqual(template.fields.map(\.name), ["값", "단위"])
        XCTAssertEqual(try template.fill(["값": "{{단위}}", "단위": "일"]), "{{단위}}일 or {{단위}}")
        XCTAssertThrowsError(try template.fill(["값":"missing"]))
        XCTAssertThrowsError(try template.fill(["값":" \n", "단위":"일"]))
        let repeated = try PromptTemplate(String(repeating: "{{입력}}", count: 5))
        XCTAssertThrowsError(try repeated.fill(["입력": String(repeating: "가", count: 3900)]))
    }

    func testDateAndNumberFieldsValidateTheActualValue() throws {
        let template = try PromptTemplate("{{N:number}} pages by {{Due:date}}")
        for v in ["0", "-1", "1.4", "1000000", "+3", "four"] {
            XCTAssertThrowsError(try template.fill(["N": v, "Due": "2028-02-29"]))
        }
        for v in ["2028-02-30", "2027-02-29", "20280229", "2028-2-29", "today"] {
            XCTAssertThrowsError(try template.fill(["N": "42", "Due": v]))
        }
        XCTAssertEqual(try template.fill(["N": "42 ", "Due": "2028-02-29"]), "42 pages by 2028-02-29")
    }

    func testDraftRetainsOnlyOriginalReferencesAndConnection() throws {
        let request = AgentRequest(prompt: "before", profileID: UUID(), role: .planner, taskID: UUID(),
                                   noteIDs: [UUID(), UUID()], parentRunID: UUID(), historyLimit: 1)
        let item = Playbook(title: "Read together", role: .researcher, body: "Summarize {{Topic}}.")
        let result = try item.request(values: ["Topic": "this"], replacing: request)
        var expected = request
        expected.role = .researcher
        expected.prompt = "Summarize this."
        XCTAssertEqual(result, expected)
    }

    func testConcurrentCopiesNeverOverwriteOrDeleteAnotherEdit() throws {
        let database = try store()
        let first = PlaybookStore(database: database), second = PlaybookStore(database: try Database(url: database.url))
        let item = try first.save(Playbook(title: " Proof ", body: "Check {{Name}}"))
        XCTAssertEqual(item.title, "Proof")
        XCTAssertThrowsError(try first.save(item))
        var other = item
        other.role = .reviewer
        try second.save(other, replacing: item)
        XCTAssertThrowsError(try first.save(item, replacing: item))
        XCTAssertThrowsError(try first.delete(item))
        XCTAssertEqual(try first.get(item.id), other)
        try first.delete(other)
        XCTAssertThrowsError(try first.get(item.id))
        XCTAssertThrowsError(try first.save(Playbook.examples[0]))
        XCTAssertThrowsError(try first.delete(Playbook.examples[0]))
    }

    func testPortablePlaybookWithoutDraftOrContext() throws {
        let source = try store(), destination = try store()
        let item = try PlaybookStore(database: source).save(Playbook(title: "Title", body: "Read {{Goal}}"))
        let task = WorkItem(title: "Private sample")
        try source.save(task)
        _ = try item.request(values: ["Goal": "Sensitive detail"], replacing: AgentRequest(prompt: "", taskID: task.id))
        let export = try ArchiveIO.workspace(in: source)
        XCTAssertEqual(export.counts[.playbooks], 1)
        let data = try export.data(sections: [.playbooks])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(task.id.uuidString))
        XCTAssertFalse(text.contains("Sensitive detail"))
        let plan = try ArchiveIO.preview(data, format: .json, in: destination)
        try plan.merge(sections: [.playbooks])
        XCTAssertEqual(try destination.all(Playbook.self), [item])
        var invalid = ArchiveContent()
        invalid.playbooks = Playbook.examples
        XCTAssertThrowsError(try invalid.validate())
    }
}
