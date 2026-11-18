import Foundation

// Sitework for agents: hardscapes (paved areas built from breaklines), the pavement sections and formwork
// templates they use, and IFC export.

public extension Project {
    /// The finish surface, finish grade and subgrade surfaces the hardscapes list, worked out from their
    /// superlines as they are.
    var hardscapeSurfaces: [TinSurface] {
        hardscapes.filter { !$0.listedLevels.isEmpty }.flatMap { HardscapeBuilder.build($0, project: self).listedSurfaces(unit: linearUnit) }
    }

    /// Keeps a sealant tube size in the drawing's list (one of the same id or name is replaced), and gives the
    /// hardscapes that use that tube its new length of joint per tube.
    mutating func saveSealantTube(_ tube: SealantTube) {
        var list = sealantTubes
        var kept = tube
        if let i = list.firstIndex(where: { $0.id == tube.id }) ?? list.firstIndex(where: { $0.name.caseInsensitiveCompare(tube.name) == .orderedSame }) { kept.id = list[i].id; list[i] = kept } else { list.append(kept) }
        sealantTubes = list
        for i in hardscapes.indices where hardscapes[i].expansionJoints?.tube.id == kept.id { hardscapes[i].expansionJoints?.tube = kept }
    }

    /// Lists (or stops listing) levels of hardscapes as surfaces: each level named is switched on or off for
    /// the hardscapes named; a level left out is left as it is. Says which surfaces there are afterwards.
    @discardableResult
    mutating func setHardscapeSurfaces(_ ids: Set<UUID>, levels: [HardscapeLevel: Bool]) -> [String] {
        var names: [String] = []
        for i in hardscapes.indices where ids.contains(hardscapes[i].id) {
            for (level, on) in levels { hardscapes[i][lists: level] = on }
            names += hardscapes[i].listedLevels.map { hardscapes[i].surfaceName($0) }
        }
        return names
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
                "curved_form": .string(t.flexibleForm), "curved_form_length": .rounded(t.flexibleLength, 3), "corner_angle": .rounded(t.cornerAngle, 1),
                "reuse_forms": .bool(t.reuseForms), "board_costs": .object(t.boardCosts.mapValues { .rounded($0, 3) }),
                "stake_cost": .rounded(t.stakeCost, 3), "fastener_cost": .rounded(t.fastenerCost, 3), "curved_form_cost": .rounded(t.flexibleCost, 3)]
    }

    static func curbSummary(_ c: CurbSection, _ p: Project) -> JSONValue {
        let small = smallUnit(p)
        var o: [String: JSONValue] = ["name": .string(c.name), "kind": .string(c.kind.rawValue), "width": .rounded(c.width * small.perDrawingUnit, 2),
                                      "height_above_finish": .rounded(c.height * small.perDrawingUnit, 2), "depth_below_finish": .rounded(c.depth * small.perDrawingUnit, 2)]
        if c.kind == .curbAndGutter { o["gutter_width"] = .rounded(c.gutterWidth * small.perDrawingUnit, 2); o["gutter_drop"] = .rounded(c.gutterDrop * small.perDrawingUnit, 2) }
        if c.kind == .thickenedEdge { o["taper"] = .rounded(c.taper ?? 0, 3) }
        return .object(o)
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
                // What curbs and thickened edges inside the perimeter stand in the place of is already left out of volume.
                if l.displaced > 0 { c["displaced_by_curbs"] = .rounded(q.reported(l.displaced), 3) }
                return .object(c)
            }),
            "surfaces": .array(h.listedLevels.map { .string(h.surfaceName($0)) }),
            // The three levels, each with how far below the finish surface it is and whether it is listed as a surface.
            "levels": .array(HardscapeLevel.allCases.map { l in
                .object(["level": .string(l.rawValue), "is": .string(l.meaning), "depth_below_finish_surface": .rounded(l.depth(in: h.section) * small.perDrawingUnit, 3),
                         "surface": h[lists: l] ? .string(h.surfaceName(l)) : .null])
            }),
        ]
        if !h.islands.isEmpty { o["islands"] = .array(h.islands.map { .string(lineName($0)) }); o["islands_cut_out"] = .number(Double(m.rings.count - 1)); o["island_edge_length"] = .rounded(m.islandPerimeter, 3) }
        if let j = h.joints {
            var jo: [String: JSONValue] = ["kind": .string(j.kind), "spacing": .rounded(j.spacing, 3), "control_joint_length": .rounded(m.jointLength, 2),
                                           "depth": .rounded(h.section.concreteThickness * j.depthRatio * small.perDrawingUnit, 2)]
            if j.isolation { jo["isolation_joint_length"] = .rounded(m.isolationLength, 2); jo["isolation_material"] = .string(j.isolationMaterial) }
            o["joints"] = .object(jo)
        }
        if let t = m.expansion {
            let e = t.spec
            var eo: [String: JSONValue] = ["size": .string(e.size.name), "width": .rounded(e.size.width * small.perDrawingUnit, 3), "depth": .rounded(e.size.depth * small.perDrawingUnit, 2),
                                           "spacing": .rounded(e.spacing, 3), "direction": .string(e.direction.rawValue), "joints": .number(Double(t.joints)), "length": .rounded(t.length, 2),
                                           "filler_lengths": .number(Double(t.fillerPieces)), "filler_stock_length": .rounded(t.stockLength, 2), "void_cap": .bool(e.voidCap), "sealant": .bool(e.sealant)]
            if e.voidCap { eo["void_cap_length"] = .rounded(t.voidCapLength, 2); eo["void_cap_lengths"] = .number(Double(t.voidCapPieces)) }
            if e.sealant { eo["sealant_product"] = .string("Sikaflex"); eo["tube"] = .string(e.tube.name); eo["length_per_tube"] = .rounded(e.tube.coverage, 2); eo["tubes"] = .number(Double(t.tubes)) }
            o["expansion_joints"] = .object(eo)
        }
        if let r = m.reinforcement {
            var ro: [String: JSONValue] = ["kind": .string(r.kind.rawValue), "what": .string(r.summary)]
            switch r.kind {
            case .mesh: ro["area"] = .rounded(r.meshArea, 1); ro["sheets"] = .number(Double(r.sheets))
            case .rebar:
                ro["bars_placed"] = .number(Double(r.bars)); ro["length_with_laps"] = .rounded(r.barLength, 1); ro["stock_bars"] = .number(Double(r.stockBars))
                ro["stock_length"] = .rounded(r.stockLength, 2); ro[p.linearUnit.isMetric ? "weight_kg" : "weight_lb"] = .rounded(r.weight, 0)
            case .fibre: ro[p.linearUnit.isMetric ? "weight_kg" : "weight_lb"] = .rounded(r.weight, 1)
            }
            o["reinforcement"] = .object(ro)
        }
        if !m.curbs.isEmpty {
            o["curbs"] = .array(m.curbs.map { c in
                var co: [String: JSONValue] = ["section": .string(c.section.name), "kind": .string(c.section.kind.rawValue), "along": .string(c.onPerimeter ? "perimeter" : "breakline"),
                                               "width": .rounded(c.section.width * small.perDrawingUnit, 2), "height": .rounded(c.section.height * small.perDrawingUnit, 2),
                                               "depth": .rounded(c.section.depth * small.perDrawingUnit, 2),
                                               "length": .rounded(c.length, 2), "volume": .rounded(q.reported(c.volume), 3)]
                if c.onPerimeter, c.section.kind != .thickenedEdge { co["stands"] = .string(c.inside ? "inside the perimeter, its back on it" : "beyond the perimeter") }
                if c.section.kind == .thickenedEdge {
                    // How far it reaches in under the slab, so an agent can see it is the width asked for.
                    let slab = h.section.concreteThickness > 0 ? h.section.concreteThickness : h.section.totalThickness
                    co["taper"] = .rounded(c.section.taper ?? 0, 3)
                    co["reach_under_slab"] = .rounded(c.section.insideWidth(slab: slab) * small.perDrawingUnit, 2)
                }
                if let t = c.tons(q) { co["weight_\(q.weightLabel)"] = .rounded(t, 2) }
                return .object(co)
            })
        }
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
                      description: "Builds a paved area (a walk, slab, drive, pad or patio) from breaklines: a closed breakline is its perimeter at finish grade, more breaklines inside it are grade breaks (a ridge, valley or crown) the finish surface folds along, and closed ones can be islands left out of it. Concrete can have control joints, reinforcement (mesh, a rebar grid or fibre), and curbs or thickened edges round it or along other breaklines; get_hardscape reports what they come to. The pavement goes straight down from there by its pavement section. Name breaklines already in the drawing (perimeter, grade_breaks), or give their [x, y, z] vertices here (vertices, grade_break_vertices) and they are added as breaklines. Say what it is made of one of three ways: section (a pavement section by name; list_catalog lists them), courses (top first), or just material and thickness. Thicknesses are in inches in foot drawings and millimetres in metric ones. finish_surface and subgrade_surface list those surfaces with the drawing's, where get_surface, sample_surface and the volumes report can use them (\"<name> Finish\", \"<name> Subgrade\"). The hardscape follows its breaklines if they are changed later. With replace, the hardscape of the same name is updated. Returns its areas, slope and each course's volume.",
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
                                                  "finish_surface": Schema.bool("List the finish surface, the top of the hardscape, as a surface called \"<name> Finish Surface\" (default true)."),
                                                  "finish_grade_surface": Schema.bool("List finish grade, the top of the base under the hardscape (the bottom of the concrete, asphalt or pavers), as a surface called \"<name> Finish Grade\" (default false)."),
                                                  "subgrade_surface": Schema.bool("List subgrade, the bottom of the base (the bottom of the lowest course), as a surface called \"<name> Subgrade\" (default false)."),
                                                  "islands": Schema.strings("Closed breaklines inside the perimeter to leave out of the pavement (a planter, a tree well, a column pad)."),
                                                  "island_vertices": Schema.array(["type": "array", "items": ["type": "array", "items": ["type": "number"]]], "Instead of islands: each island's [[x, y, z], …] (closed for you)."),
                                                  "joints": Schema.loose("Control joints for concrete: {spacing (drawing units; left out, 30 times the thickness up to 15 ft or 4.5 m), depth (inches or millimetres; left out, a quarter of the concrete), kind (Sawcut or Tooled), isolation (true for an isolation joint round the edge, islands included), isolation_material}. false for none."),
                                                  "expansion_joints": Schema.loose("Expansion joints for concrete (full-depth joints with a filler, apart from the control joints, which then divide what lies between them): {spacing (drawing units; left out, 40 ft or 12 m), direction: across (joints across the slab, spaced along its length; the default) | along | both, size: a filler size by name such as \"1/2 in x 4 in\" (list_catalog lists them; left out, 1/2 in or 12 mm wide and as deep as the slab), void_cap: true for a void cap over the filler, sealant: true for Sikaflex in the joint, tube: the tube size by name (list_catalog lists the drawing's tubes; left out, the first), length_per_tube: how much joint one tube seals, in drawing units, which is also kept for that tube size in the drawing}. get_hardscape and the hardscape report give the joints, their length, the filler and void cap lengths to buy and the tubes. false removes them."),
                                                  "reinforcement": Schema.loose("Reinforcement for concrete: {kind: mesh | rebar | fibre}. mesh: mesh (designation), sheet_length and sheet_width (drawing units), lap (inches or millimetres), layers. rebar: bar (\"#4\", \"10M\"; list_catalog lists the sizes), spacing (inches or millimetres each way), layers (mats), stock_length (the length bars are bought in, drawing units), cover (clear distance to the edge, inches or millimetres). fibre: dosage (lb per cubic yard or kg per cubic metre). false for none."),
                                                  "curbs": Schema.array(Schema.loose("One curb or thickened edge: {section, kind, width, height, depth, gutter_width, gutter_drop, taper, line, flip, save_as}"),
                                                                        "Curbs and thickened edges, each {section: a curb section's name (list_catalog lists them), or kind: vertical | curbAndGutter | band | thickenedEdge to make one; sizes in inches or millimetres override the section's: width (the curb's top, or how far a thickened edge reaches in under the slab from the edge), height (above finish grade), depth (below finish grade; for a thickened edge its full depth), gutter_width and gutter_drop for curb and gutter, taper for a thickened edge (how far its inside face leans back per unit of rise: 0 or left out is plumb, 1 is a haunch at one to one, which adds to the width at the slab's underside); line: a breakline to follow (left out: the whole perimeter); flip: along a breakline, true to stand on the left of the line instead of the right; round the perimeter, true to stand beyond it instead of inside it; save_as: a name to keep the section under in the drawing's list}. Round the perimeter a curb stands inside it with its back on the perimeter, so the perimeter is the border of the work, and the slab and base stop at the curb (their volumes leave out what the curb stands in the place of); along another breakline it stands beside the line. A thickened edge hangs under the slab inside the line."),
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
                var curbsToSave: [CurbSection] = []
                var islandRefs: [SuperlineRef] = []
                for name in names(a["islands"]) {
                    let found = try breakline(named: name, in: p)
                    guard found.line.closed else { throw AgentToolError("\(found.line.name) is not closed, so it cannot be an island.") }
                    islandRefs.append(found.ref)
                }
                var islandPoints: [[Point3D]] = []
                for (i, ring) in (a["island_vertices"]?.array ?? []).enumerated() {
                    let pts = (ring.array ?? []).compactMap { point3($0) }
                    guard pts.count >= 3 else { throw AgentToolError("Island \(i + 1) needs at least three [x, y, z] vertices.") }
                    islandPoints.append(pts)
                }

                let existing = a["replace"]?.bool == true ? p.hardscapes.first { $0.name.caseInsensitiveCompare(a["name"]?.string ?? "") == .orderedSame } : nil
                var hardscape = Hardscape(id: existing?.id ?? UUID(), name: existing?.name ?? p.uniqueName(a["name"]?.string ?? "Hardscape", existing: p.hardscapes.map(\.name)),
                                          perimeter: perimeter ?? SuperlineRef(site: UUID(), line: UUID()), gradeBreaks: breaks, section: section,
                                          finishSurface: a["finish_surface"]?.bool ?? existing?.finishSurface ?? true, subgradeSurface: a["subgrade_surface"]?.bool ?? existing?.subgradeSurface ?? false,
                                          finishGradeSurface: a["finish_grade_surface"]?.bool ?? existing?.finishGradeSurface ?? false)
                hardscape.islands = (a["islands"] != nil || a["island_vertices"] != nil) ? islandRefs : (existing?.islands ?? [])
                // Joints: given, switched off, or as they were.
                if let j = a["joints"] {
                    if j.bool == false { hardscape.joints = nil } else {
                        var spec = JointSpec.suggested(thickness: section.concreteThickness > 0 ? section.concreteThickness : section.totalThickness, metric: metric)
                        if let v = j["spacing"]?.double { guard v > 0 else { throw AgentToolError("The joint spacing must be more than zero.") }; spec.spacing = v }
                        if let k = j["kind"]?.string, !k.isEmpty { spec.kind = k.lowercased().hasPrefix("t") ? "Tooled" : "Sawcut" }
                        if let v = j["depth"]?.double {
                            let slab = section.concreteThickness > 0 ? section.concreteThickness : section.totalThickness
                            guard v > 0, v / small.perDrawingUnit < slab else { throw AgentToolError("The joint depth is in \(small.name) and must be less than the concrete thickness.") }
                            spec.depthRatio = v / small.perDrawingUnit / slab
                        }
                        if let iso = j["isolation"]?.bool { spec.isolation = iso }
                        if let mat = j["isolation_material"]?.string, !mat.isEmpty { spec.isolationMaterial = mat; spec.isolation = true }
                        hardscape.joints = spec
                    }
                } else { hardscape.joints = existing?.joints }
                var tubeToSave: SealantTube?
                if let e = a["expansion_joints"] {
                    if e.bool == false { hardscape.expansionJoints = nil } else {
                        let slab = section.concreteThickness > 0 ? section.concreteThickness : section.totalThickness
                        var spec = existing?.expansionJoints ?? ExpansionJointSpec.suggested(thickness: slab, metric: metric, tubes: p.sealantTubes)
                        if let v = e["spacing"]?.double { guard v > 0 else { throw AgentToolError("The expansion joint spacing must be more than zero.") }; spec.spacing = v }
                        if let d = e["direction"]?.string?.lowercased(), !d.isEmpty {
                            if d.contains("both") || d.contains("each") || d.contains("two") { spec.direction = .both } else if d.contains("along") || d.contains("length") && !d.contains("across") { spec.direction = .along }
                            else if d.contains("across") || d.contains("one") || d.contains("trans") { spec.direction = .across }
                            else { throw AgentToolError("An expansion joint direction is across, along or both.") }
                        }
                        if let wanted = e["size"]?.string, !wanted.isEmpty {
                            let sizes = ExpansionJointSize.stock(metric: metric)
                            func plain(_ t: String) -> String { t.lowercased().filter { !$0.isWhitespace && $0 != "\"" } .replacingOccurrences(of: "inch", with: "in") }
                            guard let match = sizes.first(where: { plain($0.name) == plain(wanted) }) ?? sizes.first(where: { plain($0.name).replacingOccurrences(of: "in", with: "") == plain(wanted).replacingOccurrences(of: "in", with: "") }) else {
                                throw AgentToolError("There is no expansion joint size \"\(wanted)\". There are: " + sizes.map(\.name).joined(separator: "; ") + ".")
                            }
                            spec.size = match
                        }
                        if let v = e["void_cap"]?.bool { spec.voidCap = v }
                        if let v = e["sealant"]?.bool ?? e["sikaflex"]?.bool { spec.sealant = v }
                        if let wanted = e["tube"]?.string, !wanted.isEmpty {
                            let tubes = p.sealantTubes
                            guard let match = tubes.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) ?? tubes.first(where: { $0.name.lowercased().contains(wanted.lowercased()) }) else {
                                throw AgentToolError("There is no sealant tube called \"\(wanted)\". There are: " + tubes.map(\.name).joined(separator: "; ") + ". save_sealant_tube adds one.")
                            }
                            spec.tube = match; spec.sealant = e["sealant"]?.bool ?? e["sikaflex"]?.bool ?? true
                        } else if let current = p.sealantTubes.first(where: { $0.id == spec.tube.id }) { spec.tube = current }
                        if let v = e["length_per_tube"]?.double ?? e["feet_per_tube"]?.double {
                            guard v > 0 else { throw AgentToolError("The length of joint a tube seals must be more than zero.") }
                            spec.tube.coverage = v; tubeToSave = spec.tube
                        }
                        hardscape.expansionJoints = spec
                    }
                } else { hardscape.expansionJoints = existing?.expansionJoints }
                if let r = a["reinforcement"] {
                    if r.bool == false { hardscape.reinforcement = nil } else {
                        let kindText = r["kind"]?.string?.lowercased() ?? ""
                        let kind: Reinforcement.Kind = kindText.contains("bar") ? .rebar : (kindText.contains("fib") ? .fibre : (kindText.contains("mesh") || kindText.contains("wire") || kindText.isEmpty ? .mesh : .mesh))
                        guard kindText.isEmpty || kindText.contains("bar") || kindText.contains("fib") || kindText.contains("mesh") || kindText.contains("wire") else { throw AgentToolError("Reinforcement is mesh, rebar or fibre.") }
                        var spec = Reinforcement.stock(kind, metric: metric)
                        if let mesh = r["mesh"]?.string, !mesh.isEmpty { spec.mesh = mesh }
                        if let bar = r["bar"]?.string, !bar.isEmpty {
                            let table = RebarSize.table(metric: metric)
                            let tidy = bar.replacingOccurrences(of: " ", with: "").lowercased()
                            guard let size = table.first(where: { $0.name.lowercased() == tidy || $0.name.lowercased() == "#" + tidy }) else { throw AgentToolError("There is no bar \"\(bar)\". The bars are: " + table.map(\.name).joined(separator: ", ") + ".") }
                            spec.bar = size.name
                        }
                        if let v = r["spacing"]?.double { guard v > 0 else { throw AgentToolError("The bar spacing must be more than zero.") }; spec.barSpacing = v / small.perDrawingUnit }
                        if let v = r["layers"]?.int { spec.layers = max(1, v) }
                        if let v = r["sheet_length"]?.double, v > 0 { spec.sheetLength = v }
                        if let v = r["sheet_width"]?.double, v > 0 { spec.sheetWidth = v }
                        if let v = r["lap"]?.double, v >= 0 { spec.meshLap = v / small.perDrawingUnit }
                        if let v = r["stock_length"]?.double, v > 0 { spec.barStock = v }
                        if let v = r["cover"]?.double, v >= 0 { spec.cover = v / small.perDrawingUnit }
                        if let v = r["dosage"]?.double, v > 0 { spec.fibreDosage = v }
                        hardscape.reinforcement = spec
                    }
                } else { hardscape.reinforcement = existing?.reinforcement }
                if let list = a["curbs"]?.array {
                    var edges: [HardscapeEdge] = []
                    let sections = p.curbSections
                    for (i, c) in list.enumerated() {
                        var found: CurbSection
                        if let wanted = c["section"]?.string ?? c.string, !wanted.isEmpty {
                            guard let match = sections.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) ?? sections.first(where: { $0.name.lowercased().contains(wanted.lowercased()) }) else {
                                throw AgentToolError("There is no curb section called \"\(wanted)\". There are: " + sections.map(\.name).joined(separator: "; ") + ". Or give kind and sizes to make one.")
                            }
                            found = match
                        } else if let kindText = c["kind"]?.string?.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "") {
                            let kind: CurbSection.Kind
                            if kindText.contains("gutter") { kind = .curbAndGutter } else if kindText.contains("thick") || kindText.contains("turndown") || kindText.contains("haunch") { kind = .thickenedEdge }
                            else if kindText.contains("band") || kindText.contains("flush") { kind = .band } else if kindText.contains("vertical") || kindText.contains("curb") || kindText.contains("kerb") { kind = .vertical }
                            else { throw AgentToolError("A curb's kind is vertical, curbAndGutter, band or thickenedEdge.") }
                            // The stock section of that kind, to be resized.
                            found = CurbSection.stock(metric: metric).first { $0.kind == kind }!
                            found.name = kind.label
                        } else {
                            throw AgentToolError("Curb \(i + 1) needs a section (" + sections.map(\.name).joined(separator: "; ") + ") or a kind with sizes.")
                        }
                        found.id = UUID()
                        func size(_ key: String) throws -> Double? {
                            guard let v = c[key]?.double else { return nil }
                            guard v >= 0, v <= (metric ? 3000 : 120) else { throw AgentToolError("Curb sizes are in \(small.name); \(key) of \(v) is not a curb.") }
                            return v / small.perDrawingUnit
                        }
                        var resized = false
                        if let v = try size("width") { found.width = v; resized = true }
                        if let v = try size("height") { found.height = v; resized = true }
                        if let v = try size("depth") { found.depth = v; resized = true }
                        if let v = try size("gutter_width") { found.gutterWidth = v; resized = true }
                        if let v = try size("gutter_drop") { found.gutterDrop = v; resized = true }
                        if let v = c["taper"]?.double {
                            guard v >= 0, v <= 10 else { throw AgentToolError("A thickened edge's taper is how far its inside face leans back per unit of rise, from 0 (plumb) to 10; \(v) is not one.") }
                            found.taper = v > 0 ? v : nil; resized = true
                        }
                        if found.kind == .band || found.kind == .thickenedEdge { found.height = 0 }
                        guard found.width > 0, found.depth > 0 else { throw AgentToolError("Curb \(i + 1) needs a width and a depth of more than zero.") }
                        if let name = c["save_as"]?.string, !name.isEmpty { found.name = name; curbsToSave.append(found) }
                        else if resized, c["section"] != nil { found.name += " (resized)" }
                        var edge = HardscapeEdge(section: found, flip: c["flip"]?.bool ?? false)
                        if let line = c["line"]?.string, !line.isEmpty { edge.line = try breakline(named: line, in: p).ref }
                        edges.append(edge)
                    }
                    hardscape.edges = edges
                } else { hardscape.edges = existing?.edges ?? [] }
                // Checked before anything is changed.
                let trialRing = edgePoints.isEmpty ? (p.site(id: hardscape.perimeter.site)?.featureLine(id: hardscape.perimeter.line)?.points ?? []) : edgePoints
                let trialBreaks = breaks.compactMap { p.site(id: $0.site)?.featureLine(id: $0.line)?.points } + breakPoints
                let trialIslands = hardscape.islands.compactMap { p.site(id: $0.site)?.featureLine(id: $0.line)?.points } + islandPoints
                let trial = HardscapeBuilder.build(hardscape, perimeter: trialRing, gradeBreaks: trialBreaks, islands: trialIslands, metric: metric)
                guard trial.isValid else { throw AgentToolError("The hardscape could not be built: " + (trial.warnings.first ?? "the perimeter encloses no area.")) }
                if let refused = trial.warnings.first(where: { $0.contains("island(s) are not") }) { throw AgentToolError(refused) }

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
                    for var pts in islandPoints {
                        if pts.count > 1, pts.first!.plan.distance(to: pts.last!.plan) < 1e-9 { pts.removeLast() }
                        hardscape.islands.append(add(pts, closed: true, base: "\(hardscape.name) island"))
                    }
                    if let i = q.hardscapes.firstIndex(where: { $0.id == hardscape.id }) { q.hardscapes[i] = hardscape } else { q.hardscapes.append(hardscape) }
                    if let tube = tubeToSave { q.saveSealantTube(tube) }
                    if !curbsToSave.isEmpty {
                        var list = q.curbSections
                        for var c in curbsToSave {
                            if let i = list.firstIndex(where: { $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) { c.id = list[i].id; list[i] = c } else { c.id = UUID(); list.append(c) }
                        }
                        q.curbSections = list
                    }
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

            AgentTool(name: "hardscape_surfaces", title: "Create surfaces from hardscapes",
                      description: "Lists levels of hardscapes as surfaces of the drawing, or stops listing them: the finish surface (the top of the hardscape), finish grade (the top of the base, which is the bottom of the concrete, asphalt or pavers) and subgrade (the bottom of the base). Each is a surface called \"<hardscape> Finish Surface\", \"<hardscape> Finish Grade\" or \"<hardscape> Subgrade\" that follows the hardscape when its breaklines or section change, and works with get_surface, sample_surface, render_plan and create_report \"volumes\". A level left out is left as it is; false removes its surface. A section with no base has its finish grade at its subgrade.",
                      inputSchema: Schema.object(["hardscapes": Schema.strings("The hardscapes, by name; leave out for every hardscape."),
                                                  "finish_surface": Schema.bool("The top of the hardscape."),
                                                  "finish_grade": Schema.bool("The top of the base, under the hardscape."),
                                                  "subgrade": Schema.bool("The bottom of the base.")]), readOnly: false) { a in
                let p = host.project
                guard !p.hardscapes.isEmpty else { throw AgentToolError("The drawing has no hardscapes. create_hardscape builds one from a closed breakline.") }
                let wanted = a["hardscapes"]?.array?.compactMap(\.string) ?? (a["hardscapes"]?.string.map { [$0] } ?? [])
                let chosen = try wanted.isEmpty ? p.hardscapes : wanted.map { try hardscape(named: $0, in: p) }
                var levels: [HardscapeLevel: Bool] = [:]
                if let v = a["finish_surface"]?.bool { levels[.finishSurface] = v }
                if let v = a["finish_grade"]?.bool ?? a["finish_grade_surface"]?.bool { levels[.finishGrade] = v }
                if let v = a["subgrade"]?.bool ?? a["subgrade_surface"]?.bool { levels[.subgrade] = v }
                guard !levels.isEmpty else { throw AgentToolError("Say which levels to list: finish_surface, finish_grade, subgrade (true to list, false to remove).") }
                let ids = Set(chosen.map(\.id))
                host.mutate("Agent: Hardscape Surfaces") { q in q.setHardscapeSurfaces(ids, levels: levels) }
                let after = host.project
                let small = smallUnit(after)
                return AgentToolResult(json: ["hardscapes": .array(after.hardscapes.filter { ids.contains($0.id) }.map { h in
                    let m = HardscapeBuilder.build(h, project: after)
                    return .object(["name": .string(h.name), "section": .string(h.section.name),
                                    "surfaces": .array(h.listedLevels.map { l in
                                        let z = m.isValid ? m.surface(l, unit: after.linearUnit).vertices.map(\.z) : []
                                        var o: [String: JSONValue] = ["surface": .string(h.surfaceName(l)), "level": .string(l.rawValue), "is": .string(l.meaning),
                                                                      "depth_below_finish_surface": .rounded(l.depth(in: h.section) * small.perDrawingUnit, 3)]
                                        if let lo = z.min(), let hi = z.max() { o["elevations"] = [.rounded(lo), .rounded(hi)] }
                                        return .object(o)
                                    }),
                                    "note": h.section.hasBase ? .null : .string("This section has no base, so its finish grade is at its subgrade.")])
                }), "thickness_unit": .string(small.name)])
            },

            AgentTool(name: "save_sealant_tube", title: "Save a sealant tube size",
                      description: "Adds or changes a sealant tube size in the drawing: its name and how much joint one tube seals. Expansion joints (create_hardscape's expansion_joints) count their Sikaflex tubes with it, and hardscapes already using the tube are recounted. remove: true takes the size out of the list. list_catalog lists the tubes.",
                      inputSchema: Schema.object(["name": Schema.string("The tube size, such as \"10.1 oz cartridge\" or \"20 oz sausage\" (an existing name is changed)."),
                                                  "length_per_tube": Schema.number("How much joint one tube seals, in drawing units (feet per tube, or metres per tube)."),
                                                  "remove": Schema.bool("Take this size out of the drawing's list.")], required: ["name"]), readOnly: false) { a in
                let p = host.project
                guard let name = a["name"]?.string?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { throw AgentToolError("Give the tube size a name.") }
                let existing = p.sealantTubes.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                if a["remove"]?.bool == true {
                    guard let existing else { throw AgentToolError("There is no sealant tube called \"\(name)\". There are: " + p.sealantTubes.map(\.name).joined(separator: "; ") + ".") }
                    guard p.sealantTubes.count > 1 else { throw AgentToolError("The drawing needs at least one sealant tube size.") }
                    host.mutate("Agent: Remove Sealant Tube") { q in q.sealantTubes = q.sealantTubes.filter { $0.id != existing.id } }
                } else {
                    guard let coverage = a["length_per_tube"]?.double ?? a["feet_per_tube"]?.double ?? existing?.coverage, coverage > 0 else { throw AgentToolError("Give length_per_tube: how much joint one tube seals, more than zero.") }
                    host.mutate("Agent: Save Sealant Tube") { q in q.saveSealantTube(SealantTube(id: existing?.id ?? UUID(), name: existing?.name ?? name, coverage: coverage)) }
                }
                let after = host.project
                return AgentToolResult(json: ["sealant_tubes": .array(after.sealantTubes.map { ["name": .string($0.name), "length_per_tube": .rounded($0.coverage, 2)] }), "unit": .string(unitName(after.linearUnit))])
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
                                                  "corner_angle": Schema.number("A bend sharper than this, in degrees, is a corner where boards are cut."),
                                                  "reuse_forms": Schema.bool("Forms are stripped and set again on the next hardscape, in order, so only what an earlier pour cannot supply is bought."),
                                                  "board_costs": Schema.loose("Cost per foot or metre of board, by board name: {\"2x6\": 1.25}."),
                                                  "stake_cost": Schema.number("Cost of one stake."), "fastener_cost": Schema.number("Cost of one fastener."),
                                                  "curved_form_cost": Schema.number("Cost per foot or metre of the curved form.")], required: ["name"]),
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
                if let v = a["reuse_forms"]?.bool { t.reuseForms = v }
                if let costs = a["board_costs"]?.object {
                    for (board, cost) in costs {
                        let tidy = board.lowercased().replacingOccurrences(of: " ", with: "")
                        guard let b = t.boards.first(where: { $0.name.lowercased().replacingOccurrences(of: " ", with: "") == tidy }) else { throw AgentToolError("There is no board \"\(board)\" to price. The boards are: " + t.boards.map(\.name).joined(separator: ", ") + ".") }
                        t.boardCosts[b.name] = max(0, cost.double ?? 0)
                    }
                }
                if let v = a["stake_cost"]?.double { t.stakeCost = max(0, v) }
                if let v = a["fastener_cost"]?.double { t.fastenerCost = max(0, v) }
                if let v = a["curved_form_cost"]?.double { t.flexibleCost = max(0, v) }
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
                let curbs = slabs.reduce(0) { $0 + $1.edges.count }
                let unit = options.fileUnit(for: p.linearUnit)
                return AgentToolResult("Saved IFC4 at \(url.path): \(nets.reduce(0) { $0 + $1.runs.count }) pipe runs, \(nets.reduce(0) { $0 + $1.structures.count }) structures, \(slabs.count) hardscape\(slabs.count == 1 ? "" : "s") (\(courses) course\(courses == 1 ? "" : "s") as IfcSlab solids\(curbs > 0 ? ", \(curbs) curb\(curbs == 1 ? "" : "s") or edge\(curbs == 1 ? "" : "s")" : "")), \(options.position.rawValue.lowercased()), in \(unitName(unit)).")
            },
        ]
    }
}
