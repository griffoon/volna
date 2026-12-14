import SwiftUI

struct CustomRoute: Identifiable, Hashable {
    let id: String
    let makeView: @MainActor () -> AnyView
    static func == (lhs: CustomRoute, rhs: CustomRoute) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// App-wide sheet destinations reachable from context menus anywhere.
@MainActor
@Observable
final class Router {
    enum Destination: Identifiable {
        case artist(id: String, name: String)
        case album(Album)
        case playlist(Playlist)
        case metatag(tag: String, title: String)
        case addToPlaylist(Track)
        case similar(Track)
        case about(Track)
        case liked
        case history
        case custom(CustomRoute)
        case devices
        case settings
        case waveSettings

        var id: String {
            switch self {
            case .artist(let id, _): "artist-\(id)"
            case .album(let album): "album-\(album.id.value)"
            case .playlist(let playlist): "playlist-\(playlist.id)"
            case .metatag(let tag, _): "metatag-\(tag)"
            case .addToPlaylist(let track): "add-\(track.id.value)"
            case .similar(let track): "similar-\(track.id.value)"
            case .about(let track): "about-\(track.id.value)"
            case .liked: "liked"
            case .history: "history"
            case .custom(let route): "custom-\(route.id)"
            case .devices: "devices"
            case .settings: "settings"
            case .waveSettings: "wave-settings"
            }
        }
    }

    var destination: Destination?
    /// Bumped when the Wave tab is tapped while already open: the screen scrolls to the top.
    var waveScrollToTop = 0
    /// Set to open the full player from anywhere; RootView consumes it.
    var playerRequested = false
    /// The Wave screen sits at its very top: the mini player steps aside there (the tab bar stays).
    var waveHeroFocused = true
    /// macOS command triggers (⌘K search, ⌘L lyrics, ⌘U queue, ⌘[ back).
    var searchRequested = false
    var inspectorToggle: String?
    var navigateBackTick = 0
    var miniPlayerToggleTick = 0
    var playlistsReloadTick = 0
    #if os(macOS)
    var musicHomeTick = 0
    #endif
}

struct DestinationView: View {
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let destination: Router.Destination

    var body: some View {
        #if os(macOS)
        ZStack(alignment: .topTrailing) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.06))

            Button {
                router.destination = nil
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.65), in: .circle)
                    .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Закрыть (Esc)")
            .padding(16)
        }
        #else
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть", systemImage: "xmark") {
                            router.destination = nil
                            dismiss()
                        }
                    }
                }
        }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .artist(let id, let name): ArtistView(artistID: id, name: name)
        case .album(let album): AlbumView(album: album)
        case .playlist(let playlist): PlaylistView(playlist: playlist)
        case .metatag(let tag, let title): MetatagView(tag: tag, title: title)
        case .addToPlaylist(let track): AddToPlaylistView(track: track)
        case .similar(let track): SimilarTracksView(track: track)
        case .about(let track): TrackAboutView(track: track)
        case .liked: LikedTracksView()
        case .history: HistoryView()
        case .custom(let route): route.makeView()
        case .devices: DevicesView()
        case .settings: SettingsView()
        case .waveSettings: WaveSettingsView()
        }
    }
}

/// Long-press actions shared by every track row and the full player.
struct TrackMenu: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router
    let track: Track

    var body: some View {
        Section {
            Button("Играть следующим", systemImage: "text.line.first.and.arrowtriangle.forward") {
                Haptics.success()
                player.playNext(track)
            }
            Button("В конец очереди", systemImage: "text.line.last.and.arrowtriangle.forward") {
                Haptics.success()
                player.enqueue(track)
            }
        }
        Section {
            Button("Похожие треки", systemImage: "square.stack.3d.down.right") {
                Haptics.tap()
                router.destination = .similar(track)
            }
            Button("Волна по треку", systemImage: "dot.radiowaves.left.and.right") {
                Haptics.launch()
                player.startWave(seeds: ["track:\(track.id.value)"], title: "Волна по треку")
            }
            Button(session.isLiked(track) ? "Убрать из любимых" : "Нравится",
                   systemImage: session.isLiked(track) ? "heart.slash" : "heart") {
                session.isLiked(track) ? Haptics.tap() : Haptics.success()
                Task { await session.toggleLike(track) }
            }
            Button("О треке", systemImage: "info.circle") {
                Haptics.tap()
                router.destination = .about(track)
            }
            if let url = track.shareURL {
                ShareLink(item: url, subject: Text(track.fullTitle),
                          message: Text("\(track.fullTitle) — \(track.artistLine)")) {
                    Label("Поделиться", systemImage: "square.and.arrow.up")
                }
            }
            Button("Добавить в плейлист", systemImage: "text.badge.plus") {
                Haptics.tap()
                router.destination = .addToPlaylist(track)
            }
            Button("Не рекомендовать", systemImage: "hand.thumbsdown", role: .destructive) {
                Haptics.slam()
                Task { await session.dislike(track) }
            }
        }
        Section {
            ForEach(track.artists) { artist in
                Button(artist.name, systemImage: "music.microphone") {
                    router.destination = .artist(id: artist.id.value, name: artist.name)
                }
            }
            if let album = track.albums?.first {
                Button(album.title, systemImage: "square.stack") {
                    router.destination = .album(album)
                }
            }
        }
    }
}

/// On macOS pushes onto the custom interactive swipe-back stack via `Router`;
/// on iOS uses native `NavigationLink`.
struct AppLink<Destination: View, Label: View>: View {
    @Environment(Router.self) private var router
    let route: Router.Destination
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label

    var body: some View {
        #if os(macOS)
        Button {
            router.destination = route
        } label: {
            label()
        }
        .buttonStyle(.plain)
        #else
        NavigationLink(destination: destination, label: label)
        #endif
    }
}
