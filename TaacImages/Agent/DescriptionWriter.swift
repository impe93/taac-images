import Foundation

/// Rewrites the assistant's notes on an image that follows a picture as the description of the finished
/// image. Looking at the user's picture, the language model writes the notes as the changes the picture
/// needs ("the green sofa is replaced by a grey one"), whatever its instructions say; the image model never
/// sees the picture and draws everything a prompt names, the green sofa too. Asked to rewrite, with nothing
/// else to do, the language model leaves the changes out.
struct DescriptionWriter {
    let engine: Engine
    let catalog: ModelCatalog

    /// The prompt of the image the user asked for with `request`, from the assistant's `notes` on it.
    func description(of notes: String, request: String, using model: LanguageModel) async throws -> String {
        try await engine.write(
            Self.brief(request: request, notes: notes),
            following: Self.instructions(for: catalog.generationModel(for: catalog.controlModel.style)),
            using: model
        )
    }

    static func instructions(for model: GenerationModel) -> String {
        """
        You write prompts for an image model that draws a new image from text alone. It never sees the user's \
        picture and cannot follow changes: it draws every object a prompt names, as the prompt names it. After \
        the user's request come the assistant's notes on the new image, which may be written as changes to the \
        user's picture. Rewrite them as the description of the finished image, as if you were looking at it: \
        keep every object, where it is, and every detail of how it looks now; name each object only as it looks \
        in the new image, and leave out what it was before, what it replaces, and any mention of a picture, an \
        original, a reference or a sketch. No sentence says that something changed, stayed, was replaced or took \
        the place of something else. Keep the medium the notes open with.
        The prompt follows the rules of the image model:
        \(model.promptGuide)
        Answer with the new prompt only, in English: no title, no quotation marks around it, no comment.
        """
    }

    static func brief(request: String, notes: String) -> String {
        "The user's request: \(request)\n\nThe assistant's notes: \(notes)"
    }
}
