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

    func stream(for trackID: String) async throws -> StreamSource? {
        guard let url = await replacement(for: trackID) else { return nil }
        if !url.pathExtension.isEmpty {
            return StreamSource(url: url, codec: url.pathExtension, kbps: nil, isReplacement: true)
        }

        // GitHub serves extensionless tracks as application/octet-stream. Give
        // AVFoundation a local URL with the extension detected from the bytes.
        let cache = FileManager.default.temporaryDirectory.appending(path: "fckcensor", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let (file, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 15))
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try Task.checkCancellation()
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let header = Array(try handle.read(upToCount: 12) ?? Data())
        let codec: String
        if header.starts(with: "ID3".utf8) ||
            (header.count >= 2 && header[0] == 0xff && header[1] & 0xe6 == 0xe2) {
            codec = "mp3"
        } else if header.starts(with: "fLaC".utf8) {
            codec = "flac"
        } else if header.count >= 8 && header[4..<8].elementsEqual("ftyp".utf8) {
            codec = "m4a"
        } else {
            return nil
        }
        let local = cache.appending(path: UUID().uuidString).appendingPathExtension(codec)
        try FileManager.default.moveItem(at: file, to: local)
        return StreamSource(url: local, codec: codec, kbps: nil, isReplacement: true)
    }
}
#endif
