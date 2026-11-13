import Foundation
import CivilCore

// Point cloud display filters by classification and manual classification
// regions (ReCap's classify-selection; Civil 3D filters its clouds by class).

private func pickedCloudID(_ ctx: CommandContext) -> UUID? {
    if let id = ctx.pickFirst.compactMap({ r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }).first { ctx.viewState.selectedRefs = []; return id }
    if ctx.project.pointClouds.count == 1 { return ctx.project.pointClouds[0].id }
    return nil
}

/// POINTCLOUDFILTER: All / Ground / Nonground / Show classes / Hide classes / List.
final class PointCloudFilterCommand: CadCommand {
    static let names = ["-POINTCLOUDFILTER", "-PCFILTER", "-POINTCLOUDSHOW"]
    static let title = "Point Cloud Filter (command line)"
    static let help = "Shows all points, ground only, non-ground only, or a chosen set of classification codes"
    private enum Stage { case select, option, show, hide }
    private var stage = Stage.select
    private var cloudID: UUID?
    var initialFilter: PointCloudStyle.ClassFilter?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        if let id = pickedCloudID(ctx) { cloudID = id; return afterSelect(ctx) }
        stage = .select
        return .prompt(Prompt(message: "Select point cloud", kind: .pick))
    }

    private func afterSelect(_ ctx: CommandContext) -> CommandStep {
        if let f = initialFilter, let id = cloudID { ctx.document.commands.setPointCloudClassFilter(id, f); return .done }
        stage = .option
        let current = cloudID.flatMap { ctx.project.pointCloud(id: $0) }?.style.classFilter.rawValue ?? ""
        return .prompt(Prompt(message: "Enter filter option (now: \(current))", kind: .keyword, options: [PromptOption("A", "All"), PromptOption("G", "Ground"), PromptOption("N", "Nonground"), PromptOption("S", "Show classes"), PromptOption("H", "Hide classes"), PromptOption("L", "List")], defaultValue: "All"))
    }

    private func codes(_ t: String) -> [Int] {
        t.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (0...255).contains($0) }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .pick(.pointCloud(let id), _)): cloudID = id; return afterSelect(ctx)
        case (.select, .pick): ctx.error("That is not a point cloud."); return .done
        case (.option, .keyword("A")), (.option, .enter): if let id = cloudID { ctx.document.commands.setPointCloudClassFilter(id, .all) }; return .done
        case (.option, .keyword("G")): if let id = cloudID { ctx.document.commands.setPointCloudClassFilter(id, .ground) }; return .done
        case (.option, .keyword("N")): if let id = cloudID { ctx.document.commands.setPointCloudClassFilter(id, .nonGround) }; return .done
        case (.option, .keyword("S")): stage = .show; return .prompt(Prompt(message: "Enter classification codes to show (e.g. 2,6)", kind: .text))
        case (.option, .keyword("H")): stage = .hide; return .prompt(Prompt(message: "Enter classification codes to hide (e.g. 7,18)", kind: .text))
        case (.option, .keyword("L")):
            if let id = cloudID, let c = ctx.project.pointCloud(id: id) {
                let hidden = c.style.hiddenClasses.sorted()
                ctx.log("\(c.name): \(c.style.classFilter.rawValue)" + (hidden.isEmpty ? "" : "; hidden codes: " + hidden.map { "\($0) \(PointCloudStyle.classificationNames[$0] ?? "")" }.joined(separator: ", ")) + (c.classRegions.isEmpty ? "" : "; \(c.classRegions.count) classification region(s)"))
            }
            return afterSelect(ctx)
        case (.show, .text(let t)):
            let keep = Set(codes(t))
            guard let id = cloudID, let c = ctx.project.pointCloud(id: id), !keep.isEmpty else { ctx.error("No classification codes given."); return .done }
            var st = c.style; st.hiddenClasses = Set((0..<256).filter { !keep.contains($0) })
            ctx.document.commands.setPointCloudStyle(id, st)
            ctx.log("\(c.name): showing classes " + keep.sorted().map(String.init).joined(separator: ", ") + ".")
            return .done
        case (.hide, .text(let t)):
            let hide = codes(t)
            guard let id = cloudID, let c = ctx.project.pointCloud(id: id), !hide.isEmpty else { ctx.error("No classification codes given."); return .done }
            var st = c.style; st.hiddenClasses.formUnion(hide)
            ctx.document.commands.setPointCloudStyle(id, st)
            ctx.log("\(c.name): hiding classes " + st.hiddenClasses.sorted().map(String.init).joined(separator: ", ") + ".")
            return .done
        case (_, .enter): return .done
        default: return .done
        }
    }
}

/// -POINTCLOUDCLASSIFY: assign a class to the points inside a drawn region, from the command line
/// (POINTCLOUDCLASSIFY opens the Classify Point Cloud panel).
final class PointCloudClassifyRegionCommand: CadCommand {
    static let names = ["-POINTCLOUDCLASSIFY", "-PCCLASSIFY", "-CLASSIFYREGION"]
    static let title = "Classify Point Cloud Region (command line)"
    static let help = "Assigns a classification (ground, building, vegetation, water, road, noise… or a code) to the cloud points inside a polygon, rectangle or the current crops, optionally only from one class or within an elevation range; regions apply on top of the file"
    private enum Stage { case select, cls, code, shape, rect1, rect2, polygon, from, fromCode, zmin, zmax }
    private var stage = Stage.select
    private var cloudID: UUID?
    private var toClass = 2
    private var fromClass: Int?
    private var pts: [Point2D] = []
    private var zLow: Double?

    static let classOptions: [(String, String, Int)] = [("G", "Ground", 2), ("B", "Building", 6), ("V", "Vegetation", 5), ("W", "Water", 9), ("R", "Road", 11), ("N", "Noise", 7), ("U", "Unclassified", 1), ("C", "Code", -1)]

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        if let id = pickedCloudID(ctx) { cloudID = id; return classPrompt() }
        stage = .select
        return .prompt(Prompt(message: "Select point cloud", kind: .pick))
    }

    private func classPrompt() -> CommandStep {
        stage = .cls
        return .prompt(Prompt(message: "Enter class to assign", kind: .keyword, options: PointCloudClassifyRegionCommand.classOptions.map { PromptOption($0.0, $0.1) } + [PromptOption("X", "Remove last"), PromptOption("CL", "Clear all")], defaultValue: "Ground"))
    }

    private func shapePrompt() -> CommandStep {
        stage = .shape
        let name = PointCloudStyle.classificationNames[toClass] ?? "Class \(toClass)"
        return .prompt(Prompt(message: "\(name): define the region", kind: .keyword, options: [PromptOption("P", "Polygonal"), PromptOption("R", "Rectangular"), PromptOption("C", "Crops"), PromptOption("E", "Elevation only"), PromptOption("F", "From class")], defaultValue: "Polygonal"))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .pick(.pointCloud(let id), _)): cloudID = id; return classPrompt()
        case (.select, .pick): ctx.error("That is not a point cloud."); return .done
        case (.cls, .keyword("X")): if let id = cloudID { ctx.document.commands.removePointCloudClassRegion(id, nil); ctx.log("Last classification region removed.") }; return .done
        case (.cls, .keyword("CL")): if let id = cloudID { ctx.document.commands.clearPointCloudClassRegions(id); ctx.log("Classification regions cleared.") }; return .done
        case (.cls, .keyword("C")): stage = .code; return .prompt(Prompt(message: "Enter classification code (0–255)", kind: .text, defaultValue: "\(toClass)"))
        case (.cls, .keyword(let k)):
            if let o = PointCloudClassifyRegionCommand.classOptions.first(where: { $0.0 == k }), o.2 >= 0 { toClass = o.2 }
            return shapePrompt()
        case (.cls, .enter): toClass = 2; return shapePrompt()
        case (.code, .text(let t)):
            guard let v = Int(t.trimmingCharacters(in: .whitespaces)), (0...255).contains(v) else { ctx.error("Enter a code from 0 to 255."); return classPrompt() }
            toClass = v; return shapePrompt()
        case (.shape, .keyword("F")): stage = .from; return .prompt(Prompt(message: "Only reclassify points of class (code, or Return for any)", kind: .text, defaultValue: fromClass.map(String.init) ?? ""))
        case (.from, .text(let t)):
            let s = t.trimmingCharacters(in: .whitespaces)
            fromClass = s.isEmpty ? nil : Int(s)
            return shapePrompt()
        case (.from, .enter): fromClass = nil; return shapePrompt()
        case (.shape, .keyword("P")), (.shape, .enter): stage = .polygon; pts = []; return .prompt(Prompt(message: "Specify first point of the region", kind: .point(base: nil)))
        case (.shape, .keyword("R")): stage = .rect1; return .prompt(Prompt(message: "Specify first corner", kind: .point(base: nil)))
        case (.shape, .keyword("E")):
            guard let id = cloudID, let c = ctx.project.pointCloud(id: id), let b = c.bounds(drawingUnit: ctx.project.linearUnit) else { return .done }
            pts = [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)]
            stage = .zmin; return .prompt(Prompt(message: "Specify minimum elevation", kind: .distance(base: nil)))
        case (.shape, .keyword("C")):
            guard let id = cloudID, let c = ctx.project.pointCloud(id: id) else { return .done }
            let crops = c.crops.filter { $0.isEnabled && !$0.inverted && $0.vertices.count >= 3 }
            guard !crops.isEmpty else { ctx.error("The cloud has no (non-inverted) crop to use as a region."); return shapePrompt() }
            for crop in crops { add(crop.vertices, minZ: crop.minZ, maxZ: crop.maxZ, ctx) }
            return .done
        case (.rect1, .point(let p)): pts = [p]; stage = .rect2; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p)))
        case (.rect2, .point(let p)):
            let a = pts[0]
            pts = [a, Point2D(x: p.x, y: a.y), p, Point2D(x: a.x, y: p.y)]
            stage = .zmin; return .prompt(Prompt(message: "Specify minimum elevation or press Return for none", kind: .distance(base: nil)))
        case (.polygon, .point(let p)): pts.append(p); return .prompt(Prompt(message: "Specify next point or press Return to finish", kind: .point(base: p), options: [PromptOption("U", "Undo")]))
        case (.polygon, .keyword("U")): if !pts.isEmpty { pts.removeLast() }; return .prompt(Prompt(message: "Specify next point", kind: .point(base: pts.last)))
        case (.polygon, .enter):
            guard pts.count >= 3 else { ctx.error("A region needs at least three points."); return .done }
            stage = .zmin; return .prompt(Prompt(message: "Specify minimum elevation or press Return for none", kind: .distance(base: nil)))
        case (.zmin, .number(let z)): zLow = z; stage = .zmax; return .prompt(Prompt(message: "Specify maximum elevation or press Return for none", kind: .distance(base: nil)))
        case (.zmin, .enter): add(pts, minZ: nil, maxZ: nil, ctx); return .done
        case (.zmax, .number(let z)): add(pts, minZ: min(zLow ?? z, z), maxZ: max(zLow ?? z, z), ctx); return .done
        case (.zmax, .enter): add(pts, minZ: zLow, maxZ: nil, ctx); return .done
        case (_, .enter): return .done
        default: return .done
        }
    }

    private func add(_ vertices: [Point2D], minZ: Double?, maxZ: Double?, _ ctx: CommandContext) {
        guard let id = cloudID, let c = ctx.project.pointCloud(id: id) else { return }
        let r = PointCloudClassRegion(vertices: vertices, minZ: minZ, maxZ: maxZ, fromClass: fromClass, toClass: toClass)
        ctx.document.commands.addPointCloudClassRegion(id, r)
        if c.style.colorMode != .classification {
            var st = c.style; st.colorMode = .classification
            ctx.document.commands.setPointCloudStyle(id, st)
        }
        let z = minZ == nil && maxZ == nil ? "" : String(format: " between %@ and %@", minZ.map(ctx.fmt) ?? "−∞", maxZ.map(ctx.fmt) ?? "+∞")
        ctx.log("\(c.name): \(vertices.count)-vertex region classified as \(r.name) (\(toClass))\(z)" + (fromClass.map { ", from class \($0) only" } ?? "") + "; \(c.classRegions.count + 1) region(s). Export bakes the regions into the file.")
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        switch stage {
        case .rect2: let a = pts[0]; return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
        case .polygon where !pts.isEmpty: return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
        default: return []
        }
    }
}
