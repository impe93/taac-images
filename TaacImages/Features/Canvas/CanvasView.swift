import SwiftUI

/// The conversation's image and the versions it went through.
struct CanvasView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Theme.Spacing.xLarge) {
            if let url = model.canvasURL {
                StoredImage(url: url)
                    .scaledToFit()
                    .draggable(url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyState
            }
            if let conversation = model.store.selected, !conversation.versions.isEmpty {
                VersionStrip(conversation: conversation)
            }
        }
        .padding(Theme.Spacing.xLarge)
        .overlay(alignment: .top) {
            if let activity = model.selectedActivity, activity.stage != .thinking {
                ActivityView(progress: activity)
                    .padding(.horizontal, Theme.Spacing.large)
                    .padding(.vertical, Theme.Spacing.small)
                    .glassEffect(.regular, in: .capsule)
                    .padding(Theme.Spacing.large)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.medium) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .light))
            Text("Describe the image you want to create,\nor drop a photo here to edit it.")
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.Palette.secondaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Every version of the image; picking one puts it on the canvas, where the next edit applies.
private struct VersionStrip: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        VStack(spacing: Theme.Spacing.medium) {
            HStack {
                Text("Image versions")
                Spacer()
                // Only for images the app drew: an uploaded photo or an enlarged image has no drawing to take again.
                if let action = conversation.selectedVersion?.action, action != .finish {
                    Button {
                        Task { await model.explore() }
                    } label: {
                        Label("More like this", systemImage: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .disabled(model.isBusy)
                }
            }
            // Centred while they fit; past that, a strip that scrolls and opens on the latest.
            ViewThatFits(in: .horizontal) {
                thumbnails
                ScrollView(.horizontal) { thumbnails }
                    .scrollIndicators(.never)
                    .defaultScrollAnchor(.trailing)
            }
        }
    }

    private var thumbnails: some View {
        HStack(spacing: Theme.Spacing.large) {
            ForEach(conversation.versions) { version in
                Button {
                    model.store.update(conversation.id) { $0.selectedVersionID = version.id }
                } label: {
                    Thumbnail(
                        url: model.store.folder(for: conversation.id).appending(path: version.fileName),
                        size: Theme.Size.versionThumbnail,
                        cornerRadius: Theme.Radius.version
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.version)
                            .strokeBorder(Theme.Palette.text, lineWidth: 2)
                            .opacity(version.id == conversation.selectedVersionID ? 1 : 0)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
