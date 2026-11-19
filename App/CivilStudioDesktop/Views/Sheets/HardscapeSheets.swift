import SwiftUI
import AppKit
import CivilCore

// Sitework dialogs: the Hardscape builder (perimeter, grade breaks, pavement section, surfaces), the
// Hardscape Quantities report and the Formwork report with its template.

/// A report shown as it will print: its facts, then each table, then its notes.
struct ReportView: View {
    let report: ReportDocument

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(Array(report.facts.enumerated()), id: \.offset) { _, f in
                        GridRow { Text(f.label).foregroundStyle(.secondary); Text(f.value).monospacedDigit().textSelection(.enabled) }
                    }
                }
                ForEach(Array(report.tables.enumerated()), id: \.offset) { _, t in
                    VStack(alignment: .leading, spacing: 4) {
                        if let h = t.heading { Text(h).font(.subheadline).fontWeight(.semibold) }
                        if t.rows.isEmpty { Text("Nothing to list.").font(.caption).foregroundStyle(.secondary) } else {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 3) {
                                GridRow { ForEach(Array(t.columns.enumerated()), id: \.offset) { _, c in Text(c).font(.caption).foregroundStyle(.secondary) } }
                                Divider().gridCellUnsizedAxes(.horizontal)
                                ForEach(Array(t.rows.enumerated()), id: \.offset) { _, row in
                                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, cell in Text(cell).font(.system(size: 11)).monospacedDigit().textSelection(.enabled) } }
                                }
                            }
                        }
                    }
                }
                ForEach(report.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
    }
}

/// A number typed in a small unit (inches, millimetres) for a value kept in drawing units.
private struct ScaledField: View {
    @Binding var value: Double
    var factor: Double
    var width: CGFloat = 58
    var places = 3

    var body: some View {
        TextField("", value: Binding(get: { (value * factor * 10_000).rounded() / 10_000 }, set: { value = max($0, 0) / factor }), format: .number.precision(.fractionLength(0...places)))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width)
    }
}

/// What a dialog shows, in a scroll view once it is taller than the screen has room for, so that nothing
/// at its top or bottom is pushed out of reach.
private struct ScrollWhenTall<Content: View>: View {
    var tall: Bool
    var height: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if tall { ScrollView(.vertical) { content.padding(.trailing, 14) }.frame(height: height) } else { content }
    }
}

/// The height a dialog can take on the screen it opens on.
private var dialogRoom: CGFloat { max(480, (NSScreen.main?.visibleFrame.height ?? 800) - 70) }

private struct OptionalNumberField: View {
    @Binding var value: Double?
    var width: CGFloat = 58

    var body: some View {
        TextField("", value: Binding(get: { value ?? 0 }, set: { value = $0 > 0 ? $0 : nil }), format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width)
    }
}

/// The drawing's sealant tube sizes and how much joint a tube of each seals: add, change or remove them.
private struct SealantTubesEditor: View {
    @State var tubes: [SealantTube]
    let unit: String
    let done: ([SealantTube]) -> Void
    @Environment(\.closeDialog) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sikaflex tube sizes").font(.headline)
            Text("How much joint one tube seals depends on the joint's width and how deep the sealant is. Set it for each size here; every hardscape that uses the size is counted again.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow { Text("Tube size"); Text("\(unit) per tube"); Text("") }.font(.caption).foregroundStyle(.secondary)
                ForEach($tubes) { $t in
                    GridRow {
                        TextField("", text: $t.name).textFieldStyle(.roundedBorder).frame(width: 180)
                        ScaledField(value: $t.coverage, factor: 1, width: 64, places: 1)
                        Button { tubes.removeAll { $0.id == t.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).disabled(tubes.count <= 1).help("Remove this size")
                    }
                }
            }
            HStack {
                Button("Add Size") { tubes.append(SealantTube(name: "New tube", coverage: tubes.last?.coverage ?? 10)) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") { done(tubes.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(tubes.contains { $0.coverage <= 0 })
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

// MARK: - Hardscape

/// Sitework ▸ Hardscape: a paved area from a closed superline and the grade breaks inside it, with what
/// it is made of from the finish surface down.
struct HardscapeSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let draft: HardscapeDraft
    @Environment(\.closeDialog) private var dismiss
    @State private var hardscapeID = UUID()
    @State private var name = ""
    @State private var perimeter: SuperlineRef?
    @State private var breaks: Set<SuperlineRef> = []
    @State private var section = PavementSection(name: "", layers: [])
    @State private var finish = true
    @State private var subgrade = false
    @State private var finishGrade = false
    @State private var notes = ""
    @State private var loaded = false
    @State private var islands: Set<SuperlineRef> = []
    @State private var jointsOn = false
    @State private var joints = JointSpec(spacing: 10)
    @State private var expansionOn = false
    @State private var expansion = ExpansionJointSpec.suggested(thickness: 4.0 / 12, metric: false)
    @State private var editingTubes = false
    /// The hardscape as it was when the dialog loaded it, to tell at Save whether the drawing changed it since.
    @State private var opened: Hardscape?
    @State private var conflict = false
    @State private var reinforcementKind: Reinforcement.Kind?
    @State private var reinforcement = Reinforcement.stock(.mesh, metric: false)
    @State private var edges: [HardscapeEdge] = []

    private var p: Project { document.project }
    private var metric: Bool { p.linearUnit.isMetric }
    /// Inches per foot, or millimetres per metre: thicknesses are typed in the small unit.
    private var small: Double { metric ? 1000 : 12 }
    private var smallLabel: String { metric ? "mm" : "in" }
    private var isEditing: Bool { p.hardscape(id: hardscapeID) != nil }

    private var hardscape: Hardscape? {
        guard let perimeter else { return nil }
        let all = commands.superlines().map(\.ref)
        var steel: Reinforcement?
        if let kind = reinforcementKind { steel = reinforcement; steel?.kind = kind }
        var h = Hardscape(id: hardscapeID, name: name.trimmingCharacters(in: .whitespaces), perimeter: perimeter, gradeBreaks: all.filter { breaks.contains($0) && !islands.contains($0) },
                          section: section, finishSurface: finish, subgradeSurface: subgrade, notes: notes,
                          islands: all.filter { islands.contains($0) }, joints: jointsOn ? joints : nil, reinforcement: steel, edges: edges, finishGradeSurface: finishGrade)
        h.expansionJoints = expansionOn ? expansion : nil
        return h
    }
    private var model: HardscapeBuilder.Model? { hardscape.map { HardscapeBuilder.build($0, project: p) } }

    var body: some View {
        let lines = commands.superlines()
        let m = model
        let q = p.quantities
        VStack(alignment: .leading, spacing: 10) {
            Text(isEditing ? "Hardscape" : "Create Hardscape").font(.title3).fontWeight(.semibold)
            // Courses, curbs and warnings each add a row: past what the screen holds, the settings scroll.
            let rows = CGFloat(section.layers.count) * 28 + CGFloat(max(edges.count, 1)) * 26 + CGFloat(m?.warnings.count ?? 0) * 30 + (expansionOn ? 74 : 28)
            ScrollWhenTall(tall: 540 + rows > dialogRoom, height: dialogRoom - 110) {
            HStack(alignment: .top, spacing: 18) {
                // What it is drawn from.
                VStack(alignment: .leading, spacing: 8) {
                    Form {
                        TextField("Name", text: $name)
                        Picker("Perimeter", selection: $perimeter) {
                            Text("Choose a superline").tag(SuperlineRef?.none)
                            ForEach(lines, id: \.ref) { l in Text(l.line.name + (l.line.closed ? "" : " (open)")).tag(SuperlineRef?.some(l.ref)) }
                        }
                    }.formStyle(.columns)
                    Text("Grade breaks").font(.subheadline).fontWeight(.semibold)
                    let candidates = breakCandidates(lines)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if candidates.isEmpty { Text("No other superlines cross this perimeter.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(candidates, id: \.ref) { l in
                                Toggle(isOn: Binding(get: { breaks.contains(l.ref) && !islands.contains(l.ref) }, set: { on in if on { breaks.insert(l.ref); islands.remove(l.ref) } else { breaks.remove(l.ref) } })) {
                                    Text(l.line.name) + Text(String(format: "  %.1f %@", l.line.length, p.linearUnit.abbreviation)).foregroundColor(.secondary).font(.caption)
                                }.toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    .frame(height: 80)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    Text("Islands").font(.subheadline).fontWeight(.semibold)
                    let rings = candidates.filter { $0.line.closed }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if rings.isEmpty { Text("No closed superlines inside this perimeter.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(rings, id: \.ref) { l in
                                Toggle(isOn: Binding(get: { islands.contains(l.ref) }, set: { on in if on { islands.insert(l.ref); breaks.remove(l.ref) } else { islands.remove(l.ref) } })) {
                                    Text(l.line.name) + Text(String(format: "  %.1f %@²", PolygonGeometry.area(l.line.points.map(\.plan)), p.linearUnit.abbreviation)).foregroundColor(.secondary).font(.caption)
                                }.toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    .frame(height: 58)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    Text("The perimeter is the edge of the pavement at the finish surface. Grade breaks are superlines inside it (a ridge, a valley, a crown): the finish surface folds along them. Islands are closed superlines left out of the pavement (a planter, a tree well). Everything follows the superlines when they are edited.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("Surfaces").font(.subheadline).fontWeight(.semibold)
                    Toggle("Finish Surface (top of the hardscape)", isOn: $finish).toggleStyle(.checkbox)
                    Toggle("Finish Grade (top of the base, under the hardscape)", isOn: $finishGrade).toggleStyle(.checkbox)
                    Toggle("Subgrade (bottom of the base)", isOn: $subgrade).toggleStyle(.checkbox)
                    Text("Listed with the drawing's surfaces, for contours, profiles and volumes against the existing ground.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 320)

                // What it is made of.
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Pavement section").font(.subheadline).fontWeight(.semibold)
                        Spacer()
                        Menu("Sections") {
                            ForEach(p.pavementSections) { s in Button(s.name) { section = fresh(s) } }
                            Divider()
                            ForEach([PavingMaterial.concrete, .asphalt, .pavers, .aggregate], id: \.self) { mat in
                                Button("\(mat.label) only") { section = PavementSection.single(mat, thickness: section.surface?.thickness ?? (metric ? 0.1 : 4.0 / 12), metric: metric) }
                            }
                        }.fixedSize()
                        Button("Save Section") { commands.savePavementSection(section) }.disabled(section.name.trimmingCharacters(in: .whitespaces).isEmpty || section.layers.isEmpty)
                            .help("Keeps this section in the drawing's list under its name")
                    }
                    TextField("Section name", text: $section.name).textFieldStyle(.roundedBorder)
                    Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                        GridRow {
                            Text("Course"); Text("Material"); Text("Spec"); Text("Thick (\(smallLabel))"); Text(q.densityLabel); Text("Cost / \(q.volumeLabel)"); Text("")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach($section.layers) { $layer in
                            GridRow {
                                TextField("", text: $layer.name).textFieldStyle(.roundedBorder).frame(width: 76)
                                Picker("", selection: Binding(get: { layer.material }, set: { new in
                                    // The stock weight follows the material unless the weight was typed.
                                    if layer.unitWeight == nil || layer.unitWeight == layer.material.stockUnitWeight(metric: metric) { layer.unitWeight = new.stockUnitWeight(metric: metric) }
                                    layer.material = new
                                })) { ForEach(PavingMaterial.allCases) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 150)
                                TextField("", text: $layer.spec).textFieldStyle(.roundedBorder).frame(width: 92)
                                ScaledField(value: $layer.thickness, factor: small)
                                OptionalNumberField(value: $layer.unitWeight)
                                OptionalNumberField(value: $layer.unitCost, width: 66)
                                Button { section.layers.removeAll { $0.id == layer.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).disabled(section.layers.count <= 1)
                                    .help("Remove this course")
                            }
                        }
                    }
                    HStack {
                        Button("Add Course Below") {
                            section.layers.append(PavementLayer(name: section.layers.count == 1 ? "Base" : "Subbase", material: .aggregate, spec: "ABC", thickness: metric ? 0.15 : 0.5, unitWeight: PavingMaterial.aggregate.stockUnitWeight(metric: metric)))
                        }
                        Spacer()
                        Text("Total " + ReportDocument.thickness(section.totalThickness, p.linearUnit)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    PavementSectionPreview(section: section, unit: p.linearUnit)
                        .frame(height: 104)
                        .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    details(lines)
                    if let m, m.isValid {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "Plan area %.1f %@²   perimeter %.1f %@", m.planArea, p.linearUnit.abbreviation, m.perimeter, p.linearUnit.abbreviation) + (m.slopeRange.map { String(format: "   slope %.2f%% to %.2f%%", $0.lowerBound, $0.upperBound) } ?? "")
                                 + (m.rings.count > 1 ? "   \(m.rings.count - 1) island\(m.rings.count == 2 ? "" : "s")" : ""))
                            Text(m.layers.map { String(format: "%@ %.2f %@", $0.layer.name, q.reported($0.volume), q.reportedLabel) }.joined(separator: "   ")
                                 + (m.curbs.isEmpty ? "" : String(format: "   curbs and edges %.2f %@", q.reported(m.curbs.reduce(0) { $0 + $1.volume }), q.reportedLabel)))
                            if jointsOn || m.reinforcement != nil {
                                Text((jointsOn ? String(format: "Control joints %.1f %@", m.jointLength, p.linearUnit.abbreviation) + (joints.isolation ? String(format: ", isolation joint %.1f %@", m.isolationLength, p.linearUnit.abbreviation) : "") : "")
                                     + (jointsOn && m.reinforcement != nil ? "   " : "") + (m.reinforcement.map { steelText($0) } ?? ""))
                            }
                        }.font(.system(size: 11)).monospacedDigit()
                    }
                    if let m, let t = m.expansion {
                        Text(expansionText(t)).font(.system(size: 11)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(m?.warnings ?? [], id: \.self) { Text($0).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    if perimeter == nil { Text("Choose the perimeter superline.").font(.caption).foregroundStyle(.orange) }
                }
                .frame(width: 560)
            }
            }
            HStack {
                if isEditing { Button("Delete", role: .destructive) { commands.deleteHardscape(hardscapeID); dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save" : "Create Hardscape") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!(m?.isValid ?? false) || name.trimmingCharacters(in: .whitespaces).isEmpty || section.totalThickness <= 0)
            }
        }
        .padding(18)
        .frame(width: 954)
        .onAppear(perform: load)
        .changedUnderneath($conflict, what: "This hardscape", overwrite: { save(overwriting: true) }, reload: { loaded = false; load() })
    }

    /// "Expansion joints 2, 100.0 ft: 10 lengths of filler, 10 of void cap, 9 tubes of Sikaflex".
    private func expansionText(_ t: ExpansionTakeoff) -> String {
        let u = p.linearUnit
        var parts = ["\(t.fillerPieces) \(ReportDocument.stockLength(t.stockLength, u)) length\(t.fillerPieces == 1 ? "" : "s") of \(t.spec.size.name) filler"]
        if t.spec.voidCap { parts.append("\(t.voidCapPieces) of void cap") }
        if t.spec.sealant { parts.append("\(t.tubes) tube\(t.tubes == 1 ? "" : "s") of Sikaflex (\(t.spec.tube.name))") }
        return String(format: "Expansion joints %d, %.1f %@: ", t.joints, t.length, u.abbreviation) + parts.joined(separator: ", ")
    }

    private func steelText(_ r: ReinforcementTakeoff) -> String {
        let u = p.linearUnit.abbreviation, w = metric ? "kg" : "lb"
        switch r.kind {
        case .mesh: return "\(r.summary): \(r.sheets) sheets"
        case .rebar: return String(format: "%@: %d bars, %.0f %@, %d stock bars, %.0f %@", r.summary, r.bars, r.barLength, u, r.stockBars, r.weight, w)
        case .fibre: return String(format: "%@: %.1f %@", r.summary, r.weight, w)
        }
    }

    /// The filler sizes to pick from, with the one in use when it is not one of the stock sizes.
    private var jointSizes: [ExpansionJointSize] {
        let stock = ExpansionJointSize.stock(metric: metric)
        return stock.contains { $0.name == expansion.size.name } ? stock : [expansion.size] + stock
    }
    /// The drawing's tube sizes, with the one in use when the drawing no longer lists it.
    private var tubeChoices: [SealantTube] {
        let list = p.sealantTubes
        return list.contains { $0.id == expansion.tube.id } ? list : [expansion.tube] + list
    }

    /// Joints, reinforcement, and curbs and thickened edges.
    @ViewBuilder private func details(_ lines: [(ref: SuperlineRef, line: FeatureLine, site: String)]) -> some View {
        let u = p.linearUnit.abbreviation
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("Control joints every", isOn: $jointsOn).toggleStyle(.checkbox)
                ScaledField(value: $joints.spacing, factor: 1, width: 50).disabled(!jointsOn)
                Text(u)
                Picker("", selection: $joints.kind) { Text("Sawcut").tag("Sawcut"); Text("Tooled").tag("Tooled") }.labelsHidden().frame(width: 92).disabled(!jointsOn)
                Toggle("Isolation joint at the edge", isOn: $joints.isolation).toggleStyle(.checkbox).disabled(!jointsOn)
            }
            // Expansion joints: the filler's size, how far apart and which way; a void cap and Sikaflex by the tube.
            HStack(spacing: 6) {
                Toggle("Expansion joints every", isOn: $expansionOn).toggleStyle(.checkbox)
                ScaledField(value: $expansion.spacing, factor: 1, width: 50).disabled(!expansionOn)
                Text(u)
                Picker("", selection: $expansion.direction) { ForEach(ExpansionJointSpec.Direction.allCases) { Text($0.label).tag($0) } }
                    .labelsHidden().frame(width: 116).disabled(!expansionOn)
                    .help("Across: joints across the slab, spaced along its length. Lengthwise: joints running the length of the slab, spaced across its width. Both ways: a grid")
                Text("Size")
                Picker("", selection: Binding(get: { expansion.size.name }, set: { n in if let s = jointSizes.first(where: { $0.name == n }) { expansion.size = s } })) {
                    ForEach(jointSizes) { Text($0.name).tag($0.name) }
                }.labelsHidden().frame(width: 128).disabled(!expansionOn).help("The joint's width and how deep the filler goes")
            }
            if expansionOn {
                HStack(spacing: 6) {
                    Toggle("Void cap", isOn: $expansion.voidCap).toggleStyle(.checkbox).help("A cap over the filler that is pulled after the pour, leaving room for the sealant")
                    Toggle("Sikaflex", isOn: $expansion.sealant).toggleStyle(.checkbox).help("Sealant in the joint, counted in tubes")
                    Picker("", selection: Binding(get: { expansion.tube.id }, set: { id in if let t = tubeChoices.first(where: { $0.id == id }) { expansion.tube = t } })) {
                        ForEach(tubeChoices) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 150).disabled(!expansion.sealant)
                    ScaledField(value: $expansion.tube.coverage, factor: 1, width: 46, places: 1).disabled(!expansion.sealant)
                        .help("How much joint one tube of this size seals. Kept for the tube size in this drawing when the hardscape is saved")
                    Text("\(u) per tube").foregroundStyle(expansion.sealant ? .primary : .secondary)
                    Button("Tube Sizes…") { editingTubes = true }.controlSize(.small)
                        .popover(isPresented: $editingTubes, arrowEdge: .bottom) {
                            SealantTubesEditor(tubes: p.sealantTubes, unit: u) { list in
                                commands.setSealantTubes(list)
                                expansion.tube = list.first { $0.id == expansion.tube.id } ?? list.first ?? expansion.tube
                            }
                        }
                }.padding(.leading, 20)
            }
            HStack(spacing: 6) {
                Text("Reinforcement")
                Picker("", selection: $reinforcementKind) {
                    Text("None").tag(Reinforcement.Kind?.none)
                    ForEach(Reinforcement.Kind.allCases) { Text($0.label).tag(Reinforcement.Kind?.some($0)) }
                }.labelsHidden().frame(width: 150)
                switch reinforcementKind {
                case .mesh?:
                    TextField("", text: $reinforcement.mesh).textFieldStyle(.roundedBorder).frame(width: 150)
                case .rebar?:
                    Picker("", selection: $reinforcement.bar) { ForEach(RebarSize.table(metric: metric), id: \.name) { Text($0.name).tag($0.name) } }.labelsHidden().frame(width: 70)
                    Text("at"); ScaledField(value: $reinforcement.barSpacing, factor: small, width: 46); Text("\(smallLabel) each way")
                    Stepper("\(reinforcement.layers) mat\(reinforcement.layers == 1 ? "" : "s")", value: $reinforcement.layers, in: 1...2).fixedSize()
                case .fibre?:
                    ScaledField(value: $reinforcement.fibreDosage, factor: 1, width: 50); Text(metric ? "kg per m³" : "lb per yd³")
                case nil: EmptyView()
                }
            }
            HStack {
                Text("Curbs and edges").font(.subheadline).fontWeight(.semibold)
                Spacer()
                Menu("Add") {
                    ForEach(p.curbSections) { c in Button(c.name) { var copy = c; copy.id = UUID(); edges.append(HardscapeEdge(section: copy)) } }
                }.fixedSize()
            }
            ForEach($edges) { $edge in
                HStack(spacing: 5) {
                    Text(edge.section.kind.label).frame(width: 96, alignment: .leading)
                    Picker("", selection: $edge.line) {
                        Text("Whole perimeter").tag(SuperlineRef?.none)
                        ForEach(lines.filter { $0.ref != perimeter }, id: \.ref) { l in Text(l.line.name).tag(SuperlineRef?.some(l.ref)) }
                    }.labelsHidden().frame(width: 132)
                    Text("W"); ScaledField(value: $edge.section.width, factor: small, width: 40)
                    if edge.section.kind != .band, edge.section.kind != .thickenedEdge { Text("H"); ScaledField(value: $edge.section.height, factor: small, width: 40) }
                    Text("D"); ScaledField(value: $edge.section.depth, factor: small, width: 40)
                    if edge.section.kind == .curbAndGutter { Text("Pan"); ScaledField(value: $edge.section.gutterWidth, factor: small, width: 40) }
                    Text(smallLabel).foregroundStyle(.secondary)
                    if edge.section.kind == .thickenedEdge {
                        Text("Taper")
                        ScaledField(value: Binding(get: { edge.section.taper ?? 0 }, set: { edge.section.taper = $0 > 0 ? $0 : nil }), factor: 1, width: 34, places: 2)
                            .help("How far the inside face leans back for each unit it rises to the slab: 0 is plumb, so the edge is exactly W wide; 1 is a haunch at one to one, which adds to W at the slab's underside")
                        Text(": 1").foregroundStyle(.secondary)
                    }
                    if edge.line != nil { Toggle("Left", isOn: $edge.flip).toggleStyle(.checkbox).help("Stand the curb on the left of the superline's direction instead of the right") }
                    else if edge.section.kind != .thickenedEdge { Toggle("Beyond", isOn: $edge.flip).toggleStyle(.checkbox).help("A curb round the perimeter stands inside it, its back on the perimeter, so the perimeter is the border of the work. Ticked, it stands beyond the perimeter instead") }
                    Spacer(minLength: 0)
                    Button { edges.removeAll { $0.id == edge.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
                }.font(.system(size: 12))
            }
            if edges.isEmpty { Text("None. Round the perimeter a curb stands inside it, its back on the perimeter; a thickened edge hangs under the slab inside it, W wide and D deep from the finish surface.").font(.caption).foregroundStyle(.secondary) }
        }
        .onChange(of: jointsOn) { _, on in
            if on, joints.spacing <= 0 || !isEditing { joints.spacing = JointSpec.suggested(thickness: max(section.concreteThickness, section.surface?.thickness ?? 0), metric: metric).spacing }
        }
    }

    /// Superlines that could be grade breaks: those that reach into the perimeter's extents, and any
    /// already chosen.
    private func breakCandidates(_ lines: [(ref: SuperlineRef, line: FeatureLine, site: String)]) -> [(ref: SuperlineRef, line: FeatureLine, site: String)] {
        let box = lines.first { $0.ref == perimeter }?.line.bounds
        return lines.filter { l in
            guard l.ref != perimeter else { return false }
            if breaks.contains(l.ref) || islands.contains(l.ref) { return true }
            guard let box, let b = l.line.bounds else { return perimeter == nil }
            return b.minX <= box.maxX && b.maxX >= box.minX && b.minY <= box.maxY && b.maxY >= box.minY
        }
    }

    /// A copy of a library section with ids of its own, so editing it does not touch the library's.
    private func fresh(_ s: PavementSection) -> PavementSection {
        PavementSection(name: s.name, layers: s.layers.map { var l = $0; l.id = UUID(); return l })
    }

    private func save(overwriting: Bool = false) {
        if !overwriting, let o = opened, p.hardscape(id: o.id) != o { conflict = true; return }
        if let h = hardscape { commands.saveHardscape(h) }
        dismiss()
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = draft.id ?? opened?.id, let h = p.hardscape(id: id) {
            opened = h
            hardscapeID = h.id; name = h.name; perimeter = h.perimeter; breaks = Set(h.gradeBreaks); section = h.section
            finish = h.finishSurface; subgrade = h.subgradeSurface; finishGrade = h.finishGradeSurface; notes = h.notes
            islands = Set(h.islands); edges = h.edges
            jointsOn = h.joints != nil
            expansionOn = h.expansionJoints != nil
            expansion = h.expansionJoints ?? ExpansionJointSpec.suggested(thickness: max(h.section.concreteThickness, h.section.surface?.thickness ?? 0), metric: metric, tubes: p.sealantTubes)
            joints = h.joints ?? JointSpec.suggested(thickness: max(h.section.concreteThickness, h.section.surface?.thickness ?? 0), metric: metric)
            reinforcementKind = h.reinforcement?.kind
            reinforcement = h.reinforcement ?? .stock(.mesh, metric: metric)
        } else {
            joints = JointSpec.suggested(thickness: metric ? 0.1 : 4.0 / 12, metric: metric)
            reinforcement = .stock(.mesh, metric: metric)
            name = commands.nextHardscapeName()
            perimeter = draft.perimeter
            breaks = Set(draft.gradeBreaks)
            // Start from the section last used in this drawing, else the first stock one.
            section = fresh(p.hardscapes.last?.section ?? p.pavementSections.first ?? PavementSection.single(.concrete, thickness: metric ? 0.1 : 4.0 / 12, metric: metric))
        }
    }
}

/// The pavement section drawn as a stack, top down, each course to scale with its material and thickness.
struct PavementSectionPreview: View {
    let section: PavementSection
    let unit: LinearUnit
    /// The levels to mark in colour (the others are named in grey).
    var marked: Set<HardscapeLevel> = Set(HardscapeLevel.allCases)

    var body: some View {
        Canvas { ctx, size in
            let total = max(section.totalThickness, 1e-9)
            let top: CGFloat = 12, bottom: CGFloat = 12, left: CGFloat = 96, width = max(60, size.width * 0.30)
            let room = size.height - top - bottom
            // Thin courses get enough height to read; the rest share what is left in proportion.
            let floor: CGFloat = 13
            let raw = section.layers.map { CGFloat(max($0.thickness, 0) / total) * room }
            let short = raw.filter { $0 < floor }.count, long = raw.filter { $0 >= floor }.reduce(0, +)
            let scale = long > 0 ? max(0.2, (room - CGFloat(short) * floor) / long) : 1
            var y = top
            // Where the hardscape ends and the base begins: the first course that is base or bedding.
            var paving = 0
            for (i, l) in section.layers.enumerated() { if i == 0 || !l.material.isGranular { paving = i + 1 } else { break } }
            var gradeY = top
            for (i, l) in section.layers.enumerated() {
                let h = raw[i] < floor ? floor : raw[i] * scale
                let rect = CGRect(x: left, y: y, width: width, height: h)
                let color = Color(nsColor: AppCommands.pavingColor(l.material))
                ctx.fill(Path(rect), with: .color(color))
                ctx.stroke(Path(rect), with: .color(.primary.opacity(0.55)), lineWidth: 0.8)
                let text = "\(l.name): \(l.label), \(ReportDocument.thickness(l.thickness, unit))"
                ctx.draw(Text(text).font(.system(size: 10)).foregroundStyle(.primary), at: CGPoint(x: left + width + 12, y: y + h / 2), anchor: .leading)
                y += h
                if i + 1 == paving { gradeY = y }
            }
            // Finish surface on top, finish grade under the hardscape, subgrade under the base.
            func level(_ l: HardscapeLevel, _ label: String, at ly: CGFloat, _ color: Color, nudge: CGFloat = 0) {
                let on = marked.contains(l)
                var line = Path(); line.move(to: CGPoint(x: left - 8, y: ly)); line.addLine(to: CGPoint(x: left + width + 6, y: ly))
                ctx.stroke(line, with: .color(on ? color : .secondary.opacity(0.5)), style: StrokeStyle(lineWidth: on ? 1.8 : 1, dash: l == .finishSurface ? [] : [4, 3]))
                ctx.draw(Text(label).font(.system(size: 9, weight: on ? .semibold : .regular)).foregroundStyle(on ? color : .secondary), at: CGPoint(x: left - 12, y: ly + nudge), anchor: .trailing)
            }
            level(.finishSurface, "Finish Surface", at: top, .green, nudge: 2)
            if section.hasBase {
                level(.finishGrade, "Finish Grade", at: gradeY, .orange)
                level(.subgrade, "Subgrade", at: y, .brown, nudge: -2)
            } else {
                // No base: the hardscape sits on the subgrade, so the two are one level.
                let both = marked.contains(.finishGrade) || marked.contains(.subgrade)
                var line = Path(); line.move(to: CGPoint(x: left - 8, y: y)); line.addLine(to: CGPoint(x: left + width + 6, y: y))
                ctx.stroke(line, with: .color(both ? .orange : .secondary.opacity(0.5)), style: StrokeStyle(lineWidth: both ? 1.8 : 1, dash: [4, 3]))
                ctx.draw(Text("Finish Grade,\nSubgrade").font(.system(size: 9, weight: both ? .semibold : .regular)).foregroundStyle(both ? Color.orange : .secondary), at: CGPoint(x: left - 12, y: y - 8), anchor: .trailing)
            }
        }
    }
}

// MARK: - Surface from Hardscape

/// Sitework ▸ Surface from Hardscape: the levels of the hardscapes ticked, listed as surfaces. The finish
/// surface is the top of the hardscape, finish grade the top of the base under it, subgrade the bottom of
/// the base; any of them, or all.
struct HardscapeSurfacesSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var levels: Set<HardscapeLevel> = []
    /// Off: a level left unticked is left as it is. On: it stops being a surface.
    @State private var removeOthers = false
    @State private var loaded = false

    private var p: Project { document.project }
    private var picked: [Hardscape] { p.hardscapes.filter { chosen.contains($0.id) } }
    /// What there will be after Create: one row for each hardscape ticked and each level ticked.
    private var rows: [(id: String, name: String, level: HardscapeLevel, depth: Double, range: ClosedRange<Double>?, isNew: Bool)] {
        picked.flatMap { h -> [(id: String, name: String, level: HardscapeLevel, depth: Double, range: ClosedRange<Double>?, isNew: Bool)] in
            let z = commands.hardscapeModel(h.id)?.elevationRange
            return HardscapeLevel.allCases.filter { levels.contains($0) }.map { l in
                let d = l.depth(in: h.section)
                return (h.surfaceID(l).uuidString, h.surfaceName(l), l, d, z.map { ($0.lowerBound - d)...($0.upperBound - d) }, !h[lists: l])
            }
        }
    }
    /// Surfaces the hardscapes ticked list at levels left unticked.
    private var others: [String] { picked.flatMap { h in h.listedLevels.filter { !levels.contains($0) }.map { h.surfaceName($0) } } }

    var body: some View {
        let u = p.linearUnit
        let made = rows
        let kept = others
        let gone = removeOthers ? kept : []
        VStack(alignment: .leading, spacing: 10) {
            Text("Create Surface from Hardscape").font(.title3).fontWeight(.semibold)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Hardscapes").font(.subheadline).fontWeight(.semibold)
                        Spacer()
                        Button("All") { chosen = Set(p.hardscapes.map(\.id)) }.controlSize(.small)
                        Button("None") { chosen = [] }.controlSize(.small)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(p.hardscapes) { h in
                                Toggle(isOn: Binding(get: { chosen.contains(h.id) }, set: { on in if on { chosen.insert(h.id) } else { chosen.remove(h.id) } })) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(h.name)
                                        Text(h.section.name + ", " + ReportDocument.thickness(h.section.totalThickness, u)).foregroundStyle(.secondary).font(.caption)
                                    }
                                }.toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    .frame(height: 236)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    Text("Each surface follows its hardscape: it moves when the superlines or the pavement section change, and it is listed under Surfaces for contours, profiles and volumes against the existing ground.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 290)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Surfaces to create").font(.subheadline).fontWeight(.semibold)
                    ForEach(HardscapeLevel.allCases) { l in
                        Toggle(isOn: Binding(get: { levels.contains(l) }, set: { on in if on { levels.insert(l) } else { levels.remove(l) } })) {
                            Text(l.label).fontWeight(.medium) + Text("  " + l.meaning).foregroundColor(.secondary)
                        }.toggleStyle(.checkbox)
                    }
                    if let h = picked.first {
                        PavementSectionPreview(section: h.section, unit: u, marked: levels)
                            .frame(height: 112)
                            .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        if picked.count > 1 { Text("The section shown is \(h.name)'s; each hardscape uses its own.").font(.caption).foregroundStyle(.secondary) }
                    }
                    ScrollView {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                            GridRow { Text("Surface"); Text("Below finish surface"); Text("Elevations (\(u.abbreviation))"); Text("") }.font(.caption).foregroundStyle(.secondary)
                            ForEach(made, id: \.id) { r in
                                GridRow {
                                    Text(r.name)
                                    Text(r.depth > 0 ? ReportDocument.thickness(r.depth, u) : "at it").monospacedDigit()
                                    Text(r.range.map { String(format: "%.2f to %.2f", $0.lowerBound, $0.upperBound) } ?? "").monospacedDigit()
                                    Text(r.isNew ? "new" : "already listed").foregroundStyle(r.isNew ? Color.accentColor : .secondary)
                                }
                            }
                        }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    .frame(height: 118)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    if picked.contains(where: { !$0.section.hasBase }) && (levels.contains(.finishGrade) || levels.contains(.subgrade)) {
                        let plain = picked.filter { !$0.section.hasBase }.map(\.name)
                        Text("\(plain.joined(separator: ", ")) \(plain.count == 1 ? "has" : "have") no base course, so finish grade and subgrade are the same level there.")
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if !kept.isEmpty {
                        Toggle("Remove the surfaces of the levels left unticked", isOn: $removeOthers).toggleStyle(.checkbox)
                        Text(removeOthers ? "Removes \(kept.joined(separator: ", "))." : "\(kept.joined(separator: ", ")) \(kept.count == 1 ? "stays" : "stay") as \(kept.count == 1 ? "it is" : "they are").")
                            .font(.caption).foregroundStyle(removeOthers ? Color.orange : .secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: 520)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(made.contains { $0.isNew } || gone.isEmpty ? "Create Surfaces" : "Remove Surfaces") {
                    var set: [HardscapeLevel: Bool] = [:]
                    for l in HardscapeLevel.allCases { if levels.contains(l) { set[l] = true } else if removeOthers { set[l] = false } }
                    commands.setHardscapeSurfaces(chosen, levels: set)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty || (!made.contains { $0.isNew } && gone.isEmpty))
            }
        }
        .padding(18)
        .frame(width: 866)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let id = preselected, p.hardscape(id: id) != nil { chosen = [id] } else { chosen = Set(p.hardscapes.map(\.id)) }
            // All three to begin with: untick what is not wanted. What is already a surface says so in the list.
            levels = Set(HardscapeLevel.allCases)
        }
    }
}

// MARK: - Hardscape Quantities

/// Reports ▸ Hardscape Quantities: areas and the volume, weight and cost of every course.
struct HardscapeReportSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    /// nil = every hardscape.
    @State private var only: UUID?
    @State private var loaded = false

    private var report: ReportDocument? {
        let models = commands.hardscapeModels(only.map { [$0] })
        return models.isEmpty ? nil : .hardscapes(models, project: document.project)
    }

    var body: some View {
        let r = report
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hardscape Quantities").font(.headline)
                Spacer()
                Picker("Hardscape", selection: $only) {
                    Text("All hardscapes (\(document.project.hardscapes.count))").tag(UUID?.none)
                    ForEach(document.project.hardscapes) { Text($0.name).tag(UUID?.some($0.id)) }
                }.frame(width: 280)
            }
            if let r { ReportView(report: r) } else { Text("No hardscapes.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack {
                ReportButtons(document: document, report: { r })
                if document.project.hardscapes.contains(where: { $0.section.isConcrete }) {
                    Button("Formwork…") { let id = only; dismiss(); DispatchQueue.main.async { commands.present(.formwork(id)) } }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1040, height: 600)
        .onAppear { if !loaded { loaded = true; only = document.project.hardscapes.count > 1 ? nil : (preselected ?? document.project.hardscapes.first?.id) } }
    }
}

// MARK: - Formwork

/// Reports ▸ Formwork: choose the concrete hardscapes and a formwork template (lumber, stock lengths,
/// stakes and spacing); the report lists what to buy, the cut list that leaves the least over, and the
/// forms run by run.
struct FormworkSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var template = FormworkTemplate.stock(metric: false)[0]
    @State private var loaded = false
    @State private var showCosts = false
    /// The template as the drawing had it when it was loaded here (nil: not one of the drawing's yet).
    @State private var opened: FormworkTemplate?
    @State private var conflict = false

    private var p: Project { document.project }
    private var metric: Bool { p.linearUnit.isMetric }
    private var concrete: [Hardscape] { p.hardscapes.filter { $0.section.isConcrete } }
    private var takeoff: FormworkBuilder.Takeoff { commands.formworkTakeoff(chosen, template: template) }
    private var report: ReportDocument? {
        let names = concrete.filter { chosen.contains($0.id) }.map(\.name)
        guard !names.isEmpty else { return nil }
        return .formwork(takeoff, subtitle: names.count <= 3 ? names.joined(separator: ", ") : "\(names.count) hardscapes", project: p)
    }
    private var standardLengths: [Double] { metric ? [2.4, 3.0, 3.6, 4.2, 4.8, 6.0] : [8, 10, 12, 14, 16, 20] }

    var body: some View {
        let u = p.linearUnit.abbreviation
        let small = metric ? 1000.0 : 12.0, smallLabel = metric ? "mm" : "in"
        let r = report
        VStack(alignment: .leading, spacing: 10) {
            Text("Formwork").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                // The settings scroll, so that with Costs open everything from the top down can still be reached.
                ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Concrete").font(.subheadline).fontWeight(.semibold)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(concrete) { h in
                                Toggle(isOn: Binding(get: { chosen.contains(h.id) }, set: { on in if on { chosen.insert(h.id) } else { chosen.remove(h.id) } })) {
                                    Text(h.name) + Text("  " + ReportDocument.thickness(h.section.concreteThickness, p.linearUnit)).foregroundColor(.secondary).font(.caption)
                                }.toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    .frame(height: 84)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    HStack {
                        Text("Template").font(.subheadline).fontWeight(.semibold)
                        Spacer()
                        Menu("Templates") { ForEach(p.formworkTemplates) { t in Button(t.name) { template = t; opened = t } } }.fixedSize()
                        Button("Save Template") { saveTemplate() }.disabled(template.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    TextField("Template name", text: $template.name).textFieldStyle(.roundedBorder)
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                        GridRow {
                            Text("Form boards")
                            Picker("", selection: $template.fixedBoard) {
                                Text("By slab thickness").tag(String?.none)
                                ForEach(template.boards) { Text($0.name).tag(String?.some($0.name)) }
                            }.labelsHidden().frame(width: 170)
                        }
                        GridRow {
                            Text("Stock lengths (\(u))")
                            HStack(spacing: 4) {
                                ForEach(standardLengths, id: \.self) { l in
                                    Toggle(String(format: "%g", l), isOn: Binding(get: { template.stockLengths.contains { abs($0 - l) < 1e-9 } }, set: { on in
                                        template.stockLengths.removeAll { abs($0 - l) < 1e-9 }
                                        if on { template.stockLengths.append(l); template.stockLengths.sort() }
                                    })).toggleStyle(.button).controlSize(.small)
                                }
                            }
                        }
                        GridRow { Text("Saw cut (\(smallLabel))"); ScaledField(value: $template.kerf, factor: small) }
                        GridRow { Text("Shortest piece (\(u))"); ScaledField(value: $template.minimumPiece, factor: 1) }
                        GridRow {
                            Text("Stakes")
                            Picker("", selection: Binding(get: { template.stake.name }, set: { n in if let s = FormworkTemplate.stakes(metric: metric).first(where: { $0.name == n }) { template.stake = s } })) {
                                ForEach(FormworkTemplate.stakes(metric: metric), id: \.name) { Text($0.name).tag($0.name) }
                                if !FormworkTemplate.stakes(metric: metric).contains(where: { $0.name == template.stake.name }) { Text(template.stake.name).tag(template.stake.name) }
                            }.labelsHidden().frame(width: 170)
                        }
                        GridRow { Text("Stake spacing (\(u))"); ScaledField(value: $template.stakeSpacing, factor: 1) }
                        GridRow { Text("On curves (\(u))"); ScaledField(value: $template.curveStakeSpacing, factor: 1) }
                        GridRow { Text("In the ground (\(smallLabel))"); ScaledField(value: $template.stakeEmbedment, factor: small) }
                        GridRow { Text("Stake at board joints"); Toggle("", isOn: $template.stakeAtJoints).labelsHidden().toggleStyle(.checkbox) }
                        GridRow { Text("Fasteners per stake"); Stepper("\(template.fastenersPerStake)", value: $template.fastenersPerStake, in: 0...6).fixedSize() }
                        GridRow { Text("Curved form"); TextField("", text: $template.flexibleForm).textFieldStyle(.roundedBorder).frame(width: 170) }
                        GridRow { Text("Its length (\(u))"); ScaledField(value: $template.flexibleLength, factor: 1) }
                        GridRow { Text("Corner from (degrees)"); ScaledField(value: $template.cornerAngle, factor: 1, places: 1) }
                        GridRow { Text("Reuse forms pour to pour"); Toggle("", isOn: $template.reuseForms).labelsHidden().toggleStyle(.checkbox).help("Each hardscape is a pour, in the order listed: forms are stripped and set again, so only what an earlier pour cannot supply is bought") }
                    }.font(.system(size: 12))
                    DisclosureGroup("Costs", isExpanded: $showCosts) {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                            ForEach(template.boards) { b in
                                GridRow { Text("\(b.name) per \(u)"); ScaledField(value: Binding(get: { template.boardCosts[b.name] ?? 0 }, set: { template.boardCosts[b.name] = $0 }), factor: 1, places: 2) }
                            }
                            GridRow { Text("Stake, each"); ScaledField(value: $template.stakeCost, factor: 1, places: 2) }
                            GridRow { Text("Fastener, each"); ScaledField(value: $template.fastenerCost, factor: 1, places: 3) }
                            GridRow { Text("Curved form per \(u)"); ScaledField(value: $template.flexibleCost, factor: 1, places: 2) }
                        }.font(.system(size: 12)).padding(.top, 2).frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.system(size: 12))
                    Text("Boards are picked by the concrete thickness (a board may stand up to \(metric ? "19 mm" : "3/4 in") short of the slab, as a 2x4 forms a 4 in walk) and stacked when none is tall enough. Bends gentler than the corner angle in short segments are curves and take the curved form.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 350, alignment: .leading)
                .padding(.trailing, 14)
                }
                .frame(width: 364)
                if let r { ReportView(report: r) } else {
                    Text(concrete.isEmpty ? "No concrete hardscapes." : "Choose the concrete to form.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack {
                ReportButtons(document: document, report: { r })
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1134, height: min(720, dialogRoom))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            template = p.formworkTemplates.first ?? FormworkTemplate.stock(metric: metric)[0]
            opened = p.formworkTemplates.first
            // CIVILSTUDIO_SNAPSHOT_COSTS=1 opens the dialog with Costs expanded (headless captures).
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_COSTS"] == "1" { showCosts = true }
            if let id = preselected, concrete.contains(where: { $0.id == id }) { chosen = [id] } else { chosen = Set(concrete.map(\.id)) }
        }
        .changedUnderneath($conflict, what: "This formwork template", overwrite: { saveTemplate(overwriting: true) },
                           reload: { if let o = opened, let now = p.formworkTemplates.first(where: { $0.id == o.id }) { template = now; opened = now } })
    }

    private func saveTemplate(overwriting: Bool = false) {
        if !overwriting, let o = opened, let now = p.formworkTemplates.first(where: { $0.id == o.id }), now != o { conflict = true; return }
        commands.saveFormworkTemplate(template)
        opened = p.formworkTemplates.first { $0.id == template.id } ?? template
    }
}
