import AVFAudio
import SwiftUI
import DaymarkCore

/// One player per visible recording. Navigation and deep links change the
/// cursor only. An explicit play gesture verifies the file before playback.
@MainActor final class ListeningPlayer: ObservableObject {
    @Published private(set) var position = 0
    @Published private(set) var anchor: Int?
    @Published private(set) var selection: ListeningSpan?
    @Published private(set) var looping = false
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    @Published var rate: Float = 1 { didSet { audio?.rate = rate } }
    private var audio: AVAudioPlayer?
    private var worker: Task<Void, Never>?
    private let muted: Bool
    let duration: Int

    init(duration: Int, muted: Bool = false) {
        self.duration = duration
        self.muted = muted
    }

    deinit { worker?.cancel() }

    var span: ListeningSpan { selection ?? ListeningSpan(min(position, duration - 1)) }
    var canLoop: Bool {
        guard let selection, let end = selection.end else { return false }
        return end - selection.start >= 200
    }

    func seek(_ ms: Int) {
        let target = max(0, min(ms, duration))
        if let selection, target < selection.start || target >= (selection.end ?? selection.start) {
            clearSelection()
        }
        position = target
        audio?.currentTime = Double(target) / 1000
        if target == duration { pause() }
    }

    func select(_ span: ListeningSpan) {
        guard (try? span.check(duration: duration)) != nil else { return }
        anchor = nil
        looping = false
        seek(span.start)
        selection = span.end == nil ? nil : span
    }

    func markIn() {
        clearSelection()
        anchor = min(position, duration - 1)
    }

    func markOut() {
        guard let anchor, anchor != position else { return }
        let range = ListeningSpan(min(anchor, position), max(anchor, position))
        pause()
        select(range)
    }

    func clearSelection() {
        anchor = nil
        looping = false
        selection = nil
    }

    func toggleLoop() {
        guard canLoop, let selection else { return }
        looping.toggle()
        if looping { seek(selection.start) }
    }

    func pause() {
        worker?.cancel()
        worker = nil
        playing = false
        loading = false
        audio?.stop()
        audio = nil
    }

    func relinked() {
        pause()
        failure = nil
    }

    func reset() {
        pause()
        clearSelection()
        position = 0
        failure = nil
    }

    func play(_ recording: ListeningRecording, media: ListeningMedia?) {
        guard let media, !loading, !playing, duration == recording.duration else { return }
        failure = nil
        if position >= duration { seek(0) }
        loading = true
        let load = Task.detached(priority: .userInitiated) {
            let bytes = try media.verifiedAudio(for: recording)
            try Task.checkCancellation()
            guard let player = try? AVAudioPlayer(data: bytes), player.duration.isFinite,
                  abs(player.duration * 1000 - Double(recording.duration)) <= 250 else {
                throw DaymarkError("Could not play this recording. Check the audio format.")
            }
            player.enableRate = true
            return player
        }
        worker = Task { [weak self] in
            do {
                let player = try await withTaskCancellationHandler {
                    try await load.value
                } onCancel: { load.cancel() }
                try Task.checkCancellation()
                guard self?.begin(player) == true else { return }
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(20))
                    guard self?.refresh() == true else { return }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.pause()
                self?.failure = error.localizedDescription
            }
        }
    }

    private func begin(_ player: AVAudioPlayer) -> Bool {
        audio = player
        player.volume = muted ? 0 : 1
        player.rate = rate
        player.currentTime = Double(position) / 1000
        loading = false
        playing = player.play()
        if !playing {
            pause()
            failure = "Playback could not start. Check the selected audio output."
        }
        return playing
    }

    private func refresh() -> Bool {
        guard let audio else { return false }
        let ms = max(0, min(duration, Int(audio.currentTime * 1000)))
        if looping, let selection, let end = selection.end, ms >= end || !audio.isPlaying {
            audio.currentTime = Double(selection.start) / 1000
            position = selection.start
            if !audio.isPlaying && !audio.play() {
                pause()
                failure = "Could not restart the selected passage."
                return false
            }
        } else if !audio.isPlaying || ms >= duration {
            pause()
            clearSelection()
            position = duration
            return false
        } else {
            // A decoder can report a few milliseconds of preroll after
            // a seek. Never attribute those frames to an earlier caption.
            position = looping ? max(selection?.start ?? 0, ms) : ms
            if let end = selection?.end, ms >= end { clearSelection() }
        }
        return true
    }
}
