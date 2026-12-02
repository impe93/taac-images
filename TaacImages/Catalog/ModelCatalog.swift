import Foundation

/// A downloadable set of weights, identified by its Hugging Face repository.
struct ModelDescriptor: Identifiable, Hashable {
    /// Hugging Face repository id, e.g. `mflux-community/z-image-turbo-mflux-q8`.
    let id: String
    let name: String
    let summary: String
    let sizeGB: Double
    let license: License

    struct License: Hashable {
        let name: String
        /// What the license forbids, shown to the user in Settings. `nil` when use is unrestricted.
        var restriction: String?

        static let apache2 = License(name: "Apache 2.0")
        static let gemma = License(name: "Gemma Terms of Use")
        static let qwenResearch = License(
            name: "Qwen Research License",
            restriction: "Non-commercial use only: images made or edited with this model may not be used commercially."
        )
        static let circleStone = License(
            name: "CircleStone Labs Non-Commercial License",
            restriction: "The model is for non-commercial use; the images it generates may be used commercially."
        )
    }
}

/// The look the user is after. The assistant picks one and the catalog maps it to a model.
enum ImageStyle: String, CaseIterable, Codable {
    case photorealistic
    case illustration

    /// Told to the language model so it can tell the styles apart.
    var scope: String {
        switch self {
        case .photorealistic: "photographs and anything meant to look real"
        case .illustration: "anime, manga, comics, cartoons, paintings and every other drawn look"
        }
    }
}

/// A text-to-image model and how to drive it.
struct GenerationModel: Identifiable, Hashable {
    let descriptor: ModelDescriptor
    /// Engine pipeline family that loads these weights.
    let family: String
    let styles: Set<ImageStyle>
    let steps: Int
    /// Told to the language model so it writes prompts this model responds to.
    let promptGuide: String

    var id: String { descriptor.id }
}

/// An instruction-based editing model that takes reference images.
struct EditModel: Hashable {
    let descriptor: ModelDescriptor
    let steps: Int
}

/// A local language model that runs the conversation.
struct LanguageModel: Identifiable, Hashable {
    let descriptor: ModelDescriptor
    /// Smallest unified memory this model is recommended for. `nil` when it is only ever the user's choice.
    let recommendedMemoryGB: Int?

    var id: String { descriptor.id }
}

/// Every model the app knows about. Adding a model is adding an entry here.
struct ModelCatalog {
    let generationModels: [GenerationModel]
    let editModel: EditModel
    /// Ordered from lightest to most capable; the ones that are never recommended come last.
    let languageModels: [LanguageModel]

    /// The model that renders a style; the first generation model is the fallback.
    func generationModel(for style: ImageStyle) -> GenerationModel {
        generationModels.first { $0.styles.contains(style) } ?? generationModels[0]
    }

    /// The most capable language model the machine is recommended for.
    func recommendedLanguageModel(memoryGB: Int) -> LanguageModel {
        languageModels.last { ($0.recommendedMemoryGB ?? .max) <= memoryGB } ?? languageModels[0]
    }

    func languageModel(id: String?) -> LanguageModel? {
        languageModels.first { $0.id == id }
    }

    /// Image models every installation needs, whatever the chosen language model.
    var imageModels: [ModelDescriptor] {
        generationModels.map(\.descriptor) + [editModel.descriptor]
    }
}

extension ModelCatalog {
    static let standard = ModelCatalog(
        generationModels: [
            GenerationModel(
                descriptor: ModelDescriptor(
                    id: "mflux-community/z-image-turbo-mflux-q8",
                    name: "Z-Image Turbo (8-bit)",
                    summary: "Photorealistic text-to-image",
                    sizeGB: 11.0,
                    license: .apache2
                ),
                family: "z-image-turbo",
                styles: [.photorealistic],
                steps: 9,
                promptGuide: """
                    One flowing English paragraph of 60-120 words, like a photographer's brief: the subject and \
                    its concrete details (age, skin, hair, clothing, expression, pose), the setting, the light \
                    (source, direction, time of day), and the camera (lens, framing, depth of field). \
                    Plain descriptive sentences, no keyword lists, no quality tags, no negative instructions.
                    """
            ),
            GenerationModel(
                descriptor: ModelDescriptor(
                    id: "mflux-community/anima-turbo-mflux-q8",
                    name: "Anima Turbo (8-bit)",
                    summary: "Anime, manga and illustration",
                    sizeGB: 4.0,
                    license: .circleStone
                ),
                family: "anima-turbo",
                styles: [.illustration],
                steps: 10,
                promptGuide: """
                    Begin with "masterpiece, best quality, score_7, safe, " and continue with two to four detailed \
                    English sentences. Open with the medium ("A black and white manga illustration of", "An anime \
                    screenshot of", "A watercolor painting of"), then the characters with their appearance and \
                    clothing, the action, the setting, and the look of the drawing (line work, shading, palette). \
                    When the user names an artist, add it as a lowercase tag prefixed with @ ("@inoue takehiko"); \
                    name known characters and series with their usual capitalisation.
                    """
            ),
        ],
        editModel: EditModel(
            descriptor: ModelDescriptor(
                id: "mflux-community/qwen-image-2-1-turbo-mflux-q6",
                name: "Qwen-Image 2.1 Turbo (6-bit)",
                summary: "Edits, face swap and multi-image composition",
                sizeGB: 13.9,
                license: .qwenResearch
            ),
            steps: 8
        ),
        languageModels: [
            LanguageModel(
                descriptor: ModelDescriptor(
                    id: "lmstudio-community/gemma-4-E4B-it-MLX-4bit",
                    name: "Gemma 4 E4B",
                    summary: "Fastest replies",
                    sizeGB: 6.9,
                    license: .apache2
                ),
                recommendedMemoryGB: 0
            ),
            LanguageModel(
                descriptor: ModelDescriptor(
                    id: "lmstudio-community/gemma-4-12B-it-MLX-4bit",
                    name: "Gemma 4 12B (Q4)",
                    summary: "Best understanding and prompts",
                    sizeGB: 6.8,
                    license: .apache2
                ),
                recommendedMemoryGB: 32
            ),
            LanguageModel(
                descriptor: ModelDescriptor(
                    id: "AEON-7/Gemma-4-12B-it-AEON-Abliterated-MLXFP4",
                    name: "Gemma 4 12B Uncensored",
                    summary: "Gemma 4 12B without content restrictions · community build",
                    sizeGB: 10.0,
                    license: .gemma
                ),
                recommendedMemoryGB: nil
            ),
        ]
    )
}
