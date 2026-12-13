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
    /// Whether the user is marking an area on the canvas. Turning it off drops the mark.
    var isMarking = false {
        didSet { if !isMarking { draftMark = nil } }
    }
    /// The area the user marked on the canvas for the message being written.
    var draftMark: MarkedArea?
    /// The language model that runs the chat; chosen during onboarding, changeable in Settings.
    var languageModelID: String? {
        didSet { defaults.set(languageModelID, forKey: Self.languageModelKey) }
    }

    private let engine: Engine
    private let drawGuide: GuideDrawer
    private let defaults: UserDefaults
    private static let languageModelKey = "languageModelID"

    init(
        catalog: ModelCatalog = .standard,
        engine: Engine,
        drawGuide: @escaping GuideDrawer,
        store: ConversationStore,
        library: ModelLibrary,
        system: SystemProfile = .current,
        defaults: UserDefaults = .standard
    ) {
        self.catalog = catalog
        self.engine = engine
        self.drawGuide = drawGuide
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
        let guides = GuideMaker(
            depthPackage: ModelLibrary.folder(for: catalog.depthModel.id, in: models).appending(path: ModelCatalog.depthPackage)
        )
        return AppModel(
            catalog: catalog,
            engine: engine,
            drawGuide: { try await guides.draw($0, of: $1, size: $2, to: $3) },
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
        let mark = draftMark.flatMap { area in store.selected?.canvasFileName.map { CanvasMark(fileName: $0, area: area) } }
        draftImages = []
        isMarking = false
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
            store.update(id) { $0.messages.append(ChatMessage(role: .user, text: text, attachments: attachments, mark: mark)) }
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

            case .act(let decided):
                timeline.end(.done)
                let action = decided.confined(to: mark?.area)
                var batch: VariantBatch?
                // What the assistant says when the turn did not go the way its usual confirmation tells.
                var note: String?
                switch action {
                case .moreLikeThis(let count):
                    guard let parent = conversation.selectedVersion else { throw PipelineError.noImageToEdit }
                    batch = try await drawVariants(of: parent, count: count, conversationID: id, onProgress: report)

                case .finish:
                    // A draft comes back as the same picture, drawn in full from its own prompt and seed.
                    // Any other image is enlarged as it is.
                    if let draft = conversation.selectedVersion, let finished = draft.action?.finished {
                        timeline.begin("Drawing the draft again in full")
                        try await render(finished, seed: draft.seed, in: conversation, onProgress: report)
                        note = "Here is the finished image."
                    } else {
                        timeline.begin(action.timelineText)
                        try await render(action, in: conversation, onProgress: report)
                    }

                case .follow(let notes, let image, let keep):
                    // Written while looking at the picture, the notes tell what changes in it: the image model,
                    // which never sees the picture, needs the finished image described.
                    timeline.begin("Describing the new image")
                    activity = EngineProgress(stage: .thinking, fraction: nil)
                    let prompt = try await DescriptionWriter(engine: engine, catalog: catalog)
                        .description(of: notes, request: text, using: languageModel)
                    timeline.end(.done)
                    let followed = AssistantAction.follow(prompt: prompt, image: image, keep: keep)
                    timeline.begin(followed.timelineText)
                    try await render(followed, in: conversation, onProgress: report)

                case .generate(let notes, let style, _, _, let count) where count > 1:
                    // Every image gets a prompt of its own, written before anything is drawn: the language
                    // model and the image model do not trade places in memory between one image and the next.
                    timeline.begin("Writing \(count) different takes on the idea")
                    activity = EngineProgress(stage: .thinking, fraction: nil)
                    let takes = try await PromptVariator(engine: engine, catalog: catalog)
                        .takes(on: text, notes: notes, style: style, count: count, using: languageModel)
                    timeline.end(.done)
                    let opening = action.replacingPrompt(with: takes[0])
                    timeline.begin(opening.timelineText)
                    let first = try await render(opening, in: conversation, onProgress: report).version
                    batch = try await drawVariants(
                        of: first,
                        count: count - 1,
                        prompts: Array(takes.dropFirst()),
                        conversationID: id,
                        onProgress: report
                    )

                default:
                    timeline.begin(action.timelineText)
                    note = try await render(action, in: conversation, onProgress: report).check?.doubt
                }
                let steps = timeline.steps
                let outcome = note ?? action.confirmation
                store.update(id) {
                    $0.messages.append(ChatMessage(role: .assistant, text: outcome, steps: steps, variantBatch: batch))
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

    /// Carries out an action that makes one image: the image becomes the conversation's newest
    /// version and lands on the canvas. `seed` repeats a known seed; without it the conversation's
    /// locked seed is used or, when there is none, a fresh one. `check` is how the check of the image
    /// went, for the actions that are checked.
    @discardableResult
    private func render(
        _ action: AssistantAction,
        seed: Int? = nil,
        in conversation: Conversation,
        onProgress: @escaping (EngineProgress) -> Void
    ) async throws -> (version: ImageVersion, check: EditCheck?) {
        let folder = store.folder(for: conversation.id)
        let fileName = "image-\(UUID().uuidString).png"
        let seed = seed ?? (conversation.seedLocked ? conversation.fixedSeed : nil) ?? Int.random(in: 0..<1_000_000_000)
        let plan = try PipelinePlanner(catalog: catalog, imageSize: ConversationStore.pixelSize).plan(
            action,
            for: conversation,
            folder: folder,
            output: folder.appending(path: fileName),
            seed: seed
        )
        let check = try await run(plan, onProgress: onProgress).check
        timeline.end(.done)
        if let check { timeline.finish(check.timelineText) }
        let version = ImageVersion(
            fileName: fileName,
            description: plan.description,
            prompt: plan.prompt,
            seed: seed,
            size: plan.size,
            inputFiles: plan.inputFiles,
            action: action
        )
        store.update(conversation.id) {
            $0.versions.append(version)
            $0.selectedVersionID = version.id
        }
        return (version, check)
    }

    /// Runs the model a plan calls for.
    @discardableResult
    private func run(_ plan: PipelinePlan, onProgress: @escaping (EngineProgress) -> Void) async throws -> EngineResult {
        activity = EngineProgress(stage: .loading, fraction: nil)
        switch plan.step {
        case .generate(let operation): return try await engine.run(operation, onProgress: onProgress)
        case .follow(let operation, let picture, let keep):
            // The guide is only the network's input: it goes once the image is drawn.
            let guide = URL(filePath: operation.guide)
            defer { try? FileManager.default.removeItem(at: guide) }
            try await drawGuide(keep, picture, plan.size, guide)
            return try await engine.run(operation, onProgress: onProgress)
        case .edit(let operation): return try await engine.run(operation, onProgress: onProgress)
        case .extend(let operation): return try await engine.run(operation, onProgress: onProgress)
        case .upscale(let operation): return try await engine.run(operation, onProgress: onProgress)
        }
    }

    /// Draws a batch of alternative takes of the image on the canvas, without asking the language
    /// model: what the "More like this" button does.
    func explore() async {
        guard !isBusy, let conversation = store.selected, let parent = conversation.selectedVersion else { return }
        let id = conversation.id
        workingOn = id
        activity = EngineProgress(stage: .loading, fraction: nil)
        timeline.reset()
        defer {
            activity = nil
            workingOn = nil
            timeline.reset()
        }

        do {
            let report: (EngineProgress) -> Void = { [weak self] in
                self?.activity = $0
                self?.timeline.progress($0)
            }
            let batch = try await drawVariants(
                of: parent,
                count: AssistantAction.batchCount,
                conversationID: id,
                onProgress: report
            )
            let steps = timeline.steps
            let text = AssistantAction.moreLikeThis(count: AssistantAction.batchCount).confirmation
            store.update(id) { $0.messages.append(ChatMessage(role: .assistant, text: text, steps: steps, variantBatch: batch)) }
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

    /// Promotes a batch take to a version: it joins the strip, lands on the canvas, and carries the
    /// parent's action, so edits and further takes build on it. Only the first pick of a batch counts;
    /// later taps on other takes are ignored.
    func choose(_ variant: VariantBatch.Variant, in conversationID: UUID) {
        store.update(conversationID) { conversation in
            guard let index = conversation.messages.firstIndex(where: { message in
                guard let batch = message.variantBatch, batch.chosenID == nil else { return false }
                return batch.items.contains(variant)
            }),
                let parentVersionID = conversation.messages[index].variantBatch?.parentVersionID,
                let parent = conversation.versions.first(where: { $0.id == parentVersionID })
            else { return }
            conversation.messages[index].variantBatch?.chosenID = variant.id
            // A take drawn from its own prompt is described by it, and replays from it.
            let version = ImageVersion(
                fileName: variant.fileName,
                description: variant.prompt ?? parent.description,
                prompt: variant.prompt ?? parent.prompt,
                seed: variant.seed,
                size: parent.size,
                inputFiles: parent.inputFiles,
                action: variant.prompt.flatMap { parent.action?.replacingPrompt(with: $0) } ?? parent.action
            )
            conversation.versions.append(version)
            conversation.selectedVersionID = version.id
        }
    }

    /// Draws `count` alternative takes of `parent` — the same action replayed with fresh seeds —
    /// one after another in the same turn, so the engine stays loaded between them. The takes stay
    /// out of the version strip until one is chosen; a failed or stopped batch deletes what it drew.
    ///
    /// With `prompts`, one per take, every take is drawn from a prompt of its own, so the takes are
    /// different pictures and not the same one with small changes.
    private func drawVariants(
        of parent: ImageVersion,
        count: Int,
        prompts: [String]? = nil,
        conversationID: UUID,
        onProgress: @escaping (EngineProgress) -> Void
    ) async throws -> VariantBatch {
        let folder = store.folder(for: conversationID)
        let planner = PipelinePlanner(catalog: catalog, imageSize: ConversationStore.pixelSize)
        // A batch ignores the conversation's locked seed: its whole point is variety.
        let seeds = Self.distinctSeeds(count: count)
        var items: [VariantBatch.Variant] = []
        do {
            for (index, seed) in seeds.enumerated() {
                timeline.begin("Another take \(index + 1) of \(count)")
                let prompt = prompts?[index]
                let fileName = "image-\(UUID().uuidString).png"
                let plan = try planner.variantPlan(
                    of: parent,
                    folder: folder,
                    output: folder.appending(path: fileName),
                    seed: seed,
                    prompt: prompt
                )
                try await run(plan, onProgress: onProgress)
                timeline.end(.done)
                items.append(VariantBatch.Variant(fileName: fileName, seed: seed, prompt: prompt))
            }
        } catch {
            for item in items {
                try? FileManager.default.removeItem(at: folder.appending(path: item.fileName))
            }
            throw error
        }
        return VariantBatch(parentVersionID: parent.id, items: items)
    }

    /// `count` different seeds from the range generations draw from, so a batch really varies.
    private static func distinctSeeds(count: Int) -> [Int] {
        var seeds: [Int] = []
        while seeds.count < count {
            let seed = Int.random(in: 0..<1_000_000_000)
            if !seeds.contains(seed) { seeds.append(seed) }
        }
        return seeds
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
