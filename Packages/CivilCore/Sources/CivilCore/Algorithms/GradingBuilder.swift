import Foundation

/// Result of projecting a grading from its feature line.
public struct GradingModel: Sendable {
    public var gradingID: UUID
    /// Feature-line sample → daylight point pairs.
    public var projections: [(Point3D, Point3D)] = []
    public var daylight: [Point3D] = []
    public var closed = false
    public var warnings: [String] = []
}

public struct GradingGroupModel: Sendable {
    public var groupID: UUID
    public var gradings: [GradingModel] = []
    public var surface: TinSurface?
    public var volume: VolumeResult?
}

/// Mirrors Civil 3D's grading engine for the four stock criteria: project from
/// each feature line sample along the outward normal at the criteria slope
/// until the target is met.
public enum GradingBuilder {
    public static func build(_ grading: Grading, site: Site, targetQuery: SurfaceQuery?) -> GradingModel {
        var m = GradingModel(gradingID: grading.id)
        guard let fl = site.featureLine(id: grading.featureLineID), fl.points.count >= 2 else {
            m.warnings.append("Feature line not found or too short."); return m
        }
        m.closed = fl.closed
        let samples = PolygonGeometry.resample(fl.points, closed: fl.closed, interval: max(grading.projectionInterval, 0.1))
        let n = samples.count
        let sideSign: Double = grading.side == .left ? 1 : -1  // left normal is +, right normal is -
        let c = grading.criteria
        for i in 0..<n {
            let p = samples[i]
            // Outward normal: average of adjacent edge normals.
            var dir = Vector2D(dx: 0, dy: 0)
            if i > 0 || fl.closed { let a = samples[(i - 1 + n) % n]; dir = dir + (p.plan - a.plan).normalized }
            if i < n - 1 || fl.closed { let b = samples[(i + 1) % n]; dir = dir + (b.plan - p.plan).normalized }
            if dir.length < 1e-9 { continue }
            let normal = dir.normalized.leftNormal * sideSign
            var daylight: Point3D? = nil
            switch c.target {
            case .distance:
                let d = max(c.targetValue, 0)
                let ratio = max(c.fillSlope, 0.05)
                let q = p.plan + normal * d
                daylight = Point3D(x: q.x, y: q.y, z: p.z + (c.slopeUp ? d / ratio : -d / ratio))
            case .elevation, .relativeElevation:
                let zt = c.target == .elevation ? c.targetValue : p.z + c.targetValue
                let dz = zt - p.z
                let ratio = max(dz >= 0 ? c.cutSlope : c.fillSlope, 0.05)
                let q = p.plan + normal * (abs(dz) * ratio)
                daylight = Point3D(x: q.x, y: q.y, z: zt)
            case .surface:
                guard let q = targetQuery else { m.warnings.append("No target surface."); break }
                daylight = intersect(from: p, normal: normal, criteria: c, surface: q)
            }
            if let d = daylight {
                m.projections.append((p, d)); m.daylight.append(d)
            } else if m.warnings.count < 5 {
                m.warnings.append(String(format: "No daylight at E %.2f N %.2f", p.x, p.y))
            }
        }
        return m
    }

    /// Marches outward along the slope until the slope line meets the surface.
    static func intersect(from p: Point3D, normal: Vector2D, criteria c: GradingCriteria, surface q: SurfaceQuery) -> Point3D? {
        guard let z0 = q.elevation(at: p.plan) else {
            // Start point outside the surface: try a short way out.
            return nil
        }
        let fill = p.z > z0
        let ratio = max(fill ? c.fillSlope : c.cutSlope, 0.05)
        func f(_ d: Double) -> Double? {
            guard let zt = q.elevation(at: p.plan + normal * d) else { return nil }
            return (p.z + (fill ? -d / ratio : d / ratio)) - zt
        }
        let step = max(c.maximumDistance / 400, 0.05)
        var prev = 0.0, prevF = p.z - z0
        var d = step
        while d <= c.maximumDistance {
            guard let fd = f(d) else { return nil }
            if (fill && fd <= 0) || (!fill && fd >= 0) {
                var lo = prev, hi = d, flo = prevF
                for _ in 0..<30 {
                    let mid = (lo + hi) / 2
                    guard let fm = f(mid) else { break }
                    if (fm <= 0) == (flo <= 0) { lo = mid; flo = fm } else { hi = mid }
                }
                let dd = (lo + hi) / 2
                let xy = p.plan + normal * dd
                return Point3D(x: xy.x, y: xy.y, z: q.elevation(at: xy) ?? (p.z + (fill ? -dd / ratio : dd / ratio)))
            }
            prev = d; prevF = fd; d += step
        }
        return nil
    }

    /// Builds the group: every grading plus, for closed feature lines, the
    /// interior pad, triangulated into one surface.
    public static func build(group: GradingGroup, site: Site, project: Project, targetQueries: (UUID?) -> SurfaceQuery?) -> GradingGroupModel {
        var gm = GradingGroupModel(groupID: group.id)
        var vertices: [Point3D] = []
        var tris: [TinTriangle] = []
        var baseSurfaceID: UUID? = nil
        for g in group.gradings {
            let m = build(g, site: site, targetQuery: targetQueries(g.targetSurfaceID))
            gm.gradings.append(m)
            if baseSurfaceID == nil { baseSurfaceID = g.targetSurfaceID }
            guard group.buildSurface, m.projections.count >= 2 else { continue }
            let base = vertices.count
            for (a, b) in m.projections { vertices.append(a); vertices.append(b) }
            let n = m.projections.count
            let segs = m.closed ? n : n - 1
            for i in 0..<segs {
                let j = (i + 1) % n
                let a0 = base + 2 * i, d0 = a0 + 1, a1 = base + 2 * j, d1 = a1 + 1
                tris.append(TinTriangle(a0, d0, a1))
                tris.append(TinTriangle(d0, d1, a1))
            }
            // Pad interior for closed feature lines.
            if m.closed, let fl = site.featureLine(id: g.featureLineID), fl.points.count >= 3 {
                let padBase = vertices.count
                vertices.append(contentsOf: fl.points)
                for (i, j, k) in PolygonGeometry.triangulate(fl.points.map(\.plan)) { tris.append(TinTriangle(padBase + i, padBase + j, padBase + k)) }
            }
        }
        if group.buildSurface, !tris.isEmpty {
            var s = TinSurface(id: CorridorBuilder.derivedID(group.id, "grading"), name: "\(group.name) Surface", description: "Grading group surface", vertices: vertices, triangles: tris)
            s.majorContourInterval = 1; s.minorContourInterval = 0.25
            gm.surface = s
            if let bid = baseSurfaceID, let base = project.surface(id: bid) {
                gm.volume = VolumeCalculator.gridVolume(base: base, comparison: s, cellSize: nil)
            }
        }
        return gm
    }
}
