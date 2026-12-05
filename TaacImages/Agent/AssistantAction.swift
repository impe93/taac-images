import Foundation

/// Output shapes the image models are driven at: about one megapixel, sides in multiples of 32.
enum AspectRatio: String, CaseIterable, Codable {
    case square = "1:1"
    case portrait = "3:4"
    case landscape = "4:3"
    case tall = "9:16"
    case wide = "16:9"

    var size: PixelSize {
        switch self {
        case .square: PixelSize(width: 1024, height: 1024)
        case .portrait: PixelSize(width: 896, height: 1152)
        case .landscape: PixelSize(width: 1152, height: 896)
        case .tall: PixelSize(width: 768, height: 1344)
        case .wide: PixelSize(width: 1344, height: 768)
        }
    }

    /// Width over height, to tell ratios apart by how they look.
    var shape: Double { Double(size.width) / Double(size.height) }
}

struct PixelSize: Equatable, Codable {
    let width: Int
    let height: Int

    /// The same shape at about one megapixel with sides in multiples of 32: what the edit model renders.
    var fittedToModel: PixelSize {
        let scale = (Double(1024 * 1024) / Double(width * height)).squareRoot()
        func side(_ value: Int) -> Int {
            max(32, Int((Double(value) * scale / 32).rounded()) * 32)
        }
        return PixelSize(width: side(width), height: side(height))
    }

    /// The standard ratio this shape is closest to, for showing it next to its dimensions.
    var aspectRatio: AspectRatio {
        let shape = Double(width) / Double(height)
        return AspectRatio.allCases.min { abs($0.shape - shape) < abs($1.shape - shape) } ?? .square
    }

    private var shape: Double { Double(width) / Double(height) }
}

/// What the assistant decided to do, decoded from the language model's tool call.
/// Images are numbered as in the chat: 0 is the canvas, 1... are the user's uploads.
enum AssistantAction: Equatable {
    case generate(prompt: String, style: ImageStyle, aspectRatio: AspectRatio)
    case edit(instruction: String, target: String?, image: Int)
    case swapFace(targetImage: Int, faceImage: Int)
    case compose(instruction: String, images: [Int], aspectRatio: AspectRatio?)
}

extension AssistantAction {
    /// What the chat says once the image is there. The app writes it: asked for a sentence to the user
    /// inside a tool call, the language model too often got the call itself wrong.
    var confirmation: String {
        switch self {
        case .generate: "Here is your image."
        case .edit: "Done, the image is updated."
        case .swapFace: "Done, the face is swapped."
        case .compose: "Here is the combined image."
        }
    }
}

/// The tools offered to the language model and the decoding of its calls.
enum AssistantTools {
    static func definitions(styles: [ImageStyle]) -> [JSONValue] {
        let ratios = JSONValue.array(AspectRatio.allCases.map { .string($0.rawValue) })
        return [
            function(
                name: "generate_image",
                description: "Create a new image from a text description.",
                properties: [
                    "prompt": ["type": "string", "description": "The full English prompt, written for the chosen style's model."],
                    "style": ["type": "string", "enum": .array(styles.map { .string($0.rawValue) })],
                    "aspect_ratio": ["type": "string", "enum": ratios],
                ],
                required: ["prompt", "style", "aspect_ratio"]
            ),
            function(
                name: "edit_image",
                description: "Change something in an existing image and keep everything else.",
                properties: [
                    "instruction": ["type": "string", "description": "English, imperative: what to change and how it should look."],
                    "target": ["type": "string", "description": "The object already in the image to recolour, replace or remove, e.g. \"the jacket\". Leave it out when adding something new or changing the whole image."],
                    "image": ["type": "integer", "description": "The image to edit: 0 for the canvas, or an upload number."],
                ],
                required: ["instruction", "image"]
            ),
            function(
                name: "swap_face",
                description: "Replace the face of the person in one image with the face from another image.",
                properties: [
                    "target_image": ["type": "integer", "description": "The image that receives the new face: 0 for the canvas, or an upload number."],
                    "face_image": ["type": "integer", "description": "The upload number of the photo with the face to use."],
                ],
                required: ["target_image", "face_image"]
            ),
            function(
                name: "compose_images",
                description: "Create one image that combines several images, e.g. the pose of one and the outfit of another.",
                properties: [
                    "instruction": ["type": "string", "description": "English: what to take from each image, naming them \"image 1\", \"image 2\" by their numbers."],
                    "images": ["type": "array", "items": ["type": "integer"], "description": "The numbers of the images to combine."],
                    "aspect_ratio": ["type": "string", "enum": ratios],
                ],
                required: ["instruction", "images", "aspect_ratio"]
            ),
        ]
    }

    private static func function(name: String, description: String, properties: JSONValue, required: [String]) -> JSONValue {
        [
            "type": "function",
            "function": [
                "name": .string(name),
                "description": .string(description),
                "parameters": [
                    "type": "object",
                    "properties": properties,
                    "required": .array(required.map { .string($0) }),
                ],
            ],
        ]
    }
}

extension AssistantAction {
    /// Decodes a tool call. `nil` when the tool is unknown or a required argument is missing.
    init?(toolCall: EngineResult.ToolCall) {
        let arguments = toolCall.arguments
        switch toolCall.name {
        case "generate_image":
            guard let prompt = arguments["prompt"]?.string, !prompt.isEmpty else { return nil }
            self = .generate(
                prompt: prompt,
                style: arguments["style"]?.string.flatMap(ImageStyle.init) ?? .photorealistic,
                aspectRatio: arguments["aspect_ratio"]?.string.flatMap(AspectRatio.init) ?? .square
            )
        case "edit_image":
            guard let instruction = arguments["instruction"]?.string, !instruction.isEmpty else { return nil }
            let target = arguments["target"]?.string?.trimmingCharacters(in: .whitespaces)
            self = .edit(
                instruction: instruction,
                target: target?.isEmpty == false ? target : nil,
                image: arguments["image"]?.int ?? 0
            )
        case "swap_face":
            guard let face = arguments["face_image"]?.int else { return nil }
            self = .swapFace(targetImage: arguments["target_image"]?.int ?? 0, faceImage: face)
        case "compose_images":
            guard let instruction = arguments["instruction"]?.string, !instruction.isEmpty,
                  let images = arguments["images"]?.array?.compactMap(\.int), !images.isEmpty
            else { return nil }
            self = .compose(
                instruction: instruction,
                images: images,
                aspectRatio: arguments["aspect_ratio"]?.string.flatMap(AspectRatio.init)
            )
        default:
            return nil
        }
    }
}
