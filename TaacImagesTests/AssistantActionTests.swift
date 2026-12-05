import Testing
@testable import TaacImages

struct AssistantActionTests {
    private func action(_ name: String, _ arguments: JSONValue) -> AssistantAction? {
        AssistantAction(toolCall: EngineResult.ToolCall(name: name, arguments: arguments))
    }

    @Test func decodesGeneration() {
        let decoded = action("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "16:9"])
        #expect(decoded == .generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide))
    }

    @Test func generationFallsBackToPhotorealisticSquare() {
        let decoded = action("generate_image", ["prompt": "A red fox", "style": "oil", "aspect_ratio": "2:1"])
        #expect(decoded == .generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .square))
    }

    @Test func generationNeedsAPrompt() {
        #expect(action("generate_image", ["prompt": "", "style": "photorealistic"]) == nil)
    }

    @Test func decodesLocalEdit() {
        let decoded = action("edit_image", ["instruction": "Make it red.", "target": " the sweater ", "image": .number(0)])
        #expect(decoded == .edit(instruction: "Make it red.", target: "the sweater", image: 0))
    }

    @Test func withoutATargetTheWholeImageIsEdited() {
        let decoded = action("edit_image", ["instruction": "Make it night.", "image": "2"])
        #expect(decoded == .edit(instruction: "Make it night.", target: nil, image: 2))
    }

    @Test func decodesFaceSwap() {
        let decoded = action("swap_face", ["target_image": .number(0), "face_image": .number(1)])
        #expect(decoded == .swapFace(targetImage: 0, faceImage: 1))
        #expect(action("swap_face", ["target_image": .number(0)]) == nil)
    }

    @Test func decodesComposition() {
        let decoded = action("compose_images", [
            "instruction": "The person from image 1 wearing the outfit from image 2.",
            "images": [.number(1), .number(2)],
            "aspect_ratio": "3:4",
        ])
        #expect(decoded == .compose(
            instruction: "The person from image 1 wearing the outfit from image 2.",
            images: [1, 2],
            aspectRatio: .portrait
        ))
    }

    @Test func unknownToolIsNotAnAction() {
        #expect(action("upscale_image", ["image": .number(0)]) == nil)
    }

    @Test func everyStyleIsOfferedToTheLanguageModel() {
        let tools = AssistantTools.definitions(styles: ImageStyle.allCases)
        let styles = tools[0]["function"]?["parameters"]?["properties"]?["style"]?["enum"]?.array
        #expect(styles == ["photorealistic", "illustration"])
        #expect(tools.compactMap { $0["function"]?["name"]?.string } == ["generate_image", "edit_image", "swap_face", "compose_images"])
    }

    @Test func editSizeKeepsTheShapeAtOneMegapixel() {
        #expect(PixelSize(width: 4000, height: 3000).fittedToModel == PixelSize(width: 1184, height: 896))
        #expect(PixelSize(width: 896, height: 1152).fittedToModel == PixelSize(width: 896, height: 1152))
    }

    @Test func theClosestStandardRatioNamesAShapesDimensions() {
        #expect(PixelSize(width: 1024, height: 1024).aspectRatio == .square)
        #expect(PixelSize(width: 896, height: 1152).aspectRatio == .portrait)
        #expect(PixelSize(width: 1344, height: 768).aspectRatio == .wide)
        // An upload's own shape falls to the closest standard ratio.
        #expect(PixelSize(width: 640, height: 480).aspectRatio == .landscape)
    }
}
