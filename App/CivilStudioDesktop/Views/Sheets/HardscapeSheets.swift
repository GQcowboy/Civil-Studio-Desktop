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

private struct OptionalNumberField: View {
    @Binding var value: Double?
    var width: CGFloat = 58

    var body: some View {
        TextField("", value: Binding(get: { value ?? 0 }, set: { value = $0 > 0 ? $0 : nil }), format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width)
    }
}

// MARK: - Hardscape

/// Sitework ▸ Hardscape: a paved area from a closed superline and the grade breaks inside it, with what
/// it is made of from the finish surface down.
struct HardscapeSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let draft: HardscapeDraft
    @Environment(\.dismiss) private var dismiss
    @State private var hardscapeID = UUID()
    @State private var name = ""
    @State private var perimeter: SuperlineRef?
    @State private var breaks: Set<SuperlineRef> = []
    @State private var section = PavementSection(name: "", layers: [])
    @State private var finish = true
    @State private var subgrade = false
    @State private var notes = ""
    @State private var loaded = false
    @State private var islands: Set<SuperlineRef> = []
    @State private var jointsOn = false
    @State private var joints = JointSpec(spacing: 10)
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
        return Hardscape(id: hardscapeID, name: name.trimmingCharacters(in: .whitespaces), perimeter: perimeter, gradeBreaks: all.filter { breaks.contains($0) && !islands.contains($0) },
                         section: section, finishSurface: finish, subgradeSurface: subgrade, notes: notes,
                         islands: all.filter { islands.contains($0) }, joints: jointsOn ? joints : nil, reinforcement: steel, edges: edges)
    }
    private var model: HardscapeBuilder.Model? { hardscape.map { HardscapeBuilder.build($0, project: p) } }

    var body: some View {
        let lines = commands.superlines()
        let m = model
        let q = p.quantities
        VStack(alignment: .leading, spacing: 10) {
            Text(isEditing ? "Hardscape" : "Create Hardscape").font(.title3).fontWeight(.semibold)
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
                    Text("The perimeter is the edge of the pavement at finish grade. Grade breaks are superlines inside it (a ridge, a valley, a crown): the finish surface folds along them. Islands are closed superlines left out of the pavement (a planter, a tree well). Everything follows the superlines when they are edited.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("Surfaces").font(.subheadline).fontWeight(.semibold)
                    Toggle("Finish surface (top of pavement)", isOn: $finish).toggleStyle(.checkbox)
                    Toggle("Subgrade surface (bottom of the lowest course)", isOn: $subgrade).toggleStyle(.checkbox)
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
                    ForEach(m?.warnings ?? [], id: \.self) { Text($0).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    if perimeter == nil { Text("Choose the perimeter superline.").font(.caption).foregroundStyle(.orange) }
                }
                .frame(width: 560)
            }
            HStack {
                if isEditing { Button("Delete", role: .destructive) { commands.deleteHardscape(hardscapeID); dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save" : "Create Hardscape") { if let h = hardscape { commands.saveHardscape(h) }; dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!(m?.isValid ?? false) || name.trimmingCharacters(in: .whitespaces).isEmpty || section.totalThickness <= 0)
            }
        }
        .padding(18)
        .frame(width: 940)
        .onAppear(perform: load)
    }

    private func steelText(_ r: ReinforcementTakeoff) -> String {
        let u = p.linearUnit.abbreviation, w = metric ? "kg" : "lb"
        switch r.kind {
        case .mesh: return "\(r.summary): \(r.sheets) sheets"
        case .rebar: return String(format: "%@: %d bars, %.0f %@, %d stock bars, %.0f %@", r.summary, r.bars, r.barLength, u, r.stockBars, r.weight, w)
        case .fibre: return String(format: "%@: %.1f %@", r.summary, r.weight, w)
        }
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
                    if edge.line != nil { Toggle("Left", isOn: $edge.flip).toggleStyle(.checkbox).help("Stand the curb on the left of the superline's direction instead of the right") }
                    Spacer(minLength: 0)
                    Button { edges.removeAll { $0.id == edge.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
                }.font(.system(size: 12))
            }
            if edges.isEmpty { Text("None. A curb stands outside the edge it follows; a thickened edge hangs under the slab inside it.").font(.caption).foregroundStyle(.secondary) }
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

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = draft.id, let h = p.hardscape(id: id) {
            hardscapeID = h.id; name = h.name; perimeter = h.perimeter; breaks = Set(h.gradeBreaks); section = h.section
            finish = h.finishSurface; subgrade = h.subgradeSurface; notes = h.notes
            islands = Set(h.islands); edges = h.edges
            jointsOn = h.joints != nil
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

    var body: some View {
        Canvas { ctx, size in
            let total = max(section.totalThickness, 1e-9)
            let top: CGFloat = 20, bottom: CGFloat = 16, left: CGFloat = 14, width = size.width * 0.34
            let room = size.height - top - bottom
            // Thin courses get enough height to read; the rest share what is left in proportion.
            let floor: CGFloat = 13
            let raw = section.layers.map { CGFloat(max($0.thickness, 0) / total) * room }
            let short = raw.filter { $0 < floor }.count, long = raw.filter { $0 >= floor }.reduce(0, +)
            let scale = long > 0 ? max(0.2, (room - CGFloat(short) * floor) / long) : 1
            var y = top
            ctx.draw(Text("Finish grade").font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: left, y: top - 9), anchor: .leading)
            var line = Path(); line.move(to: CGPoint(x: left - 6, y: top)); line.addLine(to: CGPoint(x: left + width + 6, y: top))
            ctx.stroke(line, with: .color(.green), style: StrokeStyle(lineWidth: 1.5))
            for (i, l) in section.layers.enumerated() {
                let h = raw[i] < floor ? floor : raw[i] * scale
                let rect = CGRect(x: left, y: y, width: width, height: h)
                let color = Color(nsColor: AppCommands.pavingColor(l.material))
                ctx.fill(Path(rect), with: .color(color))
                ctx.stroke(Path(rect), with: .color(.primary.opacity(0.55)), lineWidth: 0.8)
                let text = "\(l.name): \(l.label), \(ReportDocument.thickness(l.thickness, unit))"
                ctx.draw(Text(text).font(.system(size: 10)).foregroundStyle(.primary), at: CGPoint(x: left + width + 12, y: y + h / 2), anchor: .leading)
                y += h
            }
            ctx.draw(Text("Subgrade").font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: left, y: y + 8), anchor: .leading)
        }
    }
}

// MARK: - Hardscape Quantities

/// Reports ▸ Hardscape Quantities: areas and the volume, weight and cost of every course.
struct HardscapeReportSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.dismiss) private var dismiss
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
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var template = FormworkTemplate.stock(metric: false)[0]
    @State private var loaded = false
    @State private var showCosts = false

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
                        Menu("Templates") { ForEach(p.formworkTemplates) { t in Button(t.name) { template = t } } }.fixedSize()
                        Button("Save Template") { commands.saveFormworkTemplate(template) }.disabled(template.name.trimmingCharacters(in: .whitespaces).isEmpty)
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
                        }.font(.system(size: 12)).padding(.top, 2)
                    }.font(.system(size: 12))
                    Text("Boards are picked by the concrete thickness (a board may stand up to \(metric ? "19 mm" : "3/4 in") short of the slab, as a 2x4 forms a 4 in walk) and stacked when none is tall enough. Bends gentler than the corner angle in short segments are curves and take the curved form.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 350)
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
        .frame(width: 1120, height: 720)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            template = p.formworkTemplates.first ?? FormworkTemplate.stock(metric: metric)[0]
            if let id = preselected, concrete.contains(where: { $0.id == id }) { chosen = [id] } else { chosen = Set(concrete.map(\.id)) }
        }
    }
}
