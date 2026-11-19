import SwiftUI
import CivilCore

// MARK: - Assembly

struct AssemblyEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let index: Int

    var body: some View {
        let a = document.project.assemblies[index]
        SectionHeader("Assembly")
        Form {
            TextField("Name", text: Binding(get: { a.name }, set: { v in document.mutate("Rename Assembly") { $0.assemblies[index].name = v } }))
            TextField("Description", text: Binding(get: { a.description }, set: { v in document.mutate("Edit Assembly") { $0.assemblies[index].description = v } }))
        }
        .formStyle(.grouped).scrollDisabled(true)
        AssemblyPreview(assembly: a).frame(height: 150)
        sideList(.left, a.left)
        sideList(.right, a.right)
        let used = document.project.corridors.filter { $0.assemblyIDs.contains(a.id) }
        if !used.isEmpty { Text("Used by: " + used.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
    }

    @ViewBuilder private func sideList(_ side: AssemblySide, _ subs: [Subassembly]) -> some View {
        SectionHeader("\(side.rawValue) side (\(subs.count))")
        ForEach(Array(subs.enumerated()), id: \.element.id) { i, sub in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("\(i + 1). \(sub.kind.rawValue)").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Button { document.mutate("Remove Subassembly") { $0.assemblies[index].remove(sub.id) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                ForEach(Array(sub.parameterLabels.enumerated()), id: \.offset) { _, p in
                    NumberField(label: p.label, value: Binding(get: { sub[keyPath: p.keyPath] }, set: { v in
                        document.mutate("Edit Subassembly") { proj in
                            var s = sub; s[keyPath: p.keyPath] = v
                            proj.assemblies[index].update(s)
                        }
                    }), format: "%.3f")
                }
            }
            .font(.system(size: 11))
            .padding(6)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.3))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        Menu("Add subassembly (\(side.rawValue.lowercased()))") {
            ForEach(Subassembly.Kind.allCases, id: \.self) { kind in
                Button(kind.rawValue) {
                    let s = Subassembly.stock(kind, side: side, metric: document.project.linearUnit.isMetric)
                    document.mutate("Add Subassembly") { p in
                        // Daylight stays outermost.
                        if side == .left {
                            if let d = p.assemblies[index].left.lastIndex(where: { $0.kind == .daylight }), kind != .daylight { p.assemblies[index].left.insert(s, at: d) } else { p.assemblies[index].left.append(s) }
                        } else {
                            if let d = p.assemblies[index].right.lastIndex(where: { $0.kind == .daylight }), kind != .daylight { p.assemblies[index].right.insert(s, at: d) } else { p.assemblies[index].right.append(s) }
                        }
                    }
                }
            }
        }.font(.system(size: 11))
    }
}

/// Draws an assembly section on a flat target 1 unit below the baseline, with
/// the Civil 3D code colours (Top links white, Datum links yellow, shapes filled).
struct AssemblyPreview: View {
    let assembly: Assembly
    var section: AssemblySection? = nil
    var targetSamples: [SectionSample] = []
    var title: String? = nil

    var body: some View {
        Canvas { ctx, size in
            let sec = section ?? AssemblyEvaluator.evaluate(assembly, baselineElevation: 0, target: { _ in -1 })
            guard let orange = sec.offsetRange, let zr = sec.elevationRange else { return }
            var lo = orange.lowerBound, hi = orange.upperBound, zlo = zr.lowerBound, zhi = zr.upperBound
            for t in targetSamples { lo = min(lo, t.offset); hi = max(hi, t.offset); zlo = min(zlo, t.elevation); zhi = max(zhi, t.elevation) }
            let pad: CGFloat = 10
            let w = size.width - 2 * pad, h = size.height - 2 * pad
            let span = max(hi - lo, 1)
            let zspan = max(zhi - zlo, 1)
            // Common scale, vertical exaggeration ≤ 2.
            let sx = w / CGFloat(span)
            let sy = min(h / CGFloat(zspan), sx * 2)
            let cx = pad + w / 2 - CGFloat((lo + hi) / 2) * sx
            let cy = pad + h / 2 + CGFloat((zlo + zhi) / 2) * sy
            func pt(_ o: Double, _ z: Double) -> CGPoint { CGPoint(x: cx + CGFloat(o) * sx, y: cy - CGFloat(z) * sy) }
            let shapeColors: [String: Color] = ["Pave": .gray, "Shoulder": .brown, "Curb": Color(white: 0.75), "Sidewalk": Color(red: 0.8, green: 0.75, blue: 0.6), "Ditch": .green]
            for sh in sec.shapes {
                var path = Path()
                for (k, i) in sh.pointIndices.enumerated() {
                    let p = pt(sec.points[i].offset, sec.points[i].elevation)
                    if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                ctx.fill(path, with: .color((shapeColors[sh.code] ?? .gray).opacity(0.6)))
            }
            if targetSamples.count > 1 {
                var p = Path(); p.move(to: pt(targetSamples[0].offset, targetSamples[0].elevation))
                for t in targetSamples.dropFirst() { p.addLine(to: pt(t.offset, t.elevation)) }
                ctx.stroke(p, with: .color(.green), lineWidth: 1.2)
            }
            for l in sec.links {
                let a = sec.points[l.from], b = sec.points[l.to]
                var p = Path(); p.move(to: pt(a.offset, a.elevation)); p.addLine(to: pt(b.offset, b.elevation))
                let color: Color = l.codes.contains("Top") ? .white : (l.codes.contains("Datum") ? .yellow : .secondary)
                ctx.stroke(p, with: .color(color), lineWidth: l.codes.contains("Top") ? 1.6 : 1)
            }
            for p in sec.points {
                let c = pt(p.offset, p.elevation)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(.red))
            }
            // Baseline marker.
            let b = pt(0, section?.points.first?.elevation ?? 0)
            ctx.stroke(Path { $0.move(to: CGPoint(x: b.x, y: b.y - 8)); $0.addLine(to: CGPoint(x: b.x, y: b.y + 8)) }, with: .color(.cyan), lineWidth: 1)
            if let title { ctx.draw(Text(title).font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: size.width / 2, y: 8)) }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Corridor

struct CorridorEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let index: Int

    var body: some View {
        let c = document.project.corridors[index]
        let m = document.cache.corridorModel(for: c, project: document.project)
        let f = StationFormatter(unit: document.project.linearUnit)
        let unit = document.project.linearUnit.abbreviation
        SectionHeader("Corridor")
        Form {
            TextField("Name", text: Binding(get: { c.name }, set: { v in document.mutate("Rename Corridor") { $0.corridors[index].name = v } }))
            Picker("Target surface", selection: Binding(get: { c.targetSurfaceID }, set: { v in document.mutate("Corridor Target") { $0.corridors[index].targetSurfaceID = v } })) {
                Text("None").tag(UUID?.none)
                ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            Toggle("Build Top surface", isOn: Binding(get: { c.buildTopSurface }, set: { v in document.mutate("Corridor Surfaces") { $0.corridors[index].buildTopSurface = v } }))
            Toggle("Build Datum surface", isOn: Binding(get: { c.buildDatumSurface }, set: { v in document.mutate("Corridor Surfaces") { $0.corridors[index].buildDatumSurface = v } }))
            LabeledContent("Sections", value: "\(m.sections.count)")
            LabeledContent("Superlines", value: "\(m.featureLines.count)")
            LabeledContent("Cut / Fill", value: "\(document.project.volumes.number(m.totalCut)) / \(document.project.volumes.string(m.totalFill))")
        }
        .formStyle(.grouped).scrollDisabled(true)
        if !m.warnings.isEmpty { Text(m.warnings.prefix(2).joined(separator: "\n")).font(.caption).foregroundStyle(.orange) }

        ForEach(Array(c.baselines.enumerated()), id: \.element.id) { bi, b in
            let alignment = document.alignment(b.alignmentID)
            SectionHeader("Baseline \(bi + 1): \(alignment?.name ?? "?")")
            Form {
                Picker("Profile", selection: Binding(get: { b.profileID }, set: { v in document.mutate("Baseline Profile") { $0.corridors[index].baselines[bi].profileID = v } })) {
                    ForEach(alignment?.profiles ?? []) { Text($0.name).tag($0.id) }
                }
            }.formStyle(.grouped).scrollDisabled(true)
            ForEach(Array(b.regions.enumerated()), id: \.element.id) { ri, r in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Region \(ri + 1)").font(.system(size: 11, weight: .semibold))
                    Picker("Assembly", selection: Binding(get: { r.assemblyID }, set: { v in document.mutate("Region Assembly") { $0.corridors[index].baselines[bi].regions[ri].assemblyID = v } })) {
                        ForEach(document.project.assemblies) { Text($0.name).tag($0.id) }
                    }
                    NumberField(label: "Start station", value: Binding(get: { r.startStation }, set: { v in document.mutate("Region Station") { $0.corridors[index].baselines[bi].regions[ri].startStation = v } }), format: "%.2f")
                    NumberField(label: "End station", value: Binding(get: { r.endStation }, set: { v in document.mutate("Region Station") { $0.corridors[index].baselines[bi].regions[ri].endStation = v } }), format: "%.2f")
                    NumberField(label: "Frequency", value: Binding(get: { r.frequency }, set: { v in document.mutate("Region Frequency") { $0.corridors[index].baselines[bi].regions[ri].frequency = max(v, 0.5) } }), format: "%.1f")
                    HStack {
                        Button("Split at midpoint") {
                            document.mutate("Split Region") { p in
                                var r0 = p.corridors[index].baselines[bi].regions[ri]
                                let mid = (r0.startStation + r0.endStation) / 2
                                let r1 = CorridorRegion(assemblyID: r0.assemblyID, startStation: mid, endStation: r0.endStation, frequency: r0.frequency)
                                r0.endStation = mid
                                p.corridors[index].baselines[bi].regions[ri] = r0
                                p.corridors[index].baselines[bi].regions.insert(r1, at: ri + 1)
                            }
                        }
                        if b.regions.count > 1 {
                            Button("Remove") { document.mutate("Remove Region") { $0.corridors[index].baselines[bi].regions.remove(at: ri) } }
                        }
                    }.controlSize(.small)
                }
                .font(.system(size: 11)).padding(6)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.3)).clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }

        SectionHeader("Section view")
        let station = viewState.sectionStation ?? viewState.hoveredStation ?? m.sections.first?.station ?? 0
        if let sec = m.section(nearest: station), let asm = document.assembly(c.baselines.first?.regions.first?.assemblyID) {
            var preview = AssemblySection()
            let _ = { preview.points = sec.points.map { AssemblyPoint(offset: $0.offset, elevation: $0.elevation, codes: $0.codes) }; preview.links = sec.links; preview.shapes = sec.shapes }()
            AssemblyPreview(assembly: asm, section: preview, targetSamples: sec.targetSamples, title: "\(f.string(for: sec.station))  cut \(String(format: "%.2f", sec.cutArea))  fill \(String(format: "%.2f", sec.fillArea))")
                .frame(height: 170)
            Picker("Station", selection: Binding(get: { sec.station }, set: { viewState.sectionStation = $0 })) {
                ForEach(m.sections, id: \.station) { Text(f.string(for: $0.station)).tag($0.station) }
            }.font(.system(size: 11))
            Text("Hover the profile view to scrub stations.").font(.caption).foregroundStyle(.secondary)
        }
        HStack {
            Button("Compute Materials…") { commands.present(.corridorVolumes(c.id)) }
            Menu("Extract surface") {
                if let t = m.topSurface { Button(t.name) { commands.extractSurface(t) } }
                if let d = m.datumSurface { Button(d.name) { commands.extractSurface(d) } }
            }.frame(width: 130)
        }
        Toggle("Show section lines in plan", isOn: $viewState.showCorridorSections).toggleStyle(.checkbox).font(.caption)
    }
}

// MARK: - Site

struct SiteEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    let index: Int

    var body: some View {
        let s = document.project.sites[index]
        SectionHeader("Site")
        Form {
            TextField("Name", text: Binding(get: { s.name }, set: { v in document.mutate("Rename Site") { $0.sites[index].name = v } }))
            LabeledContent("Parcels", value: "\(s.parcels.count)")
            LabeledContent("Superlines", value: "\(s.featureLines.count)")
            LabeledContent("Grading groups", value: "\(s.gradingGroups.count)")
            LabeledContent("Total parcel area", value: String(format: "%.2f", s.parcels.reduce(0) { $0 + $1.area }))
        }
        .formStyle(.grouped).scrollDisabled(true)
    }
}

// MARK: - Parcel

struct ParcelEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let siteIndex: Int
    let parcelIndex: Int

    var body: some View {
        let p = document.project.sites[siteIndex].parcels[parcelIndex]
        let unit = document.project.linearUnit
        SectionHeader("Parcel")
        Form {
            TextField("Name", text: Binding(get: { p.name }, set: { v in document.mutate("Rename Parcel") { $0.sites[siteIndex].parcels[parcelIndex].name = v } }))
            NumberField(label: "Number", value: Binding(get: { Double(p.number) }, set: { v in document.mutate("Renumber Parcel") { $0.sites[siteIndex].parcels[parcelIndex].number = Int(v) } }), format: "%.0f")
            Picker("Style", selection: Binding(get: { p.style }, set: { v in document.mutate("Parcel Style") { $0.sites[siteIndex].parcels[parcelIndex].style = v } })) {
                ForEach(Parcel.styles, id: \.self) { Text($0).tag($0) }
            }
            TextField("Description", text: Binding(get: { p.description }, set: { v in document.mutate("Edit Parcel") { $0.sites[siteIndex].parcels[parcelIndex].description = v } }))
            LabeledContent("Area", value: String(format: "%.3f %@²  (%.4f %@)", p.area, unit.abbreviation, unit.isMetric ? p.area / 10000 : p.area / 43560, unit.isMetric ? "ha" : "ac"))
            LabeledContent("Perimeter", value: String(format: "%.3f %@", p.perimeter, unit.abbreviation))
        }
        .formStyle(.grouped).scrollDisabled(true)
        SectionHeader("Segments (\(p.segments.count))")
        VStack(alignment: .leading, spacing: 1) {
            ForEach(p.segments, id: \.index) { s in
                Text(String(format: "L%d  %@  %.3f", s.index, s.bearing, s.length))
            }
        }.font(.system(size: 11, design: .monospaced))
        SectionHeader("Vertices (\(p.vertices.count))")
        VStack(spacing: 2) {
            ForEach(Array(p.vertices.enumerated()), id: \.offset) { i, v in
                HStack(spacing: 6) {
                    Text("\(i + 1)").frame(width: 20, alignment: .trailing).foregroundStyle(.secondary)
                    NumberField(label: "E", value: Binding(get: { v.x }, set: { nv in document.mutate("Move Vertex") { $0.sites[siteIndex].parcels[parcelIndex].vertices[i].x = nv } }))
                    NumberField(label: "N", value: Binding(get: { v.y }, set: { nv in document.mutate("Move Vertex") { $0.sites[siteIndex].parcels[parcelIndex].vertices[i].y = nv } }))
                    Button { document.mutate("Delete Vertex") { $0.sites[siteIndex].parcels[parcelIndex].vertices.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }.font(.system(size: 11))
        HStack {
            Button("Continue layout") { viewState.tool = .parcelLayout(siteID: document.project.sites[siteIndex].id, parcelID: p.id); viewState.log("Click to add vertices; Return to finish.") }
            Button("Report…") { commands.present(.parcelReport(p.id)) }
        }
    }
}

// MARK: - Superline

struct FeatureLineEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let siteIndex: Int
    let lineIndex: Int
    @State private var delta = 0.0

    var body: some View {
        // The line can go (an undo, an erase) a moment before the palette holding this is rebuilt without it.
        if document.project.sites.indices.contains(siteIndex), document.project.sites[siteIndex].featureLines.indices.contains(lineIndex) { editor }
    }

    @ViewBuilder private var editor: some View {
        let fl = document.project.sites[siteIndex].featureLines[lineIndex]
        let grades = fl.grades()
        SectionHeader("Superline")
        Form {
            TextField("Name", text: Binding(get: { fl.name }, set: { v in document.mutate("Rename Superline") { $0.sites[siteIndex].featureLines[lineIndex].name = v } }))
            Toggle("Closed", isOn: Binding(get: { fl.closed }, set: { v in document.mutate("Close Superline") { $0.sites[siteIndex].featureLines[lineIndex].closed = v } }))
            LabeledContent("Length", value: String(format: "%.3f", fl.length))
            if let r = fl.elevationRange { LabeledContent("Elevations", value: String(format: "%.3f – %.3f", r.lowerBound, r.upperBound)) }
        }
        .formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Elevation Editor…") { commands.present(.elevationEditor(site: document.project.sites[siteIndex].id, line: fl.id)) }
            Button("Quick Elevation Edit") { document.engine.run("QUICKELEVATIONEDIT") }
        }.controlSize(.small)
        SectionHeader("Points (\(fl.points.count))")
        Text("E · N · Z · grade ahead").font(.caption).foregroundStyle(.secondary)
        VStack(spacing: 2) {
            ForEach(Array(fl.points.enumerated()), id: \.offset) { i, v in
                HStack(spacing: 4) {
                    Text("\(i + 1)").frame(width: 18, alignment: .trailing).foregroundStyle(.secondary)
                    NumberField(label: "", value: Binding(get: { v.x }, set: { nv in document.mutate("Move Vertex") { $0.sites[siteIndex].featureLines[lineIndex].points[i].x = nv } }), format: "%.2f")
                    NumberField(label: "", value: Binding(get: { v.y }, set: { nv in document.mutate("Move Vertex") { $0.sites[siteIndex].featureLines[lineIndex].points[i].y = nv } }), format: "%.2f")
                    NumberField(label: "", value: Binding(get: { v.z }, set: { nv in document.mutate("Edit Elevation") { $0.sites[siteIndex].featureLines[lineIndex].points[i].z = nv } }), format: "%.3f")
                    Text(i < grades.count ? String(format: "%+.2f%%", grades[i]) : "").frame(width: 56, alignment: .trailing).foregroundStyle(.secondary)
                    Button { document.mutate("Delete Vertex") { $0.sites[siteIndex].featureLines[lineIndex].points.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }.font(.system(size: 11))
        HStack {
            NumberField(label: "Raise/lower by", value: $delta, format: "%.3f").frame(width: 170)
            Button("Apply") { document.mutate("Raise/Lower") { p in for i in p.sites[siteIndex].featureLines[lineIndex].points.indices { p.sites[siteIndex].featureLines[lineIndex].points[i].z += delta } } }
        }.font(.system(size: 11))
        HStack {
            Menu("Elevations from surface") {
                ForEach(document.project.surfaces) { s in
                    Button(s.name) { document.mutate("Elevations from Surface") { p in _ = p.sites[siteIndex].featureLines[lineIndex].drape(on: document.cache.query(for: s)) } }
                }
            }.frame(width: 170)
            Button("Flatten to first") { document.mutate("Flatten") { p in let z = p.sites[siteIndex].featureLines[lineIndex].points.first?.z ?? 0; for i in p.sites[siteIndex].featureLines[lineIndex].points.indices { p.sites[siteIndex].featureLines[lineIndex].points[i].z = z } } }
        }.font(.system(size: 11))
        HStack {
            Button("Continue drawing") { viewState.tool = .featureLineLayout(siteID: document.project.sites[siteIndex].id, lineID: fl.id, surfaceID: document.project.surfaces.first?.id) }
            Button("Grade from this…") { commands.present(.createGrading) }
        }
    }
}

// MARK: - Grading group

struct GradingGroupEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let siteIndex: Int
    let groupIndex: Int

    var body: some View {
        let site = document.project.sites[siteIndex]
        let g = site.gradingGroups[groupIndex]
        let m = document.cache.gradingModel(for: g, site: site, project: document.project)
        let unit = document.project.linearUnit.abbreviation
        SectionHeader("Grading Group")
        Form {
            TextField("Name", text: Binding(get: { g.name }, set: { v in document.mutate("Rename Grading Group") { $0.sites[siteIndex].gradingGroups[groupIndex].name = v } }))
            Toggle("Automatic surface creation", isOn: Binding(get: { g.buildSurface }, set: { v in document.mutate("Grading Surface") { $0.sites[siteIndex].gradingGroups[groupIndex].buildSurface = v } }))
            LabeledContent("Gradings", value: "\(g.gradings.count)")
            if let v = m.volume {
                LabeledContent("Cut / Fill", value: "\(document.project.volumes.number(v.cut)) / \(document.project.volumes.string(v.fill))")
                LabeledContent("Net", value: document.project.volumes.string(abs(v.net)) + (v.net >= 0 ? " (fill)" : " (cut)"))
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
        ForEach(Array(g.gradings.enumerated()), id: \.element.id) { gi, gr in
            let gm = gi < m.gradings.count ? m.gradings[gi] : nil
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(gr.name).font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Button { document.mutate("Remove Grading") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings.remove(at: gi) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                Text("From \(site.featureLine(id: gr.featureLineID)?.name ?? "?") · \(gm?.projections.count ?? 0) projections").font(.caption).foregroundStyle(.secondary)
                Picker("Side", selection: Binding(get: { gr.side }, set: { v in document.mutate("Grading Side") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].side = v } })) {
                    ForEach(GradingSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Target", selection: Binding(get: { gr.criteria.target }, set: { v in document.mutate("Grading Target") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].criteria.target = v } })) {
                    ForEach(GradingCriteria.Target.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if gr.criteria.target == .surface {
                    Picker("Surface", selection: Binding(get: { gr.targetSurfaceID }, set: { v in document.mutate("Grading Surface") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].targetSurfaceID = v } })) {
                        Text("None").tag(UUID?.none)
                        ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                } else {
                    NumberField(label: gr.criteria.target == .distance ? "Distance" : "Elevation", value: Binding(get: { gr.criteria.targetValue }, set: { v in document.mutate("Grading Value") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].criteria.targetValue = v } }), format: "%.3f")
                }
                NumberField(label: "Cut slope (H:V)", value: Binding(get: { gr.criteria.cutSlope }, set: { v in document.mutate("Grading Slope") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].criteria.cutSlope = max(v, 0.05) } }), format: "%.2f")
                NumberField(label: "Fill slope (H:V)", value: Binding(get: { gr.criteria.fillSlope }, set: { v in document.mutate("Grading Slope") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].criteria.fillSlope = max(v, 0.05) } }), format: "%.2f")
                NumberField(label: "Projection interval", value: Binding(get: { gr.projectionInterval }, set: { v in document.mutate("Grading Interval") { $0.sites[siteIndex].gradingGroups[groupIndex].gradings[gi].projectionInterval = max(v, 0.1) } }), format: "%.1f")
                if let w = gm?.warnings.first { Text(w).font(.caption).foregroundStyle(.orange) }
            }
            .font(.system(size: 11)).padding(6)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.3)).clipShape(RoundedRectangle(cornerRadius: 4))
        }
        HStack {
            Button("Add grading…") { commands.present(.createGrading) }
            if let s = m.surface { Button("Extract surface") { commands.extractSurface(s) } }
        }
    }
}

// MARK: - Pipe network

struct PipeNetworkEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let index: Int

    var body: some View {
        let n = document.project.pipeNetworks[index]
        let cat = document.project.pipeCatalog
        SectionHeader("Pipe Network")
        Form {
            TextField("Name", text: Binding(get: { n.name }, set: { v in document.mutate("Rename Network") { $0.pipeNetworks[index].name = v } }))
            Picker("Reference surface", selection: Binding(get: { n.referenceSurfaceID }, set: { v in document.mutate("Network Surface") { $0.pipeNetworks[index].referenceSurfaceID = v } })) {
                Text("None").tag(UUID?.none)
                ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            Picker("Reference alignment", selection: Binding(get: { n.referenceAlignmentID }, set: { v in document.mutate("Network Alignment") { $0.pipeNetworks[index].referenceAlignmentID = v } })) {
                Text("None").tag(UUID?.none)
                ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            NumberField(label: "Default cover", value: Binding(get: { n.defaultCover }, set: { v in document.mutate("Network Cover") { $0.pipeNetworks[index].defaultCover = v } }), format: "%.2f")
            LabeledContent("Pipe runs / structures", value: "\(n.runs.count) / \(n.structures.count)")
            LabeledContent("Total pipe length", value: String(format: "%.2f", n.runs.reduce(0) { $0 + $1.length }))
        }
        .formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Draw Pipe Run") { commands.currentNetworkID = n.id; commands.run("PIPERUN") }
            Button("Place Structure") { commands.currentNetworkID = n.id; commands.run("STRUCTURE") }
            Button("Takeoff…") { commands.present(.takeoff) }
        }.controlSize(.small)
        SectionHeader("Pipe runs")
        VStack(alignment: .leading, spacing: 1) {
            ForEach(n.runs) { r in
                Button { viewState.selection = .pipe(network: n.id, pipe: r.id) } label: {
                    Text(String(format: "%@  %@  L %.2f  %d pts", r.name, cat.type(id: r.pipeTypeID)?.sizeLabel ?? "?", r.length, r.points.count))
                }.buttonStyle(.plain)
            }
        }.font(.system(size: 11, design: .monospaced))
        SectionHeader("Structures")
        VStack(alignment: .leading, spacing: 1) {
            ForEach(n.structures) { s in
                Button { viewState.selection = .structure(network: n.id, structure: s.id) } label: {
                    Text(String(format: "%@  %@  rim %.3f", s.name, document.project.structureCatalog.type(id: s.structureTypeID)?.name ?? "?", s.rimElevation))
                }.buttonStyle(.plain)
            }
        }.font(.system(size: 11, design: .monospaced))
    }
}

struct StructureEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let networkIndex: Int
    let structureIndex: Int

    var body: some View {
        let n = document.project.pipeNetworks[networkIndex]
        let s = n.structures[structureIndex]
        let cat = document.project.structureCatalog
        let type = cat.type(id: s.structureTypeID)
        let sump = n.sumpElevation(of: s, catalog: cat)
        SectionHeader("Structure")
        Form {
            TextField("Name", text: Binding(get: { s.name }, set: { v in document.mutate("Rename Structure") { $0.pipeNetworks[networkIndex].structures[structureIndex].name = v } }))
            TextField("Description", text: Binding(get: { s.description }, set: { v in document.mutate("Structure Description") { $0.pipeNetworks[networkIndex].structures[structureIndex].description = v } }))
            Picker("Type", selection: Binding(get: { s.structureTypeID }, set: { v in document.mutate("Structure Type") { $0.pipeNetworks[networkIndex].structures[structureIndex].structureTypeID = v } })) {
                ForEach(cat.types) { Text($0.name).tag($0.id) }
            }
            NumberField(label: "Easting", value: Binding(get: { s.location.x }, set: { v in document.mutate("Move Structure") { $0.pipeNetworks[networkIndex].moveStructure(s.id, to: Point2D(x: v, y: s.location.y)) } }))
            NumberField(label: "Northing", value: Binding(get: { s.location.y }, set: { v in document.mutate("Move Structure") { $0.pipeNetworks[networkIndex].moveStructure(s.id, to: Point2D(x: s.location.x, y: v)) } }))
            NumberField(label: "Rim elevation", value: Binding(get: { s.rimElevation }, set: { v in document.mutate("Rim Elevation") { $0.pipeNetworks[networkIndex].structures[structureIndex].rimElevation = v } }))
            NumberField(label: "Rotation (°)", value: Binding(get: { s.rotation }, set: { v in document.mutate("Rotate Structure") { $0.pipeNetworks[networkIndex].structures[structureIndex].rotation = v } }), format: "%.2f")
            Toggle("Override sump", isOn: Binding(get: { s.sumpOverride != nil }, set: { on in document.mutate("Sump Override") { $0.pipeNetworks[networkIndex].structures[structureIndex].sumpOverride = on ? sump : nil } }))
            if s.sumpOverride != nil {
                NumberField(label: "Sump elevation", value: Binding(get: { s.sumpOverride ?? sump }, set: { v in document.mutate("Sump Elevation") { $0.pipeNetworks[networkIndex].structures[structureIndex].sumpOverride = v } }))
            } else {
                LabeledContent("Sump (auto)", value: String(format: "%.3f", sump))
            }
            LabeledContent("Depth", value: String(format: "%.3f", s.rimElevation - sump))
            if let sid = n.referenceSurfaceID ?? document.project.surfaces.first?.id, let surf = document.surface(sid), let z = document.cache.query(for: surf).elevation(at: s.location) {
                LabeledContent("Surface elevation", value: String(format: "%.3f (rim %+.3f)", z, s.rimElevation - z))
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Rim from surface") { commands.setRimFromSurface(networkID: n.id, structureID: s.id) }
            Button("Structure Catalog…") { commands.present(.structureCatalog) }
        }.controlSize(.small)
        if let t = type {
            SectionHeader("Parts (rim down)")
            VStack(alignment: .leading, spacing: 1) {
                ForEach(cat.stack(t, rim: s.rimElevation, sump: sump)) { pl in
                    HStack(spacing: 6) {
                        Text(pl.part.name).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.2f–%.2f", pl.top, pl.bottom)).foregroundStyle(.secondary)
                        Text(String(format: "%.2f%@", pl.height, pl.part.stretches ? "↕" : "")).frame(width: 46, alignment: .trailing)
                    }
                }
            }.font(.system(size: 10, design: .monospaced))
        }
        SectionHeader("Inverts")
        let assigned = n.portAssignments(at: s.id, catalog: cat)
        if assigned.ports.isEmpty && assigned.unassigned.isEmpty {
            Text("This structure type has no inverts; add In/Out ports in the Structure Catalog, or place it on a pipe run.").font(.caption).foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(assigned.ports) { pa in
                let r = pa.connection.flatMap { n.run(id: $0.runID) }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(pa.port.role.rawValue).foregroundStyle(pa.port.role == .inlet ? .green : .orange).frame(width: 26, alignment: .leading)
                        Text(pa.port.name).lineLimit(1)
                        if let r { Button { viewState.selection = .pipe(network: n.id, pipe: r.id) } label: { Text(r.name).foregroundStyle(.blue) }.buttonStyle(.plain) }
                        else { Text("no pipe").foregroundStyle(.secondary) }
                        Spacer()
                        Text("inv").foregroundStyle(.secondary)
                        EditableNumber(value: pa.invert, format: "%.3f") { z in
                            document.mutate("Port Invert") { p in p.pipeNetworks[networkIndex].setPortInvert(structure: s.id, port: pa.port, to: z, catalog: p.structureCatalog) }
                        }.frame(width: 70)
                    }
                    HStack(spacing: 6) {
                        Text(String(format: "port %.0f°, %.2f below rim", pa.port.angle, s.rimElevation - pa.invert))
                        if let c = pa.connection { Text(String(format: "· pipe at %.0f°, %@", c.entranceAngle, document.project.pipeCatalog.type(id: r?.pipeTypeID)?.sizeLabel ?? "")) }
                        if s.portInverts[pa.port.id] != nil, pa.connection == nil {
                            Button("reset") { document.mutate("Reset Port Invert") { $0.pipeNetworks[networkIndex].structures[structureIndex].portInverts[pa.port.id] = nil } }.buttonStyle(.plain).foregroundStyle(.blue)
                        }
                    }.foregroundStyle(.secondary).font(.system(size: 10, design: .monospaced)).padding(.leading, 32)
                }
            }
            ForEach(assigned.unassigned, id: \.self) { c in
                let r = n.run(id: c.runID)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(c.role.rawValue).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
                        Text("no port").foregroundStyle(.secondary)
                        Button { viewState.selection = .pipe(network: n.id, pipe: c.runID) } label: { Text(r?.name ?? "?").foregroundStyle(.blue) }.buttonStyle(.plain)
                        Spacer()
                        Text("inv").foregroundStyle(.secondary)
                        EditableNumber(value: c.invert, format: "%.3f") { z in
                            document.mutate("Connection Invert") { p in
                                if let ri = p.pipeNetworks[networkIndex].runs.firstIndex(where: { $0.id == c.runID }), c.vertexIndex < p.pipeNetworks[networkIndex].runs[ri].points.count { p.pipeNetworks[networkIndex].runs[ri].points[c.vertexIndex].z = z }
                            }
                        }.frame(width: 70)
                    }
                    Text(String(format: "pipe at %.0f° · add a matching In/Out in the catalog", c.entranceAngle)).foregroundStyle(.secondary).font(.system(size: 10, design: .monospaced)).padding(.leading, 32)
                }
            }
        }.font(.system(size: 11, design: .monospaced))
        if assigned.ports.contains(where: { $0.connection != nil }) {
            Button("Reset inverts to catalog depths") {
                document.mutate("Catalog Inverts") { p in
                    for pa in assigned.ports where pa.connection != nil { p.pipeNetworks[networkIndex].setPortInvert(structure: s.id, port: pa.port, to: s.rimElevation - pa.port.depthBelowRim, catalog: p.structureCatalog) }
                }
            }.controlSize(.small)
        }
    }
}

struct PipeRunEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let networkIndex: Int
    let runIndex: Int

    var body: some View {
        let n = document.project.pipeNetworks[networkIndex]
        let r = n.runs[runIndex]
        let cat = document.project.pipeCatalog
        let t = cat.type(id: r.pipeTypeID)
        let metric = document.project.linearUnit.isMetric
        let slopes = r.slopes()
        let stations = r.asFeatureLine.stations()
        SectionHeader("Pipe Run")
        Form {
            TextField("Name", text: Binding(get: { r.name }, set: { v in document.mutate("Rename Pipe Run") { $0.pipeNetworks[networkIndex].runs[runIndex].name = v } }))
            TextField("Description", text: Binding(get: { r.description }, set: { v in document.mutate("Pipe Run Description") { $0.pipeNetworks[networkIndex].runs[runIndex].description = v } }))
            Picker("Pipe type", selection: Binding(get: { r.pipeTypeID }, set: { v in document.mutate("Pipe Type") { $0.pipeNetworks[networkIndex].runs[runIndex].pipeTypeID = v } })) {
                ForEach(cat.types) { Text($0.name).tag($0.id) }
            }
            if let t {
                LabeledContent("Inside / wall", value: String(format: "%.3f / %.3f", t.innerDiameter, t.wallThickness))
                LabeledContent("Outside", value: String(format: "%.3f %@", t.outerDiameter, t.shape.rawValue.lowercased()))
                LabeledContent("Service", value: "\(t.service), \(t.material)")
            }
            LabeledContent("Length (plan / slope)", value: String(format: "%.3f / %.3f", r.length, r.slopeLength))
            LabeledContent("Inverts", value: String(format: "%.3f → %.3f", r.points.first?.z ?? 0, r.points.last?.z ?? 0))
            LabeledContent("Slope range", value: String(format: "%.2f%% to %.2f%%", slopes.min() ?? 0, slopes.max() ?? 0))
            if let t, let smin = slopes.min(), let cap = PipeGeometry.manningCapacity(type: t, slopePercent: smin, metric: metric) {
                LabeledContent("Capacity (flattest)", value: String(format: "%.3f %@/s", cap, metric ? "m³" : "ft³"))
            }
            if let t, let sid = n.referenceSurfaceID ?? document.project.surfaces.first?.id, let surf = document.surface(sid) {
                let cover = PipeGeometry.cover(r, type: t, surface: document.cache.query(for: surf)).compactMap { $0 }
                if let lo = cover.min() { LabeledContent("Minimum cover", value: String(format: "%.3f%@", lo, lo < n.defaultCover ? " ⚠︎" : "")) }
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Elevation Editor…") { commands.present(.pipeRunElevations(network: n.id, run: r.id)) }
                Button("Inverts from Surface") { commands.setRunElevationsFromSurface(networkID: n.id, runID: r.id) }
            }
            HStack {
                Button("Insert Node") { commands.run("INSERTNODE") }
                Button("Reverse") { document.mutate("Reverse Pipe Run") { $0.pipeNetworks[networkIndex].runs[runIndex].points.reverse() } }
            }
        }.controlSize(.small)
        SectionHeader("Vertices (inverts)")
        VStack(alignment: .leading, spacing: 4) {
            ForEach(r.points.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text("\(i + 1)").frame(width: 16, alignment: .trailing)
                        Text(StationFormatter(unit: document.project.linearUnit).string(for: stations[i])).frame(width: 64, alignment: .leading)
                        Text("inv").foregroundStyle(.secondary)
                        EditableNumber(value: r.points[i].z, format: "%.3f") { z in document.mutate("Edit Invert") { $0.pipeNetworks[networkIndex].runs[runIndex].points[i].z = z } }.frame(width: 70)
                        if i < slopes.count { Text(String(format: "%.2f%%", slopes[i])).foregroundStyle(.secondary) }
                    }
                    HStack(spacing: 4) {
                        Text("E").foregroundStyle(.secondary)
                        EditableNumber(value: r.points[i].x, format: "%.3f") { v in document.mutate("Move Vertex") { $0.pipeNetworks[networkIndex].moveVertex(run: r.id, index: i, to: Point2D(x: v, y: r.points[i].y)) } }.frame(width: 92)
                        Text("N").foregroundStyle(.secondary)
                        EditableNumber(value: r.points[i].y, format: "%.3f") { v in document.mutate("Move Vertex") { $0.pipeNetworks[networkIndex].moveVertex(run: r.id, index: i, to: Point2D(x: r.points[i].x, y: v)) } }.frame(width: 92)
                        if let s = n.structure(at: r.points[i].plan) {
                            Button { viewState.selection = .structure(network: n.id, structure: s.id) } label: { Text(s.name).foregroundStyle(.blue) }.buttonStyle(.plain)
                        }
                    }.font(.system(size: 10, design: .monospaced)).padding(.leading, 22)
                }
            }
        }.font(.system(size: 11, design: .monospaced))
    }
}
