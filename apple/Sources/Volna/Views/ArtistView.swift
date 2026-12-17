import SwiftUI
import Translation

struct ArtistView: View {
    @Environment(Session.self) private var session
    @Environment(PlayerEngine.self) private var player
    let artistID: String
    let name: String
    @State private var info: ArtistBriefInfo?
    @State private var about: ArtistAbout?
    @State private var discography: [Album] = []
    @State private var concerts: [Concert] = []
    @State private var bioExpanded = false
    @State private var error: String?
    @State private var photoPage = 0
    /// Colour of the text over the photo: white, or black/grey on light and black-and-white photos.
    @State private var headerInk: Color = .white
    @State private var showPhotos = false
    @State private var genius: URL?
    /// Genius bio as fetched (English as a rule) and its Russian translation.
    @State private var geniusBio: String?
    @State private var translatedBio: String?
    @State private var translation: TranslationSession.Configuration?
    /// True until both Yandex and Genius have answered.
    @State private var bioLoading = true

    private var bioText: String? {
        if let translatedBio { return translatedBio }
        if let yandex = about?.description, !yandex.isEmpty { return yandex }
        return geniusBio
    }

    private var bioCaption: String? {
        if translatedBio != nil { return "genius, перевод" }
        if about?.description?.isEmpty == false { return nil }
        if geniusBio != nil { return translation != nil ? "genius, перевожу…" : "genius" }
        return nil
    }

    /// Translates paragraph by paragraph so long bios stay within what the system handles at once.
    private func translate(_ session: TranslationSession) async {
        guard let geniusBio else { return }
        let paragraphs = geniusBio.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let requests = paragraphs.enumerated().filter { !$0.element.isEmpty }
            .map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
        guard let responses = try? await session.translations(from: requests) else { return }
        var out = paragraphs
        for response in responses {
            if let index = response.clientIdentifier.flatMap(Int.init), out.indices.contains(index) {
                out[index] = response.targetText
            }
        }
        withAnimation(.easeInOut) { translatedBio = out.joined(separator: "\n") }
    }
    @State private var loadingAll = false

    /// All of the artist's tracks in random order (not just the popular ten, not in order).
    private func playShuffled() async {
        guard !loadingAll else { return }
        loadingAll = true
        defer { loadingAll = false }
        var tracks = (try? await session.client?.artistTracks(id: artistID, pageSize: 300)) ?? []
        if tracks.isEmpty { tracks = info?.popularTracks ?? [] }
        guard !tracks.isEmpty else { return }
        player.play(tracks.shuffled())
    }

    /// Bio lines shown before «читать дальше».
    private static let bioPreviewLines = 4

    var body: some View {
        #if os(macOS)
        macArtistScroll
        #else
        iosArtistList
        #endif
    }

    #if os(macOS)
    private var macArtistScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header

                VStack(alignment: .leading, spacing: 26) {
                    // Bio
                    VStack(alignment: .leading, spacing: 10) {
                        TerminalLabel(text: "об артисте")
                        if let text = bioText {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(text)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(bioExpanded ? nil : Self.bioPreviewLines)
                                    .contentTransition(.opacity)
                                HStack {
                                    Button(bioExpanded ? "свернуть" : "читать дальше") {
                                        Haptics.tick()
                                        withAnimation(.snappy) { bioExpanded.toggle() }
                                    }
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Brand.acid)
                                    .buttonStyle(.plain)
                                    Spacer()
                                    if let caption = bioCaption {
                                        Text(caption)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.white.opacity(0.4))
                                    }
                                }
                            }
                        } else {
                            BioPlaceholder(isLoading: bioLoading)
                        }
                    }

                    // Popular tracks
                    if let tracks = info?.popularTracks, !tracks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            TerminalLabel(text: "популярное")
                            VStack(spacing: 4) {
                                TrackList(tracks: Array(tracks.prefix(10)), numbered: true)
                            }
                        }
                    }

                    // Discography
                    let discItems = discography.isEmpty ? (info?.albums ?? []) : discography
                    if !discItems.isEmpty {
                        macAlbumShelf("дискография \(discItems.count)", discItems)
                    }

                    // Compilations
                    if let also = info?.alsoAlbums, !also.isEmpty {
                        macAlbumShelf("сборники и участие", also)
                    }

                    // Concerts
                    if !concerts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            TerminalLabel(text: "концерты \(concerts.count)")
                            VStack(spacing: 8) {
                                ForEach(concerts) { concert in
                                    ConcertRow(concert: concert)
                                }
                            }
                        }
                    }

                    // Similar artists
                    if let similar = info?.similarArtists, !similar.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            TerminalLabel(text: "похожие")
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 16) {
                                    ForEach(similar.prefix(15)) { artist in
                                        AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                                            ArtistView(artistID: artist.id.value, name: artist.name)
                                        } label: { ArtistCard(artist: artist) }
                                    }
                                }
                            }
                        }
                    }

                    // Profiles
                    if !profiles.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            TerminalLabel(text: "профили")
                            ChipFlow(spacing: 8) {
                                ForEach(profiles, id: \.url) { profile in
                                    Link(destination: profile.url) {
                                        Label(profile.title, systemImage: profile.symbol)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .frame(height: 36)
                                            .background(.white.opacity(0.06), in: .capsule)
                                            .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .padding(.bottom, 40)
        }
        .background(Color(white: 0.055))
        .overlay {
            if info == nil, error == nil { ProgressView().tint(Brand.acid) }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .platformFullScreenCover(isPresented: $showPhotos) {
            ArtistPhotoViewer(photos: info?.photos ?? [], page: $photoPage)
        }
        .task { await load() }
        .translationTask(translation) { session in await translate(session) }
    }

    private func macAlbumShelf(_ title: String, _ items: [Album]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TerminalLabel(text: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(items) { album in
                        AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                    }
                }
            }
        }
    }
    #endif

    private var iosArtistList: some View {
        List {
            Section {
                header
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            // The bio right under the header: Genius (translated to Russian on the device) when it
            // has one, otherwise what Yandex says.
            Section(header: TerminalLabel(text: "об артисте")) {
                if bioText == nil {
                    // While Yandex and Genius are asked: blinking placeholder lines; afterwards a
                    // plain note if neither has anything.
                    BioPlaceholder(isLoading: bioLoading)
                        .terminalRow()
                }
            }
            if let text = bioText {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text)
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(bioExpanded ? nil : Self.bioPreviewLines)
                            .contentTransition(.opacity)
                        HStack {
                            Button(bioExpanded ? "свернуть" : "читать дальше") {
                                Haptics.tick()
                                withAnimation(.snappy) { bioExpanded.toggle() }
                            }
                            .font(Brand.mono(12, weight: .bold))
                            .foregroundStyle(Brand.acid)
                            .buttonStyle(.plain)
                            Spacer()
                            if let caption = bioCaption {
                                Text(caption)
                                    .font(Brand.mono(10))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                        }
                    }
                    .terminalRow()
                }
            }

            if let tracks = info?.popularTracks, !tracks.isEmpty {
                Section(header: TerminalLabel(text: "популярное")) {
                    TrackList(tracks: Array(tracks.prefix(10)), numbered: true)
                }
            }

            albumShelf("дискография \(discography.count)", discography.isEmpty ? info?.albums : discography)
            albumShelf("сборники и участие", info?.alsoAlbums)

            if !concerts.isEmpty {
                Section(header: TerminalLabel(text: "концерты \(concerts.count)")) {
                    ForEach(concerts) { concert in
                        ConcertRow(concert: concert).terminalRow()
                    }
                }
            }


            if let similar = info?.similarArtists, !similar.isEmpty {
                Section(header: TerminalLabel(text: "похожие")) {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(similar.prefix(15)) { artist in
                                AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                                    ArtistView(artistID: artist.id.value, name: artist.name)
                                } label: { ArtistCard(artist: artist) }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .buttonStyle(.plain)
                    .terminalRow()
                }
            }

            if !profiles.isEmpty {
                Section(header: TerminalLabel(text: "профили")) {
                    ForEach(profiles, id: \.url) { profile in
                        Link(destination: profile.url) {
                            HStack(spacing: 14) {
                                Image(systemName: profile.symbol)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(Brand.acid)
                                    .frame(width: 26)
                                Text(profile.title)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.white)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                            .padding(.vertical, 6)
                        }
                        .terminalRow()
                    }
                }
            }
        }
        .terminalPage()
        // The photo runs up under the close and pin buttons instead of leaving a black band.
        .ignoresSafeArea(edges: .top)
        .scrollEdgeEffectHidden(true, for: .top)
        .hideNavigationBarBackground()
        .overlay {
            if info == nil, error == nil { ProgressView().tint(Brand.acid) }
            if let error { ErrorBanner(message: error) { Task { await load() } } }
        }
        .platformFullScreenCover(isPresented: $showPhotos) {
            ArtistPhotoViewer(photos: info?.photos ?? [], page: $photoPage)
        }
        .inlineNavigationBar()
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .platformTrailing) { PinToggle(target: .artist(artistID)) }
        }
        #endif
        .task { await load() }
        .translationTask(translation) { session in await translate(session) }
        .task(id: (info?.photos ?? []).indices.contains(photoPage) ? info?.photos[photoPage] : nil) {
            headerInk = await PhotoInk.color(for: (info?.photos ?? []).indices.contains(photoPage) ? info?.photos[photoPage] : nil)
        }
    }

    private static func compact(_ n: Int) -> String {
        n.formatted(.number.notation(.compactName).locale(Locale(identifier: "ru_RU")))
    }

    private var listeners: Int? { about?.monthlyListeners ?? info?.stats?.lastMonthListeners }

    private var header: some View {
        #if os(macOS)
        macHeader
        #else
        iosHeader
        #endif
    }

    #if os(macOS)
    @Environment(\.compactDetail) private var compactDetail

    private var macHeader: some View {
        let photos = info?.photos ?? []
        let currentPhoto = photos.indices.contains(photoPage) ? photos[photoPage] : info?.artist.cover?.uri
        let layout = compactDetail ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 24))
        return ZStack(alignment: .bottomLeading) {
            // Atmospheric blurred full-width backdrop
            if let uri = currentPhoto, let url = CoverURL.make(uri, size: 600) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.04)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 280)
                .blur(radius: 42)
                .opacity(0.55)
                .clipped()
            } else {
                Rectangle().fill(.white.opacity(0.03)).frame(height: 280)
            }

            LinearGradient(
                colors: [.black.opacity(0.25), .black.opacity(0.65), Brand.ink],
                startPoint: .top,
                endPoint: .bottom
            )

            layout {
                // Crisp circular artist portrait (click for full gallery)
                ZStack(alignment: .bottom) {
                    CoverImage(uri: currentPhoto, size: 600, corner: 80)
                        .frame(width: 156, height: 156)
                        .clipShape(.circle)
                        .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
                        .onTapGesture { if !photos.isEmpty { showPhotos = true } }

                    if photos.count > 1 {
                        HStack(spacing: 8) {
                            Button { photoPage = (photoPage - 1 + photos.count) % photos.count } label: {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .background(.black.opacity(0.6), in: .circle)
                            }
                            Text("\(photoPage + 1)/\(photos.count)")
                                .font(Brand.mono(10, weight: .bold))
                            Button { photoPage = (photoPage + 1) % photos.count } label: {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .background(.black.opacity(0.6), in: .circle)
                            }
                        }
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: .capsule)
                        .padding(.bottom, 8)
                    }
                }

                VStack(alignment: compactDetail ? .center : .leading, spacing: 12) {
                    if listeners != nil || (info?.artist.likesCount ?? 0) > 0 {
                        HStack(spacing: 12) {
                            if let listeners {
                                Label(compactDetail ? Self.compact(listeners) : "\(Self.compact(listeners)) слушателей за месяц", systemImage: "headphones")
                                    .help("Слушателей за месяц")
                            }
                            if let likes = info?.artist.likesCount, likes > 0 {
                                Label(Self.compact(likes), systemImage: "heart.fill")
                            }
                        }
                        .font(Brand.mono(12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: .capsule)
                        .labelStyle(.titleAndIcon)
                    }

                    Text(info?.artist.name ?? name)
                        .font(Brand.pageTitle)
                        .multilineTextAlignment(compactDetail ? .center : .leading)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)

                    ChipFlow(centered: compactDetail, breakBefore: compactDetail ? 2 : nil, spacing: 8) {
                        Button {
                            Haptics.thump()
                            Task { await playShuffled() }
                        } label: {
                            Label(loadingAll ? "Загружаю…" : "Слушать", systemImage: "shuffle")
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
                            Haptics.launch()
                            player.startWave(seeds: ["artist:\(artistID)"], title: "Волна: \(name)")
                        } label: {
                            Label("Волна", systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .background(.white.opacity(0.08), in: .capsule)
                                .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                        }
                        .fixedSize()

                        let liked = session.isLiked(artistID: artistID)
                        Button {
                            liked ? Haptics.tap() : Haptics.success()
                            Task { await session.toggleLike(artistID: artistID) }
                        } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(liked ? Brand.acid : .white)
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.08), in: .circle)
                                .overlay(Circle().stroke(liked ? Brand.acid : .white.opacity(0.18), lineWidth: 1))
                        }
                        .help(liked ? "Отписаться" : "Подписаться")

                        PinToggle(target: .artist(artistID))
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.08), in: .circle)
                            .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))

                        if let shareURL = URL(string: "https://music.yandex.ru/artist/\(artistID)") {
                            ShareLink(item: shareURL, subject: Text(info?.artist.name ?? name)) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.white.opacity(0.08), in: .circle)
                                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                            }
                            .help("Поделиться артистом")
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 4)

                if !compactDetail { Spacer(minLength: 0) }
            }
            .padding(.top, compactDetail ? 20 : 0)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .frame(height: compactDetail ? nil : 280)
    }
    #endif

    private var iosHeader: some View {
        ZStack(alignment: .bottomLeading) {
            ArtistPhotoPager(photos: info?.photos ?? [], page: $photoPage) { showPhotos = true }
                .frame(height: 380)

            VStack(alignment: .leading, spacing: 12) {
                if listeners != nil || (info?.artist.likesCount ?? 0) > 0 {
                    HStack(spacing: 12) {
                        if let listeners {
                            Label("\(Self.compact(listeners)) слушателей за месяц", systemImage: "headphones")
                        }
                        if let likes = info?.artist.likesCount, likes > 0 {
                            Label(Self.compact(likes), systemImage: "heart.fill")
                        }
                    }
                    .font(Brand.mono(12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.55), in: .capsule)
                    .labelStyle(.titleAndIcon)
                }
                HStack(alignment: .bottom) {
                    Text(info?.artist.name ?? name)
                        .font(Brand.display(38))
                        .foregroundStyle(headerInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                    Spacer(minLength: 8)
                    let liked = session.isLiked(artistID: artistID)
                    Button {
                        liked ? Haptics.tap() : Haptics.success()
                        Task { await session.toggleLike(artistID: artistID) }
                    } label: {
                        Label(liked ? "ВЫ ПОДПИСАНЫ" : "ПОДПИСАТЬСЯ", systemImage: liked ? "heart.fill" : "heart")
                            .font(Brand.mono(11, weight: .bold))
                            .foregroundStyle(liked ? Brand.acid : .white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(.black.opacity(0.5), in: .capsule)
                            .overlay(Capsule().stroke(liked ? Brand.acid : .white.opacity(0.4), lineWidth: 1))
                            .symbolEffect(.bounce, value: liked)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 10) {
                    Button {
                        Haptics.thump()
                        Task { await playShuffled() }
                    } label: {
                        Label(loadingAll ? "ЗАГРУЖАЮ…" : "ИГРАТЬ", systemImage: "shuffle")
                            .font(Brand.mono(13, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(Brand.ink)
                            .background(Brand.acid, in: .capsule)
                    }
                    Button {
                        Haptics.launch()
                        player.startWave(seeds: ["artist:\(artistID)"], title: "Волна: \(name)")
                    } label: {
                        Label("ВОЛНА", systemImage: "dot.radiowaves.left.and.right")
                            .font(Brand.mono(13, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(.white)
                            .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func albumShelf(_ title: String, _ albums: [Album]?) -> some View {
        if let albums, !albums.isEmpty {
            Section(header: TerminalLabel(text: title)) {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums) { album in
                            AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .buttonStyle(.plain)
                .terminalRow()
            }
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            info = try await client.artistBrief(id: artistID)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        async let aboutTask = try? client.artistAbout(id: artistID)
        async let albumsTask = try? client.artistDiscography(id: artistID)
        async let concertsTask = try? client.artistConcerts(id: artistID)
        async let geniusTask = Genius.artist(name: info?.artist.name ?? name)
        if session.likedArtists.isEmpty { await session.loadLikedArtists() }
        about = await aboutTask
        discography = await albumsTask ?? []
        concerts = await concertsTask ?? []
        if let found = await geniusTask {
            genius = found.url
            if geniusBio == nil, let bio = await Genius.bio(artistID: found.id) {
                geniusBio = bio
                // Source language is detected; the target is Russian.
                translation = TranslationSession.Configuration(source: nil, target: Locale.Language(identifier: "ru"))
            }
        }
        withAnimation(.easeInOut) { bioLoading = false }
    }

    private struct Profile {
        let title: String
        let symbol: String
        let url: URL
    }

    /// Links Yandex lists for the artist (YouTube, VK, site…) plus Genius when there's an exact match.
    private var profiles: [Profile] {
        var result: [Profile] = []
        for link in info?.artist.links ?? [] {
            guard let url = link.url else { continue }
            let network = (link.socialNetwork ?? link.type ?? "").lowercased()
            let host = url.host()?.lowercased() ?? ""
            let (title, symbol): (String, String) = switch true {
            case network.contains("youtube") || host.contains("youtu"): ("YouTube", "play.rectangle.fill")
            case network.contains("vk") || host.contains("vk.com"): ("ВКонтакте", "person.2.fill")
            case network.contains("telegram") || host.contains("t.me"): ("Telegram", "paperplane.fill")
            case network.contains("instagram") || host.contains("instagram"): ("Instagram", "camera.fill")
            case network.contains("twitter") || host.contains("twitter") || host.contains("x.com"): ("X", "bubble.left.fill")
            case network.contains("tiktok") || host.contains("tiktok"): ("TikTok", "music.note")
            default: (link.title ?? host, "globe")
            }
            result.append(Profile(title: title, symbol: symbol, url: url))
        }
        if let genius, !result.contains(where: { $0.url.host()?.contains("genius") == true }) {
            result.append(Profile(title: "Genius", symbol: "text.quote", url: genius))
        }
        return result
    }
}

private struct ConcertRow: View {
    let concert: Concert

    private static let ru = Locale(identifier: "ru_RU")

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text(concert.date.map { $0.formatted(.dateTime.day()) } ?? "--")
                    .font(Brand.display(22))
                    .foregroundStyle(.white)
                Text(concert.date.map { $0.formatted(.dateTime.month(.abbreviated).locale(Self.ru)) } ?? "")
                    .font(Brand.mono(11, weight: .bold))
                    .foregroundStyle(Brand.acid)
            }
            .frame(width: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(concert.city ?? concert.concertTitle ?? "Концерт")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text([concert.place, concert.date.map { $0.formatted(date: .omitted, time: .shortened) }]
                        .compactMap { $0 }.joined(separator: ", ").lowercased())
                    .font(Brand.mono(12))
                    .foregroundStyle(.white.opacity(0.55))
                if let link = concert.afishaUrl.flatMap(URL.init(string:)) {
                    Link("билеты на афише ›", destination: link)
                        .font(Brand.mono(12, weight: .bold))
                        .foregroundStyle(Brand.acid)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// What the bio block shows when there is no text: blinking placeholder lines while searching,
/// a plain note when nothing was found.
private struct BioPlaceholder: View {
    let isLoading: Bool
    @State private var pulse = false

    var body: some View {
        if isLoading {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).tint(Brand.acid)
                    Text("Загрузка описания…")
                        .font(Brand.mono(11, weight: .medium))
                        .foregroundStyle(Brand.acid)
                }
                ForEach([1.0, 0.92, 0.97, 0.6], id: \.self) { width in
                    GeometryReader { geo in
                        Capsule()
                            .fill(.white.opacity(pulse ? 0.14 : 0.05))
                            .frame(width: geo.size.width * width, height: 10)
                    }
                    .frame(height: 10)
                }
            }
            .padding(.vertical, 4)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
            }
            .accessibilityLabel("Загружаю описание")
        } else {
            Text("Описание отсутствует")
                .font(Brand.mono(13))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.vertical, 4)
        }
    }
}
