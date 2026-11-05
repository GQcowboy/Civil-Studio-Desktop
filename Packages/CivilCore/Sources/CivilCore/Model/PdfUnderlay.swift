import Foundation

/// A PDF plan sheet placed under the drawing (Trimble Business Center's PDF
/// placement, AutoCAD's PDFATTACH): one page of a PDF file, fitted by two
/// control points. Point A and B on the page are matched to two points in
/// the drawing, which fixes the scale, rotation and position; the page is
/// never skewed. The host stores only the file path and the control points.
public struct PdfUnderlay: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Full path, or relative to the host drawing's folder when `isRelative`.
    public var path: String
    public var isRelative: Bool
    /// Zero-based page.
    public var pageIndex: Int
    /// Page size in PDF points (1/72 in), after the page's own rotation, kept
    /// so the frame can be drawn without opening the file.
    public var pageWidth: Double
    public var pageHeight: Double
    /// Control points on the page (PDF points, origin at the page's bottom-left).
    public var pagePoints: [Point2D]
    /// The matching points in the drawing.
    public var worldPoints: [Point2D]
    public var opacity: Double
    public var layer: String
    public var isOn: Bool
    public var showFrame: Bool
    /// Draw the page in greyscale.
    public var isMonochrome: Bool
    /// Draw order among the underlays (PDF sheets, point clouds, references);
    /// higher draws later, nearer the front. See `PointCloud.drawOrder`.
    public var drawOrder: Int

    public init(id: UUID = UUID(), name: String, path: String, isRelative: Bool = false, pageIndex: Int = 0, pageWidth: Double = 612, pageHeight: Double = 792, pagePoints: [Point2D], worldPoints: [Point2D], opacity: Double = 0.7, layer: String = "0", isOn: Bool = true, showFrame: Bool = true, isMonochrome: Bool = false, drawOrder: Int = 0) {
        self.id = id
        self.name = name
        self.path = path
        self.isRelative = isRelative
        self.pageIndex = pageIndex
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
        self.pagePoints = pagePoints
        self.worldPoints = worldPoints
        self.opacity = opacity
        self.layer = layer
        self.isOn = isOn
        self.showFrame = showFrame
        self.isMonochrome = isMonochrome
        self.drawOrder = drawOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, isRelative, pageIndex, pageWidth, pageHeight, pagePoints, worldPoints, opacity, layer, isOn, showFrame, isMonochrome, drawOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        isRelative = try c.decodeIfPresent(Bool.self, forKey: .isRelative) ?? false
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        pageWidth = try c.decodeIfPresent(Double.self, forKey: .pageWidth) ?? 612
        pageHeight = try c.decodeIfPresent(Double.self, forKey: .pageHeight) ?? 792
        pagePoints = try c.decodeIfPresent([Point2D].self, forKey: .pagePoints) ?? []
        worldPoints = try c.decodeIfPresent([Point2D].self, forKey: .worldPoints) ?? []
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.7
        layer = try c.decodeIfPresent(String.self, forKey: .layer) ?? "0"
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        showFrame = try c.decodeIfPresent(Bool.self, forKey: .showFrame) ?? true
        isMonochrome = try c.decodeIfPresent(Bool.self, forKey: .isMonochrome) ?? false
        drawOrder = try c.decodeIfPresent(Int.self, forKey: .drawOrder) ?? 0
    }

    /// Page space (points) → drawing space: scale and rotate so A and B land
    /// on their drawing points.
    public var transform: Transform2D {
        guard pagePoints.count >= 2, worldPoints.count >= 2, pagePoints[0].distance(to: pagePoints[1]) > 1e-9 else {
            // One point (or none): place at unit scale, 1 drawing unit per inch.
            let a = pagePoints.first ?? .zero, w = worldPoints.first ?? .zero
            return Transform2D.translation(Vector2D(dx: -a.x, dy: -a.y)).concatenated(.scaling(1.0 / 72.0, about: .zero)).concatenated(.translation(Vector2D(dx: w.x, dy: w.y)))
        }
        return Transform2D.align(pagePoints[0], pagePoints[1], to: worldPoints[0], worldPoints[1], scale: true)
    }

    /// Drawing units per PDF point.
    public var scale: Double { transform.scaleFactor }
    /// Drawing units per inch of paper (plan scale: 1" = n units).
    public var unitsPerInch: Double { scale * 72 }
    /// Rotation of the page in the drawing (radians, counter-clockwise).
    public var rotation: Double { transform.rotationAngle }

    /// The page's corners in the drawing (bottom-left, bottom-right, top-right, top-left).
    public var worldCorners: [Point2D] {
        let t = transform
        return [Point2D(x: 0, y: 0), Point2D(x: pageWidth, y: 0), Point2D(x: pageWidth, y: pageHeight), Point2D(x: 0, y: pageHeight)].map { t.apply($0) }
    }

    public var bounds: Bounds2D? { Bounds2D(points: worldCorners) }

    /// Whether a drawing point lies on the page.
    public func contains(_ p: Point2D) -> Bool { PolygonGeometry.contains(worldCorners, p) }

    /// Drawing point → page point (points).
    public func pagePoint(of world: Point2D) -> Point2D? { transform.inverted?.apply(world) }

    public func fileURL(hostURL: URL?) -> URL? {
        if !isRelative, path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        guard let host = hostURL else { return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil }
        return URL(fileURLWithPath: path, relativeTo: host.deletingLastPathComponent()).standardizedFileURL
    }

    /// MOVE/ROTATE/SCALE/MIRROR: the control points move with the drawing.
    public func applying(_ t: Transform2D) -> PdfUnderlay {
        var out = self
        out.worldPoints = worldPoints.map { t.apply($0) }
        if t.isReflection, out.worldPoints.count >= 2 {
            // A mirrored page cannot be expressed by two points without skew; keep the frame unmirrored.
            out.worldPoints.swapAt(0, 1); out.pagePoints.swapAt(0, 1)
        }
        return out
    }
}
