import Foundation
import Darwin
import UniformTypeIdentifiers

public struct DeskResource: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case folder, document, website
        public var title: String { rawValue.capitalized }
    }
    public enum Status: String, Equatable, Sendable {
        case ready, moved, edited, missing, replaced, unsupported
        public var title: String {
            switch self {
            case .ready: return "Ready"
            case .moved: return "Moved"
            case .edited: return "Changed"
            case .missing: return "Missing"
            case .replaced: return "Replaced"
            case .unsupported: return "Cannot open"
            }
        }
    }

    /// Device, inode and birth time distinguish a replaced file from its
    /// earlier namesake. Modification time and size are change hints only.
    public struct Stamp: Equatable, Codable, Sendable {
        let device: Int32
        let inode: UInt64
        let created: Int
        let createdNanos: Int
        let modified: Int
        let modifiedNanos: Int
        let size: Int64
        fileprivate init(_ info: stat, folder: Bool) {
            device = info.st_dev
            inode = info.st_ino
            created = info.st_birthtimespec.tv_sec
            createdNanos = info.st_birthtimespec.tv_nsec
            modified = folder ? 0 : info.st_mtimespec.tv_sec
            modifiedNanos = folder ? 0 : info.st_mtimespec.tv_nsec
            size = folder ? 0 : info.st_size
        }
        fileprivate func same(_ other: Self) -> Bool {
            device == other.device && inode == other.inode && created == other.created && createdNanos == other.createdNanos
        }
    }

    public struct Review: Identifiable, Equatable, Sendable {
        public let entry: DeskResource
        public let status: Status
        public let url: URL?
        fileprivate let stamp: Stamp?
        public var id: UUID { entry.id }
        public var available: Bool { url != nil && (status == .ready || status == .moved || status == .edited) }
        public var target: String {
            if let url { return url.isFileURL ? url.path : url.absoluteString }
            return entry.address
        }
        public func checked() throws -> URL {
            guard available, let url, entry.review() == self else {
                throw DaymarkError("“\(entry.title)” changed or moved. Check this desk again.")
            }
            return url
        }
    }

    public let id: UUID
    public let kind: Kind
    public let title: String
    public let address: String
    private let stamp: Stamp?
    private let bookmark: Data?

    public init(website: String, label: String = "", id: UUID = UUID()) throws {
        let text = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.webURL(text), let host = url.host else {
            throw DaymarkError("Use a full http or https address without embedded sign-in details.")
        }
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard label.count <= 140, !label.contains(where: \.isNewline) else { throw DaymarkError("Use a short website label.") }
        self.id = id
        kind = .website
        title = label.isEmpty ? host : label
        address = url.absoluteString
        stamp = nil
        bookmark = nil
    }

    private static func webURL(_ text: String) -> URL? {
        guard text.utf8.count <= 2400, !text.contains("\\"),
              !text.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }),
              let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    public init(file: URL, id: UUID = UUID()) throws {
        guard file.isFileURL else { throw DaymarkError("Select a local file or folder.") }
        let url = file.standardizedFileURL
        let (type, fingerprint) = try Self.inspect(url)
        self.id = id
        kind = type
        title = url.lastPathComponent
        address = url.path
        stamp = fingerprint
        bookmark = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Never follow an alias, launch a script, descend into an application
    /// bundle or treat an arbitrary URL scheme as a web reference.
    private static func inspect(_ target: URL) throws -> (Kind, Stamp) {
        let failure = DaymarkError("Choose a local folder or a document such as PDF, plain text, an image, an audio file or a spreadsheet.")
        guard target.isFileURL, target.host == nil || target.host?.isEmpty == true || target.host == "localhost",
              !target.path.contains(where: \.isNewline) else { throw failure }
        var info = stat()
        guard lstat(target.path, &info) == 0 else { throw DaymarkError("The selected item is no longer available.") }
        let keys: Set<URLResourceKey> = [.isAliasFileKey, .isPackageKey, .isSymbolicLinkKey, .volumeIsLocalKey, .contentTypeKey]
        let metadata = try target.resourceValues(forKeys: keys)
        guard metadata.isSymbolicLink != true, metadata.isAliasFile != true,
              metadata.isPackage != true, metadata.volumeIsLocal == true else { throw failure }
        let bits = info.st_mode & S_IFMT
        if bits == S_IFDIR { return (.folder, Stamp(info, folder: true)) }
        guard bits == S_IFREG, (info.st_mode & 0o111) == 0,
              let type = metadata.contentType, !type.conforms(to: .executable), !type.conforms(to: .script),
              !type.conforms(to: .application), !type.conforms(to: .url) else { throw failure }
        let supported: Set<String> = [
            "txt","md","markdown","rtf","csv","tsv","pdf","json","yaml","yml","log",
            "pages","numbers","key","docx","xlsx","pptx","odt","ods","odp",
            "jpeg","jpg","png","heic","webp","gif","tif","tiff","psd","afdesign","sketch",
            "wav","m4a","aac","flac","mp3","aif","aiff","mp4","mov","m4v","vtt","srt"
        ]
        guard supported.contains(target.pathExtension.lowercased()) else { throw failure }
        return (.document, Stamp(info, folder: false))
    }

    public func review() -> Review {
        func rejected(_ status: Status) -> Review { Review(entry: self, status: status, url: nil, stamp: nil) }
        if kind == .website {
            guard let url = Self.webURL(address), address == url.absoluteString else { return rejected(.unsupported) }
            return Review(entry: self, status: .ready, url: url, stamp: nil)
        }
        guard let stamp, let bookmark, address.hasPrefix("/") else { return rejected(.unsupported) }
        var stale = false
        let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                relativeTo: nil, bookmarkDataIsStale: &stale)
        let target = resolved?.standardizedFileURL ?? URL(fileURLWithPath: address)
        guard target.isFileURL, FileManager.default.fileExists(atPath: target.path) else { return rejected(.missing) }
        do {
            let (type, next) = try Self.inspect(target)
            guard type == kind, stamp.same(next) else { return rejected(.replaced) }
            let status: Status = target.path != address ? .moved : stamp == next ? .ready : .edited
            return Review(entry: self, status: status, url: target, stamp: next)
        } catch { return rejected(.unsupported) }
    }
}
