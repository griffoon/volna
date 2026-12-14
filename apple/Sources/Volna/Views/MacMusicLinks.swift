#if os(macOS)
import AppKit
import Foundation

enum MacMusicLink: Equatable {
    case home
    case track(String, album: String?)
    case album(String)
    case artist(String)
    case playlist(owner: String, kind: String)
    case playlistUUID(String)
    case genre(String)

    init?(url: URL) {
        guard url.scheme?.lowercased() == "https",
              url.host()?.lowercased() == "music.yandex.ru",
              url.port == nil || url.port == 443,
              url.user() == nil, url.password() == nil,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment == nil
        else { return nil }

        func numeric(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
        }

        func identifier(_ value: String) -> Bool {
            !value.isEmpty && value != "." && value != ".." && value.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || $0 == 45 || $0 == 46 || $0 == 95
            }
        }

        switch url.pathComponents.filter({ $0 != "/" }) {
        case []: self = .home
        case let path where path.count == 2:
            let id = path[1]
            switch path[0] {
            case "track" where numeric(id): self = .track(id, album: nil)
            case "album" where numeric(id): self = .album(id)
            case "artist" where numeric(id): self = .artist(id)
            case "playlists" where identifier(id): self = .playlistUUID(id)
            case "genre" where identifier(id): self = .genre(id)
            default: return nil
            }
        case let path where path.count == 4:
            if path[0] == "album", path[2] == "track", numeric(path[1]), numeric(path[3]) {
                self = .track(path[3], album: path[1])
            } else if path[0] == "users", path[2] == "playlists", identifier(path[1]), identifier(path[3]) {
                self = numeric(path[3]) ? .playlist(owner: path[1], kind: path[3]) : .playlistUUID(path[3])
            } else {
                return nil
            }
        default: return nil
        }
    }
}

@MainActor
enum MacWebLinkHandler {
    private static let workspace = NSWorkspace.shared
    private static let browserKey = "previousWebBrowser."

    static func openInBrowser(_ url: URL) async throws {
        let scheme = url.scheme?.lowercased() ?? "https"
        let current = defaultApp(for: scheme)
        guard let browser = isVolna(current) ? fallback(for: scheme) : current ?? fallback(for: scheme)
        else { throw LinkHandlerError.noBrowser }
        // Opening explicitly with the browser avoids sending the URL back to Volna.
        _ = try await workspace.open([url], withApplicationAt: browser, configuration: .init())
    }

    private static func fallback(for scheme: String) -> URL? {
        if let id = UserDefaults.standard.string(forKey: browserKey + scheme),
           let browser = workspace.urlForApplication(withBundleIdentifier: id), !isVolna(browser) {
            return browser
        }
        return workspace.urlsForApplications(toOpen: probe(for: scheme)).first { !isVolna($0) }
    }

    private static func defaultApp(for scheme: String) -> URL? {
        workspace.urlForApplication(toOpen: probe(for: scheme))
    }

    private static func probe(for scheme: String) -> URL {
        URL(string: "\(scheme)://example.com/")!
    }

    private static func isVolna(_ url: URL?) -> Bool {
        guard let url, let id = Bundle.main.bundleIdentifier else { return false }
        return Bundle(url: url)?.bundleIdentifier == id
    }

    private enum LinkHandlerError: LocalizedError {
        case noBrowser

        var errorDescription: String? { "Не найден браузер для открытия ссылки." }
    }
}

#endif
