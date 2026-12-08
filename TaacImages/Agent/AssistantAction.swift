import Foundation

/// Output shapes the image models are driven at: about one megapixel, sides in multiples of 32.
enum AspectRatio: String, CaseIterable, Codable {
    case square = "1:1"
    case portrait = "3:4"
    case landscape = "4:3"
    case poster = "2:3"
    case photoPrint = "3:2"
    case tall = "9:16"
    case wide = "16:9"
    case panoramic = "21:9"

    var size: PixelSize {
        switch self {
        case .square: PixelSize(width: 1024, height: 1024)
        case .portrait: PixelSize(width: 896, height: 1152)
        case .landscape: PixelSize(width: 1152, height: 896)
        case .poster: PixelSize(width: 832, height: 1248)
        case .photoPrint: PixelSize(width: 1248, height: 832)
        case .tall: PixelSize(width: 768, height: 1344)
        case .wide: PixelSize(width: 1344, height: 768)
        case .panoramic: PixelSize(width: 1568, height: 672)
        }
    }

    /// Width over height, to tell ratios apart by how they look.
    var shape: Double { Double(size.width) / Double(size.height) }
}

/// How much time a new image is worth. The assistant picks it from the user's words.
enum RenderQuality: String, CaseIterable, Codable {
    /// A quick preview: fewer steps on the same canvas, so finishing it gives the same picture.
    case draft
    case standard
    /// A larger canvas, for fine detail and for print.
    case best

    /// How much longer each side is than at standard quality.
    var scale: Double { self == .best ? 1.4 : 1 }

    /// The quality one step up. `nil` at the top.
    var next: RenderQuality? {
        switch self {
        case .draft: .standard
        case .standard: .best
        case .best: nil
        }
    }
}

/// How far an edit moves the image from what it was. The assistant picks it from the user's words.
enum EditStrength: String, CaseIterable, Codable {
    /// A light touch: the change is hinted at and the image stays close to the original.
    case subtle
    case full

    /// The share of its schedule the edit model runs: the less it runs, the less it changes.
    var share: Double { self == .subtle ? 0.65 : 1 }
}

struct PixelSize: Equatable, Codable {
    let width: Int
    let height: Int

    /// The same shape at about one megapixel with sides in multiples of 32: what the edit model renders.
    var fittedToModel: PixelSize {
        scaled(by: (Double(1024 * 1024) / Double(width * height)).squareRoot())
    }

    /// The same shape with each side `factor` times as long, in multiples of 32.
    func scaled(by factor: Double) -> PixelSize {
        func side(_ value: Int) -> Int {
            max(32, Int((Double(value) * factor / 32).rounded()) * 32)
        }
        return PixelSize(width: side(width), height: side(height))
    }

    /// The standard ratio this shape is closest to, for showing it next to its dimensions.
    var aspectRatio: AspectRatio {
        let shape = Double(width) / Double(height)
        return AspectRatio.allCases.min { abs($0.shape - shape) < abs($1.shape - shape) } ?? .square
    }
}

/// What the assistant decided to do, decoded from the language model's tool call.
/// Images are numbered as in the chat: 0 is the canvas, 1... are the user's uploads.
enum AssistantAction: Equatable {
    /// With a `count` above one, that many images in one turn, each from a prompt of its own: `prompt`
    /// is then the assistant's notes on them, not what any of them is drawn from.
    case generate(
        prompt: String,
        style: ImageStyle,
        aspectRatio: AspectRatio,
        quality: RenderQuality = .standard,
        count: Int = 1
    )
    case edit(instruction: String, target: String?, image: Int, strength: EditStrength = .full)
    case swapFace(targetImage: Int, faceImage: Int)
    case compose(instruction: String, images: [Int], aspectRatio: AspectRatio?)
    /// A batch of takes on the current image: same prompt and shape, different seeds.
    case moreLikeThis(count: Int)
    /// The image on the canvas drawn again one quality up, with its own prompt and seed.
    case finish

    /// How many takes a batch of variants draws, and the most images one request can ask for.
    static let batchCount = 4
}

extension AssistantAction {
    /// What the chat says once the image is there. The app writes it: asked for a sentence to the user
    /// inside a tool call, the language model too often got the call itself wrong.
    var confirmation: String {
        switch self {
        case .generate(_, _, _, _, let count) where count > 1:
            "Here are \(count) different takes. The first is on the canvas: tap another to use it instead."
        case .generate(_, _, _, .draft, _):
            "Here is a quick draft. Tell me when you like it and I will finish it."
        case .generate: "Here is your image."
        case .finish: "Here is the finished image."
        case .edit: "Done, the image is updated."
        case .swapFace: "Done, the face is swapped."
        case .compose: "Here is the combined image."
        case .moreLikeThis(let count):
            "Here are \(count) more takes of the image. Tap the one you like to put it on the canvas."
        }
    }
}

extension AssistantAction {
    /// The action that draws this one's image again one quality up. `nil` when this action did
    /// not draw an image from a prompt, or drew it at the best quality already.
    var refined: AssistantAction? {
        guard case .generate(let prompt, let style, let ratio, let quality, _) = self, let better = quality.next else {
            return nil
        }
        return .generate(prompt: prompt, style: style, aspectRatio: ratio, quality: better)
    }

    /// One image like this action's, from another prompt: how each take on a request is drawn and stored.
    func replacingPrompt(with prompt: String) -> AssistantAction {
        guard case .generate(_, let style, let ratio, let quality, _) = self else { return self }
        return .generate(prompt: prompt, style: style, aspectRatio: ratio, quality: quality)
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
                    "quality": ["type": "string", "enum": .array(RenderQuality.allCases.map { .string($0.rawValue) })],
                    "count": ["type": "integer", "description": "Only when the user asks for several images at once: how many."],
                ],
                required: ["prompt", "style", "aspect_ratio", "quality"]
            ),
            function(
                name: "edit_image",
                description: "Change something in an existing image and keep everything else.",
                properties: [
                    "instruction": ["type": "string", "description": "English, imperative: what to change and how it should look."],
                    "target": ["type": "string", "description": "The object already in the image to recolour, replace or remove, e.g. \"the jacket\". Leave it out when adding something new or changing the whole image."],
                    "image": ["type": "integer", "description": "The image to edit: 0 for the canvas, or an upload number."],
                    "subtle": ["type": "boolean", "description": "true only when the user asks for a light, faint change. Leave it out otherwise."],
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
            function(
                name: "more_like_this",
                description: "Draw a batch of alternative takes of the image on the canvas: same prompt and shape, different seeds.",
                properties: [:],
                required: []
            ),
            function(
                name: "finish_image",
                description: "Draw the image on the canvas again at a higher quality: same prompt, same seed.",
                properties: [:],
                required: []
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
        guard let action = Self.decode(name: toolCall.name, arguments: toolCall.arguments) else { return nil }
        self = action
    }

    /// Decodes by tool name and arguments, the shape both live tool calls and stored actions take.
    static func decode(name: String, arguments: JSONValue) -> Self? {
        switch name {
        case "generate_image":
            guard let prompt = arguments["prompt"]?.string, !prompt.isEmpty else { return nil }
            return .generate(
                prompt: prompt,
                style: arguments["style"]?.string.flatMap(ImageStyle.init) ?? .photorealistic,
                aspectRatio: arguments["aspect_ratio"]?.string.flatMap(AspectRatio.init) ?? .square,
                quality: arguments["quality"]?.string.flatMap(RenderQuality.init) ?? .standard,
                count: min(max(arguments["count"]?.int ?? 1, 1), batchCount)
            )
        case "edit_image":
            guard let instruction = arguments["instruction"]?.string, !instruction.isEmpty else { return nil }
            let target = arguments["target"]?.string?.trimmingCharacters(in: .whitespaces)
            return .edit(
                instruction: instruction,
                target: target?.isEmpty == false ? target : nil,
                image: arguments["image"]?.int ?? 0,
                strength: arguments["subtle"] == .bool(true) ? .subtle : .full
            )
        case "swap_face":
            guard let face = arguments["face_image"]?.int else { return nil }
            return .swapFace(targetImage: arguments["target_image"]?.int ?? 0, faceImage: face)
        case "compose_images":
            guard let instruction = arguments["instruction"]?.string, !instruction.isEmpty,
                  let images = arguments["images"]?.array?.compactMap(\.int), !images.isEmpty
            else { return nil }
            return .compose(
                instruction: instruction,
                images: images,
                aspectRatio: arguments["aspect_ratio"]?.string.flatMap(AspectRatio.init)
            )
        case "more_like_this":
            // The language model calls it with no arguments; a stored batch keeps its count.
            return .moreLikeThis(count: arguments["count"]?.int ?? batchCount)
        case "finish_image":
            return .finish
        default:
            return nil
        }
    }

    /// The name of the tool call this action came from, for storing and reloading it.
    var toolName: String {
        switch self {
        case .generate: "generate_image"
        case .edit: "edit_image"
        case .swapFace: "swap_face"
        case .compose: "compose_images"
        case .moreLikeThis: "more_like_this"
        case .finish: "finish_image"
        }
    }

    /// The arguments the tool call carried, so the action survives a JSON round-trip.
    var toolArguments: JSONValue {
        switch self {
        case .generate(let prompt, let style, let ratio, let quality, let count):
            var arguments: [String: JSONValue] = [
                "prompt": .string(prompt),
                "style": .string(style.rawValue),
                "aspect_ratio": .string(ratio.rawValue),
                "quality": .string(quality.rawValue),
            ]
            if count > 1 { arguments["count"] = .number(Double(count)) }
            return .object(arguments)
        case .edit(let instruction, let target, let image, let strength):
            var arguments: [String: JSONValue] = [
                "instruction": .string(instruction),
                "image": .number(Double(image)),
            ]
            if let target { arguments["target"] = .string(target) }
            if strength == .subtle { arguments["subtle"] = .bool(true) }
            return .object(arguments)
        case .swapFace(let targetImage, let faceImage):
            return ["target_image": .number(Double(targetImage)), "face_image": .number(Double(faceImage))]
        case .compose(let instruction, let images, let ratio):
            var arguments: [String: JSONValue] = [
                "instruction": .string(instruction),
                "images": .array(images.map { .number(Double($0)) }),
            ]
            if let ratio { arguments["aspect_ratio"] = .string(ratio.rawValue) }
            return .object(arguments)
        case .moreLikeThis(let count):
            return ["count": .number(Double(count))]
        case .finish:
            return [:]
        }
    }
}

extension AssistantAction: Codable {
    /// Stored as the tool call that created it: `{name, arguments}`. A batch round-trips with its count,
    /// an empty-argument call reads back as the default batch size.
    private enum CodingKeys: String, CodingKey {
        case name, arguments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let arguments = try container.decodeIfPresent(JSONValue.self, forKey: .arguments) ?? .object([:])
        guard let action = Self.decode(name: name, arguments: arguments) else {
            throw DecodingError.dataCorruptedError(
                forKey: .name, in: container, debugDescription: "Unknown tool \"\(name)\""
            )
        }
        self = action
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(toolName, forKey: .name)
        try container.encode(toolArguments, forKey: .arguments)
    }
}
