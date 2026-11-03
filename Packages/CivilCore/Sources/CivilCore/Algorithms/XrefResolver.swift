import Foundation

/// A reference's content brought into the host drawing's space, plus the
/// attached references it carries itself.
public struct ResolvedXref {
    public enum Status: Equatable, Sendable {
        case loaded
        case unloaded
        case notFound(String)
        case error(String)
        case cycle
        case tooDeep

        public var isLoaded: Bool { self == .loaded }
        public var text: String {
            switch self {
            case .loaded: return "Loaded"
            case .unloaded: return "Unloaded"
            case .notFound: return "Not found"
            case .error(let e): return "Error: \(e)"
            case .cycle: return "Circular reference"
            case .tooDeep: return "Nested too deeply"
            }
        }
    }

    public var xref: ExternalReference
    public var url: URL?
    public var status: Status
    /// The referenced drawing in its own space, scaled to the host's unit (what BIND turns into a block).
    public var source: Project
    /// The referenced drawing in host space.
    public var project: Project
    /// The source file's unit.
    public var sourceUnit: LinearUnit
    /// Attached references of the referenced drawing, already in host space.
    public var nested: [ResolvedXref]
    /// When the file was last modified, to notice changes.
    public var modified: Date?

    /// Clip polygon in host space.
    public var hostClip: [Point2D]? {
        guard let c = xref.clip, c.isEnabled, c.polygon.count >= 3 else { return nil }
        return c.polygon.map { xref.transform.apply($0) }
    }

    /// This reference's drawing plus every nested one.
    public var allProjects: [Project] { [project] + nested.flatMap(\.allProjects) }

    public var bounds: Bounds2D? {
        var b = project.bounds
        for n in nested { b = Bounds2D.union(b, n.bounds) }
        return b
    }
}

/// Loads external references and places them in the host's coordinate space.
public enum XrefResolver {
    public typealias Loader = (URL) throws -> Project
    public static let maximumDepth = 8

    /// Resolves one reference. `loader` reads a drawing from disk (the app
    /// decides how: `.civil`, `.civilstudio` or `.dxf`).
    public static func resolve(_ xref: ExternalReference, hostURL: URL?, hostUnit: LinearUnit, loader: Loader, depth: Int = 0, visited: Set<String> = []) -> ResolvedXref {
        var out = ResolvedXref(xref: xref, url: nil, status: .loaded, source: Project(), project: Project(), sourceUnit: hostUnit, nested: [], modified: nil)
        if xref.isUnloaded { out.status = .unloaded; return out }
        guard depth < maximumDepth else { out.status = .tooDeep; return out }
        guard let url = xref.fileURL(hostURL: hostURL) else { out.status = .notFound(xref.path); return out }
        out.url = url
        let canonical = url.standardizedFileURL.path
        if visited.contains(canonical) || canonical == hostURL?.standardizedFileURL.path { out.status = .cycle; return out }
        guard FileManager.default.fileExists(atPath: canonical) else { out.status = .notFound(canonical); return out }
        out.modified = (try? FileManager.default.attributesOfItem(atPath: canonical))?[.modificationDate] as? Date
        let loaded: Project
        do { loaded = try loader(url) } catch { out.status = .error(error.localizedDescription); return out }
        out.sourceUnit = loaded.linearUnit
        let k = loaded.linearUnit.metersPerUnit / hostUnit.metersPerUnit
        var source = transformed(loaded, by: .scaling(k, about: .zero), zScale: k)
        source.linearUnit = hostUnit
        applyLayerOverrides(xref.layerOverrides, to: &source)
        out.source = source
        out.project = transformed(source, by: xref.transform, zScale: 1)
        // Attached references of the referenced drawing come along (overlays do not).
        var seen = visited; seen.insert(canonical)
        if let h = hostURL { seen.insert(h.standardizedFileURL.path) }
        for child in loaded.xrefs where child.kind == .attach && !child.isUnloaded {
            var r = resolve(child, hostURL: url, hostUnit: loaded.linearUnit, loader: loader, depth: depth + 1, visited: seen)
            if r.status.isLoaded {
                // Child content sits in the referenced drawing's space: scale it to the host unit and place it like its parent.
                r = rebase(r, by: Transform2D.scaling(k, about: .zero).concatenated(xref.transform), zScale: k)
                r.source = transformed(r.source, by: .scaling(k, about: .zero), zScale: k)
            }
            out.nested.append(r)
        }
        return out
    }

    private static func rebase(_ r: ResolvedXref, by t: Transform2D, zScale k: Double) -> ResolvedXref {
        var out = r
        out.project = transformed(r.project, by: t, zScale: k)
        out.nested = r.nested.map { rebase($0, by: t, zScale: k) }
        return out
    }

    private static func applyLayerOverrides(_ overrides: [String: LayerOverride], to p: inout Project) {
        guard !overrides.isEmpty else { return }
        for i in p.layers.indices {
            guard let o = overrides.first(where: { $0.key.caseInsensitiveCompare(p.layers[i].name) == .orderedSame })?.value else { continue }
            p.layers[i].isOn = o.isOn; p.layers[i].isFrozen = o.isFrozen
            if let c = o.color { p.layers[i].color = c }
        }
    }

    /// Every drawable collection moved by a plan transform, with elevations
    /// scaled by `zScale` (unit conversion). Corridors and profiles are not
    /// drawn for references and are left alone.
    public static func transformed(_ p: Project, by t: Transform2D, zScale k: Double) -> Project {
        var out = p
        func z(_ v: Double) -> Double { v * k }
        out.transformEntities(Set(out.entities.map(\.id)), by: t)
        for i in out.entities.indices { out.entities[i].elevation = z(out.entities[i].elevation) }
        out.transformPoints(Set(out.points.map(\.id)), by: t)
        for i in out.points.indices { out.points[i].location.z = z(out.points[i].location.z) }
        for si in out.surfaces.indices {
            out.surfaces[si].vertices = out.surfaces[si].vertices.map { let q = t.apply($0.plan); return Point3D(x: q.x, y: q.y, z: z($0.z)) }
            if t.isReflection { out.surfaces[si].triangles = out.surfaces[si].triangles.map { TinTriangle($0.a, $0.c, $0.b) } }
        }
        out.transformAlignments(Set(out.alignments.map(\.id)), by: t)
        let scale = t.scaleFactor
        for ai in out.alignments.indices {
            out.alignments[ai].startingStation *= scale
            for pi in out.alignments[ai].profiles.indices {
                out.alignments[ai].profiles[pi].pvis = out.alignments[ai].profiles[pi].pvis.map { var v = $0; v.station *= scale; v.elevation = z(v.elevation); return v }
            }
        }
        for si in out.sites.indices {
            for pi in out.sites[si].parcels.indices { out.sites[si].parcels[pi].vertices = out.sites[si].parcels[pi].vertices.map { t.apply($0) } }
            for li in out.sites[si].featureLines.indices { out.sites[si].featureLines[li].points = out.sites[si].featureLines[li].points.map { let q = t.apply($0.plan); return Point3D(x: q.x, y: q.y, z: z($0.z)) } }
        }
        for ni in out.pipeNetworks.indices {
            for ri in out.pipeNetworks[ni].runs.indices {
                out.pipeNetworks[ni].runs[ri].points = out.pipeNetworks[ni].runs[ri].points.map { let q = t.apply($0.plan); return Point3D(x: q.x, y: q.y, z: z($0.z)) }
            }
            for si in out.pipeNetworks[ni].structures.indices {
                out.pipeNetworks[ni].structures[si].location = t.apply(out.pipeNetworks[ni].structures[si].location)
                out.pipeNetworks[ni].structures[si].rimElevation = z(out.pipeNetworks[ni].structures[si].rimElevation)
                out.pipeNetworks[ni].structures[si].sumpOverride = out.pipeNetworks[ni].structures[si].sumpOverride.map(z)
                out.pipeNetworks[ni].structures[si].portInverts = out.pipeNetworks[ni].structures[si].portInverts.mapValues(z)
                out.pipeNetworks[ni].structures[si].rotation += t.rotationAngle * 180 / .pi
            }
        }
        if abs(k - 1) > 1e-12 {
            out.blocks = out.blocks.map { $0.scaled(by: k) }
            // Inserts were scaled with the entities, but their definitions moved too: compensate.
            for i in out.entities.indices {
                if case .insert(let b, var pl, let a) = out.entities[i].geometry { pl.scale = Vector2D(dx: pl.scale.dx / k, dy: pl.scale.dy / k); out.entities[i].geometry = .insert(block: b, placement: pl, attributes: a) }
            }
        }
        return out
    }

    /// BIND: the reference becomes part of the host. `asInsert` merges the
    /// content as it is (XREF Insert); otherwise the entities become a block
    /// named after the reference and its layers and blocks are renamed
    /// `Name$0$Layer` (XREF Bind). Civil objects are copied with unique names.
    /// Returns the block's id (Bind) or nil (Insert).
    @discardableResult
    public static func bind(_ r: ResolvedXref, into host: inout Project, asInsert: Bool) -> UUID? {
        guard r.status.isLoaded else { return nil }
        let prefix = "\(r.xref.name)$0$"
        var blockID: UUID?
        // Layers.
        var layerMap: [String: String] = [:]
        for l in r.source.layers {
            let name = asInsert ? l.name : (l.name == "0" ? "0" : prefix + l.name)
            layerMap[l.name.lowercased()] = name
            if host.layer(named: name) == nil { var nl = l; nl.id = UUID(); nl.name = name; host.layers.append(nl) }
        }
        func mapLayer(_ e: DrawingEntity) -> DrawingEntity { var c = e; c.layer = layerMap[e.layer.lowercased()] ?? e.layer; return c }
        // Nested blocks of the reference.
        var blockMap: [UUID: UUID] = [:]
        for b in r.source.blocks {
            var nb = b
            nb.id = UUID()
            nb.name = host.uniqueBlockName(asInsert ? b.name : prefix + b.name)
            nb.entities = b.entities.map(mapLayer)
            blockMap[b.id] = nb.id
            host.blocks.append(nb)
        }
        func remap(_ e: DrawingEntity) -> DrawingEntity {
            var c = mapLayer(e); c.id = UUID()
            if case .insert(let b, let pl, let a) = c.geometry, let nb = blockMap[b] { c.geometry = .insert(block: nb, placement: pl, attributes: a) }
            return c
        }
        for bi in host.blocks.indices where blockMap.values.contains(host.blocks[bi].id) {
            host.blocks[bi].entities = host.blocks[bi].entities.map { e in
                if case .insert(let b, let pl, let a) = e.geometry, let nb = blockMap[b] { var c = e; c.geometry = .insert(block: nb, placement: pl, attributes: a); return c }
                return e
            }
        }
        if asInsert {
            host.entities.append(contentsOf: r.project.entities.map(remap))
        } else {
            let def = BlockDefinition(name: host.uniqueBlockName(r.xref.name), description: "Bound from \(r.xref.path)", basePoint: .zero, entities: r.source.entities.map(remap))
            let id = host.defineBlock(def)
            blockID = id
            host.insertBlock(id, at: r.xref.placement, layer: host.layer(named: r.xref.layer)?.name ?? host.currentLayer)
        }
        // Civil objects come in host space.
        let p = r.project
        _ = host.addPoints(p.points)
        for var s in p.surfaces { s.id = UUID(); s.name = host.uniqueName(prefix.isEmpty ? s.name : (asInsert ? s.name : r.xref.name + " " + s.name), existing: host.surfaces.map(\.name)); host.surfaces.append(s) }
        for var a in p.alignments { a.id = UUID(); a.name = host.uniqueName(asInsert ? a.name : r.xref.name + " " + a.name, existing: host.alignments.map(\.name)); host.alignments.append(a) }
        for var site in p.sites {
            site.id = UUID(); site.name = host.uniqueName(asInsert ? site.name : r.xref.name + " " + site.name, existing: host.sites.map(\.name))
            site.gradingGroups = []
            host.sites.append(site)
        }
        for n in p.pipeNetworks { host.add(network: n) }
        for nested in r.nested { bind(nested, into: &host, asInsert: true) }
        host.xrefs.removeAll { $0.id == r.xref.id }
        return blockID
    }
}
