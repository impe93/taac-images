import Foundation
import Testing
@testable import TaacImages

struct AssistantTests {
    private let catalog = ModelCatalog.standard
    private var languageModel: LanguageModel { catalog.languageModels[0] }

    private func conversation(_ texts: String...) -> Conversation {
        var conversation = Conversation()
        conversation.messages = texts.enumerated().map { index, text in
            ChatMessage(role: index.isMultiple(of: 2) ? .user : .assistant, text: text)
        }
        return conversation
    }

    @Test func aToolCallBecomesAnAction() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A red fox in the snow", "style": "photorealistic", "aspect_ratio": "4:3",
        ])
        let decision = try await Assistant(engine: engine, catalog: catalog)
            .respond(to: conversation("Una volpe rossa"), using: languageModel)

        #expect(decision == .act(.generate(prompt: "A red fox in the snow", style: .photorealistic, aspectRatio: .landscape)))
        let request = try #require(engine.operations(of: ChatOperation.self).first)
        #expect(request.model == languageModel.id)
        #expect(request.tools.count == 4)
    }

    @Test func plainTextIsAReply() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = EngineResult(text: " What should the image show? ")
        let decision = try await Assistant(engine: engine, catalog: catalog)
            .respond(to: conversation("Make an image"), using: languageModel)
        #expect(decision == .reply("What should the image show?"))
    }

    @Test func anEmptyAnswerIsAnError() async {
        let assistant = Assistant(engine: FakeEngine(), catalog: catalog)
        await #expect(throws: EngineError.self) {
            try await assistant.respond(to: conversation("Hello"), using: languageModel)
        }
    }

    @Test func theLatestMessageCarriesTheStateOfTheImages() {
        var conversation = conversation("A fox", "Here it is.")
        let version = ImageVersion(fileName: "fox.png", description: "A red fox in the snow")
        conversation.versions = [version]
        conversation.selectedVersionID = version.id
        conversation.messages.append(
            ChatMessage(role: .user, text: "Use this face", attachments: [Attachment(fileName: "face.png")])
        )

        let messages = Assistant.messages(for: conversation, catalog: catalog)
        #expect(messages.map(\.role) == ["system", "user", "assistant", "user"])
        #expect(messages[1].content == "A fox")
        #expect(messages[3].content == """
            [Current images — image 0, on the canvas: A red fox in the snow. \
            Photos uploaded by the user: image 1 (uploaded with this message).]

            Use this face
            """)
    }

    @Test func anEmptyCanvasIsStated() {
        #expect(Assistant.state(of: conversation("A fox")).contains("the canvas is empty"))
    }

    @Test func onlyRecentTurnsAreSent() {
        let texts = (1...30).map { "Message \($0)" }
        var conversation = Conversation()
        conversation.messages = texts.map { ChatMessage(role: .user, text: $0) }
        let messages = Assistant.messages(for: conversation, catalog: catalog)
        #expect(messages.count == 13)
        #expect(messages.last?.content.hasSuffix("Message 30") == true)
    }

    @Test func theInstructionsDescribeEveryStyleAndItsModel() {
        let prompt = Assistant.systemPrompt(catalog: catalog)
        #expect(prompt.contains("- photorealistic, for photographs"))
        #expect(prompt.contains("- illustration, for anime, manga"))
        #expect(prompt.contains("Anima Turbo"))
    }

    @Test func theInstructionsListEveryModelsPromptRules() {
        let prompt = Assistant.systemPrompt(catalog: catalog)
        let guides = catalog.generationModels.map(\.promptGuide) + [catalog.editModel.promptGuide]
        for rule in guides.flatMap({ $0.split(separator: "\n") }) {
            #expect(prompt.contains("  - \(rule)\n"))
        }
        #expect(prompt.contains("carried out by \(catalog.editModel.descriptor.name)"))
    }
}
