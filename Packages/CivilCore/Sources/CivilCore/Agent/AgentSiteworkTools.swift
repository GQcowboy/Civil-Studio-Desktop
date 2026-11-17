import Foundation

// Sitework for agents: hardscapes (paved areas built from breaklines), the pavement sections and formwork
// templates they use, and IFC export.

public extension Project {
    /// The finish and subgrade surfaces the hardscapes list, worked out from their superlines as they are.
    var hardscapeSurfaces: [TinSurface] {
        var out: [TinSurface] = []
        for h in hardscapes where h.finishSurface || h.subgradeSurface {
            let m = HardscapeBuilder.build(h, project: self)
            guard m.isValid else { continue }
            if h.finishSurface { out.append(m.finishSurface(unit: linearUnit)) }
            if h.subgradeSurface { out.append(m.subgradeSurface(unit: linearUnit)) }
        }
        return out
    }
}

extension AgentToolbox {
    /// Thicknesses are said in the small unit: inches in foot drawings, millimetres in metric ones.
    static func smallUnit(_ p: Project) -> (name: String, perDrawingUnit: Double) { p.linearUnit.isMetric ? ("millimetres", 1000) : ("inches", 12) }

    static func pavingMaterial(_ text: String?) -> PavingMaterial? {
        guard let t = text?.lowercased().trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if let exact = PavingMaterial(rawValue: t) { return exact }
        if t.contains("concrete") || t.contains("pcc") || t.contains("cement") { return .concrete }
        if t.contains("asphalt") || t.contains("hma") || t.contains("bitum") || t.contains("blacktop") { return .asphalt }
        if t.contains("paver") || t.contains("brick") { return .pavers }
        if t.contains("sand") { return .sand }
        if t.contains("aggregate") || t.contains("gravel") || t.contains("stone") || t.contains("base") || t.contains("abc") || t.contains("rock") { return .aggregate }
        if t.contains("soil") || t.contains("subgrade") || t.contains("earth") || t.contains("fill") { return .soil }
        return t == "other" ? .other : nil
    }

    /// A breakline (superline) by name, with where it is.
    static func breakline(named name: String, in p: Project) throws -> (ref: SuperlineRef, line: FeatureLine) {
        for site in p.sites {
            if let l = site.featureLines.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return (SuperlineRef(site: site.id, line: l.id), l) }
        }
        let all = p.sites.flatMap(\.featureLines).map(\.name)
        throw AgentToolError("There is no breakline called \"\(name)\". " + (all.isEmpty ? "The drawing has none: add_breaklines makes them." : "There are: " + all.joined(separator: ", ") + "."))
    }

    static func hardscape(named name: String?, in p: Project) throws -> Hardscape {
        guard let name, !name.isEmpty else {
            if p.hardscapes.count == 1 { return p.hardscapes[0] }
            throw AgentToolError(p.hardscapes.isEmpty ? "The drawing has no hardscapes." : "Say which hardscape: " + p.hardscapes.map(\.name).joined(separator: ", ") + ".")
        }
        guard let h = p.hardscapes.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw AgentToolError("There is no hardscape called \"\(name)\". " + (p.hardscapes.isEmpty ? "The drawing has none." : "There are: " + p.hardscapes.map(\.name).joined(separator: ", ") + "."))
        }
        return h
    }

    static func sectionSummary(_ s: PavementSection, _ p: Project) -> JSONValue {
        let small = smallUnit(p)
        return ["name": .string(s.name), "thickness": .rounded(s.totalThickness * small.perDrawingUnit, 3),
                "courses": .array(s.layers.map { l in
                    var o: [String: JSONValue] = ["course": .string(l.name), "material": .string(l.material.rawValue), "spec": .string(l.spec), "thickness": .rounded(l.thickness * small.perDrawingUnit, 3)]
                    if let w = l.unitWeight { o["unit_weight"] = .rounded(w, 3) }
                    if let c = l.unitCost { o["unit_cost"] = .rounded(c, 2) }
                    return .object(o)
                })]
    }

    static func templateSummary(_ t: FormworkTemplate, _ p: Project) -> JSONValue {
        let small = smallUnit(p)
        return ["name": .string(t.name), "board": .string(t.fixedBoard ?? "by slab thickness"), "boards": .array(t.boards.map { .string($0.name) }),
                "stock_lengths": .array(t.stockLengths.map { .rounded($0, 3) }), "stake": .string(t.stake.name),
                "stake_lengths": .array(t.stake.lengths.map { .rounded($0, 3) }), "stake_spacing": .rounded(t.stakeSpacing, 3), "curve_stake_spacing": .rounded(t.curveStakeSpacing, 3),
                "stake_embedment": .rounded(t.stakeEmbedment * small.perDrawingUnit, 2), "stake_at_joints": .bool(t.stakeAtJoints), "fasteners_per_stake": .number(Double(t.fastenersPerStake)),
                "saw_cut": .rounded(t.kerf * small.perDrawingUnit, 3), "shortest_piece": .rounded(t.minimumPiece, 3),
                "curved_form": .string(t.flexibleForm), "curved_form_length": .rounded(t.flexibleLength, 3), "corner_angle": .rounded(t.cornerAngle, 1)]
    }

    static func hardscapeSummary(_ m: HardscapeBuilder.Model, _ p: Project) -> JSONValue {
        let h = m.hardscape, q = p.quantities, small = smallUnit(p)
        func lineName(_ r: SuperlineRef) -> String { p.site(id: r.site)?.featureLine(id: r.line)?.name ?? "(missing)" }
        var o: [String: JSONValue] = [
            "name": .string(h.name), "section": .string(h.section.name), "perimeter": .string(lineName(h.perimeter)),
            "grade_breaks": .array(h.gradeBreaks.map { .string(lineName($0)) }),
            "plan_area": .rounded(m.planArea, 2), "surface_area": .rounded(m.surfaceArea, 2), "perimeter_length": .rounded(m.perimeter, 3),
            "thickness": .rounded(h.section.totalThickness * small.perDrawingUnit, 3), "thickness_unit": .string(small.name),
            "area_unit": .string("square " + unitName(p.linearUnit)), "volume_unit": .string(p.volumeUnit.name.lowercased()),
            "courses": .array(m.layers.map { l in
                var c: [String: JSONValue] = ["course": .string(l.layer.name), "material": .string(l.layer.material.rawValue), "spec": .string(l.layer.spec),
                                              "thickness": .rounded(l.layer.thickness * small.perDrawingUnit, 3), "volume": .rounded(q.reported(l.volume), 3)]
                if let t = l.tons(q) { c["weight_\(q.weightLabel)"] = .rounded(t, 2) }
                if let cost = l.cost(q) { c["cost"] = .rounded(cost, 2) }
                return .object(c)
            }),
            "surfaces": .array((h.finishSurface ? [JSONValue.string("\(h.name) Finish")] : []) + (h.subgradeSurface ? [JSONValue.string("\(h.name) Subgrade")] : [])),
        ]
        if let z = m.elevationRange { o["finish_elevations"] = [.rounded(z.lowerBound), .rounded(z.upperBound)] }
        if let s = m.slopeRange { o["slope_percent"] = [.rounded(s.lowerBound, 2), .rounded(s.upperBound, 2)] }
        if m.breakSegments > 0 { o["grade_break_segments_held"] = .string("\(m.enforcedSegments) of \(m.breakSegments)") }
        if !m.warnings.isEmpty { o["warnings"] = .array(m.warnings.map { .string($0) }) }
        return .object(o)
    }

    static func siteworkTools(host: AgentHost) -> [AgentTool] {
        let courseSchema = Schema.object(["course": Schema.string("What the course is called: Surface, Base, Bedding, Subbase."),
                                          "material": ["type": "string", "enum": .array(PavingMaterial.allCases.map { .string($0.rawValue) }), "description": "What it is made of."],
                                          "spec": Schema.string("Mix, grade or specification: \"4000 psi\", \"ABC\", \"#57\"."),
                                          "thickness": Schema.number("Thickness in inches (foot drawings) or millimetres (metric drawings)."),
                                          "unit_weight": Schema.number("Tons per cubic yard, or tonnes per cubic metre (a usual value for the material is used if left out)."),
                                          "unit_cost": Schema.number("Cost per cubic yard or cubic metre.")], required: ["material", "thickness"])
        return [
            AgentTool(name: "create_hardscape", title: "Build a hardscape",
                      description: "Builds a paved area (a walk, slab, drive, pad or patio) from breaklines: a closed breakline is its perimeter at finish grade, more breaklines inside it are grade breaks (a ridge, valley or crown) the finish surface folds along. The pavement goes straight down from there by its pavement section. Name breaklines already in the drawing (perimeter, grade_breaks), or give their [x, y, z] vertices here (vertices, grade_break_vertices) and they are added as breaklines. Say what it is made of one of three ways: section (a pavement section by name; list_catalog lists them), courses (top first), or just material and thickness. Thicknesses are in inches in foot drawings and millimetres in metric ones. finish_surface and subgrade_surface list those surfaces with the drawing's, where get_surface, sample_surface and the volumes report can use them (\"<name> Finish\", \"<name> Subgrade\"). The hardscape follows its breaklines if they are changed later. With replace, the hardscape of the same name is updated. Returns its areas, slope and each course's volume.",
                      inputSchema: Schema.object(["name": Schema.string("The hardscape's name (one is made up if left out)."),
                                                  "perimeter": Schema.string("The closed breakline that is its edge at finish grade."),
                                                  "vertices": Schema.points("Instead of perimeter: the edge's [[x, y, z], …] in order (it is closed for you)."),
                                                  "grade_breaks": Schema.strings("Breaklines inside the perimeter to fold the surface along."),
                                                  "grade_break_vertices": Schema.array(["type": "array", "items": ["type": "array", "items": ["type": "number"]]], "Instead of grade_breaks: each break's [[x, y, z], …]."),
                                                  "section": Schema.string("A pavement section by name."),
                                                  "courses": Schema.array(courseSchema, "The courses from the finish surface down."),
                                                  "material": Schema.string("For one course: concrete, asphalt, pavers, aggregate, sand, soil or other."),
                                                  "spec": Schema.string("For one course: its mix or grade."),
                                                  "thickness": Schema.number("For one course: its thickness in inches or millimetres."),
                                                  "finish_surface": Schema.bool("List the top of the pavement as a surface (default true)."),
                                                  "subgrade_surface": Schema.bool("List the bottom of the lowest course as a surface (default false)."),
                                                  "save_section": Schema.bool("Keep the courses given as a pavement section in the drawing's list, under section_name."),
                                                  "section_name": Schema.string("A name for the section made from courses or material."),
                                                  "replace": Schema.bool("Update the hardscape of this name if there is one.")]),
                      readOnly: false) { a in
                let p = host.project
                let small = smallUnit(p), metric = p.linearUnit.isMetric
                func feet(_ v: Double) throws -> Double {
                    guard v > 0 else { throw AgentToolError("A thickness must be more than zero.") }
                    guard v <= (metric ? 1500 : 60) else { throw AgentToolError("A thickness of \(v) \(small.name) is not pavement. Thicknesses are in \(small.name).") }
                    return v / small.perDrawingUnit
                }
                // What it is made of.
                var section: PavementSection
                if let courses = a["courses"]?.array, !courses.isEmpty {
                    var layers: [PavementLayer] = []
                    for (i, c) in courses.enumerated() {
                        guard let material = pavingMaterial(c["material"]?.string) else { throw AgentToolError("Course \(i + 1) needs a material: concrete, asphalt, pavers, aggregate, sand, soil or other.") }
                        guard let t = c["thickness"]?.double else { throw AgentToolError("Course \(i + 1) needs a thickness in \(small.name).") }
                        layers.append(PavementLayer(name: c["course"]?.string ?? c["name"]?.string ?? (i == 0 ? "Surface" : (i == 1 ? "Base" : "Subbase")), material: material, spec: c["spec"]?.string ?? "",
                                                    thickness: try feet(t), unitWeight: c["unit_weight"]?.double ?? material.stockUnitWeight(metric: metric), unitCost: c["unit_cost"]?.double))
                    }
                    section = PavementSection(name: a["section_name"]?.string ?? layers.map { "\($0.material.label) \(ReportDocument.thickness($0.thickness, p.linearUnit))" }.joined(separator: " on "), layers: layers)
                } else if let name = a["section"]?.string, !name.isEmpty {
                    let list = p.pavementSections
                    guard let found = list.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) ?? list.first(where: { $0.name.lowercased().contains(name.lowercased()) }) else {
                        throw AgentToolError("There is no pavement section called \"\(name)\". There are: " + list.map(\.name).joined(separator: "; ") + ".")
                    }
                    section = PavementSection(name: found.name, layers: found.layers.map { var l = $0; l.id = UUID(); return l })
                } else if let material = pavingMaterial(a["material"]?.string) {
                    guard let t = a["thickness"]?.double else { throw AgentToolError("Give the thickness in \(small.name).") }
                    section = PavementSection.single(material, thickness: try feet(t), metric: metric)
                    section.layers[0].spec = a["spec"]?.string ?? ""
                    section.name = a["section_name"]?.string ?? "\(section.layers[0].label), \(ReportDocument.thickness(section.layers[0].thickness, p.linearUnit))"
                } else {
                    throw AgentToolError("Say what the hardscape is made of: section (a pavement section's name), courses, or material and thickness.")
                }

                // What it is drawn from.
                let edgePoints = (a["vertices"]?.array ?? []).compactMap { point3($0) }
                if a["vertices"] != nil, edgePoints.count < 3 { throw AgentToolError("The edge needs at least three [x, y, z] vertices.") }
                var breakPoints: [[Point3D]] = []
                for (i, line) in (a["grade_break_vertices"]?.array ?? []).enumerated() {
                    let pts = (line.array ?? []).compactMap { point3($0) }
                    guard pts.count >= 2 else { throw AgentToolError("Grade break \(i + 1) needs at least two [x, y, z] vertices.") }
                    breakPoints.append(pts)
                }
                var perimeter: SuperlineRef?
                if edgePoints.isEmpty {
                    guard let name = a["perimeter"]?.string, !name.isEmpty else { throw AgentToolError("Give the perimeter: a closed breakline's name, or the edge's vertices.") }
                    perimeter = try breakline(named: name, in: p).ref
                }
                var breaks: [SuperlineRef] = []
                for name in names(a["grade_breaks"]) { breaks.append(try breakline(named: name, in: p).ref) }

                let existing = a["replace"]?.bool == true ? p.hardscapes.first { $0.name.caseInsensitiveCompare(a["name"]?.string ?? "") == .orderedSame } : nil
                var hardscape = Hardscape(id: existing?.id ?? UUID(), name: existing?.name ?? p.uniqueName(a["name"]?.string ?? "Hardscape", existing: p.hardscapes.map(\.name)),
                                          perimeter: perimeter ?? SuperlineRef(site: UUID(), line: UUID()), gradeBreaks: breaks, section: section,
                                          finishSurface: a["finish_surface"]?.bool ?? existing?.finishSurface ?? true, subgradeSurface: a["subgrade_surface"]?.bool ?? existing?.subgradeSurface ?? false)
                // Checked before anything is changed.
                let trialRing = edgePoints.isEmpty ? (p.site(id: hardscape.perimeter.site)?.featureLine(id: hardscape.perimeter.line)?.points ?? []) : edgePoints
                let trialBreaks = breaks.compactMap { p.site(id: $0.site)?.featureLine(id: $0.line)?.points } + breakPoints
                let trial = HardscapeBuilder.build(hardscape, perimeter: trialRing, gradeBreaks: trialBreaks)
                guard trial.isValid else { throw AgentToolError("The hardscape could not be built: " + (trial.warnings.first ?? "the perimeter encloses no area.")) }

                var made: [String] = []
                host.mutate(existing == nil ? "Agent: Create Hardscape" : "Agent: Update Hardscape") { q in
                    let site = q.defaultSiteIndex()
                    func add(_ points: [Point3D], closed: Bool, base: String) -> SuperlineRef {
                        let line = FeatureLine(name: q.uniqueName(base, existing: q.sites.flatMap(\.featureLines).map(\.name)), points: points, closed: closed)
                        q.sites[site].featureLines.append(line)
                        made.append(line.name)
                        return SuperlineRef(site: q.sites[site].id, line: line.id)
                    }
                    if !edgePoints.isEmpty {
                        var ring = edgePoints
                        if ring.count > 1, ring.first!.plan.distance(to: ring.last!.plan) < 1e-9 { ring.removeLast() }
                        hardscape.perimeter = add(ring, closed: true, base: "\(hardscape.name) edge")
                    }
                    for pts in breakPoints { hardscape.gradeBreaks.append(add(pts, closed: false, base: "\(hardscape.name) break")) }
                    if let i = q.hardscapes.firstIndex(where: { $0.id == hardscape.id }) { q.hardscapes[i] = hardscape } else { q.hardscapes.append(hardscape) }
                    if a["save_section"]?.bool == true {
                        var list = q.pavementSections
                        var kept = section; kept.id = UUID()
                        if let i = list.firstIndex(where: { $0.name.caseInsensitiveCompare(section.name) == .orderedSame }) { kept.id = list[i].id; list[i] = kept } else { list.append(kept) }
                        q.pavementSections = list
                    }
                }
                let after = host.project
                guard let saved = after.hardscape(id: hardscape.id) else { throw AgentToolError("The hardscape was not saved.") }
                var o = hardscapeSummary(HardscapeBuilder.build(saved, project: after), after).object ?? [:]
                o["result"] = .string(existing == nil ? "created" : "updated")
                if !made.isEmpty { o["breaklines_added"] = .array(made.map { .string($0) }) }
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "get_hardscape", title: "Describe hardscapes",
                      description: "A hardscape's breaklines, pavement section, plan and sloped area, perimeter, slope range, finish elevations and each course's volume, weight and cost, with anything wrong with it (an open perimeter, a missing breakline, a grade break that meets a corner at another elevation). Leave the name out for all of them. Volumes are in the drawing's volume unit, thicknesses in inches or millimetres.",
                      inputSchema: Schema.object(["hardscape": Schema.string("The hardscape's name; leave out for every hardscape.")]), readOnly: true) { a in
                let p = host.project
                if let name = a["hardscape"]?.string, !name.isEmpty {
                    return AgentToolResult(json: hardscapeSummary(HardscapeBuilder.build(try hardscape(named: name, in: p), project: p), p))
                }
                guard !p.hardscapes.isEmpty else { throw AgentToolError("The drawing has no hardscapes. create_hardscape builds one from a closed breakline.") }
                return AgentToolResult(json: ["hardscapes": .array(p.hardscapes.map { hardscapeSummary(HardscapeBuilder.build($0, project: p), p) })])
            },

            AgentTool(name: "save_formwork_template", title: "Save a formwork template",
                      description: "Makes or changes a formwork template in the drawing: how concrete edges are formed for create_report's \"formwork\" report (list_catalog lists the templates). Start from an existing template with based_on and give only what differs. board fixes one board size (\"2x6\"; \"auto\" picks by slab thickness, stacking boards when none is tall enough). stock_lengths are the lengths boards are bought in, stake_spacing the most between stakes; lengths are in the drawing's unit, stake_embedment and saw_cut in inches or millimetres.",
                      inputSchema: Schema.object(["name": Schema.string("The template's name (an existing name is replaced)."),
                                                  "based_on": Schema.string("A template to start from (default: one of this name, else the first)."),
                                                  "board": Schema.string("One board size for every form, or \"auto\"."),
                                                  "stock_lengths": Schema.numbers("Lengths boards are bought in, such as [8, 10, 12, 14, 16]."),
                                                  "stake": Schema.string("The stake: one of the stock stakes by name (loosely: \"steel\", \"2x2\")."),
                                                  "stake_lengths": Schema.numbers("The lengths the stake comes in, if not the stock ones."),
                                                  "stake_spacing": Schema.number("The most between stakes along a straight form."),
                                                  "curve_stake_spacing": Schema.number("The most between stakes along a curved form."),
                                                  "stake_embedment": Schema.number("How far a stake goes into the ground below the form, inches or millimetres."),
                                                  "stake_at_joints": Schema.bool("An extra stake where two boards meet end to end."),
                                                  "fasteners_per_stake": Schema.integer("Nails or screws through each stake."),
                                                  "saw_cut": Schema.number("What the saw takes out of each cut, inches or millimetres."),
                                                  "shortest_piece": Schema.number("The shortest piece worth setting as a form."),
                                                  "curved_form": Schema.string("What curved edges are formed with."),
                                                  "curved_form_length": Schema.number("The length the curved form comes in."),
                                                  "corner_angle": Schema.number("A bend sharper than this, in degrees, is a corner where boards are cut.")], required: ["name"]),
                      readOnly: false) { a in
                let p = host.project
                let small = smallUnit(p), metric = p.linearUnit.isMetric
                guard let name = a["name"]?.string, !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw AgentToolError("Give the template a name.") }
                let list = p.formworkTemplates
                var t: FormworkTemplate
                if let base = a["based_on"]?.string, !base.isEmpty {
                    guard let found = list.first(where: { $0.name.caseInsensitiveCompare(base) == .orderedSame }) else { throw AgentToolError("There is no formwork template called \"\(base)\". There are: " + list.map(\.name).joined(separator: ", ") + ".") }
                    t = found
                } else { t = list.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? list.first ?? FormworkTemplate.stock(metric: metric)[0] }
                let replacing = list.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                t.name = name; t.id = replacing?.id ?? UUID()
                if let board = a["board"]?.string {
                    if board.lowercased() == "auto" || board.isEmpty { t.fixedBoard = nil } else {
                        let tidy = board.lowercased().replacingOccurrences(of: " ", with: "")
                        guard let b = t.boards.first(where: { $0.name.lowercased().replacingOccurrences(of: " ", with: "") == tidy }) else { throw AgentToolError("There is no board \"\(board)\". The boards are: " + t.boards.map(\.name).joined(separator: ", ") + ", or \"auto\".") }
                        t.fixedBoard = b.name
                    }
                }
                if let lengths = a["stock_lengths"]?.numbers {
                    let good = Array(Set(lengths.filter { $0 > 0 })).sorted()
                    guard !good.isEmpty else { throw AgentToolError("Give at least one stock length.") }
                    t.stockLengths = good
                }
                if let stake = a["stake"]?.string, !stake.isEmpty {
                    let stock = FormworkTemplate.stakes(metric: metric)
                    if let s = stock.first(where: { $0.name.caseInsensitiveCompare(stake) == .orderedSame }) ?? stock.first(where: { $0.name.lowercased().contains(stake.lowercased()) }) { t.stake = s }
                    else { t.stake.name = stake }
                }
                if let lengths = a["stake_lengths"]?.numbers, !lengths.filter({ $0 > 0 }).isEmpty { t.stake.lengths = lengths.filter { $0 > 0 }.sorted() }
                func positive(_ key: String) throws -> Double? {
                    guard let v = a[key]?.double else { return nil }
                    guard v > 0 else { throw AgentToolError("\(key) must be more than zero.") }
                    return v
                }
                if let v = try positive("stake_spacing") { t.stakeSpacing = v }
                if let v = try positive("curve_stake_spacing") { t.curveStakeSpacing = v }
                if let v = try positive("stake_embedment") { t.stakeEmbedment = v / small.perDrawingUnit }
                if let v = a["saw_cut"]?.double, v >= 0 { t.kerf = v / small.perDrawingUnit }
                if let v = try positive("shortest_piece") { t.minimumPiece = v }
                if let v = try positive("curved_form_length") { t.flexibleLength = v }
                if let v = try positive("corner_angle") { t.cornerAngle = v }
                if let v = a["stake_at_joints"]?.bool { t.stakeAtJoints = v }
                if let v = a["fasteners_per_stake"]?.int { t.fastenersPerStake = max(0, v) }
                if let v = a["curved_form"]?.string, !v.isEmpty { t.flexibleForm = v }
                let template = t
                host.mutate("Agent: Save Formwork Template") { q in
                    var all = q.formworkTemplates
                    if let i = all.firstIndex(where: { $0.id == template.id }) { all[i] = template } else { all.append(template) }
                    q.formworkTemplates = all
                }
                var o = templateSummary(template, host.project).object ?? [:]
                o["result"] = .string(replacing == nil ? "added" : "replaced")
                o["units"] = .string("lengths in \(unitName(p.linearUnit)); stake_embedment and saw_cut in \(small.name)")
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "export_ifc", title: "Export to IFC",
                      description: "Writes the drawing's pipe networks and hardscapes to an IFC4 file: pipes and structures as solids with their sizes and inverts, and each course of a hardscape as an IfcSlab solid with its material and quantities. Give a file path, or \"auto\" for beside the drawing. By default everything goes, on the drawing's own coordinates and in its unit.",
                      inputSchema: Schema.object(["path": Schema.string("Where to save it: a file path, or \"auto\"."),
                                                  "pipe_networks": Schema.strings("Only these pipe networks ([] for none; default all)."),
                                                  "hardscapes": Schema.strings("Only these hardscapes ([] for none; default all)."),
                                                  "position": ["type": "string", "enum": ["drawing", "map conversion", "local"], "description": "drawing: at the real coordinates (default). map conversion: near 0,0 with the real position as an IfcMapConversion. local: near 0,0 with no location."],
                                                  "units": ["type": "string", "enum": ["drawing", "metres"], "description": "The unit of the file (default: the drawing's)."]]),
                      readOnly: false) { a in
                let p = host.project
                var networks: Set<UUID>?
                if let wanted = a["pipe_networks"]?.array {
                    var ids = Set<UUID>()
                    for name in wanted.compactMap(\.string) {
                        guard let n = p.pipeNetworks.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("There is no pipe network called \"\(name)\".") }
                        ids.insert(n.id)
                    }
                    networks = ids
                }
                var paved: Set<UUID>?
                if let wanted = a["hardscapes"]?.array {
                    var ids = Set<UUID>()
                    for name in wanted.compactMap(\.string) { ids.insert(try hardscape(named: name, in: p).id) }
                    paved = ids
                }
                let nets = p.pipeNetworks.filter { networks == nil || networks!.contains($0.id) }
                let slabs = p.hardscapes.filter { paved == nil || paved!.contains($0.id) }
                guard !nets.isEmpty || !slabs.isEmpty else { throw AgentToolError("There are no pipe networks or hardscapes to export.") }
                var options = IFCExportOptions()
                switch a["position"]?.string?.lowercased() ?? "drawing" {
                case let s where s.hasPrefix("map"): options.position = .mapConversion
                case let s where s.hasPrefix("local"): options.position = .localOrigin
                default: options.position = .drawingCoordinates
                }
                if a["units"]?.string?.lowercased().hasPrefix("m") == true { options.units = .metres }
                let folder = host.drawingURL?.deletingLastPathComponent() ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
                let wanted = (a["path"]?.string ?? "auto").trimmingCharacters(in: .whitespaces)
                var url: URL
                if wanted.isEmpty || wanted.lowercased() == "auto" { url = folder.appendingPathComponent(p.name + ".ifc") } else {
                    let expanded = (wanted as NSString).expandingTildeInPath
                    url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : folder.appendingPathComponent(expanded)
                    if url.pathExtension.lowercased() != "ifc" { url.appendPathExtension("ifc") }
                }
                let text = IFCWriter.write(project: p, networkIDs: networks, hardscapeIDs: paved, options: options)
                do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { throw AgentToolError("The IFC file could not be saved at \(url.path): \(error.localizedDescription)") }
                let courses = slabs.reduce(0) { $0 + $1.section.layers.filter { $0.thickness > 0 }.count }
                let unit = options.fileUnit(for: p.linearUnit)
                return AgentToolResult("Saved IFC4 at \(url.path): \(nets.reduce(0) { $0 + $1.runs.count }) pipe runs, \(nets.reduce(0) { $0 + $1.structures.count }) structures, \(slabs.count) hardscape\(slabs.count == 1 ? "" : "s") (\(courses) course\(courses == 1 ? "" : "s") as IfcSlab solids), \(options.position.rawValue.lowercased()), in \(unitName(unit)).")
            },
        ]
    }
}
