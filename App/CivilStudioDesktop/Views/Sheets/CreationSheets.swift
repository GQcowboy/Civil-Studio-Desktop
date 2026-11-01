import SwiftUI
import CivilCore

/// Shared sheet chrome.
struct SheetFrame<Content: View>: View {
    let title: String
    let primary: String
    let canSubmit: Bool
    let onSubmit: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3).fontWeight(.semibold)
            content
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(primary) { onSubmit(); dismiss() }.keyboardShortcut(.defaultAction).disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
    }
}

// MARK: Create Surface (Home ▸ Create Ground Data ▸ Surfaces)

struct CreateSurfaceSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var name = "EG"
    @State private var groupID: UUID?
    @State private var maxLength = 0.0

    var body: some View {
        SheetFrame(title: "Create Surface", primary: "Create", canSubmit: groupID != nil && !name.isEmpty, onSubmit: {
            commands.createSurface(name: name, pointGroupID: groupID!, maximumTriangleLength: maxLength > 0 ? maxLength : nil)
        }) {
            Form {
                TextField("Name", text: $name)
                Picker("Point group", selection: $groupID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.pointGroups) { g in
                        Text("\(g.name) (\(g.members(in: document.project.points).count) points)").tag(UUID?.some(g.id))
                    }
                }
                NumberField(label: "Maximum triangle length (0 = none)", value: $maxLength, format: "%.1f")
            }
            .formStyle(.columns)
            Text("Type: TIN surface. Build: Delaunay triangulation of the point group, as Civil 3D's Create Surface ▸ Definition ▸ Point Groups.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            groupID = document.project.pointGroups.first?.id
            name = document.project.uniqueName("EG", existing: document.project.surfaces.map(\.name))
        }
    }
}

// MARK: Create Alignment (Home ▸ Create Design ▸ Alignment ▸ Alignment Creation Tools)

struct CreateAlignmentSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var name = "Alignment - (1)"
    @State private var startingStation = 0.0
    @State private var radius = 200.0
    @State private var kind: Alignment.Kind = .centerline

    var body: some View {
        SheetFrame(title: "Create Alignment - Layout", primary: "Start Layout", canSubmit: !name.isEmpty, onSubmit: {
            commands.startAlignment(name: name, startingStation: startingStation, defaultRadius: radius, kind: kind)
        }) {
            Form {
                TextField("Name", text: $name)
                Picker("Type", selection: $kind) { ForEach(Alignment.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                NumberField(label: "Starting station", value: $startingStation, format: "%.2f")
                NumberField(label: "Default free curve radius", value: $radius, format: "%.2f")
            }
            .formStyle(.columns)
            Text("Tangent-Tangent (With Curves): click PIs in the plan view; a free curve of the default radius is fitted at each interior PI. Return or double-click finishes, Esc cancels.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            let n = document.project.alignments.count + 1
            name = document.project.uniqueName("Alignment - (\(n))", existing: document.project.alignments.map(\.name))
            radius = document.project.linearUnit.isMetric ? 200 : 500
        }
    }
}

// MARK: Create Surface Profile (Home ▸ Create Design ▸ Profile ▸ Create Surface Profile)

struct CreateSurfaceProfileSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var alignmentID: UUID?
    @State private var surfaceID: UUID?
    @State private var interval = 1.0

    var body: some View {
        SheetFrame(title: "Create Profile from Surface", primary: "Add", canSubmit: alignmentID != nil && surfaceID != nil, onSubmit: {
            commands.createSurfaceProfile(alignmentID: alignmentID!, surfaceID: surfaceID!, interval: interval)
        }) {
            Form {
                Picker("Alignment", selection: $alignmentID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Picker("Surface", selection: $surfaceID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                NumberField(label: "Sample interval", value: $interval, format: "%.2f")
            }
            .formStyle(.columns)
            Text("Samples the surface along the alignment at the interval plus every TIN edge crossing, so the profile is exact.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            alignmentID = document.contextAlignmentID ?? document.project.alignments.first?.id
            surfaceID = viewState.selection?.surfaceID ?? document.project.surfaces.first?.id
        }
    }
}

// MARK: Profile Creation Tools (layout profile)

struct CreateLayoutProfileSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var alignmentID: UUID?
    @State private var name = "Layout (1)"

    var body: some View {
        SheetFrame(title: "Create Profile - Draw New", primary: "Create", canSubmit: alignmentID != nil && !name.isEmpty, onSubmit: {
            commands.createLayoutProfile(alignmentID: alignmentID!, name: name)
        }) {
            Form {
                Picker("Alignment", selection: $alignmentID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                TextField("Name", text: $name)
            }
            .formStyle(.columns)
            Text("Creates a layout profile seeded with a tangent from start to end at existing-ground elevation. Edit PVIs (station, elevation, curve length) in the Properties palette.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            alignmentID = viewState.selection?.alignmentID ?? document.project.alignments.first?.id
            if let a = document.alignment(alignmentID) { name = document.project.uniqueName("Layout (1)", existing: a.profiles.map(\.name)) }
        }
    }
}

// MARK: Create Sample Lines

struct CreateSampleLinesSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var alignmentID: UUID?
    @State private var name = "SL Collection - 1"
    @State private var interval = 20.0
    @State private var left = 20.0
    @State private var right = 20.0
    @State private var surfaceIDs: Set<UUID> = []

    var body: some View {
        SheetFrame(title: "Create Sample Line Group", primary: "Create", canSubmit: alignmentID != nil, onSubmit: {
            commands.createSampleLines(alignmentID: alignmentID!, name: name, interval: interval, left: left, right: right, surfaceIDs: Array(surfaceIDs))
        }) {
            Form {
                Picker("Alignment", selection: $alignmentID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.project.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                TextField("Name", text: $name)
                NumberField(label: "Sampling increment", value: $interval, format: "%.1f")
                NumberField(label: "Left swath width", value: $left, format: "%.1f")
                NumberField(label: "Right swath width", value: $right, format: "%.1f")
            }
            .formStyle(.columns)
            Text("Data sources to sample").font(.caption).foregroundStyle(.secondary)
            ForEach(document.project.surfaces) { s in
                Toggle(s.name, isOn: Binding(get: { surfaceIDs.contains(s.id) }, set: { on in if on { surfaceIDs.insert(s.id) } else { surfaceIDs.remove(s.id) } }))
            }
        }
        .onAppear {
            alignmentID = viewState.selection?.alignmentID ?? document.project.alignments.first?.id
            surfaceIDs = Set(document.project.surfaces.map(\.id))
            let metric = document.project.linearUnit.isMetric
            interval = metric ? 20 : 50; left = metric ? 20 : 50; right = left
        }
    }
}

// MARK: Volumes Dashboard

struct VolumesSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var baseID: UUID?
    @State private var compID: UUID?
    @State private var result: VolumeResult?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Volumes Dashboard").font(.title3).fontWeight(.semibold)
            Form {
                Picker("Base surface", selection: $baseID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Picker("Comparison surface", selection: $compID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
            .formStyle(.columns)
            Button("Compute") {
                if let b = document.surface(baseID), let c = document.surface(compID) {
                    result = VolumeCalculator.gridVolume(base: b, comparison: c)
                }
            }.disabled(baseID == nil || compID == nil || baseID == compID)
            if let r = result {
                let unit = document.project.linearUnit.abbreviation
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Cut").foregroundStyle(.secondary); Text(String(format: "%.2f %@³", r.cut, unit)) }
                    GridRow { Text("Fill").foregroundStyle(.secondary); Text(String(format: "%.2f %@³", r.fill, unit)) }
                    GridRow { Text("Net").foregroundStyle(.secondary); Text(String(format: "%.2f %@³ (%@)", abs(r.net), unit, r.net >= 0 ? "fill" : "cut")) }
                    GridRow { Text("Sampled area").foregroundStyle(.secondary); Text(String(format: "%.2f %@²", r.sampledArea, unit)) }
                    GridRow { Text("Grid cell").foregroundStyle(.secondary); Text(String(format: "%.3f %@", r.cellSize, unit)) }
                }.font(.system(.body, design: .monospaced))
            }
            Text("Grid-based volume between the two surfaces over their common extent (comparison above base = fill). Corridor Top/Datum and grading surfaces are listed with the drawing surfaces.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 440)
        .onAppear {
            baseID = document.project.surfaces.first?.id
            compID = document.allSurfaces.dropFirst().first?.id
        }
    }
}

// MARK: Import Points

struct ImportPointsSheet: View {
    let url: URL
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var text = ""
    @State private var format: PointFileFormat = .pnezdComma
    @State private var groupName = ""
    @State private var preview: [CogoPoint] = []
    @State private var skipped = 0
    @State private var total = 0
    @State private var error: String?

    var body: some View {
        SheetFrame(title: "Import Points", primary: "Import \(total) points", canSubmit: total > 0, onSubmit: {
            commands.importPoints(from: url, format: format, intoNewGroup: groupName)
        }) {
            Form {
                LabeledContent("File", value: url.lastPathComponent)
                Picker("Point file format", selection: $format) {
                    ForEach(PointFileFormat.builtIn) { Text($0.name).tag($0) }
                }
                .onChange(of: format) { _, _ in reparse() }
                TextField("Add points to new group", text: $groupName, prompt: Text("optional"))
            }
            .formStyle(.columns)
            if let error { Text(error).foregroundStyle(.red) }
            Text("Preview (\(total) points, \(skipped) lines skipped)").font(.caption).foregroundStyle(.secondary)
            Table(preview) {
                TableColumn("Number") { Text("\($0.number)") }.width(60)
                TableColumn("Northing") { Text(String(format: "%.3f", $0.northing)) }
                TableColumn("Easting") { Text(String(format: "%.3f", $0.easting)) }
                TableColumn("Elevation") { Text(String(format: "%.3f", $0.elevation)) }
                TableColumn("Description") { Text($0.rawDescription) }
            }
            .frame(height: 170)
        }
        .frame(minWidth: 560)
        .onAppear {
            do {
                text = try String(contentsOf: url, encoding: .utf8)
            } catch {
                if let d = try? Data(contentsOf: url) { text = String(decoding: d, as: UTF8.self) } else { self.error = error.localizedDescription }
            }
            format = PointFileFormat.detect(text)
            groupName = url.deletingPathExtension().lastPathComponent
            reparse()
        }
    }

    private func reparse() {
        let r = format.parse(text, startingNumber: document.project.nextPointNumber)
        preview = Array(r.points.prefix(8)); total = r.points.count; skipped = r.skippedLines
    }
}

// MARK: Event viewer

struct EventViewerSheet: View {
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Event Viewer").font(.title3).fontWeight(.semibold)
            List(Array(viewState.eventLog.enumerated().reversed()), id: \.offset) { _, line in
                Text(line).font(.system(size: 11, design: .monospaced))
            }
            .frame(height: 260)
            HStack { Button("Clear") { viewState.eventLog.removeAll() }; Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 620)
    }
}

// MARK: Surface properties / Alignment report

struct SurfacePropertiesSheet: View {
    let surfaceID: UUID
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = document.surface(surfaceID), let st = s.statistics() {
                Text("Surface Properties - \(s.name)").font(.title3).fontWeight(.semibold)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 4) {
                    row("Description", s.description)
                    row("Number of points", "\(st.pointCount)")
                    row("Number of triangles", "\(st.triangleCount)")
                    row("Minimum elevation", String(format: "%.3f", st.minimumElevation))
                    row("Maximum elevation", String(format: "%.3f", st.maximumElevation))
                    row("Mean elevation", String(format: "%.3f", st.meanElevation))
                    row("2D surface area", String(format: "%.3f", st.area2D))
                    row("3D surface area", String(format: "%.3f", st.area3D))
                    row("Minimum triangle area", String(format: "%.4f", st.minimumTriangleArea))
                    row("Maximum triangle area", String(format: "%.3f", st.maximumTriangleArea))
                    row("Maximum triangle length", String(format: "%.3f", st.maximumTriangleLength))
                    row("Major contour interval", String(format: "%.2f", s.majorContourInterval))
                    row("Minor contour interval", String(format: "%.2f", s.minorContourInterval))
                    if let b = s.bounds {
                        row("Extents E", String(format: "%.3f – %.3f", b.minX, b.maxX))
                        row("Extents N", String(format: "%.3f – %.3f", b.minY, b.maxY))
                    }
                }.font(.system(.body, design: .monospaced))
            } else { Text("Surface not found") }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 520)
    }

    private func row(_ k: String, _ v: String) -> some View { GridRow { Text(k).foregroundStyle(.secondary); Text(v) } }
}

struct AlignmentPropertiesSheet: View {
    let alignmentID: UUID
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let a = document.alignment(alignmentID) {
                let g = document.cache.geometry(for: a)
                let f = StationFormatter(unit: document.project.linearUnit)
                Text("Alignment Report - \(a.name)").font(.title3).fontWeight(.semibold)
                Text(String(format: "Start %@   End %@   Length %.3f", f.string(for: g.startingStation), f.string(for: g.endStation), g.length)).font(.system(.body, design: .monospaced))
                Table(Array(g.entities.enumerated()).map { EntityRow(index: $0.offset, entity: $0.element, station: g.entityStartStations[$0.offset]) }) {
                    TableColumn("#") { Text("\($0.index + 1)") }.width(30)
                    TableColumn("Type") { Text($0.entity.isCurve ? "Curve" : "Line") }.width(60)
                    TableColumn("Start station") { Text(f.string(for: $0.station)) }
                    TableColumn("Length") { Text(String(format: "%.3f", $0.entity.length)) }
                    TableColumn("Radius") { r in Text({ if case .arc(_, _, _, let r, _, _) = r.entity { return String(format: "%.3f", r) } else { return "—" } }()) }
                    TableColumn("Direction") { r in Text({ if case .arc(_, _, _, _, let cw, _) = r.entity { return cw ? "Right" : "Left" } else { return String(format: "Az %.4f°", azimuth(r.entity)) } }()) }
                }
                .frame(height: 220)
                Text("Geometry points: " + g.geometryPoints().map { "\($0.label) \(f.string(for: $0.station))" }.joined(separator: "   ")).font(.caption).foregroundStyle(.secondary)
            } else { Text("Alignment not found") }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 640)
    }

    private struct EntityRow: Identifiable {
        let index: Int; let entity: AlignmentEntity; let station: Double
        var id: Int { index }
    }

    private func azimuth(_ e: AlignmentEntity) -> Double {
        let ang = (e.end - e.start).angle
        var az = 90 - ang * 180 / .pi
        while az < 0 { az += 360 }
        while az >= 360 { az -= 360 }
        return az
    }
}
