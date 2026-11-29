import Foundation

// The point cloud tools: looking at a scan, reading elevations from it, and making linework on it.
// Everything that reads a cloud's file is long work (`AgentWork`): what it needs is taken from the drawing
// first, the file is read off the drawing's thread, and the result goes back into the drawing at the end.

extension AgentToolbox {
    /// The cloud a tool means: by name, or the only one.
    static func cloud(named name: String?, in p: Project) throws -> PointCloud {
        guard !p.pointClouds.isEmpty else { throw AgentToolError("The drawing has no point cloud. attach_point_cloud attaches one from a file.") }
        guard let name, !name.isEmpty else {
            if p.pointClouds.count == 1 { return p.pointClouds[0] }
            throw AgentToolError("Say which point cloud: " + p.pointClouds.map(\.name).joined(separator: ", ") + ".")
        }
        if let c = p.pointClouds.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return c }
        throw AgentToolError("There is no point cloud called \"\(name)\". The drawing has: " + p.pointClouds.map(\.name).joined(separator: ", ") + ".")
    }

    static func drapeRule(_ s: String?) throws -> CloudDrape.Rule? {
        guard let s = s?.lowercased(), !s.isEmpty else { return nil }
        if s.hasPrefix("g") { return .ground }
        if s.hasPrefix("l") { return .lowest }
        if s.hasPrefix("m") { return .median }
        if s.hasPrefix("h") { return .highest }
        throw AgentToolError("rule is ground, lowest, median or highest.")
    }

    static func window(_ v: JSONValue?) -> Bounds2D? {
        guard let e = v?.numbers, e.count >= 4 else { return nil }
        return Bounds2D(minX: min(e[0], e[2]), minY: min(e[1], e[3]), maxX: max(e[0], e[2]), maxY: max(e[1], e[3]))
    }

    /// A drawing entity as a path, arcs sampled every 2°.
    static func path(of e: DrawingEntity) -> [Point2D] {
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
        return pts
    }

    /// The middle of a cloud as it stands in the drawing.
    static func middle(of c: PointCloud, unit: LinearUnit) -> Point3D {
        let z = c.elevationRange(drawingUnit: unit)
        let b = c.bounds(drawingUnit: unit)?.center ?? .zero
        return Point3D(x: b.x, y: b.y, z: (z.lowerBound + z.upperBound) / 2)
    }

    /// What a move did to a cloud, as numbers: how far its middle went, how much it turned and leaned.
    static func moveSummary(_ move: Transform3D, of c: PointCloud, unit: LinearUnit) -> JSONValue {
        let p = middle(of: c, unit: unit), q = move.apply(p)
        return ["east": .rounded(q.x - p.x), "north": .rounded(q.y - p.y), "up": .rounded(q.z - p.z), "turned_degrees": .rounded(move.heading, 4), "leaned_degrees": .rounded(move.tilt, 4)]
    }

    static let cloudArgument = Schema.string("The point cloud's name (not needed when the drawing has one).")

    static func pointCloudTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "get_point_cloud", title: "Describe a point cloud",
                      description: "What a point cloud (a laser scan or photogrammetry attached to the drawing) holds: how many points, its extents and elevation range in drawing coordinates, about how far apart its points are, whether it has colour, the classes its points have and their shares (ground, vegetation, building…; an unclassified cloud is all class 0 or 1: auto_classify_point_cloud gives it classes), which classes it shows, its crops, and whether it has been registered. Everything that reads a cloud (pictures, sections, sampling, draping) reads only what it shows: inside its crops, of the classes switched on.",
                      inputSchema: Schema.object(["cloud": cloudArgument]), readOnly: true, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                return AgentWork("Reading \"\(c.name)\"") { _, _ in
                    let source = try CloudSource.open(c, hostURL: hostURL)
                    var everyClass = c
                    everyClass.style.hiddenClasses = []
                    let reader = CloudWindowReader(cloud: everyClass, source: source, unit: unit)
                    var counts: [Int: Int] = [:]
                    if let b = c.bounds(drawingUnit: unit) { reader.visitLevels(b.expanded(by: 1), enough: 200_000) { _, cls, _, _ in counts[cls, default: 0] += 1 } }
                    let total = max(counts.values.reduce(0, +), 1)
                    let z = c.elevationRange(drawingUnit: unit)
                    var o: [String: JSONValue] = [
                        "name": .string(c.name), "file": .string(source.file.url.path), "points": .number(Double(c.pointCount)), "layer": .string(c.layer),
                        "extents": bounds(c.bounds(drawingUnit: unit)), "elevations": [.rounded(z.lowerBound), .rounded(z.upperBound)],
                        "point_spacing": c.pointSpacing(drawingUnit: unit).map { .rounded($0) } ?? .null,
                        "has_color": .bool(source.hasColor), "colored_by": .string(c.style.colorMode.rawValue),
                        "shows": .string(c.style.classFilter == .custom ? "classes " + (0..<256).filter { counts[$0] != nil && c.style.shows(class: $0) }.map(String.init).joined(separator: ", ") : c.style.classFilter.rawValue.lowercased()),
                        "classes": .array(counts.sorted { $0.key < $1.key }.map { ["class": .number(Double($0.key)), "name": .string(p.pointCloudClassName($0.key)), "share": .string(String(format: "%.1f %%", Double($0.value) / Double(total) * 100))] }),
                        "crops": .array((c.ownCrops + p.cropBoxes).map { crop in
                            var d: [String: JSONValue] = ["name": .string(crop.name), "inverted": .bool(crop.inverted), "on": .bool(crop.isEnabled)]
                            if let b = crop.box {
                                d["kind"] = "box"
                                d["box"] = ["center": .point(b.center), "length": .rounded(b.length), "width": .rounded(b.width), "bottom": .rounded(b.bottom), "top": .rounded(b.top), "rotation": .rounded(b.rotation * 180 / .pi, 2)]
                            } else if crop.volume != nil { d["kind"] = "volume" } else {
                                d["kind"] = "polygon"; d["vertices"] = .array(crop.vertices.map { .point($0) })
                                if let lo = crop.minZ { d["bottom"] = .rounded(lo) }
                                if let hi = crop.maxZ { d["top"] = .rounded(hi) }
                            }
                            return .object(d)
                        }),
                        "classification_regions": .number(Double(c.classRegions.count)),
                    ]
                    if c.isUnloaded { o["unloaded"] = true }
                    if let a = c.attitude { o["registered"] = ["turned_degrees": .rounded(a.heading, 4), "leaned_degrees": .rounded(a.tilt, 4)] }
                    for (k, v) in AgentJobs.shared.report(except: "get_point_cloud") { o[k] = v }
                    return { AgentToolResult(json: .object(o)) }
                }
            }),

            AgentTool(name: "render_point_cloud", title: "Look at a point cloud from above",
                      description: "A picture of a point cloud seen from straight above, north up, made from the points themselves: this is how to see what a scan shows before drawing on it. color_by: \"color\" (the scan's own colours, like an air photo; intensity where it has none), \"intensity\" (how strongly the laser came back: paint stripes and pavement edges show), \"elevation\" (blue low to red high), \"class\" (ground brown, vegetation green, buildings red, unclassified grey) or \"relief\" (plain grey). With shade (on unless turned off) the shape of the points is lit from the north-west with heights stretched, so curbs, walls, ditches and banks stand out as light and dark lines: \"relief\" or \"elevation\" with shade is the best view for finding edges. Each pixel shows the highest point in it; top \"lowest\" shows the lowest instead (the ground under trees). The reply says what a pixel measures and how to turn a pixel into drawing coordinates. A picture of a large area is coarse: give extents to look closer, down to a few points a pixel. Breaklines already in the drawing are drawn in yellow and polylines in light blue, so linework can be checked against the scan.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "extents": Schema.numbers("[min x, min y, max x, max y] to look at (default all of the cloud that shows)."),
                                                  "width": Schema.integer("Picture width in pixels (default 1200, at most 2000)."),
                                                  "color_by": ["type": "string", "enum": ["color", "intensity", "elevation", "class", "relief"], "description": "What colours the points (default \"color\" when the scan has colour, else \"elevation\")."],
                                                  "shade": Schema.bool("Light and shade from the shape of the points (default true)."),
                                                  "top": ["type": "string", "enum": ["highest", "lowest"], "description": "Which point shows in a pixel (default highest)."],
                                                  "linework": Schema.bool("Draw the drawing's breaklines and polylines over it (default true).")]),
                      readOnly: true, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                guard let area = window(a["extents"]) ?? c.shownBounds(drawingUnit: unit), area.width > 0, area.height > 0 else { throw AgentToolError("The point cloud has no extent to look at.") }
                var lines: [CloudPicture.Overlay] = []
                if a["linework"]?.bool ?? true {
                    func crosses(_ b: Bounds2D?) -> Bool { b.map { $0.minX <= area.maxX && $0.maxX >= area.minX && $0.minY <= area.maxY && $0.maxY >= area.minY } ?? false }
                    for e in p.entities.prefix(4000) where crosses(e.bounds) { let pts = path(of: e); if pts.count >= 2 { lines.append(.init(points: pts, closed: false, color: (0.2, 0.9, 1.0), width: 1.5)) } }
                    for fl in p.sites.flatMap(\.featureLines) where crosses(fl.bounds) { lines.append(.init(points: fl.points.map(\.plan), closed: fl.closed, color: (1.0, 0.9, 0.1), width: 2)) }
                }
                let width = a["width"]?.int ?? 1200, shade = a["shade"]?.bool ?? true, lowest = a["top"]?.string?.lowercased().hasPrefix("l") ?? false
                let wanted = a["color_by"]?.string.flatMap { CloudPicture.Coloring(rawValue: $0.lowercased()) }
                if a["color_by"]?.string != nil, wanted == nil { throw AgentToolError("color_by is color, intensity, elevation, class or relief.") }
                return AgentWork("Picture of \"\(c.name)\"") { _, _ in
                    #if canImport(CoreGraphics)
                    let source = try CloudSource.open(c, hostURL: hostURL)
                    var o = CloudPicture.Options(extents: area)
                    o.pixelWidth = width; o.shade = shade; o.lowest = lowest
                    o.coloring = wanted ?? (source.hasColor ? .color : .elevation)
                    let r = try CloudPicture.raster(c, source: source, unit: unit, options: o)
                    guard r.pointsRead > 0 else { return { AgentToolResult(String(format: "No points of \"%@\" show in x %.2f to %.2f, y %.2f to %.2f. get_point_cloud gives its extents, crops and which classes it shows.", c.name, area.minX, area.maxX, area.minY, area.maxY)) } }
                    guard let png = CloudPicture.png(r, overlays: lines) else { throw AgentToolError("The picture could not be made.") }
                    var said = String(format: "Point cloud \"%@\" from above, north up: x %.3f to %.3f, y %.3f to %.3f, %d by %d pixels, %.4f %@ a pixel. The pixel in column c, row r from the top left is at x = %.3f + c × %.4f, y = %.3f − r × %.4f. ",
                                      c.name, r.extents.minX, r.extents.maxX, r.extents.minY, r.extents.maxY, r.width, r.height, r.unitsPerPixel, unit.abbreviation, r.extents.minX, r.unitsPerPixel, r.extents.maxY, r.unitsPerPixel)
                    switch o.coloring {
                    case .color: said += source.hasColor ? "Coloured by the scan's own colours" : "The scan has no colour: shown by intensity"
                    case .intensity: said += "Shown by intensity (bright is a strong return)"
                    case .elevation:
                        said += r.colorRange.map { String(format: "Coloured by elevation, blue at %.2f and below to red at %.2f and above (the points run from %.2f to %.2f)", $0.lowerBound, $0.upperBound, r.elevations?.lowerBound ?? $0.lowerBound, r.elevations?.upperBound ?? $0.upperBound) } ?? "Coloured by elevation"
                    case .classification: said += "Coloured by class (ground brown, vegetation green, buildings red, noise magenta, water blue, unclassified grey, anything else orange)"
                    case .relief: said += "Plain relief"
                    }
                    said += (shade || o.coloring == .relief ? ", lit from the north-west" : "") + (lowest ? ", the lowest point in each pixel" : ", the highest point in each pixel") + ". "
                    said += "\(r.pointsRead) points read" + (r.complete ? " (every point in the window)." : " (an even spread; give smaller extents for more detail).")
                    if !lines.isEmpty { said += " Breaklines are drawn in yellow, polylines in light blue." }
                    return { AgentToolResult(said, images: [(png, "image/png")]) }
                    #else
                    throw AgentToolError("Pictures cannot be made on this system.")
                    #endif
                }
            }),

            AgentTool(name: "sample_point_cloud", title: "Read point cloud elevations",
                      description: "The elevation of a point cloud at places: the cloud's points within a radius of each [x, y] are read from its file and turned into one elevation by a rule. \"ground\" is the middle of the points classed Ground (needs a classified cloud); \"lowest\" the low edge of the points (ground under grass and brush, a flow line); \"median\" the middle (a clean hard surface); \"highest\" the high edge (top of a curb or wall). Null where no point is within the radius. Use it to check a spot, to give drawn vertices their elevations (drape_to_point_cloud does that for whole lines), or to compare the scan with a surface.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "points": Schema.points("[[x, y], …] places to read (at most 2000)."),
                                                  "rule": ["type": "string", "enum": ["ground", "lowest", "median", "highest"], "description": "How the points near a place become one elevation (default lowest)."],
                                                  "radius": Schema.number("How far from each place points are read, in drawing units (default about one and a half point spacings, at least 0.5 ft or 0.15 m).")],
                                                 required: ["points"]),
                      readOnly: true, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                let places = (a["points"]?.array ?? []).compactMap { point2($0) }
                guard !places.isEmpty, places.count <= 2000 else { throw AgentToolError("Give 1 to 2000 [x, y] places to read.") }
                let rule = try drapeRule(a["rule"]?.string) ?? .lowest
                let radius = a["radius"]?.double ?? CloudDrape.usual(unit, cloud: c).searchWidth
                guard radius > 0 else { throw AgentToolError("radius must be more than 0.") }
                return AgentWork("Reading elevations from \"\(c.name)\"") { progress, _ in
                    let reader = CloudWindowReader(cloud: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit)
                    var elevations: [JSONValue] = [], counts: [JSONValue] = []
                    for (i, place) in places.enumerated() {
                        let near = reader.points(near: place, radius: radius)
                        if let e = reader.failed { throw e }
                        elevations.append(CloudDrape.elevation(near.map { .init(along: 0, z: $0.point.z, cls: $0.cls) }, rule: rule).map { .rounded($0) } ?? .null)
                        counts.append(.number(Double(near.count)))
                        progress(Double(i + 1) / Double(places.count))
                    }
                    return { AgentToolResult(json: ["cloud": .string(c.name), "rule": .string(rule.rawValue.lowercased()), "radius": .rounded(radius), "elevations": .array(elevations), "points_read": .array(counts)]) }
                }
            }),

            AgentTool(name: "point_cloud_section", title: "Cut a section through a point cloud",
                      description: "A section through a point cloud along a line from one [x, y] to another: a picture of the points in a slab about the line (distance along it across the page, elevation up it, heights stretched) and a table of the lowest, middle and highest elevation, and the ground where the cloud is classified, at stations along it. This is how to see a curb's face, the top and toe of a bank, a ditch's flow line or a wall, and to read where along the cut each is: station s is at from + (to − from) × s ÷ length. Cut square across a feature, a few units either side of it.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "from": Schema.numbers("[x, y] where the cut starts."), "to": Schema.numbers("[x, y] where it ends."),
                                                  "thickness": Schema.number("Width of the slab of points taken, in drawing units (default about three point spacings, at least 1 ft or 0.3 m)."),
                                                  "step": Schema.number("Distance between the stations of the table (default the length over 40)."),
                                                  "width": Schema.integer("Picture width in pixels (default 1200).")], required: ["from", "to"]),
                      readOnly: true, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                guard let from = point2(a["from"]), let to = point2(a["to"]), from.distance(to: to) > 1e-6 else { throw AgentToolError("Give from and to as two different [x, y] points.") }
                let length = from.distance(to: to)
                let thickness = a["thickness"]?.double ?? CloudDrape.usual(unit, cloud: c).searchWidth * 2
                guard thickness > 0 else { throw AgentToolError("thickness must be more than 0.") }
                let step = max(a["step"]?.double ?? length / 40, length / 200)
                let width = a["width"]?.int ?? 1200
                return AgentWork("Section through \"\(c.name)\"") { _, _ in
                    let strips = CloudStripReader(cloud: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit, halfWidth: thickness / 2)
                    var pts: [(along: Double, z: Double, cls: Int)] = []
                    strips.visit(from: from, to: to) { along, _, d, cls, _, _ in if along >= 0, along <= length { pts.append((along, d.z, cls)) } }
                    if let e = strips.reader.failed { throw e }
                    guard !pts.isEmpty else { return { AgentToolResult("No points of \"\(c.name)\" show within \(thickness / 2) of that line.") } }
                    pts.sort { $0.along < $1.along }
                    var rows: [JSONValue] = []
                    let n = max(1, Int((length / step).rounded()))
                    var lo = 0
                    for i in 0...n {
                        let s = length * Double(i) / Double(n)
                        while lo < pts.count, pts[lo].along < s - step / 2 { lo += 1 }
                        var hi = lo
                        while hi < pts.count, pts[hi].along <= s + step / 2 { hi += 1 }
                        let here = pts[lo..<hi].map { CloudDrape.Sample(along: 0, z: $0.z, cls: $0.cls) }
                        func z(_ r: CloudDrape.Rule) -> JSONValue { CloudDrape.elevation(here, rule: r).map { .rounded($0) } ?? .null }
                        rows.append([.rounded(s, 2), .number(Double(here.count)), z(.lowest), z(.median), z(.highest), z(.ground)])
                    }
                    var o: [String: JSONValue] = ["cloud": .string(c.name), "length": .rounded(length), "thickness": .rounded(thickness), "points": .number(Double(pts.count)),
                                                  "columns": ["station", "points", "lowest", "median", "highest", "ground"], "stations": .array(rows)]
                    var images: [(Data, String)] = []
                    #if canImport(CoreGraphics)
                    // A very dense slab is thinned for the picture; the table is from every point.
                    let stride = max(1, pts.count / 300_000)
                    let shown = stride == 1 ? pts : pts.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
                    if let picture = CloudPicture.section(shown, length: length, pixelWidth: width) { images.append((picture.png, "image/png")); o["picture"] = .string(picture.legend) }
                    #endif
                    return { AgentToolResult(JSONValue.object(o).text, images: images) }
                }
            }),

            AgentTool(name: "drape_to_point_cloud", title: "Give lines their elevations from a point cloud",
                      description: "Makes 3D linework on a point cloud: each line keeps its place in plan and gets a vertex at its own vertices and at a spacing between them, each at the elevation read from the cloud's points within the search distance, by a rule (ground, lowest, median, highest: see sample_point_cloud). Give the lines as [x, y] vertices traced from render_point_cloud (they become new breaklines), and/or the names of breaklines already in the drawing (their elevations are replaced), and/or a layer whose polylines, lines and arcs are draped (they become new breaklines; the originals stay). Where there are no points to read (no ground under a building, a hole in the scan) the line runs straight between the nearest places that have them, and the reply says how many vertices that was and the longest such stretch. The breaklines can then go into create_surface or create_hardscape. Check the result with render_point_cloud, which draws breaklines in yellow, and point_cloud_section across them.",
                      inputSchema: Schema.object(["cloud": cloudArgument,
                                                  "lines": Schema.array(Schema.object(["name": Schema.string("A name for the breakline (one is made up if left out)."), "vertices": Schema.points("[[x, y], …] in order."),
                                                                                       "closed": Schema.bool("Join the last vertex to the first.")], required: ["vertices"]), "Lines to drape, as plan vertices."),
                                                  "breaklines": Schema.strings("Names of breaklines in the drawing to drape where they are."),
                                                  "layer": Schema.string("A layer whose lines, arcs and polylines are draped as new breaklines."),
                                                  "rule": ["type": "string", "enum": ["ground", "lowest", "median", "highest"], "description": "How the points near a vertex become its elevation (default lowest)."],
                                                  "search_distance": Schema.number("Points within this of the line are read (default about one and a half point spacings, at least 0.5 ft or 0.15 m)."),
                                                  "spacing": Schema.number("A vertex at least this often along each line; 0 for the line's own vertices only (default 5 ft or 2 m)."),
                                                  "weed": Schema.number("Vertices that change the line's elevation by less than this are dropped; 0 keeps them all (default 0.03 ft or 0.01 m)."),
                                                  "vertices": Schema.bool("Also list each draped line's vertices in the reply.")]),
                      readOnly: false, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                enum Target { case new(String), update(site: UUID, line: UUID, name: String) }
                var targets: [Target] = [], paths: [(path: [Point2D], closed: Bool)] = []
                for (i, v) in (a["lines"]?.array ?? []).enumerated() {
                    let pts = (v["vertices"]?.array ?? []).compactMap { point2($0) }
                    guard pts.count >= 2 else { throw AgentToolError("Line \(i + 1) needs at least two [x, y] vertices.") }
                    targets.append(.new(v["name"]?.string ?? "Draped Line")); paths.append((pts, v["closed"]?.bool ?? false))
                }
                for name in names(a["breaklines"]) {
                    guard let site = p.sites.first(where: { $0.featureLines.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }),
                          let fl = site.featureLines.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }), fl.points.count >= 2 else { throw AgentToolError("There is no breakline called \"\(name)\".") }
                    targets.append(.update(site: site.id, line: fl.id, name: fl.name)); paths.append((fl.points.map(\.plan), fl.closed))
                }
                if let layer = a["layer"]?.string {
                    let on = p.entities.filter { $0.layer.caseInsensitiveCompare(layer) == .orderedSame }
                    var found = 0
                    for e in on { let pts = path(of: e); if pts.count >= 2 { targets.append(.new(e.layer)); paths.append((pts, e.isClosed)); found += 1 } }
                    guard found > 0 else { throw AgentToolError("Layer \"\(layer)\" has no lines, arcs or polylines.") }
                }
                guard !paths.isEmpty else { throw AgentToolError("Give lines (as vertices), breaklines (by name) or a layer to drape.") }
                var o = CloudDrape.usual(unit, cloud: c)
                if let r = try drapeRule(a["rule"]?.string) { o.rule = r }
                if let v = a["search_distance"]?.double { guard v > 0 else { throw AgentToolError("search_distance must be more than 0.") }; o.searchWidth = v }
                if let v = a["spacing"]?.double { o.spacing = max(0, v) }
                if let v = a["weed"]?.double { o.weed = max(0, v) }
                let listVertices = a["vertices"]?.bool ?? false
                return AgentWork("Draping \(paths.count) line\(paths.count == 1 ? "" : "s") onto \"\(c.name)\"") { progress, cancelled in
                    let results = try CloudDrape.drape(paths, onto: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit, options: o, progress: progress, isCancelled: cancelled)
                    return {
                        var made: [JSONValue] = [], skipped: [String] = []
                        host.mutate("Agent: Drape to Point Cloud") { p in
                            for (k, target) in targets.enumerated() {
                                guard let r = results[k], r.points.count >= 2 else { if case .new(let n) = target { skipped.append(n) } else if case .update(_, _, let n) = target { skipped.append(n) }; continue }
                                var name = ""
                                switch target {
                                case .new(let base):
                                    let site = p.defaultSiteIndex()
                                    name = p.uniqueName(base, existing: p.sites.flatMap(\.featureLines).map(\.name))
                                    p.sites[site].featureLines.append(FeatureLine(name: name, points: r.points, closed: paths[k].closed))
                                case .update(let sid, let lid, let n):
                                    // Left alone if someone moved it while the cloud was being read.
                                    guard let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }), p.sites[si].featureLines[li].points.map(\.plan) == paths[k].path else { skipped.append(n + " (changed meanwhile)"); continue }
                                    p.sites[si].featureLines[li].points = r.points
                                    name = n
                                }
                                let zs = r.points.map(\.z)
                                var d: [String: JSONValue] = ["name": .string(name), "vertices": .number(Double(r.points.count)), "elevations": [.rounded(zs.min() ?? 0), .rounded(zs.max() ?? 0)],
                                                              "start": .point(r.points[0]), "end": .point(r.points[r.points.count - 1])]
                                if r.interpolated > 0 { d["vertices_with_no_points_near"] = .number(Double(r.interpolated)); d["longest_stretch_without_points"] = .rounded(r.longestGap) }
                                if listVertices { d["points"] = .array(r.points.prefix(2000).map { .point($0) }) }
                                made.append(.object(d))
                            }
                        }
                        var out: [String: JSONValue] = ["cloud": .string(c.name), "rule": .string(o.rule.rawValue.lowercased()), "search_distance": .rounded(o.searchWidth), "spacing": .rounded(o.spacing), "weed": .rounded(o.weed), "breaklines": .array(made)]
                        if !skipped.isEmpty { out["not_draped"] = .array(skipped.map { .string($0) }); out["note"] = .string("The lines listed under not_draped had no cloud points near any of their vertices (or changed while the cloud was read) and were left as they were. Check them against render_point_cloud; a wider search_distance or a spacing reaches more points.") }
                        return AgentToolResult(json: .object(out))
                    }
                }
            }),

            AgentTool(name: "extract_point_cloud_feature", title: "Find an edge, corner or pipe in a point cloud",
                      description: "Fits shapes to the cloud's points round a place and draws what it finds. \"edge\": the line where two surfaces meet (a curb's face and the pavement, the foot of a wall, a roof ridge), a breakline; with follow the edge is followed both ways from the place, a step at a time, for as long as it carries on, which traces a whole curb or wall from one pick on it. \"corner\": the point where three surfaces meet, a COGO point. \"centerline\": the axis of a pipe, pole or column, a breakline, with its diameter. Give each place as [x, y] (every point above and below it within the radius is used) or [x, y, z] (only points within the radius of that elevation too). It needs enough points on each surface: a face seen edge-on from above has few, and the reply says where nothing was found. Following stops where the edge ends, turns sharply or the scan thins; check what came back with render_point_cloud and carry on from its end with another call if it stopped short.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "kind": ["type": "string", "enum": ["edge", "corner", "centerline"], "description": "What to look for."],
                                                  "at": Schema.points("[[x, y], …] or [[x, y, z], …]: a place on each feature."),
                                                  "radius": Schema.number("How far round the place points are taken from (default 2 ft or 0.6 m, more for a sparse scan: eight point spacings)."),
                                                  "tolerance": Schema.number("How far a point may be from a fitted surface and still count as on it (default 0.05 ft or 0.015 m, more for a sparse scan; raise it for a noisy one)."),
                                                  "follow": Schema.bool("For an edge: follow it both ways from the place (default false: just the stretch within the radius)."),
                                                  "step": Schema.number("For follow: the distance between vertices (default the radius)."),
                                                  "max_length": Schema.number("For follow: stop after this far each way (default 100 times the radius)."),
                                                  "name": Schema.string("A name for the breaklines made.")], required: ["kind", "at"]),
                      readOnly: false, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                guard let kind = a["kind"]?.string?.lowercased(), ["edge", "corner", "centerline"].contains(kind) else { throw AgentToolError("kind is edge, corner or centerline.") }
                let raw = a["at"]?.array ?? []
                let picks: [(Point2D, Double?)] = (raw.first?.array != nil ? raw : (a["at"].map { [$0] } ?? [])).compactMap { v in point2(v).map { ($0, point3(v)?.z) } }
                guard !picks.isEmpty, picks.count <= 200 else { throw AgentToolError("Give 1 to 200 places as [x, y] or [x, y, z].") }
                let feet = 0.3048 / unit.metersPerUnit
                // Enough points to fit planes to: at least eight point spacings round the place, and a tolerance that
                // a sparse (so, usually, a noisier) scan can meet.
                let between = c.pointSpacing(drawingUnit: unit) ?? 0
                let radius = a["radius"]?.double ?? max(2 * feet, between * 8), tolerance = a["tolerance"]?.double ?? max(0.05 * feet, between * 0.15)
                guard radius > 0, tolerance > 0 else { throw AgentToolError("radius and tolerance must be more than 0.") }
                let follow = a["follow"]?.bool ?? false, step = a["step"]?.double ?? radius, reach = a["max_length"]?.double ?? radius * 100
                let base = a["name"]?.string
                return AgentWork("Looking for \(kind == "centerline" ? "a centre line" : "an " + kind) in \"\(c.name)\"") { progress, cancelled in
                    let reader = CloudWindowReader(cloud: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit)
                    func near(_ p: Point2D, _ z: Double?) -> [Point3D] { reader.points(near: p, radius: radius).map(\.point).filter { q in z.map { abs(q.z - $0) <= radius } ?? true } }
                    var lines: [(String, [Point3D])] = [], spots: [Point3D] = [], found: [JSONValue] = []
                    for (i, (place, z)) in picks.enumerated() {
                        var d: [String: JSONValue] = ["at": .point(place)]
                        switch kind {
                        case "edge":
                            if follow, let line = PointCloudExtraction.followEdge(from: place, near: z, radius: radius, tolerance: tolerance, step: max(step, radius * 0.1), maximumLength: reach,
                                                                                    neighbours: { q, r in reader.points(near: q, radius: r).map(\.point) }, isCancelled: cancelled) {
                                lines.append((base ?? "Edge", line))
                                d["found"] = "edge"; d["vertices"] = .number(Double(line.count)); d["length"] = .rounded(PolygonGeometry.perimeter(line.map(\.plan), closed: false))
                                d["start"] = .point(line[0]); d["end"] = .point(line[line.count - 1])
                            } else if !follow, let e = PointCloudExtraction.extractEdge(near(place, z), tolerance: tolerance) {
                                lines.append((base ?? "Edge", [e.start, e.end]))
                                d["found"] = "edge"; d["start"] = .point(e.start); d["end"] = .point(e.end); d["length"] = .rounded(e.length)
                            } else { d["found"] = .null; d["why"] = .string("No two surfaces meet in the points within \(radius) of here (or there are too few points on one of them). Try a place nearer the edge, a larger radius or tolerance, and look with point_cloud_section across it.") }
                        case "corner":
                            if let k = PointCloudExtraction.extractCorner(near(place, z), tolerance: tolerance) { spots.append(k.point); d["found"] = "corner"; d["point"] = .point(k.point) }
                            else { d["found"] = .null; d["why"] = .string("No three surfaces meet in the points within \(radius) of here.") }
                        default:
                            if let cyl = PointCloudExtraction.extractCylinder(near(place, z), tolerance: tolerance) {
                                lines.append((base ?? "Centre Line", [cyl.start, cyl.end]))
                                d["found"] = "centerline"; d["start"] = .point(cyl.start); d["end"] = .point(cyl.end); d["diameter"] = .rounded(cyl.radius * 2); d["fit"] = .rounded(cyl.rms, 4)
                            } else { d["found"] = .null; d["why"] = .string("The points within \(radius) of here do not lie on something round.") }
                        }
                        if let e = reader.failed { throw e }
                        found.append(.object(d))
                        progress(Double(i + 1) / Double(picks.count))
                    }
                    return {
                        var given: [String] = [], numbers: [Int] = []
                        if !lines.isEmpty || !spots.isEmpty {
                            host.mutate("Agent: Extract from Point Cloud") { p in
                                let site = p.defaultSiteIndex()
                                for (name, pts) in lines {
                                    let unique = p.uniqueName(name, existing: p.sites.flatMap(\.featureLines).map(\.name))
                                    p.sites[site].featureLines.append(FeatureLine(name: unique, points: pts))
                                    given.append(unique)
                                }
                                for s in spots { let n = p.nextPointNumber; p.points.append(CogoPoint(number: n, location: s, rawDescription: "CORNER")); numbers.append(n) }
                            }
                        }
                        var out: [String: JSONValue] = ["cloud": .string(c.name), "results": .array(found)]
                        if !given.isEmpty { out["breaklines"] = .array(given.map { .string($0) }) }
                        if !numbers.isEmpty { out["points"] = .array(numbers.map { .number(Double($0)) }) }
                        return AgentToolResult(json: .object(out))
                    }
                }
            }),

            AgentTool(name: "auto_classify_point_cloud", title: "Classify a whole point cloud",
                      description: "Gives every point of a cloud a class with nothing set up first: Ground, Low / Medium / High vegetation by height above the ground, Building (roofs seen from above; walls and the undersides of overhangs seen from the ground), and Noise for stray points below the ground or far above it. It reads the whole file twice and writes a classified copy beside it that the cloud is switched to, coloured by class (one undo step; the original file is not changed). After it, rule \"ground\" in sample_point_cloud and drape_to_point_cloud reads the ground under trees, cars and buildings, and set_point_cloud_display can show ground only. A large scan takes minutes: if the reply says it is still working, get_drawing says how far along it is and when it has finished. It works by rules, not a trained model: ground and tall vegetation are dependable; buildings are found by their shape (a roof, a tall thin wall, a flat overhang), so vehicles, low walls and fences come out as vegetation of their height, and a cluttered or thinly scanned part of a building may too.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "find_buildings": Schema.bool("Look for buildings (default true)."), "find_noise": Schema.bool("Mark stray low and high points as noise (default true)."),
                                                  "keep_classes": Schema.array(["type": "integer"], "Classes already in the file to leave as they are.")]),
                      readOnly: false, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                guard let url = c.fileURL(hostURL: hostURL) else { throw AgentToolError("The file of \"\(c.name)\" was not found.") }
                var options = CloudAutoClassifier.Options()
                options.findBuildings = a["find_buildings"]?.bool ?? true
                options.findNoise = a["find_noise"]?.bool ?? true
                options.keepClasses = Set((a["keep_classes"]?.array ?? []).compactMap(\.int))
                let out = CloudAutoClassifier.classifiedURL(for: url)
                return AgentWork("Auto Classify on \"\(c.name)\" (\(c.pointCount) points)") { progress, cancelled in
                    let source = try CloudSource.open(c, hostURL: hostURL)
                    let r: CloudAutoClassifier.Result
                    do { r = try CloudAutoClassifier.classify(c, file: source.file, hierarchy: source.hierarchy, unit: unit, options: options, to: out, progress: { _, f in progress(f) }, isCancelled: cancelled) }
                    catch { try? FileManager.default.removeItem(at: out); throw error }
                    return {
                        guard host.project.pointCloud(id: c.id) != nil else { try? FileManager.default.removeItem(at: out); throw AgentToolError("The point cloud was removed from the drawing while it was being classified.") }
                        host.mutate("Agent: Auto Classify") { p in
                            guard let i = p.pointCloudIndex(c.id) else { return }
                            p.pointClouds[i].path = out.path; p.pointClouds[i].isRelative = false
                            p.pointClouds[i].classRegions.removeAll()   // part of the new file now
                            p.pointClouds[i].style.colorMode = .classification
                        }
                        let project = host.project
                        let total = max(Int(r.points), 1)
                        return AgentToolResult(json: ["cloud": .string(c.name), "points": .number(Double(r.points)), "file": .string(out.path),
                                                      "classes": .array(r.counts.sorted { $0.key < $1.key }.map { ["class": .number(Double($0.key)), "name": .string(project.pointCloudClassName($0.key)), "points": .number(Double($0.value)), "share": .string(String(format: "%.1f %%", Double($0.value) / Double(total) * 100))] }),
                                                      "ground_found_under": .string(String(format: "%.0f %% of the cloud", r.groundCover * 100))])
                    }
                }
            }),

            AgentTool(name: "register_point_cloud", title: "Move a point cloud into place by matched points",
                      description: "Moves a cloud so points on it land on points of the model: each pair is from (where a point of the cloud is now) and to (where it should be). One pair shifts the cloud; two also turn it about the vertical and raise or lower it; three or more that are not in a line also lean it (keep_level stops that). from as [x, y] takes the elevation of the cloud there; to as [x, y] means no change in elevation from that pair. The reply gives how far the fit misses each pair and the move made. With apply false nothing moves and the reply says what would happen. The cloud's crops go with it; one undo step.",
                      inputSchema: Schema.object(["cloud": cloudArgument,
                                                  "pairs": Schema.array(Schema.object(["from": Schema.numbers("[x, y] or [x, y, z]: a point of the cloud as it is now."), "to": Schema.numbers("[x, y] or [x, y, z]: where that point should be.")], required: ["from", "to"]), "Matched points, one or more."),
                                                  "keep_level": Schema.bool("Shift, turn about the vertical and raise or lower only; never lean (default false)."),
                                                  "apply": Schema.bool("Move the cloud (default true); false only reports the fit.")], required: ["pairs"]),
                      readOnly: false, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let c = try cloud(named: a["cloud"]?.string, in: p)
                let raw = a["pairs"]?.array ?? []
                guard !raw.isEmpty else { throw AgentToolError("Give at least one pair of from and to.") }
                var plan: [(from: Point2D, fromZ: Double?, to: Point2D, toZ: Double?)] = []
                for (i, v) in raw.enumerated() {
                    guard let f = point2(v["from"]), let t = point2(v["to"]) else { throw AgentToolError("Pair \(i + 1) needs from and to as [x, y] or [x, y, z].") }
                    plan.append((f, point3(v["from"])?.z, t, point3(v["to"])?.z))
                }
                let level = a["keep_level"]?.bool ?? false, apply = a["apply"]?.bool ?? true
                let reach = max((c.pointSpacing(drawingUnit: unit) ?? 0) * 3, 0.5 * 0.3048 / unit.metersPerUnit)
                return AgentWork("Registering \"\(c.name)\"") { _, _ in
                    var from: [Point3D] = [], to: [Point3D] = []
                    if plan.contains(where: { $0.fromZ == nil }) {
                        let reader = CloudWindowReader(cloud: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit)
                        for (i, pair) in plan.enumerated() where pair.fromZ == nil {
                            guard reader.points(near: pair.from, radius: reach).min(by: { $0.point.plan.distance(to: pair.from) < $1.point.plan.distance(to: pair.from) }) != nil else {
                                throw AgentToolError("Pair \(i + 1): no point of \"\(c.name)\" shows within \(String(format: "%.2f", reach)) of its from. Give from where the cloud has points, or as [x, y, z].")
                            }
                        }
                        for pair in plan {
                            let z = pair.fromZ ?? reader.points(near: pair.from, radius: reach).min(by: { $0.point.plan.distance(to: pair.from) < $1.point.plan.distance(to: pair.from) })!.point.z
                            from.append(Point3D(x: pair.from.x, y: pair.from.y, z: z))
                        }
                    } else { from = plan.map { Point3D(x: $0.from.x, y: $0.from.y, z: $0.fromZ!) } }
                    for (i, pair) in plan.enumerated() { to.append(Point3D(x: pair.to.x, y: pair.to.y, z: pair.toZ ?? from[i].z)) }
                    guard let fit = RigidFit.fit(from: from, to: to, level: level) else { throw AgentToolError("Those pairs do not fix a move: two of them are at the same place.") }
                    return {
                        var o: [String: JSONValue] = ["cloud": .string(c.name), "pairs": .number(Double(from.count)), "misses": .array(fit.residuals.map { .rounded($0, 4) }), "rms": .rounded(fit.rms, 4),
                                                      "move": moveSummary(fit.transform, of: c, unit: unit), "applied": .bool(apply)]
                        if let n = fit.note { o["note"] = .string(n) }
                        if apply {
                            guard let now = host.project.pointCloud(id: c.id), now.placement == c.placement, now.attitude == c.attitude else { throw AgentToolError("The point cloud was moved while the fit was worked out: nothing was changed. Try again.") }
                            host.mutate("Agent: Register Point Cloud") { p in if let i = p.pointCloudIndex(c.id) { p.pointClouds[i] = p.pointClouds[i].applying(fit.transform) } }
                            if let b = host.project.pointCloud(id: c.id)?.bounds(drawingUnit: unit) { o["extents"] = bounds(b) }
                        }
                        return AgentToolResult(json: .object(o))
                    }
                }
            }),

            AgentTool(name: "fit_point_clouds", title: "Fit one point cloud to another",
                      description: "Cloud to cloud registration: moves one cloud so that it fits another it overlaps, with no points picked. Each sampled point of the moving cloud is matched to the surface of the other near it and the cloud is moved to close the gaps, over and over until it settles. The clouds must already be roughly together, closer than search_distance (register_point_cloud first if not). Only the points each cloud shows are used. The reply gives the gap before and after (RMS), how many points matched and the move. With apply false nothing moves.",
                      inputSchema: Schema.object(["cloud": Schema.string("The cloud to move."), "to": Schema.string("The cloud it is fitted to, which stays."),
                                                  "search_distance": Schema.number("How far apart the clouds may be now, in drawing units."),
                                                  "keep_level": Schema.bool("Shift, turn about the vertical and raise or lower only; never lean (default true)."),
                                                  "apply": Schema.bool("Move the cloud (default true); false only reports the fit.")], required: ["cloud", "to", "search_distance"]),
                      readOnly: false, staged: { a in
                let p = host.project, unit = p.linearUnit, hostURL = host.drawingURL
                let moving = try cloud(named: a["cloud"]?.string, in: p), reference = try cloud(named: a["to"]?.string, in: p)
                guard moving.id != reference.id else { throw AgentToolError("cloud and to must be two different point clouds.") }
                guard let distance = a["search_distance"]?.double, distance > 0 else { throw AgentToolError("Give search_distance: how far apart the clouds may be now.") }
                var options = CloudICP.Options(searchDistance: distance)
                options.level = a["keep_level"]?.bool ?? true
                let apply = a["apply"]?.bool ?? true
                return AgentWork("Fitting \"\(moving.name)\" to \"\(reference.name)\"") { progress, cancelled in
                    let r = try CloudICP.fit(moving, source: try CloudSource.open(moving, hostURL: hostURL), to: reference, source: try CloudSource.open(reference, hostURL: hostURL), unit: unit, options: options,
                                             progress: { _, f in progress(f) }, isCancelled: cancelled)
                    return {
                        var o: [String: JSONValue] = ["cloud": .string(moving.name), "fitted_to": .string(reference.name), "gap_before": .rounded(r.rmsBefore, 4), "gap_after": .rounded(r.rmsAfter, 4),
                                                      "matched": .number(Double(r.matches)), "sampled": .number(Double(r.sample)), "rounds": .number(Double(r.iterations)), "settled": .bool(r.converged),
                                                      "move": moveSummary(r.transform, of: moving, unit: unit), "applied": .bool(apply)]
                        if apply {
                            guard let now = host.project.pointCloud(id: moving.id), now.placement == moving.placement, now.attitude == moving.attitude else { throw AgentToolError("The point cloud was moved while the fit was worked out: nothing was changed. Try again.") }
                            host.mutate("Agent: Cloud to Cloud") { p in if let i = p.pointCloudIndex(moving.id) { p.pointClouds[i] = p.pointClouds[i].applying(r.transform) } }
                        }
                        if !r.converged { o["note"] = .string("It was still moving after \(r.iterations) rounds: run it again from where it is.") }
                        return AgentToolResult(json: .object(o))
                    }
                }
            }),

            AgentTool(name: "crop_point_cloud", title: "Crop a point cloud",
                      description: "Sets what part of a cloud shows; everything that reads the cloud (pictures, sections, sampling, draping, classifying, fitting) then reads only that. A box (box, around, or bottom and top alone) is a crop box of the drawing: it crops every cloud in it, not only the one named, and the user can select it in the drawing to move, resize or delete it. A polygon is the named cloud's own. box is an upright box: a center [x, y], a length along its rotation and a width across it, with bottom and top elevations (the cloud's whole height if left out). around is the same for an unrotated [min x, min y, max x, max y]. polygon is a plan outline, with optional bottom and top. invert shows what is outside instead. The new crop replaces the cloud's crops unless keep_existing. clear removes every crop. The user sees the box in the app and can drag its grips. Use it to cut a scan down to the site, to take a slice by elevation (a floor, a ceiling), or to hide a tree canopy before draping.",
                      inputSchema: Schema.object(["cloud": cloudArgument,
                                                  "box": Schema.object(["center": Schema.numbers("[x, y]"), "length": Schema.number("Size along the rotation."), "width": Schema.number("Size across it."),
                                                                        "rotation": Schema.number("Degrees counter-clockwise from east (default 0).")], required: ["center", "length", "width"]),
                                                  "around": Schema.numbers("[min x, min y, max x, max y]: an unrotated box."),
                                                  "polygon": Schema.points("[[x, y], …]: a plan outline of at least three vertices."),
                                                  "bottom": Schema.number("Lowest elevation shown."), "top": Schema.number("Highest elevation shown."),
                                                  "invert": Schema.bool("Show what is outside the crop instead of what is inside."),
                                                  "keep_existing": Schema.bool("Keep the crops there are (the cloud's own outlines and the drawing's crop boxes) instead of replacing them. What shows is then inside all of them (and outside any inverted one)."),
                                                  "clear": Schema.bool("Remove every crop: the whole cloud shows.")]),
                      readOnly: false) { a in
                let p = host.project, unit = p.linearUnit
                let c = try cloud(named: a["cloud"]?.string, in: p)
                if a["clear"]?.bool == true, a["box"] == nil, a["around"] == nil, a["polygon"] == nil {
                    let boxes = p.cropBoxes.count, own = c.ownCrops.count
                    host.mutate("Agent: Uncrop Point Cloud") { p in
                        if let i = p.pointCloudIndex(c.id) { p.pointClouds[i].crops.removeAll() }
                        p.cropBoxes = []
                        p.syncCropBoxes()
                    }
                    return AgentToolResult("Removed \(own) crop\(own == 1 ? "" : "s") from \"\(c.name)\" and the drawing's \(boxes) crop box\(boxes == 1 ? "" : "es"): the whole cloud shows.")
                }
                let whole = c.elevationRange(drawingUnit: unit)
                let margin = max((whole.upperBound - whole.lowerBound) * 0.01, 0.01)
                let bottom = a["bottom"]?.double, top = a["top"]?.double
                if let lo = bottom, let hi = top, hi <= lo { throw AgentToolError("top must be above bottom.") }
                let inverted = a["invert"]?.bool ?? false
                var crop: PointCloudCrop
                var said: String
                if let b = a["box"], b.object != nil {
                    guard let center = point2(b["center"]), let length = b["length"]?.double, let width = b["width"]?.double, length > 0, width > 0 else { throw AgentToolError("box needs center [x, y], length and width.") }
                    let lo = bottom ?? whole.lowerBound - margin, hi = top ?? whole.upperBound + margin
                    let box = CropBox(center: Point3D(x: center.x, y: center.y, z: (lo + hi) / 2), length: length, width: width, height: hi - lo, rotation: (b["rotation"]?.double ?? 0) * .pi / 180)
                    crop = PointCloudCrop(name: "Crop Box", box: box, inverted: inverted)
                    said = String(format: "a box %.2f by %.2f about %.2f, %.2f, from elevation %.2f to %.2f", length, width, center.x, center.y, lo, hi)
                } else if let w = window(a["around"]) {
                    guard w.width > 0, w.height > 0 else { throw AgentToolError("around needs [min x, min y, max x, max y] with some size.") }
                    let lo = bottom ?? whole.lowerBound - margin, hi = top ?? whole.upperBound + margin
                    crop = PointCloudCrop(name: "Crop Box", box: CropBox(around: w, z: lo...hi), inverted: inverted)
                    said = String(format: "a box over x %.2f to %.2f, y %.2f to %.2f, from elevation %.2f to %.2f", w.minX, w.maxX, w.minY, w.maxY, lo, hi)
                } else if let raw = a["polygon"]?.array {
                    let vertices = raw.compactMap { point2($0) }
                    guard vertices.count >= 3 else { throw AgentToolError("polygon needs at least three [x, y] vertices.") }
                    crop = PointCloudCrop(name: "Crop", vertices: vertices, inverted: inverted, minZ: bottom, maxZ: top)
                    said = "an outline of \(vertices.count) vertices" + (bottom != nil || top != nil ? String(format: ", from elevation %@ to %@", bottom.map { String(format: "%.2f", $0) } ?? "the bottom", top.map { String(format: "%.2f", $0) } ?? "the top") : "")
                } else if bottom != nil || top != nil, let b = c.bounds(drawingUnit: unit) {
                    let lo = bottom ?? whole.lowerBound - margin, hi = top ?? whole.upperBound + margin
                    crop = PointCloudCrop(name: "Crop Box", box: CropBox(around: b.expanded(by: max(b.width, b.height) * 0.001 + 0.01), z: lo...hi), inverted: inverted)
                    said = String(format: "a slice from elevation %.2f to %.2f", lo, hi)
                } else { throw AgentToolError("Give box, around, polygon, bottom and/or top, or clear.") }
                let keep = a["keep_existing"]?.bool ?? false
                // A box is the drawing's: it crops every cloud. An outline is this cloud's own.
                let others = c.ownCrops.count + p.cropBoxes.count
                if keep { crop.name = p.uniqueName(crop.name, existing: c.ownCrops.map(\.name) + p.cropBoxes.map(\.name)) }
                host.mutate("Agent: Crop Point Cloud") { p in
                    guard let i = p.pointCloudIndex(c.id) else { return }
                    if !keep { p.pointClouds[i].crops.removeAll(); p.cropBoxes = [] }
                    if crop.box != nil { p.cropBoxes.append(crop) } else { p.pointClouds[i].crops.append(crop) }
                    p.syncCropBoxes()
                }
                return AgentToolResult("\"\(c.name)\" now shows only what is \(inverted ? "outside" : "inside") \(said)" + (crop.box != nil && p.pointClouds.count > 1 ? " (a box crops every cloud in the drawing)" : "") + (keep && others > 0 ? " and the \(others) other crop\(others == 1 ? "" : "s")" : "") + ". render_point_cloud shows the result; crop_point_cloud with clear brings the whole cloud back.")
            },

            AgentTool(name: "set_point_cloud_display", title: "Choose what a point cloud shows",
                      description: "Which classes of a cloud show, and how it is coloured in the app. show \"ground\" leaves only points classed Ground (after auto_classify_point_cloud), \"non-ground\" everything else, \"all\" everything; classes lists exactly the class numbers to show. What does not show is not read by the other point cloud tools either, so showing ground only makes pictures, sections and draping see the bare ground. color_by sets the colours in the app's views.",
                      inputSchema: Schema.object(["cloud": cloudArgument, "show": ["type": "string", "enum": ["all", "ground", "non-ground"], "description": "Which points show."],
                                                  "classes": Schema.array(["type": "integer"], "The class numbers to show (others are hidden)."),
                                                  "color_by": ["type": "string", "enum": ["color", "intensity", "elevation", "class"], "description": "How the app colours the cloud."]]),
                      readOnly: false) { a in
                let c = try cloud(named: a["cloud"]?.string, in: host.project)
                var style = c.style
                var said: [String] = []
                if let list = a["classes"]?.array {
                    let on = Set(list.compactMap(\.int))
                    guard !on.isEmpty else { throw AgentToolError("classes needs at least one class number.") }
                    style.hiddenClasses = Set((0..<256).filter { !on.contains($0) })
                    said.append("shows classes " + on.sorted().map(String.init).joined(separator: ", "))
                } else if let show = a["show"]?.string?.lowercased() {
                    if show.hasPrefix("a") { style.setClassFilter(.all) } else if show.hasPrefix("g") { style.setClassFilter(.ground) } else if show.hasPrefix("n") { style.setClassFilter(.nonGround) }
                    else { throw AgentToolError("show is all, ground or non-ground.") }
                    said.append("shows " + style.classFilter.rawValue.lowercased())
                }
                if let mode = a["color_by"]?.string?.lowercased() {
                    switch mode {
                    case "color": style.colorMode = .scan
                    case "intensity": style.colorMode = .intensity
                    case "elevation": style.colorMode = .elevation
                    case "class": style.colorMode = .classification
                    default: throw AgentToolError("color_by is color, intensity, elevation or class.")
                    }
                    said.append("is coloured by " + mode)
                }
                guard !said.isEmpty else { throw AgentToolError("Give show, classes or color_by.") }
                host.mutate("Agent: Point Cloud Display") { p in if let i = p.pointCloudIndex(c.id) { p.pointClouds[i].style = style } }
                return AgentToolResult("\"\(c.name)\" now " + said.joined(separator: " and ") + ".")
            },

            AgentTool(name: "attach_point_cloud", title: "Attach a point cloud file",
                      description: "Attaches a scan to the drawing from a file on this Mac: LAS, LAZ or COPC, E57, PLY, or text (XYZ, PTS, CSV). A file that is not already indexed (COPC) is indexed first into a .copc.laz beside the drawing (or beside the file when the drawing is not saved), which for a large scan takes minutes: if the reply says it is still working, get_drawing says how far along it is. unit says what the file's coordinates are in when that differs from the drawing; the cloud is then scaled to the drawing. The cloud comes in where its coordinates put it.",
                      inputSchema: Schema.object(["path": Schema.string("The file's full path."), "name": Schema.string("A name for the cloud (default the file's)."),
                                                  "unit": ["type": "string", "enum": ["feet", "metres", "US survey feet"], "description": "The unit of the file's coordinates (default: what the file says, else the drawing's)."],
                                                  "layer": Schema.string("The layer to put it on (default \"0\").")], required: ["path"]),
                      readOnly: false, staged: { a in
                guard let path = a["path"]?.string, !path.isEmpty else { throw AgentToolError("Give the file's path.") }
                let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                guard FileManager.default.fileExists(atPath: url.path) else { throw AgentToolError("There is no file at \(url.path).") }
                guard PointCloudConverter.supportedExtensions.contains(url.pathExtension.lowercased()) else { throw AgentToolError("\(url.lastPathComponent) is not a point cloud this can read (LAS, LAZ, COPC, E57, PLY, XYZ, PTS, TXT, CSV).") }
                var unit: LinearUnit?
                if let wanted = a["unit"]?.string?.lowercased() {
                    if wanted.contains("survey") { unit = .usSurveyFoot } else if wanted.hasPrefix("f") { unit = .foot } else if wanted.hasPrefix("m") { unit = .meter }
                    else { throw AgentToolError("The unit is feet, metres or US survey feet.") }
                }
                let hostURL = host.drawingURL
                let base = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".copc", with: "")
                let name = a["name"]?.string ?? base, layer = a["layer"]?.string ?? "0"
                return AgentWork("Attaching \(url.lastPathComponent)") { progress, cancelled in
                    var file = url
                    var indexed: PointCloudIndexer.Result?
                    var source = PointCloudConverter.needsConversion(url) ? nil : try LasFile(url: url)
                    if source?.isCOPC != true {
                        // Index into a new file; one of the same name that is already there is never written over.
                        let folder = (hostURL ?? url).deletingLastPathComponent()
                        var out = folder.appendingPathComponent(base + ".copc.laz"), n = 2
                        while FileManager.default.fileExists(atPath: out.path) { out = folder.appendingPathComponent("\(base)-\(n).copc.laz"); n += 1 }
                        var temp: URL?
                        defer { if let t = temp { try? FileManager.default.removeItem(at: t) } }
                        do {
                            if source == nil {
                                let t = folder.appendingPathComponent(".\(base)-convert-\(UUID().uuidString.prefix(6)).las")
                                temp = t
                                _ = try PointCloudConverter.convertToLAS(url, to: t, progress: { progress($0 * 0.3) }, isCancelled: cancelled)
                                source = try LasFile(url: t)
                            }
                            let share = temp == nil ? 0.0 : 0.3
                            indexed = try PointCloudIndexer.build(source: source!, to: out, progress: { _, f in progress(share + f * (1 - share)) }, isCancelled: cancelled)
                        } catch { try? FileManager.default.removeItem(at: out); throw error }
                        file = out
                    }
                    let opened = try LasFile(url: file)
                    let crs = opened.wkt.flatMap { wkt -> String? in
                        guard let open = wkt.firstIndex(of: "\""), let close = wkt[wkt.index(after: open)...].firstIndex(of: "\"") else { return nil }
                        let s = String(wkt[wkt.index(after: open)..<close]); return s.isEmpty ? nil : s
                    }
                    var cloud = PointCloud(name: name, path: file.path, sourcePath: url.path, layer: layer, unit: unit ?? opened.crsUnit, coordinateSystem: crs,
                                           pointCount: indexed?.pointCount ?? opened.header.pointCount, minimum: indexed?.minimum ?? opened.header.min, maximum: indexed?.maximum ?? opened.header.max)
                    return {
                        cloud.name = host.project.uniquePointCloudName(name)
                        if let rel = ExternalReference.relativePath(of: file, to: host.drawingURL) { cloud.path = rel; cloud.isRelative = true }
                        host.mutate("Agent: Attach Point Cloud") { p in _ = p.ensureLayer(cloud.layer); p.pointClouds.append(cloud) }
                        let drawingUnit = host.project.linearUnit
                        let z = cloud.elevationRange(drawingUnit: drawingUnit)
                        return AgentToolResult(json: ["attached": .string(cloud.name), "points": .number(Double(cloud.pointCount)), "file": .string(file.path), "indexed": .bool(indexed != nil),
                                                      "extents": bounds(cloud.bounds(drawingUnit: drawingUnit)), "elevations": [.rounded(z.lowerBound), .rounded(z.upperBound)],
                                                      "coordinate_system": crs.map { .string($0) } ?? .null])
                    }
                }
            }),
        ]
    }
}
