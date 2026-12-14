import SwiftUI

/// Visual tokens: deep dark surface, dynamic cover accent, native Apple system typography.
enum Brand {
    /// Accent: the acid default or the cover's colour (see `Theme`). Reading it in a view body
    /// subscribes that view to accent changes.
    @MainActor static var acid: Color { Theme.shared.accent }
    static let ink = Color(red: 0.02, green: 0.02, blue: 0.024)

    #if os(macOS)
    static let pageTitle = Font.system(size: 26, weight: .bold)
    static let sectionTitle = Font.system(size: 16, weight: .semibold)
    static let cardTitle = Font.system(size: 13, weight: .semibold)
    static let cardCaption = Font.system(size: 12)
    static let cardSide: CGFloat = 132
    #endif

    static func registerFonts() {}

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}
