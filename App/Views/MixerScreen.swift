import DeckMixCore
import SwiftUI

struct MixerScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let gap: CGFloat = height < 680 ? 4 : 6
            let crossfaderHeight = min(46, max(38, height * 0.058))
            VStack(spacing: gap) {
                HStack(alignment: .top, spacing: 10) {
                    strip(.a)
                    strip(.b)
                }
                .frame(maxHeight: .infinity)
                wetSliders
                crossfader(height: crossfaderHeight)
                master
            }
            .padding(.horizontal, 12)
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

                HStack(alignment: .top, spacing: 2) {
                    eqKnob(id, band: .high, title: "Hi", diameter: metrics.knob)
                    eqKnob(id, band: .mid, title: "Mid", diameter: metrics.knob)
                }
                HStack(alignment: .top, spacing: 2) {
                    eqKnob(id, band: .low, title: "Low", diameter: metrics.knob)
                    filterKnob(id, diameter: metrics.knob)
                }
                Spacer(minLength: 0)
                Text("Volume")
                    .paperLabel(size: 10)
                VerticalFader(
                    value: Binding(
                        get: { model.state(id).volume },
                        set: { model.setVolume(id, $0) }
                    ),
                    label: "\(id.name) volume"
                )
                .frame(height: metrics.fader)
                HStack(spacing: 4) {
                    sendButton("Echo", on: deck.echoSend) { model.setEchoSend(id, !deck.echoSend) }
                    sendButton("Delay", on: deck.delaySend) { model.setDelaySend(id, !deck.delaySend) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, metrics.pad)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .paperCard(radius: 16)
    }

    /// Sizes the strip from the height it is actually given, so the page never scrolls.
    private func stripMetrics(in height: CGFloat) -> (knob: CGFloat, fader: CGFloat, gap: CGFloat, pad: CGFloat, header: CGFloat, bpm: CGFloat) {
        let gap: CGFloat = height < 520 ? 2 : 4
        let pad: CGFloat = height < 520 ? 6 : 8
        let header: CGFloat = height < 520 ? 18 : 20
        let bpm: CGFloat = height < 520 ? 13 : 15
        let fixed = header + 14 + 24 + pad * 2 + gap * 5
        let flex = max(90, height - fixed)
        var knob = min(42, max(26, (flex - 96) / 3.6))
        var fader = flex - (74 + 2 * knob)
        if fader > 132 {
            fader = 132
        }
        if fader < 40 {
            knob = max(26, knob - (40 - fader) / 2)
            fader = max(34, flex - (74 + 2 * knob))
        }
        return (knob, fader, gap, pad, header, bpm)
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

    private var wetSliders: some View {
        VStack(spacing: 4) {
            wetSlider("Echo", value: Binding(get: { model.echoWet }, set: { model.setEchoWet($0) }))
            wetSlider("Delay", value: Binding(get: { model.delayWet }, set: { model.setDelayWet($0) }))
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

    private func crossfader(height: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text("A")
                .paperLabel(size: 10)
                .frame(width: 52, alignment: .leading)
            CrossfaderControl(
                value: Binding(
                    get: { model.crossfader },
                    set: { model.setCrossfader($0) }
                ),
                height: height
            )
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

    var body: some View {
        GeometryReader { geo in
            let thumbWidth: CGFloat = 22
            let travel = max(geo.size.width - thumbWidth, 1)
            let x = CGFloat(min(1, max(0, value))) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.recess)
                    .frame(height: 4)
                    .padding(.horizontal, thumbWidth / 2)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: thumbWidth, height: 16)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = (gesture.location.x - thumbWidth / 2) / travel
                        value = min(1, max(0, next))
                    }
            )
        }
        .frame(height: 28)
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
    var height: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let knob = min(40, max(28, height - 6))
            let width = max(geo.size.width, 1)
            let travel = max(width - knob, 1)
            let x = CGFloat(min(1, max(0, value))) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.recess)
                    .frame(height: 5)
                    .padding(.horizontal, knob / 2)
                Circle()
                    .fill(Theme.ink)
                    .frame(width: knob, height: knob)
                    .shadow(color: Color.black.opacity(0.16), radius: 4, y: 2)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = (gesture.location.x - knob / 2) / travel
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
        .frame(height: height)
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
