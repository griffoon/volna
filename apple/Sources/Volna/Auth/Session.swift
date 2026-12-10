import Foundation
import Observation

/// Logged-in state shared across the app.
@MainActor
@Observable
final class Session {
    private(set) var client: YMClient?
    private(set) var uid: String?
    private(set) var displayName: String?
    private(set) var hasPlus = false
    private(set) var likedRefs: Set<String> = []
    var lastError: String?

    var isLoggedIn: Bool { client != nil }

    /// Lets the player tell My Wave about likes and dislikes.
    var onLike: ((Track, Bool) -> Void)?
    var onDislike: ((Track) -> Void)?

    init() {
        if let token = TokenStore.load() {
            client = YMClient(token: token)
        }
    }

    func login(token: String) async {
        TokenStore.save(token)
        client = YMClient(token: token)
        await refreshAccount()
    }

    func logout() {
        TokenStore.clear()
        client = nil
        uid = nil
        displayName = nil
        likedRefs = []
        likedAlbums = []
        likedTrackCache = []
    }

    func refreshAccount() async {
        guard let client else { return }
        do {
            let status = try await client.accountStatus()
            uid = status.account.uid?.value
            displayName = status.account.displayName ?? status.account.login
            hasPlus = status.plus?.hasPlus ?? false
            if let uid {
                let likes = try await client.likedTracks(uid: uid)
                likedRefs = Set(likes.map(\.id.value))
            }
        } catch YMError.unauthorized {
            logout()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private(set) var likedAlbums: Set<String> = []
    private(set) var pins: [Pin] = []
    private(set) var presaves: [Album] = []

    func loadPresaves() async {
        guard let client, let uid, let list = try? await client.presaves(uid: uid) else { return }
        presaves = list
    }

    func isPresaved(_ album: Album) -> Bool { presaves.contains { $0.id == album.id } }

    func togglePresave(_ album: Album) async {
        guard let client, let uid else { return }
        let on = !isPresaved(album)
        do {
            try await client.setPresave(on, albumID: album.id.value, uid: uid)
            await loadPresaves()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func loadPins() async {
        guard let client, let list = try? await client.pins() else { return }
        pins = list
    }

    func isPinned(_ target: YMClient.PinTarget) -> Bool {
        pins.contains { $0.id == target.key }
    }

    func togglePin(_ target: YMClient.PinTarget) async {
        guard let client else { return }
        let pin = !isPinned(target)
        do {
            try await client.setPinned(pin, target)
            await loadPins()
        } catch {
            lastError = error.localizedDescription
        }
    }
    /// Full liked tracks in order, kept for the session so "Мне нравится" opens instantly.
    var likedTrackCache: [Track] = []

    func loadLikedAlbums() async {
        guard let client, let uid else { return }
        if let ids = try? await client.likedAlbumIDs(uid: uid) { likedAlbums = Set(ids) }
    }

    func isLiked(album: Album) -> Bool { likedAlbums.contains(album.id.value) }

    private(set) var likedPlaylists: Set<String> = []

    func loadLikedPlaylists() async {
        guard let client, let uid else { return }
        if let ids = try? await client.likedPlaylistIDs(uid: uid) { likedPlaylists = Set(ids) }
    }

    func isLiked(playlist: Playlist) -> Bool { likedPlaylists.contains(playlist.id) }

    func toggleLike(playlist: Playlist) async {
        guard let client, let uid else { return }
        let id = playlist.id
        let liked = !likedPlaylists.contains(id)
        if liked { likedPlaylists.insert(id) } else { likedPlaylists.remove(id) }
        do {
            try await client.setPlaylistLike(liked, playlistID: id, uid: uid)
        } catch {
            if liked { likedPlaylists.remove(id) } else { likedPlaylists.insert(id) }
            lastError = error.localizedDescription
        }
    }

    private(set) var likedArtists: Set<String> = []

    func loadLikedArtists() async {
        guard let client, let uid else { return }
        if let ids = try? await client.likedArtistIDs(uid: uid) { likedArtists = Set(ids) }
    }

    func isLiked(artistID: String) -> Bool { likedArtists.contains(artistID) }

    func toggleLike(artistID id: String) async {
        guard let client, let uid else { return }
        let liked = !likedArtists.contains(id)
        if liked { likedArtists.insert(id) } else { likedArtists.remove(id) }
        do {
            try await client.setArtistLike(liked, artistID: id, uid: uid)
        } catch {
            if liked { likedArtists.remove(id) } else { likedArtists.insert(id) }
            lastError = error.localizedDescription
        }
    }

    func toggleLike(album: Album) async {
        guard let client, let uid else { return }
        let id = album.id.value
        let liked = !likedAlbums.contains(id)
        if liked { likedAlbums.insert(id) } else { likedAlbums.remove(id) }
        do {
            try await client.setAlbumLike(liked, albumID: id, uid: uid)
        } catch {
            if liked { likedAlbums.remove(id) } else { likedAlbums.insert(id) }
            lastError = error.localizedDescription
        }
    }

    /// Most recently disliked track, shown briefly in a toast with an Undo action.
    private(set) var lastDisliked: Track?
    private var dislikeToastTask: Task<Void, Never>?

    /// "Не рекомендовать": hides the track from recommendations and skips it.
    func dislike(_ track: Track) async {
        guard let client, let uid else { return }
        if isLiked(track) { await toggleLike(track) }
        let ref = track.albumID.map { "\(track.id.value):\($0.value)" } ?? track.id.value
        do {
            try await client.setDislike(true, trackRef: ref, uid: uid)
            onDislike?(track)
            lastDisliked = track
            dislikeToastTask?.cancel()
            dislikeToastTask = Task {
                try? await Task.sleep(for: .seconds(3.5))
                if !Task.isCancelled, lastDisliked?.id == track.id {
                    lastDisliked = nil
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Reverts a recent dislike from the Undo toast.
    func undoDislike(_ track: Track) async {
        guard let client, let uid else { return }
        dislikeToastTask?.cancel()
        if lastDisliked?.id == track.id { lastDisliked = nil }
        let ref = track.albumID.map { "\(track.id.value):\($0.value)" } ?? track.id.value
        do {
            try await client.setDislike(false, trackRef: ref, uid: uid)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func isLiked(_ track: Track) -> Bool {
        likedRefs.contains(track.id.value)
    }

    func toggleLike(_ track: Track) async {
        guard let client, let uid else { return }
        let liked = !isLiked(track)
        if liked { likedRefs.insert(track.id.value) } else { likedRefs.remove(track.id.value) }
        let ref = track.albumID.map { "\(track.id.value):\($0.value)" } ?? track.id.value
        do {
            try await client.setLike(liked, trackRef: ref, uid: uid)
            onLike?(track, liked)
        } catch {
            if liked { likedRefs.remove(track.id.value) } else { likedRefs.insert(track.id.value) }
            lastError = error.localizedDescription
        }
    }
}
