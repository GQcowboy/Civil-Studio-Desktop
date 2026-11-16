import Foundation
import CivilCore

// Pipe network commands. A pipe run is drawn like a superline (vertices with
// invert elevations) and is *what the Pipe Catalog says it is*; structures
// come from the Structure Catalog and attach to run vertices.

/// Picks a catalog entry by number in the logged list, exact name, or a name fragment.
private func resolve<T>(_ text: String, in list: [T], name: (T) -> String) -> T? {
    let t = text.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    if let n = Int(t), n >= 1, n <= list.count { return list[n - 1] }
    if let exact = list.first(where: { name($0).caseInsensitiveCompare(t) == .orderedSame }) { return exact }
    return list.first { name($0).range(of: t, options: .caseInsensitive) != nil }
}

private func logList<T>(_ ctx: CommandContext, _ title: String, _ list: [T], name: (T) -> String) {
    ctx.log(title)
    for (i, item) in list.enumerated() { ctx.log(String(format: "  %2d  %@", i + 1, name(item))) }
}

/// Draws a pipe run: PLINE-style picking with the invert of every vertex set
/// from the reference surface minus the network's cover (or kept flat).
final class PipeRunCommand: CadCommand {
    static let names = ["PIPERUN", "PIPE", "DRAWPIPE", "PR"]
    static let title = "Draw Pipe Run"
    static let help = "Draws a pipe run from the Pipe Catalog vertex by vertex, like a superline; inverts come from the surface minus the network's cover"
    private var points: [Point3D] = []
    private var runID: UUID?
    private var networkID: UUID?
    private var type: PipeType?
    private enum Asking { case none, type, network }
    private var asking = Asking.none

    func begin(_ ctx: CommandContext) -> CommandStep {
        type = ctx.document.commands.defaultPipeType()
        guard type != nil else { ctx.error("The Pipe Catalog is empty; add a pipe type first (PIPECATALOG)."); return .done }
        if let id = ctx.viewState.selection?.networkID ?? ctx.document.commands.currentNetworkID, ctx.project.pipeNetwork(id: id) != nil { networkID = id }
        return next(ctx)
    }

    private func next(_ ctx: CommandContext) -> CommandStep {
        asking = .none
        var opts = [PromptOption("T", "Type"), PromptOption("N", "Network")]
        if !points.isEmpty { opts.append(PromptOption("U", "Undo")) }
        let net = ctx.project.pipeNetwork(id: networkID)?.name ?? "new network"
        let msg = points.isEmpty ? "Specify start point of \(type?.name ?? "pipe") in \(net)" : "Specify next point"
        return .prompt(Prompt(message: msg, kind: .point(base: points.last?.plan), options: opts))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p):
            if let last = points.last, last.plan.distance(to: p) < 1e-9 { return next(ctx) }
            let z = invert(at: p, ctx)
            points.append(Point3D(x: p.x, y: p.y, z: z))
            commit(ctx)
        case .keyword("T"):
            asking = .type
            logList(ctx, "Pipe Catalog:", ctx.project.pipeCatalog.types) { "\($0.name)  [\($0.service), \($0.sizeLabel), \($0.material)]" }
            return .prompt(Prompt(message: "Enter pipe type (number or name)", kind: .text, defaultValue: type?.name))
        case .keyword("N"):
            asking = .network
            logList(ctx, "Pipe networks:", ctx.project.pipeNetworks) { $0.name }
            return .prompt(Prompt(message: "Enter network name (new name creates one)", kind: .text, defaultValue: ctx.project.pipeNetwork(id: networkID)?.name))
        case .text(let s):
            switch asking {
            case .type:
                if let t = resolve(s, in: ctx.project.pipeCatalog.types, name: \.name) {
                    type = t; ctx.document.commands.currentPipeTypeID = t.id
                    ctx.log("Pipe type: \(t.name).")
                    if let rid = runID { ctx.edit { p in for ni in p.pipeNetworks.indices { if let ri = p.pipeNetworks[ni].runs.firstIndex(where: { $0.id == rid }) { p.pipeNetworks[ni].runs[ri].pipeTypeID = t.id } } } }
                } else { ctx.error("No pipe type matches \"\(s)\".") }
            case .network:
                if let n = resolve(s, in: ctx.project.pipeNetworks, name: \.name) { networkID = n.id; ctx.log("Network: \(n.name).") }
                else if runID == nil {
                    let name = s.trimmingCharacters(in: .whitespaces)
                    ctx.edit { p in
                        let n = PipeNetwork(name: p.uniqueName(name, existing: p.pipeNetworks.map(\.name)), referenceSurfaceID: p.surfaces.first?.id, referenceAlignmentID: ctx.document.contextAlignmentID, defaultCover: p.linearUnit.isMetric ? 1 : 3)
                        p.pipeNetworks.append(n); self.networkID = n.id
                    }
                    ctx.log("Created pipe network \(name).")
                } else { ctx.error("No network named \"\(s)\"; the run already belongs to \(ctx.project.pipeNetwork(id: networkID)?.name ?? "its network").") }
            case .none: break
            }
            if let id = networkID { ctx.document.commands.currentNetworkID = id }
        case .keyword("U"):
            if !points.isEmpty { points.removeLast(); commit(ctx) }
        case .enter:
            if asking != .none { return next(ctx) }
            return finish(ctx)
        default: break
        }
        return next(ctx)
    }

    private func invert(at p: Point2D, _ ctx: CommandContext) -> Double {
        guard let t = type else { return 0 }
        var n = ctx.project.pipeNetwork(id: networkID)
        if n == nil { n = PipeNetwork(name: "", referenceSurfaceID: ctx.project.surfaces.first?.id, defaultCover: ctx.project.linearUnit.isMetric ? 1 : 3) }
        return ctx.document.commands.defaultInvert(network: n!, type: t, at: p, previous: points.last?.z)
    }

    private func commit(_ ctx: CommandContext) {
        let pts = points
        guard let tid = type?.id else { return }
        ctx.edit { p in
            let nid = self.networkID ?? ctx.document.commands.targetNetworkID(in: &p)
            self.networkID = nid
            guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == nid }) else { return }
            if let rid = self.runID, let ri = p.pipeNetworks[ni].runs.firstIndex(where: { $0.id == rid }) {
                if pts.count >= 2 { p.pipeNetworks[ni].runs[ri].points = pts } else { p.pipeNetworks[ni].runs.remove(at: ri); self.runID = nil }
            } else if pts.count >= 2 {
                let r = PipeRun(name: p.pipeNetworks[ni].uniqueRunName(), pipeTypeID: tid, points: pts)
                p.pipeNetworks[ni].runs.append(r)
                self.runID = r.id
            }
        }
        ctx.viewState.showPipeNetworks = true
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        if points.count < 2 {
            if let rid = runID { ctx.edit { p in for ni in p.pipeNetworks.indices { p.pipeNetworks[ni].removeRun(rid) } } }
            ctx.log("Pipe run cancelled (needs two points).")
            return .done
        }
        guard let nid = networkID, let rid = runID, let n = ctx.project.pipeNetwork(id: nid), let r = n.run(id: rid) else { return .done }
        ctx.document.commands.currentNetworkID = nid
        ctx.viewState.selectedRefs = [.pipeRun(network: nid, run: rid)]
        ctx.log(String(format: "%@ (%@): %d vertices, length %.3f, inverts %.3f → %.3f. STRUCTURE places structures on it; QEE or the Elevation Editor edits inverts.", r.name, type?.name ?? "", r.points.count, r.length, r.points.first!.z, r.points.last!.z))
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let last = points.last, asking == .none else { return [] }
        let z = invert(at: c, ctx)
        let d = last.plan.distance(to: c)
        let slope = d > 1e-9 ? (last.z - z) / d * 100 : 0
        return [.rubber(last.plan, c), .label(String(format: "L %.2f  inv %.3f  %.2f%%", d, z, slope), c)]
    }

    func cancelled(_ ctx: CommandContext) { if points.count < 2, let rid = runID { ctx.edit { p in for ni in p.pipeNetworks.indices { p.pipeNetworks[ni].removeRun(rid) } } } }
}

/// Places structures from the Structure Catalog. On a pipe run the structure
/// snaps to the vertex under the cursor or inserts a node there, takes its
/// rim from the surface and turns to face along the pipe.
final class PlaceStructureCommand: CadCommand {
    static let names = ["STRUCTURE", "PLACESTRUCTURE", "STRUCT"]
    static let title = "Place Structure"
    static let help = "Places a structure from the Structure Catalog; on a pipe run it snaps to the vertex or inserts a node there"
    private var type: StructureType?
    private var rotation: Double?
    private var networkID: UUID?
    private enum Asking { case none, type }
    private var asking = Asking.none
    private var placed = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        type = ctx.document.commands.defaultStructureType()
        guard type != nil else { ctx.error("The Structure Catalog is empty; build a structure first (STRUCTURECATALOG)."); return .done }
        if let id = ctx.viewState.selection?.networkID ?? ctx.document.commands.currentNetworkID, ctx.project.pipeNetwork(id: id) != nil { networkID = id }
        return next()
    }

    private func next() -> CommandStep {
        asking = .none
        return .prompt(Prompt(message: "Specify location of \(type?.name ?? "structure")", kind: .point(base: nil), options: [PromptOption("T", "Type"), PromptOption("R", "Rotation")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p):
            place(at: p, ctx)
        case .keyword("T"):
            asking = .type
            logList(ctx, "Structure Catalog:", ctx.project.structureCatalog.types) { "\($0.name)  [\($0.category.rawValue)]" }
            return .prompt(Prompt(message: "Enter structure type (number or name)", kind: .text, defaultValue: type?.name))
        case .keyword("R"):
            return .prompt(Prompt(message: "Specify rotation (degrees from east, or Along to follow the pipe)", kind: .real, options: [PromptOption("A", "Along pipe")], defaultValue: rotation.map { ctx.fmt($0) } ?? "Along"))
        case .keyword("A"):
            rotation = nil; ctx.log("Structures will face along their pipe.")
        case .number(let v):
            rotation = v; ctx.log(String(format: "Rotation %.2f°.", v))
        case .text(let s):
            if asking == .type {
                if let t = resolve(s, in: ctx.project.structureCatalog.types, name: \.name) { type = t; ctx.document.commands.currentStructureTypeID = t.id; ctx.log("Structure type: \(t.name).") }
                else { ctx.error("No structure type matches \"\(s)\".") }
            }
        case .enter:
            if asking != .none { return next() }
            if placed > 0 { ctx.log("Placed \(placed) structure(s).") }
            return .done
        default: break
        }
        return next()
    }

    private func place(at p: Point2D, _ ctx: CommandContext) {
        guard let t = type else { return }
        let tol = max(ctx.engine.pickTolerance, 1e-3)
        let fixedRotation = rotation
        var summary = ""
        var newID: UUID?
        ctx.edit { proj in
            let nid = self.networkID ?? ctx.document.commands.targetNetworkID(in: &proj)
            self.networkID = nid
            guard let ni = proj.pipeNetworks.firstIndex(where: { $0.id == nid }) else { return }
            var n = proj.pipeNetworks[ni]
            var loc = p, invert: Double? = nil, rot = fixedRotation ?? 0, attached: String? = nil, pipeType: PipeType? = nil
            // Attach to an existing vertex, else to the nearest run within tolerance (inserting a node).
            var best: (ri: Int, vi: Int?, d: Double)? = nil
            for ri in n.runs.indices {
                if let vi = n.runs[ri].vertexIndex(at: p, tolerance: tol) {
                    let d = n.runs[ri].points[vi].plan.distance(to: p)
                    if best == nil || best!.vi == nil || d < best!.d { best = (ri, vi, d) }
                } else if best?.vi == nil {
                    let d = PolygonGeometry.distance(from: p, toPolyline: n.runs[ri].points.map(\.plan), closed: false)
                    if d <= tol, best == nil || d < best!.d { best = (ri, nil, d) }
                }
            }
            if let b = best {
                let vi = b.vi ?? n.runs[b.ri].insertVertex(near: p, tolerance: tol) ?? 0
                let pts = n.runs[b.ri].points
                loc = pts[vi].plan; invert = pts[vi].z
                if fixedRotation == nil {
                    let other = vi + 1 < pts.count ? pts[vi + 1].plan : (vi > 0 ? pts[vi - 1].plan : nil)
                    if let o = other { rot = (o - loc).angle * 180 / .pi }
                    // A fitting, valve or hydrant from a library is turned so its ports meet the pipes
                    // either side of it: a bend follows the run whichever way the run turns.
                    if t.mount == .pipe || !t.solids.isEmpty {
                        var leaving: [Double] = []
                        if vi > 0 { leaving.append((pts[vi - 1].plan - loc).angle * 180 / .pi) }
                        if vi + 1 < pts.count { leaving.append((pts[vi + 1].plan - loc).angle * 180 / .pi) }
                        if let fitted = t.rotation(fitting: leaving) { rot = fitted }
                    }
                }
                attached = n.runs[b.ri].name
                pipeType = proj.pipeCatalog.type(id: n.runs[b.ri].pipeTypeID)
            }
            let surf = n.referenceSurfaceID.flatMap { ctx.document.surface($0) } ?? proj.surfaces.first
            let rim = surf.flatMap { ctx.document.cache.query(for: $0).elevation(at: loc) } ?? invert.map { $0 + n.defaultCover + (pipeType?.outerHeight ?? 0.5) } ?? 0
            let prefix: String
            switch t.category {
            case .catchBasin: prefix = "CB"; case .manhole: prefix = "MH"; case .inlet: prefix = "Inlet"; case .cleanout: prefix = "CO"; case .headwall: prefix = "HW"; case .valve: prefix = "Valve"; case .hydrant: prefix = "Hydrant"; case .meter: prefix = "Meter"
            default: prefix = "Structure"
            }
            let s = NetworkStructure(name: n.uniqueStructureName(prefix), structureTypeID: t.id, location: loc, rimElevation: rim, rotation: rot)
            n.structures.append(s)
            proj.pipeNetworks[ni] = n
            newID = s.id
            summary = String(format: "%@ (%@) at E %.3f N %.3f, rim %.3f%@", s.name, t.name, loc.x, loc.y, rim, attached.map { String(format: ", on %@ at invert %.3f", $0, invert ?? 0) } ?? " (not on a pipe)")
        }
        if let nid = networkID, let sid = newID {
            ctx.document.commands.currentNetworkID = nid
            ctx.viewState.selectedRefs = [.structure(network: nid, structure: sid)]
            ctx.viewState.showPipeNetworks = true
            placed += 1
            ctx.log(summary)
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, asking == .none, let t = type else { return [] }
        let fp = ctx.project.structureCatalog.footprint(of: t)
        let r = max(fp.length, fp.width, 0.3) / 2
        return [.entity(DrawingEntity(geometry: .circle(center: c, radius: r))), .label(t.name, c)]
    }
}

/// Inserts a node (vertex) on a pipe run where you click, with the invert
/// interpolated, so a structure or an elevation break can go there.
final class InsertNodeCommand: CadCommand {
    static let names = ["INSERTNODE", "ADDNODE", "PIPENODE"]
    static let title = "Insert Node"
    static let help = "Inserts a vertex on a pipe run at the picked point (invert interpolated)"

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select the pipe run where the node goes", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, let p):
            guard case .pipeRun(let nid, let rid) = ref else { ctx.error("Select a pipe run."); return begin(ctx) }
            var index: Int?
            ctx.edit { proj in
                guard let ni = proj.pipeNetworks.firstIndex(where: { $0.id == nid }), let ri = proj.pipeNetworks[ni].runs.firstIndex(where: { $0.id == rid }) else { return }
                index = proj.pipeNetworks[ni].runs[ri].insertVertex(near: p, tolerance: 1e-6)
            }
            if let i = index, let r = ctx.project.pipeNetwork(id: nid)?.run(id: rid) {
                ctx.viewState.selectedRefs = [ref]
                ctx.log(String(format: "Node %d inserted on %@ at station %@, invert %.3f.", i + 1, r.name, StationFormatter(unit: ctx.project.linearUnit).string(for: r.asFeatureLine.stations()[i]), r.points[i].z))
            }
            return begin(ctx)
        case .enter: return .done
        default: return .done
        }
    }
}

/// Converts lines, polylines and superlines into pipe runs of the current
/// pipe type (superlines keep their elevations as inverts).
final class PipeRunFromObjectsCommand: CadCommand {
    static let names = ["PIPERUNFROMOBJECTS", "NETWORKFROMOBJECTS", "AECCCREATENETWORKFROMOBJECT", "PRO"]
    static let title = "Pipe Runs from Objects"
    static let help = "Converts lines, polylines and superlines into pipe runs of the current pipe type"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { return convert(ctx.pickFirst, ctx) }
        return .prompt(Prompt(message: "Select lines, polylines or superlines", kind: .selection))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .selection(let refs) = input else { return .done }
        return convert(refs, ctx)
    }

    private func convert(_ refs: [EntityRef], _ ctx: CommandContext) -> CommandStep {
        guard let t = ctx.document.commands.defaultPipeType() else { ctx.error("The Pipe Catalog is empty."); return .done }
        var sources: [(points: [Point3D], elevated: Bool, ref: EntityRef)] = []
        for r in refs {
            switch r {
            case .drawing:
                if let e = ctx.entity(r), !e.segments.isEmpty { sources.append((e.polylinePoints(chordTolerance: 0.05).map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }, false, r)) }
            case .featureLine(let sid, let lid):
                if let fl = ctx.project.site(id: sid)?.featureLine(id: lid), fl.points.count >= 2 { sources.append((fl.points, true, r)) }
            default: break
            }
        }
        guard !sources.isEmpty else { ctx.error("No lines, polylines or superlines selected."); return .done }
        var names: [String] = []
        var nid: UUID?
        ctx.edit { p in
            let id = ctx.document.commands.targetNetworkID(in: &p)
            nid = id
            guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == id }) else { return }
            let n = p.pipeNetworks[ni]
            for s in sources {
                var pts = s.points
                if !s.elevated {
                    var prev: Double? = nil
                    for i in pts.indices { pts[i].z = ctx.document.commands.defaultInvert(network: n, type: t, at: pts[i].plan, previous: prev); prev = pts[i].z }
                }
                let r = PipeRun(name: p.pipeNetworks[ni].uniqueRunName(), pipeTypeID: t.id, points: pts)
                p.pipeNetworks[ni].runs.append(r)
                names.append(r.name)
                CommandSupport.erase([s.ref], in: &p)
            }
        }
        ctx.viewState.showPipeNetworks = true
        if let id = nid { ctx.document.commands.currentNetworkID = id; ctx.viewState.selection = .pipeNetwork(id) }
        ctx.log("Created \(names.count) pipe run(s) of \(t.name): \(names.joined(separator: ", ")).")
        return .done
    }
}

final class PipeCatalogCommand: CadCommand {
    static let names = ["PIPECATALOG", "PIPECAT"]
    static let title = "Pipe Catalog"
    static let help = "Opens the Pipe Catalog (sizes, wall thickness, material, colour) the pipe runs are drawn from"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.pipeCatalog); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class StructureCatalogCommand: CadCommand {
    static let names = ["STRUCTURECATALOG", "STRUCTCAT", "STRUCTUREBUILDER"]
    static let title = "Structure Catalog"
    static let help = "Opens the Structure Catalog: build parts (boxes, cylinders, cones, grates) and group them into structures"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.structureCatalog); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class TakeoffCommand: CadCommand {
    static let names = ["TAKEOFF", "PIPETAKEOFF", "QUANTITIES"]
    static let title = "Pipe Network Takeoff"
    static let help = "Reports pipe lengths by type and structures by type with their parts, for quantity takeoff"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.takeoff); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
