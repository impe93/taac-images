import Foundation
import Testing
@testable import TaacImages

/// TEMPORARY: writes the chat requests of a few scenarios to replay them on the real language model.
struct DumpRequestsTemp {
    @Test func dump() throws {
        let work = URL(filePath: "/private/tmp/claude-501/s/119400739283/scratchpad/work")
        let output = work.appending(path: "requests.jsonl")
        let catalog = ModelCatalog.standard
        let photos = ["person": "person.png", "sketch": "sketch.png", "room": "room.png"]
        // (name, photo uploaded with the message or nil, canvas description or nil, message)
        let scenarios: [(String, String?, String?, String)] = [
            ("pose-astronaut", "person", nil, "Same pose, but an astronaut"),
            ("pose-knight-it", "person", nil, "stessa posa ma un cavaliere medievale in armatura"),
            ("sketch-photo", "sketch", nil, "Turn my sketch into a photo"),
            ("sketch-watercolor-it", "sketch", nil, "fammi un acquerello partendo da questo schizzo"),
            ("room-scandi", "room", nil, "Same room, Scandinavian style"),
            ("room-cabin", "room", nil, "make this room look like a cozy mountain cabin"),
            ("room-it", "room", nil, "voglio questo soggiorno in stile industriale moderno"),
            ("edit-hoodie", "person", nil, "make his hoodie red"),
            ("edit-beach", "person", nil, "put him on a beach instead"),
            ("trait-hair", "person", nil, "a portrait of a woman with the same outfit as him"),
            ("edit-armchair", "room", nil, "remove the armchair"),
            ("plain-fox", nil, nil, "a fox in the snow"),
            ("edit-park", "person", nil, "put this guy in a park"),
            ("pose-robot", "person", nil, "a robot doing exactly this pose"),
            ("sketch-real", "sketch", nil, "make this drawing real"),
            ("canvas-japanese", nil, "A wide interior photograph of a cluttered Victorian living room with a green sofa, a fireplace and two tall windows.", "now the same room but in Japanese style"),
            ("canvas-pose", nil, "A full-body photograph of a young man dancing in a parking lot at dusk, mid-leap.", "same pose but a ballerina on a stage"),
            ("room-scandi-earlier", "room", "EARLIER", "Same room, Scandinavian style"),
            ("room-cabin-earlier", "room", "EARLIER", "make this room look like a cozy mountain cabin"),
            ("sketch-earlier", "sketch", "EARLIER", "Turn my sketch into a photo"),
            ("pose-earlier", "person", "EARLIER", "Same pose, but an astronaut on the moon"),
            ("edit-hoodie-earlier", "person", "EARLIER", "make his hoodie red"),
            ("edit-beach-earlier", "person", "EARLIER", "put him on a beach instead"),
        ]
        var lines: [String] = []
        for (name, photo, canvas, text) in scenarios {
            let folder = work.appending(path: "conversations/\(name)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var conversation = Conversation()
            var attachments: [TaacImages.Attachment] = []
            if let photo, let file = photos[photo] {
                let attachment = TaacImages.Attachment(fileName: "upload-\(photo).png")
                try? FileManager.default.removeItem(at: folder.appending(path: attachment.fileName))
                try FileManager.default.copyItem(at: work.appending(path: file), to: folder.appending(path: attachment.fileName))
                attachments = [attachment]
            }
            if canvas == "EARLIER" {
                // The photo was uploaded with an earlier message, as the user does it in the app.
                conversation.messages = [
                    ChatMessage(role: .user, text: "Here is a photo.", attachments: attachments),
                    ChatMessage(role: .assistant, text: "Got it. What would you like me to make from it?"),
                ]
                attachments = []
            } else if let canvas {
                let version = ImageVersion(fileName: "canvas.png", description: canvas)
                conversation.versions = [version]
                conversation.selectedVersionID = version.id
                conversation.messages = [
                    ChatMessage(role: .user, text: "first request"),
                    ChatMessage(role: .assistant, text: "Here is your image."),
                ]
            }
            conversation.messages.append(ChatMessage(role: .user, text: text, attachments: attachments))
            let operation = ChatOperation(
                model: "AEON-7/Gemma-4-12B-it-AEON-Abliterated-MLXFP4",
                messages: Assistant.messages(for: conversation, catalog: catalog, folder: folder),
                tools: AssistantTools.definitions(styles: ImageStyle.allCases)
            )
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(operation)) as! [String: Any]
            object["scenario"] = name
            lines.append(String(data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8)!)
        }
        try lines.joined(separator: "\n").write(to: output, atomically: true, encoding: .utf8)
    }

    @Test func realGuides() async throws {
        let work = URL(filePath: "/private/tmp/claude-501/s/119400739283/scratchpad/work")
        let models = URL.applicationSupportDirectory.appending(path: "TaacImages/Models")
        let maker = GuideMaker(depthPackage: ModelLibrary.folder(for: ModelCatalog.standard.depthModel.id, in: models).appending(path: ModelCatalog.depthPackage))
        for (picture, keep, size) in [
            ("sketch.png", GuideKind.layout, PixelSize(width: 1152, height: 896)),
            ("room.png", GuideKind.layout, PixelSize(width: 1152, height: 896)),
            ("person.png", GuideKind.pose, PixelSize(width: 896, height: 1152)),
        ] {
            let start = Date()
            try await maker.draw(keep, of: work.appending(path: picture), size: size, to: work.appending(path: "real-\(picture)"))
            print("GUIDE", picture, Date().timeIntervalSince(start))
        }
    }
}
