import SwiftUI
import UniformTypeIdentifiers

/// The message field: text, attached photos, and the button that sends or stops.
struct Composer: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var isChoosingImages = false
    @FocusState private var isFocused: Bool

    private var canSend: Bool {
        !model.isBusy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            if !model.draftImages.isEmpty {
                attachments
            }
            HStack(alignment: .bottom, spacing: Theme.Spacing.medium) {
                HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
                    Button("Attach Photos", systemImage: "paperclip") { isChoosingImages = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .help("Attach photos to edit, or to take a face, a pose or an outfit from")
                    TextField("Enter your message here...", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...6)
                        .focused($isFocused)
                        .onSubmit(send)
                }
                .padding(.horizontal, Theme.Spacing.medium)
                .padding(.vertical, Theme.Spacing.small)
                .frame(minHeight: Theme.Size.control)
                .surface()

                if model.selectedActivity != nil {
                    RoundButton(title: "Stop", systemImage: "stop.fill", action: model.stop)
                } else {
                    RoundButton(title: "Send", systemImage: "paperplane.fill", action: send)
                        .disabled(!canSend)
                }
            }
        }
        .fileImporter(isPresented: $isChoosingImages, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            model.attach((try? result.get()) ?? [])
        }
        .onAppear { isFocused = true }
        .onChange(of: model.store.selectedID) { isFocused = true }
    }

    private var attachments: some View {
        HStack(spacing: Theme.Spacing.small) {
            ForEach(model.draftImages, id: \.self) { url in
                Thumbnail(url: url, size: Theme.Size.thumbnail, cornerRadius: Theme.Radius.thumbnail)
                    .overlay(alignment: .topTrailing) {
                        Button("Remove", systemImage: "xmark.circle.fill") {
                            model.draftImages.removeAll { $0 == url }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .padding(2)
                    }
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        Task { await model.send(text) }
    }
}

private struct RoundButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: Theme.Size.control, height: Theme.Size.control)
            .surface(cornerRadius: Theme.Size.control / 2)
            .contentShape(.circle)
            .help(title)
    }
}
