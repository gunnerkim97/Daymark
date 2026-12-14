#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Hidden windows only. Synthetic audio always uses a muted player.
    func listeningChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0, window.frame.maxX < 0,
              window.frame.maxY < 0 else { throw DaymarkError("Require an offscreen listening fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("listening.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let audio = try ListeningFixture.install(local, long: false)
        guard let media = local.item(ListeningMedia.self, id: audio.id), let next = audio.open.first,
              let captions = try db.get(ListeningCaptions.self, id: audio.id) else { throw DaymarkError("Missing listening fixture.") }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(360))
            return panel
        }
        for width: CGFloat in [234, 530] {
            let panel = try await host(ListeningWidget().frame(width: width, height: 200))
            defer { panel.orderOut(nil) }
            try await click(panel, x: width - 25, y: 187)
            try expect(local.location == Location(page: .listening, id: audio.id, section: .listeningOpen(next.id)),
                       "Listening count opens the exact review filter at \(width) points")
            try await click(panel, x: 91, y: 145)
            try expect(local.location.section == .listeningClip(next.id), "Waveform opens the first unresolved interval")
            try await click(panel, x: 92, y: 64)
            try expect(local.location.section == .listeningClip(audio.open[1].id), "Listening row opens its precise clip")
        }
        let player = ListeningPlayer(duration: audio.duration, muted: true)
        defer { player.pause() }
        var selected: UUID?
        var shortcuts = 0
        let wave = ListeningWaveform(recording: audio, peaks: media.peaks, player: player, open: { selected = $0.id },
                                     mark: { shortcuts += 1 }, play: {})
        let panel = try await host(wave.frame(width: 600, height: 120))
        defer { panel.orderOut(nil) }
        try await click(panel, x: 135, y: 110)
        try expect(selected == next.id, "A waveform flag opens its matching quote")
        try await click(panel, x: 300, y: 58)
        try expect(player.position == 60_000 && !player.playing, "Click seeks to exact time without autoplay")
        try await fixtureDrag(panel, from: .init(x: 320, y: 50), to: .init(x: 220, y: 50))
        try expect(player.selection == ListeningSpan(44_000, 64_000), "Backward drag selects a playable interval")
        func press(_ text: String, code: UInt16) throws {
            guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                 characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code),
                  let pad = panel.firstResponder as? ListeningPad.Surface else { throw DaymarkError("Waveform lost keyboard focus") }
            pad.keyDown(with: key)
        }
        try press("m", code: 46)
        try press("i", code: 34)
        try press("", code: 124)
        try press("o", code: 31)
        try press("l", code: 37)
        try expect(shortcuts == 1 && player.selection == ListeningSpan(44_000, 45_000) && player.looping,
                   "Focused waveform accepts M, I, arrows, O and L")
        panel.orderOut(nil)
        let timeline = ListeningTimeline(captions)
        var listened: ListeningCue?
        let text = ListeningTranscript(timeline: timeline, player: player, compact: false, chooseCaptions: {},
                                       listen: { listened = $0 }, quote: { _ in })
        player.reset()
        let transcript = try await host(text.frame(width: 502, height: 348))
        defer { transcript.orderOut(nil) }
        try await click(transcript, x: 134, y: 282)
        try expect(listened == captions.cues[0], "Caption click resolves to its own interval")
        transcript.orderOut(nil)
        let link = DaymarkLink.clip(audio.id, next.id)
        try local.open(link)
        let desk = try await host(ListeningPage().frame(width: 520, height: 456))
        defer { desk.orderOut(nil) }
        try await key(desk, "b", code: 11, flags: .command)
        let after = try read.get(ListeningRecording.self, id: audio.id)
        let marks = after?.clips.filter { $0.span == ListeningSpan(next.span.start) }
        try expect(marks?.count == 1, "Command-B marks the precise paused deep-link time")
        local.undoNotice()
        try expect(try read.get(ListeningRecording.self, id: audio.id) == audio, "Undo restores the recording after relaunch")
        try await key(desk, "\u{f703}", code: 124, flags: [.command, .option])
        try await key(desk, "b", code: 11, flags: .command)
        let advanced = try read.get(ListeningRecording.self, id: audio.id)
        try expect(advanced?.clips.contains { $0.span == ListeningSpan(next.span.start + 5000) } == true,
                   "Command-Option-Right moves the marker five seconds")
        local.undoNotice()
        let visits = local.history.count
        try local.open(link)
        try await Task.sleep(for: .milliseconds(300))
        try await key(desk, "b", code: 11, flags: .command)
        let repeated = try read.get(ListeningRecording.self, id: audio.id)
        try expect(local.history.count == visits && repeated?.clips.contains { $0.span == ListeningSpan(next.span.start) } == true,
                   "Reopening a clip seeks again without duplicating history")
        local.undoNotice()
        desk.orderOut(nil)
        let share = try await host(ListeningSharing(recording: audio, captions: captions, selection: next.span))
        defer { share.orderOut(nil) }
        try await key(share, "\r", code: 36, flags: [])
        try expect(try read.get(ListeningCaptions.self, id: audio.id)?.shared == nil, "Return alone never shares a transcript")
        try await click(share, x: 428, y: 33)
        guard let allowed = try read.get(ListeningCaptions.self, id: audio.id), let grant = allowed.shared else {
            throw DaymarkError("Expected approved excerpt")
        }
        try expect(try allowed.sharedCues(grant: grant.id, duration: audio.duration) == [captions.cues[3]],
                   "A reviewed grant exposes exactly the previewed caption")
        share.orderOut(nil)
        let revoke = try await host(ListeningSharing(recording: audio, captions: allowed, selection: next.span))
        defer { revoke.orderOut(nil) }
        try await click(revoke, x: 80, y: 33)
        try expect(try read.get(ListeningCaptions.self, id: audio.id)?.shared == nil, "Stop sharing revokes caption access")
        revoke.orderOut(nil)
        player.select(ListeningSpan(119_100, 119_700))
        player.toggleLoop()
        player.play(audio, media: media)
        for _ in 0..<80 where player.loading { try await Task.sleep(for: .milliseconds(50)) }
        try expect(player.playing, "Verified synthetic audio starts muted")
        var previous = player.position, restarts = 0
        for _ in 0..<40 where restarts < 2 {
            try await Task.sleep(for: .milliseconds(70))
            if player.position < previous { restarts += 1 }
            previous = player.position
        }
        try expect(restarts == 2 && player.playing && (119_100..<119_700).contains(player.position),
                   "Muted playback loops a selected range across multiple passes")
        player.toggleLoop()
        player.seek(119_780)
        try await Task.sleep(for: .milliseconds(900))
        try expect(!player.playing && player.position == audio.duration, "Natural completion stops at exact duration")
        let file = folder.appendingPathComponent("generated.wav")
        try Data("Different".utf8).write(to: file)
        player.play(audio, media: media)
        try await Task.sleep(for: .milliseconds(350))
        try expect(player.failure != nil && !player.playing, "Changed media is blocked on a fresh play")
        let oldOrder = local.prefs.order.filter { $0 != .listening }
        local.prefs.order = oldOrder
        local.reload()
        try expect(local.prefs.order.contains(.listening), "Older dashboard arrangements gain Listening")
        local.prefs.hiddenWidgets.insert(.listening)
        try local.open(link)
        try expect(local.page == .listening && !local.prefs.widgets.contains(.listening), "A hidden widget preserves clip links")
        local.prefs.hiddenWidgets.remove(.listening)
        local.prefs.disabled.insert(.listening)
        do { try local.open(link); throw DaymarkError("Disabled clip link opened.") }
        catch let error as DaymarkError where error.message.contains("Enable") { }
        try expect(local.page == .dashboard && !local.prefs.widgets.contains(.listening), "Disabling Listening hides page and widget")
        try expect(try read.get(ListeningRecording.self, id: audio.id) == audio, "Changing files and disabling preserve authored clips")
    }
}
#endif
