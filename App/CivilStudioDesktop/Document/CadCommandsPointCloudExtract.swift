import Foundation
import AppKit
import CivilCore

// Extraction from point clouds (Civil 3D's Extract Edge / Corner / Center
// Line, Trimble's feature extraction), COGO points from cloud picks, export
// and ground classification.

/// Shared pick-on-cloud helpers.
enum PointCloudPick {
    /// The cloud under the cursor (loaded, visible), nearest first.
    static func clouds(at w: Point2D, _ ctx: CommandContext) -> [PointCloud] {
        let p = ctx.project
        return p.pointClouds.filter { c in !c.isUnloaded && p.isLayerVisible(c.layer) && (c.bounds(drawingUnit: p.linearUnit)?.expanded(by: 1).contains(w) ?? false) }
    }

    /// Nearest cloud point to a pick (drawing space) within `tolerance`.
    static func nearest(to w: Point2D, tolerance: Double, _ ctx: CommandContext) -> (PointCloud, Point3D)? {
        var best: (PointCloud, Point3D, Double)? = nil
        for c in clouds(at: w, ctx) {
            if let q = ctx.document.pointClouds.nearestPoint(to: w, in: c, tolerance: tolerance) {
                let d = q.plan.distance(to: w)
                if best == nil || d < best!.2 { best = (c, q, d) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Points of every cloud within `radius` of a pick, in drawing space.
    static func neighbourhood(of w: Point2D, radius: Double, _ ctx: CommandContext) -> [Point3D] {
        var out: [Point3D] = []
        for c in clouds(at: w, ctx) { out += ctx.document.pointClouds.points(near: w, radius: radius, in: c) }
        return out
    }

    static func tolerance(_ ctx: CommandContext) -> Double { max(ctx.engine.pickTolerance, 0.05) }
}

extension Bounds2D {
    func contains(_ p: Point2D) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
}

/// POINTCLOUDCREATEPOINT: COGO points from picked cloud points.
final class PointCloudPointCommand: CadCommand {
    static let names = ["POINTCLOUDCREATEPOINT", "PCPOINT", "POINTSFROMCLOUD"]
    static let title = "Points from Point Cloud"
    static let help = "Creates COGO points at picked point cloud points (elevation from the cloud)"
    private var description = "PC"
    private var count = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return .prompt(Prompt(message: "Enter point description", kind: .text, defaultValue: description))
    }

    private func pointPrompt() -> CommandStep { .prompt(Prompt(message: "Specify a point on the cloud (Return to finish)", kind: .point(base: nil))) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .text(let t): if !t.isEmpty { description = t }; return pointPrompt()
        case .point(let w):
            guard let (_, q) = PointCloudPick.nearest(to: w, tolerance: PointCloudPick.tolerance(ctx) * 3, ctx) else { ctx.error("No cloud point near \(ctx.fmt(w.x)),\(ctx.fmt(w.y))."); return pointPrompt() }
            let n = ctx.document.commands.addCloudPoint(q, description: description)
            count += 1
            ctx.log(String(format: "Point %d at E %.3f  N %.3f  Z %.3f.", n, q.x, q.y, q.z))
            return pointPrompt()
        case .enter: if count > 0 { ctx.log("\(count) point(s) created from the cloud.") }; return .done
        default: return .done
        }
    }
}

/// Neighbourhood radius shared by the extraction commands.
private enum ExtractDefaults {
    static var radius: Double = 0
    static func radius(_ ctx: CommandContext) -> Double { radius > 0 ? radius : (ctx.project.linearUnit.isMetric ? 0.6 : 2) }
}

/// POINTCLOUDEXTRACTEDGE: the line where two planes meet, as a superline.
final class PointCloudExtractEdgeCommand: CadCommand {
    static let names = ["POINTCLOUDEXTRACTEDGE", "PCEDGE", "EXTRACTEDGE"]
    static let title = "Extract Edge from Point Cloud"
    static let help = "Fits the two dominant planes around a picked point and draws their intersection line as a superline (curb lines, building edges)"
    private enum Stage { case point, radius }
    private var stage = Stage.point

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return prompt(ctx)
    }
    private func prompt(_ ctx: CommandContext) -> CommandStep {
        stage = .point
        return .prompt(Prompt(message: "Specify a point on the edge", kind: .point(base: nil), options: [PromptOption("R", "Radius")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.point, .keyword("R")): stage = .radius; return .prompt(Prompt(message: "Enter search radius", kind: .distance(base: nil), defaultValue: ctx.fmt(ExtractDefaults.radius(ctx))))
        case (.radius, .number(let r)) where r > 0: ExtractDefaults.radius = r; return prompt(ctx)
        case (.point, .point(let w)):
            let r = ExtractDefaults.radius(ctx)
            let pts = PointCloudPick.neighbourhood(of: w, radius: r, ctx)
            guard pts.count >= 20 else { ctx.error("Only \(pts.count) cloud points within \(ctx.fmt(r)); pick on the cloud or raise the Radius."); return prompt(ctx) }
            let tol = r / 40
            guard let edge = PointCloudExtraction.extractEdge(pts, tolerance: tol) else { ctx.error("No two planes meet there (\(pts.count) points). Try a larger radius or a clearer edge."); return prompt(ctx) }
            let name = ctx.document.commands.addCloudFeatureLine([edge.start, edge.end], name: "Edge")
            let a1 = acos(min(1, abs(edge.planes.0.normal.dot(edge.planes.1.normal)))) * 180 / .pi
            ctx.log(String(format: "Superline %@: edge %.3f long from %.3f,%.3f,%.3f to %.3f,%.3f,%.3f; planes meet at %.1f° (%d + %d points).", name, edge.length, edge.start.x, edge.start.y, edge.start.z, edge.end.x, edge.end.y, edge.end.z, a1, edge.planes.0.inliers, edge.planes.1.inliers))
            return prompt(ctx)
        case (_, .enter): return .done
        default: return .done
        }
    }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, stage == .point else { return [] }
        return [.entity(DrawingEntity(geometry: .circle(center: c, radius: ExtractDefaults.radius(ctx))))]
    }
}

/// POINTCLOUDEXTRACTCORNER: the point where three planes meet, as a COGO point.
final class PointCloudExtractCornerCommand: CadCommand {
    static let names = ["POINTCLOUDEXTRACTCORNER", "PCCORNER", "EXTRACTCORNER"]
    static let title = "Extract Corner from Point Cloud"
    static let help = "Fits the three dominant planes around a picked point and creates a COGO point at their intersection"
    private enum Stage { case point, radius }
    private var stage = Stage.point

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return prompt(ctx)
    }
    private func prompt(_ ctx: CommandContext) -> CommandStep {
        stage = .point
        return .prompt(Prompt(message: "Specify a point near the corner", kind: .point(base: nil), options: [PromptOption("R", "Radius")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.point, .keyword("R")): stage = .radius; return .prompt(Prompt(message: "Enter search radius", kind: .distance(base: nil), defaultValue: ctx.fmt(ExtractDefaults.radius(ctx))))
        case (.radius, .number(let r)) where r > 0: ExtractDefaults.radius = r; return prompt(ctx)
        case (.point, .point(let w)):
            let r = ExtractDefaults.radius(ctx)
            let pts = PointCloudPick.neighbourhood(of: w, radius: r, ctx)
            guard pts.count >= 24 else { ctx.error("Only \(pts.count) cloud points within \(ctx.fmt(r)); pick on the cloud or raise the Radius."); return prompt(ctx) }
            guard let corner = PointCloudExtraction.extractCorner(pts, tolerance: r / 40) else { ctx.error("No three planes meet there (\(pts.count) points)."); return prompt(ctx) }
            let n = ctx.document.commands.addCloudPoint(corner.point, description: "CORNER")
            ctx.log(String(format: "Point %d at the corner: E %.3f  N %.3f  Z %.3f (planes of %d, %d and %d points).", n, corner.point.x, corner.point.y, corner.point.z, corner.planes[0].inliers, corner.planes[1].inliers, corner.planes[2].inliers))
            return prompt(ctx)
        case (_, .enter): return .done
        default: return .done
        }
    }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, stage == .point else { return [] }
        return [.entity(DrawingEntity(geometry: .circle(center: c, radius: ExtractDefaults.radius(ctx))))]
    }
}

/// POINTCLOUDEXTRACTCENTERLINE: the axis of a pole or pipe, as a superline.
final class PointCloudExtractCenterLineCommand: CadCommand {
    static let names = ["POINTCLOUDEXTRACTCENTERLINE", "PCCENTERLINE", "EXTRACTCENTERLINE"]
    static let title = "Extract Center Line from Point Cloud"
    static let help = "Fits a cylinder to the cloud around a picked point (pole, pipe, tree trunk) and draws its axis as a superline, reporting the diameter"
    private enum Stage { case point, radius }
    private var stage = Stage.point

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return prompt(ctx)
    }
    private func prompt(_ ctx: CommandContext) -> CommandStep {
        stage = .point
        return .prompt(Prompt(message: "Specify a point on the cylinder", kind: .point(base: nil), options: [PromptOption("R", "Radius")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.point, .keyword("R")): stage = .radius; return .prompt(Prompt(message: "Enter search radius", kind: .distance(base: nil), defaultValue: ctx.fmt(ExtractDefaults.radius(ctx))))
        case (.radius, .number(let r)) where r > 0: ExtractDefaults.radius = r; return prompt(ctx)
        case (.point, .point(let w)):
            let r = ExtractDefaults.radius(ctx)
            let pts = PointCloudPick.neighbourhood(of: w, radius: r, ctx)
            guard pts.count >= 12 else { ctx.error("Only \(pts.count) cloud points within \(ctx.fmt(r)); pick on the cloud or raise the Radius."); return prompt(ctx) }
            guard let cyl = PointCloudExtraction.extractCylinder(pts, tolerance: r / 40), cyl.length > 1e-6 else { ctx.error("No cylinder fits there (\(pts.count) points)."); return prompt(ctx) }
            let name = ctx.document.commands.addCloudFeatureLine([cyl.start, cyl.end], name: "Center Line")
            ctx.log(String(format: "Superline %@: axis %.3f long, diameter %.3f (fit rms %.3f), from %.3f,%.3f,%.3f to %.3f,%.3f,%.3f.", name, cyl.length, cyl.radius * 2, cyl.rms, cyl.start.x, cyl.start.y, cyl.start.z, cyl.end.x, cyl.end.y, cyl.end.z))
            return prompt(ctx)
        case (_, .enter): return .done
        default: return .done
        }
    }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, stage == .point else { return [] }
        return [.entity(DrawingEntity(geometry: .circle(center: c, radius: ExtractDefaults.radius(ctx))))]
    }
}

final class PointCloudExportCommand: CadCommand {
    static let names = ["POINTCLOUDEXPORT", "PCEXPORT"]
    static let title = "Export Point Cloud"
    static let help = "Writes a point cloud (inside its crops) to LAS, COPC or PNEZD text"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        ctx.document.commands.present(.exportPointCloud(ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudClassifyGroundCommand: CadCommand {
    static let names = ["POINTCLOUDCLASSIFYGROUND", "PCCLASSIFYGROUND", "CLASSIFYGROUND"]
    static let title = "Classify Ground"
    static let help = "Classifies cloud points within a tolerance of a ground surface as Ground (2), writing a new COPC file"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        guard !ctx.project.surfaces.isEmpty else { ctx.error("Create a ground surface first (CREATESURFACEFROMPOINTCLOUD)."); return .done }
        ctx.document.commands.present(.classifyPointCloud(ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
