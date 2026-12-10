import MetalKit
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The playing cover redrawn as ASCII that reacts to the music in one of four effects
/// (see `VisualizerEffect`); bass, mids and highs each drive a different part of it.
/// The shader is compiled on device from source because xtool builds have no Metal compiler.
struct CoverVisualizer {
    var coverURI: String?
    var ascii: Bool
    var isPlaying: Bool
    /// False pauses rendering entirely, e.g. when scrolled off screen.
    var active = true
    var accent: SIMD3<Float>
    var effect: VisualizerEffect = .smoke
    var palette: [SIMD3<Float>] = Theme.defaultSmoke

    func makeCoordinator() -> VisualizerRenderer { VisualizerRenderer() }

    private func configure(_ view: MTKView, coordinator: VisualizerRenderer) {
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = coordinator
    }

    private func sync(_ view: MTKView, coordinator renderer: VisualizerRenderer) {
        renderer.ascii = ascii
        renderer.isPlaying = isPlaying
        renderer.accent = accent
        renderer.effect = effect
        renderer.palette = palette
        renderer.setCover(coverURI)
        view.isPaused = !active
    }
}

#if os(iOS)
extension CoverVisualizer: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.isOpaque = true
        view.backgroundColor = .black
        configure(view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        sync(view, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ view: MTKView, coordinator: VisualizerRenderer) {
        view.isPaused = true
        view.delegate = nil
    }
}
#elseif os(macOS)
extension CoverVisualizer: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        configure(view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        sync(view, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ view: MTKView, coordinator: VisualizerRenderer) {
        view.isPaused = true
        view.delegate = nil
    }
}
#endif

/// Last renderer failure, shown on screen so it can be reported from a screenshot.
@MainActor
@Observable
final class TunnelDiagnostics {
    static let shared = TunnelDiagnostics()
    var message: String?

    nonisolated static func report(_ message: String) {
        Task { @MainActor in
            if shared.message == nil { shared.message = message }
        }
    }
}

final class VisualizerRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms {
        var resolution: SIMD2<Float>
        var grid: SIMD2<Float>
        var glyphCount: Float
        var ascii: Float
        var time: Float
        var bass: Float
        var mid: Float
        var high: Float
        var kick: Float
        var flash: Float
        var midHit: Float
        var highHit: Float
        var hasCover: Float
        var effect: Float
        var beatPhase: Float
        var pad0: Float = 0
        var pad1: Float = 0
        var pad2: Float = 0
        var accent: SIMD4<Float>
        var core: SIMD4<Float>
        var glow: SIMD4<Float>
        var shade: SIMD4<Float>
    }

    /// Binary glyph ramp, darkest first.
    private static let glyphs = [" ", ".", "0", "1"]
    /// Cell size in points; rows are 1.75× taller than wide, like terminal text.
    private static let cell: Float = 6

    let device = MTLCreateSystemDefaultDevice()
    var ascii = true
    var isPlaying = false
    var accent = Theme.defaultAccent
    var effect: VisualizerEffect = .smoke
    var palette: [SIMD3<Float>] = Theme.defaultSmoke

    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var atlas: MTLTexture?
    private var cover: MTLTexture?
    private var sampler: MTLSamplerState?
    private var coverURI: String?
    private var coverTask: Task<Void, Never>?

    // Audio state, smoothed per frame.
    private var time: Float = 0
    private var bass: Float = 0, mid: Float = 0, high: Float = 0
    private var midAverage: Float = 0, highAverage: Float = 0
    private var midHit: Float = 0, highHit: Float = 0
    private var kick: Float = 0, flash: Float = 0
    private var lastBeat: UInt64 = 0
    /// 0 on each beat, then sweeps past 1; drives the scanner beam.
    private var beatPhase: Float = 1.3
    private var lastFrame = CACurrentMediaTime()

    override init() {
        super.init()
        guard let device else {
            TunnelDiagnostics.report("no Metal device")
            return
        }
        queue = device.makeCommandQueue()
        do {
            let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "visVertex")
            desc.fragmentFunction = library.makeFunction(name: "visFragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            TunnelDiagnostics.report("shader: \(error.localizedDescription)")
        }
        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.sAddressMode = .mirrorRepeat
        samplerDesc.tAddressMode = .mirrorRepeat
        sampler = device.makeSamplerState(descriptor: samplerDesc)
        atlas = makeAtlas(device: device)
    }

    func setCover(_ uri: String?) {
        guard uri != coverURI else { return }
        coverURI = uri
        coverTask?.cancel()
        guard let device else { return }
        coverTask = Task { [weak self] in
            guard let image = await CoverPixels.load(uri), !Task.isCancelled else { return }
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width,
                                                                height: image.height, mipmapped: false)
            desc.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: desc) else { return }
            image.bytes.withUnsafeBytes { raw in
                texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0,
                                withBytes: raw.baseAddress!, bytesPerRow: image.width * 4)
            }
            await MainActor.run {
                guard let self, self.coverURI == uri else { return }
                self.cover = texture
                self.flash = 1
            }
        }
    }

    /// Glyph strip in a plain 8-bit RGBA bitmap copied straight into a texture.
    private func makeAtlas(device: MTLDevice) -> MTLTexture? {
        let cellW = 32, cellH = 56
        let width = cellW * Self.glyphs.count, height = cellH
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(PlatformColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let font = PlatformFont.monospacedSystemFont(ofSize: CGFloat(cellH) * 0.72, weight: .bold)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: PlatformColor.white, .paragraphStyle: style]
            #if os(iOS)
            UIGraphicsPushContext(ctx)
            let lineHeight = font.lineHeight
            for (i, glyph) in Self.glyphs.enumerated() {
                let rect = CGRect(x: CGFloat(i * cellW), y: (CGFloat(cellH) - lineHeight) / 2,
                                  width: CGFloat(cellW), height: lineHeight)
                glyph.draw(in: rect, withAttributes: attrs)
            }
            UIGraphicsPopContext()
            #elseif os(macOS)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let lineHeight = ceil(font.ascender - font.descender + font.leading)
            for (i, glyph) in Self.glyphs.enumerated() {
                let rect = CGRect(x: CGFloat(i * cellW), y: (CGFloat(cellH) - lineHeight) / 2,
                                  width: CGFloat(cellW), height: lineHeight)
                (glyph as NSString).draw(in: rect, withAttributes: attrs)
            }
            NSGraphicsContext.restoreGraphicsState()
            #endif
            return true
        }
        guard drawn else {
            TunnelDiagnostics.report("atlas: CGContext failed")
            return nil
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: bytesPerRow)
        return texture
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let queue, let pipeline, let atlas,
              let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let buffer = queue.makeCommandBuffer()
        else { return }

        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastFrame, 0.05))
        lastFrame = now
        updateAudio(dt: dt)

        let w = Float(view.drawableSize.width), h = Float(view.drawableSize.height)
        #if os(iOS)
        let scale = Float(view.contentScaleFactor)
        #elseif os(macOS)
        let scale = Float(view.window?.backingScaleFactor ?? 2.0)
        #endif
        let cols = max(8, (w / (Self.cell * scale)).rounded())
        let rows = max(8, (h / (Self.cell * 1.75 * scale)).rounded())

        if let enc = buffer.makeRenderCommandEncoder(descriptor: pass) {
            var u = Uniforms(
                resolution: [w, h], grid: [cols, rows], glyphCount: Float(Self.glyphs.count),
                ascii: ascii ? 1 : 0, time: time, bass: bass, mid: mid, high: high, kick: kick, flash: flash,
                midHit: midHit, highHit: highHit, hasCover: cover == nil ? 0 : 1,
                effect: Float(effect.rawValue), beatPhase: beatPhase,
                accent: SIMD4(accent, 1),
                core: SIMD4(palette[safe: 0] ?? accent, 1),
                glow: SIMD4(palette[safe: 1] ?? accent, 1),
                shade: SIMD4(palette[safe: 2] ?? accent, 1)
            )
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setFragmentTexture(cover ?? atlas, index: 0)
            enc.setFragmentTexture(atlas, index: 1)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        buffer.addCompletedHandler { done in
            if let error = done.error { TunnelDiagnostics.report("gpu: \(error.localizedDescription)") }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    /// Splits the analyzer's six bands into bass / mids / highs, each with a level and a "hit"
    /// (how far it jumps above its own recent average), so steady pads and sharp hits look different.
    private func updateAudio(dt: Float) {
        // Silky smoothing so ambient visualizers breathe organically instead of twitching.
        let levels = AudioAnalyzer.shared.snapshot()
        let live = isPlaying && Date().timeIntervalSince(levels.updated) < 0.5
        bass += ((live ? levels.bass : 0) - bass) * min(1, dt * 5.5)
        mid += ((live ? levels.mid : 0) - mid) * min(1, dt * 4.0)
        high += ((live ? levels.high : 0) - high) * min(1, dt * 6.5)
        midHit += ((live ? levels.midHit : 0) - midHit) * min(1, dt * 4.5)
        highHit += ((live ? levels.highHit : 0) - highHit) * min(1, dt * 5.5)

        if live, levels.beat != lastBeat {
            flash = max(flash, 0.35 + 0.3 * levels.kickStrength)
            beatPhase = Float(min(levels.kickAge, 0.1)) * 2.1
        }
        beatPhase = min(1.3, beatPhase + dt * 2.1)
        lastBeat = levels.beat
        let attack = live && levels.kickAge.isFinite ? Float(exp(-levels.kickAge * 5)) * (0.4 + 0.4 * levels.kickStrength) : 0
        kick += (max(attack, kick * exp(-dt * 4.0)) - kick) * min(1, dt * 8.0)
        flash *= exp(-dt * 5.0)
        time += dt * (isPlaying ? 0.42 + bass * 0.38 : 0.14)
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; };

    vertex VOut visVertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
        VOut o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    struct U {
        float2 res; float2 grid;
        float n; float ascii; float time; float bass;
        float mid; float high; float kick; float flash;
        float midHit; float highHit; float hasCover; float effect;
        float beatPhase; float pad0; float pad1; float pad2;
        float4 accent; float4 core; float4 glow; float4 shade;
    };

    float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }

    // Square cover filling the screen height, centred.
    float2 coverUV(float2 cuv, float2 res) { return (cuv - 0.5) * float2(res.x / res.y, 1.0) + 0.5; }

    float coverL(texture2d<float> cover, sampler smp, float2 cuv, float2 res, float hasCover, float t) {
        if (hasCover < 0.5) {
            float r = length((cuv - 0.5) * float2(res.x / res.y, 1.0));
            return 0.3 * (0.5 + 0.5 * sin(r * 20.0 - t * 2.0));
        }
        return luma(cover.sample(smp, coverUV(cuv, res)).rgb);
    }

    float noise2(float2 p) {
        float2 i = floor(p), f = fract(p);
        float2 w = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash21(i), hash21(i + float2(1, 0)), w.x),
                   mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), w.x), w.y);
    }

    float fbm(float2 p) {
        float v = 0.0, a = 0.5;
        for (int i = 0; i < 5; i++) {
            v += a * noise2(p);
            p = float2x2(1.6, 1.2, -1.2, 1.6) * p;
            a *= 0.5;
        }
        return v;
    }

    // Smoke (centered silky nebula): concentrated in the center, smooth multi-color cover palette.
    float4 smoke(float2 uv, constant U& u) {
        float2 p = (uv - 0.5) * float2(u.res.x / u.res.y, 1.0);
        float t = u.time * 0.24;
        float2 q = float2(fbm(p * 2.0 + float2(t, -t * 0.65)),
                          fbm(p * 2.0 + float2(-t * 0.7 + 4.2, t * 0.55 + 1.9)));
        float2 r = float2(fbm(p * 1.8 + 1.6 * q + float2(1.7, 9.2) + t * 0.4),
                          fbm(p * 1.8 + 1.6 * q + float2(8.3, 2.8) - t * 0.35));
        float f = fbm(p * 1.6 + 1.8 * r);

        // Tightly concentrated in the center with soft breathing on bass
        float pulse = 1.0 + 0.14 * u.bass + 0.08 * u.kick;
        float dist = length(p + (q - 0.5) * 0.22) / pulse;
        float centerMask = smoothstep(0.58, 0.04, dist);
        float coreHalo = exp(-dist * 4.2);

        float ang = atan2(p.y, p.x);
        float rays = pow(0.5 + 0.5 * sin(ang * 4.0 + t * 0.5 + f * 1.6), 3.0) * 0.16 * centerMask;

        float3 col = mix(u.shade.rgb, u.glow.rgb, smoothstep(0.22, 0.72, f));
        col = mix(col, u.core.rgb, smoothstep(0.42, 0.92, coreHalo + f * 0.3));
        float3 outc = col * (centerMask * (0.45 + 0.65 * f) + coreHalo * 0.55 + rays);
        return float4(outc, 1.0);
    }

    // Aurora: flowing silky curtains of light in the cover palette.
    float4 aurora(float2 uv, constant U& u) {
        float2 p = (uv - 0.5) * float2(u.res.x / u.res.y, 1.0);
        float t = u.time * 0.28;
        float3 acc = float3(0.0);
        for (int i = 0; i < 3; i++) {
            float fi = float(i);
            float wave = sin(p.x * (2.0 + fi * 0.8) + t * (0.6 + fi * 0.2) + fbm(p * 1.6 + t * 0.22 + fi) * 2.1) * 0.22;
            float d = abs(p.y - wave + (fi - 1.0) * 0.14);
            float band = exp(-d * (6.8 - u.bass * 1.5)) * (0.55 + 0.35 * u.mid + 0.2 * u.kick);
            float3 c = (i == 0) ? u.core.rgb : ((i == 1) ? u.glow.rgb : u.shade.rgb);
            acc += c * band * 0.72;
        }
        float vig = smoothstep(1.25, 0.15, length(p));
        return float4(acc * vig, 1.0);
    }

    // Orb (Pulse): glowing organic wave sphere in the center, gently rippling on beats.
    float4 orb(float2 uv, constant U& u) {
        float2 p = (uv - 0.5) * float2(u.res.x / u.res.y, 1.0);
        float t = u.time * 0.48;
        float ang = atan2(p.y, p.x);
        float wobble = sin(ang * 3.0 + t) * 0.038 + cos(ang * 5.0 - t * 1.1) * 0.024 + sin(ang * 2.0 - t * 0.6) * 0.028;
        float radius = 0.24 + 0.07 * u.bass + 0.05 * u.kick + wobble * (1.0 + u.mid * 0.9);
        float d = length(p);
        float coreMask = smoothstep(radius + 0.16, radius - 0.06, d);
        float ring = exp(-abs(d - radius) * (15.0 - u.bass * 2.5));
        float glow = exp(-d * 3.0);
        float f = fbm(p * 2.6 + float2(t * 0.28, -t * 0.2));
        float3 col = mix(u.shade.rgb, u.glow.rgb, smoothstep(0.2, 0.8, f));
        col = mix(col, u.core.rgb, coreMask * 0.85);
        float3 outc = col * (glow * 0.65 + coreMask * 0.55) + u.core.rgb * ring * (0.55 + u.kick * 0.45);
        return float4(outc, 1.0);
    }

    // Lava: 4 smooth liquid metaballs drifting and merging in cover colors.
    float4 lava(float2 uv, constant U& u) {
        float2 p = (uv - 0.5) * float2(u.res.x / u.res.y, 1.0);
        float t = u.time * 0.42;
        float2 c0 = float2(sin(t * 0.9) * 0.22, cos(t * 0.7) * 0.16);
        float2 c1 = float2(cos(t * 0.75 + 2.0) * 0.24, sin(t * 0.85 + 1.1) * 0.18);
        float2 c2 = float2(sin(t * 0.6 + 4.1) * 0.18, cos(t * 0.95 + 2.5) * 0.20);
        float2 c3 = float2(cos(t * 0.5 + 5.2) * 0.14, sin(t * 0.65 + 3.7) * 0.12);
        float b = 0.032 * (1.0 + 0.25 * u.bass + 0.15 * u.kick);
        float m0 = b / (dot(p - c0, p - c0) + 0.025);
        float m1 = b / (dot(p - c1, p - c1) + 0.028);
        float m2 = b / (dot(p - c2, p - c2) + 0.030);
        float m3 = b / (dot(p - c3, p - c3) + 0.026);
        float sum = m0 + m1 + m2 + m3;
        float3 col = (u.core.rgb * m0 + u.glow.rgb * m1 + u.shade.rgb * m2 + u.accent.rgb * m3) / max(sum, 0.001);
        float edge = smoothstep(0.65, 1.85, sum);
        float softGlow = clamp(sum * 0.32, 0.0, 0.65);
        float vig = smoothstep(0.95, 0.25, length(p));
        return float4(col * (edge * 0.85 + softGlow) * vig, 1.0);
    }

    // Cosmos: soft concentric neon ripples and starry mist expanding from center.
    float4 cosmos(float2 uv, constant U& u) {
        float2 p = (uv - 0.5) * float2(u.res.x / u.res.y, 1.0);
        float t = u.time * 0.45;
        float d = length(p);
        float f = fbm(p * 3.0 + float2(t * 0.2, -t * 0.15));
        float wave = sin(d * 18.0 - t * 2.6 + f * 2.5);
        float rings = pow(0.5 + 0.5 * wave, 4.0) * exp(-d * 2.4) * (0.65 + 0.45 * u.bass + 0.3 * u.kick);
        float mist = exp(-d * 2.8) * (0.35 + 0.55 * f);
        float3 col = mix(u.shade.rgb, u.glow.rgb, smoothstep(0.15, 0.75, f));
        col = mix(col, u.core.rgb, smoothstep(0.5, 0.95, rings + exp(-d * 4.5)));
        return float4(col * (rings * 0.9 + mist * 0.6), 1.0);
    }

    fragment float4 visFragment(VOut in [[stage_in]], constant U& u [[buffer(0)]],
                                texture2d<float> cover [[texture(0)]], texture2d<float> atlas [[texture(1)]],
                                sampler smp [[sampler(0)]]) {
        float2 uv = in.pos.xy / u.res;
        int fx = int(u.effect + 0.5);
        if (fx == 0) { return smoke(uv, u); }
        if (fx == 1) { return aurora(uv, u); }
        if (fx == 2) { return orb(uv, u); }
        if (fx == 3) { return lava(uv, u); }
        if (fx == 4) { return cosmos(uv, u); }
        // fx == 5: Relief (cover-reactive ASCII / smooth)
        float2 grid = u.ascii > 0.5 ? u.grid : u.res / 3.0;
        float2 g = uv * grid;
        float2 cell = floor(g);
        float2 cuv = (cell + 0.5) / grid;
        float2 local = fract(g);
        float t = u.time;
        float2 c = cuv - 0.5;
        c.x += c.y * u.mid * 0.05 * sin(t * 0.8);
        float h0 = coverL(cover, smp, cuv, u.res, u.hasCover, t);
        float2 warped = 0.5 + c * (1.0 - (0.08 * u.bass + 0.05 * u.kick) * h0);
        float l = coverL(cover, smp, warped, u.res, u.hasCover, t);
        float hx = coverL(cover, smp, warped + float2(1.0 / grid.x, 0.0), u.res, u.hasCover, t);
        float hy = coverL(cover, smp, warped + float2(0.0, 1.0 / grid.y), u.res, u.hasCover, t);
        float light = clamp((l - hx) * 3.0 + (l - hy) * 3.0, -1.0, 1.0);
        l = clamp(l * (0.75 + 0.4 * u.bass) + light * (0.25 + 0.4 * u.bass), 0.0, 1.0);
        float hot = smoothstep(0.85, 1.0, l) * (0.4 + u.bass);
        l *= smoothstep(1.2, 0.25, length((cuv - 0.5) * float2(u.res.x / u.res.y, 1.0)));
        float3 accent = u.accent.rgb;
        float3 col = mix(float3(0.92), accent, clamp(hot, 0.0, 1.0));
        if (u.ascii < 0.5) {
            return float4(col * l, 1.0);
        }
        float gi = floor(clamp(l, 0.0, 0.999) * u.n);
        float m = atlas.sample(smp, float2((gi + local.x) / u.n, local.y)).r;
        return float4(col * m * (0.35 + 0.85 * l), 1.0);
    }
    """
}

/// Which way the cover reacts to music on the Wave screen.
enum VisualizerEffect: Int, CaseIterable, Identifiable {
    case smoke = 0
    case aurora = 1
    case orb = 2
    case lava = 3
    case cosmos = 4
    case relief = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .smoke: "Дым"
        case .aurora: "Аврора"
        case .orb: "Пульс"
        case .lava: "Лава"
        case .cosmos: "Космос"
        case .relief: "Рельеф"
        }
    }

    var summary: String {
        switch self {
        case .smoke: "плавное сияющее облако в центре в цветах обложки"
        case .aurora: "шелковистые световые волны полярного сияния"
        case .orb: "живая энергосфера в центре, мягко пульсирующая от баса"
        case .lava: "плавные жидкие капли, перетекающие в цветах обложки"
        case .cosmos: "мягкие неоновые волны и туманность из центра"
        case .relief: "обложка в рельефе или терминальном режиме 0 и 1"
        }
    }

    static let storageKey = "visualizerEffect"
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
