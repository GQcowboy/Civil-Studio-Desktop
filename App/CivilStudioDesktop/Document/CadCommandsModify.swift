import Foundation
import CivilCore

// Modify commands (Home ▸ Modify and the Modify tab): ERASE, MOVE, COPY,
// ROTATE, SCALE, MIRROR, OFFSET, TRIM, EXTEND, FILLET, CHAMFER, BREAK, JOIN,
// EXPLODE, LENGTHEN, STRETCH, ARRAY, ALIGN, REVERSE, PEDIT, Insert/Delete PI,
// MATCHPROP. All of them accept a pre-selected set (noun-verb).

/// Shared "Select objects:" handling for commands that start with a selection.
class SelectionCommandBase {
    var refs: [EntityRef] = []
    required init() {}

    func selectFirst(_ ctx: CommandContext, message: String = "Select objects") -> CommandStep? {
        let pre = ctx.pickFirst.filter { !ctx.isLocked($0) }
        if !pre.isEmpty {
            refs = pre
            ctx.viewState.selectedRefs = []
            ctx.engine.setPreviousSelection(pre)
            return nil
        }
        return .prompt(Prompt(message: message, kind: .selection))
    }

    func ghostEntities(_ ctx: CommandContext, transform t: Transform2D) -> [PreviewShape] {
        CommandSupport.ghosts(refs, ctx.document).map { .entity(t.apply($0)) }
    }
}

final class EraseCommand: SelectionCommandBase, CadCommand {
    static let names = ["ERASE", "E", "DELETE"]
    static let title = "Erase"
    static let help = "Removes objects from a drawing"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let r = refs
        ctx.edit { CommandSupport.erase(r, in: &$0) }
        ctx.viewState.selectedRefs = []
        ctx.viewState.selection = nil
        ctx.log("\(r.count) object(s) erased.")
        return .done
    }
}

final class MoveCommand: SelectionCommandBase, CadCommand {
    static let names = ["MOVE", "M"]
    static let title = "Move"
    static let help = "Displaces objects a specified distance in a specified direction"
    var base: Point2D?
    /// The base point's elevation, when it has one (see `CommandSupport.rise`).
    var baseZ: Double?
    private var baseTyped = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return basePrompt()
    }

    func basePrompt() -> CommandStep { .prompt(Prompt(message: "Specify base point", kind: .point(base: nil), options: [PromptOption("D", "Displacement")])) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : basePrompt()
        case .keyword("D"): return .prompt(Prompt(message: "Specify displacement <dx,dy>", kind: .point(base: .zero)))
        case .point(let p):
            let z = ctx.engine.lastPointHeight
            if let b = base {
                // Between two points that carry elevations the objects go up or down with the move.
                apply(Transform2D.translation(p - b), rise: CommandSupport.rise(from: baseZ, to: z, typed: ctx.engine.lastPointRise, moving: refs, in: ctx.project), ctx)
                return .done
            }
            // A typed displacement: dx,dy or dx,dy,dz.
            if case .point(let promptBase) = ctx.engine.currentPrompt?.kind, promptBase == .zero { apply(Transform2D.translation(p - .zero), rise: ctx.engine.lastPointTyped ? ctx.engine.lastPointRise ?? z ?? 0 : 0, ctx); return .done }
            base = p
            baseZ = CommandSupport.baseHeight(ctx, at: p, moving: refs)
            baseTyped = ctx.engine.lastPointTyped
            return .prompt(Prompt(message: "Specify second point", kind: .point(base: p), defaultValue: "use first point as displacement"))
        case .enter:
            // The first point as the displacement: typed as dx,dy,dz it says the rise too.
            if let b = base { apply(Transform2D.translation(b - .zero), rise: baseTyped ? baseZ ?? 0 : 0, ctx) }
            return .done
        default: return .done
        }
    }

    func apply(_ t: Transform2D, rise: Double = 0, _ ctx: CommandContext) {
        let r = refs
        var raised = 0
        ctx.edit {
            CommandSupport.transform(r, by: t, in: &$0)
            raised = CommandSupport.raise(r, by: rise, in: &$0)
        }
        ctx.viewState.selectedRefs = r
        if let note = CommandSupport.riseNote(rise, raised: raised, of: r.count, unit: ctx.project.linearUnit.abbreviation) { ctx.log(note) }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base else { return [] }
        return ghostEntities(ctx, transform: .translation(c - b)) + [.rubber(b, c), .label(String(format: "%.3f", b.distance(to: c)), c)]
    }
}

final class CopyCommand: SelectionCommandBase, CadCommand {
    static let names = ["COPY", "CO", "CP"]
    static let title = "Copy"
    static let help = "Duplicates objects"
    private var base: Point2D?
    private var baseZ: Double?
    private var copies = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return .prompt(Prompt(message: "Specify base point", kind: .point(base: nil), options: [PromptOption("D", "Displacement")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify base point", kind: .point(base: nil), options: [PromptOption("D", "Displacement")]))
        case .keyword("D"): return .prompt(Prompt(message: "Specify displacement <dx,dy>", kind: .point(base: .zero)))
        case .point(let p):
            if let b = base {
                let r = refs
                // Between two points that carry elevations the copies go up or down too.
                let rise = CommandSupport.rise(from: baseZ, to: ctx.engine.lastPointHeight, typed: ctx.engine.lastPointRise, moving: r, in: ctx.project)
                var raised = 0
                ctx.edit {
                    let made = CommandSupport.duplicate(r, by: .translation(p - b), in: &$0)
                    raised = CommandSupport.raise(made, by: rise, in: &$0)
                }
                if let note = CommandSupport.riseNote(rise, raised: raised, of: r.count, unit: ctx.project.linearUnit.abbreviation) { ctx.log(note) }
                copies += 1
                return .prompt(Prompt(message: "Specify second point", kind: .point(base: b), options: [PromptOption("E", "Exit"), PromptOption("U", "Undo")], defaultValue: "Exit"))
            }
            base = p
            baseZ = CommandSupport.baseHeight(ctx, at: p, moving: refs)
            return .prompt(Prompt(message: "Specify second point", kind: .point(base: p), defaultValue: "use first point as displacement"))
        case .enter:
            if let b = base, copies == 0 { let r = refs; ctx.edit { CommandSupport.duplicate(r, by: .translation(b - .zero), in: &$0) } }
            ctx.log("\(max(copies, 1)) copy/copies made.")
            return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base else { return [] }
        return ghostEntities(ctx, transform: .translation(c - b)) + [.rubber(b, c)]
    }
}

final class RotateCommand: SelectionCommandBase, CadCommand {
    static let names = ["ROTATE", "RO"]
    static let title = "Rotate"
    static let help = "Rotates objects around a base point"
    private var base: Point2D?
    private var copy = false
    private var referenceAngle: Double? = nil
    private var awaitingReference = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return .prompt(Prompt(message: "Specify base point", kind: .point(base: nil)))
    }

    private var anglePrompt: CommandStep {
        .prompt(Prompt(message: "Specify rotation angle (degrees, + counter-clockwise)", kind: .angle(base: base), options: [PromptOption("C", "Copy"), PromptOption("R", "Reference")], defaultValue: "0"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify base point", kind: .point(base: nil)))
        case .point(let p) where base == nil: base = p; return anglePrompt
        case .keyword("C"): copy = true; ctx.log("Rotating a copy of the selected objects."); return anglePrompt
        case .keyword("R"): awaitingReference = true; return .prompt(Prompt(message: "Specify the reference angle (degrees)", kind: .angle(base: base), defaultValue: "0"))
        case .number(let deg) where awaitingReference && referenceAngle == nil:
            referenceAngle = deg * .pi / 180
            return .prompt(Prompt(message: "Specify the new angle (degrees)", kind: .angle(base: base)))
        case .point(let p) where awaitingReference && referenceAngle == nil:
            referenceAngle = (p - base!).angle
            return .prompt(Prompt(message: "Specify the new angle (degrees)", kind: .angle(base: base)))
        case .number(let deg):
            var a = deg * .pi / 180
            if let r = referenceAngle { a -= r }
            return apply(a, ctx)
        case .point(let p):
            var a = (p - base!).angle
            if let r = referenceAngle { a -= r }
            return apply(a, ctx)
        case .enter: return apply(0, ctx)
        default: return .done
        }
    }

    private func apply(_ angle: Double, _ ctx: CommandContext) -> CommandStep {
        guard let b = base else { return .done }
        let r = refs, t = Transform2D.rotation(angle: angle, about: b), c = copy
        ctx.edit { if c { CommandSupport.duplicate(r, by: t, in: &$0) } else { CommandSupport.transform(r, by: t, in: &$0) } }
        ctx.log(String(format: "Rotated %d object(s) by %.4f°.", r.count, angle * 180 / .pi))
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base, !awaitingReference || referenceAngle != nil else { return [] }
        var a = (c - b).angle
        if let r = referenceAngle { a -= r }
        return ghostEntities(ctx, transform: .rotation(angle: a, about: b)) + [.rubber(b, c), .label(String(format: "%.2f°", CadGeometry.normalizeAngle(a) * 180 / .pi), c)]
    }
}

final class ScaleCommand: SelectionCommandBase, CadCommand {
    static let names = ["SCALE", "SC"]
    static let title = "Scale"
    static let help = "Enlarges or reduces objects proportionally"
    private var base: Point2D?
    private var copy = false
    private var referenceLength: Double? = nil
    private var awaitingReference = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return .prompt(Prompt(message: "Specify base point", kind: .point(base: nil)))
    }

    private var factorPrompt: CommandStep {
        .prompt(Prompt(message: "Specify scale factor", kind: .distance(base: base), options: [PromptOption("C", "Copy"), PromptOption("R", "Reference")], defaultValue: "1"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify base point", kind: .point(base: nil)))
        case .point(let p) where base == nil: base = p; return factorPrompt
        case .keyword("C"): copy = true; return factorPrompt
        case .keyword("R"): awaitingReference = true; return .prompt(Prompt(message: "Specify reference length", kind: .distance(base: base), defaultValue: "1"))
        case .number(let v) where awaitingReference && referenceLength == nil:
            referenceLength = v; return .prompt(Prompt(message: "Specify new length", kind: .distance(base: base)))
        case .point(let p) where awaitingReference && referenceLength == nil:
            referenceLength = p.distance(to: base!); return .prompt(Prompt(message: "Specify new length", kind: .distance(base: base)))
        case .number(let v):
            if let r = referenceLength, r > 0 { return apply(v / r, ctx) }
            return apply(v, ctx)
        case .point(let p):
            let d = p.distance(to: base!)
            if let r = referenceLength, r > 0 { return apply(d / r, ctx) }
            return apply(d, ctx)
        case .enter: return apply(1, ctx)
        default: return .done
        }
    }

    private func apply(_ k: Double, _ ctx: CommandContext) -> CommandStep {
        guard let b = base, k > 1e-9 else { ctx.error("Value must be positive and nonzero."); return .done }
        let r = refs, t = Transform2D.scaling(k, about: b), c = copy
        ctx.edit { if c { CommandSupport.duplicate(r, by: t, in: &$0) } else { CommandSupport.transform(r, by: t, in: &$0) } }
        ctx.log(String(format: "Scaled %d object(s) by %.4f.", r.count, k))
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base, !awaitingReference || referenceLength != nil else { return [] }
        var k = b.distance(to: c)
        if let r = referenceLength, r > 0 { k /= r }
        guard k > 1e-9 else { return [] }
        return ghostEntities(ctx, transform: .scaling(k, about: b)) + [.rubber(b, c), .label(String(format: "×%.3f", k), c)]
    }
}

final class MirrorCommand: SelectionCommandBase, CadCommand {
    static let names = ["MIRROR", "MI"]
    static let title = "Mirror"
    static let help = "Creates a mirror image copy of objects"
    private var p1: Point2D?, p2: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return .prompt(Prompt(message: "Specify first point of mirror line", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify first point of mirror line", kind: .point(base: nil)))
        case .point(let p) where p1 == nil: p1 = p; return .prompt(Prompt(message: "Specify second point of mirror line", kind: .point(base: p)))
        case .point(let p):
            guard p.distance(to: p1!) > 1e-9 else { return .prompt(Prompt(message: "Specify second point of mirror line", kind: .point(base: p1))) }
            p2 = p
            return .prompt(Prompt(message: "Erase source objects?", kind: .keyword, options: [PromptOption("Y", "Yes"), PromptOption("N", "No")], defaultValue: "N"))
        case .keyword("Y"): return apply(erase: true, ctx)
        case .keyword("N"), .enter, .text: return apply(erase: false, ctx)
        default: return .done
        }
    }

    private func apply(erase: Bool, _ ctx: CommandContext) -> CommandStep {
        guard let a = p1, let b = p2 else { return .done }
        let r = refs, t = Transform2D.mirror(a, b)
        ctx.edit { if erase { CommandSupport.transform(r, by: t, in: &$0) } else { CommandSupport.duplicate(r, by: t, in: &$0) } }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let a = p1, p2 == nil, a.distance(to: c) > 1e-9 else { return [] }
        return ghostEntities(ctx, transform: .mirror(a, c)) + [.rubber(a, c)]
    }
}

final class OffsetCommand: CadCommand {
    static let names = ["OFFSET", "O"]
    static let title = "Offset"
    static let help = "Creates concentric circles, parallel lines, and parallel curves"
    static var lastDistance = 1.0
    private var distance: Double? = nil
    private var through = false
    private var target: EntityRef?
    private var distanceFrom: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify offset distance", kind: .distance(base: nil), options: [PromptOption("T", "Through")], defaultValue: ctx.fmt(OffsetCommand.lastDistance)))
    }

    private var selectPrompt: CommandStep { .prompt(Prompt(message: "Select object to offset", kind: .pick, options: [PromptOption("E", "Exit")], defaultValue: "Exit")) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("T"): through = true; return selectPrompt
        case .keyword("E"): return .done
        case .number(let d) where distance == nil && !through:
            guard d > 0 else { ctx.error("Value must be positive and nonzero."); return begin(ctx) }
            distance = d; OffsetCommand.lastDistance = d; return selectPrompt
        case .enter where distance == nil && target == nil && !through: distance = OffsetCommand.lastDistance; return selectPrompt
        case .enter: return .done
        case .point(let p) where distance == nil && target == nil && !through:
            // Distance given by two points.
            if let a = distanceFrom {
                let d = a.distance(to: p)
                guard d > 1e-9 else { return begin(ctx) }
                distance = d; OffsetCommand.lastDistance = d; return selectPrompt
            }
            distanceFrom = p
            return .prompt(Prompt(message: "Specify second point", kind: .distance(base: p)))
        case .pick(let ref, _):
            target = ref
            if through { return .prompt(Prompt(message: "Specify through point", kind: .point(base: nil), options: [PromptOption("E", "Exit")])) }
            return .prompt(Prompt(message: "Specify point on side to offset", kind: .point(base: nil), options: [PromptOption("E", "Exit"), PromptOption("M", "Multiple")], defaultValue: "Exit"))
        case .point(let side):
            guard let ref = target else { return selectPrompt }
            apply(ref, side: side, ctx)
            target = nil
            return selectPrompt
        default: return .done
        }
    }

    private func apply(_ ref: EntityRef, side: Point2D, _ ctx: CommandContext) {
        guard let src = CommandSupport.ghost(ref, ctx.document) else { return }
        var d = distance ?? OffsetCommand.lastDistance
        if through { d = src.distance(to: side) }
        guard d > 1e-9 else { return }
        switch ref {
        case .drawing:
            guard let e = EntityEditing.offset(src, distance: d, towards: side) else { ctx.error("Cannot offset that object."); return }
            ctx.edit { $0.entities.append(e); ctx.engine.noteCreated(e.id) }
        case .featureLine(let sid, let lid):
            // Stepped Offset (AeccOffsetFeature) with zero elevation difference.
            guard let e = EntityEditing.offset(src, distance: d, towards: side), let fl = ctx.project.site(id: sid)?.featureLine(id: lid) else { ctx.error("Cannot offset that superline."); return }
            let pts = e.polylinePoints(chordTolerance: 0.05)
            ctx.edit { p in
                guard let si = p.sites.firstIndex(where: { $0.id == sid }) else { return }
                var nfl = FeatureLine(name: p.uniqueName(fl.name, existing: p.sites[si].featureLines.map(\.name)), points: pts.map { q in
                    let nearest = fl.points.min { $0.plan.distance(to: q) < $1.plan.distance(to: q) }
                    return Point3D(x: q.x, y: q.y, z: nearest?.z ?? 0)
                }, closed: fl.closed)
                if nfl.closed, nfl.points.count > 1, nfl.points.first!.plan.distance(to: nfl.points.last!.plan) < 1e-9 { nfl.points.removeLast() }
                p.sites[si].featureLines.append(nfl)
            }
        case .alignment(let id):
            // Create Offset Alignment: offset tangents, re-intersected PIs, adjusted radii.
            guard let a = ctx.project.alignment(id: id), a.pis.count >= 2 else { ctx.error("Offset needs a PI-based alignment."); return }
            let g = ctx.document.cache.geometry(for: a)
            guard let so = g.stationOffset(of: side) else { return }
            let sign: Double = so.offset >= 0 ? 1 : -1  // right positive
            let pts = a.pis.map(\.location)
            var tangents: [(Point2D, Point2D)] = []
            for i in 0..<(pts.count - 1) {
                let dir = (pts[i + 1] - pts[i]).normalized
                let right = Vector2D(dx: dir.dy, dy: -dir.dx) * (sign * d)
                tangents.append((pts[i] + right, pts[i + 1] + right))
            }
            var newPIs: [AlignmentPI] = [AlignmentPI(location: tangents[0].0)]
            for i in 1..<pts.count - 1 {
                let x = CadGeometry.lineLineIntersection(tangents[i - 1].0, tangents[i - 1].1, tangents[i].0, tangents[i].1)?.point ?? tangents[i].0
                var r = a.pis[i].radius
                if let rr = r {
                    let turnLeft = (pts[i] - pts[i - 1]).cross(pts[i + 1] - pts[i]) > 0
                    // Offsetting right of a left turn moves away from the centre: radius grows.
                    r = max(rr + (turnLeft ? sign * d : -sign * d), 0.01)
                }
                newPIs.append(AlignmentPI(location: x, radius: r))
            }
            newPIs.append(AlignmentPI(location: tangents[tangents.count - 1].1))
            var na = Alignment(name: ctx.project.uniqueName("\(a.name)-\(sign > 0 ? "Right" : "Left")-\(ctx.fmt(d))", existing: ctx.project.alignments.map(\.name)), kind: .offset, startingStation: a.startingStation, pis: newPIs, defaultCurveRadius: a.defaultCurveRadius, majorStationInterval: a.majorStationInterval, minorStationInterval: a.minorStationInterval)
            na.description = "Offset \(sign > 0 ? "right" : "left") \(ctx.fmt(d)) of \(a.name)"
            ctx.edit { $0.alignments.append(na) }
            ctx.log("Created offset alignment \(na.name).")
        default:
            guard let e = EntityEditing.offset(src, distance: d, towards: side) else { ctx.error("Cannot offset that object."); return }
            var ne = e; ne.layer = ctx.project.currentLayer
            ctx.edit { $0.entities.append(ne); ctx.engine.noteCreated(ne.id) }
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let ref = target, let src = CommandSupport.ghost(ref, ctx.document) else { return [] }
        let d = through ? src.distance(to: c) : (distance ?? OffsetCommand.lastDistance)
        guard d > 1e-9, let e = EntityEditing.offset(src, distance: d, towards: c) else { return [] }
        return [.entity(e)]
    }
}

/// TRIM and EXTEND share their flow: select edges (Return = all), then pick
/// objects; Shift-click swaps between trimming and extending.
class TrimExtendBase {
    var edges: [EntityRef] = []
    var edgesChosen = false
    required init() {}

    func edgePrompt(_ verb: String) -> CommandStep {
        .prompt(Prompt(message: "Select \(verb) edges... Select objects", kind: .selection, defaultValue: "select all"))
    }

    func pickPrompt(_ what: String) -> CommandStep {
        .prompt(Prompt(message: "Select object to \(what) or shift-select to \(what == "trim" ? "extend" : "trim")", kind: .pick, options: [PromptOption("U", "Undo")]))
    }

    func edgeEntities(_ ctx: CommandContext) -> [DrawingEntity] {
        if edges.isEmpty { return ctx.project.visibleEntities + ctx.project.alignments.compactMap { CommandSupport.ghost(.alignment($0.id), ctx.document) } + ctx.project.sites.flatMap { s in s.parcels.compactMap { CommandSupport.ghost(.parcel(site: s.id, parcel: $0.id), ctx.document) } + s.featureLines.compactMap { CommandSupport.ghost(.featureLine(site: s.id, line: $0.id), ctx.document) } } }
        return CommandSupport.ghosts(edges, ctx.document)
    }

    func trim(_ ref: EntityRef, at p: Point2D, _ ctx: CommandContext) {
        guard let e = ctx.entity(ref) else { ctx.error("Only AutoCAD lines, arcs, circles and polylines can be trimmed here; superlines use the Edit Geometry tools."); return }
        do {
            let result = try EntityEditing.trim(e, cutters: edgeEntities(ctx), pick: p)
            ctx.edit { pr in
                pr.entities.removeAll { $0.id == e.id }
                pr.entities.append(contentsOf: result)
            }
        } catch { ctx.error("\(error)") }
    }

    func extend(_ ref: EntityRef, at p: Point2D, _ ctx: CommandContext) {
        guard let e = ctx.entity(ref) else { ctx.error("Only AutoCAD lines, arcs and polylines can be extended here."); return }
        do {
            let result = try EntityEditing.extend(e, boundaries: edgeEntities(ctx), pick: p)
            ctx.edit { pr in if let i = pr.entityIndex(e.id) { pr.entities[i] = result } }
        } catch { ctx.error("\(error)") }
    }
}

final class TrimCommand: TrimExtendBase, CadCommand {
    static let names = ["TRIM", "TR"]
    static let title = "Trim"
    static let help = "Trims objects to meet the edges of other objects"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { edges = ctx.pickFirst; ctx.viewState.selectedRefs = []; edgesChosen = true; return pickPrompt("trim") }
        return edgePrompt("cutting")
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): edges = r; edgesChosen = true; ctx.log(edges.isEmpty ? "All objects are cutting edges." : "\(edges.count) cutting edge(s)."); return pickPrompt("trim")
        case .pick(let ref, let p):
            if ctx.engine.shiftDown { extend(ref, at: p, ctx) } else { trim(ref, at: p, ctx) }
            return pickPrompt("trim")
        case .enter: return edgesChosen ? .done : receive(.selection([]), ctx)
        case .keyword("U"): ctx.log("Use ⌘Z after the command to undo a trim."); return pickPrompt("trim")
        default: return .done
        }
    }
}

final class ExtendCommand: TrimExtendBase, CadCommand {
    static let names = ["EXTEND", "EX"]
    static let title = "Extend"
    static let help = "Extends objects to meet the edges of other objects"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { edges = ctx.pickFirst; ctx.viewState.selectedRefs = []; edgesChosen = true; return pickPrompt("extend") }
        return edgePrompt("boundary")
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): edges = r; edgesChosen = true; ctx.log(edges.isEmpty ? "All objects are boundary edges." : "\(edges.count) boundary edge(s)."); return pickPrompt("extend")
        case .pick(let ref, let p):
            if ctx.engine.shiftDown { trim(ref, at: p, ctx) } else { extend(ref, at: p, ctx) }
            return pickPrompt("extend")
        case .enter: return edgesChosen ? .done : receive(.selection([]), ctx)
        default: return .done
        }
    }
}

final class FilletCommand: CadCommand {
    static let names = ["FILLET", "F", "AECCCURVEBETWEENTWOLINES", "CURVEBETWEENTWOLINES"]
    static let title = "Fillet"
    static let help = "Rounds and fillets the edges of objects"
    static var radius = 0.0
    static var trimMode = true
    private var first: (EntityRef, Point2D)?
    private var multiple = false
    private var settingRadius = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.log(String(format: "Current settings: Mode = %@, Radius = %.4f", FilletCommand.trimMode ? "TRIM" : "NOTRIM", FilletCommand.radius))
        return firstPrompt
    }

    private var firstPrompt: CommandStep {
        .prompt(Prompt(message: "Select first object", kind: .pick, options: [PromptOption("P", "Polyline"), PromptOption("R", "Radius"), PromptOption("T", "Trim"), PromptOption("M", "Multiple")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("R"): settingRadius = true; return .prompt(Prompt(message: "Specify fillet radius", kind: .distance(base: nil), defaultValue: ctx.fmt(FilletCommand.radius)))
        case .number(let r) where settingRadius: FilletCommand.radius = max(0, r); settingRadius = false; return firstPrompt
        case .enter where settingRadius: settingRadius = false; return firstPrompt
        case .keyword("T"): return .prompt(Prompt(message: "Enter Trim mode option", kind: .keyword, options: [PromptOption("T", "Trim"), PromptOption("N", "No trim")], defaultValue: FilletCommand.trimMode ? "Trim" : "No trim"))
        case .keyword("N"): FilletCommand.trimMode = false; return firstPrompt
        case .keyword("M"): multiple = true; return firstPrompt
        case .keyword("P"): return .prompt(Prompt(message: "Select 2D polyline", kind: .pick))
        case .pick(let ref, let p):
            if case .pick = ctx.engine.currentPrompt?.kind, ctx.engine.currentPrompt?.message == "Select 2D polyline" {
                guard let e = ctx.entity(ref) else { ctx.error("Not a polyline."); return firstPrompt }
                do { let r = try EntityEditing.filletPolyline(e, radius: FilletCommand.radius); ctx.edit { pr in if let i = pr.entityIndex(e.id) { pr.entities[i] = r } }; ctx.log("Polyline filleted.") } catch { ctx.error("\(error)") }
                return multiple ? firstPrompt : .done
            }
            if let (r1, p1) = first {
                guard let e1 = ctx.entity(r1), let e2 = ctx.entity(ref), e1.id != e2.id else { ctx.error("Select two different AutoCAD objects."); first = nil; return firstPrompt }
                do {
                    let r = try EntityEditing.fillet(e1, pick: p1, e2, pick: p, radius: FilletCommand.radius, trim: FilletCommand.trimMode)
                    ctx.edit { pr in
                        if let i = pr.entityIndex(e1.id) { pr.entities[i] = r.first }
                        if let j = pr.entityIndex(e2.id) { pr.entities[j] = r.second }
                        if let arc = r.arc { pr.entities.append(arc); ctx.engine.noteCreated(arc.id) }
                    }
                } catch { ctx.error("\(error)") }
                first = nil
                return multiple ? firstPrompt : .done
            }
            guard ctx.entity(ref) != nil else { ctx.error("FILLET works on AutoCAD lines, arcs, circles and polylines (use Edit Geometry ▸ Fillet for superlines)."); return firstPrompt }
            first = (ref, p)
            return .prompt(Prompt(message: "Select second object or shift-select to apply corner", kind: .pick, options: [PromptOption("R", "Radius")]))
        case .enter: return .done
        default: return .done
        }
    }
}

final class ChamferCommand: CadCommand {
    static let names = ["CHAMFER", "CHA"]
    static let title = "Chamfer"
    static let help = "Bevels the edges of objects"
    static var d1 = 0.0, d2 = 0.0
    private var first: (EntityRef, Point2D)?
    private var settingDistance = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.log(String(format: "(TRIM mode) Current chamfer Dist1 = %.4f, Dist2 = %.4f", ChamferCommand.d1, ChamferCommand.d2))
        return firstPrompt
    }

    private var firstPrompt: CommandStep { .prompt(Prompt(message: "Select first line", kind: .pick, options: [PromptOption("D", "Distance")])) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("D"): settingDistance = 1; return .prompt(Prompt(message: "Specify first chamfer distance", kind: .distance(base: nil), defaultValue: ctx.fmt(ChamferCommand.d1)))
        case .number(let v) where settingDistance == 1: ChamferCommand.d1 = max(0, v); settingDistance = 2; return .prompt(Prompt(message: "Specify second chamfer distance", kind: .distance(base: nil), defaultValue: ctx.fmt(ChamferCommand.d1)))
        case .enter where settingDistance == 1: settingDistance = 2; return .prompt(Prompt(message: "Specify second chamfer distance", kind: .distance(base: nil), defaultValue: ctx.fmt(ChamferCommand.d1)))
        case .number(let v) where settingDistance == 2: ChamferCommand.d2 = max(0, v); settingDistance = 0; return firstPrompt
        case .enter where settingDistance == 2: ChamferCommand.d2 = ChamferCommand.d1; settingDistance = 0; return firstPrompt
        case .pick(let ref, let p):
            if let (r1, p1) = first {
                guard let e1 = ctx.entity(r1), let e2 = ctx.entity(ref) else { ctx.error("CHAMFER needs two AutoCAD lines."); return .done }
                do {
                    let r = try EntityEditing.chamfer(e1, pick: p1, e2, pick: p, distance1: ChamferCommand.d1, distance2: ChamferCommand.d2)
                    ctx.edit { pr in
                        if let i = pr.entityIndex(e1.id) { pr.entities[i] = r.first }
                        if let j = pr.entityIndex(e2.id) { pr.entities[j] = r.second }
                        if let l = r.line { pr.entities.append(l) }
                    }
                } catch { ctx.error("\(error)") }
                return .done
            }
            first = (ref, p)
            return .prompt(Prompt(message: "Select second line", kind: .pick))
        default: return .done
        }
    }
}

final class BreakCommand: CadCommand {
    static let names = ["BREAK", "BR"]
    static let title = "Break"
    static let help = "Breaks the selected object between two points"
    private var target: EntityRef?
    private var firstPoint: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select object", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, let p):
            guard ctx.entity(ref) != nil || { if case .featureLine = ref { return true } else { return false } }() else { ctx.error("Select a line, arc, circle, polyline or superline."); return begin(ctx) }
            target = ref; firstPoint = p
            return .prompt(Prompt(message: "Specify second break point", kind: .point(base: p), options: [PromptOption("F", "First point")]))
        case .keyword("F"): firstPoint = nil; return .prompt(Prompt(message: "Specify first break point", kind: .point(base: nil)))
        case .point(let p):
            guard let ref = target else { return .done }
            if firstPoint == nil { firstPoint = p; return .prompt(Prompt(message: "Specify second break point", kind: .point(base: p))) }
            return apply(ref, firstPoint!, p, ctx)
        case .enter:
            guard let ref = target, let f = firstPoint else { return .done }
            return apply(ref, f, f, ctx)
        default: return .done
        }
    }

    func apply(_ ref: EntityRef, _ a: Point2D, _ b: Point2D, _ ctx: CommandContext) -> CommandStep {
        if case .featureLine(let sid, let lid) = ref, let fl = ctx.project.site(id: sid)?.featureLine(id: lid), let ghost = CommandSupport.ghost(ref, ctx.document) {
            // AeccBreakFeatures: split the superline, carrying elevations by nearest original vertex.
            do {
                let parts = try EntityEditing.breakEntity(ghost, from: a, to: b)
                ctx.edit { p in
                    guard let si = p.sites.firstIndex(where: { $0.id == sid }) else { return }
                    p.sites[si].featureLines.removeAll { $0.id == lid }
                    for (k, part) in parts.enumerated() {
                        let pts = part.polylinePoints(chordTolerance: 0.05).map { q in Point3D(x: q.x, y: q.y, z: fl.points.min { $0.plan.distance(to: q) < $1.plan.distance(to: q) }?.z ?? 0) }
                        p.sites[si].featureLines.append(FeatureLine(name: p.uniqueName("\(fl.name) (\(k + 1))", existing: p.sites[si].featureLines.map(\.name)), points: pts, closed: false))
                    }
                }
            } catch { ctx.error("\(error)") }
            return .done
        }
        guard let e = ctx.entity(ref) else { return .done }
        do {
            let parts = try EntityEditing.breakEntity(e, from: a, to: b)
            ctx.edit { p in p.entities.removeAll { $0.id == e.id }; p.entities.append(contentsOf: parts) }
        } catch { ctx.error("\(error)") }
        return .done
    }
}

final class BreakAtPointCommand: CadCommand {
    static let names = ["BREAKATPOINT"]
    static let title = "Break at Point"
    static let help = "Breaks the selected object at a single point"
    private var target: EntityRef?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select object", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _): target = ref; return .prompt(Prompt(message: "Specify break point", kind: .point(base: nil)))
        case .point(let p):
            guard let ref = target else { return .done }
            return BreakCommand().apply(ref, p, p, ctx)
        default: return .done
        }
    }
}

final class JoinCommand: SelectionCommandBase, CadCommand {
    static let names = ["JOIN", "J", "AECCJOINFEATURES"]
    static let title = "Join"
    static let help = "Joins connected lines, arcs and polylines into one object"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx, message: "Select source object or multiple objects to join at once") { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let ents = ctx.drawingEntities(refs)
        let fls = refs.compactMap { r -> (UUID, UUID)? in if case .featureLine(let s, let l) = r { return (s, l) } else { return nil } }
        if ents.count >= 2 {
            do {
                let j = try EntityEditing.join(ents)
                ctx.edit { p in p.entities.removeAll { e in ents.contains { $0.id == e.id } }; p.entities.append(j) }
                ctx.viewState.selectedRefs = [.drawing(j.id)]
                ctx.log("\(ents.count) objects converted to 1 \(j.typeName).")
            } catch { ctx.error("\(error)") }
        } else if fls.count >= 2, let sid = fls.first?.0 {
            // AeccJoinFeatures: connect superlines end to end.
            ctx.edit { p in
                guard let si = p.sites.firstIndex(where: { $0.id == sid }) else { return }
                var lines = fls.compactMap { p.sites[si].featureLine(id: $0.1) }
                guard var acc = lines.first else { return }
                lines.removeFirst()
                var progress = true
                while progress, !lines.isEmpty {
                    progress = false
                    for (k, fl) in lines.enumerated() {
                        guard let af = acc.points.first, let al = acc.points.last, let f = fl.points.first, let l = fl.points.last else { continue }
                        if f.plan.distance(to: al.plan) < 1e-6 { acc.points += fl.points.dropFirst() }
                        else if l.plan.distance(to: al.plan) < 1e-6 { acc.points += fl.points.reversed().dropFirst() }
                        else if l.plan.distance(to: af.plan) < 1e-6 { acc.points = fl.points.dropLast() + acc.points }
                        else if f.plan.distance(to: af.plan) < 1e-6 { acc.points = fl.points.reversed().dropLast() + acc.points }
                        else { continue }
                        lines.remove(at: k); progress = true; break
                    }
                }
                if lines.isEmpty {
                    p.sites[si].featureLines.removeAll { fl in fls.contains { $0.1 == fl.id } && fl.id != acc.id }
                    if let i = p.sites[si].featureLines.firstIndex(where: { $0.id == acc.id }) { p.sites[si].featureLines[i] = acc }
                }
            }
            ctx.log("Superlines joined.")
        } else {
            ctx.error("Select at least two connected lines, arcs or polylines.")
        }
        return .done
    }
}

final class ExplodeCommand: SelectionCommandBase, CadCommand {
    static let names = ["EXPLODE", "X"]
    static let title = "Explode"
    static let help = "Breaks a compound object into its component objects (polylines → lines and arcs; block references → their objects; Civil 3D objects → polylines)"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let r = refs
        var created: [EntityRef] = []
        ctx.edit { p in
            for ref in r {
                switch ref {
                case .drawing(let id):
                    guard let e = p.entity(id: id) else { continue }
                    let parts: [DrawingEntity]
                    switch e.geometry {
                    case .polyline: parts = EntityEditing.explode(e)
                    case .insert: parts = BlockResolver.explode(e, in: p); for x in parts { p.ensureLayer(x.layer) }
                    default: continue
                    }
                    p.entities.removeAll { $0.id == id }
                    p.entities.append(contentsOf: parts)
                    created += parts.map { .drawing($0.id) }
                case .parcel, .featureLine, .alignment:
                    guard var g = CommandSupport.ghost(ref, ctx.document) else { continue }
                    g.id = UUID(); g.layer = p.currentLayer
                    if case .featureLine(let sid, let lid) = ref, let fl = p.site(id: sid)?.featureLine(id: lid) { g.elevation = fl.points.first?.z ?? 0 }
                    p.ensureLayer(g.layer)
                    p.entities.append(g)
                    created.append(.drawing(g.id))
                    CommandSupport.erase([ref], in: &p)
                default: continue
                }
            }
        }
        ctx.viewState.selectedRefs = created
        ctx.log("\(created.count) object(s) created by exploding \(r.count) object(s).")
        return .done
    }
}

final class LengthenCommand: CadCommand {
    static let names = ["LENGTHEN", "LEN", "AECCLINEEXTENSION"]
    static let title = "Lengthen"
    static let help = "Changes the length of objects and the included angle of arcs"
    private enum Mode { case measure, delta, percent, total, dynamic }
    private var mode = Mode.measure
    private var value = 0.0
    private var dynamicTarget: (DrawingEntity, Point2D)?

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Select an object to measure", kind: .pick, options: [PromptOption("DE", "DElta"), PromptOption("P", "Percent"), PromptOption("T", "Total"), PromptOption("DY", "DYnamic")], defaultValue: "Total"))
    }

    private var changePrompt: CommandStep { .prompt(Prompt(message: "Select an object to change", kind: .pick, options: [PromptOption("U", "Undo")])) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (mode, input) {
        case (.measure, .pick(let ref, _)):
            if let e = CommandSupport.ghost(ref, ctx.document) { ctx.log(String(format: "Current length: %.4f%@", e.length, { if case .arc = e.geometry { return String(format: ", included angle: %.4f°", (e.segments.first.map { s -> Double in if case .arc(let g, _) = s { return g.sweep } else { return 0 } } ?? 0) * 180 / .pi) } else { return "" } }())) }
            return begin(ctx)
        case (_, .keyword("DE")): mode = .delta; return .prompt(Prompt(message: "Enter delta length", kind: .distance(base: nil), defaultValue: "0"))
        case (_, .keyword("P")): mode = .percent; return .prompt(Prompt(message: "Enter percentage length", kind: .real, defaultValue: "100"))
        case (_, .keyword("T")): mode = .total; return .prompt(Prompt(message: "Specify total length", kind: .distance(base: nil), defaultValue: "1"))
        case (_, .keyword("DY")): mode = .dynamic; return changePrompt
        case (.delta, .number(let v)), (.percent, .number(let v)), (.total, .number(let v)): value = v; return changePrompt
        case (.delta, .pick(let ref, let p)), (.percent, .pick(let ref, let p)), (.total, .pick(let ref, let p)):
            guard let e = ctx.entity(ref) else { ctx.error("Select an AutoCAD line, arc or polyline."); return changePrompt }
            let delta: Double
            switch mode {
            case .delta: delta = value
            case .percent: delta = e.length * (value / 100 - 1)
            default: delta = value - e.length
            }
            do { let r = try EntityEditing.lengthen(e, delta: delta, pick: p); ctx.edit { pr in if let i = pr.entityIndex(e.id) { pr.entities[i] = r } } } catch { ctx.error("\(error)") }
            return changePrompt
        case (.dynamic, .pick(let ref, let p)):
            guard let e = ctx.entity(ref), !e.isClosed else { ctx.error("Select an open line, arc or polyline."); return changePrompt }
            dynamicTarget = (e, p)
            return .prompt(Prompt(message: "Specify new end point", kind: .point(base: nil)))
        case (.dynamic, .point(let np)):
            guard let (e, p) = dynamicTarget, let s = e.startPoint, let en = e.endPoint else { return changePrompt }
            let atEnd = p.distance(to: en) < p.distance(to: s)
            let endPt = atEnd ? en : s
            // Project the new end onto the end segment's direction.
            let segs = e.segments
            let seg = atEnd ? segs[segs.count - 1] : segs[0].reversedSegment
            let d = seg.tangent(at: 1)
            let delta = (np - endPt).dot(d)
            do { let r = try EntityEditing.lengthen(e, delta: delta, pick: p); ctx.edit { pr in if let i = pr.entityIndex(e.id) { pr.entities[i] = r } } } catch { ctx.error("\(error)") }
            dynamicTarget = nil
            return changePrompt
        case (_, .enter): return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let (e, p) = dynamicTarget, let s = e.startPoint, let en = e.endPoint else { return [] }
        let atEnd = p.distance(to: en) < p.distance(to: s)
        let segs = e.segments
        let seg = atEnd ? segs[segs.count - 1] : segs[0].reversedSegment
        let delta = (c - (atEnd ? en : s)).dot(seg.tangent(at: 1))
        if let r = try? EntityEditing.lengthen(e, delta: delta, pick: p) { return [.entity(r)] }
        return []
    }
}

final class StretchCommand: SelectionCommandBase, CadCommand {
    static let names = ["STRETCH", "S"]
    static let title = "Stretch"
    static let help = "Moves the vertices inside a crossing window; objects entirely inside move"
    private var base: Point2D?
    private var window: Bounds2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.log("Select objects to stretch by crossing-window...")
        ctx.viewState.selectedRefs = []
        return .prompt(Prompt(message: "Select objects", kind: .selection))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r):
            refs = r; window = ctx.engine.lastSelectionWindow
            return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify base point", kind: .point(base: nil)))
        case .point(let p):
            if let b = base { apply(p - b, ctx); return .done }
            base = p
            return .prompt(Prompt(message: "Specify second point", kind: .point(base: p), defaultValue: "use first point as displacement"))
        case .enter:
            if let b = base { apply(b - .zero, ctx) }
            return .done
        default: return .done
        }
    }

    private func inside(_ q: Point2D) -> Bool {
        guard let w = window else { return true }
        return q.x >= w.minX && q.x <= w.maxX && q.y >= w.minY && q.y <= w.maxY
    }

    private func stretched(_ e: DrawingEntity, by v: Vector2D) -> DrawingEntity {
        var out = e
        func mv(_ p: Point2D) -> Point2D { inside(p) ? p + v : p }
        switch e.geometry {
        case .line(let a, let b): out.geometry = .line(start: mv(a), end: mv(b))
        case .polyline(let verts, let closed): out.geometry = .polyline(vertices: verts.map { PolylineVertex(mv($0.point), bulge: $0.bulge) }, closed: closed)
        case .circle(let c, let r): if inside(c) { out.geometry = .circle(center: c + v, radius: r) }
        case .arc(let c, let r, let a0, let a1):
            let g = ArcGeometry(center: c, radius: r, startAngle: a0, endAngle: a1)
            let s = g.startPoint, en = g.endPoint
            let si = inside(s), ei = inside(en)
            if si && ei { out.geometry = .arc(center: c + v, radius: r, startAngle: a0, endAngle: a1) }
            else if si || ei {
                // Keep the bulge; rebuild the arc between the moved endpoints.
                let bulge = tan(g.sweep / 4)
                let ns = si ? s + v : s, ne = ei ? en + v : en
                if case .arc(let ng, _) = CurveSegment.segment(from: ns, to: ne, bulge: bulge) { out.geometry = .arc(center: ng.center, radius: ng.radius, startAngle: ng.startAngle, endAngle: ng.endAngle) }
            }
        case .point(let p): out.geometry = .point(mv(p))
        case .text(let p, let h, let r, let s): out.geometry = .text(insertion: mv(p), height: h, rotation: r, value: s)
        case .xline(let p, let d): out.geometry = .xline(point: mv(p), direction: d)
        case .ray(let p, let d): out.geometry = .ray(start: mv(p), direction: d)
        case .insert(let b, var pl, let a): pl.position = mv(pl.position); out.geometry = .insert(block: b, placement: pl, attributes: a)
        case .attributeDefinition(var d): d.insertion = mv(d.insertion); out.geometry = .attributeDefinition(d)
        }
        return out
    }

    private func apply(_ v: Vector2D, _ ctx: CommandContext) {
        let r = refs
        ctx.edit { p in
            for ref in r {
                switch ref {
                case .drawing(let id): if let i = p.entityIndex(id) { p.entities[i] = self.stretched(p.entities[i], by: v) }
                case .cogoPoint(let id): if let i = p.points.firstIndex(where: { $0.id == id }), self.inside(p.points[i].location.plan) { p.points[i].location = Transform2D.translation(v).apply(p.points[i].location) }
                case .parcel(let sid, let pid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let pi = p.sites[si].parcels.firstIndex(where: { $0.id == pid }) { p.sites[si].parcels[pi].vertices = p.sites[si].parcels[pi].vertices.map { self.inside($0) ? $0 + v : $0 } }
                case .featureLine(let sid, let lid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }) { p.sites[si].featureLines[li].points = p.sites[si].featureLines[li].points.map { self.inside($0.plan) ? Point3D(x: $0.x + v.dx, y: $0.y + v.dy, z: $0.z) : $0 } }
                case .alignment(let id):
                    if let i = p.alignments.firstIndex(where: { $0.id == id }) { p.alignments[i].editPIs { pis in pis = pis.map { self.inside($0.location) ? AlignmentPI(location: $0.location + v, radius: $0.radius) : $0 } } }
                case .structure(let nid, let sid):
                    if let ni = p.pipeNetworks.firstIndex(where: { $0.id == nid }), let st = p.pipeNetworks[ni].structure(id: sid), self.inside(st.location) { p.pipeNetworks[ni].moveStructure(sid, to: st.location + v) }
                case .pipeRun(let nid, let rid):
                    if let ni = p.pipeNetworks.firstIndex(where: { $0.id == nid }), let run = p.pipeNetworks[ni].run(id: rid) {
                        for (i, q) in run.points.enumerated() where self.inside(q.plan) { p.pipeNetworks[ni].moveVertex(run: rid, index: i, to: q.plan + v) }
                    }
                case .xref(let id):
                    if let x = p.xref(id: id), self.inside(x.placement.position) { p.transformXrefs([id], by: .translation(v)) }
                case .pdf(let id):
                    if let i = p.pdfUnderlayIndex(id) { p.pdfUnderlays[i].worldPoints = p.pdfUnderlays[i].worldPoints.map { self.inside($0) ? $0 + v : $0 } }
                case .pointCloud(let id):
                    if let c = p.pointCloud(id: id), self.inside(c.placement.position) { p.transformPointClouds([id], by: .translation(v)) }
                }
            }
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base else { return [] }
        let v = c - b
        return CommandSupport.ghosts(refs, ctx.document).map { .entity(stretched($0, by: v)) } + [.rubber(b, c)]
    }
}

final class ArrayCommand: SelectionCommandBase, CadCommand {
    static let names = ["ARRAY", "AR", "ARRAYRECT", "ARRAYPOLAR", "ARRAYCLASSIC"]
    static let title = "Array"
    static let help = "Creates copies of objects in a rectangular or polar pattern"
    private var polar = false
    private var rows = 2, cols = 3, items = 6
    private var rowDist = 10.0, colDist = 10.0, fill = 360.0
    private var center: Point2D?
    private var stage = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return typePrompt
    }

    private var typePrompt: CommandStep { .prompt(Prompt(message: "Enter array type", kind: .keyword, options: [PromptOption("R", "Rectangular"), PromptOption("PO", "POlar")], defaultValue: "Rectangular")) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (0, .selection(let r)): refs = r; return refs.isEmpty ? .done : typePrompt
        case (0, .keyword("R")), (0, .enter): polar = false; stage = 1; return .prompt(Prompt(message: "Enter number of rows", kind: .integer, defaultValue: "\(rows)"))
        case (0, .keyword("PO")): polar = true; stage = 10; return .prompt(Prompt(message: "Specify center point of array", kind: .point(base: nil)))
        case (1, .number(let n)): rows = max(1, Int(n)); fallthrough
        case (1, .enter): stage = 2; return .prompt(Prompt(message: "Enter number of columns", kind: .integer, defaultValue: "\(cols)"))
        case (2, .number(let n)): cols = max(1, Int(n)); fallthrough
        case (2, .enter): stage = 3; return .prompt(Prompt(message: "Specify the distance between rows", kind: .distance(base: nil), defaultValue: ctx.fmt(rowDist)))
        case (3, .number(let d)): rowDist = d; fallthrough
        case (3, .enter): stage = 4; return .prompt(Prompt(message: "Specify the distance between columns", kind: .distance(base: nil), defaultValue: ctx.fmt(colDist)))
        case (4, .number(let d)): colDist = d; return rectangular(ctx)
        case (4, .enter): return rectangular(ctx)
        case (10, .point(let p)): center = p; stage = 11; return .prompt(Prompt(message: "Enter number of items", kind: .integer, defaultValue: "\(items)"))
        case (11, .number(let n)): items = max(2, Int(n)); fallthrough
        case (11, .enter): stage = 12; return .prompt(Prompt(message: "Specify the angle to fill (+=ccw, -=cw)", kind: .real, defaultValue: "360"))
        case (12, .number(let a)): fill = a; return polarArray(ctx)
        case (12, .enter): return polarArray(ctx)
        default: return .done
        }
    }

    private func rectangular(_ ctx: CommandContext) -> CommandStep {
        let r = refs
        ctx.edit { p in
            for i in 0..<rows { for j in 0..<cols where !(i == 0 && j == 0) {
                CommandSupport.duplicate(r, by: .translation(Vector2D(dx: Double(j) * colDist, dy: Double(i) * rowDist)), in: &p)
            } }
        }
        ctx.log("Rectangular array: \(rows) × \(cols).")
        return .done
    }

    private func polarArray(_ ctx: CommandContext) -> CommandStep {
        guard let c = center else { return .done }
        let r = refs
        let full = abs(abs(fill) - 360) < 1e-9
        let step = (fill * .pi / 180) / Double(full ? items : max(items - 1, 1))
        ctx.edit { p in for k in 1..<items { CommandSupport.duplicate(r, by: .rotation(angle: step * Double(k), about: c), in: &p) } }
        ctx.log("Polar array: \(items) items over \(fill)°.")
        return .done
    }
}

final class AlignCommand: SelectionCommandBase, CadCommand {
    static let names = ["ALIGN", "AL"]
    static let title = "Align"
    static let help = "Aligns objects with other objects using source and destination point pairs"
    private var pts: [Point2D] = []
    /// The elevation each point carried, when it had one.
    private var zs: [Double?] = []
    private var typedRise: Double?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return .prompt(Prompt(message: "Specify first source point", kind: .point(base: nil)))
    }

    /// The first pair says how far up or down: from the first source point's height to its destination's.
    private func move(_ t: Transform2D, _ ctx: CommandContext) {
        let r = refs
        let rise = CommandSupport.rise(from: zs[0], to: zs[1], typed: typedRise, moving: r, in: ctx.project)
        var raised = 0
        ctx.edit {
            CommandSupport.transform(r, by: t, in: &$0)
            raised = CommandSupport.raise(r, by: rise, in: &$0)
        }
        if let note = CommandSupport.riseNote(rise, raised: raised, of: r.count, unit: ctx.project.linearUnit.abbreviation) { ctx.log(note) }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Specify first source point", kind: .point(base: nil)))
        case .point(let p):
            pts.append(p)
            zs.append(pts.count == 1 ? CommandSupport.baseHeight(ctx, at: p, moving: refs) : ctx.engine.lastPointHeight)
            if pts.count == 2 { typedRise = ctx.engine.lastPointRise }
            switch pts.count {
            case 1: return .prompt(Prompt(message: "Specify first destination point", kind: .point(base: p)))
            case 2: return .prompt(Prompt(message: "Specify second source point", kind: .point(base: nil), defaultValue: "continue"))
            case 3: return .prompt(Prompt(message: "Specify second destination point", kind: .point(base: p)))
            default: return .prompt(Prompt(message: "Scale objects based on alignment points?", kind: .keyword, options: [PromptOption("Y", "Yes"), PromptOption("N", "No")], defaultValue: "N"))
            }
        case .enter where pts.count == 2:
            move(Transform2D.translation(pts[1] - pts[0]), ctx)
            return .done
        case .keyword where pts.count == 4, .enter where pts.count == 4:
            var scale = false
            if case .keyword(let kk) = input { scale = kk == "Y" }
            move(Transform2D.align(pts[0], pts[2], to: pts[1], pts[3], scale: scale), ctx)
            return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let l = pts.last, pts.count % 2 == 1 else { return [] }
        return [.rubber(l, c)]
    }
}

final class ReverseCommand: SelectionCommandBase, CadCommand {
    static let names = ["REVERSE", "AECCREVERSEFEATURE", "AECCREVERSEALIGNDIRECTION"]
    static let title = "Reverse"
    static let help = "Reverses the direction of lines, polylines, superlines and alignments"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let r = refs
        ctx.edit { p in
            for ref in r {
                switch ref {
                case .drawing(let id): if let i = p.entityIndex(id) { p.entities[i] = EntityEditing.reverse(p.entities[i]) }
                case .featureLine(let sid, let lid): if let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }) { p.sites[si].featureLines[li].points.reverse() }
                case .alignment(let id):
                    if let i = p.alignments.firstIndex(where: { $0.id == id }) {
                        if let ents = p.alignments[i].importedEntities {
                            p.alignments[i].importedEntities = ents.reversed().map { e in
                                switch e {
                                case .line(let s, let en): return .line(start: en, end: s)
                                case .arc(let s, let en, let c, let rad, let cw, let pi): return .arc(start: en, end: s, center: c, radius: rad, clockwise: !cw, pi: pi)
                                }
                            }
                        } else { p.alignments[i].pis.reverse() }
                        p.alignments[i].profiles.removeAll()
                    }
                case .parcel(let sid, let pid): if let si = p.sites.firstIndex(where: { $0.id == sid }), let pi = p.sites[si].parcels.firstIndex(where: { $0.id == pid }) { p.sites[si].parcels[pi].vertices.reverse() }
                default: break
                }
            }
        }
        ctx.log("\(r.count) object(s) reversed.")
        return .done
    }
}

final class PeditCommand: CadCommand {
    static let names = ["PEDIT", "PE"]
    static let title = "Edit Polyline"
    static let help = "Edits polylines: Close/Open/Join/Decurve/Reverse"
    private var target: UUID?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let e = ctx.drawingEntities(ctx.pickFirst).first { ctx.viewState.selectedRefs = []; return chose(e, ctx) }
        return .prompt(Prompt(message: "Select polyline", kind: .pick))
    }

    private func chose(_ e: DrawingEntity, _ ctx: CommandContext) -> CommandStep {
        target = e.id
        switch e.geometry {
        case .polyline: return optionPrompt(e)
        case .line, .arc:
            ctx.log("Object selected is not a polyline; converting it into one.")
            let c = EntityEditing.setClosed(e, false)
            ctx.edit { p in if let i = p.entityIndex(e.id) { p.entities[i] = c } }
            return optionPrompt(c)
        default:
            ctx.error("Select a polyline, line or arc."); return .prompt(Prompt(message: "Select polyline", kind: .pick))
        }
    }

    private func optionPrompt(_ e: DrawingEntity) -> CommandStep {
        .prompt(Prompt(message: "Enter an option", kind: .keyword, options: [PromptOption(e.isClosed ? "O" : "C", e.isClosed ? "Open" : "Close"), PromptOption("J", "Join"), PromptOption("D", "Decurve"), PromptOption("R", "Reverse"), PromptOption("F", "Fillet all"), PromptOption("X", "eXit")], defaultValue: "eXit"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let e = ctx.entity(ref) else { ctx.error("Not an AutoCAD entity."); return begin(ctx) }
            return chose(e, ctx)
        case .selection(let refs):
            guard let id = target, let e = ctx.project.entity(id: id) else { return .done }
            let others = ctx.drawingEntities(refs).filter { $0.id != id }
            do {
                let j = try EntityEditing.join([e] + others)
                ctx.edit { p in p.entities.removeAll { en in others.contains { $0.id == en.id } }; if let i = p.entityIndex(id) { p.entities[i] = j } }
                ctx.log("\(others.count) segments added to polyline.")
                return optionPrompt(j)
            } catch { ctx.error("\(error)"); return optionPrompt(e) }
        case .keyword(let k):
            guard let id = target, let e = ctx.project.entity(id: id) else { return .done }
            switch k {
            case "C": let r = EntityEditing.setClosed(e, true); ctx.edit { p in if let i = p.entityIndex(id) { p.entities[i] = r } }; return optionPrompt(r)
            case "O": let r = EntityEditing.setClosed(e, false); ctx.edit { p in if let i = p.entityIndex(id) { p.entities[i] = r } }; return optionPrompt(r)
            case "J": return .prompt(Prompt(message: "Select objects to join", kind: .selection))
            case "D":
                guard case .polyline(let v, let closed) = e.geometry else { return optionPrompt(e) }
                var r = e; r.geometry = .polyline(vertices: v.map { PolylineVertex($0.point) }, closed: closed)
                ctx.edit { p in if let i = p.entityIndex(id) { p.entities[i] = r } }
                return optionPrompt(r)
            case "R": let r = EntityEditing.reverse(e); ctx.edit { p in if let i = p.entityIndex(id) { p.entities[i] = r } }; return optionPrompt(r)
            case "F": return .prompt(Prompt(message: "Specify fillet radius for all vertices", kind: .distance(base: nil), defaultValue: ctx.fmt(FilletCommand.radius)))
            default: return .done
            }
        case .number(let r):
            guard let id = target, let e = ctx.project.entity(id: id) else { return .done }
            do { let f = try EntityEditing.filletPolyline(e, radius: r); ctx.edit { p in if let i = p.entityIndex(id) { p.entities[i] = f } }; return optionPrompt(f) } catch { ctx.error("\(error)"); return optionPrompt(e) }
        default: return .done
        }
    }
}

/// Modify ▸ Edit Geometry ▸ Insert PI (`AeccInsertFeaturePI`) for polylines,
/// superlines and parcels.
final class InsertPICommand: CadCommand {
    static let names = ["INSERTPI", "AECCINSERTFEATUREPI"]
    static let title = "Insert PI"
    static let help = "Inserts a vertex on a polyline, superline, parcel or alignment"
    private var target: EntityRef?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let r = ctx.pickFirst.first { target = r; ctx.viewState.selectedRefs = []; return .prompt(Prompt(message: "Specify point for new PI", kind: .point(base: nil))) }
        return .prompt(Prompt(message: "Select object", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _): target = ref; return .prompt(Prompt(message: "Specify point for new PI", kind: .point(base: nil)))
        case .point(let q):
            guard let ref = target else { return .done }
            ctx.edit { p in
                switch ref {
                case .drawing(let id): if let i = p.entityIndex(id) { p.entities[i] = EntityEditing.insertVertex(p.entities[i], at: q) }
                case .parcel(let sid, let pid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let pi = p.sites[si].parcels.firstIndex(where: { $0.id == pid }) {
                        let v = p.sites[si].parcels[pi].vertices
                        if let k = InsertPICommand.nearestSegment(v, closed: true, to: q) { p.sites[si].parcels[pi].vertices.insert(InsertPICommand.projected(q, v[k], v[(k + 1) % v.count]), at: k + 1) }
                    }
                case .featureLine(let sid, let lid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }) {
                        let fl = p.sites[si].featureLines[li]
                        let v = fl.points.map(\.plan)
                        if let k = InsertPICommand.nearestSegment(v, closed: fl.closed, to: q) {
                            let a = fl.points[k], b = fl.points[(k + 1) % fl.points.count]
                            let pr = InsertPICommand.projected(q, a.plan, b.plan)
                            let t = a.plan.distance(to: b.plan) > 1e-9 ? a.plan.distance(to: pr) / a.plan.distance(to: b.plan) : 0
                            p.sites[si].featureLines[li].points.insert(Point3D(x: pr.x, y: pr.y, z: a.z + (b.z - a.z) * t), at: k + 1)
                        }
                    }
                case .alignment(let id):
                    if let i = p.alignments.firstIndex(where: { $0.id == id }) {
                        let v = p.alignments[i].pis.map(\.location)
                        if let k = InsertPICommand.nearestSegment(v, closed: false, to: q) { p.alignments[i].editPIs { $0.insert(AlignmentPI(location: q), at: k + 1) } }
                    }
                default: break
                }
            }
            return .prompt(Prompt(message: "Specify point for new PI", kind: .point(base: nil)))
        case .enter: return .done
        default: return .done
        }
    }

    static func nearestSegment(_ v: [Point2D], closed: Bool, to q: Point2D) -> Int? {
        guard v.count >= 2 else { return nil }
        let n = closed ? v.count : v.count - 1
        var best: (Int, Double)? = nil
        for i in 0..<n {
            let d = PolygonGeometry.distance(from: q, toSegment: v[i], v[(i + 1) % v.count])
            if best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    static func projected(_ q: Point2D, _ a: Point2D, _ b: Point2D) -> Point2D {
        let ab = b - a
        let l2 = ab.dot(ab)
        guard l2 > 1e-18 else { return a }
        let t = max(0, min(1, (q - a).dot(ab) / l2))
        return a + ab * t
    }
}

final class DeletePICommand: CadCommand {
    static let names = ["DELETEPI", "AECCDELETEFEATUREPI"]
    static let title = "Delete PI"
    static let help = "Deletes the vertex nearest the pick on a polyline, superline, parcel or alignment"
    private var target: EntityRef?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let r = ctx.pickFirst.first { target = r; ctx.viewState.selectedRefs = []; return .prompt(Prompt(message: "Specify PI to delete", kind: .point(base: nil))) }
        return .prompt(Prompt(message: "Select object", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _): target = ref; return .prompt(Prompt(message: "Specify PI to delete", kind: .point(base: nil)))
        case .point(let q):
            guard let ref = target else { return .done }
            ctx.edit { p in
                switch ref {
                case .drawing(let id): if let i = p.entityIndex(id), let r = EntityEditing.deleteVertex(p.entities[i], near: q) { p.entities[i] = r }
                case .parcel(let sid, let pid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let pi = p.sites[si].parcels.firstIndex(where: { $0.id == pid }), p.sites[si].parcels[pi].vertices.count > 3, let k = p.sites[si].parcels[pi].vertices.indices.min(by: { p.sites[si].parcels[pi].vertices[$0].distance(to: q) < p.sites[si].parcels[pi].vertices[$1].distance(to: q) }) { p.sites[si].parcels[pi].vertices.remove(at: k) }
                case .featureLine(let sid, let lid):
                    if let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }), p.sites[si].featureLines[li].points.count > 2, let k = p.sites[si].featureLines[li].points.indices.min(by: { p.sites[si].featureLines[li].points[$0].plan.distance(to: q) < p.sites[si].featureLines[li].points[$1].plan.distance(to: q) }) { p.sites[si].featureLines[li].points.remove(at: k) }
                case .alignment(let id):
                    if let i = p.alignments.firstIndex(where: { $0.id == id }), p.alignments[i].pis.count > 2, let k = p.alignments[i].pis.indices.min(by: { p.alignments[i].pis[$0].location.distance(to: q) < p.alignments[i].pis[$1].location.distance(to: q) }) { p.alignments[i].editPIs { $0.remove(at: k) } }
                default: break
                }
            }
            return .prompt(Prompt(message: "Specify PI to delete", kind: .point(base: nil)))
        case .enter: return .done
        default: return .done
        }
    }
}

final class MatchPropCommand: CadCommand {
    static let names = ["MATCHPROP", "MA", "PAINTER"]
    static let title = "Match Properties"
    static let help = "Applies the layer, colour and linetype of a source object to other objects"
    private var source: DrawingEntity?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select source object", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let e = ctx.entity(ref) else { ctx.error("Select an AutoCAD entity as the source."); return begin(ctx) }
            source = e
            return .prompt(Prompt(message: "Select destination object(s)", kind: .selection))
        case .selection(let refs):
            guard let s = source else { return .done }
            let ids = Set(refs.compactMap(\.drawingID))
            ctx.edit { p in for i in p.entities.indices where ids.contains(p.entities[i].id) { p.entities[i].layer = s.layer; p.entities[i].color = s.color; p.entities[i].linetype = s.linetype } }
            ctx.log("Properties applied to \(ids.count) object(s).")
            return .done
        default: return .done
        }
    }
}
