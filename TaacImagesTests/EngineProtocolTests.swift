import Foundation
import Testing
@testable import TaacImages

struct EngineProtocolTests {
    @Test func aRequestIsOneJSONLineTaggedWithItsOperationAndID() throws {
        let operation = EditOperation(
            model: "edit-model", prompt: "Make it red.", images: ["/a.png"], maskTarget: "the car",
            width: 1024, height: 1024, steps: 8, seed: 3, output: "/b.png"
        )
        let line = try EngineProcess.line(for: operation, id: "42")
        #expect(line.last == UInt8(ascii: "\n"))
        #expect(line.filter { $0 == UInt8(ascii: "\n") }.count == 1)

        let request = try JSONDecoder().decode(JSONValue.self, from: line)
        #expect(request["id"] == "42")
        #expect(request["op"] == "edit")
        #expect(request["mask_target"] == "the car")
        #expect(request["images"] == ["/a.png"])
        #expect(request["steps"]?.int == 8)
    }

    @Test func photosTravelWithTheirMessageAndTextAloneIsSentAsBefore() throws {
        let operation = ChatOperation(
            model: "chat-model",
            messages: [
                ChatOperation.Message(role: "system", content: "Be brief."),
                ChatOperation.Message(
                    role: "user", content: "Same build.", images: [ChatOperation.Photo(label: "image 1", path: "/a.png")]
                ),
            ],
            tools: []
        )
        let request = try JSONDecoder().decode(JSONValue.self, from: EngineProcess.line(for: operation, id: "7"))
        #expect(request["messages"] == [
            ["role": "system", "content": "Be brief."],
            ["role": "user", "content": "Same build.", "images": [["label": "image 1", "path": "/a.png"]]],
        ])
    }

    @Test func aToolCallKeepsTheArgumentNamesOfTheLanguageModel() throws {
        let json = #"{"text": "", "tool_call": {"name": "swap_face", "arguments": {"target_image": 0, "face_image": "1"}}}"#
        let result = try JSONDecoder().decode(EngineResult.self, from: Data(json.utf8))
        let call = try #require(result.toolCall)
        #expect(AssistantAction(toolCall: call) == .swapFace(targetImage: 0, faceImage: 1))
    }
}
