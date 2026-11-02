import Foundation
import CivilCore

// Drawing commands from the Home ▸ Draw panel: LINE, PLINE, CIRCLE, ARC,
// RECTANG, POLYGON, POINT, TEXT, XLINE, RAY, DIVIDE, MEASURE, and Civil 3D's
// AeccCreatePointManual. Prompts follow the AutoCAD command reference.

final class LineCommand: CadCommand {
    static let names = ["LINE", "L"]
    static let title = "Line"
    static let help = "Creates straight line segments"
    private var points: [Point2D] = []
    private var created: [UUID] = []

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify first point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p):
            if let last = points.last {
                add(last, p, ctx)
            }
            points.append(p)
        case .enter:
            if points.isEmpty, let lp = ctx.engine.lastPoint { points.append(lp); return next() }  // continue from the last point
            return .done
        case .keyword("C"):
            if points.count >= 3, let f = points.first, let l = points.last { add(l, f, ctx) }
            return .done
        case .keyword("U"):
            if !points.isEmpty { points.removeLast() }
            if let id = created.popLast() { ctx.edit { $0.entities.removeAll { $0.id == id } } }
            if points.isEmpty { return begin(ctx) }
        default: break
        }
        return next()
    }

    private func add(_ a: Point2D, _ b: Point2D, _ ctx: CommandContext) {
        guard a.distance(to: b) > 1e-9 else { return }
        var id: UUID? = nil
        ctx.edit { id = $0.addEntity(.line(start: a, end: b)).id }
        if let id { created.append(id); ctx.engine.noteCreated(id) }
    }

    private func next() -> CommandStep {
        var opts = [PromptOption("U", "Undo")]
        if points.count >= 2 { opts.insert(PromptOption("C", "Close"), at: 0) }
        return .prompt(Prompt(message: "Specify next point", kind: .point(base: points.last), options: opts))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let l = points.last else { return [] }
        return [.rubber(l, c), .label(String(format: "%.3f  %@", l.distance(to: c), Bearing.quadrantBearing(from: l, to: c)), c)]
    }
}

final class PolylineCommand: CadCommand {
    static let names = ["PLINE", "PL", "POLYLINE"]
    static let title = "Polyline"
    static let help = "Creates a 2D polyline"
    private var vertices: [PolylineVertex] = []
    private var arcMode = false
    private var entityID: UUID?
    private var lastDirection: Vector2D?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify start point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p):
            if let last = vertices.last {
                guard last.point.distance(to: p) > 1e-9 else { return next() }
                if arcMode {
                    let bulge = tangentBulge(from: last.point, to: p)
                    vertices[vertices.count - 1].bulge = bulge
                    lastDirection = CurveSegment.segment(from: last.point, to: p, bulge: bulge).tangent(at: 1)
                } else {
                    lastDirection = (p - last.point).normalized
                }
            }
            vertices.append(PolylineVertex(p))
            commit(ctx, closed: false)
        case .enter:
            if vertices.count < 2 { ctx.edit { p in if let id = self.entityID { p.entities.removeAll { $0.id == id } } } }
            return .done
        case .keyword("C"):
            if vertices.count >= 3 {
                if arcMode, let last = vertices.last, let f = vertices.first { vertices[vertices.count - 1].bulge = tangentBulge(from: last.point, to: f.point) }
                commit(ctx, closed: true)
            }
            return .done
        case .keyword("A"): arcMode = true
        case .keyword("L"): arcMode = false
        case .keyword("U"):
            if vertices.count > 1 { vertices.removeLast(); vertices[vertices.count - 1].bulge = 0; commit(ctx, closed: false) }
        default: break
        }
        return next()
    }

    /// Bulge of an arc leaving `a` tangent to the previous direction and ending at `b`.
    private func tangentBulge(from a: Point2D, to b: Point2D) -> Double {
        let chord = (b - a)
        guard let d = lastDirection, chord.length > 1e-9 else { return 0 }
        let cross = d.cross(chord.normalized), dot = d.dot(chord.normalized)
        let phi = atan2(abs(cross), dot)   // angle between tangent and chord
        guard phi > 1e-6, phi < .pi - 1e-6 else { return 0 }
        let sweep = 2 * phi
        return tan(sweep / 4) * (cross > 0 ? 1 : -1)
    }

    private func commit(_ ctx: CommandContext, closed: Bool) {
        let v = vertices
        guard v.count >= 2 else { return }
        ctx.edit { p in
            if let id = self.entityID, let i = p.entityIndex(id) { p.entities[i].geometry = .polyline(vertices: v, closed: closed) }
            else { let e = p.addEntity(.polyline(vertices: v, closed: closed)); self.entityID = e.id; ctx.engine.noteCreated(e.id) }
        }
    }

    private func next() -> CommandStep {
        if arcMode {
            return .prompt(Prompt(message: "Specify endpoint of arc", kind: .point(base: vertices.last?.point), options: [PromptOption("L", "Line"), PromptOption("C", "CLose"), PromptOption("U", "Undo")]))
        }
        var opts = [PromptOption("A", "Arc"), PromptOption("U", "Undo")]
        if vertices.count >= 2 { opts.insert(PromptOption("C", "Close"), at: 1) }
        return .prompt(Prompt(message: "Specify next point", kind: .point(base: vertices.last?.point), options: opts))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let l = vertices.last else { return [] }
        if arcMode {
            let b = tangentBulge(from: l.point, to: c)
            let e = DrawingEntity(geometry: .polyline(vertices: [PolylineVertex(l.point, bulge: b), PolylineVertex(c)], closed: false))
            return [.entity(e), .label(String(format: "%.3f", l.point.distance(to: c)), c)]
        }
        return [.rubber(l.point, c), .label(String(format: "%.3f  %@", l.point.distance(to: c), Bearing.quadrantBearing(from: l.point, to: c)), c)]
    }

    func cancelled(_ ctx: CommandContext) {
        if vertices.count < 2, let id = entityID { ctx.edit { $0.entities.removeAll { $0.id == id } } }
    }
}

final class CircleCommand: CadCommand {
    static let names = ["CIRCLE", "C"]
    static let title = "Circle"
    static let help = "Creates a circle using a center point and a radius"
    private enum Mode { case centerRadius, centerDiameter, threePoint, twoPoint, ttr }
    private var mode = Mode.centerRadius
    private var pts: [Point2D] = []
    private var picks: [(EntityRef, Point2D)] = []
    static var lastRadius = 10.0

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify center point for circle", kind: .point(base: nil), options: [PromptOption("3P", "3P"), PromptOption("2P", "2P"), PromptOption("T", "Ttr (tan tan radius)")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (mode, input) {
        case (_, .keyword("3P")): mode = .threePoint; return .prompt(Prompt(message: "Specify first point on circle", kind: .point(base: nil)))
        case (_, .keyword("2P")): mode = .twoPoint; return .prompt(Prompt(message: "Specify first end point of circle's diameter", kind: .point(base: nil)))
        case (_, .keyword("T")): mode = .ttr; return .prompt(Prompt(message: "Specify point on object for first tangent of circle", kind: .pick))
        case (.centerRadius, .keyword("D")): mode = .centerDiameter; return .prompt(Prompt(message: "Specify diameter of circle", kind: .distance(base: pts.first), defaultValue: ctx.fmt(CircleCommand.lastRadius * 2)))
        case (.centerRadius, .point(let p)) where pts.isEmpty, (.centerDiameter, .point(let p)) where pts.isEmpty:
            pts.append(p)
            return .prompt(Prompt(message: "Specify radius of circle", kind: .distance(base: p), options: [PromptOption("D", "Diameter")], defaultValue: ctx.fmt(CircleCommand.lastRadius)))
        case (.centerRadius, .number(let r)) where !pts.isEmpty: return create(pts[0], r, ctx)
        case (.centerRadius, .point(let p)) where !pts.isEmpty: return create(pts[0], pts[0].distance(to: p), ctx)
        case (.centerRadius, .enter) where !pts.isEmpty: return create(pts[0], CircleCommand.lastRadius, ctx)
        case (.centerDiameter, .number(let d)) where !pts.isEmpty: return create(pts[0], d / 2, ctx)
        case (.centerDiameter, .point(let p)) where !pts.isEmpty: return create(pts[0], pts[0].distance(to: p) / 2, ctx)
        case (.centerDiameter, .enter) where !pts.isEmpty: return create(pts[0], CircleCommand.lastRadius, ctx)
        case (_, .enter): return .done
        case (.threePoint, .point(let p)):
            pts.append(p)
            if pts.count == 1 { return .prompt(Prompt(message: "Specify second point on circle", kind: .point(base: p))) }
            if pts.count == 2 { return .prompt(Prompt(message: "Specify third point on circle", kind: .point(base: p))) }
            guard let (c, r) = CadGeometry.circleThroughPoints(pts[0], pts[1], pts[2]) else { ctx.error("Points are collinear."); pts.removeLast(); return .prompt(Prompt(message: "Specify third point on circle", kind: .point(base: pts[1]))) }
            return create(c, r, ctx)
        case (.twoPoint, .point(let p)):
            pts.append(p)
            if pts.count == 1 { return .prompt(Prompt(message: "Specify second end point of circle's diameter", kind: .point(base: p))) }
            return create(pts[0].interpolated(to: pts[1], t: 0.5), pts[0].distance(to: pts[1]) / 2, ctx)
        case (.ttr, .pick(let ref, let p)):
            picks.append((ref, p))
            if picks.count == 1 { return .prompt(Prompt(message: "Specify point on object for second tangent of circle", kind: .pick)) }
            return .prompt(Prompt(message: "Specify radius of circle", kind: .real, defaultValue: ctx.fmt(CircleCommand.lastRadius)))
        case (.ttr, .number), (.ttr, .enter):
            let r: Double = { if case .number(let v) = input { return v } else { return CircleCommand.lastRadius } }()
            guard picks.count == 2, let e1 = CommandSupport.ghost(picks[0].0, ctx.document), let e2 = CommandSupport.ghost(picks[1].0, ctx.document) else { return .done }
            guard let c = CadGeometry.tangentCircle(e1, e2, radius: r, near: picks[0].1, picks[1].1) else { ctx.error("Circle does not exist."); return .done }
            return create(c, r, ctx)
        default: break
        }
        return .done
    }

    private func create(_ c: Point2D, _ r: Double, _ ctx: CommandContext) -> CommandStep {
        guard r > 1e-9 else { ctx.error("Value must be positive and nonzero."); return .done }
        CircleCommand.lastRadius = r
        ctx.edit { p in ctx.engine.noteCreated(p.addEntity(.circle(center: c, radius: r)).id) }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        switch mode {
        case .centerRadius where pts.count == 1: return [.entity(DrawingEntity(geometry: .circle(center: pts[0], radius: pts[0].distance(to: c)))), .rubber(pts[0], c), .label(String(format: "R %.3f", pts[0].distance(to: c)), c)]
        case .centerDiameter where pts.count == 1: return [.entity(DrawingEntity(geometry: .circle(center: pts[0], radius: pts[0].distance(to: c) / 2))), .rubber(pts[0], c)]
        case .twoPoint where pts.count == 1: return [.entity(DrawingEntity(geometry: .circle(center: pts[0].interpolated(to: c, t: 0.5), radius: pts[0].distance(to: c) / 2)))]
        case .threePoint where pts.count == 2:
            if let (cc, r) = CadGeometry.circleThroughPoints(pts[0], pts[1], c) { return [.entity(DrawingEntity(geometry: .circle(center: cc, radius: r)))] }
            return []
        default: return []
        }
    }
}

final class ArcCommand: CadCommand {
    static let names = ["ARC", "A"]
    static let title = "Arc"
    static let help = "Creates an arc using three points, or start/centre/end"
    private enum Mode { case threePoint, centerStartEnd, startEnd }
    private var mode = Mode.threePoint
    private var pts: [Point2D] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify start point of arc", kind: .point(base: nil), options: [PromptOption("C", "Center")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (mode, input) {
        case (.threePoint, .keyword("C")) where pts.isEmpty:
            mode = .centerStartEnd
            return .prompt(Prompt(message: "Specify center point of arc", kind: .point(base: nil)))
        case (.threePoint, .keyword("C")) where pts.count == 1:
            mode = .centerStartEnd
            // Start given first: reorder so pts = [center, start].
            return .prompt(Prompt(message: "Specify center point of arc", kind: .point(base: pts[0])))
        case (.threePoint, .keyword("E")) where pts.count == 1:
            mode = .startEnd
            return .prompt(Prompt(message: "Specify end point of arc", kind: .point(base: pts[0])))
        case (.threePoint, .point(let p)):
            pts.append(p)
            if pts.count == 1 { return .prompt(Prompt(message: "Specify second point of arc", kind: .point(base: p), options: [PromptOption("C", "Center"), PromptOption("E", "End")])) }
            if pts.count == 2 { return .prompt(Prompt(message: "Specify end point of arc", kind: .point(base: p))) }
            guard let g = CadGeometry.arcThroughPoints(pts[0], pts[1], pts[2]) else { ctx.error("Points are collinear."); return .done }
            return create(g, ctx)
        case (.centerStartEnd, .point(let p)):
            if pts.count == 1 {
                // Start was specified before "Center": pts[0] is the start, p the centre.
                pts = [p, pts[0]]
                return .prompt(Prompt(message: "Specify end point of arc", kind: .point(base: p), options: [PromptOption("A", "Angle"), PromptOption("L", "chord Length")]))
            }
            pts.append(p)
            if pts.count == 1 { return .prompt(Prompt(message: "Specify start point of arc", kind: .point(base: p))) }
            if pts.count == 2 { return .prompt(Prompt(message: "Specify end point of arc", kind: .point(base: pts[0]), options: [PromptOption("A", "Angle"), PromptOption("L", "chord Length")])) }
            return create(CadGeometry.arc(start: pts[1], center: pts[0], end: pts[2]), ctx)
        case (.centerStartEnd, .keyword("A")) where pts.count == 2:
            return .prompt(Prompt(message: "Specify included angle (degrees, + counter-clockwise)", kind: .angle(base: pts[0])))
        case (.centerStartEnd, .number(let deg)) where pts.count == 2:
            let a0 = (pts[1] - pts[0]).angle
            let r = pts[0].distance(to: pts[1])
            let sweep = deg * .pi / 180
            let g = sweep >= 0 ? ArcGeometry(center: pts[0], radius: r, startAngle: a0, endAngle: a0 + sweep) : ArcGeometry(center: pts[0], radius: r, startAngle: a0 + sweep, endAngle: a0)
            return create(g, ctx)
        case (.startEnd, .point(let p)):
            pts.append(p)
            if pts.count == 2 { return .prompt(Prompt(message: "Specify center point of arc", kind: .point(base: pts[0]), options: [PromptOption("R", "Radius")])) }
            // Centre given: radius from start; arc from start to end counter-clockwise.
            return create(CadGeometry.arc(start: pts[0], center: p, end: pts[1]), ctx)
        case (.startEnd, .keyword("R")):
            return .prompt(Prompt(message: "Specify radius of arc", kind: .distance(base: pts[0])))
        case (.startEnd, .number(let r)) where pts.count == 2:
            guard let g = CadGeometry.arc(start: pts[0], end: pts[1], radius: r) else { ctx.error("Radius too small for the chord."); return .done }
            return create(g, ctx)
        default: break
        }
        return .done
    }

    private func create(_ g: ArcGeometry, _ ctx: CommandContext) -> CommandStep {
        ctx.edit { p in ctx.engine.noteCreated(p.addEntity(.arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle)).id) }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        switch mode {
        case .threePoint where pts.count == 2:
            if let g = CadGeometry.arcThroughPoints(pts[0], pts[1], c) { return [.entity(DrawingEntity(geometry: .arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle)))] }
            return [.rubber(pts[1], c)]
        case .centerStartEnd where pts.count == 2:
            let g = CadGeometry.arc(start: pts[1], center: pts[0], end: c)
            return [.entity(DrawingEntity(geometry: .arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle))), .rubber(pts[0], c)]
        case .startEnd where pts.count == 2:
            let g = CadGeometry.arc(start: pts[0], center: c, end: pts[1])
            return [.entity(DrawingEntity(geometry: .arc(center: g.center, radius: g.radius, startAngle: g.startAngle, endAngle: g.endAngle)))]
        default:
            if let l = pts.last { return [.rubber(l, c)] }
            return []
        }
    }
}

final class RectangCommand: CadCommand {
    static let names = ["RECTANG", "REC", "RECTANGLE"]
    static let title = "Rectangle"
    static let help = "Creates a rectangular polyline"
    private var first: Point2D?
    private var dims: (Double, Double)? = nil
    private var awaitingLength = false
    private var fillet = 0.0

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify first corner point", kind: .point(base: nil), options: [PromptOption("F", "Fillet")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("F"): return .prompt(Prompt(message: "Specify fillet radius for rectangles", kind: .real, defaultValue: ctx.fmt(fillet)))
        case .number(let v) where first == nil: fillet = max(0, v); return begin(ctx)
        case .point(let p) where first == nil:
            first = p
            return .prompt(Prompt(message: "Specify other corner point", kind: .point(base: p), options: [PromptOption("D", "Dimensions")]))
        case .keyword("D"): awaitingLength = true; return .prompt(Prompt(message: "Specify length for rectangles", kind: .real, defaultValue: "10"))
        case .number(let v) where awaitingLength:
            awaitingLength = false; dims = (v, 0)
            return .prompt(Prompt(message: "Specify width for rectangles", kind: .real, defaultValue: "10"))
        case .number(let v) where dims != nil:
            dims!.1 = v
            return .prompt(Prompt(message: "Specify other corner point (direction only)", kind: .point(base: first)))
        case .point(let p):
            guard let f = first else { return .done }
            var other = p
            if let d = dims { other = Point2D(x: f.x + (p.x >= f.x ? d.0 : -d.0), y: f.y + (p.y >= f.y ? d.1 : -d.1)) }
            guard abs(other.x - f.x) > 1e-9, abs(other.y - f.y) > 1e-9 else { ctx.error("Degenerate rectangle."); return .done }
            var e = DrawingEntity(geometry: .polyline(vertices: RectangCommand.corners(f, other).map { PolylineVertex($0) }, closed: true))
            if fillet > 0, let r = try? EntityEditing.filletPolyline(e, radius: fillet) { e = r }
            let geom = e.geometry
            ctx.edit { p in ctx.engine.noteCreated(p.addEntity(geom).id) }
            return .done
        default: return .done
        }
    }

    static func corners(_ a: Point2D, _ b: Point2D) -> [Point2D] {
        [a, Point2D(x: b.x, y: a.y), b, Point2D(x: a.x, y: b.y)]
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let f = first, dims == nil else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: RectangCommand.corners(f, c).map { PolylineVertex($0) }, closed: true))), .label(String(format: "%.3f × %.3f", abs(c.x - f.x), abs(c.y - f.y)), c)]
    }
}

final class PolygonCommand: CadCommand {
    static let names = ["POLYGON", "POL"]
    static let title = "Polygon"
    static let help = "Creates an equilateral closed polyline"
    private var sides = 4
    private var center: Point2D?
    private var inscribed = true
    private var edge: Point2D?
    private var stage = 0

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter number of sides", kind: .integer, defaultValue: "4")) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (0, .enter):
            stage = 1
            return .prompt(Prompt(message: "Specify center of polygon", kind: .point(base: nil), options: [PromptOption("E", "Edge")]))
        case (0, .number(let n)):
            sides = max(3, min(1024, Int(n))); stage = 1
            return .prompt(Prompt(message: "Specify center of polygon", kind: .point(base: nil), options: [PromptOption("E", "Edge")]))
        case (1, .keyword("E")): stage = 3; return .prompt(Prompt(message: "Specify first endpoint of edge", kind: .point(base: nil)))
        case (1, .point(let p)):
            center = p; stage = 2
            return .prompt(Prompt(message: "Enter an option", kind: .keyword, options: [PromptOption("I", "Inscribed in circle"), PromptOption("C", "Circumscribed about circle")], defaultValue: "I"))
        case (2, .keyword("I")), (2, .enter): inscribed = true; stage = 4; return .prompt(Prompt(message: "Specify radius of circle", kind: .distance(base: center)))
        case (2, .keyword("C")): inscribed = false; stage = 4; return .prompt(Prompt(message: "Specify radius of circle", kind: .distance(base: center)))
        case (4, .number(let r)): return create(radius: r, toward: nil, ctx)
        case (4, .point(let p)): return create(radius: center!.distance(to: p), toward: p, ctx)
        case (3, .point(let p)):
            if edge == nil { edge = p; return .prompt(Prompt(message: "Specify second endpoint of edge", kind: .point(base: p))) }
            return createFromEdge(edge!, p, ctx)
        default: break
        }
        return .done
    }

    private func vertices(radius: Double, toward: Point2D?) -> [Point2D] {
        guard let c = center else { return [] }
        let r = inscribed ? radius : radius / cos(.pi / Double(sides))
        let a0 = toward.map { ($0 - c).angle } ?? 0
        let start = inscribed ? a0 : a0 + .pi / Double(sides)
        return (0..<sides).map { i in let a = start + 2 * .pi * Double(i) / Double(sides); return Point2D(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
    }

    private func create(radius: Double, toward: Point2D?, _ ctx: CommandContext) -> CommandStep {
        guard radius > 1e-9 else { return .done }
        let v = vertices(radius: radius, toward: toward)
        ctx.edit { p in ctx.engine.noteCreated(p.addEntity(.polyline(vertices: v.map { PolylineVertex($0) }, closed: true)).id) }
        return .done
    }

    private func createFromEdge(_ a: Point2D, _ b: Point2D, _ ctx: CommandContext) -> CommandStep {
        let n = Double(sides)
        let side = a.distance(to: b)
        guard side > 1e-9 else { return .done }
        let r = side / (2 * sin(.pi / n))
        let mid = a.interpolated(to: b, t: 0.5)
        let apothem = r * cos(.pi / n)
        center = mid + (b - a).normalized.leftNormal * apothem
        inscribed = true
        let v = vertices(radius: r, toward: a)
        ctx.edit { p in ctx.engine.noteCreated(p.addEntity(.polyline(vertices: v.map { PolylineVertex($0) }, closed: true)).id) }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, stage == 4, let ce = center else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: vertices(radius: ce.distance(to: c), toward: c).map { PolylineVertex($0) }, closed: true))), .rubber(ce, c)]
    }
}

final class PointCommand: CadCommand {
    static let names = ["POINT", "PO", "MULTIPLEPOINTS"]
    static let title = "Point"
    static let help = "Creates point objects (Return ends)"

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify a point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        ctx.edit { pr in ctx.engine.noteCreated(pr.addEntity(.point(p)).id) }
        return begin(ctx)
    }
}

final class TextCommand: CadCommand {
    static let names = ["TEXT", "DT", "DTEXT", "MTEXT", "T", "MT"]
    static let title = "Single Line Text"
    static let help = "Creates a single-line text object"
    private var insertion: Point2D?
    private var height = 2.5
    private var rotation = 0.0
    private var stage = 0
    static var lastHeight = 2.5

    func begin(_ ctx: CommandContext) -> CommandStep {
        height = TextCommand.lastHeight
        return .prompt(Prompt(message: "Specify start point of text", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (0, .point(let p)):
            insertion = p; stage = 1
            return .prompt(Prompt(message: "Specify height", kind: .distance(base: p), defaultValue: ctx.fmt(height)))
        case (1, .number(let h)): height = max(h, 1e-6); TextCommand.lastHeight = height; stage = 2
        case (1, .point(let p)): height = max(insertion!.distance(to: p), 1e-6); TextCommand.lastHeight = height; stage = 2
        case (1, .enter): stage = 2
        case (2, .number(let deg)): rotation = deg * .pi / 180; stage = 3
        case (2, .point(let p)): rotation = (p - insertion!).angle; stage = 3
        case (2, .enter): stage = 3
        case (3, .text(let s)):
            guard let ins = insertion, !s.isEmpty else { return .done }
            let h = height, r = rotation
            ctx.edit { p in ctx.engine.noteCreated(p.addEntity(.text(insertion: ins, height: h, rotation: r, value: s)).id) }
            // Next line below, as DTEXT does.
            insertion = ins + Vector2D(dx: -sin(r), dy: cos(r)) * (-1.6 * h)
            return .prompt(Prompt(message: "Enter text (Return to finish)", kind: .text))
        case (3, .enter), (3, .text):
            return .done
        default: break
        }
        if stage == 2 { return .prompt(Prompt(message: "Specify rotation angle of text (degrees)", kind: .angle(base: insertion), defaultValue: "0")) }
        if stage == 3 { return .prompt(Prompt(message: "Enter text", kind: .text)) }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let i = insertion, stage < 3 else { return [] }
        return [.rubber(i, c)]
    }
}

final class XlineCommand: CadCommand {
    static let names = ["XLINE", "XL"]
    static let title = "Construction Line"
    static let help = "Creates a line of infinite length"
    private var base: Point2D?
    private var mode: String? = nil

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify a point", kind: .point(base: nil), options: [PromptOption("H", "Hor"), PromptOption("V", "Ver"), PromptOption("A", "Ang")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword(let k): mode = k; if k == "A" { return .prompt(Prompt(message: "Enter angle of xline (degrees)", kind: .real, defaultValue: "0")) }; return .prompt(Prompt(message: "Specify through point", kind: .point(base: nil)))
        case .number(let deg): mode = "A\(deg)"; return .prompt(Prompt(message: "Specify through point", kind: .point(base: nil)))
        case .point(let p):
            if let m = mode {
                let d: Vector2D
                if m == "H" { d = Vector2D(dx: 1, dy: 0) } else if m == "V" { d = Vector2D(dx: 0, dy: 1) } else { let a = (Double(m.dropFirst()) ?? 0) * .pi / 180; d = Vector2D(dx: cos(a), dy: sin(a)) }
                ctx.edit { pr in ctx.engine.noteCreated(pr.addEntity(.xline(point: p, direction: d)).id) }
                return .prompt(Prompt(message: "Specify through point", kind: .point(base: nil)))
            }
            if let b = base {
                guard b.distance(to: p) > 1e-9 else { return .done }
                ctx.edit { pr in ctx.engine.noteCreated(pr.addEntity(.xline(point: b, direction: (p - b).normalized)).id) }
                return .prompt(Prompt(message: "Specify through point", kind: .point(base: b)))
            }
            base = p
            return .prompt(Prompt(message: "Specify through point", kind: .point(base: p)))
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base, mode == nil, b.distance(to: c) > 1e-9 else { return [] }
        return [.entity(DrawingEntity(geometry: .xline(point: b, direction: (c - b).normalized)))]
    }
}

final class RayCommand: CadCommand {
    static let names = ["RAY"]
    static let title = "Ray"
    static let help = "Creates a line that starts at a point and continues to infinity"
    private var base: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify start point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        if let b = base {
            guard b.distance(to: p) > 1e-9 else { return .done }
            ctx.edit { pr in ctx.engine.noteCreated(pr.addEntity(.ray(start: b, direction: (p - b).normalized)).id) }
        } else { base = p }
        return .prompt(Prompt(message: "Specify through point", kind: .point(base: base)))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base, b.distance(to: c) > 1e-9 else { return [] }
        return [.entity(DrawingEntity(geometry: .ray(start: b, direction: (c - b).normalized)))]
    }
}

final class DivideCommand: CadCommand {
    static let names = ["DIVIDE", "DIV"]
    static let title = "Divide"
    static let help = "Creates evenly spaced point objects along an object"
    private var target: DrawingEntity?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select object to divide", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let e = CommandSupport.ghost(ref, ctx.document), !e.segments.isEmpty else { ctx.error("Cannot divide that object."); return begin(ctx) }
            target = e
            return .prompt(Prompt(message: "Enter the number of segments", kind: .integer, options: [PromptOption("P", "cogo Points")]))
        case .number(let n):
            guard let e = target else { return .done }
            let pts = EntityEditing.dividePoints(e, count: Int(n))
            ctx.edit { p in for q in pts { p.addEntity(.point(q)) } }
            ctx.log("Created \(pts.count) points.")
            return .done
        case .keyword("P"):
            return .prompt(Prompt(message: "Enter the number of segments (COGO points)", kind: .integer))
        default: return .done
        }
    }
}

final class MeasureCommand: CadCommand {
    static let names = ["MEASURE", "ME"]
    static let title = "Measure"
    static let help = "Creates point objects at measured intervals along an object"
    private var target: DrawingEntity?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select object to measure", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let e = CommandSupport.ghost(ref, ctx.document), !e.segments.isEmpty else { ctx.error("Cannot measure that object."); return begin(ctx) }
            target = e
            return .prompt(Prompt(message: "Specify length of segment", kind: .distance(base: e.startPoint)))
        case .number(let d):
            guard let e = target else { return .done }
            let pts = EntityEditing.measurePoints(e, interval: d)
            ctx.edit { p in for q in pts { p.addEntity(.point(q)) } }
            ctx.log("Created \(pts.count) points.")
            return .done
        case .point(let p):
            guard let e = target, let s = e.startPoint else { return .done }
            return receive(.number(s.distance(to: p)), ctx)
        default: return .done
        }
    }
}

/// Civil 3D `AeccCreatePointManual`: COGO points with description and elevation.
final class CreatePointCommand: CadCommand {
    static let names = ["CREATEPOINT", "AECCCREATEPOINTMANUAL", "CREATEPOINTS", "CP"]
    static let title = "Create Points: Manual"
    static let help = "Creates a COGO point at a specified location with a description and elevation"
    private var location: Point2D?
    private var description = ""
    private var stage = 0
    static var lastDescription = "PT"

    func begin(_ ctx: CommandContext) -> CommandStep { stage = 0; return .prompt(Prompt(message: "Specify location for the new point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (0, .point(let p)):
            location = p; stage = 1
            return .prompt(Prompt(message: "Enter a point description", kind: .text, defaultValue: CreatePointCommand.lastDescription))
        case (1, .enter):
            description = CreatePointCommand.lastDescription
            stage = 2
            let z = location.flatMap { ctx.document.elevation(at: $0)?.0 }
            return .prompt(Prompt(message: "Specify a point elevation", kind: .real, defaultValue: z.map { ctx.fmt($0) } ?? "0"))
        case (1, .text(let s)):
            description = s.isEmpty ? CreatePointCommand.lastDescription : s
            CreatePointCommand.lastDescription = description
            stage = 2
            let z = location.flatMap { ctx.document.elevation(at: $0)?.0 }
            return .prompt(Prompt(message: "Specify a point elevation", kind: .real, defaultValue: z.map { ctx.fmt($0) } ?? "0"))
        case (2, .number(let z)): return create(z, ctx)
        case (2, .enter): return create(location.flatMap { ctx.document.elevation(at: $0)?.0 } ?? 0, ctx)
        default: return .done
        }
    }

    private func create(_ z: Double, _ ctx: CommandContext) -> CommandStep {
        guard let l = location else { return .done }
        let d = description
        var number = 0
        ctx.edit { p in
            number = p.nextPointNumber
            p.points.append(CogoPoint(number: number, location: Point3D(x: l.x, y: l.y, z: z), rawDescription: d))
        }
        ctx.log(String(format: "Created point %d  E %.3f N %.3f Z %.3f  %@", number, l.x, l.y, z, d))
        return begin(ctx)
    }
}

// MARK: - Civil 3D "from objects" conversions

final class FeatureLineFromObjectsCommand: CadCommand {
    static let names = ["SUPERLINEFROMOBJECTS", "FEATURELINEFROMOBJECTS", "AECCCREATEFEATURELINEFROMOBJECTS", "FLO", "SLO"]
    static let title = "Create Superlines from Objects"
    static let help = "Converts lines, arcs and polylines into superlines (elevations from the surface where one exists)"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { return convert(ctx.pickFirst, ctx) }
        return .prompt(Prompt(message: "Select lines, arcs or polylines", kind: .selection))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .selection(let refs) = input else { return .done }
        return convert(refs, ctx)
    }

    private func convert(_ refs: [EntityRef], _ ctx: CommandContext) -> CommandStep {
        let ents = ctx.drawingEntities(refs).filter { !$0.segments.isEmpty }
        guard !ents.isEmpty else { ctx.error("No lines, arcs or polylines selected."); return .done }
        let surface = ctx.project.surfaces.first.map { ctx.document.cache.query(for: $0) }
        var count = 0
        ctx.edit { p in
            let si = p.defaultSiteIndex()
            for e in ents {
                let pts = e.polylinePoints(chordTolerance: 0.05)
                var fl = FeatureLine(name: p.uniqueName("Superline", existing: p.sites[si].featureLines.map(\.name)), points: pts.map { Point3D(x: $0.x, y: $0.y, z: surface?.elevation(at: $0) ?? e.elevation) }, closed: e.isClosed)
                if fl.closed, fl.points.count > 1, fl.points.first!.plan.distance(to: fl.points.last!.plan) < 1e-9 { fl.points.removeLast() }
                p.sites[si].featureLines.append(fl)
                p.entities.removeAll { $0.id == e.id }
                count += 1
            }
        }
        ctx.viewState.showFeatureLines = true
        ctx.log("Created \(count) superline(s) in Site 1\(surface != nil ? " with elevations from \(ctx.project.surfaces[0].name)" : "").")
        return .done
    }
}

final class ParcelFromObjectsCommand: CadCommand {
    static let names = ["PARCELFROMOBJECTS", "AECCCREATEPARCELFROMOBJECTS", "PFO"]
    static let title = "Create Parcel from Objects"
    static let help = "Converts closed polylines into parcels"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.pickFirst.isEmpty { return convert(ctx.pickFirst, ctx) }
        return .prompt(Prompt(message: "Select closed polylines", kind: .selection))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .selection(let refs) = input else { return .done }
        return convert(refs, ctx)
    }

    private func convert(_ refs: [EntityRef], _ ctx: CommandContext) -> CommandStep {
        let ents = ctx.drawingEntities(refs).filter { $0.isClosed && $0.polylinePoints().count >= 3 }
        guard !ents.isEmpty else { ctx.error("Select closed polylines (or circles)."); return .done }
        var count = 0
        ctx.edit { p in
            let si = p.defaultSiteIndex()
            for e in ents {
                var pts = e.polylinePoints(chordTolerance: 0.05)
                if pts.count > 1, pts.first!.distance(to: pts.last!) < 1e-9 { pts.removeLast() }
                p.sites[si].parcels.append(Parcel(number: p.sites[si].nextParcelNumber, vertices: pts))
                p.entities.removeAll { $0.id == e.id }
                count += 1
            }
        }
        ctx.viewState.showParcels = true
        ctx.log("Created \(count) parcel(s).")
        return .done
    }
}

final class AlignmentFromObjectsCommand: CadCommand {
    static let names = ["ALIGNMENTFROMOBJECTS", "AECCCREATEALIGNMENTENTITIES", "AFO"]
    static let title = "Create Alignment from Objects"
    static let help = "Converts a polyline (lines and tangent arcs) into an alignment"
    private var entity: DrawingEntity?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let e = ctx.drawingEntities(ctx.pickFirst).first { entity = e; return .prompt(Prompt(message: "Enter alignment name", kind: .text, defaultValue: "Alignment")) }
        return .prompt(Prompt(message: "Select the first line/arc or polyline", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let e = ctx.entity(ref), !e.segments.isEmpty, !e.isClosed else { ctx.error("Select an open line, arc or polyline."); return begin(ctx) }
            entity = e
            return .prompt(Prompt(message: "Enter alignment name", kind: .text, defaultValue: "Alignment"))
        case .text, .enter:
            var alignmentName = "Alignment"
            if case .text(let n) = input, !n.isEmpty { alignmentName = n }
            return convert(alignmentName, ctx)
        default: return .done
        }
    }

    private func convert(_ name: String, _ ctx: CommandContext) -> CommandStep {
        guard let e = entity else { return .done }
        // Solved entities straight from the segments (arcs keep their tangency).
        var ents: [AlignmentEntity] = []
        var pis: [AlignmentPI] = []
        let segs = e.segments
        for (i, s) in segs.enumerated() {
            switch s {
            case .line(let a, let b):
                ents.append(.line(start: a, end: b))
                if i == 0 { pis.append(AlignmentPI(location: a)) }
                if i == segs.count - 1 { pis.append(AlignmentPI(location: b)) } else if case .line = segs[i + 1] { pis.append(AlignmentPI(location: b)) }
            case .arc(let g, let rev):
                let start = s.start, end = s.end
                // PI at the intersection of the tangents.
                let t0 = s.tangent(at: 0), t1 = s.tangent(at: 1)
                let pi = CadGeometry.lineLineIntersection(start, start + t0, end, end + t1 * -1)?.point ?? start.interpolated(to: end, t: 0.5)
                ents.append(.arc(start: start, end: end, center: g.center, radius: g.radius, clockwise: rev, pi: pi))
                if i == 0 { pis.append(AlignmentPI(location: start)) }
                pis.append(AlignmentPI(location: pi, radius: g.radius))
                if i == segs.count - 1 { pis.append(AlignmentPI(location: end)) }
            }
        }
        let p = ctx.project
        var a = Alignment(name: p.uniqueName(name, existing: p.alignments.map(\.name)), pis: pis, defaultCurveRadius: p.linearUnit.isMetric ? 200 : 500, majorStationInterval: p.linearUnit.defaultMajorStationInterval, minorStationInterval: p.linearUnit.defaultMinorStationInterval)
        a.importedEntities = ents
        let id = a.id
        ctx.edit { pr in pr.alignments.append(a); pr.entities.removeAll { $0.id == e.id } }
        ctx.viewState.selectedRefs = [.alignment(id)]
        ctx.log(String(format: "Created alignment %@ with %d entities, length %.3f.", a.name, ents.count, AlignmentGeometry(entities: ents, startingStation: 0).length))
        return .done
    }
}
