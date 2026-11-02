import Foundation
import CivilCore

// Survey and COGO commands: inverse between points, points by bearing and
// distance, points from drawing objects, and description keys.

/// COGO inverse: bearing, distance, elevation difference and grade between two points.
final class CogoInverseCommand: CadCommand {
    static let names = ["COGOINVERSE", "INVERSE", "INV"]
    static let title = "Inverse"
    static let help = "Reports bearing, azimuth, horizontal and slope distance, elevation difference and grade between two points"
    private var first: Point3D?

    func begin(_ ctx: CommandContext) -> CommandStep { first = nil; return .prompt(Prompt(message: "Specify first point (or 'PN for a point number)", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        let z = elevation(at: p, ctx)
        if let a = first {
            let b = Point3D(x: p.x, y: p.y, z: z)
            let d = a.plan.distance(to: b.plan)
            let dz = b.z - a.z
            let slope = (d * d + dz * dz).squareRoot()
            ctx.log(String(format: "Inverse: %@  azimuth %.4f°  horizontal %.4f  slope %.4f  ΔZ %+.4f  grade %@", Bearing.quadrantBearing(from: a.plan, to: b.plan), Bearing.azimuthDegrees(from: a.plan, to: b.plan), d, slope, dz, d > 1e-9 ? String(format: "%.2f%%", dz / d * 100) : "—"))
            first = b
            return .prompt(Prompt(message: "Specify next point", kind: .point(base: b.plan)))
        }
        first = Point3D(x: p.x, y: p.y, z: z)
        ctx.log(String(format: "First point E %.4f N %.4f Z %.4f", p.x, p.y, z))
        return .prompt(Prompt(message: "Specify second point", kind: .point(base: p)))
    }

    private func elevation(at p: Point2D, _ ctx: CommandContext) -> Double {
        if let pt = ctx.project.points.first(where: { $0.location.plan.distance(to: p) < 1e-6 }) { return pt.location.z }
        return ctx.document.elevation(at: p)?.0 ?? 0
    }
}

/// Creates a COGO point from a base point by bearing and distance (the
/// Civil 3D "Create Points ▸ Bearing/Distance" pattern), repeating from the new point.
final class PointByBearingCommand: CadCommand {
    static let names = ["POINTBYBEARING", "CREATEPOINTBEARING", "PBD"]
    static let title = "Create Point: Bearing/Distance"
    static let help = "Creates COGO points from a base point by quadrant bearing (N45.3015E) and distance, continuing from each new point"
    private var base: Point2D?
    private var direction: Vector2D?
    private var stage = 0
    private var distance = 0.0
    private var description = "PT"

    func begin(_ ctx: CommandContext) -> CommandStep { stage = 0; return .prompt(Prompt(message: "Specify base point (or 'PN for a point number)", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (0, .point(let p)):
            base = p; stage = 1
            return .prompt(Prompt(message: "Specify bearing (quadrant bearing like N45.3015E, or azimuth DDD.MMSS with A prefix)", kind: .text))
        case (1, .text(let s)):
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.uppercased().hasPrefix("A"), let az = CadGeometry.parseAngleDegrees(String(t.dropFirst())) {
                let r = az * .pi / 180
                direction = Vector2D(dx: sin(r), dy: cos(r))
            } else if let ang = CadGeometry.directionFromBearing(t) { direction = Vector2D(dx: cos(ang), dy: sin(ang)) }
            else { ctx.error("Enter a bearing like N45.3015E or an azimuth like A135.3000."); return .prompt(Prompt(message: "Specify bearing", kind: .text)) }
            stage = 2
            return .prompt(Prompt(message: "Specify distance", kind: .distance(base: base)))
        case (2, .number(let d)):
            distance = d; stage = 3
            return .prompt(Prompt(message: "Enter a point description", kind: .text, defaultValue: description))
        case (3, .text(let s)):
            if !s.isEmpty { description = s }
            stage = 4
            let q = target()
            let z = q.flatMap { ctx.document.elevation(at: $0)?.0 }
            return .prompt(Prompt(message: "Specify a point elevation", kind: .real, defaultValue: z.map { ctx.fmt($0) } ?? "0"))
        case (3, .enter):
            stage = 4
            let q = target()
            let z = q.flatMap { ctx.document.elevation(at: $0)?.0 }
            return .prompt(Prompt(message: "Specify a point elevation", kind: .real, defaultValue: z.map { ctx.fmt($0) } ?? "0"))
        case (4, .number(let z)): return create(z, ctx)
        case (4, .enter): return create(target().flatMap { ctx.document.elevation(at: $0)?.0 } ?? 0, ctx)
        case (_, .enter): return .done
        default: return .done
        }
    }

    private func target() -> Point2D? {
        guard let b = base, let d = direction else { return nil }
        return b + d * distance
    }

    private func create(_ z: Double, _ ctx: CommandContext) -> CommandStep {
        guard let q = target() else { return .done }
        var number = 0
        ctx.edit { p in
            var pt = CogoPoint(number: p.nextPointNumber, location: Point3D(x: q.x, y: q.y, z: z), rawDescription: self.description)
            number = pt.number
            pt.id = UUID()
            _ = p.addPoints([pt])
            p.applyDescriptionKeys(to: [pt.id])
        }
        ctx.viewState.showPoints = true
        ctx.log(String(format: "Point %d at E %.4f N %.4f Z %.4f (%@).", number, q.x, q.y, z, description))
        base = q; stage = 1
        return .prompt(Prompt(message: "Specify bearing from point \(number) (Return to finish)", kind: .text))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let b = base else { return [] }
        if let q = target(), stage >= 3 { return [.rubber(b, q), .marker(q)] }
        return [.marker(b)]
    }
}

/// Creates COGO points at the vertices of lines, polylines and superlines
/// (and at point entities), with elevations from the object or the surface.
final class PointsFromEntitiesCommand: CadCommand {
    static let names = ["POINTSFROMENTITIES", "CREATEPOINTSFROMOBJECTS", "PFE"]
    static let title = "Create Points from Objects"
    static let help = "Creates COGO points at the vertices of selected lines, polylines, points and superlines"
    private var refs: [EntityRef] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { refs = ctx.pickFirst; return askDescription() }
        return .prompt(Prompt(message: "Select lines, polylines, points or superlines", kind: .selection))
    }

    private func askDescription() -> CommandStep { .prompt(Prompt(message: "Enter a point description", kind: .text, defaultValue: CreatePointCommand.lastDescription)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return askDescription()
        case .text(let s): return create(s.isEmpty ? CreatePointCommand.lastDescription : s, ctx)
        case .enter: return refs.isEmpty ? .done : create(CreatePointCommand.lastDescription, ctx)
        default: return .done
        }
    }

    private func create(_ description: String, _ ctx: CommandContext) -> CommandStep {
        CreatePointCommand.lastDescription = description
        var locations: [Point3D] = []
        for r in refs {
            switch r {
            case .drawing(let id):
                guard let e = ctx.project.entity(id: id) else { continue }
                if case .point(let q) = e.geometry { locations.append(Point3D(x: q.x, y: q.y, z: e.elevation)) }
                else { for q in e.polylinePoints(chordTolerance: 0.05) { locations.append(Point3D(x: q.x, y: q.y, z: ctx.document.elevation(at: q)?.0 ?? e.elevation)) } }
            case .featureLine(let sid, let lid):
                if let fl = ctx.project.site(id: sid)?.featureLine(id: lid) { locations += fl.points }
            case .pipeRun(let nid, let rid):
                if let run = ctx.project.pipeNetwork(id: nid)?.run(id: rid) { locations += run.points }
            default: break
            }
        }
        guard !locations.isEmpty else { ctx.error("Nothing with vertices selected."); return .done }
        var first = 0, count = 0
        ctx.edit { p in
            first = p.nextPointNumber
            let pts = locations.enumerated().map { CogoPoint(number: first + $0.offset, location: $0.element, rawDescription: description) }
            count = p.addPoints(pts)
            p.applyDescriptionKeys(to: Set(pts.map(\.id)))
        }
        ctx.viewState.showPoints = true
        ctx.log("Created \(count) points (\(first)–\(first + count - 1)) with description \(description).")
        return .done
    }
}

/// Applies the description keys to all points (or the selection).
final class ApplyDescriptionKeysCommand: CadCommand {
    static let names = ["APPLYDESCKEYS", "DESCKEYS", "APPLYDESCRIPTIONKEYS"]
    static let title = "Apply Description Keys"
    static let help = "Matches points' raw descriptions against the description keys to set layer, full description and point group"
    func begin(_ ctx: CommandContext) -> CommandStep {
        let ids = Set(ctx.pickFirst.compactMap { r -> UUID? in if case .cogoPoint(let id) = r { return id } else { return nil } })
        var n = 0
        ctx.edit { p in n = p.applyDescriptionKeys(to: ids.isEmpty ? nil : ids) }
        ctx.log("Description keys applied: \(n) point(s) matched\(ids.isEmpty ? "" : " of \(ids.count) selected").")
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class DescriptionKeysCommand: CadCommand {
    static let names = ["DESCRIPTIONKEYS", "FEATURECODES", "DESCKEYEDITOR"]
    static let title = "Description Keys"
    static let help = "Opens the description key (feature code) editor"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.descriptionKeys); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Creates a surface from the selection (points, superlines, entities) or opens the dialog.
final class CreateSurfaceCommand: CadCommand {
    static let names = ["CREATESURFACE", "AECCCREATESURFACE", "SURFACEFROMSELECTION"]
    static let title = "Create Surface"
    static let help = "Opens Create Surface with the selected points, superlines (breaklines) and drawing objects as its definition"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.createSurface); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
