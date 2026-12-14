import DaymarkCore
import SwiftUI

struct ErrandPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white).lineLimit(1)
            .padding(.horizontal, 13).frame(height: 31)
            .background(Color.adaptive(0x176BA3, 0x246FAD).opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.46),
                        in: RoundedRectangle(cornerRadius: 9))
    }
}

struct ErrandSheet<Content: View, Actions: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var error: String?
    var working = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer()
                if working { ProgressView().controlSize(.small) }
            }.padding(.horizontal, 20).frame(height: 48)
            Divider()
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let error {
                Text(error).foregroundStyle(.coral).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.vertical, 8)
            }
            Divider()
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                actions()
            }.padding(.horizontal, 20).frame(height: 55)
        }.frame(width: 554, height: 485).background(.canvas)
            .disabled(working).interactiveDismissDisabled(working)
    }
}

struct ErrandClockField: View {
    let name: String
    @Binding var minute: Int
    var end = false

    init(_ name: String, _ value: Binding<Int>, end: Bool = false) {
        self.name = name
        _minute = value
        self.end = end
    }

    var body: some View {
        // Edit local clock labels on a stable reference day. The solver
        // validates skipped and repeated minutes against the actual date.
        let planner = Planner()
        let reference = Date(timeIntervalSince1970: 0)
        let clock = Binding<Date>(get: {
            planner.date(on: reference, minute: minute % 1440) ?? reference
        }, set: { value in
            let m = planner.minute(of: value)
            minute = end && m == 0 ? 1440 : m
        })
        DatePicker(name, selection: clock, displayedComponents: .hourAndMinute)
            .labelsHidden().datePickerStyle(.field).fixedSize()
            .accessibilityLabel(name).help(end ? "Midnight ends the day." : name)
    }
}

struct ErrandMinutes: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    init(_ label: String, _ number: Binding<Int>, _ range: ClosedRange<Int> = 0...720) {
        self.label = label
        _value = number
        self.range = range
    }

    var body: some View {
        HStack(spacing: 5) {
            TextField(label, text: Binding(
                get: { value < 0 ? "" : String(value) },
                set: { input in
                    let number = input.trimmingCharacters(in: .whitespaces)
                    if number.isEmpty { value = -1 }
                    else if let parsed = Int(number), (0...9999).contains(parsed) { value = parsed }
                }))
                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                .multilineTextAlignment(.trailing).frame(width: 56)
                .foregroundStyle(range.contains(value) ? Color.ink : .coral)
                .accessibilityLabel(label).help("Enter \(range.lowerBound) to \(range.upperBound) minutes")
            Stepper(label, value: Binding(get: {
                max(range.lowerBound, min(range.upperBound, value))
            }, set: { value = $0 }), in: range)
                .labelsHidden().fixedSize().accessibilityLabel(label)
            Text("min").font(.callout).foregroundStyle(.mutedInk)
        }.fixedSize()
    }
}

struct ErrandTimeWindow: View {
    let name: String
    @Binding var span: ErrandWindow
    var body: some View {
        HStack {
            Text(name)
            Spacer()
            ErrandClockField("\(name) opens", $span.opens)
            Text("to").foregroundStyle(.mutedInk)
            ErrandClockField("\(name) closes", $span.closes, end: true)
        }
    }
}

struct ErrandValue: View {
    let name: String
    let value: String
    var tint: Color = .ink
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).foregroundStyle(.mutedInk).lineLimit(2)
            Spacer(minLength: 0)
            Text(value).foregroundStyle(tint).fontWeight(.medium).monospacedDigit()
                .multilineTextAlignment(.trailing).lineLimit(2)
        }.font(.callout).accessibilityElement(children: .combine)
    }
}

extension ErrandWindow {
    var dispatchHours: String {
        self == .allDay ? "All day" : "\(Display.time(opens))–\(Display.time(closes))"
    }
}

struct ErrandNumber: View {
    let index: Int
    var completed = false
    var selected = false
    var body: some View {
        Group {
            if completed {
                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.good)
                    .accessibilityLabel("Visited")
            } else {
                Text(index.formatted()).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(selected ? Color.white : .dispatchInk)
            }
        }
        .frame(width: 25, height: 25)
        .background(completed ? Color.good.opacity(0.12) : selected ? Color.adaptive(0x176BA3, 0x246FAD) :
                        Color.dispatchInk.opacity(0.11), in: Circle())
    }
}
