import Foundation

/// A model run that produces the next version of the image.
enum PipelineStep: Equatable {
    case generate(GenerateOperation)
    case edit(EditOperation)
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
        case .edit(let operation): PixelSize(width: operation.width, height: operation.height)
        }
    }
}

enum PipelineError: LocalizedError, Equatable {
    case noImageToEdit
    case unknownImage(Int)

    var errorDescription: String? {
        switch self {
        case .noImageToEdit: "There is no image to work on yet."
        case .unknownImage(let number): "Image \(number) does not exist in this conversation."
        }
    }
}

/// Turns the assistant's decision into the model run that carries it out.
///
/// Routing rule: new images come from the generation model that matches the style; anything that must
/// respect existing pixels goes to the edit model, masked to a region whenever the change is local so the
/// rest of the image is kept exactly as it was.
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

        func edit(prompt: String, sources: [Source], maskTarget: String?, size: PixelSize) -> PipelineStep {
            .edit(EditOperation(
                model: catalog.editModel.descriptor.id,
                prompt: prompt,
                images: sources.map(\.url.path),
                maskTarget: maskTarget,
                width: size.width,
                height: size.height,
                steps: catalog.editModel.steps,
                seed: seed,
                output: output.path
            ))
        }

        func outputSize(matching source: Source) -> PixelSize {
            (imageSize(source.url) ?? AspectRatio.square.size).fittedToModel
        }

        switch action {
        case .generate(let prompt, let style, let aspectRatio):
            let model = catalog.generationModel(for: style)
            let size = aspectRatio.size
            return PipelinePlan(
                step: .generate(GenerateOperation(
                    model: model.descriptor.id,
                    family: model.family,
                    prompt: model.prefixed(prompt),
                    width: size.width,
                    height: size.height,
                    steps: model.steps,
                    seed: seed,
                    output: output.path
                )),
                description: prompt,
                prompt: prompt,
                inputFiles: []
            )

        case .edit(let instruction, let target, let image):
            let base = try source(image)
            return PipelinePlan(
                step: edit(
                    prompt: "\(Self.renumbered(instruction, images: [image])) Keep everything else in the image exactly the same.",
                    sources: [base],
                    maskTarget: target,
                    size: outputSize(matching: base)
                ),
                description: "\(base.description). Then edited: \(instruction)",
                prompt: instruction,
                inputFiles: [base.fileName]
            )

        case .swapFace(let targetImage, let faceImage):
            let base = try source(targetImage)
            let face = try source(faceImage)
            return PipelinePlan(
                step: edit(
                    prompt: """
                        Replace only the facial features of the person in image 1 with those of the person in \
                        image 2: the eyes, eyebrows, nose, mouth, face shape and skin tone come from image 2. \
                        Keep the head angle, gaze direction, hairstyle and hair colour, expression, lighting, \
                        clothing and background of image 1 unchanged. Photorealistic skin texture, seamless \
                        and natural blend.
                        """,
                    sources: [base, face],
                    maskTarget: "the person's face",
                    size: outputSize(matching: base)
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
                    size: aspectRatio?.size ?? outputSize(matching: sources[0])
                ),
                description: "A composition of \(sources.count) images: \(instruction)",
                prompt: instruction,
                inputFiles: sources.map(\.fileName)
            )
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
