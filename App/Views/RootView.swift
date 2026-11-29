import SwiftUI

struct RootView: View {
    @StateObject private var model = MixerModel()
    @State private var page = 0

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                TabView(selection: $page) {
                    MixerScreen(model: model).tag(0)
                    DecksScreen(model: model).tag(1)
                    SoonScreen().tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
        .fileImporter(
            isPresented: $model.showImporter,
            allowedContentTypes: TrackLoader.contentTypes,
            allowsMultipleSelection: false,
            onCompletion: model.handlePickedFile
        )
        .alert("Deck Mix", isPresented: errorIsPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Deck Mix")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            pageButton("Mix", index: 0)
            pageButton("Decks", index: 1)
            pageButton("Later", index: 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func pageButton(_ title: String, index: Int) -> some View {
        Button {
            page = index
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .foregroundStyle(page == index ? Color.white : Theme.secondary)
                .background(page == index ? Color.white.opacity(0.14) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(page == index ? .isSelected : [])
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }
}
