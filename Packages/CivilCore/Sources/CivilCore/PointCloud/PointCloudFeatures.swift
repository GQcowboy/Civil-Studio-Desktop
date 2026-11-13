import Foundation

// Feature extraction from point clouds as a catalog of algorithms. Each
// algorithm says what it needs (a pick on the cloud with the points around
// it, or the selected points), which settings it has, and turns points into
// features: lines and points the drawing can keep. A new algorithm is one
// more entry in `PointCloudFeatureCatalog.all`; the Feature Extraction panel
// lists whatever is there.

/// Something an algorithm found.
public enum ExtractedFeature: Sendable, Equatable {
    /// A 3D line or outline, kept as a superline.
    case line(points: [Point3D], closed: Bool, name: String)
    /// A point, kept as a COGO point.
    case point(Point3D, description: String)
}

/// A setting of an algorithm.
public struct FeatureParameter: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case length, number, percent }
    /// The key its value is passed under.
    public var id: String
    public var title: String
    public var help: String
    public var kind: Kind
    /// The default; a length is in feet and is converted to the drawing unit.
    public var defaultValue: Double
    public var range: ClosedRange<Double>

    public func value(in unit: LinearUnit) -> Double { kind == .length ? defaultValue * 0.3048 / unit.metersPerUnit : defaultValue }
    public func limits(in unit: LinearUnit) -> ClosedRange<Double> {
        guard kind == .length else { return range }
        let k = 0.3048 / unit.metersPerUnit
        return (range.lowerBound * k)...(range.upperBound * k)
    }
}

public struct FeatureInput: Sendable {
    /// The points to work on, drawing coordinates: those around the pick, or the selected ones.
    public var points: [Point3D]
    /// Where the cloud was clicked, for algorithms that start from a pick.
    public var pick: Point3D?
    public var values: [String: Double]
    public var unit: LinearUnit

    public init(points: [Point3D], pick: Point3D? = nil, values: [String: Double] = [:], unit: LinearUnit) {
        self.points = points; self.pick = pick; self.values = values; self.unit = unit
    }
}

public struct FeatureOutput: Sendable {
    public var features: [ExtractedFeature]
    /// What was found, or why nothing was.
    public var message: String
    public var found: Bool { !features.isEmpty }
}

public struct FeatureAlgorithm: Identifiable, Sendable {
    public enum Input: Sendable {
        /// A click on the cloud: the algorithm gets the points within its Radius setting.
        case pick
        /// The cloud points selected with Select Cloud Points.
        case selection
    }
    public var id: String
    public var name: String
    public var summary: String
    /// An SF Symbol for lists.
    public var symbol: String
    public var input: Input
    public var parameters: [FeatureParameter]
    public var run: @Sendable (FeatureInput) -> FeatureOutput

    /// The settings at their defaults for a drawing unit.
    public func defaults(unit: LinearUnit) -> [String: Double] {
        Dictionary(parameters.map { ($0.id, $0.value(in: unit)) }, uniquingKeysWith: { a, _ in a })
    }

    /// Runs with any missing settings filled in from the defaults.
    public func run(points: [Point3D], pick: Point3D? = nil, values: [String: Double] = [:], unit: LinearUnit) -> FeatureOutput {
        run(FeatureInput(points: points, pick: pick, values: defaults(unit: unit).merging(values) { _, given in given }, unit: unit))
    }
}

public enum PointCloudFeatureCatalog {
    public static func algorithm(id: String) -> FeatureAlgorithm? { all.first { $0.id == id } }

    static let radius = FeatureParameter(id: "radius", title: "Radius", help: "How far around the pick points are taken from", kind: .length, defaultValue: 2, range: 0.1...50)
    static let tolerance = FeatureParameter(id: "tolerance", title: "Tolerance", help: "How far a point may be from a fitted plane or cylinder and still count as on it", kind: .length, defaultValue: 0.05, range: 0.002...2)

    private static func f(_ v: Double) -> String { String(format: "%.3f", v) }
    private static func at(_ p: Point3D) -> String { "\(f(p.x)), \(f(p.y)), \(f(p.z))" }

    public static let all: [FeatureAlgorithm] = [
        FeatureAlgorithm(
            id: "edge", name: "Edge", summary: "The line where two surfaces meet: a curb line, the foot of a wall, a roof ridge. Fits the two main planes around the pick and draws where they cross.",
            symbol: "line.diagonal", input: .pick, parameters: [radius, tolerance],
            run: { input in
                guard input.points.count >= 20 else { return FeatureOutput(features: [], message: "Only \(input.points.count) cloud points there: pick on the cloud or raise the Radius.") }
                guard let e = PointCloudExtraction.extractEdge(input.points, tolerance: input.values["tolerance"] ?? 0.05) else {
                    return FeatureOutput(features: [], message: "No two planes meet there (\(input.points.count) points). Try a larger radius or a clearer edge.")
                }
                let angle = acos(min(1, abs(e.planes.0.normal.dot(e.planes.1.normal)))) * 180 / .pi
                return FeatureOutput(features: [.line(points: [e.start, e.end], closed: false, name: "Edge")],
                                     message: "Edge \(f(e.length)) long from \(at(e.start)) to \(at(e.end)); the planes meet at \(String(format: "%.1f", angle))° (\(e.planes.0.inliers) + \(e.planes.1.inliers) points).")
            }),
        FeatureAlgorithm(
            id: "corner", name: "Corner", summary: "The point where three surfaces meet: a building corner, the corner of a slab or a curb return. Fits three planes around the pick and marks where they cross.",
            symbol: "arrow.down.right.and.arrow.up.left", input: .pick, parameters: [radius, tolerance],
            run: { input in
                guard input.points.count >= 30 else { return FeatureOutput(features: [], message: "Only \(input.points.count) cloud points there: pick on the cloud or raise the Radius.") }
                guard let c = PointCloudExtraction.extractCorner(input.points, tolerance: input.values["tolerance"] ?? 0.05) else {
                    return FeatureOutput(features: [], message: "No three planes meet there (\(input.points.count) points). Try a larger radius.")
                }
                return FeatureOutput(features: [.point(c.point, description: "CORNER")], message: "Corner at \(at(c.point)) from three planes (\(c.planes.map { String($0.inliers) }.joined(separator: " + ")) points).")
            }),
        FeatureAlgorithm(
            id: "centerline", name: "Centre Line of a Pipe or Pole", summary: "The axis of something round: a pipe, a pole, a column. Fits a cylinder to the points around the pick and draws its centre line; the diameter is reported.",
            symbol: "cylinder", input: .pick, parameters: [radius, tolerance],
            run: { input in
                guard input.points.count >= 12 else { return FeatureOutput(features: [], message: "Only \(input.points.count) cloud points there: pick on the cloud or raise the Radius.") }
                guard let c = PointCloudExtraction.extractCylinder(input.points, tolerance: input.values["tolerance"] ?? 0.05) else {
                    return FeatureOutput(features: [], message: "No cylinder fits those \(input.points.count) points.")
                }
                return FeatureOutput(features: [.line(points: [c.start, c.end], closed: false, name: "Centre Line")],
                                     message: "Centre line \(f(c.length)) long, diameter \(f(c.radius * 2)) (fit within \(f(c.rms))).")
            }),
        FeatureAlgorithm(
            id: "plane-outline", name: "Flat Surface Outline", summary: "The outline of the main flat surface among the selected points: a slab, a wall face, a roof plane, a pad. Reports its slope and which way it falls.",
            symbol: "square.on.square.dashed", input: .selection, parameters: [tolerance],
            run: { input in
                guard input.points.count >= 12 else { return FeatureOutput(features: [], message: "Select the cloud points on the surface first (\(input.points.count) selected).") }
                // A plane fit does not need every point of a dense scan.
                let stride = max(1, input.points.count / 150_000)
                let sample = stride == 1 ? input.points : input.points.enumerated().compactMap { $0.offset % stride == 0 ? $0.element : nil }
                guard let fit = PointCloudExtraction.planeRANSAC(sample, tolerance: input.values["tolerance"] ?? 0.05) else {
                    return FeatureOutput(features: [], message: "No flat surface fits those \(input.points.count) points.")
                }
                let plane = fit.plane
                let onPlane = fit.inlierIndices.map { plane.project(sample[$0]) }
                let outline = planarHull(onPlane, plane: plane)
                guard outline.count >= 3 else { return FeatureOutput(features: [], message: "The surface is too thin to outline.") }
                // Slope from the normal: vertical normal = level; the fall is the way the normal leans.
                let n = plane.normal.dz < 0 ? plane.normal * -1 : plane.normal
                let horizontal = (n.dx * n.dx + n.dy * n.dy).squareRoot()
                let slope = n.dz > 1e-9 ? horizontal / n.dz * 100 : .infinity
                var azimuth = atan2(n.dx, n.dy) * 180 / .pi
                if azimuth < 0 { azimuth += 360 }
                let share = Int((Double(fit.inlierIndices.count) / Double(sample.count) * 100).rounded())
                let fall = slope.isFinite ? (slope < 0.05 ? "level" : String(format: "falls %.2f %% toward azimuth %.0f°", slope, azimuth)) : "vertical, facing azimuth \(String(format: "%.0f", azimuth))°"
                return FeatureOutput(features: [.line(points: outline, closed: true, name: "Surface Outline")],
                                     message: "Flat surface of \(f(hullArea(outline))) sq \(input.unit.abbreviation): \(fall); \(share) % of the points within the tolerance (fit within \(f(plane.rms))).")
            }),
        FeatureAlgorithm(
            id: "grid-spots", name: "Spot Elevations on a Grid", summary: "COGO points on a grid across the selected points, each at an elevation taken from the cloud points in its cell: the lowest for ground under vegetation, the middle for a clean surface.",
            symbol: "circle.grid.3x3", input: .selection,
            parameters: [
                FeatureParameter(id: "spacing", title: "Grid spacing", help: "Distance between the points", kind: .length, defaultValue: 5, range: 0.25...500),
                FeatureParameter(id: "level", title: "Elevation taken", help: "Which of a cell's elevations is used: 0 is the lowest, 50 the middle, 100 the highest", kind: .percent, defaultValue: 5, range: 0...100),
                FeatureParameter(id: "minimum", title: "Fewest points in a cell", help: "Cells with fewer cloud points than this get no spot", kind: .number, defaultValue: 3, range: 1...1000),
            ],
            run: { input in
                guard !input.points.isEmpty else { return FeatureOutput(features: [], message: "Select the cloud points to take spots from first.") }
                let spacing = max(input.values["spacing"] ?? 5, 1e-6)
                let level = max(0, min(100, input.values["level"] ?? 5)) / 100
                let minimum = max(1, Int(input.values["minimum"] ?? 3))
                let x0 = input.points.map(\.x).min()!, y0 = input.points.map(\.y).min()!
                var cells: [Int64: [Double]] = [:]
                for p in input.points {
                    let ix = Int64(((p.x - x0) / spacing).rounded(.down)), iy = Int64(((p.y - y0) / spacing).rounded(.down))
                    cells[iy << 32 | ix, default: []].append(p.z)
                }
                guard cells.count <= 200_000 else { return FeatureOutput(features: [], message: "That grid would have \(cells.count) points: use a larger spacing.") }
                var spots: [ExtractedFeature] = []
                for (key, zs) in cells.sorted(by: { $0.key < $1.key }) where zs.count >= minimum {
                    let ix = Double(key & 0xFFFF_FFFF), iy = Double(key >> 32)
                    let sorted = zs.sorted()
                    let z = sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * level).rounded()))]
                    spots.append(.point(Point3D(x: x0 + (ix + 0.5) * spacing, y: y0 + (iy + 0.5) * spacing, z: z), description: "SPOT"))
                }
                guard !spots.isEmpty else { return FeatureOutput(features: [], message: "No cell holds \(minimum) points: use a larger spacing.") }
                return FeatureOutput(features: spots, message: "\(spots.count) spot elevation\(spots.count == 1 ? "" : "s") on a \(f(spacing)) grid from \(input.points.count) cloud points.")
            }),
    ]

    // MARK: Helpers

    /// The convex outline of points lying on a plane, in order around it.
    static func planarHull(_ pts: [Point3D], plane: FittedPlane) -> [Point3D] {
        guard pts.count >= 3 else { return [] }
        let (e1, e2) = PointCloudExtraction.basis(perpendicularTo: plane.normal)
        let o = pts[0]
        let flat = pts.enumerated().map { (i, p) -> (Double, Double, Int) in let v = p - o; return (v.dot(e1), v.dot(e2), i) }.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        func cross(_ a: (Double, Double, Int), _ b: (Double, Double, Int), _ c: (Double, Double, Int)) -> Double { (b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0) }
        var lower: [(Double, Double, Int)] = [], upper: [(Double, Double, Int)] = []
        for p in flat { while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }; lower.append(p) }
        for p in flat.reversed() { while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }; upper.append(p) }
        let hull = lower.dropLast() + upper.dropLast()
        return hull.map { pts[$0.2] }
    }

    /// The area of a planar outline in 3D.
    static func hullArea(_ pts: [Point3D]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var sum = Vector3D(dx: 0, dy: 0, dz: 0)
        for i in 1..<(pts.count - 1) {
            let c = (pts[i] - pts[0]).cross(pts[i + 1] - pts[0])
            sum = Vector3D(dx: sum.dx + c.dx, dy: sum.dy + c.dy, dz: sum.dz + c.dz)
        }
        return sum.length / 2
    }
}
