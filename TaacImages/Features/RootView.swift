import SwiftUI
import UniformTypeIdentifiers

/// The window's content: the setup screen until the models are in place, then the workspace.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.needsOnboarding {
                OnboardingView()
            } else {
                WorkspaceView()
            }
        }
        .frame(minWidth: 1080, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
        .background { AmbientBackground() }
        .font(Theme.body)
        .foregroundStyle(Theme.Palette.text)
    }
}

/// Conversations on the left, the image in the middle, the chat on the right.
struct WorkspaceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            SidebarView()
                .frame(width: Theme.Size.sidebarWidth)
                .panel(tint: Theme.Palette.sidebar)
            CanvasView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .panel()
                .acceptsDroppedImages()
            ChatView()
                .frame(width: Theme.Size.chatWidth)
                .panel()
                .acceptsDroppedImages()
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.vertical, Theme.Spacing.large)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("New Image", systemImage: "plus") { model.store.create() }
                    .help("Start a new image")
            }
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("Save Image…", systemImage: "square.and.arrow.down") { saveImage() }
                    .help("Save the image on the canvas")
                    .disabled(model.canvasURL == nil)
            }
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task { await model.warmUp() }
    }

    private func saveImage() {
        guard let source = model.canvasURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "TaacImage.png"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: source, to: destination)
    }
}

private extension View {
    /// Photos dropped here are attached to the message being written.
    func acceptsDroppedImages() -> some View {
        modifier(ImageDrop())
    }
}

private struct ImageDrop: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.dropDestination(for: URL.self) { urls, _ in
            model.attach(urls)
            return true
        }
    }
}
