import SwiftUI

/// The app's design tokens, taken from the Figma file.
enum Theme {
    enum Palette {
        static let window = Color(hex: 0x1A1D21)
        static let titleBar = Color(hex: 0x171A1E)
        /// The blue light behind the glass panels.
        static let glow = Color(hex: 0x1D6388)

        /// Tint of the sidebar's glass.
        static let sidebar = Color(hex: 0x9A9A9A, opacity: 0.09)
        /// Tint of the canvas and chat glass.
        static let panel = Color(hex: 0x2E2E2E, opacity: 0.43)
        /// Cards, the message field and every other surface that rests on a panel.
        static let surface = Color(hex: 0x171A1E, opacity: 0.4)
        /// The selected conversation and the user's messages.
        static let highlight = Color(hex: 0x11445F, opacity: 0.6)
        /// Hairline around surfaces.
        static let stroke = Color.white.opacity(0.1)

        static let text = Color(hex: 0xE4E8EE)
        static let secondaryText = Color(hex: 0x757F8C)
    }

    enum Spacing {
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let xLarge: CGFloat = 24
    }

    enum Radius {
        static let panel: CGFloat = 24
        static let card: CGFloat = 16
        static let thumbnail: CGFloat = 8
        static let version: CGFloat = 4
    }

    enum Size {
        static let sidebarWidth: CGFloat = 224
        static let chatWidth: CGFloat = 364
        static let bubbleWidth: CGFloat = 275
        static let thumbnail = CGSize(width: 46, height: 63)
        static let versionThumbnail = CGSize(width: 33, height: 45)
        /// Height of the message field and diameter of the round buttons.
        static let control: CGFloat = 32
        /// Height of the image preview in the conversation details.
        static let preview: CGFloat = 148
    }

    static let caption = Font.system(size: 12)
    static let body = Font.system(size: 13)
    static let heading = Font.system(size: 15, weight: .semibold)
    static let title = Font.system(size: 22, weight: .semibold)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
