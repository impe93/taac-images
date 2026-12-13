import Foundation

/// Writes the prompts of the images the user asked for at once, one prompt per image.
/// The image models draw nearly the same picture from the same prompt whatever the seed, so
/// images that should differ need prompts that differ.
struct PromptVariator {
    let engine: Engine
    let catalog: ModelCatalog

    /// `count` prompts for `request` in `style`, each a different picture than the ones before it.
    /// `notes` is what the assistant wrote as the prompt of its call: sometimes the prompt of one
    /// image, sometimes an idea for each.
    func takes(
        on request: String,
        notes: String,
        style: ImageStyle,
        count: Int,
        using model: LanguageModel
    ) async throws -> [String] {
        let instructions = Self.instructions(for: catalog.generationModel(for: style))
        var prompts: [String] = []
        for _ in 0..<count {
            prompts.append(try await engine.write(
                Self.brief(request: request, notes: notes, prompts: prompts),
                following: instructions,
                using: model
            ))
        }
        return prompts
    }

    static func instructions(for model: GenerationModel) -> String {
        """
        You write prompts for an image model. The user asked for several different images at once, and \
        each image is drawn from a prompt of its own. After the user's request come the assistant's notes \
        on the images and the prompts already written. Write the prompt for the next image: one single \
        picture, never a set or a collage of several, that answers the request and is clearly different \
        from the pictures already written. When the notes list an idea for each image, take the next idea \
        that has not been used; otherwise keep the subject and everything the user asked for, and change \
        what they left open, such as how the subject looks and what it is doing, the place, the framing \
        and the camera angle, the light, the colours and the mood.
        The prompt follows the rules of the image model:
        \(model.promptGuide)
        Answer with the new prompt only, in English: no title, no number, no quotation marks around it, \
        no comment.
        """
    }

    static func brief(request: String, notes: String, prompts: [String]) -> String {
        let written = prompts.isEmpty
            ? "none"
            : prompts.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
        return "The user's request: \(request)\n\nThe assistant's notes: \(notes)\n\nPrompts already written:\n\(written)"
    }
}
