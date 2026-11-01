import Foundation

/// Builds a `CorridorModel` from a corridor definition: applies each region's
/// assembly at every frequency station (plus alignment geometry points),
/// daylights to the target surface, joins codes into feature lines, builds
/// Top and Datum surfaces from the links and computes average-end-area
/// earthwork volumes between Datum and the target surface.
public enum CorridorBuilder {
    public static func build(_ corridor: Corridor, project: Project, targetQuery: SurfaceQuery?) -> CorridorModel {
        var model = CorridorModel(corridorID: corridor.id)
        for baseline in corridor.baselines {
            guard let alignment = project.alignment(id: baseline.alignmentID) else {
                model.warnings.append("Baseline alignment not found."); continue
            }
            guard let profile = alignment.profiles.first(where: { $0.id == baseline.profileID }) else {
                model.warnings.append("Baseline profile not found for \(alignment.name)."); continue
            }
            let g = AlignmentGeometry(alignment: alignment)
            for region in baseline.regions {
                guard let assembly = project.assembly(id: region.assemblyID) else {
                    model.warnings.append("Region assembly not found."); continue
                }
                let stations = regionStations(region, geometry: g)
                for s in stations {
                    guard let (origin, dir) = g.point(at: s), let z = ProfileGeometry.elevation(of: profile, at: s) else { continue }
                    let right = Vector2D(dx: dir.dy, dy: -dir.dx)
                    let target: ((Double) -> Double?)? = targetQuery.map { q in { off in q.elevation(at: origin + right * off) } }
                    let sec = AssemblyEvaluator.evaluate(assembly, baselineElevation: z, target: target)
                    let pts = sec.points.map { p in
                        let loc = origin + right * p.offset
                        return CorridorPoint(offset: p.offset, elevation: p.elevation, codes: p.codes, location: Point3D(x: loc.x, y: loc.y, z: p.elevation))
                    }
                    var cs = CorridorSection(station: s, origin: origin, direction: dir, baselineElevation: z, points: pts, links: sec.links, shapes: sec.shapes, targetSamples: [], cutArea: 0, fillArea: 0)
                    if let q = targetQuery, let r = sec.offsetRange {
                        cs.targetSamples = ProfileGeometry.section(alignment: g, surface: q, station: s, leftSwath: -r.lowerBound + 1, rightSwath: r.upperBound + 1, interval: max((r.upperBound - r.lowerBound) / 100, 0.1))
                        let (cut, fill) = endAreas(datum: cs.polyline(linkCode: "Datum"), target: cs.targetSamples)
                        cs.cutArea = cut; cs.fillArea = fill
                    }
                    for w in sec.warnings { if model.warnings.count < 20, !model.warnings.contains(w) { model.warnings.append(w) } }
                    model.sections.append(cs)
                }
            }
        }
        model.sections.sort { $0.station < $1.station }
        model.featureLines = featureLines(model.sections)
        if corridor.buildTopSurface { model.topSurface = surface(model.sections, linkCode: "Top", name: "\(corridor.name) Top", id: Self.derivedID(corridor.id, "top")) }
        if corridor.buildDatumSurface { model.datumSurface = surface(model.sections, linkCode: "Datum", name: "\(corridor.name) Datum", id: Self.derivedID(corridor.id, "datum")) }
        model.volumes = volumes(model.sections)
        return model
    }

    /// Stable id for a derived surface so caches and selections survive rebuilds.
    public static func derivedID(_ base: UUID, _ tag: String) -> UUID {
        var h = Hasher(); h.combine(base); h.combine(tag)
        let v = UInt64(bitPattern: Int64(h.finalize()))
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { bytes[i] = UInt8((v >> (8 * UInt64(i))) & 0xff); bytes[8 + i] = UInt8(truncatingIfNeeded: tag.utf8.reduce(0) { $0 &+ Int($1) } &+ i) }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    static func regionStations(_ region: CorridorRegion, geometry g: AlignmentGeometry) -> [Double] {
        let s0 = max(region.startStation, g.startingStation), s1 = min(region.endStation, g.endStation)
        guard s1 > s0 else { return [] }
        var set: Set<Double> = [s0, s1]
        let f = max(region.frequency, 0.5)
        var s = ceil(s0 / f) * f
        while s < s1 { set.insert(s); s += f }
        for gp in g.geometryPoints() where gp.station > s0 && gp.station < s1 { set.insert(gp.station) }
        return set.sorted()
    }

    static func featureLines(_ sections: [CorridorSection]) -> [CorridorFeatureLine] {
        // Key: (code, side) → points in station order. A code on the baseline (offset 0) has no side.
        var lines: [String: (code: String, side: AssemblySide?, pts: [Point3D])] = [:]
        var order: [String] = []
        for s in sections {
            for p in s.points {
                for code in p.codes where !code.hasSuffix("_Datum") && code != "Daylight_Fail" && code != "Daylight_Cut" && code != "Daylight_Fill" {
                    let side: AssemblySide? = abs(p.offset) < 1e-9 ? nil : (p.offset < 0 ? .left : .right)
                    let key = "\(code)|\(side?.rawValue ?? "C")"
                    if lines[key] == nil { lines[key] = (code, side, []); order.append(key) }
                    // One point per code per side per section (take the outermost).
                    if let last = lines[key]!.pts.last, abs(last.x - s.origin.x) < 1e-9, abs(last.y - s.origin.y) < 1e-9 { continue }
                    lines[key]!.pts.append(p.location)
                }
            }
        }
        return order.compactMap { k in lines[k].map { CorridorFeatureLine(code: $0.code, side: $0.side, points: $0.pts) } }.filter { $0.points.count >= 2 }
    }

    /// Strip-triangulates consecutive section polylines of one link code.
    static func surface(_ sections: [CorridorSection], linkCode: String, name: String, id: UUID) -> TinSurface? {
        var vertices: [Point3D] = []
        var tris: [TinTriangle] = []
        var prev: [Int] = []
        var prevOff: [Double] = []
        for s in sections {
            let poly = s.polyline(linkCode: linkCode)
            guard poly.count >= 2 else { prev = []; continue }
            let base = vertices.count
            vertices.append(contentsOf: poly.map(\.location))
            let cur = Array(base..<(base + poly.count))
            let curOff = poly.map(\.offset)
            if !prev.isEmpty {
                var i = 0, j = 0
                while i < prev.count - 1 || j < cur.count - 1 {
                    if j == cur.count - 1 || (i < prev.count - 1 && prevOff[i + 1] <= curOff[j + 1]) {
                        tris.append(TinTriangle(prev[i], prev[i + 1], cur[j])); i += 1
                    } else {
                        tris.append(TinTriangle(prev[i], cur[j + 1], cur[j])); j += 1
                    }
                }
            }
            prev = cur; prevOff = curOff
        }
        guard tris.count > 0 else { return nil }
        var surf = TinSurface(id: id, name: name, description: "Corridor surface (\(linkCode) links)", vertices: vertices, triangles: tris)
        surf.majorContourInterval = 1; surf.minorContourInterval = 0.25
        return surf
    }

    /// Cut/fill areas between the datum polyline and the target section at
    /// one station: cut where the target is above the datum.
    static func endAreas(datum: [CorridorPoint], target: [SectionSample]) -> (cut: Double, fill: Double) {
        guard datum.count >= 2, target.count >= 2 else { return (0, 0) }
        func interp(_ pts: [(Double, Double)], _ x: Double) -> Double? {
            guard let f = pts.first, let l = pts.last, x >= f.0 - 1e-9, x <= l.0 + 1e-9 else { return nil }
            var lo = 0, hi = pts.count - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if pts[m].0 <= x { lo = m } else { hi = m } }
            let a = pts[lo], b = pts[hi]
            if b.0 - a.0 < 1e-12 { return a.1 }
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        let d = datum.map { ($0.offset, $0.elevation) }
        let t = target.map { ($0.offset, $0.elevation) }
        let lo = max(d.first!.0, t.first!.0), hi = min(d.last!.0, t.last!.0)
        guard hi > lo else { return (0, 0) }
        var xs = Set<Double>([lo, hi])
        for p in d where p.0 > lo && p.0 < hi { xs.insert(p.0) }
        for p in t where p.0 > lo && p.0 < hi { xs.insert(p.0) }
        let sorted = xs.sorted()
        var cut = 0.0, fill = 0.0
        for i in 0..<(sorted.count - 1) {
            let x0 = sorted[i], x1 = sorted[i + 1]
            guard let dz0 = zip2(interp(t, x0), interp(d, x0)), let dz1 = zip2(interp(t, x1), interp(d, x1)) else { continue }
            let w = x1 - x0
            if dz0 >= 0 && dz1 >= 0 { cut += (dz0 + dz1) / 2 * w }
            else if dz0 <= 0 && dz1 <= 0 { fill += -(dz0 + dz1) / 2 * w }
            else {
                let xc = w * abs(dz0) / (abs(dz0) + abs(dz1))
                if dz0 > 0 { cut += dz0 * xc / 2; fill += -dz1 * (w - xc) / 2 } else { fill += -dz0 * xc / 2; cut += dz1 * (w - xc) / 2 }
            }
        }
        return (cut, fill)
    }

    private static func zip2(_ a: Double?, _ b: Double?) -> Double? {
        guard let a, let b else { return nil }
        return a - b
    }

    /// Average end area volumes between consecutive sections.
    static func volumes(_ sections: [CorridorSection]) -> [CorridorVolumeRow] {
        var rows: [CorridorVolumeRow] = []
        var cc = 0.0, cf = 0.0
        for (i, s) in sections.enumerated() {
            var cv = 0.0, fv = 0.0
            if i > 0 {
                let p = sections[i - 1]
                let l = s.station - p.station
                cv = (p.cutArea + s.cutArea) / 2 * l
                fv = (p.fillArea + s.fillArea) / 2 * l
            }
            cc += cv; cf += fv
            rows.append(CorridorVolumeRow(station: s.station, cutArea: s.cutArea, fillArea: s.fillArea, cutVolume: cv, fillVolume: fv, cumulativeCut: cc, cumulativeFill: cf))
        }
        return rows
    }
}
