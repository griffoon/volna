#if os(macOS)
import SwiftUI

/// Desktop-first Wave home screen: compact Metal visualizer hero banner at the top,
/// quick mood chips & wave tuning, and recommendations (`HomeSections`) visible right below.
struct MacWaveView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player

    let compactWindow: Bool
    let openWaveSettings: () -> Void
    let openFullscreen: () -> Void
    let openArtist: (String, String) -> Void
    let openAlbum: (Album) -> Void
    var visualizerActive: Bool = true
    var trackSwipeEnabled: Bool = true

    @AppStorage("tunnelASCII") private var ascii = true
    @AppStorage(VisualizerEffect.storageKey) private var effectRaw = VisualizerEffect.smoke.rawValue
    @State private var characters: [WaveSettings.Option] = []
    @State private var characterSeeds: Set<String> = []
    @State private var slideDir: CGFloat = 1
    @State private var dragX: CGFloat = 0
    @State private var coverHovered = false

    private var hasTrack: Bool { player.current != nil }

    var body: some View {
        GeometryReader { geometry in
            let portrait = compactWindow && geometry.size.width < 520
            let inset: CGFloat = portrait ? 0 : 20
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroBanner(width: geometry.size.width - inset * 2, portrait: portrait)
                        .padding(.horizontal, inset)
                    HomeSections(compactRefresh: portrait, homeVisible: visualizerActive)
                }
                .padding(.top, inset)
                .padding(.bottom, 20)
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollIndicators(.automatic)
        .background(Color(white: 0.055))
        .task(id: session.uid) {
            await loadCharacters()
        }
    }

    // MARK: Hero Banner

    private func waveHeader(compact: Bool) -> some View {
        // Top status + Wave settings button
        HStack(spacing: 10) {
            Text(statusLine)
                .font(Brand.mono(12, weight: .semibold))
                .foregroundStyle(Brand.acid)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.black.opacity(0.55), in: .capsule)

            Spacer(minLength: 8)

            Button(action: openWaveSettings) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    if !compact { Text("Настроить волну") }
                }
                    .font(Brand.mono(12, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.1), in: .capsule)
                    .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Настроить волну")
            .help("Настроить волну")
        }
    }

    private func heroBanner(width: CGFloat, portrait: Bool) -> some View {
        let narrow = width < 480
        let compact = width < 650
        let side: CGFloat = portrait ? min(208, max(0, width * 0.52)) : (compact ? 124 : 160)
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
        return layout {
            if portrait { waveHeader(compact: true) }
            // Cover or Wave emblem — clicking opens the fullscreen player
            if let track = player.current {
                Button(action: openFullscreen) {
                    CoverImage(uri: track.cover, size: 600, corner: 14)
                        .frame(width: side, height: side)
                        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
                        .overlay {
                            if coverHovered {
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(.black.opacity(0.45))
                                    .overlay {
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 44, height: 44)
                                            .background(.black.opacity(0.55), in: .circle)
                                    }
                                    .transition(.opacity)
                            }
                        }
                        .offset(x: dragX * 0.55)
                        .id(track.id)
                        .transition(.asymmetric(
                            insertion: .move(edge: slideDir >= 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: slideDir >= 0 ? .leading : .trailing).combined(with: .opacity)
                        ))
                }
                .buttonStyle(.plain)
                .onHover { hovering in withAnimation(.easeOut(duration: 0.14)) { coverHovered = hovering } }
                .clipped()
                .help("Открыть полноэкранный плеер")
                .animation(.spring(response: 0.36, dampingFraction: 0.85), value: track.id)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Brand.acid.opacity(0.28), lineWidth: 1)
                        )
                    Image(systemName: "waveform")
                        .font(.system(size: 52, weight: .bold))
                        .foregroundStyle(Brand.acid)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                }
                .frame(width: side, height: side)
            }

            // Controls & metadata
            VStack(alignment: portrait ? .center : .leading, spacing: 10) {
                if !portrait { waveHeader(compact: compact) }

                // Artist / Headline + Track title
                VStack(alignment: portrait ? .center : .leading, spacing: 4) {
                    if let track = player.current {
                        Button {
                            if let artist = track.artists.first {
                                openArtist(artist.id.value, artist.name)
                            }
                        } label: {
                            Text(track.artists.first?.name ?? "Моя волна")
                                .font(Brand.pageTitle)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.77)
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let album = track.albums?.first { openAlbum(album) }
                        } label: {
                            Text(track.fullTitle)
                                .font(Brand.mono(15, weight: .regular))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("Моя волна")
                            .font(Brand.pageTitle)
                            .foregroundStyle(.white)
                        Text("бесконечный поток под твоё настроение")
                            .font(Brand.mono(13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }

                // Action row: Play / Wave + Like / Dislike / Next / Share
                HStack(spacing: 8) {
                    Button {
                        if hasTrack {
                            player.togglePlay()
                        } else {
                            player.startWave()
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if player.isLoading {
                                ProgressView().controlSize(.small).tint(.black)
                            } else {
                                Image(systemName: hasTrack && player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                            }
                            if !compact {
                                Text(playTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .fixedSize()
                            }
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, compact ? 0 : 16)
                        .frame(minWidth: 36, minHeight: 36)
                        .background(Brand.acid, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel(playTitle)
                    .help(playTitle)

                    if let track = player.current {
                        if !player.isWave {
                            Button {
                                player.startWave()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "waveform")
                                    if !compact { Text("Волна") }
                                }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Волна")
                                    .font(Brand.mono(12, weight: .semibold))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                                    .background(.white.opacity(0.1), in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Волна")
                        }

                        let liked = session.isLiked(track)
                        Button {
                            Task { await session.toggleLike(track) }
                        } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(liked ? Brand.acid : .white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.1), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .help(liked ? "Убрать из любимых" : "Нравится")

                        Button {
                            Haptics.slam()
                            Task { await session.dislike(track) }
                        } label: {
                            Image(systemName: "hand.thumbsdown")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.1), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .help("Не рекомендовать")

                        Button {
                            slideDir = 1
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) { player.next() }
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.1), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .help("Следующий трек")

                        MacTrackShareMenu(track: track, size: 36, iconSize: 14, circleBackground: true)
                    }
                }

                // Quick character chips
                if !portrait && !characters.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(characters, id: \.name) { option in
                                let active = option.serializedSeed.map { characterSeeds.contains($0) } ?? characterSeeds.isEmpty
                                Button {
                                    pick(option)
                                } label: {
                                    Text(option.name.lowercased())
                                        .font(Brand.mono(12, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? .black : .white.opacity(0.8))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(active ? Brand.acid : .white.opacity(0.08), in: .capsule)
                                        .overlay(
                                            Capsule().stroke(active ? .clear : .white.opacity(0.12), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: portrait ? .center : .leading)
        }
        .padding(compact ? 16 : 20)
        .frame(minWidth: 0, maxWidth: .infinity)
        .background {
            ZStack {
                CoverVisualizer(
                    coverURI: player.current?.cover,
                    ascii: ascii,
                    isPlaying: player.isPlaying,
                    active: visualizerActive && hasTrack && player.isPlaying,
                    accent: Theme.shared.accentRGB,
                    effect: VisualizerEffect(rawValue: effectRaw) ?? .smoke,
                    palette: Theme.shared.smokePalette
                )
                .opacity(hasTrack ? 0.65 : 0.25)

                if !hasTrack || !player.isPlaying {
                    RadialGradient(
                        colors: [Brand.acid.opacity(0.14), .clear],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: 480
                    )
                }

                LinearGradient(
                    colors: [.black.opacity(0.75), .black.opacity(0.45), .black.opacity(0.72)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
        .clipShape(.rect(cornerRadius: portrait ? 0 : 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(.white.opacity(portrait ? 0 : 0.1), lineWidth: 1)
        )
        .background(
            MacInteractiveSwipeRegion(
                yieldToHorizontalScroll: true,
                enabled: trackSwipeEnabled,
                onDeltaX: { dx in dragX = max(-90, min(90, dx)) },
                onEndX: { total in
                    if total < -55 {
                        slideDir = 1
                        Haptics.step()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                            dragX = 0
                            player.next()
                        }
                    } else if total > 55 {
                        slideDir = -1
                        Haptics.step()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                            dragX = 0
                            player.previous()
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragX = 0 }
                    }
                }
            )
        )
    }

    private var playTitle: String {
        if player.isLoading { return "Загрузка…" }
        return hasTrack ? (player.isPlaying ? "Пауза" : "Продолжить") : "Включить"
    }

    private var statusLine: String {
        if player.isLoading { return "Загрузка трека…" }
        let mode = player.isWave || !hasTrack ? "Моя волна" : "Сейчас играет"
        return hasTrack && !player.isPlaying ? "\(mode) на паузе" : mode
    }

    private func loadCharacters() async {
        guard let client = session.client,
              let settings = try? await client.waveSettings(),
              let options = settings.settingRestrictions["diversity"]?.possibleValues
        else { return }
        characters = Array(options.prefix(5))
        let all = Set(options.compactMap(\.serializedSeed))
        characterSeeds = Set(Preferences.waveSeeds.filter(all.contains))
    }

    private func pick(_ option: WaveSettings.Option) {
        let all = Set(characters.compactMap(\.serializedSeed))
        var seeds = Preferences.waveSeeds.filter { !all.contains($0) }
        if option.unspecified != true, let seed = option.serializedSeed {
            seeds.append(seed)
        }
        Preferences.waveSeeds = seeds
        characterSeeds = Set(seeds.filter(all.contains))
        player.startWave()
    }
}
#endif
