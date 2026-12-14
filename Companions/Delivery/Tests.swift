import Darwin
import Foundation

/// Build with Model.swift alone. The default run creates a fresh disposable
/// folder. Optional check mode only reads an explicitly chosen pair of paths.
@main enum DeliveryTests {
    struct Failed: LocalizedError {
        let line: Int
        var errorDescription: String? { "Delivery check failed at line \(line)." }
    }

    static func check(_ result: @autoclosure () throws -> Bool, line: Int = #line) throws {
        if try !result() { throw Failed(line: line) }
    }

    static func rejects<T>(line: Int = #line, _ block: () throws -> T) throws {
        do { _ = try block() } catch { return }
        throw Failed(line: line)
    }

    static func main() async {
        do {
            let args = CommandLine.arguments
            if args.count == 4 && args[1] == "check" {
                let source = URL(fileURLWithPath: args[2])
                let folder = URL(fileURLWithPath: args[3], isDirectory: true)
                try DeliveryManifest.requireOutside(source, folder: folder)
                let expected = try DeliveryManifest.load(source)
                let actual = try DeliveryManifest.scan(folder)
                guard expected == actual else {
                    let changes = expected.compare(to: actual).filter { $0.kind != .identical }
                    print("Verification failed with \(changes.count) \(changes.count == 1 ? "difference" : "differences").")
                    exit(1)
                }
                let fileUnit = actual.files.count == 1 ? "file" : "files"
                let byteUnit = actual.totalBytes == 1 ? "byte" : "bytes"
                print("Verified \(actual.files.count) visible \(fileUnit) and \(actual.totalBytes) \(byteUnit).")
                return
            }
            guard args.count == 1 else {
                print("Run with no arguments or check MANIFEST FOLDER.")
                exit(2)
            }
            try documents()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            try folders(in: root)
            try await streaming(in: root)
            print("Passed Delivery manifest validation, native folder scan, comparison, modification and cancellation checks.")
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    static let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    static func documents() throws {
        func file(_ path: String, size: Int64 = 3) -> DeliveryFile {
            DeliveryFile(path: path, size: size, sha256: abc)
        }
        func parse(_ text: String) throws -> DeliveryManifest { try .decode(Data(text.utf8)) }

        let example = try DeliveryManifest(files: [file("Paris/표지 📚.txt"), file("London/Blurb")])
        try check(try example.encoded() == DeliveryManifest(files: example.files.reversed()).encoded())
        try check(try DeliveryManifest.decode(example.encoded()) == example)
        try check(try parse("{ \"files\" : [ ], \"version\" : 1 }\n").files.isEmpty)
        let record = "{\"path\":\"abc\",\"size\":3,\"sha256\":\"\(abc)\"}"
        let good = "{\"version\":1,\"files\":[\(record)]}"
        try check(try parse(good).files == [file("abc")])
        let escaped = good.replacingOccurrences(of: "abc\"", with: "\\u0061bc\"")
        try check(try parse(escaped) == parse(good))
        for bad in [
            "", "{}", "null", "{\"version\":1}", "{\"files\":[]}", good + "x", good + good,
            "{\"version\":1,\"version\":1,\"files\":[]}",
            "{\"version\":1,\"fil\\u0065s\":[],\"files\":[]}",
            "{\"version\":1,\"files\":[\(record),\(record)]}",
            "{\"version\":1,\"files\":[\(record),]}",
            "{\"version\":1,\"files\":[\(record)],\"extra\":false}",
            good.replacingOccurrences(of: "\"abc\"", with: "\"abc\",\"path\":\"other\""),
            good.replacingOccurrences(of: "\"abc\"", with: "\"\\uD800\""),
            good.replacingOccurrences(of: "\"abc\"", with: "\"\\u002e\\u002e/p\""),
            good.replacingOccurrences(of: "\"abc\"", with: "\"a\\u0000b\""),
            good.replacingOccurrences(of: "\"abc\"", with: "\"\\z\""),
            good.replacingOccurrences(of: ":1,", with: ":2,"),
            good.replacingOccurrences(of: ":1,", with: ":true,"),
            good.replacingOccurrences(of: ":1,", with: ":1.0,"),
            good.replacingOccurrences(of: ":1,", with: ":01,"),
            good.replacingOccurrences(of: ":3,", with: ":9223372036854775808,"),
            good.replacingOccurrences(of: ":3,", with: ":-1,"),
            good.replacingOccurrences(of: ":3,", with: ":3e0,"),
            good.replacingOccurrences(of: abc, with: String(abc.prefix(63))),
            good.replacingOccurrences(of: abc, with: abc.uppercased()),
            good.replacingOccurrences(of: abc, with: String(repeating: "g", count: 64))
        ] { try rejects { try parse(bad) } }
        let broken = Data(good.utf8) + Data([0xFF])
        try rejects { try DeliveryManifest.decode(broken) }
        try rejects { try DeliveryManifest.decode(Data(count: DeliveryManifest.byteLimit + 1)) }
        try rejects { try DeliveryManifest(files: Array(repeating: file("x"), count: 25_001)) }
        try rejects { try DeliveryManifest(files: [file("x", size: -1)]) }
        try rejects { try DeliveryManifest(files: [file("x", size: .max), file("y")]) }
        for bad in [
            "", "/", "a/", "a//z", "a/../z", "./a", "..", "a/.", "/tmp/a",
            "\\\\network\\a", "C:/a", "a/.\u{301}/x", ".test", "a/.ignored/b",
            "a\u{202e}txt", "a\u{2028}b", "a\u{0}b", String(repeating: "한", count: 342),
            String(repeating: "q/", count: 64) + "x"
        ] { try rejects { try DeliveryManifest(files: [file(bad)]) } }
        for pair in [["A", "a"], ["A", "a/b"], ["a/b", "a"], ["a/x", "A/y"], ["é", "e\u{301}"]] {
            try rejects { try DeliveryManifest(files: pair.map { file($0) }) }
        }
        // A file replaced at its original name is a change. Swapped contents
        // at two stable paths must not produce a spurious move.
        let f = file("a")
        let g = DeliveryFile(path: "b", size: 0, sha256: empty)
        let old = try DeliveryManifest(files: [f, g])
        let new = try DeliveryManifest(files: [file("b"), .init(path: "a", size: 0, sha256: empty)])
        try check(old.compare(to: new).map(\.kind) == [.changed, .changed])
        let duplicates = try DeliveryManifest(files: [file("a"), file("b")])
        let other = try DeliveryManifest(files: [file("a"), file("c")])
        try check(duplicates.compare(to: other).map(\.kind) == [.identical, .missing, .added])
        let unique = try DeliveryManifest(files: [file("other")])
        try check(!duplicates.compare(to: unique).contains { $0.kind == .relocated })
        try check(!unique.compare(to: duplicates).contains { $0.kind == .relocated })
    }

    static func folders(in root: URL) throws {
        let fm = FileManager.default
        let before = root.appendingPathComponent("Before")
        let after = root.appendingPathComponent("After")
        for folder in [before, after] {
            try fm.createDirectory(at: folder.appendingPathComponent("Notes"), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: folder.appendingPathComponent("Notes/index.txt"))
        }
        let oldName = "cafe\u{301} \"한국어\".txt"
        try Data().write(to: before.appendingPathComponent(oldName))
        try Data().write(to: after.appendingPathComponent("Notes/이동.txt"))
        try Data("old".utf8).write(to: before.appendingPathComponent("changed.txt"))
        try Data("new".utf8).write(to: after.appendingPathComponent("changed.txt"))
        try Data("past".utf8).write(to: before.appendingPathComponent("missing"))
        try Data("future".utf8).write(to: after.appendingPathComponent("added"))
        try fm.createDirectory(at: before.appendingPathComponent(".local"), withIntermediateDirectories: false)
        for path in [".DS_Store", ".local/child", "Notes/.config", "Hidden", "Invisible"] {
            try Data("hidden".utf8).write(to: before.appendingPathComponent(path))
        }
        try check(chflags(before.appendingPathComponent("Hidden").path, UInt32(UF_HIDDEN)) == 0)
        var info = [UInt8](repeating: 0, count: 32)
        info[8] = 0x40
        try check(setxattr(before.appendingPathComponent("Invisible").path,
                           "com.apple.FinderInfo", &info, info.count, 0, 0) == 0)
        for (path, target) in [("loop", before), ("outside", after), ("gone", root.appendingPathComponent("unknown")),
                               ("linked", after.appendingPathComponent("added"))] {
            try fm.createSymbolicLink(at: before.appendingPathComponent(path), withDestinationURL: target)
        }
        let first = try DeliveryManifest.scan(before)
        let second = try DeliveryManifest.scan(after)
        try check(first.files.count == 4 && first.totalBytes == 10)
        try check(first.files.contains(DeliveryFile(path: "Notes/index.txt", size: 3, sha256: abc)))
        try check(first.files.contains(DeliveryFile(path: oldName, size: 0, sha256: empty)))
        try check(first.files.allSatisfy { $0.path.utf8.elementsEqual($0.path.precomposedStringWithCanonicalMapping.utf8) })
        let changes = first.compare(to: second)
        try check(changes.count == 5 && Set(changes.map(\.kind)) == Set(DeliveryKind.allCases))
        try check(Set(changes.map(\.id)).count == changes.count)
        let move = changes.first { $0.kind == .relocated }
        try check(move?.before?.path == oldName && move?.after?.path == "Notes/이동.txt")
        let data = try first.encoded()
        try check(!String(decoding: data, as: UTF8.self).contains(root.path))
        let receipt = root.appendingPathComponent("Delivery.json")
        try DeliveryManifest.requireOutside(receipt, folder: before)
        try data.write(to: receipt)
        try check(try DeliveryManifest.load(receipt) == first)
        try check(try DeliveryManifest.scan(before).compare(to: first).allSatisfy { $0.kind == .identical })
        let alias = root.appendingPathComponent("alias")
        let pointer = root.appendingPathComponent("link.json")
        try fm.createSymbolicLink(at: alias, withDestinationURL: before)
        try fm.createSymbolicLink(at: pointer, withDestinationURL: receipt)
        try DeliveryManifest.requireOutside(root.appendingPathComponent("Before two.json"), folder: before)
        try DeliveryManifest.requireOutside(receipt, folder: before)
        try rejects { try DeliveryManifest.requireOutside(pointer, folder: before) }
        try rejects { try DeliveryManifest.requireOutside(before, folder: before) }
        try rejects { try DeliveryManifest.requireOutside(alias.appendingPathComponent("new.json"), folder: before) }
        try rejects { try DeliveryManifest.requireOutside(before.appendingPathComponent("Notes/file"), folder: before) }
        try rejects { try DeliveryManifest.scan(alias) }
        try rejects { try DeliveryManifest.load(pointer) }
        try rejects { try DeliveryManifest.load(before) }
        try rejects { try DeliveryManifest.scan(receipt) }
        let fifo = before.appendingPathComponent("special")
        try check(mkfifo(fifo.path, 0o600) == 0)
        try rejects { try DeliveryManifest.scan(before) }
        try rejects { try DeliveryManifest.load(fifo) }
    }

    static func streaming(in root: URL) async throws {
        let folder = root.appendingPathComponent("Streaming")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("large")
        let bytes = Data(repeating: 97, count: 5 * 1_024 * 1_024 + 127)
        try bytes.write(to: file)
        let result = try DeliveryManifest.scan(folder)
        try check(result.totalBytes == Int64(bytes.count))
        try check(result.files.first?.sha256 == "8790ae2790ba4f74414eede0b03f40fa1a3f4f1ec2788a0cbfa4dbbc05bd8735")
        let cancelled = try await Task.detached {
            do {
                _ = try DeliveryManifest.scan(folder) { _, read in
                    if read > 0 { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return false
            } catch is CancellationError { return true }
        }.value
        try check(cancelled)
        try rejects {
            try DeliveryManifest.scan(folder) { _, read in
                if read > 0 { _ = truncate(file.path, 0) }
            }
        }
        try check(try Data(contentsOf: file).isEmpty)

        // A second write of the same byte count also invalidates the read.
        try bytes.write(to: file)
        try rejects {
            try DeliveryManifest.scan(folder) { _, read in
                if read > 0 {
                    let fd = open(file.path, O_WRONLY)
                    guard fd >= 0 else { return }
                    defer { close(fd) }
                    var replacement: UInt8 = 65
                    _ = pwrite(fd, &replacement, 1, 0)
                }
            }
        }
        try check(try Data(contentsOf: file).first == 65)
    }
}
