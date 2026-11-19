import SwiftUI
import CivilCore

// MARK: Create Assembly (Home ▸ Create Design ▸ Assembly)

struct CreateAssemblySheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var name = "Basic Road"
    @State private var template: Assembly.Template = .basicRoad

    var body: some View {
        SheetFrame(title: "Create Assembly", primary: "Create", canSubmit: !name.isEmpty, onSubmit: {
            commands.createAssembly(name: name, template: template)
        }) {
            Form {
                TextField("Name", text: $name)
                Picker("Template", selection: $template) { ForEach(Assembly.Template.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            .formStyle(.columns)
            Text("Stock subassemblies (LaneSuperelevationAOR, UrbanCurbGutterGeneral, UrbanSidewalk, ShoulderExtendAll, Ditch, DaylightGeneral) are attached left and right of the baseline. Parameters are edited in the properties panel; the assembly preview updates live.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { name = document.project.uniqueName("Basic Road", existing: document.project.assemblies.map(\.name)) }
    }
}

// MARK: Create Corridor (Home ▸ Create Design ▸ Corridor)

struct CreateCorridorSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var name = "Corridor - (1)"
    @State private var alignmentID: UUID?
    @State private var profileID: UUID?
    @State private var assemblyID: UUID?
    @State private var surfaceID: UUID?
    @State private var frequency = 20.0

    private var profiles: [Profile] { document.alignment(alignmentID)?.profiles ?? [] }

    var body: some View {
        SheetFrame(title: "Create Corridor", primary: "Create", canSubmit: alignmentID != nil && profileID != nil && assemblyID != nil, onSubmit: {
            commands.createCorridor(name: name, alignmentID: alignmentID!, profileID: profileID!, assemblyID: assemblyID!, targetSurfaceID: surfaceID, frequency: frequency)
        }) {
            Form {
                TextField("Name", text: $name)
                Picker("Baseline alignment", selection: $alignmentID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .onChange(of: alignmentID) { _, _ in profileID = profiles.first { $0.kind == .layout }?.id ?? profiles.first?.id }
                Picker("Profile", selection: $profileID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(profiles) { Text("\($0.name) (\($0.kind == .layout ? "layout" : "surface"))").tag(UUID?.some($0.id)) }
                }
                Picker("Assembly", selection: $assemblyID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.assemblies) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Picker("Target surface", selection: $surfaceID) {
                    Text("None").tag(UUID?.none)
                    ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                NumberField(label: "Frequency along baseline", value: $frequency, format: "%.1f")
            }
            .formStyle(.columns)
            if document.project.assemblies.isEmpty {
                Text("No assemblies yet. Create one with Home ▸ Assembly first.").font(.caption).foregroundStyle(.orange)
            }
            if profiles.isEmpty, alignmentID != nil {
                Text("This alignment has no profiles. Create a surface profile and a layout profile first.").font(.caption).foregroundStyle(.orange)
            }
            Text("One baseline with one region spanning the alignment; daylight links target the surface. The corridor rebuilds automatically when its alignment, profile, assembly or target changes.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            name = document.project.uniqueName("Corridor - (\(document.project.corridors.count + 1))", existing: document.project.corridors.map(\.name))
            alignmentID = document.contextAlignmentID ?? document.project.alignments.first?.id
            profileID = profiles.first { $0.kind == .layout }?.id ?? profiles.first?.id
            assemblyID = document.project.assemblies.first?.id
            surfaceID = document.project.surfaces.first?.id
            frequency = document.project.linearUnit.isMetric ? 10 : 25
        }
    }
}

// MARK: Create Parcel (Home ▸ Create Design ▸ Parcel ▸ Parcel Creation Tools)

struct SitePicker: View {
    @ObservedObject var document: ProjectDocument
    @Binding var siteID: UUID?

    var body: some View {
        Picker("Site", selection: $siteID) {
            if document.project.sites.isEmpty { Text("Site 1 (new)").tag(UUID?.none) }
            ForEach(document.project.sites) { Text($0.name).tag(UUID?.some($0.id)) }
        }
    }
}

struct CreateParcelSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var siteID: UUID?
    @State private var name = ""
    @State private var style = "Property"

    var body: some View {
        SheetFrame(title: "Create Parcel - Layout", primary: "Start Layout", canSubmit: true, onSubmit: {
            commands.startParcel(siteID: siteID, name: name.isEmpty ? nil : name, style: style)
        }) {
            Form {
                SitePicker(document: document, siteID: $siteID)
                TextField("Name (blank = Property : n)", text: $name)
                Picker("Parcel style", selection: $style) { ForEach(Parcel.styles, id: \.self) { Text($0).tag($0) } }
            }
            .formStyle(.columns)
            Text("Click the boundary vertices in the plan view. Return or double-click closes the figure; area, perimeter and segment bearings appear in the properties panel.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { siteID = viewState.selection?.siteID ?? document.project.sites.first?.id }
    }
}

// MARK: Create Superline

struct CreateFeatureLineSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var siteID: UUID?
    @State private var name = "Superline - (1)"
    @State private var surfaceID: UUID?

    var body: some View {
        SheetFrame(title: "Create Superline", primary: "Start Drawing", canSubmit: !name.isEmpty, onSubmit: {
            commands.startFeatureLine(siteID: siteID, name: name, surfaceID: surfaceID)
        }) {
            Form {
                SitePicker(document: document, siteID: $siteID)
                TextField("Name", text: $name)
                Picker("Elevations from surface", selection: $surfaceID) {
                    Text("None (edit later)").tag(UUID?.none)
                    ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
            .formStyle(.columns)
            Text("Click vertices in the plan view. Return finishes an open superline, ⇧Return closes it (for a building pad). Elevations and grades are edited in the properties panel (Elevation Editor).").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            siteID = viewState.selection?.siteID ?? document.project.sites.first?.id
            let count = document.project.sites.reduce(0) { $0 + $1.featureLines.count } + 1
            name = "Superline - (\(count))"
            surfaceID = document.project.surfaces.first?.id
        }
    }
}

// MARK: Create Grading (Home ▸ Create Design ▸ Grading ▸ Grading Creation Tools)

struct CreateGradingSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var siteID: UUID?
    @State private var featureLineID: UUID?
    @State private var groupName = "Grading Group 1"
    @State private var side: GradingSide = .right
    @State private var criteria = GradingCriteria()
    @State private var surfaceID: UUID?
    @State private var interval = 5.0

    private var featureLines: [FeatureLine] { document.site(siteID)?.featureLines ?? [] }

    var body: some View {
        SheetFrame(title: "Grading Creation Tools", primary: "Create Grading", canSubmit: siteID != nil && featureLineID != nil && (criteria.target != .surface || surfaceID != nil), onSubmit: {
            commands.createGrading(siteID: siteID!, featureLineID: featureLineID!, groupName: groupName, side: side, criteria: criteria, targetSurfaceID: surfaceID, interval: interval)
        }) {
            Form {
                Picker("Site", selection: $siteID) {
                    ForEach(document.project.sites) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .onChange(of: siteID) { _, _ in pickFeatureLine() }
                Picker("Superline", selection: $featureLineID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(featureLines) { Text("\($0.name) (\($0.points.count) pts\($0.closed ? ", closed" : ""))").tag(UUID?.some($0.id)) }
                }
                .onChange(of: featureLineID) { _, _ in defaultSide() }
                TextField("Grading group", text: $groupName)
                Picker("Grade side", selection: $side) { ForEach(GradingSide.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Target", selection: $criteria.target) { ForEach(GradingCriteria.Target.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                switch criteria.target {
                case .surface:
                    Picker("Target surface", selection: $surfaceID) {
                        Text("Choose…").tag(UUID?.none)
                        ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    NumberField(label: "Cut slope (H:V)", value: $criteria.cutSlope, format: "%.2f")
                    NumberField(label: "Fill slope (H:V)", value: $criteria.fillSlope, format: "%.2f")
                    NumberField(label: "Maximum search distance", value: $criteria.maximumDistance, format: "%.1f")
                case .distance:
                    NumberField(label: "Distance", value: $criteria.targetValue, format: "%.2f")
                    NumberField(label: "Slope (H:V)", value: $criteria.fillSlope, format: "%.2f")
                    Toggle("Slope up", isOn: $criteria.slopeUp)
                case .elevation:
                    NumberField(label: "Elevation", value: $criteria.targetValue, format: "%.3f")
                    NumberField(label: "Cut slope (H:V)", value: $criteria.cutSlope, format: "%.2f")
                    NumberField(label: "Fill slope (H:V)", value: $criteria.fillSlope, format: "%.2f")
                case .relativeElevation:
                    NumberField(label: "Relative elevation", value: $criteria.targetValue, format: "%.3f")
                    NumberField(label: "Cut slope (H:V)", value: $criteria.cutSlope, format: "%.2f")
                    NumberField(label: "Fill slope (H:V)", value: $criteria.fillSlope, format: "%.2f")
                }
                NumberField(label: "Projection interval", value: $interval, format: "%.1f")
            }
            .formStyle(.columns)
            Text("Projects from every superline vertex (and at the interval along edges) on the chosen side at the criteria slope until the target is met. Gradings in one group build one surface; volumes are reported against the target surface.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            siteID = viewState.selection?.siteID ?? document.project.sites.first?.id
            pickFeatureLine()
            surfaceID = document.project.surfaces.first?.id
            let metric = document.project.linearUnit.isMetric
            interval = metric ? 5 : 15
            criteria.maximumDistance = metric ? 100 : 300
            if let s = document.site(siteID) { groupName = "Grading Group \(s.gradingGroups.count + 1)" }
        }
    }

    private func pickFeatureLine() {
        if case .featureLine(_, let lid)? = viewState.selection, featureLines.contains(where: { $0.id == lid }) { featureLineID = lid }
        else { featureLineID = featureLines.first?.id }
        defaultSide()
    }

    private func defaultSide() {
        if let fl = featureLines.first(where: { $0.id == featureLineID }), let out = fl.outsideSide { side = out }
    }
}

// MARK: Create Pipe Network (Home ▸ Create Design ▸ Pipe Network ▸ Pipe Network Creation Tools)

struct CreatePipeNetworkSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var name = "Storm - (1)"
    @State private var surfaceID: UUID?
    @State private var alignmentID: UUID?
    @State private var cover = 1.0
    @State private var pipeTypeID: UUID?
    @State private var structureTypeID: UUID?
    @State private var drawNow = true

    var body: some View {
        SheetFrame(title: "Create Pipe Network", primary: drawNow ? "Create and Draw" : "Create", canSubmit: !name.isEmpty, onSubmit: {
            commands.currentPipeTypeID = pipeTypeID
            commands.currentStructureTypeID = structureTypeID
            commands.createPipeNetwork(name: name, surfaceID: surfaceID, alignmentID: alignmentID, cover: cover)
            if drawNow { DispatchQueue.main.async { commands.run("PIPERUN") } }
        }) {
            Form {
                TextField("Network name", text: $name)
                Picker("Surface (rims and cover)", selection: $surfaceID) {
                    Text("None").tag(UUID?.none)
                    ForEach(document.project.surfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Picker("Alignment (profile view)", selection: $alignmentID) {
                    Text("None").tag(UUID?.none)
                    ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                NumberField(label: "Default cover over pipe crown", value: $cover, format: "%.2f")
                Picker("Pipe type", selection: $pipeTypeID) {
                    ForEach(document.project.pipeCatalog.types) { Text("\($0.name)").tag(UUID?.some($0.id)) }
                }
                Picker("Structure type", selection: $structureTypeID) {
                    ForEach(document.project.structureCatalog.types) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Toggle("Start drawing a pipe run now (PIPERUN)", isOn: $drawNow)
            }
            .formStyle(.columns)
            Text("Pipe runs are drawn like superlines: click vertices in plan, then edit the inverts in the Elevation Editor or with QEE. STRUCTURE places catalog structures on the run (inserting a node where you click), and the Takeoff report counts everything. The Pipe Catalog and Structure Catalog define what gets drawn.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            name = document.project.uniqueName("Storm - (\(document.project.pipeNetworks.count + 1))", existing: document.project.pipeNetworks.map(\.name))
            surfaceID = document.project.surfaces.first?.id
            alignmentID = document.contextAlignmentID ?? document.project.alignments.first?.id
            cover = document.project.linearUnit.isMetric ? 1 : 3
            pipeTypeID = commands.defaultPipeType()?.id
            structureTypeID = commands.defaultStructureType()?.id
        }
    }
}

// MARK: Corridor Compute Materials report

struct CorridorVolumesSheet: View {
    let corridorID: UUID
    @ObservedObject var document: ProjectDocument
    @Environment(\.closeDialog) private var dismiss

    var body: some View {
        let c = document.corridor(corridorID)
        let m = document.corridorModel(corridorID)
        let f = StationFormatter(unit: document.project.linearUnit)
        let unit = document.project.linearUnit.abbreviation
        let v = document.project.volumes
        let report: () -> ReportDocument? = {
            guard let c, let m else { return nil }
            return .corridorVolumes(name: c.name, target: document.surface(c.targetSurfaceID)?.name, model: m, project: document.project)
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("Earthwork Volumes — \(c?.name ?? "")").font(.title3).fontWeight(.semibold)
            Text("Average end area between the corridor Datum links and \(document.surface(c?.targetSurfaceID)?.name ?? "no target surface"). Cut where existing ground is above the datum.").font(.caption).foregroundStyle(.secondary)
            if let m {
                ScrollView {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 2) {
                        GridRow {
                            Text("Station"); Text("Cut area (\(unit)²)"); Text("Fill area (\(unit)²)"); Text("Cut (\(v.label))"); Text("Fill (\(v.label))"); Text("Cum. cut (\(v.label))"); Text("Cum. fill (\(v.label))")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(m.volumes.enumerated()), id: \.offset) { _, r in
                            GridRow {
                                Text(f.string(for: r.station))
                                Text(String(format: "%.2f", r.cutArea)); Text(String(format: "%.2f", r.fillArea))
                                Text(v.number(r.cutVolume)); Text(v.number(r.fillVolume))
                                Text(v.number(r.cumulativeCut)); Text(v.number(r.cumulativeFill))
                            }
                        }
                    }.font(.system(size: 11, design: .monospaced))
                }.frame(minHeight: 200, maxHeight: 360)
                Grid(alignment: .leading, horizontalSpacing: 16) {
                    GridRow { Text("Total cut").foregroundStyle(.secondary); Text(v.string(m.totalCut)) }
                    GridRow { Text("Total fill").foregroundStyle(.secondary); Text(v.string(m.totalFill)) }
                    GridRow { Text("Net").foregroundStyle(.secondary); Text(v.string(abs(m.totalFill - m.totalCut)) + (m.totalFill >= m.totalCut ? " (fill)" : " (cut)")) }
                }.font(.system(.body, design: .monospaced))
            }
            HStack { ReportButtons(document: document, report: report); Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 760)
    }
}

// MARK: Parcel report (Analyze ▸ Parcel Properties / segment table)

struct ParcelReportSheet: View {
    let parcelID: UUID
    @ObservedObject var document: ProjectDocument
    @Environment(\.closeDialog) private var dismiss

    var body: some View {
        let parcel = document.project.sites.flatMap(\.parcels).first { $0.id == parcelID }
        let unit = document.project.linearUnit.abbreviation
        VStack(alignment: .leading, spacing: 12) {
            Text("Parcel — \(parcel?.name ?? "")").font(.title3).fontWeight(.semibold)
            if let p = parcel {
                Grid(alignment: .leading, horizontalSpacing: 16) {
                    GridRow { Text("Style").foregroundStyle(.secondary); Text(p.style) }
                    GridRow { Text("Area").foregroundStyle(.secondary); Text(String(format: "%.3f %@²  (%.4f %@)", p.area, unit, document.project.linearUnit.isMetric ? p.area / 10000 : p.area / 43560, document.project.linearUnit.isMetric ? "ha" : "ac")) }
                    GridRow { Text("Perimeter").foregroundStyle(.secondary); Text(String(format: "%.3f %@", p.perimeter, unit)) }
                }.font(.system(.body, design: .monospaced))
                Text("Segments").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                        GridRow { Text("No."); Text("Bearing"); Text("Distance"); Text("Start E / N"); Text("End E / N") }.font(.caption).foregroundStyle(.secondary)
                        ForEach(p.segments, id: \.index) { s in
                            GridRow {
                                Text("L\(s.index)"); Text(s.bearing); Text(String(format: "%.3f", s.length))
                                Text(String(format: "%.3f / %.3f", s.start.x, s.start.y)); Text(String(format: "%.3f / %.3f", s.end.x, s.end.y))
                            }
                        }
                    }.font(.system(size: 11, design: .monospaced))
                }.frame(minHeight: 120, maxHeight: 300)
            }
            HStack { ReportButtons(document: document, report: { parcel.map { .parcel($0, project: document.project) } }); Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 620)
    }
}
