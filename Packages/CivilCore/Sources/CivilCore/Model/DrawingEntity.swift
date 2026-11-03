import Foundation

/// An AutoCAD layer (`AcDbLayerTableRecord`): name, colour (ACI), on/off,
/// frozen, locked, linetype. Civil 3D objects sit on layers too; here layers
/// govern the plain drawing entities and the layer-state commands
/// (LAYOFF, LAYISO, LAYFRZ...).
public struct Layer: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// AutoCAD Color Index 1...255 (7 = white/black "foreground").
    public var color: Int
    public var isOn: Bool
    public var isFrozen: Bool
    public var isLocked: Bool
    public var linetype: String
    public var description: String

    public init(id: UUID = UUID(), name: String, color: Int = 7, isOn: Bool = true, isFrozen: Bool = false, isLocked: Bool = false, linetype: String = "Continuous", description: String = "") {
        self.id = id
        self.name = name
        self.color = color
        self.isOn = isOn
        self.isFrozen = isFrozen
        self.isLocked = isLocked
        self.linetype = linetype
        self.description = description
    }

    /// Layer "0" exists in every drawing and cannot be deleted.
    public static func zero() -> Layer { Layer(name: "0", color: 7) }

    public var isVisible: Bool { isOn && !isFrozen }

    public static let linetypes = ["Continuous", "Dashed", "Hidden", "Center", "Phantom", "Dot"]

    /// Dash pattern in drawing units for a linetype name, nil = continuous.
    public static func dashPattern(_ linetype: String) -> [Double]? {
        switch linetype {
        case "Dashed": return [12, 6]
        case "Hidden": return [6, 3]
        case "Center": return [30, 6, 6, 6]
        case "Phantom": return [30, 6, 6, 6, 6, 6]
        case "Dot": return [0.5, 6]
        default: return nil
        }
    }
}

/// A polyline vertex. `bulge` is tan(θ/4) of the arc to the next vertex
/// (0 = straight, positive = counter-clockwise), exactly as in `AcDbPolyline`.
public struct PolylineVertex: Hashable, Codable, Sendable {
    public var point: Point2D
    public var bulge: Double

    public init(_ point: Point2D, bulge: Double = 0) {
        self.point = point
        self.bulge = bulge
    }
}

/// Geometry of a plain AutoCAD entity. Angles are radians counter-clockwise
/// from +X (east); arcs always run counter-clockwise from `startAngle` to
/// `endAngle`, as `AcDbArc` does.
public enum EntityGeometry: Hashable, Codable, Sendable {
    case line(start: Point2D, end: Point2D)
    case polyline(vertices: [PolylineVertex], closed: Bool)
    case circle(center: Point2D, radius: Double)
    case arc(center: Point2D, radius: Double, startAngle: Double, endAngle: Double)
    case point(Point2D)
    case text(insertion: Point2D, height: Double, rotation: Double, value: String)
    /// Construction line through `point` in both directions.
    case xline(point: Point2D, direction: Vector2D)
    case ray(start: Point2D, direction: Vector2D)
    /// Block reference (`AcDbBlockReference`, INSERT). Its world geometry comes
    /// from `BlockResolver`, so the entity-level helpers below treat it as a
    /// point at the insertion.
    case insert(block: UUID, placement: BlockPlacement, attributes: [AttributeValue])
    /// Attribute definition sitting in model space until BLOCK sweeps it into a
    /// block (ATTDEF). Drawn as its tag.
    case attributeDefinition(AttributeDefinition)
}

extension EntityGeometry {
    public var isInsert: Bool { if case .insert = self { return true } else { return false } }
    public var isAttributeDefinition: Bool { if case .attributeDefinition = self { return true } else { return false } }
    /// Block id of an insert.
    public var blockID: UUID? { if case .insert(let b, _, _) = self { return b } else { return nil } }
    public var placement: BlockPlacement? { if case .insert(_, let p, _) = self { return p } else { return nil } }
}

/// A plain AutoCAD entity in model space (`AcDbLine`, `AcDbPolyline`,
/// `AcDbCircle`, `AcDbArc`, `AcDbPoint`, `AcDbText`, `AcDbXline`, `AcDbRay`).
public struct DrawingEntity: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var layer: String
    /// Explicit ACI colour; nil means ByLayer, 0 means ByBlock.
    public var color: Int?
    /// Explicit linetype; nil means ByLayer, "ByBlock" follows the insert.
    public var linetype: String?
    /// Z of the entity's plane (AutoCAD elevation).
    public var elevation: Double
    public var geometry: EntityGeometry

    public init(id: UUID = UUID(), layer: String = "0", color: Int? = nil, linetype: String? = nil, elevation: Double = 0, geometry: EntityGeometry) {
        self.id = id
        self.layer = layer
        self.color = color
        self.linetype = linetype
        self.elevation = elevation
        self.geometry = geometry
    }

    /// AutoCAD entity name as LIST prints it.
    public var typeName: String {
        switch geometry {
        case .line: return "LINE"
        case .polyline: return "LWPOLYLINE"
        case .circle: return "CIRCLE"
        case .arc: return "ARC"
        case .point: return "POINT"
        case .text: return "TEXT"
        case .xline: return "XLINE"
        case .ray: return "RAY"
        case .insert: return "INSERT"
        case .attributeDefinition: return "ATTDEF"
        }
    }

    public static let byBlockColor = 0
    public static let byBlockLinetype = "ByBlock"
    public var isByBlockColor: Bool { color == DrawingEntity.byBlockColor }
    public var isByBlockLinetype: Bool { linetype?.caseInsensitiveCompare(DrawingEntity.byBlockLinetype) == .orderedSame }

    public var isClosed: Bool {
        switch geometry {
        case .circle: return true
        case .polyline(_, let c): return c
        default: return false
        }
    }

    /// Curve segments of the entity in its direction of travel. Points, text,
    /// xlines and rays have none (`extendedSegments` covers the infinite ones).
    public var segments: [CurveSegment] {
        switch geometry {
        case .line(let a, let b):
            return [.line(a, b)]
        case .polyline(let v, let closed):
            return CurveSegment.segments(of: v, closed: closed)
        case .circle(let c, let r):
            return [.arc(ArcGeometry(center: c, radius: r, startAngle: 0, endAngle: 2 * .pi), reversed: false)]
        case .arc(let c, let r, let a0, let a1):
            return [.arc(ArcGeometry(center: c, radius: r, startAngle: a0, endAngle: a1), reversed: false)]
        default:
            return []
        }
    }

    /// Segments usable as cutting/boundary edges: xlines and rays become very
    /// long lines.
    public var cuttingSegments: [CurveSegment] {
        switch geometry {
        case .xline(let p, let d):
            let u = d.normalized * 1e7
            return [.line(p + u * -1, p + u)]
        case .ray(let p, let d):
            return [.line(p, p + d.normalized * 1e7)]
        default:
            return segments
        }
    }

    public var length: Double { segments.reduce(0) { $0 + $1.length } }

    /// Enclosed area for closed polylines and circles (AREA command).
    public var area: Double {
        switch geometry {
        case .circle(_, let r): return .pi * r * r
        case .polyline(let v, _):
            guard v.count >= 3 else { return 0 }
            // Shoelace on the vertices plus the circular segment areas of bulges.
            var a = PolygonGeometry.signedArea(v.map(\.point))
            for s in CurveSegment.segments(of: v, closed: true) {
                if case .arc(let g, let reversed) = s {
                    let θ = g.sweep
                    let seg = g.radius * g.radius / 2 * (θ - sin(θ))
                    a += reversed ? -seg : seg
                }
            }
            return abs(a)
        default: return 0
        }
    }

    public var bounds: Bounds2D? {
        switch geometry {
        case .point(let p): return Bounds2D(points: [p])
        case .text(let p, let h, let rot, let value):
            let w = Double(value.count) * h * 0.7
            let d = Vector2D(dx: cos(rot), dy: sin(rot))
            let n = d.leftNormal
            return Bounds2D(points: [p, p + d * w, p + n * h, p + d * w + n * h])
        case .xline(let p, _), .ray(let p, _):
            return Bounds2D(points: [p])
        case .insert(_, let pl, _):
            return Bounds2D(points: [pl.position])
        case .attributeDefinition(let a):
            return DrawingEntity(geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: a.tag)).bounds
        default:
            var b: Bounds2D? = nil
            for s in segments { b = Bounds2D.union(b, s.bounds) }
            return b
        }
    }

    public var startPoint: Point2D? { segments.first?.start }
    public var endPoint: Point2D? { segments.last?.end }

    /// Characteristic points for object snaps and grips.
    public var endpoints: [Point2D] {
        switch geometry {
        case .line(let a, let b): return [a, b]
        case .polyline(let v, _): return v.map(\.point)
        case .arc(let c, let r, let a0, let a1):
            return [Point2D(x: c.x + r * cos(a0), y: c.y + r * sin(a0)), Point2D(x: c.x + r * cos(a1), y: c.y + r * sin(a1))]
        case .point(let p), .text(let p, _, _, _), .xline(let p, _), .ray(let p, _): return [p]
        case .insert(_, let pl, _): return [pl.position]
        case .attributeDefinition(let a): return [a.insertion]
        case .circle: return []
        }
    }

    public var midpoints: [Point2D] { segments.map { $0.point(at: 0.5) } }

    public var centers: [Point2D] {
        switch geometry {
        case .circle(let c, _), .arc(let c, _, _, _): return [c]
        case .polyline:
            return segments.compactMap { if case .arc(let g, _) = $0 { return g.center } else { return nil } }
        default: return []
        }
    }

    public var quadrants: [Point2D] {
        guard case .circle(let c, let r) = geometry else { return [] }
        return [Point2D(x: c.x + r, y: c.y), Point2D(x: c.x, y: c.y + r), Point2D(x: c.x - r, y: c.y), Point2D(x: c.x, y: c.y - r)]
    }

    /// Nearest point on the entity to `p` and its distance.
    public func closestPoint(to p: Point2D) -> (point: Point2D, distance: Double)? {
        switch geometry {
        case .point(let q), .text(let q, _, _, _):
            return (q, q.distance(to: p))
        case .insert(_, let pl, _):
            return (pl.position, pl.position.distance(to: p))
        case .attributeDefinition(let a):
            return (a.insertion, a.insertion.distance(to: p))
        case .xline, .ray:
            guard let s = cuttingSegments.first else { return nil }
            let q = s.point(at: s.closestParameter(to: p))
            return (q, q.distance(to: p))
        default:
            var best: (Point2D, Double)? = nil
            for s in segments {
                let q = s.point(at: s.closestParameter(to: p))
                let d = q.distance(to: p)
                if best == nil || d < best!.1 { best = (q, d) }
            }
            return best
        }
    }

    public func distance(to p: Point2D) -> Double { closestPoint(to: p)?.distance ?? .infinity }

    /// Points where a line from `from` meets the entity at a right angle.
    public func perpendicularPoints(from p: Point2D) -> [Point2D] {
        var out: [Point2D] = []
        for s in cuttingSegments {
            switch s {
            case .line(let a, let b):
                let ab = b - a
                let l2 = ab.dot(ab)
                guard l2 > 1e-18 else { continue }
                let t = (p - a).dot(ab) / l2
                if t >= -1e-9, t <= 1 + 1e-9 { out.append(a + ab * t) }
            case .arc(let g, _):
                let d = p - g.center
                guard d.length > 1e-9 else { continue }
                for sign in [1.0, -1.0] {
                    let q = g.center + d.normalized * (g.radius * sign)
                    if g.contains(angle: (q - g.center).angle) { out.append(q) }
                }
            }
        }
        return out
    }

    /// Tangent points from an external point to circles and arcs.
    public func tangentPoints(from p: Point2D) -> [Point2D] {
        var out: [Point2D] = []
        for s in segments {
            guard case .arc(let g, _) = s else { continue }
            let d = p.distance(to: g.center)
            guard d > g.radius + 1e-9 else { continue }
            let base = (p - g.center).angle
            let off = acos(g.radius / d)
            for a in [base + off, base - off] where g.contains(angle: a) {
                out.append(Point2D(x: g.center.x + g.radius * cos(a), y: g.center.y + g.radius * sin(a)))
            }
        }
        return out
    }

    /// Dense polyline approximation (for drawing and 3D).
    public func polylinePoints(chordTolerance: Double = 0.05) -> [Point2D] {
        var pts: [Point2D] = []
        for s in segments {
            let p = s.polyline(chordTolerance: chordTolerance)
            if pts.isEmpty { pts.append(contentsOf: p) } else { pts.append(contentsOf: p.dropFirst()) }
        }
        return pts
    }
}

/// A circular arc running counter-clockwise from `startAngle` to `endAngle`.
public struct ArcGeometry: Hashable, Sendable {
    public var center: Point2D
    public var radius: Double
    public var startAngle: Double
    public var endAngle: Double

    public init(center: Point2D, radius: Double, startAngle: Double, endAngle: Double) {
        self.center = center
        self.radius = radius
        self.startAngle = startAngle
        self.endAngle = endAngle
    }

    /// Counter-clockwise sweep in (0, 2π].
    public var sweep: Double {
        var d = endAngle - startAngle
        while d <= 1e-12 { d += 2 * .pi }
        while d > 2 * .pi + 1e-9 { d -= 2 * .pi }
        return d
    }

    public var isFullCircle: Bool { abs(sweep - 2 * .pi) < 1e-9 }
    public var length: Double { radius * sweep }
    public var startPoint: Point2D { point(atAngle: startAngle) }
    public var endPoint: Point2D { point(atAngle: endAngle) }

    public func point(atAngle a: Double) -> Point2D { Point2D(x: center.x + radius * cos(a), y: center.y + radius * sin(a)) }

    /// Whether `angle` lies on the arc.
    public func contains(angle: Double, tolerance: Double = 1e-9) -> Bool {
        if isFullCircle { return true }
        return parameter(ofAngle: angle) <= 1 + tolerance / max(sweep, 1e-9)
    }

    /// Parameter in [0, 1) along the counter-clockwise sweep for an angle.
    public func parameter(ofAngle a: Double) -> Double {
        var d = a - startAngle
        while d < 0 { d += 2 * .pi }
        while d >= 2 * .pi { d -= 2 * .pi }
        return d / sweep
    }

    public var bounds: Bounds2D {
        var pts = [startPoint, endPoint]
        for q in stride(from: -2 * Double.pi, through: 4 * .pi, by: .pi / 2) where contains(angle: q) {
            pts.append(point(atAngle: q))
        }
        return Bounds2D(points: pts)!
    }
}

/// A line or arc piece of an entity, oriented in the entity's direction of
/// travel. `reversed` arcs are traversed clockwise (from `endAngle` back to
/// `startAngle`).
public enum CurveSegment: Hashable, Sendable {
    case line(Point2D, Point2D)
    case arc(ArcGeometry, reversed: Bool)

    public var start: Point2D {
        switch self {
        case .line(let a, _): return a
        case .arc(let g, let r): return r ? g.endPoint : g.startPoint
        }
    }

    public var end: Point2D {
        switch self {
        case .line(_, let b): return b
        case .arc(let g, let r): return r ? g.startPoint : g.endPoint
        }
    }

    public var length: Double {
        switch self {
        case .line(let a, let b): return a.distance(to: b)
        case .arc(let g, _): return g.length
        }
    }

    public var bounds: Bounds2D {
        switch self {
        case .line(let a, let b): return Bounds2D(points: [a, b])!
        case .arc(let g, _): return g.bounds
        }
    }

    /// Angle on the arc for a parameter along the direction of travel.
    func angle(at t: Double, _ g: ArcGeometry, reversed: Bool) -> Double {
        reversed ? g.endAngle - g.sweep * t : g.startAngle + g.sweep * t
    }

    public func point(at t: Double) -> Point2D {
        switch self {
        case .line(let a, let b): return a.interpolated(to: b, t: t)
        case .arc(let g, let r): return g.point(atAngle: angle(at: t, g, reversed: r))
        }
    }

    /// Unit tangent in the direction of travel.
    public func tangent(at t: Double) -> Vector2D {
        switch self {
        case .line(let a, let b): return (b - a).normalized
        case .arc(let g, let r):
            let a = angle(at: t, g, reversed: r)
            let ccw = Vector2D(dx: -sin(a), dy: cos(a))
            return r ? ccw * -1 : ccw
        }
    }

    /// Parameter of the nearest point; may fall outside [0, 1] when `clamp`
    /// is false (the extended line or full circle).
    public func closestParameter(to p: Point2D, clamp: Bool = true) -> Double {
        switch self {
        case .line(let a, let b):
            let ab = b - a
            let l2 = ab.dot(ab)
            guard l2 > 1e-18 else { return 0 }
            let t = (p - a).dot(ab) / l2
            return clamp ? max(0, min(1, t)) : t
        case .arc(let g, let r):
            let v = p - g.center
            guard v.length > 1e-12 else { return 0 }
            let a = v.angle
            var t = g.parameter(ofAngle: a)
            if r { t = 1 - t }
            if clamp {
                // Outside the sweep: nearest endpoint.
                if t > 1 { return g.point(atAngle: a).distance(to: start) < g.point(atAngle: a).distance(to: end) ? 0 : 1 }
                return t
            }
            // Unclamped: express the "gap" side as a parameter beyond 1 or below 0.
            if t > 1 {
                let over = t - 1
                let under = (1 / max(g.sweep, 1e-9)) * 2 * .pi - t  // distance to 0 going around
                return over < under ? t : -under
            }
            return t
        }
    }

    public func distance(to p: Point2D) -> Double { point(at: closestParameter(to: p)).distance(to: p) }

    /// The sub-segment between two parameters in [0, 1].
    public func sub(from t0: Double, to t1: Double) -> CurveSegment? {
        guard t1 - t0 > 1e-12 else { return nil }
        switch self {
        case .line(let a, let b):
            return .line(a.interpolated(to: b, t: t0), a.interpolated(to: b, t: t1))
        case .arc(let g, let r):
            let a0 = angle(at: t0, g, reversed: r), a1 = angle(at: t1, g, reversed: r)
            if r { return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: a1, endAngle: a0), reversed: true) }
            return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: a0, endAngle: a1), reversed: false)
        }
    }

    public var reversedSegment: CurveSegment {
        switch self {
        case .line(let a, let b): return .line(b, a)
        case .arc(let g, let r): return .arc(g, reversed: !r)
        }
    }

    /// Bulge value for a polyline vertex starting this segment.
    public var bulge: Double {
        guard case .arc(let g, let r) = self else { return 0 }
        let b = tan(g.sweep / 4)
        return r ? -b : b
    }

    public func polyline(chordTolerance: Double = 0.05) -> [Point2D] {
        switch self {
        case .line(let a, let b): return [a, b]
        case .arc(let g, _):
            let maxStep = 2 * acos(max(0, min(1, 1 - chordTolerance / max(g.radius, chordTolerance))))
            let n = max(2, min(720, Int(ceil(g.sweep / max(maxStep, 0.02)))))
            return (0...n).map { point(at: Double($0) / Double(n)) }
        }
    }

    /// Segments of a polyline (bulges become arcs).
    public static func segments(of v: [PolylineVertex], closed: Bool) -> [CurveSegment] {
        guard v.count >= 2 else { return [] }
        var out: [CurveSegment] = []
        let n = closed ? v.count : v.count - 1
        for i in 0..<n {
            let a = v[i], b = v[(i + 1) % v.count]
            if a.point.distance(to: b.point) < 1e-12 { continue }
            out.append(segment(from: a.point, to: b.point, bulge: a.bulge))
        }
        return out
    }

    /// The segment from `a` to `b` with the given bulge.
    public static func segment(from a: Point2D, to b: Point2D, bulge: Double) -> CurveSegment {
        guard abs(bulge) > 1e-12 else { return .line(a, b) }
        let chord = a.distance(to: b)
        let s = abs(bulge) * chord / 2  // sagitta
        let r = ((chord / 2) * (chord / 2) + s * s) / (2 * s)
        let mid = a.interpolated(to: b, t: 0.5)
        let n = (b - a).normalized.leftNormal
        // CCW (positive bulge): centre to the left of the chord direction.
        let center = mid + n * ((bulge > 0 ? 1 : -1) * (r - s))
        let aa = (a - center).angle, ab = (b - center).angle
        if bulge > 0 { return .arc(ArcGeometry(center: center, radius: r, startAngle: aa, endAngle: ab), reversed: false) }
        return .arc(ArcGeometry(center: center, radius: r, startAngle: ab, endAngle: aa), reversed: true)
    }

    /// Rebuilds a polyline from a connected chain of segments.
    public static func polylineVertices(_ chain: [CurveSegment]) -> (vertices: [PolylineVertex], closed: Bool) {
        guard let first = chain.first else { return ([], false) }
        var v: [PolylineVertex] = []
        for s in chain { v.append(PolylineVertex(s.start, bulge: s.bulge)) }
        let closed = chain.count >= 2 && chain.last!.end.distance(to: first.start) < 1e-6
        if !closed { v.append(PolylineVertex(chain.last!.end)) }
        return (v, closed)
    }

    /// Turns a chain back into the simplest entity: line, arc, circle or polyline.
    public static func entity(from chain: [CurveSegment], like template: DrawingEntity) -> DrawingEntity? {
        guard !chain.isEmpty else { return nil }
        var e = template
        e.id = UUID()
        if chain.count == 1 {
            switch chain[0] {
            case .line(let a, let b):
                e.geometry = .line(start: a, end: b)
            case .arc(let g, _):
                if g.isFullCircle { e.geometry = .circle(center: g.center, radius: g.radius) }
                else { e.geometry = .arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle) }
            }
            return e
        }
        let (v, closed) = polylineVertices(chain)
        e.geometry = .polyline(vertices: v, closed: closed)
        return e
    }
}

/// The AutoCAD Color Index palette as sRGB.
public enum ACIPalette {
    public static let names: [Int: String] = [1: "Red", 2: "Yellow", 3: "Green", 4: "Cyan", 5: "Blue", 6: "Magenta", 7: "White", 8: "Gray", 9: "Light Gray"]

    public static func rgb(_ index: Int) -> (r: Double, g: Double, b: Double) {
        switch index {
        case 1: return (1, 0, 0)
        case 2: return (1, 1, 0)
        case 3: return (0, 1, 0)
        case 4: return (0, 1, 1)
        case 5: return (0, 0, 1)
        case 6: return (1, 0, 1)
        case 7: return (1, 1, 1)
        case 8: return (0.5, 0.5, 0.5)
        case 9: return (0.75, 0.75, 0.75)
        case 10...249:
            // Hue bands of 10 (24 hues), five brightness levels, full and half saturation.
            let i = index - 10
            let hue = Double(i / 10) * 15
            let level = (i % 10) / 2
            let half = i % 2 == 1
            let value = [1.0, 0.65, 0.5, 0.35, 0.25][level]
            let sat = half ? 0.5 : 1
            return hsv(hue, sat, value)
        case 250...255:
            let g = Double(index - 250) / 5 * 0.7 + 0.2
            return (g, g, g)
        default: return (1, 1, 1)
        }
    }

    static func hsv(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let c = v * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = v - c
        let (r, g, b): (Double, Double, Double)
        switch h {
        case 0..<60: (r, g, b) = (c, x, 0)
        case 60..<120: (r, g, b) = (x, c, 0)
        case 120..<180: (r, g, b) = (0, c, x)
        case 180..<240: (r, g, b) = (0, x, c)
        case 240..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return (r + m, g + m, b + m)
    }
}
