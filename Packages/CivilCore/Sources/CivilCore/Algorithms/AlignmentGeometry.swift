import Foundation

/// Solves PI-based alignment layouts into lines and arcs and answers the
/// station/offset questions Civil 3D's `Alignment` API answers
/// (`PointLocation`, `StationOffset`, `Length`, `Entities`).
public struct AlignmentGeometry: Sendable {
    public let entities: [AlignmentEntity]
    public let startingStation: Double
    /// Station at the start of each entity.
    public let entityStartStations: [Double]
    public let length: Double
    public let warnings: [String]

    public init(alignment: Alignment) {
        if let ents = alignment.importedEntities, !ents.isEmpty {
            self.init(entities: ents, startingStation: alignment.startingStation)
        } else {
            self.init(pis: alignment.pis, startingStation: alignment.startingStation)
        }
    }

    public init(entities: [AlignmentEntity], startingStation: Double) {
        self.entities = entities
        var stations: [Double] = []
        var s = startingStation
        for e in entities { stations.append(s); s += e.length }
        entityStartStations = stations
        length = s - startingStation
        self.startingStation = startingStation
        warnings = []
    }

    public init(pis: [AlignmentPI], startingStation: Double) {
        var ents: [AlignmentEntity] = []
        var warnings: [String] = []
        let pts = pis.map(\.location)
        if pts.count >= 2 {
            // Tangent lengths consumed at each interior PI.
            var tangentIn = [Double](repeating: 0, count: pts.count)   // distance back from PI toward previous
            var arcs: [Int: (Point2D, Point2D, Point2D, Double, Bool)] = [:]  // pi index -> (pc, pt, center, r, cw)
            for i in 1..<(pts.count - 1) {
                guard let r = pis[i].radius, r > 0 else { continue }
                let p = pts[i]
                let dIn = (p - pts[i - 1]).normalized
                let dOut = (pts[i + 1] - p).normalized
                let cross = dIn.cross(dOut)
                let dot = max(-1, min(1, dIn.dot(dOut)))
                let delta = acos(dot)  // deflection angle
                if delta < 1e-9 || abs(cross) < 1e-12 { continue }  // collinear: no curve
                let T = r * tan(delta / 2)
                let availIn = p.distance(to: pts[i - 1]) - tangentIn[i - 1]
                let availOut = p.distance(to: pts[i + 1])
                if T > availIn + 1e-9 || T > availOut + 1e-9 {
                    warnings.append("Curve at PI \(i + 1) does not fit (T=\(String(format: "%.2f", T))); omitted.")
                    continue
                }
                let pc = p + dIn * (-T)
                let pt = p + dOut * T
                let cw = cross < 0
                let normalIn = cw ? Vector2D(dx: dIn.dy, dy: -dIn.dx) : dIn.leftNormal
                let center = pc + normalIn * r
                arcs[i] = (pc, pt, center, r, cw)
                tangentIn[i] = T
            }
            var cursor = pts[0]
            for i in 1..<pts.count {
                if let (pc, pt, center, r, cw) = arcs[i] {
                    if cursor.distance(to: pc) > 1e-9 { ents.append(.line(start: cursor, end: pc)) }
                    ents.append(.arc(start: pc, end: pt, center: center, radius: r, clockwise: cw, pi: pts[i]))
                    cursor = pt
                } else {
                    if cursor.distance(to: pts[i]) > 1e-9 { ents.append(.line(start: cursor, end: pts[i])) }
                    cursor = pts[i]
                }
            }
        }
        entities = ents
        var stations: [Double] = []
        var s = startingStation
        for e in ents { stations.append(s); s += e.length }
        entityStartStations = stations
        length = s - startingStation
        self.startingStation = startingStation
        self.warnings = warnings
    }

    public var endStation: Double { startingStation + length }

    /// Point and tangent direction at a station (clamped to the alignment).
    public func point(at station: Double) -> (point: Point2D, direction: Vector2D)? {
        guard !entities.isEmpty else { return nil }
        let s = min(max(station, startingStation), endStation)
        var idx = entities.count - 1
        for (i, st) in entityStartStations.enumerated() where s < st + entities[i].length { idx = i; break }
        let e = entities[idx]
        let local = s - entityStartStations[idx]
        switch e {
        case .line(let a, let b):
            let d = (b - a).normalized
            return (a + d * local, d)
        case .arc(let a, _, let c, let r, let cw, _):
            let a0 = (a - c).angle
            let ang = cw ? a0 - local / r : a0 + local / r
            let p = Point2D(x: c.x + r * cos(ang), y: c.y + r * sin(ang))
            let radial = Vector2D(dx: cos(ang), dy: sin(ang))
            let d = cw ? Vector2D(dx: radial.dy, dy: -radial.dx) : radial.leftNormal
            return (p, d)
        }
    }

    /// Station and signed offset (negative = left) of the nearest point on the alignment.
    public func stationOffset(of p: Point2D) -> (station: Double, offset: Double)? {
        guard !entities.isEmpty else { return nil }
        var best: (Double, Double, Double)? = nil  // (distance, station, offset)
        for (i, e) in entities.enumerated() {
            let s0 = entityStartStations[i]
            switch e {
            case .line(let a, let b):
                let d = b - a
                let len = d.length
                guard len > 0 else { continue }
                let t = max(0, min(1, ((p - a).dot(d)) / (len * len)))
                let q = a.interpolated(to: b, t: t)
                let off = d.normalized.cross(p - q) * -1  // left of travel is positive cross; Civil 3D: left negative
                let dist = p.distance(to: q)
                if best == nil || dist < best!.0 { best = (dist, s0 + t * len, off) }
            case .arc(let a, _, let c, let r, let cw, _):
                let a0 = (a - c).angle
                let sweep = e.sweepAngle
                var da = (p - c).angle - a0
                if cw { while da > 0 { da -= 2 * .pi }; while da < -2 * .pi { da += 2 * .pi } }
                else { while da < 0 { da += 2 * .pi }; while da > 2 * .pi { da -= 2 * .pi } }
                let frac = max(0, min(1, abs(sweep) > 0 ? da / sweep : 0))
                let local = frac * e.length
                if let (q, dir) = pointOnArc(e, local: local) {
                    let dist = p.distance(to: q)
                    let off = -dir.cross(p - q)
                    _ = r; _ = c
                    if best == nil || dist < best!.0 { best = (dist, s0 + local, off) }
                }
            }
        }
        guard let b = best else { return nil }
        return (b.1, b.2)
    }

    private func pointOnArc(_ e: AlignmentEntity, local: Double) -> (Point2D, Vector2D)? {
        guard case .arc(let a, _, let c, let r, let cw, _) = e else { return nil }
        let a0 = (a - c).angle
        let ang = cw ? a0 - local / r : a0 + local / r
        let p = Point2D(x: c.x + r * cos(ang), y: c.y + r * sin(ang))
        let radial = Vector2D(dx: cos(ang), dy: sin(ang))
        let d = cw ? Vector2D(dx: radial.dy, dy: -radial.dx) : radial.leftNormal
        return (p, d)
    }

    /// Polyline approximation for drawing and sampling; arcs are divided so
    /// chord error stays under `chordTolerance`.
    public func polyline(chordTolerance: Double = 0.02) -> [Point2D] {
        var pts: [Point2D] = []
        for e in entities {
            switch e {
            case .line(let a, let b):
                if pts.isEmpty { pts.append(a) }
                pts.append(b)
            case .arc(let a, let b, _, let r, _, _):
                if pts.isEmpty { pts.append(a) }
                let sweep = abs(e.sweepAngle)
                let maxStep = 2 * acos(max(0, min(1, 1 - chordTolerance / max(r, chordTolerance))))
                let n = max(2, Int(ceil(sweep / max(maxStep, 0.01))))
                let s0 = entityStartStations[entities.firstIndex(of: e) ?? 0]
                for k in 1..<n {
                    if let (p, _) = point(at: s0 + e.length * Double(k) / Double(n)) { pts.append(p) }
                }
                pts.append(b)
            }
        }
        return pts
    }

    /// Stations where ticks and labels go, as Civil 3D's station label sets do.
    public func stations(interval: Double) -> [Double] {
        guard interval > 0, length > 0 else { return [] }
        var out: [Double] = []
        var s = (startingStation / interval).rounded(.up) * interval
        while s <= endStation + 1e-9 { out.append(s); s += interval }
        return out
    }

    /// Geometry points (PC, PT, PI) with their stations for the alignment report.
    public struct GeometryPoint: Sendable {
        public var label: String
        public var station: Double
        public var location: Point2D
    }

    public func geometryPoints() -> [GeometryPoint] {
        var out: [GeometryPoint] = []
        for (i, e) in entities.enumerated() {
            let s0 = entityStartStations[i]
            if i == 0 { out.append(GeometryPoint(label: "BP", station: s0, location: e.start)) }
            if case .arc(let a, let b, _, _, _, let pi) = e {
                out.append(GeometryPoint(label: "PC", station: s0, location: a))
                out.append(GeometryPoint(label: "PI", station: s0 + e.length / 2, location: pi))
                out.append(GeometryPoint(label: "PT", station: s0 + e.length, location: b))
            } else if i < entities.count - 1, !entities[i + 1].isCurve {
                out.append(GeometryPoint(label: "PI", station: s0 + e.length, location: e.end))
            }
            if i == entities.count - 1 { out.append(GeometryPoint(label: "EP", station: s0 + e.length, location: e.end)) }
        }
        return out
    }
}
