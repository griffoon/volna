import SwiftUI

/// Everything below the tunnel on the Wave tab: generated playlists, news from followed
/// artists, new releases and the chart. Sections that fail or come back empty are hidden.
struct HomeSections: View {
    var compactRefresh = false
    var homeVisible = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastRefresh: Date?
    private static let refreshInterval: TimeInterval = 120
    private var canRefresh: Bool {
        homeVisible && scenePhase == .active && session.client != nil
    }
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @State private var generated: [Playlist] = []
    @State private var events: [Feed.Event] = []
    @State private var releases: [Album] = []
    @State private var chart: [Track] = []
    @State private var fullChart: [Track] = []
    @State private var recent: [RecentContext] = []
    @State private var loaded = false
    @State private var loading = false
    /// Titles of shelves the user folded away, one per line.
    @AppStorage("homeCollapsed") private var collapsedRaw = ""

    /// How much of each feed to show before it turns into noise.
    private static let maxEvents = 4
    private static let maxReleases = 15
    private static let chartLength = 10
    private static let maxRecent = 12

    #if os(macOS)
    private let sectionSpacing: CGFloat = 20
    private let refreshHeight: CGFloat = 28
    #else
    private let sectionSpacing: CGFloat = 34
    private let refreshHeight: CGFloat = 34
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            HStack {
                #if os(macOS)
                Text("Рекомендации")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                #else
                Text("Рекомендации")
                    .font(Brand.mono(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                #endif
                Spacer()
                Button {
                    Haptics.tap(); Task { await load(); Haptics.success() }
                } label: {
                    let title = loading ? "обновляю…" : "обновить"
                    Group {
                        if compactRefresh {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: 32, height: refreshHeight)
                                .accessibilityLabel(title)
                                .help(title)
                        } else {
                            Label(title, systemImage: "arrow.clockwise")
                                .padding(.horizontal, 12)
                                .frame(height: refreshHeight)
                                .overlay(Capsule().stroke(Brand.acid.opacity(0.6), lineWidth: 1))
                        }
                    }
                        .font(Brand.mono(12, weight: .bold))
                        .foregroundStyle(Brand.acid)
                        .symbolEffect(.rotate, value: loading)
                }
                .disabled(loading)
            }
            .padding(.horizontal, 20)

            if !recent.isEmpty {
                shelf("недавно слушал", open: { HistoryView() }) {
                    ForEach(recent) { context in
                        RecentContextLink(context: context) { RecentCard(context: context) }
                    }
                }
            }

            if !generated.isEmpty {
                shelf("собрано для тебя", open: {
                    ShelfGridView(title: "Собрано для тебя", items: generated) { playlist in
                        AppLink(route: .playlist(playlist)) { PlaylistView(playlist: playlist) } label: { PlaylistCard(playlist: playlist) }
                    }
                }) {
                    ForEach(generated) { playlist in
                        AppLink(route: .playlist(playlist)) { PlaylistView(playlist: playlist) } label: {
                            PlaylistCard(playlist: playlist)
                        }
                    }
                }
            }

            ForEach(events) { event in
                if !event.albums.isEmpty {
                    shelf(Self.informal(event.title)?.lowercased() ?? "новое у твоих артистов", open: {
                        ShelfGridView(title: Self.informal(event.title) ?? "Новое у твоих артистов", items: event.albums) { album in
                            AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                        }
                    }) {
                        ForEach(event.albums) { album in
                            AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                        }
                    }
                } else if !event.tracks.isEmpty {
                    trackBlock(Self.informal(event.title)?.lowercased() ?? "для тебя", tracks: Array(event.tracks.prefix(5)),
                               open: { ShelfTracksView(title: Self.informal(event.title) ?? "Для тебя", tracks: event.tracks) })
                } else if !event.artists.isEmpty {
                    shelf(Self.informal(event.title)?.lowercased() ?? "артисты", open: {
                        ShelfGridView(title: Self.informal(event.title) ?? "Артисты", items: event.artists.compactMap(\.artist)) { artist in
                            AppLink(route: .artist(id: artist.id.value, name: artist.name)) { ArtistView(artistID: artist.id.value, name: artist.name) } label: { ArtistCard(artist: artist) }
                        }
                    }) {
                        ForEach(Array(event.artists.enumerated()), id: \.offset) { _, item in
                            if let artist = item.artist {
                                AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                                    ArtistView(artistID: artist.id.value, name: artist.name)
                                } label: { ArtistCard(artist: artist) }
                            }
                        }
                    }
                }
            }

            if !releases.isEmpty {
                shelf("новые релизы", open: { ReleasesFullView() }) {
                    ForEach(releases) { album in
                        AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                    }
                }
            }

            if !chart.isEmpty {
                trackBlock("чарт", tracks: chart, numbered: true,
                           open: { ShelfTracksView(title: "Чарт", caption: "топ \(fullChart.count)", tracks: fullChart, numbered: true) })
            }

            if loaded && generated.isEmpty && events.isEmpty && releases.isEmpty && chart.isEmpty {
                Text("Подборки не загрузились")
                    .font(Brand.mono(12))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.horizontal, 20)
            }
        }
        #if os(iOS)
        .padding(.top, 28)
        .padding(.bottom, 120)
        #endif
        .buttonStyle(.plain)
        .task(id: canRefresh) {
            guard canRefresh else { return }
            while !Task.isCancelled {
                let remaining = Self.refreshInterval + (lastRefresh?.timeIntervalSinceNow ?? -Self.refreshInterval)
                if remaining > 0 {
                    try? await Task.sleep(for: .seconds(remaining))
                } else if loading {
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    await load()
                }
            }
        }
    }

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: "\n").map(String.init))
    }

    private func toggleCollapsed(_ title: String) {
        var set = collapsed
        if set.contains(title) { set.remove(title) } else { set.insert(title) }
        collapsedRaw = set.sorted().joined(separator: "\n")
    }

    /// Section title: tapping the name opens the whole list full screen, the chevron folds
    /// the shelf away like a spoiler (remembered across launches).
    private func header<Destination: View>(_ title: String, @ViewBuilder open: @escaping () -> Destination) -> some View {
        let isCollapsed = collapsed.contains(title)
        return HStack(spacing: 8) {
            AppLink(route: .custom(CustomRoute(id: "shelf-\(title)") { AnyView(open()) })) {
                open()
            } label: {
                HStack(spacing: 6) {
                    TerminalLabel(text: title)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Brand.acid.opacity(0.8))
                }
                .opacity(isCollapsed ? 0.5 : 1)
                .contentShape(.rect)
            }
            .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
            .accessibilityHint("Открыть весь список")
            Spacer(minLength: 0)
            Button {
                Haptics.tick()
                withAnimation(.snappy) { toggleCollapsed(title) }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                    .frame(width: 36, height: 28)
                    .contentShape(.rect)
            }
            .accessibilityLabel(isCollapsed ? "Развернуть: \(title)" : "Свернуть: \(title)")
        }
    }

    private func shelf<Content: View, Destination: View>(
        _ title: String, @ViewBuilder open: @escaping () -> Destination, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(title, open: open).padding(.horizontal, 20)
            if !collapsed.contains(title) {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { content() }
                        .padding(.horizontal, 20)
                        .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func trackBlock<Destination: View>(
        _ title: String, tracks: [Track], numbered: Bool = false, @ViewBuilder open: @escaping () -> Destination
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title, open: open)
            if !collapsed.contains(title) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { offset, track in
                    Button {
                        player.play(tracks, startAt: offset)
                    } label: {
                        TrackRow(track: track, number: numbered ? offset + 1 : nil)
                    }
                    .contextMenu { TrackMenu(track: track) }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func load() async {
        guard !loading, let client = session.client else { return }
        loading = true
        defer {
            loading = false
            if !Task.isCancelled { lastRefresh = .now }
        }
        async let feed = try? client.feed()
        async let releaseIDs = try? client.newReleaseIDs()
        async let chartInfo = try? client.chart()
        async let history = try? client.musicHistory(fullModels: 30)

        if let feed = await feed, !Task.isCancelled {
            generated = feed.generatedPlaylists.filter { $0.ready != false }.compactMap(\.data)
            // Yandex sometimes sends the same block twice («нравится поп? а это слышали?»).
            var seenTitles = Set<String>()
            events = Array(feed.days.flatMap(\.events)
                .filter { !$0.albums.isEmpty || !$0.tracks.isEmpty || !$0.artists.isEmpty }
                .filter { seenTitles.insert(($0.title ?? "").lowercased()).inserted }
                .prefix(Self.maxEvents))
        }
        if let ids = await releaseIDs, !ids.isEmpty, !Task.isCancelled,
           let albums = try? await client.albums(ids: Array(ids.prefix(Self.maxReleases))), !Task.isCancelled {
            releases = albums
            ReleasesFeed.shared.prime(ids: ids, albums: releases)
        }
        if let info = await chartInfo, !Task.isCancelled {
            fullChart = info.entries.compactMap(\.track)
            chart = Array(fullChart.prefix(Self.chartLength))
        }
        if let history = await history, !Task.isCancelled {
            var seen = Set<String>()
            recent = history.days.flatMap(\.groups).compactMap { $0.context.flatMap(RecentContext.init) }
                .filter { seen.insert($0.id).inserted }
                .prefix(Self.maxRecent).map { $0 }
        }
        if !Task.isCancelled { loaded = true }
    }
}

extension View {
    @ViewBuilder
    func shelfArtwork() -> some View {
        #if os(macOS)
        modifier(ShelfHighlight())
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct ShelfHighlight: ViewModifier {
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .shadow(color: Brand.acid.opacity(hovered ? 0.22 : 0), radius: 6)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
}
#endif

struct PlaylistCard: View {
    let playlist: Playlist

    #if os(macOS)
    private let side = Brand.cardSide
    private let titleFont = Brand.cardTitle
    #else
    private let side: CGFloat = 156
    private let titleFont: Font = Brand.display(15)
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverImage(uri: playlist.coverURI, size: 400, corner: 12)
                .frame(width: side, height: side)
                .shelfArtwork()
                .overlay(alignment: .bottomLeading) {
                    if let count = playlist.trackCount {
                        Text("\(count) трк")
                            .font(Brand.mono(10, weight: .bold))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.72), in: .capsule)
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(8)
                    }
                }
            Text(playlist.title)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .frame(width: side, alignment: .leading)
    }
}

struct AlbumCard: View {
    let album: Album

    #if os(macOS)
    private let side = Brand.cardSide
    private let titleFont = Brand.cardTitle
    #else
    private let side: CGFloat = 132
    private let titleFont: Font = .system(size: 14, weight: .semibold)
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(uri: album.coverUri, size: 300)
                .frame(width: side, height: side)
                .shelfArtwork()
            Text(album.title)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(album.artists?.first?.name ?? "")
                #if os(macOS)
                .font(Brand.cardCaption)
                #else
                .font(Brand.mono(11))
                #endif
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
    }
}

struct ArtistCard: View {
    let artist: Artist

    #if os(macOS)
    private let side = Brand.cardSide
    private let titleFont = Brand.cardTitle
    #else
    private let side: CGFloat = 104
    private let titleFont: Font = Brand.mono(12, weight: .medium)
    #endif

    var body: some View {
        VStack(spacing: 8) {
            CoverImage(uri: artist.cover?.uri, size: 200, corner: side / 2)
                .frame(width: side, height: side)
                .shelfArtwork()
            Text(artist.name)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(width: max(110, side))
    }
}

extension HomeSections {
    /// Yandex titles mix «вы» and «ты» («вы ещё не слушали», «а это слышали?») while the rest of the
    /// app speaks informally; this brings them to one voice: «ты ещё не слушал», «а это слышал?».
    static func informal(_ title: String?) -> String? {
        guard var text = title else { return nil }
        let swaps: [(String, String)] = [
            ("вы", "ты"), ("Вы", "Ты"), ("вам", "тебе"), ("Вам", "Тебе"), ("вас", "тебя"), ("Вас", "Тебя"),
            ("ваш", "твой"), ("ваша", "твоя"), ("ваше", "твоё"), ("ваши", "твои"), ("вашей", "твоей"),
            ("ваших", "твоих"), ("вашим", "твоим"), ("вашего", "твоего"),
            ("слушали", "слушал"), ("слышали", "слышал"), ("знали", "знал"), ("видели", "видел"),
            ("пропустили", "пропустил"), ("искали", "искал"), ("любите", "любишь"), ("слушаете", "слушаешь"),
            ("цените", "ценишь"), ("оцените", "оцени"), ("послушайте", "послушай"), ("попробуйте", "попробуй"),
            ("откройте", "открой"), ("включите", "включи"),
        ]
        for (formal, casual) in swaps {
            // Whole words only, so «вы» inside «новый» stays put.
            let pattern = #"(?<![\p{L}])"# + NSRegularExpression.escapedPattern(for: formal) + #"(?![\p{L}])"#
            text = text.replacingOccurrences(of: pattern, with: casual, options: .regularExpression)
        }
        return text
    }
}
