import SwiftUI

#if os(iOS) && !VOLNA_IOS_EXEC
@main
#endif
public struct VolnaApp: App {
    @State private var session = Session()
    @State private var player = PlayerEngine()
    @State private var router = Router()

    #if os(macOS)
    @State private var pendingMusicLink: MacMusicLink?
    @State private var linkTask: Task<Void, Never>?
    @State private var musicLinksReady = false
    @State private var showsWhatsNew = false
    @State private var updater = MacUpdater()
    @State private var sheetWidth: CGFloat = 336
    @AppStorage(MacUpdater.automaticKey) private var checksForUpdates = true
    @AppStorage("lastSeenMacVersion") private var lastSeenMacVersion = ""
    #endif

    public init() {
        Brand.registerFonts()
    }

    public var body: some Scene {
        WindowGroup {
            Group {
                if session.isLoggedIn {
                    RootView()
                } else {
                    LoginView()
                }
            }
            .environment(session)
            .environment(player)
            .environment(router)
            .tint(Brand.acid)
            .preferredColorScheme(.dark)
            .task(id: session.isLoggedIn) {
                player.attach(session.client)
                #if os(macOS)
                musicLinksReady = session.isLoggedIn
                resolvePendingMusicLink()
                #endif
                session.onLike = { [player] track, liked in
                    player.noteLike(track, liked: liked)
                    player.refreshRemoteLike()
                }
                player.isLikedProvider = { [session] track in session.isLiked(track) }
                player.remoteLike = { [session] track in Task { await session.toggleLike(track) } }
                player.remoteDislike = { [session] track in Task { await session.dislike(track) } }
                session.onDislike = { [player] track in player.noteDislike(track) }
                await session.refreshAccount()
                player.uid = session.uid
                if let token = session.client?.token { Ynison.shared.start(token: token) } else { Ynison.shared.stop() }
            }
            .onOpenURL(perform: handle)
            #if os(macOS)
            .environment(updater)
            .overlay(alignment: .top) {
                if !showsWhatsNew { MacUpdateBanner(updater: updater) }
            }
            .task(id: checksForUpdates) {
                if checksForUpdates { await updater.runAutomaticChecks() }
            }
            .onAppear {
                let version = MacWhatsNewView.version
                guard !version.isEmpty else { return }
                if lastSeenMacVersion.isEmpty && !session.isLoggedIn {
                    lastSeenMacVersion = version
                } else if lastSeenMacVersion.isEmpty ||
                            version.compare(lastSeenMacVersion, options: .numeric) == .orderedDescending {
                    if MacWhatsNewView.notes(for: version).isEmpty {
                        lastSeenMacVersion = version
                    } else {
                        showsWhatsNew = true
                    }
                }
            }
            .sheet(isPresented: $showsWhatsNew) {
                MacWhatsNewView()
                    .onAppear { lastSeenMacVersion = MacWhatsNewView.version }
            }
            .environment(\.macSheetWidth, sheetWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                sheetWidth = max(320, $0 - 24)
            }
            .onChange(of: session.isLoggedIn) { _, signedIn in
                if !signedIn {
                    musicLinksReady = false
                    linkTask?.cancel()
                }
            }
            #endif
            .onChange(of: player.stream, initial: true) {
                VocalSeparator.shared.streamChanged(player.stream)
            }
            .task(id: hapticBass) {
                guard hapticBass else { return }
                await HapticBass.run(player: player)
            }
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") {
                    router.destination = .settings
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(!session.isLoggedIn)
            }

            CommandMenu("Воспроизведение") {
                Button(player.isPlaying ? "Пауза" : "Играть") {
                    if player.current == nil { player.startWave() } else { player.togglePlay() }
                }
                .keyboardShortcut("p", modifiers: .command)

                Button("Следующий трек") { player.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)

                Button("Предыдущий трек") { player.previous() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)

                Divider()

                Button("Громче") { player.setVolume(player.volume + 0.05) }
                    .keyboardShortcut(.upArrow, modifiers: .command)

                Button("Тише") { player.setVolume(player.volume - 0.05) }
                    .keyboardShortcut(.downArrow, modifiers: .command)

                Divider()

                Button("Нравится") {
                    if let track = player.current { Task { await session.toggleLike(track) } }
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Не рекомендовать (Дизлайк)") {
                    if let track = player.current { Task { await session.dislike(track) } }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            CommandMenu("Навигация") {
                Button("Быстрый поиск") { router.searchRequested = true }
                    .keyboardShortcut("k", modifiers: .command)

                Button("Назад") { router.navigateBackTick += 1 }
                    .keyboardShortcut("[", modifiers: .command)

                Divider()

                Button("Текст (Караоке)") { router.inspectorToggle = "lyrics" }
                    .keyboardShortcut("l", modifiers: .command)

                Button("Очередь") { router.inspectorToggle = "queue" }
                    .keyboardShortcut("u", modifiers: .command)

                Button("Звук и Голос") { router.inspectorToggle = "sound" }
                    .keyboardShortcut("e", modifiers: .command)

                Divider()

                Button("Мини-плеер") { router.miniPlayerToggleTick += 1 }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        #endif

        #if os(macOS)
        MenuBarExtra("Волна", systemImage: "waveform") {
            MacMenuBarView()
                .environment(session)
                .environment(player)
                .environment(router)
                .preferredColorScheme(.dark)
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    @AppStorage(HapticBass.storageKey) private var hapticBass = false

    /// `volna://wave`, `volna://liked`, `volna://toggle` — used by the widget and Control Center button.
    private func handle(_ url: URL) {
        #if os(macOS)
        let musicURL: URL?
        if url.scheme == "volna", url.host() == "open" {
            musicURL = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "url" }?.value.flatMap { URL(string: $0) }
        } else {
            musicURL = url
        }
        if let musicURL, let link = MacMusicLink(url: musicURL) {
            pendingMusicLink = link
            resolvePendingMusicLink()
            return
        }
        if let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            Task {
                do { try await MacWebLinkHandler.openInBrowser(url) }
                catch { reportLinkError(error) }
            }
            return
        }
        #endif
        guard url.scheme == "volna", session.isLoggedIn else { return }
        switch url.host() {
        case "wave":
            if player.isWave, player.current != nil {
                if !player.isPlaying { player.togglePlay() }
            } else {
                player.startWave()
            }
        case "toggle":
            if player.current == nil { player.startWave() } else { player.togglePlay() }
        case "liked":
            Task { await playLikedShuffled() }
        default:
            break
        }
    }

    #if os(macOS)
    private func resolvePendingMusicLink() {
        guard musicLinksReady, let link = pendingMusicLink, let client = session.client else { return }
        pendingMusicLink = nil
        linkTask?.cancel()
        linkTask = Task {
            do {
                var destination: Router.Destination?
                var track: Track?
                switch link {
                case .home:
                    router.musicHomeTick += 1
                    return
                case .track(let id, let album):
                    let ref = album.map { "\(id):\($0)" } ?? id
                    track = try await client.tracks(refs: [ref]).first { $0.id.value == id }
                    guard let track, track.available != false else { throw YMError.noStream }
                case .album(let id):
                    let album = try await client.album(id: id)
                    destination = .album(Album(id: album.id, title: album.title, coverUri: album.coverUri,
                        year: album.year, artists: album.artists, trackCount: album.tracks.count, releaseDate: album.releaseDate))
                case .artist(let id):
                    let artist = try await client.artistBrief(id: id).artist
                    destination = .artist(id: id, name: artist.name)
                case .playlist(let owner, let kind):
                    destination = .playlist(try await client.playlist(uid: owner, kind: kind))
                case .playlistUUID(let id):
                    destination = .playlist(try await client.playlist(uuid: id))
                case .genre(let tag):
                    destination = .metatag(tag: tag, title: tag)
                }
                try Task.checkCancellation()
                if let track { player.play([track]) }
                if let destination { router.destination = destination }
            } catch {
                if !Task.isCancelled { reportLinkError(error) }
            }
        }
    }

    private func reportLinkError(_ error: Error) {
        player.errorMessage = "Не удалось открыть ссылку. \(error.localizedDescription)"
    }
    #endif

    private func playLikedShuffled() async {
        if session.uid == nil { await session.refreshAccount() }
        guard let client = session.client, let uid = session.uid,
              let likes = try? await client.likedTracks(uid: uid),
              let tracks = try? await client.tracks(refs: Array(likes.map(\.ref).shuffled().prefix(100)))
        else { return }
        player.play(tracks)
    }
}
