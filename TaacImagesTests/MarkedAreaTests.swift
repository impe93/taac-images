import CoreGraphics
import Testing
@testable import TaacImages

struct MarkedAreaTests {
    @Test func aDragMarksTheRectangleItSpansInAnyDirection() {
        let area = MarkedArea(from: CGPoint(x: 0.8, y: 0.6), to: CGPoint(x: 0.2, y: 0.1))
        #expect(area == MarkedArea(left: 0.2, top: 0.1, right: 0.8, bottom: 0.6))
    }

    @Test func aDragPastTheImageStopsAtItsEdges() {
        let area = MarkedArea(from: CGPoint(x: -0.3, y: 0.5), to: CGPoint(x: 0.4, y: 1.7))
        #expect(area == MarkedArea(left: 0, top: 0.5, right: 0.4, bottom: 1))
    }

    @Test func aClickMarksASquareAroundTheSpot() {
        // On a 2:1 image a quarter of the height is an eighth of the width.
        let area = MarkedArea.spot(at: CGPoint(x: 0.5, y: 0.5), shape: 2)
        #expect(area == MarkedArea(left: 0.4375, top: 0.375, right: 0.5625, bottom: 0.625))
        let tall = MarkedArea.spot(at: CGPoint(x: 0.5, y: 0.5), shape: 0.5)
        #expect(tall == MarkedArea(left: 0.375, top: 0.4375, right: 0.625, bottom: 0.5625))
    }

    @Test func aClickNearAnEdgeKeepsTheWholeSquareInsideTheImage() {
        let area = MarkedArea.spot(at: CGPoint(x: 0.02, y: 0.99), shape: 1)
        #expect(area == MarkedArea(left: 0, top: 0.75, right: 0.25, bottom: 1))
    }

    @Test func theAreaIsMeasuredOnTheImageAsItIsDrawn() {
        let area = MarkedArea(left: 0.25, top: 0.5, right: 0.75, bottom: 1)
        #expect(area.rect(in: CGSize(width: 400, height: 200)) == CGRect(x: 100, y: 100, width: 200, height: 100))
        #expect(MarkedArea(edges: area.edges) == area)
        #expect(MarkedArea(edges: [0.1, 0.2]) == nil)
    }
}

struct ExtensionTests {
    private let square = PixelSize(width: 1024, height: 1024)

    @Test func anotherShapeAddsRoomOnBothSidesOfTheAxisThatGrows() {
        let wide = square.extended(to: .wide, toward: nil)
        #expect(wide.canvas == PixelSize(width: 1344, height: 768))
        #expect(wide.placement == [288, 0, 1056, 768])

        let tall = square.extended(to: .tall, toward: nil)
        #expect(tall.canvas == PixelSize(width: 768, height: 1344))
        #expect(tall.placement == [0, 288, 768, 1056])
    }

    @Test func moreOnOneSideMovesTheImageAwayFromIt() {
        let sky = PixelSize(width: 1248, height: 832).extended(to: nil, toward: .top)
        #expect(sky.canvas == PixelSize(width: 1056, height: 992))
        // The image keeps the whole width and sits on the bottom edge: the new space is above it.
        #expect(sky.placement == [0, 283, 1056, 992])

        let right = square.extended(to: .wide, toward: .right)
        #expect(right.placement == [0, 0, 768, 768])
        let left = square.extended(to: .wide, toward: .left)
        #expect(left.placement == [576, 0, 1344, 768])
    }

    @Test func aSideAcrossTheGrowthLeavesTheImageCentred() {
        #expect(square.extended(to: .wide, toward: .top) == square.extended(to: .wide, toward: nil))
    }

    @Test func noShapeAndNoSideZoomsOutEvenly() {
        let zoomed = square.extended(to: nil, toward: nil)
        #expect(zoomed.canvas == square)
        #expect(zoomed.placement == [146, 146, 877, 877])
        // A shape the image already has gives it room the same way.
        #expect(square.extended(to: .square, toward: nil) == zoomed)
    }
}
