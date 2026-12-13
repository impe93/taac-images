import Foundation
import Testing
@testable import TaacImages

struct AssistantTests {
    private let catalog = ModelCatalog.standard
    private var languageModel: LanguageModel { catalog.languageModels[0] }
    private let folder = URL(filePath: "/conversation")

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
            .respond(to: conversation("Una volpe rossa"), using: languageModel, folder: folder)

        #expect(decision == .act(.generate(prompt: "A red fox in the snow", style: .photorealistic, aspectRatio: .landscape)))
        let request = try #require(engine.operations(of: ChatOperation.self).first)
        #expect(request.model == languageModel.id)
        #expect(request.tools.count == AssistantTools.definitions(styles: ImageStyle.allCases).count)
    }

    @Test func plainTextIsAReply() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = EngineResult(text: " What should the image show? ")
        let decision = try await Assistant(engine: engine, catalog: catalog)
            .respond(to: conversation("Make an image"), using: languageModel, folder: folder)
        #expect(decision == .reply("What should the image show?"))
    }

    @Test func anEmptyAnswerIsAnError() async {
        let assistant = Assistant(engine: FakeEngine(), catalog: catalog)
        await #expect(throws: EngineError.self) {
            try await assistant.respond(to: conversation("Hello"), using: languageModel, folder: folder)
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

        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.map(\.role) == ["system", "user", "assistant", "user"])
        #expect(messages[1].content == "A fox")
        #expect(messages[3].content == """
            [Current images — image 0, on the canvas: A red fox in the snow. \
            Photos uploaded by the user: image 1 (uploaded with this message).]

            Use this face
            """)
    }

    @Test func theLatestMessageShowsEveryUploadedPhoto() {
        var conversation = conversation("Use this face", "Which person should get it?")
        conversation.messages[0].attachments = [Attachment(fileName: "face.png")]
        conversation.messages.append(
            ChatMessage(role: .user, text: "The one in this photo", attachments: [Attachment(fileName: "group.png")])
        )

        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.map(\.images) == [nil, nil, nil, [
            ChatOperation.Photo(label: "image 1", path: "/conversation/face.png"),
            ChatOperation.Photo(label: "image 2", path: "/conversation/group.png"),
        ]])
        #expect(messages[0].content == Assistant.systemPrompt(catalog: catalog, showsPhotos: true))
    }

    @Test func withoutUploadsNothingIsShown() {
        let messages = Assistant.messages(for: conversation("A fox"), catalog: catalog, folder: folder)
        #expect(messages.allSatisfy { $0.images == nil })
        #expect(messages[0].content == Assistant.systemPrompt(catalog: catalog, showsPhotos: false))
    }

    @Test func aDraftOnTheCanvasIsStated() {
        func state(_ quality: RenderQuality) -> String {
            var conversation = conversation("A fox", "Here it is.", "Nice")
            let version = ImageVersion(
                fileName: "fox.png", description: "A red fox",
                action: .generate(prompt: "A red fox", style: .illustration, aspectRatio: .square, quality: quality)
            )
            conversation.versions = [version]
            conversation.selectedVersionID = version.id
            return Assistant.state(of: conversation)
        }
        #expect(state(.draft).contains("image 0, on the canvas, a quick draft: A red fox."))
        #expect(state(.standard).contains("image 0, on the canvas: A red fox."))
    }

    @Test func theInstructionsCoverShapeQualityAndCount() {
        let prompt = Assistant.systemPrompt(catalog: catalog, showsPhotos: false)
        for ratio in AspectRatio.allCases {
            #expect(prompt.contains(ratio.rawValue))
        }
        for quality in RenderQuality.allCases {
            #expect(prompt.contains(quality.rawValue))
        }
        #expect(prompt.contains("- `count`:"))
        #expect(prompt.contains("`subtle`"))
        #expect(prompt.contains("- finish_image:"))
        #expect(prompt.contains("- extend_image:"))
        #expect(prompt.contains("- follow_image:"))
        #expect(prompt.contains("`keep` is pose when"))
        #expect(prompt.contains("and layout for anything else"))
    }

    @Test func aPoseInAPhotoIsFollowedNotDescribed() {
        let sighted = Assistant.systemPrompt(catalog: catalog, showsPhotos: true)
        #expect(sighted.contains("A pose, a sketch or a layout is something words cannot pin down: use follow_image."))
        #expect(!sighted.contains("a kind of outfit, a pose"))
    }

    @Test func anEmptyCanvasIsStated() {
        #expect(Assistant.state(of: conversation("A fox")).contains("the canvas is empty (there is no image 0)"))
    }

    @Test func aCanvasThatShowsAnUploadedPhotoIsStated() {
        var conversation = conversation("Make it high quality")
        conversation.messages[0].attachments = [Attachment(fileName: "photo.png")]
        #expect(Assistant.state(of: conversation).contains(
            "the canvas shows the photo uploaded last (there is no image 0). Photos uploaded by the user: image 1"
        ))
    }

    @Test func onlyRecentTurnsAreSent() {
        let texts = (1...30).map { "Message \($0)" }
        var conversation = Conversation()
        conversation.messages = texts.map { ChatMessage(role: .user, text: $0) }
        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.count == 13)
        #expect(messages.last?.content.hasSuffix("Message 30") == true)
    }

    @Test func theInstructionsDescribeEveryStyleAndItsModel() {
        let prompt = Assistant.systemPrompt(catalog: catalog, showsPhotos: false)
        #expect(prompt.contains("- photorealistic, for photographs"))
        #expect(prompt.contains("- illustration, for anime, manga"))
        #expect(prompt.contains("Anima Turbo"))
    }

    @Test func theInstructionsListEveryModelsPromptRules() {
        let prompt = Assistant.systemPrompt(catalog: catalog, showsPhotos: false)
        let guides = catalog.generationModels.map(\.promptGuide) + [catalog.editModel.promptGuide]
        for rule in guides.flatMap({ $0.split(separator: "\n") }) {
            #expect(prompt.contains("  - \(rule)\n"))
        }
        #expect(prompt.contains("carried out by \(catalog.editModel.descriptor.name)"))
    }

    @Test func aMarkedAreaIsShownOutlinedOnTheImageItWasMarkedOn() {
        var conversation = conversation("A living room", "Here it is.")
        let version = ImageVersion(fileName: "room.png", description: "A living room with a floor lamp")
        conversation.versions = [version]
        conversation.selectedVersionID = version.id
        let area = MarkedArea(left: 0.6, top: 0, right: 0.8, bottom: 0.66)
        conversation.messages.append(
            ChatMessage(role: .user, text: "Remove this", mark: CanvasMark(fileName: "room.png", area: area))
        )

        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.last?.images == [
            ChatOperation.Photo(label: "image 0 with the marked area", path: "/conversation/room.png", area: area.edges)
        ])
        #expect(messages.last?.content.contains(
            "Photos uploaded by the user: none. The user marked an area of image 0: \"this\", \"here\" and \"there\" mean that area.]"
        ) == true)
        #expect(messages[0].content == Assistant.systemPrompt(catalog: catalog, showsPhotos: false, markedImage: 0))
        #expect(messages[0].content.contains("## The marked area\nThe user marked an area of image 0."))
    }

    @Test func aMarkOnAnUploadedPhotoNamesThatPhoto() {
        var conversation = conversation("Remove this")
        conversation.messages[0].attachments = [Attachment(fileName: "a.png"), Attachment(fileName: "b.png")]
        conversation.messages[0].mark = CanvasMark(fileName: "b.png", area: MarkedArea(left: 0, top: 0, right: 1, bottom: 1))

        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.last?.images?.map(\.label) == ["image 1", "image 2", "image 2 with the marked area"])
        #expect(messages.last?.content.contains("The user marked an area of image 2") == true)
    }

    @Test func anOlderMarkIsNotShownAgain() {
        var conversation = conversation("Remove this", "Done.", "Now make it night")
        conversation.messages[0].mark = CanvasMark(fileName: "room.png", area: MarkedArea(left: 0, top: 0, right: 1, bottom: 1))

        let messages = Assistant.messages(for: conversation, catalog: catalog, folder: folder)
        #expect(messages.allSatisfy { $0.images == nil })
        #expect(messages[0].content == Assistant.systemPrompt(catalog: catalog, showsPhotos: false))
        #expect(!messages[0].content.contains("marked"))
    }

    @Test func theInstructionsMentionSightOnlyWhenPhotosAreShown() {
        let blind = Assistant.systemPrompt(catalog: catalog, showsPhotos: false)
        let sighted = Assistant.systemPrompt(catalog: catalog, showsPhotos: true)
        #expect(!blind.contains("You can see them"))
        #expect(sighted.contains("numbered in upload order. You can see them"))
        #expect(sighted.contains("placed into a scene."))
        #expect(sighted.contains("that is finish_image.\n- A photo can also be only a reference"))
        #expect(sighted.count > blind.count)
    }
}
