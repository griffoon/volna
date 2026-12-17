#if os(macOS)
import SwiftUI

/// Full-window player. Keep voice controls accessible even for instrumental tracks.
struct MacFullscreenPlayerView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router

    @Environment(\.macSheetWidth) private var sheetWidth

    private enum Panel: String, Identifiable {
        case queue = "Очередь"
        case equalizer = "Эквалайзер"
        case effects = "Скорость и реверберация"
        var id: String { rawValue }
    }
    @State private var panel: Panel?

    let lyrics: LyricsLoader
    let openArtist: (String, String) -> Void
    let openAlbum: (Album) -> Void
    let close: () -> Void

    @AppStorage("tunnelASCII") private var ascii = true
    @AppStorage(VisualizerEffect.storageKey) private var effectRaw = VisualizerEffect.smoke.rawValue
    @State private var showLyrics = false
    @State private var keepLyricsSpace = false
    @State private var showVoice = false
    @State private var separator = VocalSeparator.shared
    @State private var scrubbing: Double?
    @State private var slideDir: CGFloat = 1
    @State private var dragX: CGFloat = 0
    @State private var dragY: CGFloat = 0

    private var hasLyrics: Bool {
        guard player.current != nil else { return false }
        switch lyrics.lyrics {
        case .synced(let lines): return lines.contains { !$0.isBreak }
        case .plain(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return false
        }
    }

    // While fetching the next song, keep the previous layout until the result arrives.
    private var split: Bool {
        showLyrics && player.current != nil && (lyrics.lyrics == nil ? keepLyricsSpace : hasLyrics)
    }

    private var lyricsLabel: String {
        guard showLyrics && !hasLyrics else { return "Текст" }
        return lyrics.lyrics == nil ? "Загрузка…" : "Нет текста"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal visualizer filling the entire window
            CoverVisualizer(
                coverURI: player.current?.cover,
                ascii: ascii,
                isPlaying: player.isPlaying,
                active: true,
                accent: Theme.shared.accentRGB,
                effect: VisualizerEffect(rawValue: effectRaw) ?? .smoke,
                palette: Theme.shared.smokePalette
            )
            .ignoresSafeArea()

            // Soft vignette so foreground text and controls stay legible without killing the visualizer
            RadialGradient(
                colors: [.black.opacity(split ? 0.46 : 0.32), .black.opacity(0.68)],
                center: .center,
                startRadius: 100,
                endRadius: 820
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                GeometryReader { bar in
                    topBar(compact: bar.size.width < 550, iconsOnly: bar.size.width < 390)
                }
                .frame(height: 34)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                GeometryReader { proxy in
                    let narrow = proxy.size.width < 920
                    let portrait = proxy.size.width < 680
                    let column: CGFloat = portrait ? min(380, max(0, proxy.size.width - 48)) : (split ? (narrow ? 282 : 332) : 380)
                    let gap: CGFloat = narrow ? 24 : 52
                    let side = max(140, min(column - 8, proxy.size.height - 264))
                    HStack(spacing: gap) {
                        playerColumn(coverSize: side, inlineLyrics: portrait && split)
                            .frame(width: column)

                        if split && !portrait {
                            LyricsView(lyrics: lyrics.lyrics, writers: lyrics.writers, source: lyrics.source)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: 600, maxHeight: 620)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, narrow ? 24 : 44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.bottom, 28)
            }
            .offset(y: max(0, dragY))
            .opacity(1 - min(Double(max(0, dragY)) / 420.0, 0.55))
        }
        .onChange(of: split) { _, visible in
            keepLyricsSpace = visible
            dragY = 0
        }
        .animation(.easeInOut(duration: 0.26), value: split)
        .background(
            MacInteractiveSwipeRegion(
                onDeltaX: { dx in dragX = max(-160, min(160, dx)) },
                onEndX: { total in
                    if total < -65 {
                        slideDir = 1
                        Haptics.step()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                            dragX = 0
                            player.next()
                        }
                    } else if total > 65 {
                        slideDir = -1
                        Haptics.step()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                            dragX = 0
                            player.previous()
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragX = 0 }
                    }
                },
                onDeltaY: split ? nil : { dy in
                    if dy > 0 { dragY = dy }
                },
                onEndY: split ? nil : { total in
                    if total > 95 {
                        Haptics.tap()
                        close()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragY = 0 }
                    }
                }
            )
        )
        .preferredColorScheme(.dark)
    }

    // MARK: Top Bar (Clock + Visualizer picker + Round Close button)

    private func topBar(compact: Bool, iconsOnly: Bool) -> some View {
        let hideLyricsLabel = iconsOnly && (!showLyrics || hasLyrics)
        return HStack(spacing: compact ? 8 : 12) {
            if !compact {
                TimelineView(.everyMinute) { context in
                    HStack(spacing: 8) {
                        Text(context.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(Brand.mono(13, weight: .bold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                        Text(context.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Locale(identifier: "ru_RU"))).lowercased())
                            .font(Brand.mono(11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .frame(height: 34)
                }
            }
            Spacer()

            // Visualizer effect menu
            Menu {
                ForEach(VisualizerEffect.allCases) { effect in
                    Button {
                        effectRaw = effect.rawValue
                    } label: {
                        if effect.rawValue == effectRaw {
                            Label(effect.title, systemImage: "checkmark")
                        } else {
                            Text(effect.title)
                        }
                    }
                }
                Divider()
                Toggle("Терминальный режим (01)", isOn: $ascii)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                    Text((VisualizerEffect(rawValue: effectRaw) ?? .smoke).title)
                        .font(Brand.mono(12, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.white.opacity(0.08), in: .capsule)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button { showVoice.toggle() } label: {
                Image(systemName: separator.isActive ? "mic.slash.fill" : "music.mic")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(separator.isActive ? Brand.acid : .white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.09), in: .circle)
            }
            .buttonStyle(.plain)
            .help("Отделение голоса")
            .accessibilityLabel("Отделение голоса")
            .popover(isPresented: $showVoice, arrowEdge: .bottom) { vocalPanel }

            // Keep the preference for the next track even if this song has no lyrics.
            Button {
                showLyrics.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 12, weight: .semibold))
                    if !hideLyricsLabel {
                        Text(lyricsLabel)
                            .font(Brand.mono(12, weight: .semibold))
                    }
                }
                .foregroundStyle(split ? .black : .white.opacity(0.9))
                .padding(.horizontal, hideLyricsLabel ? 0 : 10)
                .frame(minWidth: 34, minHeight: 34)
                .background(split ? Brand.acid : .white.opacity(0.09), in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)
            .accessibilityLabel(lyricsLabel)
            .help(showLyrics ? "Выключить показ текста" : "Показать текст песни")

            moreMenu

            // Round close button
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.09), in: .circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Выйти из полноэкранного режима (Esc)")
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Очередь", systemImage: "list.bullet") { panel = .queue }
            Button("Эквалайзер", systemImage: "slider.horizontal.3") { panel = .equalizer }
            Button("Скорость и реверберация", systemImage: "waveform") { panel = .effects }
            Menu("Таймер сна", systemImage: "moon.zzz") { SleepTimerMenuItems() }
            Button("Мини-плеер", systemImage: "pip.enter") { router.miniPlayerToggleTick += 1 }
            if let track = player.current {
                Divider()
                TrackMenu(track: track)
            }
            Divider()
            Button("Устройства", systemImage: "airplayaudio") { router.destination = .devices }
            Button("Настройки", systemImage: "gearshape") { router.destination = .settings }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.09), in: .circle)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Ещё")
        .help("Действия с треком и настройки звука")
        .popover(item: $panel, arrowEdge: .bottom) { selected in
            VStack(spacing: 0) {
                HStack {
                    Text(selected.rawValue).font(.headline)
                    Spacer()
                    Button("Закрыть", systemImage: "xmark") { panel = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
                .padding(16)
                Divider()
                switch selected {
                case .queue: QueueView().frame(height: 400)
                case .equalizer: EqualizerView().frame(height: 440)
                case .effects: MacPlaybackEffects().padding(16)
                }
            }
            .frame(width: min(sheetWidth, selected == .equalizer ? 420 : 320))
            .tint(Brand.acid)
            .preferredColorScheme(.dark)
        }
    }

    // MARK: Center Player Column (clean, borderless, balanced proportions)

    private func playerColumn(coverSize: CGFloat, inlineLyrics: Bool) -> some View {
        VStack(spacing: 16) {
            if inlineLyrics {
                LyricsView(lyrics: lyrics.lyrics, writers: lyrics.writers, source: lyrics.source)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 12)
                    .transition(.opacity)
            } else {
                // Cover art floating cleanly over the visualizer with live finger tracking + directional slide
                ZStack {
                    CoverImage(uri: player.current?.cover, size: 600, corner: 18)
                        .frame(width: coverSize, height: coverSize)
                        .offset(x: dragX * 0.75)
                        .rotationEffect(.degrees(Double(dragX) * 0.03))
                        .id(player.current?.id.value ?? "none")
                        .transition(.asymmetric(
                            insertion: .move(edge: slideDir >= 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: slideDir >= 0 ? .leading : .trailing).combined(with: .opacity)
                        ))
                }
                .frame(width: coverSize, height: coverSize)
                .clipShape(.rect(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.1)))
                .shadow(color: .black.opacity(0.36), radius: 24, y: 12)
                .animation(.spring(response: 0.38, dampingFraction: 0.84), value: player.current?.id)
            }

            // Track title & Artist — clickable to open album / artist!
            VStack(spacing: 4) {
                Button {
                    if let album = player.current?.albums?.first { openAlbum(album) }
                } label: {
                    Text(player.current?.fullTitle ?? "Ничего не играет")
                        .font(.system(size: split ? 21 : 24, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .shadow(color: .black.opacity(0.6), radius: 10)
                }
                .buttonStyle(.plain)
                .help(player.current?.fullTitle ?? "")

                Button {
                    if let artist = player.current?.artists.first {
                        openArtist(artist.id.value, artist.name)
                    }
                } label: {
                    Text(player.current?.artistLine ?? "Волна")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                }
                .buttonStyle(.plain)
                .help(player.current?.artistLine ?? "")
            }
            .frame(maxWidth: .infinity)

            // Scrubber aligned cleanly to column width
            VStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { scrubbing ?? player.elapsed },
                        set: { scrubbing = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if !editing, let target = scrubbing {
                            player.seek(to: target)
                            scrubbing = nil
                        }
                    }
                )
                .tint(Brand.acid)
                .controlSize(.small)
                .disabled(player.duration <= 0)

                HStack {
                    Text(formatTime(scrubbing ?? player.elapsed))
                    Spacer()
                    Text(formatTime(player.duration))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .monospacedDigit()
            }

            // Balanced Transport + Like / Dislike
            HStack(spacing: 0) {
                if let track = player.current {
                    Button {
                        Haptics.slam()
                        Task { await session.dislike(track) }
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 40, height: 40)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help("Не рекомендовать")
                }

                Spacer()

                Button {
                    slideDir = -1
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) { player.previous() }
                } label: {
                    TransportGlyph.icon(.previous, height: 18)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .disabled(player.current == nil)

                Spacer()

                Button {
                    if player.current == nil { player.startWave() } else { player.togglePlay() }
                } label: {
                    ZStack {
                        Circle().fill(Brand.acid).frame(width: 58, height: 58)
                        if player.isLoading {
                            ProgressView().controlSize(.small).tint(.black)
                        } else {
                            TransportGlyph.icon(player.isPlaying ? .pause : .play, height: 22)
                                .foregroundStyle(.black)
                        }
                    }
                    .shadow(color: Brand.acid.opacity(0.20), radius: 12)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    slideDir = 1
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) { player.next() }
                } label: {
                    TransportGlyph.icon(.next, height: 18)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .disabled(player.current == nil)

                Spacer()

                if let track = player.current {
                    let liked = session.isLiked(track)
                    Button {
                        Task { await session.toggleLike(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(liked ? Brand.acid : .white.opacity(0.75))
                            .frame(width: 40, height: 40)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help(liked ? "Убрать из любимых" : "Нравится")
                }
            }

            // Clean bottom utility bar: Shuffle / Volume / Repeat / Share
            HStack(spacing: 14) {
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(player.isShuffled ? Brand.acid : .white.opacity(0.55))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .opacity(player.isWave ? 0.25 : 1)
                .disabled(player.isWave)

                HStack(spacing: 8) {
                    Button {
                        player.setVolume(player.volume > 0.01 ? 0 : 0.8)
                    } label: {
                        Image(systemName: player.volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width: 18)
                    }
                    .buttonStyle(.plain)

                    SystemVolumeSlider()
                        .controlSize(.mini)
                }
                .frame(maxWidth: .infinity)

                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.55) : Brand.acid)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)

                if let track = player.current {
                    MacTrackShareMenu(track: track, size: 30, iconSize: 13, circleBackground: true)
                }
            }
        }
    }

    private var vocalPanel: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Отделение голоса").font(.headline)
                Spacer()
                Button(separator.isActive ? "Вернуть голос" : "Отделить голос") {
                    separator.level = separator.isActive ? 1 : 0
                    Haptics.tap()
                }
                .controlSize(.small)
            }
            VocalSlider()
        }
        .padding(16)
        .frame(width: min(356, sheetWidth))
        .preferredColorScheme(.dark)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
#endif
