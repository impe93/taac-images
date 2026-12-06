import Foundation
import Observation
import UniformTypeIdentifiers

/// The app's state and its one use case: the user says something, the assistant answers or makes an image.
@Observable
final class AppModel {
    let catalog: ModelCatalog
    let store: ConversationStore
    let library: ModelLibrary
    let system: SystemProfile

    /// What the engine is doing for the conversation, while it is doing it.
    private(set) var activity: EngineProgress?
    /// The conversation the engine is working for.
    private(set) var workingOn: UUID?
    /// The steps of the turn being sent, shown live; they land on the message when it is appended.
    private(set) var timeline = TurnTimeline()
    /// Photos the user attached to the message being written.
    var draftImages: [URL] = []
    /// The language model that runs the chat; chosen during onboarding, changeable in Settings.
    var languageModelID: String? {
        didSet { defaults.set(languageModelID, forKey: Self.languageModelKey) }
    }

    private let engine: Engine
    private let defaults: UserDefaults
    private static let languageModelKey = "languageModelID"

    init(
        catalog: ModelCatalog = .standard,
        engine: Engine,
        store: ConversationStore,
        library: ModelLibrary,
        system: SystemProfile = .current,
        defaults: UserDefaults = .standard
    ) {
        self.catalog = catalog
        self.engine = engine
        self.store = store
        self.library = library
        self.system = system
        self.defaults = defaults
        languageModelID = defaults.string(forKey: Self.languageModelKey)
    }

    /// The app as it runs for the user: data in Application Support, the engine from the bundle.
    static func live() -> AppModel {
        let support = URL.applicationSupportDirectory.appending(path: "TaacImages")
        let models = support.appending(path: "Models")
        let engine = EngineProcess(modelsFolder: models)
        let catalog = ModelCatalog.standard
        return AppModel(
            catalog: catalog,
            engine: engine,
            store: ConversationStore(root: support.appending(path: "Conversations")),
            library: ModelLibrary(
                folder: models,
                engine: engine,
                models: catalog.imageModels + catalog.languageModels.map(\.descriptor)
            )
        )
    }

    var languageModel: LanguageModel? {
        catalog.languageModel(id: languageModelID)
    }

    var recommendedLanguageModel: LanguageModel {
        catalog.recommendedLanguageModel(memoryGB: system.memoryGB)
    }

    /// The models that must be on disk before the app can work with the given language model.
    func requiredModels(with languageModel: LanguageModel) -> [ModelDescriptor] {
        [languageModel.descriptor] + catalog.imageModels
    }

    /// Downloads whatever `languageModel` still needs, then makes it the model that runs the chat.
    func adopt(_ languageModel: LanguageModel) async throws {
        for model in requiredModels(with: languageModel) {
            try await library.download(model)
        }
        languageModelID = languageModel.id
    }

    /// True until a language model is chosen and every model it needs is installed.
    var needsOnboarding: Bool {
        guard let languageModel else { return true }
        return !requiredModels(with: languageModel).allSatisfy(library.isInstalled)
    }

    /// The engine's activity, when it is for the conversation on screen.
    var selectedActivity: EngineProgress? {
        workingOn == store.selectedID ? activity : nil
    }

    /// The image file on the canvas of the selected conversation.
    var canvasURL: URL? {
        guard let conversation = store.selected, let fileName = conversation.canvasFileName else { return nil }
        return store.folder(for: conversation.id).appending(path: fileName)
    }

    /// Attaches the image files among `urls` to the message being written.
    func attach(_ urls: [URL]) {
        draftImages += urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }

    /// Records the seed typed in the conversation's details. Only a locked seed is reused by
    /// generations; an empty seed lifts the lock, so every generation draws its own.
    func setSeed(_ seed: Int?, locked: Bool, for conversationID: UUID) {
        store.update(conversationID) {
            $0.fixedSeed = seed
            $0.seedLocked = locked && seed != nil
        }
    }

    /// Undoes the last generation of a conversation: its version and file go, and the canvas
    /// shows the version before it — or falls back to the uploads when none is left.
    func rollbackLastGeneration(of conversationID: UUID) {
        guard let last = store.conversations.first(where: { $0.id == conversationID })?.versions.last else { return }
        store.update(conversationID) { conversation in
            conversation.versions.removeLast()
            if conversation.selectedVersionID == last.id {
                conversation.selectedVersionID = conversation.versions.last?.id
            }
        }
        try? FileManager.default.removeItem(at: store.folder(for: conversationID).appending(path: last.fileName))
    }

    /// Starts the engine and loads the language model, so the first answer comes without the wait.
    func warmUp() async {
        guard let languageModel, !isBusy else { return }
        _ = try? await engine.run(WarmOperation(model: languageModel.id))
    }

    /// The engine does one thing at a time: no new message while it works or downloads.
    var isBusy: Bool { activity != nil || !library.downloads.isEmpty }

    /// Sends the user's message, with the photos attached to it, and carries out the assistant's decision.
    func send(_ text: String) async {
        guard !isBusy, let languageModel else { return }
        let id = (store.selected ?? store.create()).id
        let images = draftImages
        draftImages = []
        workingOn = id
        activity = EngineProgress(stage: .thinking, fraction: nil)
        timeline.reset()
        defer {
            activity = nil
            workingOn = nil
            timeline.reset()
        }

        do {
            let attachments = try images.map { try store.importImage(at: $0, into: id) }
            store.update(id) { $0.messages.append(ChatMessage(role: .user, text: text, attachments: attachments)) }
            guard let conversation = store.selected else { return }

            // The conversation is named from its first message before the assistant processes it.
            if conversation.shortTitle == nil, let title = try await name(conversation, text, using: languageModel) {
                timeline.finish("Named this conversation “\(title)”")
            }

            timeline.begin("Thinking about your request")
            let report: (EngineProgress) -> Void = { [weak self] in
                self?.activity = $0
                self?.timeline.progress($0)
            }
            let assistant = Assistant(engine: engine, catalog: catalog)
            let folder = store.folder(for: id)
            switch try await assistant.respond(to: conversation, using: languageModel, folder: folder, onProgress: report) {
            case .reply(let reply):
                timeline.end(.done)
                let steps = timeline.steps
                store.update(id) { $0.messages.append(ChatMessage(role: .assistant, text: reply, steps: steps)) }

            case .act(let action):
                timeline.end(.done)
                timeline.begin(action.timelineText)
                let fileName = "image-\(UUID().uuidString).png"
                // The locked seed, when the user fixed one; otherwise a fresh one per generation.
                let seed = (conversation.seedLocked ? conversation.fixedSeed : nil) ?? Int.random(in: 0..<1_000_000_000)
                let planner = PipelinePlanner(catalog: catalog, imageSize: ConversationStore.pixelSize)
                let plan = try planner.plan(
                    action,
                    for: conversation,
                    folder: store.folder(for: id),
                    output: store.folder(for: id).appending(path: fileName),
                    seed: seed
                )
                activity = EngineProgress(stage: .loading, fraction: nil)
                switch plan.step {
                case .generate(let operation): _ = try await engine.run(operation, onProgress: report)
                case .edit(let operation): _ = try await engine.run(operation, onProgress: report)
                }
                timeline.end(.done)
                let steps = timeline.steps
                let version = ImageVersion(
                    fileName: fileName,
                    description: plan.description,
                    prompt: plan.prompt,
                    seed: seed,
                    size: plan.size,
                    inputFiles: plan.inputFiles
                )
                store.update(id) {
                    $0.versions.append(version)
                    $0.selectedVersionID = version.id
                    $0.messages.append(ChatMessage(role: .assistant, text: action.confirmation, steps: steps))
                }
            }
        } catch is CancellationError {
            timeline.end(.stopped)
            let steps = timeline.steps
            store.update(id) { $0.messages.append(ChatMessage(role: .assistant, text: "Stopped.", steps: steps)) }
        } catch {
            timeline.end(.failed)
            let steps = timeline.steps
            store.update(id) { $0.messages.append(ChatMessage(role: .assistant, text: error.localizedDescription, steps: steps)) }
        }
    }

    /// Gives the conversation its short title and description. A naming failure must not lose the
    /// request — the sidebar falls back to the message itself — but a stop ends the turn.
    /// Returns the title when the conversation was named.
    private func name(_ conversation: Conversation, _ text: String, using languageModel: LanguageModel) async throws -> String? {
        do {
            let titles = try await ConversationNamer(engine: engine).titles(for: text, using: languageModel)
            store.update(conversation.id) {
                $0.shortTitle = titles.title
                $0.shortDescription = titles.summary
            }
            return titles.title
        } catch let error as CancellationError {
            throw error
        } catch {
            // Leave the fallback title in place.
            return nil
        }
    }

    /// Stops the work in progress, downloads included.
    func stop() {
        engine.cancelAll()
    }
}
