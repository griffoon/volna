import SwiftUI

struct LibraryView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @State private var playlists: [Playlist] = []
    @State private var error: String?
    @State private var creating = false
    @State private var newPlaylistTitle = ""
    /// A few liked tracks for the moving cover wall.
    @State private var wall: [Track] = []
    @State private var startingLiked = false

    var body: some View {
        #if os(iOS)
        NavigationStack {
            libraryScroll
        }
        #else
        libraryScroll
        #endif
    }

    private var libraryScroll: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    AppLink(route: .liked) { LikedTracksView() } label: {
                        LikedWall(count: session.likedRefs.count, tracks: wall,
                                  isStarting: startingLiked,
                                  play: { Task { await playLiked(shuffled: false) } },
                                  shuffle: { Task { await playLiked(shuffled: true) } })
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })

                    if !session.pins.isEmpty || !session.presaves.isEmpty { tokens }

                    playlistGrid

                    AppLink(route: .history) { HistoryView() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock").foregroundStyle(Brand.acid)
                            Text("История прослушиваний").foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.5))
                        }
                        .font(Brand.mono(14, weight: .bold))
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 1))
                        .padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 140)
            }
            .scrollIndicators(.hidden)
            .background(Brand.ink)
            .overlay {
                if let error { ErrorBanner(message: error) { Task { await load() } } }
            }
            .hideNavigationBar()
            .task { await load() }
            .refreshable { await load() }
            .alert("Новый плейлист", isPresented: $creating) {
                TextField("Название", text: $newPlaylistTitle)
                Button("Отмена", role: .cancel) {}
                Button("Создать") { Task { await createPlaylist() } }
            }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Коллекция")
                #if os(macOS)
                .font(Brand.pageTitle)
                #else
                .font(Brand.display(46))
                #endif
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(stats)
                .font(Brand.mono(12))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var stats: String {
        var parts = ["\(session.likedRefs.count) трк"]
        if !playlists.isEmpty { parts.append("\(playlists.count) плейл.") }
        if !session.pins.isEmpty { parts.append("\(session.pins.count) закрепл.") }
        return parts.joined(separator: ", ")
    }

    // MARK: Pins and presaves as CDs

    private var tokens: some View {
        VStack(alignment: .leading, spacing: 10) {
            TerminalLabel(text: "под рукой").padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(session.presaves) { album in
                        AppLink(route: .album(album)) { AlbumView(album: album) } label: {
                            CDJewel(cover: album.coverUri, title: album.title, badge: "calendar",
                                    caption: album.releaseDay.map {
                                        $0.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "ru_RU")))
                                    })
                        }
                    }
                    ForEach(session.pins) { PinnedLink(pin: $0, asCD: true) }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .buttonStyle(.plain)
        }
    }

    // MARK: Playlists

    private var playlistGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            TerminalLabel(text: "плейлисты \(playlists.count)").padding(.horizontal, 20)
            #if os(macOS)
            let cols = [GridItem(.adaptive(minimum: Brand.cardSide, maximum: 164), spacing: 14, alignment: .top)]
            #else
            let cols = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]
            #endif
            LazyVGrid(columns: cols,
                      alignment: .leading, spacing: 22) {
                ForEach(playlists) { playlist in
                    AppLink(route: .playlist(playlist)) { PlaylistView(playlist: playlist) } label: {
                        PlaylistStack(cover: playlist.coverURI, title: playlist.title, count: playlist.trackCount)
                    }
                    .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
                }
                Button {
                    Haptics.tap()
                    newPlaylistTitle = ""
                    creating = true
                } label: {
                    PlaylistStack(cover: nil, title: "новый плейлист", count: nil, isNew: true)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    // MARK: Actions

    private func playLiked(shuffled: Bool) async {
        guard !startingLiked else { return }
        startingLiked = true
        defer { startingLiked = false }
        var tracks = session.likedTrackCache
        if tracks.isEmpty, let client = session.client {
            tracks = (try? await client.tracks(refs: Array(session.likedRefs.prefix(300)))) ?? []
        }
        guard !tracks.isEmpty else { return }
        Haptics.thump()
        player.play(shuffled ? tracks.shuffled() : tracks)
    }

    private func createPlaylist() async {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let client = session.client, let uid = session.uid else { return }
        do {
            _ = try await client.createPlaylist(title: title, uid: uid, isPublic: false)
            Haptics.success()
            router.playlistsReloadTick += 1
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func load() async {
        guard let client = session.client, let uid = session.uid else { return }
        do {
            async let pins: Void = session.loadPins()
            async let presaves: Void = session.loadPresaves()
            playlists = try await client.playlists(uid: uid)
            await pins
            await presaves
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        if wall.isEmpty {
            let cached = Array(session.likedTrackCache.prefix(24))
            wall = cached.isEmpty ? ((try? await client.tracks(refs: Array(session.likedRefs.prefix(24)))) ?? []) : cached
        }
    }
}

/// "Мне нравится": two rows of liked covers drifting past each other in grey, a huge count on
/// top, play and shuffle at hand. Tapping the block opens the full list.
private struct LikedWall: View {
    let count: Int
    let tracks: [Track]
    let isStarting: Bool
    let play: () -> Void
    let shuffle: () -> Void

    private static let tile: CGFloat = 66

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(spacing: 6) {
                drifting(Array(tracks.prefix(12)), speed: 14)
                drifting(Array(tracks.dropFirst(12).prefix(12)), speed: -10)
                drifting(Array(tracks.prefix(12).reversed()), speed: 8)
            }
            .grayscale(1)
            .opacity(0.55)
            .frame(height: Self.tile * 3 + 12)
            .clipped()
            .overlay(LinearGradient(colors: [Brand.ink.opacity(0.1), Brand.ink.opacity(0.95)],
                                    startPoint: .top, endPoint: .bottom))

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Мне нравится")
                        .font(Brand.mono(12, weight: .bold))
                        .foregroundStyle(Brand.acid)
                    Text(count > 0 ? count.formatted(.number.grouping(.never)) : "----")
                        .font(Brand.display(60))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("треков")
                        .font(Brand.mono(12))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                HStack(spacing: 10) {
                    Button(action: shuffle) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                            .background(.black.opacity(0.5), in: .circle)
                            .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                    }
                    .accessibilityLabel("Перемешать «Мне нравится»")
                    Button(action: play) {
                        Group {
                            if isStarting {
                                ProgressView().tint(Brand.ink)
                            } else {
                                Image(systemName: "play.fill").font(.system(size: 22, weight: .heavy))
                            }
                        }
                        .foregroundStyle(Brand.ink)
                        .frame(width: 60, height: 60)
                        .background(Brand.acid, in: .circle)
                        .shadow(color: Brand.acid.opacity(0.5), radius: 14)
                    }
                    .accessibilityLabel("Играть «Мне нравится»")
                }
                .buttonStyle(.plain)
            }
            .padding(18)
        }
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.acid.opacity(0.45), lineWidth: 1))
        .padding(.horizontal, 20)
    }

    /// One endless row of covers sliding sideways at `speed` points per second.
    private func drifting(_ row: [Track], speed: Double) -> some View {
        // The strip lives in an overlay so its (very wide) size never stretches the page.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: Self.tile)
            .overlay(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let width = CGFloat(max(row.count, 1)) * (Self.tile + 6)
                    let shift = CGFloat((context.date.timeIntervalSinceReferenceDate * speed)
                        .truncatingRemainder(dividingBy: Double(width)))
                    HStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { _ in
                            ForEach(Array(row.enumerated()), id: \.offset) { _, track in
                                CoverImage(uri: track.cover, size: 150, corner: 2)
                                    .frame(width: Self.tile, height: Self.tile)
                            }
                        }
                    }
                    .fixedSize()
                    .offset(x: speed > 0 ? -abs(shift) : abs(shift) - width)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// A playlist as a playlist: its cover on top of a stack of sheets (the tracks under it),
/// the title and how many tracks are in it.
private struct PlaylistStack: View {
    let cover: String?
    let title: String
    let count: Int?
    var isNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                // The sheets underneath, each a little lower and narrower.
                ForEach((1...2).reversed(), id: \.self) { depth in
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.white.opacity(0.05 + 0.03 * Double(3 - depth)))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.14), lineWidth: 1))
                        .padding(.horizontal, CGFloat(depth) * 7)
                        .offset(y: CGFloat(depth) * 7)
                }
                Group {
                    if isNew {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(Brand.ink)
                            Image(systemName: "plus").font(.system(size: 34, weight: .light)).foregroundStyle(Brand.acid)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(Brand.acid.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                    } else {
                        CoverImage(uri: cover, size: 400, corner: 12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12), lineWidth: 1))
                    }
                }
                .aspectRatio(1, contentMode: .fit)
            }
            .padding(.bottom, 14)
            HStack(spacing: 6) {
                Image(systemName: isNew ? "plus" : "music.note.list")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Brand.acid)
                Text(title)
                    #if os(macOS)
                    .font(Brand.cardTitle)
                    #else
                    .font(.system(size: 15, weight: .semibold))
                    #endif
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Text(count.map { "\($0) трк" } ?? (isNew ? "создать" : " "))
                #if os(macOS)
                .font(Brand.cardCaption)
                #else
                .font(Brand.mono(11))
                #endif
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}

/// A CD in a clear jewel case: the cover is the paper insert seen through the plastic, the case
/// has a hinged spine and a glare, and the disc sticks out of the side showing its rainbow data
/// side, so it reads as a CD at a glance.
struct CDJewel: View {
    let cover: String?
    let title: String
    /// SF Symbol in the corner (pinned, presave…).
    var badge: String?
    var caption: String?

    private static let side: CGFloat = 112
    private static let disc: CGFloat = 104
    /// How much of the disc shows beside the case.
    private static let peek: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .leading) {
                CDDisc(size: Self.disc, cover: cover)
                    .offset(x: Self.side - Self.disc / 2 - 14 + Self.peek / 2)
                    .rotationEffect(.degrees(-8))
                jewelCase
            }
            .frame(width: Self.side + Self.peek, height: Self.side, alignment: .leading)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: Self.side, alignment: .leading)
            if let caption {
                Text(caption)
                    .font(Brand.mono(10, weight: .bold))
                    .foregroundStyle(Brand.acid)
            }
        }
    }

    private var jewelCase: some View {
        let side = Self.side
        return ZStack(alignment: .topLeading) {
            // Clear plastic body.
            Rectangle().fill(.white.opacity(0.06))
            // The insert, set in from the edges so the plastic frame shows around it.
            CoverImage(uri: cover, size: 300, corner: 0)
                .frame(width: side - 16, height: side - 8)
                .offset(x: 12, y: 4)
            // Spine: darker plastic with hinge ridges.
            VStack(spacing: 4) {
                ForEach(0..<14, id: \.self) { _ in
                    Rectangle().fill(.white.opacity(0.22)).frame(width: 4, height: 1)
                }
            }
            .frame(width: 9, height: side)
            .background(.white.opacity(0.1))
            // Glare across the lid and a bright rim.
            LinearGradient(stops: [
                .init(color: .white.opacity(0.0), location: 0.0),
                .init(color: .white.opacity(0.28), location: 0.32),
                .init(color: .white.opacity(0.04), location: 0.46),
                .init(color: .white.opacity(0.0), location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            .allowsHitTesting(false)
        }
        .frame(width: side, height: side)
        .overlay(Rectangle().stroke(.white.opacity(0.45), lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if let badge {
                Image(systemName: badge)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .padding(4)
                    .background(Brand.acid, in: .circle)
                    .padding(5)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 10, y: 6)
    }
}

/// The disc itself, data side up: silver with rainbow interference rings, the clear hub and the hole.
struct CDDisc: View {
    let size: CGFloat
    /// Printed on the disc's face; without it the bare silver data side shows.
    var cover: String?

    var body: some View {
        ZStack {
            // Silver with a rainbow sheen; on a printed disc only a thin outer rim of it shows.
            Circle().fill(AngularGradient(colors: [
                Color(white: 0.82), Color(red: 0.62, green: 0.82, blue: 1.0), Color(red: 0.75, green: 1.0, blue: 0.75),
                Color(white: 0.92), Color(red: 1.0, green: 0.72, blue: 0.85), Color(red: 1.0, green: 0.95, blue: 0.65),
                Color(white: 0.78), Color(red: 0.62, green: 0.82, blue: 1.0), Color(white: 0.82),
            ], center: .center, angle: .degrees(20)))
            if let cover {
                CoverImage(uri: cover, size: 300, corner: 0)
                    .frame(width: size * 0.93, height: size * 0.93)
                    .clipShape(.circle)
                // A soft sheen across the print so it reads as a shiny disc, not a flat picture.
                Circle()
                    .fill(AngularGradient(colors: [.white.opacity(0.0), .white.opacity(0.22), .white.opacity(0.0),
                                                   .white.opacity(0.12), .white.opacity(0.0)], center: .center))
                    .frame(width: size * 0.93, height: size * 0.93)
            } else {
                ForEach(0..<7, id: \.self) { ring in
                    Circle()
                        .stroke(.white.opacity(ring.isMultiple(of: 2) ? 0.25 : 0.1), lineWidth: 0.6)
                        .padding(size * (0.06 + CGFloat(ring) * 0.045))
                }
            }
            // Clear hub: a see-through ring around the hole.
            Circle().fill(Color(white: 0.6).opacity(0.35)).frame(width: size * 0.34, height: size * 0.34)
            Circle().stroke(.white.opacity(0.7), lineWidth: 1).frame(width: size * 0.34, height: size * 0.34)
            Circle().fill(Brand.ink).frame(width: size * 0.12, height: size * 0.12)
                .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1))
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 6, x: 3)
    }
}

struct LikedTracksView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var error: String?
    @State private var filter = ""

    /// `POST /tracks` accepts a limited batch per call.
    private static let batchSize = 200

    private var filteredTracks: [Track] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.fullTitle.lowercased().contains(q) || $0.artistLine.lowercased().contains(q)
        }
    }

    var body: some View {
        #if os(macOS)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(loading ? "загрузка \(tracks.count)/\(session.likedRefs.count)…" : "\(tracks.count) треков")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Brand.acid)
                            Text("Мне нравится")
                                .font(Brand.pageTitle)
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Button {
                            player.play(filteredTracks)
                        } label: {
                            Label("Слушать", systemImage: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 20)
                                .frame(height: 38)
                                .background(Brand.acid, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(filteredTracks.isEmpty)

                        Button {
                            player.play(filteredTracks.shuffled())
                        } label: {
                            Label("Вперемешку", systemImage: "shuffle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .background(.white.opacity(0.08), in: .capsule)
                                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(filteredTracks.isEmpty)

                        Spacer()

                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.45))
                            TextField("Фильтр…", text: $filter)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                            if !filter.isEmpty {
                                Button { filter = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.4))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(width: 210, height: 36)
                        .background(.white.opacity(0.06), in: .capsule)
                        .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 1))
                    }
                }
                .padding(.bottom, 16)

                TrackList(tracks: filteredTracks)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 40)
        }
        .background(Color(white: 0.055))
        .overlay {
            if loading && tracks.isEmpty { ProgressView().tint(Brand.acid) }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .task { await load() }
        #else
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    TerminalHeader(title: "Мне нравится",
                                   caption: loading ? "loading \(tracks.count)/\(session.likedRefs.count)…" : "\(tracks.count) трк")
                    TerminalActions {
                        player.play(tracks)
                    } shuffle: {
                        player.play(tracks.shuffled())
                    }
                    .disabled(tracks.isEmpty)
                }
                .padding(.bottom, 8)
            }
            .terminalRow()
            .listRowSeparator(.hidden)

            TrackList(tracks: tracks)
        }
        .terminalPage()
        .overlay {
            if loading && tracks.isEmpty { ProgressView().tint(Brand.acid) }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .inlineNavigationBar()
        .task { await load() }
        #endif
    }

    private func load() async {
        guard let client = session.client, let uid = session.uid else { return }
        loading = true
        defer { loading = false }
        // Show what we already have straight away, then fetch only tracks liked since.
        if tracks.isEmpty { tracks = session.likedTrackCache }
        do {
            let refs = try await client.likedTracks(uid: uid).map(\.ref)
            var known = Dictionary(session.likedTrackCache.map { ($0.id.value, $0) }, uniquingKeysWith: { a, _ in a })
            let missing = refs.filter { known[String($0.split(separator: ":")[0])] == nil }
            for start in stride(from: 0, to: missing.count, by: Self.batchSize) {
                let chunk = Array(missing[start..<min(start + Self.batchSize, missing.count)])
                for track in try await client.tracks(refs: chunk) { known[track.id.value] = track }
                tracks = refs.compactMap { known[String($0.split(separator: ":")[0])] }
            }
            tracks = refs.compactMap { known[String($0.split(separator: ":")[0])] }
            session.likedTrackCache = tracks
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PlaylistView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var tracks: [Track] = []
    @State private var title: String?
    @State private var isPublic: Bool?
    @State private var revision: Int?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var showCover = false
    @State private var coverPage = 0
    /// The full playlist from the server (has the share UUID and owner login).
    @State private var full: Playlist?

    /// Editing is offered only for the user's own playlists.
    private var isOwn: Bool { playlist.uid.value == session.uid }

    /// What you can do with the playlist, in plain sight under the header:
    /// like (someone else's) | share | edit (your own).
    private var playlistActions: some View {
        HStack(spacing: 8) {
            if !isOwn {
                let liked = session.isLiked(playlist: playlist)
                Button {
                    liked ? Haptics.tap() : Haptics.success()
                    Task { await session.toggleLike(playlist: playlist) }
                } label: {
                    actionChip(liked ? "в коллекции" : "нравится", liked ? "heart.fill" : "heart", lit: liked)
                }
            }
            if let url = (full ?? playlist).shareURL {
                ShareLink(item: url, subject: Text(title ?? playlist.title)) {
                    actionChip("поделиться", "square.and.arrow.up", lit: false)
                }
            }
            if isOwn {
                Menu {
                    Button("Переименовать", systemImage: "pencil") {
                        newTitle = title ?? playlist.title
                        renaming = true
                    }
                    let open = isPublic ?? (playlist.visibility == "public")
                    Button(open ? "Сделать приватным" : "Сделать публичным", systemImage: open ? "lock" : "globe") {
                        Task { await setVisibility(!open) }
                    }
                    Button("Удалить плейлист", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    actionChip("изменить", "pencil", lit: false)
                }
            }
            #if os(macOS)
            let pinTarget = YMClient.PinTarget.playlist(uid: playlist.uid.value, kind: playlist.kind.value)
            let pinned = session.isPinned(pinTarget)
            Button {
                Haptics.success()
                Task { await session.togglePin(pinTarget) }
            } label: {
                actionChip(pinned ? "закреплено" : "закрепить", pinned ? "pin.fill" : "pin", lit: pinned)
            }
            .task { if session.pins.isEmpty { await session.loadPins() } }
            #endif
        }
        .buttonStyle(.plain)
    }

    private func actionChip(_ title: String, _ symbol: String, lit: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(Brand.mono(12, weight: .bold))
            .foregroundStyle(lit ? Brand.acid : .white)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .contentLayerControl(in: Capsule(), highlighted: lit)
    }

    var body: some View {
        Group {
            #if os(macOS)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CollectionHeader(
                        kind: isOwn ? ((isPublic ?? (playlist.visibility == "public")) ? "Открытый плейлист" : "Закрытый плейлист") : "Плейлист",
                        title: title ?? playlist.title,
                        subtitle: "\(tracks.count) трк",
                        coverURI: playlist.coverURI,
                        onCoverTap: { showCover = true }
                    ) {
                        player.play(tracks)
                    } shuffle: {
                        player.play(tracks.shuffled())
                    }
                    playlistActions
                        .padding(.bottom, 6)

                    TrackList(tracks: tracks, numbered: true, onRemove: isOwn ? { index in Task { await remove(at: index) } } : nil)
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
            .background(Color(white: 0.055))
            #else
            List {
                Section {
                    CollectionHeader(
                        kind: isOwn ? ((isPublic ?? (playlist.visibility == "public")) ? "Открытый плейлист" : "Закрытый плейлист") : "Плейлист",
                        title: title ?? playlist.title,
                        subtitle: "\(tracks.count) трк",
                        coverURI: playlist.coverURI,
                        onCoverTap: { showCover = true }
                    ) {
                        player.play(tracks)
                    } shuffle: {
                        player.play(tracks.shuffled())
                    }
                    playlistActions
                }
                .terminalRow()
                .listRowSeparator(.hidden)

                TrackList(tracks: tracks, numbered: true, onRemove: isOwn ? { index in Task { await remove(at: index) } } : nil)
            }
            .terminalPage()
            .inlineNavigationBar()
            .toolbar {
                ToolbarItem(placement: .platformTrailing) {
                    PinToggle(target: .playlist(uid: playlist.uid.value, kind: playlist.kind.value))
                }
                if isOwn {
                    ToolbarItem(placement: .platformTrailing) {
                        Menu {
                            Button("Переименовать", systemImage: "pencil") {
                                newTitle = title ?? playlist.title
                                renaming = true
                            }
                            let open = isPublic ?? (playlist.visibility == "public")
                            Button(open ? "Сделать приватным" : "Сделать публичным",
                                   systemImage: open ? "lock" : "globe") {
                                Task { await setVisibility(!open) }
                            }
                            Button("Удалить плейлист", systemImage: "trash", role: .destructive) {
                                confirmDelete = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("Управление плейлистом")
                    }
                }
            }
            #endif
        }
        .overlay {
            if let error { ErrorBanner(message: error) { self.error = nil; Task { await load() } } }
        }
        .alert("Новое название", isPresented: $renaming) {
            TextField("Название", text: $newTitle)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { Task { await rename() } }
        }
        .confirmationDialog("Удалить «\(title ?? playlist.title)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { Task { await deletePlaylist() } }
        } message: {
            Text("Плейлист пропадёт и в официальном приложении.")
        }
        .platformFullScreenCover(isPresented: $showCover) {
            ArtistPhotoViewer(photos: [playlist.coverURI].compactMap { $0 }, page: $coverPage)
        }
        .task { await load() }
        .task { if session.likedPlaylists.isEmpty { await session.loadLikedPlaylists() } }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            let full = try await client.playlist(uid: playlist.uid.value, kind: playlist.kind.value)
            self.full = full
            revision = full.revision
            let shorts = full.tracks ?? []
            let embedded = shorts.compactMap(\.track)
            tracks = embedded.count == shorts.count ? embedded : try await client.tracks(refs: shorts.map(\.ref))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(at index: Int) async {
        guard let client = session.client, let uid = session.uid, let revision, tracks.indices.contains(index) else { return }
        let removed = tracks.remove(at: index)
        Haptics.slam()
        do {
            let updated = try await client.removeFromPlaylist(kind: playlist.kind.value, uid: uid, index: index, revision: revision)
            self.revision = updated.revision
        } catch {
            tracks.insert(removed, at: index)
            self.error = error.localizedDescription
        }
    }

    private func rename() async {
        let value = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let client = session.client, let uid = session.uid else { return }
        do {
            title = try await client.renamePlaylist(kind: playlist.kind.value, uid: uid, title: value).title
            Haptics.success()
            router.playlistsReloadTick += 1
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setVisibility(_ makePublic: Bool) async {
        guard let client = session.client, let uid = session.uid else { return }
        do {
            let updated = try await client.setPlaylistVisibility(kind: playlist.kind.value, uid: uid, isPublic: makePublic)
            isPublic = (updated.visibility ?? (makePublic ? "public" : "private")) == "public"
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func deletePlaylist() async {
        guard let client = session.client, let uid = session.uid else { return }
        do {
            try await client.deletePlaylist(kind: playlist.kind.value, uid: uid)
            Haptics.slam()
            router.playlistsReloadTick += 1
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct AlbumView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    let album: Album
    @State private var tracks: [Track] = []
    @State private var moreFromArtist: [Album] = []
    @State private var releaseDate: String?

    /// The album with whatever release date the detail request returned.
    private var dated: Album {
        var copy = album
        copy.releaseDate = releaseDate ?? album.releaseDate
        return copy
    }
    @State private var similarArtists: [Artist] = []
    @State private var showDisc = false
    @State private var error: String?

    private var mainArtist: Artist? { album.artists?.first }

    var body: some View {
        #if os(macOS)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                macAlbumHeader

                VStack(spacing: 4) {
                    TrackList(tracks: tracks, numbered: true)
                }

                if !moreFromArtist.isEmpty, let artist = mainArtist {
                    VStack(alignment: .leading, spacing: 14) {
                        TerminalLabel(text: "ещё у \(artist.name)")
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(moreFromArtist) { other in
                                    AppLink(route: .album(other)) { AlbumView(album: other) } label: { AlbumCard(album: other) }
                                }
                            }
                        }
                    }
                }

                if !similarArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        TerminalLabel(text: "похожие артисты")
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(similarArtists) { artist in
                                    AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                                        ArtistView(artistID: artist.id.value, name: artist.name)
                                    } label: { ArtistCard(artist: artist) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 40)
        }
        .background(Color(white: 0.055))
        .overlay {
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .platformFullScreenCover(isPresented: $showDisc) {
            DiscViewer(cover: album.coverUri, title: album.title, artist: album.artists?.map(\.name).joined(separator: ", ") ?? "")
        }
        .task { await load() }
        #else
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    CollectionHeader(
                        kind: "Альбом",
                        title: album.title,
                        subtitle: [album.artists?.map(\.name).joined(separator: ", "), album.year.map(String.init)]
                            .compactMap { $0 }.joined(separator: ", "),
                        coverURI: album.coverUri
                    ) {
                        player.play(tracks)
                    } shuffle: {
                        player.play(tracks.shuffled())
                    }
                    artistLinks
                    upcomingBanner
                    albumActions
                    discButton
                }
            }
            .terminalRow()
            .listRowSeparator(.hidden)

            TrackList(tracks: tracks, numbered: true)

            if !moreFromArtist.isEmpty, let artist = mainArtist {
                Section {
                    shelf {
                        ForEach(moreFromArtist) { other in
                            NavigationLink { AlbumView(album: other) } label: { AlbumCard(album: other) }
                        }
                    }
                } header: {
                    TerminalLabel(text: "ещё у \(artist.name)")
                }
            }

            if !similarArtists.isEmpty {
                Section {
                    shelf {
                        ForEach(similarArtists) { artist in
                            NavigationLink {
                                ArtistView(artistID: artist.id.value, name: artist.name)
                            } label: { ArtistCard(artist: artist) }
                        }
                    }
                } header: {
                    TerminalLabel(text: "похожие артисты")
                }
            }
        }
        .terminalPage()
        .overlay {
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .inlineNavigationBar()
        .platformFullScreenCover(isPresented: $showDisc) {
            DiscViewer(cover: album.coverUri, title: album.title, artist: album.artists?.map(\.name).joined(separator: ", ") ?? "")
        }
        .task { await load() }
        #endif
    }

    #if os(macOS)
    @Environment(\.compactDetail) private var compactDetail

    private var macAlbumHeader: some View {
        let liked = session.isLiked(album: album)
        let layout = compactDetail ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 20))
        return VStack(alignment: .leading, spacing: 16) {
            layout {
                CoverImage(uri: album.coverUri, size: 600, corner: 16)
                    .frame(width: 152, height: 152)
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 10)

                VStack(alignment: compactDetail ? .center : .leading, spacing: 10) {
                    Text("Альбом" + (album.year.map { " \($0)" } ?? ""))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.acid)

                    Text(album.title)
                        .font(Brand.pageTitle)
                        .multilineTextAlignment(compactDetail ? .center : .leading)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)

                    artistLinks
                        .defaultScrollAnchor(compactDetail ? .center : .leading, for: .alignment)

                    ChipFlow(centered: compactDetail, breakBefore: compactDetail ? 1 : nil, spacing: 8) {
                        Button {
                            player.play(tracks)
                        } label: {
                            Label("Слушать", systemImage: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(Brand.ink)
                                .padding(.horizontal, 20)
                                .frame(height: 38)
                                .background(Brand.acid, in: .capsule)
                        }
                        .fixedSize()

                        Button {
                            player.play(tracks.shuffled())
                        } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.08), in: .circle)
                                .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                        }
                        .help("Вперемешку")

                        Button {
                            Task { await session.toggleLike(album: album) }
                        } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(liked ? Brand.acid : .white)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.08), in: .circle)
                                .overlay(Circle().stroke(liked ? Brand.acid : .white.opacity(0.16), lineWidth: 1))
                        }
                        .help(liked ? "Убрать из коллекции" : "В коллекцию")

                        Button {
                            player.startWave(seeds: ["album:\(album.id.value)"], title: "Волна: \(album.title)")
                        } label: {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.08), in: .circle)
                                .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                        }
                        .help("Волна по альбому")

                        PinToggle(target: .album(album.id.value))
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.08), in: .circle)
                            .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))

                        if let shareURL = URL(string: "https://music.yandex.ru/album/\(album.id.value)") {
                            ShareLink(item: shareURL, subject: Text(album.title)) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.white.opacity(0.08), in: .circle)
                                    .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                            }
                            .help("Поделиться альбомом")
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: compactDetail ? .center : .leading)
            }

            upcomingBanner
        }
        .padding(.top, compactDetail ? 0 : 28)
    }
    #endif

    /// The album's artists as chips that open their pages.
    @ViewBuilder
    private var artistLinks: some View {
        if let artists = album.artists, !artists.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(artists) { artist in
                        AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                            ArtistView(artistID: artist.id.value, name: artist.name)
                        } label: {
                            HStack(spacing: 8) {
                                CoverImage(uri: artist.cover?.uri, size: 100, corner: 14)
                                    .frame(width: 28, height: 28)
                                    .clipShape(.circle)
                                Text(artist.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Brand.acid)
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 12)
                            .frame(height: 36)
                            .background(.white.opacity(0.06), in: .capsule)
                            .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    /// For releases that aren't out yet: the date and a presave toggle.
    @ViewBuilder
    private var upcomingBanner: some View {
        if dated.isUpcoming, let day = dated.releaseDay {
            let saved = session.isPresaved(dated)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Скоро").font(Brand.mono(11, weight: .bold)).foregroundStyle(Brand.acid)
                    Text("выйдет \(day.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU"))))")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                Spacer()
                Button {
                    Haptics.success()
                    Task { await session.togglePresave(dated) }
                } label: {
                    Label(saved ? "пресейв ✓" : "пресейв", systemImage: saved ? "bell.fill" : "bell")
                        .font(Brand.mono(12, weight: .bold))
                        .foregroundStyle(saved ? Brand.ink : Brand.acid)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(saved ? Brand.acid : .clear, in: .capsule)
                        .overlay(Capsule().stroke(Brand.acid, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Brand.acid.opacity(0.4), lineWidth: 1))
        }
    }

    private var albumActions: some View {
        let liked = session.isLiked(album: album)
        return HStack(spacing: 10) {
            Button {
                liked ? Haptics.tap() : Haptics.success(); Task { await session.toggleLike(album: album) }
            } label: {
                Label(liked ? "в коллекции" : "в коллекцию", systemImage: liked ? "heart.fill" : "heart")
                    .foregroundStyle(liked ? Brand.acid : .white)
            }
            Button {
                Haptics.launch(); player.startWave(seeds: ["album:\(album.id.value)"], title: "Волна: \(album.title)")
            } label: {
                Label("волна по альбому", systemImage: "dot.radiowaves.left.and.right")
            }
            Spacer(minLength: 0)
            PinToggle(target: .album(album.id.value))
        }
        .font(Brand.mono(12, weight: .bold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .labelStyle(.titleAndIcon)
    }

    /// «Посмотреть диск»: the release as a CD you can open, take out and spin.
    private var discButton: some View {
        Button {
            Haptics.launch()
            showDisc = true
        } label: {
            HStack(spacing: 10) {
                CDDisc(size: 26, cover: album.coverUri)
                Text("посмотреть диск")
                    .font(Brand.mono(13, weight: .heavy))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentLayerControl(in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func shelf<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) { content() }
        }
        .scrollIndicators(.hidden)
        .terminalRow()
        .listRowSeparator(.hidden)
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            let full = try await client.album(id: album.id.value)
            tracks = full.tracks
            releaseDate = full.releaseDate ?? album.releaseDate
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        if session.likedAlbums.isEmpty { await session.loadLikedAlbums() }
        if let artist = mainArtist, let brief = try? await client.artistBrief(id: artist.id.value) {
            let others = (brief.albums ?? []) + (brief.alsoAlbums ?? [])
            moreFromArtist = Array(others.filter { $0.id != album.id }.prefix(12))
            similarArtists = Array((brief.similarArtists ?? []).prefix(12))
        }
    }
}

/// Cover on the left, type tag and Dela title on the right, actions below.
struct CollectionHeader: View {
    let kind: String
    let title: String
    let subtitle: String?
    let coverURI: String?
    /// Tap on the cover, e.g. to look at it full screen.
    var onCoverTap: (() -> Void)?
    let play: () -> Void
    let shuffle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom, spacing: 14) {
                CoverImage(uri: coverURI, size: 400)
                    .frame(width: 128, height: 128)
                    .contentShape(.rect)
                    .onTapGesture { if let onCoverTap { Haptics.tap(); onCoverTap() } }
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind)
                        .font(Brand.mono(11, weight: .medium))
                        .foregroundStyle(Brand.acid)
                    Text(title)
                        .font(Brand.display(24))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.6)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Brand.mono(12))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(2)
                    }
                }
            }
            TerminalActions(play: play, shuffle: shuffle)
        }
        .padding(.vertical, 8)
    }
}
