import Foundation
import CivilCore

// Draw order and object isolation (AutoCAD's DRAWORDER, HIDEOBJECTS,
// ISOLATEOBJECTS, UNISOLATEOBJECTS) and the quick profile
// (Civil 3D's CreateQuickProfile).

/// DRAWORDER: Above objects / Under objects / Front / Back.
final class DrawOrderCommand: SelectionCommandBase, CadCommand {
    static let names = ["DRAWORDER", "DR"]
    static let title = "Draw Order"
    static let help = "Changes the draw order of objects: Front, Back, Above or Under a reference object (PDF sheets, point clouds and references order among the underlays)"
    private enum Stage { case select, option, reference }
    private var stage = Stage.select
    private var move: String = "B"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { stage = .select; return step }
        return optionPrompt()
    }

    private func optionPrompt() -> CommandStep {
        stage = .option
        return .prompt(Prompt(message: "Enter object ordering option", kind: .keyword, options: [PromptOption("A", "Above objects"), PromptOption("U", "Under objects"), PromptOption("F", "Front"), PromptOption("B", "Back")], defaultValue: "Back"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .selection(let r)): refs = r; return optionPrompt()
        case (.option, .keyword("F")): ctx.document.commands.drawOrder(refs, .front); return .done
        case (.option, .keyword("B")), (.option, .enter): ctx.document.commands.drawOrder(refs, .back); return .done
        case (.option, .keyword("A")), (.option, .keyword("U")):
            move = (input.keyword ?? "A"); stage = .reference
            return .prompt(Prompt(message: "Select reference object", kind: .pick))
        case (.reference, .pick(let r, _)):
            ctx.document.commands.drawOrder(refs, move == "A" ? .above(r) : .under(r)); return .done
        case (_, .enter): return .done
        default: return .done
        }
    }
}

private extension CommandInput {
    var keyword: String? { if case .keyword(let k) = self { return k } else { return nil } }
}

/// Ribbon shortcuts that skip the option prompt.
final class BringToFrontCommand: SelectionCommandBase, CadCommand {
    static let names = ["BRINGTOFRONT", "DRAWORDERFRONT"]
    static let title = "Bring to Front"
    static let help = "Moves objects to the front of the draw order"
    func begin(_ ctx: CommandContext) -> CommandStep { if let s = selectFirst(ctx) { return s }; ctx.document.commands.drawOrder(refs, .front); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { if case .selection(let r) = input { ctx.document.commands.drawOrder(r, .front) }; return .done }
}

final class SendToBackCommand: SelectionCommandBase, CadCommand {
    static let names = ["SENDTOBACK", "DRAWORDERBACK"]
    static let title = "Send to Back"
    static let help = "Moves objects to the back of the draw order"
    func begin(_ ctx: CommandContext) -> CommandStep { if let s = selectFirst(ctx) { return s }; ctx.document.commands.drawOrder(refs, .back); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { if case .selection(let r) = input { ctx.document.commands.drawOrder(r, .back) }; return .done }
}

/// HIDEOBJECTS: the selected objects are hidden until End Object Isolation.
final class HideObjectsCommand: SelectionCommandBase, CadCommand {
    static let names = ["HIDEOBJECTS"]
    static let title = "Hide Objects"
    static let help = "Hides the selected objects for this session (UNISOLATEOBJECTS shows them again)"
    func begin(_ ctx: CommandContext) -> CommandStep { if let s = selectFirst(ctx, message: "Select objects to hide") { return s }; ctx.document.commands.hideObjects(refs); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { if case .selection(let r) = input { ctx.document.commands.hideObjects(r) }; return .done }
}

/// ISOLATEOBJECTS: everything but the selected objects is hidden.
final class IsolateObjectsCommand: SelectionCommandBase, CadCommand {
    static let names = ["ISOLATEOBJECTS"]
    static let title = "Isolate Objects"
    static let help = "Hides every object except the selected ones for this session"
    func begin(_ ctx: CommandContext) -> CommandStep { if let s = selectFirst(ctx, message: "Select objects to isolate") { return s }; ctx.document.commands.isolateObjects(refs); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { if case .selection(let r) = input { ctx.document.commands.isolateObjects(r) }; return .done }
}

/// UNISOLATEOBJECTS: every hidden object is shown again.
final class UnisolateObjectsCommand: CadCommand {
    static let names = ["UNISOLATEOBJECTS", "UNHIDEOBJECTS", "UNHIDEALL"]
    static let title = "End Object Isolation"
    static let help = "Shows the objects hidden by HIDEOBJECTS and ISOLATEOBJECTS"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.endIsolation(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// CREATEQUICKPROFILE: a profile of every surface and the point clouds along a
/// drawn line, or along a picked line, polyline or superline.
final class QuickProfileCommand: CadCommand {
    static let names = ["CREATEQUICKPROFILE", "QUICKPROFILE", "QP"]
    static let title = "Quick Profile"
    static let help = "Samples every surface and the point clouds along a drawn line (or a selected line, polyline or superline) into the profile view; Thickness sets the point cloud slab"
    private enum Stage { case first, next, pick, thickness }
    private var stage = Stage.first
    private var pts: [Point2D] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        // Noun-verb: a selected line, polyline or superline is the path.
        if let path = ctx.pickFirst.lazy.compactMap({ QuickProfileCommand.path(of: $0, ctx) }).first {
            ctx.viewState.selectedRefs = []
            ctx.document.commands.createQuickProfile(path)
            return .done
        }
        guard !ctx.project.surfaces.isEmpty || !ctx.project.pointClouds.isEmpty else { ctx.error("No surfaces or point clouds to profile."); return .done }
        return firstPrompt()
    }

    private func firstPrompt() -> CommandStep {
        stage = .first; pts = []
        return .prompt(Prompt(message: "Specify first point of the profile line", kind: .point(base: nil), options: [PromptOption("S", "Select object"), PromptOption("T", "Thickness")]))
    }

    static func path(of ref: EntityRef, _ ctx: CommandContext) -> PolylinePath? {
        switch ref {
        case .drawing(let id):
            guard let e = ctx.project.entity(id: id) else { return nil }
            // Every curve segment, arcs sampled every ~2°.
            var pts: [Point2D] = []
            for seg in e.segments {
                let n: Int
                switch seg {
                case .line: n = 1
                case .arc(let g, _): n = max(4, Int(abs(g.endAngle - g.startAngle) / (2 * .pi) * 180))
                }
                if pts.isEmpty { pts.append(seg.start) }
                for i in 1...n { pts.append(seg.point(at: Double(i) / Double(n))) }
            }
            return pts.count >= 2 ? PolylinePath(pts) : nil
        case .featureLine(let sid, let lid):
            guard let site = ctx.project.sites.first(where: { $0.id == sid }), let fl = site.featureLines.first(where: { $0.id == lid }) else { return nil }
            var pts = fl.points.map(\.plan)
            if fl.closed, let f = pts.first { pts.append(f) }
            return pts.count >= 2 ? PolylinePath(pts) : nil
        case .alignment(let id):
            guard let g = ctx.document.geometry(for: id), g.length > 0 else { return nil }
            let n = max(2, Int(g.length / max(g.length / 400, 0.5)))
            let pts = (0...n).compactMap { g.point(at: g.startingStation + g.length * Double($0) / Double(n))?.0 }
            return pts.count >= 2 ? PolylinePath(pts) : nil
        case .parcel(let sid, let pid):
            guard let site = ctx.project.sites.first(where: { $0.id == sid }), let pc = site.parcels.first(where: { $0.id == pid }), pc.vertices.count >= 2 else { return nil }
            return PolylinePath(pc.vertices + [pc.vertices[0]])
        default: return nil
        }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.first, .keyword("S")): stage = .pick; return .prompt(Prompt(message: "Select a line, polyline, superline, alignment or parcel", kind: .pick))
        case (.first, .keyword("T")), (.next, .keyword("T")):
            stage = .thickness
            return .prompt(Prompt(message: "Enter point cloud slab thickness", kind: .distance(base: nil), defaultValue: ctx.fmt(ctx.viewState.sectionCloudThickness)))
        case (.thickness, .number(let t)) where t > 0: ctx.viewState.sectionCloudThickness = t; return pts.isEmpty ? firstPrompt() : nextPrompt()
        case (.thickness, .enter): return pts.isEmpty ? firstPrompt() : nextPrompt()
        case (.pick, .pick(let r, _)):
            guard let path = QuickProfileCommand.path(of: r, ctx) else { ctx.error("That object has no path to profile along."); return firstPrompt() }
            ctx.document.commands.createQuickProfile(path); return .done
        case (.first, .point(let p)): pts = [p]; return nextPrompt()
        case (.next, .point(let p)): pts.append(p); return nextPrompt()
        case (.next, .keyword("U")): if pts.count > 1 { pts.removeLast() }; return nextPrompt()
        case (.next, .enter):
            let path = PolylinePath(pts)
            guard path.isValid else { ctx.error("The profile line needs two different points."); return nextPrompt() }
            ctx.document.commands.createQuickProfile(path); return .done
        case (_, .enter): return .done
        default: return .done
        }
    }

    private func nextPrompt() -> CommandStep {
        stage = .next
        return .prompt(Prompt(message: "Specify next point or press Return to profile", kind: .point(base: pts.last), options: [PromptOption("U", "Undo"), PromptOption("T", "Thickness")]))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard stage == .next, let c = cursor, !pts.isEmpty else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: false)))]
    }
}
