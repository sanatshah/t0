import DeckMixCore
import SwiftUI

struct MixerScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let gap: CGFloat = height < 680 ? 4 : 6
            VStack(spacing: gap) {
                HStack(alignment: .top, spacing: 4) {
                    channelMeter(.a)
                    HStack(alignment: .top, spacing: 8) {
                        strip(.a)
                        strip(.b)
                    }
                    .frame(maxHeight: .infinity)
                    channelMeter(.b)
                }
                .frame(maxHeight: .infinity)
                wetSliders
                crossfader
                master
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 2)
            .frame(width: geo.size.width, height: height, alignment: .top)
        }
        .paperScreen()
    }

    private func strip(_ id: DeckID) -> some View {
        let deck = model.state(id)
        return GeometryReader { geo in
            let metrics = stripMetrics(in: geo.size.height)
            VStack(spacing: metrics.gap) {
                HStack(alignment: .center, spacing: 6) {
                    Text(id.letter)
                        .font(Theme.display(metrics.header))
                        .foregroundStyle(Theme.ink)
                    Text(deck.hasTrack ? deck.heardBPMText : "—")
                        .font(.system(size: metrics.bpm, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    PlayingMark(playing: deck.isPlaying, phase: deck.beatGrid?.phase(at: deck.playhead))
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(id.letter) \(deck.hasTrack ? deck.heardBPMText : "no tempo")")

                eqKnob(id, band: .high, title: "Hi", diameter: metrics.knob)
                eqKnob(id, band: .mid, title: "Mid", diameter: metrics.knob)
                eqKnob(id, band: .low, title: "Low", diameter: metrics.knob)
                filterKnob(id, diameter: metrics.knob)
                Text("Volume")
                    .paperLabel(size: 10)
                VerticalFader(
                    value: Binding(
                        get: { model.state(id).volume },
                        set: { model.setVolume(id, $0) }
                    ),
                    label: "\(id.name) volume"
                )
                .frame(maxHeight: .infinity)
                HStack(spacing: 4) {
                    sendButton("FX1", on: deck.fx1Send) { model.setFX1Send(id, !deck.fx1Send) }
                    sendButton("FX2", on: deck.fx2Send) { model.setFX2Send(id, !deck.fx2Send) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, metrics.pad)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .paperCard(radius: 16)
    }

    /// Knob diameter for a vertical Hi / Mid / Low / Filter column. The volume
    /// fader then takes whatever height is left, so the strip stays full and
    /// the page never scrolls.
    private func stripMetrics(in height: CGFloat) -> (knob: CGFloat, gap: CGFloat, pad: CGFloat, header: CGFloat, bpm: CGFloat) {
        let tight = height < 540
        let gap: CGFloat = tight ? 2 : 3
        let pad: CGFloat = tight ? 6 : 8
        let header: CGFloat = tight ? 18 : 20
        let bpm: CGFloat = tight ? 13 : 15
        let chrome = (header + 6) + 14 + 24 + pad * 2 + gap * 7
        let flex = max(80, height - chrome)
        let faderShare = min(max(52, flex * 0.30), flex * 0.40)
        let rowChrome: CGFloat = 30
        var knob = (flex - faderShare) / 4 - rowChrome
        knob = min(46, max(22, knob))
        let fader = flex - 4 * (rowChrome + knob)
        if fader < 44 {
            knob = max(20, knob - (44 - fader) / 4)
        }
        return (knob, gap, pad, header, bpm)
    }

    private func eqKnob(_ id: DeckID, band: EQBand, title: String, diameter: CGFloat) -> some View {
        EQKnob(
            position: Binding(
                get: { ChannelEQ.position(forGain: model.state(id).gain(band)) },
                set: { model.setEQ(id, band: band, gain: ChannelEQ.gain(forPosition: $0)) }
            ),
            title: title,
            valueText: eqReadout(model.state(id).gain(band)),
            diameter: diameter,
            accessibilityName: "\(id.name) \(title)",
            onReset: { model.resetEQ(id, band: band) }
        )
    }

    private func filterKnob(_ id: DeckID, diameter: CGFloat) -> some View {
        EQKnob(
            position: Binding(
                get: { model.state(id).filterPosition },
                set: { model.setFilter(id, position: $0) }
            ),
            title: "Filter",
            valueText: filterReadout(model.state(id)),
            diameter: diameter,
            accessibilityName: "\(id.name) filter",
            onReset: { model.resetFilter(id) }
        )
    }

    private func eqReadout(_ gain: Double) -> String {
        if gain <= -60 { return "KILL" }
        if abs(gain) < 0.4 { return "0" }
        let rounded = Int(gain.rounded())
        return rounded > 0 ? "+\(rounded)" : "\(rounded)"
    }

    private func filterReadout(_ deck: DeckState) -> String {
        let curve = ChannelFilter.curve(forPosition: deck.filterPosition)
        switch curve.side {
        case .bypass:
            return "OFF"
        case .lowPass:
            return "LP \(frequencyText(curve.cutoffHz))"
        case .highPass:
            return "HP \(frequencyText(curve.cutoffHz))"
        }
    }

    private func frequencyText(_ hz: Double) -> String {
        if hz >= 1_000 {
            return String(format: "%.1fk", hz / 1_000)
        }
        return String(format: "%.0f", hz)
    }

    private func sendButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .background(on ? Theme.accent : Theme.recess, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func channelMeter(_ id: DeckID) -> some View {
        let levels = id == .a ? model.meterA : model.meterB
        return ChannelMeter(levels: levels, name: id.name)
            .frame(maxHeight: .infinity)
    }

    private var wetSliders: some View {
        VStack(spacing: 4) {
            wetSlider("FX1", value: Binding(get: { model.fx1Wet }, set: { model.setFX1Wet($0) }))
            wetSlider("FX2", value: Binding(get: { model.fx2Wet }, set: { model.setFX2Wet($0) }))
        }
    }

    private func wetSlider(_ title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .paperLabel(size: 10)
                .frame(width: 52, alignment: .leading)
            MasterFader(value: value, name: "\(title) wet")
        }
        .accessibilityElement(children: .combine)
    }

    private var crossfader: some View {
        HStack(spacing: 10) {
            Text("A")
                .paperLabel(size: 10)
                .frame(width: 52, alignment: .leading)
            CrossfaderControl(value: Binding(
                get: { model.crossfader },
                set: { model.setCrossfader($0) }
            ))
            Text("B")
                .paperLabel(size: 10)
        }
    }

    private var master: some View {
        HStack(spacing: 12) {
            Text("Master")
                .paperLabel()
                .frame(width: 72, alignment: .leading)
            MasterFader(value: Binding(get: { model.master }, set: { model.setMaster($0) }))
        }
        .padding(.horizontal, 4)
    }
}

/// Two thin LED columns, left then right. Sits on the outer edge of a channel strip.
struct ChannelMeter: View {
    var levels: ChannelMeterLevels
    var name: String

    var body: some View {
        HStack(spacing: 1) {
            column(level: levels.left, peak: levels.leftPeak)
            column(level: levels.right, peak: levels.rightPeak)
        }
        .frame(width: 8)
        .accessibilityElement()
        .accessibilityLabel("\(name) level")
        .accessibilityValue("Left \(levels.left) of \(LevelMeter.segmentCount), right \(levels.right) of \(LevelMeter.segmentCount)")
    }

    private func column(level: Int, peak: Int) -> some View {
        let count = LevelMeter.segmentCount
        return VStack(spacing: 1.5) {
            ForEach((0..<count).reversed(), id: \.self) { index in
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(color(index: index, level: level, peak: peak))
                    .frame(maxHeight: .infinity)
            }
        }
    }

    private func color(index: Int, level: Int, peak: Int) -> Color {
        let on = index < level || index == peak - 1
        guard on else { return Theme.recess }
        return LevelMeter.isClipSegment(index) ? Theme.accent : Theme.ink
    }
}

struct PlayingMark: View {
    var playing: Bool
    var phase: Double?

    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: 8, height: 8)
            .opacity(playing ? brightness : 0)
            .accessibilityHidden(!playing)
            .accessibilityLabel("Playing")
    }

    private var brightness: Double {
        guard playing else { return 0 }
        guard let phase else { return 0.9 }
        return 0.28 + 0.72 * BeatFlash.intensity(phase: phase)
    }
}

struct EQKnob: View {
    @Binding var position: Double
    var title: String
    var valueText: String
    var diameter: CGFloat
    var showsTitle = true
    var accessibilityName: String
    var onReset: () -> Void

    /// Full travel of the knob, in points. Up is boost, down is cut.
    private let travel: CGFloat = 180
    @State private var dragOrigin: Double?
    @State private var heldDetent = false

    var body: some View {
        VStack(spacing: 1) {
            if showsTitle {
                Text(title)
                    .paperLabel(size: 10)
            }
            ZStack {
                Circle()
                    .fill(Theme.ink)
                    .shadow(color: Color.black.opacity(0.16), radius: 3, y: 1)
                Capsule()
                    .fill(Theme.paper)
                    .frame(width: 2, height: diameter * 0.28)
                    .offset(y: -diameter * 0.16)
                    .rotationEffect(.degrees((position - 0.5) * 270))
            }
            .frame(width: diameter, height: diameter)
            Text(valueText)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 11)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if dragOrigin == nil { dragOrigin = position }
                    var next = (dragOrigin ?? position) - Double(value.translation.height) / Double(travel)
                    next = min(1, max(0, next))
                    if abs(next - 0.5) < 0.03 {
                        if !heldDetent {
                            heldDetent = true
                            Haptics.tap(.soft)
                        }
                        next = 0.5
                    } else if abs(next - 0.5) > 0.05 {
                        heldDetent = false
                    }
                    position = next
                }
                .onEnded { _ in
                    dragOrigin = nil
                    if abs(position - 0.5) < 0.045 {
                        position = 0.5
                    }
                    heldDetent = false
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                dragOrigin = nil
                heldDetent = false
                onReset()
                Haptics.tap()
            }
        )
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(valueText)
        .accessibilityHint("Drag up or down. Double tap to reset to center.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: position = min(1, position + 0.04)
            case .decrement: position = max(0, position - 0.04)
            default: break
            }
        }
    }
}

struct VerticalFader: View {
    @Binding var value: Double
    var label: String

    var body: some View {
        GeometryReader { geo in
            let thumbHeight = min(26, max(16, geo.size.height * 0.34))
            let thumbWidth = min(46, max(28, geo.size.width * 0.42))
            let travel = max(geo.size.height - thumbHeight, 1)
            let y = (1 - CGFloat(min(1, max(0, value)))) * travel
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Theme.recess)
                    .frame(width: 8)
                    .frame(maxWidth: .infinity)
                tickColumn(height: geo.size.height)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: thumbWidth, height: thumbHeight)
                    .shadow(color: Color.black.opacity(0.16), radius: 3, y: 1)
                    .offset(y: y)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = 1 - (gesture.location.y - thumbHeight / 2) / travel
                        value = min(1, max(0, next))
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((min(1, max(0, value)) * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.05)
            case .decrement: value = max(0, value - 0.05)
            default: break
            }
        }
    }

    private func tickColumn(height: CGFloat) -> some View {
        let marks = 9
        return VStack(spacing: 0) {
            ForEach(0..<marks, id: \.self) { index in
                if index > 0 { Spacer(minLength: 0) }
                Capsule()
                    .fill(Theme.ink.opacity(0.22))
                    .frame(width: index % 2 == 0 ? 18 : 12, height: 1)
            }
        }
        .frame(height: height)
    }
}

struct MasterFader: View {
    @Binding var value: Double
    var name: String = "Master volume"

    static let thumbWidth: CGFloat = 22
    static let thumbHeight: CGFloat = 16
    static let rowHeight: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - Self.thumbWidth, 1)
            let x = CGFloat(min(1, max(0, value))) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.recess)
                    .frame(height: 4)
                    .padding(.horizontal, Self.thumbWidth / 2)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: Self.thumbWidth, height: Self.thumbHeight)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = (gesture.location.x - Self.thumbWidth / 2) / travel
                        value = min(1, max(0, next))
                    }
            )
        }
        .frame(height: Self.rowHeight)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(Int((min(1, max(0, value)) * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.05)
            case .decrement: value = max(0, value - 0.05)
            default: break
            }
        }
    }
}

struct CrossfaderControl: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { geo in
            let thumb = MasterFader.thumbWidth
            let travel = max(geo.size.width - thumb, 1)
            let x = CGFloat(min(1, max(0, value))) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.recess)
                    .frame(height: 4)
                    .padding(.horizontal, thumb / 2)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: thumb, height: MasterFader.thumbHeight)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = (gesture.location.x - thumb / 2) / travel
                        value = min(1, max(0, next))
                    }
                    .onEnded { _ in
                        if abs(value - 0.5) < 0.035 {
                            value = 0.5
                            Haptics.tap(.soft)
                        }
                    }
            )
        }
        .frame(height: MasterFader.rowHeight)
        .accessibilityElement()
        .accessibilityLabel("Crossfader")
        .accessibilityValue(value < 0.46 ? "Deck A" : value > 0.54 ? "Deck B" : "Center")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.05)
            case .decrement: value = max(0, value - 0.05)
            default: break
            }
        }
    }
}
