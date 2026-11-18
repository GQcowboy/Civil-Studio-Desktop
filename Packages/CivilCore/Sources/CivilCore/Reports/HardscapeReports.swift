import Foundation

public extension ReportDocument {
    private static func n(_ v: Double, _ places: Int = 2) -> String { String(format: "%.\(places)f", v) }

    /// A thickness in the small unit people say it in: inches in foot drawings, millimetres in metric ones.
    static func thickness(_ t: Double, _ unit: LinearUnit) -> String {
        unit.isMetric ? String(format: "%.0f mm", t * 1000) : String(format: "%.2f in", t * 12).replacingOccurrences(of: ".00 in", with: " in")
    }

    /// A length of lumber or stake: feet and metres as they are, short ones in inches or millimetres.
    static func stockLength(_ l: Double, _ unit: LinearUnit) -> String {
        if unit.isMetric { return l < 1 ? String(format: "%.0f mm", l * 1000) : String(format: "%.2f m", l) }
        return l < 4 - 1e-9 ? String(format: "%g in", (l * 12 * 100).rounded() / 100) : String(format: "%g ft", (l * 1000).rounded() / 1000)
    }

    /// Hardscape quantities: each hardscape's area and perimeter, each course's volume, weight and cost, and
    /// the totals by material.
    static func hardscapes(_ models: [HardscapeBuilder.Model], project p: Project) -> ReportDocument {
        let u = p.linearUnit, q = p.quantities
        let lu = u.abbreviation, vu = q.reportedLabel
        var areaRows: [[String]] = [], courseRows: [[String]] = [], curbRows: [[String]] = [], jointRows: [[String]] = [], steelRows: [[String]] = []
        var curbVolume = 0.0, curbTons = 0.0, curbCost = 0.0, curbHasTons = false, curbHasCost = false
        struct Total { var volume = 0.0, area = 0.0, tons = 0.0, cost = 0.0, hasTons = false, hasCost = false }
        var totals: [String: Total] = [:], order: [String] = []
        var planArea = 0.0, notes: [String] = []
        // Expansion joints: a row for each hardscape, and what to buy over all of them, by size and by tube.
        var expansionRows: [[String]] = []
        var filler: [String: Double] = [:], caps: [String: Double] = [:], sealed: [UUID: (tube: SealantTube, length: Double)] = [:]
        var fillerOrder: [String] = [], capOrder: [String] = [], tubeOrder: [UUID] = []
        let stock = ExpansionJointSpec.stockLength(metric: u.isMetric)
        for m in models {
            let h = m.hardscape
            if let t = m.expansion {
                let e = t.spec
                expansionRows.append([h.name, e.size.name, n(e.spacing), e.direction.label, "\(t.joints)", n(t.length), "\(t.fillerPieces)",
                                      e.voidCap ? n(t.voidCapLength) : "", e.voidCap ? "\(t.voidCapPieces)" : "",
                                      e.sealant ? e.tube.name : "", e.sealant ? n(e.tube.coverage) : "", e.sealant ? "\(t.tubes)" : ""])
                if t.length > 0 {
                    if filler[e.size.name] == nil { fillerOrder.append(e.size.name) }
                    filler[e.size.name, default: 0] += t.length
                    if e.voidCap {
                        let width = e.size.widthLabel
                        if caps[width] == nil { capOrder.append(width) }
                        caps[width, default: 0] += t.length
                    }
                    if e.sealant {
                        if sealed[e.tube.id] == nil { tubeOrder.append(e.tube.id) }
                        sealed[e.tube.id] = (e.tube, (sealed[e.tube.id]?.length ?? 0) + t.length)
                    }
                }
            }
            planArea += m.planArea
            let slope = m.slopeRange.map { String(format: "%.2f%% to %.2f%%", $0.lowerBound, $0.upperBound) } ?? ""
            let z = m.elevationRange.map { "\(n($0.lowerBound)) to \(n($0.upperBound))" } ?? ""
            for c in m.curbs {
                let tons = c.tons(q), cost = c.cost(q)
                curbRows.append([h.name, c.section.name, c.section.kind.label, c.onPerimeter ? (c.section.kind == .thickenedEdge ? "Perimeter" : (c.inside ? "Perimeter, inside" : "Perimeter, beyond")) : "Superline", n(c.length), n(c.area, 3), n(q.reported(c.volume)), tons.map { n($0) } ?? "", cost.map { n($0) } ?? ""])
                curbVolume += c.volume
                if let tons { curbTons += tons; curbHasTons = true }
                if let cost { curbCost += cost; curbHasCost = true }
            }
            if let j = h.joints {
                jointRows.append([h.name, j.kind, n(j.spacing), thickness(h.section.concreteThickness * j.depthRatio, u), n(m.jointLength), j.isolation ? n(m.isolationLength) : "", j.isolation ? j.isolationMaterial : ""])
            }
            if let r = m.reinforcement {
                let amount: String
                switch r.kind {
                case .mesh: amount = "\(r.sheets) sheets for \(n(r.meshArea)) \(lu)²"
                case .rebar: amount = "\(r.bars) bars, \(n(r.barLength)) \(lu) with laps, \(r.stockBars) bars of \(stockLength(r.stockLength, u)), \(n(r.weight, 0)) \(u.isMetric ? "kg" : "lb")"
                case .fibre: amount = "\(n(r.weight, 1)) \(u.isMetric ? "kg" : "lb")"
                }
                steelRows.append([h.name, r.kind.label, r.summary, amount])
            }
            areaRows.append([h.name + (m.rings.count > 1 ? " (\(m.rings.count - 1) island\(m.rings.count == 2 ? "" : "s"))" : ""), h.section.name, n(m.planArea), n(m.surfaceArea), n(m.perimeter + m.islandPerimeter), thickness(h.section.totalThickness, u), z, slope,
                             h.listedLevels.map(\.label).joined(separator: ", ")])
            for l in m.layers {
                let tons = l.tons(q), cost = l.cost(q)
                courseRows.append([h.name, l.layer.name, l.layer.material.label, l.layer.spec, thickness(l.layer.thickness, u), n(m.planArea), n(q.reported(l.volume)),
                                   tons.map { n($0) } ?? "", cost.map { n($0) } ?? ""])
                let key = l.layer.label
                if totals[key] == nil { order.append(key) }
                var t = totals[key] ?? Total()
                t.volume += l.volume; t.area += m.planArea
                if let tons { t.tons += tons; t.hasTons = true }
                if let cost { t.cost += cost; t.hasCost = true }
                totals[key] = t
            }
            for w in m.warnings { notes.append("\(h.name): \(w)") }
        }
        var materialRows = order.map { key -> [String] in
            let t = totals[key]!
            return [key, n(t.area), n(q.reported(t.volume)), t.hasTons ? n(t.tons) : "", t.hasCost ? n(t.cost) : ""]
        }
        if curbVolume > 0 { materialRows.append(["Concrete in curbs and edges", "", n(q.reported(curbVolume)), curbHasTons ? n(curbTons) : "", curbHasCost ? n(curbCost) : ""]) }
        var d = ReportDocument(title: "Hardscape Quantities", subtitle: models.count == 1 ? models[0].hardscape.name : "\(models.count) hardscapes", drawing: p.name)
        d.facts = [Fact("Hardscapes", "\(models.count)"), Fact("Plan area", "\(n(planArea)) \(lu)²" + (u.isMetric ? "" : "  (\(n(planArea / 9)) yd²)")),
                   Fact("Volume", "\(n(q.reported(models.reduce(0) { $0 + $1.totalVolume } + curbVolume))) \(vu)" + (curbVolume > 0 ? " with curbs and edges" : ""))]
        d.tables = [
            Table(heading: "Hardscapes", columns: ["Hardscape", "Section", "Plan area (\(lu)²)", "Surface area (\(lu)²)", "Edge (\(lu))", "Thickness", "Finish elevation (\(lu))", "Slope", "Surfaces"], rows: areaRows),
            Table(heading: "Courses", columns: ["Hardscape", "Course", "Material", "Spec", "Thickness", "Area (\(lu)²)", "Volume (\(vu))", "Weight (\(q.weightLabel))", "Cost"], rows: courseRows),
            Table(heading: "Materials", columns: ["Material", "Area (\(lu)²)", "Volume (\(vu))", "Weight (\(q.weightLabel))", "Cost"], rows: materialRows),
        ]
        if !curbRows.isEmpty { d.tables.append(Table(heading: "Curbs and edges", columns: ["Hardscape", "Section", "Kind", "Along", "Length (\(lu))", "Section (\(lu)²)", "Volume (\(vu))", "Weight (\(q.weightLabel))", "Cost"], rows: curbRows)) }
        if !jointRows.isEmpty { d.tables.append(Table(heading: "Joints", columns: ["Hardscape", "Control joints", "Spacing (\(lu))", "Depth", "Length (\(lu))", "Isolation joint (\(lu))", "Isolation material"], rows: jointRows)) }
        if !expansionRows.isEmpty {
            d.tables.append(Table(heading: "Expansion joints",
                                  columns: ["Hardscape", "Size", "Spacing (\(lu))", "Direction", "Joints", "Length (\(lu))", "Filler (\(stockLength(stock, u)) lengths)", "Void cap (\(lu))", "Void cap (\(stockLength(stock, u)) lengths)", "Sikaflex tube", "\(lu) per tube", "Tubes"],
                                  rows: expansionRows))
            // Bought over the whole job: offcuts and part tubes carry from one hardscape to the next.
            var buy: [[String]] = []
            for size in fillerOrder { let l = filler[size]!; buy.append(["Expansion joint filler \(size)", stockLength(stock, u), "\(ExpansionTakeoff.pieces(l, stock: stock))", n(l)]) }
            for width in capOrder { let l = caps[width]!; buy.append(["Void cap, \(width)", stockLength(stock, u), "\(ExpansionTakeoff.pieces(l, stock: stock))", n(l)]) }
            for id in tubeOrder { let s = sealed[id]!; buy.append(["Sikaflex, \(s.tube.name)", "\(n(s.tube.coverage)) \(lu) per tube", "\(ExpansionTakeoff.tubes(s.length, coverage: s.tube.coverage))", n(s.length)]) }
            if !buy.isEmpty { d.tables.append(Table(heading: "Expansion joint materials", columns: ["Item", "Comes in", "Quantity", "Joint (\(lu))"], rows: buy)) }
        }
        if !steelRows.isEmpty { d.tables.append(Table(heading: "Reinforcement", columns: ["Hardscape", "Kind", "What", "Quantity"], rows: steelRows)) }
        d.notes = ["Thickness is measured straight down from the finish surface, so a course's volume is its plan area times its thickness."] + notes
        return d
    }

    /// Formwork for concrete hardscapes: what to buy, how to cut it, and the forms run by run.
    static func formwork(_ t: FormworkBuilder.Takeoff, subtitle: String, project p: Project) -> ReportDocument {
        let u = p.linearUnit, lu = u.abbreviation
        var buy: [[String]] = []
        let tt = t.template
        func money(_ v: Double) -> String { v > 0 ? n(v) : "" }
        for l in t.lumber {
            let rate = tt.boardCosts[l.board.name] ?? 0
            for s in l.plan.byStock { buy.append(["Form board \(l.board.name)", stockLength(s.length, u), "\(s.count)", n(s.length * Double(s.count)), money(rate * s.length * Double(s.count))]) }
        }
        if t.flexiblePieces > 0 { buy.append([tt.flexibleForm, stockLength(tt.flexibleLength, u), "\(t.flexiblePieces)", n(tt.flexibleLength * Double(t.flexiblePieces)), money(tt.flexibleCost * tt.flexibleLength * Double(t.flexiblePieces))]) }
        for s in t.stakes { buy.append([tt.stake.name, stockLength(s.length, u), "\(s.count)", "", money(tt.stakeCost * Double(s.count))]) }
        if t.fasteners > 0 { buy.append(["Fasteners (\(tt.fastenersPerStake) per stake)", "", "\(t.fasteners)", "", money(tt.fastenerCost * Double(t.fasteners))]) }
        var cuts: [[String]] = []
        for l in t.lumber {
            for b in l.plan.boards {
                cuts.append([l.board.name, "\(b.id)", stockLength(b.stock, u), b.cuts.map { n($0) }.joined(separator: " + "), n(b.leftover)])
            }
        }
        let runs = t.runs.map { r in
            [r.owner, "\(r.pour + 1)", "\(r.id)", r.kind.rawValue, n(r.length), thickness(r.thickness, u), r.boards.joined(separator: " over "), r.pieces.map { n($0) }.joined(separator: " + "), "\(r.stakes)", stockLength(r.stakeLength, u)]
        }
        var d = ReportDocument(title: "Formwork Report", subtitle: subtitle, drawing: p.name)
        d.facts = [
            Fact("Template", t.template.name),
            Fact("Form length", "\(n(t.formLength)) \(lu)"),
            Fact("Form contact area", "\(n(t.contactArea)) \(lu)²"),
            Fact("Lumber to buy", "\(n(t.lumberPurchased)) \(lu) for \(n(t.lumberSet)) \(lu) of boards set"),
            Fact("Lumber waste", "\(n(t.lumberWaste)) \(lu) (\(n(t.wastePercent, 1))%)"),
            Fact("Stakes", "\(t.stakeCount) at up to \(n(t.template.stakeSpacing)) \(lu)" + (t.template.stakeAtJoints ? ", and one at each board joint" : "")),
        ]
        if t.pours > 1 {
            d.facts.insert(Fact("Pours", "\(t.pours), in the order listed" + (tt.reuseForms ? "; forms are stripped and reused" : "; forms are not reused")), at: 1)
            if tt.reuseForms { d.facts.append(Fact("Reused from earlier pours", "\(n(t.lumberReused)) \(lu) of boards, and stakes (\(t.stakesSet) driven in all)")) }
        }
        if let cost = t.cost { d.facts.append(Fact("Cost", n(cost))) }
        if t.naivePurchase > t.lumberPurchased + 1e-6 { d.facts.append(Fact("Saved by the cut plan", "\(n(t.naivePurchase - t.lumberPurchased)) \(lu) against cutting each piece from its own board")) }
        if t.flexibleLength > 0 { d.facts.append(Fact("Curved form", "\(n(t.flexibleLength)) \(lu) of \(t.template.flexibleForm)")) }
        if t.sharedLength > 0 { d.facts.append(Fact("Shared edges", "\(n(t.sharedLength)) \(lu) where two edges run together, formed once")) }
        d.tables = [
            Table(heading: "Materials to buy", columns: ["Item", "Length", "Quantity", "Total (\(lu))", "Cost"], rows: buy),
            Table(heading: "Cut list", columns: ["Board", "No.", "Stock length", "Pieces (\(lu))", "Left over (\(lu))"], rows: cuts),
            Table(heading: "Forms", columns: ["Edge", "Pour", "Run", "Kind", "Length (\(lu))", "Form height", "Boards", "Pieces (\(lu))", "Stakes", "Stake length"], rows: runs),
        ]
        d.notes = ["Each straight form is made of full boards with the last cut to fit; the cut list takes the pieces from stock lengths so that as little as possible is left over. Lengths follow the slope of the edge; a run within half an inch (12 mm) of whole boards takes them uncut."] + t.warnings
        return d
    }
}
