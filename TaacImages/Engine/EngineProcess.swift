import Foundation

/// The engine shipped inside the app bundle: a private Python runtime (MLX, mflux, mlx-lm) run as a child
/// process and driven over its standard input and output, one JSON object per line.
///
/// The process starts on first use and keeps its models loaded between operations.
final class EngineProcess: Engine {
    private let modelsFolder: URL
    private var process: Process?
    private var pending: [String: Pending] = [:]
    /// Set by `cancelAll` so the exit that follows is reported as a cancellation, not as a crash.
    private var isCancelling = false

    private struct Pending {
        let onProgress: (EngineProgress) -> Void
        let continuation: CheckedContinuation<EngineResult, Error>
    }

    /// A line the engine writes back.
    private struct Event: Decodable {
        enum Kind: String, Decodable {
            case progress, done, error
        }

        let id: String
        let event: Kind
        let stage: EngineProgress.Stage?
        let fraction: Double?
        let message: String?
        let result: EngineResult?
    }

    init(modelsFolder: URL) {
        self.modelsFolder = modelsFolder
    }

    func run(
        _ operation: some EngineOperation,
        onProgress: @escaping (EngineProgress) -> Void
    ) async throws -> EngineResult {
        let id = UUID().uuidString
        let line = try Self.line(for: operation, id: id)
        let input = try start()
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = Pending(onProgress: onProgress, continuation: continuation)
            do {
                try input.write(contentsOf: line)
            } catch {
                finish(id, with: .failure(error))
            }
        }
    }

    func cancelAll() {
        guard let process else { return }
        isCancelling = true
        process.terminate()
    }

    /// One request line: the operation's fields plus its name and an id to match the answers.
    static func line(for operation: some EngineOperation, id: String) throws -> Data {
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(operation))
        guard var object = fields as? [String: Any] else {
            throw EngineError(message: "Engine operations must encode as JSON objects.")
        }
        object["id"] = id
        object["op"] = type(of: operation).name
        return try JSONSerialization.data(withJSONObject: object) + Data("\n".utf8)
    }

    /// Launches the engine if it is not running and returns its input.
    private func start() throws -> FileHandle {
        if let input = process?.standardInput as? Pipe {
            return input.fileHandleForWriting
        }
        guard let root = Bundle.main.resourceURL?.appending(path: "Engine"),
              FileManager.default.fileExists(atPath: root.appending(path: "runtime/bin/python3").path)
        else {
            throw EngineError(message: "The inference engine is missing from the app bundle.")
        }

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = root.appending(path: "runtime/bin/python3")
        process.arguments = ["-B", "-s", "-m", "taac_engine", "--models", modelsFolder.path]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "PYTHONPATH": root.path,
            "PYTHONUNBUFFERED": "1",
            "HF_HUB_DISABLE_TELEMETRY": "1",
        ]) { _, new in new }
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        self.process = process

        Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    receive(line)
                }
            } catch {}
            // The output closed: the engine exited, because it was stopped or because it crashed.
            let error: Error = isCancelling
                ? CancellationError()
                : EngineError(message: "The inference engine stopped unexpectedly.")
            isCancelling = false
            self.process = nil
            for id in pending.keys {
                finish(id, with: .failure(error))
            }
        }
        return input.fileHandleForWriting
    }

    private func receive(_ line: String) {
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { return }
        switch event.event {
        case .progress:
            if let stage = event.stage {
                pending[event.id]?.onProgress(EngineProgress(stage: stage, fraction: event.fraction))
            }
        case .done:
            finish(event.id, with: .success(event.result ?? EngineResult()))
        case .error:
            finish(event.id, with: .failure(EngineError(message: event.message ?? "The engine failed.")))
        }
    }

    private func finish(_ id: String, with result: Result<EngineResult, Error>) {
        pending.removeValue(forKey: id)?.continuation.resume(with: result)
    }
}
