import Foundation

/// Computes stakeout points along paths (lines, polylines, superlines, pipe
/// runs), alignments and at structures, from `StakeoutOptions`.
public enum StakeoutBuilder {
    /// A station along a path with its position, direction and object elevation.
    struct Sample {
        var station: Double
        var point: Point2D
        var direction: Vector2D
        var elevation: Double?
        var isVertex: Bool
    }

    // MARK: Paths

    /// Stakes a 3D polyline (vertex elevations are the object elevation; for a
    /// pipe run they are the inverts). `closed` adds the closing segment.
    public static func stake(path input: [Point3D], closed: Bool, options o: StakeoutOptions, surface: SurfaceQuery?, unit: LinearUnit = .meter) -> [StakeoutPoint] {
        var pts = input
        if closed, let f = pts.first, let l = pts.last, f.plan.distance(to: l.plan) > 1e-9 { pts.append(f) }
        guard pts.count >= 2 else {
            if let p = pts.first {
                let z = resolve(objectZ: p.z, at: p.plan, options: o, surface: surface)
                return [StakeoutPoint(location: Point3D(x: p.x, y: p.y, z: (z ?? 0) + o.verticalOffset), station: 0, offset: 0, kind: .vertex, description: describe(o.description, station: 0, kind: .vertex, offset: 0, unit: unit))]
            }
            return []
        }
        // Cumulative stations at the vertices.
        var stations: [Double] = [0]
        for i in 1..<pts.count { stations.append(stations[i - 1] + pts[i - 1].plan.distance(to: pts[i].plan)) }
        let total = stations.last!
        var samples: [Sample] = []
        func dir(_ i: Int) -> Vector2D {
            let d = (pts[i + 1].plan - pts[i].plan).normalized
            return d.length > 0 ? d : Vector2D(dx: 1, dy: 0)
        }
        if o.includeVertices || o.interval == nil {
            for i in pts.indices {
                // At interior vertices the offset direction bisects the two segments.
                var d: Vector2D
                if i == 0 { d = dir(0) }
                else if i == pts.count - 1 { d = dir(i - 1) }
                else { d = (dir(i - 1) + dir(i)).normalized; if d.length < 1e-9 { d = dir(i) } }
                samples.append(Sample(station: stations[i], point: pts[i].plan, direction: d, elevation: pts[i].z, isVertex: true))
            }
        }
        if let iv = o.interval, iv > 1e-9 {
            var s = 0.0
            while s <= total + 1e-9 {
                if !samples.contains(where: { abs($0.station - s) < 1e-6 }) {
                    // Find the segment containing s.
                    var i = 0
                    while i < stations.count - 2 && stations[i + 1] < s { i += 1 }
                    let len = stations[i + 1] - stations[i]
                    let t = len > 1e-12 ? (s - stations[i]) / len : 0
                    let q = pts[i].plan.interpolated(to: pts[i + 1].plan, t: t)
                    let z = pts[i].z + (pts[i + 1].z - pts[i].z) * t
                    samples.append(Sample(station: s, point: q, direction: dir(i), elevation: z, isVertex: false))
                }
                s += iv
            }
        }
        samples.sort { $0.station < $1.station }
        // A closed path staked at its vertices repeats the first vertex at the end; drop it.
        if closed, samples.count > 1, let f = samples.first, let l = samples.last, f.point.distance(to: l.point) < 1e-9 { samples.removeLast() }
        return expand(samples, options: o, surface: surface, unit: unit)
    }

    // MARK: Alignments

    /// Stakes an alignment at its station interval (true curve positions) and
    /// geometry points; the object elevation is the surface.
    public static func stake(alignment g: AlignmentGeometry, options o: StakeoutOptions, surface: SurfaceQuery?, unit: LinearUnit = .meter) -> [StakeoutPoint] {
        var stationList: [(Double, Bool)] = []
        if o.includeVertices || o.interval == nil { for gp in g.geometryPoints() { stationList.append((gp.station, true)) } }
        if let iv = o.interval, iv > 1e-9 {
            for s in g.stations(interval: iv) { stationList.append((s, false)) }
            if !stationList.contains(where: { abs($0.0 - g.startingStation) < 1e-6 }) { stationList.append((g.startingStation, true)) }
            if !stationList.contains(where: { abs($0.0 - g.endStation) < 1e-6 }) { stationList.append((g.endStation, true)) }
        }
        var samples: [Sample] = []
        for (s, v) in stationList.sorted(by: { $0.0 < $1.0 }) {
            if samples.contains(where: { abs($0.station - s) < 1e-6 }) { continue }
            guard let (p, d) = g.point(at: s) else { continue }
            samples.append(Sample(station: s, point: p, direction: d, elevation: nil, isVertex: v))
        }
        return expand(samples, options: o, surface: surface, unit: unit)
    }

    // MARK: Structures

    /// Stakes a structure at its centre (rim, sump or both) and, when
    /// `structureDirections` is set, offset points `horizontalOffset` away in
    /// those grid directions (N, S, E, W) at the same elevations; with a
    /// surface elevation source the offset points take the ground there.
    public static func stake(structure s: NetworkStructure, network: PipeNetwork, catalog: StructureCatalog, options o: StakeoutOptions, surface: SurfaceQuery? = nil, unit: LinearUnit = .meter) -> [StakeoutPoint] {
        var out: [StakeoutPoint] = []
        let sump = network.sumpElevation(of: s, catalog: catalog)
        var levels: [(Double, String)] = []
        if o.structureElevation != .sump { levels.append((s.rimElevation, "RIM")) }
        if o.structureElevation != .rim { levels.append((sump, "SUMP")) }
        for (z, tag) in levels {
            let kind: StakeoutPoint.Kind = tag == "RIM" ? .rim : .sump
            let zc = resolve(objectZ: z, at: s.location, options: o, surface: surface) ?? z
            if o.includeCentreline || !o.makesStructureOffsets {
                out.append(StakeoutPoint(location: Point3D(x: s.location.x, y: s.location.y, z: zc + o.verticalOffset), station: 0, offset: 0, kind: kind, description: "\(o.description) \(s.name) \(tag)"))
            }
            guard o.makesStructureOffsets else { continue }
            for d in StakeoutOptions.Direction.allCases where o.structureDirections.contains(d) {
                let q = s.location + d.vector * o.horizontalOffset
                let zq = resolve(objectZ: z, at: q, options: o, surface: surface) ?? z
                out.append(StakeoutPoint(location: Point3D(x: q.x, y: q.y, z: zq + o.verticalOffset), station: 0, offset: o.horizontalOffset, kind: d.kind, description: String(format: "%@ %@ %@ %@%.2f", o.description, s.name, tag, d.rawValue, o.horizontalOffset)))
            }
        }
        return out
    }

    // MARK: Helpers

    static func resolve(objectZ: Double?, at p: Point2D, options o: StakeoutOptions, surface: SurfaceQuery?) -> Double? {
        switch o.elevation {
        case .object: return objectZ ?? surface?.elevation(at: p)
        case .surface: return surface?.elevation(at: p) ?? objectZ
        case .fixed(let z): return z
        }
    }

    static func describe(_ prefix: String, station: Double, kind: StakeoutPoint.Kind, offset: Double, unit: LinearUnit) -> String {
        let f = StationFormatter(unit: unit)
        var s = prefix.isEmpty ? f.string(for: station) : "\(prefix) \(f.string(for: station))"
        switch kind {
        case .offsetLeft: s += String(format: " L%.2f", abs(offset))
        case .offsetRight: s += String(format: " R%.2f", abs(offset))
        default: break
        }
        return s
    }

    static func expand(_ samples: [Sample], options o: StakeoutOptions, surface: SurfaceQuery?, unit: LinearUnit) -> [StakeoutPoint] {
        var out: [StakeoutPoint] = []
        for s in samples {
            let kind: StakeoutPoint.Kind = s.isVertex ? .vertex : .interval
            if o.includeCentreline || !o.makesOffsets {
                let z = resolve(objectZ: s.elevation, at: s.point, options: o, surface: surface) ?? 0
                out.append(StakeoutPoint(location: Point3D(x: s.point.x, y: s.point.y, z: z + o.verticalOffset), station: s.station, offset: 0, kind: kind, description: describe(o.description, station: s.station, kind: kind, offset: 0, unit: unit)))
            }
            if o.makesOffsets {
                let right = Vector2D(dx: s.direction.dy, dy: -s.direction.dx)
                if o.side != .right {
                    let q = s.point + right * -o.horizontalOffset
                    let z = resolve(objectZ: s.elevation, at: q, options: o, surface: surface) ?? 0
                    out.append(StakeoutPoint(location: Point3D(x: q.x, y: q.y, z: z + o.verticalOffset), station: s.station, offset: -o.horizontalOffset, kind: .offsetLeft, description: describe(o.description, station: s.station, kind: .offsetLeft, offset: o.horizontalOffset, unit: unit)))
                }
                if o.side != .left {
                    let q = s.point + right * o.horizontalOffset
                    let z = resolve(objectZ: s.elevation, at: q, options: o, surface: surface) ?? 0
                    out.append(StakeoutPoint(location: Point3D(x: q.x, y: q.y, z: z + o.verticalOffset), station: s.station, offset: o.horizontalOffset, kind: .offsetRight, description: describe(o.description, station: s.station, kind: .offsetRight, offset: o.horizontalOffset, unit: unit)))
                }
            }
        }
        return out
    }
}
