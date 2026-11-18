import Foundation

// Pipe network tools: the catalog, a network, its structures and pipes, and a
// report that says what looks wrong (a pipe running uphill, too little cover,
// an end on no structure) so an agent can check its own work.

extension AgentToolbox {
    /// A pipe type by name, or by what a plan label says ("18\" RCP", "450 mm storm", "8 in PVC").
    static func pipeType(_ query: String, in p: Project) throws -> PipeType {
        let types = p.pipeCatalog.types
        if let exact = types.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) { return exact }
        func firstNumber(_ s: String) -> Double? {
            var digits = ""
            for c in s { if c.isNumber || (c == "." && !digits.isEmpty) { digits.append(c) } else if !digits.isEmpty { break } }
            return Double(digits)
        }
        let skip: Set<String> = ["in", "inch", "inches", "mm", "pipe", "dia", "diameter", "the", "a"]
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { !skip.contains($0) }
        var candidates = types
        if let size = firstNumber(query) { candidates = types.filter { firstNumber($0.nominalSize) == size } }
        let scored = candidates.map { t in (t, words.filter { t.name.lowercased().contains($0) }.count) }
        if let best = scored.max(by: { $0.1 < $1.1 }), firstNumber(query) != nil || best.1 > 0 { return best.0 }
        let sizes = Dictionary(grouping: types, by: { "\($0.service) \($0.material)" }).sorted { $0.key < $1.key }.map { "\($0.key): " + $0.value.map(\.nominalSize).joined(separator: ", ") }
        throw AgentToolError("No pipe in the catalog matches \"\(query)\". The catalog has " + sizes.joined(separator: "; ") + ". (list_catalog gives the full names; the user can add sizes in the Pipe Catalog.)")
    }

    static func structureType(_ query: String, in p: Project) throws -> StructureType {
        let types = p.structureCatalog.types
        if let exact = types.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) { return exact }
        let q = query.lowercased()
        let short: [String: StructureType.Category] = ["mh": .manhole, "smh": .manhole, "sdmh": .manhole, "ssmh": .manhole, "cb": .catchBasin, "ci": .inlet, "di": .inlet, "co": .cleanout, "hw": .headwall, "fes": .headwall,
                                                       "jb": .junctionBox, "wv": .valve, "fh": .hydrant, "bend": .null]
        let letters = String(q.prefix { $0.isLetter })
        if let category = short[letters] ?? short[q], let t = types.first(where: { $0.category == category }) { return t }
        if let t = types.first(where: { $0.category.rawValue.lowercased() == q }) ?? types.first(where: { q.contains($0.category.rawValue.lowercased()) || $0.name.lowercased().contains(q) }) { return t }
        throw AgentToolError("No structure in the catalog matches \"\(query)\". There are: " + types.map { "\($0.name) (\($0.category.rawValue))" }.joined(separator: "; ") + ".")
    }

    static func networkIndex(_ name: String?, in p: Project) throws -> Int {
        guard let name, !name.isEmpty else {
            if p.pipeNetworks.count == 1 { return 0 }
            throw AgentToolError(p.pipeNetworks.isEmpty ? "The drawing has no pipe network; create_pipe_network makes one." : "Say which network: " + p.pipeNetworks.map(\.name).joined(separator: ", ") + ".")
        }
        guard let i = p.pipeNetworks.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw AgentToolError("There is no pipe network called \"\(name)\"." + (p.pipeNetworks.isEmpty ? "" : " There are: " + p.pipeNetworks.map(\.name).joined(separator: ", ") + "."))
        }
        return i
    }

    /// The ground at a place: the network's surface, else the first surface in the drawing.
    static func ground(for n: PipeNetwork, in p: Project) -> SurfaceQuery? {
        (p.surface(id: n.referenceSurfaceID) ?? p.surfaces.first).map { SurfaceQuery(surface: $0) }
    }

    static func pipeTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "list_catalog", title: "List the drawing's catalogs",
                      description: "What the drawing's catalogs hold: the pipe sizes and structure types by the names add_pipes and add_structures take (a pipe type also matches loosely, \"18 RCP\", \"8 in PVC sanitary\"; a structure type by kind, \"manhole\", \"catch basin\", \"MH\", \"CB\"), the pavement sections, curb sections and bar sizes create_hardscape takes (thicknesses and curb sizes in inches or millimetres), and the formwork templates the formwork report takes.",
                      inputSchema: Schema.object(["service": Schema.string("Only pipes of one service: Storm, Sanitary, Water, Fire, Gas…")]), readOnly: true) { a in
                let p = host.project
                let service = a["service"]?.string?.lowercased()
                let pipes = p.pipeCatalog.types.filter { service == nil || $0.service.lowercased() == service }
                return AgentToolResult(json: [
                    "pipe_types": .array(pipes.map { ["name": .string($0.name), "size": .string($0.sizeLabel), "inside_diameter": .rounded($0.innerDiameter, 4)] }),
                    "structure_types": .array(p.structureCatalog.types.map { ["name": .string($0.name), "kind": .string($0.category.rawValue), "sump_depth": .rounded($0.sumpDepth)] }),
                    "pavement_sections": .array(p.pavementSections.map { sectionSummary($0, p) }),
                    "paving_materials": .array(PavingMaterial.allCases.map { .string($0.rawValue) }),
                    "thickness_unit": .string(smallUnit(p).name),
                    "formwork_templates": .array(p.formworkTemplates.map { templateSummary($0, p) }),
                    "curb_sections": .array(p.curbSections.map { curbSummary($0, p) }),
                    "rebar_sizes": .array(RebarSize.table(metric: p.linearUnit.isMetric).map { .string($0.name) }),
                    "expansion_joint_sizes": .array(ExpansionJointSize.stock(metric: p.linearUnit.isMetric).map { .string($0.name) }),
                    "sealant_tubes": .array(p.sealantTubes.map { ["name": .string($0.name), "length_per_tube": .rounded($0.coverage, 2)] }),
                    "unit": .string(unitName(p.linearUnit)),
                ])
            },

            AgentTool(name: "create_pipe_network", title: "Create a pipe network",
                      description: "Makes an empty pipe network. Name the surface it runs under so rims and cover can be read from the ground.",
                      inputSchema: Schema.object(["name": Schema.string("The network's name, such as \"Storm\"."), "surface": Schema.string("The ground surface's name."),
                                                  "cover": Schema.number("The usual cover over pipes, used when an invert is not given.")], required: ["name"]),
                      readOnly: false) { a in
                let p = host.project
                guard let name = a["name"]?.string, !name.isEmpty else { throw AgentToolError("Give the network a name.") }
                let surfaceID = try a["surface"]?.string.map { try surface(named: $0, in: p).id } ?? p.surfaces.first?.id
                let network = PipeNetwork(name: p.uniqueName(name, existing: p.pipeNetworks.map(\.name)), referenceSurfaceID: surfaceID, defaultCover: a["cover"]?.double ?? (p.linearUnit.isMetric ? 1 : 3))
                host.mutate("Agent: Create Pipe Network") { $0.pipeNetworks.append(network) }
                return AgentToolResult("Made pipe network \"\(network.name)\"" + (p.surface(id: surfaceID).map { " under surface \($0.name)." } ?? " (no surface in the drawing to run it under)."))
            },

            AgentTool(name: "add_structures", title: "Add structures",
                      description: "Places manholes, catch basins, inlets, headwalls and the like in a network. The rim defaults to the ground at that place; give the sump elevation when the plan states it, else it follows the lowest pipe.",
                      inputSchema: Schema.object(["network": Schema.string("The network's name (may be left out when there is only one)."),
                                                  "structures": Schema.array(Schema.object(["name": Schema.string("The structure's label on the plan, such as \"MH-1\"."), "type": Schema.string("A catalog type or a kind: \"manhole\", \"catch basin\", \"inlet\", \"headwall\"…"),
                                                                                            "x": Schema.number("Easting."), "y": Schema.number("Northing."), "rim": Schema.number("Rim elevation (default: the ground there)."),
                                                                                            "sump": Schema.number("Sump (inside bottom) elevation."), "rotation": Schema.number("Degrees counter-clockwise from east.")],
                                                                                           required: ["name", "type", "x", "y"]), "The structures.")], required: ["structures"]),
                      readOnly: false) { a in
                let p = host.project
                let index = try networkIndex(a["network"]?.string, in: p)
                let network = p.pipeNetworks[index]
                let surface = ground(for: network, in: p)
                var added: [NetworkStructure] = []
                var notes: [String] = []
                for v in a["structures"]?.array ?? [] {
                    guard let name = v["name"]?.string, !name.isEmpty, let at = point2(v), let typeName = v["type"]?.string else { throw AgentToolError("A structure needs name, type, x and y: \(v.text)") }
                    guard !(network.structures + added).contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("The network already has a structure called \"\(name)\".") }
                    let type = try structureType(typeName, in: p)
                    var rim = v["rim"]?.double
                    if rim == nil {
                        guard let z = surface?.elevation(at: at) else { throw AgentToolError("\(name) needs a rim elevation: there is no ground surface at \(at.x), \(at.y).") }
                        rim = z; notes.append("\(name) rim \(String(format: "%.2f", z)) from the ground")
                    }
                    added.append(NetworkStructure(name: name, structureTypeID: type.id, location: at, rimElevation: rim!, rotation: v["rotation"]?.double ?? 0, sumpOverride: v["sump"]?.double))
                }
                guard !added.isEmpty else { throw AgentToolError("Give the structures to add.") }
                host.mutate("Agent: Add Structures") { $0.pipeNetworks[index].structures += added }
                return AgentToolResult("Added \(added.count) structure\(added.count == 1 ? "" : "s") to \"\(network.name)\": " + added.map(\.name).joined(separator: ", ") + "." + (notes.isEmpty ? "" : " " + notes.joined(separator: "; ") + "."))
            },

            AgentTool(name: "add_pipes", title: "Add pipes",
                      description: "Adds pipes to a network, each from one structure to another in the direction of flow, or along its own [x, y, invert] vertices. Give both inverts when the plan states them, or one invert and a slope in percent (positive falls toward the end). A pipe with no invert given is laid under the usual cover, and the result says so.",
                      inputSchema: Schema.object(["network": Schema.string("The network's name (may be left out when there is only one)."),
                                                  "pipes": Schema.array(Schema.object(["name": Schema.string("The pipe's label (one is made up if left out)."), "type": Schema.string("A catalog pipe or what the plan says: \"18 RCP\", \"8 in PVC\"."),
                                                                                       "from": Schema.string("The upstream structure's name."), "to": Schema.string("The downstream structure's name."),
                                                                                       "invert_start": Schema.number("Invert elevation at the upstream end."), "invert_end": Schema.number("Invert elevation at the downstream end."),
                                                                                       "slope": Schema.number("Slope in percent, falling from start to end; used with one invert."),
                                                                                       "via": Schema.points("[[x, y], …] bends between the two structures, in order."),
                                                                                       "vertices": Schema.points("Instead of from and to: [[x, y, invert], …] along the pipe, upstream first.")], required: ["type"]), "The pipes.")],
                                                 required: ["pipes"]),
                      readOnly: false) { a in
                let p = host.project
                let index = try networkIndex(a["network"]?.string, in: p)
                let network = p.pipeNetworks[index]
                let surface = ground(for: network, in: p)
                var runs: [PipeRun] = []
                var notes: [String] = []
                for (k, v) in (a["pipes"]?.array ?? []).enumerated() {
                    guard let typeName = v["type"]?.string else { throw AgentToolError("Pipe \(k + 1) needs a type.") }
                    let type = try pipeType(typeName, in: p)
                    let name = p.uniqueName(v["name"]?.string ?? "Pipe - (\(network.runs.count + runs.count + 1))", existing: (network.runs + runs).map(\.name))
                    var points: [Point3D]
                    if let raw = v["vertices"]?.array {
                        points = raw.compactMap { point3($0) }
                        guard points.count >= 2, points.count == raw.count else { throw AgentToolError("\(name): vertices are [[x, y, invert], …], at least two.") }
                    } else {
                        func find(_ key: String) throws -> NetworkStructure {
                            guard let wanted = v[key]?.string else { throw AgentToolError("\(name) needs from and to structures, or vertices.") }
                            guard let s = network.structures.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                                throw AgentToolError("\(name): the network has no structure called \"\(wanted)\". It has: " + network.structures.map(\.name).joined(separator: ", ") + ".")
                            }
                            return s
                        }
                        let from = try find("from"), to = try find("to")
                        let path = [from.location] + (v["via"]?.array ?? []).compactMap { point2($0) } + [to.location]
                        var along: [Double] = [0]
                        for i in 1..<path.count { along.append(along[i - 1] + path[i - 1].distance(to: path[i])) }
                        let length = along.last ?? 0
                        guard length > 1e-6 else { throw AgentToolError("\(name) starts and ends at the same place.") }
                        var start = v["invert_start"]?.double, end = v["invert_end"]?.double
                        if let slope = v["slope"]?.double {
                            if let s = start, end == nil { end = s - slope / 100 * length }
                            if let e = end, start == nil { start = e + slope / 100 * length }
                        }
                        if start == nil || end == nil {
                            // Under the usual cover at each end, as the app lays a new pipe.
                            let drop = network.defaultCover + type.outerHeight
                            let a0 = start ?? (surface?.elevation(at: from.location) ?? from.rimElevation) - drop
                            let a1 = end ?? min((surface?.elevation(at: to.location) ?? to.rimElevation) - drop, a0)
                            start = a0; end = a1
                            notes.append("\(name) had no inverts given: laid \(String(format: "%.2f", network.defaultCover)) under the ground (\(String(format: "%.2f", a0)) to \(String(format: "%.2f", a1)))")
                        }
                        points = zip(path, along).map { Point3D(x: $0.x, y: $0.y, z: start! + (end! - start!) * $1 / length) }
                    }
                    if type.name.caseInsensitiveCompare(typeName) != .orderedSame { notes.append("\(name) is \(type.name)") }
                    runs.append(PipeRun(name: name, pipeTypeID: type.id, points: points))
                }
                guard !runs.isEmpty else { throw AgentToolError("Give the pipes to add.") }
                host.mutate("Agent: Add Pipes") { $0.pipeNetworks[index].runs += runs }
                return AgentToolResult("Added \(runs.count) pipe\(runs.count == 1 ? "" : "s") to \"\(network.name)\": " + runs.map(\.name).joined(separator: ", ") + "." + (notes.isEmpty ? "" : " " + notes.joined(separator: "; ") + "."))
            },

            AgentTool(name: "get_pipe_network", title: "Describe a pipe network",
                      description: "A network's structures (rim, sump, depth, the pipes meeting it with their inverts) and pipes (size, length, slope, ends, least cover), and a list of what looks wrong: pipes that run uphill, shallow cover, ends on no structure, an incoming pipe lower than the outgoing one, a rim off the ground. Read it after building a network.",
                      inputSchema: Schema.object(["network": Schema.string("The network's name (may be left out when there is only one).")]), readOnly: true) { a in
                let p = host.project
                let n = p.pipeNetworks[try networkIndex(a["network"]?.string, in: p)]
                let surface = ground(for: n, in: p)
                var problems: [String] = []
                func f(_ v: Double) -> String { String(format: "%.2f", v) }
                let shallow = p.linearUnit.isMetric ? 0.3 : 1.0
                var structures: [JSONValue] = []
                for s in n.structures {
                    let connections = n.connections(at: s.id)
                    let sump = n.sumpElevation(of: s, catalog: p.structureCatalog)
                    var o: [String: JSONValue] = ["name": .string(s.name), "type": .string(p.structureCatalog.type(id: s.structureTypeID)?.name ?? "?"), "at": .point(s.location),
                                                  "rim": .rounded(s.rimElevation), "sump": .rounded(sump), "depth": .rounded(s.rimElevation - sump)]
                    o["pipes"] = .array(connections.map { c in
                        ["pipe": .string(n.run(id: c.runID)?.name ?? "?"), "flow": .string(c.role == .outlet ? "out" : (c.role == .inlet ? "in" : "through")), "invert": .rounded(c.invert)]
                    })
                    if let z = surface?.elevation(at: s.location) {
                        o["ground"] = .rounded(z)
                        if abs(z - s.rimElevation) > shallow { problems.append("\(s.name): rim \(f(s.rimElevation)) is \(f(abs(z - s.rimElevation))) \(s.rimElevation > z ? "above" : "below") the ground (\(f(z))).") }
                    }
                    if connections.isEmpty { problems.append("\(s.name) has no pipe.") }
                    if let out = connections.filter({ $0.role == .outlet }).map(\.invert).min() {
                        for c in connections where c.role == .inlet && c.invert < out - 1e-6 {
                            problems.append("\(s.name): \(n.run(id: c.runID)?.name ?? "a pipe") comes in at \(f(c.invert)), below the outgoing invert \(f(out)).")
                        }
                    }
                    if sump > s.rimElevation { problems.append("\(s.name): the sump (\(f(sump))) is above the rim (\(f(s.rimElevation))).") }
                    structures.append(.object(o))
                }
                var pipes: [JSONValue] = []
                for r in n.runs {
                    let type = p.pipeCatalog.type(id: r.pipeTypeID)
                    guard let first = r.points.first, let last = r.points.last else { continue }
                    let length = r.length
                    let slope = length > 1e-9 ? (first.z - last.z) / length * 100 : 0
                    var o: [String: JSONValue] = ["name": .string(r.name), "type": .string(type?.name ?? "?"), "length": .rounded(length, 2), "slope_percent": .rounded(slope, 3),
                                                  "from": n.structure(at: first.plan).map { .string($0.name) } ?? .null, "to": n.structure(at: last.plan).map { .string($0.name) } ?? .null,
                                                  "invert_start": .rounded(first.z), "invert_end": .rounded(last.z)]
                    if r.points.count > 2 { o["vertices"] = .array(r.points.map { .point($0) }) }
                    for (i, pair) in zip(r.points, r.points.dropFirst()).enumerated() where pair.1.z > pair.0.z + 1e-6 {
                        problems.append("\(r.name) runs uphill\(r.points.count > 2 ? " in segment \(i + 1)" : ""): \(f(pair.0.z)) to \(f(pair.1.z)).")
                    }
                    if abs(slope) < 1e-9 { problems.append("\(r.name) is flat.") }
                    if n.structure(at: first.plan) == nil { problems.append("\(r.name) starts at no structure.") }
                    if n.structure(at: last.plan) == nil { problems.append("\(r.name) ends at no structure.") }
                    if let surface, let type {
                        // A pipe comes out of the ground at a headwall: that end is not held to the cover.
                        let buried = r.points.filter { q in n.structure(at: q.plan).flatMap { p.structureCatalog.type(id: $0.structureTypeID) }?.category != .headwall }
                        let covers = buried.compactMap { q in surface.elevation(at: q.plan).map { $0 - (q.z + type.insideRise + type.wallThickness) } }
                        if let least = covers.min() {
                            o["least_cover"] = .rounded(least, 2)
                            if least < shallow { problems.append("\(r.name): only \(f(least)) of cover" + (least < 0 ? " (the pipe is out of the ground)." : ".")) }
                        }
                    }
                    pipes.append(.object(o))
                }
                return AgentToolResult(json: ["network": .string(n.name), "surface": p.surface(id: n.referenceSurfaceID).map { .string($0.name) } ?? .null,
                                              "structures": .array(structures), "pipes": .array(pipes), "problems": .array(problems.map { .string($0) })])
            },

            AgentTool(name: "remove_from_network", title: "Remove pipes or structures",
                      description: "Takes named pipes and structures out of a network, to put them back corrected.",
                      inputSchema: Schema.object(["network": Schema.string("The network's name (may be left out when there is only one)."), "pipes": Schema.strings("Pipe names."), "structures": Schema.strings("Structure names.")]),
                      readOnly: false) { a in
                let index = try networkIndex(a["network"]?.string, in: host.project)
                let pipes = Set(names(a["pipes"]).map { $0.lowercased() }), structures = Set(names(a["structures"]).map { $0.lowercased() })
                guard !pipes.isEmpty || !structures.isEmpty else { throw AgentToolError("Say which pipes or structures to remove.") }
                var counts = (0, 0)
                host.mutate("Agent: Remove from Network") { p in
                    let before = (p.pipeNetworks[index].runs.count, p.pipeNetworks[index].structures.count)
                    p.pipeNetworks[index].runs.removeAll { pipes.contains($0.name.lowercased()) }
                    p.pipeNetworks[index].structures.removeAll { structures.contains($0.name.lowercased()) }
                    counts = (before.0 - p.pipeNetworks[index].runs.count, before.1 - p.pipeNetworks[index].structures.count)
                }
                return AgentToolResult("Removed \(counts.0) pipe\(counts.0 == 1 ? "" : "s") and \(counts.1) structure\(counts.1 == 1 ? "" : "s").")
            },
        ]
    }
}
