import SwiftUI

#if os(iOS)
/// Shows the mini player only once something has been played. Hiding the accessory needs
/// iOS 26.1; on 26.0 it stays visible as before.
private struct MiniPlayerAccessory<Accessory: View>: ViewModifier {
    let visible: Bool
    @ViewBuilder let accessory: () -> Accessory

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: visible, content: accessory)
        } else {
            content.tabViewBottomAccessory(content: accessory)
        }
    }
}
#endif

struct RootView: View {
    enum TabID: Hashable {
        case wave, library, search
    }

    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @State private var tab: TabID = .wave
    @State private var showPlayer = false
    @Namespace private var playerZoom

    var body: some View {
        #if os(macOS)
        MacRootView()
        #else
        TabView(selection: Binding(get: { tab }, set: { picked in
            // Tapping the Wave tab while it's open takes the screen back to the top,
            // like tapping the status bar.
            if picked == tab, picked == .wave { router.waveScrollToTop += 1 }
            tab = picked
        })) {
            Tab("Волна", systemImage: "waveform", value: .wave) {
                WaveView()
            }
            Tab("Коллекция", systemImage: "music.note.square.stack", value: .library) {
                LibraryView()
            }
            Tab(value: .search, role: .search) {
                SearchView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(MiniPlayerAccessory(visible: player.current != nil && !(tab == .wave && router.waveHeroFocused)) {
            MiniPlayer { showPlayer = true }
                .matchedTransitionSource(id: "player", in: playerZoom)
        })
        .sheet(isPresented: $showPlayer) {
            NowPlayingView()
                .navigationTransition(.zoom(sourceID: "player", in: playerZoom))
        }
        .sheet(item: Binding(get: { showPlayer ? nil : router.destination },
                             set: { router.destination = $0 })) { destination in
            DestinationView(destination: destination)
        }
        .onChange(of: router.playerRequested) { _, requested in
            guard requested else { return }
            router.playerRequested = false
            if player.current != nil { showPlayer = true }
        }
        .onChange(of: router.destination?.id) { _, id in
            if id != nil { showPlayer = false }
        }
        .onChange(of: player.errorMessage) { _, message in
            if message != nil { Haptics.error() }
        }
        .task(id: player.current?.cover) {
            await Theme.shared.update(coverURI: player.current?.cover)
        }
        .alert("Ошибка", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        #endif
    }
}
