import AppKit
import SwiftUI

/// The details of the selected conversation: what the image shows, what was asked for it,
/// the seed its generations use, and the shape and quality the assistant chose for it.
struct ConversationDetailView: View {
    @Environment(AppModel.self) private var model

    let onBack: () -> Void
    /// The seed as it is being typed; every change is committed to the conversation.
    @State private var seedDraft: String
    /// Whether the prompt is shown in full instead of folded to a few lines.
    @State private var promptExpanded = false
    /// Set while the rollback of the last generation is being confirmed.
    @State private var askingRollback = false
    /// Prompts longer than this fold behind "Show more…"; shorter ones fit in three lines.
    private static let foldedPromptLimit = 80

    init(seed: Int?, onBack: @escaping () -> Void) {
        self.onBack = onBack
        _seedDraft = State(initialValue: seed.map(String.init) ?? "")
    }

    var body: some View {
        if let conversation = model.store.selected {
            VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
                navigation(conversation)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                        preview(conversation)
                        if let version = conversation.selectedVersion {
                            section("Prompt") {
                                prompt(version, in: conversation)
                            }
                        }
                        section("Seed") {
                            seedControls(for: conversation)
                        }
                        if let size = conversation.selectedVersion?.size {
                            section("Size") {
                                row("\(size.width) × \(size.height)", detail: size.aspectRatio.rawValue)
                            }
                        }
                        if case .edit(_, _, _, let strength, _) = conversation.selectedVersion?.action {
                            section("Change") {
                                row(strength.rawValue.capitalized, detail: "\(Int(strength.share * 100))% strength")
                            }
                        }
                        if case .generate(_, let style, _, let quality, _) = conversation.selectedVersion?.action {
                            section("Quality") {
                                row(
                                    quality.rawValue.capitalized,
                                    detail: "\(model.catalog.generationModel(for: style).steps(for: quality)) steps"
                                )
                            }
                        }
                        if case .follow(_, _, let keep) = conversation.selectedVersion?.action {
                            section("Kept from the picture") {
                                row(keep.rawValue.capitalized, detail: "The rest from the prompt")
                            }
                        }
                        if case .finish = conversation.selectedVersion?.action {
                            section("Quality") {
                                row("High", detail: "Enlarged, same picture")
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .padding(Theme.Spacing.medium)
            .confirmationDialog(
                "Roll back the last image?",
                isPresented: $askingRollback
            ) {
                Button("Roll Back", role: .destructive) {
                    model.rollbackLastGeneration(of: conversation.id)
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("The last generation is removed and the canvas shows the image before it.")
            }
            // A new conversation selected elsewhere (the toolbar's plus, a deletion) swaps the details.
            .onChange(of: conversation.id) { _, id in
                seedDraft = model.store.conversations.first { $0.id == id }?.fixedSeed.map(String.init) ?? ""
                promptExpanded = false
            }
        }
    }

    /// The pinned row above the details: back to the conversations, and the rollback.
    private func navigation(_ conversation: Conversation) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            RoundButton(title: "Back", systemImage: "chevron.backward", action: onBack)
                .help("Back to the conversations")
            Spacer()
            Button { askingRollback = true } label: {
                Label("Roll back", systemImage: "arrow.uturn.backward")
                    .padding(.horizontal, Theme.Spacing.medium)
                    .frame(height: Theme.Size.control)
                    .surface(cornerRadius: Theme.Size.control / 2)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .disabled(conversation.versions.isEmpty || model.workingOn == conversation.id)
            .help("Remove the last generation and show the image before it")
        }
    }

    /// The image preview and the title and description the list shows.
    private func preview(_ conversation: Conversation) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            StoredImage(url: model.canvasURL)
                .scaledToFill()
                .frame(maxWidth: .infinity)
                .frame(height: Theme.Size.preview)
                .clipShape(.rect(cornerRadius: Theme.Radius.card))

            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(conversation.title)
                    .font(Theme.heading)
                    .lineLimit(2)
                if let summary = conversation.shortDescription {
                    Text(summary)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(3)
                }
            }
        }
    }

    /// What the generation was asked to carry out, and the images it read. A long prompt folds
    /// to three lines behind "Show more…"; the copy button takes the whole prompt to the clipboard.
    private func prompt(_ version: ImageVersion, in conversation: Conversation) -> some View {
        // Versions stored before prompts were kept describe themselves instead.
        let text = version.prompt.isEmpty ? version.description : version.prompt
        return VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text(text)
                .lineLimit(promptExpanded ? nil : 3)
                .textSelection(.enabled)
            HStack(spacing: Theme.Spacing.small) {
                if text.count > Self.foldedPromptLimit || promptExpanded {
                    Button(promptExpanded ? "Show less…" : "Show more…") {
                        promptExpanded.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                }
                Spacer()
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Palette.secondaryText)
                .padding(Theme.Spacing.xSmall)
                .contentShape(.rect)
                .help("Copy the prompt")
            }
            if !version.inputFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.small) {
                        ForEach(version.inputFiles, id: \.self) { fileName in
                            Thumbnail(
                                url: model.store.folder(for: conversation.id).appending(path: fileName),
                                size: Theme.Size.versionThumbnail,
                                cornerRadius: Theme.Radius.version
                            )
                        }
                    }
                }
            }
        }
    }

    /// The seed field and its lock: locked, every generation reuses the seed; empty, each draws its own.
    private func seedControls(for conversation: Conversation) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            TextField("Random", text: $seedDraft)
                .textFieldStyle(.plain)
                .disabled(conversation.seedLocked)
                .onChange(of: seedDraft) { _, value in
                    model.setSeed(Int(value.trimmingCharacters(in: .whitespaces)), locked: conversation.seedLocked, for: conversation.id)
                }
            Button {
                model.setSeed(conversation.fixedSeed, locked: !conversation.seedLocked, for: conversation.id)
            } label: {
                Image(systemName: conversation.seedLocked ? "lock.fill" : "lock")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(conversation.seedLocked ? Theme.Palette.text : Theme.Palette.secondaryText)
            .disabled(conversation.fixedSeed == nil)
            .help(conversation.seedLocked ? "Every generation reuses this seed" : "Keep this seed for the next generations")
        }
    }

    /// A value the assistant chose, with what it amounts to beside it.
    private func row(_ value: String, detail: String) -> some View {
        HStack {
            Text(value)
            Spacer()
            Text(detail)
                .foregroundStyle(Theme.Palette.secondaryText)
        }
    }

    /// A labelled surface resting on the sidebar's glass.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.Palette.secondaryText)
            content()
                .padding(Theme.Spacing.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surface()
        }
    }
}