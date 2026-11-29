import DeckMixCore
import SwiftUI

/// One deck's transport. Mix and the other deck are the neighboring pages.
struct DeckScreen: View {
    @ObservedObject var model: MixerModel
    var deckID: DeckID

    private var deck: DeckState { model.state(deckID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(deckID.letter)
                    .font(Theme.display(34))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                titleBlock
                waveform
                Button {
                    Haptics.tap(.medium)
                    model.togglePlay(deckID)
                } label: {
                    Label(deck.isPlaying ? "Pause" : "Play", systemImage: deck.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(FillButtonStyle(fill: Theme.ink.opacity(deck.hasTrack ? 1 : 0.35), foreground: .white))
                .disabled(!deck.hasTrack)
                .accessibilityLabel(deck.isPlaying ? "Pause \(deckID.name)" : "Play \(deckID.name)")

                Button {
                    model.selectedDeck = deckID
                    model.showImporter = true
                } label: {
                    if deck.isAnalyzing {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.ink)
                            Text("Reading \(deckID.letter)…")
                        }
                    } else {
                        Text("Load into \(deckID.letter)")
                    }
                }
                .buttonStyle(FillButtonStyle(fill: Theme.card, foreground: Theme.ink))
                .disabled(deck.isAnalyzing)

                cueRow
                tempoBlock
                gridBlock
                if let hint = deck.tapHint {
                    Text(hint)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
                syncRow
                loopRow
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .paperScreen()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(deck.title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            Text(clockLine)
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.muted)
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(deck.hasTrack ? "\(deck.bpmText) BPM" : "Tempo")
                        .font(Theme.display(28).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    if deck.hasTrack, abs(deck.playbackRate - 1) > 0.004 {
                        Text("Heard \(deck.heardBPMText)  ·  ×\(String(format: "%.2f", deck.playbackRate))")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer()
                Button {
                    Haptics.tap(.medium)
                    model.tapTempo(deckID)
                } label: {
                    Text("Tap")
                        .font(.system(size: 15, weight: .semibold))
                        .tracking(1.1)
                        .textCase(.uppercase)
                        .frame(width: 72, height: 48)
                        .foregroundStyle(Theme.paper)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!deck.hasTrack)
                .opacity(deck.hasTrack ? 1 : 0.4)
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
                .paperLabel()
            HStack(spacing: 8) {
                gridButton("−1", caption: "beat") { model.nudgeGrid(deckID, beats: -1) }
                gridButton("−10", caption: "ms") { model.nudgeGrid(deckID, milliseconds: -10) }
                gridButton("+10", caption: "ms") { model.nudgeGrid(deckID, milliseconds: 10) }
                gridButton("+1", caption: "beat") { model.nudgeGrid(deckID, beats: 1) }
            }
        }
    }

    private var syncRow: some View {
        let enabled = model.canSync(deckID)
        let title = model.syncNote(deckID) ?? "Sync"
        return Button {
            model.sync(deckID)
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .tracking(1.3)
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(enabled ? Theme.ink : Theme.faint)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: enabled ? Theme.shadow : .clear, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("Sync \(deckID.name)")
        .accessibilityHint("Match tempo and line up beats with deck \(deckID.other.letter)")
    }

    private var loopRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Loop")
                .paperLabel()
            HStack(spacing: 8) {
                ForEach([4, 8, 16], id: \.self) { beats in
                    loopButton(beats: beats, isOn: deck.activeLoopBeats == beats)
                }
            }
        }
    }

    private func loopButton(beats: Int, isOn: Bool) -> some View {
        Button {
            Haptics.tap()
            model.setLoop(deckID, beats: beats)
        } label: {
            Text("\(beats)")
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? Color.white : Theme.ink)
                .background(
                    isOn ? Theme.accent : Theme.card,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .shadow(color: isOn ? .clear : Theme.shadow, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!deck.hasTrack)
        .opacity(deck.hasTrack ? 1 : 0.4)
        .accessibilityLabel("\(beats) beat loop")
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
                onScrub: deck.hasTrack ? { model.scrub(deckID, fraction: $0) } : nil
            )
            if deck.isAnalyzing {
                VStack(spacing: 8) {
                    ProgressView().tint(Theme.ink)
                    Text("Converting and finding the beat grid…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(height: 120)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .paperCard(radius: 12)
    }

    private var cueRow: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                model.setCue(deckID)
            } label: {
                Text("Set cue")
            }
            .buttonStyle(FillButtonStyle(fill: Theme.card, foreground: Theme.ink))
            .disabled(!deck.hasTrack)

            Button {
                Haptics.tap(.medium)
                model.jumpToCue(deckID)
            } label: {
                Text("Cue")
            }
            .buttonStyle(FillButtonStyle(
                fill: deck.cueFrame == nil ? Theme.card : Theme.ink,
                foreground: deck.cueFrame == nil ? Theme.muted : .white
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
                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(Theme.ink)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: Theme.shadow, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!deck.hasTrack)
        .opacity(deck.hasTrack ? 1 : 0.4)
        .accessibilityLabel("Tempo \(title)")
    }

    private func gridButton(_ title: String, caption: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                Text(caption)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Theme.ink)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Theme.shadow, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(deck.beatGrid == nil)
        .opacity(deck.beatGrid == nil ? 0.4 : 1)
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
