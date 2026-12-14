import SwiftUI
import DaymarkCore

enum ListeningAction {
    case edit(ListeningClip), task(ListeningClip), source(ListeningClip), request(ListeningClip)
    case review(ListeningClip), unlink(ListeningClip), delete(ListeningClip)
}

struct ListeningClips: View {
    @EnvironmentObject private var model: Workspace
    let recording: ListeningRecording
    @Binding var openOnly: Bool
    let selection: UUID?
    let compact: Bool
    let select: (ListeningClip) -> Void
    let handle: (ListeningAction) -> Void
    let mark: () -> Void

    var body: some View {
        let visible = openOnly ? recording.open : recording.clips
        VStack(alignment: .leading, spacing: 10) {
            if !compact {
                HStack {
                    Text("Clips").font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    ListeningFilter(recording: recording, openOnly: $openOnly)
                }
            }
            if visible.isEmpty {
                VStack(spacing: 11) {
                    Spacer(minLength: 0)
                    Text(openOnly ? "No open clips" : "Keep a moment").font(.headline)
                    if openOnly {
                        Button("See all clips") { openOnly = false }
                    } else {
                        Text("Press ⌘B to mark a point. Drag on the waveform or use ⌘R to select a range.")
                            .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                            .frame(maxWidth: 260)
                        Button("Mark now", systemImage: "bookmark", action: mark)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(visible) { clip in
                                row(clip, expanded: selection == clip.id).id(clip.id)
                            }
                        }.padding(.trailing, 3)
                    }
                    .onChange(of: selection, initial: true) {
                        if let selection { proxy.scrollTo(selection, anchor: .top) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: compact ? 10 : 14)
    }

    private func row(_ clip: ListeningClip, expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 6) {
                Button { select(clip) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: clip.symbol).foregroundStyle(clip.tint)
                            Text(clip.span.label).monospacedDigit().foregroundStyle(.mutedInk)
                        }.font(.callout.weight(.medium)).lineLimit(1)
                        Text(clip.title).font(.system(size: 14, weight: .semibold))
                            .lineLimit(expanded ? nil : 2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Jump to " + clip.span.label)
                InfoTag(clip.reviewed ? "Reviewed" : "Open", color: clip.reviewed ? .good : .amber, dense: true)
                Menu {
                    Button("Edit clip…", systemImage: "pencil") { handle(.edit(clip)) }
                    Button("Copy clip link", systemImage: "link") { model.copyLink(.clip(recording.id, clip.id)) }
                    if model.enabled(.agents), clip.quote != nil {
                        Button("Prepare agent request…", systemImage: "bubble.left") { handle(.request(clip)) }
                    }
                    if model.enabled(.tasks), clip.taskID != nil {
                        Button("Unlink task", systemImage: "link.badge.minus") { handle(.unlink(clip)) }
                    }
                    Divider()
                    Button("Delete clip…", systemImage: "trash", role: .destructive) { handle(.delete(clip)) }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize().accessibilityLabel("Actions for " + clip.title)
            }
            if expanded {
                if let quote = clip.quote {
                    Text(verbatim: quote).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 10).overlay(alignment: .leading) { Capsule().fill(.iris).frame(width: 2) }
                }
                if !clip.note.isEmpty {
                    Text(verbatim: clip.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if model.enabled(.tasks), let id = clip.taskID {
                    if let task = model.item(WorkItem.self, id: id) {
                        Button { model.editTask(task) } label: {
                            Label(task.title, systemImage: task.isDone ? "checkmark.circle" : "checklist")
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }.buttonStyle(.link).help("Open linked task")
                    } else { InfoTag("Task missing", color: .coral, dense: true) }
                }
                TagFlow(gap: 7) {
                    Button(clip.reviewed ? "Reopen" : "Mark reviewed", systemImage: clip.reviewed ? "arrow.uturn.backward" : "checkmark") {
                        handle(.review(clip))
                    }.help("Change clip review state only")
                    Button("Edit…", systemImage: "pencil") { handle(.edit(clip)) }
                    if model.enabled(.tasks), clip.taskID == nil {
                        Button("Task…", systemImage: "plus") { handle(.task(clip)) }
                    }
                    if clip.quote != nil && model.enabled(.library) {
                        if let id = clip.sourceID, model.item(Note.self, id: id) != nil {
                            Button("Open source", systemImage: "books.vertical") { model.go(.library, id: id) }
                        } else {
                            Button(clip.sourceID == nil ? "Save source…" : "Replace missing source…", systemImage: "books.vertical") {
                                handle(.source(clip))
                            }
                        }
                    }
                }.controlSize(.small)
            }
        }.padding(11)
            .background(expanded ? Color.tide.opacity(0.065) : Color.canvas, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(expanded ? Color.tide.opacity(0.36) : Color.line))
    }
}

struct ListeningFilter: View {
    let recording: ListeningRecording
    @Binding var openOnly: Bool
    var body: some View {
        Picker("Review filter", selection: $openOnly) {
            Text("All (\(recording.clips.count))").tag(false)
            Text("Open (\(recording.open.count))").tag(true)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }
}
