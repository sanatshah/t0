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
                slotCard(.fx1)
                slotCard(.fx2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .paperScreen()
    }

    private func slotCard(_ slot: FXSlotID) -> some View {
        let kind = slot == .fx1 ? model.fx1Kind : model.fx2Kind
        let division = model.division(slot)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(slot.title)
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(kind.detail)
                    .paperLabel(size: 10)
            }
            HStack(spacing: 8) {
                ForEach(EffectKind.allCases, id: \.self) { option in
                    choiceButton(option.title, selected: option == kind) {
                        model.setFXKind(slot, option)
                    }
                    .accessibilityLabel("\(slot.title) \(option.title)")
                }
            }
            Text(String(format: "%.2f s", model.seconds(slot)))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(BeatFraction.allCases, id: \.self) { fraction in
                    beatButton(fraction, selected: fraction == division) {
                        model.setDivision(slot, fraction)
                    }
                }
            }
            Text("Feedback")
                .paperLabel(size: 10)
            MasterFader(
                value: Binding(
                    get: { model.feedback(slot) / EffectTiming.maximumFeedback },
                    set: { model.setFeedback(slot, $0 * EffectTiming.maximumFeedback) }
                ),
                name: "\(slot.title) feedback"
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(radius: 16)
    }

    private func choiceButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .background(selected ? Theme.accent : Theme.recess, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
