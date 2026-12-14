import SwiftUI
import DaymarkCore

/// Help stays beside the draft. No action in this popover changes the input.
struct CaptureExamplesButton: View {
    @State private var visible = false

    var body: some View {
        Button { visible.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 15))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.mutedInk)
        .help("English and Korean shortcuts")
        .accessibilityLabel("Show typing shortcuts")
        .popover(isPresented: $visible, arrowEdge: .bottom) {
            CaptureExamples()
        }
    }
}

struct CaptureExamples: View {
    @State private var korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Typing shortcuts").font(.headline)
                Spacer()
                Picker("Language", selection: $korean) {
                    Text("English").tag(false)
                    Text("한국어").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 145)
            }
            VStack(alignment: .leading, spacing: 9) {
                sample("Plan for", "calendar", "tomorrow", "내일", .brand)
                sample("Start", "clock", "at 3:30pm", "오후 3시 반", .brand)
                sample("Duration", "timer", "45m", "45분", .mutedInk)
                sample("Deadline", "flag", "due Friday", "금요일까지", .coral)
                sample("Repeat", "repeat", "every Monday", "매주 월요일", .iris)
                sample("Project", "folder", "+\"Field journal\"", "+\"사진 일기\"", .tide)
            }
            Divider()
            Text(korean ? "예시" : "Example").font(.caption.weight(.medium)).foregroundStyle(.mutedInk)
            Text(korean ? "표지 검토 내일 오후 3시 45m 금요일까지 #원고" : "Review the cover tomorrow at 3pm 45m due Friday #print")
                .fontWeight(.medium).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(korean ? "큰따옴표 안의 문구는 제목에 그대로 남아요." : "Put words in double quotes to keep them in the title.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 330)
    }

    private func sample(_ name: String, _ symbol: String, _ english: String, _ koreanText: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: symbol).frame(width: 16).foregroundStyle(tint)
                Text(name)
            }.frame(width: 108, alignment: .leading)
            InfoTag(korean ? koreanText : english, color: tint)
        }.accessibilityElement(children: .combine)
    }
}
