import SwiftUI
import DaymarkCore

struct WorkHoursCapacityLine: View {
    let days: [WorkHoursCapacity]
    let next: Date?
    let choose: (Date) -> Void

    var body: some View {
        let open = days.reduce(0) { $0 + $1.openMinutes }
        let longest = days.map(\.longestOpening).max() ?? 0
        HStack(spacing: 10) {
            if open > 0 {
                Label(Display.minutes(open) + " open", systemImage: "clock")
                    .foregroundStyle(.tide).fontWeight(.semibold)
                Spacer()
                Text("Longest opening").foregroundStyle(.mutedInk)
                Text(Display.minutes(longest)).fontWeight(.medium).monospacedDigit()
            } else if days.allSatisfy(\.off) {
                Label(days.count == 1 ? "Day off" : "No workdays in this range", systemImage: "sun.max")
                Spacer()
            } else if days.allSatisfy({ $0.ended || $0.off }) {
                Label("Work hours have ended", systemImage: "clock")
                Spacer()
            } else {
                Label("No open time", systemImage: "calendar")
                Spacer()
            }
            if open == 0, let next {
                Button {
                    choose(next)
                } label: {
                    HStack(spacing: 5) {
                        Text("Try")
                        Text(next, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        Image(systemName: "arrow.right")
                    }
                }.buttonStyle(.plain).foregroundStyle(.brand)
                    .help("Preview the next working day")
            }
        }.font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 12).frame(height: 35)
            .background((open > 0 ? Color.tide : Color.mutedInk).opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            .help("Remaining time before these suggestions, after occupied blocks, breaks and gaps.")
    }
}
