import SwiftUI

/// The user's conversations, newest first. Tapping one selects it and opens its details.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    /// Set while the sidebar shows the details of the selected conversation instead of the list.
    @State private var showingDetails = false

    var body: some View {
        if let conversation = model.store.selected, showingDetails {
            ConversationDetailView(seed: conversation.fixedSeed, onBack: { showingDetails = false })
        } else {
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.medium) {
                ForEach(model.store.conversations) { conversation in
                    Button {
                        model.store.selectedID = conversation.id
                        showingDetails = true
                    } label: {
                        ConversationCard(
                            title: conversation.title,
                            summary: conversation.shortDescription,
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
    let summary: String?
    let image: URL?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            Thumbnail(url: image, size: Theme.Size.thumbnail, cornerRadius: Theme.Radius.thumbnail)
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(title)
                    .lineLimit(2)
                if let summary {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(2)
                }
            }
        }
        .padding(Theme.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(isSelected ? Theme.Palette.highlight : Theme.Palette.surface)
        .contentShape(.rect(cornerRadius: Theme.Radius.card))
    }
}
