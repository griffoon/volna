#if os(macOS)
import AVFoundation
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

        // The index uses extensionless octet-stream URLs. Inspect only the signature,
        // then let AVPlayer buffer and seek using the original HTTPS URL.
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("bytes=0-11", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        defer { bytes.task.cancel() } // Some mirrors ignore Range and send the whole file.
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else { return nil }
        var header: [UInt8] = []
        for try await byte in bytes.prefix(12) { header.append(byte) }
        try Task.checkCancellation()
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
        return StreamSource(url: url, codec: codec, kbps: nil, isReplacement: true)
    }
}

extension StreamSource {
    func replacementItem() -> AVPlayerItem {
        let mime: String
        switch codec.lowercased() {
        case "mp3": mime = "audio/mpeg"
        case "flac": mime = "audio/flac"
        case "m4a": mime = "audio/mp4"
        default: return AVPlayerItem(url: url)
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: mime])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 4
        return item
    }
}
#endif
