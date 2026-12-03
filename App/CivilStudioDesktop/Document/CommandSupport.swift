import Foundation
import CivilCore

/// Helpers shared by the CAD commands: applying transforms and copies to
/// mixed selections of plain entities and Civil 3D objects, ghost geometry
/// for previews, hit testing and object snaps.
enum CommandSupport {
    // MARK: Transforms and copies

    static func transform(_ refs: [EntityRef], by t: Transform2D, in p: inout Project) {
        var ents = Set<UUID>(), pts = Set<UUID>(), parcels = Set<UUID>(), fls = Set<UUID>(), aligns = Set<UUID>(), structs = Set<UUID>(), runs = Set<UUID>(), xrefs = Set<UUID>(), pdfs = Set<UUID>(), clouds = Set<UUID>()
        for r in refs {
            switch r {
            case .drawing(let id): ents.insert(id)
            case .cogoPoint(let id): pts.insert(id)
            case .parcel(_, let id): parcels.insert(id)
            case .featureLine(_, let id): fls.insert(id)
            case .alignment(let id): aligns.insert(id)
            case .structure(_, let id): structs.insert(id)
            case .pipeRun(_, let id): runs.insert(id)
            case .xref(let id): xrefs.insert(id)
            case .pdf(let id): pdfs.insert(id)
            case .pointCloud(let id): clouds.insert(id)
            }
        }
        p.transformXrefs(xrefs, by: t)
        p.transformPointClouds(clouds, by: t)
        p.transformPdfUnderlays(pdfs, by: t)
        p.transformEntities(ents, by: t)
        p.transformPoints(pts, by: t)
        p.transformParcels(parcels, by: t)
        p.transformFeatureLines(fls, by: t)
        p.transformAlignments(aligns, by: t)
        p.transformPipeRuns(runs, by: t)
        // Structures that sit on a moved run already followed it.
        p.transformStructures(structs.filter { sid in !p.pipeNetworks.contains { n in n.structure(id: sid).map { st in n.runs.contains { $0.id != nil && runs.contains($0.id) && $0.vertexIndex(at: st.location) != nil } } ?? false } }, by: t)
    }

    // MARK: Heights

    /// Raises or lowers the objects that have a height of their own: plain entities, COGO points,
    /// superlines, pipe runs, structures and point clouds. Parcels, alignments, references and PDF sheets
    /// have none and stay. Returns how many were raised.
    @discardableResult
    static func raise(_ refs: [EntityRef], by dz: Double, in p: inout Project) -> Int {
        guard abs(dz) > 1e-12 else { return 0 }
        var ents = Set<UUID>(), pts = Set<UUID>(), fls = Set<UUID>(), structs = Set<UUID>(), runs = Set<UUID>(), clouds = Set<UUID>()
        for r in refs {
            switch r {
            case .drawing(let id): ents.insert(id)
            case .cogoPoint(let id): pts.insert(id)
            case .featureLine(_, let id): fls.insert(id)
            case .structure(_, let id): structs.insert(id)
            case .pipeRun(_, let id): runs.insert(id)
            case .pointCloud(let id): clouds.insert(id)
            case .parcel, .alignment, .xref, .pdf: break
            }
        }
        p.raiseEntities(ents, by: dz)
        p.raisePoints(pts, by: dz)
        p.raiseFeatureLines(fls, by: dz)
        p.raisePipeRuns(runs, by: dz)
        p.raiseStructures(structs, by: dz)
        p.raisePointClouds(clouds, by: dz)
        return ents.count + pts.count + fls.count + structs.count + runs.count + clouds.count
    }

    /// The one elevation a set of objects sits at, when it does: flat linework, a point, a level superline.
    /// Nil when one of them has no single height (a point cloud, a superline on a slope) or they differ.
    static func commonElevation(of refs: [EntityRef], in p: Project) -> Double? {
        var z: Double?
        func take(_ v: Double) -> Bool {
            if let have = z { return abs(have - v) <= 1e-9 }
            z = v
            return true
        }
        for r in refs {
            switch r {
            case .drawing(let id):
                guard let e = p.entity(id: id), take(e.elevation) else { return nil }
            case .cogoPoint(let id):
                guard let pt = p.points.first(where: { $0.id == id }), take(pt.location.z) else { return nil }
            case .featureLine(let sid, let lid):
                guard let fl = p.site(id: sid)?.featureLine(id: lid), !fl.points.isEmpty else { return nil }
                for v in fl.points where !take(v.z) { return nil }
            case .parcel, .alignment, .xref, .pdf:
                continue  // no height: they do not say
            case .structure, .pipeRun, .pointCloud:
                return nil
            }
        }
        return z
    }

    /// The height of the point objects are moved from. Where the snap landed on several things at one spot
    /// in plan (a flat line ending on a COGO point), the one that is being moved says how high the spot is:
    /// its elevation is taken when it is among those found there.
    static func baseHeight(_ ctx: CommandContext, at p: Point2D, moving refs: [EntityRef]) -> Double? {
        guard let z = ctx.engine.lastPointHeight else { return nil }
        let found = ctx.engine.lastPointOtherElevations
        guard !found.isEmpty else { return z }
        let own = heights(of: refs, at: p, in: ctx.project)
        func among(_ v: Double, _ list: [Double]) -> Bool { list.contains { abs($0 - v) <= 1e-9 } }
        if among(z, own) { return z }
        return found.first { among($0, own) } ?? z
    }

    /// The elevations the objects have at a spot in plan: an entity's, a COGO point's, a superline's or a
    /// pipe's at a vertex or the middle of a segment there, a structure's rim.
    static func heights(of refs: [EntityRef], at q: Point2D, in p: Project) -> [Double] {
        let near = 1e-6 * max(1, abs(q.x), abs(q.y))
        var out: [Double] = []
        func along(_ v: [Point3D], closed: Bool) {
            for (i, a) in v.enumerated() {
                if a.plan.distance(to: q) <= near { out.append(a.z) }
                guard i + 1 < v.count || (closed && v.count > 2) else { continue }
                let b = v[(i + 1) % v.count]
                if a.plan.interpolated(to: b.plan, t: 0.5).distance(to: q) <= near { out.append((a.z + b.z) / 2) }
            }
        }
        for r in refs {
            switch r {
            case .drawing(let id): if let e = p.entity(id: id) { out.append(e.elevation) }
            case .cogoPoint(let id): if let pt = p.points.first(where: { $0.id == id }), pt.location.plan.distance(to: q) <= near { out.append(pt.location.z) }
            case .featureLine(let sid, let lid): if let fl = p.site(id: sid)?.featureLine(id: lid) { along(fl.points, closed: fl.closed) }
            case .pipeRun(let nid, let rid): if let run = p.pipeNetworks.first(where: { $0.id == nid })?.run(id: rid) { along(run.points, closed: false) }
            case .structure(let nid, let sid): if let st = p.pipeNetworks.first(where: { $0.id == nid })?.structure(id: sid), st.location.distance(to: q) <= near { out.append(st.rimElevation) }
            case .parcel, .alignment, .pdf: out.append(0)
            case .xref, .pointCloud: break
            }
        }
        return out
    }

    /// How far MOVE, COPY and ALIGN raise what they move, from the heights of the two points picked.
    /// The second point has to carry a height (an object snap, a pick on an object in the 3D view, or a
    /// typed x,y,z; none of them with OSNAPZ at 1, bar the typed one); the first one's is its own or, when
    /// it has none (a free pick), the one height the objects all sit at. A typed @dx,dy,dz says the rise
    /// outright.
    static func rise(from base: Double?, to target: Double?, typed: Double?, moving refs: [EntityRef], in p: Project) -> Double {
        if let typed { return typed }
        guard let target, let from = base ?? commonElevation(of: refs, in: p) else { return 0 }
        return target - from
    }

    /// The line MOVE and COPY log about a change of height.
    static func riseNote(_ dz: Double, raised n: Int, of total: Int, unit: String) -> String? {
        guard abs(dz) > 1e-12 else { return nil }
        if n == 0 { return "Nothing selected has a height of its own: nothing was raised or lowered." }
        var s = String(format: "%@ %.4f %@", dz > 0 ? "Raised" : "Lowered", abs(dz), unit)
        if n < total { s += " (\(n) of \(total) object\(total == 1 ? "" : "s"): the rest have no height of their own)" }
        return s + "."
    }

    /// Copies the objects, transformed; returns the new references.
    @discardableResult
    static func duplicate(_ refs: [EntityRef], by t: Transform2D, in p: inout Project) -> [EntityRef] {
        var out: [EntityRef] = []
        for r in refs {
            switch r {
            case .drawing(let id):
                guard let e = p.entity(id: id) else { continue }
                var c = t.apply(e); c.id = UUID()
                p.entities.append(c); out.append(.drawing(c.id))
            case .cogoPoint(let id):
                guard let pt = p.points.first(where: { $0.id == id }) else { continue }
                var c = pt; c.id = UUID(); c.number = p.nextPointNumber; c.location = t.apply(pt.location); c.name = nil
                p.points.append(c); out.append(.cogoPoint(c.id))
            case .parcel(let sid, let pid):
                guard let si = p.sites.firstIndex(where: { $0.id == sid }), let pc = p.sites[si].parcels.first(where: { $0.id == pid }) else { continue }
                var c = pc; c.id = UUID(); c.number = p.sites[si].nextParcelNumber; c.name = "Property : \(c.number)"; c.vertices = pc.vertices.map { t.apply($0) }
                p.sites[si].parcels.append(c); out.append(.parcel(site: sid, parcel: c.id))
            case .featureLine(let sid, let lid):
                guard let si = p.sites.firstIndex(where: { $0.id == sid }), let fl = p.sites[si].featureLines.first(where: { $0.id == lid }) else { continue }
                var c = fl; c.id = UUID(); c.name = p.uniqueName(fl.name, existing: p.sites[si].featureLines.map(\.name)); c.points = fl.points.map { t.apply($0) }
                p.sites[si].featureLines.append(c); out.append(.featureLine(site: sid, line: c.id))
            case .alignment(let id):
                guard let a = p.alignment(id: id) else { continue }
                var c = a; c.id = UUID(); c.name = p.uniqueName(a.name, existing: p.alignments.map(\.name)); c.profiles = []; c.sampleLineGroups = []
                p.alignments.append(c)
                p.transformAlignments([c.id], by: t)
                out.append(.alignment(c.id))
            case .structure:
                continue  // structures only make sense inside their network
            case .pipeRun(let nid, let rid):
                guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == nid }), let r0 = p.pipeNetworks[ni].run(id: rid) else { continue }
                var c = r0; c.id = UUID(); c.name = p.pipeNetworks[ni].uniqueRunName(); c.points = r0.points.map { t.apply($0) }
                p.pipeNetworks[ni].runs.append(c); out.append(.pipeRun(network: nid, run: c.id))
            case .xref(let id):
                guard let x = p.xref(id: id) else { continue }
                var c = x; c.id = UUID(); c.name = p.uniqueXrefName(x.name); c.placement = x.placement.applying(t)
                p.xrefs.append(c); out.append(.xref(c.id))
            case .pdf(let id):
                guard let u = p.pdfUnderlay(id: id) else { continue }
                var c = u.applying(t); c.id = UUID(); c.name = p.uniquePdfName(u.name)
                p.pdfUnderlays.append(c); out.append(.pdf(c.id))
            case .pointCloud(let id):
                guard let pc = p.pointCloud(id: id) else { continue }
                var c = pc.applying(t); c.id = UUID(); c.name = p.uniquePointCloudName(pc.name)
                p.pointClouds.append(c); out.append(.pointCloud(c.id))
            }
        }
        return out
    }

    static func erase(_ refs: [EntityRef], in p: inout Project) {
        for r in refs {
            switch r {
            case .drawing(let id): p.entities.removeAll { $0.id == id }
            case .cogoPoint(let id): p.points.removeAll { $0.id == id }
            case .parcel(let sid, let pid): if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].parcels.removeAll { $0.id == pid } }
            case .featureLine(let sid, let lid):
                if let i = p.sites.firstIndex(where: { $0.id == sid }) {
                    p.sites[i].featureLines.removeAll { $0.id == lid }
                    for gi in p.sites[i].gradingGroups.indices { p.sites[i].gradingGroups[gi].gradings.removeAll { $0.featureLineID == lid } }
                }
            case .alignment(let id):
                p.alignments.removeAll { $0.id == id }
                p.corridors.removeAll { $0.baselines.contains { $0.alignmentID == id } }
            case .structure(let nid, let sid): if let i = p.pipeNetworks.firstIndex(where: { $0.id == nid }) { p.pipeNetworks[i].removeStructure(sid) }
            case .pipeRun(let nid, let rid): if let i = p.pipeNetworks.firstIndex(where: { $0.id == nid }) { p.pipeNetworks[i].removeRun(rid) }
            case .xref(let id): p.xrefs.removeAll { $0.id == id }
            case .pdf(let id): p.pdfUnderlays.removeAll { $0.id == id }
            case .pointCloud(let id): p.pointClouds.removeAll { $0.id == id }
            }
        }
    }

    // MARK: Ghosts and geometry of civil objects

    /// A plain-entity stand-in for any selectable object (used for previews,
    /// EXPLODE, OFFSET of civil objects and the Toolspace "from objects" commands).
    static func ghost(_ ref: EntityRef, _ doc: ProjectDocument) -> DrawingEntity? {
        let p = doc.project
        switch ref {
        case .drawing(let id): return p.entity(id: id)
        case .cogoPoint(let id): return p.points.first { $0.id == id }.map { DrawingEntity(geometry: .point($0.location.plan)) }
        case .parcel(let sid, let pid):
            guard let pc = p.site(id: sid)?.parcels.first(where: { $0.id == pid }) else { return nil }
            return DrawingEntity(layer: "Parcels", geometry: .polyline(vertices: pc.vertices.map { PolylineVertex($0) }, closed: true))
        case .featureLine(let sid, let lid):
            guard let fl = p.site(id: sid)?.featureLine(id: lid) else { return nil }
            return DrawingEntity(layer: "Superlines", geometry: .polyline(vertices: fl.points.map { PolylineVertex($0.plan) }, closed: fl.closed))
        case .alignment(let id):
            guard let a = p.alignment(id: id) else { return nil }
            let g = doc.cache.geometry(for: a)
            var v: [PolylineVertex] = []
            for e in g.entities {
                switch e {
                case .line(let s, _): v.append(PolylineVertex(s))
                case .arc(let s, _, _, _, let cw, _): let b = tan(abs(e.sweepAngle) / 4); v.append(PolylineVertex(s, bulge: cw ? -b : b))
                }
            }
            if let last = g.entities.last { v.append(PolylineVertex(last.end)) }
            guard v.count >= 2 else { return nil }
            return DrawingEntity(layer: "Alignments", geometry: .polyline(vertices: v, closed: false))
        case .structure(let nid, let sid):
            guard let s = p.pipeNetwork(id: nid)?.structure(id: sid) else { return nil }
            let fp = p.structureCatalog.type(id: s.structureTypeID).map { p.structureCatalog.footprint(of: $0) }
            return DrawingEntity(layer: "Pipe Networks", geometry: .circle(center: s.location, radius: max((fp.map { max($0.length, $0.width) } ?? 0.6) / 2, 0.15)))
        case .pipeRun(let nid, let rid):
            guard let r = p.pipeNetwork(id: nid)?.run(id: rid), r.points.count >= 2 else { return nil }
            return DrawingEntity(layer: "Pipe Networks", geometry: .polyline(vertices: r.points.map { PolylineVertex($0.plan) }, closed: false))
        case .xref(let id):
            // The reference's extents box (its content is read-only).
            guard let x = p.xref(id: id) else { return nil }
            let b = doc.xrefs.resolved(x).bounds ?? Bounds2D(points: [x.placement.position])!.expanded(by: 1)
            return DrawingEntity(layer: x.layer, geometry: .polyline(vertices: [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)].map { PolylineVertex($0) }, closed: true))
        case .pdf(let id):
            guard let u = p.pdfUnderlay(id: id) else { return nil }
            return DrawingEntity(layer: u.layer, geometry: .polyline(vertices: u.worldCorners.map { PolylineVertex($0) }, closed: true))
        case .pointCloud(let id):
            guard let c = p.pointCloud(id: id), let b = c.bounds(drawingUnit: p.linearUnit) else { return nil }
            return DrawingEntity(layer: c.layer, geometry: .polyline(vertices: [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)].map { PolylineVertex($0) }, closed: true))
        }
    }

    static func ghosts(_ refs: [EntityRef], _ doc: ProjectDocument) -> [DrawingEntity] { refs.compactMap { ghost($0, doc) } }

    static func describe(_ ref: EntityRef, _ doc: ProjectDocument) -> String {
        let p = doc.project
        switch ref {
        case .drawing(let id):
            guard let e = p.entity(id: id) else { return "" }
            var s = "\(e.typeName)  Layer: \"\(e.layer)\"  Color: \(e.color.map { "\($0)" } ?? "BYLAYER")"
            switch e.geometry {
            case .line(let a, let b):
                s += String(format: "\n  from point, X=%.4f  Y=%.4f\n  to point,   X=%.4f  Y=%.4f\n  Length = %.4f, Angle in XY Plane = %.4f°  %@", a.x, a.y, b.x, b.y, e.length, CadGeometry.normalizeAngle((b - a).angle) * 180 / .pi, Bearing.quadrantBearing(from: a, to: b))
            case .polyline(let v, let closed):
                s += String(format: "\n  %@  %d vertices\n  length %.4f%@", closed ? "Closed" : "Open", v.count, e.length, closed ? String(format: "  area %.4f", e.area) : "")
            case .circle(let c, let r):
                s += String(format: "\n  center point, X=%.4f  Y=%.4f\n  radius %.4f  circumference %.4f  area %.4f", c.x, c.y, r, 2 * .pi * r, .pi * r * r)
            case .arc(let c, let r, let a0, let a1):
                s += String(format: "\n  center point, X=%.4f  Y=%.4f\n  radius %.4f  start angle %.4f°  end angle %.4f°  length %.4f", c.x, c.y, r, a0 * 180 / .pi, a1 * 180 / .pi, e.length)
            case .point(let q):
                s += String(format: "\n  at point, X=%.4f  Y=%.4f  Z=%.4f", q.x, q.y, e.elevation)
            case .text(let q, let h, let rot, let value):
                s += String(format: "\n  start point, X=%.4f  Y=%.4f  height %.4f  rotation %.2f°\n  text: %@", q.x, q.y, h, rot * 180 / .pi, value)
            case .xline(let q, let d), .ray(let q, let d):
                s += String(format: "\n  base point, X=%.4f  Y=%.4f  direction %.4f°", q.x, q.y, CadGeometry.normalizeAngle(d.angle) * 180 / .pi)
            case .insert(let b, let pl, let values):
                let def = p.block(id: b)
                s = "INSERT  Layer: \"\(e.layer)\"  Color: \(e.color.map { $0 == 0 ? "BYBLOCK" : "\($0)" } ?? "BYLAYER")"
                s += String(format: "\n  Block name: \"%@\"  (%d object(s))\n  at point, X=%.4f  Y=%.4f  Z=%.4f\n  X scale factor %.4f  Y scale factor %.4f  rotation angle %.4f°", def?.name ?? "?", def?.entities.count ?? 0, pl.position.x, pl.position.y, e.elevation, pl.scale.dx, pl.scale.dy, pl.rotation * 180 / .pi)
                for v in values { s += "\n  \(v.tag) = \"\(v.value)\"" }
            case .attributeDefinition(let a):
                s += String(format: "\n  tag %@  prompt \"%@\"  default \"%@\"\n  start point, X=%.4f  Y=%.4f  height %.4f  rotation %.2f°%@%@", a.tag, a.prompt, a.defaultValue, a.insertion.x, a.insertion.y, a.height, a.rotation * 180 / .pi, a.isInvisible ? "  invisible" : "", a.isConstant ? "  constant" : "")
            }
            return s
        case .cogoPoint(let id):
            guard let pt = p.points.first(where: { $0.id == id }) else { return "" }
            return String(format: "AECC_COGO_POINT  number %d  E %.4f  N %.4f  Z %.4f  \"%@\"", pt.number, pt.easting, pt.northing, pt.elevation, pt.rawDescription)
        case .parcel(let sid, let pid):
            guard let pc = p.site(id: sid)?.parcels.first(where: { $0.id == pid }) else { return "" }
            return String(format: "AECC_PARCEL  %@  area %.4f  perimeter %.4f  %d segments", pc.name, pc.area, pc.perimeter, pc.segments.count)
        case .featureLine(let sid, let lid):
            guard let fl = p.site(id: sid)?.featureLine(id: lid) else { return "" }
            return String(format: "AECC_FEATURE_LINE  %@  %d points  length %.4f  %@", fl.name, fl.points.count, fl.length, fl.closed ? "closed" : "open")
        case .alignment(let id):
            guard let a = p.alignment(id: id) else { return "" }
            let g = doc.cache.geometry(for: a)
            return String(format: "AECC_ALIGNMENT  %@  length %.4f  %d entities  stations %@ to %@", a.name, g.length, g.entities.count, StationFormatter(unit: p.linearUnit).string(for: g.startingStation), StationFormatter(unit: p.linearUnit).string(for: g.endStation))
        case .structure(let nid, let sid):
            guard let n = p.pipeNetwork(id: nid), let s = n.structure(id: sid) else { return "" }
            let t = p.structureCatalog.type(id: s.structureTypeID)
            return String(format: "AECC_STRUCTURE  %@  %@  E %.4f  N %.4f  rim %.4f  sump %.4f  rotation %.2f°  %d connection(s)", s.name, t?.name ?? "?", s.location.x, s.location.y, s.rimElevation, n.sumpElevation(of: s, catalog: p.structureCatalog), s.rotation, n.connections(at: s.id).count)
        case .pipeRun(let nid, let rid):
            guard let n = p.pipeNetwork(id: nid), let r = n.run(id: rid) else { return "" }
            let t = p.pipeCatalog.type(id: r.pipeTypeID)
            let slopes = r.slopes()
            return String(format: "AECC_PIPE  %@  %@  %d vertices  length %.4f (slope length %.4f)  inverts %.4f → %.4f  slope %.2f%% to %.2f%%", r.name, t?.name ?? "?", r.points.count, r.length, r.slopeLength, r.points.first?.z ?? 0, r.points.last?.z ?? 0, slopes.min() ?? 0, slopes.max() ?? 0)
        case .xref(let id):
            guard let x = p.xref(id: id) else { return "" }
            let r = doc.xrefs.resolved(x)
            return String(format: "XREF  \"%@\"  %@  %@  Layer: \"%@\"\n  path %@%@\n  at point, X=%.4f  Y=%.4f  scale %.4f × %.4f  rotation %.4f°%@", x.name, x.kind.rawValue, r.status.text, x.layer, x.path, x.isRelative ? " (relative)" : "", x.placement.position.x, x.placement.position.y, x.placement.scale.dx, x.placement.scale.dy, x.placement.rotation * 180 / .pi, x.clip == nil ? "" : "  clipped")
        case .pdf(let id):
            guard let u = p.pdfUnderlay(id: id) else { return "" }
            let a = u.worldPoints.first ?? .zero, b = u.worldPoints.count > 1 ? u.worldPoints[1] : .zero
            return String(format: "PDF_UNDERLAY  \"%@\"  page %d  Layer: \"%@\"\n  file %@\n  paper %.1f × %.1f in  scale 1 in = %.4f  rotation %.4f°\n  A: X=%.4f  Y=%.4f   B: X=%.4f  Y=%.4f", u.name, u.pageIndex + 1, u.layer, u.path, u.pageWidth / 72, u.pageHeight / 72, u.unitsPerInch, u.rotation * 180 / .pi, a.x, a.y, b.x, b.y)
        case .pointCloud(let id):
            guard let c = p.pointCloud(id: id) else { return "" }
            let st = doc.pointClouds.status(of: c)
            var s = String(format: "AECC_POINT_CLOUD  \"%@\"  %@  Layer: \"%@\"\n  file %@%@\n  %llu points  %@  unit %@\n  extents X %.3f to %.3f  Y %.3f to %.3f  Z %.3f to %.3f (file units)\n  at point, X=%.4f  Y=%.4f  scale %.4f × %.4f  rotation %.4f°\n  style %@, point size %.0f px%@, density %.0f%%", c.name, st.text, c.layer, c.path, c.isRelative ? " (relative)" : "", c.pointCount, c.coordinateSystem ?? "no coordinate system", (c.unit ?? p.linearUnit).rawValue, c.minimum.x, c.maximum.x, c.minimum.y, c.maximum.y, c.minimum.z, c.maximum.z, c.placement.position.x, c.placement.position.y, c.placement.scale.dx, c.placement.scale.dy, c.placement.rotation * 180 / .pi, c.style.colorMode.rawValue, c.style.pointSize, c.style.eyeDomeLighting ? ", EDL" : "", c.style.density * 100)
            for crop in c.crops { s += "\n  crop \"\(crop.name)\": \(crop.vertices.count) vertices\(crop.inverted ? ", inverted" : "")\(crop.isEnabled ? "" : ", off")" }
            if let l = st.loaded { s += "\n  octree: \(l.hierarchy.entries.count) nodes, \(l.hierarchy.maxLevel + 1) levels, \(l.loadedCount) loaded" }
            return s
        }
    }

    // MARK: Hit testing

    /// The selectable object nearest `w` within `tolerance` (drawing units).
    /// The nearest object to a point: what a command is given that asks for one object of a kind it names
    /// itself (a line to trim, a pipe to edit).
    static func hit(at w: Point2D, tolerance tol: Double, _ doc: ProjectDocument) -> EntityRef? {
        PickRanking.nearest(candidates(at: w, tolerance: tol, doc), tolerance: tol)
    }

    /// Everything under a click, the object the click means first (`PickRanking`): a survey point or a
    /// structure before a line that passes over it. What a click that selects is given.
    static func hits(at w: Point2D, tolerance tol: Double, _ doc: ProjectDocument) -> [EntityRef] {
        PickRanking.ranked(candidates(at: w, tolerance: tol, doc), tolerance: tol)
    }

    private static func candidates(at w: Point2D, tolerance tol: Double, _ doc: ProjectDocument) -> [PickRanking.Candidate<EntityRef>] {
        let p = doc.project
        let vs = doc.viewState
        var found: [PickRanking.Candidate<EntityRef>] = []
        let hidden = doc.hiddenRefs
        func consider(_ d: Double, _ r: EntityRef, _ kind: PickRanking.Kind = .line) { if d < tol, !hidden.contains(r) { found.append(PickRanking.Candidate(r, distance: d, kind: kind)) } }
        // Drawing entities (visible, unlocked layers); text by its box.
        let visible = p.visibleLayerNames, locked = p.lockedLayerNames
        for e in p.entities where visible.contains(e.layer.lowercased()) && !locked.contains(e.layer.lowercased()) {
            guard let b = doc.cache.bounds(of: e, project: p), b.expanded(by: tol).minX <= w.x, b.expanded(by: tol).maxX >= w.x, b.expanded(by: tol).minY <= w.y, b.expanded(by: tol).maxY >= w.y else { continue }
            switch e.geometry {
            case .text, .attributeDefinition:
                consider(0, .drawing(e.id))
            case .insert:
                // Nearest piece of the resolved block (text pieces by their box).
                var d = e.distance(to: w)
                for r in doc.cache.resolved(e, project: p) {
                    if case .text = r.geometry, let rb = r.bounds, rb.minX <= w.x, rb.maxX >= w.x, rb.minY <= w.y, rb.maxY >= w.y { d = 0; break }
                    d = min(d, r.distance(to: w))
                }
                consider(d, .drawing(e.id))
            case .point:
                consider(e.distance(to: w), .drawing(e.id), .spot)
            default:
                consider(e.distance(to: w), .drawing(e.id))
            }
        }
        if vs.showPoints { for pt in p.points { consider(pt.location.plan.distance(to: w), .cogoPoint(pt.id), .spot) } }
        for x in p.xrefs where visible.contains(x.layer.lowercased()) && !locked.contains(x.layer.lowercased()) {
            let r = doc.xrefs.resolved(x)
            // A reference under the host content: slightly further away than anything of the host's.
            consider(doc.xrefs.distance(from: w, to: r) + tol * 0.05, .xref(x.id), .underlay)
        }
        // PDF underlays select by their frame, so drawing on top of a sheet stays pickable.
        for u in p.pdfUnderlays where u.isOn && visible.contains(u.layer.lowercased()) && !locked.contains(u.layer.lowercased()) {
            consider(PolygonGeometry.distance(from: w, toPolyline: u.worldCorners, closed: true) + tol * 0.1, .pdf(u.id), .underlay)
        }
        // Point clouds select by their nearest loaded point (Civil 3D's node snap), under host content.
        for c in p.pointClouds where !c.isUnloaded && visible.contains(c.layer.lowercased()) && !locked.contains(c.layer.lowercased()) {
            consider(doc.pointClouds.distance(from: w, to: c, tolerance: tol) + tol * 0.08, .pointCloud(c.id), .underlay)
        }
        if vs.showPipeNetworks {
            for n in p.pipeNetworks {
                for s in n.structures {
                    let fp = p.structureCatalog.type(id: s.structureTypeID).map { p.structureCatalog.footprint(of: $0) }
                    consider(max(0, s.location.distance(to: w) - (fp.map { max($0.length, $0.width) } ?? 0.6) / 2), .structure(network: n.id, structure: s.id), .spot)
                }
                for r in n.runs where r.points.count >= 2 {
                    let outer = p.pipeCatalog.type(id: r.pipeTypeID)?.outerDiameter ?? 0.3
                    consider(max(0, PolygonGeometry.distance(from: w, toPolyline: r.points.map(\.plan), closed: false) - outer / 2) + 1e-6, .pipeRun(network: n.id, run: r.id))
                }
            }
        }
        for a in p.alignments {
            let g = doc.cache.geometry(for: a)
            if let so = g.stationOffset(of: w), abs(so.offset) < tol, so.station >= g.startingStation - tol, so.station <= g.endStation + tol { consider(abs(so.offset), .alignment(a.id)) }
        }
        if vs.showFeatureLines {
            for site in p.sites { for fl in site.featureLines { consider(PolygonGeometry.distance(from: w, toPolyline: fl.points.map(\.plan), closed: fl.closed), .featureLine(site: site.id, line: fl.id)) } }
        }
        if vs.showParcels {
            for site in p.sites { for pc in site.parcels { consider(PolygonGeometry.distance(from: w, toPolyline: pc.vertices, closed: true), .parcel(site: site.id, parcel: pc.id)) } }
        }
        return found
    }

    /// A line for a list of objects to choose from: what it is and which one.
    static func shortLabel(_ ref: EntityRef, _ doc: ProjectDocument) -> String {
        let p = doc.project
        func named(_ kind: String, _ name: String?) -> String { (name ?? "").isEmpty ? kind : "\(kind)  \(name!)" }
        switch ref {
        case .drawing(let id):
            guard let e = p.entity(id: id) else { return "Object" }
            let kind = e.typeName == "LWPOLYLINE" ? "Polyline" : e.typeName.prefix(1) + e.typeName.dropFirst().lowercased()
            switch e.geometry {
            case .insert(let b, _, _): return named("Block", p.block(id: b)?.name) + "  ·  \(e.layer)"
            case .text(_, _, _, let value): return "Text  \"\(value.count > 18 ? value.prefix(18) + "…" : value)\"  ·  \(e.layer)"
            case .point: return "\(kind)  ·  \(e.layer)"
            case .circle(_, let r): return "\(kind)  R \(String(format: "%.2f", r))  ·  \(e.layer)"
            default:
                // Two lines on one layer read alike: their lengths tell them apart.
                let long = e.length
                return (long > 0 && long.isFinite ? "\(kind)  L \(String(format: "%.2f", long))" : String(kind)) + "  ·  \(e.layer)"
            }
        case .cogoPoint(let id):
            guard let pt = p.points.first(where: { $0.id == id }) else { return "Point" }
            return "Point \(pt.number)" + (pt.rawDescription.isEmpty ? "" : "  \(pt.rawDescription)")
        case .parcel(let sid, let pid): return named("Parcel", p.site(id: sid)?.parcels.first { $0.id == pid }?.name)
        case .featureLine(let sid, let lid): return named("Superline", p.site(id: sid)?.featureLine(id: lid)?.name)
        case .alignment(let id): return named("Alignment", p.alignment(id: id)?.name)
        case .structure(let nid, let sid): return named("Structure", p.pipeNetwork(id: nid)?.structures.first { $0.id == sid }?.name)
        case .pipeRun(let nid, let rid): return named("Pipe", p.pipeNetwork(id: nid)?.runs.first { $0.id == rid }?.name)
        case .xref(let id): return named("Reference", p.xref(id: id)?.name)
        case .pdf(let id): return named("PDF", p.pdfUnderlays.first { $0.id == id }?.name)
        case .pointCloud(let id): return named("Point cloud", p.pointClouds.first { $0.id == id }?.name)
        }
    }

    /// Every object that can be hidden or isolated (drawing entities, points,
    /// civil objects with a reference, underlays), visible layers only.
    static func allRefs(_ doc: ProjectDocument) -> [EntityRef] {
        let p = doc.project
        let visible = p.visibleLayerNames
        var out: [EntityRef] = p.entities.filter { visible.contains($0.layer.lowercased()) }.map { .drawing($0.id) }
        out += p.points.map { .cogoPoint($0.id) }
        for s in p.sites { out += s.parcels.map { .parcel(site: s.id, parcel: $0.id) }; out += s.featureLines.map { .featureLine(site: s.id, line: $0.id) } }
        out += p.alignments.map { .alignment($0.id) }
        for n in p.pipeNetworks { out += n.structures.map { .structure(network: n.id, structure: $0.id) }; out += n.runs.map { .pipeRun(network: n.id, run: $0.id) } }
        out += p.xrefs.filter { visible.contains($0.layer.lowercased()) }.map { .xref($0.id) }
        out += p.pdfUnderlays.filter { $0.isOn && visible.contains($0.layer.lowercased()) }.map { .pdf($0.id) }
        out += p.pointClouds.filter { !$0.isUnloaded && visible.contains($0.layer.lowercased()) }.map { .pointCloud($0.id) }
        return out
    }

    /// Objects inside a window (all vertices inside) or crossing it.
    static func refs(in r: Bounds2D, crossing: Bool, _ doc: ProjectDocument) -> [EntityRef] {
        let hidden = doc.hiddenRefs
        return refsUnfiltered(in: r, crossing: crossing, doc).filter { !hidden.contains($0) }
    }

    private static func refsUnfiltered(in r: Bounds2D, crossing: Bool, _ doc: ProjectDocument) -> [EntityRef] {
        let p = doc.project
        var out: [EntityRef] = []
        func inside(_ q: Point2D) -> Bool { q.x >= r.minX && q.x <= r.maxX && q.y >= r.minY && q.y <= r.maxY }
        func polyTest(_ pts: [Point2D], closed: Bool) -> Bool {
            guard !pts.isEmpty else { return false }
            if pts.allSatisfy(inside) { return true }
            guard crossing else { return false }
            if pts.contains(where: inside) { return true }
            let corners = [Point2D(x: r.minX, y: r.minY), Point2D(x: r.maxX, y: r.minY), Point2D(x: r.maxX, y: r.maxY), Point2D(x: r.minX, y: r.maxY)]
            let n = closed ? pts.count : pts.count - 1
            for i in 0..<max(n, 0) {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                for k in 0..<4 {
                    if let x = CadGeometry.lineLineIntersection(a, b, corners[k], corners[(k + 1) % 4]), x.t >= 0, x.t <= 1, x.u >= 0, x.u <= 1 { return true }
                }
            }
            return false
        }
        let visible = p.visibleLayerNames, locked = p.lockedLayerNames
        for e in p.entities where visible.contains(e.layer.lowercased()) && !locked.contains(e.layer.lowercased()) {
            switch e.geometry {
            case .point(let q): if inside(q) { out.append(.drawing(e.id)) }
            case .text:
                if let b = e.bounds, polyTest([Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], closed: true) { out.append(.drawing(e.id)) }
            case .xline, .ray:
                if let s = e.cuttingSegments.first, crossing, polyTest([s.start, s.end], closed: false) { out.append(.drawing(e.id)) }
            case .attributeDefinition:
                if let b = e.bounds, polyTest([Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], closed: true) { out.append(.drawing(e.id)) }
            case .insert:
                // Window: every piece inside; crossing: any piece touched.
                let pieces = doc.cache.resolved(e, project: p)
                guard !pieces.isEmpty else { if inside(e.endpoints[0]) { out.append(.drawing(e.id)) }; break }
                var all = true, any = false
                for r in pieces {
                    let pts: [Point2D]
                    if case .text = r.geometry, let b = r.bounds { pts = [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)] }
                    else { pts = r.polylinePoints(chordTolerance: 0.2) }
                    if pts.isEmpty { continue }
                    if pts.allSatisfy(inside) { any = true } else { all = false; if crossing, polyTest(pts, closed: r.isClosed) { any = true } }
                }
                if all && any || (crossing && any) { out.append(.drawing(e.id)) }
            default:
                if polyTest(e.polylinePoints(chordTolerance: 0.2), closed: e.isClosed) { out.append(.drawing(e.id)) }
            }
        }
        if doc.viewState.showPoints { for pt in p.points where inside(pt.location.plan) { out.append(.cogoPoint(pt.id)) } }
        for x in p.xrefs where visible.contains(x.layer.lowercased()) && !locked.contains(x.layer.lowercased()) {
            guard let b = doc.xrefs.resolved(x).bounds else { continue }
            if polyTest([Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], closed: true) { out.append(.xref(x.id)) }
        }
        for u in p.pdfUnderlays where u.isOn && visible.contains(u.layer.lowercased()) && !locked.contains(u.layer.lowercased()) {
            if polyTest(u.worldCorners, closed: true) { out.append(.pdf(u.id)) }
        }
        for c in p.pointClouds where !c.isUnloaded && visible.contains(c.layer.lowercased()) && !locked.contains(c.layer.lowercased()) {
            guard let b = c.bounds(drawingUnit: p.linearUnit) else { continue }
            if polyTest([Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], closed: true) { out.append(.pointCloud(c.id)) }
        }
        for site in p.sites {
            if doc.viewState.showParcels { for pc in site.parcels where polyTest(pc.vertices, closed: true) { out.append(.parcel(site: site.id, parcel: pc.id)) } }
            if doc.viewState.showFeatureLines { for fl in site.featureLines where polyTest(fl.points.map(\.plan), closed: fl.closed) { out.append(.featureLine(site: site.id, line: fl.id)) } }
        }
        for a in p.alignments where polyTest(doc.cache.geometry(for: a).polyline(chordTolerance: 0.5), closed: false) { out.append(.alignment(a.id)) }
        if doc.viewState.showPipeNetworks {
            for n in p.pipeNetworks {
                for s in n.structures where inside(s.location) { out.append(.structure(network: n.id, structure: s.id)) }
                for r in n.runs where polyTest(r.points.map(\.plan), closed: false) { out.append(.pipeRun(network: n.id, run: r.id)) }
            }
        }
        return out
    }

    // MARK: Object snaps

    /// Finds the best object snap near the cursor. `base` enables PERpendicular
    /// and TANgent snaps relative to the previous point.
    static func snap(near c: Point2D, tolerance tol: Double, modes: Set<OsnapMode>, base: Point2D?, _ doc: ProjectDocument) -> SnapResult? {
        guard !modes.isEmpty else { return nil }
        let p = doc.project
        var candidates: [(Point2D, OsnapMode, Double, Double?)] = []  // point, mode, priority weight, elevation
        func add(_ q: Point2D, _ m: OsnapMode, _ w: Double, _ z: Double? = nil) { if q.distance(to: c) <= tol { candidates.append((q, m, w, z)) } }
        /// Everything snapped to has an elevation, as in AutoCAD: its own, and 0 for what is flat.
        func height(_ e: DrawingEntity) -> Double? { e.elevation }
        func height(_ z: Double) -> Double? { z }
        let window = Bounds2D(minX: c.x - tol, minY: c.y - tol, maxX: c.x + tol, maxY: c.y + tol)
        func near(_ b: Bounds2D?) -> Bool {
            guard let b else { return false }
            return b.minX <= window.maxX && b.maxX >= window.minX && b.minY <= window.maxY && b.maxY >= window.minY
        }
        var nearEntities: [DrawingEntity] = []
        let visible = p.visibleLayerNames
        // Nothing snaps to what is not drawn: hidden for now (Hide, Isolate) or switched off in the Prospector.
        let hidden = doc.hiddenRefs
        for e in p.entities where visible.contains(e.layer.lowercased()) && !hidden.contains(.drawing(e.id)) {
            if case .xline = e.geometry { nearEntities.append(e); continue }
            if case .ray = e.geometry { nearEntities.append(e); continue }
            guard let b = doc.cache.bounds(of: e, project: p), b.expanded(by: tol).minX <= c.x, b.expanded(by: tol).maxX >= c.x, b.expanded(by: tol).minY <= c.y, b.expanded(by: tol).maxY >= c.y else { continue }
            if case .insert(_, let pl, _) = e.geometry {
                // INSertion snap on the reference itself, then its resolved pieces.
                if modes.contains(.node) || modes.contains(.endpoint) { add(pl.position, .node, 0.1, height(e)) }
                for r in doc.cache.resolved(e, project: p) {
                    if let rb = r.bounds, rb.expanded(by: tol).minX <= c.x, rb.expanded(by: tol).maxX >= c.x, rb.expanded(by: tol).minY <= c.y, rb.expanded(by: tol).maxY >= c.y { nearEntities.append(r) }
                }
                continue
            }
            nearEntities.append(e)
        }
        for x in p.xrefs where visible.contains(x.layer.lowercased()) && !hidden.contains(.xref(x.id)) {
            let r = doc.xrefs.resolved(x)
            guard let b = r.bounds, near(b) else { continue }
            nearEntities.append(contentsOf: doc.xrefs.snapEntities(of: r, near: window))
        }
        for u in p.pdfUnderlays where u.isOn && !hidden.contains(.pdf(u.id)) && visible.contains(u.layer.lowercased()) && near(u.bounds) {
            nearEntities.append(DrawingEntity(geometry: .polyline(vertices: u.worldCorners.map { PolylineVertex($0) }, closed: true)))
            for q in u.worldPoints { nearEntities.append(DrawingEntity(geometry: .point(q))) }
        }
        let c0 = c
        if modes.contains(.node) || modes.contains(.nearest) {
            for c in p.pointClouds where !c.isUnloaded && !hidden.contains(.pointCloud(c.id)) && visible.contains(c.layer.lowercased()) && near(c.bounds(drawingUnit: p.linearUnit)) {
                // A point of a cloud has its own elevation, whatever it is.
                if let q = doc.pointClouds.nearestPoint(to: c0, in: c, tolerance: tol) {
                    nearEntities.append(DrawingEntity(elevation: q.z, geometry: .point(q.plan)))
                }
            }
        }
        for e in nearEntities {
            let z = height(e)
            if modes.contains(.endpoint) { for q in e.endpoints { add(q, .endpoint, 0, z) } }
            if modes.contains(.midpoint) { for q in e.midpoints { add(q, .midpoint, 0.3, z) } }
            if modes.contains(.center) { for q in e.centers { add(q, .center, 0.3, z) } }
            if modes.contains(.quadrant) { for q in e.quadrants { add(q, .quadrant, 0.4, z) } }
            if modes.contains(.node), case .point(let q) = e.geometry { add(q, .node, 0, z) }
            if modes.contains(.node), case .text(let q, _, _, _) = e.geometry { add(q, .node, 0.2, z) }
            if let b = base {
                if modes.contains(.perpendicular) { for q in e.perpendicularPoints(from: b) { add(q, .perpendicular, 0.5, z) } }
                if modes.contains(.tangent) { for q in e.tangentPoints(from: b) { add(q, .tangent, 0.5, z) } }
            }
        }
        if modes.contains(.intersection), nearEntities.count >= 2 {
            for i in 0..<nearEntities.count { for j in (i + 1)..<nearEntities.count {
                // Where two lines cross in plan they need not meet in height: the crossing takes the first one's
                // (AutoCAD's apparent intersection does the same).
                let z = height(nearEntities[i])
                for q in CadGeometry.intersections(nearEntities[i], nearEntities[j]) { add(q, .intersection, 0, z) }
            } }
        }
        // Civil objects: vertices and nodes.
        if modes.contains(.node) || modes.contains(.endpoint) {
            // The box test comes first and builds nothing: with thousands of points this runs on every mouse move.
            if doc.viewState.showPoints { for pt in p.points where abs(pt.location.x - c.x) <= tol && abs(pt.location.y - c.y) <= tol && !hidden.contains(.cogoPoint(pt.id)) { add(pt.location.plan, .node, 0, height(pt.location.z)) } }
            if doc.viewState.showPipeNetworks { for n in p.pipeNetworks { for s in n.structures where near(Bounds2D(points: [s.location])) && !hidden.contains(.structure(network: n.id, structure: s.id)) { add(s.location, .node, 0, height(s.rimElevation)) } } }
        }
        if doc.viewState.showPipeNetworks {
            for n in p.pipeNetworks { for r in n.runs where near(r.bounds) && !hidden.contains(.pipeRun(network: n.id, run: r.id)) {
                if modes.contains(.endpoint) { for v in r.points { add(v.plan, .endpoint, 0, height(v.z)) } }
                if modes.contains(.midpoint), r.points.count >= 2 { for i in 1..<r.points.count { add(r.points[i - 1].plan.interpolated(to: r.points[i].plan, t: 0.5), .midpoint, 0.3, height((r.points[i - 1].z + r.points[i].z) / 2)) } }
            } }
        }
        for site in p.sites {
            if doc.viewState.showParcels { for pc in site.parcels where near(pc.bounds) && !hidden.contains(.parcel(site: site.id, parcel: pc.id)) {
                if modes.contains(.endpoint) { for v in pc.vertices { add(v, .endpoint, 0) } }
                if modes.contains(.midpoint) { for s in pc.segments { add(s.start.interpolated(to: s.end, t: 0.5), .midpoint, 0.3) } }
            } }
            if doc.viewState.showFeatureLines { for fl in site.featureLines where near(fl.bounds) && !hidden.contains(.featureLine(site: site.id, line: fl.id)) {
                if modes.contains(.endpoint) { for v in fl.points { add(v.plan, .endpoint, 0, height(v.z)) } }
                if modes.contains(.midpoint), fl.points.count >= 2 {
                    let n = fl.closed ? fl.points.count : fl.points.count - 1
                    for i in 0..<n {
                        let a = fl.points[i], b = fl.points[(i + 1) % fl.points.count]
                        add(a.plan.interpolated(to: b.plan, t: 0.5), .midpoint, 0.3, height((a.z + b.z) / 2))
                    }
                }
            } }
        }
        for a in p.alignments where !hidden.contains(.alignment(a.id)) {
            let g = doc.cache.geometry(for: a)
            if modes.contains(.endpoint) { for gp in g.geometryPoints() where gp.label != "PI" { add(gp.location, .endpoint, 0.1) } }
            if modes.contains(.node) { for pi in a.pis { add(pi.location, .node, 0.2) } }
        }
        if modes.contains(.nearest) {
            for e in nearEntities { if let (q, _) = e.closestPoint(to: c) { add(q, .nearest, 1.5, height(e)) } }
        }
        guard !candidates.isEmpty else { return nil }
        let best = candidates.min { ($0.0.distance(to: c) / tol + $0.2) < ($1.0.distance(to: c) / tol + $1.2) }!
        // Things that share a spot in plan (a flat line ending on a COGO point): the one that is not flat says how high it is.
        let here = candidates.filter { $0.0.distance(to: best.0) <= tol * 1e-3 }.map { $0.3 ?? 0 }
        var z = best.3 ?? 0
        if z == 0, let other = here.first(where: { $0 != 0 }) { z = other }
        var others: [Double] = []
        for v in here where v != z && !others.contains(v) { others.append(v) }
        return SnapResult(point: best.0, mode: best.1, elevation: z, otherElevations: others)
    }
}


/// A superline or a pipe run: anything with elevated vertices that the
/// Elevation Editor and the elevation commands (QEE, RAISELOWER, SETGRADE,
/// EFS) work on.
enum ElevatedRef: Hashable {
    case superline(site: UUID, line: UUID)
    case pipeRun(network: UUID, run: UUID)

    init?(_ r: EntityRef) {
        switch r {
        case .featureLine(let s, let l): self = .superline(site: s, line: l)
        case .pipeRun(let n, let r): self = .pipeRun(network: n, run: r)
        default: return nil
        }
    }

    var entityRef: EntityRef {
        switch self {
        case .superline(let s, let l): return .featureLine(site: s, line: l)
        case .pipeRun(let n, let r): return .pipeRun(network: n, run: r)
        }
    }

    var isPipeRun: Bool { if case .pipeRun = self { return true } else { return false } }

    func line(in p: Project) -> FeatureLine? {
        switch self {
        case .superline(let s, let l): return p.site(id: s)?.featureLine(id: l)
        case .pipeRun(let n, let r): return p.pipeNetwork(id: n)?.run(id: r)?.asFeatureLine
        }
    }

    /// Applies a superline-style edit; a pipe run gets the vertices written
    /// back and any structure sitting on a moved vertex follows it.
    func edit(_ p: inout Project, _ change: (inout FeatureLine) -> Void) {
        switch self {
        case .superline(let sid, let lid):
            guard let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }) else { return }
            change(&p.sites[si].featureLines[li])
        case .pipeRun(let nid, let rid):
            guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == nid }), let ri = p.pipeNetworks[ni].runs.firstIndex(where: { $0.id == rid }) else { return }
            var fl = p.pipeNetworks[ni].runs[ri].asFeatureLine
            change(&fl)
            let old = p.pipeNetworks[ni].runs[ri].points
            p.pipeNetworks[ni].runs[ri].points = fl.points
            for (i, q) in old.enumerated() where i < fl.points.count && q.plan.distance(to: fl.points[i].plan) > 1e-9 {
                for si in p.pipeNetworks[ni].structures.indices where p.pipeNetworks[ni].structures[si].location.distance(to: q.plan) <= PipeNetwork.connectionTolerance {
                    p.pipeNetworks[ni].structures[si].location = fl.points[i].plan
                }
            }
        }
    }
}
