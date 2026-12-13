import Foundation

/// A downloadable set of weights, identified by its Hugging Face repository.
struct ModelDescriptor: Identifiable, Hashable {
    /// Hugging Face repository id, e.g. `mflux-community/z-image-turbo-mflux-q8`.
    let id: String
    let name: String
    let summary: String
    let sizeGB: Double
    let license: License
    /// The files of the repository the model is made of. `nil` when it is the whole repository.
    var files: [String]?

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
    /// The fewest steps that still show what the finished image will be: what a draft runs.
    let draftSteps: Int
    /// Tags the model expects in front of every prompt, whatever the request. The app writes them,
    /// so they are there even when the language model forgets them.
    var promptPrefix = ""
    /// Told to the language model so it writes prompts this model responds to. One rule per line.
    let promptGuide: String

    var id: String { descriptor.id }

    func steps(for quality: RenderQuality) -> Int {
        quality == .draft ? draftSteps : steps
    }

    /// The prompt as the model receives it.
    func prefixed(_ prompt: String) -> String {
        prompt.hasPrefix(promptPrefix) ? prompt : promptPrefix + prompt
    }
}

/// A control network: it steers the generation model of a style so that a new image follows a guide drawn
/// from a picture: the skeleton of a pose, the lines of a drawing or the depth of a photo.
struct ControlModel: Hashable {
    let descriptor: ModelDescriptor
    /// The style of the generation model it steers: that model draws the image, from a prompt written for it.
    let style: ImageStyle
    /// The network was trained to steer this many steps.
    let steps: Int
}

/// An instruction-based editing model that takes reference images.
struct EditModel: Hashable {
    let descriptor: ModelDescriptor
    let steps: Int
    /// Told to the language model so it writes instructions this model follows. One rule per line.
    let promptGuide: String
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
    let controlModel: ControlModel
    /// Reads how far away each part of a picture is, for the guide that keeps a layout: a Core ML package
    /// the app runs itself, at `depthPackage` in the model's folder.
    let depthModel: ModelDescriptor
    let editModel: EditModel
    /// Enlarges an image and keeps what it shows.
    let upscaleModel: ModelDescriptor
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
        generationModels.map(\.descriptor) + [controlModel.descriptor, depthModel, editModel.descriptor, upscaleModel]
    }

    /// The folder of the depth model's Core ML package, inside the model's own folder.
    static let depthPackage = "DepthAnythingV2SmallF16.mlpackage"
}

extension ModelCatalog {
    // The prompt guides condense what each model's authors publish about prompting it: the prompt-enhancer
    // template of Z-Image, the model card of Anima, and the prompt-rewrite system prompts of Qwen-Image 2.1.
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
                draftSteps: 4,
                promptGuide: """
                    One paragraph of 120 to 200 English words that describes the finished photograph as if you \
                    were looking at it: this model works best with long, detailed prompts.
                    Keep everything the user fixed (who and how many, actions, colours, named places and objects, \
                    text) and decide everything they left open.
                    Open with the kind of photograph that suits the subject (a portrait, a street scene, a \
                    landscape, a still life, a macro shot, an aerial view) and what it shows. Then cover the \
                    subject's visible details (for a person: age range, build, skin, hair, expression, pose, \
                    each garment with its colour and material), the setting from foreground to background, the \
                    light (source, direction, quality, time of day, shadows), the camera (framing, angle, lens, \
                    depth of field) and the colour palette.
                    Give materials and textures rather than bare nouns (weathered oak, brushed steel, coarse linen).
                    Text that must be readable goes in double quotes exactly as it should appear, with where it \
                    is and what it is written on.
                    Plain statements of what is visible: no keyword lists, no metaphors, no quality words ("8K", \
                    "masterpiece", "highly detailed"), no instructions ("create", "make sure"), and no mention of \
                    what is absent, because this model takes no negative prompt.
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
                draftSteps: 6,
                promptPrefix: "masterpiece, best quality, score_7, safe, ",
                promptGuide: """
                    Two to four full English sentences: very short prompts give unpredictable pictures. The app \
                    puts the quality tags in front by itself, so do not write "masterpiece", "best quality" or \
                    score tags.
                    Open with the medium ("A black and white manga illustration of", "An anime screenshot of", \
                    "A watercolor painting of", "A flat cartoon of").
                    Name each character and describe their look right after the name (hair, eyes, clothing), \
                    above all when there are several; for an existing character keep to the traits you are \
                    sure of. Then the action, the setting, the framing, and the look of the drawing (line work, \
                    shading, palette).
                    Write the names of characters and series with their normal capitalisation.
                    Only when the user names an artist, put the artist first as a lowercase tag with @ in front \
                    and a full stop after it ("@inoue takehiko. A black and white manga illustration of ..."): \
                    without the @ it has almost no effect.
                    This model does not draw photographs, and it can write only a word or two of text: put that \
                    in double quotes and leave longer text out.
                    """
            ),
        ],
        controlModel: ControlModel(
            descriptor: ModelDescriptor(
                id: "alibaba-pai/Z-Image-Turbo-Fun-Controlnet-Union-2.1",
                name: "Z-Image Turbo ControlNet Union",
                summary: "Follows the pose or the layout of a picture",
                sizeGB: 6.7,
                license: .apache2,
                // The latest release, trained to steer the 8 steps of the Turbo model.
                files: ["Z-Image-Turbo-Fun-Controlnet-Union-2.1-2602-8steps.safetensors"]
            ),
            style: .photorealistic,
            steps: 8
        ),
        depthModel: ModelDescriptor(
            id: "apple/coreml-depth-anything-v2-small",
            name: "Depth Anything V2 Small",
            summary: "Reads the layout of a picture",
            sizeGB: 0.05,
            license: .apache2,
            files: ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"]
                .map { "\(depthPackage)/\($0)" }
        ),
        editModel: EditModel(
            descriptor: ModelDescriptor(
                id: "mflux-community/qwen-image-2-1-turbo-mflux-q6",
                name: "Qwen-Image 2.1 Turbo (6-bit)",
                summary: "Edits, face swap and multi-image composition",
                sizeGB: 13.9,
                license: .qwenResearch
            ),
            steps: 8,
            promptGuide: """
                Write an instruction, not a description of the finished picture: open with the operation \
                ("Replace", "Change", "Add", "Remove", "Turn") and name what it applies to so that it cannot be \
                mistaken for anything else in the picture ("the red car on the left", not "the vehicle").
                Say concretely how the result looks (colour, material, shape, position, light) and commit to one \
                reading: no alternatives, and no vague degrees such as "slightly" or "a bit". The change has to \
                be unmistakable.
                Ask only for what the user asked, and rely only on what you know is in the picture: do not \
                invent details of it.
                Do not describe the parts that stay as they are, because the model repaints whatever it reads \
                described. When something is removed or moved, say that the background continues in its place.
                A person keeps their face, and the picture keeps its medium (photograph, anime, painting), \
                unless the user asks to change them.
                Text that must appear in the picture goes in double quotes, exactly as written.
                State what is there, not what is missing ("the sky is overcast", not "no sun").
                With several images, give each one its role: the base whose framing and background are kept, \
                and what is taken from each of the others (the person, the outfit, the pose, an object, the \
                style). For a person's identity or an object's design, point at the image ("the woman from \
                image 1") and do not describe the face or the design in words: described features are redrawn \
                and the likeness is lost.
                When the result is a new scene rather than an edit of one of the images, describe that scene as \
                well: the place, the light and the framing.
                """
        ),
        upscaleModel: ModelDescriptor(
            id: "numz/SeedVR2_comfyUI",
            name: "SeedVR2 3B",
            summary: "Enlarges images to high resolution",
            sizeGB: 7.3,
            license: .apache2,
            files: ["seedvr2_ema_3b_fp16.safetensors", "ema_vae_fp16.safetensors"]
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
