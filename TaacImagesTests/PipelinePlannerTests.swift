import Foundation
import Testing
@testable import TaacImages

struct PipelinePlannerTests {
    private let catalog = ModelCatalog.standard
    private let folder = URL(filePath: "/conversation")
    private let output = URL(filePath: "/conversation/next.png")

    private func plan(
        _ action: AssistantAction,
        for conversation: Conversation,
        imageSize: PixelSize? = PixelSize(width: 896, height: 1152)
    ) throws -> PipelinePlan {
        try PipelinePlanner(catalog: catalog, imageSize: { _ in imageSize })
            .plan(action, for: conversation, folder: folder, output: output, seed: 7)
    }

    private func edit(_ plan: PipelinePlan) throws -> EditOperation {
        guard case .edit(let operation) = plan.step else {
            throw PipelineError.noImageToEdit
        }
        return operation
    }

    /// A conversation with an image on the canvas and `uploads` photos from the user.
    private func conversation(canvas: Bool = true, uploads: Int = 0) -> Conversation {
        var conversation = Conversation()
        let attachments = (1...max(uploads, 1)).prefix(uploads).map { Attachment(fileName: "upload-\($0).png") }
        conversation.messages = [ChatMessage(role: .user, text: "Hello", attachments: Array(attachments))]
        if canvas {
            let version = ImageVersion(fileName: "canvas.png", description: "A woman in a cafe")
            conversation.versions = [version]
            conversation.selectedVersionID = version.id
        }
        return conversation
    }

    @Test func photorealisticImagesComeFromZImage() throws {
        let plan = try plan(.generate(prompt: "A fox", style: .photorealistic, aspectRatio: .portrait), for: Conversation())
        #expect(plan.step == .generate(GenerateOperation(
            model: "mflux-community/z-image-turbo-mflux-q8",
            family: "z-image-turbo",
            prompt: "A fox",
            width: 896,
            height: 1152,
            steps: 9,
            seed: 7,
            output: "/conversation/next.png"
        )))
        #expect(plan.description == "A fox")
    }

    @Test func illustrationsComeFromTheIllustrationModel() throws {
        let plan = try plan(.generate(prompt: "A manga fox", style: .illustration, aspectRatio: .square), for: Conversation())
        guard case .generate(let operation) = plan.step else {
            Issue.record("Expected a generation")
            return
        }
        #expect(operation.family == "anima-turbo")
        #expect(operation.model == "mflux-community/anima-turbo-mflux-q8")
        #expect(operation.steps == 10)
        #expect(operation.prompt == "masterpiece, best quality, score_7, safe, A manga fox")
        #expect(plan.description == "A manga fox")
    }

    @Test func qualityTagsAreNotWrittenTwice() throws {
        let prompt = "masterpiece, best quality, score_7, safe, A manga fox"
        let plan = try plan(.generate(prompt: prompt, style: .illustration, aspectRatio: .square), for: Conversation())
        guard case .generate(let operation) = plan.step else {
            Issue.record("Expected a generation")
            return
        }
        #expect(operation.prompt == prompt)
    }

    @Test func localEditRepaintsOnlyTheTargetOfTheCanvas() throws {
        let plan = try plan(.edit(instruction: "Make the sweater red.", target: "the sweater", image: 0), for: conversation())
        let operation = try edit(plan)
        #expect(operation.model == catalog.editModel.descriptor.id)
        #expect(operation.images == ["/conversation/canvas.png"])
        #expect(operation.maskTarget == "the sweater")
        #expect(operation.prompt == "Make the sweater red. Keep everything else in the image exactly the same.")
        #expect((operation.width, operation.height) == (896, 1152))
        #expect(plan.description == "A woman in a cafe. Then edited: Make the sweater red.")
    }

    @Test func editFollowsTheShapeOfItsSource() throws {
        let plan = try plan(
            .edit(instruction: "Make it night.", target: nil, image: 1),
            for: conversation(uploads: 1),
            imageSize: PixelSize(width: 4000, height: 3000)
        )
        let operation = try edit(plan)
        #expect(operation.images == ["/conversation/upload-1.png"])
        #expect(operation.maskTarget == nil)
        #expect((operation.width, operation.height) == (1184, 896))
    }

    @Test func anEmptyCanvasStandsForTheLatestUpload() throws {
        let plan = try plan(.edit(instruction: "Make it night.", target: nil, image: 0), for: conversation(canvas: false, uploads: 2))
        #expect(try edit(plan).images == ["/conversation/upload-2.png"])
    }

    @Test func editingNeedsAnImage() {
        #expect(throws: PipelineError.noImageToEdit) {
            try plan(.edit(instruction: "Make it night.", target: nil, image: 0), for: Conversation())
        }
        #expect(throws: PipelineError.unknownImage(3)) {
            try plan(.edit(instruction: "Make it night.", target: nil, image: 3), for: conversation(uploads: 1))
        }
    }

    @Test func faceSwapRepaintsOnlyTheFaceOfTheTarget() throws {
        let plan = try plan(.swapFace(targetImage: 0, faceImage: 1), for: conversation(uploads: 1))
        let operation = try edit(plan)
        #expect(operation.images == ["/conversation/canvas.png", "/conversation/upload-1.png"])
        #expect(operation.maskTarget == "the person's face")
        #expect(operation.prompt.contains("those of the person in image 2"))
    }

    @Test func compositionNumbersItsInputsByPosition() throws {
        let plan = try plan(
            .compose(instruction: "The person from image 2 in the pose of image 0.", images: [2, 0], aspectRatio: .wide),
            for: conversation(uploads: 2)
        )
        let operation = try edit(plan)
        #expect(operation.images == ["/conversation/upload-2.png", "/conversation/canvas.png"])
        #expect(operation.prompt == "The person from image 1 in the pose of image 2.")
        #expect(operation.maskTarget == nil)
        #expect((operation.width, operation.height) == (1344, 768))
    }

    @Test func renumberingLeavesUnknownImagesAlone() {
        #expect(PipelinePlanner.renumbered("Image 3 next to image 9", images: [3, 4]) == "image 1 next to image 9")
    }

    @Test func aSingleInputIsNotNumbered() throws {
        let plan = try plan(.edit(instruction: "Turn the sky in image 0 overcast.", target: nil, image: 0), for: conversation(uploads: 1))
        #expect(try edit(plan).prompt == "Turn the sky in the image overcast. Keep everything else in the image exactly the same.")
    }

    @Test func thePlanCarriesTheRequestAndItsShape() throws {
        let plan = try plan(.generate(prompt: "A fox", style: .photorealistic, aspectRatio: .wide), for: Conversation())
        #expect(plan.prompt == "A fox")
        #expect(plan.inputFiles.isEmpty)
        #expect(plan.size == PixelSize(width: 1344, height: 768))
    }

    @Test func anEditPlansKeepsWhatItReads() throws {
        let plan = try plan(.edit(instruction: "Make the sweater red.", target: "the sweater", image: 0), for: conversation())
        #expect(plan.prompt == "Make the sweater red.")
        #expect(plan.inputFiles == ["canvas.png"])
        #expect(plan.size == PixelSize(width: 896, height: 1152))
    }

    @Test func aCompositionPlansKeepsItsInputsInTheAskedOrder() throws {
        let plan = try plan(
            .compose(instruction: "The person from image 2 in the pose of image 0.", images: [2, 0], aspectRatio: .wide),
            for: conversation(uploads: 2)
        )
        #expect(plan.prompt == "The person from image 2 in the pose of image 0.")
        #expect(plan.inputFiles == ["upload-2.png", "canvas.png"])
        #expect(plan.size == PixelSize(width: 1344, height: 768))
    }
}
