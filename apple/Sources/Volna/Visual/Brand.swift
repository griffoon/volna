import SwiftUI

/// Visual tokens: deep dark surface, dynamic cover accent, native Apple system typography.
enum Brand {
    /// Accent: the acid default or the cover's colour (see `Theme`). Reading it in a view body
    /// subscribes that view to accent changes.
    @MainActor static var acid: Color { Theme.shared.accent }
    static let ink = Color(red: 0.02, green: 0.02, blue: 0.024)

    static func registerFonts() {}

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}
