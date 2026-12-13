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

    @Test func imageModelsCoverGenerationGuidesEditingAndEnlarging() {
        #expect(catalog.imageModels == catalog.generationModels.map(\.descriptor) + [
            catalog.controlModel.descriptor, catalog.depthModel, catalog.editModel.descriptor, catalog.upscaleModel,
        ])
    }

    @Test func theControlNetworkSteersThePhotorealisticModelAndTheDepthModelIsACoreMLPackage() {
        #expect(catalog.generationModel(for: catalog.controlModel.style).family == "z-image-turbo")
        #expect(catalog.controlModel.descriptor.files?.count == 1)
        #expect(catalog.depthModel.files?.allSatisfy { $0.hasPrefix(ModelCatalog.depthPackage + "/") } == true)
    }

    @Test func theUpscaleModelIsTwoFilesOfALargerRepository() {
        #expect(catalog.upscaleModel.files == ["seedvr2_ema_3b_fp16.safetensors", "ema_vae_fp16.safetensors"])
        #expect(catalog.editModel.descriptor.files == nil)
    }
}
