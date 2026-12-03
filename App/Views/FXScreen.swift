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
                ForEach(EffectKind.allCases, id: \.self) { kind in
                    effectCard(kind)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .paperScreen()
    }

    private func effectCard(_ kind: EffectKind) -> some View {
        let settings = model.parameters(for: kind)
        let assigned = model.slot(of: kind)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(kind.title)
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(kind.detail)
                    .paperLabel(size: 10)
            }
            assignmentToggle(kind, assigned: assigned)
            Text(String(format: "%.2f s", model.seconds(for: kind)))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(BeatFraction.allCases, id: \.self) { fraction in
                    beatButton(fraction, selected: fraction == settings.division) {
                        model.setDivision(kind, fraction)
                    }
                }
            }
            Text("Feedback")
                .paperLabel(size: 10)
            MasterFader(
                value: Binding(
                    get: { model.parameters(for: kind).feedback / EffectTiming.maximumFeedback },
                    set: { model.setFeedback(kind, $0 * EffectTiming.maximumFeedback) }
                ),
                name: "\(kind.title) feedback"
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(radius: 16)
    }

    private func assignmentToggle(_ kind: EffectKind, assigned: FXSlotID?) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                slotSegment(.fx1, kind: kind, assigned: assigned)
                slotSegment(.fx2, kind: kind, assigned: assigned)
            }
            HStack(spacing: 2) {
                slotSegment(.fx3, kind: kind, assigned: assigned)
                slotSegment(.fx4, kind: kind, assigned: assigned)
            }
        }
        .padding(3)
        .background(Theme.recess, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func slotSegment(_ slot: FXSlotID, kind: EffectKind, assigned: FXSlotID?) -> some View {
        segment(slot.title, selected: assigned == slot) {
            model.assign(kind, to: assigned == slot ? nil : slot)
        }
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.6)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .background(selected ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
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
