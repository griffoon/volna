#if os(macOS)
import Foundation

/// The public FckCensorData index maps Yandex track IDs to replacement audio URLs.
actor FckCensor {
    static let shared = FckCensor()
    static let preferenceKey = "fckCensorEnabled"

    private struct Index: Decodable {
        let tracks: [String: URL]
    }

    private static let endpoint = URL(string: "https://raw.githubusercontent.com/Hazzz895/FckCensorData/refs/heads/main/list.json")!
    private var tracks: [String: URL] = [:]
    private var refreshAfter = Date.distantPast
    private var refresh: Task<Index?, Never>?

    func replacement(for trackID: String) async -> URL? {
        if Date() >= refreshAfter {
            if refresh == nil {
                refresh = Task {
                    let request = URLRequest(url: Self.endpoint, timeoutInterval: 5)
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                    return try? JSONDecoder().decode(Index.self, from: data)
                }
            }
            if let index = await refresh?.value {
                tracks = index.tracks
                refreshAfter = Date().addingTimeInterval(3600)
            } else {
                refreshAfter = Date().addingTimeInterval(60)
            }
            refresh = nil
        }
        let id = trackID.split(separator: ":").first.map(String.init) ?? trackID
        guard let url = tracks[id], url.scheme == "https", url.host() != nil,
              url.user() == nil, url.password() == nil else { return nil }
        return url
    }
}
#endif
