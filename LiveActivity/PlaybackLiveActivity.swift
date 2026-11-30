import ActivityKit
import SwiftUI
import WidgetKit

private let cream = Color(red: 244.0 / 255, green: 241.0 / 255, blue: 234.0 / 255)
private let ink = Color(red: 43.0 / 255, green: 43.0 / 255, blue: 43.0 / 255)
private let muted = Color(red: 140.0 / 255, green: 132.0 / 255, blue: 120.0 / 255)

struct PlaybackLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlaybackAttributes.self) { context in
            lockScreen(context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Mark(side: 44)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.bpm)
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.titles)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Mark(side: 24)
            } compactTrailing: {
                Text(context.state.bpm)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            } minimal: {
                Mark(side: 22)
            }
        }
    }

    private func lockScreen(_ state: PlaybackAttributes.ContentState) -> some View {
        HStack(spacing: 12) {
            Mark(side: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.titles)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                Text(state.bpm)
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .foregroundStyle(muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .activityBackgroundTint(cream)
    }
}

private struct Mark: View {
    var side: CGFloat

    var body: some View {
        Image("AppMark")
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
            .accessibilityLabel("t0")
    }
}

@main
struct PlaybackWidgets: WidgetBundle {
    var body: some Widget {
        PlaybackLiveActivity()
    }
}
