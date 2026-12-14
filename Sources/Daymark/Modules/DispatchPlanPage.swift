import DaymarkCore
import SwiftUI

enum ErrandPanel: Identifiable {
    case editor(DispatchPlan?, ErrandTab, UUID? = nil, finish: Int? = nil)
    case repeatTrip(DispatchPlan)
    case review(DispatchPlan, ErrandRoute)
    case remove(DispatchPlan)
    case release(DispatchPlan)

    var id: String {
        switch self {
        case .editor: "editor"
        case .repeatTrip: "repeat"
        case .review: "review"
        case .remove: "remove"
        case .release: "release"
        }
    }
}

struct DispatchPlanPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var panel: ErrandPanel?

    var body: some View {
        let shelf = ErrandShelf(model.items(DispatchPlan.self), now: model.now)
        Group {
            if let id = model.selection {
                if let plan = model.item(DispatchPlan.self, id: id) {
                    ErrandItinerary(plan: plan) { panel = $0 }.id(plan.id)
                } else {
                    VStack(spacing: 14) {
                        EmptyPanel("Trip unavailable", symbol: "questionmark.folder",
                                   message: "This trip may have been deleted in another window.")
                            .frame(maxHeight: 135)
                        Button("View trips") { model.go(.dispatch, section: .dispatchTrips) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if shelf.rows.isEmpty {
                welcome
            } else {
                ErrandList(plans: shelf.rows) { panel = .editor(nil, .trip) }
            }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            guard visit.location.page == .dispatch, visit.location.id == nil else { return }
            if visit.location.section == .dispatchNew {
                model.location.section = .dispatchTrips
                panel = .editor(nil, .trip)
            } else if visit.location.section == .main, let next = shelf.next {
                model.location.id = next.id
            }
        }
        .onChange(of: model.prefs.disabled) { panel = nil }
        .sheet(item: $panel) { target in
            switch target {
            case let .editor(plan, tab, stop, finish):
                DispatchPlanEditor(plan, day: model.now, tab: tab, stop: stop, suggestedFinish: finish)
            case .repeatTrip(let draft): DispatchPlanEditor(nil, day: model.now, draft: draft)
            case let .review(plan, route): ErrandReserveSheet(plan: plan, route: route)
            case .remove(let plan): ErrandRemoveSheet(plan: plan, release: false)
            case .release(let plan): ErrandRemoveSheet(plan: plan, release: true)
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            HStack(spacing: 0) {
                milestone("house.fill")
                Rectangle().fill(.dispatchInk.opacity(0.32)).frame(width: 38, height: 2)
                milestone("shippingbox.fill")
                Rectangle().fill(.dispatchInk.opacity(0.32)).frame(width: 38, height: 2)
                milestone("calendar")
            }.accessibilityHidden(true)
            Text("Can you fit in one more stop?").font(.system(size: 18, weight: .semibold))
            Text("Set your departure and opening times, then compare routes. Dispatch uses your travel estimates and checks the whole trip against Planner.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380)
            Button("New trip", systemImage: "plus") { panel = .editor(nil, .trip) }
                .buttonStyle(ErrandPrimary()).keyboardShortcut(.defaultAction)
            Label("No location access needed", systemImage: "location.slash")
                .font(.callout).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func milestone(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 42, height: 42)
            .foregroundStyle(.dispatchInk).background(.dispatchInk.opacity(0.10), in: Circle())
    }
}

private struct ErrandList: View {
    @EnvironmentObject private var model: Workspace
    let plans: [DispatchPlan]
    let create: () -> Void
    @State private var query = ""
    var body: some View {
        let matches = query.isEmpty ? plans : plans.filter { plan in
            [plan.title, plan.origin, plan.finish].contains { $0.localizedCaseInsensitiveContains(query) }
                || plan.stops.contains { $0.place.localizedCaseInsensitiveContains(query) }
        }
        VStack(spacing: 12) {
            ModuleToolbar {
                TextField("Find a trip or place", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 350)
                Spacer(minLength: 0)
                Button("New trip", systemImage: "plus", action: create).buttonStyle(ErrandPrimary())
            }
            if matches.isEmpty {
                EmptyPanel("No matching trips", symbol: "magnifyingglass", message: "Try a trip name or a different stop.")
            } else {
                PageScroll {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            Text("Saved trips").font(.headline)
                            Spacer(minLength: 0)
                            headers("Date", "Leave", "Stops")
                            Color.clear.frame(width: 13, height: 12)
                        }.padding(.bottom, 10)
                        ForEach(matches) { plan in
                            Divider()
                            Button { model.go(.dispatch, id: plan.id) } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(plan.title).fontWeight(.semibold).lineLimit(1).help(plan.title)
                                        HStack(spacing: 7) {
                                            InfoTag(plan.booking == nil ? "Draft" : "Reserved",
                                                    color: plan.booking == nil ? .mutedInk : .dispatchInk, dense: true)
                                            Text(plan.origin).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    values(plan)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 13)
                                }.frame(minHeight: 63).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Review \(plan.title)")
                        }
                    }.panel()
                }
            }
        }
    }

    @ViewBuilder private func headers(_ date: String, _ depart: String, _ stops: String) -> some View {
        Text(date).frame(width: 104, alignment: .trailing).foregroundStyle(.mutedInk)
        Text(depart).frame(width: 53, alignment: .trailing).foregroundStyle(.mutedInk)
        Text(stops).frame(width: 44, alignment: .trailing).foregroundStyle(.mutedInk)
    }
    @ViewBuilder private func values(_ plan: DispatchPlan) -> some View {
        Text(plan.day, format: .dateTime.year().month(.abbreviated).day())
            .lineLimit(1).monospacedDigit().frame(width: 104, alignment: .trailing)
        Text(Display.time(plan.leave)).monospacedDigit().frame(width: 53, alignment: .trailing)
        Text((plan.booking?.route.visits.count ?? plan.stops.count).formatted())
            .monospacedDigit().frame(width: 44, alignment: .trailing)
    }
}

struct ErrandNotice: View {
    let text: String
    var tint: Color = .amber
    var symbol = "exclamationmark.circle"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(11).background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
    }
}
