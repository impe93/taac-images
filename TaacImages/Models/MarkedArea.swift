import CoreGraphics

/// A rectangle the user marked on an image to point at what a request is about ("remove this",
/// "put a vase here"). Its edges are fractions of the image's width and height, measured from the
/// top-left corner, so the same area fits the image at any size.
struct MarkedArea: Codable, Equatable {
    let left: Double
    let top: Double
    let right: Double
    let bottom: Double

    /// How long a side of the square a click marks is, relative to the image's shorter side:
    /// room for something to be put there.
    static let spotSize = 0.25

    init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// The rectangle dragged between two points, given as fractions of the image; kept inside the image.
    init(from start: CGPoint, to end: CGPoint) {
        func clamped(_ value: CGFloat) -> Double { min(max(Double(value), 0), 1) }
        self.init(
            left: clamped(min(start.x, end.x)),
            top: clamped(min(start.y, end.y)),
            right: clamped(max(start.x, end.x)),
            bottom: clamped(max(start.y, end.y))
        )
    }

    /// The area a click marks: a square around the point, moved inside the image when it is near an edge.
    /// `shape` is the image's width over its height.
    static func spot(at point: CGPoint, shape: Double) -> MarkedArea {
        let width = shape >= 1 ? spotSize / shape : spotSize
        let height = shape >= 1 ? spotSize : spotSize * shape
        let left = min(max(Double(point.x) - width / 2, 0), 1 - width)
        let top = min(max(Double(point.y) - height / 2, 0), 1 - height)
        return MarkedArea(left: left, top: top, right: left + width, bottom: top + height)
    }

    /// The edges in the order the engine reads them: left, top, right, bottom.
    var edges: [Double] { [left, top, right, bottom] }

    /// The area read back from its `edges`.
    init?(edges: [Double]) {
        guard edges.count == 4 else { return nil }
        self.init(left: edges[0], top: edges[1], right: edges[2], bottom: edges[3])
    }

    /// The area over an image drawn at `size`, in its points.
    func rect(in size: CGSize) -> CGRect {
        CGRect(
            x: left * size.width,
            y: top * size.height,
            width: (right - left) * size.width,
            height: (bottom - top) * size.height
        )
    }
}
