import SwiftUI
import CivilCore

/// The Properties palette: edits the selected object. Each editor commits on
/// submit so every change is a single undo step.
struct InspectorView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Properties").font(.caption).fontWeight(.semibold); Spacer() }
                .padding(.horizontal, 8).frame(height: 20).background(.bar)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                    if viewState.selection != nil || !viewState.selectedRefs.isEmpty {
                        Text("Every field here is editable: click it, type, then press Return or click elsewhere. Each change is one undo step.").font(.caption2).foregroundStyle(.tertiary).padding(.top, 8)
                    }
                }
                    .padding(10)
            }
            .textFieldStyle(.roundedBorder)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private var content: some View {
        if viewState.activeCropBox != nil, commands.editedCropBox != nil {
            CropBoxEditor(document: document, viewState: viewState, commands: commands)
        } else if viewState.selectedRefs.count > 1 {
            MultiSelectionEditor(document: document, viewState: viewState, engine: document.engine)
        } else {
            single
        }
    }

    @ViewBuilder private var single: some View {
        switch viewState.selection {
        case nil:
            Text("Nothing selected").foregroundStyle(.secondary)
            Text("Click an object in the plan view (shift adds, drag a window: left→right inside, right→left crossing) or pick it in the Toolspace. ⌥-drag or middle-drag pans, scroll/pinch zooms. Type commands on the command line.").font(.caption).foregroundStyle(.secondary)
        case .entity(let id):
            if let i = document.project.entityIndex(id) { EntityEditor(document: document, engine: document.engine, index: i) }
        case .block(let id):
            if let i = document.project.blockIndex(id) { BlockDefinitionEditor(document: document, commands: commands, index: i) }
        case .xref(let id):
            if let i = document.project.xrefIndex(id) { XrefEditor(document: document, commands: commands, index: i) }
        case .pdfUnderlay(let id):
            if let i = document.project.pdfUnderlayIndex(id) { PdfUnderlayEditor(document: document, commands: commands, index: i) }
        case .pointCloud(let id):
            if let i = document.project.pointCloudIndex(id) { PointCloudEditor(document: document, commands: commands, index: i) }
        case .point(let id):
            if let i = document.project.points.firstIndex(where: { $0.id == id }) { PointEditor(document: document, index: i) }
        case .pointGroup(let id):
            if let i = document.project.pointGroups.firstIndex(where: { $0.id == id }) { PointGroupEditor(document: document, index: i) }
        case .surface(let id):
            if let i = document.surfaceIndex(id) { SurfaceEditor(document: document, commands: commands, index: i) }
            else if let s = document.derivedSurfaces.first(where: { $0.id == id }) { DerivedSurfaceSummary(document: document, commands: commands, surface: s) }
        case .alignment(let id):
            if let i = document.alignmentIndex(id) { AlignmentEditor(document: document, viewState: viewState, commands: commands, index: i) }
        case .profile(let aid, let pid):
            if let ai = document.alignmentIndex(aid), let pi = document.project.alignments[ai].profiles.firstIndex(where: { $0.id == pid }) {
                ProfileEditor(document: document, alignmentIndex: ai, profileIndex: pi)
            }
        case .sampleLineGroup(let aid, let gid):
            if let ai = document.alignmentIndex(aid), let gi = document.project.alignments[ai].sampleLineGroups.firstIndex(where: { $0.id == gid }) {
                SampleLineGroupEditor(document: document, viewState: viewState, alignmentIndex: ai, groupIndex: gi)
            }
        case .site(let id):
            if let i = document.siteIndex(id) { SiteEditor(document: document, viewState: viewState, index: i) }
        case .parcel(let sid, let pid):
            if let si = document.siteIndex(sid), let pi = document.project.sites[si].parcels.firstIndex(where: { $0.id == pid }) {
                ParcelEditor(document: document, viewState: viewState, commands: commands, siteIndex: si, parcelIndex: pi)
            }
        case .featureLine(let sid, let lid):
            if let si = document.siteIndex(sid), let li = document.project.sites[si].featureLines.firstIndex(where: { $0.id == lid }) {
                FeatureLineEditor(document: document, viewState: viewState, commands: commands, siteIndex: si, lineIndex: li)
            }
        case .gradingGroup(let sid, let gid):
            if let si = document.siteIndex(sid), let gi = document.project.sites[si].gradingGroups.firstIndex(where: { $0.id == gid }) {
                GradingGroupEditor(document: document, viewState: viewState, commands: commands, siteIndex: si, groupIndex: gi)
            }
        case .assembly(let id):
            if let i = document.assemblyIndex(id) { AssemblyEditor(document: document, commands: commands, index: i) }
        case .corridor(let id):
            if let i = document.corridorIndex(id) { CorridorEditor(document: document, viewState: viewState, commands: commands, index: i) }
        case .hardscape(let id):
            if let m = commands.hardscapeModel(id) { HardscapeSummary(document: document, commands: commands, model: m) }
        case .pipeNetwork(let id):
            if let i = document.networkIndex(id) { PipeNetworkEditor(document: document, viewState: viewState, commands: commands, index: i) }
        case .structure(let nid, let sid):
            if let ni = document.networkIndex(nid), let si = document.project.pipeNetworks[ni].structures.firstIndex(where: { $0.id == sid }) {
                StructureEditor(document: document, viewState: viewState, commands: commands, networkIndex: ni, structureIndex: si)
            }
        case .pipe(let nid, let pid):
            if let ni = document.networkIndex(nid), let ri = document.project.pipeNetworks[ni].runs.firstIndex(where: { $0.id == pid }) {
                PipeRunEditor(document: document, viewState: viewState, commands: commands, networkIndex: ni, runIndex: ri)
            }
        }
    }
}

// MARK: - Helpers

struct NumberField: View {
    let label: String
    @Binding var value: Double
    var format: String = "%.3f"
    var onCommit: () -> Void = {}
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .monospaced))
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, f in if !f { commit() } }
                .onAppear { text = String(format: format, value) }
                .onChange(of: value) { _, v in if !focused { text = String(format: format, v) } }
                // Apply as you type (a valid number differing from the value), so the
                // edit lands whether you press Return, Tab or click elsewhere.
                // Only what was typed is an edit. The text the field was given to show is the value rounded
                // for display: written back, it would round the value itself (and add an undo step) every
                // time the value changed underneath, or the field was clicked through.
                .onChange(of: text) { _, t in
                    if t != shown, let v = Double(t.replacingOccurrences(of: ",", with: "")), abs(v - value) > 1e-12 { value = v; onCommit() }
                }
        }
    }

    /// The value as the field shows it.
    private var shown: String { String(format: format, value) }

    private func commit() {
        if text != shown, let v = Double(text.replacingOccurrences(of: ",", with: "")), v != value { value = v; onCommit() }
        else { text = shown }
    }
}

struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 4) }
}

// MARK: - Point

struct PointEditor: View {
    @ObservedObject var document: ProjectDocument
    let index: Int

    var body: some View {
        let p = document.project.points[index]
        SectionHeader("COGO Point \(p.number)")
        Form {
            NumberField(label: "Point number", value: Binding(get: { Double(p.number) }, set: { v in document.mutate("Renumber Point") { $0.points[index].number = Int(v) } }), format: "%.0f")
            NumberField(label: "Easting", value: Binding(get: { p.easting }, set: { v in document.mutate("Edit Point") { $0.points[index].location.x = v } }))
            NumberField(label: "Northing", value: Binding(get: { p.northing }, set: { v in document.mutate("Edit Point") { $0.points[index].location.y = v } }))
            NumberField(label: "Elevation", value: Binding(get: { p.elevation }, set: { v in document.mutate("Edit Point") { $0.points[index].location.z = v } }))
            TextField("Raw description", text: Binding(get: { p.rawDescription }, set: { v in document.mutate("Edit Point") { $0.points[index].rawDescription = v } }))
            TextField("Full description", text: Binding(get: { p.fullDescription }, set: { v in document.mutate("Edit Point") { $0.points[index].fullDescription = v } }))
            Picker("Layer", selection: Binding(get: { p.layer }, set: { v in document.mutate("Point Layer") { $0.points[index].layer = v } })) {
                Text("Default").tag("")
                ForEach(document.project.layers) { l in Text(l.name).tag(l.name) }
            }
            PointStylePickers(document: document, unset: "Group or default", styleID: p.pointStyleID, labelStyleID: p.labelStyleID,
                              setStyle: { v in document.mutate("Point Style") { $0.points[index].pointStyleID = v } },
                              setLabel: { v in document.mutate("Point Label Style") { $0.points[index].labelStyleID = v } })
        }
        .formStyle(.grouped).scrollDisabled(true)
        Button("Point Display…") { document.commands.present(.pointDisplay) }.controlSize(.small)
        Button("Apply description keys to this point") { document.mutate("Apply Description Keys") { $0.applyDescriptionKeys(to: [p.id]) } }.controlSize(.small)
        Text("Member of: " + document.project.pointGroups.filter { $0.contains(p) }.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - Point group

struct PointGroupEditor: View {
    @ObservedObject var document: ProjectDocument
    let index: Int
    @State private var pattern = ""

    var body: some View {
        let g = document.project.pointGroups[index]
        SectionHeader("Point Group")
        Form {
            TextField("Name", text: Binding(get: { g.name }, set: { v in document.mutate("Rename Point Group") { $0.pointGroups[index].name = v } })).disabled(g.includeAll)
            if !g.includeAll {
                TextField("Raw description matches", text: $pattern, prompt: Text("e.g. GRND*"))
                    .onAppear { pattern = g.descriptionPattern ?? "" }
                    .onSubmit { document.mutate("Edit Point Group Query") { $0.pointGroups[index].descriptionPattern = pattern.isEmpty ? nil : pattern } }
                LabeledContent("Explicit points", value: "\(g.explicitPointNumbers.count)")
            }
            LabeledContent("Members", value: "\(g.members(in: document.project.points).count)")
            PointStylePickers(document: document, unset: "Not set", styleID: g.pointStyleID, labelStyleID: g.labelStyleID,
                              setStyle: { v in document.mutate("Point Group Style") { $0.pointGroups[index].pointStyleID = v } },
                              setLabel: { v in document.mutate("Point Group Label Style") { $0.pointGroups[index].labelStyleID = v } })
        }
        .formStyle(.grouped).scrollDisabled(true)
        if !g.includeAll { Text("Point groups in Civil 3D are query-based; the description wildcard above and the imported-point list together define membership.").font(.caption).foregroundStyle(.secondary) }
        Button("New point group") {
            let ng = PointGroup(name: document.project.uniqueName("Point Group", existing: document.project.pointGroups.map(\.name)), descriptionPattern: "*")
            document.mutate("Create Point Group") { $0.pointGroups.append(ng) }
            document.viewState.selection = .pointGroup(ng.id)
        }
    }
}

// MARK: - Surface

struct SurfaceEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let index: Int

    var body: some View {
        let s = document.project.surfaces[index]
        SectionHeader("TIN Surface")
        Form {
            TextField("Name", text: Binding(get: { s.name }, set: { v in document.mutate("Rename Surface") { $0.surfaces[index].name = v } }))
            TextField("Description", text: Binding(get: { s.description }, set: { v in document.mutate("Edit Surface") { $0.surfaces[index].description = v } }))
            NumberField(label: "Major contour interval", value: Binding(get: { s.majorContourInterval }, set: { v in document.mutate("Contour Interval") { $0.surfaces[index].majorContourInterval = max(v, 0.01) } }), format: "%.2f")
            NumberField(label: "Minor contour interval", value: Binding(get: { s.minorContourInterval }, set: { v in document.mutate("Contour Interval") { $0.surfaces[index].minorContourInterval = max(v, 0.01) } }), format: "%.2f")
            NumberField(label: "Max triangle length", value: Binding(get: { s.maximumTriangleLength ?? 0 }, set: { v in document.mutate("Surface Build Option") { $0.surfaces[index].maximumTriangleLength = v > 0 ? v : nil } }), format: "%.1f")
        }
        .formStyle(.grouped).scrollDisabled(true)
        if let st = s.statistics() {
            SectionHeader("Statistics")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                stat("Points", "\(st.pointCount)"); stat("Triangles", "\(st.triangleCount)")
                stat("Min elevation", String(format: "%.3f", st.minimumElevation)); stat("Max elevation", String(format: "%.3f", st.maximumElevation))
                stat("Mean elevation", String(format: "%.3f", st.meanElevation))
                stat("2D area", String(format: "%.2f", st.area2D)); stat("3D area", String(format: "%.2f", st.area3D))
                stat("Max triangle length", String(format: "%.2f", st.maximumTriangleLength))
            }.font(.system(size: 11, design: .monospaced))
        }
        HStack {
            Button("Rebuild") { commands.rebuildSurface(s.id) }.disabled(!s.isRebuildable)
            Button("Properties…") { commands.present(.surfaceProperties(s.id)) }
        }.controlSize(.small)
        SectionHeader("Definition")
        if s.definition.isEmpty { Text("Imported TIN with no definition. Add point groups, selected points, superlines (breaklines) or drawing objects below; the surface then rebuilds from them.").font(.caption).foregroundStyle(.secondary) }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(s.definition) { item in
                HStack(spacing: 4) {
                    Image(systemName: { if case .breakline = item { return "scribble" }; if case .entityBreakline = item { return "line.diagonal" }; return "circle.grid.3x3" }()).foregroundStyle(.secondary).frame(width: 14)
                    Text(commands.describe([item])).lineLimit(1)
                    Spacer()
                    Button { commands.removeFromSurface(s.id, item: item) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
        }.font(.system(size: 11))
        let sel = commands.definitionFromSelection()
        HStack {
            Button("Add selection (\(sel.count))") { commands.addToSurface(s.id, items: sel) }.disabled(sel.isEmpty)
            Menu("Add point group") {
                ForEach(document.project.pointGroups) { g in Button(g.name) { commands.addToSurface(s.id, items: [.pointGroup(g.id)]) } }
            }.frame(width: 130)
        }.controlSize(.small)
    }

    private func stat(_ k: String, _ v: String) -> some View { GridRow { Text(k).foregroundStyle(.secondary); Text(v) } }
}

/// A surface worked out from another object (a hardscape's finish surface, finish grade or subgrade, a
/// corridor's or a grading's surface): what it comes from and its statistics. It is changed by changing the
/// object it follows; Extract makes a surface of its own from it.
struct DerivedSurfaceSummary: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let surface: TinSurface

    /// The hardscape and level a surface belongs to, when it is one of a hardscape's.
    private var paving: (hardscape: Hardscape, level: HardscapeLevel)? {
        for h in document.project.hardscapes { for l in h.listedLevels where h.surfaceID(l) == surface.id { return (h, l) } }
        return nil
    }

    var body: some View {
        let s = surface, p = document.project, u = p.linearUnit
        let off = p.isOff(s.id)
        SectionHeader("TIN Surface")
        VStack(alignment: .leading, spacing: 8) {
            Text(s.name).font(.headline)
            if let (h, level) = paving {
                Text("\(level.label) of the hardscape \(h.name): \(level.meaning).").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    stat("Hardscape", h.name)
                    stat("Pavement section", h.section.name)
                    stat("Level", level.label)
                    stat("Below finish surface", level == .finishSurface ? "at it" : ReportDocument.thickness(level.depth(in: h.section), u))
                    if level != .finishSurface, !h.section.hasBase { stat("Base", "none: finish grade is at subgrade") }
                    stat("Shown", off ? "no (its eye is off)" : "yes")
                }.font(.system(size: 11))
            } else {
                Text(s.description.isEmpty ? "Worked out from another object." : s.description).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("It follows the object it comes from, so it is not edited here. Extract makes a surface of its own from it as it is now.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let st = s.statistics() {
            SectionHeader("Statistics")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                stat("Points", "\(st.pointCount)"); stat("Triangles", "\(st.triangleCount)")
                stat("Min elevation", String(format: "%.3f", st.minimumElevation)); stat("Max elevation", String(format: "%.3f", st.maximumElevation))
                stat("Mean elevation", String(format: "%.3f", st.meanElevation))
                stat("2D area", String(format: "%.2f", st.area2D)); stat("3D area", String(format: "%.2f", st.area3D))
                stat("Max triangle length", String(format: "%.2f", st.maximumTriangleLength))
                stat("Contour interval", String(format: "%g and %g %@", s.minorContourInterval, s.majorContourInterval, u.abbreviation))
            }.font(.system(size: 11, design: .monospaced))
        }
        VStack(alignment: .leading, spacing: 6) {
            if let (h, _) = paving {
                HStack {
                    Button("Hardscape…") { commands.present(.hardscape(HardscapeDraft(id: h.id))) }.help("Opens the hardscape this surface follows")
                    Button("Surfaces…") { commands.present(.hardscapeSurfaces(h.id)) }.help("Which of the hardscape's levels are surfaces")
                }
            }
            HStack {
                if paving != nil { Button(off ? "Show" : "Hide") { commands.setHidden([s.id], !off, what: "Surface \(s.name)") } }
                Button("Extract") { commands.extractSurface(s) }.help("Makes a surface of its own from this one as it is now; it no longer follows the object")
            }
        }.controlSize(.small)
    }

    private func stat(_ k: String, _ v: String) -> some View { GridRow { Text(k).foregroundStyle(.secondary); Text(v) } }
}

// MARK: - Alignment

struct AlignmentEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let index: Int
    @State private var pisExpanded = false

    var body: some View {
        let a = document.project.alignments[index]
        let g = document.cache.geometry(for: a)
        let _ = { if a.importedEntities == nil && !pisExpanded && a.pis.count < 40 { DispatchQueue.main.async { pisExpanded = true } } }()
        let f = StationFormatter(unit: document.project.linearUnit)
        SectionHeader("Alignment")
        Form {
            TextField("Name", text: Binding(get: { a.name }, set: { v in document.mutate("Rename Alignment") { $0.alignments[index].name = v } }))
            Picker("Type", selection: Binding(get: { a.kind }, set: { v in document.mutate("Alignment Type") { $0.alignments[index].kind = v } })) {
                ForEach(Alignment.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            NumberField(label: "Starting station", value: Binding(get: { a.startingStation }, set: { v in document.mutate("Starting Station") { $0.alignments[index].startingStation = v } }))
            NumberField(label: "Default curve radius", value: Binding(get: { a.defaultCurveRadius }, set: { v in document.mutate("Default Radius") { $0.alignments[index].defaultCurveRadius = v } }), format: "%.2f")
            NumberField(label: "Major station interval", value: Binding(get: { a.majorStationInterval }, set: { v in document.mutate("Station Interval") { $0.alignments[index].majorStationInterval = max(v, 1) } }), format: "%.0f")
            NumberField(label: "Minor station interval", value: Binding(get: { a.minorStationInterval }, set: { v in document.mutate("Station Interval") { $0.alignments[index].minorStationInterval = max(v, 1) } }), format: "%.0f")
            LabeledContent("Length", value: String(format: "%.3f", g.length))
            LabeledContent("End station", value: f.string(for: g.endStation))
            LabeledContent("Entities", value: "\(g.entities.count)")
        }
        .formStyle(.grouped).scrollDisabled(true)
        if !g.warnings.isEmpty { Text(g.warnings.joined(separator: "\n")).font(.caption).foregroundStyle(.orange) }

        if a.importedEntities != nil {
            Text("Imported geometry (\(g.entities.count) entities, incl. compound curves/spiral chords). Editing a PI re-solves the layout from PIs.").font(.caption).foregroundStyle(.secondary)
        }
        DisclosureGroup(isExpanded: $pisExpanded) {
        VStack(spacing: 2) {
            ForEach(Array(a.pis.enumerated()), id: \.offset) { i, pi in
                HStack(spacing: 6) {
                    Text("\(i + 1)").frame(width: 20, alignment: .trailing).foregroundStyle(.secondary)
                    NumberField(label: "E", value: Binding(get: { pi.location.x }, set: { v in document.mutate("Move PI") { $0.alignments[index].editPIs { $0[i].location.x = v } } }))
                    NumberField(label: "N", value: Binding(get: { pi.location.y }, set: { v in document.mutate("Move PI") { $0.alignments[index].editPIs { $0[i].location.y = v } } }))
                    if i > 0 && i < a.pis.count - 1 {
                        NumberField(label: "R", value: Binding(get: { pi.radius ?? 0 }, set: { v in document.mutate("Curve Radius") { $0.alignments[index].editPIs { $0[i].radius = v > 0 ? v : nil } } }), format: "%.1f")
                    } else {
                        Spacer().frame(width: 70)
                    }
                    Button { document.mutate("Delete PI") { $0.alignments[index].editPIs { $0.remove(at: i) } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }
        .font(.system(size: 11))
        } label: { SectionHeader("PIs (\(a.pis.count))") }
        HStack {
            Button("Continue layout") { viewState.tool = .alignmentLayout(alignmentID: a.id); viewState.log("Click in the plan view to add PIs; Return to finish.") }
            Button("Report…") { commands.present(.alignmentProperties(a.id)) }
        }
        SectionHeader("Profiles")
        if a.profiles.isEmpty { Text("None. Use Home ▸ Profile.").font(.caption).foregroundStyle(.secondary) }
        ForEach(a.profiles) { p in
            Button { viewState.selection = .profile(alignment: a.id, profile: p.id) } label: {
                Label(p.name, systemImage: p.kind == .surface ? "waveform.path.ecg" : "chart.line.uptrend.xyaxis")
            }.buttonStyle(.link)
        }
    }
}

// MARK: - Profile

struct ProfileEditor: View {
    @ObservedObject var document: ProjectDocument
    let alignmentIndex: Int
    let profileIndex: Int

    var body: some View {
        let a = document.project.alignments[alignmentIndex]
        let p = a.profiles[profileIndex]
        SectionHeader(p.kind == .surface ? "Surface Profile" : "Layout Profile")
        Form {
            TextField("Name", text: Binding(get: { p.name }, set: { v in document.mutate("Rename Profile") { $0.alignments[alignmentIndex].profiles[profileIndex].name = v } }))
            if p.kind == .surface {
                LabeledContent("Samples", value: "\(p.samples.count)")
                if let lo = p.samples.map(\.elevation).min(), let hi = p.samples.map(\.elevation).max() {
                    LabeledContent("Elevation range", value: String(format: "%.3f – %.3f", lo, hi))
                }
                if let s = document.surface(p.sourceSurfaceID) {
                    LabeledContent("Surface", value: s.name)
                    Button("Update from surface") {
                        let fresh = ProfileGeometry.surfaceProfile(alignment: a, surface: s, interval: 1)
                        document.mutate("Update Profile") { $0.alignments[alignmentIndex].profiles[profileIndex].samples = fresh.samples }
                    }
                }
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
        if p.kind == .layout {
            SectionHeader("PVIs (\(p.pvis.count))")
            Text("Station · Elevation · Curve length").font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 2) {
                ForEach(Array(p.pvis.enumerated()), id: \.offset) { i, pvi in
                    HStack(spacing: 6) {
                        Text("\(i + 1)").frame(width: 20, alignment: .trailing).foregroundStyle(.secondary)
                        NumberField(label: "", value: Binding(get: { pvi.station }, set: { v in document.mutate("Edit PVI") { $0.alignments[alignmentIndex].profiles[profileIndex].pvis[i].station = v } }), format: "%.2f")
                        NumberField(label: "", value: Binding(get: { pvi.elevation }, set: { v in document.mutate("Edit PVI") { $0.alignments[alignmentIndex].profiles[profileIndex].pvis[i].elevation = v } }), format: "%.3f")
                        NumberField(label: "", value: Binding(get: { pvi.curveLength }, set: { v in document.mutate("Edit PVI") { $0.alignments[alignmentIndex].profiles[profileIndex].pvis[i].curveLength = max(0, v) } }), format: "%.1f")
                        Button { document.mutate("Delete PVI") { $0.alignments[alignmentIndex].profiles[profileIndex].pvis.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
            }
            .font(.system(size: 11))
            Button("Insert PVI") {
                document.mutate("Insert PVI") { proj in
                    var pvis = proj.alignments[alignmentIndex].profiles[profileIndex].pvis.sorted { $0.station < $1.station }
                    let g = AlignmentGeometry(alignment: proj.alignments[alignmentIndex])
                    let station: Double
                    let elevation: Double
                    if pvis.count >= 2 {
                        // Insert between the two longest-spaced PVIs.
                        var bestGap = 0, bestI = 0
                        for i in 0..<(pvis.count - 1) where Int(pvis[i + 1].station - pvis[i].station) > bestGap { bestGap = Int(pvis[i + 1].station - pvis[i].station); bestI = i }
                        station = (pvis[bestI].station + pvis[bestI + 1].station) / 2
                        elevation = (pvis[bestI].elevation + pvis[bestI + 1].elevation) / 2
                    } else {
                        station = g.endStation; elevation = pvis.first?.elevation ?? 0
                    }
                    pvis.append(ProfilePVI(station: station, elevation: elevation, curveLength: 0))
                    proj.alignments[alignmentIndex].profiles[profileIndex].pvis = pvis.sorted { $0.station < $1.station }
                }
            }
            if let eg = a.profiles.first(where: { $0.kind == .surface }) {
                SectionHeader("Cut / fill against \(eg.name)")
                let diffs = p.pvis.compactMap { pvi -> (Double, Double)? in
                    guard let z = ProfileGeometry.elevation(of: eg, at: pvi.station) else { return nil }
                    return (pvi.station, pvi.elevation - z)
                }
                let f = StationFormatter(unit: document.project.linearUnit)
                ForEach(Array(diffs.enumerated()), id: \.offset) { _, d in
                    Text("\(f.string(for: d.0)): \(d.1 >= 0 ? "fill" : "cut") \(abs(d.1), specifier: "%.3f")").font(.system(size: 11, design: .monospaced))
                }
            }
        }
    }
}

// MARK: - Sample line group / sections

struct SampleLineGroupEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    let alignmentIndex: Int
    let groupIndex: Int

    var body: some View {
        let a = document.project.alignments[alignmentIndex]
        let g = a.sampleLineGroups[groupIndex]
        let geom = document.cache.geometry(for: a)
        let stations = ProfileGeometry.sampleStations(group: g, alignment: geom)
        let f = StationFormatter(unit: document.project.linearUnit)
        SectionHeader("Sample Line Group")
        Form {
            TextField("Name", text: Binding(get: { g.name }, set: { v in document.mutate("Rename Group") { $0.alignments[alignmentIndex].sampleLineGroups[groupIndex].name = v } }))
            NumberField(label: "Station interval", value: Binding(get: { g.stationInterval }, set: { v in document.mutate("Sample Interval") { $0.alignments[alignmentIndex].sampleLineGroups[groupIndex].stationInterval = max(v, 0.5) } }), format: "%.1f")
            NumberField(label: "Left swath", value: Binding(get: { g.leftSwath }, set: { v in document.mutate("Swath") { $0.alignments[alignmentIndex].sampleLineGroups[groupIndex].leftSwath = max(v, 0) } }), format: "%.1f")
            NumberField(label: "Right swath", value: Binding(get: { g.rightSwath }, set: { v in document.mutate("Swath") { $0.alignments[alignmentIndex].sampleLineGroups[groupIndex].rightSwath = max(v, 0) } }), format: "%.1f")
            LabeledContent("Sample lines", value: "\(stations.count)")
        }
        .formStyle(.grouped).scrollDisabled(true)
        SectionHeader("Section View")
        Picker("Station", selection: Binding(get: { viewState.sectionStation ?? stations.first ?? 0 }, set: { viewState.sectionStation = $0 })) {
            ForEach(stations, id: \.self) { Text(f.string(for: $0)).tag($0) }
        }
        let station = viewState.sectionStation ?? stations.first ?? 0
        let sections: [(TinSurface, [SectionSample])] = g.surfaceIDs.compactMap { sid in
            guard let s = document.surface(sid) else { return nil }
            return (s, ProfileGeometry.section(alignment: geom, surface: document.cache.query(for: s), station: station, leftSwath: g.leftSwath, rightSwath: g.rightSwath, interval: max(0.25, (g.leftSwath + g.rightSwath) / 200)))
        }
        let cloudPoints: [(Double, Double, Color)] = {
            guard let (c0, dir) = geom.point(at: station) else { return [] }
            let right = Vector2D(dx: dir.dy, dy: -dir.dx)
            let a0 = c0 + right * (-g.leftSwath), b0 = c0 + right * g.rightSwath
            var out: [(Double, Double, Color)] = []
            for (c, _) in document.pointClouds.visible() {
                for pt in document.pointClouds.sectionPoints(in: c, from: a0, to: b0, halfWidth: viewState.sectionCloudThickness / 2) {
                    let col: Color = c.style.colorMode == .scan ? Color(red: Double(pt.rgb.0) / 255, green: Double(pt.rgb.1) / 255, blue: Double(pt.rgb.2) / 255) : .gray
                    out.append((-g.leftSwath + pt.offset, pt.z, col))
                }
            }
            return out
        }()
        SectionPlot(sections: sections, cloud: cloudPoints, left: g.leftSwath, right: g.rightSwath, exaggeration: viewState.profileExaggeration / 5)
            .frame(height: 160)
        if !document.project.pointClouds.isEmpty {
            NumberField(label: "Point cloud slab thickness", value: Binding(get: { viewState.sectionCloudThickness }, set: { viewState.sectionCloudThickness = max(0.05, $0) }), format: "%.2f")
            Text("\(cloudPoints.count) cloud points within the slab.").font(.caption).foregroundStyle(.secondary)
        }
        if g.surfaceIDs.isEmpty { Text("No surfaces sampled. Re-create the group with surfaces selected.").font(.caption).foregroundStyle(.secondary) }
    }
}

struct SectionPlot: View {
    let sections: [(TinSurface, [SectionSample])]
    var cloud: [(Double, Double, Color)] = []
    let left: Double
    let right: Double
    let exaggeration: Double

    var body: some View {
        Canvas { ctx, size in
            let all = sections.flatMap { $0.1 }
            let zs = all.map(\.elevation) + cloud.map { $0.1 }
            guard let zmin = zs.min(), let zmax = zs.max() else {
                ctx.draw(Text("No section data at this station").font(.caption).foregroundColor(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let pad: CGFloat = 8
            let w = size.width - 2 * pad, h = size.height - 2 * pad
            let span = max(left + right, 1)
            let zspan = max(zmax - zmin, span / max(exaggeration, 0.1) * h / w)
            let zc = (zmin + zmax) / 2
            func pt(_ s: SectionSample) -> CGPoint {
                CGPoint(x: pad + CGFloat((s.offset + left) / span) * w, y: pad + h - CGFloat((s.elevation - (zc - zspan / 2)) / zspan) * h)
            }
            // Centerline.
            let cx = pad + CGFloat(left / span) * w
            ctx.stroke(Path { p in p.move(to: CGPoint(x: cx, y: pad)); p.addLine(to: CGPoint(x: cx, y: pad + h)) }, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            // Point cloud slab first, under the surface lines.
            for (off, z, col) in cloud {
                let q = pt(SectionSample(offset: off, elevation: z))
                ctx.fill(Path(CGRect(x: q.x - 0.75, y: q.y - 0.75, width: 1.5, height: 1.5)), with: .color(col))
            }
            let colors: [Color] = [.green, .blue, .orange, .purple]
            for (i, (s, samples)) in sections.enumerated() {
                guard let f = samples.first else { continue }
                var path = Path(); path.move(to: pt(f))
                for smp in samples.dropFirst() { path.addLine(to: pt(smp)) }
                ctx.stroke(path, with: .color(colors[i % colors.count]), lineWidth: 1.5)
                ctx.draw(Text(s.name).font(.system(size: 9)).foregroundColor(colors[i % colors.count]), at: CGPoint(x: pad + 30, y: pad + 8 + CGFloat(i) * 12))
            }
            ctx.draw(Text(String(format: "%.2f", zmax)).font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: size.width - 24, y: pad + 6))
            ctx.draw(Text(String(format: "%.2f", zmin)).font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: size.width - 24, y: size.height - pad - 6))
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// The Properties of a hardscape: what it is made of and what it comes to, with the way into its dialogs.
/// The superlines a hardscape is built on, edited where the hardscape is being looked at. The hardscape is
/// worked out from its lines as they are, so each number typed here moves it at once: its slopes, its
/// volumes and the warnings above follow, in the plan view and the 3D view too.
struct HardscapeLinesEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let hardscape: Hardscape
    /// The lines whose vertices are showing; nil until one is opened or shut, when the edge is.
    @State private var opened: Set<UUID>?
    @State private var delta = 0.0

    private struct Item: Identifiable {
        let id: UUID
        let role: String
        let ref: SuperlineRef
    }

    /// Each line once, by what it does first: the edge, grade breaks, islands, then lines that carry a curb.
    private var items: [Item] {
        var out: [Item] = [], seen = Set<UUID>()
        func add(_ role: String, _ r: SuperlineRef) { if seen.insert(r.line).inserted { out.append(Item(id: r.line, role: role, ref: r)) } }
        add("Edge", hardscape.perimeter)
        for (i, r) in hardscape.gradeBreaks.enumerated() { add(hardscape.gradeBreaks.count > 1 ? "Grade break \(i + 1)" : "Grade break", r) }
        for (i, r) in hardscape.islands.enumerated() { add(hardscape.islands.count > 1 ? "Island \(i + 1)" : "Island", r) }
        for e in hardscape.edges { if let r = e.line { add(e.section.kind.label, r) } }
        return out
    }

    private func line(_ r: SuperlineRef) -> FeatureLine? { document.project.site(id: r.site)?.featureLine(id: r.line) }

    private func change(_ r: SuperlineRef, _ name: String, _ body: @escaping (inout FeatureLine) -> Void) {
        document.mutate(name) { p in
            guard let si = p.sites.firstIndex(where: { $0.id == r.site }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == r.line }) else { return }
            body(&p.sites[si].featureLines[li])
        }
    }

    private func isOpen(_ id: UUID) -> Binding<Bool> {
        Binding(get: { (opened ?? [hardscape.perimeter.line]).contains(id) }, set: { on in
            var now = opened ?? [hardscape.perimeter.line]
            if on { now.insert(id) } else { now.remove(id) }
            opened = now
        })
    }

    var body: some View {
        let unit = document.project.linearUnit
        let f = StationFormatter(unit: unit)
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Superlines").font(.subheadline.weight(.semibold))
            Text("Type an elevation or a grade ahead: the hardscape follows.").font(.caption).foregroundStyle(.secondary)
            HStack {
                NumberField(label: "Raise/lower all", value: $delta, format: "%.3f").frame(width: 168)
                Button("Apply") {
                    let refs = items.map(\.ref), d = delta
                    guard d != 0 else { return }
                    document.mutate("Raise/Lower Hardscape") { p in
                        for r in refs { if let si = p.sites.firstIndex(where: { $0.id == r.site }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == r.line }) { p.sites[si].featureLines[li].raise(by: d) } }
                    }
                }
            }.font(.system(size: 11)).controlSize(.small)
            ForEach(items) { item in
                if let fl = line(item.ref) {
                    DisclosureGroup(isExpanded: isOpen(item.id)) {
                        let stations = fl.stations()
                        HStack(spacing: 4) {
                            Text("Station").frame(width: 56, alignment: .trailing)
                            Text("Elevation").frame(maxWidth: .infinity, alignment: .trailing)
                            Text("Grade %").frame(width: 62, alignment: .trailing)
                        }.font(.caption2).foregroundStyle(.secondary)
                        ForEach(Array(fl.points.enumerated()), id: \.offset) { i, v in
                            HStack(spacing: 4) {
                                Text(f.string(for: stations[i])).frame(width: 56, alignment: .trailing).foregroundStyle(.secondary).monospacedDigit()
                                    .help("Vertex \(i + 1)")
                                NumberField(label: "", value: Binding(get: { v.z }, set: { nv in change(item.ref, "Edit Elevation") { if i < $0.points.count { $0.points[i].z = nv } } }), format: "%.3f")
                                if let g = fl.gradeAhead(i) {
                                    NumberField(label: "", value: Binding(get: { g }, set: { nv in change(item.ref, "Set Grade") { $0.setGradeAhead(i, percent: nv) } }), format: "%.2f").frame(width: 62)
                                        .help("The grade from this vertex to the next: typing one moves the next vertex up or down")
                                } else { Text("").frame(width: 62) }
                            }
                        }
                        HStack {
                            Button("Editor…") { commands.present(.elevationEditor(site: item.ref.site, line: item.ref.line)) }.help("The Elevation Editor for this superline")
                            Button("Quick Edit") { document.engine.run("QUICKELEVATIONEDIT") }
                            Button("Open") { document.viewState.selectedRefs = [.featureLine(site: item.ref.site, line: item.ref.line)]; document.viewState.selection = .featureLine(site: item.ref.site, line: item.ref.line) }
                                .help("Select this superline: its own Properties has the eastings and northings, and its grips show in the drawing")
                        }.controlSize(.small)
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.role).foregroundStyle(.secondary)
                            Text(fl.name)
                            Spacer(minLength: 4)
                            if let r = fl.elevationRange { Text(String(format: "%.2f – %.2f", r.lowerBound, r.upperBound)).foregroundStyle(.secondary).monospacedDigit() }
                        }
                    }
                    .font(.system(size: 11))
                } else {
                    Text("\(item.role): its superline is gone.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}

struct HardscapeSummary: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let model: HardscapeBuilder.Model

    var body: some View {
        let h = model.hardscape, p = document.project, q = p.quantities, u = p.linearUnit.abbreviation
        VStack(alignment: .leading, spacing: 8) {
            Text(h.name).font(.headline)
            Text("Hardscape — \(h.section.name)").font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                GridRow { Text("Plan area").foregroundStyle(.secondary); Text(String(format: "%.1f %@²", model.planArea, u)).monospacedDigit() }
                GridRow { Text("Perimeter").foregroundStyle(.secondary); Text(String(format: "%.1f %@", model.perimeter, u)).monospacedDigit() }
                GridRow { Text("Thickness").foregroundStyle(.secondary); Text(ReportDocument.thickness(h.section.totalThickness, p.linearUnit)).monospacedDigit() }
                if let s = model.slopeRange { GridRow { Text("Slope").foregroundStyle(.secondary); Text(String(format: "%.2f%% to %.2f%%", s.lowerBound, s.upperBound)).monospacedDigit() } }
                ForEach(model.layers) { l in
                    GridRow { Text(l.layer.name).foregroundStyle(.secondary); Text(String(format: "%@, %@, %.2f %@", l.layer.label, ReportDocument.thickness(l.layer.thickness, p.linearUnit), q.reported(l.volume), q.reportedLabel)).monospacedDigit() }
                }
                if model.rings.count > 1 { GridRow { Text("Islands").foregroundStyle(.secondary); Text("\(model.rings.count - 1), \(String(format: "%.1f %@", model.islandPerimeter, u)) of edge").monospacedDigit() } }
                ForEach(model.curbs) { c in
                    GridRow { Text(c.section.kind.label).foregroundStyle(.secondary); Text(String(format: "%.1f %@, %.2f %@", c.length, u, q.reported(c.volume), q.reportedLabel)).monospacedDigit() }
                }
                if h.joints != nil { GridRow { Text("Joints").foregroundStyle(.secondary); Text(String(format: "%.1f %@", model.jointLength, u) + (model.isolationLength > 0 ? String(format: ", isolation %.1f %@", model.isolationLength, u) : "")).monospacedDigit() } }
                if let t = model.expansion {
                    GridRow {
                        Text("Expansion joints").foregroundStyle(.secondary)
                        Text(String(format: "%d, %.1f %@, %@", t.joints, t.length, u, t.spec.size.name) + (t.spec.voidCap ? ", void cap" : "") + (t.spec.sealant ? ", \(t.tubes) tube\(t.tubes == 1 ? "" : "s") of Sikaflex" : "")).monospacedDigit()
                    }
                }
                if let r = model.reinforcement { GridRow { Text("Reinforcement").foregroundStyle(.secondary); Text(r.summary) } }
            }.font(.system(size: 11))
            ForEach(model.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Edit…") { commands.present(.hardscape(HardscapeDraft(id: h.id))) }
                Button("Surfaces…") { commands.present(.hardscapeSurfaces(h.id)) }
                Button("Quantities…") { commands.present(.hardscapeReport(h.id)) }
                if h.section.isConcrete { Button("Formwork…") { commands.present(.formwork(h.id)) } }
            }.controlSize(.small)
            HardscapeLinesEditor(document: document, commands: commands, hardscape: h)
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
