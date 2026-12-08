import Foundation
import Observation

/// The models on disk: which are installed, and downloading the ones that are not.
@Observable
final class ModelLibrary {
    /// Download progress (0...1) of the models being fetched, by model id.
    private(set) var downloads: [String: Double] = [:]
    private(set) var installed: Set<String> = []

    let folder: URL
    private let engine: Engine
    /// Written by the engine into a model's folder once every file is in place.
    private static let completionMarker = ".taac-complete"

    init(folder: URL, engine: Engine, models: [ModelDescriptor]) {
        self.folder = folder
        self.engine = engine
        installed = Set(models.map(\.id).filter { id in
            FileManager.default.fileExists(atPath: Self.folder(for: id, in: folder).appending(path: Self.completionMarker).path)
        })
    }

    /// Where a model's files live: `<models>/<owner>--<name>`.
    static func folder(for id: String, in models: URL) -> URL {
        models.appending(path: id.replacingOccurrences(of: "/", with: "--"))
    }

    func isInstalled(_ model: ModelDescriptor) -> Bool {
        installed.contains(model.id)
    }

    func download(_ model: ModelDescriptor) async throws {
        guard !isInstalled(model), downloads[model.id] == nil else { return }
        downloads[model.id] = 0
        defer { downloads[model.id] = nil }
        _ = try await engine.run(DownloadOperation(repo: model.id, files: model.files)) { [weak self] progress in
            self?.downloads[model.id] = progress.fraction ?? 0
        }
        installed.insert(model.id)
    }
}
