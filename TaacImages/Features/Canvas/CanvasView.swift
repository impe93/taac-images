import SwiftUI

/// The conversation's image and the versions it went through.
struct CanvasView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: Theme.Spacing.xLarge) {
            if let url = model.canvasURL {
                StoredImage(url: url)
                    .scaledToFit()
                    .draggable(url)
                    // Over the image itself, so the mark is measured in the image's own proportions.
                    .overlay { MarkLayer(area: $model.draftMark, isMarking: model.isMarking) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyState
            }
            if let conversation = model.store.selected, !conversation.versions.isEmpty {
                VersionStrip(conversation: conversation)
            }
        }
        .padding(Theme.Spacing.xLarge)
        .overlay(alignment: .top) {
            if let activity = model.selectedActivity, activity.stage != .thinking {
                ActivityView(progress: activity)
                    .padding(.horizontal, Theme.Spacing.large)
                    .padding(.vertical, Theme.Spacing.small)
                    .glassEffect(.regular, in: .capsule)
                    .padding(Theme.Spacing.large)
            } else if model.canvasURL != nil {
                MarkControls()
                    .padding(Theme.Spacing.large)
            }
        }
        // A mark points at one picture: another image on the canvas leaves nothing for it to point at.
        .onChange(of: model.canvasURL) { model.isMarking = false }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.medium) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .light))
            Text("Describe the image you want to create,\nor drop a photo here to edit it.")
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.Palette.secondaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The button that starts and ends marking, and what to do next while marking.
private struct MarkControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: Theme.Spacing.medium) {
            if model.isMarking {
                Text(model.draftMark == nil
                     ? "Drag over what you want to change, or click a spot"
                     : "Now say in the chat what should happen there")
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .transition(.opacity)
            }
            Toggle(isOn: $model.isMarking) {
                Label("Mark an area", systemImage: "rectangle.dashed")
            }
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .foregroundStyle(model.isMarking ? Theme.Palette.text : Theme.Palette.secondaryText)
            .help("Point at the part of the image your next message is about")
        }
        .font(Theme.caption)
        .padding(.horizontal, Theme.Spacing.large)
        .padding(.vertical, Theme.Spacing.small)
        .glassEffect(model.isMarking ? .regular.tint(Theme.Palette.highlight) : .regular, in: .capsule)
        .animation(.default, value: model.isMarking)
        .animation(.default, value: model.draftMark == nil)
    }
}

/// Over the image on the canvas: the area the user marked and, while they are marking, the drag that
/// marks it. A drag marks the rectangle it spans; a click marks a square around the spot.
private struct MarkLayer: View {
    @Binding var area: MarkedArea?
    let isMarking: Bool
    /// The rectangle being dragged, shown live until the drag ends.
    @State private var dragged: MarkedArea?

    /// Shorter than this, in points, a drag is a click.
    private static let clickDistance: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                if let shown = dragged ?? area {
                    MarkHighlight(rect: shown.rect(in: size), bounds: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
            .gesture(drag(in: size))
        }
        .pointerStyle(isMarking ? .rectSelection : nil)
        // Not marking, the image underneath takes the mouse: it can be dragged out of the app.
        .allowsHitTesting(isMarking)
    }

    private func drag(in size: CGSize) -> some Gesture {
        func fraction(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x / size.width, y: point.y / size.height)
        }
        func isClick(_ value: DragGesture.Value) -> Bool {
            hypot(value.translation.width, value.translation.height) < Self.clickDistance
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !isClick(value) else { return }
                dragged = MarkedArea(from: fraction(value.startLocation), to: fraction(value.location))
            }
            .onEnded { value in
                area = isClick(value)
                    ? .spot(at: fraction(value.location), shape: size.width / size.height)
                    : MarkedArea(from: fraction(value.startLocation), to: fraction(value.location))
                dragged = nil
            }
    }
}

/// A marked area: the rest of the image dimmed and a dashed outline around it.
private struct MarkHighlight: View {
    let rect: CGRect
    let bounds: CGSize

    var body: some View {
        ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: bounds))
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: Theme.Radius.version, height: Theme.Radius.version))
            }
            .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))

            RoundedRectangle(cornerRadius: Theme.Radius.version)
                .strokeBorder(Theme.Palette.text, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .shadow(color: .black.opacity(0.5), radius: 2)
        }
        .allowsHitTesting(false)
    }
}

/// Every version of the image; picking one puts it on the canvas, where the next edit applies.
private struct VersionStrip: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        VStack(spacing: Theme.Spacing.medium) {
            HStack {
                Text("Image versions")
                Spacer()
                // Only for images the app drew: an uploaded photo or an enlarged image has no drawing to take again.
                if let action = conversation.selectedVersion?.action, action != .finish {
                    Button {
                        Task { await model.explore() }
                    } label: {
                        Label("More like this", systemImage: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .disabled(model.isBusy)
                }
            }
            // Centred while they fit; past that, a strip that scrolls and opens on the latest.
            ViewThatFits(in: .horizontal) {
                thumbnails
                ScrollView(.horizontal) { thumbnails }
                    .scrollIndicators(.never)
                    .defaultScrollAnchor(.trailing)
            }
        }
    }

    private var thumbnails: some View {
        HStack(spacing: Theme.Spacing.large) {
            ForEach(conversation.versions) { version in
                Button {
                    model.store.update(conversation.id) { $0.selectedVersionID = version.id }
                } label: {
                    Thumbnail(
                        url: model.store.folder(for: conversation.id).appending(path: version.fileName),
                        size: Theme.Size.versionThumbnail,
                        cornerRadius: Theme.Radius.version
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.version)
                            .strokeBorder(Theme.Palette.text, lineWidth: 2)
                            .opacity(version.id == conversation.selectedVersionID ? 1 : 0)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
