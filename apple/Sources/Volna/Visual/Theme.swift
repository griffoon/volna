import Observation
import simd
import SwiftUI

/// Cover art decoded into a plain 8-bit RGBA buffer, shared by the visualizer and the accent picker.
enum CoverPixels {
    struct Image: Sendable {
        let bytes: [UInt8]
        let width: Int
        let height: Int
    }

    private static let cache = Cache()

    static func load(_ uri: String?, side: Int = 256) async -> Image? {
        guard let uri, let url = CoverURL.make(uri, size: 400) else { return nil }
        if let hit = await cache.get(uri) { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let cg = PlatformImage(data: data)?.platformCGImage
        else { return nil }
        let image = await Task.detached(priority: .userInitiated) { decode(cg, side: side) }.value
        if let image { await cache.put(uri, image) }
        return image
    }

    private static func decode(_ cg: CGImage, side: Int) -> Image? {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? Image(bytes: bytes, width: side, height: side) : nil
    }

    private actor Cache {
        private var items: [(String, Image)] = []
        private static let limit = 6

        func get(_ key: String) -> Image? { items.first { $0.0 == key }?.1 }

        func put(_ key: String, _ image: Image) {
            items.removeAll { $0.0 == key }
            items.append((key, image))
            if items.count > Self.limit { items.removeFirst() }
        }
    }
}

/// App accent: the acid default, or the most characterful colour of the playing cover.
@MainActor
@Observable
final class Theme {
    static let shared = Theme()
    nonisolated static let defaultAccent = SIMD3<Float>(0.776, 1.0, 0.239)
    nonisolated static let coverAccentKey = "coverAccent"

    private(set) var accentRGB = Theme.defaultAccent

    var accent: Color {
        Color(red: Double(accentRGB.x), green: Double(accentRGB.y), blue: Double(accentRGB.z))
    }

    static var followsCover: Bool {
        UserDefaults.standard.object(forKey: coverAccentKey) as? Bool ?? true
    }

    /// Three colours for the smoke visualizer: core, glow and shadow. Always from the cover,
    /// independent of the accent toggle, so the cloud matches the art like in Yandex.
    private(set) var smokePalette: [SIMD3<Float>] = Theme.defaultSmoke

    nonisolated static let defaultSmoke = smokeFallback(accent: defaultAccent)

    /// Core, glow and shadow derived from the app accent when artwork has no usable palette.
    nonisolated private static func smokeFallback(accent: SIMD3<Float>) -> [SIMD3<Float>] {
        [accent * 0.78 + SIMD3<Float>(repeating: 0.22), accent, accent * 0.28]
    }

    func update(coverURI: String?) async {
        let pixels = await CoverPixels.load(coverURI)
        guard !Task.isCancelled else { return }
        let colors = pixels.flatMap(Self.coverColors)
        let target = Self.followsCover ? colors?.accent ?? Self.defaultAccent : Self.defaultAccent
        withAnimation(.easeInOut(duration: 0.6)) {
            accentRGB = target
            smokePalette = colors?.palette ?? Self.smokeFallback(accent: target)
        }
    }

    /// Weight the area of each hue by absolute chroma. Muted artwork keeps its tint,
    /// and a few bright pixels cannot recolour the whole background.
    nonisolated static func coverColors(_ image: CoverPixels.Image) -> (accent: SIMD3<Float>, palette: [SIMD3<Float>])? {
        let count = 24
        var weights = [Float](repeating: 0, count: count)
        var sums = [SIMD3<Float>](repeating: .zero, count: count)
        let step = max(1, image.width / 64)
        var sampled: Float = 0
        for y in stride(from: 0, to: image.height, by: step) {
            for x in stride(from: 0, to: image.width, by: step) {
                sampled += 1
                let i = (y * image.width + x) * 4
                let rgb = SIMD3<Float>(Float(image.bytes[i]), Float(image.bytes[i+1]), Float(image.bytes[i+2])) / 255
                let value = rgb.max()
                let chroma = value - rgb.min()
                guard value > 0.12, chroma > 0.033 else { continue }
                let hue: Float
                if value == rgb.x { hue = (rgb.y - rgb.z) / chroma }
                else if value == rgb.y { hue = 2 + (rgb.z - rgb.x) / chroma }
                else { hue = 4 + (rgb.x - rgb.y) / chroma }
                let bin = (Int((hue * Float(count) / 6).rounded()) + count) % count
                let weight = chroma * (0.5 + 0.5 * value)
                weights[bin] += weight
                sums[bin] += rgb * weight
            }
        }
        // Merge neighbours around each candidate, including reds across the hue seam.
        let groups = weights.indices.map { i -> (weight: Float, rgb: SIMD3<Float>) in
            let left = (i + count - 1) % count
            let right = (i + 1) % count
            let weight = weights[left] + weights[i] + weights[right]
            return (weight, (sums[left] + sums[i] + sums[right]) / max(weight, 0.0001))
        }
        let ranked = groups.indices.sorted { groups[$0].weight > groups[$1].weight }
        guard let best = ranked.first, groups[best].weight > sampled * 0.008 else { return nil }
        let primary = groups[best].rgb
        let secondary = ranked.first {
            let distance = abs($0 - best)
            return min(distance, count - distance) >= 3 && groups[$0].weight > groups[best].weight * 0.28
        }.map { groups[$0].rgb } ?? primary
        let tint = primary / primary.max()
        // Preserve the primary in the exposed halo. The core is often behind the artwork.
        let highlight = secondary / secondary.max()
        let core = highlight * 0.82 + SIMD3<Float>(repeating: 0.18)
        let shadow = tint * 0.34 + highlight * 0.12
        let brightness = simd_dot(tint, SIMD3<Float>(0.213, 0.715, 0.072))
        let lift = max(0, (0.58 - brightness) / max(0.01, 1 - brightness))
        let accent = tint * (1 - lift) + SIMD3<Float>(repeating: lift)
        return (accent, [core, tint * 0.92, shadow])
    }
}
