#if os(macOS)
import SwiftUI

/// Full-window macOS visualizer & karaoke player: replaces `NavigationSplitView` cleanly
/// (so the sidebar toolbar button disappears), adds full playback controls, readable glass
/// surfaces over the Metal ASCII visualizer, and a toggleable side-by-side Lyrics mode.
struct MacFullscreenPlayerView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session

    let lyrics: LyricsLoader
    let openArtist: (String, String) -> Void
    let openAlbum: (Album) -> Void
    let close: () -> Void

    @AppStorage("tunnelASCII") private var ascii = true
    @AppStorage(VisualizerEffect.storageKey) private var effectRaw = VisualizerEffect.smoke.rawValue
    @State private var showLyrics = false
    @State private var showVoice = false
    @State private var separator = VocalSeparator.shared
    @State private var scrubbing: Double?
    @State private var slideDir: CGFloat = 1
    @State private var dragX: CGFloat = 0
    @State private var dragY: CGFloat = 0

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
                colors: [.black.opacity(showLyrics ? 0.58 : 0.42), .black.opacity(0.68)],
                center: .center,
                startRadius: 100,
                endRadius: 820
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 24)
                    .padding(.top, 16)

                Spacer(minLength: 16)

                if showLyrics {
                    HStack(spacing: 44) {
                        playerColumn(compact: true)
                            .frame(width: 340)

                        VStack(spacing: 0) {
                            LyricsView(lyrics: lyrics.lyrics, writers: lyrics.writers, source: lyrics.source)
                                .padding(.horizontal, 28)
                                .padding(.top, 20)
                                .padding(.bottom, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                            Divider().background(.white.opacity(0.08))

                            vocalPanel
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.45), in: .rect(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.08), lineWidth: 1))
                        .animation(.snappy(duration: 0.24), value: showVoice)
                    }
                    .padding(.horizontal, 44)
                    .padding(.vertical, 12)
                    .frame(maxHeight: 580)
                    .transition(.opacity)
                } else {
                    playerColumn(compact: false)
                        .frame(width: 380)
                        .transition(.opacity)
                }

                Spacer(minLength: 24)
            }
            .offset(y: max(0, dragY))
            .opacity(1 - min(Double(max(0, dragY)) / 420.0, 0.55))
        }
        .animation(.snappy(duration: 0.28), value: showLyrics)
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
                onDeltaY: showLyrics ? nil : { dy in
                    if dy > 0 { dragY = dy }
                },
                onEndY: showLyrics ? nil : { total in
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

    private var topBar: some View {
        HStack(spacing: 12) {
            // Subtle readable clock pill (shifted right of traffic lights)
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
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.black.opacity(0.6), in: .capsule)
                .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
            }
            .padding(.leading, 64)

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
                    Text((VisualizerEffect(rawValue: effectRaw) ?? .relief).title.lowercased())
                        .font(Brand.mono(11, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.black.opacity(0.6), in: .capsule)
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Lyrics toggle button
            Button {
                withAnimation(.snappy) { showLyrics.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 12, weight: .semibold))
                    Text("текст")
                        .font(Brand.mono(11, weight: .semibold))
                }
                .foregroundStyle(showLyrics ? .black : .white.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(showLyrics ? Brand.acid : .black.opacity(0.6), in: .capsule)
                .overlay(Capsule().stroke(showLyrics ? .clear : .white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Показать / скрыть текст песни")

            // Round close button
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.65), in: .circle)
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Выйти из полноэкранного режима (Esc)")
        }
    }

    // MARK: Center Player Column (clean, borderless, balanced proportions)

    private func playerColumn(compact: Bool) -> some View {
        let coverSize: CGFloat = compact ? 260 : 300
        return VStack(spacing: compact ? 20 : 24) {
            // Cover art floating cleanly over the visualizer with live finger tracking + directional slide
            ZStack {
                CoverImage(uri: player.current?.cover, size: 600, corner: 18)
                    .frame(width: coverSize, height: coverSize)
                    .shadow(color: .black.opacity(0.65), radius: 32, y: 16)
                    .offset(x: dragX * 0.75)
                    .rotationEffect(.degrees(Double(dragX) * 0.03))
                    .id(player.current?.id.value ?? "none")
                    .transition(.asymmetric(
                        insertion: .move(edge: slideDir >= 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: slideDir >= 0 ? .leading : .trailing).combined(with: .opacity)
                    ))
            }
            .frame(width: coverSize, height: coverSize)
            .clipped()
            .animation(.spring(response: 0.38, dampingFraction: 0.84), value: player.current?.id)

            // Track title & Artist — clickable to open album / artist!
            VStack(spacing: 4) {
                Button {
                    if let album = player.current?.albums?.first { openAlbum(album) }
                } label: {
                    Text(player.current?.fullTitle ?? "Ничего не играет")
                        .font(.system(size: compact ? 20 : 24, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.6), radius: 10)
                }
                .buttonStyle(.plain)

                Button {
                    if let artist = player.current?.artists.first {
                        openArtist(artist.id.value, artist.name)
                    }
                } label: {
                    Text(player.current?.artistLine ?? "Волна")
                        .font(.system(size: compact ? 14 : 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                }
                .buttonStyle(.plain)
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
                            .background(.white.opacity(0.08), in: .circle)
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
                        .background(.white.opacity(0.09), in: .circle)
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
                    .shadow(color: Brand.acid.opacity(0.35), radius: 16)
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
                        .background(.white.opacity(0.09), in: .circle)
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
                            .background(.white.opacity(0.08), in: .circle)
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

    // MARK: Vocal Separation Panel (inside Lyrics card)

    private var vocalPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if showVoice {
                    HStack(spacing: 6) {
                        Image(systemName: separator.isActive ? "music.mic.circle.fill" : "music.mic")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(separator.isActive ? Brand.acid : .white.opacity(0.8))
                        Text("Отделение голоса")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }

                    Spacer()

                    if separator.isActive {
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                separator.level = 1
                                showVoice = false
                            }
                            Haptics.tap()
                        } label: {
                            Text("вернуть голос")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(.white.opacity(0.08), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        withAnimation(.snappy(duration: 0.22)) { showVoice = false }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width: 26, height: 26)
                            .background(.white.opacity(0.08), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .help("Свернуть панель голоса")
                } else {
                    if separator.isActive {
                        Text(compactVocalStatus)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Brand.acid.opacity(0.85))
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        withAnimation(.snappy(duration: 0.24)) {
                            if !separator.isActive {
                                separator.level = 0
                            }
                            showVoice = true
                        }
                        Haptics.tap()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: separator.isActive ? "music.mic.circle.fill" : "music.mic")
                                .font(.system(size: 12, weight: .semibold))
                            Text(separator.isActive
                                 ? "голос \(Int((separator.level * 100).rounded()))%"
                                 : "отделить голос")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(separator.isActive ? .black : .white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(separator.isActive ? Brand.acid : .white.opacity(0.1), in: .capsule)
                        .overlay(Capsule().stroke(separator.isActive ? .clear : .white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Убрать или отрегулировать громкость вокала (караоке)")
                }
            }

            if showVoice {
                VocalSlider()
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private var compactVocalStatus: String {
        switch separator.phase {
        case .idle: "караоке активно"
        case .preparing: "загружаю модель…"
        case .working(let p): "отделяю голос… \(Int(p * 100))%"
        case .ready: "голос отделён"
        case .failed(let msg): "ошибка: \(msg)"
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
#endif
