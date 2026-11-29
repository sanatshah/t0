import DeckMixCore
import SwiftUI

struct MixerScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        GeometryReader { geo in
            let waveformHeight = min(118, max(74, (geo.size.height - 340) / 2))
            VStack(spacing: 10) {
                deckCard(.a, waveformHeight: waveformHeight)
                deckCard(.b, waveformHeight: waveformHeight)
                crossfader
                master
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.background)
    }

    private func deckCard(_ id: DeckID, waveformHeight: CGFloat) -> some View {
        let deck = model.state(id)
        let accent = Theme.accent(id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(id.letter)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .frame(width: 32, height: 32)
                    .background(accent, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(deck.title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(deck.hasTrack ? "\(deck.bpmText) BPM" : "Empty")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                playButton(id, accent: accent, enabled: deck.hasTrack, playing: deck.isPlaying)
            }

            ZStack {
                WaveformView(
                    waveform: deck.waveform,
                    playhead: fraction(deck.playhead, of: deck.frameCount),
                    loop: loopFraction(deck),
                    cue: deck.cueFrame.map { fraction($0, of: deck.frameCount) },
                    beatGrid: deck.beatGrid,
                    frameCount: deck.frameCount,
                    accent: accent,
                    onScrub: deck.hasTrack ? { model.scrub(id, fraction: $0) } : nil
                )
                if !deck.hasTrack {
                    Text("Swipe to Decks to load")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                } else if deck.isAnalyzing {
                    Text("Reading a new track…")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(height: waveformHeight)
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                Text("Vol")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
                    .frame(width: 26, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { model.state(id).volume },
                        set: { model.setVolume(id, $0) }
                    ),
                    in: 0...1
                )
                .tint(accent)
                .accessibilityLabel("\(id.name) volume")
            }

            HStack(spacing: 8) {
                Text("Loop")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
                ForEach([4, 8, 16], id: \.self) { beats in
                    loopButton(id, beats: beats, isOn: deck.activeLoopBeats == beats)
                }
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func playButton(_ id: DeckID, accent: Color, enabled: Bool, playing: Bool) -> some View {
        Button {
            Haptics.tap(.medium)
            model.togglePlay(id)
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 16, weight: .bold))
                .frame(width: 48, height: 48)
                .foregroundStyle(.white)
                .background(accent.opacity(enabled ? 1 : 0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(playing ? "Pause \(id.name)" : "Play \(id.name)")
    }

    private func loopButton(_ id: DeckID, beats: Int, isOn: Bool) -> some View {
        Button {
            Haptics.tap()
            model.setLoop(id, beats: beats)
        } label: {
            Text("\(beats)")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? Color.black : Color.white)
                .background(isOn ? Theme.loop : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(beats) beat loop")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var crossfader: some View {
        VStack(spacing: 6) {
            HStack {
                Text("A")
                    .foregroundStyle(Theme.deckA)
                Spacer()
                Text("Crossfader")
                    .foregroundStyle(Theme.tertiary)
                Spacer()
                Text("B")
                    .foregroundStyle(Theme.deckB)
            }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            CrossfaderControl(value: Binding(
                get: { model.crossfader },
                set: { model.setCrossfader($0) }
            ))
        }
        .padding(.horizontal, 4)
    }

    private var master: some View {
        HStack(spacing: 10) {
            Text("Master")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.secondary)
                .frame(width: 62, alignment: .leading)
            Slider(
                value: Binding(get: { model.master }, set: { model.setMaster($0) }),
                in: 0...1
            )
            .tint(.white)
            .accessibilityLabel("Master volume")
        }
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

struct CrossfaderControl: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let travel = max(width - 36, 1)
            let x = CGFloat(min(1, max(0, value))) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 6)
                    .padding(.horizontal, 18)
                Circle()
                    .fill(Color.white)
                    .frame(width: 36, height: 36)
                    .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let next = (gesture.location.x - 18) / travel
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
        .frame(height: 44)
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
