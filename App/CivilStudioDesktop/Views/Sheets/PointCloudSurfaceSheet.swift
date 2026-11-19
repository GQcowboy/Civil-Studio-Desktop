import SwiftUI
import CivilCore

/// Create Surface from Point Cloud (Civil 3D's CREATESURFACEFROMPOINTCLOUD):
/// samples the cloud on a grid, optionally keeps only ground (classified or
/// filtered), and triangulates a TIN surface in the drawing's units.
struct CreateSurfaceFromPointCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let preselected: UUID?
    @Environment(\.closeDialog) private var dismiss

    @State private var cloudID: UUID?
    @State private var name = ""
    @State private var filter: CloudSurfaceBuilder.Filter = .groundFilter
    @State private var cellSize = 0.0
    @State private var detail = 4.0
    @State private var honourCrops = true
    @State private var useMaxLength = true
    @State private var maxLength = 0.0
    @State private var maxObject = 0.0
    @State private var slope = 0.15
    @State private var initialThreshold = 0.0
    @State private var maxThreshold = 0.0
    @State private var running = false
    @State private var phase = ""
    @State private var fraction = 0.0
    @State private var error: String?
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) }
    private var unitLabel: String { (cloud?.unit ?? p.linearUnit).abbreviation }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create Surface from Point Cloud").font(.headline)
            Form {
                Section("Source") {
                    Picker("Point cloud", selection: $cloudID) {
                        ForEach(p.pointClouds) { c in Text("\(c.name) (\(c.pointCount.formatted()) points)").tag(Optional(c.id)) }
                    }
                    if let c = cloud, !c.crops.isEmpty { Toggle("Only points inside the crops (\(c.crops.count))", isOn: $honourCrops) }
                    TextField("Surface name", text: $name)
                }
                Section("Sampling") {
                    Picker("Points to use", selection: $filter) { ForEach(CloudSurfaceBuilder.Filter.allCases, id: \.self) { f in Text(f.rawValue).tag(f) } }
                    NumberField(label: "Grid spacing (\(unitLabel))", value: $cellSize, format: "%.2f")
                    Picker("Read detail", selection: $detail) {
                        Text("Fast (≈ 4 points per cell)").tag(2.0)
                        Text("Normal (≈ 16 points per cell)").tag(4.0)
                        Text("Full resolution").tag(0.0)
                    }
                    if let c = cloud, cellSize > 0 {
                        let nx = Int(((c.maximum.x - c.minimum.x) / cellSize).rounded(.up)), ny = Int(((c.maximum.y - c.minimum.y) / cellSize).rounded(.up))
                        Text("Grid \(nx) × \(ny) = \((nx * ny).formatted()) cells, at most one vertex each.").font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Trim triangles longer than", isOn: $useMaxLength)
                    if useMaxLength { NumberField(label: "Maximum triangle length (\(unitLabel))", value: $maxLength, format: "%.1f") }
                }
                if filter == .groundFilter {
                    Section("Ground filter") {
                        NumberField(label: "Largest object to remove (\(unitLabel))", value: $maxObject, format: "%.1f")
                        NumberField(label: "Terrain slope (rise/run)", value: $slope, format: "%.2f")
                        NumberField(label: "Initial height threshold (\(unitLabel))", value: $initialThreshold, format: "%.2f")
                        NumberField(label: "Maximum height threshold (\(unitLabel))", value: $maxThreshold, format: "%.2f")
                        Text("Progressive morphological filter: points higher than the threshold above the opened terrain are dropped, with windows growing up to the largest object size.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if filter == .groundClassified { Text("Uses points classified 2 (Ground) in the file; files without classification give an empty surface.").font(.caption).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            if running { ProgressView(value: fraction) { Text(phase) } }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancel") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button(running ? "Building…" : "Create") { create() }.keyboardShortcut(.defaultAction).disabled(cloud == nil || running || cellSize <= 0 || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { setup() }
        .onChange(of: cloudID) { _, _ in defaults() }
    }

    private func setup() {
        cloudID = preselected ?? p.pointClouds.first?.id
        defaults()
    }

    private func defaults() {
        guard let c = cloud else { return }
        if name.isEmpty || name.hasPrefix("EG from ") { name = p.uniqueName("EG from \(c.name)", existing: p.surfaces.map(\.name)) }
        let unit = c.unit ?? p.linearUnit
        let ext = max(c.maximum.x - c.minimum.x, c.maximum.y - c.minimum.y)
        // Default spacing: about 300 cells across, rounded to a tidy number.
        let raw = ext / 300
        let mag = pow(10, floor(log10(max(raw, 1e-6))))
        cellSize = [1.0, 2.0, 5.0, 10.0].map { $0 * mag }.first { $0 >= raw } ?? raw
        maxLength = cellSize * 5
        let g = GroundFilter.Options.defaults(metersPerUnit: unit.metersPerUnit)
        maxObject = g.maxWindow; slope = g.slope; initialThreshold = g.initialThreshold; maxThreshold = g.maxThreshold
    }

    private func create() {
        guard let c = cloud, let loaded = document.pointClouds.loaded(c) else { error = "The point cloud is not loaded."; return }
        // The surface is made from the lowest point of each column of the file, and a tilted cloud's columns lean.
        guard c.isLevel else { error = "Registration has tilted this cloud, and a surface is made from the file's own columns of points. Export it As it stands in the drawing (Point Cloud ▸ Export), attach that file, and make the surface from it."; return }
        running = true; error = nil; cancel.value = false; fraction = 0; phase = "Reading points"
        let unit = p.linearUnit
        let surfaceName = p.uniqueName(name.trimmingCharacters(in: .whitespaces), existing: p.surfaces.map(\.name))
        let opts = CloudSurfaceBuilder.Options(cellSize: cellSize, filter: filter, detail: detail, ground: GroundFilter.Options(maxWindow: maxObject, slope: slope, initialThreshold: initialThreshold, maxThreshold: maxThreshold), maximumTriangleLength: useMaxLength ? maxLength * c.unitScale(drawingUnit: unit) : nil)   // typed in the cloud's unit, applied to triangles in the drawing's
        let crops = honourCrops && !c.crops.isEmpty
        let flag = cancel
        let majorC = unit.defaultMajorContourInterval, minorC = unit.defaultMinorContourInterval
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try CloudSurfaceBuilder.build(file: loaded.file, hierarchy: loaded.hierarchy, options: opts, accept: crops ? { c.passesCrops(c.toDrawing($0, drawingUnit: unit)) } : nil, classification: c.hasClassRegions ? { p, k in UInt8(c.classification(of: c.toDrawing(p, drawingUnit: unit), original: Int(k))) } : nil, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, progress: { ph, fr in DispatchQueue.main.async { phase = ph; fraction = fr } }, isCancelled: { flag.value })
                let desc = "From point cloud \(c.name): \(filter.rawValue.lowercased()), \(String(format: "%.2f", cellSize)) \(unit.abbreviation) grid, \(r.grid.pointsRead.formatted()) points read" + (r.vertices.count != r.groundCells ? "" : "")
                let s = TinSurface(name: surfaceName, description: desc, vertices: r.vertices, triangles: r.triangles, majorContourInterval: majorC, minorContourInterval: minorC, maximumTriangleLength: opts.maximumTriangleLength)
                DispatchQueue.main.async {
                    guard s.triangles.count >= 1 else { running = false; error = "No surface: fewer than three usable points."; return }
                    commands.addPointCloudSurface(s, pointsRead: r.grid.pointsRead, cells: r.grid.occupied, ground: r.groundCells)
                    dismiss()
                }
            } catch is PointCloudIndexer.Cancelled {
                DispatchQueue.main.async { dismiss() }
            } catch {
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }
}
