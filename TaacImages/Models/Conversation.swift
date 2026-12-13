import Foundation

/// One chat about one image and its successive versions.
struct Conversation: Identifiable, Codable, Equatable {
    var id = UUID()
    var createdAt = Date()
    var messages: [ChatMessage] = []
    var versions: [ImageVersion] = []
    /// The version shown on the canvas, and the one edits apply to.
    var selectedVersionID: UUID?
    /// The short name the language model gave the conversation, set from its first message.
    var shortTitle: String?
    /// The one-line description the language model wrote under the title.
    var shortDescription: String?
    /// The seed the user picked for this conversation's generations, once they typed one.
    var fixedSeed: Int?
    /// Whether generations reuse `fixedSeed` instead of drawing a new seed each time.
    var seedLocked: Bool = false

    var selectedVersion: ImageVersion? {
        versions.first { $0.id == selectedVersionID }
    }

    /// Every image the user uploaded, in upload order. Their 1-based position is their number in the chat.
    var attachments: [Attachment] {
        messages.flatMap(\.attachments)
    }

    /// The file on the canvas: the selected version or, before any exists, the photo uploaded last.
    var canvasFileName: String? {
        selectedVersion?.fileName ?? attachments.last?.fileName
    }

    /// Shown in the sidebar: the generated title, or the first thing the user asked for.
    var title: String {
        shortTitle ?? messages.first { $0.role == .user && !$0.text.isEmpty }?.text ?? "New image"
    }
}

extension Conversation {
    /// Conversations stored before titles, descriptions and seeds existed decode with them missing.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        createdAt = try fields.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        messages = try fields.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        versions = try fields.decodeIfPresent([ImageVersion].self, forKey: .versions) ?? []
        selectedVersionID = try fields.decodeIfPresent(UUID.self, forKey: .selectedVersionID)
        shortTitle = try fields.decodeIfPresent(String.self, forKey: .shortTitle)
        shortDescription = try fields.decodeIfPresent(String.self, forKey: .shortDescription)
        fixedSeed = try fields.decodeIfPresent(Int.self, forKey: .fixedSeed)
        seedLocked = try fields.decodeIfPresent(Bool.self, forKey: .seedLocked) ?? false
    }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user, assistant
    }

    var id = UUID()
    let role: Role
    let text: String
    /// Images the user uploaded with this message.
    var attachments: [Attachment] = []
    /// The steps the assistant took for this message, kept collapsed under the bubble.
    var steps: [TimelineStep] = []
    /// The batch of alternative takes drawn for this message, shown as a grid to choose from.
    var variantBatch: VariantBatch?
    /// The area the user marked on the canvas for this message: what "this" and "here" point at.
    var mark: CanvasMark?
}

extension ChatMessage {
    /// Messages stored before attachments, steps, batches and marks existed decode with them missing.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        role = try fields.decode(Role.self, forKey: .role)
        text = try fields.decode(String.self, forKey: .text)
        attachments = try fields.decodeIfPresent([Attachment].self, forKey: .attachments) ?? []
        steps = try fields.decodeIfPresent([TimelineStep].self, forKey: .steps) ?? []
        variantBatch = try fields.decodeIfPresent(VariantBatch.self, forKey: .variantBatch)
        mark = try fields.decodeIfPresent(CanvasMark.self, forKey: .mark)
    }
}

/// An area the user marked on the image on the canvas, sent with their message.
struct CanvasMark: Codable, Equatable {
    /// The image file the area was marked on.
    let fileName: String
    let area: MarkedArea
}

/// A batch of alternative takes of one image, drawn in a single turn and offered as a grid.
/// None of its takes joins the version strip; the chosen one is promoted to a version when picked.
struct VariantBatch: Identifiable, Codable, Equatable {
    var id = UUID()
    /// The version the takes were drawn from, and the one the chosen take copies.
    let parentVersionID: UUID
    /// The take the user picked, once they picked one. Only one take per batch can be picked.
    var chosenID: UUID?
    let items: [Variant]

    /// One take in the batch: its file and the seed it was rendered with.
    struct Variant: Identifiable, Codable, Equatable {
        var id = UUID()
        let fileName: String
        let seed: Int
        /// The prompt the take was drawn from, when it is not the parent's own.
        var prompt: String?
    }
}

/// An image file stored in the conversation's folder.
struct Attachment: Identifiable, Codable, Equatable {
    var id = UUID()
    let fileName: String
}

/// One generated or edited state of the conversation's image.
struct ImageVersion: Identifiable, Codable, Equatable {
    var id = UUID()
    let fileName: String
    /// What the image shows, in English: fed back to the language model on later turns.
    let description: String
    /// The prompt or instruction the generation was asked to carry out.
    var prompt: String = ""
    /// The seed it was rendered with. `nil` for versions stored before seeds were kept.
    var seed: Int?
    /// The pixel size it was rendered at. `nil` for versions stored before sizes were kept.
    var size: PixelSize?
    /// The images it read — uploads or the image it edited — as file names in the conversation folder.
    var inputFiles: [String] = []
    /// The tool call that created it, so the same action can be replayed for more takes.
    /// `nil` for versions stored before actions were kept.
    var action: AssistantAction?
}

extension ImageVersion {
    /// Whether the image is a quick draft, which the assistant can finish at full quality.
    var isDraft: Bool {
        if case .generate(_, _, _, .draft, _) = action { true } else { false }
    }

    /// Versions stored before `prompt`, `seed`, `size`, `inputFiles` and `action` existed decode with them missing.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        fileName = try fields.decode(String.self, forKey: .fileName)
        description = try fields.decode(String.self, forKey: .description)
        prompt = try fields.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        seed = try fields.decodeIfPresent(Int.self, forKey: .seed)
        size = try fields.decodeIfPresent(PixelSize.self, forKey: .size)
        inputFiles = try fields.decodeIfPresent([String].self, forKey: .inputFiles) ?? []
        action = try fields.decodeIfPresent(AssistantAction.self, forKey: .action)
    }
}
