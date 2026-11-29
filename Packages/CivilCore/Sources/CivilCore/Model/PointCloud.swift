import Foundation

/// How a point cloud is coloured and drawn (Civil 3D's point cloud style:
/// scan colour, intensity, elevation, classification, single colour).
public struct PointCloudStyle: Codable, Hashable, Sendable {
    public enum ColorMode: String, Codable, CaseIterable, Sendable {
        case scan = "Scan Color"
        case intensity = "Intensity"
        case elevation = "Elevation"
        case classification = "Classification"
        case single = "Single Color"
    }

    public var colorMode: ColorMode
    /// ACI colour for `.single`.
    public var singleColor: Int
    /// On-screen point size in pixels.
    public var pointSize: Double
    /// Elevation ramp range (nil = the cloud's own Z range).
    public var elevationMin: Double?
    public var elevationMax: Double?
    /// Intensity stretch (nil = measured from the data).
    public var intensityMin: Double?
    public var intensityMax: Double?
    /// Eye-Dome Lighting relief shading in 3D.
    public var eyeDomeLighting: Bool
    /// Fraction of the point budget this cloud may use (Civil 3D's density).
    public var density: Double
    /// ACI colour per ASPRS classification code; missing codes use `PointCloudStyle.defaultClassificationColors`.
    public var classificationColors: [Int: Int]
    /// Classification codes hidden from display.
    public var hiddenClasses: Set<Int>

    public init(colorMode: ColorMode = .scan, singleColor: Int = 7, pointSize: Double = 2, elevationMin: Double? = nil, elevationMax: Double? = nil, intensityMin: Double? = nil, intensityMax: Double? = nil, eyeDomeLighting: Bool = true, density: Double = 1, classificationColors: [Int: Int] = [:], hiddenClasses: Set<Int> = []) {
        self.colorMode = colorMode; self.singleColor = singleColor; self.pointSize = pointSize
        self.elevationMin = elevationMin; self.elevationMax = elevationMax
        self.intensityMin = intensityMin; self.intensityMax = intensityMax
        self.eyeDomeLighting = eyeDomeLighting; self.density = density
        self.classificationColors = classificationColors; self.hiddenClasses = hiddenClasses
    }

    /// ASPRS LAS classification codes with Civil 3D-like colours (ACI).
    public static let defaultClassificationColors: [Int: Int] = [
        0: 8, 1: 9, 2: 32, 3: 94, 4: 3, 5: 92, 6: 1, 7: 6, 8: 8, 9: 5, 10: 2, 11: 8, 12: 8, 13: 40, 14: 140, 15: 142, 16: 150, 17: 2, 18: 6,
    ]
    public static let classificationNames: [Int: String] = [
        0: "Created, never classified", 1: "Unclassified", 2: "Ground", 3: "Low vegetation", 4: "Medium vegetation", 5: "High vegetation", 6: "Building", 7: "Low point (noise)", 8: "Reserved", 9: "Water", 10: "Rail", 11: "Road surface", 12: "Reserved", 13: "Wire – guard", 14: "Wire – conductor", 15: "Transmission tower", 16: "Wire-structure connector", 17: "Bridge deck", 18: "High noise",
    ]

    public func color(forClass c: Int) -> Int { classificationColors[c] ?? PointCloudStyle.defaultClassificationColors[c] ?? 7 }

    /// ASPRS code for ground.
    public static let groundClass = 2

    /// Which classes the cloud shows: everything, ground only (class 2), the
    /// rest (everything but class 2), or a custom set from the style sheet.
    public enum ClassFilter: String, CaseIterable, Sendable {
        case all = "All points", ground = "Ground only", nonGround = "Non-ground only", custom = "Custom"
    }

    public var classFilter: ClassFilter {
        if hiddenClasses.isEmpty { return .all }
        if hiddenClasses == [PointCloudStyle.groundClass] { return .nonGround }
        if hiddenClasses == PointCloudStyle.allButGround { return .ground }
        return .custom
    }

    static let allButGround: Set<Int> = Set((0..<256).filter { $0 != PointCloudStyle.groundClass })

    /// Hidden classes for a filter (`.custom` keeps the current set).
    public mutating func setClassFilter(_ f: ClassFilter) {
        switch f {
        case .all: hiddenClasses = []
        case .ground: hiddenClasses = PointCloudStyle.allButGround
        case .nonGround: hiddenClasses = [PointCloudStyle.groundClass]
        case .custom: break
        }
    }

    public func shows(class c: Int) -> Bool { !hiddenClasses.contains(c) }
}

/// A manual classification: every point inside the plan polygon (and the
/// elevation range) takes `toClass` (ReCap's "classify selection"). Regions
/// are applied on top of the file's classes when the cloud is drawn, sampled,
/// sectioned or exported, so the file is not rewritten; later regions win
/// where regions overlap.
public struct PointCloudClassRegion: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Drawing-space polygon.
    public var vertices: [Point2D]
    /// Optional elevation limits (drawing units).
    public var minZ: Double?
    public var maxZ: Double?
    /// Only points of this class are reclassified; nil = every point in the region.
    public var fromClass: Int?
    /// The class assigned.
    public var toClass: Int
    public var isEnabled: Bool
    /// A selected piece of the cloud (plan prism or 3D view pyramid) in place
    /// of the polygon and elevation range.
    public var volume: PointCloudVolume?

    public init(id: UUID = UUID(), name: String = "", vertices: [Point2D], minZ: Double? = nil, maxZ: Double? = nil, fromClass: Int? = nil, toClass: Int, isEnabled: Bool = true, volume: PointCloudVolume? = nil) {
        self.id = id
        self.name = name.isEmpty ? (PointCloudStyle.classificationNames[toClass] ?? "Class \(toClass)") : name
        self.vertices = vertices; self.minZ = minZ; self.maxZ = maxZ
        self.fromClass = fromClass; self.toClass = toClass; self.isEnabled = isEnabled
        self.volume = volume
    }

    public var bounds: Bounds2D? { volume?.bounds ?? Bounds2D(points: vertices) }

    /// The region moved with its cloud (see `PointCloudCrop.moved`).
    public func moved(by t: Transform3D) -> PointCloudClassRegion {
        var c = self
        c.volume = volume?.moved(by: t)
        let about = Point3D(x: vertices.first?.x ?? 0, y: vertices.first?.y ?? 0, z: minZ ?? maxZ ?? 0)
        let plan = t.planPart(about: about)
        c.vertices = vertices.map { plan.apply($0) }
        let rise = t.apply(about).z - about.z
        c.minZ = minZ.map { $0 + rise }; c.maxZ = maxZ.map { $0 + rise }
        return c
    }

    /// A region with a shape to apply (a polygon of three or more corners, or a volume).
    public var isUsable: Bool { isEnabled && (volume != nil || vertices.count >= 3) }

    /// Whether the region applies to a drawing-space point of class `c`.
    public func applies(to p: Point3D, class c: Int) -> Bool {
        guard isUsable else { return false }
        if let f = fromClass, f != c { return false }
        if let v = volume { return v.contains(p) }
        if let z = minZ, p.z < z { return false }
        if let z = maxZ, p.z > z { return false }
        return PolygonGeometry.contains(vertices, p.plan)
    }
}

/// A plan-view crop (Civil 3D's POINTCLOUDCROP rectangular/polygonal/circular):
/// only points inside (or, inverted, outside) the polygon are shown.
public struct PointCloudCrop: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Drawing-space polygon.
    public var vertices: [Point2D]
    public var inverted: Bool
    public var isEnabled: Bool
    /// Set on a cloud's copy of one of the drawing's crop boxes (`PointCloud.cropped(by:)`): it is there
    /// for everything that reads the cloud to apply, and is not the cloud's own to edit or keep.
    public var ofDrawing: Bool?
    /// Optional elevation limits (drawing units) for a 3D crop box.
    public var minZ: Double?
    public var maxZ: Double?
    /// A selected piece of the cloud (plan prism or 3D view pyramid) in place
    /// of the polygon: kept (or, inverted, removed) exactly as selected.
    public var volume: PointCloudVolume?
    /// A crop box: its middle, size and turn, for its grips. `volume` is this box (`setBox` keeps the two
    /// the same), so everything that applies a crop applies a box without knowing it is one.
    public private(set) var box: CropBox?

    /// A crop box.
    public init(id: UUID = UUID(), name: String = "Crop Box", box: CropBox, inverted: Bool = false, isEnabled: Bool = true) {
        self.id = id; self.name = name; self.vertices = []; self.inverted = inverted; self.isEnabled = isEnabled
        self.minZ = nil; self.maxZ = nil
        self.box = box; self.volume = box.volume
    }

    /// Gives the crop a new box (a grip was dragged, a number typed).
    public mutating func setBox(_ b: CropBox) { box = b; volume = b.volume }

    public init(id: UUID = UUID(), name: String = "Crop", vertices: [Point2D], inverted: Bool = false, isEnabled: Bool = true, minZ: Double? = nil, maxZ: Double? = nil, volume: PointCloudVolume? = nil) {
        self.id = id; self.name = name; self.vertices = vertices; self.inverted = inverted; self.isEnabled = isEnabled; self.minZ = minZ; self.maxZ = maxZ
        self.volume = volume
    }

    public var bounds: Bounds2D? { volume?.bounds ?? Bounds2D(points: vertices) }

    /// The crop moved with its cloud. A volume goes exactly; a plan polygon goes by the plan part of the
    /// move (it stays a vertical prism), its elevation limits by the rise.
    public func moved(by t: Transform3D) -> PointCloudCrop {
        var c = self
        c.volume = volume?.moved(by: t)
        // A box follows a level move as a box; leaned, it is the same shape still but no longer one with grips.
        if let b = box { if let m = b.moved(by: t) { c.setBox(m) } else { c.box = nil } }
        let about = Point3D(x: vertices.first?.x ?? 0, y: vertices.first?.y ?? 0, z: minZ ?? maxZ ?? 0)
        let plan = t.planPart(about: about)
        c.vertices = vertices.map { plan.apply($0) }
        let rise = t.apply(about).z - about.z
        c.minZ = minZ.map { $0 + rise }; c.maxZ = maxZ.map { $0 + rise }
        return c
    }

    /// A crop with a shape to apply (a polygon of three or more corners, or a volume).
    public var isUsable: Bool { isEnabled && (volume != nil || vertices.count >= 3) }

    /// Whether a drawing-space point is inside the crop's shape (before `inverted`).
    public func shapeContains(_ p: Point3D) -> Bool {
        if let v = volume { return v.contains(p) }
        guard vertices.count >= 3 else { return false }
        if let z = minZ, p.z < z { return false }
        if let z = maxZ, p.z > z { return false }
        return PolygonGeometry.contains(vertices, p.plan)
    }
}

/// A point cloud attached to the drawing (Civil 3D's `AeccDbPointCloud` over a
/// ReCap scan). The points live in a COPC file next to the drawing; the drawing
/// stores where the file is, how it is placed and how it is styled.
public struct PointCloud: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Path of the indexed COPC file (absolute, or relative to the drawing when `isRelative`).
    public var path: String
    public var isRelative: Bool
    /// The file the cloud was indexed from, for information.
    public var sourcePath: String?
    /// Layer the cloud sits on.
    public var layer: String
    /// Placement in drawing space (insertion point, scale, rotation) applied after the unit conversion.
    public var placement: BlockPlacement
    /// How the cloud is set in space before that plan placement: a turn, a tilt and a shift east, north and
    /// up, in drawing units. What registration gives a cloud. Nil for a cloud that stands as its file has it.
    public var attitude: Transform3D?
    /// Linear unit of the file's coordinates; nil = the drawing's unit.
    public var unit: LinearUnit?
    /// Coordinate system name from the file's WKT, for information.
    public var coordinateSystem: String?
    public var pointCount: UInt64
    /// Extents in file coordinates.
    public var minimum: Point3D
    public var maximum: Point3D
    public var style: PointCloudStyle
    public var crops: [PointCloudCrop]
    /// Manual classification regions, applied over the file's classes.
    public var classRegions: [PointCloudClassRegion]
    /// Unloaded clouds keep their record but draw nothing.
    public var isUnloaded: Bool
    public var description: String
    /// Draw order among the drawing's underlays (PDF sheets, point clouds,
    /// external references): lower values draw first, so a higher value is
    /// nearer the front. Drawing entities always draw over the underlays.
    public var drawOrder: Int

    public init(id: UUID = UUID(), name: String, path: String, isRelative: Bool = false, sourcePath: String? = nil, layer: String = "0", placement: BlockPlacement = BlockPlacement(position: .zero), unit: LinearUnit? = nil, coordinateSystem: String? = nil, pointCount: UInt64 = 0, minimum: Point3D = Point3D(x: 0, y: 0, z: 0), maximum: Point3D = Point3D(x: 0, y: 0, z: 0), style: PointCloudStyle = PointCloudStyle(), crops: [PointCloudCrop] = [], classRegions: [PointCloudClassRegion] = [], isUnloaded: Bool = false, description: String = "", drawOrder: Int = 0) {
        self.id = id; self.name = name; self.path = path; self.isRelative = isRelative; self.sourcePath = sourcePath
        self.layer = layer; self.placement = placement; self.unit = unit; self.coordinateSystem = coordinateSystem
        self.pointCount = pointCount; self.minimum = minimum; self.maximum = maximum
        self.style = style; self.crops = crops; self.classRegions = classRegions; self.isUnloaded = isUnloaded; self.description = description
        self.drawOrder = drawOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, isRelative, sourcePath, layer, placement, attitude, unit, coordinateSystem, pointCount, minimum, maximum, style, crops, classRegions, isUnloaded, description, drawOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        isRelative = try c.decodeIfPresent(Bool.self, forKey: .isRelative) ?? false
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        layer = try c.decodeIfPresent(String.self, forKey: .layer) ?? "0"
        placement = try c.decodeIfPresent(BlockPlacement.self, forKey: .placement) ?? BlockPlacement(position: .zero)
        attitude = try c.decodeIfPresent(Transform3D.self, forKey: .attitude)
        unit = try c.decodeIfPresent(LinearUnit.self, forKey: .unit)
        coordinateSystem = try c.decodeIfPresent(String.self, forKey: .coordinateSystem)
        pointCount = try c.decodeIfPresent(UInt64.self, forKey: .pointCount) ?? 0
        minimum = try c.decodeIfPresent(Point3D.self, forKey: .minimum) ?? Point3D(x: 0, y: 0, z: 0)
        maximum = try c.decodeIfPresent(Point3D.self, forKey: .maximum) ?? Point3D(x: 0, y: 0, z: 0)
        style = try c.decodeIfPresent(PointCloudStyle.self, forKey: .style) ?? PointCloudStyle()
        crops = try c.decodeIfPresent([PointCloudCrop].self, forKey: .crops) ?? []
        classRegions = try c.decodeIfPresent([PointCloudClassRegion].self, forKey: .classRegions) ?? []
        isUnloaded = try c.decodeIfPresent(Bool.self, forKey: .isUnloaded) ?? false
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        drawOrder = try c.decodeIfPresent(Int.self, forKey: .drawOrder) ?? 0
    }

    /// The COPC file, given the drawing's URL (for relative paths).
    public func fileURL(hostURL: URL?) -> URL? {
        if !isRelative, path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        guard let host = hostURL else { return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil }
        return URL(fileURLWithPath: path, relativeTo: host.deletingLastPathComponent()).standardizedFileURL
    }

    /// File unit → drawing unit factor.
    public func unitScale(drawingUnit: LinearUnit) -> Double {
        guard let u = unit, u != drawingUnit else { return 1 }
        return u.metersPerUnit / drawingUnit.metersPerUnit
    }

    /// File space → drawing space (plan).
    public func transform(drawingUnit: LinearUnit) -> Transform2D {
        Transform2D.scaling(unitScale(drawingUnit: drawingUnit), about: .zero).concatenated(placement.transform(basePoint: .zero))
    }

    /// Drawing-space point of a file-space point: into drawing units, set in space (`attitude`), then
    /// placed in plan.
    public func toDrawing(_ p: Point3D, drawingUnit: LinearUnit) -> Point3D {
        let s = unitScale(drawingUnit: drawingUnit)
        var q = Point3D(x: p.x * s, y: p.y * s, z: p.z * s)
        if let a = attitude { q = a.apply(q) }
        let xy = placement.transform(basePoint: .zero).apply(q.plan)
        return Point3D(x: xy.x, y: xy.y, z: q.z)
    }

    /// File-space point of a drawing-space point.
    public func toFile(_ p: Point3D, drawingUnit: LinearUnit) -> Point3D {
        let s = unitScale(drawingUnit: drawingUnit)
        let xy = (placement.transform(basePoint: .zero).inverted ?? Transform2D.identity).apply(Point2D(x: p.x, y: p.y))
        var q = Point3D(x: xy.x, y: xy.y, z: p.z)
        if let a = attitude, let back = a.inverse { q = back.apply(q) }
        return Point3D(x: q.x / s, y: q.y / s, z: q.z / s)
    }

    /// Whether the cloud's own up is the drawing's up: true unless registration has tilted it. What works
    /// on the file's own columns of points (a grid of lowest points, say) is only right for such a cloud.
    public var isLevel: Bool { attitude?.isLevel ?? true }

    /// The eight corners of the file's extent box, in drawing space.
    public func corners(drawingUnit: LinearUnit) -> [Point3D] {
        var out: [Point3D] = []
        for z in [minimum.z, maximum.z] { for y in [minimum.y, maximum.y] { for x in [minimum.x, maximum.x] { out.append(toDrawing(Point3D(x: x, y: y, z: z), drawingUnit: drawingUnit)) } } }
        return out
    }

    /// Plan extents in drawing space.
    public func bounds(drawingUnit: LinearUnit) -> Bounds2D? {
        Bounds2D(points: corners(drawingUnit: drawingUnit).map(\.plan))
    }

    /// Elevation range in drawing units.
    public func elevationRange(drawingUnit: LinearUnit) -> ClosedRange<Double> {
        let z = corners(drawingUnit: drawingUnit).map(\.z)
        let lo = z.min() ?? 0
        return lo...Swift.max(lo, z.max() ?? lo)
    }

    /// The box of file space that holds everything of the cloud over a window of the drawing: what a query
    /// by plan position reads. For a level cloud that is the window's own corners carried into the file,
    /// at any elevation; a tilted cloud's columns lean, so the box is that of the window's corners at the
    /// top and the bottom of the cloud.
    public func fileBox(over window: Bounds2D, drawingUnit: LinearUnit) -> (lo: Point3D, hi: Point3D) {
        let plan = [Point2D(x: window.minX, y: window.minY), Point2D(x: window.maxX, y: window.minY), Point2D(x: window.maxX, y: window.maxY), Point2D(x: window.minX, y: window.maxY)]
        if isLevel {
            let f = plan.map { toFile(Point3D(x: $0.x, y: $0.y, z: 0), drawingUnit: drawingUnit) }
            return (Point3D(x: f.map(\.x).min()!, y: f.map(\.y).min()!, z: -.infinity), Point3D(x: f.map(\.x).max()!, y: f.map(\.y).max()!, z: .infinity))
        }
        let z = elevationRange(drawingUnit: drawingUnit)
        let pad = Swift.max((z.upperBound - z.lowerBound) * 0.01, 1e-6)
        var f: [Point3D] = []
        for q in plan { for e in [z.lowerBound - pad, z.upperBound + pad] { f.append(toFile(Point3D(x: q.x, y: q.y, z: e), drawingUnit: drawingUnit)) } }
        return (Point3D(x: f.map(\.x).min()!, y: f.map(\.y).min()!, z: f.map(\.z).min()!), Point3D(x: f.map(\.x).max()!, y: f.map(\.y).max()!, z: f.map(\.z).max()!))
    }

    /// The linear part of file space to drawing space, as the images of the file's three axes (for a
    /// renderer that places points by their offsets within a node).
    public func axes(drawingUnit: LinearUnit) -> (x: Point3D, y: Point3D, z: Point3D) {
        let o = toDrawing(Point3D(x: 0, y: 0, z: 0), drawingUnit: drawingUnit)
        func d(_ p: Point3D) -> Point3D { let q = toDrawing(p, drawingUnit: drawingUnit); return Point3D(x: q.x - o.x, y: q.y - o.y, z: q.z - o.z) }
        return (d(Point3D(x: 1, y: 0, z: 0)), d(Point3D(x: 0, y: 1, z: 0)), d(Point3D(x: 0, y: 0, z: 1)))
    }

    /// Stand-ins a short-lived build put on clouds for the drawing's crop boxes: never a cloud's own.
    public static let formerStandIns: Set<UUID> = [UUID(uuidString: "C0B0C5E5-0000-4000-8000-000000000001")!, UUID(uuidString: "C0B0C5E5-0000-4000-8000-000000000002")!]

    /// The cloud's own crops: the pieces selected out of it (points deleted, kept or split off). Its copies
    /// of the drawing's crops are not its own, and neither is a box or a boundary left on it by an older
    /// drawing (`Project.syncCropBoxes` takes those into the drawing).
    public var ownCrops: [PointCloudCrop] { crops.filter { $0.ofDrawing != true && $0.box == nil && $0.volume != nil && !Self.formerStandIns.contains($0.id) } }

    /// The cloud as the drawing's crops leave it: its own crops, and a copy of each of the drawing's that
    /// is switched on. Crops all apply together, so what shows is inside every one that keeps its inside
    /// and outside every inverted one.
    public func cropped(by drawingCrops: [PointCloudCrop]) -> PointCloud {
        var c = self
        c.crops = ownCrops
        for b in drawingCrops where b.isEnabled {
            var copy = b
            copy.ofDrawing = true
            c.crops.append(copy)
        }
        return c
    }

    /// The cloud moved in plan (MOVE, ROTATE, SCALE). Its crops and classification regions are shapes in
    /// the drawing that pick out parts of it, so they go with it.
    public func applying(_ t: Transform2D) -> PointCloud {
        var c = self
        c.placement = placement.applying(t)
        let space = Transform3D(plan: t)
        c.crops = crops.map { $0.moved(by: space) }
        c.classRegions = classRegions.map { $0.moved(by: space) }
        return c
    }

    /// The cloud moved in space (registration): `move` takes where each of its points is in the drawing to
    /// where it should be. The plan placement is kept and the rest goes into `attitude`.
    public func applying(_ move: Transform3D) -> PointCloud {
        var c = self
        // drawing = L(A(q)) with L the plan placement and A the attitude; the new drawing point is M(L(A(q))),
        // so the new attitude is L⁻¹ ∘ M ∘ L ∘ A.
        let plan = Transform3D(plan: placement.transform(basePoint: .zero))
        guard let back = plan.inverse else { return self }
        let a = (attitude ?? .identity).then(plan).then(move).then(back)
        c.attitude = a.isIdentity ? nil : a
        c.crops = crops.map { $0.moved(by: move) }
        c.classRegions = classRegions.map { $0.moved(by: move) }
        return c
    }

    /// The class a drawing-space point shows with: the file's class, then each enabled classification
    /// region in the order it was made. A region limited to one class ("only points that are now
    /// Unclassified") looks at the class the regions before it left, not at the file's: a second region
    /// does not undo the first by going back to what the file said.
    public func classification(of p: Point3D, original: Int) -> Int {
        var c = original
        for r in classRegions where r.applies(to: p, class: c) { c = r.toClass }
        return c
    }

    /// Whether a drawing-space point of file class `original` is shown:
    /// inside the crops and of a class the style does not hide (regions applied).
    public func shows(_ p: Point3D, class original: Int) -> Bool {
        passesCrops(p) && style.shows(class: classification(of: p, original: original))
    }

    public var hasClassRegions: Bool { classRegions.contains(where: \.isUsable) }

    /// True when the drawing-space point passes every enabled crop.
    public func passesCrops(_ p: Point3D) -> Bool {
        for crop in crops where crop.isEnabled && crop.volume != nil {
            if crop.shapeContains(p) == crop.inverted { return false }
        }
        for crop in crops where crop.isEnabled && crop.volume == nil && crop.vertices.count >= 3 {
            let inside = PolygonGeometry.contains(crop.vertices, p.plan)
            if inside == crop.inverted { return false }
            if let z = crop.minZ, p.z < z { return false }
            if let z = crop.maxZ, p.z > z { return false }
        }
        return true
    }
}
