import SwiftUI

/// What was played from, distilled from `/music-history` for cards and headers.
struct RecentContext: Identifiable {
    enum Target {
        case album(Album)
        case playlist(Playlist)
        case artist(Artist)
        case wave(seeds: [String], name: String)
    }

    let id: String
    let target: Target
    let title: String
    let kind: String
    let coverURI: String?

    init?(_ item: MusicHistory.Item) {
        let ctx = item.context
        switch item.type {
        case "album":
            guard let album = ctx?.album else { return nil }
            target = .album(album); title = album.title; kind = "альбом"; coverURI = album.coverUri
            id = "album-\(album.id.value)"
        case "playlist":
            guard let playlist = ctx?.playlist else { return nil }
            target = .playlist(playlist); title = playlist.title; kind = "плейлист"; coverURI = playlist.coverURI
            id = "playlist-\(playlist.id)"
        case "artist":
            guard let artist = ctx?.artist else { return nil }
            target = .artist(artist); title = artist.name; kind = "артист"; coverURI = artist.cover?.uri
            id = "artist-\(artist.id.value)"
        case "wave":
            guard let seeds = item.itemID?.seeds, !seeds.isEmpty else { return nil }
            let name = ctx?.wave?.name ?? ctx?.wave?.title ?? "Волна"
            target = .wave(seeds: seeds, name: name); title = name; kind = "волна"; coverURI = nil
            id = "wave-\(seeds.joined(separator: ","))"
        default:
            return nil
        }
    }
}

/// Opens a recent context: a page for albums, playlists and artists, playback for waves.
struct RecentContextLink<Label: View>: View {
    @Environment(PlayerEngine.self) private var player
    let context: RecentContext
    @ViewBuilder let label: () -> Label

    var body: some View {
        switch context.target {
        case .album(let album):
            AppLink(route: .album(album)) { AlbumView(album: album) } label: { label() }
        case .playlist(let playlist):
            AppLink(route: .playlist(playlist)) { PlaylistView(playlist: playlist) } label: { label() }
        case .artist(let artist):
            AppLink(route: .artist(id: artist.id.value, name: artist.name)) { ArtistView(artistID: artist.id.value, name: artist.name) } label: { label() }
        case .wave(let seeds, let name):
            Button {
                Haptics.launch()
                player.startWave(seeds: seeds, title: name)
            } label: { label() }
        }
    }
}

struct RecentCard: View {
    let context: RecentContext

    #if os(macOS)
    private let side = Brand.cardSide
    private let titleFont = Brand.cardTitle
    #else
    private let side: CGFloat = 120
    private let titleFont: Font = .system(size: 14, weight: .semibold)
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let uri = context.coverURI {
                    CoverImage(uri: uri, size: 300, corner: context.kind == "артист" ? side / 2 : 12)
                } else {
                    ZStack {
                        Rectangle().fill(Brand.acid.opacity(0.15))
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(Brand.acid)
                    }
                    .clipShape(.rect(cornerRadius: 12))
                }
            }
            .frame(width: side, height: side)
            .shelfArtwork()
            Text(context.title)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(context.kind)
                #if os(macOS)
                .font(Brand.cardCaption)
                #else
                .font(Brand.mono(11))
                #endif
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(width: side, alignment: .leading)
    }
}

/// Full listening history, newest day first, grouped by what each run was played from.
struct HistoryView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @State private var days: [MusicHistory.Day] = []
    #if os(macOS)
    @State private var activity: ListeningActivity?
    #endif
    @State private var loaded = false
    @State private var error: String?

    private var isEmpty: Bool {
        #if os(macOS)
        days.isEmpty && (activity?.total ?? 0) == 0
        #else
        days.isEmpty
        #endif
    }

    var body: some View {
        List {
            TerminalHeader(title: "История")
                .terminalRow()
                .listRowSeparator(.hidden)

            #if os(macOS)
            if let activity, activity.total > 0 {
                ListeningCalendar(activity: activity)
                    .terminalRow()
                    .listRowSeparator(.hidden)
            }
            #endif

            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                Section {
                    ForEach(Array(day.groups.enumerated()), id: \.offset) { _, group in
                        let tracks = group.tracks.compactMap(\.track)
                        if let context = group.context.flatMap(RecentContext.init) {
                            RecentContextLink(context: context) {
                                Text("\(context.kind): \(context.title)")
                                    .font(Brand.mono(11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .terminalRow()
                        }
                        ForEach(Array(tracks.enumerated()), id: \.offset) { offset, track in
                            Button {
                                Haptics.tap()
                                player.play(tracks, startAt: offset)
                            } label: {
                                TrackRow(track: track)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { TrackMenu(track: track) }
                            .terminalRow()
                        }
                    }
                } header: {
                    TerminalLabel(text: Self.dayTitle(day.date))
                }
            }
        }
        .terminalPage()
        .overlay {
            if !loaded { ProgressView().tint(Brand.acid) }
            if loaded && isEmpty && error == nil {
                Text("История пуста").font(Brand.mono(12)).foregroundStyle(.white.opacity(0.5))
            }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .inlineNavigationBar()
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            let history = try await client.musicHistory().days
            #if os(macOS)
            activity = ListeningActivity(history: history)
            #endif
            days = history.filter { day in
                day.groups.contains { $0.context != nil || $0.tracks.contains { $0.track != nil } }
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// `2026-11-03` → `сегодня` / `вчера` / `3 ноября`.
    static func dayTitle(_ raw: String?) -> String {
        guard let raw, let date = try? Date(raw, strategy: .iso8601.year().month().day()) else { return raw ?? "" }
        if Calendar.current.isDateInToday(date) { return "сегодня" }
        if Calendar.current.isDateInYesterday(date) { return "вчера" }
        return date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU")))
    }
}

/// Tracks Yandex considers close to the given one.
struct SimilarTracksView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    let track: Track
    @State private var tracks: [Track] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    TerminalHeader(title: "Похожие", caption: "на: \(track.fullTitle.lowercased()) — \(track.artistLine.lowercased())")
                    TerminalActions {
                        player.play(tracks)
                    } shuffle: {
                        player.play(tracks.shuffled())
                    }
                    .disabled(tracks.isEmpty)
                }
            }
            .terminalRow()
            .listRowSeparator(.hidden)

            TrackList(tracks: tracks)
        }
        .terminalPage()
        .overlay {
            if !loaded { ProgressView().tint(Brand.acid) }
            if loaded && tracks.isEmpty && error == nil {
                Text("Похожих не нашлось").font(Brand.mono(12)).foregroundStyle(.white.opacity(0.5))
            }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .inlineNavigationBar()
        .task { await load() }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            tracks = try await client.similarTracks(trackID: track.id.value)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}

/// «О треке»: release, length and the people behind it.
struct TrackAboutView: View {
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router
    let track: Track
    @State private var credits: [YMClient.Credit] = []
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                HStack(alignment: .bottom, spacing: 14) {
                    CoverImage(uri: track.cover, size: 300)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(track.fullTitle)
                            .font(Brand.display(22))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                            .minimumScaleFactor(0.6)
                        Text(track.artistLine.lowercased())
                            .font(Brand.mono(13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .padding(.vertical, 8)
            }
            .terminalRow()
            .listRowSeparator(.hidden)

            Section(header: TerminalLabel(text: "релиз")) {
                if let album = track.albums?.first {
                    Button {
                        router.destination = .album(album)
                    } label: {
                        row("альбом", album.title + (album.year.map { " · \($0)" } ?? ""))
                    }
                    .buttonStyle(.plain)
                    .terminalRow()
                }
                if let ms = track.durationMs {
                    row("длительность", Duration.milliseconds(ms).formatted(.time(pattern: .minuteSecond)))
                        .terminalRow()
                }
                row("id", track.id.value).terminalRow()
            }

            Section(header: TerminalLabel(text: "авторы")) {
                if credits.isEmpty {
                    Text(loaded ? "Яндекс не указал авторов" : "Загружаю…")
                        .font(Brand.mono(12))
                        .foregroundStyle(.white.opacity(0.5))
                        .terminalRow()
                }
                ForEach(credits, id: \.self) { credit in
                    row((credit.title ?? "").lowercased(), credit.value ?? "—").terminalRow()
                }
            }
        }
        .terminalPage()
        .navigationTitle("О треке")
        .inlineNavigationBar()
        .task {
            if let client = session.client {
                credits = (try? await client.credits(trackID: track.id.value)) ?? []
            }
            loaded = true
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Brand.mono(11, weight: .bold)).foregroundStyle(Brand.acid)
            Text(value).font(.system(size: 15)).foregroundStyle(.white).textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }
}

/// Pin / unpin toggle for an album, artist or playlist; synced with the official apps.
struct PinToggle: View {
    @Environment(Session.self) private var session
    let target: YMClient.PinTarget

    var body: some View {
        let pinned = session.isPinned(target)
        Button {
            Haptics.success()
            Task { await session.togglePin(target) }
        } label: {
            Label(pinned ? "откреплено" : "закрепить", systemImage: pinned ? "pin.slash" : "pin")
                .labelStyle(.iconOnly)
                .foregroundStyle(pinned ? Brand.acid : .white)
        }
        .accessibilityLabel(pinned ? "Открепить" : "Закрепить в коллекции")
        .task { if session.pins.isEmpty { await session.loadPins() } }
    }
}

/// Opens a pinned item on its own page.
struct PinnedLink: View {
    let pin: Pin
    /// In the collection pins are drawn as CDs in jewel cases.
    var asCD = false

    var body: some View {
        let data = pin.data
        switch pin.kind {
        case "album":
            let album = Album(id: data?.id ?? FlexibleID(""), title: pin.displayTitle,
                              coverUri: pin.coverURI, year: nil, artists: nil, trackCount: nil)
            AppLink(route: .album(album)) {
                AlbumView(album: album)
            } label: { card }
        case "artist":
            let aid = data?.id?.value ?? ""
            AppLink(route: .artist(id: aid, name: pin.displayTitle)) {
                ArtistView(artistID: aid, name: pin.displayTitle)
            } label: { card }
        case "playlist":
            let playlist = Playlist(uid: data?.uid ?? FlexibleID(""), kind: data?.kind ?? FlexibleID(""),
                                    title: pin.displayTitle, trackCount: nil, cover: data?.cover,
                                    ogImage: nil, tracks: nil, revision: nil, visibility: nil)
            AppLink(route: .playlist(playlist)) {
                PlaylistView(playlist: playlist)
            } label: { card }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var card: some View {
        if asCD {
            CDJewel(cover: pin.coverURI, title: pin.displayTitle, badge: "pin.fill")
        } else {
            plainCard
        }
    }

    private var plainCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(uri: pin.coverURI, size: 300, corner: pin.kind == "artist" ? 60 : 12)
                .frame(width: 104, height: 104)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Brand.ink)
                        .padding(5)
                        .background(Brand.acid, in: .circle)
                        .padding(5)
                }
            Text(pin.displayTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(width: 104, alignment: .leading)
    }
}
