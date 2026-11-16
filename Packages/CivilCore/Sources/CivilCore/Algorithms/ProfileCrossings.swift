import Foundation

/// Something that crosses the line a profile is cut along: a pipe, a
/// structure the line passes through, a superline, another alignment, a lot
/// line or plain linework (Civil 3D draws crossing pipes in a profile view
/// and projects other objects to it one at a time; here every crossing is
/// found from the plan).
public struct ProfileCrossing: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case pipe, structure, superline, alignment, parcel, linework

        public var title: String {
            switch self {
            case .pipe: return "Pipes"
            case .structure: return "Structures"
            case .superline: return "Superlines"
            case .alignment: return "Alignments"
            case .parcel: return "Lot lines"
            case .linework: return "Linework"
            }
        }
    }

    public var id: String
    public var kind: Kind
    /// The pipe run, structure, superline, alignment, parcel or drawing entity.
    public var objectID: UUID
    /// The pipe network or site it belongs to.
    public var containerID: UUID?
    public var name: String
    /// The pipe's size and material, the pipe network of a structure, the layer of linework.
    public var detail: String
    /// Where along the profile: the alignment's station, or the distance along a quick profile's line.
    public var station: Double
    public var location: Point2D
    /// The pipe's invert, a structure's sump, a superline's or 3D line's elevation, the crossing
    /// alignment's design grade; nil when the object has no elevation of its own.
    public var elevation: Double?
    /// A pipe's inside crown, a structure's rim.
    public var top: Double?
    /// Size measured along the profile: a pipe's inside span stretched by the skew, a structure's footprint.
    public var width: Double = 0
    /// Pipe wall thickness.
    public var wall: Double = 0
    /// A round pipe (drawn as an ellipse) or a round structure.
    public var round: Bool = false
    /// Angle between the profile's line and the object where they meet, in degrees (90 = square across).
    public var skew: Double = 90
    /// The pipe type's colour index.
    public var color: Int?
    /// The station on the crossing alignment.
    public var otherStation: Double?
}

public enum ProfileCrossings {
    public struct Options: Sendable {
        public var kinds: Set<ProfileCrossing.Kind>
        /// Pipe networks already drawn lengthwise in the profile: their structures are left out, and their
        /// pipes count as crossing only when they meet the profile at `alongSkew` degrees or more.
        public var along: Set<UUID>
        public var alongSkew: Double
        /// The alignment the profile belongs to, which does not cross itself.
        public var excludingAlignment: UUID?

        public init(kinds: Set<ProfileCrossing.Kind> = Set(ProfileCrossing.Kind.allCases), along: Set<UUID> = [], alongSkew: Double = 30, excludingAlignment: UUID? = nil) {
            self.kinds = kinds
            self.along = along
            self.alongSkew = alongSkew
            self.excludingAlignment = excludingAlignment
        }
    }

    /// The widest a skewed pipe is drawn, in pipe spans: a pipe running nearly along the profile would
    /// otherwise stretch without limit.
    public static let widestSkewedPipe = 8.0

    /// How far either way along an object it is followed from where it meets the profile's line, and how
    /// near that line it must stay to be running along it instead of crossing: the alignment a quick
    /// profile was made from, or a pipe drawn down the centreline, is not a crossing.
    public static let alongReach = 5.0, alongTolerance = 0.1

    /// Crossings of an alignment's profile, by station.
    public static func find(alignment: Alignment, geometry g: AlignmentGeometry, project: Project, options: Options = Options()) -> [ProfileCrossing] {
        var o = options
        o.excludingAlignment = alignment.id
        return find(path: PolylinePath(g.polyline(chordTolerance: 0.005)), project: project, options: o) { p, _ in
            // The station and direction on the true curve, not on the chords it was cut with.
            guard let s = g.stationOffset(of: p)?.station else { return nil }
            return (s, g.point(at: s)?.direction)
        }
    }

    /// Crossings of a quick profile's line, by distance along it.
    public static func find(path: PolylinePath, project: Project, options: Options = Options()) -> [ProfileCrossing] {
        find(path: path, project: project, options: options) { _, d in (d, nil) }
    }

    /// `locate` turns a crossing point and its distance along the path into the profile's station there, with
    /// the profile's direction when it is known better than the path's leg gives it.
    static func find(path: PolylinePath, project p: Project, options o: Options, locate: (Point2D, Double) -> (station: Double, direction: Vector2D?)?) -> [ProfileCrossing] {
        guard path.isValid, let reach = Bounds2D(points: path.points) else { return [] }
        var out: [ProfileCrossing] = []
        var seen: [UUID: [Point2D]] = [:]
        let legs: [(a: Point2D, b: Point2D, box: Bounds2D, start: Double)] = (0..<(path.points.count - 1)).map {
            (path.points[$0], path.points[$0 + 1], Bounds2D(points: [path.points[$0], path.points[$0 + 1]])!, path.stations[$0])
        }

        /// The point `d` along an object's pieces from a spot on one of them (back when negative): the
        /// object's end when it stops sooner, nil when the spot is that end.
        func walk(_ segs: [CurveSegment], closed: Bool, from index: Int, _ u: Double, by d: Double) -> Point2D? {
            let forward = d > 0
            var i = index, u = u, left = abs(d), moved = 0.0
            for _ in 0...segs.count {
                let length = segs[i].length
                let room = (forward ? 1 - u : u) * length
                if room >= left { return segs[i].point(at: forward ? u + left / length : u - left / length) }
                left -= room; moved += room
                var next = forward ? i + 1 : i - 1
                if next < 0 || next >= segs.count {
                    guard closed else { return moved > 1e-9 ? (forward ? segs[i].end : segs[i].start) : nil }
                    next = (next + segs.count) % segs.count
                }
                i = next; u = forward ? 0 : 1
            }
            return forward ? segs[i].end : segs[i].start
        }

        /// Where an object (its pieces in order) meets the path: the point, the piece and the parameter
        /// along it, the profile's station and the skew in degrees. A point met twice (at a vertex shared
        /// by two legs or two pieces) counts once, and one where the object only runs along the path not at all.
        func hits(_ segs: [CurveSegment], closed: Bool = false, of id: UUID) -> [(point: Point2D, index: Int, u: Double, station: Double, skew: Double)] {
            var found: [(Point2D, Int, Double, Double, Double)] = []
            for (index, seg) in segs.enumerated() {
                let box = seg.bounds
                guard overlap(box, reach) else { continue }
                for leg in legs where overlap(box, leg.box) {
                    for hit in CadGeometry.intersections(.line(leg.a, leg.b), seg) {
                        if seen[id, default: []].contains(where: { $0.distance(to: hit.point) < 1e-6 }) { continue }
                        seen[id, default: []].append(hit.point)
                        let u = max(0, min(1, hit.u))
                        let sides = [alongReach, -alongReach].compactMap { walk(segs, closed: closed, from: index, u, by: $0) }
                        guard sides.contains(where: { abs(path.stationOffset(of: $0)?.offset ?? 0) >= alongTolerance }) else { continue }
                        guard let at = locate(hit.point, leg.start + leg.a.distance(to: hit.point)) else { continue }
                        let dir = at.direction ?? (leg.b - leg.a).normalized
                        let sine = min(abs(dir.cross(seg.tangent(at: u))), 1)
                        found.append((hit.point, index, u, at.station, asin(sine) * 180 / .pi))
                    }
                }
            }
            return found
        }
        func add(_ c: ProfileCrossing) { out.append(c) }
        /// An object's vertices as its pieces, without the ones of no length.
        func pieces(_ pts: [Point3D], closed: Bool = false) -> [(a: Point3D, b: Point3D)] {
            let ring = closed && pts.count > 1 ? pts + [pts[0]] : pts
            return (1..<max(ring.count, 1)).compactMap { ring[$0 - 1].plan.distance(to: ring[$0].plan) > 1e-9 ? (ring[$0 - 1], ring[$0]) : nil }
        }

        // Pipes and the structures the path passes through.
        for n in p.pipeNetworks where !p.isHidden(n.id) {
            let along = o.along.contains(n.id)
            if o.kinds.contains(.pipe) {
                for r in n.runs where r.points.count >= 2 {
                    let t = p.pipeCatalog.type(id: r.pipeTypeID)
                    let span = t?.innerDiameter ?? 0.3, rise = t?.insideRise ?? 0.3
                    let legsOfRun = pieces(r.points)
                    for h in hits(legsOfRun.map { .line($0.a.plan, $0.b.plan) }, of: r.id) {
                        if along, h.skew < o.alongSkew - 1e-6 { continue }
                        let (a, b) = legsOfRun[h.index]
                        let invert = a.z + (b.z - a.z) * h.u
                        let stretch = min(1 / max(sin(h.skew * .pi / 180), 1e-6), widestSkewedPipe)
                        var c = ProfileCrossing(id: "\(r.id.uuidString)-\(out.count)", kind: .pipe, objectID: r.id, containerID: n.id, name: r.name, detail: [t?.sizeLabel, t?.material].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "), station: h.station, location: h.point, elevation: invert, top: invert + rise)
                        c.width = span * stretch
                        c.wall = t?.wallThickness ?? 0
                        c.round = (t?.shape ?? .circular) != .rectangular
                        c.skew = h.skew
                        c.color = t?.color
                        add(c)
                    }
                }
            }
            if o.kinds.contains(.structure), !along {
                for s in n.structures {
                    guard overlap(Bounds2D(points: [s.location])!.expanded(by: 50), reach), let so = path.stationOffset(of: s.location) else { continue }
                    let foot = p.structureCatalog.type(id: s.structureTypeID).map { p.structureCatalog.footprint(of: $0) }
                    let size = foot.map { max($0.length, $0.width) } ?? 0.6
                    guard abs(so.offset) <= size / 2, let (q, _) = path.point(at: so.station), let st = locate(q, so.station)?.station else { continue }
                    let sump = n.sumpElevation(of: s, catalog: p.structureCatalog)
                    // From the bottom to the top of what it is made of (a buried fitting stops at the pipe).
                    let reach = p.structureCatalog.type(id: s.structureTypeID).map { p.structureCatalog.extent(of: $0, rim: s.rimElevation, sump: sump) } ?? (top: s.rimElevation, bottom: sump)
                    var c = ProfileCrossing(id: "\(s.id.uuidString)-\(out.count)", kind: .structure, objectID: s.id, containerID: n.id, name: s.name, detail: n.name, station: st, location: s.location, elevation: reach.bottom, top: reach.top)
                    c.width = foot?.length ?? size
                    c.round = foot?.round ?? true
                    add(c)
                }
            }
        }

        // Superlines, at the elevation they have where they cross.
        if o.kinds.contains(.superline) {
            for site in p.sites {
                for fl in site.featureLines where fl.points.count >= 2 {
                    let sides = pieces(fl.points, closed: fl.closed)
                    for h in hits(sides.map { .line($0.a.plan, $0.b.plan) }, closed: fl.closed, of: fl.id) {
                        let (a, b) = sides[h.index]
                        var c = ProfileCrossing(id: "\(fl.id.uuidString)-\(out.count)", kind: .superline, objectID: fl.id, containerID: site.id, name: fl.name, detail: fl.style, station: h.station, location: h.point, elevation: a.z + (b.z - a.z) * h.u)
                        c.skew = h.skew
                        add(c)
                    }
                }
            }
        }

        // Other alignments, at their design grade when they have one.
        if o.kinds.contains(.alignment) {
            for a in p.alignments where a.id != o.excludingAlignment && !p.isHidden(a.id) {
                let g = AlignmentGeometry(alignment: a)
                guard g.length > 0 else { continue }
                let line = pieces(g.polyline(chordTolerance: 0.005).map { Point3D(x: $0.x, y: $0.y, z: 0) })
                let design = a.profiles.first { $0.kind == .layout }
                for h in hits(line.map { .line($0.a.plan, $0.b.plan) }, of: a.id) {
                    let theirs = g.stationOffset(of: h.point)?.station
                    var c = ProfileCrossing(id: "\(a.id.uuidString)-\(out.count)", kind: .alignment, objectID: a.id, name: a.name, detail: design?.name ?? "", station: h.station, location: h.point, elevation: theirs.flatMap { at in design.flatMap { ProfileGeometry.elevation(of: $0, at: at) } })
                    c.skew = h.skew
                    c.otherStation = theirs
                    add(c)
                }
            }
        }

        // Lot lines: a line shared by two parcels is one crossing named for both.
        if o.kinds.contains(.parcel) {
            var lots: [ProfileCrossing] = []
            for site in p.sites {
                for parcel in site.parcels where parcel.vertices.count >= 2 {
                    let name = parcel.name.isEmpty ? "Parcel \(parcel.number)" : parcel.name
                    let sides = pieces(parcel.vertices.map { Point3D(x: $0.x, y: $0.y, z: 0) }, closed: true)
                    for h in hits(sides.map { .line($0.a.plan, $0.b.plan) }, closed: true, of: parcel.id) {
                        if let j = lots.firstIndex(where: { $0.location.distance(to: h.point) < 1e-4 }) {
                            if !lots[j].name.components(separatedBy: " / ").contains(name) { lots[j].name += " / " + name }
                            continue
                        }
                        var c = ProfileCrossing(id: "\(parcel.id.uuidString)-\(out.count + lots.count)", kind: .parcel, objectID: parcel.id, containerID: site.id, name: name, detail: "Lot line", station: h.station, location: h.point)
                        c.skew = h.skew
                        lots.append(c)
                    }
                }
            }
            out += lots
        }

        // Lines, polylines, arcs and circles on layers that are showing; one with an elevation gets it.
        if o.kinds.contains(.linework) {
            let showing = p.visibleLayerNames
            for e in p.entities where showing.contains(e.layer.lowercased()) && !p.isHidden(e.id) {
                switch e.geometry {
                case .line, .polyline, .arc, .circle: break
                default: continue
                }
                guard let b = e.bounds, overlap(b, reach) else { continue }
                for h in hits(e.segments, closed: e.isClosed, of: e.id) {
                    var c = ProfileCrossing(id: "\(e.id.uuidString)-\(out.count)", kind: .linework, objectID: e.id, name: e.layer, detail: e.typeName, station: h.station, location: h.point, elevation: abs(e.elevation) > 1e-9 ? e.elevation : nil)
                    c.skew = h.skew
                    c.color = e.color
                    add(c)
                }
            }
        }
        return out.sorted { ($0.station, $0.id) < ($1.station, $1.id) }
    }

    private static func overlap(_ a: Bounds2D, _ b: Bounds2D) -> Bool {
        a.minX <= b.maxX + 1e-9 && b.minX <= a.maxX + 1e-9 && a.minY <= b.maxY + 1e-9 && b.minY <= a.maxY + 1e-9
    }
}
