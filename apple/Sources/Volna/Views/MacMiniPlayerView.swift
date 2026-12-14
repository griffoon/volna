#if os(macOS)
import AppKit
import SwiftUI

/// Grabs the hosting `NSWindow` and strips the grey titlebar chrome so content flows edge-to-edge.
struct MacWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                configure(window)
                onWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                configure(window)
                onWindow(window)
            }
        }
    }

    private func configure(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.toolbar = nil
        window.backgroundColor = .black
    }
}

/// Captures two-finger horizontal trackpad swipes (`scrollWheel`) without interfering with click-drag.
private struct TrackpadSwipeOverlay: NSViewRepresentable {
    let onDelta: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void

    func makeNSView(context: Context) -> SwipeCatcherView {
        let view = SwipeCatcherView()
        view.onDelta = onDelta
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ nsView: SwipeCatcherView, context: Context) {
        nsView.onDelta = onDelta
        nsView.onEnd = onEnd
    }

    final class SwipeCatcherView: NSView {
        var onDelta: ((CGFloat) -> Void)?
        var onEnd: ((CGFloat) -> Void)?
        private var accumulated: CGFloat = 0
        private var tracking = false
        private var startedHere = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Pass mouse clicks through to SwiftUI buttons & window background dragging
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installMonitor()
        }

        private var monitor: Any?

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.isKeyWindow, window.attachedSheet == nil, event.momentumPhase.isEmpty else { return event }
                if event.phase == .began {
                    self.tracking = false
                    self.accumulated = 0
                    self.startedHere = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                }
                guard self.startedHere else { return event }
                if event.phase == .ended || event.phase == .cancelled {
                    self.startedHere = false
                    guard self.tracking else { return event }
                    let total = event.phase == .cancelled ? 0 : self.accumulated
                    self.tracking = false
                    self.accumulated = 0
                    DispatchQueue.main.async { self.onEnd?(total) }
                    return nil
                }
                if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || self.tracking {
                    if event.phase == .began || (!self.tracking && event.phase == .changed) {
                        self.tracking = true
                        self.accumulated = 0
                    }
                    if self.tracking && (event.phase == .changed || event.phase == .began) {
                        self.accumulated += event.scrollingDeltaX * 1.4
                        let total = self.accumulated
                        DispatchQueue.main.async { self.onDelta?(total) }
                    }
                    return nil
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// Reusable two-finger horizontal trackpad swipe trigger scoped to a specific SwiftUI view's bounds.
struct MacTrackpadSwipeRegion: NSViewRepresentable {
    var onSwipeLeft: (() -> Void)?
    var onSwipeRight: (() -> Void)?

    func makeNSView(context: Context) -> RegionSwipeView {
        let view = RegionSwipeView()
        view.onSwipeLeft = onSwipeLeft
        view.onSwipeRight = onSwipeRight
        return view
    }

    func updateNSView(_ nsView: RegionSwipeView, context: Context) {
        nsView.onSwipeLeft = onSwipeLeft
        nsView.onSwipeRight = onSwipeRight
    }

    final class RegionSwipeView: NSView {
        var onSwipeLeft: (() -> Void)?
        var onSwipeRight: (() -> Void)?
        private var monitor: Any?
        private var accX: CGFloat = 0
        private var tracking = false
        private var fired = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.isKeyWindow, window.attachedSheet == nil else { return event }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }
                if event.momentumPhase != [] { return event }
                if event.phase == .began {
                    self.tracking = true
                    self.fired = false
                    self.accX = 0
                }
                if self.tracking && !self.fired && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.4 {
                    self.accX += event.scrollingDeltaX
                    if self.accX < -55, let action = self.onSwipeLeft {
                        self.fired = true
                        DispatchQueue.main.async { action() }
                        return nil
                    } else if self.accX > 55, let action = self.onSwipeRight {
                        self.fired = true
                        DispatchQueue.main.async { action() }
                        return nil
                    }
                }
                if event.phase == .ended || event.phase == .cancelled {
                    self.tracking = false
                    self.fired = false
                    self.accX = 0
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

extension View {
    func onTrackpadHorizontalSwipe(
        onSwipeLeft: (() -> Void)? = nil,
        onSwipeRight: (() -> Void)? = nil
    ) -> some View {
        background(MacTrackpadSwipeRegion(onSwipeLeft: onSwipeLeft, onSwipeRight: onSwipeRight))
    }
}

/// Interactive finger-tracking two-finger swipe region (horizontal for track switching, optional vertical for dismiss).
struct MacInteractiveSwipeRegion: NSViewRepresentable {
    var yieldToHorizontalScroll: Bool = false
    var enabled = true
    var positiveXOnly = false
    var onDeltaX: ((CGFloat) -> Void)?
    var onEndX: ((CGFloat) -> Void)?
    var onDeltaY: ((CGFloat) -> Void)?
    var onEndY: ((CGFloat) -> Void)?

    func makeNSView(context: Context) -> InteractiveView {
        let view = InteractiveView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: InteractiveView, context: Context) {
        view.yieldToHorizontalScroll = yieldToHorizontalScroll
        view.enabled = enabled
        view.positiveXOnly = positiveXOnly
        view.onDeltaX = onDeltaX
        view.onEndX = onEndX
        view.onDeltaY = onDeltaY
        view.onEndY = onEndY
    }

    final class InteractiveView: NSView {
        var yieldToHorizontalScroll = false
        var enabled = true
        var positiveXOnly = false
        var onDeltaX: ((CGFloat) -> Void)?
        var onEndX: ((CGFloat) -> Void)?
        var onDeltaY: ((CGFloat) -> Void)?
        var onEndY: ((CGFloat) -> Void)?
        private var monitor: Any?
        private var axis: Int = 0 // 0 none, 1 horizontal, 2 vertical, -1 yielded
        private var acc: CGFloat = 0
        private var startedHere = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func isOverHorizontalScrollView(in window: NSWindow, at point: NSPoint) -> Bool {
            var current = window.contentView?.hitTest(point)
            while let view = current {
                if let scroll = view as? NSScrollView,
                   let doc = scroll.documentView,
                   doc.bounds.width > scroll.contentView.bounds.width + 4 {
                    return true
                }
                current = view.superview
            }
            return false
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.momentumPhase.isEmpty else { return event }
                guard self.enabled, window.isKeyWindow, window.attachedSheet == nil else {
                    self.startedHere = false
                    self.axis = 0
                    self.acc = 0
                    return event
                }

                if event.phase == .began {
                    self.axis = 0
                    self.acc = 0
                    self.startedHere = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                }
                guard self.startedHere else { return event }

                if event.phase == .changed || event.phase == .began {
                    if self.axis == 0 {
                        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.2, self.onDeltaX != nil {
                            if (self.positiveXOnly && event.scrollingDeltaX <= 0) ||
                                (self.yieldToHorizontalScroll && self.isOverHorizontalScrollView(in: window, at: event.locationInWindow)) {
                                self.axis = -1
                            } else {
                                self.axis = 1
                            }
                        } else if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) * 1.2, self.onDeltaY != nil {
                            self.axis = 2
                        }
                    }
                    if self.axis == -1 {
                        return event
                    }
                    if self.axis == 1 {
                        self.acc += event.scrollingDeltaX * 1.35
                        let total = self.acc
                        DispatchQueue.main.async { self.onDeltaX?(total) }
                        return nil
                    } else if self.axis == 2 {
                        self.acc += event.scrollingDeltaY * 1.35
                        let total = self.acc
                        DispatchQueue.main.async { self.onDeltaY?(total) }
                        return nil
                    }
                }

                if event.phase == .ended || event.phase == .cancelled {
                    let finalAxis = self.axis
                    let total = event.phase == .cancelled ? 0 : self.acc
                    self.startedHere = false
                    self.axis = 0
                    self.acc = 0
                    if finalAxis == 1 {
                        DispatchQueue.main.async { self.onEndX?(total) }
                        return nil
                    } else if finalAxis == 2 {
                        DispatchQueue.main.async { self.onEndY?(total) }
                        return nil
                    }
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// Floating square mini-player: full-bleed cover art with two-finger trackpad swipe to slide
/// between tracks, thin progress strip along the bottom, hover overlay with transport,
/// like/dislike, always-on-top pin, and expand button.
struct MacMiniPlayerView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Session.self) private var session

    @Binding var isFloating: Bool
    let expand: () -> Void

    @State private var hovered = false
    @State private var swipeOffset: CGFloat = 0
    @State private var isTransitioning = false

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(max(player.elapsed / player.duration, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, 220)
            ZStack {
                Brand.ink

                // Sliding cover deck: previous | current | next
                ZStack {
                    if let prev = player.previousTrack?.cover, swipeOffset > 2 {
                        CoverImage(uri: prev, size: 600, corner: 0)
                            .frame(width: side, height: geo.size.height)
                            .clipped()
                            .offset(x: swipeOffset - side)
                    }

                    if let cover = player.current?.cover {
                        CoverImage(uri: cover, size: 600, corner: 0)
                            .frame(width: side, height: geo.size.height)
                            .clipped()
                            .offset(x: swipeOffset)
                    } else {
                        ZStack {
                            RadialGradient(colors: [Brand.acid.opacity(0.2), .clear], center: .center, startRadius: 10, endRadius: 160)
                            Image(systemName: "waveform")
                                .font(.system(size: 52, weight: .bold))
                                .foregroundStyle(Brand.acid)
                        }
                        .offset(x: swipeOffset)
                    }

                    if let next = player.nextTrack?.cover, swipeOffset < -2 {
                        CoverImage(uri: next, size: 600, corner: 0)
                            .frame(width: side, height: geo.size.height)
                            .clipped()
                            .offset(x: swipeOffset + side)
                    }
                }
                .clipped()

                // Bottom gradient for track title legibility
                LinearGradient(
                    colors: [
                        .black.opacity(hovered ? 0.55 : 0.0),
                        .black.opacity(hovered ? 0.45 : 0.08),
                        .black.opacity(hovered ? 0.85 : 0.78),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Main layout
                VStack(spacing: 0) {
                    // Top bar (visible on hover): Pin + Expand
                    HStack {
                        Button {
                            isFloating.toggle()
                        } label: {
                            Image(systemName: isFloating ? "pin.fill" : "pin")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(isFloating ? Brand.acid : .white.opacity(0.85))
                                .frame(width: 28, height: 28)
                                .background(.black.opacity(0.55), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .help(isFloating ? "Поверх окон: вкл" : "Поверх окон: выкл")

                        Spacer()

                        Button(action: expand) {
                            Image(systemName: "pip.exit")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(.black.opacity(0.55), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                        .help("Развернуть окно (⌘⇧M)")
                    }
                    .padding(10)
                    .opacity(hovered ? 1 : 0)

                    Spacer()

                    // Center transport controls (visible on hover or while paused)
                    HStack(spacing: 18) {
                        Button { player.previous() } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.black.opacity(0.45), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .disabled(player.current == nil)

                        Button {
                            if player.current == nil { player.startWave() } else { player.togglePlay() }
                        } label: {
                            ZStack {
                                Circle().fill(Brand.acid).frame(width: 48, height: 48)
                                if player.isLoading {
                                    ProgressView().controlSize(.small).tint(.black)
                                } else {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 19, weight: .bold))
                                        .foregroundStyle(.black)
                                }
                            }
                            .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
                        }
                        .buttonStyle(.plain)

                        Button { player.next() } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.black.opacity(0.45), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .disabled(player.current == nil)
                    }
                    .opacity(hovered || !player.isPlaying ? 1 : 0)

                    Spacer()

                    // Bottom info + Like / Dislike
                    HStack(alignment: .bottom, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.current?.fullTitle ?? "Волна")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text((player.current?.artistLine ?? "нажми play").lowercased())
                                .font(Brand.mono(10))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if let track = player.current, hovered {
                            let liked = session.isLiked(track)
                            HStack(spacing: 4) {
                                Button {
                                    Haptics.slam()
                                    Task { await session.dislike(track) }
                                } label: {
                                    Image(systemName: "hand.thumbsdown")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .frame(width: 26, height: 26)
                                        .background(.black.opacity(0.45), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .help("Не рекомендовать")

                                Button {
                                    Task { await session.toggleLike(track) }
                                } label: {
                                    Image(systemName: liked ? "heart.fill" : "heart")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(liked ? Brand.acid : .white.opacity(0.85))
                                        .frame(width: 26, height: 26)
                                        .background(.black.opacity(0.45), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .help(liked ? "Убрать из любимых" : "Нравится")
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)

                    // Thin progress strip along the very bottom edge
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.18))
                        Rectangle().fill(Brand.acid).frame(width: geo.size.width * progress)
                    }
                    .frame(height: 3)
                }

                // Invisible trackpad two-finger swipe listener
                TrackpadSwipeOverlay(
                    onDelta: { delta in
                        guard !isTransitioning else { return }
                        // Dampen when swiping right with no previous track
                        if delta > 0 && player.previousTrack == nil {
                            swipeOffset = delta * 0.25
                        } else {
                            swipeOffset = min(max(delta, -side), side)
                        }
                    },
                    onEnd: { total in
                        guard !isTransitioning else { return }
                        let threshold = side * 0.24
                        if total < -threshold {
                            isTransitioning = true
                            Haptics.step()
                            withAnimation(.snappy(duration: 0.22)) { swipeOffset = -side }
                            Task {
                                try? await Task.sleep(for: .milliseconds(190))
                                player.next()
                                swipeOffset = 0
                                isTransitioning = false
                            }
                        } else if total > threshold && player.previousTrack != nil {
                            isTransitioning = true
                            Haptics.step()
                            withAnimation(.snappy(duration: 0.22)) { swipeOffset = side }
                            Task {
                                try? await Task.sleep(for: .milliseconds(190))
                                player.previous()
                                swipeOffset = 0
                                isTransitioning = false
                            }
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                swipeOffset = 0
                            }
                        }
                    }
                )
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.16), value: hovered)
        .onHover { hovered = $0 }
    }
}
#endif
