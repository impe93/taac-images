import Testing
@testable import TaacImages

struct ModelCatalogTests {
    private let catalog = ModelCatalog.standard

    @Test(arguments: [(8, "Gemma 4 E4B"), (16, "Gemma 4 E4B"), (32, "Gemma 4 12B (Q4)"), (64, "Gemma 4 12B (Q4)")])
    func recommendsTheLanguageModelThatSuitsTheMemory(memoryGB: Int, name: String) {
        #expect(catalog.recommendedLanguageModel(memoryGB: memoryGB).descriptor.name == name)
    }

    @Test func anUncensoredModelIsOfferedButNeverRecommended() {
        let optional = catalog.languageModels.filter { $0.recommendedMemoryGB == nil }
        #expect(optional.map(\.descriptor.name) == ["Gemma 4 12B Uncensored"])
        for memoryGB in [8, 32, 128] {
            #expect(!optional.contains(catalog.recommendedLanguageModel(memoryGB: memoryGB)))
        }
    }

    @Test func everyStyleHasAModel() {
        for style in ImageStyle.allCases {
            #expect(catalog.generationModel(for: style).styles.contains(style))
        }
    }

    @Test func restrictedLicensesSayWhatTheyRestrict() {
        #expect(catalog.editModel.descriptor.license.restriction?.contains("Non-commercial") == true)
        #expect(catalog.generationModel(for: .photorealistic).descriptor.license.restriction == nil)
    }

    @Test func imageModelsCoverGenerationAndEditing() {
        #expect(catalog.imageModels == catalog.generationModels.map(\.descriptor) + [catalog.editModel.descriptor])
    }
}
