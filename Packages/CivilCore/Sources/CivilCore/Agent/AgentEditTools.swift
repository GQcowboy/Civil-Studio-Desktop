import Foundation

// Tools that change what is already in the drawing: a breakline's elevations (what Quick Elevation Edit and a
// hardscape's Properties do by hand), moving objects in plan and in height, switching objects off and on
// (the eyes in the Prospector), and the drawing's point cloud crops one at a time (the Point Cloud Crops
// dialog).

extension AgentToolbox {
    /// A breakline by name, with where it is kept.
    static func breakline(named name: String?, in p: Project) throws -> (site: Int, line: Int, fl: FeatureLine) {
        let all = p.sites.enumerated().flatMap { si, s in s.featureLines.enumerated().map { (si, $0.offset, $0.element) } }
        guard !all.isEmpty else { throw AgentToolError("The drawing has no breaklines. add_breaklines makes them.") }
        guard let name, !name.isEmpty else {
            if all.count == 1 { return all[0] }
            throw AgentToolError("Say which breakline: " + all.map { $0.2.name }.joined(separator: ", ") + ".")
        }
        let found = all.filter { $0.2.name.caseInsensitiveCompare(name) == .orderedSame }
        if found.count == 1 { return found[0] }
        if found.count > 1 { throw AgentToolError("\(found.count) breaklines are called \"\(name)\" (in sites " + found.map { p.sites[$0.0].name }.joined(separator: ", ") + "). Rename one in the drawing first.") }
        throw AgentToolError("There is no breakline called \"\(name)\". The drawing has: " + all.map { $0.2.name }.joined(separator: ", ") + ".")
    }

    /// What a hardscape uses a line for.
    static func uses(of line: UUID, in p: Project) -> [JSONValue] {
        var out: [JSONValue] = []
        for h in p.hardscapes {
            var roles: [String] = []
            if h.perimeter.line == line { roles.append("edge") }
            if h.gradeBreaks.contains(where: { $0.line == line }) { roles.append("grade break") }
            if h.islands.contains(where: { $0.line == line }) { roles.append("island") }
            if h.edges.contains(where: { $0.line?.line == line }) { roles.append("curb") }
            if !roles.isEmpty { out.append(["hardscape": .string(h.name), "as": .string(roles.joined(separator: ", "))]) }
        }
        return out
    }

    /// A breakline, vertex by vertex: what the Elevation Editor lists.
    static func breaklineTable(_ fl: FeatureLine, site: String, in p: Project) -> [String: JSONValue] {
        let stations = fl.stations()
        var d: [String: JSONValue] = [
            "name": .string(fl.name), "site": .string(site), "closed": .bool(fl.closed), "length": .rounded(fl.length),
            "vertices": .array(fl.points.enumerated().map { i, v in
                var row: [String: JSONValue] = ["vertex": .number(Double(i + 1)), "station": .rounded(stations[i]), "x": .rounded(v.x), "y": .rounded(v.y), "elevation": .rounded(v.z)]
                if let g = fl.gradeAhead(i) { row["grade_ahead_percent"] = .rounded(g, 3) }
                return .object(row)
            }),
        ]
        if let r = fl.elevationRange { d["elevations"] = [.rounded(r.lowerBound), .rounded(r.upperBound)] }
        if p.isOff(fl.id) { d["hidden"] = .bool(true) }
        let used = uses(of: fl.id, in: p)
        if !used.isEmpty { d["used_by"] = .array(used) }
        return d
    }

    /// The place at a station along a line (the stretch that closes a closed one included).
    static func place(on fl: FeatureLine, station s: Double) -> FeatureLine.Location? {
        guard fl.points.count >= 2, s >= -1e-9 else { return nil }
        let starts = fl.stations()
        let segments = fl.closed && fl.points.count >= 3 ? fl.points.count : fl.points.count - 1
        for i in 0..<segments {
            let a = fl.points[i], b = fl.points[(i + 1) % fl.points.count]
            let length = a.plan.distance(to: b.plan)
            guard s <= starts[i] + length + 1e-9 else { continue }
            let t = length > 1e-12 ? max(0, min(1, (s - starts[i]) / length)) : 0
            let q = a.plan.interpolated(to: b.plan, t: t)
            return fl.location(nearest: q).flatMap { near in
                // Asked for by station, so the stretch is the one the station is on, not whichever is nearest in plan.
                FeatureLine.Location(segment: i, fraction: t, point: Point3D(x: q.x, y: q.y, z: a.z + (b.z - a.z) * t), station: starts[i] + length * t, offset: 0, vertex: near.vertex,
                                     grade: length > 1e-9 ? (b.z - a.z) / length * 100 : nil)
            }
        }
        return nil
    }

    /// One of the drawing's crops, as the tools describe it.
    static func cropSummary(_ crop: PointCloudCrop) -> JSONValue {
        var d: [String: JSONValue] = ["name": .string(crop.name), "inverted": .bool(crop.inverted), "on": .bool(crop.isEnabled)]
        if let b = crop.box {
            d["kind"] = "box"
            d["box"] = ["center": .point(b.center.plan), "length": .rounded(b.length), "width": .rounded(b.width), "bottom": .rounded(b.bottom), "top": .rounded(b.top), "rotation": .rounded(b.rotation * 180 / .pi, 2)]
        } else if crop.volume != nil { d["kind"] = "selected piece" } else {
            d["kind"] = "boundary"; d["vertices"] = .array(crop.vertices.map { .point($0) })
            if let lo = crop.minZ { d["bottom"] = .rounded(lo) }
            if let hi = crop.maxZ { d["top"] = .rounded(hi) }
        }
        return .object(d)
    }

    static func editTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "get_breakline", title: "Describe a breakline",
                      description: "A breakline (superline) vertex by vertex: station along it, x, y, elevation and the grade ahead to the next vertex, with the hardscapes built on it. With no name, every breakline in the drawing by site. With at, also what the line is at the place nearest that point: its station, the elevation it has there (between vertices too) and the grade of that stretch.",
                      inputSchema: Schema.object(["name": Schema.string("The breakline (may be left out when there is only one; left out with several, they are all listed)."),
                                                  "at": Schema.numbers("[x, y]: a point to read the line at.")]),
                      readOnly: true) { a in
                let p = host.project
                if a["name"]?.string == nil, p.sites.reduce(0, { $0 + $1.featureLines.count }) != 1 {
                    let rows: [JSONValue] = p.sites.flatMap { s in s.featureLines.map { fl -> JSONValue in
                        var d: [String: JSONValue] = ["name": .string(fl.name), "site": .string(s.name), "closed": .bool(fl.closed), "vertices": .number(Double(fl.points.count)), "length": .rounded(fl.length)]
                        if let r = fl.elevationRange { d["elevations"] = [.rounded(r.lowerBound), .rounded(r.upperBound)] }
                        if p.isOff(fl.id) { d["hidden"] = .bool(true) }
                        let used = uses(of: fl.id, in: p)
                        if !used.isEmpty { d["used_by"] = .array(used) }
                        return .object(d)
                    } }
                    return AgentToolResult(json: ["breaklines": .array(rows)])
                }
                let (si, _, fl) = try breakline(named: a["name"]?.string, in: p)
                var d = breaklineTable(fl, site: p.sites[si].name, in: p)
                if let q = point2(a["at"]), let at = fl.location(nearest: q) {
                    var here: [String: JSONValue] = ["station": .rounded(at.station), "x": .rounded(at.point.x), "y": .rounded(at.point.y), "elevation": .rounded(at.point.z), "off_the_line": .rounded(at.offset),
                                                     "between_vertices": [.number(Double(at.segment + 1)), .number(Double((at.segment + 1) % fl.points.count + 1))], "nearest_vertex": .number(Double(at.vertex + 1))]
                    if let g = at.grade { here["grade_percent"] = .rounded(g, 3) }
                    d["at"] = .object(here)
                }
                return AgentToolResult(json: .object(d))
            },

            AgentTool(name: "edit_breakline", title: "Change a breakline's elevations",
                      description: "Changes the elevations along a breakline that is already there; a hardscape or surface built on it follows. elevations sets vertices by number (as get_breakline lists them). grades sets the grade ahead of a vertex in percent: that vertex holds and the next one moves. raise lifts (or, negative, lowers) the whole line. insert adds vertices on the line, at a station or at the place nearest a point, each at the elevation given or the one the line has there: a low point, a grade break, a spot grade from a plan. They are applied in that order, and vertex numbers are the ones before this call. Returns the line as it now is.",
                      inputSchema: Schema.object(["name": Schema.string("The breakline (may be left out when there is only one)."),
                                                  "elevations": Schema.array(Schema.object(["vertex": Schema.integer("Vertex number, from 1."), "elevation": Schema.number("Its new elevation.")], required: ["vertex", "elevation"]), "Vertices to set."),
                                                  "grades": Schema.array(Schema.object(["vertex": Schema.integer("Vertex number, from 1."), "percent": Schema.number("Grade to the next vertex, percent (negative falls).")], required: ["vertex", "percent"]), "Grades ahead to set."),
                                                  "raise": Schema.number("Lift every vertex by this much (negative lowers)."),
                                                  "insert": Schema.array(Schema.object(["station": Schema.number("Distance along the line from its first vertex."), "at": Schema.numbers("[x, y]: the place on the line nearest this point."),
                                                                                        "elevation": Schema.number("Elevation of the new vertex (the line's own there when left out).")]), "Vertices to add on the line.")]),
                      readOnly: false) { a in
                let p = host.project
                let (si, _, before) = try breakline(named: a["name"]?.string, in: p)
                var fl = before
                var said: [String] = []
                let count = fl.points.count
                for (k, e) in (a["elevations"]?.array ?? []).enumerated() {
                    guard let v = e["vertex"]?.int, let z = e["elevation"]?.double else { throw AgentToolError("elevations entry \(k + 1) needs vertex and elevation.") }
                    guard v >= 1, v <= count else { throw AgentToolError("\"\(fl.name)\" has vertices 1 to \(count); there is no vertex \(v).") }
                    fl.points[v - 1].z = z
                }
                if let n = a["elevations"]?.array?.count, n > 0 { said.append("set \(n) elevation\(n == 1 ? "" : "s")") }
                for (k, g) in (a["grades"]?.array ?? []).enumerated() {
                    guard let v = g["vertex"]?.int, let pct = g["percent"]?.double else { throw AgentToolError("grades entry \(k + 1) needs vertex and percent.") }
                    guard v >= 1, v <= count, fl.gradeAhead(v - 1) != nil else { throw AgentToolError("Vertex \(v) of \"\(fl.name)\" has no vertex after it to grade to.") }
                    fl.setGradeAhead(v - 1, percent: pct)
                }
                if let n = a["grades"]?.array?.count, n > 0 { said.append("set \(n) grade\(n == 1 ? "" : "s")") }
                if let d = a["raise"]?.double, d != 0 { fl.raise(by: d); said.append(String(format: "%@ the line %.3f", d > 0 ? "raised" : "lowered", abs(d))) }
                var added = 0
                for (k, ins) in (a["insert"]?.array ?? []).enumerated() {
                    let place: FeatureLine.Location?
                    if let s = ins["station"]?.double { place = AgentToolbox.place(on: fl, station: s) } else if let q = point2(ins["at"]) { place = fl.location(nearest: q) } else { throw AgentToolError("insert entry \(k + 1) needs station or at.") }
                    guard let at = place else { throw AgentToolError(String(format: "insert entry %d is not on \"%@\" (its length is %.3f).", k + 1, fl.name, fl.length)) }
                    let had = fl.points.count
                    _ = fl.insertVertex(at: at, elevation: ins["elevation"]?.double)
                    if fl.points.count > had { added += 1 }
                }
                if added > 0 { said.append("added \(added) vert\(added == 1 ? "ex" : "ices")") }
                guard fl != before else { throw AgentToolError("Nothing to change: give elevations, grades, raise or insert.") }
                let id = fl.id
                host.mutate("Agent: Edit Breakline") { p in
                    for s in p.sites.indices { if let l = p.sites[s].featureLines.firstIndex(where: { $0.id == id }) { p.sites[s].featureLines[l].points = fl.points } }
                }
                var d = breaklineTable(fl, site: p.sites[si].name, in: host.project)
                d["changed"] = .string(said.joined(separator: ", "))
                return AgentToolResult(json: .object(d))
            },

            AgentTool(name: "move_objects", title: "Move objects",
                      description: "Moves things that are already in the drawing, in plan and in height: by [dx, dy, dz], or from one point to another ([x, y, z] each: the heights' difference is how far up or down). Points by number, breaklines, hardscapes (their breaklines), pipe networks (every pipe and structure), everything on a layer, point clouds and PDF sheets, by name. What has no height of its own (a PDF sheet) moves in plan only. A point cloud is better put in place with register_point_cloud, which matches points picked on it; this shifts it whole. The drawing's point cloud crops stay where they are.",
                      inputSchema: Schema.object(["by": Schema.numbers("[dx, dy] or [dx, dy, dz]."), "from": Schema.numbers("[x, y] or [x, y, z]: a point on what is moved."), "to": Schema.numbers("[x, y] or [x, y, z]: where that point goes."),
                                                  "points": Schema.array(["type": "integer"], "Point numbers."), "point_groups": Schema.strings("Point groups (their points move)."),
                                                  "breaklines": Schema.strings("Breakline names."), "hardscapes": Schema.strings("Hardscape names."), "pipe_networks": Schema.strings("Pipe network names."),
                                                  "layers": Schema.strings("Layers: every object on them."), "point_clouds": Schema.strings("Point cloud names."), "pdf_sheets": Schema.strings("Placed PDF sheet names.")]),
                      readOnly: false) { a in
                let p = host.project
                var dx = 0.0, dy = 0.0, dz = 0.0
                if let by = a["by"]?.numbers, by.count >= 2 { dx = by[0]; dy = by[1]; dz = by.count >= 3 ? by[2] : 0 }
                else if let f = a["from"]?.numbers, let t = a["to"]?.numbers, f.count >= 2, t.count >= 2 {
                    dx = t[0] - f[0]; dy = t[1] - f[1]
                    if f.count >= 3, t.count >= 3 { dz = t[2] - f[2] }
                } else { throw AgentToolError("Give by [dx, dy, dz], or from and to.") }
                guard dx != 0 || dy != 0 || dz != 0 else { throw AgentToolError("That is no move: the displacement is zero.") }
                func lower(_ key: String) -> Set<String> { Set(names(a[key]).map { $0.lowercased() }) }
                func missing(_ asked: Set<String>, _ have: [String], _ what: String) throws {
                    let known = Set(have.map { $0.lowercased() })
                    if let m = asked.first(where: { !known.contains($0) }) { throw AgentToolError("There is no \(what) called \"\(m)\". The drawing has: " + (have.isEmpty ? "none" : have.joined(separator: ", ")) + ".") }
                }
                var pointIDs = Set<UUID>()
                let numbers = Set((a["points"]?.array ?? []).compactMap(\.int))
                for pt in p.points where numbers.contains(pt.number) { pointIDs.insert(pt.id) }
                if let m = numbers.first(where: { n in !p.points.contains { $0.number == n } }) { throw AgentToolError("There is no point \(m).") }
                let groups = lower("point_groups")
                try missing(groups, p.pointGroups.map(\.name), "point group")
                for g in p.pointGroups where groups.contains(g.name.lowercased()) { for pt in g.members(in: p.points) { pointIDs.insert(pt.id) } }
                let lineNames = lower("breaklines"), paved = lower("hardscapes")
                let allLines = p.sites.flatMap(\.featureLines)
                try missing(lineNames, allLines.map(\.name), "breakline")
                try missing(paved, p.hardscapes.map(\.name), "hardscape")
                var lineIDs = Set(allLines.filter { lineNames.contains($0.name.lowercased()) }.map(\.id))
                for h in p.hardscapes where paved.contains(h.name.lowercased()) {
                    lineIDs.insert(h.perimeter.line)
                    for r in h.gradeBreaks + h.islands { lineIDs.insert(r.line) }
                    for e in h.edges { if let r = e.line { lineIDs.insert(r.line) } }
                }
                let networks = lower("pipe_networks")
                try missing(networks, p.pipeNetworks.map(\.name), "pipe network")
                var runIDs = Set<UUID>(), structureIDs = Set<UUID>(), loose = Set<UUID>()
                for n in p.pipeNetworks where networks.contains(n.name.lowercased()) {
                    for r in n.runs { runIDs.insert(r.id) }
                    for s in n.structures {
                        structureIDs.insert(s.id)
                        // A structure on a pipe's vertex goes with the pipe; one that is on none is moved itself.
                        if !n.runs.contains(where: { $0.vertexIndex(at: s.location) != nil }) { loose.insert(s.id) }
                    }
                }
                let layers = lower("layers")
                try missing(layers, p.layers.map(\.name), "layer")
                let entityIDs = Set(p.entities.filter { layers.contains($0.layer.lowercased()) }.map(\.id))
                let clouds = lower("point_clouds"), sheets = lower("pdf_sheets")
                try missing(clouds, p.pointClouds.map(\.name), "point cloud")
                try missing(sheets, p.pdfUnderlays.map(\.name), "PDF sheet")
                let cloudIDs = Set(p.pointClouds.filter { clouds.contains($0.name.lowercased()) }.map(\.id))
                let sheetIDs = Set(p.pdfUnderlays.filter { sheets.contains($0.name.lowercased()) }.map(\.id))
                var moved: [String] = []
                func count(_ n: Int, _ one: String, _ many: String) { if n > 0 { moved.append("\(n) \(n == 1 ? one : many)") } }
                count(pointIDs.count, "point", "points"); count(lineIDs.count, "breakline", "breaklines"); count(runIDs.count, "pipe", "pipes"); count(structureIDs.count, "structure", "structures")
                count(entityIDs.count, "object on layers", "objects on layers"); count(cloudIDs.count, "point cloud", "point clouds"); count(sheetIDs.count, "PDF sheet", "PDF sheets")
                guard !moved.isEmpty else { throw AgentToolError("Say what to move: points, point_groups, breaklines, hardscapes, pipe_networks, layers, point_clouds or pdf_sheets.") }
                let t = Transform2D.translation(Vector2D(dx: dx, dy: dy))
                host.mutate("Agent: Move") { p in
                    if dx != 0 || dy != 0 {
                        p.transformPoints(pointIDs, by: t); p.transformFeatureLines(lineIDs, by: t); p.transformEntities(entityIDs, by: t)
                        p.transformPipeRuns(runIDs, by: t); p.transformStructures(loose, by: t)
                        p.transformPointClouds(cloudIDs, by: t); p.transformPdfUnderlays(sheetIDs, by: t)
                    }
                    if dz != 0 {
                        p.raisePoints(pointIDs, by: dz); p.raiseFeatureLines(lineIDs, by: dz); p.raiseEntities(entityIDs, by: dz)
                        p.raisePipeRuns(runIDs, by: dz); p.raiseStructures(structureIDs, by: dz); p.raisePointClouds(cloudIDs, by: dz)
                    }
                    p.syncCropBoxes()
                }
                var text = "Moved " + moved.joined(separator: ", ") + String(format: " by %.3f east, %.3f north", dx, dy) + (dz != 0 ? String(format: ", %.3f %@", abs(dz), dz > 0 ? "up" : "down") : "") + "."
                if dz != 0, !sheetIDs.isEmpty { text += " A PDF sheet has no height: it moved in plan only." }
                return AgentToolResult(text)
            },

            AgentTool(name: "set_visibility", title: "Hide or show objects",
                      description: "Switches objects off or back on, as the eyes in the app's Prospector do. A hidden object stays in the drawing and keeps working (a hidden ground still gives pipes their cover), but is not drawn, picked or snapped to, and render_plan and render_3d leave it out. Name a point group, surface, alignment, breakline, corridor, pipe network, hardscape, block, reference, PDF sheet or point cloud; a site's name is every breakline in it; a kind (surfaces, breaklines, point clouds, pdfs…) is all of that kind; * is everything. get_drawing lists what is hidden.",
                      inputSchema: Schema.object(["hide": Schema.strings("Names (or kinds, or *) to hide."), "show": Schema.strings("Names (or kinds, or *) to show again.")]),
                      readOnly: false) { a in
                let p = host.project
                let hide = names(a["hide"]), show = names(a["show"])
                guard !hide.isEmpty || !show.isEmpty else { throw AgentToolError("Give hide and/or show.") }
                func resolve(_ list: [String]) throws -> [Project.Switchable] {
                    var out: [Project.Switchable] = []
                    for n in list {
                        let found = p.switchables(matching: n)
                        guard !found.isEmpty else { throw AgentToolError("Nothing called \"\(n)\" can be hidden or shown. There are: " + p.switchables.map { "\($0.name) (\($0.kind))" }.joined(separator: ", ") + ".") }
                        out += found
                    }
                    return out
                }
                let off = try resolve(hide), on = try resolve(show)
                host.mutate("Agent: Hide or Show") { p in
                    p.setHidden(off.map(\.id), true)
                    p.setHidden(on.map(\.id), false)
                }
                let now = host.project
                let hidden = now.switchables.filter { now.isOff($0.id) }
                return AgentToolResult(json: ["hidden_now": .array(hidden.map { ["kind": .string($0.kind), "name": .string($0.name)] }),
                                              "changed": .string((off.isEmpty ? "" : "hid \(off.count)") + (off.isEmpty || on.isEmpty ? "" : ", ") + (on.isEmpty ? "" : "showed \(on.count)"))])
            },

            AgentTool(name: "set_point_cloud_crop", title: "Change or remove a point cloud crop",
                      description: "Works on the crops that are there (get_drawing and get_point_cloud list them; crop_point_cloud makes them). The drawing's crop boxes and boundaries each crop every point cloud: what shows is inside every crop that is on, less what is inside an inverted one. By name (or all): on switches it off or back on without removing it, invert flips it, remove deletes it. A crop box can also be resized: center, length, width, rotation, bottom, top. Returns the crops as they now are.",
                      inputSchema: Schema.object(["name": Schema.string("The crop's name."), "all": Schema.bool("Every crop of the drawing instead of one by name."),
                                                  "on": Schema.bool("true to switch on, false to switch off (it stays, and crops nothing)."), "invert": Schema.bool("true: hide what is inside; false: keep what is inside."),
                                                  "remove": Schema.bool("Delete it."),
                                                  "center": Schema.numbers("[x, y]: a crop box's new middle."), "length": Schema.number("A crop box's size along its rotation."), "width": Schema.number("A crop box's size across it."),
                                                  "rotation": Schema.number("A crop box's turn, degrees counter-clockwise from east."), "bottom": Schema.number("A crop box's lowest elevation."), "top": Schema.number("A crop box's highest elevation.")]),
                      readOnly: false) { a in
                let p = host.project
                let everything = a["all"]?.bool ?? false
                let pieces = p.pointClouds.flatMap { c in c.ownCrops.map { (cloud: c.id, crop: $0) } }
                var targets = Set<UUID>()
                if everything { targets = Set(p.drawingCrops.map(\.id)) } else if let name = a["name"]?.string, !name.isEmpty {
                    targets = Set((p.drawingCrops + pieces.map(\.crop)).filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.id))
                    guard !targets.isEmpty else {
                        let have = p.drawingCrops.map(\.name) + pieces.map(\.crop.name)
                        throw AgentToolError("There is no crop called \"\(name)\". " + (have.isEmpty ? "The drawing has no crops." : "The drawing has: " + have.joined(separator: ", ") + "."))
                    }
                } else { throw AgentToolError("Give the crop's name, or all.") }
                guard !targets.isEmpty else { throw AgentToolError("The drawing has no crops.") }
                let on = a["on"]?.bool, invert = a["invert"]?.bool, remove = a["remove"]?.bool ?? false
                let resizing = a["center"] != nil || a["length"] != nil || a["width"] != nil || a["rotation"] != nil || a["bottom"] != nil || a["top"] != nil
                guard on != nil || invert != nil || remove || resizing else { throw AgentToolError("Say what to do with it: on, invert, remove, or a crop box's center, length, width, rotation, bottom or top.") }
                if resizing {
                    guard !everything, targets.count == 1, let crop = p.drawingCrops.first(where: { targets.contains($0.id) }), crop.box != nil else { throw AgentToolError("center, length, width, rotation, bottom and top resize one crop box, by name.") }
                    if let l = a["length"]?.double, l <= 0 { throw AgentToolError("length must be more than 0.") }
                    if let w = a["width"]?.double, w <= 0 { throw AgentToolError("width must be more than 0.") }
                    if let b = crop.box, (a["top"]?.double ?? b.top) <= (a["bottom"]?.double ?? b.bottom) { throw AgentToolError("top must be above bottom.") }
                }
                host.mutate(remove ? "Agent: Remove Crop" : "Agent: Change Crop") { p in
                    func change(_ crop: inout PointCloudCrop) {
                        if let on { crop.isEnabled = on }
                        if let invert { crop.inverted = invert }
                        guard resizing, var b = crop.box else { return }
                        if let c = point2(a["center"]) { b.center.x = c.x; b.center.y = c.y }
                        if let l = a["length"]?.double { b.length = l }
                        if let w = a["width"]?.double { b.width = w }
                        if let r = a["rotation"]?.double { b.rotation = r * .pi / 180 }
                        let lo = a["bottom"]?.double ?? b.bottom, hi = a["top"]?.double ?? b.top
                        b.height = hi - lo; b.center.z = (hi + lo) / 2
                        crop.setBox(b)
                    }
                    var shared = p.drawingCrops
                    if remove { shared.removeAll { targets.contains($0.id) } } else { for k in shared.indices where targets.contains(shared[k].id) { change(&shared[k]) } }
                    p.drawingCrops = shared
                    for i in p.pointClouds.indices {
                        if remove { p.pointClouds[i].crops.removeAll { targets.contains($0.id) && $0.ofDrawing != true } }
                        else { for k in p.pointClouds[i].crops.indices where targets.contains(p.pointClouds[i].crops[k].id) && p.pointClouds[i].crops[k].ofDrawing != true { change(&p.pointClouds[i].crops[k]) } }
                    }
                    p.syncCropBoxes()
                }
                let now = host.project
                return AgentToolResult(json: ["crops": .array(now.drawingCrops.map(cropSummary)),
                                              "selected_pieces": .array(now.pointClouds.flatMap { c in c.ownCrops.map { crop -> JSONValue in ["cloud": .string(c.name), "name": .string(crop.name), "on": .bool(crop.isEnabled), "inverted": .bool(crop.inverted)] } })])
            },
        ]
    }
}
