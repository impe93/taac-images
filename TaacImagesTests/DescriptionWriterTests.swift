import Foundation
import Testing
@testable import TaacImages

struct DescriptionWriterTests {
    private let catalog = ModelCatalog.standard
    private var languageModel: LanguageModel { catalog.languageModels[0] }

    @Test func theNotesAreRewrittenWithoutTools() async throws {
        let engine = FakeEngine()
        engine.script = [EngineResult(text: "  A bright Scandinavian living room.\n")]
        let description = try await DescriptionWriter(engine: engine, catalog: catalog).description(
            of: "The green sofa is replaced by a grey one.", request: "Same room, Scandinavian style", using: languageModel
        )
        #expect(description == "A bright Scandinavian living room.")

        let request = try #require(engine.operations(of: ChatOperation.self).first)
        #expect(request.model == languageModel.id && request.tools.isEmpty)
        #expect(request.messages.map(\.role) == ["system", "user"])
        #expect(request.messages[1].content == """
            The user's request: Same room, Scandinavian style

            The assistant's notes: The green sofa is replaced by a grey one.
            """)
    }

    @Test func theInstructionsCarryTheRulesOfTheModelTheNetworkSteers() {
        let model = catalog.generationModel(for: catalog.controlModel.style)
        #expect(DescriptionWriter.instructions(for: model).contains(model.promptGuide))
    }

    @Test func anEmptyAnswerIsAnError() async {
        let writer = DescriptionWriter(engine: FakeEngine(), catalog: catalog)
        await #expect(throws: EngineError.self) {
            try await writer.description(of: "A room.", request: "Same room", using: languageModel)
        }
    }
}
