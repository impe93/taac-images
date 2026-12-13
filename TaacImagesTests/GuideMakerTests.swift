import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaacImages

/// The guides drawn from a picture. The depth model is left to the manual tests: it is downloaded with the app.
struct GuideMakerTests {
    private let maker = GuideMaker(depthPackage: URL(filePath: "/nowhere.mlpackage"))

    /// The red, green and blue of the pixel `x` from the left and `y` from the top.
    private func color(of image: CGImage, x: Int, y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return Array(pixel.prefix(3))
    }

    /// A white picture with a black vertical stroke, three pixels wide, down its middle: a drawing.
    private func drawing(in folder: URL) -> URL {
        let context = CGContext(
            data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(.black)
        context.fill(CGRect(x: 99, y: 20, width: 3, height: 160))
        let url = folder.appending(path: "drawing.png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

    @Test func aSkeletonIsDrawnInTheColoursOfItsLimbsOnBlack() throws {
        // The neck and the right shoulder, as fractions from the bottom-left corner: the first limb.
        var person = [CGPoint?](repeating: nil, count: GuideMaker.joints.count)
        person[1] = CGPoint(x: 0.5, y: 0.8)
        person[2] = CGPoint(x: 0.3, y: 0.8)
        let skeleton = try GuideMaker.skeleton(of: [person], size: PixelSize(width: 100, height: 100))

        #expect((skeleton.width, skeleton.height) == (100, 100))
        // Between the two joints, 20 pixels from the top: the limb, red at the opacity limbs are drawn with.
        #expect(color(of: skeleton, x: 40, y: 20) == [153, 0, 0])
        // The neck itself, in its own colour and in full.
        #expect(color(of: skeleton, x: 50, y: 20) == [255, 85, 0])
        #expect(color(of: skeleton, x: 50, y: 70) == [0, 0, 0])
    }

    @Test func theStrokesOfADrawingBecomeLightLinesOnBlack() throws {
        let size = PixelSize(width: 200, height: 200)
        let guide = try maker.render(maker.lines(of: drawing(in: Fixture.folder()), size: size), size: size)
        #expect((guide.width, guide.height) == (200, 200))
        #expect(color(of: guide, x: 100, y: 100).allSatisfy { $0 > 200 })
        #expect(color(of: guide, x: 40, y: 100) == [0, 0, 0])
    }

    @Test func aPictureWithNobodyInItHasNoPose() async {
        let folder = Fixture.folder()
        await #expect(throws: GuideError.noPerson) {
            try await maker.draw(.pose, of: drawing(in: folder), size: PixelSize(width: 200, height: 200), to: folder.appending(path: "guide.png"))
        }
    }
}
