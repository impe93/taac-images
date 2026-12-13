import Foundation

/// A request the embedded engine executes. Encoded as one JSON line, tagged with `name`.
protocol EngineOperation: Encodable {
    static var name: String { get }
}

/// Downloads a model repository into the models folder.
struct DownloadOperation: EngineOperation {
    static let name = "download"
    let repo: String
    /// The only files of the repository to download. `nil` for all of them.
    var files: [String]?
}

/// Loads the language model ahead of the first message.
struct WarmOperation: EngineOperation {
    static let name = "warm"
    let model: String
}

/// One turn of the language model: plain text, or a call to one of `tools`.
struct ChatOperation: EngineOperation {
    static let name = "chat"
    let model: String
    let messages: [Message]
    let tools: [JSONValue]

    struct Message: Encodable, Equatable {
        let role: String
        let content: String
        /// Photos the model looks at with this message. `nil` when the message is only text.
        var images: [Photo]?
    }

    struct Photo: Encodable, Equatable {
        /// What the text calls the photo: "image 1".
        let label: String
        /// Absolute path.
        let path: String
        /// An area the user marked on the photo, as `MarkedArea.edges`: the model sees it outlined.
        var area: [Double]?
    }
}

/// Text-to-image.
struct GenerateOperation: EngineOperation, Equatable {
    static let name = "generate"
    let model: String
    let family: String
    let prompt: String
    let width: Int
    let height: Int
    let steps: Int
    let seed: Int
    let output: String
}

/// Text-to-image that follows `guide`: a picture the app drew of what the new image keeps of another one,
/// the skeleton of a pose, the lines of a drawing or the depth of a photo, light on black.
struct FollowOperation: EngineOperation, Equatable {
    static let name = "follow"
    /// The generation model that draws the image.
    let model: String
    /// The control network that holds the drawing to the guide.
    let controlNet: String
    let prompt: String
    /// Absolute path of the guide, `width` by `height`.
    let guide: String
    /// How strictly the drawing is held to the guide, from 0 to 1.
    let strength: Double
    let width: Int
    let height: Int
    let steps: Int
    let seed: Int
    let output: String

    private enum CodingKeys: String, CodingKey {
        case model, controlNet = "control_net", prompt, guide, strength, width, height, steps, seed, output
    }
}

/// Instruction-based edit of `images[0]`, with further images as references.
struct EditOperation: EngineOperation, Equatable {
    static let name = "edit"
    let model: String
    let prompt: String
    /// Absolute paths; the prompt refers to them as "image 1", "image 2", ...
    let images: [String]
    /// When set, only this region of `images[0]` is repainted; every other pixel is kept.
    let maskTarget: String?
    /// The area the user marked, as `MarkedArea.edges`: only it is repainted, and the result is `images[0]`
    /// at its own size, `width` by `height`, with the area drawn again. Takes the place of `maskTarget`.
    var area: [Double]?
    /// The share of its schedule the model runs, up to 1: below 1 it starts from `images[0]` and changes it less.
    var strength: Double = 1
    /// When set, the model compares its result with the prompt and draws it once more if the change is missing.
    var verify = false
    let width: Int
    let height: Int
    let steps: Int
    let seed: Int
    let output: String

    private enum CodingKeys: String, CodingKey {
        case model, prompt, images, maskTarget = "mask_target", area, strength, verify, width, height, steps, seed, output
    }
}

/// Gives `image` more room: placed at `placement` on a canvas of `width` by `height`, the space around it
/// is filled following `prompt`, and the image itself is kept.
struct ExtendOperation: EngineOperation, Equatable {
    static let name = "extend"
    let model: String
    let prompt: String
    /// Absolute path.
    let image: String
    let width: Int
    let height: Int
    /// Where the image sits on the canvas, in pixels: left, top, right, bottom.
    let placement: [Int]
    let steps: Int
    let seed: Int
    let output: String
}

/// Enlarges `image` to `width` by `height` and keeps what it shows.
struct UpscaleOperation: EngineOperation, Equatable {
    static let name = "upscale"
    let model: String
    /// Absolute path.
    let image: String
    let width: Int
    let height: Int
    let seed: Int
    let output: String
}

/// What the engine reports while an operation runs.
struct EngineProgress: Equatable {
    enum Stage: String, Decodable {
        case downloading, loading, thinking, rendering
    }

    let stage: Stage
    /// 0...1 when the stage can measure itself.
    let fraction: Double?
}

/// What an operation returns.
struct EngineResult: Decodable, Equatable {
    var text: String?
    var toolCall: ToolCall?
    /// How the check of a verified edit went.
    var check: EditCheck?

    struct ToolCall: Decodable, Equatable {
        let name: String
        let arguments: JSONValue
    }

    private enum CodingKeys: String, CodingKey {
        case text, toolCall = "tool_call", check
    }
}

/// What came of comparing an edit with its instruction.
enum EditCheck: String, Decodable {
    case passed
    /// The change was missing, and a second attempt from another seed brought it out.
    case retried
    /// The change was missing from the second attempt too.
    case failed
}

/// The local inference engine: language model, image models and downloads.
protocol Engine: AnyObject {
    func run(
        _ operation: some EngineOperation,
        onProgress: @escaping (EngineProgress) -> Void
    ) async throws -> EngineResult

    /// Stops whatever is running. Pending operations fail with `CancellationError`.
    func cancelAll()
}

extension Engine {
    func run(_ operation: some EngineOperation) async throws -> EngineResult {
        try await run(operation, onProgress: { _ in })
    }

    /// What the language model writes for `brief` under `instructions`, with no tool to call: a prompt the app
    /// asked it for.
    func write(_ brief: String, following instructions: String, using model: LanguageModel) async throws -> String {
        let operation = ChatOperation(
            model: model.id,
            messages: [
                ChatOperation.Message(role: "system", content: instructions),
                ChatOperation.Message(role: "user", content: brief),
            ],
            tools: []
        )
        let text = (try await run(operation).text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw EngineError(message: "The assistant did not write the prompt of the image. Try again.")
        }
        return text
    }
}

struct EngineError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}
