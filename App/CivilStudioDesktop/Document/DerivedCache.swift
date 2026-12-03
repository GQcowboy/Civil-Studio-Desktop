import Foundation
import CoreGraphics
import CivilCore

/// Linework ready to stroke: one colour and linetype, as a path in the drawing's own coordinates. The plan
/// view strokes it through its world-to-view transform, so nothing is rebuilt when the view is panned or
/// zoomed: a run is made once and drawn many times.
struct StrokeChunk {
    var aci: Int
    var linetype: String
    var locked: Bool
    var path: CGPath
    var bounds: Bounds2D
    var segments: Int
    /// The average length of its pieces, in drawing units.
    var grain: Double
    /// Thinned copies for when it is zoomed out, made as they are asked for (on the main thread).
    let detail = StrokeDetail()

    /// The path to stroke when a point of the view is `pixel` drawing units across. Zoomed out until its
    /// vertices fall within a pixel of each other, a run costs Core Graphics several times more a piece
    /// than it does spread out (the pieces overlap, and the overlaps are worked out), for a picture no
    /// different from one with a vertex a pixel: so that is what is stroked then.
    func path(pixel: Double) -> CGPath {
        let tolerance = pixel * 0.5
        guard grain < tolerance * 3, tolerance > 0 else { return path }
        return detail.path(of: path, level: Int(floor(log2(tolerance))))
    }
}

/// A run's thinned copies, by level: level n leaves out detail finer than 2ⁿ drawing units.
final class StrokeDetail {
    private var levels: [Int: CGPath] = [:]

    func path(of full: CGPath, level: Int) -> CGPath {
        if let hit = levels[level] { return hit }
        if levels.count >= 3 { levels.removeAll() }
        let made = Self.thinned(full, tolerance: pow(2, Double(level)))
        levels[level] = made
        return made
    }

    /// The path with vertices closer than `tolerance` to the one before left out and curves smaller than
    /// that drawn as their chords. Each stretch keeps its two ends, so lines still meet where they met,
    /// and a stretch that shrinks to nothing (a small circle) stays as a tick, so it still shows.
    static func thinned(_ path: CGPath, tolerance: Double) -> CGPath {
        let out = CGMutablePath()
        let tol = CGFloat(tolerance)
        var start = CGPoint.zero, kept = CGPoint.zero, last = CGPoint.zero
        var open = false, drew = false
        func near(_ a: CGPoint, _ b: CGPoint, _ d: CGFloat) -> Bool { abs(a.x - b.x) < d && abs(a.y - b.y) < d }
        func finish() {
            guard open else { return }
            if last != kept { out.addLine(to: last); drew = true }
            if !drew { out.addLine(to: CGPoint(x: start.x + tol, y: start.y)) }
            open = false
        }
        func line(to p: CGPoint) {
            last = p
            if !near(kept, p, tol) { out.addLine(to: p); kept = p; drew = true }
        }
        path.applyWithBlock { e in
            let pts = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint:
                finish()
                start = pts[0]; kept = start; last = start; open = true; drew = false
                out.move(to: start)
            case .addLineToPoint:
                line(to: pts[0])
            case .addQuadCurveToPoint:
                if near(last, pts[0], tol * 2), near(last, pts[1], tol * 2) { line(to: pts[1]) } else {
                    if last != kept { out.addLine(to: last) }
                    out.addQuadCurve(to: pts[1], control: pts[0]); kept = pts[1]; last = kept; drew = true
                }
            case .addCurveToPoint:
                if near(last, pts[0], tol * 2), near(last, pts[1], tol * 2), near(last, pts[2], tol * 2) { line(to: pts[2]) } else {
                    if last != kept { out.addLine(to: last) }
                    out.addCurve(to: pts[2], control1: pts[0], control2: pts[1]); kept = pts[2]; last = kept; drew = true
                }
            case .closeSubpath:
                if open {
                    if last != kept { out.addLine(to: last) }
                    if drew { out.closeSubpath() } else { out.addLine(to: CGPoint(x: start.x + tol, y: start.y)) }
                    kept = start; last = start; drew = true
                }
            @unknown default:
                break
            }
        }
        finish()
        return out
    }
}

/// An entity that is not plain linework (text, a point, an attribute tag, a construction line): drawn one
/// by one, with its colour and linetype worked out already.
struct StyledEntity {
    var entity: DrawingEntity
    var bounds: Bounds2D?
    var aci: Int
    var linetype: String
    var locked: Bool
}

/// What a block reference draws.
struct InsertDisplay {
    var chunks: [StrokeChunk] = []
    var others: [StyledEntity] = []
    /// A reference to a block that is missing or empty: marked with a small box here.
    var missingAt: Point2D?
    var segments: Int { chunks.reduce(0) { $0 + $1.segments } }
}

/// The plain entities of a drawing in the order they are drawn: runs of linework, with the block
/// references between them.
struct ModelDisplay {
    enum Item {
        case chunk(StrokeChunk)
        case insert(DrawingEntity)
    }
    var items: [Item] = []
    var others: [StyledEntity] = []
}

/// Gathers linework into runs of one colour and linetype. A run is kept small, a couple of dozen pieces
/// (an entity is never split, so a long polyline is one run): Core Graphics works out how the pieces of one
/// path overlap, which costs little for a few and a great deal for thousands that cross each other, as the
/// lines of a block do once it is zoomed out to a few pixels. (Measured: half a million short lines in
/// paths of 1,300 took 5.7 s to stroke, in paths of 8 to 32 a quarter of a second.) Small runs also sit in
/// one part of the drawing, so they are left out when that part is off screen and become a dot when it is
/// smaller than a pixel. Colours fill their own runs side by side, so a block whose lines alternate between
/// layers does not end up as one run a line.
struct StrokeChunkBuilder {
    private struct Style: Hashable { var aci: Int; var linetype: String; var locked: Bool }
    private struct Run { var path = CGMutablePath(); var bounds: Bounds2D?; var count = 0; var length = 0.0 }
    private(set) var chunks: [StrokeChunk] = []
    private var open: [Style: Run] = [:]
    static let limit = 24

    /// Adds an entity's curves; false when it has none (text, a point…).
    mutating func add(_ e: DrawingEntity, aci: Int, linetype: String, locked: Bool) -> Bool {
        let segments = e.segments
        guard !segments.isEmpty else { return false }
        let style = Style(aci: aci, linetype: linetype, locked: locked)
        var run = open.removeValue(forKey: style) ?? Run()
        var last: Point2D?
        for s in segments {
            let from = s.start
            if last == nil || last!.distance(to: from) > 1e-9 { run.path.move(to: CGPoint(x: from.x, y: from.y)) }
            switch s {
            case .line(_, let b):
                run.path.addLine(to: CGPoint(x: b.x, y: b.y))
            case .arc(let g, let reversed):
                // Arcs run counter-clockwise from start to end; one travelled backwards is drawn clockwise.
                run.path.addArc(center: CGPoint(x: g.center.x, y: g.center.y), radius: CGFloat(g.radius), startAngle: CGFloat(reversed ? g.endAngle : g.startAngle),
                                endAngle: CGFloat(reversed ? g.startAngle : g.endAngle), clockwise: reversed)
            }
            last = s.end
            run.bounds = Bounds2D.union(run.bounds, s.bounds)
            run.count += 1
            run.length += s.length
        }
        if run.count >= Self.limit { finish(style, run) } else { open[style] = run }
        return true
    }

    private mutating func finish(_ style: Style, _ run: Run) {
        guard run.count > 0, let b = run.bounds else { return }
        chunks.append(StrokeChunk(aci: style.aci, linetype: style.linetype, locked: style.locked, path: run.path.copy() ?? run.path, bounds: b, segments: run.count, grain: run.length / Double(run.count)))
    }

    /// Forgets the runs already finished (the caller has taken them); the ones being filled go on.
    mutating func dropFinished() { chunks = [] }

    /// The runs made so far, the ones being filled included, leaving the builder empty.
    mutating func take() -> [StrokeChunk] {
        for (style, run) in open.sorted(by: { ($0.key.aci, $0.key.linetype) < ($1.key.aci, $1.key.linetype) }) { finish(style, run) }
        open = [:]
        defer { chunks = [] }
        return chunks
    }
}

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
    private var hardscapes: [UUID: (Int, HardscapeBuilder.Model)] = [:]
    private var inserts: [UUID: (Int, [DrawingEntity], Bounds2D?)] = [:]
    private var insertDisplays: [UUID: (Int, InsertDisplay)] = [:]
    private var modelDisplays: [(key: Int, display: ModelDisplay)] = []

    // A block table, a layer table or an entity list is the same from one frame to the next until it is
    // edited, and arrays that share their storage compare equal at once. So each distinct one seen is given
    // a number, found again by that comparison: a fingerprint that costs nothing to take, where hashing the
    // block table itself (every entity of every block) cost more than drawing it.
    private var blockTables: [(blocks: [BlockDefinition], stamp: Int)] = []
    private var layerLists: [(layers: [Layer], stamp: Int, table: [String: Layer])] = []
    private var entityLists: [(entities: [DrawingEntity], stamp: Int)] = []
    private var nextStamp = 1

    private func stamp(of blocks: [BlockDefinition]) -> Int {
        if let hit = blockTables.first(where: { $0.blocks == blocks }) { return hit.stamp }
        nextStamp += 1
        blockTables.insert((blocks, nextStamp), at: 0)
        if blockTables.count > 16 { blockTables.removeLast() }
        return nextStamp
    }

    private func stamp(of entities: [DrawingEntity]) -> Int {
        if let hit = entityLists.first(where: { $0.entities == entities }) { return hit.stamp }
        nextStamp += 1
        entityLists.insert((entities, nextStamp), at: 0)
        if entityLists.count > 16 { entityLists.removeLast() }
        return nextStamp
    }

    /// The layers by lower-cased name, and their number.
    func layers(of project: Project) -> (stamp: Int, table: [String: Layer]) {
        if let hit = layerLists.first(where: { $0.layers == project.layers }) { return (hit.stamp, hit.table) }
        nextStamp += 1
        let table = project.layerTable
        layerLists.insert((project.layers, nextStamp, table), at: 0)
        if layerLists.count > 16 { layerLists.removeLast() }
        return (nextStamp, table)
    }

    /// The colour and linetype an entity draws with (ByLayer resolved), and whether its layer is locked;
    /// nil when its layer is off or frozen.
    private static func style(of e: DrawingEntity, in table: [String: Layer], memo: inout [String: Layer?]) -> (aci: Int, linetype: String, locked: Bool)? {
        let layer: Layer?
        if let hit = memo[e.layer] { layer = hit } else { layer = table[e.layer.lowercased()]; memo[e.layer] = layer }
        guard let l = layer, l.isVisible else { return nil }
        let aci = (e.color != nil && e.color != DrawingEntity.byBlockColor) ? e.color! : l.color
        let linetype = (e.linetype != nil && !e.isByBlockLinetype) ? e.linetype! : l.linetype
        return (aci, linetype, l.isLocked)
    }

    /// What a block reference draws, made once for the reference, its block table and the layers as they are.
    func display(ofInsert e: DrawingEntity, project: Project) -> InsertDisplay {
        let layers = self.layers(of: project)
        var h = Hasher()
        h.combine(e); h.combine(stamp(of: project.blocks)); h.combine(layers.stamp)
        let fp = h.finalize()
        if let hit = insertDisplays[e.id], hit.0 == fp { return hit.1 }
        var out = InsertDisplay()
        let pieces = resolved(e, project: project)
        if pieces.isEmpty, case .insert(_, let pl, _) = e.geometry { out.missingAt = pl.position }
        var builder = StrokeChunkBuilder()
        var memo: [String: Layer?] = [:]
        for piece in pieces {
            guard let st = Self.style(of: piece, in: layers.table, memo: &memo) else { continue }
            if !builder.add(piece, aci: st.aci, linetype: st.linetype, locked: st.locked) {
                if piece.geometry.isInsert { continue }
                out.others.append(StyledEntity(entity: piece, bounds: piece.bounds, aci: st.aci, linetype: st.linetype, locked: st.locked))
            }
        }
        out.chunks = builder.take()
        if insertDisplays.count > 5000 { insertDisplays.removeAll() }
        insertDisplays[e.id] = (fp, out)
        return out
    }

    /// The drawing's own entities in draw order, made once for the entities, the layers and what is hidden.
    func display(ofModel project: Project, hidden: Set<UUID>) -> ModelDisplay {
        let layers = self.layers(of: project)
        var h = Hasher()
        h.combine(stamp(of: project.entities)); h.combine(layers.stamp); h.combine(hidden)
        let key = h.finalize()
        if let hit = modelDisplays.first(where: { $0.key == key }) { return hit.display }
        var out = ModelDisplay()
        var builder = StrokeChunkBuilder()
        var memo: [String: Layer?] = [:]
        for e in project.entities {
            guard !hidden.contains(e.id), let st = Self.style(of: e, in: layers.table, memo: &memo) else { continue }
            if e.geometry.isInsert {
                for c in builder.take() { out.items.append(.chunk(c)) }
                out.items.append(.insert(e))
            } else if !builder.add(e, aci: st.aci, linetype: st.linetype, locked: st.locked) {
                out.others.append(StyledEntity(entity: e, bounds: e.bounds, aci: st.aci, linetype: st.linetype, locked: st.locked))
            } else if builder.chunks.count >= 1 {
                for c in builder.chunks { out.items.append(.chunk(c)) }
                builder.dropFinished()
            }
        }
        for c in builder.take() { out.items.append(.chunk(c)) }
        modelDisplays.insert((key, out), at: 0)
        if modelDisplays.count > 16 { modelDisplays.removeLast() }       // the drawing and its references, each as shown
        return out
    }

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

    /// World-space entities of a block reference (resolved through nested
    /// blocks), cached on the insert and the block table.
    func resolved(_ e: DrawingEntity, project: Project) -> [DrawingEntity] {
        guard e.geometry.isInsert else { return [e] }
        return entry(e, project).1
    }

    /// Plan extents of any entity; block references use their resolved geometry.
    func bounds(of e: DrawingEntity, project: Project) -> Bounds2D? {
        guard e.geometry.isInsert else { return e.bounds }
        return entry(e, project).2
    }

    private func entry(_ e: DrawingEntity, _ project: Project) -> (Int, [DrawingEntity], Bounds2D?) {
        var h = Hasher()
        h.combine(e); h.combine(stamp(of: project.blocks))
        let fp = h.finalize()
        if let hit = inserts[e.id], hit.0 == fp { return hit }
        let r = BlockResolver.resolve(e, in: project)
        var b: Bounds2D? = nil
        for x in r { b = Bounds2D.union(b, x.bounds) }
        let v = (fp, r, b ?? e.bounds)
        if inserts.count > 5000 { inserts.removeAll() }
        inserts[e.id] = v
        return v
    }

    func invalidateBlocks() { inserts.removeAll(); insertDisplays.removeAll(); modelDisplays.removeAll() }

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

    // MARK: Hardscapes

    /// A hardscape worked out from its superlines as they are now.
    func hardscapeModel(for h: Hardscape, project: Project) -> HardscapeBuilder.Model {
        var hasher = Hasher()
        hasher.combine(h)
        for r in [h.perimeter] + h.gradeBreaks + h.islands + h.edges.compactMap(\.line) { if let fl = project.site(id: r.site)?.featureLine(id: r.line) { hasher.combine(fl) } else { hasher.combine(r) } }
        hasher.combine(project.linearUnit)
        let fp = hasher.finalize()
        if let (f, m) = hardscapes[h.id], f == fp { return m }
        let m = HardscapeBuilder.build(h, project: project)
        hardscapes[h.id] = (fp, m)
        return m
    }

    /// Corridor, grading and hardscape surfaces, which Civil 3D lists under Surfaces.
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
        for h in project.hardscapes where !h.listedLevels.isEmpty {
            out += hardscapeModel(for: h, project: project).listedSurfaces(unit: project.linearUnit)
        }
        return out
    }

    func invalidate(surface id: UUID) { surfaces[id] = nil }
    func invalidateAll() { surfaces = [:]; alignments = [:]; corridors = [:]; gradings = [:]; hardscapes = [:] }
}
