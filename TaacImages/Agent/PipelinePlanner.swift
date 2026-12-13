import Foundation

/// A model run that produces the next version of the image.
enum PipelineStep: Equatable {
    case generate(GenerateOperation)
    /// The guide is drawn from `picture` first, into the operation's `guide` file.
    case follow(FollowOperation, picture: URL, keep: GuideKind)
    case edit(EditOperation)
    case extend(ExtendOperation)
    case upscale(UpscaleOperation)
}

struct PipelinePlan: Equatable {
    let step: PipelineStep
    /// What the resulting image shows; stored with the version for later turns.
    let description: String
    /// The request as it was written for the image models, shown beside the result in the sidebar.
    let prompt: String
    /// The images the generation reads — uploads or the image it edits — as file names in the folder.
    let inputFiles: [String]

    /// The pixel size the generation renders at.
    var size: PixelSize {
        switch step {
        case .generate(let operation): PixelSize(width: operation.width, height: operation.height)
        case .follow(let operation, _, _): PixelSize(width: operation.width, height: operation.height)
        case .edit(let operation): PixelSize(width: operation.width, height: operation.height)
        case .extend(let operation): PixelSize(width: operation.width, height: operation.height)
        case .upscale(let operation): PixelSize(width: operation.width, height: operation.height)
        }
    }
}

enum PipelineError: LocalizedError, Equatable {
    case noImageToEdit
    case unknownImage(Int)
    case noRepeatableAction
    case noHigherQuality

    var errorDescription: String? {
        switch self {
        case .noHigherQuality: "The image on the canvas is already at its highest quality."
        case .noImageToEdit: "There is no image to work on yet."
        case .unknownImage(let number): "Image \(number) does not exist in this conversation."
        case .noRepeatableAction: "More takes can only be drawn of an image the app generated or edited, not of an enlarged one."
        }
    }
}

/// Turns the assistant's decision into the model run that carries it out.
///
/// Routing rule: new images come from the generation model that matches the style; a new image that follows
/// the pose or the layout of a picture comes from the photorealistic model steered by the
/// control network; anything that must respect existing pixels goes to the edit model, masked to a region
/// whenever the change is local so the rest of the image is kept exactly as it was — the area the user
/// marked, or the object the assistant named; an image that gets more room goes to the edit model too,
/// which fills only the new space; an image that only has to grow goes to the upscale model.
struct PipelinePlanner {
    let catalog: ModelCatalog
    /// Pixel size of an image file.
    let imageSize: (URL) -> PixelSize?

    /// An image the plan reads: where it is and what is known about its content.
    private struct Source {
        let fileName: String
        let url: URL
        let description: String
    }

    func plan(
        _ action: AssistantAction,
        for conversation: Conversation,
        folder: URL,
        output: URL,
        seed: Int
    ) throws -> PipelinePlan {
        func source(_ number: Int) throws -> Source {
            if number == 0 {
                guard let fileName = conversation.canvasFileName else { throw PipelineError.noImageToEdit }
                return Source(
                    fileName: fileName,
                    url: folder.appending(path: fileName),
                    description: conversation.selectedVersion?.description ?? "A photo uploaded by the user"
                )
            }
            guard conversation.attachments.indices.contains(number - 1) else { throw PipelineError.unknownImage(number) }
            let upload = conversation.attachments[number - 1]
            return Source(fileName: upload.fileName, url: folder.appending(path: upload.fileName), description: "A photo uploaded by the user")
        }

        switch action {
        case .generate(let prompt, let style, let aspectRatio, let quality, _):
            return PipelinePlan(
                step: generate(
                    prompt: prompt,
                    style: style,
                    size: aspectRatio.size.scaled(by: quality.scale),
                    quality: quality,
                    seed: seed,
                    output: output
                ),
                description: prompt,
                prompt: prompt,
                inputFiles: []
            )

        case .follow(let prompt, let image, let keep):
            let picture = try source(image)
            return PipelinePlan(
                step: follow(prompt: prompt, picture: picture, keep: keep, size: outputSize(matching: picture), seed: seed, output: output),
                description: prompt,
                prompt: prompt,
                inputFiles: [picture.fileName]
            )

        case .edit(let instruction, let target, let image, let strength, let area):
            let base = try source(image)
            return PipelinePlan(
                step: edit(
                    prompt: "\(Self.renumbered(instruction, images: [image])) Keep everything else in the image exactly the same.",
                    sources: [base],
                    maskTarget: target,
                    area: area,
                    strength: strength,
                    // A marked area is put back into the image at the image's own size.
                    size: area == nil ? outputSize(matching: base) : ownSize(of: base),
                    seed: seed,
                    output: output
                ),
                description: "\(base.description). Then edited: \(instruction)",
                prompt: instruction,
                inputFiles: [base.fileName]
            )

        case .extend(let scene, let aspectRatio, let side):
            let base = try source(0)
            return PipelinePlan(
                step: extend(base, scene: scene, aspectRatio: aspectRatio, side: side, seed: seed, output: output),
                description: "\(base.description). Then given more room around it: \(scene)",
                prompt: scene,
                inputFiles: [base.fileName]
            )

        case .swapFace(let targetImage, let faceImage):
            let base = try source(targetImage)
            let face = try source(faceImage)
            return PipelinePlan(
                step: edit(
                    prompt: Self.faceSwapPrompt,
                    sources: [base, face],
                    maskTarget: "the person's face",
                    size: outputSize(matching: base),
                    seed: seed,
                    output: output
                ),
                description: "\(base.description). The face was replaced with the face from an uploaded photo.",
                prompt: "The face from image \(faceImage) on the person in image \(targetImage).",
                inputFiles: [base.fileName, face.fileName]
            )

        case .compose(let instruction, let images, let aspectRatio):
            let sources = try images.map(source)
            let prompt = Self.renumbered(instruction, images: images)
            return PipelinePlan(
                step: edit(
                    prompt: prompt,
                    sources: sources,
                    maskTarget: nil,
                    size: aspectRatio?.size ?? outputSize(matching: sources[0]),
                    seed: seed,
                    output: output
                ),
                description: "A composition of \(sources.count) images: \(instruction)",
                prompt: instruction,
                inputFiles: sources.map(\.fileName)
            )

        case .finish:
            // A draft is finished by drawing it again (`AssistantAction.finished`): here the image is enlarged as it is.
            let base = try source(0)
            let current = imageSize(base.url) ?? AspectRatio.square.size
            let size = current.enlarged
            guard size.width > current.width else { throw PipelineError.noHigherQuality }
            return PipelinePlan(
                step: .upscale(UpscaleOperation(
                    model: catalog.upscaleModel.id,
                    image: base.url.path,
                    width: size.width,
                    height: size.height,
                    seed: seed,
                    output: output.path
                )),
                description: base.description,
                prompt: conversation.selectedVersion?.prompt ?? "",
                inputFiles: [base.fileName]
            )

        case .moreLikeThis:
            // Does not plan on its own: it replays the action of the image on the canvas.
            throw PipelineError.noRepeatableAction
        }
    }

    /// The model run of a new image: the model of its style, at the steps of its quality.
    private func generate(prompt: String, style: ImageStyle, size: PixelSize, quality: RenderQuality, seed: Int, output: URL) -> PipelineStep {
        let model = catalog.generationModel(for: style)
        return .generate(GenerateOperation(
            model: model.descriptor.id,
            family: model.family,
            prompt: model.prefixed(prompt),
            width: size.width,
            height: size.height,
            steps: model.steps(for: quality),
            seed: seed,
            output: output.path
        ))
    }

    /// The model run of a new image that follows a picture: the generation model the control network steers,
    /// holding the drawing to the guide of `keep` as strictly as that kind of guide asks. The guide is drawn
    /// next to the output, and named after it.
    private func follow(prompt: String, picture: Source, keep: GuideKind, size: PixelSize, seed: Int, output: URL) -> PipelineStep {
        let control = catalog.controlModel
        let model = catalog.generationModel(for: control.style)
        return .follow(
            FollowOperation(
                model: model.descriptor.id,
                controlNet: control.descriptor.id,
                prompt: model.prefixed(prompt),
                guide: output.deletingPathExtension().appendingPathExtension("guide.png").path,
                strength: keep.strength,
                width: size.width,
                height: size.height,
                steps: control.steps,
                seed: seed,
                output: output.path
            ),
            picture: picture.url,
            keep: keep
        )
    }

    /// The model run every edit-style action shares: the edit model over the source images.
    /// `strength` is how far an edit of one image moves it; the actions that build an image from several have none.
    private func edit(
        prompt: String,
        sources: [Source],
        maskTarget: String?,
        area: MarkedArea? = nil,
        strength: EditStrength? = nil,
        size: PixelSize,
        seed: Int,
        output: URL
    ) -> PipelineStep {
        .edit(EditOperation(
            model: catalog.editModel.descriptor.id,
            prompt: prompt,
            images: sources.map(\.url.path),
            maskTarget: maskTarget,
            area: area?.edges,
            strength: strength?.share ?? 1,
            // A full edit of one image shows enough to be checked against its instruction.
            verify: strength == .full,
            width: size.width,
            height: size.height,
            steps: catalog.editModel.steps,
            seed: seed,
            output: output.path
        ))
    }

    /// The model run that gives an image more room: the edit model draws the new space around it.
    private func extend(_ base: Source, scene: String, aspectRatio: AspectRatio?, side: ImageSide?, seed: Int, output: URL) -> PipelineStep {
        let extended = ownSize(of: base).extended(to: aspectRatio, toward: side)
        return .extend(ExtendOperation(
            model: catalog.editModel.descriptor.id,
            prompt: Self.extendPrompt(scene),
            image: base.url.path,
            width: extended.canvas.width,
            height: extended.canvas.height,
            placement: extended.placement,
            steps: catalog.editModel.steps,
            seed: seed,
            output: output.path
        ))
    }

    private func ownSize(of source: Source) -> PixelSize {
        imageSize(source.url) ?? AspectRatio.square.size
    }

    private func outputSize(matching source: Source) -> PixelSize {
        ownSize(of: source).fittedToModel
    }

    /// What the edit model is told when it fills the new space of an extended image, which it is shown white.
    static func extendPrompt(_ scene: String) -> String {
        let showing = scene.isEmpty ? "" : ": \(scene.trimmingCharacters(in: .punctuationCharacters))"
        return """
            Fill the white margins around the picture so that the scene continues naturally beyond its \
            edges\(showing). Match the light, perspective, colours and style of the picture, so that no \
            border or seam is visible.
            """
    }

    /// The fixed wording the swap-face action always renders with.
    private static let faceSwapPrompt = """
        Replace only the facial features of the person in image 1 with those of the person in \
        image 2: the eyes, eyebrows, nose, mouth, face shape and skin tone come from image 2. \
        Keep the head angle, gaze direction, hairstyle and hair colour, expression, lighting, \
        clothing and background of image 1 unchanged. Photorealistic skin texture, seamless \
        and natural blend.
        """

    /// Another take of a version: the same action replayed with a new seed.
    ///
    /// The sources come from the version's own input files rather than chat numbers, so replay works
    /// however far the image has travelled; the prompt is rebuilt from the action's own numbers, so
    /// the edit model sees exactly the wording it saw the first time.
    ///
    /// A generated image can be replayed from another `prompt`: a different take on the same request.
    func variantPlan(
        of version: ImageVersion,
        folder: URL,
        output: URL,
        seed: Int,
        prompt newPrompt: String? = nil
    ) throws -> PipelinePlan {
        guard let action = version.action else { throw PipelineError.noRepeatableAction }

        func source(at index: Int) throws -> Source {
            guard version.inputFiles.indices.contains(index) else { throw PipelineError.noRepeatableAction }
            let fileName = version.inputFiles[index]
            return Source(fileName: fileName, url: folder.appending(path: fileName), description: "")
        }

        switch action {
        case .generate(let prompt, let style, let aspectRatio, let quality, _):
            return PipelinePlan(
                step: generate(
                    prompt: newPrompt ?? prompt,
                    style: style,
                    size: version.size ?? aspectRatio.size.scaled(by: quality.scale),
                    quality: quality,
                    seed: seed,
                    output: output
                ),
                description: newPrompt ?? version.description,
                prompt: newPrompt ?? version.prompt,
                inputFiles: version.inputFiles
            )

        case .follow(let prompt, _, let keep):
            let picture = try source(at: 0)
            return PipelinePlan(
                step: follow(
                    prompt: prompt,
                    picture: picture,
                    keep: keep,
                    size: version.size ?? outputSize(matching: picture),
                    seed: seed,
                    output: output
                ),
                description: version.description,
                prompt: version.prompt,
                inputFiles: version.inputFiles
            )

        case .edit(let instruction, let target, let image, let strength, let area):
            let base = try source(at: 0)
            return PipelinePlan(
                step: edit(
                    prompt: "\(Self.renumbered(instruction, images: [image])) Keep everything else in the image exactly the same.",
                    sources: [base],
                    maskTarget: target,
                    area: area,
                    strength: strength,
                    size: version.size ?? outputSize(matching: base),
                    seed: seed,
                    output: output
                ),
                description: version.description,
                prompt: version.prompt,
                inputFiles: version.inputFiles
            )

        case .swapFace:
            let sources = [try source(at: 0), try source(at: 1)]
            return PipelinePlan(
                step: edit(
                    prompt: Self.faceSwapPrompt,
                    sources: sources,
                    maskTarget: "the person's face",
                    size: version.size ?? outputSize(matching: sources[0]),
                    seed: seed,
                    output: output
                ),
                description: version.description,
                prompt: version.prompt,
                inputFiles: version.inputFiles
            )

        case .extend(let scene, let aspectRatio, let side):
            return PipelinePlan(
                step: extend(try source(at: 0), scene: scene, aspectRatio: aspectRatio, side: side, seed: seed, output: output),
                description: version.description,
                prompt: version.prompt,
                inputFiles: version.inputFiles
            )

        case .compose(let instruction, let images, _):
            let sources = try images.indices.map { try source(at: $0) }
            return PipelinePlan(
                step: edit(
                    prompt: Self.renumbered(instruction, images: images),
                    sources: sources,
                    maskTarget: nil,
                    size: version.size ?? outputSize(matching: sources[0]),
                    seed: seed,
                    output: output
                ),
                description: version.description,
                prompt: version.prompt,
                inputFiles: version.inputFiles
            )

        case .moreLikeThis, .finish:
            // A batch is never stored on a version, and an enlarged image has no drawing of its own to repeat.
            throw PipelineError.noRepeatableAction
        }
    }

    /// Rewrites "image N" from chat numbering to the position of that image in `images`, which is how
    /// the edit model refers to its inputs. A single input has no number: it is just "the image".
    ///
    /// The model's own guide writes the inputs as tags ("<image1>"). Tried here, the tags changed nothing
    /// in most compositions and took the person from the wrong image in one, so the plain wording stays.
    static func renumbered(_ instruction: String, images: [Int]) -> String {
        instruction.replacing(/(?i)image (\d+)/) { match in
            guard let number = Int(match.1), let position = images.firstIndex(of: number) else {
                return String(match.0)
            }
            return images.count == 1 ? "the image" : "image \(position + 1)"
        }
    }
}
