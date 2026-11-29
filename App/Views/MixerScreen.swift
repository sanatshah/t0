import DeckMixCore
import SwiftUI

struct MixerScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        GeometryReader { geo in
            let faderHeight = faderHeight(in: geo.size.height)
            let waveformHeight = waveformHeight(in: geo.size.height, faderHeight: faderHeight)
            VStack(spacing: 8) {
                waveformCard(.a, height: waveformHeight)
                tempoRow(.a)
                waveformCard(.b, height: waveformHeight)
                tempoRow(.b)
                HStack(alignment: .top, spacing: 16) {
                    volumeColumn(.a, faderHeight: faderHeight)
                    volumeColumn(.b, faderHeight: faderHeight)
                }
                crossfader
                master
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .paperScreen()
    }

    private func faderHeight(in height: CGFloat) -> CGFloat {
        min(156, max(96, height * 0.20))
    }

    private func waveformHeight(in height: CGFloat, faderHeight: CGFloat) -> CGFloat {
        let chrome = faderHeight + 300
        return min(118, max(58, (height - chrome) / 2))
    }

    private func waveformCard(_ id: DeckID, height: CGFloat) -> some View {
        let deck = model.state(id)
        return ZStack {
            WaveformView(
                waveform: deck.waveform,
                playhead: fraction(deck.playhead, of: deck.frameCount),
                loop: loopFraction(deck),
                cue: deck.cueFrame.map { fraction($0, of: deck.frameCount) },
                beatGrid: deck.beatGrid,
                frameCount: deck.frameCount,
                onScrub: deck.hasTrack ? { model.scrub(id, fraction: $0) } : nil
            )
            if !deck.hasTrack {
                Text("Load a track on Decks")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
            } else if deck.isAnalyzing {
                Text("Reading a new track…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(height: height)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .paperCard(radius: 16)
    }

    private func tempoRow(_ id: DeckID) -> some View {
        let deck = model.state(id)
        let enabled = model.canSync(id)
        let title = model.syncNote(id) ?? "Sync"
        return HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(id.letter)
                    .font(Theme.display(32))
                    .foregroundStyle(Theme.ink)
                Text(deck.hasTrack ? deck.heardBPMText : "—")
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                Text("BPM")
                    .paperLabel()
            }
            Spacer(minLength: 8)
            Button {
                model.sync(id)
            } label: {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(1.4)
                    .textCase(.uppercase)
                    .frame(minWidth: 72)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .foregroundStyle(enabled ? Theme.ink : Theme.faint)
                    .background(Theme.card, in: Capsule())
                    .shadow(color: enabled ? Theme.shadow : .clear, radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel("Sync \(id.name)")
            .accessibilityHint("Match tempo and line up beats with deck \(id.other.letter)")
        }
        .padding(.horizontal, 2)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func volumeColumn(_ id: DeckID, faderHeight: CGFloat) -> some View {
        let deck = model.state(id)
        return VStack(spacing: 8) {
            Text("Volume \(id.letter)")
                .paperLabel()
            VerticalFader(
                value: Binding(
                    get: { model.state(id).volume },
                    set: { model.setVolume(id, $0) }
                ),
                label: "\(id.name) volume"
            )
            .frame(height: faderHeight)
            VStack(spacing: 6) {
                Text("Loop")
                    .paperLabel()
                HStack(spacing: 6) {
                    ForEach([4, 8, 16], id: \.self) { beats in
                        loopButton(id, beats: beats, isOn: deck.activeLoopBeats == beats, enabled: deck.hasTrack)
                    }
                }
            }
        }
    }

    private func loopButton(_ id: DeckID, beats: Int, isOn: Bool, enabled: Bool) -> some View {
        Button {
            Haptics.tap()
            model.setLoop(id, beats: beats)
        } label: {
            Text("\(beats)")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .foregroundStyle(isOn ? Color.white : Theme.ink)
                .background(
                    isOn ? Theme.accent : Theme.card,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .shadow(color: isOn ? .clear : Theme.shadow, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel("\(beats) beat loop")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var crossfader: some View {
        VStack(spacing: 4) {
            Text("Crossfader")
                .paperLabel()
            HStack(spacing: 10) {
                Text("A")
                    .font(Theme.display(14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                CrossfaderControl(value: Binding(
                    get: { model.crossfader },
                    set: { model.setCrossfader($0) }
                ))
                Text("B")
                    .font(Theme.display(14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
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

    private func fraction(_ frame: Int, of total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(frame) / Double(total)))
    }

    private func loopFraction(_ deck: DeckState) -> (start: Double, end: Double)? {
        guard let loop = deck.loop, deck.frameCount > 1 else { return nil }
        return (
            Double(loop.startFrame) / Double(deck.frameCount),
            Double(loop.endFrame) / Double(deck.frameCount)
        )
    }
}

struct VerticalFader: View {
    @Binding var value: Double
    var label: String

    private let thumbHeight: CGFloat = 26
    private let thumbWidth: CGFloat = 46

    var body: some View {
        GeometryReader { geo in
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
        .accessibilityLabel("Master volume")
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

    private let knob: CGFloat = 46

    var body: some View {
        GeometryReader { geo in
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
        .frame(height: 56)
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
