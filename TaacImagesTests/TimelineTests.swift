import Foundation
import Testing
@testable import TaacImages

/// The plain-language record of what the assistant did during a turn.
struct TimelineTests {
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

    // MARK: Sentences

    @Test func aGenerationBecomesASentence() {
        let action = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .square)
        #expect(action.timelineText == "Drawing a new image — “A red fox”, drawn look, square shape")

        let real = AssistantAction.generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .wide)
        #expect(real.timelineText == "Drawing a new image — “A red fox”, photorealistic look, wide shape")

        let draft = AssistantAction.generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .poster, quality: .draft)
        #expect(draft.timelineText == "Drawing a new image — “A red fox”, photorealistic look, poster shape, as a quick draft")
        let best = AssistantAction.generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .square, quality: .best)
        #expect(best.timelineText.hasSuffix("square shape, in high detail"))
        #expect(AssistantAction.finish.timelineText == "Enlarging the image on the canvas — the same picture at a higher resolution")
    }

    @Test func everyShapeHasAName() {
        #expect(AspectRatio.square.shapeName == "square")
        #expect(AspectRatio.portrait.shapeName == "portrait")
        #expect(AspectRatio.landscape.shapeName == "landscape")
        #expect(AspectRatio.tall.shapeName == "tall")
        #expect(AspectRatio.wide.shapeName == "wide")
        #expect(AspectRatio.poster.shapeName == "poster")
        #expect(AspectRatio.photoPrint.shapeName == "photo print")
        #expect(AspectRatio.panoramic.shapeName == "panoramic")
    }

    @Test func anEditNamesItsImageAndWhatItFocusesOn() {
        #expect(AssistantAction.edit(instruction: "Make the sky pink", target: "the sky", image: 0).timelineText
            == "Editing the image on the canvas — “Make the sky pink”, focusing on the sky")
        #expect(AssistantAction.edit(instruction: "Add snow", target: nil, image: 0, strength: .subtle).timelineText
            == "Editing the image on the canvas — “Add snow”, with a light touch")
        #expect(AssistantAction.edit(instruction: "Make the sky pink", target: nil, image: 1).timelineText
            == "Editing photo 1 — “Make the sky pink”")
    }

    @Test func aMarkedEditAndAnExtensionSayWhatTheyWorkOn() {
        let area = MarkedArea(left: 0, top: 0, right: 0.5, bottom: 0.5)
        #expect(AssistantAction.edit(instruction: "Remove the lamp", target: nil, image: 0, area: area).timelineText
            == "Editing the marked area of the image on the canvas — “Remove the lamp”")
        #expect(AssistantAction.extend(scene: "More sky", aspectRatio: nil, side: .top).timelineText
            == "Giving the image on the canvas more room, with more at the top — “More sky”")
        #expect(AssistantAction.extend(scene: "The rest of the room", aspectRatio: .wide, side: nil).timelineText
            == "Giving the image on the canvas more room in a wide shape — “The rest of the room”")
    }

    @Test func aFollowedPictureSaysWhatIsKeptOfIt() {
        #expect(AssistantAction.follow(prompt: "An astronaut", image: 1, keep: .pose).timelineText
            == "Drawing a new image that keeps the pose of photo 1 — “An astronaut”")
        #expect(AssistantAction.follow(prompt: "A Scandinavian room", image: 0, keep: .layout).timelineText
            == "Drawing a new image that keeps the layout of the image on the canvas — “A Scandinavian room”")
    }

    @Test func aFaceSwapNamesBothPhotos() {
        #expect(AssistantAction.swapFace(targetImage: 1, faceImage: 2).timelineText
            == "Replacing the face on photo 1 with the face from photo 2")
        #expect(AssistantAction.swapFace(targetImage: 0, faceImage: 1).timelineText
            == "Replacing the face on the image on the canvas with the face from photo 1")
    }

    @Test func aCompositionListsItsImagesAndShape() {
        let two = AssistantAction.compose(
            instruction: "Take the pose of 1 and the outfit of 2", images: [1, 2], aspectRatio: .square
        )
        #expect(two.timelineText == "Combining photo 1 and photo 2, square shape — Take the pose of 1 and the outfit of 2")

        let three = AssistantAction.compose(instruction: "Mix three", images: [1, 2, 3], aspectRatio: nil)
        #expect(three.timelineText == "Combining photo 1, photo 2 and photo 3 — Mix three")
    }

    @Test func stagesAndStylesHaveNames() {
        #expect(EngineProgress.Stage.downloading.title == "Downloading the model…")
        #expect(EngineProgress.Stage.loading.title == "Loading the model…")
        #expect(EngineProgress.Stage.thinking.title == "Thinking…")
        #expect(EngineProgress.Stage.rendering.title == "Rendering…")
        #expect(ImageStyle.photorealistic.timelineName == "photorealistic look")
        #expect(ImageStyle.illustration.timelineName == "drawn look")
    }

    // MARK: Timeline state

    @Test func progressFillsTheRunningStep() {
        var timeline = TurnTimeline()
        timeline.begin("Drawing a new image")
        timeline.progress(EngineProgress(stage: .loading, fraction: nil))
        #expect(timeline.steps.last?.stageText == "Loading the model…")

        timeline.progress(EngineProgress(stage: .rendering, fraction: 0.25))
        #expect(timeline.steps.last?.stageText == nil)
        #expect(timeline.steps.last?.fraction == 0.25)

        timeline.progress(EngineProgress(stage: .rendering, fraction: 0.75))
        #expect(timeline.steps.last?.fraction == 0.75)
    }

    @Test func progressOnlyTouchesTheRunningStep() {
        var timeline = TurnTimeline()
        timeline.finish("Named this conversation “Fox”")
        timeline.begin("Drawing a new image")
        timeline.progress(EngineProgress(stage: .rendering, fraction: 0.5))
        #expect(timeline.steps.first?.fraction == nil)
        #expect(timeline.steps.first?.stageText == nil)
        #expect(timeline.steps.last?.fraction == 0.5)
    }

    @Test func progressAfterTheTurnEndedIsIgnored() {
        var timeline = TurnTimeline()
        timeline.begin("Drawing a new image")
        timeline.end(.done)
        timeline.progress(EngineProgress(stage: .rendering, fraction: 0.5))
        #expect(timeline.steps.first?.status == .done)
        #expect(timeline.steps.first?.fraction == nil)
        #expect(timeline.steps.first?.stageText == nil)
    }

    @Test func endClosesEveryRunningStep() {
        var timeline = TurnTimeline()
        timeline.finish("Named this conversation “Fox”")
        timeline.begin("Thinking about your request")
        timeline.begin("Drawing a new image")
        timeline.progress(EngineProgress(stage: .rendering, fraction: 0.5))
        timeline.end(.stopped)
        #expect(timeline.steps.map(\.status) == [.done, .stopped, .stopped])
        #expect(timeline.steps.allSatisfy { $0.fraction == nil && $0.stageText == nil })
    }

    @Test func finishRecordsAStepThatIsDone() {
        var timeline = TurnTimeline()
        timeline.finish("Named this conversation “Fox”")
        #expect(timeline.steps.map(\.text) == ["Named this conversation “Fox”"])
        #expect(timeline.steps.map(\.status) == [.done])
    }

    @Test func resetEmptiesTheTimeline() {
        var timeline = TurnTimeline()
        timeline.begin("Thinking about your request")
        timeline.reset()
        #expect(timeline.steps.isEmpty)
    }

    // MARK: Persistence

    @Test func stepsSurviveBeingStored() throws {
        var timeline = TurnTimeline()
        timeline.begin("Drawing a new image")
        timeline.end(.done)
        let message = ChatMessage(role: .assistant, text: "Here is your image.", steps: timeline.steps)

        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: data)
        #expect(decoded.steps.map(\.text) == ["Drawing a new image"])
        #expect(decoded.steps.map(\.status) == [.done])
    }

    @Test func aMessageStoredBeforeStepsExistedDecodesWithoutThem() throws {
        let legacy = """
        {"id": "\(UUID().uuidString)", "role": "assistant", "text": "Done."}
        """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(legacy.utf8))
        #expect(message.steps.isEmpty)
        #expect(message.attachments.isEmpty)
    }

    // MARK: Turns

    @Test func aGenerationTurnRecordsWhatTheAppDid() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Fox", summary: "A red fox on a trail"),
            Fixture.toolCall("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1"]),
        ]
        let model = readyModel(engine: engine)

        await model.send("Draw a fox")
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == "Here is your image.")
        #expect(message.steps.map(\.text) == [
            "Named this conversation “Fox”",
            "Thinking about your request",
            "Drawing a new image — “A red fox”, drawn look, square shape",
        ])
        #expect(message.steps.allSatisfy { $0.status == .done })
        #expect(model.timeline.steps.isEmpty)
    }

    @Test func aQuestionTurnRecordsTheThinkingStep() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Fox", summary: "A red fox on a trail"),
            EngineResult(text: "What should it show?"),
        ]
        let model = readyModel(engine: engine)

        await model.send("Draw a fox")
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == "What should it show?")
        #expect(message.steps.map(\.text) == ["Named this conversation “Fox”", "Thinking about your request"])
        #expect(message.steps.allSatisfy { $0.status == .done })
    }

    @Test func anEditOfAnAttachedPhotoNamesItInTheStep() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Fox", summary: "A red fox on a trail"),
            Fixture.toolCall("edit_image", ["instruction": "Make the sky pink", "target": "the sky", "image": .number(1)]),
        ]
        let model = readyModel(engine: engine)
        let photos = Fixture.folder()
        model.attach([Fixture.image(width: 640, height: 480, in: photos)])

        await model.send("Make the sky pink")
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == "Done, the image is updated.")
        #expect(message.steps.map(\.text) == [
            "Named this conversation “Fox”",
            "Thinking about your request",
            "Editing photo 1 — “Make the sky pink”, focusing on the sky",
        ])
        #expect(message.steps.allSatisfy { $0.status == .done })
    }

    @Test func aStoppedTurnKeepsItsStepsWithTheLastOneStopped() async throws {
        let engine = FakeEngine()
        engine.script = [
            Fixture.names(title: "Fox", summary: "A red fox on a trail"),
            Fixture.toolCall("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1"]),
        ]
        engine.error = CancellationError()
        let model = readyModel(engine: engine)

        await model.send("Draw a fox")
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == "Stopped.")
        #expect(message.steps.map(\.status) == [.done, .done, .stopped])
        #expect(message.steps.last?.text == "Drawing a new image — “A red fox”, drawn look, square shape")
    }

    @Test func aFailedTurnMarksTheWorkStepFailed() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.toolCall("edit_image", ["instruction": "Make it night", "image": .number(0)])
        let model = readyModel(engine: engine)

        await model.send("Make it night")
        let message = try #require(model.store.selected?.messages.last)
        #expect(message.text == "There is no image to work on yet.")
        #expect(message.steps.map(\.status) == [.done, .failed])
        #expect(message.steps.last?.text == "Editing the image on the canvas — “Make it night”")
    }

    @Test func engineProgressReachesTheLiveTimeline() async throws {
        let engine = FakeEngine()
        engine.progressReports = [EngineProgress(stage: .loading, fraction: nil)]
        engine.results["chat"] = EngineResult(text: "What should it show?")
        let model = readyModel(engine: engine)

        await model.send("Draw a fox")
        let message = try #require(model.store.selected?.messages.last)
        // The details are live only: the stored step keeps the text and the closed status.
        #expect(message.steps.map(\.text) == ["Thinking about your request"])
        #expect(message.steps.allSatisfy { $0.status == .done && $0.fraction == nil && $0.stageText == nil })
    }
}