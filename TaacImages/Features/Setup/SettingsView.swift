import SwiftUI

/// Settings: the language model that runs the chat, and the models on disk with their licenses.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// The model being switched to, while it downloads.
    @State private var pending: LanguageModel?
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                LanguageModelPicker(selection: Binding(
                    get: { pending ?? model.languageModel ?? model.recommendedLanguageModel },
                    set: adopt
                ))
                .disabled(model.isBusy)
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Assistant")
            } footer: {
                Text("The assistant understands your requests, writes the prompts and picks the image model. Switching downloads the model if it is not installed yet.")
            }

            Section {
                ForEach(model.catalog.languageModels.map(\.descriptor) + model.catalog.imageModels) { descriptor in
                    ModelRow(descriptor: descriptor)
                }
            } header: {
                Text("Models and licenses")
            } footer: {
                Text("Models run on this Mac and are stored in \(model.library.folder.path(percentEncoded: false)).")
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 620)
    }

    private func adopt(_ languageModel: LanguageModel) {
        pending = languageModel
        failure = nil
        Task {
            do {
                try await model.adopt(languageModel)
            } catch {
                failure = "The download did not finish: \(error.localizedDescription)"
            }
            pending = nil
        }
    }
}
