import Foundation

/// Names a conversation from its first message: the language model writes a short title and a short
/// description for the sidebar, before the assistant processes the request.
struct ConversationNamer {
    let engine: Engine

    /// The title and description, in the language of `text`.
    func titles(for text: String, using model: LanguageModel) async throws -> (title: String, summary: String) {
        let operation = ChatOperation(
            model: model.id,
            messages: [
                ChatOperation.Message(role: "system", content: Self.instructions),
                ChatOperation.Message(role: "user", content: text),
            ],
            tools: []
        )
        let result = try await engine.run(operation)
        guard let titles = Self.parse(result.text ?? "") else {
            throw EngineError(message: "The assistant did not name the image.")
        }
        return titles
    }

    private static let instructions = """
        You name the image a user asks for. \
        Write the title and the description in the very same language as the user's message. \
        Reply with only a JSON object and nothing else: {"title": "...", "description": "..."}. \
        The title is 2 to 5 words naming what the image is. \
        The description is one short sentence about the image the user wants.
        """

    /// The JSON object in `text`, wherever the model put it. `nil` when it is not there or empty.
    static func parse(_ text: String) -> (title: String, summary: String)? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let data = text[open...close].data(using: .utf8),
              let named = try? JSONDecoder().decode(Named.self, from: data)
        else { return nil }
        let title = named.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = named.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !summary.isEmpty else { return nil }
        return (title, summary)
    }

    private struct Named: Decodable {
        let title: String
        let summary: String

        private enum CodingKeys: String, CodingKey {
            case title, summary = "description"
        }
    }
}