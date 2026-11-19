import Foundation
import AppKit
import CivilCore

// The commands and actions behind three point cloud tools: the Classify Point
// Cloud panel, the Feature Extraction panel (a catalog of algorithms) and the
// FF/FL floor flatness report of an area picked in the plan view.

// MARK: - Classification

/// What the Classify Point Cloud panel is set to while a region is drawn.
struct PendingCloudClassify {
    var cloudID: UUID
    var toClass: Int
    var fromClass: Int?
    var minZ: Double?
    var maxZ: Double?
    var rectangle: Bool
}

/// POINTCLOUDCLASSIFY: the Classify Point Cloud panel.
final class PointCloudClassifyPanelCommand: CadCommand {
    static let names = ["POINTCLOUDCLASSIFY", "PCCLASSIFY", "CLASSIFYREGION", "CLASSIFYPOINTCLOUD"]
    static let title = "Classify Point Cloud"
    static let help = "Opens the Classify Point Cloud panel: pick a class, then give it the selected points, a polygon or rectangle drawn in the plan view, the cloud's crops or the whole cloud, optionally only points of one class or within an elevation range (-POINTCLOUDCLASSIFY is the command-line version)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        ctx.document.commands.showCloudClassifyPanel()
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// PCCLASSIFYPICK: draws the regions for the Classify Point Cloud panel, one after another until Return or Escape.
final class PointCloudClassifyPickCommand: CadCommand {
    static let names = ["PCCLASSIFYPICK"]
    static let title = "Classify: Draw Region"
    static let help = "Draws a polygon or rectangle in the plan view for the class chosen in the Classify Point Cloud panel; stays active for more regions"
    private var pending: PendingCloudClassify?
    private var pts: [Point2D] = []
    private var count = 0

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard let p = ctx.viewState.pendingCloudClassify, ctx.project.pointCloud(id: p.cloudID) != nil else {
            ctx.document.commands.showCloudClassifyPanel()
            return .done
        }
        pending = p
        return first(ctx)
    }

    private func first(_ ctx: CommandContext) -> CommandStep {
        pts = []
        let name = ctx.project.pointCloudClassName(pending?.toClass ?? 0)
        return .prompt(Prompt(message: pending?.rectangle == true ? "\(name): specify first corner (Return to finish)" : "\(name): specify first point of the region (Return to finish)", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard let p = pending else { return .done }
        switch input {
        case .point(let q):
            if p.rectangle {
                guard let a = pts.first else { pts = [q]; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: q))) }
                apply([a, Point2D(x: q.x, y: a.y), q, Point2D(x: a.x, y: q.y)], ctx)
                return first(ctx)
            }
            pts.append(q)
            return .prompt(Prompt(message: "Specify next point or press Return to close the region", kind: .point(base: q), options: [PromptOption("U", "Undo")]))
        case .keyword("U"):
            if !pts.isEmpty { pts.removeLast() }
            return pts.isEmpty ? first(ctx) : .prompt(Prompt(message: "Specify next point or press Return to close the region", kind: .point(base: pts.last), options: [PromptOption("U", "Undo")]))
        case .enter:
            if !p.rectangle, pts.count >= 3 { apply(pts, ctx); return first(ctx) }
            if count > 0 { ctx.log("\(count) region\(count == 1 ? "" : "s") classified.") }
            return .done
        default:
            return .done
        }
    }

    private func apply(_ vertices: [Point2D], _ ctx: CommandContext) {
        guard let p = pending else { return }
        ctx.document.commands.classifyCloudRegion(p.cloudID, vertices: vertices, minZ: p.minZ, maxZ: p.maxZ, fromClass: p.fromClass, toClass: p.toClass)
        count += 1
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let p = pending, let a = pts.first else { return [] }
        if p.rectangle { return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
    }
}

extension AppCommands {
    func showCloudClassifyPanel() {
        cloudClassifyPanel.show { PointCloudClassifyView(document: document, viewState: document.viewState, commands: self) }
    }

    /// Gives the points of a cloud inside a polygon (and an elevation range, and of one class, when given) a class.
    func classifyCloudRegion(_ id: UUID, vertices: [Point2D], minZ: Double?, maxZ: Double?, fromClass: Int?, toClass: Int) {
        guard let c = document.project.pointCloud(id: id), vertices.count >= 3 else { return }
        let region = PointCloudClassRegion(name: document.project.pointCloudClassName(toClass), vertices: vertices, minZ: minZ, maxZ: maxZ, fromClass: fromClass, toClass: toClass)
        document.mutate("Classify Point Cloud Region") { p in
            guard let i = p.pointCloudIndex(id) else { return }
            p.pointClouds[i].classRegions.append(region)
            if p.pointClouds[i].style.colorMode != .classification { p.pointClouds[i].style.colorMode = .classification }
        }
        var limits = ""
        if minZ != nil || maxZ != nil { limits += ", elevations \(minZ.map { String(format: "%.2f", $0) } ?? "any") to \(maxZ.map { String(format: "%.2f", $0) } ?? "any")" }
        if let f = fromClass { limits += ", only points that were \(document.project.pointCloudClassName(f))" }
        document.engine.log("\(c.name): a \(vertices.count)-corner region is now \(document.project.pointCloudClassName(toClass)) (\(toClass))\(limits). Export Point Cloud writes the classes into a file.")
    }
}

// MARK: - Feature extraction

struct CloudFeatureLogEntry: Identifiable {
    let id = UUID()
    var algorithm: String
    var message: String
    var found: Bool
}

/// POINTCLOUDEXTRACT: the Feature Extraction panel.
final class PointCloudFeaturePanelCommand: CadCommand {
    static let names = ["POINTCLOUDEXTRACT", "PCEXTRACT", "EXTRACTFEATURES", "FEATUREEXTRACTION"]
    static let title = "Feature Extraction"
    static let help = "Opens the Feature Extraction panel: a list of algorithms that turn cloud points into lines and points (edges, corners, pipe and pole centre lines, flat surface outlines, spot elevations on a grid), each with its settings"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        ctx.document.commands.showCloudFeaturePanel()
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// PCFEATUREPICK: picks on the cloud for the algorithm chosen in the Feature Extraction panel, until Return or Escape.
final class PointCloudFeaturePickCommand: CadCommand {
    static let names = ["PCFEATUREPICK"]
    static let title = "Feature Extraction: Pick"
    static let help = "Runs the algorithm chosen in the Feature Extraction panel at each point picked on the cloud; stays active for more picks"
    private var algorithm: FeatureAlgorithm?
    private var values: [String: Double] = [:]

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard let run = ctx.viewState.pendingFeatureRun, let a = PointCloudFeatureCatalog.algorithm(id: run.algorithm), a.input == .pick else {
            ctx.document.commands.showCloudFeaturePanel()
            return .done
        }
        algorithm = a
        values = a.defaults(unit: ctx.project.linearUnit).merging(run.values) { _, given in given }
        return prompt()
    }

    private func prompt() -> CommandStep {
        .prompt(Prompt(message: "\(algorithm?.name ?? "Feature"): specify a point on the cloud (Return to finish)", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard let a = algorithm, case .point(let w) = input else { return .done }
        let radius = values["radius"] ?? 2
        let pts = PointCloudPick.neighbourhood(of: w, radius: radius, ctx)
        let pick = PointCloudPick.nearest(to: w, tolerance: radius, ctx)?.1
        ctx.document.commands.runCloudFeature(a, values: values, points: pts, pick: pick)
        return prompt()
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor else { return [] }
        return [.entity(DrawingEntity(geometry: .circle(center: c, radius: values["radius"] ?? 2)))]
    }
}

/// -POINTCLOUDEXTRACT: runs a feature algorithm by name from the command line: on the selected cloud points,
/// or at points picked on the cloud, with its usual settings.
final class PointCloudFeatureCLICommand: CadCommand {
    static let names = ["-POINTCLOUDEXTRACT", "-PCEXTRACT", "-EXTRACTFEATURES"]
    static let title = "Feature Extraction (command line)"
    static let help = "Runs a feature extraction algorithm named on the command line (Edge, Corner, Centre Line, Flat Surface Outline, Spot Elevations…): on the selected cloud points, or at each point picked on the cloud"
    private var algorithm: FeatureAlgorithm?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        return .prompt(Prompt(message: "Enter the algorithm", kind: .text))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if let a = algorithm {
            guard case .point(let w) = input else { return .done }
            let values = a.defaults(unit: ctx.project.linearUnit)
            ctx.document.commands.runCloudFeature(a, values: values, points: PointCloudPick.neighbourhood(of: w, radius: values["radius"] ?? 2, ctx), pick: nil)
            return .prompt(Prompt(message: "Specify a point on the cloud (Return to finish)", kind: .point(base: nil)))
        }
        guard case .text(let t) = input else { return .done }
        let want = t.trimmingCharacters(in: .whitespaces).lowercased()
        let all = PointCloudFeatureCatalog.all
        guard let a = all.first(where: { $0.id == want || $0.name.lowercased() == want }) ?? all.first(where: { $0.name.lowercased().hasPrefix(want) }) else {
            ctx.error("No algorithm is called \"\(t)\". There are: " + all.map(\.name).joined(separator: "; ") + ".")
            return .done
        }
        if a.input == .selection {
            ctx.document.commands.runCloudFeature(a, values: a.defaults(unit: ctx.project.linearUnit), points: ctx.document.commands.selectedCloudPoints())
            return .done
        }
        algorithm = a
        return .prompt(Prompt(message: "Specify a point on the cloud (Return to finish)", kind: .point(base: nil)))
    }
}

extension AppCommands {
    func showCloudFeaturePanel() {
        cloudFeaturePanel.show { PointCloudFeatureView(document: document, viewState: document.viewState, commands: self) }
    }

    /// The cloud points in the current selection, from every visible cloud.
    func selectedCloudPoints(limit: Int = 3_000_000) -> [Point3D] {
        let v = document.viewState.cloudSelection
        guard !v.isEmpty else { return [] }
        var out: [Point3D] = []
        for c in document.project.pointClouds where !c.isUnloaded && document.project.isLayerVisible(c.layer) {
            out += document.pointClouds.points(in: v, cloud: c, limit: limit - out.count)
            if out.count >= limit { break }
        }
        return out
    }

    /// Runs a feature algorithm on points and keeps what it finds: lines as superlines, points as COGO points.
    @discardableResult
    func runCloudFeature(_ a: FeatureAlgorithm, values: [String: Double], points: [Point3D], pick: Point3D? = nil) -> FeatureOutput {
        let out = a.run(points: points, pick: pick, values: values, unit: document.project.linearUnit)
        var spots: [(Point3D, String)] = []
        for f in out.features {
            switch f {
            case .line(let pts, let closed, let name): addCloudFeatureLine(pts, name: name, closed: closed)
            case .point(let p, let description): spots.append((p, description))
            }
        }
        if !spots.isEmpty { addCloudPoints(spots) }
        document.engine.log("\(a.name): \(out.message)")
        document.viewState.cloudFeatureLog.insert(CloudFeatureLogEntry(algorithm: a.name, message: out.message, found: out.found), at: 0)
        if document.viewState.cloudFeatureLog.count > 40 { document.viewState.cloudFeatureLog.removeLast() }
        return out
    }

    /// COGO points from the cloud, as one undo step.
    func addCloudPoints(_ spots: [(Point3D, String)]) {
        var n = document.project.nextPointNumber
        let pts = spots.map { s -> CogoPoint in defer { n += 1 }; return CogoPoint(number: n, location: s.0, rawDescription: s.1, fullDescription: s.1, layer: document.project.currentLayer) }
        document.mutate("Points from Point Cloud") { _ = $0.addPoints(pts) }
        document.viewState.showPoints = true
    }
}

// MARK: - FF/FL floor flatness

/// The settings of a floor report whose area is about to be picked.
struct PendingFloorReport {
    var name: String
    var options: FloorFlatnessOptions
    var cloudID: UUID?
    var polygon: Bool
}

/// FLOORFLATNESS: the FF/FL report dialog.
final class FloorFlatnessCommand: CadCommand {
    static let names = ["FLOORFLATNESS", "FFFL", "FFFLREPORT", "FLATNESSREPORT"]
    static let title = "FF/FL Report"
    static let help = "Opens the floor flatness and levelness report: pick an area of a scanned floor and get its FF and FL numbers (ASTM E1155 computation), line by line, against a specified class (-FLOORFLATNESS is the command-line version)"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.floorFlatness); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// FLOORAREA: picks the area for the report set up in the FF/FL dialog, then makes the report.
final class FloorAreaPickCommand: CadCommand {
    static let names = ["FLOORAREA"]
    static let title = "FF/FL: Pick the Floor Area"
    static let help = "Picks a rectangle or polygon of floor in the plan view for the FF/FL report set up in the dialog"
    private var pending: PendingFloorReport?
    private var pts: [Point2D] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        let unit = ctx.project.linearUnit
        pending = ctx.viewState.pendingFloorReport ?? PendingFloorReport(name: "", options: .defaults(unit: unit), cloudID: nil, polygon: false)
        ctx.viewState.pendingFloorReport = nil
        return .prompt(Prompt(message: pending?.polygon == true ? "Specify first point of the floor area" : "Specify first corner of the floor area", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard let p = pending else { return .done }
        switch input {
        case .point(let q):
            if !p.polygon {
                guard let a = pts.first else { pts = [q]; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: q))) }
                finish([a, Point2D(x: q.x, y: a.y), q, Point2D(x: a.x, y: q.y)], ctx)
                return .done
            }
            pts.append(q)
            return .prompt(Prompt(message: "Specify next point or press Return to close the area", kind: .point(base: q), options: [PromptOption("U", "Undo")]))
        case .keyword("U"):
            if !pts.isEmpty { pts.removeLast() }
            return .prompt(Prompt(message: "Specify next point or press Return to close the area", kind: .point(base: pts.last), options: [PromptOption("U", "Undo")]))
        case .enter:
            if p.polygon, pts.count >= 3 { finish(pts, ctx) }
            return .done
        default:
            return .done
        }
    }

    private func finish(_ polygon: [Point2D], _ ctx: CommandContext) {
        guard let p = pending else { return }
        if ctx.document.commands.makeFloorReport(polygon: polygon, options: p.options, name: p.name, cloudID: p.cloudID) != nil {
            ctx.document.commands.present(.floorFlatness)
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, let p = pending, let a = pts.first else { return [] }
        if !p.polygon { return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: (pts + [c]).map { PolylineVertex($0) }, closed: pts.count >= 2)))]
    }
}

/// -FLOORFLATNESS: an FF/FL report of a rectangle given by two corners, from the command line.
final class FloorFlatnessCLICommand: CadCommand {
    static let names = ["-FLOORFLATNESS", "-FFFL"]
    static let title = "FF/FL Report (command line)"
    static let help = "Makes a floor flatness and levelness report of the rectangle between two typed or picked corners, with the usual settings (Spacing changes the distance between sample lines); the numbers are logged"
    private var first: Point2D?
    private var options: FloorFlatnessOptions?
    private var spacing = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        options = .defaults(unit: ctx.project.linearUnit)
        return corner()
    }
    private func corner() -> CommandStep {
        spacing = false
        return .prompt(Prompt(message: "Specify first corner of the floor area", kind: .point(base: nil), options: [PromptOption("S", "Spacing")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("S"):
            spacing = true
            return .prompt(Prompt(message: "Enter the distance between sample lines", kind: .real))
        case .number(let v) where spacing:
            if v > 0 { options?.lineSpacing = v }
            return corner()
        case .point(let q):
            guard let a = first else { first = q; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: q))) }
            if let o = options { ctx.document.commands.makeFloorReport(polygon: [a, Point2D(x: q.x, y: a.y), q, Point2D(x: a.x, y: q.y)], options: o, name: "", cloudID: nil) }
            return .done
        default:
            return .done
        }
    }
}

extension AppCommands {
    /// Reads the cloud along sample lines over an area, works out the FF and FL numbers and keeps the report.
    @discardableResult
    func makeFloorReport(polygon: [Point2D], options: FloorFlatnessOptions, name: String, cloudID: UUID?) -> FloorFlatnessReport? {
        let p = document.project
        let unit = p.linearUnit
        let clouds = p.pointClouds.filter { (cloudID == nil || $0.id == cloudID) && !$0.isUnloaded && p.isLayerVisible($0.layer) }
        guard !clouds.isEmpty, let bounds = Bounds2D(points: polygon) else { document.engine.log("No point cloud to read the floor from."); return nil }
        var lines = FloorFlatness.layout(polygon: polygon, unit: unit, options: options)
        let radius = max(options.readingRadius, 1e-6)
        // Reading points in a grid of cells a radius across, so each cloud point finds the readings near it at once.
        let box = bounds.expanded(by: radius)
        let cell = max(radius, max(box.width, box.height) / 4000)
        let nx = max(1, Int((box.width / cell).rounded(.up))), ny = max(1, Int((box.height / cell).rounded(.up)))
        var head = [Int32](repeating: -1, count: nx * ny)
        var next: [Int32] = [], where_: [(Int, Int)] = [], at: [Point2D] = []
        for (li, l) in lines.enumerated() {
            for j in 0..<l.count {
                let q = l.point(j)
                let k = min(ny - 1, max(0, Int((q.y - box.minY) / cell))) * nx + min(nx - 1, max(0, Int((q.x - box.minX) / cell)))
                next.append(head[k]); head[k] = Int32(at.count)
                where_.append((li, j)); at.append(q)
            }
        }
        var zs = [[Double]](repeating: [], count: at.count)
        let reach = Int((radius / cell).rounded(.up))
        var read = 0
        if !at.isEmpty {
            for c in clouds {
                document.pointClouds.visitPoints(in: c, bounds: box) { d in
                    read += 1
                    let ix = Int((d.x - box.minX) / cell), iy = Int((d.y - box.minY) / cell)
                    for yy in max(0, iy - reach)...min(ny - 1, iy + reach) {
                        for xx in max(0, ix - reach)...min(nx - 1, ix + reach) {
                            var r = head[yy * nx + xx]
                            while r >= 0 {
                                let q = at[Int(r)]
                                let dx = d.x - q.x, dy = d.y - q.y
                                if dx * dx + dy * dy <= radius * radius, zs[Int(r)].count < 2000 { zs[Int(r)].append(d.z) }
                                r = next[Int(r)]
                            }
                        }
                    }
                    return true
                }
            }
        }
        // Points more than a tenth of a foot above the lowest around a reading are not floor.
        let band = 0.1 * FloorFlatness.foot(in: unit)
        for (i, w) in where_.enumerated() { lines[w.0].elevations[w.1] = FloorFlatness.reading(zs[i], band: band) }
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? p.uniqueName("Floor", existing: p.floorReports.map(\.name)) : p.uniqueName(name, existing: p.floorReports.map(\.name))
        let report = FloorFlatness.report(name: title, cloudName: clouds.map(\.name).joined(separator: ", "), polygon: polygon, unit: unit, options: options, lines: lines)
        document.mutate("FF/FL Report") { $0.floorReports.append(report) }
        document.viewState.shownFloorReportID = report.id
        func f(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "n/a" }
        document.engine.log("\(report.name): FF \(f(report.ff)), FL \(f(report.fl)) over \(String(format: "%.0f", report.areaSquareFeet)) sq ft from \(report.lines.count) sample lines (\(report.qCount) q and \(report.zCount) z readings, \(read) cloud points read)." + (report.warnings.isEmpty ? "" : " " + report.warnings.joined(separator: " ")))
        return report
    }

    func updateFloorReport(_ r: FloorFlatnessReport) {
        document.mutate("Edit FF/FL Report") { p in if let i = p.floorReports.firstIndex(where: { $0.id == r.id }) { p.floorReports[i] = r } }
    }

    func removeFloorReport(_ id: UUID) {
        document.mutate("Delete FF/FL Report") { $0.floorReports.removeAll { $0.id == id } }
        if document.viewState.shownFloorReportID == id { document.viewState.shownFloorReportID = nil }
    }

    /// Starts picking the area for a floor report set up in the dialog.
    func pickFloorArea(_ pending: PendingFloorReport) {
        dialogs.dismiss(family: "floorFlatness")
        document.viewState.pendingFloorReport = pending
        run("FLOORAREA")
    }
}
