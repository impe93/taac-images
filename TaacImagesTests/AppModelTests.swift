import Foundation
import Testing
@testable import TaacImages

struct AppModelTests {
    private let catalog = ModelCatalog.standard

    /// A model that finished onboarding with the recommended language model.
    private func readyModel(engine: FakeEngine) -> AppModel {
        let model = Fixture.appModel(
            engine: engine,
            installed: catalog.imageModels + catalog.languageModels.map(\.descriptor)
        )
        model.languageModelID = model.recommendedLanguageModel.id
        return model
    }

    @Test func onboardingLastsUntilAModelIsChosenAndInstalled() async throws {
        let engine = FakeEngine()
        let model = Fixture.appModel(engine: engine)
        #expect(model.needsOnboarding)
        #expect(model.recommendedLanguageModel.descriptor.name == "Gemma 4 12B (Q4)")

        try await model.adopt(model.recommendedLanguageModel)
        #expect(!model.needsOnboarding)
        #expect(engine.operations(of: DownloadOperation.self).map(\.repo) == [
            "lmstudio-community/gemma-4-12B-it-MLX-4bit",
            "mflux-community/z-image-turbo-mflux-q8",
            "mflux-community/anima-turbo-mflux-q8",
            "alibaba-pai/Z-Image-Turbo-Fun-Controlnet-Union-2.1",
            "apple/coreml-depth-anything-v2-small",
            "mflux-community/qwen-image-2-1-turbo-mflux-q6",
            "numz/SeedVR2_comfyUI",
        ])
    }

    @Test func switchingLanguageModelDownloadsOnlyWhatIsMissing() async throws {
        let engine = FakeEngine()
        let model = Fixture.appModel(engine: engine, installed: catalog.imageModels + [catalog.languageModels[1].descriptor])
        model.languageModelID = catalog.languageModels[1].id

        try await model.adopt(catalog.languageModels[0])
        #expect(model.languageModel == catalog.languageModels[0])
        #expect(engine.operations(of: DownloadOperation.self).map(\.repo) == [catalog.languageModels[0].id])
    }

    @Test func aFailedDownloadKeepsTheCurrentLanguageModel() async {
        let engine = FakeEngine()
        let model = Fixture.appModel(engine: engine, installed: catalog.imageModels + [catalog.languageModels[1].descriptor])
        model.languageModelID = catalog.languageModels[1].id
        engine.error = EngineError(message: "Offline")

        await #expect(throws: EngineError.self) { try await model.adopt(catalog.languageModels[0]) }
        #expect(model.languageModel == catalog.languageModels[1])
        #expect(model.library.downloads.isEmpty)
    }

    @Test func warmingUpLoadsTheChosenLanguageModel() async {
        let engine = FakeEngine()
        let model = readyModel(engine: engine)

        await model.warmUp()
        #expect(engine.operations(of: WarmOperation.self).map(\.model) == [model.recommendedLanguageModel.id])
    }

    @Test func aQuestionFromTheAssistantIsAddedToTheChat() async {
        let engine = FakeEngine()
        engine.results["chat"] = EngineResult(text: "What should it show?")
        let model = readyModel(engine: engine)

        await model.send("Make an image")
        #expect(model.store.selected?.messages.map(\.text) == ["Make an image", "What should it show?"])
        #expect(model.store.selected?.versions.isEmpty == true)
        #expect(!model.isBusy)
    }

    @Test func aGenerationAddsAVersionAndPutsItOnTheCanvas() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)

        await model.send("A manga fox")
        let conversation = try #require(model.store.selected)
        let version = try #require(conversation.versions.first)
        #expect(conversation.selectedVersionID == version.id)
        #expect(conversation.messages.last?.text == "Here is your image.")
        #expect(model.canvasURL?.lastPathComponent == version.fileName)

        let operation = try #require(engine.operations(of: GenerateOperation.self).first)
        #expect(operation.family == "anima-turbo")
        #expect(operation.output == model.canvasURL?.path)
    }

    @Test func aMarkedAreaGoesOutWithTheMessageAndConfinesTheEdit() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A living room", "style": "photorealistic", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)
        await model.send("A living room")
        let canvas = try #require(model.store.selected?.canvasFileName)
        // The fake engine draws nothing: an image file stands in for the one on the canvas.
        let room = Fixture.image(width: 1024, height: 768, in: model.store.folder(for: try #require(model.store.selected?.id)))
        try FileManager.default.moveItem(at: room, to: try #require(model.canvasURL))

        let area = MarkedArea(left: 0.6, top: 0, right: 0.8, bottom: 0.66)
        model.isMarking = true
        model.draftMark = area
        engine.results["chat"] = Fixture.toolCall("edit_image", [
            "instruction": "Remove the floor lamp.", "target": "the lamp", "image": .number(0),
        ])
        await model.send("Remove this")

        #expect(!model.isMarking)
        #expect(model.draftMark == nil)
        let conversation = try #require(model.store.selected)
        #expect(conversation.messages[2].mark == CanvasMark(fileName: canvas, area: area))
        let request = try #require(engine.operations(of: ChatOperation.self).last)
        #expect(request.messages.last?.images?.first?.area == area.edges)

        let operation = try #require(engine.operations(of: EditOperation.self).first)
        #expect(operation.area == area.edges)
        #expect(operation.maskTarget == nil)
        #expect((operation.width, operation.height) == (1024, 768))
        #expect(conversation.versions.last?.action == .edit(instruction: "Remove the floor lamp.", target: nil, image: 0, area: area))
        #expect(conversation.messages.last?.text == "Done: only the area you marked has changed.")
    }

    @Test func stoppingMarkingDropsTheMark() {
        let model = readyModel(engine: FakeEngine())
        model.isMarking = true
        model.draftMark = MarkedArea(left: 0, top: 0, right: 0.5, bottom: 0.5)
        model.isMarking = false
        #expect(model.draftMark == nil)
    }

    @Test func anExtensionGivesTheCanvasImageMoreRoom() async throws {
        let engine = FakeEngine()
        let model = readyModel(engine: engine)
        model.attach([Fixture.image(width: 1024, height: 1024, in: Fixture.folder())])
        engine.results["chat"] = Fixture.toolCall("extend_image", ["scene": "More of the beach.", "aspect_ratio": "16:9"])

        await model.send("Make it horizontal for YouTube")
        let operation = try #require(engine.operations(of: ExtendOperation.self).first)
        #expect((operation.width, operation.height) == (1344, 768))
        #expect(operation.placement == [288, 0, 1056, 768])
        let conversation = try #require(model.store.selected)
        #expect(conversation.versions.first?.size == PixelSize(width: 1344, height: 768))
        #expect(conversation.messages.last?.text == AssistantAction.extend(scene: "", aspectRatio: nil, side: nil).confirmation)
    }

    @Test func aPictureToFollowBecomesAGuideBeforeTheImageIsDrawn() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Astronaut", summary: "An astronaut in a friend's pose"),
            Fixture.toolCall("follow_image", ["prompt": "The man is replaced by an astronaut.", "image": .number(1), "keep": "pose"]),
            EngineResult(text: "An astronaut leaping above the moon."),
        ]
        let guides = FakeGuides()
        let model = Fixture.appModel(
            engine: engine,
            guides: guides,
            installed: catalog.imageModels + catalog.languageModels.map(\.descriptor)
        )
        model.languageModelID = model.recommendedLanguageModel.id
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])

        await model.send("Same pose, but an astronaut on the moon")
        let conversation = try #require(model.store.selected)
        let upload = try #require(conversation.attachments.first)
        let operation = try #require(engine.operations(of: FollowOperation.self).first)
        let drawn = try #require(guides.drawn.first)
        #expect(drawn.keep == .pose)
        #expect(drawn.picture == model.store.folder(for: conversation.id).appending(path: upload.fileName))
        #expect(drawn.size == PixelSize(width: 1184, height: 896))
        #expect(drawn.output.path == operation.guide)
        #expect((operation.width, operation.height) == (1184, 896))
        // The guide is only the network's input: nothing of it stays in the conversation.
        #expect(!FileManager.default.fileExists(atPath: operation.guide))
        // The image is drawn from the notes rewritten as the finished image, and replays from them.
        let rewrite = try #require(engine.operations(of: ChatOperation.self).last)
        #expect(rewrite.tools.isEmpty)
        #expect(rewrite.messages.last?.content.hasSuffix("The assistant's notes: The man is replaced by an astronaut.") == true)
        #expect(operation.prompt == "An astronaut leaping above the moon.")
        #expect(conversation.versions.first?.action == .follow(prompt: "An astronaut leaping above the moon.", image: 1, keep: .pose))
        #expect(model.store.selected?.messages.last?.steps.map(\.text).contains("Describing the new image") == true)
        #expect(conversation.messages.last?.text == AssistantAction.follow(prompt: "", image: 1, keep: .pose).confirmation)
    }

    @Test func aPictureWithoutAPoseToTakeIsExplainedInTheChat() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Dancer", summary: "A dancer"),
            Fixture.toolCall("follow_image", ["prompt": "A dancer", "image": .number(1), "keep": "pose"]),
            EngineResult(text: "A dancer on a stage."),
        ]
        let guides = FakeGuides()
        guides.error = GuideError.noPerson
        let model = Fixture.appModel(
            engine: engine,
            guides: guides,
            installed: catalog.imageModels + catalog.languageModels.map(\.descriptor)
        )
        model.languageModelID = model.recommendedLanguageModel.id
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])

        await model.send("Same pose, but a dancer")
        let conversation = try #require(model.store.selected)
        #expect(engine.operations(of: FollowOperation.self).isEmpty)
        #expect(conversation.versions.isEmpty)
        #expect(conversation.messages.last?.text == GuideError.noPerson.errorDescription)
    }

    @Test func attachedPhotosGoOutWithTheMessageAndAreEdited() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("edit_image", [
            "instruction": "Make the sky pink.", "target": "the sky", "image": .number(1),
        ])
        let model = readyModel(engine: engine)
        let photos = Fixture.folder()
        model.attach([Fixture.image(width: 640, height: 480, in: photos), photos.appending(path: "notes.txt")])
        #expect(model.draftImages.count == 1)

        await model.send("Make the sky pink")
        #expect(model.draftImages.isEmpty)
        let conversation = try #require(model.store.selected)
        let upload = try #require(conversation.attachments.first)
        let operation = try #require(engine.operations(of: EditOperation.self).first)
        #expect(operation.images == [model.store.folder(for: conversation.id).appending(path: upload.fileName).path])
        #expect(operation.maskTarget == "the sky")
        #expect((operation.width, operation.height) == (1184, 896))
        #expect(conversation.versions.count == 1)
    }

    @Test func stoppingLeavesANoteInsteadOfAnImage() async {
        let engine = FakeEngine()
        engine.error = CancellationError()
        let model = readyModel(engine: engine)

        await model.send("A fox")
        #expect(model.store.selected?.messages.last?.text == "Stopped.")
        #expect(model.store.selected?.versions.isEmpty == true)
    }

    @Test func anImpossibleRequestIsExplainedInTheChat() async {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("edit_image", [
            "instruction": "Make it night.", "image": .number(0),
        ])
        let model = readyModel(engine: engine)

        await model.send("Make it night")
        #expect(model.store.selected?.messages.last?.text == "There is no image to work on yet.")
    }

    @Test func theFirstMessageIsNamedBeforeItIsProcessed() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Manga fox", summary: "A manga-style fox"),
            Fixture.toolCall("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1"]),
        ]
        let model = readyModel(engine: engine)

        await model.send("Draw a manga fox")
        let conversation = try #require(model.store.selected)
        #expect(conversation.shortTitle == "Manga fox")
        #expect(conversation.shortDescription == "A manga-style fox")
        #expect(conversation.title == "Manga fox")
        #expect(conversation.versions.count == 1)

        let chats = engine.operations(of: ChatOperation.self)
        #expect(chats.count == 2)
        #expect(chats.first?.tools.isEmpty == true)
    }

    @Test func aNameTheModelCannotWriteLeavesTheMessageAsTheTitle() async throws {
        let engine = FakeEngine()
        engine.script = [
            EngineResult(text: "Sure, right away!"),
            Fixture.toolCall("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1"]),
        ]
        let model = readyModel(engine: engine)

        await model.send("Draw a manga fox")
        let conversation = try #require(model.store.selected)
        #expect(conversation.shortTitle == nil)
        #expect(conversation.title == "Draw a manga fox")
        #expect(conversation.versions.count == 1)
    }

    @Test func laterMessagesAreNotNamedAgain() async throws {
        let engine = FakeEngine()
        let generate = Fixture.toolCall("generate_image", ["prompt": "A fox", "style": "illustration", "aspect_ratio": "1:1"])
        engine.script = [Fixture.names(title: "Manga fox", summary: "A manga-style fox"), generate, generate]
        let model = readyModel(engine: engine)

        await model.send("Draw a manga fox")
        await model.send("Now in a landscape")
        #expect(model.store.selected?.shortTitle == "Manga fox")
        #expect(engine.operations(of: ChatOperation.self).count == 3)
    }

    @Test func aLockedSeedIsUsedByEveryGeneration() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)
        let id = model.store.create().id
        model.setSeed(4242, locked: true, for: id)

        await model.send("A fox")
        await model.send("A fox again")
        #expect(engine.operations(of: GenerateOperation.self).map(\.seed) == [4242, 4242])
        #expect(model.store.selected?.versions.allSatisfy { $0.seed == 4242 } == true)
    }

    @Test func anUnlockedSeedIsDrawnFreshEachTime() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)
        let id = model.store.create().id
        model.setSeed(4242, locked: false, for: id)

        await model.send("A fox")
        let operation = try #require(engine.operations(of: GenerateOperation.self).first)
        #expect(operation.seed != 4242)
    }

    @Test func clearingTheSeedLiftsTheLock() {
        let model = readyModel(engine: FakeEngine())
        let id = model.store.create().id

        model.setSeed(4242, locked: true, for: id)
        #expect(model.store.selected?.fixedSeed == 4242)
        #expect(model.store.selected?.seedLocked == true)

        model.setSeed(4242, locked: false, for: id)
        #expect(model.store.selected?.fixedSeed == 4242)
        #expect(model.store.selected?.seedLocked == false)

        model.setSeed(nil, locked: true, for: id)
        #expect(model.store.selected?.fixedSeed == nil)
        #expect(model.store.selected?.seedLocked == false)
    }

    @Test func aVersionKeepsItsPromptSizeAndInputs() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("edit_image", [
            "instruction": "Make the sky pink.", "target": "the sky", "image": .number(1),
        ])
        let model = readyModel(engine: engine)
        let photos = Fixture.folder()
        model.attach([Fixture.image(width: 640, height: 480, in: photos)])

        await model.send("Make the sky pink")
        let conversation = try #require(model.store.selected)
        let version = try #require(conversation.versions.first)
        #expect(version.prompt == "Make the sky pink.")
        #expect(version.inputFiles == conversation.attachments.map(\.fileName))
        #expect(version.size == PixelSize(width: 1184, height: 896))
    }

    @Test func aGeneratedVersionKeepsItsShape() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "3:4",
        ])
        let model = readyModel(engine: engine)

        await model.send("A manga fox")
        let version = try #require(model.store.selected?.versions.first)
        #expect(version.size == PixelSize(width: 896, height: 1152))
        #expect(version.inputFiles.isEmpty)
    }

    @Test func rollingBackRemovesTheLastGenerationAndShowsTheOneBefore() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A fox", "style": "illustration", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)
        let id = model.store.create().id
        await model.send("A fox")
        await model.send("A fox again")

        let versions = try #require(model.store.selected?.versions)
        let first = try #require(versions.first)
        let last = try #require(versions.last)
        // A file for the generation being rolled back, so its removal can be seen.
        try Data("png".utf8).write(to: model.store.folder(for: id).appending(path: last.fileName))

        model.rollbackLastGeneration(of: id)

        let conversation = try #require(model.store.selected)
        #expect(conversation.versions.map(\.id) == [first.id])
        #expect(conversation.selectedVersion?.id == first.id)
        #expect(!FileManager.default.fileExists(atPath: model.store.folder(for: id).appending(path: last.fileName).path))
    }

    @Test func rollingBackTheOnlyGenerationLeavesTheUploadsOnTheCanvas() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("generate_image", [
            "prompt": "A fox", "style": "illustration", "aspect_ratio": "1:1",
        ])
        let model = readyModel(engine: engine)
        let id = model.store.create().id
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])

        await model.send("A fox")
        model.rollbackLastGeneration(of: id)

        let conversation = try #require(model.store.selected)
        #expect(conversation.versions.isEmpty)
        #expect(conversation.selectedVersionID == nil)
        #expect(conversation.canvasFileName == conversation.attachments.last?.fileName)
    }

    @Test func rollingBackWithNothingGeneratedDoesNothing() {
        let model = readyModel(engine: FakeEngine())
        let id = model.store.create().id

        model.rollbackLastGeneration(of: id)

        #expect(model.store.selected?.versions.isEmpty == true)
        #expect(model.store.selected?.selectedVersionID == nil)
    }

    // MARK: - More like this

    /// A conversation with one generated image on the canvas, ready for a batch of takes.
    private func withGeneratedImage(engine: FakeEngine) async -> AppModel {
        engine.script = [
            Fixture.names(title: "Manga fox", summary: "A manga-style fox"),
            Fixture.toolCall("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1"]),
        ]
        let model = readyModel(engine: engine)
        await model.send("A manga fox")
        return model
    }

    @Test func aBatchOfMoreLikeThisTakesIsDrawnInOneTurn() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)
        #expect(model.store.selected?.versions.count == 1)

        engine.results["chat"] = Fixture.toolCall("more_like_this", [:])
        await model.send("Show me more")

        // The whole batch runs in the one turn: the original plus one run per take.
        let generations = engine.operations(of: GenerateOperation.self)
        #expect(generations.count == 1 + AssistantAction.batchCount)
        let original = try #require(generations.first)
        let takes = generations.suffix(AssistantAction.batchCount)
        #expect(Set(takes.map(\.seed)).count == AssistantAction.batchCount)
        // Same prompt and shape as the image the takes are of.
        #expect(takes.allSatisfy {
            $0.prompt == original.prompt && ($0.width, $0.height) == (original.width, original.height)
        })

        let conversation = try #require(model.store.selected)
        let batch = try #require(conversation.messages.last?.variantBatch)
        #expect(batch.parentVersionID == conversation.versions.first?.id)
        #expect(batch.items.count == AssistantAction.batchCount)
        #expect(batch.items.map(\.seed) == takes.map(\.seed))
        #expect(Set(batch.items.map(\.fileName)).count == AssistantAction.batchCount)
        #expect(batch.chosenID == nil)
        // The takes stay out of the version strip until one is chosen.
        #expect(conversation.versions.count == 1)
        #expect(conversation.messages.last?.text == AssistantAction.moreLikeThis(count: AssistantAction.batchCount).confirmation)
    }

    @Test func aBatchIgnoresTheLockedSeedForVariety() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)
        let id = try #require(model.store.selected?.id)
        model.setSeed(4242, locked: true, for: id)
        #expect(model.store.selected?.seedLocked == true)

        engine.results["chat"] = Fixture.toolCall("more_like_this", [:])
        await model.send("Show me more")

        // The locked seed never reaches a batch: its whole point is to vary, so every take
        // draws its own seed instead of reusing the fixed one.
        let takes = engine.operations(of: GenerateOperation.self).dropFirst()
        #expect(takes.count == AssistantAction.batchCount)
        #expect(Set(takes.map(\.seed)).count == AssistantAction.batchCount)
        #expect(!takes.contains { $0.seed == 4242 })
    }

    @Test func choosingATakePromotesItAndLaterTapsAreIgnored() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)
        engine.results["chat"] = Fixture.toolCall("more_like_this", [:])
        await model.send("Show me more")

        let conversation = try #require(model.store.selected)
        let parent = try #require(conversation.versions.first)
        let batch = try #require(conversation.messages.last?.variantBatch)
        let take = try #require(batch.items.first)

        model.choose(take, in: conversation.id)

        let after = try #require(model.store.selected)
        let promoted = try #require(after.versions.last)
        #expect(promoted.fileName == take.fileName)
        #expect(promoted.seed == take.seed)
        // It carries the parent forward: what it shows, its request, its shape and its inputs,
        // and the action it was made from, so edits and further takes build on it.
        #expect(promoted.description == parent.description)
        #expect(promoted.prompt == parent.prompt)
        #expect(promoted.size == parent.size)
        #expect(promoted.inputFiles == parent.inputFiles)
        #expect(promoted.action == parent.action)
        #expect(after.selectedVersionID == promoted.id)
        #expect(after.messages.last?.variantBatch?.chosenID == take.id)

        // A second tap on another take of the same batch is ignored.
        let other = try #require(batch.items.dropFirst().first)
        model.choose(other, in: conversation.id)
        let final = try #require(model.store.selected)
        #expect(final.versions.count == 2)
        #expect(final.selectedVersion?.id == promoted.id)
        #expect(final.messages.last?.variantBatch?.chosenID == take.id)
    }

    @Test func theExploreButtonDrawsABatchWithoutAskingTheLanguageModel() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)
        let chats = engine.operations(of: ChatOperation.self).count

        await model.explore()

        // No round-trip with the language model: the batch replays the version's own action.
        #expect(engine.operations(of: ChatOperation.self).count == chats)
        #expect(engine.operations(of: GenerateOperation.self).count == 1 + AssistantAction.batchCount)
        let conversation = try #require(model.store.selected)
        let batch = try #require(conversation.messages.last?.variantBatch)
        #expect(batch.items.count == AssistantAction.batchCount)
        #expect(Set(batch.items.map(\.seed)).count == AssistantAction.batchCount)
        #expect(conversation.messages.last?.text == AssistantAction.moreLikeThis(count: AssistantAction.batchCount).confirmation)
        #expect(conversation.versions.count == 1)
    }

    @Test func aBatchReplaysAnEditedImageFromItsOwnInputs() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Cafe", summary: "A woman in a cafe"),
            Fixture.toolCall("edit_image", ["instruction": "Make the sky pink.", "target": "the sky", "image": .number(1)]),
        ]
        let model = readyModel(engine: engine)
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])

        await model.send("Make the sky pink")
        await model.explore()

        let edits = engine.operations(of: EditOperation.self)
        #expect(edits.count == 1 + AssistantAction.batchCount)
        let conversation = try #require(model.store.selected)
        let folder = model.store.folder(for: conversation.id)
        let uploaded = conversation.attachments.map { folder.appending(path: $0.fileName).path }
        // Every take reads the same files and repaints the same region as the original edit.
        #expect(edits.dropFirst().allSatisfy { $0.images == uploaded && $0.maskTarget == "the sky" })
        #expect(Set(edits.dropFirst().map(\.seed)).count == AssistantAction.batchCount)
    }

    @Test func exploringWithoutAnImageDoesNothing() async {
        let engine = FakeEngine()
        let model = readyModel(engine: engine)

        await model.explore()

        #expect(engine.operations.isEmpty)
        #expect(model.store.conversations.flatMap(\.messages).isEmpty)
    }

    // MARK: - Drafts

    @Test func finishingADraftRendersTheSamePictureAtFullQuality() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Fox", summary: "A fox"),
            Fixture.toolCall("generate_image", [
                "prompt": "A red fox", "style": "photorealistic", "aspect_ratio": "3:4", "quality": "draft", "count": .number(1),
            ]),
            EngineResult(),  // the draft is drawn
            Fixture.toolCall("finish_image", [:]),
        ]
        let model = readyModel(engine: engine)

        await model.send("A quick draft of a fox")
        #expect(model.store.selected?.selectedVersion?.isDraft == true)
        await model.send("I like it, finish it")

        let generations = engine.operations(of: GenerateOperation.self)
        try #require(generations.count == 2)
        #expect(generations.map(\.steps) == [4, 9])
        #expect(generations[0].seed == generations[1].seed)
        #expect(generations[0].prompt == generations[1].prompt)
        #expect((generations[0].width, generations[0].height) == (generations[1].width, generations[1].height))

        let conversation = try #require(model.store.selected)
        #expect(conversation.versions.count == 2)
        let finished = try #require(conversation.selectedVersion)
        #expect(finished.id == conversation.versions.last?.id)
        #expect(!finished.isDraft)
        #expect(finished.action == .generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .portrait))
        #expect(finished.seed == conversation.versions.first?.seed)
        #expect(conversation.messages.last?.text == "Here is the finished image.")
    }

    @Test func askingForHighQualityEnlargesTheImageInsteadOfDrawingItAgain() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)
        let original = try #require(model.store.selected?.selectedVersion)
        engine.results["chat"] = Fixture.toolCall("finish_image", [:])

        await model.send("Make it high quality")

        #expect(engine.operations(of: GenerateOperation.self).count == 1)
        let upscale = try #require(engine.operations(of: UpscaleOperation.self).first)
        #expect(upscale.model == catalog.upscaleModel.id)
        #expect(upscale.image.hasSuffix(original.fileName))
        #expect((upscale.width, upscale.height) == (2048, 2048))

        // The enlarged image is a new version of the same picture.
        let conversation = try #require(model.store.selected)
        let enlarged = try #require(conversation.selectedVersion)
        #expect(conversation.versions.map(\.id) == [original.id, enlarged.id])
        #expect(enlarged.action == .finish)
        #expect((enlarged.description, enlarged.prompt) == (original.description, original.prompt))
        #expect(enlarged.inputFiles == [original.fileName])
        #expect(enlarged.size == PixelSize(width: 2048, height: 2048))

        let message = try #require(conversation.messages.last)
        #expect(message.text == AssistantAction.finish.confirmation)
        #expect(message.steps.last?.text == AssistantAction.finish.timelineText)
    }

    @Test func anUploadedPhotoIsEnlargedToo() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("finish_image", [:])
        let model = readyModel(engine: engine)
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])

        await model.send("Make it high quality")

        let upload = try #require(model.store.selected?.attachments.first)
        let upscale = try #require(engine.operations(of: UpscaleOperation.self).first)
        #expect(upscale.image.hasSuffix(upload.fileName))
        #expect((upscale.width, upscale.height) == (2368, 1792))
        #expect(model.store.selected?.selectedVersion?.inputFiles == [upload.fileName])
    }

    @Test func anImageThatIsLargeAlreadyIsLeftAsItIs() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("finish_image", [:])
        let model = readyModel(engine: engine)
        model.attach([Fixture.image(width: 2048, height: 2048, in: Fixture.folder())])

        await model.send("Make it high quality")

        #expect(engine.operations(of: UpscaleOperation.self).isEmpty)
        #expect(model.store.selected?.versions.isEmpty == true)
        #expect(model.store.selected?.messages.last?.text == PipelineError.noHigherQuality.errorDescription)
    }

    // MARK: - Checked edits

    /// A conversation where an uploaded photo was edited and the check of the edit went as given.
    private func withCheckedEdit(_ check: EditCheck) async -> AppModel {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("edit_image", ["instruction": "Add a red bird.", "image": .number(1)])
        engine.results["edit"] = EngineResult(check: check)
        let model = readyModel(engine: engine)
        model.attach([Fixture.image(width: 640, height: 480, in: Fixture.folder())])
        await model.send("Add a red bird")
        return model
    }

    @Test func aSecondAttemptIsToldInTheTimeline() async throws {
        let message = try #require(await withCheckedEdit(.retried).store.selected?.messages.last)
        #expect(message.steps.last?.text == EditCheck.retried.timelineText)
        #expect(message.text == "Done, the image is updated.")
    }

    @Test func anEditThatFailsItsCheckIsNotCalledDone() async throws {
        let model = await withCheckedEdit(.failed)
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == EditCheck.failed.doubt)
        #expect(message.steps.last?.text == EditCheck.failed.timelineText)
        // The image is still there to look at.
        #expect(model.store.selected?.versions.count == 1)
    }

    // MARK: - Several images at once

    /// A conversation where the user asked for three foxes: one on the canvas, two in the batch.
    private func withThreeTakes(engine: FakeEngine) async -> AppModel {
        engine.script = [
            Fixture.names(title: "Foxes", summary: "Three foxes"),
            Fixture.toolCall("generate_image", [
                "prompt": "Three foxes: red, grey, white", "style": "illustration", "aspect_ratio": "1:1",
                "quality": "draft", "count": .number(3),
            ]),
            EngineResult(text: "A red fox"),
            EngineResult(text: "A grey fox"),
            EngineResult(text: "A white fox"),
        ]
        let model = readyModel(engine: engine)
        await model.send("Three foxes to choose from")
        return model
    }

    @Test func severalImagesAreDrawnFromDifferentPrompts() async throws {
        let engine = FakeEngine()
        let model = await withThreeTakes(engine: engine)

        let generations = engine.operations(of: GenerateOperation.self)
        let prefix = "masterpiece, best quality, score_7, safe, "
        #expect(generations.map(\.prompt) == ["A red fox", "A grey fox", "A white fox"].map { prefix + $0 })
        // Every take has the quality and the shape that were asked for, and its own seed.
        #expect(generations.allSatisfy { $0.steps == 6 && ($0.width, $0.height) == (1024, 1024) })
        #expect(Set(generations.map(\.seed)).count == 3)

        // The language model is asked once per image, each time with the assistant's notes and every
        // prompt written so far.
        let takes = engine.operations(of: ChatOperation.self).suffix(3)
        #expect(takes.allSatisfy { $0.tools.isEmpty })
        #expect(takes.first?.messages.last?.content == PromptVariator.brief(
            request: "Three foxes to choose from", notes: "Three foxes: red, grey, white", prompts: []
        ))
        #expect(takes.last?.messages.last?.content == PromptVariator.brief(
            request: "Three foxes to choose from", notes: "Three foxes: red, grey, white", prompts: ["A red fox", "A grey fox"]
        ))

        let conversation = try #require(model.store.selected)
        #expect(conversation.versions.map(\.prompt) == ["A red fox"])
        let batch = try #require(conversation.messages.last?.variantBatch)
        #expect(batch.parentVersionID == conversation.versions.first?.id)
        #expect(batch.items.map(\.prompt) == ["A grey fox", "A white fox"])
        #expect(conversation.messages.last?.text.contains("3 different takes") == true)
    }

    @Test func aChosenTakeIsDescribedByItsOwnPrompt() async throws {
        let engine = FakeEngine()
        let model = await withThreeTakes(engine: engine)
        let conversation = try #require(model.store.selected)
        let take = try #require(conversation.messages.last?.variantBatch?.items.last)

        model.choose(take, in: conversation.id)

        let promoted = try #require(model.store.selected?.selectedVersion)
        #expect(promoted.fileName == take.fileName)
        #expect(promoted.prompt == "A white fox")
        #expect(promoted.description == "A white fox")
        // It replays, and finishes, from its own prompt.
        #expect(promoted.action == .generate(prompt: "A white fox", style: .illustration, aspectRatio: .square, quality: .draft))
        #expect(promoted.isDraft)
    }

    @Test func oneImageNeedsNoOtherTakes() async throws {
        let engine = FakeEngine()
        let model = await withGeneratedImage(engine: engine)

        #expect(engine.operations(of: ChatOperation.self).count == 2)
        #expect(model.store.selected?.messages.last?.variantBatch == nil)
    }

    @Test func moreLikeThisWithoutAnImageIsExplainedInTheChat() async {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("more_like_this", [:])
        let model = readyModel(engine: engine)

        await model.send("Show me more")

        #expect(model.store.selected?.messages.last?.text == "There is no image to work on yet.")
        #expect(model.store.selected?.versions.isEmpty == true)
    }
}
