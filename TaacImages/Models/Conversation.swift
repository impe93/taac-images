import Foundation

/// One chat about one image and its successive versions.
struct Conversation: Identifiable, Codable, Equatable {
    var id = UUID()
    var createdAt = Date()
    var messages: [ChatMessage] = []
    var versions: [ImageVersion] = []
    /// The version shown on the canvas, and the one edits apply to.
    var selectedVersionID: UUID?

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

    /// Shown in the sidebar: the first thing the user asked for.
    var title: String {
        messages.first { $0.role == .user && !$0.text.isEmpty }?.text ?? "New image"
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
}
