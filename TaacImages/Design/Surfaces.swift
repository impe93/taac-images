import SwiftUI

extension View {
    /// A Liquid Glass panel: the columns of the workspace and the onboarding sheet.
    func panel(tint: Color = Theme.Palette.panel) -> some View {
        glassEffect(.clear.tint(tint), in: .rect(cornerRadius: Theme.Radius.panel))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.panel).strokeBorder(Theme.Palette.stroke) }
    }

    /// A flat surface resting on a panel. Glass is not stacked on glass, so these are plain fills.
    func surface(_ fill: Color = Theme.Palette.surface, cornerRadius: CGFloat = Theme.Radius.card) -> some View {
        background(fill, in: .rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.Palette.stroke) }
    }
}

/// The window's backdrop: the dark base, the title bar strip and the blue light the glass picks up.
struct AmbientBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let titleBarHeight = proxy.safeAreaInsets.top
            ZStack(alignment: .top) {
                Theme.Palette.window
                Theme.Palette.titleBar.frame(height: titleBarHeight)
                glow(at: UnitPoint(x: 0.06, y: 0.82), radius: 0.34 * proxy.size.width)
                glow(at: UnitPoint(x: 0.94, y: 0.12), radius: 0.24 * proxy.size.width)
                glow(at: UnitPoint(x: 0.82, y: 0.5), radius: 0.16 * proxy.size.width).opacity(0.3)
                Theme.Palette.stroke.frame(height: 1).padding(.top, titleBarHeight)
            }
            .ignoresSafeArea()
        }
    }

    private func glow(at center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(
            colors: [Theme.Palette.glow.opacity(0.85), Theme.Palette.glow.opacity(0)],
            center: center,
            startRadius: 0,
            endRadius: radius
        )
    }
}

/// An image file of a conversation, or a neutral placeholder when there is none yet.
struct StoredImage: View {
    let url: URL?

    var body: some View {
        if let url, let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable()
        } else {
            Theme.Palette.surface
                .overlay { Image(systemName: "photo").foregroundStyle(Theme.Palette.secondaryText) }
        }
    }
}

/// A round icon button resting on a surface, as wide as the message field.
/// The whole pill is the button's label, so every pixel of it answers a click — a plain
/// button only hits its label, and a frame around one would leave the surface dead.
struct RoundButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: Theme.Size.control, height: Theme.Size.control)
                .surface(cornerRadius: Theme.Size.control / 2)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

/// A fixed-size, cropped preview of an image file.
struct Thumbnail: View {
    let url: URL?
    let size: CGSize
    let cornerRadius: CGFloat

    var body: some View {
        StoredImage(url: url)
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: cornerRadius))
            // The image fills past the frame; without this its cropped parts would still take clicks.
            .contentShape(.rect)
    }
}

/// The part of an image file the user marked, the way a message carries it: what "this" pointed at,
/// cropped to the mark and framed by its dashed outline.
struct MarkedThumbnail: View {
    let url: URL
    let area: MarkedArea

    var body: some View {
        Group {
            if let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let part = image.cropping(to: area.rect(in: CGSize(width: image.width, height: image.height))) {
                Image(decorative: part, scale: 1).resizable().scaledToFill()
            } else {
                Theme.Palette.surface
            }
        }
        .frame(width: Theme.Size.thumbnail.width, height: Theme.Size.thumbnail.height)
        .clipShape(.rect(cornerRadius: Theme.Radius.thumbnail))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.thumbnail)
                .strokeBorder(Theme.Palette.text, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        .contentShape(.rect)
        .help("The area marked on the image")
    }
}
