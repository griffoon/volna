#if os(macOS)
import SwiftUI

extension EnvironmentValues {
    @Entry var compactDetail = false
    @Entry var macSheetWidth: CGFloat = 720
}

enum MacSection: Hashable {
    case wave
    case search
    case liked
    case history
    case library
    case playlist(Playlist)
}

enum MacPushRoute: Hashable {
    case artist(id: String, name: String)
    case album(Album)
    case playlist(Playlist)
    case metatag(tag: String, title: String)
    case similar(Track)
    case about(Track)
    case liked
    case history
    case custom(CustomRoute)
}

enum MacInspectorTab: String, CaseIterable, Identifiable {
    case queue = "Очередь"
    case lyrics = "Текст"
    case sound = "Звук"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .queue: "list.bullet"
        case .lyrics: "quote.bubble"
        case .sound: "slider.horizontal.3"
        }
    }
}

struct MacRootView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router

    @State private var section: MacSection = .wave
    @State private var path: [MacPushRoute] = []
    @State private var backDragX: CGFloat = 0
    @State private var backCommit: UUID?
    @State private var inspector: MacInspectorTab? = nil
    @State private var showSidebar = true
    @State private var sidebarBtnHover = false
    @State private var sidebarButtonCenter = CGPoint(x: 96, y: 16)
    @State private var showIdle = false
    @State private var isMiniPlayer = false
    @State private var miniFloating = true
    @State private var savedWindowFrame: CGRect?
    @State private var hostWindow: NSWindow?
    @State private var keyMonitor: Any?
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var renamingSidebarPlaylist: Playlist?
    @State private var renameSidebarTitle = ""
    @State private var deletingSidebarPlaylist: Playlist?
    @State private var playlists: [Playlist] = []
    @State private var sheetDestination: Router.Destination?
    @State private var lyrics = LyricsLoader()

    private static let sidebarWidth: CGFloat = 224
    private static let sidebarSpacing: CGFloat = 10
    private static let sidebarDelta: CGFloat = sidebarWidth + sidebarSpacing

    private let minFullWidth: CGFloat = 360
    @State private var drawerOpen = false

    var body: some View {
        ZStack {
            if isMiniPlayer {
                MacMiniPlayerView(
                    isFloating: $miniFloating,
                    expand: { toggleMiniPlayer(false) }
                )
                .frame(minWidth: 220, maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                GeometryReader { proxy in
                    fullWindowBody(width: proxy.size.width)
                }
                .ignoresSafeArea(.container, edges: .top)
                    .frame(minWidth: minFullWidth, minHeight: 620)
                    .opacity(showIdle ? 0 : 1)
                    .scaleEffect(showIdle ? 0.97 : 1)
                    .allowsHitTesting(!showIdle)

                if showIdle {
                    MacFullscreenPlayerView(
                        lyrics: lyrics,
                        openArtist: { id, name in
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { showIdle = false }
                            push(.artist(id: id, name: name))
                        },
                        openAlbum: { album in
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { showIdle = false }
                            push(.album(album))
                        },
                        close: {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { showIdle = false }
                        }
                    )
                    .frame(minWidth: minFullWidth, minHeight: 620)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
                }
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showIdle)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: isMiniPlayer)
        .background(MacWindowAccessor { window in
            if hostWindow !== window { hostWindow = window }
            // AppKit positions the traffic lights differently across macOS versions.
            if !isMiniPlayer, !window.styleMask.contains(.fullScreen),
               let zoom = window.standardWindowButton(.zoomButton), !zoom.isHidden {
                let rect = zoom.convert(zoom.bounds, to: nil)
                let center = CGPoint(x: rect.maxX + 28, y: window.frame.height - rect.midY)
                if center.y > 0, center.y < 32, center != sidebarButtonCenter {
                    sidebarButtonCenter = center
                }
            }
        })
        .onAppear {
            if keyMonitor == nil {
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    // Spacebar (keyCode 49) toggles Play/Pause unless typing in a text field / alert
                    if event.keyCode == 49,
                       event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                       !(event.window?.firstResponder is NSTextView) {
                        if player.current == nil {
                            player.startWave()
                        } else {
                            player.togglePlay()
                        }
                        return nil
                    }
                    return event
                }
            }
        }
        .onDisappear {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }
        .onChange(of: router.destination?.id, initial: true) { _, _ in
            guard let dest = router.destination else { return }
            router.destination = nil
            if isMiniPlayer { toggleMiniPlayer(false) }
            showIdle = false
            handleDestination(dest)
        }
        .onChange(of: router.musicHomeTick, initial: true) { _, tick in
            guard tick != 0 else { return }
            router.musicHomeTick = 0
            if isMiniPlayer { toggleMiniPlayer(false) }
            showIdle = false
            sheetDestination = nil
            path.removeAll()
            section = .wave
            router.waveScrollToTop += 1
        }
        .onChange(of: router.miniPlayerToggleTick) { _, _ in
            toggleMiniPlayer(!isMiniPlayer)
        }
        .onChange(of: miniFloating) { _, floating in
            if isMiniPlayer {
                hostWindow?.level = floating ? .floating : .normal
            }
        }
        .task(id: player.current?.cover) {
            await Theme.shared.update(coverURI: player.current?.cover)
        }
        .task(id: player.current?.id) {
            guard let track = player.current else { return }
            await lyrics.load(track, client: session.client)
        }
        .task(id: session.uid) {
            await loadPlaylists()
        }
    }

    private func toggleMiniPlayer(_ enable: Bool) {
        guard enable != isMiniPlayer else { return }
        let window = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        if enable {
            showIdle = false
            if let window {
                savedWindowFrame = window.frame
                let size: CGFloat = 264
                // Anchor near the top-right corner of the current window
                let newOrigin = NSPoint(
                    x: window.frame.maxX - size,
                    y: window.frame.maxY - size
                )
                isMiniPlayer = true
                window.minSize = NSSize(width: 220, height: 220)
                window.maxSize = NSSize(width: 420, height: 420)
                window.isMovableByWindowBackground = true
                window.level = miniFloating ? .floating : .normal
                window.standardWindowButton(.closeButton)?.isHidden = true
                window.standardWindowButton(.miniaturizeButton)?.isHidden = true
                window.standardWindowButton(.zoomButton)?.isHidden = true
                window.setFrame(NSRect(origin: newOrigin, size: NSSize(width: size, height: size)), display: true, animate: true)
            } else {
                isMiniPlayer = true
            }
        } else {
            isMiniPlayer = false
            if let window {
                window.minSize = NSSize(width: minFullWidth, height: 620)
                window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                window.isMovableByWindowBackground = false
                window.level = .normal
                window.standardWindowButton(.closeButton)?.isHidden = false
                window.standardWindowButton(.miniaturizeButton)?.isHidden = false
                window.standardWindowButton(.zoomButton)?.isHidden = false
                let target = savedWindowFrame ?? NSRect(x: window.frame.origin.x, y: window.frame.origin.y, width: 1180, height: 760)
                window.setFrame(target, display: true, animate: true)
            }
        }
    }

    private func sidebarPanel(width: CGFloat = Self.sidebarWidth) -> some View {
        sidebar
            .frame(width: width)
            .background(Color(white: 0.065), in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
            .clipShape(.rect(cornerRadius: 14))
    }

    private func inspectorPanel(_ tab: MacInspectorTab) -> some View {
        MacInspectorPanel(tab: Binding(
            get: { tab },
            set: { inspector = $0 }
        ), lyrics: lyrics, close: {
            withAnimation(.snappy) { inspector = nil }
        })
        .frame(width: 300)
        .background(Color(white: 0.065), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
        .clipShape(.rect(cornerRadius: 14))
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private func fullWindowBody(width: CGFloat) -> some View {
        let compactWindow = width < 790
        let overlaySidebar = width < 960
        let sidebarVisible = overlaySidebar ? drawerOpen : showSidebar
        let overlayInspector = width - (sidebarVisible && !overlaySidebar ? Self.sidebarDelta : 0) < 726
        return VStack(spacing: 8) {
            // Slim native titlebar drag + sidebar toggle + double-click-to-zoom strip (sits flush with traffic lights)
            HStack(spacing: 8) {
                Button {
                    if overlaySidebar {
                        drawerOpen.toggle()
                        if drawerOpen { inspector = nil }
                    } else {
                        showSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(sidebarBtnHover ? 0.9 : 0.58))
                        .frame(width: 28, height: 24)
                        .background(.white.opacity(sidebarBtnHover ? 0.12 : 0), in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { hovering in sidebarBtnHover = hovering }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .help(sidebarVisible ? "Скрыть сайдбар (⌃⌘S)" : "Показать сайдбар (⌃⌘S)")
                .accessibilityLabel(sidebarVisible ? "Скрыть боковую панель" : "Показать боковую панель")
                .padding(.leading, sidebarButtonCenter.x - 12 - 14)
                if compactWindow && !path.isEmpty && !drawerOpen {
                    Button(action: popRoute) {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Назад (⌘[)")
                    .accessibilityLabel("Назад")
                }

                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(count: 2) {
                        (hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow)?.zoom(nil)
                    }
            }
            .frame(height: sidebarButtonCenter.y * 2)

            HStack(spacing: Self.sidebarSpacing) {
                if !overlaySidebar && showSidebar { sidebarPanel() }

                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    let progress = min(max(backDragX / width, 0), 1)
                    ZStack(alignment: .topLeading) {
                        navigationLayer(top: path.isEmpty, visible: path.count <= 1,
                                        dim: 1 - progress, offset: -48 * (1 - progress)) {
                            detailContent(compactWindow: compactWindow).id(section)
                        }

                        ForEach(Array(path.enumerated()), id: \.offset) { index, route in
                            let top = index == path.count - 1
                            navigationLayer(top: top, visible: index >= path.count - 2,
                                            dim: 1 - progress, offset: -48 * (1 - progress)) {
                                routeView(route)
                                    .id(route)
                                    .overlay(alignment: .topLeading) { if !compactWindow { backButton } }
                            }
                            .offset(x: top ? backDragX : 0)
                            .transition(.move(edge: .trailing))
                            .zIndex(Double(index + 1))
                        }
                    }
                    .environment(\.compactDetail, width < 580)
                    .background {
                        MacInteractiveSwipeRegion(
                            yieldToHorizontalScroll: true,
                            enabled: !path.isEmpty && !showIdle && sheetDestination == nil && backCommit == nil,
                            positiveXOnly: true,
                            onDeltaX: { backDragX = min(width, max(0, $0)) },
                            onEndX: { finishBackSwipe($0, width: width) }
                        )
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.055), in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
                .clipShape(.rect(cornerRadius: 14))

                if !overlayInspector, let tab = inspector { inspectorPanel(tab) }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if overlayInspector, let tab = inspector {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.5).onTapGesture { inspector = nil }
                        inspectorPanel(tab)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                }
            }
            .overlay(alignment: .leading) {
                if overlaySidebar {
                    // Keep the drawer laid out between taps, including its scroll position.
                    let panelWidth = min(288, max(0, width - 24) * 0.8)
                    ZStack(alignment: .leading) {
                        Color.black.opacity(drawerOpen ? 0.62 : 0)
                            .onTapGesture { drawerOpen = false }
                        sidebarPanel(width: panelWidth)
                            .shadow(color: .black.opacity(0.4), radius: 12, x: 6)
                            .offset(x: drawerOpen ? 0 : -panelWidth - 32)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                    .allowsHitTesting(drawerOpen)
                    .accessibilityHidden(!drawerOpen)
                    .animation(.easeOut(duration: 0.11), value: drawerOpen)
                }
            }
            .onChange(of: overlaySidebar) { _, _ in drawerOpen = false }
            .onChange(of: inspector) { _, tab in if tab != nil { drawerOpen = false } }

            MacPlayerDock(
                compact: compactWindow,
                inspector: $inspector,
                openMiniPlayer: { toggleMiniPlayer(true) },
                openFullscreen: { withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { showIdle = true } },
                openArtist: { id, name in push(.artist(id: id, name: name)) },
                openAlbum: { album in push(.album(album)) }
            )
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .ignoresSafeArea(.container, edges: .top)
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let disliked = session.lastDisliked {
                MacDislikeToast(track: disliked) {
                    Task { await session.undoDislike(disliked) }
                }
                .padding(.bottom, 92)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: session.lastDisliked?.id)
        .animation(.snappy, value: inspector)
        .sheet(item: $sheetDestination) { dest in
            if case .settings = dest {
                SettingsView()
                    .environment(\.compactDetail, width < 704)
                    .frame(width: min(680, width - 24), height: 500)
                    .presentationSizing(.fitted)
            } else {
                DestinationView(destination: dest)
                    .environment(\.compactDetail, width < 574)
                    .frame(width: min(550, width - 24), height: 540)
                    .presentationSizing(.fitted)
            }
        }
        .alert("Новый плейлист", isPresented: $showCreatePlaylist) {
            TextField("Название", text: $newPlaylistTitle)
            Button("Отмена", role: .cancel) {}
            Button("Создать") { Task { await createPlaylist() } }
        }
        .alert("Переименовать плейлист", isPresented: Binding(
            get: { renamingSidebarPlaylist != nil },
            set: { if !$0 { renamingSidebarPlaylist = nil } }
        )) {
            TextField("Название", text: $renameSidebarTitle)
            Button("Отмена", role: .cancel) { renamingSidebarPlaylist = nil }
            Button("Сохранить") {
                if let pl = renamingSidebarPlaylist {
                    renamingSidebarPlaylist = nil
                    Task { await renameSidebarPlaylist(pl, to: renameSidebarTitle) }
                }
            }
        }
        .confirmationDialog(
            "Удалить «\(deletingSidebarPlaylist?.title ?? "")»?",
            isPresented: Binding(
                get: { deletingSidebarPlaylist != nil },
                set: { if !$0 { deletingSidebarPlaylist = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Удалить", role: .destructive) {
                if let pl = deletingSidebarPlaylist {
                    deletingSidebarPlaylist = nil
                    Task { await deleteSidebarPlaylist(pl) }
                }
            }
        } message: {
            Text("Плейлист пропадёт и в официальном приложении.")
        }
        .alert("Ошибка", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onChange(of: router.playerRequested) { _, requested in
            guard requested else { return }
            router.playerRequested = false
            showIdle = true
        }
        .onChange(of: router.searchRequested) { _, requested in
            guard requested else { return }
            router.searchRequested = false
            section = .search
            path.removeAll()
        }
        .onChange(of: router.inspectorToggle) { _, target in
            guard let target else { return }
            router.inspectorToggle = nil
            let mapped: MacInspectorTab? = switch target {
            case "queue": .queue
            case "lyrics": .lyrics
            case "sound": .sound
            default: nil
            }
            withAnimation(.snappy) {
                inspector = (inspector == mapped) ? nil : mapped
            }
        }
        .onChange(of: router.navigateBackTick) { _, _ in
            popRoute()
        }
        .onChange(of: router.playlistsReloadTick) { _, _ in
            Task { await loadPlaylists() }
        }
        .onChange(of: section) { _, _ in
            drawerOpen = false
            resetBackSwipe()
            path.removeAll()
        }
        .onChange(of: path.isEmpty) { _, isEmpty in
            if isEmpty { resetBackSwipe() }
        }
        .onChange(of: showIdle) { _, isShowing in
            if isShowing { drawerOpen = false; resetBackSwipe() }
        }
        .onChange(of: sheetDestination?.id) { _, destination in
            if destination != nil { resetBackSwipe() }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sidebarGroup("ГЛАВНОЕ") {
                        sidebarItem("Поиск", symbol: "magnifyingglass", shortcut: "⌘K", value: .search)
                        sidebarItem("Моя волна", symbol: "waveform", value: .wave)
                    }

                    sidebarGroup("КОЛЛЕКЦИЯ") {
                        sidebarItem("Мне нравится", symbol: "heart.fill", badge: session.likedRefs.isEmpty ? nil : "\(session.likedRefs.count)", value: .liked)
                        sidebarItem("История", symbol: "clock.arrow.circlepath", value: .history)
                        sidebarItem("Коллекция", symbol: "music.note.square.stack", value: .library)
                    }

                    LazyVStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("ПЛЕЙЛИСТЫ")
                                .font(Brand.mono(11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                            Spacer()
                            Button {
                                newPlaylistTitle = ""
                                showCreatePlaylist = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Brand.acid)
                                    .frame(width: 20, height: 20)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help("Создать плейлист")
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 2)

                        ForEach(playlists) { playlist in
                            let selected = section == .playlist(playlist)
                            Button {
                                withAnimation(.snappy(duration: 0.22)) { drawerOpen = false; section = .playlist(playlist) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "music.note.list")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(selected ? Brand.acid : .white.opacity(0.45))
                                        .frame(width: 18)
                                    Text(playlist.title)
                                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .white : .white.opacity(0.74))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(selected ? Brand.acid.opacity(0.14) : .clear, in: .rect(cornerRadius: 7))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Переименовать", systemImage: "pencil") {
                                    renameSidebarTitle = playlist.title
                                    renamingSidebarPlaylist = playlist
                                }
                                if let url = playlist.shareURL {
                                    ShareLink(item: url, subject: Text(playlist.title)) {
                                        Label("Поделиться", systemImage: "square.and.arrow.up")
                                    }
                                }
                                Divider()
                                Button("Удалить плейлист", systemImage: "trash", role: .destructive) {
                                    deletingSidebarPlaylist = playlist
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)

            Divider().overlay(.white.opacity(0.08))

            HStack(spacing: 10) {
                Button {
                    sheetDestination = .devices
                } label: {
                    Label("Устройства", systemImage: "hifispeaker.2")
                        .font(Brand.mono(11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Другие устройства (Ynison)")

                Spacer()

                Button {
                    sheetDestination = .settings
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Настройки (⌘,)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(white: 0.05))
        }
        .background(Color(white: 0.05))
    }

    private func sidebarGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Brand.mono(11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            content()
        }
    }

    private func sidebarItem(_ title: String, symbol: String, shortcut: String? = nil, badge: String? = nil, value: MacSection) -> some View {
        let selected = section == value
        return Button {
            withAnimation(.snappy(duration: 0.22)) { drawerOpen = false; section = value }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected || symbol == "heart.fill" ? Brand.acid : .white.opacity(0.55))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : .white.opacity(0.74))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(Brand.mono(11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                } else if let shortcut {
                    Text(shortcut)
                        .font(Brand.mono(11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(selected ? Brand.acid.opacity(0.14) : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Detail Content

    @ViewBuilder
    private func detailContent(compactWindow: Bool) -> some View {
        switch section {
        case .wave:
            MacWaveView(
                compactWindow: compactWindow,
                openWaveSettings: { sheetDestination = .waveSettings },
                openFullscreen: { withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { showIdle = true } },
                openArtist: { id, name in push(.artist(id: id, name: name)) },
                openAlbum: { album in push(.album(album)) },
                visualizerActive: path.isEmpty && !showIdle,
                trackSwipeEnabled: path.isEmpty && !showIdle && sheetDestination == nil
            )
        case .search:
            SearchView()
        case .liked:
            LikedTracksView()
        case .history:
            HistoryView()
        case .library:
            LibraryView()
        case .playlist(let playlist):
            PlaylistView(playlist: playlist)
                .id(playlist.id)
        }
    }

    @ViewBuilder
    private func routeView(_ route: MacPushRoute) -> some View {
        switch route {
        case .artist(let id, let name): ArtistView(artistID: id, name: name)
        case .album(let album): AlbumView(album: album)
        case .playlist(let playlist): PlaylistView(playlist: playlist)
        case .metatag(let tag, let title): MetatagView(tag: tag, title: title)
        case .similar(let track): SimilarTracksView(track: track)
        case .about(let track): TrackAboutView(track: track)
        case .liked: LikedTracksView()
        case .history: HistoryView()
        case .custom(let custom): custom.makeView()
        }
    }

    private func navigationLayer<Content: View>(
        top: Bool, visible: Bool, dim: CGFloat, offset: CGFloat, @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.055))
            .overlay { Color.black.opacity(top ? 0 : 0.45 * dim).allowsHitTesting(false) }
            .offset(x: top ? 0 : offset)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(top)
            .accessibilityHidden(!top)
    }

    private var backButton: some View {
        Button(action: popRoute) {
            Image(systemName: "chevron.left")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.black.opacity(0.65), in: .circle)
                .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(14)
        .help("Назад (⌘[)")
    }

    private func finishBackSwipe(_ distance: CGFloat, width: CGFloat) {
        guard !path.isEmpty, backCommit == nil else { return }
        guard distance > width * 0.20 else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { backDragX = 0 }
            return
        }
        Haptics.tick()
        let commit = UUID()
        backCommit = commit
        withAnimation(.easeOut(duration: 0.22), completionCriteria: .logicallyComplete) {
            backDragX = width
        } completion: {
            guard backCommit == commit, !path.isEmpty else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                path.removeLast()
                resetBackSwipe()
            }
        }
    }

    private func resetBackSwipe() {
        backCommit = nil
        backDragX = 0
    }

    private func push(_ route: MacPushRoute) {
        resetBackSwipe()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
            path.append(route)
        }
    }

    private func popRoute() {
        guard !path.isEmpty, backCommit == nil else { return }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
            path.removeLast()
            resetBackSwipe()
        }
    }

    private func handleDestination(_ dest: Router.Destination) {
        switch dest {
        case .artist(let id, let name): push(.artist(id: id, name: name))
        case .album(let album): push(.album(album))
        case .playlist(let playlist): push(.playlist(playlist))
        case .metatag(let tag, let title): push(.metatag(tag: tag, title: title))
        case .similar(let track): push(.similar(track))
        case .about(let track): push(.about(track))
        case .liked: push(.liked)
        case .history: push(.history)
        case .custom(let custom): push(.custom(custom))
        case .addToPlaylist, .devices, .settings, .waveSettings:
            sheetDestination = dest
        }
    }

    private func loadPlaylists() async {
        guard let client = session.client, let uid = session.uid else { return }
        if let loaded = try? await client.playlists(uid: uid) {
            playlists = loaded
            if case .playlist(let current) = section, !loaded.contains(where: { $0.id == current.id }) {
                section = .wave
            }
        }
    }

    private func renameSidebarPlaylist(_ playlist: Playlist, to rawTitle: String) async {
        let value = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let client = session.client, let uid = session.uid else { return }
        if let updated = try? await client.renamePlaylist(kind: playlist.kind.value, uid: uid, title: value) {
            await loadPlaylists()
            if case .playlist(let current) = section, current.id == playlist.id {
                section = .playlist(updated)
            }
        }
    }

    private func deleteSidebarPlaylist(_ playlist: Playlist) async {
        guard let client = session.client, let uid = session.uid else { return }
        if (try? await client.deletePlaylist(kind: playlist.kind.value, uid: uid)) != nil {
            await loadPlaylists()
        }
    }

    private func createPlaylist() async {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let client = session.client, let uid = session.uid else { return }
        if let created = try? await client.createPlaylist(title: title, uid: uid, isPublic: false) {
            playlists.insert(created, at: 0)
            section = .playlist(created)
        }
    }
}

// MARK: - Persistent Bottom Player Dock

struct MacPlayerDock: View {
    let compact: Bool
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @Binding var inspector: MacInspectorTab?
    let openMiniPlayer: () -> Void
    let openFullscreen: () -> Void
    let openArtist: (String, String) -> Void
    let openAlbum: (Album) -> Void

    @State private var scrubbing: Double?
    @State private var showUtilities = false
    @State private var seekHovered = false
    @State private var coverHovered = false
    @State private var hoverX: CGFloat?

    private var currentProgress: Double {
        guard player.duration > 0 else { return 0 }
        let t = scrubbing ?? player.elapsed
        return min(max(t / player.duration, 0), 1)
    }

    private var metadata: some View {
        // Left: Cover + Track/Artist + Like & Dislike
        HStack(spacing: compact ? 8 : 12) {
            Button(action: openFullscreen) {
                CoverImage(uri: player.current?.cover, size: 120, corner: 10)
                    .frame(width: 48, height: 48)
                    .overlay {
                        if coverHovered && player.current != nil {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(.black.opacity(0.55))
                                .overlay {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .transition(.opacity)
                        }
                    }
            }
            .buttonStyle(.plain)
            .onHover { hovering in withAnimation(.easeOut(duration: 0.14)) { coverHovered = hovering } }
            .help("Полноэкранный плеер")
            .disabled(player.current == nil)

            VStack(alignment: .leading, spacing: 2) {
                if let track = player.current {
                    Button {
                        if let album = track.albums?.first { openAlbum(album) }
                    } label: {
                        Text(track.fullTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 5) {
                        Button {
                            if let artist = track.artists.first {
                                openArtist(artist.id.value, artist.name)
                            }
                        } label: {
                            Text(track.artistLine)
                                .font(Brand.mono(11))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)

                        if player.stream?.isReplacement == true, !player.isLoading {
                            Image(systemName: "lock.open.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Brand.acid)
                                .fixedSize()
                                .help("FckCensor, версия без цензуры")
                                .accessibilityLabel("FckCensor, версия без цензуры")
                        }
                    }
                } else {
                    Text("Волна")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("нажми play для старта")
                        .font(Brand.mono(11))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .layoutPriority(-1)

            if !compact, let track = player.current {
                let liked = session.isLiked(track)
                HStack(spacing: 4) {
                    Button {
                        Task { await session.toggleLike(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(liked ? Brand.acid : .white.opacity(0.7))
                            .frame(width: 30, height: 30)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(liked ? "Убрать из любимых (⌘⇧L)" : "Нравится (⌘⇧L)")

                    Button {
                        Haptics.slam()
                        Task { await session.dislike(track) }
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width: 30, height: 30)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Не рекомендовать (⌘⇧D)")

                    MacTrackShareMenu(track: track, size: 30, iconSize: 14, circleBackground: false)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shuffleButton: some View {
        Button { player.toggleShuffle() } label: {
            Image(systemName: "shuffle")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(player.isShuffled ? Brand.acid : .white.opacity(0.5))
        }
        .buttonStyle(.plain)
        .opacity(player.isWave ? 0.25 : 1)
        .disabled(player.isWave)
        .help("Перемешать")
    }

    private var repeatButton: some View {
        Button { player.cycleRepeat() } label: {
            Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.5) : Brand.acid)
        }
        .buttonStyle(.plain)
        .help("Повтор")
    }

    private var transport: some View {
        // Center: Clean transport + subtle time readout
        VStack(spacing: 3) {
            HStack(spacing: compact ? 6 : 18) {
                if !compact { shuffleButton }

                Button { player.previous() } label: {
                    TransportGlyph.icon(.previous, height: 14)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(player.current == nil)
                .help("Предыдущий трек (⌘←)")

                Button {
                    if player.current == nil { player.startWave() } else { player.togglePlay() }
                } label: {
                    ZStack {
                        Circle().fill(Brand.acid).frame(width: 38, height: 38)
                        if player.isLoading {
                            ProgressView().controlSize(.small).tint(.black)
                        } else {
                            TransportGlyph.icon(player.isPlaying ? .pause : .play, height: 15)
                                .foregroundStyle(.black)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Играть / Пауза (⌘P)")

                Button { player.next() } label: {
                    TransportGlyph.icon(.next, height: 14)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(player.current == nil)
                .help("Следующий трек (⌘→)")

                if !compact { repeatButton }
            }
        }
        .frame(width: compact ? 106 : 210)
    }

    private var utilities: some View {
        // Right: Inspector buttons + Volume + Mini-Player + Fullscreen
        HStack(spacing: 4) {
            if compact { shuffleButton }
            ForEach(MacInspectorTab.allCases) { tab in
                Button {
                    showUtilities = false
                    withAnimation(.snappy) {
                        inspector = (inspector == tab) ? nil : tab
                    }
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(inspector == tab ? Brand.acid : .white.opacity(0.65))
                        .frame(width: 30, height: 30)
                        .background(inspector == tab ? Brand.acid.opacity(0.14) : .clear, in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(tab.rawValue)
            }

            HStack(spacing: 6) {
                Button {
                    player.setVolume(player.volume > 0.01 ? 0 : 0.8)
                } label: {
                    Image(systemName: volumeIcon)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 20)
                }
                .buttonStyle(.plain)
                .help("Громкость (⌘↑ / ⌘↓)")

                SystemVolumeSlider()
                    .controlSize(.mini)
                    .frame(width: compact ? 62 : 82)
            }

            if compact { repeatButton }
            Button {
                showUtilities = false
                openMiniPlayer()
            } label: {
                Image(systemName: "pip.enter")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Мини-плеер (⌘⇧M)")
        }
        .frame(maxWidth: .infinity, alignment: compact ? .center : .trailing)
    }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 6) {
                    metadata
                    transport
                    Button { showUtilities.toggle() } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ещё")
                    .help("Очередь, текст и управление звуком")
                    .popover(isPresented: $showUtilities, arrowEdge: .top) {
                        utilities.frame(width: 288).padding(10)
                    }
                }
                .onDisappear { showUtilities = false }
            } else {
                HStack(spacing: 16) {
                    metadata
                    transport
                    utilities
                }
            }
        }
            .padding(.horizontal, compact ? 10 : 16)
            .padding(.top, 4)
            .frame(height: 68)
            .background(Color(white: 0.075), in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))
            .overlay(alignment: .top) {
                // Unclipped seek bar flush along the top edge, with cursor-following time pill!
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    let active = seekHovered || scrubbing != nil
                    let barHeight: CGFloat = active ? 6 : 3
                    let fillWidth = max(0, min(width, width * currentProgress))
                    let cursorX = hoverX.map { max(0, min(width, $0)) } ?? fillWidth
                    let cursorTime = player.duration > 0 ? (scrubbing ?? Double(cursorX / width) * player.duration) : 0

                    ZStack(alignment: .topLeading) {
                        Capsule()
                            .fill(.white.opacity(0.14))
                            .frame(width: width, height: barHeight)

                        Capsule()
                            .fill(Brand.acid)
                            .frame(width: fillWidth, height: barHeight)

                        if active && player.duration > 0 {
                            Circle()
                                .fill(Brand.acid)
                                .frame(width: 12, height: 12)
                                .shadow(color: Brand.acid.opacity(0.75), radius: 6)
                                .offset(x: max(0, min(width - 12, fillWidth - 6)), y: -3)

                            Text("\(formatTime(cursorTime)) / \(formatTime(player.duration))")
                                .font(Brand.mono(10, weight: .bold))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                                .fixedSize()
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.9), in: .capsule)
                                .overlay(Capsule().stroke(Brand.acid.opacity(0.5), lineWidth: 1))
                                .offset(x: max(0, min(width - 88, cursorX - 44)), y: -30)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: width, height: 14, alignment: .topLeading)
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            seekHovered = true
                            hoverX = loc.x
                        case .ended:
                            seekHovered = false
                            hoverX = nil
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard player.duration > 0 else { return }
                                hoverX = value.location.x
                                let ratio = min(max(value.location.x / width, 0), 1)
                                scrubbing = ratio * player.duration
                            }
                            .onEnded { value in
                                guard player.duration > 0 else { return }
                                let ratio = min(max(value.location.x / width, 0), 1)
                                player.seek(to: ratio * player.duration)
                                scrubbing = nil
                            }
                    )
                }
                .frame(height: 14)
                .padding(.horizontal, 12)
                .offset(y: -1)
                .animation(.easeOut(duration: 0.14), value: seekHovered)
            }
            .onTrackpadHorizontalSwipe(
                onSwipeLeft: { Haptics.step(); player.next() },
                onSwipeRight: { Haptics.step(); player.previous() }
            )
    }

    private var volumeIcon: String {
        switch player.volume {
        case ..<0.01: "speaker.slash.fill"
        case ..<0.45: "speaker.wave.1.fill"
        default: "speaker.wave.2.fill"
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Right Inspector Panel (Queue / Lyrics / Sound)

struct MacInspectorPanel: View {
    @Binding var tab: MacInspectorTab
    let lyrics: LyricsLoader
    let close: () -> Void
    @Environment(PlayerEngine.self) private var player
    @State private var separator = VocalSeparator.shared
    @State private var showsVoiceControls = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $tab) {
                    ForEach(MacInspectorTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            Divider().overlay(.white.opacity(0.08))

            Group {
                switch tab {
                case .queue:
                    QueueView()
                case .lyrics:
                    VStack(spacing: 0) {
                        LyricsView(lyrics: lyrics.lyrics, writers: lyrics.writers, source: lyrics.source)
                            .frame(maxHeight: .infinity)
                            .padding(.horizontal, 12)
                        if player.current != nil {
                            Divider().overlay(.white.opacity(0.08))
                            voiceControls
                        }
                    }
                case .sound:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Отделение голоса")
                                .font(Brand.mono(11, weight: .bold))
                                .foregroundStyle(Brand.acid)
                            VocalSlider()
                            Divider().overlay(.white.opacity(0.1))
                            MacPlaybackEffects()
                            Divider().overlay(.white.opacity(0.1))
                            EqualizerView()
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(white: 0.05))
    }

    private var voiceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    showsVoiceControls.toggle()
                    if showsVoiceControls, !separator.isActive { separator.level = 0 }
                }
            } label: {
                HStack(spacing: 7) {
                    Label(
                        separator.isActive ? "Отделение голоса" : "Отделить голос",
                        systemImage: separator.isActive ? "music.mic.circle.fill" : "music.mic"
                    )
                    Spacer()
                    Image(systemName: showsVoiceControls ? "chevron.down" : "chevron.up")
                        .accessibilityHidden(true)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(separator.isActive ? Brand.acid : .white.opacity(0.85))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showsVoiceControls ? "Свернуть настройки голоса" : "Открыть настройки голоса")

            if showsVoiceControls {
                VocalSlider()
            }
        }
        .padding(12)
    }
}

// MARK: - Share Menu

struct MacTrackShareMenu: View {
    @Environment(\.macSheetWidth) private var sheetWidth
    let track: Track
    var size: CGFloat = 34
    var iconSize: CGFloat = 14
    var circleBackground = true

    @State private var copied = false
    @State private var showCard = false

    var body: some View {
        Menu {
            if let url = track.shareURL {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    Haptics.success()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.8))
                        copied = false
                    }
                } label: {
                    Label("Скопировать ссылку", systemImage: "link")
                }

                ShareLink(
                    item: url,
                    subject: Text(track.fullTitle),
                    message: Text("\(track.fullTitle) — \(track.artistLine)")
                ) {
                    Label("Поделиться…", systemImage: "square.and.arrow.up")
                }
            }

            Button {
                showCard = true
            } label: {
                Label("Карточка трека", systemImage: "photo")
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "square.and.arrow.up")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(copied ? Brand.acid : .white.opacity(0.75))
                .frame(width: size, height: size)
                .background(circleBackground ? .white.opacity(0.1) : .clear, in: .circle)
                .contentShape(.rect)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Поделиться")
        .sheet(isPresented: $showCard) {
            ShareCardSheet(track: track)
                .frame(width: min(sheetWidth, 460), height: 560)
        }
    }
}

// MARK: - Dislike Undo Toast

struct MacDislikeToast: View {
    let track: Track
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.thumbsdown.fill")
                .foregroundStyle(Brand.acid)
            Text("Больше не рекомендовать «\(track.fullTitle)»")
                .font(Brand.mono(12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Button("Отменить", action: undo)
                .font(Brand.mono(12, weight: .bold))
                .foregroundStyle(Brand.acid)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.88), in: .capsule)
        .overlay(Capsule().stroke(Brand.acid.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    }
}

// MARK: - macOS Menu Bar Mini-Player

struct MacMenuBarView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let track = player.current {
                HStack(spacing: 10) {
                    CoverImage(uri: track.cover, size: 120, corner: 6)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.fullTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artistLine)
                            .font(Brand.mono(11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                HStack(spacing: 14) {
                    Button {
                        Task { await session.dislike(track) }
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                    }
                    .help("Не рекомендовать")

                    Spacer()

                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill")
                    }
                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(Brand.acid)
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                    }

                    Spacer()

                    let liked = session.isLiked(track)
                    Button {
                        Task { await session.toggleLike(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .foregroundStyle(liked ? Brand.acid : .primary)
                    }
                    .help(liked ? "Убрать из любимых" : "Нравится")
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    player.startWave()
                } label: {
                    Label("Включить Мою волну", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.acid)
            }

            Divider()

            HStack {
                Button("Открыть Волну") {
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.plain)
                .font(Brand.mono(11, weight: .medium))

                Spacer()

                Button("Выход") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(Brand.mono(11))
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 270)
    }
}
#endif
