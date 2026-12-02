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
}
