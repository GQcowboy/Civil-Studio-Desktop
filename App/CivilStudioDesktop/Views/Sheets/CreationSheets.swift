import SwiftUI
import CivilCore

/// Shared sheet chrome.
struct SheetFrame<Content: View>: View {
    let title: String
    let primary: String
    let canSubmit: Bool
    let onSubmit: () -> Void
    /// Set by a dialog that edits a copy: asked at the primary button whether the drawing changed meanwhile.
    var stale: StaleCheck? = nil
    @ViewBuilder let content: Content
    @Environment(\.closeDialog) private var dismiss
    @State private var conflict = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3).fontWeight(.semibold)
            content
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(primary) { if stale?.changed() == true { conflict = true } else { onSubmit(); dismiss() } }.keyboardShortcut(.defaultAction).disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        .changedUnderneath($conflict, what: stale?.what ?? "This", overwrite: { onSubmit(); dismiss() }, reload: { stale?.reload() })
    }
}

// MARK: Create Surface (Home ▸ Create Ground Data ▸ Surfaces)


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
    /// The surfaces the result on screen was computed from (the pickers may have moved on since).
    @State private var computed: (base: TinSurface, comparison: TinSurface)?
    @Environment(\.closeDialog) private var dismiss

    private var report: ReportDocument? {
        guard let r = result, let c = computed else { return nil }
        return .volumes(base: c.base, comparison: c.comparison, result: r, project: document.project)
    }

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
            Button("Compute") { compute() }.disabled(baseID == nil || compID == nil || baseID == compID)
            if let r = result {
                let unit = document.project.linearUnit.abbreviation
                let v = document.project.volumes
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Cut").foregroundStyle(.secondary); Text(v.string(r.cut)) }
                    GridRow { Text("Fill").foregroundStyle(.secondary); Text(v.string(r.fill)) }
                    GridRow { Text("Net").foregroundStyle(.secondary); Text(v.string(abs(r.net)) + (r.net >= 0 ? " (fill)" : " (cut)")) }
                    GridRow { Text("Sampled area").foregroundStyle(.secondary); Text("\(VolumeFormat.grouped(r.sampledArea, decimals: 1)) \(unit)²") }
                    GridRow { Text("Grid cell").foregroundStyle(.secondary); Text(String(format: "%.3f %@", r.cellSize, unit)) }
                }.font(.system(.body, design: .monospaced))
            }
            Text("Grid-based volume between the two surfaces over their common extent (comparison above base = fill), in the drawing's volume unit (Toolspace ▸ Settings ▸ Volume units). Corridor Top/Datum and grading surfaces are listed with the drawing surfaces.").font(.caption).foregroundStyle(.secondary)
            HStack { ReportButtons(document: document, report: { report }); Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(minWidth: 520)
        .onAppear {
            baseID = document.project.surfaces.first?.id
            compID = document.allSurfaces.dropFirst().first?.id
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] != nil { compute() }      // a headless capture shows a result
        }
    }

    private func compute() {
        guard baseID != compID, let b = document.surface(baseID), let c = document.surface(compID) else { return }
        result = VolumeCalculator.gridVolume(base: b, comparison: c)
        computed = result == nil ? nil : (b, c)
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
        SheetFrame(title: "Import Points", primary: "Import \(total) points", canSubmit: total > 0 && format.problem == nil, onSubmit: {
            commands.importPoints(from: url, format: format, intoNewGroup: groupName, text: text)
        }) {
            LabeledContent("File", value: url.lastPathComponent)
            // A standard format, one of the user's, or Custom… to set the columns up for this file.
            PointFormatPicker(format: $format, exporting: false)
                .onChange(of: format) { _, _ in reparse() }
            LabeledContent("Add the points to a new group") { TextField("Group name", text: $groupName, prompt: Text("optional")).labelsHidden().frame(maxWidth: 280) }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            else if total == 0, !text.isEmpty { Text("No points were read with this format. Pick another above, or Custom… to say which column is which.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Text("Preview (\(total) points, \(skipped) lines skipped)").font(.caption).foregroundStyle(.secondary)
            Table(preview) {
                TableColumn("Number") { Text("\($0.number)") }.width(60)
                TableColumn("Name") { Text($0.name ?? "") }.width(70)
                TableColumn("Northing") { Text(String(format: "%.3f", $0.northing)) }
                TableColumn("Easting") { Text(String(format: "%.3f", $0.easting)) }
                TableColumn("Elevation") { Text(String(format: "%.3f", $0.elevation)) }
                TableColumn("Description") { Text($0.rawDescription) }
            }
            .frame(height: 170)
        }
        .frame(minWidth: 680)
        .onAppear {
            do {
                text = try AppCommands.pointFileText(url)
                if text.isEmpty { self.error = "\(url.lastPathComponent) is empty." }
            } catch {
                self.error = "\(url.lastPathComponent) could not be read: \(error.localizedDescription)"
            }
            // The format that reads the file best, the user's own included.
            format = PointFileFormat.detect(text, among: PointFormatStore.shared.custom)
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_POINTFORMAT"] == "custom" { format = SnapshotFormats.custom }
            groupName = url.deletingPathExtension().lastPathComponent
            reparse()
        }
    }

    private func reparse() {
        guard format.problem == nil else { preview = []; total = 0; skipped = 0; return }
        let r = format.parse(text, startingNumber: document.project.nextPointNumber)
        preview = Array(r.points.prefix(8)); total = r.points.count; skipped = r.skippedLines
    }
}

// MARK: Event viewer

struct EventViewerSheet: View {
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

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
    @Environment(\.closeDialog) private var dismiss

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
    @Environment(\.closeDialog) private var dismiss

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
            HStack {
                ReportButtons(document: document, report: { document.alignment(alignmentID).map { .alignment(name: $0.name, geometry: document.cache.geometry(for: $0), project: document.project) } })
                Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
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
