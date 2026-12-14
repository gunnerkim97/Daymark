import Accelerate
import AVFAudio
import CryptoKit
import Foundation

/// Device-local attachment. No command, portable data or link can supply
/// or read a file path. Only the desktop picker creates these records.
public struct ListeningMedia: Record {
    public static let kind = "listeningMedia"
    public static let extensions = ["wav", "wave", "aif", "aiff", "m4a", "mp3", "caf", "flac"]
    public static let byteLimit = 256 * 1024 * 1024
    public let id: UUID
    public let peaks: Data
    private let path: String
    private let sha256: String

    private static let unavailable = DaymarkError("Audio unavailable. Relink the original local file.")
    private static let changed = DaymarkError("The audio no longer matches. Relink an identical copy or add a separate recording.")

    private static func localSize(_ file: URL, limit: Int) throws -> Int {
        guard file.isFileURL, file.host?.isEmpty != false, file.path.hasPrefix("/"), !file.path.contains("\0"),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .volumeIsLocalKey,
                                                             .fileSizeKey, .ubiquitousItemDownloadingStatusKey]),
              info.isRegularFile == true, info.volumeIsLocal == true, info.isSymbolicLink != true,
              info.ubiquitousItemDownloadingStatus != .notDownloaded,
              let size = info.fileSize, size > 0 else { throw unavailable }
        guard size <= limit else {
            throw DaymarkError("Choose a local file up to \(limit / 1024 / 1024) MB.")
        }
        return size
    }

    /// Chunked reads bound memory use during fingerprinting. Playback receives
    /// exactly the verified bytes, so replacing a path cannot redirect audio
    /// after the match. Never read media merely to show a recording or link.
    private static func read(_ file: URL, limit: Int, keep: Bool) throws -> (String, Data) {
        let size = try localSize(file, limit: limit)
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw unavailable }
        defer { try? handle.close() }
        var hash = SHA256()
        var bytes = Data()
        if keep { bytes.reserveCapacity(size) }
        var offset = 0
        while offset < size {
            try Task.checkCancellation()
            guard let chunk = try? handle.read(upToCount: min(1_048_576, size - offset)), !chunk.isEmpty else {
                throw unavailable
            }
            offset += chunk.count
            hash.update(data: chunk)
            if keep { bytes.append(chunk) }
        }
        guard (try handle.seekToEnd()) == size else { throw changed }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), bytes)
    }

    public static func captions(at file: URL, for recording: ListeningRecording) throws -> ListeningCaptions {
        guard file.pathExtension.lowercased() == "vtt" else { throw DaymarkError("Choose a .vtt file.") }
        let input: Data
        do { input = try read(file, limit: ListeningCaptions.byteLimit, keep: true).1 }
        catch { throw DaymarkError("Choose a local .vtt file up to 2 MB.") }
        return try ListeningCaptions(recording: recording, vtt: input)
    }

    public static func inspect(_ file: URL, matching original: ListeningRecording? = nil) throws -> (ListeningRecording, Self) {
        guard extensions.contains(file.pathExtension.lowercased()) else {
            throw DaymarkError("Choose WAV, AIFF, M4A, MP3, CAF or FLAC audio.")
        }
        let hash = try read(file, limit: byteLimit, keep: false).0
        if let original, !original.matches(hash) { throw changed }
        let invalid = DaymarkError("Cannot decode this audio. Choose an unprotected file up to six hours long.")
        guard let audio = try? AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false) else {
            throw invalid
        }
        let format = audio.processingFormat
        let frames = audio.length
        let length = Double(frames) * 1000 / format.sampleRate
        guard (1...8).contains(format.channelCount), (8000...192_000).contains(format.sampleRate),
              (1...Double(ListeningRecording.limit)).contains(length),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384),
              let channels = buffer.floatChannelData else { throw invalid }
        // Read each channel and keep its absolute peak per bin. Bin width in
        // frames includes the final partial bin. Silence stays exactly zero.
        let bins = min(2_048, Int(frames))
        var peaks = [UInt8](repeating: 0, count: bins)
        var done = 0
        while done < frames {
            try Task.checkCancellation()
            do { try audio.read(into: buffer, frameCount: buffer.frameCapacity) }
            catch { throw invalid }
            guard buffer.frameLength > 0 else { break }
            var cursor = 0
            while cursor < buffer.frameLength && done < frames {
                let bin = done * bins / Int(frames)
                let next = ((bin + 1) * Int(frames) + bins - 1) / bins
                let count = min(next - done, Int(buffer.frameLength) - cursor)
                for channel in 0..<Int(format.channelCount) {
                    var peak: Float = 0
                    vDSP_maxmgv(channels[channel] + cursor, 1, &peak, vDSP_Length(count))
                    if peak.isFinite { peaks[bin] = max(peaks[bin], UInt8((min(1, peak) * 255).rounded())) }
                }
                cursor += count
                done += count
            }
        }
        // Some compressed formats report a padded last frame.
        guard done > 0, Double(Int(frames) - done) <= format.sampleRate * 0.25 else { throw invalid }
        guard try read(file, limit: byteLimit, keep: false).0 == hash else { throw changed }
        let value = original ?? ListeningRecording(title: String(file.deletingPathExtension().lastPathComponent.prefix(160)),
                                                     duration: Int(length.rounded()), sha256: hash)
        guard abs(value.duration - Int(length.rounded())) <= 250 else { throw changed }
        return (value, Self(id: value.id, peaks: Data(peaks), path: file.path, sha256: hash))
    }

    public func verifiedAudio(for recording: ListeningRecording) throws -> Data {
        guard id == recording.id, recording.matches(sha256) else { throw Self.changed }
        let (hash, data) = try Self.read(URL(fileURLWithPath: path), limit: Self.byteLimit, keep: true)
        guard hash == sha256 else { throw Self.changed }
        return data
    }

    func matches(_ recording: ListeningRecording) -> Bool {
        recording.id == id && recording.matches(sha256) && (1...2_048).contains(peaks.count)
    }
}
