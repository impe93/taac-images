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
                            MessageView(
                                message: message,
                                folder: model.store.folder(for: conversation.id),
                                conversationID: conversation.id
                            )
                        }
                        if model.workingOn == conversation.id, !model.timeline.steps.isEmpty {
                            StepsView(steps: model.timeline.steps)
                        } else if let activity = model.selectedActivity {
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
                Text("Describe an image to create it.\nAttach photos to edit them, swap a face, combine them,\nor follow their pose, a sketch or a layout.")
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
    let conversationID: UUID

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                if !message.attachments.isEmpty || message.mark != nil {
                    HStack(spacing: Theme.Spacing.small) {
                        if let mark = message.mark {
                            MarkedThumbnail(url: folder.appending(path: mark.fileName), area: mark.area)
                        }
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
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text(message.text)
                    .textSelection(.enabled)
                if let batch = message.variantBatch {
                    VariantGrid(batch: batch, conversationID: conversationID)
                }
                if !message.steps.isEmpty {
                    TurnSummary(steps: message.steps)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A batch of alternative takes under an assistant message: tap one to put it on the canvas, where
/// it becomes a version like any other. The ring marks the one picked; the rest stay in the batch.
private struct VariantGrid: View {
    @Environment(AppModel.self) private var model
    let batch: VariantBatch
    let conversationID: UUID

    private let columns = [
        GridItem(.fixed(Theme.Size.thumbnail.width), spacing: Theme.Spacing.small),
        GridItem(.fixed(Theme.Size.thumbnail.width), spacing: Theme.Spacing.small),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Theme.Spacing.small) {
            ForEach(batch.items) { variant in
                Button {
                    model.choose(variant, in: conversationID)
                } label: {
                    Thumbnail(
                        url: model.store.folder(for: conversationID).appending(path: variant.fileName),
                        size: Theme.Size.thumbnail,
                        cornerRadius: Theme.Radius.thumbnail
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.thumbnail)
                            .strokeBorder(Theme.Palette.text, lineWidth: 2)
                            .opacity(variant.id == batch.chosenID ? 1 : 0)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The collapsed record under an assistant message: one line that opens into what the app did.
private struct TurnSummary: View {
    let steps: [TimelineStep]
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Button {
                isOpen.toggle()
            } label: {
                HStack(spacing: Theme.Spacing.xSmall) {
                    Text("What I did")
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                }
            }
            .buttonStyle(.plain)
            .font(Theme.caption)
            .foregroundStyle(Theme.Palette.secondaryText)

            if isOpen {
                StepsView(steps: steps)
                    .padding(Theme.Spacing.medium)
                    .surface(Theme.Palette.surface, cornerRadius: Theme.Radius.thumbnail)
            }
        }
    }
}

/// A turn's steps in order, each with its state.
private struct StepsView: View {
    let steps: [TimelineStep]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            ForEach(steps) { step in
                TimelineRow(step: step)
            }
        }
    }
}

/// One step: what was done, and how far it got while it ran.
private struct TimelineRow: View {
    let step: TimelineStep

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            icon
                .frame(width: 12)
            Text(step.text)
            Spacer(minLength: 0)
            if let fraction = step.fraction {
                ProgressView(value: fraction)
                    .frame(width: 60)
            } else if let stageText = step.stageText {
                Text(stageText)
            }
        }
        .font(Theme.caption)
        .foregroundStyle(Theme.Palette.secondaryText)
    }

    @ViewBuilder
    private var icon: some View {
        switch step.status {
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .done:
            Image(systemName: "checkmark")
        case .stopped:
            Image(systemName: "hand.raised.fill")
        case .failed:
            Image(systemName: "exclamationmark")
        }
    }
}

/// What the engine is doing right now, with a progress bar when it can be measured.
struct ActivityView: View {
    let progress: EngineProgress

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            if let fraction = progress.fraction {
                Text(progress.stage.title)
                ProgressView(value: fraction)
                    .frame(width: 80)
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
            } else {
                ProgressView()
                    .controlSize(.small)
                Text(progress.stage.title)
            }
        }
        .foregroundStyle(Theme.Palette.secondaryText)
    }
}
