import DeckMixCore
import SwiftUI

struct FXScreen: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("FX")
                    .font(Theme.display(34))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Locked to the master tempo. 120 if that deck has no beat.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
                effectCard(
                    title: "Echo",
                    detail: "Damped repeats",
                    division: model.echoDivision,
                    seconds: model.echoSeconds,
                    feedback: Binding(
                        get: { model.echoFeedback / EffectTiming.maximumFeedback },
                        set: { model.setEchoFeedback($0 * EffectTiming.maximumFeedback) }
                    ),
                    choose: { model.setEchoDivision($0) }
                )
                effectCard(
                    title: "Delay",
                    detail: "Clean repeats",
                    division: model.delayDivision,
                    seconds: model.delaySeconds,
                    feedback: Binding(
                        get: { model.delayFeedback / EffectTiming.maximumFeedback },
                        set: { model.setDelayFeedback($0 * EffectTiming.maximumFeedback) }
                    ),
                    choose: { model.setDelayDivision($0) }
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .paperScreen()
    }

    private func effectCard(
        title: String,
        detail: String,
        division: BeatFraction,
        seconds: Double,
        feedback: Binding<Double>,
        choose: @escaping (BeatFraction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(detail)
                    .paperLabel(size: 10)
            }
            Text(String(format: "%.2f s", seconds))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(BeatFraction.allCases, id: \.self) { fraction in
                    beatButton(fraction, selected: fraction == division) {
                        choose(fraction)
                    }
                }
            }
            Text("Feedback")
                .paperLabel(size: 10)
            MasterFader(value: feedback, name: "\(title) feedback")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(radius: 16)
    }

    private func beatButton(_ fraction: BeatFraction, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label(fraction))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .background(selected ? Theme.accent : Theme.recess, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label(fraction)) beat")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ fraction: BeatFraction) -> String {
        switch fraction {
        case .quarter: return "1/4"
        case .half: return "1/2"
        case .threeQuarter: return "3/4"
        case .whole: return "1"
        }
    }
}
