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
            "mflux-community/qwen-image-2-1-turbo-mflux-q6",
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
        let seed = try #require(engine.operations(of: GenerateOperation.self).first)?.seed
        #expect(seed != 4242)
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
}
