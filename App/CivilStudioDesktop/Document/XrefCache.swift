import Foundation
import AppKit
import Combine
import CivilCore

/// Loads the drawings behind the external references, keeps them resolved
/// into host space, and watches the files for changes (AutoCAD's xref
/// notification balloon).
final class XrefCache: ObservableObject {
    unowned let document: ProjectDocument

    private struct SourceEntry { var modified: Date?; var project: Project }
    /// Loaded files by canonical path (shared by nested references).
    private var sources: [String: SourceEntry] = [:]
    private var entries: [UUID: (fingerprint: Int, resolved: ResolvedXref)] = [:]
    private var watchers: [String: DispatchSourceFileSystemObject] = [:]
    /// Files that changed on disk since they were loaded (shown in the status bar).
    @Published private(set) var changedPaths: Set<String> = []
    /// Bumped whenever resolved content changes, so views can fingerprint it.
    @Published private(set) var generation = 0
    /// Called on the main thread after a reload or a file change.
    var onChange: (() -> Void)?

    init(document: ProjectDocument) { self.document = document }

    deinit { watchers.values.forEach { $0.cancel() } }

    // MARK: Loading

    /// Reads a `.civil`, `.civilstudio`, `.dwg` or `.dxf` drawing. A CAD file with no unit of its own
    /// is taken to be in the host drawing's unit.
    static func load(_ url: URL, hostUnit: LinearUnit = .meter) throws -> Project {
        if CADFileReader.isCAD(url) { return try CADFileReader.project(url: url, defaultUnit: hostUnit) }
        return try ProjectCodec.decode(try Data(contentsOf: url))
    }

    private func source(for url: URL) throws -> Project {
        let key = url.standardizedFileURL.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
        if let e = sources[key], e.modified == modified { return e.project }
        let p = try XrefCache.load(url, hostUnit: document.project.linearUnit)
        sources[key] = SourceEntry(modified: modified, project: p)
        watch(key)
        return p
    }

    /// The reference resolved into host space (cached until the reference,
    /// the host file location or the drawing unit changes, or the file is reloaded).
    func resolved(_ x: ExternalReference) -> ResolvedXref {
        var h = Hasher()
        h.combine(x); h.combine(document.fileURL?.standardizedFileURL.path ?? ""); h.combine(document.project.linearUnit)
        let fp = h.finalize()
        if let e = entries[x.id], e.fingerprint == fp { return e.resolved }
        let r = XrefResolver.resolve(x, hostURL: document.fileURL, hostUnit: document.project.linearUnit, loader: { [unowned self] url in try self.source(for: url) })
        entries[x.id] = (fp, r)
        return r
    }

    /// Every reference of the document, resolved.
    func all() -> [ResolvedXref] { document.project.xrefs.map { resolved($0) } }

    /// Loaded, visible references (layer on and thawed).
    func visible() -> [ResolvedXref] {
        let p = document.project
        return p.xrefs.filter { p.isLayerVisible($0.layer) }.map { resolved($0) }.filter { $0.status.isLoaded }
    }

    /// Extents of the host drawing and its references. Worked out once per change of the drawing or of a
    /// reference: every block reference is resolved for them, and the plan view asks on every redraw,
    /// mouse moves included.
    var bounds: Bounds2D? {
        let key = BoundsKey(drawing: document.projectGeneration, references: generation, file: document.fileURL)
        if let m = boundsMemo, m.key == key { return m.bounds }
        var b = Bounds2D.union(document.project.bounds, document.project.pdfBounds)
        b = Bounds2D.union(b, document.project.pointCloudBounds)
        for r in visible() { b = Bounds2D.union(b, r.bounds) }
        boundsMemo = (key, b)
        return b
    }
    private struct BoundsKey: Equatable { var drawing: Int; var references: Int; var file: URL? }
    private var boundsMemo: (key: BoundsKey, bounds: Bounds2D?)?

    // MARK: Reload and change tracking

    /// Re-reads one reference's file (nil: all of them).
    func reload(_ id: UUID? = nil) {
        if let id, let r = entries[id]?.resolved, let url = r.url {
            let key = url.standardizedFileURL.path
            sources[key] = nil
            changedPaths.remove(key)
            entries[id] = nil
        } else {
            sources.removeAll(); entries.removeAll(); changedPaths.removeAll()
        }
        bump()
    }

    /// Forgets resolved content (the host moved, the unit changed).
    func invalidate() { entries.removeAll(); bump() }

    /// Compares modification dates with what was loaded (window activation).
    func checkForChanges() {
        var changed = false
        for (key, e) in sources {
            let now = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
            if now != e.modified, !changedPaths.contains(key) { changedPaths.insert(key); changed = true }
        }
        if changed { onChange?() }
    }

    private func bump() { generation += 1; onChange?() }

    private func watch(_ path: String) {
        guard watchers[path] == nil else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .attrib], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            // Save-by-rename replaces the file: the old descriptor is stale, so watch again later.
            if src.data.contains(.rename) || src.data.contains(.delete) { src.cancel(); self.watchers[path] = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.watch(path) } }
            self.changedPaths.insert(path)
            self.onChange?()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watchers[path] = src
    }

    // MARK: Geometry queries (hit testing and snapping)

    /// Plan distance from `w` to the nearest piece of a reference; infinite when
    /// the point lies outside its clip or the reference is not loaded.
    func distance(from w: Point2D, to r: ResolvedXref) -> Double {
        guard r.status.isLoaded else { return .infinity }
        if let clip = r.hostClip, PolygonGeometry.contains(clip, w) == (r.xref.clip?.inverted ?? false) { return .infinity }
        var best = Double.infinity
        for p in r.allProjects {
            let visible = p.visibleLayerNames
            for e in p.entities where visible.contains(e.layer.lowercased()) {
                for piece in BlockResolver.resolve(e, in: p) {
                    if case .text = piece.geometry, let b = piece.bounds, b.minX <= w.x, b.maxX >= w.x, b.minY <= w.y, b.maxY >= w.y { return 0 }
                    best = min(best, piece.distance(to: w))
                }
            }
            for pt in p.points { best = min(best, pt.location.plan.distance(to: w)) }
            for site in p.sites {
                for pc in site.parcels { best = min(best, PolygonGeometry.distance(from: w, toPolyline: pc.vertices, closed: true)) }
                for fl in site.featureLines { best = min(best, PolygonGeometry.distance(from: w, toPolyline: fl.points.map(\.plan), closed: fl.closed)) }
            }
            for n in p.pipeNetworks {
                for run in n.runs where run.points.count >= 2 { best = min(best, PolygonGeometry.distance(from: w, toPolyline: run.points.map(\.plan), closed: false)) }
                for s in n.structures { best = min(best, s.location.distance(to: w)) }
            }
            for a in p.alignments { best = min(best, PolygonGeometry.distance(from: w, toPolyline: AlignmentGeometry(alignment: a).polyline(chordTolerance: 0.5), closed: false)) }
        }
        return best
    }

    /// Plain entities standing in for a reference's geometry near a window
    /// (object snaps): entities as themselves, civil lines as polylines.
    func snapEntities(of r: ResolvedXref, near window: Bounds2D) -> [DrawingEntity] {
        guard r.status.isLoaded else { return [] }
        func near(_ b: Bounds2D?) -> Bool { guard let b else { return false }; return b.minX <= window.maxX && b.maxX >= window.minX && b.minY <= window.maxY && b.maxY >= window.minY }
        var out: [DrawingEntity] = []
        for p in r.allProjects {
            let visible = p.visibleLayerNames
            for e in p.entities where visible.contains(e.layer.lowercased()) {
                for piece in BlockResolver.resolve(e, in: p) where near(piece.bounds) { out.append(piece) }
            }
            for pt in p.points where near(Bounds2D(points: [pt.location.plan])) { out.append(DrawingEntity(elevation: pt.location.z, geometry: .point(pt.location.plan))) }
            for site in p.sites {
                for pc in site.parcels where near(pc.bounds) { out.append(DrawingEntity(geometry: .polyline(vertices: pc.vertices.map { PolylineVertex($0) }, closed: true))) }
                for fl in site.featureLines where near(fl.bounds) { out.append(DrawingEntity(geometry: .polyline(vertices: fl.points.map { PolylineVertex($0.plan) }, closed: fl.closed))) }
            }
            for n in p.pipeNetworks {
                for run in n.runs where run.points.count >= 2 && near(run.bounds) { out.append(DrawingEntity(geometry: .polyline(vertices: run.points.map { PolylineVertex($0.plan) }, closed: false))) }
                for s in n.structures where near(Bounds2D(points: [s.location])) { out.append(DrawingEntity(geometry: .point(s.location))) }
            }
        }
        return out
    }
}
