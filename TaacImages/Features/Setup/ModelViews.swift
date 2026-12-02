import SwiftUI

/// One model of the catalog: what it is for, its license, and whether it is on disk.
struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let descriptor: ModelDescriptor

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.medium) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(descriptor.name)
                Text("\(descriptor.summary) · \(descriptor.license.name)")
                    .foregroundStyle(.secondary)
                if let restriction = descriptor.license.restriction {
                    Label(restriction, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            status
        }
    }

    @ViewBuilder
    private var status: some View {
        if model.library.isInstalled(descriptor) {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(.green)
        } else if let fraction = model.library.downloads[descriptor.id] {
            ProgressView(value: fraction)
                .frame(width: 80)
            Text(fraction, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
        } else {
            Text(descriptor.sizeGB.formatted(.number.precision(.fractionLength(1))) + " GB")
                .foregroundStyle(.secondary)
        }
    }
}

/// The choice of the language model that runs the chat, with the one suited to this Mac marked.
struct LanguageModelPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: LanguageModel

    var body: some View {
        Picker("Assistant model", selection: $selection) {
            ForEach(model.catalog.languageModels) { languageModel in
                VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                    Text(languageModel.descriptor.name)
                    Text(caption(for: languageModel))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Theme.Spacing.xSmall)
                .tag(languageModel)
            }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }

    private func caption(for languageModel: LanguageModel) -> String {
        languageModel == model.recommendedLanguageModel
            ? "\(languageModel.descriptor.summary) · Recommended for this Mac"
            : languageModel.descriptor.summary
    }
}
