import SwiftUI

struct RootView: View {
    @StateObject private var model = MixerModel()
    @State private var page = 0

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                TabView(selection: $page) {
                    MixerScreen(model: model).tag(0)
                    LibraryScreen(model: model).tag(1)
                    DeckScreen(model: model, deckID: .a).tag(2)
                    DeckScreen(model: model, deckID: .b).tag(3)
                    FXScreen(model: model).tag(4)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                pageDots
            }
        }
        .preferredColorScheme(.light)
        .tint(Theme.accent)
        .onAppear { model.start() }
        .fileImporter(
            isPresented: $model.showImporter,
            allowedContentTypes: TrackLoader.contentTypes,
            allowsMultipleSelection: false,
            onCompletion: model.handlePickedFile
        )
        .alert("t0", isPresented: errorIsPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("Wordmark")
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .scaledToFit()
                .frame(height: 16)
                .accessibilityLabel("t0")
            Spacer(minLength: 8)
            pageButton("Mix", index: 0)
            pageButton("Lib", index: 1)
            pageButton("A", index: 2)
            pageButton("B", index: 3)
            pageButton("FX", index: 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func pageButton(_ title: String, index: Int) -> some View {
        Button {
            page = index
        } label: {
            Text(title)
                .font(.system(size: 12, weight: page == index ? .semibold : .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .padding(.horizontal, 2)
                .padding(.vertical, 6)
                .foregroundStyle(page == index ? Theme.ink : Theme.muted)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(page == index ? .isSelected : [])
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            pageDot("Mix", index: 0)
            pageDot("Library", index: 1)
            pageDot("A", index: 2)
            pageDot("B", index: 3)
            pageDot("FX", index: 4)
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func pageDot(_ title: String, index: Int) -> some View {
        Button {
            page = index
        } label: {
            Circle()
                .fill(page == index ? Theme.accent : Theme.faint)
                .frame(width: 7, height: 7)
                .frame(width: 28, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(page == index ? .isSelected : [])
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }
}
