import Foundation
import CivilCore

// Selecting pieces of a point cloud (ReCap's window/fence selection; Civil 3D
// only crops whole clouds): POINTCLOUDSELECT gathers windows and polygons from
// the plan view (vertical prisms) or the 3D view (pyramids from the eye) into
// the view state's `cloudSelection`, drawn tinted. The commands below act on
// it: delete or keep the points (a volume crop, so Uncrop restores them),
// move them to a layer or split them off (a new cloud over the same file that
// keeps only the piece, while the original loses it), or classify them.

final class PointCloudSelectCommand: CadCommand {
    static let names = ["POINTCLOUDSELECT", "PCSELECT", "SELECTPOINTS"]
    static let title = "Select Cloud Points"
    static let help = "Selects pieces of the point clouds by window or polygon in the plan or 3D view (⇧ removes) and acts on them without leaving: Delete (or the Delete key), Keep, Layer, Split, classiFy; Return or Escape leaves"
    /// The stand-alone action commands as this command's options, so the ribbon,
    /// menus and keys keep the tool running while it is active.
    static let actionKeywords: [String: String] = ["POINTCLOUDDELETEPOINTS": "X", "PCDELETE": "X", "DELETEPOINTS": "X", "POINTCLOUDKEEPPOINTS": "K", "PCKEEP": "K", "KEEPPOINTS": "K", "POINTCLOUDPOINTSTOLAYER": "L", "PCTOLAYER": "L", "POINTSTOLAYER": "L", "POINTCLOUDSPLITPOINTS": "S", "PCSPLIT": "S", "SPLITPOINTS": "S", "POINTCLOUDCLASSIFYSELECTION": "F", "PCCLASSIFYSELECTION": "F", "CLASSIFYPOINTS": "F", "POINTCLOUDDESELECT": "C", "PCDESELECT": "C", "DESELECTPOINTS": "C"]
    private enum Stage { case region, layer, name, cls, code }
    private var stage = Stage.region
    private var polygon = false
    private var removing = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return regionPrompt(ctx)
    }

    private func regionPrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .region
        let n = ctx.viewState.cloudSelection.pieces.count
        let how = polygon ? "Click the corners of a polygon and press Return" : "Drag a window"
        let message = "\(how) around the points to \(removing ? "remove" : "select") (⇧ removes)" + (n > 0 ? " — \(n) shape(s) selected; Delete key deletes them" : "")
        return .prompt(Prompt(message: message, kind: .region(polygon: polygon), options: [PromptOption("W", "Window"), PromptOption("P", "Polygon"), PromptOption("A", "Add"), PromptOption("R", "Remove"), PromptOption("C", "Clear"), PromptOption("X", "Delete"), PromptOption("K", "Keep"), PromptOption("L", "Layer"), PromptOption("S", "Split"), PromptOption("F", "classiFy"), PromptOption("D", "Done")]))
    }

    private func needsSelection(_ ctx: CommandContext) -> Bool {
        if ctx.viewState.cloudSelection.isEmpty { ctx.log("Select some points first."); return true }
        return false
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch (stage, input) {
        case (.region, .region(let v)):
            ctx.viewState.cloudSelection.append(v, subtracting: removing)
            ctx.log(commands.describeCloudSelection())
            return regionPrompt(ctx)
        case (.region, .keyword("W")): polygon = false; return regionPrompt(ctx)
        case (.region, .keyword("P")): polygon = true; return regionPrompt(ctx)
        case (.region, .keyword("A")): removing = false; return regionPrompt(ctx)
        case (.region, .keyword("R")): removing = true; return regionPrompt(ctx)
        case (.region, .keyword("C")): ctx.viewState.cloudSelection = PointCloudVolume(); ctx.log("Point selection cleared."); return regionPrompt(ctx)
        case (.region, .keyword("X")): if !needsSelection(ctx) { commands.cropCloudSelection(keep: false) }; return regionPrompt(ctx)
        case (.region, .keyword("K")): if !needsSelection(ctx) { commands.cropCloudSelection(keep: true) }; return regionPrompt(ctx)
        case (.region, .keyword("L")):
            if needsSelection(ctx) { return regionPrompt(ctx) }
            stage = .layer; return .prompt(Prompt(message: "Enter layer for the selected points", kind: .text, defaultValue: ctx.project.currentLayer))
        case (.region, .keyword("S")):
            if needsSelection(ctx) { return regionPrompt(ctx) }
            stage = .name; return .prompt(Prompt(message: "Enter a name for the new point cloud", kind: .text, defaultValue: "Selection"))
        case (.region, .keyword("F")):
            if needsSelection(ctx) { return regionPrompt(ctx) }
            stage = .cls; return .prompt(Prompt(message: "Enter class to assign to the selected points", kind: .keyword, options: PointCloudClassifyRegionCommand.classOptions.map { PromptOption($0.0, $0.1) }, defaultValue: "Ground"))
        case (.region, .keyword("D")), (.region, .enter): return .done
        case (.layer, .text(let t)) where !t.trimmingCharacters(in: .whitespaces).isEmpty: commands.splitCloudSelection(layer: t.trimmingCharacters(in: .whitespaces), name: nil); return regionPrompt(ctx)
        case (.layer, .enter): commands.splitCloudSelection(layer: ctx.project.currentLayer, name: nil); return regionPrompt(ctx)
        case (.name, .text(let t)) where !t.trimmingCharacters(in: .whitespaces).isEmpty: commands.splitCloudSelection(layer: nil, name: t.trimmingCharacters(in: .whitespaces)); return regionPrompt(ctx)
        case (.name, .enter): commands.splitCloudSelection(layer: nil, name: "Selection"); return regionPrompt(ctx)
        case (.cls, .keyword("C")): stage = .code; return .prompt(Prompt(message: "Enter classification code (0–255)", kind: .text, defaultValue: "2"))
        case (.cls, .keyword(let k)):
            if let o = PointCloudClassifyRegionCommand.classOptions.first(where: { $0.0 == k }), o.2 >= 0 { commands.classifyCloudSelection(toClass: o.2) }
            return regionPrompt(ctx)
        case (.cls, .enter): commands.classifyCloudSelection(toClass: PointCloudStyle.groundClass); return regionPrompt(ctx)
        case (.code, .text(let t)):
            if let v = Int(t.trimmingCharacters(in: .whitespaces)), (0...255).contains(v) { commands.classifyCloudSelection(toClass: v) } else { ctx.error("Enter a code from 0 to 255.") }
            return regionPrompt(ctx)
        case (.code, .enter): commands.classifyCloudSelection(toClass: 2); return regionPrompt(ctx)
        default: return regionPrompt(ctx)
        }
    }
}

final class PointCloudDeselectCommand: CadCommand {
    static let names = ["POINTCLOUDDESELECT", "PCDESELECT", "DESELECTPOINTS"]
    static let title = "Deselect Cloud Points"
    static let help = "Clears the point cloud selection"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.viewState.cloudSelection = PointCloudVolume(); ctx.log("Point selection cleared."); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// A command that needs a point selection first.
private func requireSelection(_ ctx: CommandContext) -> Bool {
    if ctx.viewState.cloudSelection.isEmpty { ctx.error("No cloud points are selected: use Select Points (POINTCLOUDSELECT) first."); return false }
    return true
}

final class PointCloudDeletePointsCommand: CadCommand {
    static let names = ["POINTCLOUDDELETEPOINTS", "PCDELETE", "DELETEPOINTS"]
    static let title = "Delete Cloud Points"
    static let help = "Removes the selected points from their clouds (a volume crop; Uncrop restores them)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard requireSelection(ctx) else { return .done }
        ctx.document.commands.cropCloudSelection(keep: false)
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudKeepPointsCommand: CadCommand {
    static let names = ["POINTCLOUDKEEPPOINTS", "PCKEEP", "KEEPPOINTS"]
    static let title = "Keep Only Selected Points"
    static let help = "Crops each cloud to the selected points (Uncrop restores the rest)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard requireSelection(ctx) else { return .done }
        ctx.document.commands.cropCloudSelection(keep: true)
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudPointsToLayerCommand: CadCommand {
    static let names = ["POINTCLOUDPOINTSTOLAYER", "PCTOLAYER", "POINTSTOLAYER"]
    static let title = "Cloud Points to Layer"
    static let help = "Moves the selected points to a layer as a new point cloud over the same file (the original cloud loses them)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard requireSelection(ctx) else { return .done }
        return .prompt(Prompt(message: "Enter layer for the selected points", kind: .text, defaultValue: ctx.project.currentLayer))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .text(let t) where !t.trimmingCharacters(in: .whitespaces).isEmpty: ctx.document.commands.splitCloudSelection(layer: t.trimmingCharacters(in: .whitespaces), name: nil)
        case .enter: ctx.document.commands.splitCloudSelection(layer: ctx.project.currentLayer, name: nil)
        default: break
        }
        return .done
    }
}

final class PointCloudSplitPointsCommand: CadCommand {
    static let names = ["POINTCLOUDSPLITPOINTS", "PCSPLIT", "SPLITPOINTS"]
    static let title = "Split Cloud Points"
    static let help = "Makes a new point cloud of the selected points over the same file (the original cloud loses them)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard requireSelection(ctx) else { return .done }
        return .prompt(Prompt(message: "Enter a name for the new point cloud", kind: .text, defaultValue: "Selection"))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .text(let t) where !t.trimmingCharacters(in: .whitespaces).isEmpty: ctx.document.commands.splitCloudSelection(layer: nil, name: t.trimmingCharacters(in: .whitespaces))
        case .enter: ctx.document.commands.splitCloudSelection(layer: nil, name: "Selection")
        default: break
        }
        return .done
    }
}

final class PointCloudClassifySelectionCommand: CadCommand {
    static let names = ["POINTCLOUDCLASSIFYSELECTION", "PCCLASSIFYSELECTION", "CLASSIFYPOINTS"]
    static let title = "Classify Selected Points"
    static let help = "Assigns a classification (ground, building, vegetation, water, road, noise… or a code) to the selected points; the region applies on top of the file"
    private var waitingForCode = false
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard requireSelection(ctx) else { return .done }
        return .prompt(Prompt(message: "Enter class to assign to the selected points", kind: .keyword, options: PointCloudClassifyRegionCommand.classOptions.map { PromptOption($0.0, $0.1) }, defaultValue: "Ground"))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("C"): waitingForCode = true; return .prompt(Prompt(message: "Enter classification code (0–255)", kind: .text, defaultValue: "2"))
        case .keyword(let k):
            if let o = PointCloudClassifyRegionCommand.classOptions.first(where: { $0.0 == k }), o.2 >= 0 { ctx.document.commands.classifyCloudSelection(toClass: o.2) }
            return .done
        case .text(let t) where waitingForCode:
            guard let v = Int(t.trimmingCharacters(in: .whitespaces)), (0...255).contains(v) else { ctx.error("Enter a code from 0 to 255."); return .done }
            ctx.document.commands.classifyCloudSelection(toClass: v); return .done
        case .enter: ctx.document.commands.classifyCloudSelection(toClass: waitingForCode ? 2 : PointCloudStyle.groundClass); return .done
        default: return .done
        }
    }
}

/// POINTCLOUDCLASSES (and POINTCLOUDFILTER / POINTCLOUDDENSITY): the movable classes panel.
final class PointCloudClassesCommand: CadCommand {
    static let names = ["POINTCLOUDCLASSES", "PCCLASSES", "POINTCLOUDFILTER", "PCFILTER", "POINTCLOUDSHOW", "POINTCLOUDDENSITY", "PCDENSITY"]
    static let title = "Point Cloud Classes"
    static let help = "Opens the movable Point Cloud Classes panel: density, colour mode, show or hide classes, create classes and add the selected points to them (-POINTCLOUDFILTER and -POINTCLOUDDENSITY are the command-line versions)"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.showPointCloudClassesPanel(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// POINTCLOUDNEWCLASS: a user class by name; the selected points, if any, go into it.
final class PointCloudNewClassCommand: CadCommand {
    static let names = ["POINTCLOUDNEWCLASS", "PCNEWCLASS"]
    static let title = "New Point Cloud Class"
    static let help = "Creates a point cloud class of your own (a user code from 64 with a name and colour) and adds the selected points to it"
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Enter a name for the new point cloud class", kind: .text))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        var name = ""
        if case .text(let t) = input { name = t }
        if let def = ctx.document.commands.addPointCloudClass(name: name), !ctx.viewState.cloudSelection.isEmpty { ctx.document.commands.classifyCloudSelection(toClass: def.code) }
        return .done
    }
}

// MARK: - Acting on the selection

extension AppCommands {
    /// The visible clouds the selection touches, with the loaded point count inside each.
    func cloudsTouched(by v: PointCloudVolume) -> [(PointCloud, Int)] {
        guard !v.isEmpty else { return [] }
        let hidden = document.viewState.hiddenRefs
        return document.pointClouds.visible().compactMap { c, _ in
            guard !hidden.contains(.pointCloud(c.id)) else { return nil }
            let n = document.pointClouds.loadedPointCount(in: v, cloud: c)
            return n > 0 ? (c, n) : nil
        }
    }

    func describeCloudSelection() -> String {
        let touched = cloudsTouched(by: document.viewState.cloudSelection)
        guard !touched.isEmpty else { document.viewState.cloudSelectionSummary = "No cloud points in the selection."; return "No cloud points in the selection." }
        let total = touched.reduce(0) { $0 + $1.1 }
        document.viewState.cloudSelectionSummary = "\(PointCloudDensityCommand.format(total)) points selected (of those loaded on screen)."
        return "\(PointCloudDensityCommand.format(total)) points selected in \(touched.map { "\($0.0.name) (\(PointCloudDensityCommand.format($0.1)))" }.joined(separator: ", ")) — of the points loaded on screen."
    }

    /// Delete Points (`keep` false: an inverted volume crop) or Keep Only (`keep` true).
    func cropCloudSelection(keep: Bool) {
        let v = document.viewState.cloudSelection
        let touched = cloudsTouched(by: v)
        guard !touched.isEmpty else { document.engine.log("No cloud points in the selection."); return }
        let ids = touched.map { $0.0.id }
        document.mutate(keep ? "Keep Selected Points" : "Delete Points") { p in
            for id in ids { if let i = p.pointCloudIndex(id) { p.pointClouds[i].crops.append(PointCloudCrop(name: keep ? "Kept points" : "Deleted points", vertices: [], inverted: !keep, volume: v)) } }
        }
        document.viewState.cloudSelection = PointCloudVolume()
        let total = touched.reduce(0) { $0 + $1.1 }
        document.engine.log("\(PointCloudDensityCommand.format(total)) points \(keep ? "kept" : "deleted") in \(touched.map { $0.0.name }.joined(separator: ", ")) (a crop: Uncrop restores them).")
    }

    /// To Layer / Split: a new cloud over the same file keeping only the
    /// selected piece, on `layer` (the original's when nil) with `name`
    /// ("<cloud> – <layer>" when nil); the original cloud loses the piece.
    func splitCloudSelection(layer: String?, name: String?) {
        let v = document.viewState.cloudSelection
        let touched = cloudsTouched(by: v)
        guard !touched.isEmpty else { document.engine.log("No cloud points in the selection."); return }
        var made: [PointCloud] = []
        document.mutate(layer == nil ? "Split Cloud Points" : "Cloud Points to Layer") { p in
            for (c, _) in touched {
                guard let i = p.pointCloudIndex(c.id) else { continue }
                var piece = c
                piece.id = UUID()
                piece.layer = p.ensureLayer(layer ?? c.layer)
                piece.name = p.uniquePointCloudName(name.map { touched.count > 1 ? "\($0) (\(c.name))" : $0 } ?? "\(c.name) – \(piece.layer)")
                piece.crops.append(PointCloudCrop(name: "Selected points", vertices: [], volume: v))
                piece.drawOrder = c.drawOrder + 1
                p.pointClouds[i].crops.append(PointCloudCrop(name: "Points moved to \(piece.name)", vertices: [], inverted: true, volume: v))
                p.pointClouds.append(piece)
                made.append(piece)
            }
        }
        document.viewState.cloudSelection = PointCloudVolume()
        document.viewState.selectedRefs = made.map { .pointCloud($0.id) }
        let total = touched.reduce(0) { $0 + $1.1 }
        document.engine.log("\(PointCloudDensityCommand.format(total)) points moved to \(made.map { "\"\($0.name)\" on layer \($0.layer)" }.joined(separator: ", ")); the new cloud shares the file and the original keeps the rest.")
    }

    /// Classify Selection: a volume classification region on each touched cloud.
    func classifyCloudSelection(toClass: Int, fromClass: Int? = nil) {
        let v = document.viewState.cloudSelection
        let touched = cloudsTouched(by: v)
        guard !touched.isEmpty else { document.engine.log("No cloud points in the selection."); return }
        document.mutate("Classify Selected Points") { p in
            for (c, _) in touched {
                guard let i = p.pointCloudIndex(c.id) else { continue }
                p.pointClouds[i].classRegions.append(PointCloudClassRegion(name: p.pointCloudClassName(toClass), vertices: [], fromClass: fromClass, toClass: toClass, volume: v))
                if p.pointClouds[i].style.colorMode != .classification { p.pointClouds[i].style.colorMode = .classification }
            }
        }
        document.viewState.cloudSelection = PointCloudVolume()
        let name = document.project.pointCloudClassName(toClass)
        let total = touched.reduce(0) { $0 + $1.1 }
        document.engine.log("\(PointCloudDensityCommand.format(total)) points in \(touched.map { $0.0.name }.joined(separator: ", ")) classified as \(name) (\(toClass)). Export bakes the regions into the file.")
    }
}
