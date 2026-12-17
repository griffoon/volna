import SwiftUI

/// Lives in the tab bar accessory slot, so it gets the system Liquid Glass capsule for free.
struct MiniPlayer: View {
    @Environment(PlayerEngine.self) private var player
    #if os(iOS)
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    #endif
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            CoverImage(uri: player.current?.cover, size: 100, corner: 6)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 0) {
                ScrambleText(text: player.current?.fullTitle ?? "Ничего не играет", duration: 0.4)
                    .font(Brand.mono(13, weight: .bold))
                    .lineLimit(1)
                if let artist = player.current?.artistLine {
                    Text(artist).font(Brand.mono(11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            // Compact bar (tab bar minimised): no room for bars, the title matters more.
            #if os(iOS)
            if placement != .inline { SpectrumText(isPlaying: player.isPlaying) }
            #else
            SpectrumText(isPlaying: player.isPlaying)
            #endif
            Button {
                Haptics.thump(); player.togglePlay()
            } label: {
                TransportGlyph.icon(player.isPlaying ? .pause : .play, height: 16)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .disabled(player.current == nil)
            Button {
                Haptics.step(); player.next()
            } label: {
                TransportGlyph.icon(.next, height: 14)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .disabled(player.current == nil)
        }
        .font(.title3)
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .contentShape(.rect)
        .onTapGesture { if player.current != nil { open() } }
        .modifier(MiniPlayerSwipe(open: open))
    }
}

struct NowPlayingView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @State private var showQueue = false
    @State private var showVoice = false
    @State private var showVolume = false
    /// Controls tucked away while reading lyrics.
    @State private var chromeHidden = false
    @State private var hideTask: Task<Void, Never>?
    @State private var showLyrics = false
    @State private var pickArtist = false
    @Environment(Router.self) private var router
    @State private var lyrics = LyricsLoader()
    @Namespace private var coverSpace

    var body: some View {
        ZStack {
            backdrop

            // The player fills the first screen; the track's actions wait below it and appear
            // when the player is scrolled up. Pulling down at the top still closes the sheet.
            ScrollView {
                VStack(spacing: 0) {
                    playerPage
                        .containerRelativeFrame(.vertical)
                    if let track = player.current {
                        TrackActionsPanel(track: track)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 40)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(showLyrics)
        }
        .presentationBackground(Brand.ink)
        .sheet(isPresented: $showQueue) {
            QueueView()
                .presentationDetents([.medium, .large])
                .presentationBackground(Brand.ink)
        }
        .task(id: player.current?.id) {
            guard let track = player.current else { return }
            await lyrics.load(track, client: session.client)
        }
    }

    private var playerPage: some View {
            VStack(spacing: 22) {
                Capsule().fill(.white.opacity(0.3)).frame(width: 40, height: 5).padding(.top, 10)

                HStack {
                    Text(player.stream.map { "> \($0.label.lowercased())" } ?? "> buffering…")
                    TempoText(isPlaying: player.isPlaying)
                        .foregroundStyle(Brand.acid.opacity(0.8))
                    Spacer()
                    SpectrumText(isPlaying: player.isPlaying)
                }
                .font(Brand.mono(11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))

                if showLyrics {
                    HStack(spacing: 14) {
                        CoverImage(uri: player.current?.cover, size: 200)
                            .matchedGeometryEffect(id: "cover", in: coverSpace)
                            .frame(width: 60, height: 60)
                        titleRow
                    }
                    LyricsView(lyrics: lyrics.lyrics, writers: lyrics.writers, source: lyrics.source)
                        // The page is locked while lyrics are open, and scrollDisabled is inherited:
                        // switch it back on for the lyrics themselves.
                        .scrollDisabled(false)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    Spacer(minLength: 0)
                    CoverDeck()
                        .matchedGeometryEffect(id: "cover", in: coverSpace)
                        .overlay(alignment: .bottomTrailing) {
                            // The clip is a headline feature: when a real video exists, it sits
                            // right on the cover.
                            if let track = player.current {
                                ClipBadge(track: track).padding(12)
                            }
                        }
                        .padding(.horizontal, 32)
                    Spacer(minLength: 0)
                    titleRow
                }

                // With lyrics open these step aside after a few quiet seconds so the words get
                // the room; any tap brings them back.
                VStack(spacing: 22) {
                    TerminalScrubber(elapsed: player.elapsed, duration: player.duration) { player.seek(to: $0) }
                    controls
                    actions
                }
                .opacity(chromeHidden ? 0 : 1)
                .frame(height: chromeHidden ? 0 : nil, alignment: .top)
                .clipped()
                .allowsHitTesting(!chromeHidden)
            }
            .padding(.horizontal, 24)
            .foregroundStyle(.white)
            .contentShape(.rect)
            .simultaneousGesture(TapGesture().onEnded { revealChrome() })
            .onChange(of: showLyrics) { revealChrome() }
    }

    /// Shows the controls again and, while lyrics are open, schedules them to fade out.
    private func revealChrome() {
        hideTask?.cancel()
        if chromeHidden { withAnimation(.spring(duration: 0.4)) { chromeHidden = false } }
        guard showLyrics else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, showLyrics else { return }
            withAnimation(.spring(duration: 0.6)) { chromeHidden = true }
        }
    }

    private var backdrop: some View {
        ZStack {
            Brand.ink
            AsciiCover(uri: player.current?.cover)
                .foregroundStyle(.white.opacity(showLyrics ? 0.08 : 0.2))
                .animation(.easeInOut(duration: 0.4), value: showLyrics)
            LinearGradient(colors: [.clear, Brand.ink.opacity(0.9)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private var titleRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    Haptics.tap(); if let album = player.current?.albums?.first { router.destination = .album(album) }
                } label: {
                    ScrambleText(text: player.current?.fullTitle ?? "—")
                        .font(Brand.display(26))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .accessibilityHint("Открыть релиз")
                Button {
                    guard let artists = player.current?.artists, !artists.isEmpty else { return }
                    if artists.count == 1 {
                        router.destination = .artist(id: artists[0].id.value, name: artists[0].name)
                    } else {
                        pickArtist = true
                    }
                } label: {
                    Text((player.current?.artistLine ?? "").lowercased())
                        .font(Brand.mono(14))
                        .opacity(0.6)
                        .lineLimit(1)
                }
                .accessibilityHint("Открыть исполнителя")
            }
            .buttonStyle(.plain)
            .confirmationDialog("Исполнитель", isPresented: $pickArtist, titleVisibility: .visible) {
                ForEach(player.current?.artists ?? []) { artist in
                    Button(artist.name) { router.destination = .artist(id: artist.id.value, name: artist.name) }
                }
            }
            Spacer()
            if let track = player.current {
                let liked = session.isLiked(track)
                HStack(spacing: 4) {
                    Button {
                        Haptics.slam(); Task { await session.dislike(track) }
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Не рекомендовать")

                    Button {
                        liked ? Haptics.tap() : Haptics.success(); Task { await session.toggleLike(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(liked ? Brand.acid : .white.opacity(0.8))
                            .symbolEffect(.bounce, value: liked)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(liked ? "Убрать из любимых" : "Нравится")
                }
            }
        }
    }

    private var repeatSymbol: String { player.repeatMode == .one ? "repeat.1" : "repeat" }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: "Повтор выключен"
        case .all: "Повтор очереди"
        case .one: "Повтор трека"
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            // Shuffle is for lists; the wave picks its own order, so the slot stays empty there.
            Button { Haptics.tick(); player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(player.isShuffled ? Brand.acid : .white.opacity(0.6))
                    .frame(width: 40, height: 40)
            }
            .opacity(player.isWave ? 0 : 1)
            .disabled(player.isWave)
            .accessibilityLabel(player.isShuffled ? "Выключить перемешивание" : "Перемешать")
            Spacer()
            GlassTransportButton(kind: .previous, size: 62) { Haptics.step(); player.previous() }
            .accessibilityLabel("Назад")
            Spacer()
            Button { Haptics.thump(); player.togglePlay() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(Brand.ink)
                    } else {
                        TransportGlyph.icon(player.isPlaying ? .pause : .play, height: 28)
                            .offset(x: player.isPlaying ? 0 : 3)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.2), value: player.isPlaying)
                .foregroundStyle(Brand.ink)
                .frame(width: 88, height: 88)
                .background(Brand.acid, in: .circle)
                .shadow(color: Brand.acid.opacity(0.35), radius: 24)
            }
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Играть")
            Spacer()
            GlassTransportButton(kind: .next, size: 62) { Haptics.step(); player.next() }
            .accessibilityLabel("Дальше")
            Spacer()
            // Lists: off → whole queue → one track. Wave: off → one track.
            Button { Haptics.tick(); player.cycleRepeat() } label: {
                Image(systemName: repeatSymbol)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.6) : Brand.acid)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel(repeatLabel)
        }
        .font(.system(size: 30, weight: .bold))
        .buttonStyle(.plain)
    }

    private var actions: some View {
        VStack(spacing: 14) {
            HStack {
                ActionItem(symbol: showLyrics ? "quote.bubble.fill" : "quote.bubble", label: "текст", active: showLyrics) {
                    Haptics.tick(); withAnimation(.spring(duration: 0.55, bounce: 0.2)) { showLyrics.toggle() }
                }
                Spacer()
                ActionItem(symbol: VocalSeparator.shared.isActive ? "music.mic.circle.fill" : "music.mic",
                           label: "голос", active: showVoice || VocalSeparator.shared.isActive) {
                    Haptics.tick(); withAnimation(.spring(duration: 0.4, bounce: 0.2)) { showVoice.toggle() }
                }
                Spacer()
                ActionItem(symbol: "list.bullet", label: "очередь", active: false) { Haptics.tick(); showQueue = true }
                Spacer()
                ActionItem(symbol: showVolume ? "speaker.wave.3.fill" : "speaker.wave.2", label: "громк.", active: showVolume) {
                    Haptics.tick(); withAnimation(.spring(duration: 0.4, bounce: 0.2)) { showVolume.toggle() }
                }
                Spacer()
                Menu {
                    SleepTimerMenuItems()
                } label: {
                    ActionLabel(symbol: player.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill", label: "сон",
                                active: player.sleepTimer != nil)
                }
            }
            if showVoice {
                VocalSlider()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if showVolume {
                HStack(spacing: 12) {
                    Image(systemName: "speaker.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                    SystemVolumeSlider().frame(height: 34)
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .overlay(alignment: .bottom) {
            // Hint that the track's actions live below; scroll up to reveal them.
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
                .offset(y: 30)
                .opacity(showLyrics ? 0 : 1)
                .accessibilityHidden(true)
        }
        .padding(.bottom, 34)
    }

}

struct SleepTimerMenuItems: View {
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        if let timer = player.sleepTimer {
            switch timer {
            case .at(let date):
                Text("Выключится в \(date.formatted(date: .omitted, time: .shortened))")
            case .endOfTrack:
                Text("Выключится после трека")
            }
            Button("Отменить таймер", systemImage: "xmark", role: .destructive) { Haptics.tap(); player.setSleepTimer(nil) }
        }
        Section("Таймер сна") {
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                Button("\(minutes) мин") { Haptics.success(); player.setSleepTimer(.at(.now.addingTimeInterval(Double(minutes) * 60))) }
            }
            Button("В конце трека", systemImage: "music.note") { Haptics.success(); player.setSleepTimer(.endOfTrack) }
        }
    }
}

private struct ActionLabel: View {
    let symbol: String
    let label: String
    let active: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium))
            Text(label).font(Brand.mono(10, weight: .medium))
        }
        .foregroundStyle(active ? Brand.acid : .white.opacity(0.65))
        .frame(minWidth: 56, minHeight: 48)
        .contentShape(.rect)
    }
}

private struct ActionItem: View {
    let symbol: String
    let label: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { ActionLabel(symbol: symbol, label: label, active: active) }
    }
}

/// Thin acid progress line with a narrow marker; drag anywhere to scrub.
struct TerminalScrubber: View {
    let elapsed: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        let total = max(duration, 1)
        let shown = dragging ?? elapsed
        VStack(spacing: 8) {
            GeometryReader { geo in
                let x = geo.size.width * CGFloat(min(max(shown / total, 0), 1))
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.15)).frame(height: 2)
                    Rectangle().fill(Brand.acid).frame(width: x, height: 2)
                    Rectangle().fill(Brand.acid)
                        .frame(width: 3, height: dragging == nil ? 14 : 22)
                        .offset(x: max(0, x - 1.5))
                        .animation(.spring(duration: 0.2), value: dragging == nil)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let next = Double(min(max(value.location.x / geo.size.width, 0), 1)) * total
                            // A faint tick every 10% of the track, a soft press when the drag starts.
                            if dragging == nil {
                                Haptics.tap()
                            } else if let previous = dragging,
                                      Int(previous / total * 10) != Int(next / total * 10) {
                                Haptics.tick()
                            }
                            dragging = next
                        }
                        .onEnded { _ in
                            if let target = dragging { onSeek(target) }
                            dragging = nil
                        }
                )
            }
            .frame(height: 28)
            .accessibilityElement()
            .accessibilityLabel("Позиция")
            .accessibilityValue(format(shown))
            .accessibilityAdjustableAction { direction in
                onSeek(direction == .increment ? min(elapsed + 10, total) : max(elapsed - 10, 0))
            }

            HStack {
                Text(format(shown))
                Spacer()
                Text("-" + format(total - shown))
            }
            .font(Brand.mono(11, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
        }
    }

    private func format(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds)).formatted(.time(pattern: .minuteSecond))
    }
}

struct QueueView: View {
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        NavigationStack {
            List {
                if let current = player.current {
                    Section {
                        TrackRow(track: current).terminalRow()
                    } header: {
                        TerminalLabel(text: "сейчас")
                    }
                }
                Section {
                    ForEach(Array(player.upNext.enumerated()), id: \.offset) { offset, track in
                        Button { player.jump(toIndex: player.index + 1 + offset) } label: { TrackRow(track: track, number: offset + 1) }
                            .buttonStyle(.plain)
                            .terminalRow()
                    }
                } header: {
                    TerminalLabel(text: "далее | \(player.upNext.count)")
                }
            }
            .terminalPage()
            .navigationTitle("Очередь")
            .inlineNavigationBar()
        }
    }
}

/// Everything you can do with the playing track, laid out as rows under the player.
struct TrackActionsPanel: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    let track: Track
    @State private var showCard = false

    private func clipTitle(_ result: ClipFinder.Result?) -> String {
        switch result {
        case .yandex: "Смотреть клип"
        case .video: "Клип на YouTube"
        case .search, nil: "Найти клип на YouTube"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TerminalLabel(text: "трек").padding(.bottom, 8)
            row("Играть следующим", "text.line.first.and.arrowtriangle.forward") {
                Haptics.success(); player.playNext(track)
            }
            row("В конец очереди", "text.line.last.and.arrowtriangle.forward") {
                Haptics.success(); player.enqueue(track)
            }
            row("Похожие треки", "square.stack.3d.down.right") {
                Haptics.tap(); router.destination = .similar(track)
            }
            row("Волна по треку", "dot.radiowaves.left.and.right") {
                Haptics.launch()
                player.startWave(seeds: ["track:\(track.id.value)"], title: "Волна по треку")
            }
            row("Добавить в плейлист", "text.badge.plus") {
                Haptics.tap(); router.destination = .addToPlaylist(track)
            }
            if let url = track.shareURL {
                ShareLink(item: url, subject: Text(track.fullTitle),
                          message: Text("\(track.fullTitle) — \(track.artistLine)")) {
                    rowLabel("Поделиться", "square.and.arrow.up")
                }
                .buttonStyle(.plain)
            }
            ClipLauncher(track: track) { result in
                rowLabel(clipTitle(result), result?.isFound == true ? "play.rectangle.fill" : "play.rectangle")
            }
            row("Карточка трека", "photo.on.rectangle.angled") {
                Haptics.tap(); showCard = true
            }
            row("О треке", "info.circle") {
                Haptics.tap(); router.destination = .about(track)
            }

            TerminalLabel(text: "перейти").padding(.top, 22).padding(.bottom, 8)
            ForEach(track.artists) { artist in
                row(artist.name, "music.microphone") {
                    Haptics.tap(); router.destination = .artist(id: artist.id.value, name: artist.name)
                }
            }
            if let album = track.albums?.first {
                row(album.title, "square.stack") {
                    Haptics.tap(); router.destination = .album(album)
                }
            }

            row("Не рекомендовать", "hand.thumbsdown", destructive: true) {
                Haptics.slam(); Task { await session.dislike(track) }
            }
            .padding(.top, 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showCard) {
            ShareCardSheet(track: track)
                .presentationDetents([.large])
        }
    }

    private func row(_ title: String, _ symbol: String, destructive: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(title, symbol, destructive: destructive) }
            .buttonStyle(.plain)
    }

    private func rowLabel(_ title: String, _ symbol: String, destructive: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(destructive ? Color(red: 1, green: 0.45, blue: 0.45) : Brand.acid)
                .frame(width: 26)
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(destructive ? Color(red: 1, green: 0.45, blue: 0.45) : .white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .contentShape(.rect)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
    }
}
