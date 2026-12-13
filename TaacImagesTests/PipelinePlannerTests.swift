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

    /// A replay of a version's own action, with a distinct seed to tell the two apart.
    private func variantPlan(
        _ version: ImageVersion,
        imageSize: PixelSize? = PixelSize(width: 896, height: 1152)
    ) throws -> PipelinePlan {
        try PipelinePlanner(catalog: catalog, imageSize: { _ in imageSize })
            .variantPlan(of: version, folder: folder, output: output, seed: 9)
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

    @Test func aDraftRunsFewerStepsOnTheSameCanvas() throws {
        func steps(_ style: ImageStyle, _ quality: RenderQuality) throws -> Int {
            let plan = try plan(.generate(prompt: "A fox", style: style, aspectRatio: .portrait, quality: quality), for: Conversation())
            guard case .generate(let operation) = plan.step else { throw PipelineError.noRepeatableAction }
            // A draft keeps the shape of the finished image, so finishing it gives the same picture.
            #expect(plan.size == (quality == .best ? PixelSize(width: 1248, height: 1600) : PixelSize(width: 896, height: 1152)))
            return operation.steps
        }
        #expect(try steps(.photorealistic, .draft) == 4)
        #expect(try steps(.photorealistic, .standard) == 9)
        #expect(try steps(.photorealistic, .best) == 9)
        #expect(try steps(.illustration, .draft) == 6)
        #expect(try steps(.illustration, .best) == 10)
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

    @Test func aFollowedPictureIsDrawnByThePhotorealisticModelSteeredByTheControlNetwork() throws {
        let plan = try plan(.follow(prompt: "An astronaut on the moon", image: 1, keep: .pose), for: conversation(uploads: 1))
        #expect(plan.step == .follow(
            FollowOperation(
                model: "mflux-community/z-image-turbo-mflux-q8",
                controlNet: "alibaba-pai/Z-Image-Turbo-Fun-Controlnet-Union-2.1",
                prompt: "An astronaut on the moon",
                guide: "/conversation/next.guide.png",
                strength: GuideKind.pose.strength,
                width: 896,
                height: 1152,
                steps: 8,
                seed: 7,
                output: "/conversation/next.png"
            ),
            picture: URL(filePath: "/conversation/upload-1.png"),
            keep: .pose
        ))
        #expect(plan.description == "An astronaut on the moon")
        #expect(plan.inputFiles == ["upload-1.png"])
    }

    @Test func aFollowedImageTakesTheShapeOfItsPicture() throws {
        // The guide lines up with the new image only when both have the shape of the picture.
        let plan = try plan(
            .follow(prompt: "A Scandinavian living room", image: 0, keep: .layout),
            for: conversation(),
            imageSize: PixelSize(width: 2048, height: 1365)
        )
        #expect(plan.size == PixelSize(width: 1248, height: 832))
        guard case .follow(let operation, let picture, _) = plan.step else { throw PipelineError.noImageToEdit }
        #expect(operation.strength == GuideKind.layout.strength)
        #expect(picture == URL(filePath: "/conversation/canvas.png"))
    }

    @Test func followingNeedsAPicture() {
        #expect(throws: PipelineError.unknownImage(2)) {
            try plan(.follow(prompt: "A castle", image: 2, keep: .layout), for: conversation(uploads: 1))
        }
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

    @Test func aMarkedEditRepaintsOnlyTheAreaAndKeepsTheImageSize() throws {
        let area = MarkedArea(left: 0.6, top: 0, right: 0.8, bottom: 0.66)
        // An enlarged image: the area is put back into it at its own size, not the model's.
        let plan = try plan(
            .edit(instruction: "Remove the lamp.", target: nil, image: 0, area: area),
            for: conversation(),
            imageSize: PixelSize(width: 2048, height: 2048)
        )
        let operation = try edit(plan)
        #expect(operation.area == area.edges)
        #expect(operation.maskTarget == nil)
        #expect(operation.verify)
        #expect((operation.width, operation.height) == (2048, 2048))
        #expect(plan.size == PixelSize(width: 2048, height: 2048))
    }

    @Test func anExtensionDrawsTheCanvasAroundTheImage() throws {
        let plan = try plan(
            .extend(scene: "More of the cloudy sky.", aspectRatio: .wide, side: nil),
            for: conversation(),
            imageSize: PixelSize(width: 1024, height: 1024)
        )
        #expect(plan.step == .extend(ExtendOperation(
            model: catalog.editModel.descriptor.id,
            prompt: PipelinePlanner.extendPrompt("More of the cloudy sky."),
            image: "/conversation/canvas.png",
            width: 1344,
            height: 768,
            placement: [288, 0, 1056, 768],
            steps: catalog.editModel.steps,
            seed: 7,
            output: "/conversation/next.png"
        )))
        #expect(plan.size == PixelSize(width: 1344, height: 768))
        #expect(plan.inputFiles == ["canvas.png"])
        #expect(plan.prompt == "More of the cloudy sky.")
        #expect(plan.description == "A woman in a cafe. Then given more room around it: More of the cloudy sky.")
        #expect(PipelinePlanner.extendPrompt("more sky.").contains("beyond its edges: more sky. Match the light"))
        #expect(PipelinePlanner.extendPrompt("").contains("beyond its edges. Match the light"))
    }

    @Test func anExtensionNeedsAnImage() {
        #expect(throws: PipelineError.noImageToEdit) {
            try plan(.extend(scene: "More sky.", aspectRatio: nil, side: .top), for: Conversation())
        }
    }

    @Test func aSubtleEditRunsOnlyPartOfTheSchedule() throws {
        let subtle = try plan(.edit(instruction: "Add snow.", target: nil, image: 0, strength: .subtle), for: conversation())
        #expect(try edit(subtle).strength == EditStrength.subtle.share)
        let full = try plan(.edit(instruction: "Add snow.", target: nil, image: 0), for: conversation())
        #expect(try edit(full).strength == 1)
        // Face swaps and compositions always run the whole schedule.
        let swap = try plan(.swapFace(targetImage: 0, faceImage: 1), for: conversation(uploads: 1))
        #expect(try edit(swap).strength == 1)
    }

    @Test func onlyAFullEditOfOneImageIsChecked() throws {
        let full = try plan(.edit(instruction: "Add snow.", target: nil, image: 0), for: conversation())
        #expect(try edit(full).verify)
        // A light edit shows too little to be judged, and the other actions are not edits of one image.
        let subtle = try plan(.edit(instruction: "Add snow.", target: nil, image: 0, strength: .subtle), for: conversation())
        #expect(try !edit(subtle).verify)
        let swap = try plan(.swapFace(targetImage: 0, faceImage: 1), for: conversation(uploads: 1))
        #expect(try !edit(swap).verify)
        let composition = try plan(
            .compose(instruction: "Put the person from image 1 in the room of image 2.", images: [1, 2], aspectRatio: .square),
            for: conversation(uploads: 2)
        )
        #expect(try !edit(composition).verify)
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

    @Test func aGeneratedVersionReplaysWithTheSamePromptAndShape() throws {
        // The version's own size wins over the action's ratio, so takes keep the shape they had.
        let version = ImageVersion(
            fileName: "image.png", description: "A fox", prompt: "A fox", seed: 3,
            size: PixelSize(width: 896, height: 1152), inputFiles: [],
            action: .generate(prompt: "A fox", style: .photorealistic, aspectRatio: .wide)
        )
        let plan = try variantPlan(version)
        #expect(plan.step == .generate(GenerateOperation(
            model: "mflux-community/z-image-turbo-mflux-q8",
            family: "z-image-turbo",
            prompt: "A fox",
            width: 896,
            height: 1152,
            steps: 9,
            seed: 9,
            output: "/conversation/next.png"
        )))
        #expect(plan.description == "A fox")
        #expect(plan.prompt == "A fox")
        #expect(plan.inputFiles.isEmpty)
        #expect(plan.size == PixelSize(width: 896, height: 1152))
    }

    @Test func aTakeFromAnotherPromptKeepsShapeAndQuality() throws {
        let version = ImageVersion(
            fileName: "image.png", description: "A fox", prompt: "A fox", seed: 3,
            size: PixelSize(width: 1024, height: 1024), inputFiles: [],
            action: .generate(prompt: "A fox", style: .illustration, aspectRatio: .square, quality: .draft, count: 3)
        )
        let plan = try PipelinePlanner(catalog: catalog, imageSize: { _ in nil })
            .variantPlan(of: version, folder: folder, output: output, seed: 9, prompt: "A grey fox")
        guard case .generate(let operation) = plan.step else {
            Issue.record("Expected a generation")
            return
        }
        #expect(operation.prompt == "masterpiece, best quality, score_7, safe, A grey fox")
        #expect(operation.steps == 6)
        #expect((operation.width, operation.height) == (1024, 1024))
        // The take is described by its own prompt, which is what later turns read.
        #expect(plan.description == "A grey fox")
        #expect(plan.prompt == "A grey fox")
    }

    @Test func anEditedVersionReplaysFromItsOwnInputs() throws {
        // The action still says image 2 — the chat number it was asked with — but the source comes
        // from the version's input files, so replay works however far the image has travelled.
        let version = ImageVersion(
            fileName: "image.png",
            description: "A woman in a cafe. Then edited: Make the sweater red.",
            prompt: "Make the sweater red.", seed: 3,
            size: PixelSize(width: 896, height: 1152), inputFiles: ["upload-2.png"],
            action: .edit(instruction: "Make the sweater red.", target: "the sweater", image: 2)
        )
        let plan = try variantPlan(version)
        let operation = try edit(plan)
        #expect(operation.model == catalog.editModel.descriptor.id)
        #expect(operation.images == ["/conversation/upload-2.png"])
        #expect(operation.maskTarget == "the sweater")
        #expect(operation.strength == 1)
        // A single input is not numbered: the wording the edit model saw the first time comes back.
        #expect(operation.prompt == "Make the sweater red. Keep everything else in the image exactly the same.")
        #expect(plan.description == version.description)
        #expect(plan.prompt == "Make the sweater red.")
        #expect(plan.inputFiles == ["upload-2.png"])
    }

    @Test func aFaceSwappedVersionReplaysBothOfItsInputs() throws {
        let version = ImageVersion(
            fileName: "image.png",
            description: "A woman in a cafe. The face was replaced with the face from an uploaded photo.",
            prompt: "The face from image 1 on the person in image 0.", seed: 3,
            size: nil, inputFiles: ["canvas.png", "upload-1.png"],
            action: .swapFace(targetImage: 0, faceImage: 1)
        )
        let plan = try variantPlan(version)
        let operation = try edit(plan)
        #expect(operation.images == ["/conversation/canvas.png", "/conversation/upload-1.png"])
        #expect(operation.maskTarget == "the person's face")
        #expect(operation.prompt.contains("those of the person in image 2"))
        // Without a kept size, the replay follows the shape of its first input.
        #expect(plan.size == PixelSize(width: 896, height: 1152))
    }

    @Test func aComposedVersionReplaysItsInputsInOrder() throws {
        let version = ImageVersion(
            fileName: "image.png",
            description: "A composition of 2 images: The person from image 2 in the pose of image 0.",
            prompt: "The person from image 2 in the pose of image 0.", seed: 3,
            size: PixelSize(width: 1344, height: 768), inputFiles: ["upload-2.png", "canvas.png"],
            action: .compose(instruction: "The person from image 2 in the pose of image 0.", images: [2, 0], aspectRatio: .wide)
        )
        let plan = try variantPlan(version)
        let operation = try edit(plan)
        #expect(operation.images == ["/conversation/upload-2.png", "/conversation/canvas.png"])
        #expect(operation.prompt == "The person from image 1 in the pose of image 2.")
        #expect(operation.maskTarget == nil)
        #expect(plan.size == PixelSize(width: 1344, height: 768))
    }

    @Test func aFollowedVersionReplaysTheSamePictureAndShape() throws {
        let version = ImageVersion(
            fileName: "astronaut.png",
            description: "An astronaut on the moon",
            prompt: "An astronaut on the moon",
            seed: 3,
            size: PixelSize(width: 896, height: 1152),
            inputFiles: ["upload-1.png"],
            action: .follow(prompt: "An astronaut on the moon", image: 1, keep: .pose)
        )
        let plan = try variantPlan(version, imageSize: PixelSize(width: 640, height: 480))
        guard case .follow(let operation, let picture, let keep) = plan.step else { throw PipelineError.noImageToEdit }
        #expect(picture == URL(filePath: "/conversation/upload-1.png"))
        #expect(keep == .pose)
        #expect((operation.width, operation.height, operation.seed) == (896, 1152, 9))
        #expect(operation.prompt == "An astronaut on the moon")
        #expect(plan.inputFiles == ["upload-1.png"])
    }

    @Test func aVersionWithoutAnActionHasNoTakesToDraw() {
        let version = ImageVersion(fileName: "upload.png", description: "A photo uploaded by the user")
        #expect(throws: PipelineError.noRepeatableAction) {
            try variantPlan(version)
        }
    }

    @Test func aMarkedEditOrAnExtensionReplaysTheSameWork() throws {
        let area = MarkedArea(left: 0.6, top: 0, right: 0.8, bottom: 0.66)
        let marked = ImageVersion(
            fileName: "image.png", description: "A room. Then edited: Remove the lamp.",
            prompt: "Remove the lamp.", seed: 3, size: PixelSize(width: 2048, height: 2048), inputFiles: ["canvas.png"],
            action: .edit(instruction: "Remove the lamp.", target: nil, image: 0, area: area)
        )
        let replay = try edit(variantPlan(marked))
        #expect(replay.area == area.edges)
        #expect((replay.width, replay.height) == (2048, 2048))

        let extended = ImageVersion(
            fileName: "image.png", description: "A room. Then given more room around it: More sky.",
            prompt: "More sky.", seed: 3, size: PixelSize(width: 1056, height: 992), inputFiles: ["canvas.png"],
            action: .extend(scene: "More sky.", aspectRatio: nil, side: .top)
        )
        let plan = try variantPlan(extended, imageSize: PixelSize(width: 1248, height: 832))
        guard case .extend(let operation) = plan.step else {
            Issue.record("Expected an extension")
            return
        }
        #expect(operation.image == "/conversation/canvas.png")
        #expect(operation.placement == [0, 283, 1056, 992])
        #expect(operation.seed == 9)
        #expect(plan.description == extended.description)
    }

    @Test func aReplayWithoutItsInputFilesCannotRun() {
        let version = ImageVersion(
            fileName: "image.png", description: "An edit", inputFiles: [],
            action: .edit(instruction: "Make it night.", target: nil, image: 0)
        )
        #expect(throws: PipelineError.noRepeatableAction) {
            try variantPlan(version)
        }
    }

    @Test func aBatchActionNeverPlansOnItsOwn() {
        // Batches replan the parent's action, never their own — on either side of the planner.
        #expect(throws: PipelineError.noRepeatableAction) {
            try plan(.moreLikeThis(count: AssistantAction.batchCount), for: conversation())
        }
        let version = ImageVersion(fileName: "image.png", description: "A take", action: .moreLikeThis(count: 4))
        #expect(throws: PipelineError.noRepeatableAction) {
            try variantPlan(version)
        }
    }

    // MARK: - Enlarging

    @Test func finishingEnlargesTheImageOnTheCanvasAsItIs() throws {
        let plan = try plan(.finish, for: conversation())
        #expect(plan.step == .upscale(UpscaleOperation(
            model: "numz/SeedVR2_comfyUI",
            image: "/conversation/canvas.png",
            width: 1792,
            height: 2304,
            seed: 7,
            output: "/conversation/next.png"
        )))
        // The picture is the same one: it keeps its description, and reads the image it grew from.
        #expect(plan.description == "A woman in a cafe")
        #expect(plan.inputFiles == ["canvas.png"])
        #expect(plan.size == PixelSize(width: 1792, height: 2304))
    }

    @Test func anUploadedPhotoIsEnlargedWhenTheCanvasIsEmpty() throws {
        let plan = try plan(.finish, for: conversation(canvas: false, uploads: 2), imageSize: PixelSize(width: 800, height: 600))
        guard case .upscale(let operation) = plan.step else {
            Issue.record("An upload is enlarged, not drawn again")
            return
        }
        #expect(operation.image == "/conversation/upload-2.png")
        #expect((operation.width, operation.height) == (2368, 1792))
    }

    @Test func anImageThatIsLargeAlreadyCannotGrowFurther() {
        #expect(throws: PipelineError.noHigherQuality) {
            try plan(.finish, for: conversation(), imageSize: PixelSize(width: 1792, height: 2304))
        }
    }

    @Test func anEnlargedImageHasNoDrawingToRepeat() {
        let version = ImageVersion(fileName: "large.png", description: "A fox", inputFiles: ["image.png"], action: .finish)
        #expect(throws: PipelineError.noRepeatableAction) {
            try variantPlan(version)
        }
    }
}
