import DaymarkCore
import SwiftUI

struct WatchConnections: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let session: WatchSession
    let links: WatchReferences
    let index: Int
    let show: (WatchForm) -> Void

    var body: some View {
        let passages = links.items.filter(\.evidence.isPassage)
        let whole = links.items.filter { !$0.evidence.isPassage }
        let layout = narrow || (session.entry.noteID == nil && passages.isEmpty)
            ? AnyLayout(VStackLayout(spacing: 13)) : AnyLayout(HStackLayout(alignment: .top, spacing: 13))
        layout {
            if session.entry.noteID != nil || !passages.isEmpty {
                quotes(passages)
            }
            sources(whole)
        }
        if links.limited {
            Text("Showing up to 200 explicit references. Check the original modules for additional links.")
                .font(.callout).foregroundStyle(.amber)
        }
    }

    private func quotes(_ rows: [WatchReference]) -> some View {
        let focused = rows.filter { $0.indices.contains(index) }
        let others = rows.filter { !$0.indices.contains(index) }
        let baseline = session.before == nil
        return VStack(alignment: .leading, spacing: 12) {
            heading(baseline ? "Quoted passages" : "On these lines", "text.quote", baseline ? rows.count : focused.count)
            if focused.isEmpty && !baseline {
                hint("No verified quote touches these lines.")
            }
            if baseline && rows.isEmpty { hint("No linked highlights, manuscript sources or study cards.") }
            if baseline {
                ForEach(rows) { link in row(link) }
            } else {
                ForEach(focused) { link in row(link) }
                if !others.isEmpty {
                    DisclosureGroup("Other or unverified quotes (\(others.count))") {
                        VStack(spacing: 12) {
                            ForEach(others) { link in row(link) }
                        }.padding(.top, 10)
                    }.font(.callout)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 16)
    }

    private func sources(_ rows: [WatchReference]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Whole-source links", "link", rows.count)
            if rows.isEmpty {
                hint(model.enabled(.tasks) ? "Link an existing task to the whole brief or to a specific line." : "No links from the available modules.")
            } else {
                hint(session.before == nil ? "These records refer to this source as a whole." :
                        "These links point to the source as a whole. Check whether this change matters.")
                ForEach(rows) { link in row(link) }
            }
            if model.enabled(.tasks) {
                HStack {
                    Button(session.entry.taskIDs.isEmpty ? "Link a task…" : "Manage task links…", systemImage: "plus") {
                        show(.link(session.entry))
                    }.controlSize(.small)
                    if !links.unavailablePins.isEmpty {
                        Text("\(links.unavailablePins.count) hidden").foregroundStyle(.mutedInk).monospacedDigit()
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 16)
    }

    private func heading(_ title: String, _ icon: String, _ count: Int) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold))
            Spacer()
            Text(count.formatted()).monospacedDigit().foregroundStyle(.mutedInk).fontWeight(.medium)
        }
    }

    private func hint(_ message: String) -> some View {
        Text(verbatim: message).font(.callout).foregroundStyle(.mutedInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ reference: WatchReference) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Button { model.followWatch(reference) } label: {
                HStack(spacing: 8) {
                    Image(systemName: reference.destination.icon).foregroundStyle(.watchInk).frame(width: 17)
                    Text(verbatim: reference.title).lineLimit(2).multilineTextAlignment(.leading).fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.mutedInk)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(reference.destination.name.lowercased())   \(reference.title)")
                .accessibilityLabel("Open \(reference.destination.name)   \(reference.title)")
            TagFlow {
                InfoTag(reference.destination.name, color: .mutedInk, dense: true)
                if reference.evidence != .linked {
                    InfoTag(reference.evidence.label, color: color(reference.evidence), dense: true)
                }
                if let version = reference.lineVersion {
                    InfoTag(reference.pinned ? "Pinned in v\(version)" : "Task from v\(version)", color: .tide, dense: true)
                } else if reference.pinned { InfoTag("Linked here", color: .tide, dense: true) }
                if let old = reference.oldLine {
                    InfoTag("Before line \(old)", color: .mutedInk, dense: true)
                }
                if let new = reference.newLine {
                    InfoTag(session.before == nil ? "Line \(new)" : "After line \(new)", color: .mutedInk, dense: true)
                }
            }
            if let quote = reference.quote {
                Text(verbatim: quote).font(.callout).textSelection(.enabled).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 10)
                    .overlay(alignment: .leading) { Capsule().fill(color(reference.evidence)).frame(width: 2) }
            }
            if reference.evidence == .repeated {
                hint("Multiple matches make the location uncertain.")
            } else if reference.evidence == .absentRepeated {
                hint("The earlier wording appeared several times. No exact copy remains.")
            } else if reference.evidence == .unverified {
                hint("The saved position or version does not match either copy.")
            }
        }
    }

    private func color(_ value: WatchReference.Evidence) -> Color {
        switch value {
        case .absent, .absentRepeated: return .coral
        case .shifted, .repeated, .previous, .unverified, .otherVersion: return .amber
        default: return .watchInk
        }
    }
}
