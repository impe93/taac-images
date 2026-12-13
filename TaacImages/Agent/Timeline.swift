import Foundation

/// One line of what the app did during a turn, in plain language.
struct TimelineStep: Identifiable, Codable, Equatable {
    enum Status: String, Codable {
        case running, done, stopped, failed
    }

    let id: UUID
    let text: String
    /// What the engine reported while the step ran, e.g. "Rendering…". Only while it runs.
    var stageText: String?
    /// 0...1 when a running step can measure itself. Only while it runs.
    var fraction: Double?
    var status: Status

    init(id: UUID = UUID(), text: String, status: Status = .done, stageText: String? = nil, fraction: Double? = nil) {
        self.id = id
        self.text = text
        self.status = status
        self.stageText = stageText
        self.fraction = fraction
    }
}

/// The steps of one turn, in the order the app took them: live while the turn runs, then kept on
/// the message it belongs to.
struct TurnTimeline {
    private(set) var steps: [TimelineStep] = []

    /// Opens a step that is running.
    mutating func begin(_ text: String) {
        steps.append(TimelineStep(text: text, status: .running))
    }

    /// Records a step that is already finished, e.g. the conversation's name.
    mutating func finish(_ text: String) {
        steps.append(TimelineStep(text: text))
    }

    /// Closes every running step with `status` and drops the live progress details.
    mutating func end(_ status: TimelineStep.Status) {
        for index in steps.indices where steps[index].status == .running {
            steps[index].status = status
            steps[index].stageText = nil
            steps[index].fraction = nil
        }
    }

    /// Puts the engine's report on the running step: the stage's words when the stage has them,
    /// the fraction when it can be measured. Reports after the turn ended are ignored.
    mutating func progress(_ progress: EngineProgress) {
        guard let index = steps.lastIndex(where: { $0.status == .running }) else { return }
        switch progress.stage {
        case .downloading, .loading:
            steps[index].stageText = progress.stage.title
        case .thinking, .rendering:
            steps[index].stageText = nil
        }
        steps[index].fraction = progress.fraction
    }

    /// Empties the timeline for the next turn.
    mutating func reset() {
        steps = []
    }
}

extension EngineProgress.Stage {
    /// What the stage is called in the app.
    var title: String {
        switch self {
        case .downloading: "Downloading the model…"
        case .loading: "Loading the model…"
        case .thinking: "Thinking…"
        case .rendering: "Rendering…"
        }
    }
}

extension ImageStyle {
    /// How the look is called in the timeline.
    var timelineName: String {
        switch self {
        case .photorealistic: "photorealistic look"
        case .illustration: "drawn look"
        }
    }
}

extension AspectRatio {
    /// How the shape is called in the timeline, for a casual reader.
    var shapeName: String {
        switch self {
        case .square: "square"
        case .portrait: "portrait"
        case .landscape: "landscape"
        case .poster: "poster"
        case .photoPrint: "photo print"
        case .tall: "tall"
        case .wide: "wide"
        case .panoramic: "panoramic"
        }
    }
}

extension ImageSide {
    /// Where the new space goes, as the timeline says it.
    var timelineName: String {
        switch self {
        case .top: "at the top"
        case .bottom: "at the bottom"
        case .left: "on the left"
        case .right: "on the right"
        }
    }
}

extension GuideKind {
    /// What a new image keeps of the picture it follows, as the app says it.
    var title: String {
        switch self {
        case .pose: "the pose"
        case .layout: "the layout"
        }
    }
}

extension RenderQuality {
    /// What the timeline adds about the quality, when it is not the standard one.
    var timelineNote: String {
        switch self {
        case .draft: ", as a quick draft"
        case .standard: ""
        case .best: ", in high detail"
        }
    }
}

extension EditCheck {
    /// The step the timeline shows after a checked edit.
    var timelineText: String {
        switch self {
        case .passed: "Checked the result: the change is there"
        case .retried: "The change was missing at first, so the edit was drawn a second time"
        case .failed: "Checked two attempts: the change may not be there"
        }
    }

    /// What the assistant says in place of its confirmation when the check leaves a doubt.
    var doubt: String? {
        self == .failed
            ? "I tried twice, but I am not sure the change came out. Have a look, and tell me if I should try another way."
            : nil
    }
}

extension AssistantAction {
    /// The step the timeline shows for this action, in plain language — no tool names, no JSON.
    var timelineText: String {
        switch self {
        case .generate(let prompt, let style, let ratio, let quality, _):
            return "Drawing a new image — “\(prompt)”, \(style.timelineName), \(ratio.shapeName) shape\(quality.timelineNote)"
        case .follow(let prompt, let image, let keep):
            return "Drawing a new image that keeps \(keep.title) of \(Self.imageName(image)) — “\(prompt)”"
        case .edit(let instruction, let target, let image, let strength, let area):
            let focused = target.map { ", focusing on \($0)" } ?? ""
            let touch = strength == .subtle ? ", with a light touch" : ""
            let marked = area == nil ? "" : "the marked area of "
            return "Editing \(marked)\(Self.imageName(image)) — “\(instruction)”\(focused)\(touch)"
        case .extend(let scene, let ratio, let side):
            let shape = ratio.map { " in a \($0.shapeName) shape" } ?? ""
            let more = side.map { ", with more \($0.timelineName)" } ?? ""
            return "Giving the image on the canvas more room\(shape)\(more) — “\(scene)”"
        case .swapFace(let targetImage, let faceImage):
            return "Replacing the face on \(Self.imageName(targetImage)) with the face from \(Self.imageName(faceImage))"
        case .compose(let instruction, let images, let ratio):
            let shape = ratio.map { ", \($0.shapeName) shape" } ?? ""
            return "Combining \(Self.imageList(images))\(shape) — \(instruction)"
        case .moreLikeThis(let count):
            // Only for completeness: the batch flow shows one step per take, never this one.
            return "Drawing \(count) more takes of the image"
        case .finish:
            return "Enlarging the image on the canvas — the same picture at a higher resolution"
        }
    }

    /// Images are numbered as in the chat: 0 is the canvas, 1... are the user's uploads.
    nonisolated private static func imageName(_ number: Int) -> String {
        number == 0 ? "the image on the canvas" : "photo \(number)"
    }

    /// "photo 1 and photo 2", or "photo 1, photo 2 and photo 3".
    nonisolated private static func imageList(_ numbers: [Int]) -> String {
        let names = numbers.map(imageName)
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and \(last)"
    }
}