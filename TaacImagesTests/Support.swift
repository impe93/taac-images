import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import TaacImages

/// An engine that answers from a script instead of running models.
final class FakeEngine: Engine {
    /// The result of each kind of operation, by its name; operations not listed succeed with an empty result.
    var results: [String: EngineResult] = [:]
    /// Results served one per operation, in order, ahead of `results`: how a turn that runs
    /// several operations — naming a conversation, then answering it — is scripted.
    var script: [EngineResult] = []
    /// What the engine reports while each operation runs, ahead of its answer.
    var progressReports: [EngineProgress] = []
    /// When set, every operation without a scripted result fails with it.
    var error: Error?
    private(set) var operations: [any EngineOperation] = []
    private(set) var cancellations = 0

    func run(
        _ operation: some EngineOperation,
        onProgress: @escaping (EngineProgress) -> Void
    ) async throws -> EngineResult {
        operations.append(operation)
        for report in progressReports { onProgress(report) }
        if !script.isEmpty { return script.removeFirst() }
        if let error { throw error }
        return results[type(of: operation).name] ?? EngineResult()
    }

    func cancelAll() {
        cancellations += 1
    }

    func operations<Operation: EngineOperation>(of type: Operation.Type) -> [Operation] {
        operations.compactMap { $0 as? Operation }
    }
}

/// Draws no guide: records what it was asked for, and fails when told to.
final class FakeGuides {
    private(set) var drawn: [(keep: GuideKind, picture: URL, size: PixelSize, output: URL)] = []
    var error: Error?

    func draw(_ keep: GuideKind, _ picture: URL, _ size: PixelSize, _ output: URL) async throws {
        drawn.append((keep, picture, size, output))
        if let error { throw error }
    }
}

enum Fixture {
    /// A fresh folder under the temporary directory.
    static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "TaacImagesTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a blank PNG of the given size and returns its location.
    static func image(width: Int, height: Int, in folder: URL) -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).png")
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

    static func toolCall(_ name: String, _ arguments: JSONValue) -> EngineResult {
        EngineResult(toolCall: EngineResult.ToolCall(name: name, arguments: arguments))
    }

    /// What the engine answers the naming turn with: the JSON object the namer asks for.
    static func names(title: String, summary: String) -> EngineResult {
        EngineResult(text: "{\"title\": \"\(title)\", \"description\": \"\(summary)\"}")
    }

    /// An app model on a fake engine, with nothing on disk and its own preferences.
    static func appModel(
        engine: FakeEngine,
        guides: FakeGuides = FakeGuides(),
        installed: [ModelDescriptor] = [],
        memoryGB: Int = 32
    ) -> AppModel {
        let models = folder()
        for model in installed {
            let path = ModelLibrary.folder(for: model.id, in: models)
            try? FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path.appending(path: ".taac-complete").path, contents: nil)
        }
        let catalog = ModelCatalog.standard
        return AppModel(
            catalog: catalog,
            engine: engine,
            drawGuide: guides.draw,
            store: ConversationStore(root: folder()),
            library: ModelLibrary(
                folder: models,
                engine: engine,
                models: catalog.imageModels + catalog.languageModels.map(\.descriptor)
            ),
            system: SystemProfile(chip: "Test", memoryGB: memoryGB),
            defaults: UserDefaults(suiteName: UUID().uuidString)!
        )
    }
}
