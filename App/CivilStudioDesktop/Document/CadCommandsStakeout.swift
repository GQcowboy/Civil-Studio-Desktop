import Foundation
import CivilCore

// Stakeout and trench commands: each gathers what it needs from the selection
// and opens the matching sheet (the modal of the web version).

/// What a stakeout stakes: a path (line, polyline, superline, pipe run), an
/// alignment or a structure.
enum StakeoutSource: Identifiable {
    case path(name: String, kind: String, points: [Point3D], closed: Bool)
    case alignment(name: String, geometry: AlignmentGeometry)
    case structure(name: String, network: PipeNetwork, structure: NetworkStructure)

    var id: String { "\(kind):\(name)" }
    var name: String {
        switch self {
        case .path(let n, _, _, _), .alignment(let n, _), .structure(let n, _, _): return n
        }
    }
    var kind: String {
        switch self {
        case .path(_, let k, _, _): return k
        case .alignment: return "alignment"
        case .structure: return "structure"
        }
    }
    var isStructure: Bool { if case .structure = self { return true } else { return false } }
}

/// STAKEOUT: opens the Stakeout sheet for the selected lines, polylines,
/// superlines, alignments, pipe runs and structures.
final class StakeoutCommand: SelectionCommandBase, CadCommand {
    static let names = ["STAKEOUT", "STAKEOUTPOINTS", "STK"]
    static let title = "Stakeout"
    static let help = "Creates stakeout COGO points along lines, polylines, superlines, alignments and pipe runs (interval, horizontal offset by side, vertical offset) and at structures (rim/sump)"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let sel = ctx.viewState.selection, ctx.pickFirst.isEmpty, let r = EntityRef(sel) { ctx.viewState.selectedRefs = [r] }
        if let step = selectFirst(ctx, message: "Select lines, polylines, superlines, alignments, pipe runs or structures") { return step }
        return open(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return open(ctx)
    }

    private func open(_ ctx: CommandContext) -> CommandStep {
        let sources = ctx.document.commands.stakeoutSources(for: refs)
        guard !sources.isEmpty else { ctx.error("Nothing to stake: select lines, polylines, superlines, alignments, pipe runs or structures."); return .done }
        ctx.document.commands.present(.stakeout(refs))
        return .done
    }
}

/// STAKEOUTREPORT: the Stakeout Report (points by stakeout with station and offset).
final class StakeoutReportCommand: CadCommand {
    static let names = ["STAKEOUTREPORT"]
    static let title = "Stakeout Report"
    static let help = "Lists the points of each stakeout with their station, offset and elevation"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.stakeoutReport); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// TRENCHTEMPLATE: the trench template of a pipe network (layers, slopes, clearances) with a cross-section preview and Build Surfaces.
final class TrenchTemplateCommand: CadCommand {
    static let names = ["TRENCHTEMPLATE", "TRENCH"]
    static let title = "Trench Template"
    static let help = "Edits a pipe network's trench template (bedding, pipe zone, backfill) and builds the trench surfaces from it"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pipeNetworks.isEmpty else { ctx.error("No pipe networks in the drawing."); return .done }
        ctx.document.commands.present(.trenchTemplate(ctx.document.commands.contextNetworkID(ctx.pickFirst)))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// TRENCHMATERIALS: the trench materials report of a pipe network.
final class TrenchMaterialsCommand: CadCommand {
    static let names = ["TRENCHMATERIALS", "TRENCHREPORT"]
    static let title = "Trench Materials"
    static let help = "Reports bedding, pipe zone, backfill and excavation volumes of a pipe network from its trench template"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pipeNetworks.isEmpty else { ctx.error("No pipe networks in the drawing."); return .done }
        ctx.document.commands.present(.trenchMaterials(ctx.document.commands.contextNetworkID(ctx.pickFirst)))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

extension AppCommands {
    /// The network a trench command should open with: selected, current, else the first.
    func contextNetworkID(_ refs: [EntityRef]) -> UUID? {
        for r in refs {
            switch r {
            case .pipeRun(let n, _), .structure(let n, _): return n
            default: break
            }
        }
        if let n = document.viewState.selection?.networkID { return n }
        if let n = currentNetworkID, document.project.pipeNetwork(id: n) != nil { return n }
        return document.project.pipeNetworks.first?.id
    }

    /// Resolves selection references into stakeout sources.
    func stakeoutSources(for refs: [EntityRef]) -> [StakeoutSource] {
        let p = document.project
        var out: [StakeoutSource] = []
        for r in refs {
            switch r {
            case .drawing(let id):
                guard let e = p.entity(id: id), !e.segments.isEmpty else { continue }
                var pts = e.polylinePoints(chordTolerance: 0.05)
                if e.isClosed, pts.count > 1, pts.first!.distance(to: pts.last!) < 1e-9 { pts.removeLast() }
                out.append(.path(name: "\(e.typeName) \(id.uuidString.prefix(4))", kind: e.typeName == "LINE" ? "line" : "polyline", points: pts.map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }, closed: e.isClosed))
            case .featureLine(let sid, let lid):
                if let fl = p.site(id: sid)?.featureLine(id: lid), !fl.points.isEmpty { out.append(.path(name: fl.name, kind: "superline", points: fl.points, closed: fl.closed)) }
            case .alignment(let id):
                if let a = p.alignment(id: id), let g = document.geometry(for: id) { out.append(.alignment(name: a.name, geometry: g)) }
            case .pipeRun(let nid, let rid):
                if let run = p.pipeNetwork(id: nid)?.run(id: rid), run.points.count >= 2 { out.append(.path(name: run.name, kind: "pipe run", points: run.points, closed: false)) }
            case .structure(let nid, let sid):
                if let n = p.pipeNetwork(id: nid), let s = n.structure(id: sid) { out.append(.structure(name: s.name, network: n, structure: s)) }
            default: break
            }
        }
        return out
    }

    /// The points a stakeout would create (the sheet's live count and the command's result).
    func stakeoutPoints(sources: [StakeoutSource], options: StakeoutOptions, surfaceID: UUID?) -> [(source: StakeoutSource, points: [StakeoutPoint])] {
        let query = (surfaceID.flatMap { document.surface($0) } ?? document.project.surfaces.first).map { document.cache.query(for: $0) }
        let unit = document.project.linearUnit
        return sources.map { src in
            switch src {
            case .path(_, _, let pts, let closed): return (src, StakeoutBuilder.stake(path: pts, closed: closed, options: options, surface: query, unit: unit))
            case .alignment(_, let g): return (src, StakeoutBuilder.stake(alignment: g, options: options, surface: query, unit: unit))
            case .structure(_, let n, let s): return (src, StakeoutBuilder.stake(structure: s, network: n, catalog: document.project.structureCatalog, options: options, surface: query, unit: unit))
            }
        }
    }

    /// Creates the stakeout points as COGO points in the point group and records the stakeout.
    func createStakeout(sources: [StakeoutSource], options: StakeoutOptions, surfaceID: UUID?) {
        let staked = stakeoutPoints(sources: sources, options: options, surfaceID: surfaceID)
        let all = staked.flatMap(\.points)
        guard !all.isEmpty else { document.viewState.log("Stakeout created no points."); return }
        var first = 0, count = 0, setName = ""
        document.mutate("Stakeout") { p in
            first = p.nextPointNumber
            let cogo = all.enumerated().map { CogoPoint(number: first + $0.offset, location: $0.element.location, rawDescription: $0.element.description) }
            count = p.addPoints(cogo)
            let ids = Set(cogo.map(\.id))
            p.applyDescriptionKeys(to: ids)
            let numbers = cogo.map(\.number)
            if !options.pointGroup.isEmpty {
                if let gi = p.pointGroups.firstIndex(where: { $0.name == options.pointGroup }) { p.pointGroups[gi].explicitPointNumbers.formUnion(numbers) }
                else { p.pointGroups.append(PointGroup(name: options.pointGroup, explicitPointNumbers: Set(numbers))) }
            }
            setName = "Stakeout \(p.stakeoutSets.count + 1)"
            let entries = zip(numbers, all).map { StakeoutSet.Entry(number: $0, station: $1.station, offset: $1.offset, kind: $1.kind) }
            p.stakeoutSets.append(StakeoutSet(name: setName, source: sources.map(\.name).joined(separator: ", "), options: options, entries: entries))
        }
        document.viewState.showPoints = true
        document.viewState.selectedRefs = []
        let msg = "\(setName): \(count) stakeout points (\(first)–\(first + count - 1)) on \(sources.count) object(s)" + (options.pointGroup.isEmpty ? "" : " in point group \(options.pointGroup)") + "."
        document.viewState.log(msg); document.engine.log(msg)
    }

    func deleteStakeoutSet(_ id: UUID) {
        document.mutate("Delete Stakeout Record") { $0.stakeoutSets.removeAll { $0.id == id } }
    }

    // MARK: Trench

    func setTrenchTemplate(networkID: UUID, template: TrenchTemplate) {
        document.mutate("Trench Template") { p in
            if let i = p.pipeNetworks.firstIndex(where: { $0.id == networkID }) { p.pipeNetworks[i].trenchTemplate = template }
        }
    }

    /// The ground the trench is cut from: the network's reference surface, else the first surface.
    func trenchGround(for n: PipeNetwork) -> TinSurface? {
        n.referenceSurfaceID.flatMap { document.surface($0) } ?? document.project.surfaces.first { !$0.description.hasPrefix("Trench") && !$0.description.hasPrefix("Top of") }
    }

    /// The trench model of a network (quantities and surfaces), computed from its template or the stock one.
    func trenchModel(networkID: UUID?) -> TrenchBuilder.Model? {
        guard let n = document.pipeNetwork(networkID) else { return nil }
        let t = n.trenchTemplate ?? TrenchTemplate.stock(metric: document.project.linearUnit.isMetric)
        let ground = trenchGround(for: n).map { document.cache.query(for: $0) }
        return TrenchBuilder.build(network: n, template: t, project: document.project, ground: ground)
    }

    /// Builds (or rebuilds) the trench surfaces of a network from its template.
    @discardableResult
    func buildTrenchSurfaces(networkID: UUID) -> TrenchBuilder.Model? {
        guard let m = trenchModel(networkID: networkID) else { return nil }
        guard !m.surfaces.isEmpty else { document.viewState.log("No trench surfaces: the network has no runs with a catalog pipe type."); return m }
        document.mutate("Build Trench Surfaces") { p in
            for s in m.surfaces {
                if let i = p.surfaces.firstIndex(where: { $0.id == s.id }) { p.surfaces[i] = s } else { p.surfaces.append(s) }
            }
        }
        if let b = m.bottom { document.viewState.selection = .surface(b.id) }
        document.viewState.showTinEdges = true
        let q = QuantityUnits(document.project.linearUnit)
        let t = m.totals
        let tons = m.totalTons(q).map { String(format: ", %.1f %@", $0, q.weightLabel) } ?? ""
        let msg = String(format: "Built %d trench surface(s) for %@: bedding %.1f, pipe zone %.1f, backfill %.1f, excavation %.1f %@%@.%@", m.surfaces.count, m.networkName, q.volume(t.bedding), q.volume(t.pipeZone), q.volume(t.backfill), q.volume(t.excavation), q.volumeLabel, tons, m.warnings.isEmpty ? "" : " " + m.warnings.joined(separator: " "))
        document.viewState.log(msg); document.engine.log(msg)
        return m
    }
}
