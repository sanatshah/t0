import SwiftUI

struct SoonScreen: View {
    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Coming soon")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text("This page is empty on purpose.\nNothing is assigned to it in v1.")
                .font(.system(size: 17, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
