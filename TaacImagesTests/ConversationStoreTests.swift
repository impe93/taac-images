import Foundation
import Testing
@testable import TaacImages

struct ConversationStoreTests {
    @Test func conversationsSurviveARestart() {
        let root = Fixture.folder()
        let store = ConversationStore(root: root)
        let id = store.create().id
        store.update(id) { $0.messages.append(ChatMessage(role: .user, text: "A red fox")) }

        let reopened = ConversationStore(root: root)
        #expect(reopened.conversations.map(\.id) == [id])
        #expect(reopened.selected?.title == "A red fox")
    }

    @Test func anUntouchedConversationIsReusedInsteadOfPilingUp() {
        let store = ConversationStore(root: Fixture.folder())
        let first = store.create()
        #expect(store.create().id == first.id)

        store.update(first.id) { $0.messages.append(ChatMessage(role: .user, text: "Hi")) }
        #expect(store.create().id != first.id)
        #expect(store.conversations.count == 2)
        #expect(store.selectedID == store.conversations.first?.id)
    }

    @Test func deletingRemovesTheFilesAndSelectsTheNextConversation() {
        let store = ConversationStore(root: Fixture.folder())
        let older = store.create().id
        store.update(older) { $0.messages.append(ChatMessage(role: .user, text: "One")) }
        let newer = store.create().id
        store.update(newer) { $0.messages.append(ChatMessage(role: .user, text: "Two")) }

        store.delete(newer)
        #expect(store.selectedID == older)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: newer).path))
    }

    @Test func importedPhotosAreScaledDownToWhatTheModelsNeed() throws {
        let store = ConversationStore(root: Fixture.folder())
        let id = store.create().id
        let photo = Fixture.image(width: 4096, height: 1024, in: Fixture.folder())

        let attachment = try store.importImage(at: photo, into: id)
        let imported = store.folder(for: id).appending(path: attachment.fileName)
        #expect(ConversationStore.pixelSize(of: imported) == PixelSize(width: 2048, height: 512))
    }

    @Test func theCanvasShowsTheSelectedVersionOrTheLatestUpload() {
        var conversation = Conversation()
        #expect(conversation.canvasFileName == nil)

        conversation.messages = [ChatMessage(role: .user, text: "Edit this", attachments: [Attachment(fileName: "upload.png")])]
        #expect(conversation.canvasFileName == "upload.png")

        let version = ImageVersion(fileName: "version.png", description: "")
        conversation.versions = [version]
        conversation.selectedVersionID = version.id
        #expect(conversation.canvasFileName == "version.png")
    }

    @Test func titlesAndSeedsSurviveARestart() throws {
        let root = Fixture.folder()
        let store = ConversationStore(root: root)
        let id = store.create().id
        store.update(id) {
            $0.shortTitle = "Manga fox"
            $0.shortDescription = "A manga-style fox"
            $0.fixedSeed = 4242
            $0.seedLocked = true
            $0.versions.append(ImageVersion(
                fileName: "image.png", description: "A fox", prompt: "A fox",
                seed: 4242, size: PixelSize(width: 1024, height: 1024), inputFiles: ["upload.png"]
            ))
        }

        let reopened = ConversationStore(root: root)
        let conversation = try #require(reopened.conversations.first)
        #expect(conversation.shortTitle == "Manga fox")
        #expect(conversation.shortDescription == "A manga-style fox")
        #expect(conversation.fixedSeed == 4242)
        #expect(conversation.seedLocked)
        let version = try #require(conversation.versions.first)
        #expect(version.prompt == "A fox")
        #expect(version.seed == 4242)
        #expect(version.size == PixelSize(width: 1024, height: 1024))
        #expect(version.inputFiles == ["upload.png"])
    }

    @Test func batchesAndActionsSurviveARestart() throws {
        let root = Fixture.folder()
        let store = ConversationStore(root: root)
        let id = store.create().id
        let versionID = UUID()
        let firstVariantID = UUID()
        store.update(id) {
            $0.versions.append(ImageVersion(
                id: versionID,
                fileName: "image.png",
                description: "A fox",
                prompt: "A manga fox",
                action: .generate(prompt: "A manga fox", style: .illustration, aspectRatio: .square)
            ))
            $0.messages.append(ChatMessage(
                role: .assistant,
                text: "Here are four more takes.",
                variantBatch: VariantBatch(
                    parentVersionID: versionID,
                    chosenID: firstVariantID,
                    items: [
                        VariantBatch.Variant(id: firstVariantID, fileName: "variant-1.png", seed: 111),
                        VariantBatch.Variant(fileName: "variant-2.png", seed: 222),
                    ]
                )
            ))
        }

        let reopened = ConversationStore(root: root)
        let conversation = try #require(reopened.conversations.first)
        let version = try #require(conversation.versions.first)
        #expect(version.action == .generate(prompt: "A manga fox", style: .illustration, aspectRatio: .square))
        let batch = try #require(conversation.messages.first?.variantBatch)
        #expect(batch.parentVersionID == versionID)
        #expect(batch.chosenID == firstVariantID)
        #expect(batch.items.map(\.fileName) == ["variant-1.png", "variant-2.png"])
        #expect(batch.items.map(\.seed) == [111, 222])
    }

    @Test func conversationsStoredBeforeTitlesAndSeedsStillLoad() throws {
        let root = Fixture.folder()
        let id = UUID()
        let versionID = UUID()
        let folder = root.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The shape conversation.json had before titles, descriptions and seeds existed.
        let json = """
            {"id": "\(id.uuidString)",
             "messages": [{"id": "\(UUID().uuidString)", "role": "user", "text": "A red fox", "attachments": []}],
             "versions": [{"id": "\(versionID.uuidString)", "fileName": "image.png", "description": "A fox"}],
             "selectedVersionID": "\(versionID.uuidString)"}
            """
        try #require(json.data(using: .utf8)).write(to: folder.appending(path: "conversation.json"))

        let store = ConversationStore(root: root)
        let conversation = try #require(store.conversations.first)
        #expect(conversation.shortTitle == nil)
        #expect(conversation.shortDescription == nil)
        #expect(conversation.fixedSeed == nil)
        #expect(conversation.seedLocked == false)
        #expect(conversation.messages.first?.variantBatch == nil)
        let version = try #require(conversation.versions.first)
        #expect(version.prompt == "")
        #expect(version.seed == nil)
        #expect(version.size == nil)
        #expect(version.inputFiles.isEmpty)
        #expect(version.action == nil)
    }
}
