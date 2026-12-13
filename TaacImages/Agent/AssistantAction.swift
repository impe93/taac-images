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
}

/// How far an edit moves the image from what it was. The assistant picks it from the user's words.
enum EditStrength: String, CaseIterable, Codable {
    /// A light touch: the change is hinted at and the image stays close to the original.
    case subtle
    case full

    /// The share of its schedule the edit model runs: the less it runs, the less it changes.
    var share: Double { self == .subtle ? 0.65 : 1 }
}

/// What a new image keeps of the picture it follows. The assistant picks it from the request.
enum GuideKind: String, CaseIterable, Codable {
    /// How the people in a photo stand and move: the position of their bodies, and nothing of their look.
    case pose
    /// The arrangement of the picture: the lines of a drawing, or where things are in a photo and how far away.
    case layout

    /// How strictly the image is held to its guide: the weight of the network that steers the drawing. A
    /// skeleton tells nothing but where the limbs go; lines and depth, held as strictly, would also bring
    /// the roughness of a sketch and the blur of a depth map into the image.
    var strength: Double {
        switch self {
        case .pose: 0.9
        case .layout: 0.75
        }
    }
}

struct PixelSize: Equatable, Codable {
    let width: Int
    let height: Int

    /// The same shape at about one megapixel with sides in multiples of 32: what the edit model renders.
    var fittedToModel: PixelSize {
        scaled(by: (Double(1024 * 1024) / Double(width * height)).squareRoot())
    }

    /// The same shape at about four megapixels: the size an image is enlarged to.
    var enlarged: PixelSize { fittedToModel.scaled(by: 2) }

    /// The same shape with each side `factor` times as long, in multiples of 32.
    func scaled(by factor: Double) -> PixelSize {
        func side(_ value: Int) -> Int {
            max(32, Int((Double(value) * factor / 32).rounded()) * 32)
        }
        return PixelSize(width: side(width), height: side(height))
    }

    /// The standard ratio this shape is closest to, for showing it next to its dimensions.
    var aspectRatio: AspectRatio {
        AspectRatio.allCases.min { abs($0.shape - shape) < abs($1.shape - shape) } ?? .square
    }

    /// Width over height.
    var shape: Double { Double(width) / Double(height) }
}

/// A side of an image, where an extended image gets its new space.
enum ImageSide: String, CaseIterable, Codable {
    case top, bottom, left, right
}

/// An image grown into a larger canvas: the canvas the edit model draws, at its own size, and where
/// the image sits on it.
struct Extension: Equatable {
    let canvas: PixelSize
    /// Where the image sits on the canvas, in pixels: left, top, right, bottom.
    let placement: [Int]
}

extension PixelSize {
    /// How many times longer a side grows when the user asks for more room without naming a shape.
    static let growth = 1.4

    /// This image with more room: grown to `ratio` when it is another shape; otherwise each side `growth`
    /// times longer, or only toward `side`. The image moves away from `side`, which gets the new space;
    /// without one, or when `side` is not on the axis that grows, the image stays centred.
    func extended(to ratio: AspectRatio?, toward side: ImageSide?) -> Extension {
        var grown = (width: Double(width), height: Double(height))
        if let ratio, abs(ratio.shape - shape) > 0.02 {
            if ratio.shape > shape { grown.width = grown.height * ratio.shape } else { grown.height = grown.width / ratio.shape }
        } else if side == .left || side == .right {
            grown.width *= Self.growth
        } else if side == .top || side == .bottom {
            grown.height *= Self.growth
        } else {
            grown = (grown.width * Self.growth, grown.height * Self.growth)
        }

        let canvas = PixelSize(width: Int(grown.width), height: Int(grown.height)).fittedToModel
        // At the canvas's scale; a side that did not grow spans the whole canvas.
        let image = PixelSize(
            width: Int((Double(width) * Double(canvas.width) / grown.width).rounded()),
            height: Int((Double(height) * Double(canvas.height) / grown.height).rounded())
        )
        func start(free: Int, before: ImageSide, after: ImageSide) -> Int {
            side == before ? free : side == after ? 0 : free / 2
        }
        let left = start(free: canvas.width - image.width, before: .left, after: .right)
        let top = start(free: canvas.height - image.height, before: .top, after: .bottom)
        return Extension(canvas: canvas, placement: [left, top, left + image.width, top + image.height])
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
    /// A new image drawn from `prompt` that keeps the pose or the layout of `image`.
    case follow(prompt: String, image: Int, keep: GuideKind)
    /// With an `area`, the one the user marked on the image, only that area is repainted.
    case edit(instruction: String, target: String?, image: Int, strength: EditStrength = .full, area: MarkedArea? = nil)
    case swapFace(targetImage: Int, faceImage: Int)
    case compose(instruction: String, images: [Int], aspectRatio: AspectRatio?)
    /// The image on the canvas with more room around it, at `aspectRatio` or toward `side`: the picture
    /// stays as it is and `scene` is what the new space shows.
    case extend(scene: String, aspectRatio: AspectRatio?, side: ImageSide?)
    /// A batch of takes on the current image: same prompt and shape, different seeds.
    case moreLikeThis(count: Int)
    /// The image on the canvas at a higher quality: a draft drawn again in full, any other image enlarged.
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
        case .follow(_, _, .pose): "Here is your new image, in the same pose as the picture."
        case .follow(_, _, .layout): "Here is your new image, with the same layout as the picture."
        case .finish: "Here it is in high quality: the same image, enlarged."
        case .edit(_, _, _, _, .some): "Done: only the area you marked has changed."
        case .edit: "Done, the image is updated."
        case .extend: "Here it is with more room: the picture is the same, and the scene goes on around it."
        case .swapFace: "Done, the face is swapped."
        case .compose: "Here is the combined image."
        case .moreLikeThis(let count):
            "Here are \(count) more takes of the image. Tap the one you like to put it on the canvas."
        }
    }
}

extension AssistantAction {
    /// The action that draws this one's draft again in full: the same prompt at standard quality.
    /// `nil` when this action did not draw a draft.
    var finished: AssistantAction? {
        guard case .generate(let prompt, let style, let ratio, .draft, _) = self else { return nil }
        return .generate(prompt: prompt, style: style, aspectRatio: ratio)
    }

    /// This action carried out on the area the user marked: an edit then repaints only that area, and keeps
    /// it when it is replayed. Every other action ignores the mark.
    func confined(to area: MarkedArea?) -> AssistantAction {
        guard let area, case .edit(let instruction, _, let image, let strength, _) = self else { return self }
        return .edit(instruction: instruction, target: nil, image: image, strength: strength, area: area)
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
                name: "follow_image",
                description: "Create a new image that keeps the pose or the layout of a picture and takes everything else from the prompt.",
                properties: [
                    "image": ["type": "integer", "description": "The picture to follow: an upload number, or 0 for the canvas."],
                    "keep": ["type": "string", "enum": .array(GuideKind.allCases.map { .string($0.rawValue) })],
                    "prompt": ["type": "string", "description": "The full English prompt of the new image, written for the photorealistic model."],
                ],
                required: ["image", "keep", "prompt"]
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
                name: "extend_image",
                description: "Give the image on the canvas another shape or more room around it: the picture stays as it is and the scene continues into the new space.",
                properties: [
                    "scene": ["type": "string", "description": "English: what the new space shows, continuing the picture, e.g. \"more of the cloudy sky above the mountains\"."],
                    "aspect_ratio": ["type": "string", "enum": ratios, "description": "Only when the user names a shape or says where the image will be used. Leave it out otherwise."],
                    "side": ["type": "string", "enum": .array((["all"] + ImageSide.allCases.map(\.rawValue)).map { .string($0) })],
                ],
                required: ["scene", "side"]
            ),
            function(
                name: "more_like_this",
                description: "Draw a batch of alternative takes of the image on the canvas: same prompt and shape, different seeds.",
                properties: [:],
                required: []
            ),
            function(
                name: "finish_image",
                description: "Bring the image or the uploaded photo that the canvas shows to a higher quality: a draft is drawn again in full, any other image is enlarged and stays the same picture.",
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
        case "follow_image":
            guard let prompt = arguments["prompt"]?.string, !prompt.isEmpty else { return nil }
            return .follow(
                prompt: prompt,
                image: arguments["image"]?.int ?? 0,
                keep: arguments["keep"]?.string.flatMap(GuideKind.init) ?? .layout
            )
        case "edit_image":
            guard let instruction = arguments["instruction"]?.string, !instruction.isEmpty else { return nil }
            let target = arguments["target"]?.string?.trimmingCharacters(in: .whitespaces)
            return .edit(
                instruction: instruction,
                target: target?.isEmpty == false ? target : nil,
                image: arguments["image"]?.int ?? 0,
                strength: arguments["subtle"] == .bool(true) ? .subtle : .full,
                // Set by the app from the user's mark, never by the language model: read back from storage.
                area: arguments["area"]?.array.flatMap { MarkedArea(edges: $0.compactMap(\.number)) }
            )
        case "extend_image":
            return .extend(
                scene: arguments["scene"]?.string ?? "",
                aspectRatio: arguments["aspect_ratio"]?.string.flatMap(AspectRatio.init),
                side: arguments["side"]?.string.flatMap(ImageSide.init)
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
        case .follow: "follow_image"
        case .edit: "edit_image"
        case .swapFace: "swap_face"
        case .compose: "compose_images"
        case .extend: "extend_image"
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
        case .follow(let prompt, let image, let keep):
            return ["prompt": .string(prompt), "image": .number(Double(image)), "keep": .string(keep.rawValue)]
        case .edit(let instruction, let target, let image, let strength, let area):
            var arguments: [String: JSONValue] = [
                "instruction": .string(instruction),
                "image": .number(Double(image)),
            ]
            if let target { arguments["target"] = .string(target) }
            if strength == .subtle { arguments["subtle"] = .bool(true) }
            if let area { arguments["area"] = .array(area.edges.map { .number($0) }) }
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
        case .extend(let scene, let ratio, let side):
            var arguments: [String: JSONValue] = ["scene": .string(scene)]
            if let ratio { arguments["aspect_ratio"] = .string(ratio.rawValue) }
            if let side { arguments["side"] = .string(side.rawValue) }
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
