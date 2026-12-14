import SwiftUI
import DaymarkCore

extension ArchiveSection {
    var module: ModuleID {
        switch self {
        case .playbooks: return .agents
        case .projects: return .projects
        case .tasks, .templates, .views: return .tasks
        case .notes: return .library
        case .research: return .research
        case .reflections: return .review
        case .focus: return .focus
        case .hours: return .planner
        case .diary: return .diary
        case .briefings: return .briefing
        case .bookmarks: return .tasks
        case .habits: return .habits
        case .listening: return .listening
        case .canvases: return .canvas
        case .transforms: return .transforms
        case .rehearsal: return .rehearsal
        case .shows: return .show
        case .manuscripts: return .writing
        case .people: return .people
        case .goals: return .goals
        }
    }

    var symbol: String {
        switch self {
        case .templates: return "square.on.square"
        case .views: return "line.3.horizontal.decrease.circle"
        case .hours: return "calendar.badge.clock"
        case .bookmarks: return "bookmark"
        default: return module.symbol
        }
    }
}

/// The warning remains next to the selection controls. The source data and
/// dependencies have already been captured on a background thread.
struct ArchiveLinkNotice: View {
    let missing: Int
    let related: [ArchiveSection]
    @Binding var selected: Set<ArchiveSection>
    @State private var info = false

    var body: some View {
        if missing > 0 {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.amber)
                Text(missing == 1 ? "1 link needs another record." : "\(missing) links need other records.")
                    .foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                Button("Details") { info = true }
                    .buttonStyle(.plain).foregroundStyle(.brand)
                    .popover(isPresented: $info) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Related records").font(.headline)
                            Text("Links keep their original IDs. If a record is missing after the move, import it later to reconnect the link.")
                                .fixedSize(horizontal: false, vertical: true)
                            if !related.isEmpty {
                                Text("Available to include now").foregroundStyle(.mutedInk)
                                TagFlow(gap: 6) {
                                    ForEach(related, id: \.self) { section in
                                        InfoTag(section.rawValue, symbol: section.symbol, color: section.module.color)
                                    }
                                }
                                Button("Include related categories") {
                                    selected.formUnion(related)
                                    info = false
                                }
                            }
                        }.padding(16).frame(width: 305, alignment: .leading)
                    }
            }.font(.callout).accessibilityElement(children: .contain)
        }
    }
}

struct ArchiveExportReview: View {
    @Environment(\.dismiss) private var dismiss
    let export: ArchiveExport
    let disabled: Set<ModuleID>
    let save: (Set<ArchiveSection>) -> Void
    @State private var selected: Set<ArchiveSection>

    init(export: ArchiveExport, disabled: Set<ModuleID>, save: @escaping (Set<ArchiveSection>) -> Void) {
        self.export = export
        self.disabled = disabled
        self.save = save
        let defaults = ArchiveSection.allCases.filter { $0 != .diary && $0 != .people && $0 != .transforms && $0 != .manuscripts && $0 != .rehearsal && $0 != .listening && !disabled.contains($0.module) && export.counts[$0, default: 0] > 0 }
        _selected = State(initialValue: Set(defaults))
    }

    private var sections: [ArchiveSection] {
        ArchiveSection.allCases.filter { export.counts[$0, default: 0] > 0 }
    }
    private var total: Int {
        selected.reduce(0) { $0 + export.counts[$1, default: 0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Export workspace").font(.title2.bold())
                Spacer()
                InfoTag("JSON", symbol: "doc.text", color: .brand)
            }
            Text("Choose what to move from the snapshot taken at \(export.capturedAt.formatted(date: .omitted, time: .shortened)).")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if sections.isEmpty {
                EmptyPanel("No portable records", symbol: "tray",
                           message: "Add a task, note or project before exporting your workspace.")
                    .frame(height: 154).panel()
            } else {
                HStack {
                    Text(total == 1 ? "1 record selected" : "\(total) records selected")
                        .fontWeight(.medium).monospacedDigit()
                    Spacer()
                    let bulk = Set(sections).subtracting([.diary])
                    let all = selected.isSuperset(of: bulk)
                    if !bulk.isEmpty {
                        Button(all ? "Select none" : (sections.contains(.diary) ? "Select all except Diary" : "Select all")) {
                            if all { selected.removeAll() }
                            else { selected.formUnion(bulk) }
                        }.buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 9) {
                        ForEach(sections, id: \.self) { section in
                            choice(section)
                        }
                    }
                }.frame(height: min(320, CGFloat((sections.count + 1) / 2) * 55 - 9))
                ArchiveLinkNotice(missing: export.unresolvedLinks(in: selected),
                                  related: export.missingSections(in: selected), selected: $selected)
                Label(selected.contains(.diary)
                      ? "Includes every saved diary entry in readable text. Keep this file private."
                      : "Exports are readable text. Store this file in a private location.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button(sections.isEmpty ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !sections.isEmpty {
                    Button("Choose location…") { save(selected) }.keyboardShortcut(.defaultAction)
                        .disabled(total == 0)
                }
            }
        }.padding(22).frame(width: 548)
    }

    private func choice(_ section: ArchiveSection) -> some View {
        let count = export.counts[section, default: 0]
        let included = selected.contains(section)
        let hidden = disabled.contains(section.module)
        return Toggle(isOn: Binding(get: { selected.contains(section) }, set: { state in
            if state { selected.insert(section) } else { selected.remove(section) }
        })) {
            HStack(spacing: 8) {
                Image(systemName: section.symbol).foregroundStyle(included ? section.module.color : .mutedInk)
                    .frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(section.rawValue).fontWeight(.medium)
                    if section == .transforms {
                        Text(hidden ? "Off, includes headings" : "Includes column names").font(.caption).foregroundStyle(.mutedInk)
                    } else if section == .rehearsal {
                        Text(hidden ? "Off, includes quotes" : "Includes quotes and ratings").font(.caption).foregroundStyle(.mutedInk)
                    }
                    if section == .manuscripts {
                        Text(hidden ? "Off, every draft and pinned excerpt" : "Every draft and pinned excerpt").font(.caption).foregroundStyle(.amber)
                    } else if section == .shows {
                        Text(hidden ? "Off, cues, notes and past runs" : "Cues, notes and past runs").font(.caption).foregroundStyle(.mutedInk)
                    }
                    if section == .diary {
                        Text(hidden ? "Off, includes every entry" : "All saved personal entries").font(.caption).foregroundStyle(.mutedInk)
                    } else if section == .listening {
                        Text(hidden ? "Off, clips and quotes" : "Titles, clips and saved quotes").font(.caption).foregroundStyle(.mutedInk)
                    } else if section == .people {
                        Text(hidden ? "Off, includes conversations" : "Includes conversations").font(.caption).foregroundStyle(.mutedInk)
                    } else if hidden { Text("Module off").font(.caption).foregroundStyle(.mutedInk) }
                }
                Spacer(minLength: 0)
                Text(count.formatted()).monospacedDigit().foregroundStyle(.mutedInk)
            }
        }.toggleStyle(.checkbox).padding(.horizontal, 11).frame(height: 46)
            .background(.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(included ? Color.brand.opacity(0.3) : .line))
            .help(hidden ? "This module is off. Include saved records without turning it on." : section.rawValue)
    }
}
