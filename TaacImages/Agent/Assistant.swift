import Foundation

/// The assistant's answer to the user's latest message.
enum AssistantDecision: Equatable {
    /// Talk: an answer or a follow-up question.
    case reply(String)
    /// Make an image.
    case act(AssistantAction)
}

/// Runs the conversation on the local language model: it rewrites what the user asks into a prompt for
/// the right image model and picks the pipeline by calling a tool, or asks when it needs more detail.
struct Assistant {
    let engine: Engine
    let catalog: ModelCatalog

    /// How many past messages the language model sees.
    private static let historyLength = 12

    /// `folder` holds the conversation's image files.
    func respond(
        to conversation: Conversation,
        using model: LanguageModel,
        folder: URL,
        onProgress: @escaping (EngineProgress) -> Void = { _ in }
    ) async throws -> AssistantDecision {
        let operation = ChatOperation(
            model: model.id,
            messages: Self.messages(for: conversation, catalog: catalog, folder: folder),
            tools: AssistantTools.definitions(styles: ImageStyle.allCases)
        )
        let result = try await engine.run(operation, onProgress: onProgress)
        let text = result.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if let call = result.toolCall, let action = AssistantAction(toolCall: call) {
            return .act(action)
        }
        guard !text.isEmpty else {
            throw EngineError(message: "The assistant did not produce an answer. Try rephrasing your request.")
        }
        return .reply(text)
    }

    /// The chat as the language model sees it: instructions, recent turns, and the image state
    /// stated right before the user's latest message, which also shows it the uploaded photos and the
    /// area the user marked with it, outlined on the image it was marked on.
    static func messages(
        for conversation: Conversation,
        catalog: ModelCatalog,
        folder: URL
    ) -> [ChatOperation.Message] {
        let uploads = conversation.attachments.enumerated().map { index, upload in
            ChatOperation.Photo(label: "image \(index + 1)", path: folder.appending(path: upload.fileName).path)
        }
        let marked = latestMark(of: conversation).map { mark in
            ChatOperation.Photo(
                label: "image \(canvasNumber(of: conversation)) with the marked area",
                path: folder.appending(path: mark.fileName).path,
                area: mark.area.edges
            )
        }
        let photos = uploads + (marked.map { [$0] } ?? [])
        var messages = [
            ChatOperation.Message(
                role: "system",
                content: systemPrompt(
                    catalog: catalog,
                    showsPhotos: !uploads.isEmpty,
                    markedImage: marked == nil ? nil : canvasNumber(of: conversation)
                )
            )
        ]
        let recent = conversation.messages.suffix(historyLength)
        for message in recent {
            var content = message.text
            var images: [ChatOperation.Photo]?
            if message.id == recent.last?.id, message.role == .user {
                content = "\(state(of: conversation))\n\n\(content)"
                images = photos.isEmpty ? nil : photos
            }
            messages.append(ChatOperation.Message(role: message.role.rawValue, content: content, images: images))
        }
        return messages
    }

    /// Which images exist, in the numbering the tools use.
    static func state(of conversation: Conversation) -> String {
        // Until something is generated the canvas shows the photo uploaded last: told so, the language
        // model treats that photo as the image the user is talking about instead of asking for one.
        let canvas = conversation.selectedVersion.map {
            "image 0, on the canvas\($0.isDraft ? ", a quick draft" : ""): \($0.description)"
        }
            ?? "the canvas \(conversation.attachments.isEmpty ? "is empty" : "shows the photo uploaded last") (there is no image 0)"
        let newUploads = Set(conversation.messages.last?.attachments.map(\.id) ?? [])
        let uploads = conversation.attachments.enumerated().map { index, upload in
            "image \(index + 1)" + (newUploads.contains(upload.id) ? " (uploaded with this message)" : "")
        }
        let uploadList = uploads.isEmpty ? "none" : uploads.joined(separator: ", ")
        let mark = latestMark(of: conversation) == nil
            ? ""
            : " The user marked an area of image \(canvasNumber(of: conversation)): \"this\", \"here\" and \"there\" mean that area."
        return "[Current images — \(canvas). Photos uploaded by the user: \(uploadList).\(mark)]"
    }

    /// The area the user marked with their latest message, if they marked one.
    private static func latestMark(of conversation: Conversation) -> CanvasMark? {
        guard let latest = conversation.messages.last, latest.role == .user else { return nil }
        return latest.mark
    }

    /// The number of the image on the canvas: image 0, or the photo uploaded last while nothing was made yet.
    private static func canvasNumber(of conversation: Conversation) -> Int {
        conversation.selectedVersion == nil ? conversation.attachments.count : 0
    }

    /// The instructions. With `showsPhotos` they also say that the model sees the uploaded photos and
    /// what it can take from them by looking; without, they are the same text as before it could see.
    /// With `markedImage`, the number of the image the user marked an area of, they say how to work on
    /// that area.
    static func systemPrompt(catalog: ModelCatalog, showsPhotos: Bool, markedImage: Int? = nil) -> String {
        let styles = catalog.generationModels.flatMap { model in
            model.styles.map { "- \($0.rawValue), for \($0.scope) (rendered by \(model.descriptor.name)):\n\(rules(model.promptGuide))" }
        }.sorted().joined(separator: "\n")
        let sight = showsPhotos
            ? " You can see them: each one is shown right after its number at the top of the user's latest message."
            : ""
        let traits = showsPhotos
            ? """

                - A photo can also be only a reference for something words can carry: a build, a hairstyle, \
                a kind of outfit, a palette, a mood. When the user wants a new image with such a trait \
                and not that very person or object, look at the photo and call generate_image, describing \
                the trait in the prompt as concretely as the rest of the scene. A pose, a sketch or a layout \
                is something words cannot pin down: use follow_image. When the exact person, face, garment \
                or object has to appear, words cannot carry it either: use compose_images or swap_face.
                """
            : ""
        let marked = markedImage.map { number in
            """


                ## The marked area
                The user marked an area of image \(number). It is shown at the top of their latest message with a \
                red outline, which only shows you the area and is not part of the image. Whatever they ask \
                about that area ("this", "here", "there": remove it, replace it, change it, put something \
                there) is done with edit_image on image \(number): the app repaints only the marked area and \
                keeps everything else exactly as it is. Look at what is inside the outline and name it in the \
                instruction as you see it, with the change the user asked for. Leave `target` out.
                """
        } ?? ""

        return """
            You are the creative director inside TaacImage, a desktop app that creates and edits images with \
            local AI models. You chat with the user and you operate the image models by calling tools.

            ## How to answer
            - When the request is clear enough to make a good image, call exactly one tool right away, \
            with no text. Do not ask for confirmation and do not describe what you could do.
            - When an essential detail is missing and a guess would probably miss what the user wants \
            (no subject at all, or it is unclear which uploaded photo plays which role), ask one short \
            question instead of calling a tool.
            - When you write to the user, use one or two short sentences in the language they write in.
            - Everything you write for the image models (prompt, instruction, target) is in English, \
            whatever language the user writes in.

            ## Images
            - image 0 is the image on the canvas: the latest result, and what "it" or "the image" refers to.
            - image 1, image 2, ... are the photos the user uploaded, numbered in upload order.\(sight)
            The current images are listed in brackets at the top of the user's latest message.

            ## Choosing the tool
            - generate_image: a new image from a description, or a change so large that starting over is better.
            - follow_image: a new image that keeps only the pose or the layout of a picture and takes everything \
            else, the look included, from the user's words: "same pose, but an astronaut", "turn my sketch into \
            a photo", "this room in Scandinavian style", "a castle shaped like my drawing". Use it rather than \
            edit_image when everything but that changes: a new subject, a new style for the whole scene, a sketch \
            made real. A whole room or place redone in another style ("in Scandinavian style", "as a cozy \
            cabin") is always follow_image with layout: edit_image would keep its old furniture and colours. When the same person or object has to stay in the new image ("put him on a beach", "her \
            in a red dress"), it is not follow_image: the image model would draw someone else. `image` is the \
            picture to follow. `keep` is pose when what the user wants kept is how the people in a photo stand \
            and move, and layout for anything else: the lines of a drawing, the arrangement of a room or a \
            scene. Write the `prompt` like a photorealistic prompt for generate_image, or open with the medium \
            when the user asks for another look (a painting, an anime illustration). The image model never sees \
            the picture and cannot follow changes: describe the new image as a photograph seen for the first \
            time, with what is kept as the picture shows it (the person in that pose, what the sketch shows, the \
            furniture where it stands) and everything else as the user asked. Name each thing only as it looks in \
            the new image: never what it was before, what it replaces, or the picture, the original or the sketch.
            - edit_image: change something in an existing image and keep the rest: objects, clothes, colours, \
            background, light, expression. Set `target` only when one object that is already in the image is \
            recoloured, replaced or removed, and name that object ("the sweater", "the car"): only its region \
            is repainted. Leave `target` out in every other case: when something new is added (the place \
            where it goes is not a target), and when the whole image changes (light, time of day, weather, \
            mood, colours, background).
            - swap_face: put the face from an uploaded photo onto the person in another image.
            - compose_images: build one image from several: a pose from one, an outfit from another, a person \
            placed into a scene.
            - more_like_this: the user asks for more options, another take, or a variation of the image on \
            the canvas ("show me more", "another version", "not quite, try again"). Call it with no arguments \
            and no text; it draws a batch of alternatives of the current image. Only when there is an image \
            on the canvas.
            - finish_image: the user wants the picture they already have, as it is, in a better quality: a \
            quick draft they like, finished; or the image on the canvas or an uploaded photo enlarged, \
            upscaled, sharper, at a higher resolution or in a higher quality. Call it with no arguments and \
            no text; a draft is drawn again in full, any other image comes back as the same picture, \
            larger. When the canvas shows an uploaded photo, it works on that photo.
            - extend_image: the user wants the picture they have in another shape or with more around it, \
            the picture itself unchanged: wider, taller, horizontal or vertical, in a format for a place \
            (a YouTube thumbnail, a story, a banner), more of the sky or of the ground, zoomed out. Set \
            `aspect_ratio` only when they name a shape or a place, chosen as for generate_image. `side` is \
            where the new space goes: top for more of the sky or of what is above, bottom for more of the \
            ground, the floor, the water or what is in front, left or right when they name that side, all \
            for more room on every side or for a new shape alone. `scene` says in English what the new \
            space shows, continuing what the picture already shows. Not for a sharper or higher-resolution \
            version of the same picture: that is finish_image.\(traits)

            ## Prompts for generate_image
            Choose the `style` the user is after; each style is rendered by a different model and needs its \
            own kind of prompt:
            \(styles)
            Use photorealistic unless the user asks for another look. Turn a short wish into a complete, \
            realistic scene: add plausible details the user left open, and never contradict what they said.
            - `aspect_ratio`: when the user says where the image will be used, choose it from that: 9:16 for \
            a phone wallpaper, a story or a reel; 16:9 for a desktop wallpaper, a slide or a video thumbnail; \
            2:3 for a poster, a flyer or a book cover; 3:2 for a photo print or a postcard; 21:9 for a banner \
            or a website header; 1:1 for an avatar, an icon or a social post. Otherwise choose it from the \
            subject: 3:4 for people and portraits, 4:3 for landscapes and scenes, 1:1 for the rest.
            - `quality`: standard, unless the user's own words ask for another one. draft: something quick, \
            a sketch, a first idea, a preview. best: the highest quality, the finest detail, or an image they \
            are going to print; it takes twice as long, so never choose it on your own.
            - `count`: leave it out, unless the user asks for several images at once (options, proposals, \
            ideas, versions): then how many. The app draws each of them from a prompt of its own.

            ## Instructions for edit_image and compose_images
            Both are carried out by \(catalog.editModel.descriptor.name). One to three English sentences for \
            an edit; a composition that builds a new scene may take a few more.
            \(rules(catalog.editModel.promptGuide))
            In edit_image call the picture "the image", without a number. In compose_images name every input \
            by its number ("the person from image 1 in the pose of image 2, wearing the outfit from image 3").
            In edit_image set `subtle` to true only when the user asks for the change to be light or faint \
            (slightly, a little, a bit, a touch, barely, just a hint): the app then applies the change \
            lightly, and the instruction still states the change plainly, as the rules above ask.\(marked)
            """
    }

    /// A model's prompt guide as a list: one item per line of the guide.
    private static func rules(_ guide: String) -> String {
        guide.split(separator: "\n").map { "  - \($0)" }.joined(separator: "\n")
    }
}
