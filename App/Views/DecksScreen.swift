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
                HStack(alignment: .center) {
                    Text(deckID.letter)
                        .font(Theme.display(34))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    masterButton
                }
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

                tempoBlock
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

    private var masterButton: some View {
        let on = model.isMaster(deckID)
        return Button {
            model.makeMaster(deckID)
        } label: {
            Text("Master")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.3)
                .textCase(.uppercase)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(on ? Theme.paper : Theme.ink)
                .background(on ? Theme.ink : Theme.card, in: Capsule())
                .shadow(color: on ? .clear : Theme.shadow, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "\(deckID.name) is the tempo master" : "Make \(deckID.name) the tempo master")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var tempoBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(deck.hasTrack ? "\(deck.bpmText) BPM" : "Tempo")
                .font(Theme.display(28).monospacedDigit())
                .foregroundStyle(Theme.ink)
            if deck.hasTrack, deck.beatGrid == nil, !deck.isAnalyzing {
                Text("No beat detected")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
            } else if deck.hasTrack, abs(deck.playbackRate - 1) > 0.004 {
                Text("Heard \(deck.heardBPMText)  ·  ×\(String(format: "%.2f", deck.playbackRate))")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var syncRow: some View {
        let locked = model.isSyncLocked(deckID)
        let enabled = model.canSync(deckID) || locked
        let title = model.syncNote(deckID) ?? "Sync"
        return Button {
            model.toggleSync(deckID)
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .tracking(1.3)
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(locked ? Color.white : (enabled && !model.isMaster(deckID) ? Theme.ink : Theme.faint))
                .background(locked ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: locked || !enabled ? .clear : Theme.shadow, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(model.isMaster(deckID) || !enabled)
        .accessibilityLabel(locked ? "Sync on for \(deckID.name)" : "Sync \(deckID.name)")
        .accessibilityHint("Match tempo and line up beats with the master")
        .accessibilityAddTraits(locked ? .isSelected : [])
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
                cue: nil,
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
