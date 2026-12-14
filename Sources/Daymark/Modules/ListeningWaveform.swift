import SwiftUI
import DaymarkCore

/// Each displayed column represents the largest measured peak in its span.
/// A zero peak contributes nothing to the center line.
struct ListeningStrip: View {
    let peaks: Data
    let progress: CGFloat
    var compact = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let count = min(peaks.count, Int(size.width / (compact ? 3 : 4)))
            guard count > 0, size.height > 0 else { return }
            let gap = size.width / CGFloat(count)
            let center = size.height / 2
            let quiet = Color.tide.opacity(contrast == .increased ? 0.65 : 0.37)
            context.fill(Path(CGRect(x: 0, y: center - 0.5, width: size.width, height: 1)), with: .color(quiet))
            var before = Path(), after = Path()
            for i in 0..<count {
                let from = i * peaks.count / count, to = (i + 1) * peaks.count / count
                guard let peak = peaks[from..<to].max(), peak > 0 else { continue }
                let height = size.height * CGFloat(peak) / 255
                let x = (CGFloat(i) + 0.5) * gap
                let bar = CGRect(x: x - gap * 0.33, y: center - height / 2, width: gap * 0.66, height: height)
                if x <= size.width * progress { before.addRoundedRect(in: bar, cornerSize: .init(width: 1.5, height: 1.5)) }
                else { after.addRoundedRect(in: bar, cornerSize: .init(width: 1.5, height: 1.5)) }
            }
            context.fill(after, with: .color(quiet))
            context.fill(before, with: .color(.tide))
        }.accessibilityHidden(true)
    }
}

extension ListeningClip {
    var tint: Color { reviewed ? .good : quote == nil ? .amber : .iris }
    var symbol: String { reviewed ? "checkmark.circle.fill" : quote == nil ? "bookmark.fill" : "quote.opening" }
}

struct ListeningWaveform: View {
    let recording: ListeningRecording
    let peaks: Data
    @ObservedObject var player: ListeningPlayer
    let open: (ListeningClip) -> Void
    let mark: () -> Void
    let play: () -> Void
    @State private var drag: ListeningSpan?

    private func fraction(_ ms: Int) -> CGFloat { CGFloat(ms) / CGFloat(recording.duration) }

    private func range(_ from: CGFloat, _ to: CGFloat, width: CGFloat) -> ListeningSpan {
        func ms(_ x: CGFloat) -> Int {
            Int((min(1, max(0, x / max(1, width))) * CGFloat(recording.duration)).rounded())
        }
        let first = ms(from), last = ms(to)
        if abs(from - to) < 4 || first == last {
            return ListeningSpan(min(recording.duration - 1, last))
        }
        return ListeningSpan(min(first, last), max(first, last))
    }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { area in
                let width = area.size.width
                let span = drag ?? player.selection
                let position = drag?.start ?? player.position
                let x = fraction(position) * width
                ZStack(alignment: .topLeading) {
                    if let span, let end = span.end {
                        let left = fraction(span.start) * width
                        RoundedRectangle(cornerRadius: 4).fill(.brand.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.brand.opacity(0.43)))
                            .frame(width: max(2, fraction(end) * width - left))
                            .offset(x: left)
                    }
                    ListeningStrip(peaks: peaks, progress: fraction(position)).padding(.top, 21).padding(.bottom, 5)
                    if let anchor = player.anchor {
                        Rectangle().fill(.brand).frame(width: 2).padding(.top, 18)
                            .offset(x: fraction(anchor) * width - 1)
                    }
                    Rectangle().fill(.ink).frame(width: 1.5).padding(.top, 19).offset(x: x - 0.75)
                    RoundedRectangle(cornerRadius: 2).fill(.ink).frame(width: 8, height: 5).offset(x: x - 4, y: 18)
                }
                .frame(width: width, height: area.size.height)
                .overlay {
                    ListeningPad { input in
                        switch input {
                        case .range(let from, let to, let ended):
                            let span = range(from, to, width: width)
                            if ended {
                                if span.end != nil { player.pause() }
                                player.select(span)
                                drag = nil
                            } else { drag = span }
                        case .step(let ms): player.seek(player.position + ms)
                        case .mark: mark()
                        case .play: play()
                        case .start: player.markIn()
                        case .end: player.markOut()
                        case .loop: if player.canLoop { player.toggleLoop() }
                        case .clear: player.clearSelection()
                        }
                    }
                }
                .help("Click to seek. Drag or use I and O to select. Space plays, M marks and L loops.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Audio waveform")
                .accessibilityValue("\(ListeningSpan.time(position, exact: true)) of \(ListeningSpan.time(recording.duration, exact: true))")
                .accessibilityAdjustableAction { direction in
                    player.seek(player.position + (direction == .increment ? 1000 : -1000))
                }
                ListeningFlags(recording: recording, width: width, open: open).frame(height: 20)
            }
            GeometryReader { area in
                ForEach(0...4, id: \.self) { n in
                    let time = recording.duration * n / 4
                    Text(ListeningSpan.time(time, exact: recording.duration < 4000))
                        .monospacedDigit().font(.caption).foregroundStyle(.mutedInk)
                        .frame(width: area.size.width / 5, alignment: n == 0 ? .leading : n == 4 ? .trailing : .center)
                        .offset(x: n == 0 ? 0 : n == 4 ? area.size.width * 0.8 : area.size.width * (CGFloat(n) / 4 - 0.1))
                }
            }.frame(height: 14).accessibilityHidden(true)
        }
    }
}

/// Closely spaced flags share a menu instead of covering each other.
private struct ListeningFlags: View {
    let recording: ListeningRecording
    let width: CGFloat
    let open: (ListeningClip) -> Void

    struct Group: Identifiable {
        let x: CGFloat
        let id: UUID
        var clips: [ListeningClip]
    }
    var groups: [Group] {
        var result = [Group]()
        for clip in recording.clips {
            let x = min(max(11, width * CGFloat(clip.span.start) / CGFloat(recording.duration)), width - 11)
            if let last = result.last, x - last.x < 26 {
                result[result.count - 1].clips.append(clip)
            } else { result.append(Group(x: x, id: clip.id, clips: [clip])) }
        }
        return result
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(groups) { group in
                if let clip = group.clips.first {
                    if group.clips.count == 1 {
                        Button { open(clip) } label: {
                            Image(systemName: clip.symbol).foregroundStyle(clip.tint)
                                .frame(width: 21, height: 19).contentShape(Rectangle())
                        }.buttonStyle(.plain).position(x: group.x, y: 10)
                            .help(clip.title + "  " + clip.span.label)
                            .accessibilityLabel("Open " + clip.title + " at " + clip.span.label)
                    } else {
                        Menu {
                            ForEach(group.clips) { item in
                                Button(item.span.label + "  " + item.title) { open(item) }
                            }
                        } label: {
                            Text("\(group.clips.count)").font(.caption.weight(.semibold))
                                .foregroundStyle(.brand).frame(width: 24, height: 18).background(.wash, in: Capsule())
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .position(x: group.x, y: 10).accessibilityLabel("Choose from \(group.clips.count) clips")
                    }
                }
            }
        }.frame(width: width, height: 20)
    }
}
