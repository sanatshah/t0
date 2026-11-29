import DeckMixCore
import SwiftUI

struct WaveformView: View {
    let waveform: Waveform
    var playhead: Double
    var loop: (start: Double, end: Double)?
    var cue: Double?
    var beatGrid: BeatGrid?
    var frameCount: Int
    var accent: Color
    var onScrub: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geo in
            canvas
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .modifier(ScrubModifier(enabled: onScrub != nil, width: geo.size.width, onScrub: onScrub))
        }
        .accessibilityLabel("Waveform")
        .accessibilityValue("Playhead \(Int(playhead * 100)) percent")
    }

    private var canvas: some View {
        Canvas { context, size in
            draw(in: context, size: size)
        }
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        var center = Path()
        center.move(to: CGPoint(x: 0, y: size.height / 2))
        center.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        context.stroke(center, with: .color(.white.opacity(0.14)), lineWidth: 1)

        if let loop, loop.end > loop.start {
            let rect = CGRect(
                x: CGFloat(loop.start) * size.width,
                y: 0,
                width: max(2, CGFloat(loop.end - loop.start) * size.width),
                height: size.height
            )
            context.fill(Path(rect), with: .color(Theme.loop.opacity(0.16)))
        }

        let count = waveform.count
        if count > 0 {
            let barWidth = size.width / CGFloat(count)
            let mid = size.height / 2
            for index in 0..<count {
                let x = CGFloat(index) * barWidth
                let played = (CGFloat(index) + 0.5) / CGFloat(count) <= CGFloat(min(1, max(0, playhead)))
                let top = mid - CGFloat(waveform.maximums[index]) * (mid - 2)
                let bottom = mid - CGFloat(waveform.minimums[index]) * (mid - 2)
                let rect = CGRect(x: x, y: top, width: max(1, barWidth + 0.3), height: max(1.5, bottom - top))
                context.fill(Path(rect), with: .color(accent.opacity(played ? 0.95 : 0.35)))
            }
        }

        drawBeatTicks(in: context, size: size)

        if let cue {
            let x = CGFloat(min(1, max(0, cue))) * size.width
            var mark = Path()
            mark.move(to: CGPoint(x: x, y: 0))
            mark.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(mark, with: .color(Theme.cue), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        }

        let playX = CGFloat(min(1, max(0, playhead))) * size.width
        var playheadPath = Path()
        playheadPath.move(to: CGPoint(x: playX, y: 0))
        playheadPath.addLine(to: CGPoint(x: playX, y: size.height))
        context.stroke(playheadPath, with: .color(.white), lineWidth: 1.5)
        context.fill(
            Path(ellipseIn: CGRect(x: playX - 4, y: 3, width: 8, height: 8)),
            with: .color(.white)
        )
    }

    private func drawBeatTicks(in context: GraphicsContext, size: CGSize) {
        guard let beatGrid, frameCount > 1, beatGrid.framesPerBeat > 0 else { return }
        let spacing = CGFloat(beatGrid.framesPerBeat) / CGFloat(frameCount) * size.width
        let step = spacing >= 7 ? 1 : 4
        var beatIndex = 0
        var frame = beatGrid.firstDownbeatFrame
        if frame < 0 {
            let skip = ((-frame) + beatGrid.framesPerBeat - 1) / beatGrid.framesPerBeat
            frame += skip * beatGrid.framesPerBeat
            beatIndex += skip
        }
        while frame < frameCount {
            if beatIndex % step == 0 {
                let x = CGFloat(frame) / CGFloat(frameCount) * size.width
                let bar = beatIndex % 4 == 0
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: 0))
                tick.addLine(to: CGPoint(x: x, y: bar ? 9 : 5))
                context.stroke(tick, with: .color(.white.opacity(bar ? 0.85 : 0.35)), lineWidth: 1)
            }
            frame += beatGrid.framesPerBeat
            beatIndex += 1
            if beatIndex > 20_000 { break }
        }
    }
}

/// Keeps the page swipe alive on an empty waveform, and takes the drag once
/// there is a track to scrub.
private struct ScrubModifier: ViewModifier {
    var enabled: Bool
    var width: CGFloat
    var onScrub: ((Double) -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard width > 0, let onScrub else { return }
                        onScrub(min(1, max(0, value.location.x / width)))
                    }
            )
        } else {
            content
        }
    }
}
