import SwiftUI

struct SoonScreen: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("Later")
                .paperLabel(size: 12)
            Text("Coming soon")
                .font(Theme.display(34))
                .foregroundStyle(Theme.ink)
            Text("This page is empty on purpose.\nNothing is assigned to it in v1.")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperScreen()
    }
}
