import SwiftUI

/// The user's conversations, newest first.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.medium) {
                ForEach(model.store.conversations) { conversation in
                    Button {
                        model.store.selectedID = conversation.id
                    } label: {
                        ConversationCard(
                            title: conversation.title,
                            image: conversation.canvasFileName.map {
                                model.store.folder(for: conversation.id).appending(path: $0)
                            },
                            isSelected: conversation.id == model.store.selectedID
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            model.store.delete(conversation.id)
                        }
                        .disabled(model.workingOn == conversation.id)
                    }
                }
            }
            .padding(Theme.Spacing.medium)
        }
        .scrollIndicators(.never)
    }
}

private struct ConversationCard: View {
    let title: String
    let image: URL?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            Thumbnail(url: image, size: Theme.Size.thumbnail, cornerRadius: Theme.Radius.thumbnail)
            Text(title)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(Theme.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(isSelected ? Theme.Palette.highlight : Theme.Palette.surface)
        .contentShape(.rect(cornerRadius: Theme.Radius.card))
    }
}
