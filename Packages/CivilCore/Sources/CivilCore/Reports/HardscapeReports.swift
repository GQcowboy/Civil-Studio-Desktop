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
        var areaRows: [[String]] = [], courseRows: [[String]] = []
        struct Total { var volume = 0.0, area = 0.0, tons = 0.0, cost = 0.0, hasTons = false, hasCost = false }
        var totals: [String: Total] = [:], order: [String] = []
        var planArea = 0.0, notes: [String] = []
        for m in models {
            let h = m.hardscape
            planArea += m.planArea
            let slope = m.slopeRange.map { String(format: "%.2f%% to %.2f%%", $0.lowerBound, $0.upperBound) } ?? ""
            let z = m.elevationRange.map { "\(n($0.lowerBound)) to \(n($0.upperBound))" } ?? ""
            areaRows.append([h.name, h.section.name, n(m.planArea), n(m.surfaceArea), n(m.perimeter), thickness(h.section.totalThickness, u), z, slope,
                             (h.finishSurface ? "Finish" : "") + (h.finishSurface && h.subgradeSurface ? ", " : "") + (h.subgradeSurface ? "Subgrade" : "")])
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
        let materialRows = order.map { key -> [String] in
            let t = totals[key]!
            return [key, n(t.area), n(q.reported(t.volume)), t.hasTons ? n(t.tons) : "", t.hasCost ? n(t.cost) : ""]
        }
        var d = ReportDocument(title: "Hardscape Quantities", subtitle: models.count == 1 ? models[0].hardscape.name : "\(models.count) hardscapes", drawing: p.name)
        d.facts = [Fact("Hardscapes", "\(models.count)"), Fact("Plan area", "\(n(planArea)) \(lu)²" + (u.isMetric ? "" : "  (\(n(planArea / 9)) yd²)")),
                   Fact("Volume", "\(n(q.reported(models.reduce(0) { $0 + $1.totalVolume }))) \(vu)")]
        d.tables = [
            Table(heading: "Hardscapes", columns: ["Hardscape", "Section", "Plan area (\(lu)²)", "Surface area (\(lu)²)", "Perimeter (\(lu))", "Thickness", "Finish elevation (\(lu))", "Slope", "Surfaces"], rows: areaRows),
            Table(heading: "Courses", columns: ["Hardscape", "Course", "Material", "Spec", "Thickness", "Area (\(lu)²)", "Volume (\(vu))", "Weight (\(q.weightLabel))", "Cost"], rows: courseRows),
            Table(heading: "Materials", columns: ["Material", "Area (\(lu)²)", "Volume (\(vu))", "Weight (\(q.weightLabel))", "Cost"], rows: materialRows),
        ]
        d.notes = ["Thickness is measured straight down from the finish surface, so a course's volume is its plan area times its thickness."] + notes
        return d
    }

    /// Formwork for concrete hardscapes: what to buy, how to cut it, and the forms run by run.
    static func formwork(_ t: FormworkBuilder.Takeoff, subtitle: String, project p: Project) -> ReportDocument {
        let u = p.linearUnit, lu = u.abbreviation
        var buy: [[String]] = []
        for l in t.lumber {
            for s in l.plan.byStock { buy.append(["Form board \(l.board.name)", stockLength(s.length, u), "\(s.count)", n(s.length * Double(s.count))]) }
        }
        if t.flexiblePieces > 0 { buy.append([t.template.flexibleForm, stockLength(t.template.flexibleLength, u), "\(t.flexiblePieces)", n(t.template.flexibleLength * Double(t.flexiblePieces))]) }
        for s in t.stakes { buy.append([t.template.stake.name, stockLength(s.length, u), "\(s.count)", ""]) }
        if t.fasteners > 0 { buy.append(["Fasteners (\(t.template.fastenersPerStake) per stake)", "", "\(t.fasteners)", ""]) }
        var cuts: [[String]] = []
        for l in t.lumber {
            for b in l.plan.boards {
                cuts.append([l.board.name, "\(b.id)", stockLength(b.stock, u), b.cuts.map { n($0) }.joined(separator: " + "), n(b.leftover)])
            }
        }
        let runs = t.runs.map { r in
            [r.owner, "\(r.id)", r.kind.rawValue, n(r.length), thickness(r.thickness, u), r.boards.joined(separator: " over "), r.pieces.map { n($0) }.joined(separator: " + "), "\(r.stakes)", stockLength(r.stakeLength, u)]
        }
        var d = ReportDocument(title: "Formwork Report", subtitle: subtitle, drawing: p.name)
        d.facts = [
            Fact("Template", t.template.name),
            Fact("Form length", "\(n(t.formLength)) \(lu)"),
            Fact("Form contact area", "\(n(t.contactArea)) \(lu)²"),
            Fact("Lumber to buy", "\(n(t.lumberPurchased)) \(lu) for \(n(t.lumberNeeded)) \(lu) of form"),
            Fact("Lumber waste", "\(n(t.lumberWaste)) \(lu) (\(n(t.wastePercent, 1))%)"),
            Fact("Stakes", "\(t.stakeCount) at up to \(n(t.template.stakeSpacing)) \(lu)" + (t.template.stakeAtJoints ? ", and one at each board joint" : "")),
        ]
        if t.naivePurchase > t.lumberPurchased + 1e-6 { d.facts.append(Fact("Saved by the cut plan", "\(n(t.naivePurchase - t.lumberPurchased)) \(lu) against cutting each piece from its own board")) }
        if t.flexibleLength > 0 { d.facts.append(Fact("Curved form", "\(n(t.flexibleLength)) \(lu) of \(t.template.flexibleForm)")) }
        if t.sharedLength > 0 { d.facts.append(Fact("Shared edges", "\(n(t.sharedLength)) \(lu) between hardscapes, formed once")) }
        d.tables = [
            Table(heading: "Materials to buy", columns: ["Item", "Length", "Quantity", "Total (\(lu))"], rows: buy),
            Table(heading: "Cut list", columns: ["Board", "No.", "Stock length", "Pieces (\(lu))", "Left over (\(lu))"], rows: cuts),
            Table(heading: "Forms", columns: ["Hardscape", "Run", "Kind", "Length (\(lu))", "Slab edge", "Boards", "Pieces (\(lu))", "Stakes", "Stake length"], rows: runs),
        ]
        d.notes = ["Each straight form is made of full boards with the last cut to fit; the cut list takes the pieces from stock lengths so that as little as possible is left over. Lengths follow the slope of the edge; a run within half an inch (12 mm) of whole boards takes them uncut."] + t.warnings
        return d
    }
}
