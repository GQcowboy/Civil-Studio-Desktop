import Foundation

/// Affine plan transform (the matrix behind MOVE, ROTATE, SCALE, MIRROR and
/// ALIGN). Column-major: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
public struct Transform2D: Hashable, Sendable {
    public var a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double

    public init(a: Double = 1, b: Double = 0, c: Double = 0, d: Double = 1, tx: Double = 0, ty: Double = 0) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }

    public static let identity = Transform2D()

    public static func translation(_ v: Vector2D) -> Transform2D { Transform2D(tx: v.dx, ty: v.dy) }

    public static func rotation(angle: Double, about p: Point2D) -> Transform2D {
        let cs = cos(angle), sn = sin(angle)
        return Transform2D(a: cs, b: sn, c: -sn, d: cs, tx: p.x - cs * p.x + sn * p.y, ty: p.y - sn * p.x - cs * p.y)
    }

    public static func scaling(_ k: Double, about p: Point2D) -> Transform2D {
        Transform2D(a: k, b: 0, c: 0, d: k, tx: p.x - k * p.x, ty: p.y - k * p.y)
    }

    /// Separate X and Y scales (block inserts); circles and arcs need
    /// `applyExact` under such a transform.
    public static func scaling(x kx: Double, y ky: Double, about p: Point2D) -> Transform2D {
        Transform2D(a: kx, b: 0, c: 0, d: ky, tx: p.x - kx * p.x, ty: p.y - ky * p.y)
    }

    /// Reflection across the line through `p1` and `p2`.
    public static func mirror(_ p1: Point2D, _ p2: Point2D) -> Transform2D {
        let d = (p2 - p1).normalized
        let a = d.dx * d.dx - d.dy * d.dy, b = 2 * d.dx * d.dy
        // x' = a x + b y, y' = b x - a y, about p1.
        let t = Transform2D(a: a, b: b, c: b, d: -a)
        let q = t.apply(p1)
        return Transform2D(a: a, b: b, c: b, d: -a, tx: p1.x - q.x, ty: p1.y - q.y)
    }

    /// ALIGN with two source/destination pairs: translate, rotate and
    /// (optionally) scale so the source points land on the destinations.
    public static func align(_ s1: Point2D, _ s2: Point2D, to d1: Point2D, _ d2: Point2D, scale: Bool) -> Transform2D {
        let sv = s2 - s1, dv = d2 - d1
        let ang = dv.angle - sv.angle
        let k = scale && sv.length > 1e-12 ? dv.length / sv.length : 1
        return Transform2D.translation(Vector2D(dx: -s1.x, dy: -s1.y))
            .concatenated(.rotation(angle: ang, about: .zero))
            .concatenated(.scaling(k, about: .zero))
            .concatenated(.translation(Vector2D(dx: d1.x, dy: d1.y)))
    }

    /// `self` then `next`.
    public func concatenated(_ n: Transform2D) -> Transform2D {
        Transform2D(a: n.a * a + n.c * b, b: n.b * a + n.d * b, c: n.a * c + n.c * d, d: n.b * c + n.d * d,
                    tx: n.a * tx + n.c * ty + n.tx, ty: n.b * tx + n.d * ty + n.ty)
    }

    public func apply(_ p: Point2D) -> Point2D { Point2D(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty) }
    public func apply(_ v: Vector2D) -> Vector2D { Vector2D(dx: a * v.dx + c * v.dy, dy: b * v.dx + d * v.dy) }
    public func apply(_ p: Point3D) -> Point3D { let q = apply(p.plan); return Point3D(x: q.x, y: q.y, z: p.z) }

    public var determinant: Double { a * d - b * c }
    public var isReflection: Bool { determinant < 0 }
    /// Uniform scale factor.
    public var scaleFactor: Double { abs(determinant).squareRoot() }
    /// Rotation applied to directions (undefined for reflections).
    public var rotationAngle: Double { atan2(b, a) }
    /// True for similarity transforms (rotation, uniform scale, reflection,
    /// translation): circles stay circles.
    public var isConformal: Bool {
        abs(a * a + b * b - (c * c + d * d)) < 1e-9 * max(1, a * a + b * b) && abs(a * c + b * d) < 1e-9 * max(1, a * a + b * b)
    }

    public var inverted: Transform2D? {
        let det = determinant
        guard abs(det) > 1e-18 else { return nil }
        let ia = d / det, ib = -b / det, ic = -c / det, id = a / det
        return Transform2D(a: ia, b: ib, c: ic, d: id, tx: -(ia * tx + ic * ty), ty: -(ib * tx + id * ty))
    }

    /// `apply`, but circles and arcs are tessellated first when the transform
    /// is not conformal (a non-uniformly scaled block distorts them).
    public func applyExact(_ e: DrawingEntity) -> DrawingEntity {
        switch e.geometry {
        case .circle, .arc, .polyline:
            if isConformal { return apply(e) }
            var out = e
            let pts = e.polylinePoints(chordTolerance: 0.02)
            guard pts.count >= 2 else { return apply(e) }
            var v = pts.map { PolylineVertex($0) }
            if e.isClosed, v.count > 1, v.first!.point.distance(to: v.last!.point) < 1e-9 { v.removeLast() }
            out.geometry = .polyline(vertices: v, closed: e.isClosed)
            return apply(out)
        default:
            return apply(e)
        }
    }

    public func apply(_ e: DrawingEntity) -> DrawingEntity {
        var out = e
        let k = scaleFactor
        switch e.geometry {
        case .line(let s, let t):
            out.geometry = .line(start: apply(s), end: apply(t))
        case .polyline(let v, let closed):
            out.geometry = .polyline(vertices: v.map { PolylineVertex(apply($0.point), bulge: isReflection ? -$0.bulge : $0.bulge) }, closed: closed)
        case .circle(let c, let r):
            out.geometry = .circle(center: apply(c), radius: r * k)
        case .arc(let c, let r, let a0, let a1):
            let g = ArcGeometry(center: c, radius: r, startAngle: a0, endAngle: a1)
            let nc = apply(c)
            let s = apply(g.startPoint), t = apply(g.endPoint)
            if isReflection { out.geometry = .arc(center: nc, radius: r * k, startAngle: (t - nc).angle, endAngle: (s - nc).angle) }
            else { out.geometry = .arc(center: nc, radius: r * k, startAngle: (s - nc).angle, endAngle: (t - nc).angle) }
        case .point(let p):
            out.geometry = .point(apply(p))
        case .text(let p, let h, let rot, let value):
            let dir = apply(Vector2D(dx: cos(rot), dy: sin(rot)))
            out.geometry = .text(insertion: apply(p), height: h * k, rotation: dir.angle, value: value)
        case .xline(let p, let d):
            out.geometry = .xline(point: apply(p), direction: apply(d).normalized)
        case .ray(let p, let d):
            out.geometry = .ray(start: apply(p), direction: apply(d).normalized)
        case .insert(let b, let pl, let attrs):
            out.geometry = .insert(block: b, placement: pl.applying(self), attributes: attrs)
        case .attributeDefinition(var a):
            let dir = apply(Vector2D(dx: cos(a.rotation), dy: sin(a.rotation)))
            a.insertion = apply(a.insertion); a.height *= k; a.rotation = dir.angle
            out.geometry = .attributeDefinition(a)
        }
        return out
    }
}

/// Intersections and construction helpers shared by the CAD commands.
public enum CadGeometry {
    /// Intersection of the infinite lines through (a,b) and (c,d) with the
    /// parameters along each.
    public static func lineLineIntersection(_ a: Point2D, _ b: Point2D, _ c: Point2D, _ d: Point2D) -> (point: Point2D, t: Double, u: Double)? {
        let r = b - a, s = d - c
        let den = r.cross(s)
        guard abs(den) > 1e-12 else { return nil }
        let qp = c - a
        let t = qp.cross(s) / den
        let u = qp.cross(r) / den
        return (a + r * t, t, u)
    }

    /// Intersections of the infinite line through (a,b) with a circle: the
    /// parameters along the line.
    public static func lineCircleIntersection(_ a: Point2D, _ b: Point2D, center: Point2D, radius: Double) -> [Double] {
        let d = b - a
        let f = a - center
        let A = d.dot(d), B = 2 * f.dot(d), C = f.dot(f) - radius * radius
        guard A > 1e-18 else { return [] }
        var disc = B * B - 4 * A * C
        if disc < 0 {
            if disc > -1e-9 * max(1, A * radius * radius) { disc = 0 } else { return [] }
        }
        let sq = disc.squareRoot()
        let t1 = (-B - sq) / (2 * A), t2 = (-B + sq) / (2 * A)
        return abs(t1 - t2) < 1e-12 ? [t1] : [t1, t2]
    }

    public static func circleCircleIntersection(_ c1: Point2D, _ r1: Double, _ c2: Point2D, _ r2: Double) -> [Point2D] {
        let d = c1.distance(to: c2)
        guard d > 1e-12, d <= r1 + r2 + 1e-9, d >= abs(r1 - r2) - 1e-9 else { return [] }
        let a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
        let h2 = max(0, r1 * r1 - a * a)
        let h = h2.squareRoot()
        let u = (c2 - c1).normalized
        let m = c1 + u * a
        let n = u.leftNormal
        if h < 1e-9 { return [m] }
        return [m + n * h, m + n * -h]
    }

    /// Intersections of two curve segments as (parameter on s1, parameter on
    /// s2, point). With `extendFirst` the first segment is treated as infinite
    /// (the extended line / full circle), which EXTEND and FILLET need.
    public static func intersections(_ s1: CurveSegment, _ s2: CurveSegment, extendFirst: Bool = false, extendSecond: Bool = false) -> [(t: Double, u: Double, point: Point2D)] {
        let tol = 1e-9
        func ok(_ t: Double, _ ext: Bool) -> Bool { ext || (t >= -tol && t <= 1 + tol) }
        var out: [(Double, Double, Point2D)] = []
        switch (s1, s2) {
        case (.line(let a, let b), .line(let c, let d)):
            if let (p, t, u) = lineLineIntersection(a, b, c, d), ok(t, extendFirst), ok(u, extendSecond) { out.append((t, u, p)) }
        case (.line(let a, let b), .arc(let g, _)):
            for t in lineCircleIntersection(a, b, center: g.center, radius: g.radius) where ok(t, extendFirst) {
                let p = a.interpolated(to: b, t: t)
                if extendSecond || g.contains(angle: (p - g.center).angle, tolerance: 1e-7) { out.append((t, s2.closestParameter(to: p), p)) }
            }
        case (.arc, .line):
            for (u, t, p) in intersections(s2, s1, extendFirst: extendSecond, extendSecond: extendFirst) { out.append((t, u, p)) }
        case (.arc(let g1, _), .arc(let g2, _)):
            for p in circleCircleIntersection(g1.center, g1.radius, g2.center, g2.radius) {
                let in1 = extendFirst || g1.contains(angle: (p - g1.center).angle, tolerance: 1e-7)
                let in2 = extendSecond || g2.contains(angle: (p - g2.center).angle, tolerance: 1e-7)
                if in1, in2 { out.append((s1.closestParameter(to: p), s2.closestParameter(to: p), p)) }
            }
        }
        return out.map { (t: $0.0, u: $0.1, point: $0.2) }
    }

    /// Intersection points between two entities (for the INTersection snap
    /// and the "Object/Object" point creation command).
    public static func intersections(_ e1: DrawingEntity, _ e2: DrawingEntity) -> [Point2D] {
        var out: [Point2D] = []
        for a in e1.cuttingSegments { for b in e2.cuttingSegments { out.append(contentsOf: intersections(a, b).map(\.point)) } }
        return out
    }

    /// Arc through three points (ARC 3-Point); nil when collinear.
    public static func arcThroughPoints(_ p1: Point2D, _ p2: Point2D, _ p3: Point2D) -> ArcGeometry? {
        let ax = p1.x, ay = p1.y, bx = p2.x, by = p2.y, cx = p3.x, cy = p3.y
        let d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
        guard abs(d) > 1e-12 else { return nil }
        let ux = ((ax * ax + ay * ay) * (by - cy) + (bx * bx + by * by) * (cy - ay) + (cx * cx + cy * cy) * (ay - by)) / d
        let uy = ((ax * ax + ay * ay) * (cx - bx) + (bx * bx + by * by) * (ax - cx) + (cx * cx + cy * cy) * (bx - ax)) / d
        let c = Point2D(x: ux, y: uy)
        let r = c.distance(to: p1)
        let a1 = (p1 - c).angle, a3 = (p3 - c).angle
        // Counter-clockwise if p2 is left of p1→p3.
        let ccw = (p3 - p1).cross(p2 - p1) > 0
        return ccw ? ArcGeometry(center: c, radius: r, startAngle: a1, endAngle: a3) : ArcGeometry(center: c, radius: r, startAngle: a3, endAngle: a1)
    }

    /// Circle through three points.
    public static func circleThroughPoints(_ p1: Point2D, _ p2: Point2D, _ p3: Point2D) -> (center: Point2D, radius: Double)? {
        arcThroughPoints(p1, p2, p3).map { ($0.center, $0.radius) }
    }

    /// ARC Start, Center, End. The arc runs counter-clockwise from start to
    /// end unless `clockwise`.
    public static func arc(start: Point2D, center: Point2D, end: Point2D, clockwise: Bool = false) -> ArcGeometry {
        let r = center.distance(to: start)
        let a0 = (start - center).angle, a1 = (end - center).angle
        return clockwise ? ArcGeometry(center: center, radius: r, startAngle: a1, endAngle: a0) : ArcGeometry(center: center, radius: r, startAngle: a0, endAngle: a1)
    }

    /// ARC Start, End, Radius (minor arc, counter-clockwise unless `clockwise`).
    public static func arc(start: Point2D, end: Point2D, radius: Double, clockwise: Bool = false) -> ArcGeometry? {
        let chord = start.distance(to: end)
        guard chord > 1e-12, abs(radius) * 2 >= chord - 1e-9 else { return nil }
        let mid = start.interpolated(to: end, t: 0.5)
        let h = max(0, radius * radius - chord * chord / 4).squareRoot()
        let n = (end - start).normalized.leftNormal
        let center = clockwise ? mid + n * -h : mid + n * h
        return arc(start: start, center: center, end: end, clockwise: clockwise)
    }

    /// Circle tangent to two entities with a given radius (CIRCLE Ttr):
    /// candidate centres nearest the pick points.
    public static func tangentCircle(_ e1: DrawingEntity, _ e2: DrawingEntity, radius: Double, near p1: Point2D, _ p2: Point2D) -> Point2D? {
        var best: (Point2D, Double)? = nil
        for s1 in e1.cuttingSegments {
            for s2 in e2.cuttingSegments {
                for c in filletCenters(s1, s2, radius: radius) {
                    let score = c.distance(to: p1) + c.distance(to: p2)
                    if best == nil || score < best!.1 { best = (c, score) }
                }
            }
        }
        return best?.0
    }

    /// Centres of circles of radius `r` tangent to both segments (extended).
    static func filletCenters(_ s1: CurveSegment, _ s2: CurveSegment, radius r: Double) -> [Point2D] {
        var out: [Point2D] = []
        for o1 in offsetCandidates(s1, r) {
            for o2 in offsetCandidates(s2, r) {
                out.append(contentsOf: intersections(o1, o2, extendFirst: true, extendSecond: true).map(\.point))
            }
        }
        return out
    }

    /// Parallel copies at ±d (the loci of circle centres tangent to the segment).
    static func offsetCandidates(_ s: CurveSegment, _ d: Double) -> [CurveSegment] {
        switch s {
        case .line(let a, let b):
            let n = (b - a).normalized.leftNormal
            return [.line(a + n * d, b + n * d), .line(a + n * -d, b + n * -d)]
        case .arc(let g, let rev):
            var out: [CurveSegment] = [.arc(ArcGeometry(center: g.center, radius: g.radius + d, startAngle: 0, endAngle: 2 * .pi), reversed: rev)]
            if g.radius - d > 1e-9 { out.append(.arc(ArcGeometry(center: g.center, radius: g.radius - d, startAngle: 0, endAngle: 2 * .pi), reversed: rev)) }
            return out
        }
    }

    /// Angle in radians from a surveying quadrant bearing string such as
    /// "N 45.3015 E" (DDD.MMSS) or "N45d30'15\"E"; nil when unparseable.
    public static func directionFromBearing(_ text: String) -> Double? {
        let t = text.uppercased().replacingOccurrences(of: " ", with: "")
        guard t.count >= 3, let first = t.first, let last = t.last, "NS".contains(first), "EW".contains(last) else { return nil }
        let body = String(t.dropFirst().dropLast())
        guard let deg = parseAngleDegrees(body) else { return nil }
        var az: Double
        switch (first, last) {
        case ("N", "E"): az = deg
        case ("S", "E"): az = 180 - deg
        case ("S", "W"): az = 180 + deg
        default: az = 360 - deg
        }
        return azimuthToDirection(az)
    }

    /// Degrees from "45.3015" (DDD.MMSS surveying format when it has a
    /// 4-digit fraction), "45d30'15\"", "45°30'15\"" or plain decimal degrees.
    public static func parseAngleDegrees(_ text: String) -> Double? {
        var s = text.replacingOccurrences(of: "°", with: "d").replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "”", with: "\"").uppercased()
        s = s.replacingOccurrences(of: " ", with: "")
        if s.contains("D") {
            let parts = s.split(whereSeparator: { "D'\"".contains($0) }).map(String.init)
            guard let d = Double(parts.first ?? "") else { return nil }
            let m = parts.count > 1 ? Double(parts[1]) ?? 0 : 0
            let sec = parts.count > 2 ? Double(parts[2]) ?? 0 : 0
            return (d < 0 ? -1 : 1) * (abs(d) + m / 60 + sec / 3600)
        }
        guard let v = Double(s) else { return nil }
        // DDD.MMSS when the fraction has 4+ digits (Civil 3D bearing entry).
        if let dot = s.firstIndex(of: "."), s.distance(from: s.index(after: dot), to: s.endIndex) >= 4 {
            let whole = floor(abs(v))
            let frac = abs(v) - whole
            let mm = floor(frac * 100 + 1e-9)
            let ss = (frac * 100 - mm) * 100
            return (v < 0 ? -1 : 1) * (whole + mm / 60 + ss / 3600)
        }
        return v
    }

    /// Azimuth (degrees clockwise from north) to a direction angle in radians
    /// counter-clockwise from east.
    public static func azimuthToDirection(_ azimuthDegrees: Double) -> Double {
        (90 - azimuthDegrees) * .pi / 180
    }

    public static func directionToAzimuth(_ direction: Double) -> Double {
        var az = 90 - direction * 180 / .pi
        while az < 0 { az += 360 }
        while az >= 360 { az -= 360 }
        return az
    }

    public static func normalizeAngle(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 2 * .pi)
        if x < 0 { x += 2 * .pi }
        return x
    }
}
