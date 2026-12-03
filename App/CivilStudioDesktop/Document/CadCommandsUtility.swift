import Foundation
import CivilCore

// Inquiry (DIST, AREA, ID, LIST), layers (LAYER, -LAYER, LAYMCUR, LAYOFF,
// LAYISO, LAYUNISO, LAYFRZ, LAYTHW, LAYON, LAYLCK, LAYULK, LAYCUR, LAYMCH,
// LAYDEL), view (ZOOM, PAN, REGEN), UNDO/REDO, SELECT, PROPERTIES, OSNAP,
// ORTHO and HELP.

final class DistCommand: CadCommand {
    static let names = ["DIST", "DI"]
    static let title = "Distance"
    static let help = "Measures the distance and angle between two points; between two points picked in the 3D view, the distance in space, the rise and the slope"
    static let isTransparent = true
    private var first: Point2D?
    private var firstZ: Double?

    func begin(_ ctx: CommandContext) -> CommandStep {
        if !ctx.viewState.measure3D.isEmpty { ctx.viewState.measure3D = [] }
        return .prompt(Prompt(message: "Specify first point", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        let z = ctx.engine.lastPointElevation
        if let f = first {
            if let z1 = firstZ, let z2 = z {
                // Both picked in the 3D view: the points carry their own elevations.
                let a = Point3D(x: f.x, y: f.y, z: z1), b = Point3D(x: p.x, y: p.y, z: z2)
                ctx.log(Measure3D(from: a, to: b).report(unit: ctx.project.linearUnit.abbreviation))
                ctx.viewState.measure3D = [a, b]
                return .done
            }
            let v = p - f
            ctx.log(String(format: "Distance = %.4f,  Angle in XY Plane = %.4f°  (%@),  Delta X = %.4f,  Delta Y = %.4f", v.length, CadGeometry.normalizeAngle(v.angle) * 180 / .pi, Bearing.quadrantBearing(from: f, to: p), v.dx, v.dy))
            if let (z1, _) = ctx.document.elevation(at: f), let (z2, _) = ctx.document.elevation(at: p) {
                ctx.log(String(format: "Surface: Delta Z = %.4f,  grade %.2f%%,  slope distance %.4f", z2 - z1, v.length > 0 ? (z2 - z1) / v.length * 100 : 0, (v.length * v.length + (z2 - z1) * (z2 - z1)).squareRoot()))
            }
            return .done
        }
        first = p
        firstZ = z
        if let z { ctx.viewState.measure3D = [Point3D(x: p.x, y: p.y, z: z)] }
        return .prompt(Prompt(message: "Specify second point", kind: .point(base: p)))
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let f = first else { return [] }
        return [.rubber(f, c), .label(String(format: "%.4f  %@", f.distance(to: c), Bearing.quadrantBearing(from: f, to: c)), c)]
    }
}

final class AreaCommand: CadCommand {
    static let names = ["AREA", "AA"]
    static let title = "Area"
    static let help = "Calculates the area and perimeter of objects or defined areas"
    private var pts: [Point2D] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify first corner point", kind: .point(base: nil), options: [PromptOption("O", "Object")], defaultValue: "Object"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("O"), .enter where pts.isEmpty: return .prompt(Prompt(message: "Select objects", kind: .pick))
        case .pick(let ref, _):
            guard let e = CommandSupport.ghost(ref, ctx.document) else { return .done }
            ctx.log(String(format: "Area = %.4f,  %@ = %.4f", e.area, e.isClosed ? "Perimeter" : "Length", e.length))
            return .done
        case .point(let p):
            pts.append(p)
            return .prompt(Prompt(message: "Specify next corner point", kind: .point(base: p), options: [PromptOption("T", "Total")], defaultValue: "Total"))
        case .enter, .keyword("T"):
            guard pts.count >= 3 else { ctx.error("Need at least three points."); return .done }
            ctx.log(String(format: "Area = %.4f,  Perimeter = %.4f", PolygonGeometry.area(pts), PolygonGeometry.perimeter(pts, closed: true)))
            return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, !pts.isEmpty else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
    }
}

final class IDCommand: CadCommand {
    static let names = ["ID"]
    static let title = "ID Point"
    static let help = "Displays the coordinate values of a specified location"
    static let isTransparent = true

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify point", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        var s = String(format: "X = %.4f  Y = %.4f  (E %.4f  N %.4f)", p.x, p.y, p.easting, p.northing)
        if let z = ctx.engine.lastPointElevation {
            // Picked in the 3D view: the point's own elevation, and the ground's there for comparison.
            s += String(format: "  Z = %.4f", z)
            if let (g, surf) = ctx.document.elevation(at: p) { s += String(format: "  (%@ %.4f, %+.4f)", surf.name, g, z - g) }
        } else if let (z, surf) = ctx.document.elevation(at: p) { s += String(format: "  Z = %.4f (%@)", z, surf.name) } else { s += "  Z = 0.0000" }
        if let aid = ctx.document.contextAlignmentID, let g = ctx.document.geometry(for: aid), let so = g.stationOffset(of: p) {
            s += "  Sta \(StationFormatter(unit: ctx.project.linearUnit).string(for: so.station)) Off \(String(format: "%+.3f", so.offset))"
        }
        ctx.log(s)
        return .done
    }
}

final class ListCommand: SelectionCommandBase, CadCommand {
    static let names = ["LIST", "LI", "LS"]
    static let title = "List"
    static let help = "Displays property data for selected objects"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx) { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        for r in refs.prefix(50) { ctx.log(CommandSupport.describe(r, ctx.document)) }
        if refs.count > 50 { ctx.log("… \(refs.count - 50) more.") }
        return .done
    }
}

// MARK: - Layers

final class LayerCommand: CadCommand {
    static let names = ["LAYER", "LA", "LAYERPROPERTIES", "CLASSICLAYER"]
    static let title = "Layer Properties"
    static let help = "Manages layers and layer properties"
    static let isTransparent = true

    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.document.commands.present(.layerProperties)
        return .done
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Command-line LAYER (`-LAYER`).
final class LayerCLICommand: CadCommand {
    static let names = ["-LAYER", "-LA"]
    static let title = "Layer (command line)"
    static let help = "Command-line layer management: Make/Set/New/Rename/ON/OFF/Color/Freeze/Thaw/LOck/Unlock/Delete"
    private var pending: String?
    private var colorName: String?

    private var optionPrompt: CommandStep {
        .prompt(Prompt(message: "Enter an option", kind: .keyword, options: [PromptOption("?", "?"), PromptOption("M", "Make"), PromptOption("S", "Set"), PromptOption("N", "New"), PromptOption("R", "Rename"), PromptOption("ON", "ON"), PromptOption("OFF", "OFF"), PromptOption("C", "Color"), PromptOption("F", "Freeze"), PromptOption("T", "Thaw"), PromptOption("LO", "LOck"), PromptOption("U", "Unlock"), PromptOption("D", "Delete")]))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.log("Current layer: \"\(ctx.project.currentLayer)\"")
        return optionPrompt
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("?"):
            for l in ctx.project.layers { ctx.log(String(format: "\"%@\"  %@  %@  %@  color %d  %@", l.name, l.isOn ? "On" : "Off", l.isFrozen ? "Frozen" : "Thawed", l.isLocked ? "Locked" : "Unlocked", l.color, l.linetype)) }
            return optionPrompt
        case .keyword(let k):
            pending = k
            switch k {
            case "M": return .prompt(Prompt(message: "Enter name for new layer (becomes the current layer)", kind: .text))
            case "S": return .prompt(Prompt(message: "Enter layer name to make current", kind: .text, defaultValue: ctx.project.currentLayer))
            case "N": return .prompt(Prompt(message: "Enter name list for new layer(s) (comma separated)", kind: .text))
            case "R": return .prompt(Prompt(message: "Enter old layer name", kind: .text))
            case "ON", "OFF", "F", "T", "LO", "U", "D": return .prompt(Prompt(message: "Enter name list of layer(s) (* for all)", kind: .text))
            case "C": return .prompt(Prompt(message: "New color (ACI 1-255 or Red/Yellow/Green/Cyan/Blue/Magenta/White)", kind: .text))
            default: return .done
            }
        case .text(let raw):
            let t = raw.trimmingCharacters(in: .whitespaces)
            guard let k = pending else { return optionPrompt }
            let names = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            func matching(_ p: inout Project) -> [Int] {
                p.layers.indices.filter { i in names.contains { n in n == "*" || PointGroup.wildcardMatch(pattern: n.uppercased(), text: p.layers[i].name.uppercased()) } }
            }
            switch k {
            case "M":
                guard !t.isEmpty else { return optionPrompt }
                ctx.edit { p in p.ensureLayer(t); p.currentLayer = p.layer(named: t)!.name }
                ctx.log("Layer \"\(t)\" is now current.")
            case "S":
                if t.isEmpty { return optionPrompt }
                guard let l = ctx.project.layer(named: t) else { ctx.error("Layer \"\(t)\" not found."); return optionPrompt }
                guard !l.isFrozen else { ctx.error("Cannot make a frozen layer current."); return optionPrompt }
                ctx.edit { $0.currentLayer = l.name }
            case "N":
                ctx.edit { p in for n in names where !n.isEmpty { p.ensureLayer(n) } }
            case "R":
                if colorName == nil { colorName = t; return .prompt(Prompt(message: "Enter new layer name", kind: .text)) }
                let old = colorName!; colorName = nil
                ctx.edit { p in
                    guard let i = p.layerIndex(named: old), p.layers[i].name != "0" else { return }
                    for ei in p.entities.indices where p.entities[ei].layer == p.layers[i].name { p.entities[ei].layer = t }
                    if p.currentLayer == p.layers[i].name { p.currentLayer = t }
                    p.layers[i].name = t
                }
            case "ON": ctx.edit { p in for i in matching(&p) { p.layers[i].isOn = true } }
            case "OFF": ctx.edit { p in for i in matching(&p) where p.layers[i].name != p.currentLayer { p.layers[i].isOn = false } }
            case "F": ctx.edit { p in for i in matching(&p) where p.layers[i].name != p.currentLayer { p.layers[i].isFrozen = true } }
            case "T": ctx.edit { p in for i in matching(&p) { p.layers[i].isFrozen = false } }
            case "LO": ctx.edit { p in for i in matching(&p) { p.layers[i].isLocked = true } }
            case "U": ctx.edit { p in for i in matching(&p) { p.layers[i].isLocked = false } }
            case "D":
                ctx.edit { p in
                    let doomed = matching(&p).map { p.layers[$0].name }.filter { $0 != "0" && $0 != p.currentLayer }
                    p.entities.removeAll { doomed.contains($0.layer) }
                    p.layers.removeAll { doomed.contains($0.name) }
                }
            case "C":
                if colorName == nil {
                    colorName = t
                    return .prompt(Prompt(message: "Enter name list of layer(s) for color \(t)", kind: .text, defaultValue: ctx.project.currentLayer))
                }
                let c = LayerCLICommand.aci(colorName!) ; colorName = nil
                guard let aci = c else { ctx.error("Invalid color."); return optionPrompt }
                let targets = t.isEmpty ? [ctx.project.currentLayer] : names
                ctx.edit { p in for i in p.layers.indices where targets.contains(where: { $0 == "*" || $0.caseInsensitiveCompare(p.layers[i].name) == .orderedSame }) { p.layers[i].color = aci } }
            default: break
            }
            pending = nil
            return optionPrompt
        case .enter: return .done
        default: return .done
        }
    }

    static func aci(_ s: String) -> Int? {
        if let v = Int(s), (1...255).contains(v) { return v }
        let names = ["RED": 1, "YELLOW": 2, "GREEN": 3, "CYAN": 4, "BLUE": 5, "MAGENTA": 6, "WHITE": 7, "GRAY": 8, "GREY": 8]
        return names[s.uppercased()]
    }
}

/// Layer-state commands that take no input.
class InstantLayerCommand: CadCommand {
    class var names: [String] { [] }
    class var title: String { "" }
    class var help: String { "" }
    required init() {}
    func apply(_ p: inout Project) {}
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.edit { self.apply(&$0) }; ctx.log("\(type(of: self).title) done."); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class LayOnCommand: InstantLayerCommand {
    override class var names: [String] { ["LAYON"] }
    override class var title: String { "Turn All Layers On" }
    override class var help: String { "Turns on all layers in the drawing" }
    override func apply(_ p: inout Project) { for i in p.layers.indices { p.layers[i].isOn = true } }
}

final class LayThwCommand: InstantLayerCommand {
    override class var names: [String] { ["LAYTHW"] }
    override class var title: String { "Thaw All Layers" }
    override class var help: String { "Thaws all layers in the drawing" }
    override func apply(_ p: inout Project) { for i in p.layers.indices { p.layers[i].isFrozen = false } }
}

final class LayUnisoCommand: InstantLayerCommand {
    override class var names: [String] { ["LAYUNISO"] }
    override class var title: String { "Layer Unisolate" }
    override class var help: String { "Restores all layers that were hidden with LAYISO" }
    override func apply(_ p: inout Project) { for i in p.layers.indices { p.layers[i].isOn = true; p.layers[i].isLocked = false } }
}

/// Layer commands that act on the layers of picked objects.
class PickLayerCommand: CadCommand {
    class var names: [String] { [] }
    class var title: String { "" }
    class var help: String { "" }
    class var message: String { "Select an object on the layer" }
    class var repeats: Bool { true }
    required init() {}
    func apply(layer: String, _ p: inout Project) {}

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let e = ctx.drawingEntities(ctx.pickFirst).first { ctx.viewState.selectedRefs = []; return handle(e.layer, ctx) }
        return .prompt(Prompt(message: type(of: self).message, kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .pick(let ref, _) = input else { return .done }
        guard let e = ctx.entity(ref) else { ctx.error("Civil 3D objects are not on drawing layers here; pick a line, polyline, circle, arc, point or text."); return .prompt(Prompt(message: type(of: self).message, kind: .pick)) }
        return handle(e.layer, ctx)
    }

    private func handle(_ layer: String, _ ctx: CommandContext) -> CommandStep {
        ctx.edit { self.apply(layer: layer, &$0) }
        ctx.log("\(type(of: self).title): layer \"\(layer)\".")
        return type(of: self).repeats ? .prompt(Prompt(message: type(of: self).message, kind: .pick)) : .done
    }
}

final class LayMcurCommand: PickLayerCommand {
    override class var names: [String] { ["LAYMCUR", "AI_MOLC"] }
    override class var title: String { "Make Object's Layer Current" }
    override class var help: String { "Sets the current layer to that of a selected object" }
    override class var message: String { "Select object whose layer will become current" }
    override class var repeats: Bool { false }
    override func apply(layer: String, _ p: inout Project) { p.currentLayer = layer }
}

final class LayOffCommand: PickLayerCommand {
    override class var names: [String] { ["LAYOFF"] }
    override class var title: String { "Layer Off" }
    override class var help: String { "Turns off the layer of a selected object" }
    override class var message: String { "Select an object on the layer to be turned off" }
    override func apply(layer: String, _ p: inout Project) { if let i = p.layerIndex(named: layer) { p.layers[i].isOn = false } }
}

final class LayFrzCommand: PickLayerCommand {
    override class var names: [String] { ["LAYFRZ"] }
    override class var title: String { "Layer Freeze" }
    override class var help: String { "Freezes the layer of selected objects" }
    override class var message: String { "Select an object on the layer to be frozen" }
    override func apply(layer: String, _ p: inout Project) { if let i = p.layerIndex(named: layer), p.layers[i].name != p.currentLayer { p.layers[i].isFrozen = true } }
}

final class LayLckCommand: PickLayerCommand {
    override class var names: [String] { ["LAYLCK"] }
    override class var title: String { "Layer Lock" }
    override class var help: String { "Locks the layer of a selected object" }
    override class var repeats: Bool { false }
    override func apply(layer: String, _ p: inout Project) { if let i = p.layerIndex(named: layer) { p.layers[i].isLocked = true } }
}

final class LayUlkCommand: PickLayerCommand {
    override class var names: [String] { ["LAYULK"] }
    override class var title: String { "Layer Unlock" }
    override class var help: String { "Unlocks the layer of a selected object" }
    override class var repeats: Bool { false }
    override func apply(layer: String, _ p: inout Project) { if let i = p.layerIndex(named: layer) { p.layers[i].isLocked = false } }
}

final class LayIsoCommand: SelectionCommandBase, CadCommand {
    static let names = ["LAYISO"]
    static let title = "Layer Isolate"
    static let help = "Turns off all layers except those of the selected objects"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx, message: "Select objects on the layer(s) to be isolated") { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let keep = Set(ctx.drawingEntities(refs).map(\.layer))
        guard !keep.isEmpty else { ctx.error("No drawing entities selected."); return .done }
        ctx.edit { p in for i in p.layers.indices { p.layers[i].isOn = keep.contains(p.layers[i].name) }; if let first = keep.first, !keep.contains(p.currentLayer) { p.currentLayer = first } }
        ctx.log("Layer(s) \(keep.sorted().joined(separator: ", ")) isolated. LAYUNISO restores the others.")
        return .done
    }
}

final class LayCurCommand: SelectionCommandBase, CadCommand {
    static let names = ["LAYCUR"]
    static let title = "Change to Current Layer"
    static let help = "Changes the layer of selected objects to the current layer"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx, message: "Select objects to be changed to the current layer") { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let ids = Set(refs.compactMap(\.drawingID))
        ctx.edit { p in for i in p.entities.indices where ids.contains(p.entities[i].id) { p.entities[i].layer = p.currentLayer } }
        ctx.log("\(ids.count) object(s) changed to layer \"\(ctx.project.currentLayer)\".")
        return .done
    }
}

final class LayMchCommand: SelectionCommandBase, CadCommand {
    static let names = ["LAYMCH"]
    static let title = "Layer Match"
    static let help = "Changes the layer of selected objects to match a destination object"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx, message: "Select objects to be changed") { return step }
        return .prompt(Prompt(message: "Select object on destination layer", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : .prompt(Prompt(message: "Select object on destination layer", kind: .pick))
        case .pick(let ref, _):
            guard let dest = ctx.entity(ref) else { ctx.error("Pick a drawing entity."); return .prompt(Prompt(message: "Select object on destination layer", kind: .pick)) }
            let ids = Set(refs.compactMap(\.drawingID))
            ctx.edit { p in for i in p.entities.indices where ids.contains(p.entities[i].id) { p.entities[i].layer = dest.layer } }
            ctx.log("\(ids.count) object(s) changed to layer \"\(dest.layer)\".")
            return .done
        default: return .done
        }
    }
}

final class LayDelCommand: CadCommand {
    static let names = ["LAYDEL"]
    static let title = "Layer Delete"
    static let help = "Deletes all objects on a layer and purges the layer"

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Select object on layer to delete", kind: .pick, options: [PromptOption("N", "Name")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("N"): return .prompt(Prompt(message: "Enter layer name", kind: .text))
        case .pick(let ref, _):
            guard let e = ctx.entity(ref) else { ctx.error("Pick a drawing entity."); return begin(ctx) }
            return delete(e.layer, ctx)
        case .text(let n): return delete(n, ctx)
        default: return .done
        }
    }

    private func delete(_ name: String, _ ctx: CommandContext) -> CommandStep {
        guard let l = ctx.project.layer(named: name) else { ctx.error("Layer not found."); return .done }
        guard l.name != "0", l.name != ctx.project.currentLayer else { ctx.error("Layer \"\(l.name)\" cannot be deleted (layer 0 or the current layer)."); return .done }
        var n = 0
        ctx.edit { p in n = p.entities.filter { $0.layer == l.name }.count; p.entities.removeAll { $0.layer == l.name }; p.layers.removeAll { $0.id == l.id } }
        ctx.log("Deleted layer \"\(l.name)\" and \(n) object(s).")
        return .done
    }
}

// MARK: - View

final class ZoomCommand: CadCommand {
    static let names = ["ZOOM", "Z"]
    static let title = "Zoom"
    static let help = "Increases or decreases the magnification of the view"
    static let isTransparent = true
    private var corner: Point2D?
    private var centering = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify corner of window, enter a scale factor (nX)", kind: .point(base: nil), options: [PromptOption("A", "All"), PromptOption("C", "Center"), PromptOption("E", "Extents"), PromptOption("P", "Previous"), PromptOption("W", "Window"), PromptOption("O", "Object")], defaultValue: "Extents"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("A"): ctx.viewState.requestZoom(.all); return .done
        case .keyword("E"), .enter where corner == nil && !centering: ctx.viewState.requestZoom(.extents); return .done
        case .keyword("P"): ctx.viewState.requestZoom(.previous); return .done
        case .keyword("W"): return .prompt(Prompt(message: "Specify first corner", kind: .point(base: nil)))
        case .keyword("C"): centering = true; return .prompt(Prompt(message: "Specify center point", kind: .point(base: nil)))
        case .keyword("O"): return .prompt(Prompt(message: "Select objects", kind: .selection))
        case .selection(let refs):
            var b: Bounds2D? = nil
            for g in CommandSupport.ghosts(refs, ctx.document) { b = Bounds2D.union(b, g.bounds) }
            if let b { ctx.viewState.requestZoom(.window(b.expanded(by: max(b.width, b.height) * 0.1 + 1))) }
            return .done
        case .number(let k):
            if centering, let c = corner { ctx.viewState.requestZoom(.center(c, height: k)); return .done }
            ctx.viewState.requestZoom(.scale(k)); return .done
        case .text(let t):
            if let v = Double(t.uppercased().replacingOccurrences(of: "X", with: "")) { ctx.viewState.requestZoom(.scale(v)) }
            return .done
        case .point(let p):
            if centering {
                corner = p
                return .prompt(Prompt(message: "Enter magnification or height", kind: .real, defaultValue: "keep current"))
            }
            if let c = corner { ctx.viewState.requestZoom(.window(Bounds2D(points: [c, p])!)); return .done }
            corner = p
            return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p)))
        case .enter where centering:
            if let c = corner { ctx.viewState.requestZoom(.center(c, height: nil)) }
            return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let a = corner, !centering else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: RectangCommand.corners(a, c).map { PolylineVertex($0) }, closed: true)))]
    }
}

final class PanCommand: CadCommand {
    static let names = ["PAN", "P", "-PAN"]
    static let title = "Pan"
    static let help = "Moves the view by a displacement"
    static let isTransparent = true
    private var base: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify base point or displacement", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p):
            if let b = base { ctx.viewState.requestZoom(.pan(p - b)); return .done }
            base = p
            return .prompt(Prompt(message: "Specify second point", kind: .point(base: p)))
        case .enter:
            if let b = base { ctx.viewState.requestZoom(.pan(b - .zero)) }
            return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let b = base else { return [] }
        return [.rubber(b, c)]
    }
}

final class RegenCommand: CadCommand {
    static let names = ["REGEN", "RE", "REGENALL", "REA", "REDRAW", "R"]
    static let title = "Regen"
    static let help = "Regenerates the drawing (rebuilds surfaces, corridors and gradings)"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.cache.invalidateAll(); ctx.viewState.redrawTick += 1; ctx.log("Regenerating model."); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class UndoCommand: CadCommand {
    static let names = ["UNDO", "U"]
    static let title = "Undo"
    static let help = "Reverses the most recent action"
    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.document.abortTransaction()
        if ctx.document.undoManager?.canUndo == true { let n = ctx.document.undoManager?.undoActionName ?? ""; ctx.document.undoManager?.undo(); ctx.log("Undo: \(n)") } else { ctx.log("Nothing to undo.") }
        ctx.document.beginTransaction()
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class RedoCommand: CadCommand {
    static let names = ["REDO", "MREDO"]
    static let title = "Redo"
    static let help = "Reverses the effects of the previous UNDO"
    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.document.abortTransaction()
        if ctx.document.undoManager?.canRedo == true { let n = ctx.document.undoManager?.redoActionName ?? ""; ctx.document.undoManager?.redo(); ctx.log("Redo: \(n)") } else { ctx.log("Nothing to redo.") }
        ctx.document.beginTransaction()
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class SelectCommand: CadCommand {
    static let names = ["SELECT", "SEL", "QSELECT"]
    static let title = "Select"
    static let help = "Builds a selection set for the next command (ALL, Last, Previous, window, crossing)"
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select objects", kind: .selection)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { ctx.viewState.selectedRefs = r; ctx.engine.setPreviousSelection(r); ctx.log("\(r.count) object(s) selected.") }
        return .done
    }
}

final class PropertiesCommand: CadCommand {
    static let names = ["PROPERTIES", "PR", "PROPS", "CH", "MO", "DDMODIFY"]
    static let title = "Properties"
    static let help = "Shows the Properties palette"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.viewState.showInspector = true; return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class OsnapCommand: CadCommand {
    static let names = ["OSNAP", "OS", "DSETTINGS", "DS", "SE"]
    static let title = "Drafting Settings"
    static let help = "Sets running object snap modes, ortho and polar tracking"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.draftingSettings); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class OrthoCommand: CadCommand {
    static let names = ["ORTHO", "ORTHOMODE"]
    static let title = "Ortho"
    static let help = "Constrains cursor movement to horizontal and vertical (F8)"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter mode", kind: .keyword, options: [PromptOption("ON", "ON"), PromptOption("OFF", "OFF")], defaultValue: ctx.engine.orthoMode ? "ON" : "OFF")) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .keyword(let k) = input { ctx.engine.orthoMode = k == "ON" }
        ctx.log("Ortho \(ctx.engine.orthoMode ? "on" : "off").")
        return .done
    }
}

/// AutoCAD's OSNAPZ: 0 gives an object snap the elevation of what it lands on, 1 keeps snaps flat.
final class OsnapZCommand: CadCommand {
    static let names = ["OSNAPZ", "SNAPZ"]
    static let title = "Snap to Elevations"
    static let help = "Whether an object snap takes the elevation of what it lands on (0) or stays flat at elevation 0 (1): MOVE, COPY, ALIGN and grips go up or down only at 0"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter new value for OSNAPZ", kind: .integer, defaultValue: ctx.engine.snapFlat ? "1" : "0")) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .number(let v) = input {
            guard v == 0 || v == 1 else { ctx.error("OSNAPZ is 0 or 1."); return .done }
            ctx.engine.snapFlat = v == 1
        }
        ctx.log(ctx.engine.snapFlat ? "OSNAPZ 1: object snaps are flat; MOVE, COPY and ALIGN stay in plan." : "OSNAPZ 0: object snaps take the elevation of what they land on; MOVE, COPY and ALIGN go up or down to it.")
        return .done
    }
}

/// AutoCAD's SELECTIONCYCLING: whether a click where several objects lie offers the others.
final class SelectionCyclingCommand: CadCommand {
    static let names = ["SELECTIONCYCLING", "PICKLIST"]
    static let title = "Selection Cycling"
    static let help = "Whether a click on a spot where several objects lie lists them beside the pointer to pick another from (2, or 1), or just takes the first (0)"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter new value for SELECTIONCYCLING", kind: .integer, defaultValue: ctx.engine.selectionCycling ? "2" : "0")) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .number(let v) = input {
            guard v == 0 || v == 1 || v == 2 else { ctx.error("SELECTIONCYCLING is 0 (off) or 2 (the list)."); return .done }
            ctx.engine.selectionCycling = v != 0
        }
        ctx.log(ctx.engine.selectionCycling ? "SELECTIONCYCLING 2: where several objects lie under a click, they are listed beside the pointer; Tab steps through them." : "SELECTIONCYCLING 0: a click takes the first object under it.")
        return .done
    }
}

/// AutoCAD's PERSPECTIVE: 1 draws the 3D view in perspective, 0 as a parallel (orthographic) view.
final class PerspectiveCommand: CadCommand {
    static let names = ["PERSPECTIVE", "PARALLEL", "ORTHOGRAPHIC"]
    static let title = "Perspective"
    static let help = "Draws the 3D view in perspective (1) or as an orthographic view, with no vanishing point (0)"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Enter new value for PERSPECTIVE (1 perspective, 0 orthographic)", kind: .integer, options: [PromptOption("Perspective", "Perspective"), PromptOption("Orthographic", "Orthographic")], defaultValue: ctx.document.viewState.orthographic3D ? "0" : "1"))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let vs = ctx.document.viewState
        switch input {
        case .number(let v):
            guard v == 0 || v == 1 else { ctx.log("PERSPECTIVE is 1 (perspective) or 0 (orthographic)."); return begin(ctx) }
            vs.orthographic3D = v == 0
        case .keyword(let k): vs.orthographic3D = k == "Orthographic"
        default: break
        }
        if vs.modelLayout == .plan { ctx.log("The 3D view is \(vs.orthographic3D ? "orthographic" : "in perspective") (it is not showing: View ▸ Plan + 3D).") }
        else { ctx.log("The 3D view is \(vs.orthographic3D ? "orthographic" : "in perspective").") }
        return .done
    }
}

final class HelpCommand: CadCommand {
    static let names = ["HELP", "?", "COMMANDS"]
    static let title = "Help"
    static let help = "Lists the available commands"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.log("Commands (aliases in parentheses). Transparent coordinate entry inside any point prompt: 'NE 'BD 'AD 'ZD 'DD 'SO 'PN 'PA 'PO. Typed points: x,y  @dx,dy  @dist<angle  or a distance along the cursor.")
        for t in CommandEngine.commandTypes {
            let aliases = t.names.dropFirst()
            ctx.log("  \(t.names[0])\(aliases.isEmpty ? "" : " (\(aliases.joined(separator: ", ")))") — \(t.help)")
        }
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// MEASUREGEOM: the Measure tool (Distance, Radius, Angle, Area, Quick) plus a
/// Civil 3D "Point" inquiry (elevation, station/offset, parcel) that replaces
/// the old Inquiry Tool.
final class MeasureGeomCommand: CadCommand {
    static let names = ["MEASUREGEOM", "MEA", "INQUIRY", "AECCINQUIRYTOOL"]
    static let title = "Measure"
    static let help = "Measures distance, radius, angle, area or a point's elevation and station/offset; Quick hovers over objects"
    static let isTransparent = true
    private enum Mode { case none, distance, radius, angle, area, point, quick }
    private var mode = Mode.none
    private var pts: [Point2D] = []
    /// The elevations of the distance points picked in the 3D view (nil for a plan point).
    private var zs: [Double?] = []
    private var firstPick: (DrawingEntity, Point2D)?
    private var result: (String, Point2D)?

    private var optionPrompt: CommandStep {
        .prompt(Prompt(message: "Enter an option", kind: .keyword, options: [PromptOption("D", "Distance"), PromptOption("R", "Radius"), PromptOption("A", "Angle"), PromptOption("AR", "ARea"), PromptOption("P", "Point"), PromptOption("Q", "Quick"), PromptOption("X", "eXit")], defaultValue: "Distance"))
    }

    func begin(_ ctx: CommandContext) -> CommandStep { optionPrompt }

    /// Starts directly in a mode (ribbon buttons).
    func start(_ keyword: String, _ ctx: CommandContext) -> CommandStep { receive(.keyword(keyword), ctx) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (mode, input) {
        case (_, .keyword("X")): return .done
        case (_, .keyword("D")), (.none, .enter):
            mode = .distance; pts = []; zs = []
            if !ctx.viewState.measure3D.isEmpty { ctx.viewState.measure3D = [] }
            return .prompt(Prompt(message: "Specify first point", kind: .point(base: nil)))
        case (_, .keyword("R")): mode = .radius; return .prompt(Prompt(message: "Select arc or circle", kind: .pick))
        case (_, .keyword("A")): mode = .angle; firstPick = nil; return .prompt(Prompt(message: "Select arc, circle or line", kind: .pick))
        case (_, .keyword("AR")): mode = .area; pts = []; return .prompt(Prompt(message: "Specify first corner point", kind: .point(base: nil), options: [PromptOption("O", "Object")], defaultValue: "Object"))
        case (_, .keyword("P")): mode = .point; return .prompt(Prompt(message: "Specify point to inquire (Return to exit)", kind: .point(base: nil), options: [PromptOption("X", "eXit")]))
        case (_, .keyword("Q")): mode = .quick; ctx.log("Quick measure: hover over objects to read lengths and gaps; Return exits."); return .prompt(Prompt(message: "Move the cursor over objects", kind: .point(base: nil), options: [PromptOption("X", "eXit")]))
        case (.distance, .point(let p)):
            pts.append(p); zs.append(ctx.engine.lastPointElevation)
            // Points picked in the 3D view measure in space, leg by leg, and stay drawn there.
            if zs.allSatisfy({ $0 != nil }) {
                let chain = zip(pts, zs).map { Point3D(x: $0.x, y: $0.y, z: $1 ?? 0) }
                ctx.viewState.measure3D = chain
                if chain.count == 1 { return .prompt(Prompt(message: "Specify second point", kind: .point(base: p))) }
                var text = Measure3D(from: chain[chain.count - 2], to: chain[chain.count - 1]).report(unit: ctx.project.linearUnit.abbreviation)
                if chain.count > 2 { text += String(format: ",  Total = %.4f", Measure3D.total(chain)) }
                ctx.log(text)
                result = (String(format: "%.3f", Measure3D.total(chain)), p)
                return .prompt(Prompt(message: "Specify next point (Return to finish)", kind: .point(base: p), options: [PromptOption("X", "eXit")]))
            }
            if !ctx.viewState.measure3D.isEmpty { ctx.viewState.measure3D = [] }
            if pts.count == 1 { return .prompt(Prompt(message: "Specify second point", kind: .point(base: p))) }
            let a = pts[pts.count - 2], v = p - a
            let total = zip(pts, pts.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
            var text = String(format: "Distance = %.4f  Angle = %.4f° (%@)  ΔX = %.4f  ΔY = %.4f", v.length, CadGeometry.normalizeAngle(v.angle) * 180 / .pi, Bearing.quadrantBearing(from: a, to: p), v.dx, v.dy)
            if pts.count > 2 { text += String(format: "  Total = %.4f", total) }
            if let (z1, _) = ctx.document.elevation(at: a), let (z2, _) = ctx.document.elevation(at: p) {
                text += String(format: "  ΔZ = %.3f  grade %.2f%%", z2 - z1, v.length > 0 ? (z2 - z1) / v.length * 100 : 0)
            }
            ctx.log(text)
            result = (String(format: "%.3f", total), p)
            return .prompt(Prompt(message: "Specify next point (Return to finish)", kind: .point(base: p), options: [PromptOption("X", "eXit")]))
        case (.distance, .enter): return optionPrompt
        case (.radius, .pick(let ref, _)):
            guard let e = CommandSupport.ghost(ref, ctx.document), let c = e.centers.first, case .arc(let g, _) = e.segments.first! else { ctx.error("Select an arc or circle."); return .prompt(Prompt(message: "Select arc or circle", kind: .pick)) }
            ctx.log(String(format: "Radius = %.4f  Diameter = %.4f  Center = %.4f, %.4f", g.radius, 2 * g.radius, c.x, c.y))
            result = (String(format: "R %.3f", g.radius), c)
            return optionPrompt
        case (.angle, .pick(let ref, let p)):
            guard let e = CommandSupport.ghost(ref, ctx.document), let seg = EntityEditing.nearestSegmentPublic(e, to: p) else { ctx.error("Select a line, arc or circle."); return .prompt(Prompt(message: "Select arc, circle or line", kind: .pick)) }
            if case .arc(let g, _) = seg {
                ctx.log(String(format: "Angle = %.4f°  (included angle of the arc)", g.sweep * 180 / .pi))
                result = (String(format: "%.2f°", g.sweep * 180 / .pi), g.center)
                return optionPrompt
            }
            if let (e1, p1) = firstPick, let s1 = EntityEditing.nearestSegmentPublic(e1, to: p1) {
                let d1 = s1.tangent(at: 0), d2 = seg.tangent(at: 0)
                var a = acos(max(-1, min(1, d1.dot(d2)))) * 180 / .pi
                if a > 90 { a = 180 - a }
                let x = CadGeometry.intersections(s1, seg, extendFirst: true, extendSecond: true).first?.point ?? p
                ctx.log(String(format: "Angle = %.4f°  (acute angle between the lines; supplement %.4f°)", a, 180 - a))
                result = (String(format: "%.2f°", a), x)
                firstPick = nil
                return optionPrompt
            }
            firstPick = (e, p)
            return .prompt(Prompt(message: "Select second line", kind: .pick))
        case (.area, .keyword("O")), (.area, .enter) where pts.isEmpty: return .prompt(Prompt(message: "Select objects", kind: .pick))
        case (.area, .pick(let ref, _)):
            guard let e = CommandSupport.ghost(ref, ctx.document) else { return optionPrompt }
            ctx.log(String(format: "Area = %.4f  %@ = %.4f", e.area, e.isClosed ? "Perimeter" : "Length", e.length))
            if let b = e.bounds { result = (String(format: "A %.3f", e.area), b.center) }
            return optionPrompt
        case (.area, .point(let p)):
            pts.append(p)
            return .prompt(Prompt(message: "Specify next corner point", kind: .point(base: p), options: [PromptOption("T", "Total")], defaultValue: "Total"))
        case (.area, .enter), (.area, .keyword("T")):
            if pts.count >= 3 {
                ctx.log(String(format: "Area = %.4f  Perimeter = %.4f", PolygonGeometry.area(pts), PolygonGeometry.perimeter(pts, closed: true)))
                if let c = PolygonGeometry.centroid(pts) { result = (String(format: "A %.3f", PolygonGeometry.area(pts)), c) }
            }
            return optionPrompt
        case (.point, .point(let p)):
            var msg = String(format: "Point: E %.4f  N %.4f", p.easting, p.northing)
            if let (z, s) = ctx.document.elevation(at: p) { msg += String(format: "  Z %.4f (%@)", z, s.name) }
            if let aid = ctx.document.contextAlignmentID ?? ctx.project.alignments.first?.id, let g = ctx.document.geometry(for: aid), let so = g.stationOffset(of: p) {
                msg += "  Sta \(StationFormatter(unit: ctx.project.linearUnit).string(for: so.station)) Off \(String(format: "%+.3f", so.offset)) (\(ctx.project.alignment(id: aid)?.name ?? ""))"
            }
            for site in ctx.project.sites { for pc in site.parcels where pc.contains(p) { msg += "  in \(pc.name)" } }
            ctx.log(msg)
            result = (msg.replacingOccurrences(of: "Point: ", with: ""), p)
            return .prompt(Prompt(message: "Specify point to inquire (Return to exit)", kind: .point(base: nil), options: [PromptOption("X", "eXit")]))
        case (.point, .enter): return optionPrompt
        case (.quick, .enter), (.quick, .point): return optionPrompt
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        var out: [PreviewShape] = []
        if let (text, at) = result { out.append(.label(text, at)); out.append(.marker(at)) }
        guard let c = cursor else { return out }
        switch mode {
        case .distance where !pts.isEmpty:
            let l = pts[pts.count - 1]
            out += [.rubber(l, c), .label(String(format: "%.3f  %@", l.distance(to: c), Bearing.quadrantBearing(from: l, to: c)), c)]
        case .area where !pts.isEmpty:
            out.append(.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2))))
        case .quick:
            // Length of the hovered object and the gaps to the nearest other objects.
            let tol = 6 / 1.0
            guard let ref = CommandSupport.hit(at: c, tolerance: tol, ctx.document), let e = CommandSupport.ghost(ref, ctx.document) else { return out }
            out.append(.entity(e))
            var text = String(format: "L %.3f", e.length)
            if let s = e.segments.first, e.segments.count == 1, case .arc(let g, _) = s { text += String(format: "  R %.3f", g.radius) }
            if e.isClosed { text += String(format: "  A %.3f", e.area) }
            if let (q, _) = e.closestPoint(to: c) {
                var gaps: [(Double, Point2D)] = []
                for other in ctx.project.visibleEntities where other.id != e.id {
                    if let (r, d) = other.closestPoint(to: q), d > 1e-6 { gaps.append((d, r)) }
                }
                for (d, r) in gaps.sorted(by: { $0.0 < $1.0 }).prefix(2) {
                    out.append(.rubber(q, r)); out.append(.label(String(format: "%.3f", d), q.interpolated(to: r, t: 0.5)))
                }
            }
            out.append(.label(text, c))
        default: break
        }
        return out
    }
}

// MARK: - Superline elevation commands (Modify ▸ Edit Elevations)

/// Picks a superline near a point and returns its site/line ids and the nearest vertex.
private func pickSuperline(_ ref: EntityRef, at p: Point2D, _ ctx: CommandContext) -> (ref: ElevatedRef, vertex: Int, fl: FeatureLine)? {
    guard let e = ElevatedRef(ref), let fl = e.line(in: ctx.project), !fl.points.isEmpty else { return nil }
    let v = fl.points.indices.min { fl.points[$0].plan.distance(to: p) < fl.points[$1].plan.distance(to: p) }!
    return (e, v, fl)
}

private func editSuperline(_ e: ElevatedRef, _ ctx: CommandContext, _ change: (inout FeatureLine) -> Void) {
    ctx.edit { p in e.edit(&p, change) }
}

/// `AeccQuickEditFeatureElevs`: pick a place on a superline and type its elevation (or the grade ahead).
/// While the cursor is over a superline or a pipe run, a box beside it reads the station, the elevation and
/// the grade there. Near a vertex a square marks it and a click edits that vertex; anywhere else along a
/// superline a Nearest glyph rides the line and a click puts a new vertex there, with the elevation typed.
/// While the elevation is being typed the marker stays on the place, with what it is now.
final class QuickElevationEditCommand: CadCommand {
    static let names = ["QUICKELEVATIONEDIT", "AECCQUICKEDITFEATUREELEVS", "QEE"]
    static let title = "Quick Elevation Edit"
    static let help = "Picks a place on a superline and sets its elevation (or the grade to the next vertex): on a vertex it edits that vertex, between vertices it adds one; the cursor reads the station and elevation along the line"

    /// What a pick took up: a vertex that is there, or a place between two where a vertex is to go.
    private enum Target {
        case vertex(ElevatedRef, Int)
        case place(ElevatedRef, FeatureLine.Location)
    }
    private var target: Target?
    /// A place has been picked and its elevation or grade is being asked for.
    private var editing = false

    func begin(_ ctx: CommandContext) -> CommandStep { pick() }

    private func pick() -> CommandStep {
        editing = false
        return .prompt(Prompt(message: "Pick a vertex to edit, or a place on a superline for a new one", kind: .pick))
    }

    /// What a pick at `p` on a line takes up. A pick within the pick box of a vertex is that vertex; a pipe
    /// run only has its vertices (a new one would be a bend in the pipe), so the nearest is taken.
    static func target(on eref: ElevatedRef, _ fl: FeatureLine, at p: Point2D, pickBox: Double) -> (vertex: Int?, place: FeatureLine.Location)? {
        guard let at = fl.location(nearest: p) else { return nil }
        if at.point.plan.distance(to: fl.points[at.vertex].plan) <= pickBox { return (at.vertex, at) }
        if case .pipeRun = eref { return (at.vertex, at) }
        return (nil, at)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let stations = StationFormatter(unit: ctx.project.linearUnit)
        switch input {
        case .pick(let ref, let p):
            guard let eref = ElevatedRef(ref), let fl = eref.line(in: ctx.project), let hit = Self.target(on: eref, fl, at: p, pickBox: ctx.engine.viewPickTolerance) else { ctx.error("Select a superline or pipe run."); return pick() }
            editing = true
            if let v = hit.vertex {
                target = .vertex(eref, v)
                ctx.log(String(format: "Vertex %d at station %@: elevation %.3f, grade ahead %@", v + 1, stations.string(for: fl.stations()[v]), fl.points[v].z, fl.gradeAhead(v).map { String(format: "%.2f%%", $0) } ?? "—"))
                return .prompt(Prompt(message: "Specify elevation", kind: .real, options: [PromptOption("G", "Grade ahead"), PromptOption("S", "Surface")], defaultValue: ctx.fmt(fl.points[v].z)))
            }
            target = .place(eref, hit.place)
            ctx.log(String(format: "New vertex at station %@, between vertices %d and %d: the line is at %.3f there.", stations.string(for: hit.place.station), hit.place.segment + 1, (hit.place.segment + 1) % fl.points.count + 1, hit.place.point.z))
            return .prompt(Prompt(message: "Specify elevation for the new vertex", kind: .real, options: [PromptOption("G", "Grade ahead"), PromptOption("S", "Surface")], defaultValue: ctx.fmt(hit.place.point.z)))
        case .keyword("G"):
            return .prompt(Prompt(message: "Specify grade ahead (percent)", kind: .real))
        case .keyword("S"):
            guard let t = target, let s = ctx.project.surfaces.first else { return .done }
            let query = ctx.document.cache.query(for: s)
            switch t {
            case .vertex(let eref, let v):
                if let fl = eref.line(in: ctx.project), let z = query.elevation(at: fl.points[v].plan) {
                    editSuperline(eref, ctx) { $0.points[v].z = z }
                    ctx.log(String(format: "Elevation set to %.3f from %@.", z, s.name))
                }
            case .place(let eref, let place):
                if let z = query.elevation(at: place.point.plan) {
                    var v = 0
                    editSuperline(eref, ctx) { v = $0.insertVertex(at: place, elevation: z) }
                    ctx.log(String(format: "Vertex %d added at %.3f from %@.", v + 1, z, s.name))
                }
            }
            return pick()
        case .number(let value):
            guard let t = target else { return .done }
            let grade = ctx.engine.currentPrompt?.message.hasPrefix("Specify grade") == true
            switch t {
            case .vertex(let eref, let v):
                if grade {
                    editSuperline(eref, ctx) { $0.setGradeAhead(v, percent: value) }
                    ctx.log(String(format: "Grade ahead of vertex %d set to %.2f%%.", v + 1, value))
                } else {
                    editSuperline(eref, ctx) { $0.points[v].z = value }
                    ctx.log(String(format: "Vertex %d elevation set to %.3f.", v + 1, value))
                }
            case .place(let eref, let place):
                var v = 0
                if grade {
                    // The new vertex goes in where the line is, and the grade from it moves the next one.
                    editSuperline(eref, ctx) { v = $0.insertVertex(at: place); $0.setGradeAhead(v, percent: value) }
                    ctx.log(String(format: "Vertex %d added at station %@; grade ahead of it set to %.2f%%.", v + 1, stations.string(for: place.station), value))
                } else {
                    editSuperline(eref, ctx) { v = $0.insertVertex(at: place, elevation: value) }
                    ctx.log(String(format: "Vertex %d added at station %@, elevation %.3f.", v + 1, stations.string(for: place.station), value))
                }
            }
            return pick()
        case .enter:
            return .done
        default: return .done
        }
    }

    /// What the cursor reads on the line under it: the lines of the box, the place on the line, and the
    /// vertex a click would edit (nil when it would add one).
    static func readout(_ eref: ElevatedRef, _ fl: FeatureLine, at c: Point2D, unit: LinearUnit, pickBox: Double) -> (lines: [String], on: Point2D, vertex: Int?)? {
        guard let hit = target(on: eref, fl, at: c, pickBox: pickBox) else { return nil }
        let f = StationFormatter(unit: unit), at = hit.place
        if let v = hit.vertex, at.point.plan.distance(to: fl.points[v].plan) <= pickBox {
            // On a vertex: its own station and elevation.
            var lines = ["Vertex \(v + 1)   Sta " + f.string(for: fl.stations()[v]), String(format: "Elev %.3f", fl.points[v].z)]
            if let g = fl.gradeAhead(v) { lines.append(String(format: "Grade ahead %+.2f%%", g)) }
            lines.append("Click: edit this vertex")
            return (lines, fl.points[v].plan, v)
        }
        var lines = ["Sta " + f.string(for: at.station), String(format: "Elev %.3f", at.point.z)]
        if let g = at.grade { lines.append(String(format: "Grade %+.2f%%", g)) }
        if let v = hit.vertex { lines.append(String(format: "Click: vertex %d, %.3f", v + 1, fl.points[v].z)) } else { lines.append("Click: new vertex here") }
        return (lines, at.point.plan, hit.vertex)
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        let unit = ctx.project.linearUnit, f = StationFormatter(unit: unit)
        if editing {
            // The place being given an elevation: marked where it is, with what it has now.
            switch target {
            case .vertex(let eref, let v)?:
                guard let fl = eref.line(in: ctx.project), v < fl.points.count else { return [] }
                var lines = ["Vertex \(v + 1)   Sta " + f.string(for: fl.stations()[v]), String(format: "Elev %.3f", fl.points[v].z)]
                if let g = fl.gradeAhead(v) { lines.append(String(format: "Grade ahead %+.2f%%", g)) }
                return [.snap(fl.points[v].plan, .endpoint, "Vertex \(v + 1)"), .tooltip(lines, fl.points[v].plan)]
            case .place(_, let place)?:
                var lines = ["New vertex   Sta " + f.string(for: place.station), String(format: "Elev %.3f on the line now", place.point.z)]
                if let g = place.grade { lines.append(String(format: "Grade %+.2f%%", g)) }
                return [.snap(place.point.plan, .nearest, "New vertex"), .tooltip(lines, place.point.plan)]
            case nil: return []
            }
        }
        // Over a superline or a pipe run (what a click here would pick): the place on it under the cursor.
        guard let c = cursor, let ref = CommandSupport.hit(at: c, tolerance: ctx.engine.viewPickTolerance, ctx.document), let eref = ElevatedRef(ref),
              let fl = eref.line(in: ctx.project), let r = Self.readout(eref, fl, at: c, unit: unit, pickBox: ctx.engine.viewPickTolerance) else { return [] }
        if let v = r.vertex, r.on == fl.points[v].plan { return [.snap(r.on, .endpoint, "Vertex \(v + 1)"), .tooltip(r.lines, c)] }
        var shapes: [PreviewShape] = [.snap(r.on, .nearest, r.vertex == nil ? "New vertex" : "")]
        if let v = r.vertex { shapes.insert(.snap(fl.points[v].plan, .endpoint, "Vertex \(v + 1)"), at: 0) }
        shapes.append(.tooltip(r.lines, c))
        return shapes
    }
}

/// `AeccFeatureElevsFromSurf`: drape selected superlines on a surface.
final class ElevationsFromSurfaceCommand: SelectionCommandBase, CadCommand {
    static let names = ["ELEVATIONSFROMSURFACE", "AECCFEATUREELEVSFROMSURF", "EFS"]
    static let title = "Elevations from Surface"
    static let help = "Sets every vertex of the selected superlines to the surface elevation"

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.surfaces.isEmpty else { ctx.error("The drawing has no surfaces."); return .done }
        if let step = selectFirst(ctx, message: "Select superlines") { return step }
        return finish(ctx)
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let r) = input { refs = r }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        guard let s = ctx.project.surfaces.first else { return .done }
        let q = ctx.document.cache.query(for: s)
        var n = 0
        for r in refs { if let eref = ElevatedRef(r) { editSuperline(eref, ctx) { n += $0.drape(on: q) } } }
        ctx.log("\(n) vertices set from \(s.name).")
        return .done
    }
}

/// `AeccRaiseLowerFeatures`.
final class RaiseLowerCommand: SelectionCommandBase, CadCommand {
    static let names = ["RAISELOWER", "AECCRAISELOWERFEATURES"]
    static let title = "Raise/Lower"
    static let help = "Raises or lowers the selected superlines by an amount"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let step = selectFirst(ctx, message: "Select superlines") { return step }
        return amountPrompt
    }

    private var amountPrompt: CommandStep { .prompt(Prompt(message: "Specify elevation change (+ up / - down)", kind: .real, defaultValue: "1")) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .selection(let r): refs = r; return refs.isEmpty ? .done : amountPrompt
        case .number, .enter:
            let delta: Double = { if case .number(let v) = input { return v } else { return 1 } }()
            for r in refs { if let eref = ElevatedRef(r) { editSuperline(eref, ctx) { $0.raise(by: delta) } } }
            ctx.log(String(format: "Raised %d superline(s) by %.3f.", refs.count, delta))
            return .done
        default: return .done
        }
    }
}

/// `AeccSetFeatureGrade`: grade between two picked vertices, holding the first.
final class SetGradeCommand: CadCommand {
    static let names = ["SETGRADE", "AECCSETFEATUREGRADE"]
    static let title = "Set Grade/Slope between Points"
    static let help = "Sets a constant grade from one superline vertex to another, holding the first"
    private var first: (ElevatedRef, Int)?
    private var second: Int?

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Select the superline at the start vertex", kind: .pick)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, let p):
            guard let (eref, v, fl) = pickSuperline(ref, at: p, ctx) else { ctx.error("Select a superline or pipe run."); return begin(ctx) }
            if let (feref, fv) = first {
                guard eref == feref, v != fv else { ctx.error("Pick a different vertex on the same superline."); return .prompt(Prompt(message: "Select the end vertex", kind: .pick)) }
                second = v
                let st = fl.stations()
                let g = (fl.points[v].z - fl.points[fv].z) / max(abs(st[v] - st[fv]), 1e-9) * 100
                return .prompt(Prompt(message: "Specify grade (percent) from vertex \(fv + 1) to \(v + 1)", kind: .real, defaultValue: String(format: "%.2f", g)))
            }
            first = (eref, v)
            return .prompt(Prompt(message: "Select the end vertex", kind: .pick))
        case .number(let g):
            guard let (eref, a) = first, let b = second else { return .done }
            editSuperline(eref, ctx) { fl in
                let st = fl.stations()
                let lo = min(a, b), hi = max(a, b)
                let dir: Double = b > a ? 1 : -1
                for i in lo...hi where i != a { fl.points[i].z = fl.points[a].z + dir * (st[i] - st[a]) * g / 100 }
            }
            ctx.log(String(format: "Grade %.2f%% set between vertices %d and %d.", g, a + 1, b + 1))
            return .done
        case .enter: return .done
        default: return .done
        }
    }
}
