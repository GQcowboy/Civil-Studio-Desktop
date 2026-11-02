import Foundation

/// The geometry behind AutoCAD's modify commands, expressed on entity
/// segment chains so lines, arcs, circles and polylines all behave alike:
/// OFFSET, TRIM, EXTEND, FILLET, CHAMFER, BREAK, JOIN, EXPLODE, LENGTHEN,
/// DIVIDE/MEASURE, PEDIT and REVERSE.
public enum EntityEditing {
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
        init(_ s: String) { description = s }
    }

    // MARK: Offset

    /// Offsets an entity by `distance` towards `side` (a point on the side of
    /// the entity the copy should fall on), as OFFSET does.
    public static func offset(_ e: DrawingEntity, distance: Double, towards side: Point2D) -> DrawingEntity? {
        guard distance > 0 else { return nil }
        switch e.geometry {
        case .line(let a, let b):
            let n = (b - a).normalized.leftNormal
            let left = (b - a).cross(side - a) > 0
            let d = n * (left ? distance : -distance)
            var out = e; out.id = UUID(); out.geometry = .line(start: a + d, end: b + d); return out
        case .circle(let c, let r):
            let nr = side.distance(to: c) > r ? r + distance : r - distance
            guard nr > 1e-9 else { return nil }
            var out = e; out.id = UUID(); out.geometry = .circle(center: c, radius: nr); return out
        case .arc(let c, let r, let a0, let a1):
            let nr = side.distance(to: c) > r ? r + distance : r - distance
            guard nr > 1e-9 else { return nil }
            var out = e; out.id = UUID(); out.geometry = .arc(center: c, radius: nr, startAngle: a0, endAngle: a1); return out
        case .polyline(_, let closed):
            let segs = e.segments
            guard !segs.isEmpty, let near = e.closestPoint(to: side) else { return nil }
            // Side relative to the direction of travel at the nearest segment.
            var leftSide = false
            var bestD = Double.infinity
            for s in segs {
                let t = s.closestParameter(to: side)
                let q = s.point(at: t)
                let d = q.distance(to: side)
                if d < bestD { bestD = d; leftSide = s.tangent(at: t).cross(side - q) > 0 }
            }
            _ = near
            guard let chain = offsetChain(segs, distance: leftSide ? distance : -distance, closed: closed) else { return nil }
            return CurveSegment.entity(from: chain, like: e)
        case .xline(let p, let d):
            let n = d.normalized.leftNormal
            let s: Double = (side - p).cross(d) > 0 ? 1 : -1
            var out = e; out.id = UUID(); out.geometry = .xline(point: p + n * (s * distance), direction: d); return out
        default:
            return nil
        }
    }

    /// Offsets each segment (positive = to the left of travel) and reconnects
    /// neighbours at their intersection, inserting a joining segment where the
    /// offsets no longer meet.
    static func offsetChain(_ segs: [CurveSegment], distance: Double, closed: Bool) -> [CurveSegment]? {
        var off: [CurveSegment] = []
        for s in segs {
            switch s {
            case .line(let a, let b):
                let n = (b - a).normalized.leftNormal * distance
                off.append(.line(a + n, b + n))
            case .arc(let g, let rev):
                // Left of travel for a CCW arc is towards the centre.
                let nr = rev ? g.radius + distance : g.radius - distance
                guard nr > 1e-9 else { continue }
                off.append(.arc(ArcGeometry(center: g.center, radius: nr, startAngle: g.startAngle, endAngle: g.endAngle), reversed: rev))
            }
        }
        guard !off.isEmpty else { return nil }
        if off.count == 1 { return off }
        var out: [CurveSegment] = []
        let n = off.count
        let pairs = closed ? n : n - 1
        var current = off
        for i in 0..<pairs {
            let j = (i + 1) % n
            let s1 = current[i], s2 = current[j]
            if let x = joinPoint(s1, s2) {
                if let a = trimmed(s1, endAt: x) { current[i] = a }
                if let b = trimmed(s2, startAt: x) { current[j] = b }
            } else {
                // Keep both; the gap is bridged by a straight joining segment.
                current[i] = s1
            }
        }
        for i in 0..<n {
            out.append(current[i])
            let j = (i + 1) % n
            if i < pairs, current[i].end.distance(to: current[j].start) > 1e-7 {
                out.append(.line(current[i].end, current[j].start))
            }
        }
        return out
    }

    /// Intersection of two consecutive offset segments nearest their shared end.
    static func joinPoint(_ s1: CurveSegment, _ s2: CurveSegment) -> Point2D? {
        let hint = s1.end.interpolated(to: s2.start, t: 0.5)
        let xs = CadGeometry.intersections(s1, s2, extendFirst: true, extendSecond: true)
        guard !xs.isEmpty else { return nil }
        var best = xs[0]
        for x in xs where x.point.distance(to: hint) < best.point.distance(to: hint) { best = x }
        // Reject intersections far behind the segments (parallel-ish lines).
        if case .line = s1, case .line = s2 {
            if best.t < -5 || best.u > 6 { return nil }
        }
        return best.point
    }

    static func trimmed(_ s: CurveSegment, endAt p: Point2D) -> CurveSegment? {
        switch s {
        case .line(let a, _): return a.distance(to: p) > 1e-9 ? .line(a, p) : nil
        case .arc(let g, let rev):
            let a = (p - g.center).angle
            if rev { return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: a, endAngle: g.endAngle), reversed: true) }
            return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: a), reversed: false)
        }
    }

    static func trimmed(_ s: CurveSegment, startAt p: Point2D) -> CurveSegment? {
        switch s {
        case .line(_, let b): return b.distance(to: p) > 1e-9 ? .line(p, b) : nil
        case .arc(let g, let rev):
            let a = (p - g.center).angle
            if rev { return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: a), reversed: true) }
            return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: a, endAngle: g.endAngle), reversed: false)
        }
    }

    // MARK: Chains and parameters

    /// Position along an entity's chain: segment index plus parameter.
    public struct ChainParam: Comparable, Hashable, Sendable {
        public var segment: Int
        public var t: Double
        public static func < (l: ChainParam, r: ChainParam) -> Bool { l.segment == r.segment ? l.t < r.t : l.segment < r.segment }
        public var key: Double { Double(segment) + t }
    }

    public static func closestChainParam(_ segs: [CurveSegment], to p: Point2D) -> ChainParam? {
        var best: (ChainParam, Double)? = nil
        for (i, s) in segs.enumerated() {
            let t = s.closestParameter(to: p)
            let d = s.point(at: t).distance(to: p)
            if best == nil || d < best!.1 { best = (ChainParam(segment: i, t: t), d) }
        }
        return best?.0
    }

    /// The part of a chain between two positions (wrapping for closed chains).
    public static func subChain(_ segs: [CurveSegment], from a: ChainParam, to b: ChainParam, closed: Bool) -> [CurveSegment] {
        var out: [CurveSegment] = []
        if !closed || a < b {
            guard a < b else { return [] }
            if a.segment == b.segment {
                if let s = segs[a.segment].sub(from: a.t, to: b.t) { out.append(s) }
                return out
            }
            if let s = segs[a.segment].sub(from: a.t, to: 1) { out.append(s) }
            for i in (a.segment + 1)..<b.segment { out.append(segs[i]) }
            if let s = segs[b.segment].sub(from: 0, to: b.t) { out.append(s) }
            return out
        }
        // Wrap: a → end, then start → b.
        if let s = segs[a.segment].sub(from: a.t, to: 1) { out.append(s) }
        if a.segment + 1 < segs.count { for i in (a.segment + 1)..<segs.count { out.append(segs[i]) } }
        for i in 0..<b.segment { out.append(segs[i]) }
        if let s = segs[b.segment].sub(from: 0, to: b.t) { out.append(s) }
        return out
    }

    /// All intersection positions of an entity's chain with cutting segments.
    static func cutParams(_ segs: [CurveSegment], cutters: [CurveSegment], closed: Bool) -> [ChainParam] {
        var out: [ChainParam] = []
        for (i, s) in segs.enumerated() {
            for c in cutters {
                for x in CadGeometry.intersections(s, c) where x.t > 1e-7 && x.t < 1 - 1e-7 || ((closed || segs.count > 1) && x.t >= -1e-9 && x.t <= 1 + 1e-9) {
                    var t = max(0, min(1, x.t))
                    // On a closed chain the end of the last segment is the start of the first.
                    if closed, i == segs.count - 1, t > 1 - 1e-9 { t = 0; out.append(ChainParam(segment: 0, t: 0)); continue }
                    out.append(ChainParam(segment: i, t: t))
                }
            }
        }
        // Remove duplicates (shared vertices hit by one cutter, coincident cuts).
        var unique: [ChainParam] = []
        for p in out.sorted() {
            let q = segs[p.segment].point(at: p.t)
            if let last = unique.last, segs[last.segment].point(at: last.t).distance(to: q) < 1e-7 { continue }
            unique.append(p)
        }
        return unique
    }

    // MARK: Trim / Extend

    /// TRIM: removes the part of `e` around `pick` bounded by the nearest
    /// intersections with `cutters`. Returns the remaining entities (0, 1 or 2).
    public static func trim(_ e: DrawingEntity, cutters: [DrawingEntity], pick: Point2D) throws -> [DrawingEntity] {
        let segs = e.segments
        guard !segs.isEmpty else { throw Failure("\(e.typeName) cannot be trimmed.") }
        let cutterSegs = cutters.filter { $0.id != e.id }.flatMap(\.cuttingSegments)
        let params = cutParams(segs, cutters: cutterSegs, closed: e.isClosed).filter { p in
            // Ignore cuts coinciding with the entity's own open ends.
            if e.isClosed { return true }
            let q = segs[p.segment].point(at: p.t)
            return q.distance(to: e.startPoint!) > 1e-7 && q.distance(to: e.endPoint!) > 1e-7
        }
        guard let pickParam = closestChainParam(segs, to: pick) else { throw Failure("No pick position.") }
        guard !params.isEmpty else { throw Failure("Object does not intersect an edge.") }
        let below = params.last { $0 < pickParam }
        let above = params.first { $0 > pickParam }
        if e.isClosed {
            guard params.count >= 2 else { throw Failure("A closed object needs two intersections to trim.") }
            let a = above ?? params.first!
            let b = below ?? params.last!
            // Keep from `a` around to `b` (removing the picked part between b and a).
            let keep = subChain(segs, from: a, to: b, closed: true)
            return [CurveSegment.entity(from: keep, like: e)].compactMap { $0 }
        }
        let startP = ChainParam(segment: 0, t: 0), endP = ChainParam(segment: segs.count - 1, t: 1)
        var result: [DrawingEntity] = []
        if let b = below, b > startP { result.append(contentsOf: [CurveSegment.entity(from: subChain(segs, from: startP, to: b, closed: false), like: e)].compactMap { $0 }) }
        if let a = above, a < endP { result.append(contentsOf: [CurveSegment.entity(from: subChain(segs, from: a, to: endP, closed: false), like: e)].compactMap { $0 }) }
        if result.count == 1 { result[0].id = e.id }
        return result
    }

    /// EXTEND: lengthens the end of `e` nearest `pick` to the first boundary
    /// it meets.
    public static func extend(_ e: DrawingEntity, boundaries: [DrawingEntity], pick: Point2D) throws -> DrawingEntity {
        var segs = e.segments
        guard !segs.isEmpty, !e.isClosed else { throw Failure("\(e.typeName) cannot be extended.") }
        let bSegs = boundaries.filter { $0.id != e.id }.flatMap(\.cuttingSegments)
        let atEnd = pick.distance(to: e.endPoint!) < pick.distance(to: e.startPoint!)
        let idx = atEnd ? segs.count - 1 : 0
        let s = atEnd ? segs[idx] : segs[idx].reversedSegment  // travel towards the end being extended
        var best: (Double, Point2D)? = nil
        for b in bSegs {
            for x in CadGeometry.intersections(s, b, extendFirst: true) {
                let beyond: Double
                switch s {
                case .line: beyond = x.t - 1
                case .arc(let g, _): beyond = x.t > 1 ? x.t - 1 : (x.t < 0 ? 1 - x.t + (2 * .pi / g.sweep - 1) : .infinity)
                }
                if beyond > 1e-7, best == nil || beyond < best!.0 { best = (beyond, x.point) }
            }
        }
        guard let (_, p) = best else { throw Failure("No edge in that direction.") }
        guard let ext = trimmedExtending(s, to: p) else { throw Failure("Cannot extend.") }
        segs[idx] = atEnd ? ext : ext.reversedSegment
        var out = CurveSegment.entity(from: segs, like: e) ?? e
        out.id = e.id
        return out
    }

    static func trimmedExtending(_ s: CurveSegment, to p: Point2D) -> CurveSegment? {
        switch s {
        case .line(let a, _): return .line(a, p)
        case .arc(let g, let rev):
            let a = (p - g.center).angle
            if rev { return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: a, endAngle: g.endAngle), reversed: true) }
            return .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: a), reversed: false)
        }
    }

    // MARK: Fillet / Chamfer

    /// FILLET between two entities (lines, arcs, circles, polyline ends) with
    /// the picks choosing the corner. Returns the trimmed entities and the
    /// fillet arc; with radius 0 the entities simply meet at their intersection.
    public static func fillet(_ e1: DrawingEntity, pick p1: Point2D, _ e2: DrawingEntity, pick p2: Point2D, radius: Double, trim: Bool = true) throws -> (first: DrawingEntity, second: DrawingEntity, arc: DrawingEntity?) {
        guard let s1 = nearestSegment(e1, to: p1), let s2 = nearestSegment(e2, to: p2) else { throw Failure("Pick lines, arcs or polyline segments.") }
        if radius <= 1e-9 {
            let xs = CadGeometry.intersections(s1.seg, s2.seg, extendFirst: true, extendSecond: true)
            guard let x = xs.min(by: { $0.point.distance(to: p1) + $0.point.distance(to: p2) < $1.point.distance(to: p1) + $1.point.distance(to: p2) }) else { throw Failure("Objects do not intersect.") }
            let a = try adjust(e1, segmentIndex: s1.index, to: x.point, keeping: p1)
            let b = try adjust(e2, segmentIndex: s2.index, to: x.point, keeping: p2)
            return (a, b, nil)
        }
        let centers = CadGeometry.filletCenters(s1.seg, s2.seg, radius: radius)
        guard !centers.isEmpty else { throw Failure("No fillet of radius \(radius) fits these objects.") }
        // The centre nearest the picks selects the corner.
        func tangentPoint(_ s: CurveSegment, _ c: Point2D) -> Point2D {
            s.point(at: s.closestParameter(to: c, clamp: false))
        }
        var best: (Point2D, Double)? = nil
        for c in centers {
            let t1 = tangentPoint(s1.seg, c), t2 = tangentPoint(s2.seg, c)
            let score = t1.distance(to: p1) + t2.distance(to: p2)
            if best == nil || score < best!.1 { best = (c, score) }
        }
        let c = best!.0
        let t1 = tangentPoint(s1.seg, c), t2 = tangentPoint(s2.seg, c)
        // Fillet arc from t1 to t2 the short way round.
        let a1 = (t1 - c).angle, a2 = (t2 - c).angle
        var sweep = a2 - a1
        while sweep <= -Double.pi { sweep += 2 * .pi }
        while sweep > Double.pi { sweep -= 2 * .pi }
        let g = sweep >= 0 ? ArcGeometry(center: c, radius: radius, startAngle: a1, endAngle: a2) : ArcGeometry(center: c, radius: radius, startAngle: a2, endAngle: a1)
        var arc = e1
        arc.id = UUID()
        arc.geometry = .arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle)
        if !trim { return (e1, e2, arc) }
        let a = try adjust(e1, segmentIndex: s1.index, to: t1, keeping: p1)
        let b = try adjust(e2, segmentIndex: s2.index, to: t2, keeping: p2)
        return (a, b, arc)
    }

    /// CHAMFER two lines with distances d1 (first) and d2 (second).
    public static func chamfer(_ e1: DrawingEntity, pick p1: Point2D, _ e2: DrawingEntity, pick p2: Point2D, distance1: Double, distance2: Double) throws -> (first: DrawingEntity, second: DrawingEntity, line: DrawingEntity?) {
        guard let s1 = nearestSegment(e1, to: p1), let s2 = nearestSegment(e2, to: p2), case .line = s1.seg, case .line = s2.seg else { throw Failure("CHAMFER needs two lines.") }
        let xs = CadGeometry.intersections(s1.seg, s2.seg, extendFirst: true, extendSecond: true)
        guard let x = xs.first?.point else { throw Failure("Lines are parallel.") }
        func dirTowardsPick(_ s: CurveSegment, _ p: Point2D) -> Vector2D {
            let q = s.point(at: s.closestParameter(to: p, clamp: false))
            return (q - x).normalized
        }
        let d1 = dirTowardsPick(s1.seg, p1), d2 = dirTowardsPick(s2.seg, p2)
        if distance1 <= 1e-9 && distance2 <= 1e-9 {
            return (try adjust(e1, segmentIndex: s1.index, to: x, keeping: p1), try adjust(e2, segmentIndex: s2.index, to: x, keeping: p2), nil)
        }
        let t1 = x + d1 * distance1, t2 = x + d2 * distance2
        var line = e1; line.id = UUID(); line.geometry = .line(start: t1, end: t2)
        return (try adjust(e1, segmentIndex: s1.index, to: t1, keeping: p1), try adjust(e2, segmentIndex: s2.index, to: t2, keeping: p2), line)
    }

    /// The segment of an entity nearest a point.
    public static func nearestSegmentPublic(_ e: DrawingEntity, to p: Point2D) -> CurveSegment? { nearestSegment(e, to: p)?.seg }

    struct PickedSegment { var index: Int; var seg: CurveSegment }

    static func nearestSegment(_ e: DrawingEntity, to p: Point2D) -> PickedSegment? {
        let segs = e.segments
        guard let cp = closestChainParam(segs, to: p) else { return nil }
        return PickedSegment(index: cp.segment, seg: segs[cp.segment])
    }

    /// Moves the end of the picked segment that is away from `keep` to `p`
    /// (trimming or extending), as FILLET/CHAMFER do to their input objects.
    static func adjust(_ e: DrawingEntity, segmentIndex i: Int, to p: Point2D, keeping keep: Point2D) throws -> DrawingEntity {
        var segs = e.segments
        guard i < segs.count else { throw Failure("Bad segment.") }
        if case .circle = e.geometry { return e }  // circles are not trimmed by FILLET
        let s = segs[i]
        let tKeep = s.closestParameter(to: keep, clamp: false)
        let tNew = s.closestParameter(to: p, clamp: false)
        var out = e
        if tNew >= tKeep {
            // New point is beyond the keep point in the direction of travel: it becomes the end.
            guard let ns = trimmedExtending(s, to: p) else { throw Failure("Cannot adjust.") }
            segs[i] = ns
            if case .polyline = e.geometry { segs = Array(segs[0...i]) }
        } else {
            guard let ns = trimmed(s, startAt: p) else { throw Failure("Cannot adjust.") }
            segs[i] = ns
            if case .polyline = e.geometry { segs = Array(segs[i...]) }
        }
        guard let rebuilt = CurveSegment.entity(from: segs, like: e) else { throw Failure("Cannot adjust.") }
        out.geometry = rebuilt.geometry
        return out
    }

    /// FILLET with the Polyline option: fillets every corner between two line
    /// segments with `radius`.
    public static func filletPolyline(_ e: DrawingEntity, radius: Double) throws -> DrawingEntity {
        guard case .polyline(let v, let closed) = e.geometry, v.count >= 3 else { throw Failure("Select a polyline with at least two segments.") }
        var pts = v
        var out: [PolylineVertex] = []
        let n = pts.count
        let corners = closed ? n : n - 2
        for k in 0..<corners {
            let i = closed ? k : k + 1
            let prev = pts[(i - 1 + n) % n], cur = pts[i], next = pts[(i + 1) % n]
            guard abs(prev.bulge) < 1e-12, abs(cur.bulge) < 1e-12 else { out.append(cur); continue }
            let d1 = (prev.point - cur.point).normalized, d2 = (next.point - cur.point).normalized
            let cosA = max(-1, min(1, d1.dot(d2)))
            let alpha = acos(cosA)
            guard alpha > 1e-6, alpha < .pi - 1e-6 else { out.append(cur); continue }
            let tLen = radius / tan(alpha / 2)
            guard tLen < prev.point.distance(to: cur.point) - 1e-9, tLen < next.point.distance(to: cur.point) - 1e-9 else { out.append(cur); continue }
            let t1 = cur.point + d1 * tLen, t2 = cur.point + d2 * tLen
            let turnLeft = d1.cross(d2) < 0  // travelling prev→cur→next turns left if cross(cur-prev, next-cur) > 0
            let sweep = Double.pi - alpha
            let b = tan(sweep / 4) * (turnLeft ? 1 : -1)
            out.append(PolylineVertex(t1, bulge: b))
            out.append(PolylineVertex(t2, bulge: 0))
        }
        if !closed {
            out.insert(pts[0], at: 0)
            out.append(pts[n - 1])
        }
        pts = out
        var result = e
        result.geometry = .polyline(vertices: pts, closed: closed)
        return result
    }

    // MARK: Break / Join / Explode / Reverse

    /// BREAK between two points (or at one point when they coincide).
    public static func breakEntity(_ e: DrawingEntity, from p1: Point2D, to p2: Point2D) throws -> [DrawingEntity] {
        let segs = e.segments
        guard !segs.isEmpty, var a = closestChainParam(segs, to: p1), var b = closestChainParam(segs, to: p2) else { throw Failure("\(e.typeName) cannot be broken.") }
        if e.isClosed {
            guard a != b else { throw Failure("A closed object needs two break points.") }
            // Remove from a to b in the direction of travel; keep b → a.
            let keep = subChain(segs, from: b, to: a, closed: true)
            return [CurveSegment.entity(from: keep, like: e)].compactMap { $0 }
        }
        if b < a { swap(&a, &b) }
        let startP = ChainParam(segment: 0, t: 0), endP = ChainParam(segment: segs.count - 1, t: 1)
        var out: [DrawingEntity] = []
        if a > startP { if let x = CurveSegment.entity(from: subChain(segs, from: startP, to: a, closed: false), like: e) { out.append(x) } }
        if b < endP { if let x = CurveSegment.entity(from: subChain(segs, from: b, to: endP, closed: false), like: e) { out.append(x) } }
        if out.count == 1 { out[0].id = e.id }
        return out
    }

    /// JOIN connected lines, arcs and polylines into one entity.
    public static func join(_ entities: [DrawingEntity], tolerance: Double = 1e-6) throws -> DrawingEntity {
        guard let first = entities.first else { throw Failure("Nothing to join.") }
        var remaining = entities.dropFirst().map { $0 }
        var chain = first.segments
        guard !chain.isEmpty, !first.isClosed else { throw Failure("Closed objects cannot be joined.") }
        var progress = true
        while progress, !remaining.isEmpty {
            progress = false
            for (k, e) in remaining.enumerated() {
                let segs = e.segments
                guard let s = segs.first, let t = segs.last, !e.isClosed else { continue }
                if s.start.distance(to: chain.last!.end) < tolerance { chain.append(contentsOf: segs) }
                else if t.end.distance(to: chain.last!.end) < tolerance { chain.append(contentsOf: segs.reversed().map(\.reversedSegment)) }
                else if t.end.distance(to: chain.first!.start) < tolerance { chain.insert(contentsOf: segs, at: 0) }
                else if s.start.distance(to: chain.first!.start) < tolerance { chain.insert(contentsOf: segs.reversed().map(\.reversedSegment), at: 0) }
                else { continue }
                remaining.remove(at: k); progress = true; break
            }
        }
        guard remaining.isEmpty else { throw Failure("\(remaining.count) object(s) do not connect end to end.") }
        // Merge collinear lines and co-circular arcs.
        var merged: [CurveSegment] = []
        for s in chain {
            if let last = merged.last, let m = mergeable(last, s) { merged[merged.count - 1] = m } else { merged.append(s) }
        }
        var out = CurveSegment.entity(from: merged, like: first) ?? first
        out.id = first.id
        return out
    }

    static func mergeable(_ a: CurveSegment, _ b: CurveSegment) -> CurveSegment? {
        switch (a, b) {
        case (.line(let p, let q), .line(_, let r)):
            if abs((q - p).normalized.cross((r - q).normalized)) < 1e-9, (q - p).dot(r - q) > 0 { return .line(p, r) }
        case (.arc(let g1, let r1), .arc(let g2, let r2)):
            if r1 == r2, g1.center.distance(to: g2.center) < 1e-7, abs(g1.radius - g2.radius) < 1e-7 {
                let total = g1.sweep + g2.sweep
                if total >= 2 * .pi - 1e-7 { return .arc(ArcGeometry(center: g1.center, radius: g1.radius, startAngle: 0, endAngle: 2 * .pi), reversed: false) }
                if r1 { return .arc(ArcGeometry(center: g1.center, radius: g1.radius, startAngle: g2.startAngle, endAngle: g1.endAngle), reversed: true) }
                return .arc(ArcGeometry(center: g1.center, radius: g1.radius, startAngle: g1.startAngle, endAngle: g2.endAngle), reversed: false)
            }
        default: break
        }
        return nil
    }

    /// EXPLODE a polyline into lines and arcs.
    public static func explode(_ e: DrawingEntity) -> [DrawingEntity] {
        guard case .polyline = e.geometry else { return [e] }
        return e.segments.compactMap { CurveSegment.entity(from: [$0], like: e) }
    }

    /// REVERSE the direction of a line or polyline.
    public static func reverse(_ e: DrawingEntity) -> DrawingEntity {
        var out = e
        switch e.geometry {
        case .line(let a, let b): out.geometry = .line(start: b, end: a)
        case .polyline:
            let chain = e.segments.reversed().map(\.reversedSegment)
            if let r = CurveSegment.entity(from: chain, like: e) { out.geometry = r.geometry }
        default: break
        }
        return out
    }

    // MARK: Lengthen

    /// LENGTHEN by a signed delta at the end nearest `pick`.
    public static func lengthen(_ e: DrawingEntity, delta: Double, pick: Point2D) throws -> DrawingEntity {
        var segs = e.segments
        guard !segs.isEmpty, !e.isClosed else { throw Failure("\(e.typeName) cannot be lengthened.") }
        let atEnd = pick.distance(to: e.endPoint!) < pick.distance(to: e.startPoint!)
        let idx = atEnd ? segs.count - 1 : 0
        let s = atEnd ? segs[idx] : segs[idx].reversedSegment
        guard s.length + delta > 1e-9 else { throw Failure("Delta would remove the segment.") }
        let ns: CurveSegment
        switch s {
        case .line(let a, let b):
            ns = .line(a, b + (b - a).normalized * delta)
        case .arc(let g, let rev):
            let da = delta / g.radius
            if rev { ns = .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: g.startAngle - da, endAngle: g.endAngle), reversed: true) }
            else { ns = .arc(ArcGeometry(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle + da), reversed: false) }
        }
        segs[idx] = atEnd ? ns : ns.reversedSegment
        var out = CurveSegment.entity(from: segs, like: e) ?? e
        out.id = e.id
        return out
    }

    // MARK: Divide / Measure

    /// DIVIDE: `count` equal parts → count-1 interior points (plus ends for closed objects).
    public static func dividePoints(_ e: DrawingEntity, count: Int) -> [Point2D] {
        guard count >= 2 else { return [] }
        let total = e.length
        return (1..<count).map { pointAlong(e, distance: total * Double($0) / Double(count)) }.compactMap { $0 }
    }

    /// MEASURE: points every `interval` from the start.
    public static func measurePoints(_ e: DrawingEntity, interval: Double) -> [Point2D] {
        guard interval > 0 else { return [] }
        let total = e.length
        var out: [Point2D] = []
        var d = interval
        while d < total - 1e-9, out.count < 10_000 {
            if let p = pointAlong(e, distance: d) { out.append(p) }
            d += interval
        }
        return out
    }

    public static func pointAlong(_ e: DrawingEntity, distance: Double) -> Point2D? {
        var remaining = distance
        for s in e.segments {
            let l = s.length
            if remaining <= l { return s.point(at: l > 0 ? remaining / l : 0) }
            remaining -= l
        }
        return e.endPoint
    }

    // MARK: PEDIT

    /// Inserts a vertex on the polyline segment nearest `p` (Insert PI).
    public static func insertVertex(_ e: DrawingEntity, at p: Point2D) -> DrawingEntity {
        guard case .polyline(var v, let closed) = e.geometry, v.count >= 2 else { return e }
        let segs = CurveSegment.segments(of: v, closed: closed)
        guard let cp = closestChainParam(segs, to: p) else { return e }
        let q = segs[cp.segment].point(at: cp.t)
        // Split the bulge proportionally.
        let b = v[cp.segment].bulge
        if abs(b) > 1e-12 {
            let sweep = 4 * atan(abs(b))
            let b1 = tan(sweep * cp.t / 4) * (b > 0 ? 1 : -1), b2 = tan(sweep * (1 - cp.t) / 4) * (b > 0 ? 1 : -1)
            v[cp.segment].bulge = b1
            v.insert(PolylineVertex(q, bulge: b2), at: cp.segment + 1)
        } else {
            v.insert(PolylineVertex(q), at: cp.segment + 1)
        }
        var out = e; out.geometry = .polyline(vertices: v, closed: closed); return out
    }

    /// Removes the polyline vertex nearest `p` (Delete PI).
    public static func deleteVertex(_ e: DrawingEntity, near p: Point2D) -> DrawingEntity? {
        guard case .polyline(var v, let closed) = e.geometry, v.count >= 3 else { return nil }
        guard let i = v.indices.min(by: { v[$0].point.distance(to: p) < v[$1].point.distance(to: p) }) else { return nil }
        v.remove(at: i)
        var out = e; out.geometry = .polyline(vertices: v, closed: closed); return out
    }

    /// Converts lines/arcs to a polyline and toggles closed (PEDIT Close/Open).
    public static func setClosed(_ e: DrawingEntity, _ closed: Bool) -> DrawingEntity {
        var out = e
        switch e.geometry {
        case .polyline(let v, _): out.geometry = .polyline(vertices: v, closed: closed)
        case .line, .arc:
            let (v, _) = CurveSegment.polylineVertices(e.segments)
            out.geometry = .polyline(vertices: v, closed: closed)
        default: break
        }
        return out
    }
}
