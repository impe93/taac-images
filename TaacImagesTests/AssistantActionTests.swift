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

    @Test func decodesTheQualityAndTheNumberOfImages() {
        let decoded = action("generate_image", [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "2:3", "quality": "draft", "count": .number(3),
        ])
        #expect(decoded == .generate(prompt: "A red fox", style: .illustration, aspectRatio: .poster, quality: .draft, count: 3))
    }

    @Test func oneRequestAsksForOneToFourImages() {
        func count(_ asked: JSONValue) -> AssistantAction? {
            action("generate_image", ["prompt": "A red fox", "style": "illustration", "aspect_ratio": "1:1", "count": asked])
        }
        let one = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .square)
        #expect(count(.number(0)) == one)
        #expect(count(.number(9)) == .generate(prompt: "A red fox", style: .illustration, aspectRatio: .square, count: 4))
        #expect(count("2") == .generate(prompt: "A red fox", style: .illustration, aspectRatio: .square, count: 2))
    }

    @Test func generationNeedsAPrompt() {
        #expect(action("generate_image", ["prompt": "", "style": "photorealistic"]) == nil)
    }

    @Test func decodesFollowingAPicture() {
        let decoded = action("follow_image", ["prompt": "An astronaut on the moon", "image": .number(1), "keep": "pose"])
        #expect(decoded == .follow(prompt: "An astronaut on the moon", image: 1, keep: .pose))
        // What to keep is required; a value the app does not know keeps the arrangement of the picture.
        let unknown = action("follow_image", ["prompt": "A castle", "image": .number(2), "keep": "outlines"])
        #expect(unknown == .follow(prompt: "A castle", image: 2, keep: .layout))
        #expect(action("follow_image", ["prompt": "", "image": .number(1), "keep": "pose"]) == nil)
    }

    @Test func aPoseIsHeldMoreStrictlyThanALayout() {
        #expect(GuideKind.pose.strength > GuideKind.layout.strength)
        #expect(GuideKind.allCases.allSatisfy { $0.strength > 0 && $0.strength <= 1 })
    }

    @Test func decodesLocalEdit() {
        let decoded = action("edit_image", ["instruction": "Make it red.", "target": " the sweater ", "image": .number(0)])
        #expect(decoded == .edit(instruction: "Make it red.", target: "the sweater", image: 0))
    }

    @Test func decodesHowFarAnEditGoes() {
        let subtle = action("edit_image", ["instruction": "Add snow.", "image": .number(0), "subtle": .bool(true)])
        #expect(subtle == .edit(instruction: "Add snow.", target: nil, image: 0, strength: .subtle))
        // Anything else is a full edit, as before the argument existed.
        let plain = action("edit_image", ["instruction": "Add snow.", "image": .number(0), "subtle": .bool(false)])
        #expect(plain == .edit(instruction: "Add snow.", target: nil, image: 0))
        #expect(EditStrength.full.share == 1)
        #expect(EditStrength.subtle.share < 1)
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

    @Test func decodesFinishingADraft() {
        #expect(action("finish_image", [:]) == .finish)
    }

    @Test func onlyADraftIsFinishedByDrawingItAgain() {
        let draft = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide, quality: .draft, count: 3)
        let standard = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide)
        // One image: the other takes of a batch are not drawn again.
        #expect(draft.finished == standard)
        #expect(standard.finished == nil)
        #expect(AssistantAction.edit(instruction: "Make it night.", target: nil, image: 0).finished == nil)
    }

    @Test(arguments: [
        (PixelSize(width: 1024, height: 1024), PixelSize(width: 2048, height: 2048)),
        (PixelSize(width: 1248, height: 832), PixelSize(width: 2496, height: 1664)),
        // Whatever its size, an image is enlarged to about four megapixels.
        (PixelSize(width: 1440, height: 1440), PixelSize(width: 2048, height: 2048)),
        (PixelSize(width: 512, height: 512), PixelSize(width: 2048, height: 2048)),
        (PixelSize(width: 2496, height: 1664), PixelSize(width: 2496, height: 1664)),
    ])
    func anImageIsEnlargedToFourMegapixelsInItsOwnShape(size: PixelSize, enlarged: PixelSize) {
        #expect(size.enlarged == enlarged)
    }

    @Test func aStoredActionLeavesOutWhatTheLanguageModelLeavesOut() {
        let plain = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide)
        #expect(plain.toolArguments == [
            "prompt": "A red fox", "style": "illustration", "aspect_ratio": "16:9", "quality": "standard",
        ])
        let edit = AssistantAction.edit(instruction: "Add snow.", target: nil, image: 0)
        #expect(edit.toolArguments == ["instruction": "Add snow.", "image": .number(0)])
        let subtle = AssistantAction.edit(instruction: "Add snow.", target: nil, image: 0, strength: .subtle)
        #expect(subtle.toolArguments["subtle"] == .bool(true))
    }

    @Test func anotherTakeKeepsEverythingButThePrompt() {
        let first = AssistantAction.generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide, quality: .best, count: 3)
        #expect(first.replacingPrompt(with: "A grey fox")
            == .generate(prompt: "A grey fox", style: .illustration, aspectRatio: .wide, quality: .best))
    }

    @Test func theChatSaysWhatWasMade() {
        let one = AssistantAction.generate(prompt: "A fox", style: .illustration, aspectRatio: .square)
        let draft = AssistantAction.generate(prompt: "A fox", style: .illustration, aspectRatio: .square, quality: .draft)
        let three = AssistantAction.generate(prompt: "A fox", style: .illustration, aspectRatio: .square, quality: .draft, count: 3)
        #expect(one.confirmation == "Here is your image.")
        #expect(draft.confirmation.contains("quick draft"))
        #expect(three.confirmation.contains("3 different takes"))
        #expect(AssistantAction.finish.confirmation == "Here it is in high quality: the same image, enlarged.")
    }

    @Test func decodesAnExtension() {
        let decoded = action("extend_image", ["scene": "More cloudy sky.", "aspect_ratio": "16:9", "side": "top"])
        #expect(decoded == .extend(scene: "More cloudy sky.", aspectRatio: .wide, side: .top))
        // "all" grows every side; an unknown shape or side is left out rather than refused.
        let all = action("extend_image", ["scene": "More of the beach.", "side": "all"])
        #expect(all == .extend(scene: "More of the beach.", aspectRatio: nil, side: nil))
        let unknown = action("extend_image", ["scene": "More of the beach.", "aspect_ratio": "5:4", "side": "everywhere"])
        #expect(unknown == .extend(scene: "More of the beach.", aspectRatio: nil, side: nil))
    }

    @Test func theMarkedAreaConfinesAnEditAndNothingElse() {
        let area = MarkedArea(left: 0.1, top: 0.2, right: 0.5, bottom: 0.6)
        let edit = AssistantAction.edit(instruction: "Remove the lamp.", target: "the lamp", image: 0, strength: .subtle)
        // The mark replaces the target the language model named: it is where the user pointed.
        #expect(edit.confined(to: area)
            == .edit(instruction: "Remove the lamp.", target: nil, image: 0, strength: .subtle, area: area))
        #expect(edit.confined(to: nil) == edit)
        let generation = AssistantAction.generate(prompt: "A lamp", style: .photorealistic, aspectRatio: .square)
        #expect(generation.confined(to: area) == generation)
    }

    @Test func aStoredBatchKeepsItsCount() {
        #expect(action("more_like_this", ["count": .number(6)]) == .moreLikeThis(count: 6))
    }

    @Test func everyActionSurvivesAJsonRoundTrip() throws {
        let actions: [AssistantAction] = [
            .generate(prompt: "A red fox", style: .illustration, aspectRatio: .wide),
            .generate(prompt: "A red fox", style: .photorealistic, aspectRatio: .panoramic, quality: .best, count: 3),
            .finish,
            .edit(instruction: "Make it red.", target: "the sweater", image: 1),
            .edit(instruction: "Make it night.", target: nil, image: 0),
            .edit(instruction: "Add snow.", target: nil, image: 0, strength: .subtle),
            .edit(instruction: "Remove the lamp.", target: nil, image: 0, area: MarkedArea(left: 0.5, top: 0, right: 0.75, bottom: 0.625)),
            .extend(scene: "More of the sky.", aspectRatio: nil, side: .top),
            .extend(scene: "The rest of the room.", aspectRatio: .wide, side: nil),
            .swapFace(targetImage: 0, faceImage: 1),
            .follow(prompt: "An astronaut on the moon", image: 1, keep: .pose),
            .follow(prompt: "A Scandinavian living room", image: 0, keep: .layout),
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
            "generate_image", "follow_image", "edit_image", "swap_face", "compose_images", "extend_image", "more_like_this", "finish_image",
        ])
    }

    @Test func everyShapeAndQualityIsOfferedToTheLanguageModel() {
        let properties = AssistantTools.definitions(styles: ImageStyle.allCases)[0]["function"]?["parameters"]?["properties"]
        #expect(properties?["aspect_ratio"]?["enum"]?.array == ["1:1", "3:4", "4:3", "2:3", "3:2", "9:16", "16:9", "21:9"])
        #expect(properties?["quality"]?["enum"]?.array == ["draft", "standard", "best"])
    }

    @Test func whatUsuallyStaysAsItIsNeedNotBeWritten() {
        let tools = AssistantTools.definitions(styles: ImageStyle.allCases)
        #expect(tools[0]["function"]?["parameters"]?["required"]?.array == ["prompt", "style", "aspect_ratio", "quality"])
        #expect(tools[1]["function"]?["parameters"]?["required"]?.array == ["image", "keep", "prompt"])
        #expect(tools[1]["function"]?["parameters"]?["properties"]?["keep"]?["enum"]?.array == ["pose", "layout"])
        #expect(tools[2]["function"]?["parameters"]?["required"]?.array == ["instruction", "image"])
        #expect(tools[2]["function"]?["parameters"]?["properties"]?["subtle"]?["type"] == "boolean")
    }

    @Test func everyShapeIsAboutOneMegapixelInMultiplesOf32() {
        for ratio in AspectRatio.allCases {
            let size = ratio.size
            #expect(size.width.isMultiple(of: 32) && size.height.isMultiple(of: 32))
            #expect(abs(Double(size.width * size.height) / Double(1024 * 1024) - 1) < 0.06)
            // The pixels really have the shape the ratio names.
            let named = ratio.rawValue.split(separator: ":").compactMap { Double($0) }
            #expect(abs(ratio.shape - named[0] / named[1]) < 0.06)
        }
    }

    @Test func theBestQualityDoublesThePixels() {
        #expect(AspectRatio.square.size.scaled(by: RenderQuality.best.scale) == PixelSize(width: 1440, height: 1440))
        #expect(AspectRatio.portrait.size.scaled(by: RenderQuality.best.scale) == PixelSize(width: 1248, height: 1600))
        #expect(AspectRatio.wide.size.scaled(by: RenderQuality.draft.scale) == AspectRatio.wide.size)
    }

    @Test func editSizeKeepsTheShapeAtOneMegapixel() {
        #expect(PixelSize(width: 4000, height: 3000).fittedToModel == PixelSize(width: 1184, height: 896))
        #expect(PixelSize(width: 896, height: 1152).fittedToModel == PixelSize(width: 896, height: 1152))
    }

    @Test func theClosestStandardRatioNamesAShapesDimensions() {
        #expect(PixelSize(width: 1024, height: 1024).aspectRatio == .square)
        #expect(PixelSize(width: 896, height: 1152).aspectRatio == .portrait)
        #expect(PixelSize(width: 1344, height: 768).aspectRatio == .wide)
        #expect(PixelSize(width: 832, height: 1248).aspectRatio == .poster)
        #expect(PixelSize(width: 2208, height: 928).aspectRatio == .panoramic)
        // An upload's own shape falls to the closest standard ratio.
        #expect(PixelSize(width: 640, height: 480).aspectRatio == .landscape)
    }
}
