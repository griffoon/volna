import SwiftUI

struct SearchView: View {
    @Environment(Session.self) private var session
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var suggestions: [String] = []
    @State private var recent: [String] = SearchHistory.load()
    @State private var trees: [MetatagTrees.Tree] = []
    @State private var error: String?

    /// Wait for the user to stop typing before hitting the API.
    private static let debounce: Duration = .milliseconds(350)

    var body: some View {
        #if os(iOS)
        NavigationStack {
            searchList
                .navigationTitle("Поиск")
                .searchable(text: $query, prompt: "Что послушаем?")
                .searchSuggestions {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Label(suggestion, systemImage: "magnifyingglass")
                            .searchCompletion(suggestion)
                    }
                }
                .onSubmit(of: .search) { remember(query) }
        }
        #else
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Brand.acid)
                TextField("Что послушаем?", text: $query)
                    .textFieldStyle(.plain)
                    .font(Brand.mono(14))
                    .foregroundStyle(.white)
                    .focused($searchFocused)
                    .onSubmit { remember(query) }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.1), lineWidth: 1))
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)

            if query.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if !recent.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("НЕДАВНИЙ ПОИСК")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.45))
                                ChipFlow(spacing: 8) {
                                    ForEach(recent, id: \.self) { item in
                                        Button {
                                            query = item
                                        } label: {
                                            Label(item, systemImage: "clock.arrow.circlepath")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(.white.opacity(0.9))
                                                .padding(.horizontal, 12)
                                                .frame(height: 32)
                                                .background(.white.opacity(0.07), in: .capsule)
                                                .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if trees.isEmpty {
                            ProgressView().tint(Brand.acid)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            ForEach(Array(trees.enumerated()), id: \.offset) { _, tree in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text((tree.title ?? "обзор").uppercased())
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.45))
                                    ChipFlow(spacing: 8) {
                                        ForEach(tree.leaves, id: \.self) { leaf in
                                            AppLink(route: .metatag(tag: leaf.tag ?? "", title: leaf.title ?? "")) {
                                                MetatagView(tag: leaf.tag ?? "", title: leaf.title ?? "")
                                            } label: {
                                                Text((leaf.title ?? "").lowercased())
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.9))
                                                    .padding(.horizontal, 14)
                                                    .frame(height: 34)
                                                    .background(.white.opacity(0.06), in: .capsule)
                                                    .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 40)
                }
                .task(id: session.uid) {
                    guard trees.isEmpty, let client = session.client,
                          let loaded = try? await client.metatagTrees() else { return }
                    trees = loaded.trees.filter { !$0.leaves.isEmpty }
                }
            } else {
                macResultsScroll
            }
        }
        .background(Color(white: 0.055))
        .onAppear { searchFocused = true }
        #endif
    }

    #if os(macOS)
    private var macResultsScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let artists = result?.artists?.results, !artists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        TerminalLabel(text: "артисты")
                        shelf {
                            ForEach(artists.prefix(12)) { artist in
                                AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                                    ArtistView(artistID: artist.id.value, name: artist.name)
                                } label: { ArtistCard(artist: artist) }
                            }
                        }
                    }
                }

                if let tracks = result?.tracks?.results, !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        TerminalLabel(text: "треки")
                        TrackList(tracks: tracks)
                    }
                }

                if let albums = result?.albums?.results, !albums.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        TerminalLabel(text: "альбомы")
                        shelf {
                            ForEach(albums.prefix(12)) { album in
                                AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                            }
                        }
                    }
                }

                if let playlists = result?.playlists?.results, !playlists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        TerminalLabel(text: "плейлисты")
                        shelf {
                            ForEach(playlists.prefix(12)) { playlist in
                                AppLink(route: .playlist(playlist)) {
                                    PlaylistView(playlist: playlist)
                                } label: {
                                    PlaylistCard(playlist: playlist)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 40)
        }
        .overlay {
            if let error {
                ErrorBanner(message: error) { Task { await search(query) } }
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            async let lookup: Void = search(query)
            async let hints: Void = suggest(query)
            _ = await (lookup, hints)
            if suggestions.contains(query) { remember(query) }
        }
    }
    #endif

    private var searchList: some View {
        List {
            if query.isEmpty {
                recentSection
                BrowseSection()
            } else {
                results
            }
        }
        .terminalPage()
        .overlay {
            if !query.isEmpty, let error {
                ErrorBanner(message: error) { Task { await search(query) } }
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            async let lookup: Void = search(query)
            async let hints: Void = suggest(query)
            _ = await (lookup, hints)
            // Picking a suggestion fills the field with it: keep that as a recent search.
            if suggestions.contains(query) { remember(query) }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recent.isEmpty {
            Section {
                ForEach(recent, id: \.self) { item in
                    Button {
                        Haptics.tick()
                        query = item
                    } label: {
                        Label(item, systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 16))
                            .foregroundStyle(.white)
                    }
                    .terminalRow()
                    .swipeActions {
                        Button("Убрать", systemImage: "xmark", role: .destructive) {
                            recent.removeAll { $0 == item }
                            SearchHistory.save(recent)
                        }
                    }
                }
            } header: {
                HStack {
                    TerminalLabel(text: "недавние")
                    Spacer()
                    Button("очистить") {
                        Haptics.tap()
                        recent = []
                        SearchHistory.save([])
                    }
                    .font(Brand.mono(12, weight: .bold))
                    .foregroundStyle(Brand.acid)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if let artists = result?.artists?.results, !artists.isEmpty {
            Section(header: TerminalLabel(text: "артисты")) {
                shelf {
                    ForEach(artists.prefix(12)) { artist in
                        AppLink(route: .artist(id: artist.id.value, name: artist.name)) {
                            ArtistView(artistID: artist.id.value, name: artist.name)
                        } label: { ArtistCard(artist: artist) }
                    }
                }
            }
        }

        if let tracks = result?.tracks?.results, !tracks.isEmpty {
            Section(header: TerminalLabel(text: "треки")) {
                TrackList(tracks: tracks)
            }
        }

        if let albums = result?.albums?.results, !albums.isEmpty {
            Section(header: TerminalLabel(text: "альбомы")) {
                shelf {
                    ForEach(albums.prefix(12)) { album in
                        AppLink(route: .album(album)) { AlbumView(album: album) } label: { AlbumCard(album: album) }
                    }
                }
            }
        }

        if let playlists = result?.playlists?.results, !playlists.isEmpty {
            Section(header: TerminalLabel(text: "плейлисты")) {
                ForEach(playlists.prefix(8)) { playlist in
                    AppLink(route: .playlist(playlist)) {
                        PlaylistView(playlist: playlist)
                    } label: {
                        Text(playlist.title)
                    }
                    .terminalRow()
                }
            }
        }
    }

    private func shelf<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) { content() }
                .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .terminalRow()
    }

    private func search(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let client = session.client, !text.isEmpty else {
            result = nil
            return
        }
        do {
            result = try await client.search(text)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func suggest(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let client = session.client, text.count >= 2 else {
            suggestions = []
            return
        }
        suggestions = (try? await client.searchSuggestions(text)) ?? []
    }

    private func remember(_ text: String) {
        recent = SearchHistory.adding(text, to: recent)
        SearchHistory.save(recent)
    }
}

/// Recent queries, newest first, kept on the phone only.
enum SearchHistory {
    private static let key = "searchHistory"
    private static let limit = 12

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ items: [String]) {
        UserDefaults.standard.set(items, forKey: key)
    }

    static func adding(_ text: String, to items: [String]) -> [String] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return items }
        let rest = items.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        return Array(([clean] + rest).prefix(limit))
    }
}
