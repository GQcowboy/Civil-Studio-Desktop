import Foundation
import CivilCore

/// Caches expensive derived data per surface and alignment, keyed by a cheap
/// fingerprint of the source object. Civil 3D keeps the same relationships
/// in its dependency graph (`AeccRG`); here we recompute lazily.
final class DerivedCache {
    private struct SurfaceEntry {
        var fingerprint: Int
        var query: SurfaceQuery
        var contours: [Contour]?
        var contourKey: (Double, Double)?
    }

    private var surfaces: [UUID: SurfaceEntry] = [:]
    private var alignments: [UUID: (Int, AlignmentGeometry)] = [:]

    private func fingerprint(_ s: TinSurface) -> Int {
        var h = Hasher()
        h.combine(s.vertices.count); h.combine(s.triangles.count)
        if let f = s.vertices.first { h.combine(f.x); h.combine(f.y); h.combine(f.z) }
        if let l = s.vertices.last { h.combine(l.x); h.combine(l.y); h.combine(l.z) }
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

    func invalidate(surface id: UUID) { surfaces[id] = nil }
    func invalidateAll() { surfaces = [:]; alignments = [:] }
}
