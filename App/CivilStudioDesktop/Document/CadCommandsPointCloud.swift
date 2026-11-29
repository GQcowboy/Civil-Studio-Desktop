import Foundation
import AppKit
import CivilCore

// Point cloud commands (Civil 3D's Point Cloud panel: POINTCLOUDATTACH,
// Point Cloud Manager, crop rectangular/polygonal/circular, uncrop, style,
// density). The cloud itself lives in a COPC file; see PointCloudCache.

/// The point budget shared by the views (points drawn per frame).
enum PointCloudSettings {
    static let budgetKey = "pointBudget"
    static var budget: Int {
        get { let v = UserDefaults.standard.integer(forKey: budgetKey); return v > 0 ? v : 5_000_000 }
        set { UserDefaults.standard.set(newValue, forKey: budgetKey) }
    }
    static let budgetChoices = [1_000_000, 2_000_000, 5_000_000, 10_000_000, 20_000_000]
}

final class PointCloudAttachCommand: CadCommand {
    static let names = ["POINTCLOUDATTACH", "PCATTACH", "ATTACHPOINTCLOUD", "POINTCLOUD", "PC"]
    static let title = "Attach Point Cloud"
    static let help = "Attaches a LAS/LAZ/COPC point cloud, indexing it into a COPC octree next to the drawing"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.attachPointCloud(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudManagerCommand: CadCommand {
    static let names = ["POINTCLOUDMANAGER", "PCMANAGER", "PCM"]
    static let title = "Point Cloud Manager"
    static let help = "Opens the Point Cloud Manager (status, unload, reload, detach, style)"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.pointCloudManager); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Shared "select a point cloud" step.
private func pickedCloud(_ ctx: CommandContext) -> UUID? {
    if let id = ctx.pickFirst.compactMap({ r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }).first { ctx.viewState.selectedRefs = []; return id }
    if ctx.project.pointClouds.count == 1 { return ctx.project.pointClouds[0].id }
    return nil
}

final class PointCloudCropCommand: CadCommand {
    static let names = ["POINTCLOUDCROP", "PCCROP"]
    static let title = "Crop Point Cloud"
    static let help = "Crops the point clouds, all of them: Rectangular, Polygonal or Circular boundary, Invert the last crop, or turn crops ON/OFF"
    private var cloudID: UUID?
    private enum Stage { case select, option, rect1, rect2, polygon, center, radius, zmin, zmax }
    private var stage = Stage.select
    private var pts: [Point2D] = []
    private var initialKind: String?
    private var zLow = 0.0

    private var optionPrompt: CommandStep {
        stage = .option
        return .prompt(Prompt(message: "Enter crop option", kind: .keyword, options: [PromptOption("R", "Rectangular"), PromptOption("P", "Polygonal"), PromptOption("C", "Circular"), PromptOption("E", "Elevation"), PromptOption("I", "Invert"), PromptOption("ON", "ON"), PromptOption("OFF", "OFF")], defaultValue: "Rectangular"))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        // A boundary crops every cloud, so there is none to choose: one that is selected only says where the
        // elevations to offer come from.
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point cloud to crop."); return .done }
        cloudID = pickedCloud(ctx)
        return afterSelect()
    }

    private func afterSelect() -> CommandStep {
        if let k = initialKind { return kind(k) }
        return optionPrompt
    }

    private func kind(_ k: String) -> CommandStep {
        switch k {
        case "P": stage = .polygon; pts = []; return .prompt(Prompt(message: "Specify first point of crop polygon", kind: .point(base: nil)))
        case "C": stage = .center; return .prompt(Prompt(message: "Specify center of crop circle", kind: .point(base: nil)))
        case "E": stage = .zmin; return .prompt(Prompt(message: "Specify minimum elevation to keep", kind: .distance(base: nil)))
        default: stage = .rect1; return .prompt(Prompt(message: "Specify first corner of crop rectangle", kind: .point(base: nil)))
        }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .pick(.pointCloud(let id), _)): cloudID = id; return afterSelect()
        case (.select, .pick): ctx.error("That is not a point cloud."); return .done
        case (.option, .keyword("R")), (.option, .enter): return kind("R")
        case (.option, .keyword("P")): return kind("P")
        case (.option, .keyword("C")): return kind("C")
        case (.option, .keyword("E")): return kind("E")
        case (.zmin, .number(let z)): zLow = z; stage = .zmax; return .prompt(Prompt(message: "Specify maximum elevation to keep", kind: .distance(base: nil)))
        case (.zmax, .number(let z)):
            // Elevation limits over everything: a rectangle round all the clouds, with the limits.
            var all: Bounds2D?
            for c in ctx.project.pointClouds { all = Bounds2D.union(all, c.bounds(drawingUnit: ctx.project.linearUnit)) }
            guard let b = all?.expanded(by: 1) else { return .done }
            let lo = min(zLow, z), hi = max(zLow, z)
            add(PointCloudCrop(name: "Elevation", vertices: [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], minZ: lo, maxZ: hi), ctx); return .done
        case (.option, .keyword("I")): invert(ctx); return .done
        case (.option, .keyword("ON")): toggle(true, ctx); return .done
        case (.option, .keyword("OFF")): toggle(false, ctx); return .done
        case (.rect1, .point(let p)): pts = [p]; stage = .rect2; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p)))
        case (.rect2, .point(let p)):
            let a = pts[0]
            add(PointCloudCrop(name: "Rectangular", vertices: [a, Point2D(x: p.x, y: a.y), p, Point2D(x: a.x, y: p.y)]), ctx); return .done
        case (.polygon, .point(let p)):
            pts.append(p)
            return .prompt(Prompt(message: "Specify next point or press Return to finish", kind: .point(base: p), options: [PromptOption("U", "Undo")]))
        case (.polygon, .keyword("U")): if !pts.isEmpty { pts.removeLast() }; return .prompt(Prompt(message: "Specify next point", kind: .point(base: pts.last)))
        case (.polygon, .enter):
            guard pts.count >= 3 else { ctx.error("A crop polygon needs at least three points."); return .done }
            add(PointCloudCrop(name: "Polygonal", vertices: pts), ctx); return .done
        case (.center, .point(let p)): pts = [p]; stage = .radius; return .prompt(Prompt(message: "Specify radius", kind: .distance(base: p)))
        case (.radius, .number(let r)) where r > 0: circle(r, ctx); return .done
        case (.radius, .point(let q)): circle(max(q.distance(to: pts[0]), 1e-6), ctx); return .done
        case (_, .enter): return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        switch stage {
        case .rect2: let a = pts[0]; return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
        case .polygon where pts.count >= 1: return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
        case .radius: return [.entity(DrawingEntity(geometry: .circle(center: pts[0], radius: max(c.distance(to: pts[0]), 1e-6)))), .rubber(pts[0], c)]
        default: return []
        }
    }

    private func circle(_ r: Double, _ ctx: CommandContext) {
        let c = pts[0]
        let v = (0..<48).map { i -> Point2D in let a = Double(i) / 48 * 2 * .pi; return Point2D(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        add(PointCloudCrop(name: "Circular", vertices: v), ctx)
    }

    private func add(_ crop: PointCloudCrop, _ ctx: CommandContext) {
        ctx.document.commands.addCropBoundary(crop)
        let n = ctx.project.pointClouds.count
        ctx.log("\(n == 1 ? "Point cloud" : "All \(n) point clouds") cropped (\(crop.name.lowercased()), \(crop.vertices.count) vertices). POINTCLOUDUNCROP removes it.")
    }

    private func invert(_ ctx: CommandContext) {
        guard var last = ctx.project.cropBoundaries.last else { ctx.error("No crop boundary to invert."); return }
        last.inverted.toggle()
        ctx.document.commands.updatePointCloudCrop(last.id, last)
        ctx.log("Crop inverted: showing points \(last.inverted ? "outside" : "inside") the boundary.")
    }

    private func toggle(_ on: Bool, _ ctx: CommandContext) {
        ctx.edit { p in
            var all = p.drawingCrops
            for k in all.indices where all[k].box == nil { all[k].isEnabled = on }
            p.drawingCrops = all
        }
        ctx.log(on ? "Crop boundaries on." : "Crop boundaries off.")
    }
}

final class PointCloudUncropCommand: CadCommand {
    static let names = ["POINTCLOUDUNCROP", "PCUNCROP"]
    static let title = "Uncrop Point Clouds"
    static let help = "Removes the last crop boundary (All removes every boundary, and the pieces selected out of a selected cloud); crop boxes are deleted as boxes"
    private var cloudID: UUID?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        cloudID = pickedCloud(ctx)
        return .prompt(Prompt(message: "Remove", kind: .keyword, options: [PromptOption("L", "Last"), PromptOption("A", "All")], defaultValue: "Last"))
    }

    /// Crop boxes are objects of their own: uncropping leaves them.
    private func boxesNote(_ ctx: CommandContext) -> String {
        let n = ctx.project.cropBoxes.count
        return n == 0 ? "" : " The drawing's \(n) crop box\(n == 1 ? "" : "es") still crop\(n == 1 ? "s" : ""): select a box and press Delete to remove it."
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("A"):
            let n = ctx.project.cropBoundaries.count, own = ctx.project.pointCloud(id: cloudID)?.ownCrops.count ?? 0
            ctx.document.commands.clearPointCloudCrops(cloudID)
            ctx.log("\(n) crop boundar\(n == 1 ? "y" : "ies") removed" + (own > 0 ? ", and \(own) piece\(own == 1 ? "" : "s") selected out of the cloud." : ".") + boxesNote(ctx))
            return .done
        case .keyword("L"), .enter:
            if ctx.project.cropBoundaries.isEmpty { ctx.log("There are no crop boundaries." + boxesNote(ctx)) }
            else { ctx.document.commands.removeLastCropBoundary(); ctx.log("Last crop boundary removed." + boxesNote(ctx)) }
            return .done
        default: return .done
        }
    }
}

final class PointCloudStyleCommand: CadCommand {
    static let names = ["POINTCLOUDSTYLE", "PCSTYLE", "POINTCLOUDCOLORMAP", "PCCOLORMAP"]
    static let title = "Point Cloud Style"
    static let help = "Colour mode (scan colour, intensity, elevation, classification, single), point size, lighting and density"
    func begin(_ ctx: CommandContext) -> CommandStep {
        if let id = pickedCloud(ctx) { ctx.document.commands.present(.pointCloudStyle(id)); return .done }
        return .prompt(Prompt(message: "Select point cloud", kind: .pick))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .pick(.pointCloud(let id), _) = input { ctx.document.commands.present(.pointCloudStyle(id)) } else if case .pick = input { ctx.error("That is not a point cloud.") }
        return .done
    }
}

final class PointCloudDensityCommand: CadCommand {
    static let names = ["-POINTCLOUDDENSITY", "-PCDENSITY"]
    static let title = "Point Cloud Density (command line)"
    static let help = "Percentage of the point budget each cloud may draw (POINTCLOUDDENSITY)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        let current = ctx.project.pointClouds.first?.style.density ?? 1
        return .prompt(Prompt(message: "Enter point cloud density (1–100 %)", kind: .distance(base: nil), defaultValue: String(format: "%.0f", current * 100)))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .number(let v) = input else { return .done }
        let d = max(1, min(100, v)) / 100
        for c in ctx.project.pointClouds { ctx.document.commands.setPointCloudDensity(c.id, d) }
        ctx.log(String(format: "Point cloud density %.0f %% of a %@-point budget.", d * 100, PointCloudDensityCommand.format(PointCloudSettings.budget)))
        return .done
    }
    static func format(_ n: Int) -> String { n >= 1_000_000 ? "\(n / 1_000_000) M" : "\(n)" }
}

final class PointCloudSurfaceCommand: CadCommand {
    static let names = ["CREATESURFACEFROMPOINTCLOUD", "PCSURFACE", "POINTCLOUDSURFACE"]
    static let title = "Create Surface from Point Cloud"
    static let help = "Builds a TIN surface from a point cloud: grid sampling, ground classification or an automatic ground filter"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing. Use POINTCLOUDATTACH first."); return .done }
        ctx.document.commands.present(.createSurfaceFromPointCloud(pickedCloud(ctx)))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudReloadCommand: CadCommand {
    static let names = ["POINTCLOUDRELOAD", "PCRELOAD"]
    static let title = "Reload Point Clouds"
    static let help = "Re-reads every point cloud file"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.reloadPointCloud(nil); ctx.log("Point clouds reloaded."); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudDetachCommand: CadCommand {
    static let names = ["POINTCLOUDDETACH", "PCDETACH"]
    static let title = "Detach Point Cloud"
    static let help = "Removes a point cloud from the drawing (the COPC file stays on disk)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        if let id = pickedCloud(ctx) { ctx.document.commands.detachPointCloud(id); return .done }
        return .prompt(Prompt(message: "Select point cloud to detach", kind: .pick))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .pick(.pointCloud(let id), _) = input { ctx.document.commands.detachPointCloud(id) } else if case .pick = input { ctx.error("That is not a point cloud.") }
        return .done
    }
}
