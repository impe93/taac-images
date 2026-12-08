import Foundation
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

    @Test func theBatchToolTakesNoArguments() {
        #expect(action("more_like_this", [:]) == .moreLikeThis(count: AssistantAction.batchCount))
    }

    @Test func aStoredBatchKeepsItsCount() {
        #expect(action("more_like_this", ["count": .number(6)]) == .moreLikeThis(count: 6))
    }

    @Test func everyActionSurvivesAJsonRoundTrip() throws {
        let actions: [AssistantAction] = [
            .generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide),
            .edit(instruction: "Make it red.", target: "the sweater", image: 1),
            .edit(instruction: "Make it night.", target: nil, image: 0),
            .swapFace(targetImage: 0, faceImage: 1),
            .compose(instruction: "The person from image 2 in the pose of image 0.", images: [2, 0], aspectRatio: .wide),
            .compose(instruction: "No shape asked for.", images: [1], aspectRatio: nil),
            .moreLikeThis(count: AssistantAction.batchCount),
            .moreLikeThis(count: 6),
        ]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for action in actions {
            #expect(try decoder.decode(AssistantAction.self, from: encoder.encode(action)) == action)
        }
    }

    @Test func aStoredActionKeepsTheShapeOfItsToolCall() throws {
        let data = try JSONEncoder().encode(AssistantAction.edit(instruction: "Make it night.", target: nil, image: 2))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["name"] as? String == "edit_image")
        let arguments = try #require(object["arguments"] as? [String: Any])
        #expect(arguments["instruction"] as? String == "Make it night.")
        #expect(arguments["image"] as? Int == 2)
        // No target: the whole image is edited, so the argument is left out.
        #expect(arguments["target"] == nil)
    }

    @Test func storedUnknownToolsDoNotDecode() {
        let json = #"{"name": "upscale_image", "arguments": {}}"#.data(using: .utf8)!
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AssistantAction.self, from: json)
        }
    }

    @Test func aBatchStoredWithoutItsArgumentsReadsAsTheDefaultSize() throws {
        let json = #"{"name": "more_like_this"}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(AssistantAction.self, from: json) == .moreLikeThis(count: AssistantAction.batchCount))
    }

    @Test func everyStyleIsOfferedToTheLanguageModel() {
        let tools = AssistantTools.definitions(styles: ImageStyle.allCases)
        let styles = tools[0]["function"]?["parameters"]?["properties"]?["style"]?["enum"]?.array
        #expect(styles == ["photorealistic", "illustration"])
        #expect(tools.compactMap { $0["function"]?["name"]?.string } == [
            "generate_image", "edit_image", "swap_face", "compose_images", "more_like_this",
        ])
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
