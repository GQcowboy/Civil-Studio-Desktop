import Foundation
import CivilCore

/// Caches expensive derived data per surface, alignment, corridor and grading
/// group, keyed by a cheap fingerprint of the source objects. Civil 3D keeps
/// the same relationships in its dependency graph (`AeccRG`) and marks
/// dependents out of date; here we recompute lazily so everything is always
/// current (the "Rebuild - Automatic" setting).
final class DerivedCache {
    private struct SurfaceEntry {
        var fingerprint: Int
        var query: SurfaceQuery
        var contours: [Contour]?
        var contourKey: (Double, Double)?
    }

    private var surfaces: [UUID: SurfaceEntry] = [:]
    private var alignments: [UUID: (Int, AlignmentGeometry)] = [:]
    private var corridors: [UUID: (Int, CorridorModel)] = [:]
    private var gradings: [UUID: (Int, GradingGroupModel)] = [:]

    private func fingerprint(_ s: TinSurface) -> Int {
        var h = Hasher()
        h.combine(s.id)
        h.combine(s.vertices.count); h.combine(s.triangles.count)
        if let f = s.vertices.first { h.combine(f.x); h.combine(f.y); h.combine(f.z) }
        if let l = s.vertices.last { h.combine(l.x); h.combine(l.y); h.combine(l.z) }
        if s.vertices.count > 2 { let m = s.vertices[s.vertices.count / 2]; h.combine(m.x); h.combine(m.y); h.combine(m.z) }
        if let t = s.triangles.last { h.combine(t.a); h.combine(t.b); h.combine(t.c) }
        return h.finalize()
    }

    func query(for s: TinSurface) -> SurfaceQuery {
        let fp = fingerprint(s)
        if let e = surfaces[s.id], e.fingerprint == fp { return e.query }
        let q = SurfaceQuery(surface: s)
        surfaces[s.id] = SurfaceEntry(fingerprint: fp, query: q)
        return q
    }

    func contours(for s: TinSurface) -> [Contour] {
        _ = query(for: s)
        guard var e = surfaces[s.id] else { return [] }
        let key = (s.minorContourInterval, s.majorContourInterval)
        if let c = e.contours, let k = e.contourKey, k == key { return c }
        let c = ContourBuilder.contours(for: s, minorInterval: s.minorContourInterval, majorInterval: s.majorContourInterval)
        e.contours = c; e.contourKey = key
        surfaces[s.id] = e
        return c
    }

    func geometry(for a: Alignment) -> AlignmentGeometry {
        var h = Hasher()
        h.combine(a.pis); h.combine(a.startingStation); h.combine(a.importedEntities?.count ?? -1)
        let fp = h.finalize()
        if let (f, g) = alignments[a.id], f == fp { return g }
        let g = AlignmentGeometry(alignment: a)
        alignments[a.id] = (fp, g)
        return g
    }

    // MARK: Corridors

    func corridorModel(for c: Corridor, project: Project) -> CorridorModel {
        var h = Hasher()
        h.combine(c)
        for b in c.baselines { if let a = project.alignment(id: b.alignmentID) { h.combine(a) } }
        for id in c.assemblyIDs { if let asm = project.assembly(id: id) { h.combine(asm) } }
        if let s = project.surface(id: c.targetSurfaceID) { h.combine(fingerprint(s)) }
        let fp = h.finalize()
        if let (f, m) = corridors[c.id], f == fp { return m }
        let target = project.surface(id: c.targetSurfaceID).map { query(for: $0) }
        let m = CorridorBuilder.build(c, project: project, targetQuery: target)
        corridors[c.id] = (fp, m)
        return m
    }

    // MARK: Grading

    func gradingModel(for g: GradingGroup, site: Site, project: Project) -> GradingGroupModel {
        var h = Hasher()
        h.combine(g)
        for gr in g.gradings {
            if let fl = site.featureLine(id: gr.featureLineID) { h.combine(fl) }
            if let s = project.surface(id: gr.targetSurfaceID) { h.combine(fingerprint(s)) }
        }
        let fp = h.finalize()
        if let (f, m) = gradings[g.id], f == fp { return m }
        let m = GradingBuilder.build(group: g, site: site, project: project, targetQueries: { [unowned self] id in project.surface(id: id).map { self.query(for: $0) } })
        gradings[g.id] = (fp, m)
        return m
    }

    /// Corridor and grading surfaces, which Civil 3D lists under Surfaces.
    func derivedSurfaces(project: Project) -> [TinSurface] {
        var out: [TinSurface] = []
        for c in project.corridors {
            let m = corridorModel(for: c, project: project)
            if let t = m.topSurface { out.append(t) }
            if let d = m.datumSurface { out.append(d) }
        }
        for site in project.sites {
            for g in site.gradingGroups {
                if let s = gradingModel(for: g, site: site, project: project).surface { out.append(s) }
            }
        }
        return out
    }

    func invalidate(surface id: UUID) { surfaces[id] = nil }
    func invalidateAll() { surfaces = [:]; alignments = [:]; corridors = [:]; gradings = [:] }
}
