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
}

extension ChatMessage {
    /// Messages stored before attachments and steps existed decode with them missing.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        role = try fields.decode(Role.self, forKey: .role)
        text = try fields.decode(String.self, forKey: .text)
        attachments = try fields.decodeIfPresent([Attachment].self, forKey: .attachments) ?? []
        steps = try fields.decodeIfPresent([TimelineStep].self, forKey: .steps) ?? []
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
}

extension ImageVersion {
    /// Versions stored before `prompt`, `seed`, `size` and `inputFiles` existed decode with them missing.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        fileName = try fields.decode(String.self, forKey: .fileName)
        description = try fields.decode(String.self, forKey: .description)
        prompt = try fields.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        seed = try fields.decodeIfPresent(Int.self, forKey: .seed)
        size = try fields.decodeIfPresent(PixelSize.self, forKey: .size)
        inputFiles = try fields.decodeIfPresent([String].self, forKey: .inputFiles) ?? []
    }
}
