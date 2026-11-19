import SwiftUI
import AppKit
import CivilCore

// MARK: - Trench Template

/// The trench template of a pipe network: bedding, pipe zone and backfill
/// (material, grade, side slope, unit cost), clearances and the section
/// interval, with a live cross-section preview; Build Surfaces creates the
/// trench bottom, bedding top and pipe zone top surfaces.
struct TrenchTemplateSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var networkID: UUID?
    @State private var template = TrenchTemplate.stock(metric: true)
    @State private var beddingCost = 0.0
    @State private var pipeZoneCost = 0.0
    @State private var backfillCost = 0.0
    @State private var beddingWeight = 0.0
    @State private var pipeZoneWeight = 0.0
    @State private var backfillWeight = 0.0
    @State private var loaded = false
    /// The network's template as it was when loaded here, and what to go on with once a clash is settled.
    @State private var opened: TrenchTemplate??
    @State private var conflict = false
    @State private var pending: (() -> Void)?
    @ObservedObject private var weights = MaterialWeightLibrary.shared

    private var network: PipeNetwork? { document.pipeNetwork(networkID) }
    private var pipeType: PipeType? {
        let cat = document.project.pipeCatalog
        return network?.runs.first.flatMap { cat.type(id: $0.pipeTypeID) } ?? cat.types.first
    }

    var body: some View {
        let unit = document.project.linearUnit.abbreviation
        let q = QuantityUnits(document.project.linearUnit)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Trench Template").font(.headline)
                Spacer()
                Picker("Network", selection: $networkID) {
                    ForEach(document.project.pipeNetworks) { Text($0.name).tag(UUID?.some($0.id)) }
                }.frame(width: 240).onChange(of: networkID) { _, _ in load() }
            }
            HStack(alignment: .top, spacing: 16) {
                Form {
                    TextField("Template name", text: $template.name)
                    Section { 
                        NumberField(label: "Clearance each side of pipe (\(unit))", value: $template.clearance, format: "%.3f")
                        NumberField(label: "Structure clearance (\(unit))", value: $template.structureClearance, format: "%.3f")
                        NumberField(label: "Section interval (\(unit))", value: $template.stationInterval, format: "%.2f")
                    } header: { Text("Trench").fontWeight(.semibold).padding(.top, 6) }
                    layerSection("Bedding (below the pipe)", layer: $template.bedding, cost: $beddingCost, weight: $beddingWeight, unit: unit, q: q) {
                        NumberField(label: "Depth below pipe (\(unit))", value: $template.beddingDepth, format: "%.3f")
                    }
                    layerSection("Pipe zone (around the pipe)", layer: $template.pipeZone, cost: $pipeZoneCost, weight: $pipeZoneWeight, unit: unit, q: q) {
                        NumberField(label: "Cover above crown (\(unit))", value: $template.pipeZoneCover, format: "%.3f")
                    }
                    layerSection("Backfill (to the surface)", layer: $template.backfill, cost: $backfillCost, weight: $backfillWeight, unit: unit, q: q) { EmptyView() }
                }
                .formStyle(.columns)
                .frame(width: 450)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cross-section — \(pipeType?.name ?? "no pipe type")").font(.subheadline).fontWeight(.semibold)
                    TrenchSectionPreview(template: template, type: pipeType, unit: document.project.linearUnit)
                        .frame(width: 380, height: 330)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    if let n = network {
                        let ground = commands.trenchGround(for: n)
                        Text("Ground: \(ground?.name ?? "no surface — backfill is not computed"). Surfaces: \(TrenchBuilder.surfaceNames(network: n.name).bottom), Bedding Top, Pipe Zone Top (rebuilt in place).").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Width = pipe outside diameter + clearance each side; each layer's walls follow its side slope (0 = vertical). Structures get a box of their footprint + clearance from the sump − bedding depth up to grade. Quantities use the section at every vertex and interval, average end area against the ground (pipe volume subtracted from the pipe zone), reported in \(q.volumeLabel) and \(q.weightLabel) from each layer's unit weight.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("Reset to Stock") { template = .stock(metric: document.project.linearUnit.isMetric); beddingCost = 0; pipeZoneCost = 0; backfillCost = 0; beddingWeight = template.bedding.unitWeight ?? 0; pipeZoneWeight = template.pipeZone.unitWeight ?? 0; backfillWeight = template.backfill.unitWeight ?? 0 }
                Button("Materials Report…") { guarded { save(); let id = networkID; dismiss(); DispatchQueue.main.async { commands.present(.trenchMaterials(id)) } } }.disabled(networkID == nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Template") { guarded { save(); dismiss() } }.disabled(networkID == nil)
                Button("Build Surfaces") { guarded { save(); if let id = networkID { commands.buildTrenchSurfaces(networkID: id) }; dismiss() } }.keyboardShortcut(.defaultAction).disabled(networkID == nil || network?.runs.isEmpty ?? true)
            }
        }
        .padding(16)
        .frame(width: 880)
        .onAppear {
            if !loaded {
                networkID = preselected ?? commands.currentNetworkID ?? document.project.pipeNetworks.first?.id
                load(); loaded = true
            }
        }
        .changedUnderneath($conflict, what: "This network's trench template", overwrite: { pending?(); pending = nil }, reload: { pending = nil; load() })
    }

    /// Runs a save, unless the network's template is no longer what was loaded here: then it asks first.
    private func guarded(_ action: @escaping () -> Void) {
        if let o = opened, network?.trenchTemplate != o { pending = action; conflict = true } else { action() }
    }

    @ViewBuilder private func layerSection<Extra: View>(_ title: String, layer: Binding<TrenchLayer>, cost: Binding<Double>, weight: Binding<Double>, unit: String, q: QuantityUnits, @ViewBuilder extra: () -> Extra) -> some View {
        Section {
            extra()
            TextField("Material", text: layer.material)
            TextField("Grade / spec", text: layer.grade, prompt: Text("e.g. #57, Class I, 95% compaction"))
            NumberField(label: "Side slope (H per 1 V, 0 = vertical)", value: layer.sideSlope, format: "%.2f")
            HStack(spacing: 6) {
                NumberField(label: "Unit weight (\(q.densityLabel), 0 = no tonnage)", value: weight, format: "%.2f")
                weightMenu(layer: layer, weight: weight, q: q)
            }
            NumberField(label: "Unit cost per \(q.volumeLabel) (0 = none)", value: cost, format: "%.2f")
        } header: { Text(title).fontWeight(.semibold).padding(.top, 6) }
    }

    /// The user's common material weights: pick one to fill the field, save the
    /// current value under the layer's material, or remove entries.
    private func weightMenu(layer: Binding<TrenchLayer>, weight: Binding<Double>, q: QuantityUnits) -> some View {
        let metric = document.project.linearUnit.isMetric
        let list = weights.weights(metric: metric)
        let label = layer.wrappedValue.label.trimmingCharacters(in: .whitespaces)
        return Menu {
            ForEach(list) { w in
                Button(String(format: "%@ — %.2f %@", w.name, w.weight, q.densityLabel)) { weight.wrappedValue = w.weight }
            }
            Divider()
            Button(String(format: "Save %.2f %@ as “%@”", weight.wrappedValue, q.densityLabel, label.isEmpty ? "Material" : label)) {
                weights.save(name: label.isEmpty ? "Material" : label, weight: weight.wrappedValue, metric: metric)
            }.disabled(weight.wrappedValue <= 0)
            if !list.isEmpty {
                Menu("Remove") { ForEach(list) { w in Button(w.name) { weights.remove(w.id, metric: metric) } } }
            }
            Button("Reset List to Stock") { weights.resetToStock(metric: metric) }
        } label: { Text("Common") }
        .menuStyle(.borderlessButton).fixedSize().help("Common material unit weights (saved across drawings)")
    }

    private func load() {
        guard let n = network else { return }
        opened = .some(n.trenchTemplate)
        template = n.trenchTemplate ?? .stock(metric: document.project.linearUnit.isMetric)
        beddingCost = template.bedding.unitCost ?? 0
        pipeZoneCost = template.pipeZone.unitCost ?? 0
        backfillCost = template.backfill.unitCost ?? 0
        beddingWeight = template.bedding.unitWeight ?? 0
        pipeZoneWeight = template.pipeZone.unitWeight ?? 0
        backfillWeight = template.backfill.unitWeight ?? 0
    }

    private func save() {
        guard let id = networkID else { return }
        var t = template
        t.bedding.unitCost = beddingCost > 0 ? beddingCost : nil
        t.pipeZone.unitCost = pipeZoneCost > 0 ? pipeZoneCost : nil
        t.backfill.unitCost = backfillCost > 0 ? backfillCost : nil
        t.bedding.unitWeight = beddingWeight > 0 ? beddingWeight : nil
        t.pipeZone.unitWeight = pipeZoneWeight > 0 ? pipeZoneWeight : nil
        t.backfill.unitWeight = backfillWeight > 0 ? backfillWeight : nil
        t.clearance = max(t.clearance, 0); t.beddingDepth = max(t.beddingDepth, 0); t.pipeZoneCover = max(t.pipeZoneCover, 0)
        t.bedding.sideSlope = max(t.bedding.sideSlope, 0); t.pipeZone.sideSlope = max(t.pipeZone.sideSlope, 0); t.backfill.sideSlope = max(t.backfill.sideSlope, 0)
        commands.setTrenchTemplate(networkID: id, template: t)
    }
}

/// Draws the template cross-section at a nominal depth: ground line,
/// backfill, pipe zone, bedding, the pipe, with the dimensions labelled.
struct TrenchSectionPreview: View {
    var template: TrenchTemplate
    var type: PipeType?
    var unit: LinearUnit

    var body: some View {
        Canvas { ctx, size in
            guard let type else { return }
            let nominalBackfill = unit.isMetric ? 1.2 : 4.0
            let t = template
            let od = type.outerDiameter, oh = type.outerHeight
            let gradeZ = type.wallThickness + oh + t.pipeZoneCover + nominalBackfill   // invert at wallThickness so outside bottom is 0
            let flat = TinSurface(name: "G", vertices: [Point3D(x: -1000, y: -1000, z: gradeZ), Point3D(x: 1000, y: -1000, z: gradeZ), Point3D(x: 1000, y: 1000, z: gradeZ), Point3D(x: -1000, y: 1000, z: gradeZ)], triangles: [TinTriangle(0, 1, 2), TinTriangle(0, 2, 3)])
            let sec = TrenchBuilder.section(station: 0, origin: .zero, direction: Vector2D(dx: 1, dy: 0), invert: type.wallThickness, type: type, template: t, ground: SurfaceQuery(surface: flat))
            let halfW = max(sec.gradeHalfWidth, sec.pipeZoneTopHalfWidth) * 1.35 + 0.01
            let zMin = sec.bottomZ - (gradeZ - sec.bottomZ) * 0.12, zMax = gradeZ + (gradeZ - sec.bottomZ) * 0.2
            let sx = size.width / (2 * halfW), sy = size.height / (zMax - zMin)
            let s = min(sx, sy)
            let cx = size.width / 2, cy = size.height - 8
            func pt(_ x: Double, _ z: Double) -> CGPoint { CGPoint(x: cx + x * s, y: cy - (z - zMin) * s) }
            func poly(_ pts: [(Double, Double)]) -> Path { var p = Path(); p.move(to: pt(pts[0].0, pts[0].1)); for q in pts.dropFirst() { p.addLine(to: pt(q.0, q.1)) }; p.closeSubpath(); return p }
            // Backfill (grade down to the pipe zone top, sloped walls).
            let bf = poly([(-sec.gradeHalfWidth, gradeZ), (-sec.pipeZoneTopHalfWidth, sec.pipeZoneTopZ), (sec.pipeZoneTopHalfWidth, sec.pipeZoneTopZ), (sec.gradeHalfWidth, gradeZ)])
            ctx.fill(bf, with: .color(Color(red: 0.76, green: 0.62, blue: 0.45).opacity(0.7)))
            let pz = poly([(-sec.beddingTopHalfWidth, sec.beddingTopZ), (-sec.pipeZoneTopHalfWidth, sec.pipeZoneTopZ), (sec.pipeZoneTopHalfWidth, sec.pipeZoneTopZ), (sec.beddingTopHalfWidth, sec.beddingTopZ)])
            ctx.fill(pz, with: .color(Color(red: 0.93, green: 0.85, blue: 0.55).opacity(0.85)))
            let bd = poly([(-sec.bottomHalfWidth, sec.bottomZ), (-sec.beddingTopHalfWidth, sec.beddingTopZ), (sec.beddingTopHalfWidth, sec.beddingTopZ), (sec.bottomHalfWidth, sec.bottomZ)])
            ctx.fill(bd, with: .color(Color(white: 0.6).opacity(0.8)))
            for p in [bf, pz, bd] { ctx.stroke(p, with: .color(.secondary), lineWidth: 1) }
            // Pipe.
            let pipeColor = Color(nsColor: CodeColors.aci(type.color))
            switch type.shape {
            case .circular:
                let c = pt(0, sec.beddingTopZ + od / 2)
                let r = od / 2 * s
                let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(circle, with: .color(pipeColor.opacity(0.25))); ctx.stroke(circle, with: .color(pipeColor), lineWidth: 2)
                let ri = type.innerDiameter / 2 * s
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - ri, y: c.y - ri, width: 2 * ri, height: 2 * ri)), with: .color(pipeColor), lineWidth: 1)
            default:
                let rect = poly([(-od / 2, sec.beddingTopZ), (-od / 2, sec.beddingTopZ + oh), (od / 2, sec.beddingTopZ + oh), (od / 2, sec.beddingTopZ)])
                ctx.fill(rect, with: .color(pipeColor.opacity(0.25))); ctx.stroke(rect, with: .color(pipeColor), lineWidth: 2)
            }
            // Ground line.
            var g = Path(); g.move(to: pt(-halfW, gradeZ)); g.addLine(to: pt(halfW, gradeZ))
            ctx.stroke(g, with: .color(.green), style: StrokeStyle(lineWidth: 1.5, dash: [6, 3]))
            // Labels.
            let u = unit.abbreviation
            func label(_ text: String, at p: CGPoint, anchor: UnitPoint = .center) { ctx.draw(Text(text).font(.system(size: 10)).foregroundStyle(.primary), at: p, anchor: anchor) }
            label("Existing ground", at: pt(-halfW + 0.02, gradeZ + (zMax - gradeZ) * 0.35), anchor: .leading)
            label("\(t.backfill.name): \(t.backfill.label)" + (t.backfill.sideSlope > 0 ? String(format: " (%.2g:1)", t.backfill.sideSlope) : ""), at: pt(0, (gradeZ + sec.pipeZoneTopZ) / 2))
            label("\(t.pipeZone.name): \(t.pipeZone.label)" + String(format: " · %.3g %@ over crown", t.pipeZoneCover, u), at: pt(0, sec.pipeZoneTopZ - t.pipeZoneCover / 2 - 0.0001), anchor: .center)
            label("\(t.bedding.name): \(t.bedding.label)" + String(format: " · %.3g %@", t.beddingDepth, u), at: pt(0, (sec.bottomZ + sec.beddingTopZ) / 2))
            label(type.sizeLabel, at: pt(0, sec.beddingTopZ + oh / 2))
            label(String(format: "W %.3g %@ = OD %.3g + 2 × %.3g clear", 2 * sec.bottomHalfWidth, u, od, t.clearance), at: pt(0, sec.bottomZ - (sec.bottomZ - zMin) * 0.5), anchor: .center)
        }
    }
}

// MARK: - Trench Materials report

/// Reports ▸ Trench Materials: per-run and per-structure volumes and the
/// material totals of a network's trench template.
struct TrenchMaterialsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    var preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var networkID: UUID?

    private var model: TrenchBuilder.Model? { commands.trenchModel(networkID: networkID ?? document.project.pipeNetworks.first?.id) }

    var body: some View {
        let unit = document.project.linearUnit.abbreviation
        let q = document.project.quantities
        let v = q.reportedLabel
        let m = model
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Trench Materials").font(.headline)
                if let m { Text("— \(m.networkName), \(m.template.name)" + (m.groundName.map { ", ground \($0)" } ?? "")).foregroundStyle(.secondary) }
                Spacer()
                Picker("Network", selection: Binding(get: { networkID ?? document.project.pipeNetworks.first?.id }, set: { networkID = $0 })) {
                    ForEach(document.project.pipeNetworks) { Text($0.name).tag(UUID?.some($0.id)) }
                }.frame(width: 220)
            }
            if let m {
                if document.pipeNetwork(networkID ?? document.project.pipeNetworks.first?.id)?.trenchTemplate == nil {
                    Text("No template saved on this network: the stock template is used. Set one with Trench Template.").font(.caption).foregroundStyle(.orange)
                }
                Text("Runs").font(.subheadline).fontWeight(.semibold)
                Table(m.runs) {
                    TableColumn("Run") { Text($0.name) }
                    TableColumn("Pipe type") { Text($0.typeName) }.width(150)
                    TableColumn("Length (\(unit))") { Text(fmt($0.length)).monospacedDigit() }.width(80)
                    TableColumn("Sections") { Text("\($0.sections.count)").monospacedDigit() }.width(56)
                    TableColumn("Bedding (\(v))") { Text(fmt(q.reported($0.volumes.bedding))).monospacedDigit() }.width(90)
                    TableColumn("Pipe zone (\(v))") { Text(fmt(q.reported($0.volumes.pipeZone))).monospacedDigit() }.width(95)
                    TableColumn("Backfill (\(v))") { Text(fmt(q.reported($0.volumes.backfill))).monospacedDigit() }.width(90)
                    TableColumn("Excavation (\(v))") { Text(fmt(q.reported($0.volumes.excavation))).monospacedDigit() }.width(100)
                }.frame(height: 130)
                Text("Structures").font(.subheadline).fontWeight(.semibold)
                Table(m.structures) {
                    TableColumn("Structure") { Text($0.name) }
                    TableColumn("Type") { Text($0.typeName) }.width(170)
                    TableColumn("Box (\(unit)²)") { Text(fmt($0.boxArea)).monospacedDigit() }.width(90)
                    TableColumn("Depth (\(unit))") { Text(fmt($0.gradeZ - $0.bottomZ)).monospacedDigit() }.width(80)
                    TableColumn("Bedding (\(v))") { Text(fmt(q.reported($0.volumes.bedding))).monospacedDigit() }.width(100)
                    TableColumn("Backfill (\(v))") { Text(fmt(q.reported($0.volumes.backfill))).monospacedDigit() }.width(100)
                    TableColumn("Excavation (\(v))") { Text(fmt(q.reported($0.volumes.excavation))).monospacedDigit() }.width(110)
                }.frame(height: 100)
                Text("Materials").font(.subheadline).fontWeight(.semibold)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 3) {
                    GridRow { Text("Layer"); Text("Material"); Text("Grade"); Text("Volume (\(v))"); Text("Unit weight (\(q.densityLabel))"); Text("Weight (\(q.weightLabel))"); Text("Unit cost (per \(q.volumeLabel))"); Text("Cost") }.font(.caption).foregroundStyle(.secondary)
                    ForEach(m.materials) { mt in
                        GridRow {
                            Text(mt.layer.name); Text(mt.layer.material); Text(mt.layer.grade)
                            Text(fmt(q.reported(mt.volume))).monospacedDigit()
                            Text(mt.layer.unitWeight.map { fmt($0) } ?? "—").monospacedDigit()
                            Text(mt.tons(q).map { fmt($0) } ?? "—").monospacedDigit()
                            Text(mt.layer.unitCost.map { fmt($0) } ?? "—").monospacedDigit()
                            Text(mt.cost(q).map { fmt($0) } ?? "—").monospacedDigit()
                        }
                    }
                    GridRow {
                        Text("Total excavation").fontWeight(.semibold); Text(""); Text("")
                        Text(fmt(q.reported(m.totals.excavation))).monospacedDigit().fontWeight(.semibold)
                        Text("")
                        Text(m.totalTons(q).map { fmt($0) } ?? "—").monospacedDigit().fontWeight(.semibold)
                        Text("")
                        Text(m.totalCost(q).map { fmt($0) } ?? "—").monospacedDigit().fontWeight(.semibold)
                    }
                }.font(.system(size: 11, design: .monospaced))
                if m.materials.contains(where: { $0.layer.unitWeight == nil }) {
                    Text("Weights need a unit weight per layer (Trench Template ▸ Unit weight, or pick a common material).").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(m.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            } else {
                Text("No pipe networks.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Copy as CSV") { if let m { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(m.csv(document.project.quantities), forType: .string) } }.disabled(m == nil)
                Button("Save CSV…") { if let m { saveCSV(m.csv(document.project.quantities)) } }.disabled(m == nil)
                ReportPDFButton(document: document, report: { m.map { .trench($0, project: document.project) } })
                Button("Trench Template…") { let id = networkID ?? document.project.pipeNetworks.first?.id; dismiss(); DispatchQueue.main.async { commands.present(.trenchTemplate(id)) } }.disabled(m == nil)
                Button("Build Surfaces") { if let id = networkID ?? document.project.pipeNetworks.first?.id { commands.buildTrenchSurfaces(networkID: id) } }.disabled(m?.surfaces.isEmpty ?? true)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1000, height: 600)
        .onAppear { networkID = preselected ?? commands.currentNetworkID ?? document.project.pipeNetworks.first?.id }
    }

    private func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

    private func saveCSV(_ text: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(document.project.name) trench materials.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
