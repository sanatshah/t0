import DeckMixCore
import SwiftUI

struct DecksScreen: View {
    @ObservedObject var model: MixerModel

    private var deckID: DeckID { model.selectedDeck }
    private var deck: DeckState { model.state(deckID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                selector
                titleBlock
                tempoBlock
                gridBlock
                if let hint = deck.tapHint {
                    Text(hint)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
                waveform
                cueRow
                Button {
                    Haptics.tap(.medium)
                    model.togglePlay(deckID)
                } label: {
                    Label(deck.isPlaying ? "Pause" : "Play", systemImage: deck.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(FillButtonStyle(fill: Theme.accent(deckID).opacity(deck.hasTrack ? 1 : 0.35)))
                .disabled(!deck.hasTrack)
                .accessibilityLabel(deck.isPlaying ? "Pause \(deckID.name)" : "Play \(deckID.name)")

                Button {
                    model.showImporter = true
                } label: {
                    if deck.isAnalyzing {
                        HStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("Reading \(deckID.name)…")
                        }
                    } else {
                        Text("Load into \(deckID.letter)")
                    }
                }
                .buttonStyle(FillButtonStyle(fill: Color.white.opacity(deck.isAnalyzing ? 0.12 : 0.16)))
                .disabled(deck.isAnalyzing)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.background)
    }

    private var selector: some View {
        HStack(spacing: 8) {
            ForEach(DeckID.allCases) { id in
                Button {
                    model.selectedDeck = id
                } label: {
                    Text(id.name)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(model.selectedDeck == id ? Color.black : Color.white)
                        .background(
                            model.selectedDeck == id ? Theme.accent(id) : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.selectedDeck == id ? .isSelected : [])
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(deck.title)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .lineLimit(2)
            Text(clockLine)
                .font(.system(size: 15, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.secondary)
        }
    }

    private var clockLine: String {
        let now = TimeFormat.clock(frames: deck.playhead, sampleRate: deck.sampleRate)
        let length = TimeFormat.clock(frames: deck.frameCount, sampleRate: deck.sampleRate)
        return deck.hasTrack ? "\(now)  /  \(length)" : "Nothing loaded"
    }

    private var tempoBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(deck.hasTrack ? "\(deck.bpmText) BPM" : "Tempo")
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                Spacer()
                Button {
                    Haptics.tap(.medium)
                    model.tapTempo(deckID)
                } label: {
                    Text("Tap")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .frame(width: 72, height: 48)
                        .foregroundStyle(.black)
                        .background(Theme.cue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!deck.hasTrack)
                .accessibilityLabel("Tap tempo")
            }
            HStack(spacing: 8) {
                nudge("−1", delta: -1)
                nudge("−.1", delta: -0.1)
                nudge("+.1", delta: 0.1)
                nudge("+1", delta: 1)
            }
        }
    }

    private var gridBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Beat grid")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.tertiary)
            HStack(spacing: 8) {
                gridButton("−1", caption: "beat") { model.nudgeGrid(deckID, beats: -1) }
                gridButton("−10", caption: "ms") { model.nudgeGrid(deckID, milliseconds: -10) }
                gridButton("+10", caption: "ms") { model.nudgeGrid(deckID, milliseconds: 10) }
                gridButton("+1", caption: "beat") { model.nudgeGrid(deckID, beats: 1) }
            }
        }
    }

    private var waveform: some View {
        ZStack {
            WaveformView(
                waveform: deck.waveform,
                playhead: fraction(deck.playhead, of: deck.frameCount),
                loop: loopFraction(deck),
                cue: deck.cueFrame.map { fraction($0, of: deck.frameCount) },
                beatGrid: deck.beatGrid,
                frameCount: deck.frameCount,
                accent: Theme.accent(deckID),
                onScrub: deck.hasTrack ? { model.scrub(deckID, fraction: $0) } : nil
            )
            if deck.isAnalyzing {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("Converting and finding the beat grid…")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        .frame(height: 120)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var cueRow: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                model.setCue(deckID)
            } label: {
                Text("Set cue")
            }
            .buttonStyle(FillButtonStyle(fill: Color.white.opacity(0.1)))
            .disabled(!deck.hasTrack)

            Button {
                Haptics.tap(.medium)
                model.jumpToCue(deckID)
            } label: {
                Text("Cue")
            }
            .buttonStyle(FillButtonStyle(
                fill: deck.cueFrame == nil ? Color.white.opacity(0.08) : Theme.cue,
                foreground: deck.cueFrame == nil ? .white : .black
            ))
            .disabled(deck.cueFrame == nil)
            .accessibilityLabel("Jump to cue")
        }
    }

    private func nudge(_ title: String, delta: Double) -> some View {
        Button {
            Haptics.tap()
            model.nudgeBPM(deckID, by: delta)
        } label: {
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!deck.hasTrack)
        .accessibilityLabel("Tempo \(title)")
    }

    private func gridButton(_ title: String, caption: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                Text(caption)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(.white)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(deck.beatGrid == nil)
        .accessibilityLabel("Grid \(title) \(caption)")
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
