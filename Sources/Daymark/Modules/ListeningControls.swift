import SwiftUI
import DaymarkCore

struct ListeningControls: View {
    let recording: ListeningRecording
    let media: ListeningMedia?
    @ObservedObject var player: ListeningPlayer
    let compact: Bool
    let short: Bool
    let open: (ListeningClip) -> Void
    let mark: () -> Void
    let annotate: (ListeningSpan) -> Void
    let relink: () -> Void
    @State private var editingRange = false

    private var active: Bool { player.playing || player.loading }

    private func play() {
        guard media != nil && player.failure == nil else { return }
        if active { player.pause() }
        else { player.play(recording, media: media) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: short ? 6 : 10) {
            if let media, player.failure == nil {
                ListeningWaveform(recording: recording, peaks: media.peaks, player: player,
                                  open: open, mark: mark, play: play)
                    .frame(height: short ? 68 : compact ? 92 : 108)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.slash").font(.title2).foregroundStyle(.amber)
                    Text(player.failure ?? "Relink the original file to listen. Your clips are still available.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Relink audio…", action: relink).fixedSize()
                }.frame(minHeight: 46)
            }
            HStack(spacing: compact ? 6 : 10) {
                transport
                currentTime
                if !compact {
                    Button("Range…") { editingRange = true }
                        .help("Select a range or jump to a time (⌘R)")
                }
                Spacer(minLength: 0)
                if !compact { rate }
                loop
                Button("Mark", systemImage: "bookmark", action: mark)
                    .keyboardShortcut("b").help("Add a point marker at the playhead (⌘B)")
                Button("Clip…", systemImage: "scissors") { annotate(player.span) }
                    .keyboardShortcut("e").help("Save the selection or enter exact times (⌘E)")
                    .buttonStyle(.borderedProminent)
            }
        }.panel(padding: short ? 10 : 14)
            .onChange(of: media) { player.relinked() }
    }

    private var transport: some View {
        HStack(spacing: compact ? 3 : 7) {
            IconButton("Back 5 seconds (⌘⌥←)", "gobackward.5") { player.seek(player.position - 5000) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button(action: play) {
                Image(systemName: player.loading ? "stop.fill" : player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.paper)
                    .frame(width: short ? 31 : 37, height: short ? 31 : 37)
                    .background(media == nil || player.failure != nil ? Color.mutedInk.opacity(0.42) : .tide, in: Circle())
            }.buttonStyle(.plain).disabled(media == nil || player.failure != nil)
                .keyboardShortcut("p", modifiers: [.command, .option])
                .accessibilityLabel(player.loading ? "Cancel audio check" : player.playing ? "Pause" : "Play")
                .help(player.loading ? "Cancel audio check" : player.playing ? "Pause (⌘⌥P)" : "Check local file and play (⌘⌥P)")
            IconButton("Forward 5 seconds (⌘⌥→)", "goforward.5") { player.seek(player.position + 5000) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
    }

    private var currentTime: some View {
        Button { editingRange = true } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(ListeningSpan.time(player.position)).font(.system(size: 16, weight: .semibold))
                        if !compact || recording.duration < 3_600_000 {
                            Text("/").foregroundStyle(.mutedInk)
                            Text(ListeningSpan.time(recording.duration)).foregroundStyle(.mutedInk)
                        }
                    }.monospacedDigit()
                    if player.loading { Text("Checking audio").font(.caption).foregroundStyle(.mutedInk) }
                    else if let anchor = player.anchor {
                        Text("In " + ListeningSpan.time(anchor, exact: true)).font(.caption).monospacedDigit().foregroundStyle(.brand)
                    } else if let selection = player.selection {
                        if compact, let end = selection.end, selection.label.count > 17 {
                            Text("Range " + ListeningSpan.time(end - selection.start, exact: end - selection.start < 1000))
                                .font(.caption).monospacedDigit().foregroundStyle(.brand)
                        } else {
                            Text(selection.label).font(.caption).monospacedDigit().foregroundStyle(.brand).lineLimit(1)
                        }
                    } else if compact && recording.duration >= 3_600_000 {
                        Text("of " + ListeningSpan.time(recording.duration)).font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                }
                if compact { Image(systemName: "chevron.down").font(.caption).foregroundStyle(.mutedInk) }
            }.frame(height: 35).contentShape(Rectangle())
        }.buttonStyle(.plain).keyboardShortcut("r")
            .help("Jump to a time or select a range (⌘R)").accessibilityLabel("Set playhead or range")
            .accessibilityValue(player.span.label)
            .popover(isPresented: $editingRange) { ListeningRangeEditor(player: player) }
    }

    private var rate: some View {
        Picker("Playback speed", selection: $player.rate) {
            ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { speed in
                Text(String(format: "%g×", speed)).tag(speed)
            }
        }.labelsHidden().frame(width: 73).help("Playback speed")
    }

    private var loop: some View {
        Button(action: { player.toggleLoop() }) {
            Label(player.looping ? "Loop on" : "Loop", systemImage: "repeat")
                .foregroundStyle(player.looping ? Color.tide : .ink)
        }.keyboardShortcut("l").disabled(!player.canLoop || media == nil || player.failure != nil)
            .help("Repeat a range of at least 0.2 seconds (⌘L)")
            .accessibilityValue(player.looping ? "On" : "Off")
    }
}

struct ListeningTimes: View {
    @Binding var start: String
    @Binding var end: String
    let duration: Int

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            field("Start", "00:00", $start)
            field("End", "Optional", $end)
            VStack(alignment: .leading, spacing: 5) {
                Text("Audio length").fixedSize().font(.callout).foregroundStyle(.mutedInk)
                Text(ListeningSpan.time(duration, exact: true)).padding(.top, 3).monospacedDigit()
            }
        }
    }

    private func field(_ title: String, _ hint: String, _ input: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.mutedInk)
            TextField(hint, text: input).textFieldStyle(.roundedBorder).monospacedDigit().accessibilityLabel(title)
        }
    }

    static func parse(_ start: String, _ end: String, duration: Int) throws -> ListeningSpan {
        let final = end.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = ListeningSpan.milliseconds(final)
        guard let first = ListeningSpan.milliseconds(start.trimmingCharacters(in: .whitespacesAndNewlines)),
              final.isEmpty || last != nil else {
            throw DaymarkError("Enter minutes and seconds, like 03:42.500. Include hours for longer recordings.")
        }
        let span = ListeningSpan(first, last)
        try span.check(duration: duration)
        return span
    }
}

private struct ListeningRangeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: ListeningPlayer
    @State private var start: String
    @State private var end: String
    @State private var issue: String?

    init(player: ListeningPlayer) {
        self.player = player
        _start = State(initialValue: ListeningSpan.time(player.span.start, exact: true))
        _end = State(initialValue: player.span.end.map { ListeningSpan.time($0, exact: true) } ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Jump to a time or range").font(.headline)
            ListeningTimes(start: $start, end: $end, duration: player.duration)
            Text(issue ?? "Use minutes and seconds, like 03:42.500. Leave End blank to clear the range.")
                .font(.callout).foregroundStyle(issue == nil ? Color.mutedInk : .coral).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Clear end") { end = "" }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Set") {
                    do {
                        let span = try ListeningTimes.parse(start, end, duration: player.duration)
                        if span.end != nil { player.pause() }
                        player.select(span)
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 360)
    }
}

struct ListeningShortcuts: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Playback shortcuts").font(.title3.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 23, verticalSpacing: 8) {
                row("⌘O", "Add a recording")
                row("⌘⌥P", "Play or pause")
                row("⌘⌥←   ⌘⌥→", "Move five seconds")
                row("⌘B", "Mark the current position")
                row("⌘R", "Jump or set a precise range")
                row("⌘L", "Toggle looping")
                row("⌘E", "Save a clip with a note")
            }
            Divider()
            Text("After clicking the waveform").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 23, verticalSpacing: 8) {
                row("Space", "Play or pause")
                row("←   →", "Move one second, or 0.1 with Shift")
                row("M", "Mark a point while playing")
                row("I   O", "Set the start, then the end")
                row("L", "Toggle looping")
                row("Esc", "Clear the range")
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 420).background(.canvas).foregroundStyle(.ink)
    }

    private func row(_ key: String, _ title: String) -> some View {
        GridRow {
            Text(key).fontWeight(.medium).foregroundStyle(.tide).frame(width: 100, alignment: .trailing)
            Text(title)
        }
    }
}
