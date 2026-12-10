import SwiftUI

#if os(iOS) && !VOLNA_IOS_EXEC
@main
#endif
public struct VolnaApp: App {
    @State private var session = Session()
    @State private var player = PlayerEngine()
    @State private var router = Router()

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

    private func playLikedShuffled() async {
        if session.uid == nil { await session.refreshAccount() }
        guard let client = session.client, let uid = session.uid,
              let likes = try? await client.likedTracks(uid: uid),
              let tracks = try? await client.tracks(refs: Array(likes.map(\.ref).shuffled().prefix(100)))
        else { return }
        player.play(tracks)
    }
}
