import SwiftUI
import UIKit

/// Paper: warm stock, charcoal ink, one burnt-orange accent.
enum Theme {
    static let paper = Color(red: 244.0 / 255, green: 241.0 / 255, blue: 234.0 / 255)
    static let card = Color(red: 252.0 / 255, green: 250.0 / 255, blue: 245.0 / 255)
    static let ink = Color(red: 43.0 / 255, green: 43.0 / 255, blue: 43.0 / 255)
    static let muted = Color(red: 140.0 / 255, green: 132.0 / 255, blue: 120.0 / 255)
    static let faint = Color(red: 214.0 / 255, green: 208.0 / 255, blue: 196.0 / 255)
    static let accent = Color(red: 217.0 / 255, green: 98.0 / 255, blue: 43.0 / 255)
    static let recess = Color(red: 228.0 / 255, green: 221.0 / 255, blue: 208.0 / 255)

    static let background = paper
    static let text = ink
    static let secondary = muted
    static let tertiary = muted

    static let shadow = Color.black.opacity(0.07)
    static let shadowRadius: CGFloat = 9
    static let shadowY: CGFloat = 4
    static let corner: CGFloat = 16

    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight)
    }

    static func label(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .medium)
    }
}

extension View {
    func paperScreen() -> some View {
        background {
            Theme.paper
                .overlay { PaperGrain().equatable() }
                .ignoresSafeArea()
        }
    }

    func paperCard(radius: CGFloat = Theme.corner) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: Theme.shadow, radius: Theme.shadowRadius, y: Theme.shadowY)
    }

    func paperLabel(size: CGFloat = 11) -> some View {
        font(Theme.label(size))
            .tracking(1.6)
            .textCase(.uppercase)
            .foregroundStyle(Theme.muted)
    }
}

/// A few fixed specks so the stock isn't a flat fill.
/// Equatable so the mixer’s playhead ticks do not redraw the specks.
struct PaperGrain: View, Equatable {
    static func == (lhs: PaperGrain, rhs: PaperGrain) -> Bool { true }

    var body: some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            var state: UInt64 = 0xD3C6_5EED
            func unit() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1
                return CGFloat(state >> 33) / CGFloat(UInt64(1) << 31)
            }
            let count = min(1400, Int(size.width * size.height / 280))
            for _ in 0..<count {
                let x = unit() * size.width
                let y = unit() * size.height
                let dot = CGRect(x: x, y: y, width: 1.1, height: 1.1)
                let dark = unit() > 0.65
                context.fill(Path(ellipseIn: dot), with: .color(Theme.ink.opacity(dark ? 0.045 : 0.018)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func warn() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

struct FillButtonStyle: ButtonStyle {
    var fill: Color
    var foreground: Color = Theme.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                fill.opacity(configuration.isPressed ? 0.82 : 1),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .shadow(color: Theme.shadow, radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
