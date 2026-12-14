#if DEBUG
import SwiftUI
import AVFAudio
import DaymarkCore

@MainActor enum ListeningFixture {
    /// An isolated generated waveform with no microphone or user content.
    private static func tone(at file: URL) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000),
              let pcm = buffer.floatChannelData else { throw DaymarkError("Missing generated audio buffer.") }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let output = try AVAudioFile(forWriting: file, settings: settings)
        buffer.frameLength = 8_000
        let levels: [Double] = [0.05, 0.63, 0.96, 0.8, 0.52, 0.78, 0.55, 0.18, 0, 0.18,
                                0.8, 0.93, 0.67, 0.29, 0.54, 0.2, 0.51, 0.7, 0.86, 0.2, 0, 0.1, 0.82, 0.74]
        for second in 0..<120 {
            for frame in 0..<8_000 {
                let t = Double(second) + Double(frame) / 8000
                let shape = abs(sin(t * 1.6)) * 0.46 + abs(sin(t * 3.27)) * 0.38 + 0.12
                let level = levels[second / 5] * shape
                pcm[0][frame] = Float(sin(t * 830) * level)
            }
            try output.write(from: buffer)
        }
    }

    @discardableResult
    static func install(_ model: Workspace, long: Bool) throws -> ListeningRecording {
        guard model.isPreview else { throw DaymarkError("Expected a hidden listening fixture.") }
        let file = model.db.url.deletingLastPathComponent().appendingPathComponent("generated.wav")
        try tone(at: file)
        var (audio, media) = try ListeningMedia.inspect(file)
        audio.title = long ? "한강의 첫 배를 기다리며 들은 강변 이야기와 아침을 여는 사람들에 관한 아주 긴 인터뷰" : "The first ferry home"
        let words = long ? String(repeating: "새벽 다섯 시에 부두로 나와서 강의 색깔을 살펴보는 일부터 시작했어요. ", count: 8)
                         : "The first boat took the night shift home. Everyone else was going to work."
        let text = """
        WEBVTT

        00:03.000 --> 00:10.000
        What was the river like before the bridge opened?

        00:11.000 --> 00:18.000
        It was quiet until the bell. You could hear it from our kitchen window.

        00:20.000 --> 00:26.000
        Who was waiting at the landing that early?

        00:27.000 --> 00:36.000
        \(words)

        00:44.000 --> 00:52.000
        Sometimes my father would wave from the bow. That’s how I knew it was time to get ready.

        00:53.000 --> 01:04.000
        Was there a printed timetable?

        01:05.000 --> 01:13.000
        A board on the wall, with a little clock painted on it.

        01:16.000 --> 01:24.000
        The last trip depended on the light. In winter we left an hour earlier.

        01:25.000 --> 01:35.000
        My uncle took a photograph the week the new bridge opened.

        01:46.000 --> 01:59.000
        I can ask him if he still has the negative.
        """
        let captions = try ListeningCaptions(recording: audio, vtt: Data(text.utf8))
        let service = ListeningService(database: model.db)
        try service.add(audio, media: media, captions: captions)
        let quote = ListeningClip(quoting: captions.cues[3],
                                 title: long ? "새벽에 일을 마치고 부두로 돌아오는 사람들의 첫 배를 기다리며" : "The night shift",
                                 note: "Open the essay with the two groups passing each other.")
        let task = WorkItem(title: "Find the summer timetable")
        try model.db.storeTask(task)
        var item = ListeningClip(title: "Check the timetable", span: ListeningSpan(65_000, 73_000))
        item.taskID = task.id
        var heard = ListeningClip(title: "The bell at first light", span: ListeningSpan(11_000))
        heard.reviewed = true
        let final = try audio.saving(heard).saving(quote).saving(item)
            .saving(ListeningClip(title: "Ask for the negative", span: ListeningSpan(108_000)))
        try service.replace(audio, with: final)
        model.reload()
        return final
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat) -> (AnyView, CGSize)? {
        if name == "listeningWidget" { return (AnyView(WidgetCard(module: BoardItem(.listening))), CGSize(width: 292, height: 270)) }
        if name == "listeningKeys" { return (AnyView(ListeningShortcuts()), .zero) }
        if name == "listeningAdd" { return (AnyView(ListeningImport { _ in }), .zero) }
        if name == "listeningWide" { return (AnyView(WidgetCard(module: BoardItem(.listening))), CGSize(width: width, height: 270)) }
        guard let recording = model.items(ListeningRecording.self).first, let clip = recording.open.first else { return nil }
        switch name {
        case "listeningEditor": return (AnyView(ListeningClipEditor(recording: recording, clip: clip) { _ in }), .zero)
        case "listeningQuote": return (AnyView(ListeningQuotePicker(recording: recording, clip: clip)), .zero)
        case "listeningShare":
            guard let captions = model.item(ListeningCaptions.self, id: recording.id) else { return nil }
            return (AnyView(ListeningSharing(recording: recording, captions: captions, selection: clip.span)), .zero)
        case "listeningRequest": return (AnyView(ListeningRequest(recording: recording, clip: clip)), .zero)
        case "listeningTask": return (AnyView(ListeningTaskPicker(recording: recording, clip: clip)), .zero)
        default: return nil
        }
    }
}
#endif
