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
        // An edit runs its whole schedule unless it is asked to go lightly, and is checked only when asked.
        #expect(request["strength"] == .number(1))
        #expect(request["verify"] == .bool(false))
    }

    @Test func anUpscaleSendsTheImageAndTheSizeToReach() throws {
        let operation = UpscaleOperation(
            model: "upscale-model", image: "/a.png", width: 2048, height: 2048, seed: 3, output: "/b.png"
        )
        let request = try JSONDecoder().decode(JSONValue.self, from: EngineProcess.line(for: operation, id: "1"))
        #expect(request == [
            "id": "1", "op": "upscale", "model": "upscale-model", "image": "/a.png",
            "width": .number(2048), "height": .number(2048), "seed": .number(3), "output": "/b.png",
        ])
    }

    @Test func aDownloadNamesItsFilesOnlyWhenTheModelIsPartOfARepository() throws {
        let whole = try JSONDecoder().decode(
            JSONValue.self, from: EngineProcess.line(for: DownloadOperation(repo: "a/model"), id: "1")
        )
        #expect(whole == ["id": "1", "op": "download", "repo": "a/model"])

        let part = try JSONDecoder().decode(
            JSONValue.self,
            from: EngineProcess.line(for: DownloadOperation(repo: "a/model", files: ["weights.safetensors"]), id: "1")
        )
        #expect(part["files"] == ["weights.safetensors"])
    }

    @Test func aSubtleEditSendsItsStrength() throws {
        let operation = EditOperation(
            model: "edit-model", prompt: "Add snow.", images: ["/a.png"], maskTarget: nil, strength: 0.65,
            width: 1024, height: 1024, steps: 8, seed: 3, output: "/b.png"
        )
        let request = try JSONDecoder().decode(JSONValue.self, from: EngineProcess.line(for: operation, id: "1"))
        #expect(request["strength"] == .number(0.65))
    }

    @Test func aCheckedEditAsksForTheCheckAndReadsHowItWent() throws {
        let operation = EditOperation(
            model: "edit-model", prompt: "Add snow.", images: ["/a.png"], maskTarget: nil, verify: true,
            width: 1024, height: 1024, steps: 8, seed: 3, output: "/b.png"
        )
        let request = try JSONDecoder().decode(JSONValue.self, from: EngineProcess.line(for: operation, id: "1"))
        #expect(request["verify"] == .bool(true))

        let result = try JSONDecoder().decode(EngineResult.self, from: Data(#"{"path": "/b.png", "check": "retried"}"#.utf8))
        #expect(result.check == .retried)
        #expect(try JSONDecoder().decode(EngineResult.self, from: Data(#"{"path": "/b.png"}"#.utf8)).check == nil)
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
