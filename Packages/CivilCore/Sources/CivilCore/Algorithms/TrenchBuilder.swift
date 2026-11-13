import Foundation

// MARK: - Cross-section

/// The trench template applied at one station of a pipe run: the layer
/// boundaries in offset/elevation, the ground across the trench and the
/// end areas of each material.
public struct TrenchSection: Sendable {
    public var station: Double
    public var origin: Point2D
    /// Direction of the run at the station (offsets are to its right).
    public var direction: Vector2D
    /// Mitre factor applied to half-widths at a bend so the edges stay continuous.
    public var mitre: Double
    public var invert: Double
    public var pipeOuterWidth: Double
    public var pipeOuterHeight: Double
    public var bottomZ: Double
    public var beddingTopZ: Double
    public var pipeZoneTopZ: Double
    /// Ground elevation at the centreline (pipe-zone top when no surface covers it).
    public var gradeZ: Double
    public var bottomHalfWidth: Double
    public var beddingTopHalfWidth: Double
    public var pipeZoneTopHalfWidth: Double
    public var gradeHalfWidth: Double
    /// Ground sampled across the trench (offset, elevation).
    public var ground: [SectionSample]
    public var beddingArea: Double
    /// Pipe zone net of the pipe.
    public var pipeZoneArea: Double
    public var pipeArea: Double
    public var backfillArea: Double
    public var excavationArea: Double { beddingArea + pipeZoneArea + pipeArea + backfillArea }
    /// Whether no volume is integrated from this section to the next (a structure box sits between).
    public var gapAfter: Bool = false

    /// Plan point at an offset (right positive), mitred at bends.
    public func point(offset: Double, z: Double) -> Point3D {
        let right = Vector2D(dx: direction.dy, dy: -direction.dx)
        let q = origin + right * (offset * mitre)
        return Point3D(x: q.x, y: q.y, z: z)
    }

    /// Trench wall / floor elevation at an offset, for the backfill polygon.
    func floor(at x: Double, template t: TrenchTemplate) -> Double {
        let ax = abs(x)
        if ax <= pipeZoneTopHalfWidth { return pipeZoneTopZ }
        if t.backfill.sideSlope > 1e-9 { return min(pipeZoneTopZ + (ax - pipeZoneTopHalfWidth) / t.backfill.sideSlope, gradeZ) }
        return gradeZ
    }
}

/// Builds trench cross-sections, volumes, material totals and the trench
/// surfaces (bottom, bedding top, pipe zone top) for a pipe network.
public enum TrenchBuilder {
    public struct Volumes: Hashable, Sendable {
        public var bedding = 0.0
        /// Pipe zone net of the pipe.
        public var pipeZone = 0.0
        public var pipe = 0.0
        public var backfill = 0.0
        public var excavation: Double { bedding + pipeZone + pipe + backfill }
        public init() {}
        static func + (a: Volumes, b: Volumes) -> Volumes { var v = a; v.bedding += b.bedding; v.pipeZone += b.pipeZone; v.pipe += b.pipe; v.backfill += b.backfill; return v }
    }

    public struct RunQuantities: Identifiable, Sendable {
        public var id: UUID
        public var name: String
        public var typeName: String
        public var length: Double
        public var sections: [TrenchSection]
        public var volumes: Volumes
    }

    public struct StructureQuantities: Identifiable, Sendable {
        public var id: UUID
        public var name: String
        public var typeName: String
        public var location: Point2D
        public var rotation: Double
        /// Half-sizes of the excavation box along the structure's x and y.
        public var halfLength: Double
        public var halfWidth: Double
        public var bottomZ: Double
        public var sumpZ: Double
        public var gradeZ: Double
        public var volumes: Volumes
        public var boxArea: Double { 4 * halfLength * halfWidth }
        /// Box corners in plan, counter-clockwise.
        public var corners: [Point2D] {
            let r = rotation * .pi / 180
            let ux = Vector2D(dx: cos(r), dy: sin(r)), uy = Vector2D(dx: -sin(r), dy: cos(r))
            return [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)].map { location + ux * (halfLength * $0.0) + uy * (halfWidth * $0.1) }
        }
    }

    public struct MaterialTotal: Identifiable, Sendable {
        public var id: String { layer.name }
        public var layer: TrenchLayer
        /// Volume in drawing units cubed.
        public var volume: Double
        /// Volume in the reporting unit (cubic yards or cubic metres).
        public func reportVolume(_ u: QuantityUnits) -> Double { u.volume(volume) }
        /// Tons from the layer's unit weight (per reporting volume unit).
        public func tons(_ u: QuantityUnits) -> Double? { u.tons(volume, unitWeight: layer.unitWeight) }
        /// Cost from the layer's unit cost (per reporting volume unit).
        public func cost(_ u: QuantityUnits) -> Double? { layer.unitCost.map { $0 * u.volume(volume) } }
    }

    public struct Model: Sendable {
        public var networkName: String
        public var template: TrenchTemplate
        public var groundName: String?
        public var runs: [RunQuantities] = []
        public var structures: [StructureQuantities] = []
        public var warnings: [String] = []
        public var bottom: TinSurface?
        public var beddingTop: TinSurface?
        public var pipeZoneTop: TinSurface?

        public var totals: Volumes { (runs.map(\.volumes) + structures.map(\.volumes)).reduce(Volumes(), +) }
        public var materials: [MaterialTotal] {
            let t = totals
            return [MaterialTotal(layer: template.bedding, volume: t.bedding), MaterialTotal(layer: template.pipeZone, volume: t.pipeZone), MaterialTotal(layer: template.backfill, volume: t.backfill)]
        }
        public func totalCost(_ u: QuantityUnits) -> Double? {
            let costs = materials.compactMap { $0.cost(u) }
            return costs.isEmpty ? nil : costs.reduce(0, +)
        }
        public func totalTons(_ u: QuantityUnits) -> Double? {
            let tons = materials.compactMap { $0.tons(u) }
            return tons.isEmpty ? nil : tons.reduce(0, +)
        }
        public var surfaces: [TinSurface] { [bottom, beddingTop, pipeZoneTop].compactMap { $0 } }

        /// Comma-separated text of the report: volumes in the drawing's usual unit (cubic yards in foot
        /// drawings, cubic metres in metric ones), tonnage from the layers' unit weights.
        public func csv(unit: LinearUnit) -> String { csv(QuantityUnits(unit)) }

        /// The same with volumes in the unit `q` reports in. Unit weights and costs stay per cubic yard or cubic
        /// metre, which is how they are entered.
        public func csv(_ q: QuantityUnits) -> String {
            let u = q.linear.abbreviation
            let v = q.reportedLabel
            var s = "Trench materials — \(networkName) (\(template.name))\n"
            s += "\nRuns\nRun,Pipe type,Length (\(u)),Bedding (\(v)),Pipe zone (\(v)),Backfill (\(v)),Excavation (\(v))\n"
            for r in runs { s += "\(csvField(r.name)),\(csvField(r.typeName)),\(f(r.length)),\(f(q.reported(r.volumes.bedding))),\(f(q.reported(r.volumes.pipeZone))),\(f(q.reported(r.volumes.backfill))),\(f(q.reported(r.volumes.excavation)))\n" }
            s += "\nStructures\nStructure,Type,Box (\(u)²),Depth (\(u)),Bedding (\(v)),Backfill (\(v)),Excavation (\(v))\n"
            for st in structures { s += "\(csvField(st.name)),\(csvField(st.typeName)),\(f(st.boxArea)),\(f(st.gradeZ - st.bottomZ)),\(f(q.reported(st.volumes.bedding))),\(f(q.reported(st.volumes.backfill))),\(f(q.reported(st.volumes.excavation)))\n" }
            s += "\nMaterials\nLayer,Material,Grade,Volume (\(v)),Unit weight (\(q.densityLabel)),Weight (\(q.weightLabel)),Unit cost (per \(q.volumeLabel)),Cost\n"
            for m in materials { s += "\(csvField(m.layer.name)),\(csvField(m.layer.material)),\(csvField(m.layer.grade)),\(f(q.reported(m.volume))),\(m.layer.unitWeight.map { f($0) } ?? ""),\(m.tons(q).map { f($0) } ?? ""),\(m.layer.unitCost.map { f($0) } ?? ""),\(m.cost(q).map { f($0) } ?? "")\n" }
            s += "Total excavation,,,\(f(q.reported(totals.excavation))),,\(totalTons(q).map { f($0) } ?? ""),,\(totalCost(q).map { f($0) } ?? "")\n"
            return s
        }
        private func f(_ v: Double) -> String { String(format: "%.2f", v) }
    }

    /// Surface ids are stable per network, so rebuilding replaces the surfaces.
    public static func surfaceID(network: UUID, tag: String) -> UUID { PipeNetwork.stableID("trench|\(network.uuidString)|\(tag)") }
    public static func surfaceNames(network: String) -> (bottom: String, beddingTop: String, pipeZoneTop: String) {
        ("\(network) Trench Bottom", "\(network) Bedding Top", "\(network) Pipe Zone Top")
    }

    // MARK: Build

    public static func build(network n: PipeNetwork, template t: TrenchTemplate, project p: Project, ground: SurfaceQuery?) -> Model {
        var m = Model(networkName: n.name, template: t, groundName: ground?.surface.name)
        if ground == nil { m.warnings.append("No surface: trench tops are taken at the pipe zone top (no backfill).") }
        // Structure boxes first, so runs can leave gaps for them.
        var boxes: [(id: UUID, location: Point2D, halfExtent: Double)] = []
        for s in n.structures {
            guard let type = p.structureCatalog.type(id: s.structureTypeID) else { continue }
            let fp = p.structureCatalog.footprint(of: type)
            guard fp.length > 0 || fp.width > 0 else { continue }   // null structures (bends) have no box
            let hl = fp.length / 2 + t.structureClearance, hw = fp.width / 2 + t.structureClearance
            let sump = n.sumpElevation(of: s, catalog: p.structureCatalog)
            let bottomZ = sump - t.beddingDepth
            var sq = StructureQuantities(id: s.id, name: s.name, typeName: type.name, location: s.location, rotation: s.rotation, halfLength: hl, halfWidth: hw, bottomZ: bottomZ, sumpZ: sump, gradeZ: s.rimElevation, volumes: Volumes())
            if let g = ground {
                let zs = sq.corners.compactMap { g.elevation(at: $0) }
                if !zs.isEmpty { sq.gradeZ = zs.reduce(0, +) / Double(zs.count) }
            }
            let footprintArea = fp.round ? .pi * fp.length * fp.length / 4 : fp.length * fp.width
            sq.volumes.bedding = sq.boxArea * t.beddingDepth
            let solid = footprintArea * max(s.rimElevation - sump, 0)
            sq.volumes.backfill = max(sq.boxArea * max(sq.gradeZ - sump, 0) - solid, 0)
            m.structures.append(sq)
            boxes.append((s.id, s.location, max(hl, hw)))
        }
        for r in n.runs {
            guard r.points.count >= 2, let type = p.pipeCatalog.type(id: r.pipeTypeID) else { continue }
            var rq = RunQuantities(id: r.id, name: r.name, typeName: type.name, length: r.length, sections: [], volumes: Volumes())
            rq.sections = sections(run: r, type: type, template: t, ground: ground, boxes: boxes)
            rq.volumes = integrate(rq.sections)
            if rq.sections.contains(where: { $0.gradeZ <= $0.pipeZoneTopZ + 1e-9 }), ground != nil { m.warnings.append("\(r.name): the pipe zone reaches above the surface at some stations.") }
            m.runs.append(rq)
        }
        let names = surfaceNames(network: n.name)
        m.bottom = surface(m, layer: .bottom, name: names.bottom, id: surfaceID(network: n.id, tag: "bottom"))
        m.beddingTop = surface(m, layer: .beddingTop, name: names.beddingTop, id: surfaceID(network: n.id, tag: "bedding-top"))
        m.pipeZoneTop = surface(m, layer: .pipeZoneTop, name: names.pipeZoneTop, id: surfaceID(network: n.id, tag: "pipe-zone-top"))
        return m
    }

    /// Stations along the run: vertices and the interval, minus those inside
    /// a structure's box, with the box edges added as stations.
    static func sections(run r: PipeRun, type: PipeType, template t: TrenchTemplate, ground: SurfaceQuery?, boxes: [(id: UUID, location: Point2D, halfExtent: Double)]) -> [TrenchSection] {
        let pts = r.points
        var vs: [Double] = [0]
        for i in 1..<pts.count { vs.append(vs[i - 1] + pts[i - 1].plan.distance(to: pts[i].plan)) }
        let total = vs.last!
        guard total > 1e-9 else { return [] }
        var stations: [(s: Double, vertex: Bool)] = vs.map { ($0, true) }
        if t.stationInterval > 1e-9 {
            var s = t.stationInterval
            while s < total - 1e-9 { stations.append((s, false)); s += t.stationInterval }
        }
        // Boxes on this run: a structure sitting on a vertex.
        var gaps: [(lo: Double, hi: Double)] = []
        for b in boxes {
            for (i, p) in pts.enumerated() where p.plan.distance(to: b.location) <= PipeNetwork.connectionTolerance {
                let lo = vs[i] - b.halfExtent, hi = vs[i] + b.halfExtent
                gaps.append((lo, hi))
                if lo > 1e-9 { stations.append((lo, false)) }
                if hi < total - 1e-9 { stations.append((hi, false)) }
            }
        }
        stations = stations.filter { st in !gaps.contains { st.s > $0.lo + 1e-9 && st.s < $0.hi - 1e-9 } }
        stations.sort { $0.s < $1.s }
        var dedup: [(s: Double, vertex: Bool)] = []
        for st in stations { if let l = dedup.last, abs(l.s - st.s) < 1e-6 { if st.vertex { dedup[dedup.count - 1].vertex = true } } else { dedup.append(st) } }
        var out: [TrenchSection] = []
        for st in dedup {
            // Segment containing the station.
            var i = 0
            while i < vs.count - 2 && vs[i + 1] < st.s - 1e-9 { i += 1 }
            let len = vs[i + 1] - vs[i]
            let u = len > 1e-12 ? max(0, min(1, (st.s - vs[i]) / len)) : 0
            let q = pts[i].plan.interpolated(to: pts[i + 1].plan, t: u)
            let z = pts[i].z + (pts[i + 1].z - pts[i].z) * u
            var d = (pts[i + 1].plan - pts[i].plan).normalized
            var mitre = 1.0
            if st.vertex, let vi = vs.firstIndex(where: { abs($0 - st.s) < 1e-6 }), vi > 0, vi < pts.count - 1 {
                let d0 = (pts[vi].plan - pts[vi - 1].plan).normalized, d1 = (pts[vi + 1].plan - pts[vi].plan).normalized
                let bis = (d0 + d1).normalized
                if bis.length > 1e-9 {
                    d = bis
                    let c = max(abs(bis.dot(d1)), 0.5)
                    mitre = 1 / c
                }
            }
            var sec = section(station: st.s, origin: q, direction: d, mitre: mitre, invert: z, type: type, template: t, ground: ground)
            sec.gapAfter = gaps.contains { abs($0.lo - st.s) < 1e-6 }
            out.append(sec)
        }
        return out
    }

    /// The template at one station.
    public static func section(station: Double, origin: Point2D, direction: Vector2D, mitre: Double = 1, invert: Double, type: PipeType, template t: TrenchTemplate, ground: SurfaceQuery?) -> TrenchSection {
        let od = type.outerDiameter, oh = type.outerHeight
        let outsideBottom = invert - type.wallThickness
        let bottomZ = outsideBottom - t.beddingDepth
        let beddingTopZ = outsideBottom
        let pipeZoneTopZ = outsideBottom + oh + t.pipeZoneCover
        let bottomHW = od / 2 + t.clearance
        let beddingTopHW = bottomHW + t.bedding.sideSlope * t.beddingDepth
        let pipeZoneTopHW = beddingTopHW + t.pipeZone.sideSlope * (pipeZoneTopZ - beddingTopZ)
        let right = Vector2D(dx: direction.dy, dy: -direction.dx)
        let gradeZ = ground?.elevation(at: origin) ?? pipeZoneTopZ
        let backfillH = max(gradeZ - pipeZoneTopZ, 0)
        let gradeHW = pipeZoneTopHW + t.backfill.sideSlope * backfillH
        let pipeArea: Double
        switch type.shape {
        case .circular: pipeArea = .pi * od * od / 4
        case .rectangular: pipeArea = od * oh
        case .elliptical: pipeArea = .pi * od * oh / 4
        }
        var sec = TrenchSection(station: station, origin: origin, direction: direction, mitre: mitre, invert: invert, pipeOuterWidth: od, pipeOuterHeight: oh, bottomZ: bottomZ, beddingTopZ: beddingTopZ, pipeZoneTopZ: pipeZoneTopZ, gradeZ: gradeZ, bottomHalfWidth: bottomHW, beddingTopHalfWidth: beddingTopHW, pipeZoneTopHalfWidth: pipeZoneTopHW, gradeHalfWidth: gradeHW, ground: [], beddingArea: 0, pipeZoneArea: 0, pipeArea: pipeArea, backfillArea: 0)
        sec.beddingArea = (bottomHW + beddingTopHW) * t.beddingDepth
        sec.pipeZoneArea = max((beddingTopHW + pipeZoneTopHW) * (pipeZoneTopZ - beddingTopZ) - pipeArea, 0)
        // Ground across the trench, then the backfill polygon between the trench floor/walls and the ground.
        var xs: [Double] = [-gradeHW, -pipeZoneTopHW, 0, pipeZoneTopHW, gradeHW]
        let step = max(min(0.25, gradeHW / 4), 1e-3)
        var x = -gradeHW + step
        while x < gradeHW - 1e-9 { xs.append(x); x += step }
        xs = Array(Set(xs.map { ($0 * 1e6).rounded() / 1e6 })).sorted()
        sec.ground = xs.map { SectionSample(offset: $0, elevation: ground?.elevation(at: origin + right * $0) ?? gradeZ) }
        var area = 0.0
        for i in 1..<sec.ground.count {
            let a = sec.ground[i - 1], b = sec.ground[i]
            let ha = max(a.elevation - sec.floor(at: a.offset, template: t), 0), hb = max(b.elevation - sec.floor(at: b.offset, template: t), 0)
            area += (ha + hb) / 2 * (b.offset - a.offset)
        }
        sec.backfillArea = area
        return sec
    }

    /// Average end area between consecutive sections, skipping structure gaps.
    static func integrate(_ secs: [TrenchSection]) -> Volumes {
        var v = Volumes()
        guard secs.count >= 2 else { return v }
        for i in 1..<secs.count {
            let a = secs[i - 1], b = secs[i]
            if a.gapAfter { continue }
            let l = b.station - a.station
            v.bedding += (a.beddingArea + b.beddingArea) / 2 * l
            v.pipeZone += (a.pipeZoneArea + b.pipeZoneArea) / 2 * l
            v.pipe += (a.pipeArea + b.pipeArea) / 2 * l
            v.backfill += (a.backfillArea + b.backfillArea) / 2 * l
        }
        return v
    }

    // MARK: Surfaces

    enum Layer { case bottom, beddingTop, pipeZoneTop }

    static func surface(_ m: Model, layer: Layer, name: String, id: UUID) -> TinSurface? {
        var strips: [[[Point3D]]] = []
        for r in m.runs {
            var strip: [[Point3D]] = []
            for sec in r.sections {
                let (hw, z): (Double, Double)
                switch layer {
                case .bottom: (hw, z) = (sec.bottomHalfWidth, sec.bottomZ)
                case .beddingTop: (hw, z) = (sec.beddingTopHalfWidth, sec.beddingTopZ)
                case .pipeZoneTop: (hw, z) = (sec.pipeZoneTopHalfWidth, sec.pipeZoneTopZ)
                }
                strip.append([sec.point(offset: -hw, z: z), sec.point(offset: 0, z: z), sec.point(offset: hw, z: z)])
                if sec.gapAfter { strips.append(strip); strip = [] }
            }
            strips.append(strip)
        }
        var quads: [[Point3D]] = []
        if layer != .pipeZoneTop {
            for s in m.structures {
                let z = layer == .bottom ? s.bottomZ : s.sumpZ
                quads.append(s.corners.map { Point3D(x: $0.x, y: $0.y, z: z) })
            }
        }
        let desc: String
        switch layer {
        case .bottom: desc = "Trench bottom (\(m.template.name))"
        case .beddingTop: desc = "Top of bedding (\(m.template.bedding.label))"
        case .pipeZoneTop: desc = "Top of pipe zone (\(m.template.pipeZone.label))"
        }
        return StripSurface.build(strips: strips, quads: quads, name: name, description: desc, id: id)
    }
}

/// Triangulates rows of points (one row per station, the same count per row)
/// into a TIN, plus free quads (structure boxes). Used for trench surfaces
/// the way `CorridorBuilder.surface` strip-triangulates corridor sections.
public enum StripSurface {
    public static func build(strips: [[[Point3D]]], quads: [[Point3D]] = [], name: String, description: String = "", id: UUID = UUID()) -> TinSurface? {
        var vertices: [Point3D] = []
        var tris: [TinTriangle] = []
        func add(_ a: Int, _ b: Int, _ c: Int) {
            let pa = vertices[a].plan, pb = vertices[b].plan, pc = vertices[c].plan
            let orient = (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
            guard abs(orient) > 1e-12 else { return }
            tris.append(orient > 0 ? TinTriangle(a, b, c) : TinTriangle(a, c, b))
        }
        for strip in strips {
            var prev: [Int] = []
            for row in strip {
                let base = vertices.count
                vertices.append(contentsOf: row)
                let cur = Array(base..<(base + row.count))
                if prev.count == cur.count, cur.count >= 2 {
                    for j in 0..<(cur.count - 1) {
                        add(prev[j], prev[j + 1], cur[j])
                        add(prev[j + 1], cur[j + 1], cur[j])
                    }
                }
                prev = cur
            }
        }
        for q in quads where q.count == 4 {
            let base = vertices.count
            vertices.append(contentsOf: q)
            add(base, base + 1, base + 2)
            add(base, base + 2, base + 3)
        }
        guard !tris.isEmpty else { return nil }
        var s = TinSurface(id: id, name: name, description: description, vertices: vertices, triangles: tris)
        s.majorContourInterval = 1; s.minorContourInterval = 0.25
        return s
    }
}
