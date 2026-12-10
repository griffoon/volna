#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// One place for tactile feedback so its weight stays consistent:
/// `tick` for passing detents and toggles, `tap` for ordinary buttons,
/// `thump` for the big moments (play, switching tracks by swipe), `slam` for dislike.
@MainActor
enum Haptics {
    #if os(iOS)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    static func tick() { selection.selectionChanged() }
    static func tap() { soft.impactOccurred(intensity: 0.7) }
    static func step() { light.impactOccurred() }
    static func thump() { medium.impactOccurred() }
    static func launch() { heavy.impactOccurred() }
    static func slam() { rigid.impactOccurred(intensity: 1) }
    static func success() { notification.notificationOccurred(.success) }
    static func warning() { notification.notificationOccurred(.warning) }
    static func error() { notification.notificationOccurred(.error) }
    #elseif os(macOS)
    static func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    static func tap() {}
    static func step() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
    static func thump() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
    static func launch() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    static func slam() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    static func success() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
    static func warning() {}
    static func error() {}
    #endif
}
