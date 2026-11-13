import Foundation
import AppKit
import CivilCore

// External reference commands (AutoCAD's Insert ▸ Reference panel and the
// External References palette): XATTACH, XREF / -XREF, XOPEN, XCLIP, XBIND,
// XFADECTL. A reference is selectable as one object (`EntityRef.xref`), so
// MOVE/COPY/ROTATE/SCALE/MIRROR adjust its placement and ERASE detaches it.

/// XATTACH / ATTACH: pick a drawing file, then the Attach External Reference sheet.
final class XAttachCommand: CadCommand {
    static let names = ["XATTACH", "XA", "ATTACH", "CLASSICXATTACH"]
    static let title = "Attach External Reference"
    static let help = "Attaches another .civil, .civilstudio, .dwg or .dxf drawing as a read-only external reference"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.attachXref(kind: .attach); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Internal: places a reference whose insertion point, scale or rotation are
/// specified on screen (set up by the Attach sheet).
final class XrefPlaceCommand: CadCommand {
    static let names = ["-XATTACHPLACE"]
    static let title = "Place External Reference"
    static let help = "Places an external reference: insertion point, scale, rotation"
    static var preset: (xref: ExternalReference, askPoint: Bool, askScale: Bool, askRotation: Bool)?
    private var draft: ExternalReference?
    private var askScale = false, askRotation = false
    private enum Stage { case point, scale, rotation }
    private var stage = Stage.point
    private var extent: Bounds2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard let pre = XrefPlaceCommand.preset else { ctx.error("Use XATTACH."); return .done }
        XrefPlaceCommand.preset = nil
        draft = pre.xref; askScale = pre.askScale; askRotation = pre.askRotation
        // Extents of the reference at the origin, for the rubber-band preview.
        var probe = pre.xref; probe.placement = BlockPlacement(position: .zero, scale: pre.xref.placement.scale, rotation: 0)
        extent = ctx.document.xrefs.resolved(probe).bounds
        if pre.askPoint { stage = .point; return .prompt(Prompt(message: "Specify insertion point", kind: .point(base: nil))) }
        return next(ctx)
    }

    private func next(_ ctx: CommandContext) -> CommandStep {
        guard let d = draft else { return .done }
        if askScale { askScale = false; stage = .scale; return .prompt(Prompt(message: "Specify scale factor", kind: .real, defaultValue: ctx.fmt(d.placement.scale.dx))) }
        if askRotation { askRotation = false; stage = .rotation; return .prompt(Prompt(message: "Specify rotation angle", kind: .angle(base: d.placement.position), defaultValue: String(format: "%.4f", d.placement.rotation * 180 / .pi))) }
        ctx.document.commands.addXref(d)
        return .done
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.point, .point(let p)): draft?.placement.position = p; return next(ctx)
        case (.scale, .number(let v)) where v != 0: draft?.placement.scale = Vector2D(dx: v, dy: v); return next(ctx)
        case (.scale, .enter): return next(ctx)
        case (.rotation, .number(let deg)): draft?.placement.rotation = deg * .pi / 180; return next(ctx)
        case (.rotation, .point(let q)): if let p = draft?.placement.position { draft?.placement.rotation = (q - p).angle }; return next(ctx)
        case (.rotation, .enter): return next(ctx)
        case (_, .enter): return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard stage == .point, let c = cursor, let e = extent else { return [] }
        let corners = [Point2D(x: e.minX, y: e.minY), Point2D(x: e.maxX, y: e.minY), Point2D(x: e.maxX, y: e.maxY), Point2D(x: e.minX, y: e.maxY)].map { $0 + Vector2D(dx: c.x, dy: c.y) }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: corners.map { PolylineVertex($0) }, closed: true))), .marker(c)]
    }
}

/// XREF / EXTERNALREFERENCES: the External References palette.
final class XrefManagerCommand: CadCommand {
    static let names = ["XREF", "XR", "EXTERNALREFERENCES", "ER", "CLASSICXREF", "XREFMANAGER"]
    static let title = "External References"
    static let help = "Opens the External References palette: attach, reload, unload, detach, bind, change path"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.xrefManager); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -XREF: the command-line version.
final class XrefCLICommand: CadCommand {
    static let names = ["-XREF", "-XR"]
    static let title = "External References (command line)"
    static let help = "Command-line reference management: ?/Attach/Overlay/Reload/Unload/Detach/Bind/Path"
    private var pending: String?
    private var pathName: String?

    private var optionPrompt: CommandStep {
        .prompt(Prompt(message: "Enter an option", kind: .keyword, options: [PromptOption("?", "?"), PromptOption("A", "Attach"), PromptOption("O", "Overlay"), PromptOption("R", "Reload"), PromptOption("U", "Unload"), PromptOption("D", "Detach"), PromptOption("B", "Bind"), PromptOption("P", "Path")]))
    }

    func begin(_ ctx: CommandContext) -> CommandStep { optionPrompt }

    private func list(_ ctx: CommandContext) {
        let refs = ctx.project.xrefs
        if refs.isEmpty { ctx.log("No external references."); return }
        for x in refs {
            let r = ctx.document.xrefs.resolved(x)
            ctx.log(String(format: "\"%@\"  %@  %@  %@  at %@  scale %.3f  rotation %.2f°", x.name, x.kind.rawValue, r.status.text, x.path, ctx.fmtPoint(x.placement.position), x.placement.scale.dx, x.placement.rotation * 180 / .pi))
        }
    }

    private func names(_ text: String, _ ctx: CommandContext) -> [ExternalReference] {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t == "*" { return ctx.project.xrefs }
        return t.split(separator: ",").compactMap { ctx.project.xref(named: String($0).trimmingCharacters(in: .whitespaces)) }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("?"): list(ctx); return optionPrompt
        case .keyword("A"): ctx.document.commands.attachXref(kind: .attach); return .done
        case .keyword("O"): ctx.document.commands.attachXref(kind: .overlay); return .done
        case .keyword(let k):
            pending = k
            return .prompt(Prompt(message: "Enter xref name(s) (* for all)", kind: .text, defaultValue: ctx.project.xrefs.first?.name))
        case .text(let t):
            if pending == "P", let name = pathName {
                if let x = ctx.project.xref(named: name) { ctx.document.commands.setXrefPath(x.id, path: t.trimmingCharacters(in: .whitespaces)) }
                return .done
            }
            let refs = names(t, ctx)
            guard !refs.isEmpty else { ctx.error("No reference named \(t)."); return .done }
            switch pending {
            case "R": for x in refs { ctx.document.commands.reloadXref(x.id) }
            case "U": for x in refs { ctx.document.commands.setXrefUnloaded(x.id, true) }
            case "D": for x in refs { ctx.document.commands.detachXref(x.id) }
            case "B": for x in refs { ctx.document.commands.bindXref(x.id, asInsert: false) }
            case "P":
                pathName = refs[0].name
                return .prompt(Prompt(message: "Enter new path for \"\(refs[0].name)\"", kind: .text, defaultValue: refs[0].path))
            default: break
            }
            return .done
        case .enter:
            if pending == nil { return .done }
            return .done
        default: return .done
        }
    }
}

/// XOPEN: opens the referenced drawing in its own window.
final class XOpenCommand: CadCommand {
    static let names = ["XOPEN"]
    static let title = "Open Reference"
    static let help = "Opens a selected external reference's drawing in a new window; saving it there updates the host"
    func begin(_ ctx: CommandContext) -> CommandStep {
        if let id = ctx.pickFirst.compactMap({ r -> UUID? in if case .xref(let id) = r { return id } else { return nil } }).first { ctx.document.commands.openXref(id); return .done }
        return .prompt(Prompt(message: "Select external reference", kind: .pick))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .pick(.xref(let id), _) = input { ctx.document.commands.openXref(id) } else { ctx.error("That is not an external reference.") }
        return .done
    }
}

/// XCLIP: clip a reference to a rectangle, polygon or polyline.
final class XClipCommand: CadCommand {
    static let names = ["XCLIP", "CLIP"]
    static let title = "Clip Reference"
    static let help = "Clips an external reference: New boundary (Rectangular/Polygonal/Select polyline), Delete, ON, OFF, Invert"
    private var xrefID: UUID?
    private enum Stage { case select, option, kind, rect1, rect2, polygon, pickPolyline }
    private var stage = Stage.select
    private var pts: [Point2D] = []

    private var optionPrompt: CommandStep {
        stage = .option
        return .prompt(Prompt(message: "Enter clipping option", kind: .keyword, options: [PromptOption("N", "New boundary"), PromptOption("D", "Delete"), PromptOption("ON", "ON"), PromptOption("OFF", "OFF"), PromptOption("I", "Invert")], defaultValue: "New boundary"))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let id = ctx.pickFirst.compactMap({ r -> UUID? in if case .xref(let id) = r { return id } else { return nil } }).first { xrefID = id; ctx.viewState.selectedRefs = []; return optionPrompt }
        return .prompt(Prompt(message: "Select external reference to clip", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .pick(.xref(let id), _)): xrefID = id; return optionPrompt
        case (.select, .pick): ctx.error("That is not an external reference."); return .done
        case (.option, .keyword("N")), (.option, .enter):
            stage = .kind
            return .prompt(Prompt(message: "Specify clipping boundary", kind: .keyword, options: [PromptOption("R", "Rectangular"), PromptOption("P", "Polygonal"), PromptOption("S", "Select polyline")], defaultValue: "Rectangular"))
        case (.option, .keyword("D")): set(nil, ctx); return .done
        case (.option, .keyword("ON")): toggle(true, ctx); return .done
        case (.option, .keyword("OFF")): toggle(false, ctx); return .done
        case (.option, .keyword("I")): invert(ctx); return .done
        case (.kind, .keyword("R")), (.kind, .enter): stage = .rect1; return .prompt(Prompt(message: "Specify first corner", kind: .point(base: nil)))
        case (.kind, .keyword("P")): stage = .polygon; return .prompt(Prompt(message: "Specify first point", kind: .point(base: nil)))
        case (.kind, .keyword("S")): stage = .pickPolyline; return .prompt(Prompt(message: "Select polyline", kind: .pick))
        case (.rect1, .point(let p)): pts = [p]; stage = .rect2; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p)))
        case (.rect2, .point(let p)):
            set(ClipBoundary.rectangle(toRef(pts[0], ctx), toRef(p, ctx)), ctx); return .done
        case (.polygon, .point(let p)):
            pts.append(p)
            return .prompt(Prompt(message: "Specify next point or press Return to finish", kind: .point(base: p), options: [PromptOption("U", "Undo")]))
        case (.polygon, .keyword("U")): if !pts.isEmpty { pts.removeLast() }; return .prompt(Prompt(message: "Specify next point", kind: .point(base: pts.last)))
        case (.polygon, .enter):
            guard pts.count >= 3 else { ctx.error("A clip boundary needs at least three points."); return .done }
            set(ClipBoundary(polygon: pts.map { toRef($0, ctx) }), ctx); return .done
        case (.pickPolyline, .pick(let ref, _)):
            guard let e = ctx.entity(ref), case .polyline(let v, _) = e.geometry, v.count >= 3 else { ctx.error("Select a closed polyline with three or more vertices."); return .done }
            set(ClipBoundary(polygon: v.map { toRef($0.point, ctx) }), ctx); return .done
        case (_, .enter): return .done
        default: return .done
        }
    }

    private func toRef(_ p: Point2D, _ ctx: CommandContext) -> Point2D {
        guard let x = ctx.project.xref(id: xrefID), let inv = x.transform.inverted else { return p }
        return inv.apply(p)
    }

    private func set(_ clip: ClipBoundary?, _ ctx: CommandContext) {
        guard let id = xrefID else { return }
        ctx.document.commands.setXrefClip(id, clip)
        ctx.log(clip == nil ? "Clip boundary deleted." : "Reference clipped to \(clip!.polygon.count) vertices.")
    }

    private func toggle(_ on: Bool, _ ctx: CommandContext) {
        guard let id = xrefID, var c = ctx.project.xref(id: id)?.clip else { ctx.error("The reference has no clip boundary."); return }
        c.isEnabled = on; ctx.document.commands.setXrefClip(id, c)
    }

    private func invert(_ ctx: CommandContext) {
        guard let id = xrefID, var c = ctx.project.xref(id: id)?.clip else { ctx.error("The reference has no clip boundary."); return }
        c.inverted.toggle(); ctx.document.commands.setXrefClip(id, c)
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        switch stage {
        case .rect2 where !pts.isEmpty:
            let a = pts[0]
            return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
        case .polygon where !pts.isEmpty:
            return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
        default: return []
        }
    }
}

/// XBIND: merges a reference into the host as a block (Bind) or as-is (Insert).
final class XBindCommand: CadCommand {
    static let names = ["XBIND", "BIND"]
    static let title = "Bind Reference"
    static let help = "Makes an external reference part of the drawing: Bind (block, layers renamed Name$0$Layer) or Insert (merged as-is)"
    private var xrefID: UUID?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let id = ctx.pickFirst.compactMap({ r -> UUID? in if case .xref(let id) = r { return id } else { return nil } }).first { xrefID = id; ctx.viewState.selectedRefs = []; return kindPrompt() }
        guard !ctx.project.xrefs.isEmpty else { ctx.error("No external references."); return .done }
        return .prompt(Prompt(message: "Enter xref name to bind", kind: .text, defaultValue: ctx.project.xrefs[0].name))
    }

    private func kindPrompt() -> CommandStep { .prompt(Prompt(message: "Bind type", kind: .keyword, options: [PromptOption("B", "Bind"), PromptOption("I", "Insert")], defaultValue: "Bind")) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .text(let t) where xrefID == nil:
            guard let x = ctx.project.xref(named: t.trimmingCharacters(in: .whitespaces)) else { ctx.error("No reference named \(t)."); return .done }
            xrefID = x.id; return kindPrompt()
        case .enter where xrefID == nil:
            xrefID = ctx.project.xrefs.first?.id; return kindPrompt()
        case .keyword("I"): if let id = xrefID { ctx.document.commands.bindXref(id, asInsert: true) }
        default: if let id = xrefID { ctx.document.commands.bindXref(id, asInsert: false) }
        }
        return .done
    }
}

/// XFADECTL: how much references are faded (0–90 %).
final class XFadeCommand: CadCommand {
    static let names = ["XFADECTL", "XDWGFADECTL"]
    static let title = "Reference Fade"
    static let help = "Sets how much external references are faded (0–90 percent)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Enter new value for XDWGFADECTL (0–90)", kind: .integer, defaultValue: "\(Int((ThemeStore.shared.xrefFade * 100).rounded()))"))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .number(let v) = input { ThemeStore.shared.xrefFade = max(0, min(90, v)) / 100; ctx.log("References faded \(Int(max(0, min(90, v))))%.") }
        return .done
    }
}
