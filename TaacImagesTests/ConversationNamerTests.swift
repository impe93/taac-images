import Foundation
import Testing
@testable import TaacImages

struct ConversationNamerTests {
    private let languageModel = ModelCatalog.standard.languageModels[0]

    @Test func readsTheTitleAndDescription() {
        let titles = ConversationNamer.parse(#"{"title": "Red fox", "description": "A fox in the snow"}"#)
        #expect(titles?.title == "Red fox")
        #expect(titles?.summary == "A fox in the snow")
    }

    @Test func findsTheObjectWhereverTheModelPutIt() {
        let titles = ConversationNamer.parse("Sure!\n{\"title\": \"A\", \"description\": \"B\"}\nHope that helps.")
        #expect(titles?.title == "A")
        #expect(titles?.summary == "B")
    }

    @Test func rejectsAMissingOrEmptyName() {
        #expect(ConversationNamer.parse("no JSON here") == nil)
        #expect(ConversationNamer.parse(#"{"title": "A"}"#) == nil)
        #expect(ConversationNamer.parse(#"{"title": "  ", "description": "B"}"#) == nil)
        #expect(ConversationNamer.parse(#"{"title": "A", "description": ""}"#) == nil)
    }

    @Test func asksTheModelWithoutTools() async throws {
        let engine = FakeEngine()
        engine.results["chat"] = Fixture.names(title: "Red fox", summary: "A fox in the snow")

        let titles = try await ConversationNamer(engine: engine).titles(for: "Un renard rouge", using: languageModel)
        #expect(titles.title == "Red fox")
        #expect(titles.summary == "A fox in the snow")

        let operation = try #require(engine.operations(of: ChatOperation.self).first)
        #expect(operation.model == languageModel.id)
        #expect(operation.tools.isEmpty)
        #expect(operation.messages.last?.content == "Un renard rouge")
        // The name must come out in the language the user wrote in.
        #expect(operation.messages.first?.content.contains("same language") == true)
    }

    @Test func aModelThatDoesNotAnswerWithJSONFails() async {
        let engine = FakeEngine()
        engine.results["chat"] = EngineResult(text: "I cannot name that.")
        await #expect(throws: EngineError.self) {
            try await ConversationNamer(engine: engine).titles(for: "A fox", using: languageModel)
        }
    }
}