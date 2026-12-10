import SwiftUI
#if os(iOS)
import UIKit

/// A sideways-only drag. It begins only when the finger moves more horizontally than vertically;
/// otherwise it fails at once, so vertical swipes go to whatever is underneath (the page scroll,
/// the player sheet's pull-down). SwiftUI's DragGesture can't do this inside a ScrollView.
struct HorizontalPan: UIGestureRecognizerRepresentable {
    struct Value {
        /// Horizontal travel since the drag began, in points.
        let translation: CGFloat
        /// Where a flick would carry it: translation plus a share of the velocity.
        let predicted: CGFloat
    }

    var onBegan: () -> Void = {}
    var onChanged: (Value) -> Void
    var onEnded: (Value) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let x = context.converter.localTranslation?.x ?? 0
        let vx = context.converter.localVelocity?.x ?? 0
        let value = Value(translation: x, predicted: x + vx * 0.25)
        switch recognizer.state {
        case .began: onBegan(); onChanged(value)
        case .changed: onChanged(value)
        case .ended, .cancelled, .failed: onEnded(value)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other !== recognizer
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }
}
#elseif os(macOS)
import AppKit

struct HorizontalPan: NSGestureRecognizerRepresentable {
    struct Value {
        let translation: CGFloat
        let predicted: CGFloat
    }

    var onBegan: () -> Void = {}
    var onChanged: (Value) -> Void
    var onEnded: (Value) -> Void

    func makeNSGestureRecognizer(context: Context) -> NSPanGestureRecognizer {
        NSPanGestureRecognizer()
    }

    func handleNSGestureRecognizerAction(_ recognizer: NSPanGestureRecognizer, context: Context) {
        let x = recognizer.translation(in: recognizer.view).x
        let vx = recognizer.velocity(in: recognizer.view).x
        let value = Value(translation: x, predicted: x + vx * 0.25)
        switch recognizer.state {
        case .began: onBegan(); onChanged(value)
        case .changed: onChanged(value)
        case .ended, .cancelled, .failed: onEnded(value)
        default: break
        }
    }
}
#endif
