import CoreImage
import CoreML
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Draws the guide of `keep` from the picture at a URL, at a size, into the PNG at another URL: what
/// `GuideMaker.draw` does, and what tests replace.
typealias GuideDrawer = (_ keep: GuideKind, _ picture: URL, _ size: PixelSize, _ output: URL) async throws -> Void

/// Why a guide could not be drawn.
enum GuideError: LocalizedError, Equatable {
    case noPerson
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noPerson: "I could not find a person in that picture to take the pose from. Try one where the body is clearly visible."
        case .unreadable: "That picture could not be read."
        }
    }
}

/// Draws the guide the control network follows: what a new image keeps of a picture, light on black, as
/// the network was trained to read it. A pose is the skeleton of the people in it. A layout is the lines
/// of a drawing, which has no depth to speak of, and the depth of any other picture. Everything runs on
/// this Mac with Apple's frameworks, without the network: Vision finds the people and tells a drawing
/// from a photo, Core Image draws the lines, the depth model runs on Core ML.
nonisolated struct GuideMaker {
    /// The depth model's Core ML package.
    let depthPackage: URL

    /// Draws the guide of `keep` from `picture`, `size` large, into the PNG at `output`. Off the main actor:
    /// reading a picture takes a few tenths of a second.
    @concurrent func draw(_ keep: GuideKind, of picture: URL, size: PixelSize, to output: URL) async throws {
        let guide = switch keep {
        case .pose: try Self.skeleton(of: Self.people(in: picture), size: size)
        case .layout: try await layout(of: picture, size: size)
        }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: output])
        }
        CGImageDestinationAddImage(destination, guide, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: output]) }
    }

    /// The layout of the picture: the lines of a drawing, the depth of a photo.
    private func layout(of picture: URL, size: PixelSize) async throws -> CGImage {
        if try Self.isDrawing(picture) {
            return try render(lines(of: picture, size: size), size: size)
        }
        return try await render(depth(of: picture, size: size), size: size)
    }

    // MARK: Pose

    /// The joints of every person Vision finds in the picture, in the order of `joints`, as fractions of the
    /// picture from its bottom-left corner. `nil` where a joint is hidden.
    private static func people(in picture: URL) throws -> [[CGPoint?]] {
        let request = VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(url: picture).perform([request])
        let people = try (request.results ?? []).map { person in
            let points = try person.recognizedPoints(.all)
            return joints.map { name in
                points[name].flatMap { $0.confidence > minimumConfidence ? $0.location : nil }
            }
        }
        guard !people.isEmpty else { throw GuideError.noPerson }
        return people
    }

    /// The least confidence for a joint to be drawn: below it Vision is guessing where a hidden joint is.
    private static let minimumConfidence: Float = 0.1

    /// The joints the network knows, in the order and with the colours its pose guides were drawn in: the
    /// 18 points of OpenPose's body model, sides as the person's own.
    static let joints: [VNHumanBodyPoseObservation.JointName] = [
        .nose, .neck, .rightShoulder, .rightElbow, .rightWrist, .leftShoulder, .leftElbow, .leftWrist,
        .rightHip, .rightKnee, .rightAnkle, .leftHip, .leftKnee, .leftAnkle, .rightEye, .leftEye, .rightEar, .leftEar,
    ]

    /// The limbs between the joints, each drawn in the colour of its own position in `colors`.
    static let limbs = [
        (1, 2), (1, 5), (2, 3), (3, 4), (5, 6), (6, 7), (1, 8), (8, 9), (9, 10),
        (1, 11), (11, 12), (12, 13), (1, 0), (0, 14), (14, 16), (0, 15), (15, 17),
    ]

    static let colors: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [
        (255, 0, 0), (255, 85, 0), (255, 170, 0), (255, 255, 0), (170, 255, 0), (85, 255, 0),
        (0, 255, 0), (0, 255, 85), (0, 255, 170), (0, 255, 255), (0, 170, 255), (0, 85, 255),
        (0, 0, 255), (85, 0, 255), (170, 0, 255), (255, 0, 255), (255, 0, 170), (255, 0, 85),
    ].map { ($0.0 / 255, $0.1 / 255, $0.2 / 255) }

    /// Half the thickness of a limb, and the radius of a joint, in pixels: as OpenPose draws them.
    private static let stroke: CGFloat = 4
    /// How much of its colour a limb shows: limbs are blended in, joints are drawn over them in full.
    private static let limbOpacity: CGFloat = 0.6

    /// The skeletons of `people` (joints as `people(in:)` gives them) on black, `size` large.
    static func skeleton(of people: [[CGPoint?]], size: PixelSize) throws -> CGImage {
        // In sRGB, like the colours: the network reads them exactly as listed.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw GuideError.unreadable }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        // Fractions from the bottom-left corner, like Core Graphics' own coordinates.
        let scale = CGAffineTransform(scaleX: CGFloat(size.width), y: CGFloat(size.height))
        func color(_ index: Int, opacity: CGFloat) -> CGColor {
            CGColor(srgbRed: colors[index].red, green: colors[index].green, blue: colors[index].blue, alpha: opacity)
        }

        context.setLineWidth(2 * stroke)
        context.setLineCap(.round)
        for person in people {
            for (index, limb) in limbs.enumerated() {
                guard let start = person[limb.0], let end = person[limb.1] else { continue }
                context.setStrokeColor(color(index, opacity: limbOpacity))
                context.strokeLineSegments(between: [start.applying(scale), end.applying(scale)])
            }
        }
        for person in people {
            for (index, joint) in person.enumerated() {
                guard let joint = joint?.applying(scale) else { continue }
                context.setFillColor(color(index, opacity: 1))
                context.fillEllipse(in: CGRect(x: joint.x - stroke, y: joint.y - stroke, width: 2 * stroke, height: 2 * stroke))
            }
        }
        guard let image = context.makeImage() else { throw GuideError.unreadable }
        return image
    }

    // MARK: Drawings

    /// How sure Vision has to be that the picture is an illustration for it to count as a drawing. Sketches on
    /// paper score about 0.9; photos of rooms, people and landscapes, nearly nothing.
    private static let drawingConfidence: Float = 0.5

    /// Whether the picture is a drawing (a sketch, a doodle, line art) rather than a photo.
    private static func isDrawing(_ picture: URL) throws -> Bool {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(url: picture).perform([request])
        return request.results?.contains { $0.identifier == "illustrations" && $0.confidence >= drawingConfidence } == true
    }

    /// The widest stroke the lines take, in pixels, as a radius: half the width of a thick marker line.
    private static let strokeRadius = 6
    /// How much brighter the lines are drawn than the darkening they come from.
    private static let strokeGain: CGFloat = 6
    /// Darkening below which a point counts as paper: its grain, uneven light, faint smudges.
    private static let paperGrain: CGFloat = 0.05

    /// The strokes of a sketch or a drawing, light on black: how much darker each point is than the paper
    /// around it, found by closing the strokes up (the darkest points take the brightness of their
    /// neighbourhood, up to `strokeRadius` away). Only thin dark lines stand out: the edge between the paper
    /// and the desk it lies on, or any other wide dark area, does not.
    func lines(of picture: URL, size: PixelSize) throws -> CIImage {
        let gray = try image(at: picture, size: size).applyingFilter("CIPhotoEffectNoir")
        let paper = gray.clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: Self.strokeRadius])
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: Self.strokeRadius])
            .cropped(to: gray.extent)
        // The paper minus the image: positive where a stroke darkens it.
        let darker = gray.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: paper])
        let gain = Self.strokeGain, floor = -Self.paperGrain * Self.strokeGain
        return darker
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0),
                "inputBiasVector": CIVector(x: floor, y: floor, z: floor, w: 0),
            ])
            .applyingFilter("CIColorClamp")
    }

    // MARK: Photos

    /// How far away each point of the picture is, near in white and far in black, `size` large.
    private func depth(of picture: URL, size: PixelSize) async throws -> CIImage {
        let compiled = try await MLModel.compileModel(at: depthPackage)
        defer { try? FileManager.default.removeItem(at: compiled) }
        // On the Neural Engine the model takes seconds to load each time; on the CPU a tenth of one, and it
        // leaves the GPU to the image models.
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let request = VNCoreMLRequest(model: try VNCoreMLModel(for: MLModel(contentsOf: compiled, configuration: configuration)))
        request.imageCropAndScaleOption = .scaleFill
        try VNImageRequestHandler(url: picture).perform([request])
        guard let depth = (request.results?.first as? VNPixelBufferObservation)?.pixelBuffer else { throw GuideError.unreadable }
        return stretched(scaled(CIImage(cvPixelBuffer: depth), to: size))
    }

    /// The image with its darkest point black and its brightest white.
    private func stretched(_ image: CIImage) -> CIImage {
        let extremes = image.applyingFilter("CIAreaMinMaxRed", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [Float](repeating: 0, count: 4)
        CIContext().render(extremes, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let lowest = CGFloat(pixel[0]), range = CGFloat(max(pixel[1] - pixel[0], .ulpOfOne))
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 / range, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1 / range, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1 / range, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -lowest / range, y: -lowest / range, z: -lowest / range, w: 0),
        ])
    }

    // MARK: Images

    private func image(at picture: URL, size: PixelSize) throws -> CIImage {
        guard let image = CIImage(contentsOf: picture) else { throw GuideError.unreadable }
        return scaled(image, to: size)
    }

    /// The image stretched to exactly `size`: the guide lines up with the image drawn from it.
    private func scaled(_ image: CIImage, to size: PixelSize) -> CIImage {
        image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(size.width) / image.extent.width,
            y: CGFloat(size.height) / image.extent.height
        ))
    }

    func render(_ image: CIImage, size: PixelSize) throws -> CGImage {
        guard let rendered = CIContext().createCGImage(image, from: CGRect(x: 0, y: 0, width: size.width, height: size.height)) else {
            throw GuideError.unreadable
        }
        return rendered
    }
}
