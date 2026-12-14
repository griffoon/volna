#if os(macOS)
import AppKit
import CryptoKit
import SwiftUI

@MainActor
@Observable
final class MacUpdater {
    static let automaticKey = "automaticMacUpdates"
    private static let skippedKey = "skippedMacUpdate"
    private static let latest = URL(string: "https://api.github.com/repos/griffoon/volna/releases/latest")!
    private static let downloadPrefix = "https://github.com/griffoon/volna/releases/download/"

    struct Release: Decodable, Sendable {
        struct Asset: Decodable, Sendable {
            let name: String
            let size: Int64
            let digest: String?
            let browser_download_url: URL

            func validate(file: URL) throws {
                guard let sizeOnDisk = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      Int64(sizeOnDisk) == size,
                      let digest, digest.hasPrefix("sha256:") else { throw UpdateError.invalidDownload }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                var hash = SHA256()
                while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try Task.checkCancellation()
                    hash.update(data: chunk)
                }
                let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == digest.dropFirst("sha256:".count).lowercased() else {
                    throw UpdateError.invalidDownload
                }
            }
        }

        let tag_name: String
        let assets: [Asset]

        var version: String { String(tag_name.drop(while: { $0 == "v" || $0 == "V" })) }
    }

    private enum UpdateError: LocalizedError {
        case invalidDownload, missingInstaller, http

        var errorDescription: String? {
            switch self {
            case .invalidDownload: "Размер или контрольная сумма образа не совпали."
            case .missingInstaller: "В релизе пока нет установочного образа macOS."
            case .http: "GitHub не ответил на запрос обновления."
            }
        }
    }

    private(set) var offer: Release?
    private(set) var checking = false
    private(set) var downloading = false
    private(set) var checked = false
    private(set) var message: String?
    private(set) var showBanner = false

    func runAutomaticChecks() async {
        do {
            try await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                await check()
                try await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        } catch {}
    }

    func check(manual: Bool = false) async {
        guard !checking, !downloading, !MacWhatsNewView.version.isEmpty else { return }
        checking = true
        defer { checking = false }

        var request = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Volna/\(MacWhatsNewView.version)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.http }
            let release = try JSONDecoder().decode(Release.self, from: data)
            try Task.checkCancellation()
            if release.version.compare(MacWhatsNewView.version, options: .numeric) == .orderedDescending {
                guard Self.installer(for: release) != nil else { throw UpdateError.missingInstaller }
                let changed = offer?.tag_name != release.tag_name
                offer = release
                showBanner = manual || UserDefaults.standard.string(forKey: Self.skippedKey) != release.tag_name
                if changed || manual { message = nil }
            } else {
                offer = nil
                showBanner = false
                message = nil
            }
            checked = true
        } catch {
            if manual, !Task.isCancelled { message = error.localizedDescription }
        }
    }

    func dismissOffer() {
        if let offer { UserDefaults.standard.set(offer.tag_name, forKey: Self.skippedKey) }
        showBanner = false
    }

    func downloadInstaller() async {
        guard !downloading, let offer, let asset = Self.installer(for: offer) else { return }
        downloading = true
        message = nil
        defer { downloading = false }

        do {
            let (file, response) = try await URLSession.shared.download(
                for: URLRequest(url: asset.browser_download_url, timeoutInterval: 45)
            )
            defer { try? FileManager.default.removeItem(at: file) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.http }
            try await Task.detached(priority: .utility) { try asset.validate(file: file) }.value
            try Task.checkCancellation()
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            let image = dir.appending(path: asset.name)
            try FileManager.default.moveItem(at: file, to: image)
            guard NSWorkspace.shared.open(image) else { throw UpdateError.invalidDownload }
            message = "Образ открыт. Закройте «Волну» и замените приложение в папке «Программы»."
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private static func installer(for release: Release) -> Release.Asset? {
        release.assets.first {
            $0.name == "Volna-macOS-arm64.dmg" && $0.size > 0 &&
            $0.browser_download_url.absoluteString == "\(downloadPrefix)\(release.tag_name)/\($0.name)"
        }
    }
}
#endif
