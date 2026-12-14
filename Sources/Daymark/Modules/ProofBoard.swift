import SwiftUI
import DaymarkCore

struct ProofBoard: View {
    let proof: VisualProof
    let issue: VisualProof.Issue?
    let version: VisualProof.Version
    let select: (UUID) -> Void
    let mark: (ProofRegion) -> Void
    @State private var drag: ProofRegion?

    private func bounds(_ size: CGSize) -> CGRect {
        let scale = min(size.width / CGFloat(version.width), size.height / CGFloat(version.height))
        let width = scale * CGFloat(version.width), height = scale * CGFloat(version.height)
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
    private func frame(_ region: ProofRegion, in display: CGRect) -> CGRect {
        region.frame(in: display, pixelWidth: version.width, pixelHeight: version.height)
    }
    private func region(_ gesture: DragGesture.Value, in display: CGRect) -> ProofRegion? {
        guard version.id == proof.current.id, display.contains(gesture.startLocation),
              abs(gesture.translation.width) >= 3, abs(gesture.translation.height) >= 3 else { return nil }
        return .drawing(from: gesture.startLocation, to: gesture.location, display: display,
                        width: version.width, height: version.height)
    }
    private func badge(_ source: CGRect, in display: CGRect) -> CGPoint {
        CGPoint(x: max(display.minX + 9, min(source.minX, display.maxX - 9)),
                y: max(display.minY + 9, min(source.minY, display.maxY - 9)))
    }

    var body: some View {
        GeometryReader { area in
            let display = bounds(area.size)
            ZStack(alignment: .topLeading) {
                Color.wash
                ProofAsset(version: version)
                    .frame(width: display.width, height: display.height)
                    .background(.paper).offset(x: display.minX, y: display.minY)
                ForEach(Array(proof.issues.enumerated()), id: \.element.id) { offset, source in
                    if let pin = proof.region(for: source, on: version) {
                        let shape = frame(pin, in: display)
                        let active = issue?.id == source.id
                        let state = source.state(at: version)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(state.color.opacity(active ? 0.09 : 0.02))
                            .stroke(state.color, lineWidth: active ? 2.5 : 1)
                            .frame(width: shape.width, height: shape.height)
                            .position(x: shape.midX, y: shape.midY)
                        ProofNumber(number: offset + 1, state: state).position(badge(shape, in: display))
                            .zIndex(active ? 2 : 1)
                    }
                }
                if let drag {
                    let shape = frame(drag, in: display)
                    Rectangle().fill(Color.brand.opacity(0.12)).stroke(.brand, style: StrokeStyle(lineWidth: 2, dash: [5,3]))
                        .frame(width: shape.width, height: shape.height)
                        .position(x: shape.midX, y: shape.midY).zIndex(3)
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in drag = region(value, in: display) }
                    .onEnded { value in
                        drag = nil
                        if let target = region(value, in: display) { mark(target); return }
                        for pin in proof.issues.reversed() {
                            guard let region = proof.region(for: pin, on: version) else { continue }
                            let rect = frame(region, in: display)
                            let point = badge(rect, in: display)
                            if rect.contains(value.location) || hypot(point.x - value.location.x, point.y - value.location.y) <= 13 {
                                select(pin.id)
                                return
                            }
                        }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(version.name), \(version.width) by \(version.height) pixels. Choose issues from the list or enter a new region with Add pin.")
        }.clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.line, lineWidth: 0.7))
    }
}

struct ProofCropPair: View {
    let proof: VisualProof
    let issue: VisualProof.Issue
    @State private var padding = 0
    @State private var wipe = false
    @State private var fraction = 0.5

    private var original: VisualProof.Version { proof.versions.first { $0.id == issue.version } ?? proof.original }
    private var current: VisualProof.Version { proof.current }
    private func crop(_ version: VisualProof.Version) -> ProofRegion? {
        guard let pin = proof.region(for: issue, on: version) else { return nil }
        let p = padding * version.scale
        let left = max(0, pin.x - p), top = max(0, pin.y - p)
        let right = min(version.width, pin.x + pin.width + p)
        let bottom = min(version.height, pin.y + pin.height + p)
        return .init(x: left, y: top, width: right - left, height: bottom - top)
    }
    private func view(_ version: VisualProof.Version) -> some View {
        ProofAsset(version: version, region: crop(version)).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.wash).clipShape(RoundedRectangle(cornerRadius: 7))
    }
    private var aligned: Bool {
        guard let old = crop(original), let new = crop(current) else { return false }
        return old.x * current.scale == new.x * original.scale && old.y * current.scale == new.y * original.scale &&
            old.width * current.scale == new.width * original.scale && old.height * current.scale == new.height * original.scale
    }
    var body: some View {
        let pair = original.id != current.id
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if pair {
                    Picker("Comparison", selection: $wipe) {
                        Text("Side by side").tag(false)
                        Text("Wipe").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(!aligned)
                        .help("Wipe requires matching coordinates and dimensions.")
                } else { Text("Marked area").font(.headline) }
                Spacer()
                Picker("Zoom", selection: $padding) {
                    Text("Context").tag(40)
                    Text("Close").tag(12)
                    Text("Tight").tag(0)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }.controlSize(.small)
            if pair {
                HStack(spacing: 12) {
                    Label(original.name, systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity, alignment: .leading)
                    Label(current.name, systemImage: "photo").frame(maxWidth: .infinity, alignment: .leading)
                }.font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
            }
            if pair && aligned && wipe {
                GeometryReader { frame in
                    let stop = frame.size.width * fraction
                    ZStack(alignment: .leading) {
                        view(current)
                        view(original).mask(alignment: .leading) { Rectangle().frame(width: stop) }
                        Rectangle().fill(.brand).frame(width: 2).offset(x: stop - 1)
                    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                        fraction = max(0, min(1, $0.location.x / max(1, frame.size.width)))
                    })
                }.frame(height: 122)
                Slider(value: $fraction).accessibilityLabel("Original image coverage")
            } else {
                HStack(spacing: 12) {
                    if pair { view(original) }
                    view(current)
                }.frame(height: 104)
            }
        }.onChange(of: aligned) { if !aligned { wipe = false } }
    }
}
