import Foundation

/// What the tools work on: the drawing, a way to change it as one undoable step, and the things only the
/// running app can do (its command line, a picture of the plan view, undo).
public protocol AgentHost: AnyObject {
    var project: Project { get }
    var drawingURL: URL? { get }
    /// False when there is no drawing to work on (the bridge with the app away).
    var isAvailable: Bool { get }
    func mutate(_ action: String, _ change: (inout Project) -> Void)
    func runCommands(_ lines: [String], keepOpen: Bool) throws -> String
    func renderPlan(bounds: Bounds2D?, pixelWidth: Int) throws -> Data
    /// A picture of the 3D model from `azimuth` (the compass direction the eye stands in, degrees clockwise
    /// from north) and `tilt` degrees above the horizon, of everything or of a box of the drawing.
    /// `parallel` draws it as an orthographic view (no perspective: parallel lines stay parallel).
    func renderModel(azimuth: Double, tilt: Double, bounds: Bounds2D?, elevations: ClosedRange<Double>?, pixelWidth: Int, parallel: Bool) throws -> Data
    func undo() throws -> String
    /// The surfaces a tool can read or compare: the drawing's, the ones hardscapes list, and in the app the
    /// ones corridors and gradings make.
    var reportSurfaces: [TinSurface] { get }
}

public extension AgentHost {
    var isAvailable: Bool { true }
    var reportSurfaces: [TinSurface] { project.surfaces + project.hardscapeSurfaces }
    func renderModel(azimuth: Double, tilt: Double, bounds: Bounds2D?, elevations: ClosedRange<Double>?, pixelWidth: Int, parallel: Bool) throws -> Data { throw AgentToolError("A picture of the 3D model needs the drawing open in Civil Studio Desktop; this connector is working on a file.") }
    func runCommands(_ lines: [String], keepOpen: Bool) throws -> String { throw AgentToolError("The command line needs the drawing open in Civil Studio Desktop; this connector is working on a file.") }
    func renderPlan(bounds: Bounds2D?, pixelWidth: Int) throws -> Data { throw AgentToolError("A picture of the plan needs the drawing open in Civil Studio Desktop; this connector is working on a file.") }
    func undo() throws -> String { throw AgentToolError("Undo needs the drawing open in Civil Studio Desktop; this connector is working on a file.") }
}

/// JSON Schema, written short.
enum Schema {
    static func object(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(required.map { .string($0) }), "additionalProperties": false]
    }
    static func string(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
    static func number(_ description: String) -> JSONValue { ["type": "number", "description": .string(description)] }
    static func integer(_ description: String) -> JSONValue { ["type": "integer", "description": .string(description)] }
    static func bool(_ description: String) -> JSONValue { ["type": "boolean", "description": .string(description)] }
    static func array(_ items: JSONValue, _ description: String) -> JSONValue { ["type": "array", "items": items, "description": .string(description)] }
    static func strings(_ description: String) -> JSONValue { array(["type": "string"], description) }
    /// A list of numbers, such as [x, y].
    static func numbers(_ description: String) -> JSONValue { array(["type": "number"], description) }
    static func points(_ description: String) -> JSONValue { array(["type": "array", "items": ["type": "number"]], description) }
    static func loose(_ description: String) -> JSONValue { ["type": "object", "description": .string(description), "additionalProperties": true] }
}

public enum AgentToolbox {
    public static let version = "0.1.0"

    public static let instructions = """
    Civil Studio Desktop is a civil design program (surfaces, pipe networks, hardscapes, alignments, plain CAD). These tools work on the drawing that is open in it; every change is one undo step the user can see.

    Coordinates: x is the easting and y the northing, in the drawing's unit (get_drawing says which); z is the elevation. Angles are degrees counter-clockwise from east.

    Working from a PDF plan sheet:
    1. pdf_info, then pdf_render to look at the sheet (render a region to read small text).
    2. pdf_text returns every piece of text with its position on the page (with marks, also the symbol each sits beside: a spot elevation is at its cross, not at its number); pdf_linework summarises the vector lines by colour and width and lists them. Positions are in PDF points (72 to the inch) from the page's bottom-left corner until the sheet is placed.
    3. place_pdf ties two points on the page to two points in the drawing (a coordinate grid tick, a labelled control point, or the sheet's scale: at 1 in = 20 ft, 72 points along the page are 20 ft). After that, pdf_text and pdf_linework report drawing coordinates.
    4. Build from what the sheet says, not from what it looks like: add_points for spot elevations; for contours, pdf_crossings along a cut from one labelled contour to the next gives the unlabelled ones between them their elevations, and import_pdf_linework brings the lines in at their elevations; then create_surface. create_pipe_network, add_structures and add_pipes follow the structure table and pipe labels.
    5. Check your work: get_surface and sample_surface against spot elevations, get_pipe_network (it lists pipes that run uphill or sit too shallow), and render_plan to look at the result over the sheet.

    Pavement (walks, slabs, drives, pads, patios) is a hardscape:
    1. Its edge is a closed breakline at finish grade, and any ridge, valley or crown inside it is another breakline (a grade break). Take the elevations from the plan's spot grades; where there are none, sample_surface gives the ground. create_hardscape takes the vertices directly, or the names of breaklines made with add_breaklines.
    2. Say what it is made of: a pavement section by name (list_catalog lists them), courses from the top down, or one material and a thickness. Thicknesses are in inches in foot drawings and millimetres in metric ones.
       Concrete can also have: islands (closed breaklines inside the edge that are left out, such as a planter or tree well), control joints and an isolation joint, expansion joints (a filler size, a spacing, one way or both, with a void cap and Sikaflex counted in tubes; save_sealant_tube sets how much joint a tube seals), reinforcement (welded wire mesh, a rebar grid, or fibre), and curbs or thickened edges round the perimeter or along another breakline (a curb section by name, or a kind with sizes). All of these go in the same create_hardscape call; with replace, one that is not mentioned is kept and false removes it.
    3. Check it with get_hardscape (areas, slope range, each course's volume, warnings) and look at it with render_plan or render_3d. A hardscape has three levels: the finish surface (the top of the hardscape), finish grade (the top of the base, under the concrete, asphalt or pavers) and subgrade (the bottom of the base). With finish_surface, finish_grade_surface or subgrade_surface, or afterwards with hardscape_surfaces for one hardscape or all of them, each is also a surface: create_report "volumes" compares it with the ground.
    4. create_report "hardscape" gives quantities, with curbs, joints and reinforcement; "formwork" gives the form boards, stakes and a cut list for the concrete ones (islands and both faces of curbs included), from a formwork template (save_formwork_template makes or changes one, and can price it and reuse forms from pour to pour). export_ifc writes pipes, hardscapes and curbs to an IFC file.

    Changing what is there:
    - Grades: get_breakline lists a breakline vertex by vertex (station, elevation, grade ahead) and reads it at any point along it; edit_breakline sets elevations and grades, raises the line, or adds a vertex at a station or a place on it. A hardscape or a surface built on the breakline follows, so adjust a slab's slope on its edge and grade breaks and check with get_hardscape.
    - Moving: move_objects shifts points, breaklines, hardscapes, pipe networks, layers, point clouds and PDF sheets by [dx, dy, dz], or from one [x, y, z] to another (the difference in z is the rise). On the command line (run_command), MOVE and COPY take points as x,y,z the same way.
    - Point groups: set_point_group makes a group or changes one (points in or out by number, the description it looks for); list_points with a group's name lists what it holds, and get_drawing lists the groups.
    - Hiding: set_visibility switches objects off and on as the eyes in the Prospector do; hidden things are left out of render_plan and render_3d but stay in the drawing.

    Working from a point cloud (a laser scan or photogrammetry attached to the drawing):
    1. get_point_cloud says what it holds: extents, elevations, point spacing, classes, crops. If its points have no classes (all 0 or 1), auto_classify_point_cloud finds the ground, vegetation and buildings. crop_point_cloud cuts it down to the area of interest (a crop is the drawing's and crops every cloud in it; set_point_cloud_crop switches one off, inverts, resizes or removes it), and set_point_cloud_display can show ground only; every tool reads only what the cloud shows.
    2. Look before drawing: render_point_cloud is the scan from above (relief or elevation with shade shows curbs, walls and banks as lines of light and dark; color or intensity shows paint and pavement). Start with the whole cloud, then give extents to look closer: the reply says what a pixel measures and how to turn a pixel into coordinates. point_cloud_section cuts across a feature and shows its shape (a curb's face, a ditch) with elevations at stations.
    3. Make the linework: trace a feature as [x, y] vertices from the picture and drape_to_point_cloud turns it into a breakline with the scan's elevations (rule lowest for a flow line or ground under grass, highest for the top of a curb or wall, median for clean pavement, ground on a classified cloud). extract_point_cloud_feature with kind edge and follow traces a sharp edge by itself from one place on it. sample_point_cloud reads single elevations.
    4. Check it: render_point_cloud draws breaklines in yellow over the scan; cut point_cloud_section across a line to see that it sits on the feature. Then create_surface from the breaklines (and points), or create_hardscape from a closed one.
    Keep traced lines to what the scan shows: where it is thin or hidden (under a parked car, behind a wall), say so rather than guess.

    Say plainly what you could not read or had to assume. The result is a draft for an engineer to check.
    """

    /// Every tool, working on `host`.
    public static func tools(host: AgentHost) -> [AgentTool] {
        var list = drawingTools(host: host) + editTools(host: host) + pipeTools(host: host) + siteworkTools(host: host) + reportTools(host: host) + pointCloudTools(host: host)
        #if canImport(PDFKit)
        list += pdfTools(host: host)
        #endif
        list += appTools(host: host)
        return list.map { tool in
            var guarded = tool
            guarded.handler = { [weak host] arguments in
                guard let host, host.isAvailable else { throw AgentToolError(MCPBridge.offline) }
                return try tool.handler(arguments)
            }
            if let staged = tool.staged {
                guarded.staged = { [weak host] arguments in
                    guard let host, host.isAvailable else { throw AgentToolError(MCPBridge.offline) }
                    return try staged(arguments)
                }
            }
            return guarded
        }
    }

    // MARK: Helpers

    static func unitName(_ u: LinearUnit) -> String {
        switch u {
        case .meter: return "metres"
        case .foot: return "feet"
        case .usSurveyFoot: return "US survey feet"
        }
    }

    static func bounds(_ b: Bounds2D?) -> JSONValue {
        guard let b else { return .null }
        return [.rounded(b.minX), .rounded(b.minY), .rounded(b.maxX), .rounded(b.maxY)]
    }

    /// The numbers a list starts with ([x, y, z, "description"] gives x, y, z).
    static func leading(_ v: JSONValue) -> [Double]? {
        guard let a = v.array else { return nil }
        var out: [Double] = []
        for item in a { if case .number(let n) = item { out.append(n) } else { break } }
        return out
    }

    /// [x, y] or {x, y} (also easting/northing, e/n).
    static func point2(_ v: JSONValue?) -> Point2D? {
        guard let v else { return nil }
        if let n = leading(v), n.count >= 2 { return Point2D(x: n[0], y: n[1]) }
        if let x = (v["x"] ?? v["easting"] ?? v["e"])?.double, let y = (v["y"] ?? v["northing"] ?? v["n"])?.double { return Point2D(x: x, y: y) }
        return nil
    }

    static func point3(_ v: JSONValue?) -> Point3D? {
        guard let v else { return nil }
        if let n = leading(v), n.count >= 3 { return Point3D(x: n[0], y: n[1], z: n[2]) }
        if let p = point2(v), let z = (v["z"] ?? v["elevation"] ?? v["invert"])?.double { return Point3D(x: p.x, y: p.y, z: z) }
        return nil
    }

    static func names(_ v: JSONValue?) -> [String] {
        if let s = v?.string { return [s] }
        return v?.array?.compactMap(\.string) ?? []
    }

    /// A surface by name: one of the drawing's, or one a hardscape (in the app also a corridor or a grading) makes.
    static func surface(named name: String?, in p: Project, among all: [TinSurface]? = nil) throws -> TinSurface {
        let surfaces = all ?? p.surfaces
        guard let name, !name.isEmpty else {
            if p.surfaces.count == 1 { return p.surfaces[0] }
            if surfaces.count == 1 { return surfaces[0] }
            throw AgentToolError(surfaces.isEmpty ? "The drawing has no surface." : "Say which surface: " + surfaces.map(\.name).joined(separator: ", ") + ".")
        }
        guard let s = surfaces.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw AgentToolError("There is no surface called \"\(name)\". " + (surfaces.isEmpty ? "The drawing has none." : "There are: " + surfaces.map(\.name).joined(separator: ", ") + "."))
        }
        return s
    }

    static func surfaceSummary(_ s: TinSurface) -> JSONValue {
        var o: [String: JSONValue] = ["name": .string(s.name), "points": .number(Double(s.vertices.count)), "triangles": .number(Double(s.triangles.count)), "extents": bounds(s.bounds)]
        if let r = s.elevationRange { o["lowest"] = .rounded(r.lowerBound); o["highest"] = .rounded(r.upperBound) }
        return .object(o)
    }

    // MARK: Drawing, points and surfaces

    static func drawingTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "get_drawing", title: "Describe the drawing",
                      description: "What the open drawing holds: its unit, extents, points and point groups, surfaces (and the ones hardscapes, corridors and gradings make), pipe networks, hardscapes, breaklines, alignments, layers with objects on them, placed PDF sheets, and anything hidden (hidden objects stay in the drawing but are not drawn; run_command with OBJECTOFF or OBJECTON and a name hides or shows one). Start here.",
                      inputSchema: Schema.object([:]), readOnly: true) { _ in
                let p = host.project
                var layerCounts: [String: Int] = [:]
                for e in p.entities { layerCounts[e.layer, default: 0] += 1 }
                var o: [String: JSONValue] = [
                    "name": .string(p.name),
                    "file": host.drawingURL.map { .string($0.path) } ?? .null,
                    "unit": .string(unitName(p.linearUnit)),
                    "volume_unit": .string(p.volumeUnit.name.lowercased()),
                    "extents": bounds(p.bounds),
                    "points": .number(Double(p.points.count)),
                    "point_groups": .array(p.pointGroups.map { g -> JSONValue in
                        var row: [String: JSONValue] = ["name": .string(g.name), "points": .number(Double(g.members(in: p.points).count))]
                        if let d = g.descriptionPattern, !d.isEmpty { row["description"] = .string(d) }
                        return .object(row)
                    }),
                    "surfaces": .array(p.surfaces.map(surfaceSummary)),
                    "pipe_networks": .array(p.pipeNetworks.map { ["name": .string($0.name), "pipes": .number(Double($0.runs.count)), "structures": .number(Double($0.structures.count))] }),
                    "hardscapes": .array(p.hardscapes.map { ["name": .string($0.name), "section": .string($0.section.name), "material": .string($0.section.surface?.material.label ?? "")] }),
                    "derived_surfaces": .array(host.reportSurfaces.filter { s in !p.surfaces.contains { $0.id == s.id } }.map(surfaceSummary)),
                    "alignments": .array(p.alignments.map { .string($0.name) }),
                    "breaklines": .array(p.sites.flatMap(\.featureLines).map { ["name": .string($0.name), "closed": .bool($0.closed), "vertices": .number(Double($0.points.count))] }),
                    "layers": .array(layerCounts.sorted { $0.key < $1.key }.map { ["name": .string($0.key), "objects": .number(Double($0.value))] }),
                    "pdf_sheets": .array(p.pdfUnderlays.map { u in
                        ["name": .string(u.name), "path": .string(u.fileURL(hostURL: host.drawingURL)?.path ?? u.path), "page": .number(Double(u.pageIndex + 1)),
                         "units_per_inch": .rounded(u.unitsPerInch), "rotation": .rounded(u.rotation * 180 / .pi, 2)]
                    }),
                ]
                if !p.pointClouds.isEmpty {
                    o["point_clouds"] = .array(p.pointClouds.map { c in
                        var d: [String: JSONValue] = ["name": .string(c.name), "points": .number(Double(c.pointCount)), "extents": bounds(c.bounds(drawingUnit: p.linearUnit)), "crops": .number(Double(c.crops.count))]
                        if c.style.classFilter != .all { d["shows"] = .string(c.style.classFilter.rawValue.lowercased()) }
                        return .object(d)
                    })
                }
                // The drawing's point cloud crops: each crops every cloud.
                if !p.drawingCrops.isEmpty { o["point_cloud_crops"] = .array(p.drawingCrops.map(cropSummary)) }
                // Long work started for an agent: what is still going, and what finished after its caller stopped waiting.
                for (k, v) in AgentJobs.shared.report() { o[k] = v }
                // What the user has switched off with the eye in the Prospector: still in the drawing, not drawn (render_plan leaves it out).
                let off = p.switchables.filter { p.isOff($0.id) }
                if !off.isEmpty { o["hidden"] = .array(off.map { ["kind": .string($0.kind), "name": .string($0.name)] }) }
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "set_unit", title: "Set the drawing's units",
                      description: "Sets the drawing's units. unit says what the coordinates are in (feet, metres or US survey feet): nothing is moved or scaled, and the stock pipe and structure catalogs switch to sizes in that unit, so set it to match the plan before building anything. volume_unit says what every volume is reported in (cubic yards, cubic feet or cubic metres); it is one setting for the whole drawing, cubic yards in foot drawings and cubic metres in metric ones unless changed.",
                      inputSchema: Schema.object(["unit": ["type": "string", "enum": ["feet", "metres", "US survey feet"], "description": "The unit of the coordinates."],
                                                  "volume_unit": ["type": "string", "enum": ["cubic yards", "cubic feet", "cubic metres"], "description": "The unit volumes are reported in."]]),
                      readOnly: false) { a in
                var said: [String] = []
                if let wanted = a["unit"]?.string?.lowercased() {
                    let unit: LinearUnit
                    if wanted.contains("survey") { unit = .usSurveyFoot } else if wanted.hasPrefix("f") { unit = .foot } else if wanted.hasPrefix("m") { unit = .meter }
                    else { throw AgentToolError("The unit is feet, metres or US survey feet.") }
                    let was = host.project.linearUnit
                    host.mutate("Agent: Set Unit") { $0.setLinearUnit(unit) }
                    said.append(was == unit ? "The drawing is already in \(unitName(unit))." : "The drawing is now in \(unitName(unit)) (it was in \(unitName(was))); coordinates were not changed.")
                }
                if let wanted = a["volume_unit"]?.string?.lowercased() {
                    let unit: VolumeUnit
                    if wanted.contains("y") { unit = .cubicYard } else if wanted.contains("f") { unit = .cubicFoot } else if wanted.contains("m") { unit = .cubicMeter }
                    else { throw AgentToolError("The volume unit is cubic yards, cubic feet or cubic metres.") }
                    host.mutate("Agent: Set Volume Unit") { $0.volumeUnit = unit }
                    said.append("Volumes are reported in \(unit.name.lowercased()).")
                }
                guard !said.isEmpty else { throw AgentToolError("Give unit, volume_unit or both.") }
                return AgentToolResult(said.joined(separator: " "))
            },

            AgentTool(name: "list_points", title: "List points",
                      description: "The drawing's survey points as [number, x, y, z, description] rows, all of them or one point group's.",
                      inputSchema: Schema.object(["group": Schema.string("A point group's name; leave out for every point."),
                                                  "limit": Schema.integer("Most rows to return (default 200, at most 2000)."), "offset": Schema.integer("Rows to skip (default 0).")]),
                      readOnly: true) { a in
                let p = host.project
                var points = p.points
                if let g = a["group"]?.string, !g.isEmpty {
                    guard let group = p.pointGroups.first(where: { $0.name.caseInsensitiveCompare(g) == .orderedSame }) else { throw AgentToolError("There is no point group called \"\(g)\".") }
                    points = group.members(in: points)
                }
                let offset = max(0, a["offset"]?.int ?? 0), limit = max(1, min(2000, a["limit"]?.int ?? 200))
                let rows = points.sorted { $0.number < $1.number }.dropFirst(offset).prefix(limit)
                return AgentToolResult(json: ["total": .number(Double(points.count)), "columns": ["number", "x", "y", "z", "description"],
                                              "points": .array(rows.map { [.number(Double($0.number)), .rounded($0.location.x), .rounded($0.location.y), .rounded($0.location.z), .string($0.rawDescription)] })])
            },

            AgentTool(name: "add_points", title: "Add points",
                      description: "Adds survey points (spot elevations, structure rims, anything with x, y and z). Each is {x, y, z, description} or [x, y, z, \"description\"]. Give a group name to collect them in a point group, which create_surface can build from.",
                      inputSchema: Schema.object(["points": Schema.array(["description": "{x, y, z, description, number} or [x, y, z, description]"], "The points to add."),
                                                  "group": Schema.string("A point group to put them in (made if it does not exist).")], required: ["points"]),
                      readOnly: false) { a in
                guard let raw = a["points"]?.array, !raw.isEmpty else { throw AgentToolError("Give the points to add.") }
                var incoming: [CogoPoint] = []
                var next = host.project.nextPointNumber
                for (i, v) in raw.enumerated() {
                    guard let at = point3(v) else { throw AgentToolError("Point \(i + 1) needs x, y and z: \(v.text)") }
                    let description = v["description"]?.string ?? v.array?.dropFirst(3).first?.string ?? ""
                    let number = v["number"]?.int ?? next
                    next = max(next, number) + 1
                    incoming.append(CogoPoint(number: number, location: at, rawDescription: description))
                }
                let groupName = a["group"]?.string ?? ""
                var numbers: [Int] = []
                host.mutate("Agent: Add Points") { p in
                    let before = Set(p.points.map(\.id))
                    _ = p.addPoints(incoming)
                    let added = p.points.filter { !before.contains($0.id) }
                    numbers = added.map(\.number).sorted()
                    _ = p.applyDescriptionKeys(to: Set(added.map(\.id)))
                    guard !groupName.isEmpty else { return }
                    if let i = p.pointGroups.firstIndex(where: { $0.name.caseInsensitiveCompare(groupName) == .orderedSame }) { p.pointGroups[i].explicitPointNumbers.formUnion(numbers) }
                    else { p.pointGroups.append(PointGroup(name: groupName, explicitPointNumbers: Set(numbers))) }
                }
                let range = numbers.first.map { first in numbers.count > 1 ? "numbers \(first) to \(numbers.last!)" : "number \(first)" } ?? ""
                return AgentToolResult("Added \(numbers.count) point\(numbers.count == 1 ? "" : "s"), \(range)" + (groupName.isEmpty ? "." : ", in point group \"\(groupName)\"."))
            },

            AgentTool(name: "set_point_group", title: "Make or change a point group",
                      description: "Makes a point group, or changes the one of that name: puts survey points in it by number, takes points out, and sets the description it looks for (\"TC*\" holds every point whose description starts with TC). list_points with the group's name lists what it holds. A point the group holds by its description cannot be taken out by number: the reply names those, and the way out is to change the description the group looks for, or the point's.",
                      inputSchema: Schema.object(["name": Schema.string("The point group (made if there is none by that name)."),
                                                  "add": Schema.array(["type": "integer"], "Numbers of the points to put in it."),
                                                  "remove": Schema.array(["type": "integer"], "Numbers of the points to take out of it."),
                                                  "description": Schema.string("The description the group looks for, with * for any run of characters and ? for one; an empty string for none."),
                                                  "rename": Schema.string("A new name for the group.")], required: ["name"]),
                      readOnly: false) { a in
                guard let name = a["name"]?.string?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { throw AgentToolError("Give the point group's name.") }
                let p = host.project
                let add = Set((a["add"]?.array ?? []).compactMap(\.int)), remove = Set((a["remove"]?.array ?? []).compactMap(\.int))
                guard add.isDisjoint(with: remove) else { throw AgentToolError("These numbers are in both add and remove: \(add.intersection(remove).sorted().map(String.init).joined(separator: ", ")).") }
                let known = Set(p.points.map(\.number))
                let unknown = add.union(remove).subtracting(known).sorted()
                guard unknown.isEmpty else { throw AgentToolError("There \(unknown.count == 1 ? "is no point" : "are no points") numbered \(unknown.map(String.init).joined(separator: ", ")).") }
                var group = p.pointGroups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? PointGroup(name: name)
                let made = !p.pointGroups.contains { $0.id == group.id }
                guard !group.includeAll else { throw AgentToolError("\(group.name) holds every point and cannot be changed.") }
                let before = Set(group.members(in: p.points).map(\.number))
                if let newName = a["rename"]?.string?.trimmingCharacters(in: .whitespaces), !newName.isEmpty, newName.caseInsensitiveCompare(group.name) != .orderedSame {
                    guard !p.pointGroups.contains(where: { $0.name.caseInsensitiveCompare(newName) == .orderedSame }) else { throw AgentToolError("There is a point group called \"\(newName)\" already.") }
                    group.name = newName
                }
                if let pattern = a["description"]?.string { group.descriptionPattern = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? nil : pattern.trimmingCharacters(in: .whitespaces) }
                group.explicitPointNumbers.formUnion(add)
                group.remove(numbers: remove, from: p.points)
                let after = group.members(in: p.points).map(\.number).sorted()
                let stay = remove.intersection(after).sorted()
                host.mutate(made ? "Agent: Create Point Group" : "Agent: Change Point Group") { q in
                    if let i = q.pointGroups.firstIndex(where: { $0.id == group.id }) { q.pointGroups[i] = group } else { q.pointGroups.append(group) }
                }
                var out: [String: JSONValue] = ["group": .string(group.name), "made": .bool(made), "points": .number(Double(after.count)),
                                                "added": .number(Double(Set(after).subtracting(before).count)), "removed": .number(Double(before.subtracting(after).count)),
                                                "by_number": .number(Double(group.explicitPointNumbers.count))]
                if let d = group.descriptionPattern { out["description"] = .string(d) }
                if !stay.isEmpty {
                    out["still_in_by_description"] = .array(stay.map { .number(Double($0)) })
                    out["note"] = .string("Points \(stay.map(String.init).joined(separator: ", ")) are in the group by their description (\(group.descriptionPattern ?? "")), which a number cannot undo.")
                }
                return AgentToolResult(json: .object(out))
            },

            AgentTool(name: "add_polylines", title: "Add polylines",
                      description: "Draws polylines on a layer, each flat at one elevation: contour lines (create_surface builds from a contour layer), or plain linework. For lines whose elevation changes along them, use add_breaklines.",
                      inputSchema: Schema.object(["polylines": Schema.array(Schema.object(["vertices": Schema.points("[[x, y], …] in order."), "elevation": Schema.number("The line's elevation (default 0)."),
                                                                                           "closed": Schema.bool("Join the last vertex to the first.")], required: ["vertices"]), "The polylines."),
                                                  "layer": Schema.string("The layer to draw on (made if needed; default \"Agent\")."), "color": Schema.integer("AutoCAD colour index for a new layer, 1 to 255 (default 7).")],
                                                 required: ["polylines"]),
                      readOnly: false) { a in
                guard let raw = a["polylines"]?.array, !raw.isEmpty else { throw AgentToolError("Give the polylines to draw.") }
                var lines: [(vertices: [Point2D], z: Double, closed: Bool)] = []
                for (i, v) in raw.enumerated() {
                    let vertices = (v["vertices"]?.array ?? []).compactMap { point2($0) }
                    guard vertices.count >= 2 else { throw AgentToolError("Polyline \(i + 1) needs at least two [x, y] vertices.") }
                    lines.append((vertices, v["elevation"]?.double ?? 0, v["closed"]?.bool ?? false))
                }
                let layerName = a["layer"]?.string ?? "Agent"
                host.mutate("Agent: Add Polylines") { p in
                    let layer = p.ensureLayer(layerName, color: max(1, min(255, a["color"]?.int ?? 7)))
                    for l in lines { _ = p.addEntity(.polyline(vertices: l.vertices.map { PolylineVertex($0) }, closed: l.closed), layer: layer, elevation: l.z) }
                }
                return AgentToolResult("Drew \(lines.count) polyline\(lines.count == 1 ? "" : "s") on layer \"\(layerName)\".")
            },

            AgentTool(name: "add_breaklines", title: "Add breaklines",
                      description: "Adds 3D lines whose elevation changes along them (a curb, a swale flow line, a pad edge, a wall top); the app calls them superlines. create_surface can force triangle edges along them, and create_hardscape builds pavement from them: a closed one as the edge at finish grade, others as grade breaks.",
                      inputSchema: Schema.object(["lines": Schema.array(Schema.object(["name": Schema.string("A name (one is made up if left out)."), "vertices": Schema.points("[[x, y, z], …] in order."),
                                                                                       "closed": Schema.bool("Join the last vertex to the first.")], required: ["vertices"]), "The breaklines.")], required: ["lines"]),
                      readOnly: false) { a in
                guard let raw = a["lines"]?.array, !raw.isEmpty else { throw AgentToolError("Give the breaklines to add.") }
                var lines: [(name: String?, points: [Point3D], closed: Bool)] = []
                for (i, v) in raw.enumerated() {
                    let points = (v["vertices"]?.array ?? []).compactMap { point3($0) }
                    guard points.count >= 2 else { throw AgentToolError("Breakline \(i + 1) needs at least two [x, y, z] vertices.") }
                    lines.append((v["name"]?.string, points, v["closed"]?.bool ?? false))
                }
                var given: [String] = []
                host.mutate("Agent: Add Breaklines") { p in
                    let site = p.defaultSiteIndex()
                    for l in lines {
                        let name = p.uniqueName(l.name ?? "Breakline", existing: p.sites.flatMap(\.featureLines).map(\.name))
                        p.sites[site].featureLines.append(FeatureLine(name: name, points: l.points, closed: l.closed))
                        given.append(name)
                    }
                }
                return AgentToolResult("Added \(given.count) breakline\(given.count == 1 ? "" : "s"): " + given.joined(separator: ", ") + ".")
            },

            AgentTool(name: "create_surface", title: "Create a surface",
                      description: "Builds a triangulated surface from data already in the drawing: point groups or every point, contour polylines on named layers (each at its elevation), and breaklines. Say at least one source. With replace, a surface of the same name is rebuilt in place.",
                      inputSchema: Schema.object(["name": Schema.string("The surface's name, such as \"EG\" or \"FG\"."),
                                                  "point_groups": Schema.strings("Point groups to build from."), "all_points": Schema.bool("Build from every point in the drawing."),
                                                  "contour_layers": Schema.strings("Layers whose polylines are contours at their elevations."),
                                                  "breaklines": Schema.strings("Breaklines by name; [\"*\"] for all of them."),
                                                  "max_triangle_length": Schema.number("Drop outer triangles with an edge longer than this (keeps the surface from bridging gaps)."),
                                                  "replace": Schema.bool("Replace the surface of this name if there is one (default: a new name is made).")], required: ["name"]),
                      readOnly: false) { a in
                let p = host.project
                guard let name = a["name"]?.string, !name.isEmpty else { throw AgentToolError("Give the surface a name.") }
                var definition: [SurfaceDefinitionItem] = []
                var sources: [String] = []
                for g in names(a["point_groups"]) {
                    guard let group = p.pointGroups.first(where: { $0.name.caseInsensitiveCompare(g) == .orderedSame }) else { throw AgentToolError("There is no point group called \"\(g)\".") }
                    definition.append(.pointGroup(group.id)); sources.append("point group \(group.name)")
                }
                if a["all_points"]?.bool == true, !p.points.isEmpty { definition.append(.points(p.points.map(\.number))); sources.append("\(p.points.count) points") }
                for layer in names(a["contour_layers"]) {
                    let onLayer = p.entities.filter { $0.layer.caseInsensitiveCompare(layer) == .orderedSame && !$0.segments.isEmpty }
                    guard !onLayer.isEmpty else { throw AgentToolError("Layer \"\(layer)\" has no lines on it.") }
                    definition += onLayer.map { .entityBreakline($0.id) }; sources.append("\(onLayer.count) contours on \(layer)")
                }
                let wanted = names(a["breaklines"])
                if !wanted.isEmpty {
                    var count = 0
                    for site in p.sites { for line in site.featureLines where wanted.contains("*") || wanted.contains(where: { $0.caseInsensitiveCompare(line.name) == .orderedSame }) {
                        definition.append(.breakline(site: site.id, line: line.id)); count += 1
                    } }
                    guard count > 0 else { throw AgentToolError("None of those breaklines are in the drawing.") }
                    sources.append("\(count) breaklines")
                }
                guard !definition.isEmpty else { throw AgentToolError("Say what to build the surface from: point_groups, all_points, contour_layers or breaklines.") }
                let limit = a["max_triangle_length"]?.double
                let built = SurfaceBuilder.build(definition: definition, project: p, maximumTriangleLength: limit)
                guard !built.triangles.isEmpty else { throw AgentToolError("The surface has no triangles: " + (built.warnings.first ?? "fewer than three points.")) }
                let existing = p.surfaces.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                let replacing = a["replace"]?.bool == true && existing != nil
                var surface = TinSurface(id: replacing ? existing!.id : UUID(), name: replacing ? existing!.name : p.uniqueName(name, existing: p.surfaces.map(\.name)),
                                         description: "From " + sources.joined(separator: ", "), vertices: built.vertices, triangles: built.triangles, definition: definition,
                                         majorContourInterval: p.linearUnit.defaultMajorContourInterval, minorContourInterval: p.linearUnit.defaultMinorContourInterval, maximumTriangleLength: limit)
                if replacing { surface.majorContourInterval = existing!.majorContourInterval; surface.minorContourInterval = existing!.minorContourInterval }
                host.mutate(replacing ? "Agent: Rebuild Surface" : "Agent: Create Surface") { q in
                    if let i = q.surfaces.firstIndex(where: { $0.id == surface.id }) { q.surfaces[i] = surface } else { q.surfaces.append(surface) }
                }
                var o = surfaceSummary(surface).object ?? [:]
                o["built_from"] = .array(sources.map { .string($0) })
                if built.breaklineSegments > 0 { o["breakline_segments_enforced"] = .string("\(built.enforcedSegments) of \(built.breaklineSegments)") }
                if !built.warnings.isEmpty { o["warnings"] = .array(built.warnings.map { .string($0) }) }
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "get_surface", title: "Describe a surface",
                      description: "A surface's size, extents, lowest and highest elevation, and what it was built from.",
                      inputSchema: Schema.object(["surface": Schema.string("The surface's name (may be left out when there is only one).")]), readOnly: true) { a in
                let s = try surface(named: a["surface"]?.string, in: host.project, among: host.reportSurfaces)
                var o = surfaceSummary(s).object ?? [:]
                o["description"] = .string(s.description)
                o["contour_interval"] = [.number(s.minorContourInterval), .number(s.majorContourInterval)]
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "sample_surface", title: "Read surface elevations",
                      description: "The surface's elevation at each [x, y] (null where the point is off the surface). Use it to check a surface against spot elevations, or to find the ground at a structure.",
                      inputSchema: Schema.object(["surface": Schema.string("The surface's name (may be left out when there is only one)."), "points": Schema.points("[[x, y], …]")], required: ["points"]),
                      readOnly: true) { a in
                let s = try surface(named: a["surface"]?.string, in: host.project, among: host.reportSurfaces)
                let query = SurfaceQuery(surface: s)
                let places = (a["points"]?.array ?? []).compactMap { point2($0) }
                guard !places.isEmpty else { throw AgentToolError("Give the [x, y] places to read.") }
                return AgentToolResult(json: ["surface": .string(s.name), "elevations": .array(places.map { query.elevation(at: $0).map { .rounded($0) } ?? .null })])
            },

            AgentTool(name: "delete_objects", title: "Delete objects",
                      description: "Removes things by name to correct a mistake: points by number, point groups, surfaces, pipe networks, hardscapes (their breaklines stay), breaklines, or every object on a layer. Prefer undo for the last step.",
                      inputSchema: Schema.object(["points": Schema.array(["type": "integer"], "Point numbers."), "point_groups": Schema.strings("Point group names (their points stay)."),
                                                  "surfaces": Schema.strings("Surface names."), "pipe_networks": Schema.strings("Pipe network names."),
                                                  "hardscapes": Schema.strings("Hardscape names."),
                                                  "breaklines": Schema.strings("Breakline names."), "layers": Schema.strings("Layers to empty (the layer stays).")]),
                      readOnly: false) { a in
                func lower(_ key: String) -> Set<String> { Set(names(a[key]).map { $0.lowercased() }) }
                let numbers = Set((a["points"]?.array ?? []).compactMap(\.int))
                let groups = lower("point_groups"), surfaces = lower("surfaces"), networks = lower("pipe_networks"), lines = lower("breaklines"), layers = lower("layers"), paved = lower("hardscapes")
                guard !numbers.isEmpty || !groups.isEmpty || !surfaces.isEmpty || !networks.isEmpty || !lines.isEmpty || !layers.isEmpty || !paved.isEmpty else { throw AgentToolError("Say what to delete.") }
                var removed: [String] = []
                host.mutate("Agent: Delete") { p in
                    func drop<T>(_ list: inout [T], _ what: String, _ matches: (T) -> Bool) {
                        let before = list.count
                        list.removeAll(where: matches)
                        if list.count < before { removed.append("\(before - list.count) \(what)") }
                    }
                    drop(&p.points, "points") { numbers.contains($0.number) }
                    drop(&p.pointGroups, "point groups") { groups.contains($0.name.lowercased()) }
                    drop(&p.surfaces, "surfaces") { surfaces.contains($0.name.lowercased()) }
                    drop(&p.pipeNetworks, "pipe networks") { networks.contains($0.name.lowercased()) }
                    drop(&p.hardscapes, "hardscapes") { paved.contains($0.name.lowercased()) }
                    drop(&p.entities, "objects on layers") { layers.contains($0.layer.lowercased()) }
                    for i in p.sites.indices { drop(&p.sites[i].featureLines, "breaklines") { lines.contains($0.name.lowercased()) } }
                }
                return AgentToolResult(removed.isEmpty ? "Nothing by those names was found." : "Deleted " + removed.joined(separator: ", ") + ".")
            },
        ]
    }

    // MARK: The app's own

    static func appTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "run_command", title: "Type on the command line",
                      description: "Types lines on Civil Studio's AutoCAD-style command line, one per entry: a command name, then its answers (points as \"x,y\", or \"x,y,z\" to give one a height, an empty string for Return). MOVE and COPY between two points that both have a height also raise or lower what they move by the difference; \"@dx,dy,dz\" as the second point says the rise outright. Everything the app can do is a command (LINE, PLINE, CIRCLE, TEXT, MOVE, OFFSET, -LAYER, ZOOM, PIPERUN, STRUCTURE…; \"HELP\" lists them). Returns what the command line printed. Use the dash form of a command that would open a dialog (-EXPORTDWG, -EXPORTIFC, -LAYER), since a dialog waits for the user. A command still waiting at the end is cancelled unless keep_open is set.",
                      inputSchema: Schema.object(["lines": Schema.strings("The lines to type, in order."), "keep_open": Schema.bool("Leave a command that is still asking for input running, to continue it in the next call.")], required: ["lines"]),
                      readOnly: false) { a in
                guard let lines = a["lines"]?.array?.map({ $0.string ?? $0.text }), !lines.isEmpty else { throw AgentToolError("Give the lines to type.") }
                return AgentToolResult(try host.runCommands(lines, keepOpen: a["keep_open"]?.bool ?? false))
            },

            AgentTool(name: "render_plan", title: "Look at the plan",
                      description: "A picture of the plan view: the drawing as the user sees it, with placed PDF sheets underneath, so a design can be compared with the sheet it came from. Give extents to look at part of it; the whole drawing otherwise.",
                      inputSchema: Schema.object(["extents": Schema.numbers("[min x, min y, max x, max y] in drawing coordinates."), "width": Schema.integer("Picture width in pixels (default 1400, at most 2000).")]),
                      readOnly: true) { a in
                var area: Bounds2D?
                if let e = a["extents"]?.numbers, e.count >= 4 { area = Bounds2D(minX: min(e[0], e[2]), minY: min(e[1], e[3]), maxX: max(e[0], e[2]), maxY: max(e[1], e[3])) }
                let width = max(400, min(2000, a["width"]?.int ?? 1400))
                let png = try host.renderPlan(bounds: area, pixelWidth: width)
                let shown = area ?? host.project.bounds
                return AgentToolResult("Plan view" + (shown.map { String(format: " of x %.2f to %.2f, y %.2f to %.2f", $0.minX, $0.maxX, $0.minY, $0.maxY) } ?? "") + ", north up.", images: [(png, "image/png")])
            },

            AgentTool(name: "render_3d", title: "Look at the 3D model",
                      description: "A picture of the 3D model as the app's 3D view draws it: surfaces, pipes and structures as solids, hardscapes course by course in their materials' colours, linework and points. from is the compass direction the eye stands in, degrees clockwise from north (135 looks from the south-east toward the north-west); tilt is how far above the horizon it is, in degrees (90 looks straight down). Give extents to look at part of the drawing (with elevations when what matters sits high or low, such as pipes under the ground); the whole model otherwise.",
                      inputSchema: Schema.object(["from": Schema.number("Where the eye stands, degrees clockwise from north (default 135, the south-east)."),
                                                  "tilt": Schema.number("Degrees above the horizon, 5 to 89 (default 30)."),
                                                  "extents": Schema.numbers("[min x, min y, max x, max y] to frame."),
                                                  "elevations": Schema.numbers("[lowest, highest] elevation of what to frame within extents."),
                                                  "projection": Schema.string("perspective (the default) or orthographic: no vanishing point, so parallel lines stay parallel and sizes can be compared across the picture."),
                                                  "width": Schema.integer("Picture width in pixels (default 1400, at most 2000).")]),
                      readOnly: true) { a in
                var area: Bounds2D?
                if let e = a["extents"]?.numbers, e.count >= 4 { area = Bounds2D(minX: min(e[0], e[2]), minY: min(e[1], e[3]), maxX: max(e[0], e[2]), maxY: max(e[1], e[3])) }
                let projection = (a["projection"]?.string ?? "perspective").lowercased()
                guard projection.hasPrefix("p") || projection.hasPrefix("o") else { throw AgentToolError("projection is perspective or orthographic.") }
                let parallel = projection.hasPrefix("o") || projection.hasPrefix("par")
                var heights: ClosedRange<Double>?
                if let z = a["elevations"]?.numbers, z.count >= 2 { heights = min(z[0], z[1])...max(z[0], z[1]) }
                let azimuth = a["from"]?.double ?? 135, tilt = max(5, min(89, a["tilt"]?.double ?? 30))
                let png = try host.renderModel(azimuth: azimuth, tilt: tilt, bounds: area, elevations: heights, pixelWidth: max(400, min(2000, a["width"]?.int ?? 1400)), parallel: parallel)
                return AgentToolResult(String(format: "3D model%@ seen from azimuth %.0f°, %.0f° above the horizon", parallel ? " (orthographic)" : "", azimuth, tilt) + (area.map { String(format: ", framing x %.2f to %.2f, y %.2f to %.2f", $0.minX, $0.maxX, $0.minY, $0.maxY) } ?? "") + ".", images: [(png, "image/png")])
            },

            AgentTool(name: "undo", title: "Undo",
                      description: "Undoes the last change to the drawing (the user's Edit ▸ Undo), whoever made it.",
                      inputSchema: Schema.object([:]), readOnly: false) { _ in AgentToolResult(try host.undo()) },
        ]
    }
}

/// A drawing on disk as the tools see it: every change is written straight back to the file. Used by
/// `civilstudio mcp --file` (no app needed, so no command line, picture or undo) and by the tests.
public final class AgentFileHost: AgentHost {
    public private(set) var project: Project
    public let drawingURL: URL?
    /// What went wrong the last time the drawing was saved, if anything.
    public private(set) var saveError: String?

    public init(project: Project, url: URL? = nil) {
        self.project = project
        drawingURL = url
    }

    public func mutate(_ action: String, _ change: (inout Project) -> Void) {
        change(&project)
        guard let drawingURL else { return }
        do { try ProjectCodec.encode(project).write(to: drawingURL, options: .atomic); saveError = nil } catch { saveError = "\(error)" }
    }
}
