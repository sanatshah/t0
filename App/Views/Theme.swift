import SwiftUI
import UIKit

enum Theme {
    static let background = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.13, green: 0.13, blue: 0.145)
    static let text = Color.white
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.38)
    static let deckA = Color(red: 1.0, green: 0.38, blue: 0.27)
    static let deckB = Color(red: 0.29, green: 0.56, blue: 1.0)
    static let loop = Color(red: 0.56, green: 0.95, blue: 0.64)
    static let cue = Color(red: 1.0, green: 0.78, blue: 0.28)

    static func accent(_ deck: DeckID) -> Color {
        deck == .a ? deckA : deckB
    }
}

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

struct FillButtonStyle: ButtonStyle {
    var fill: Color
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                fill.opacity(configuration.isPressed ? 0.72 : 1),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
