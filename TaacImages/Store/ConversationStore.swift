import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// The user's conversations, kept on disk: one folder per conversation holding
/// `conversation.json` and every image that belongs to it.
@Observable
final class ConversationStore {
    /// Newest first.
    private(set) var conversations: [Conversation] = []
    var selectedID: UUID?

    private let root: URL
    private static let manifest = "conversation.json"

    init(root: URL) {
        self.root = root
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        conversations = folders
            .compactMap { try? Data(contentsOf: $0.appending(path: Self.manifest)) }
            .compactMap { try? JSONDecoder().decode(Conversation.self, from: $0) }
            .sorted { $0.createdAt > $1.createdAt }
        selectedID = conversations.first?.id
    }

    var selected: Conversation? {
        conversations.first { $0.id == selectedID }
    }

    func folder(for id: UUID) -> URL {
        root.appending(path: id.uuidString)
    }

    /// Selects an empty conversation: the newest one if nothing was said in it yet, otherwise a new one.
    @discardableResult
    func create() -> Conversation {
        if let newest = conversations.first, newest.messages.isEmpty {
            selectedID = newest.id
            return newest
        }
        let conversation = Conversation()
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
        return conversation
    }

    /// Changes a conversation and saves it.
    func update(_ id: UUID, _ change: (inout Conversation) -> Void) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        change(&conversations[index])
        save(conversations[index])
    }

    func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: folder(for: id))
        if selectedID == id {
            selectedID = conversations.first?.id
        }
    }

    /// Copies a user's image into the conversation as an upright PNG no larger than the models need.
    func importImage(at source: URL, into id: UUID) throws -> Attachment {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        let attachment = Attachment(fileName: "upload-\(UUID().uuidString).png")
        let destinationURL = folder(for: id).appending(path: attachment.fileName)
        try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, UTType.png.identifier as CFString, 1, nil)
        else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: source])
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: destinationURL])
        }
        return attachment
    }

    /// Pixel size of an image file, read from its header.
    static func pixelSize(of url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return PixelSize(width: width, height: height)
    }

    private func save(_ conversation: Conversation) {
        let folder = folder(for: conversation.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(conversation).write(to: folder.appending(path: Self.manifest), options: .atomic)
    }
}
