import DeckMixCore
import SwiftUI

/// Songs this app has already copied into its Documents folder.
struct LibraryScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        let entries = model.libraryEntries()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Library")
                    .font(Theme.display(34))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Songs loaded into t0. Tap to load into the deck that isn’t playing. Hold for A or B.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
                if entries.isEmpty {
                    Text("Nothing here yet. Load a track on A or B and it will stay in this list.")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.top, 12)
                } else {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .paperScreen()
    }

    private func row(_ entry: LibraryEntry) -> some View {
        Button {
            Haptics.tap()
            model.loadLibrary(entry)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if let artist = entry.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Text(detail(entry))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .paperCard(radius: 16)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Load into A") { model.loadLibrary(entry, into: .a) }
            Button("Load into B") { model.loadLibrary(entry, into: .b) }
        }
        .accessibilityLabel(entry.title)
        .accessibilityHint("Loads into \(model.preferredDeck().name). Hold to choose a deck.")
    }

    private func detail(_ entry: LibraryEntry) -> String {
        var parts = [TimeFormat.clock(frames: entry.frameCount, sampleRate: entry.sampleRate)]
        if let bpm = entry.bpm {
            parts.append(DeckState.formatBPM(bpm) + " BPM")
        }
        if let key = entry.keyLabel {
            parts.append(key)
        }
        return parts.joined(separator: "  ·  ")
    }
}
