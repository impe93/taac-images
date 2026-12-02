import SwiftUI

/// First launch: picks the language model suited to this Mac and downloads every model the app needs.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    /// The user's pick, when they change the suggested model.
    @State private var choice: LanguageModel?
    @State private var isInstalling = false
    @State private var failure: String?

    private var languageModel: LanguageModel {
        choice ?? model.languageModel ?? model.recommendedLanguageModel
    }

    private var missingGB: Double {
        model.requiredModels(with: languageModel)
            .filter { !model.library.isInstalled($0) }
            .reduce(0) { $0 + $1.sizeGB }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xLarge) {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("Welcome to TaacImage")
                    .font(Theme.title)
                Text("Create and edit images by chatting. Everything runs on this Mac: the only thing to download is the models.")
                Text("\(model.system.chip) · \(model.system.memoryGB) GB of memory")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }

            section("Assistant") {
                LanguageModelPicker(selection: Binding(get: { languageModel }, set: { choice = $0 }))
                    .disabled(isInstalling)
            }

            section("Models") {
                ForEach(model.requiredModels(with: languageModel)) { descriptor in
                    ModelRow(descriptor: descriptor)
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            HStack {
                if missingGB > 0 {
                    Text("\(missingGB.formatted(.number.precision(.fractionLength(1)))) GB to download")
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Spacer()
                Button(missingGB > 0 ? "Download and Start" : "Start", action: install)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(isInstalling)
            }
        }
        .padding(Theme.Spacing.xLarge + Theme.Spacing.small)
        .frame(width: 560)
        .panel()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text(title)
                .foregroundStyle(Theme.Palette.secondaryText)
            VStack(alignment: .leading, spacing: Theme.Spacing.medium, content: content)
                .padding(Theme.Spacing.large)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surface()
        }
    }

    private func install() {
        isInstalling = true
        failure = nil
        Task {
            do {
                try await model.adopt(languageModel)
            } catch {
                failure = "The download did not finish: \(error.localizedDescription) Try again to resume it."
            }
            isInstalling = false
        }
    }
}
