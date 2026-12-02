import SwiftUI

/// The conversation with the assistant and the field to continue it.
struct ChatView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if let conversation = model.store.selected, !conversation.messages.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xLarge) {
                        ForEach(conversation.messages) { message in
                            MessageView(message: message, folder: model.store.folder(for: conversation.id))
                        }
                        if let activity = model.selectedActivity {
                            ActivityView(progress: activity)
                        }
                    }
                    .padding(Theme.Spacing.large)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Follows the latest message; a conversation shorter than the panel starts at the top.
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.top, for: .alignment)
                .scrollIndicators(.never)
            } else {
                Text("Describe an image to create it.\nAttach photos to edit them, swap a face\nor combine several images into one.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Composer()
                .padding(.horizontal, Theme.Spacing.medium)
                .padding(.bottom, Theme.Spacing.xLarge)
        }
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let folder: URL

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                if !message.attachments.isEmpty {
                    HStack(spacing: Theme.Spacing.small) {
                        ForEach(message.attachments) { attachment in
                            Thumbnail(
                                url: folder.appending(path: attachment.fileName),
                                size: Theme.Size.thumbnail,
                                cornerRadius: Theme.Radius.thumbnail
                            )
                        }
                    }
                }
                Text(message.text)
                    .textSelection(.enabled)
            }
            .padding(Theme.Spacing.medium)
            .surface(Theme.Palette.highlight)
            .frame(maxWidth: Theme.Size.bubbleWidth, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            Text(message.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What the engine is doing right now, with a progress bar when it can be measured.
struct ActivityView: View {
    let progress: EngineProgress

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            if let fraction = progress.fraction {
                Text(title)
                ProgressView(value: fraction)
                    .frame(width: 80)
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
            } else {
                ProgressView()
                    .controlSize(.small)
                Text(title)
            }
        }
        .foregroundStyle(Theme.Palette.secondaryText)
    }

    private var title: String {
        switch progress.stage {
        case .downloading: "Downloading the model…"
        case .loading: "Loading the model…"
        case .thinking: "Thinking…"
        case .rendering: "Rendering…"
        }
    }
}
