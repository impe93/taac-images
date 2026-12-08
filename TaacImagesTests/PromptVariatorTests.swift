import Foundation
import Testing
@testable import TaacImages

struct PromptVariatorTests {
    private let catalog = ModelCatalog.standard
    private var languageModel: LanguageModel { catalog.languageModels[0] }

    @Test func everyImageGetsAPromptWrittenKnowingTheOnesBeforeIt() async throws {
        let engine = FakeEngine()
        engine.script = [EngineResult(text: "  A red fox in the snow.\n"), EngineResult(text: "A grey fox on a frozen lake.")]
        let takes = try await PromptVariator(engine: engine, catalog: catalog).takes(
            on: "Due volpi tra cui scegliere", notes: "Two foxes: a red one, a grey one.",
            style: .illustration, count: 2, using: languageModel
        )
        #expect(takes == ["A red fox in the snow.", "A grey fox on a frozen lake."])

        let requests = engine.operations(of: ChatOperation.self)
        #expect(requests.allSatisfy { $0.model == languageModel.id && $0.tools.isEmpty })
        #expect(requests.allSatisfy { $0.messages.map(\.role) == ["system", "user"] })
        #expect(requests.first?.messages[1].content == """
            The user's request: Due volpi tra cui scegliere

            The assistant's notes: Two foxes: a red one, a grey one.

            Prompts already written:
            none
            """)
        #expect(requests.last?.messages[1].content.hasSuffix("Prompts already written:\n1. A red fox in the snow.") == true)
    }

    @Test func theInstructionsCarryTheRulesOfTheModelThatDrawsTheStyle() {
        for model in catalog.generationModels {
            #expect(PromptVariator.instructions(for: model).contains(model.promptGuide))
        }
    }

    @Test func anEmptyAnswerIsAnError() async {
        let variator = PromptVariator(engine: FakeEngine(), catalog: catalog)
        await #expect(throws: EngineError.self) {
            try await variator.takes(on: "A fox", notes: "A fox.", style: .photorealistic, count: 2, using: languageModel)
        }
    }
}
