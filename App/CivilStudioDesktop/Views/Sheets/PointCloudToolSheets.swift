import SwiftUI
import AppKit
import CivilCore

/// Export Point Cloud: LAS, COPC or PNEZD text of a cloud (inside its crops).
struct ExportPointCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let preselected: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var cloudID: UUID?
    @State private var format: PointCloudExport.Format = .copc
    @State private var honourCrops = true
    @State private var applyRegions = true
    @State private var shownClassesOnly = false
    @State private var running = false
    @State private var fraction = 0.0
    @State private var error: String?
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export Point Cloud").font(.headline)
            Form {
                Picker("Point cloud", selection: $cloudID) { ForEach(p.pointClouds) { c in Text("\(c.name) (\(c.pointCount.formatted()) points)").tag(Optional(c.id)) } }
                Picker("Format", selection: $format) { ForEach(PointCloudExport.Format.allCases, id: \.self) { f in Text(f.rawValue).tag(f) } }
                if let c = cloud, !c.crops.isEmpty { Toggle("Only points inside the crops (\(c.crops.count))", isOn: $honourCrops) }
                if let c = cloud, c.hasClassRegions { Toggle("Bake the classification regions into the classes (\(c.classRegions.count))", isOn: $applyRegions) }
                if let c = cloud, c.style.classFilter != .all { Toggle("Only the classes shown (\(c.style.classFilter.rawValue.lowercased()))", isOn: $shownClassesOnly) }
                Text(format == .pnezd ? "Point number, Northing, Easting, Elevation, Description (classification name) in drawing units." : "File coordinates and all attributes are kept; COPC output is indexed and can be attached again.").font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            if running { ProgressView(value: fraction) { Text("Exporting…") } }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancel") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Export…") { export() }.keyboardShortcut(.defaultAction).disabled(cloud == nil || running)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear { cloudID = preselected ?? p.pointClouds.first?.id }
    }

    private func export() {
        guard let c = cloud, let l = document.pointClouds.loaded(c) else { error = "The point cloud is not loaded."; return }
        let panel = NSSavePanel()
        panel.title = "Export Point Cloud"
        let ext = format == .pnezd ? "csv" : format == .las ? "las" : "copc.laz"
        panel.nameFieldStringValue = c.name + (format == .copc ? ".copc.laz" : "." + ext)
        guard panel.runModal() == .OK, let out = panel.url else { return }
        running = true; error = nil; cancel.value = false; fraction = 0
        let unit = p.linearUnit, crops = honourCrops && !c.crops.isEmpty, flag = cancel, fmt = format
        let regions = applyRegions && c.hasClassRegions, classesOnly = shownClassesOnly && c.style.classFilter != .all
        let accept: ((Point3D, UInt8) -> Bool)? = (crops || classesOnly) ? { q, k in
            let d = c.toDrawing(q, drawingUnit: unit)
            if crops, !c.passesCrops(d) { return false }
            if classesOnly, !c.style.shows(class: Int(k)) { return false }
            return true
        } : nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let n = try PointCloudExport.export(file: l.file, hierarchy: l.hierarchy, format: fmt, to: out, accept: accept, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, classification: regions ? { q, k in UInt8(c.classification(of: c.toDrawing(q, drawingUnit: unit), original: Int(k))) } : nil, progress: { fr in DispatchQueue.main.async { fraction = fr } }, isCancelled: { flag.value })
                DispatchQueue.main.async { document.viewState.log("Exported \(n.formatted()) points to \(out.path)."); dismiss() }
            } catch is PointCloudIndexer.Cancelled {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { dismiss() }
            } catch {
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }
}

/// Classify Ground: points within a tolerance of a surface become class 2.
struct ClassifyPointCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let preselected: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var cloudID: UUID?
    @State private var surfaceID: UUID?
    @State private var tolerance = 0.0
    @State private var running = false
    @State private var fraction = 0.0
    @State private var error: String?
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Classify Ground").font(.headline)
            Form {
                Picker("Point cloud", selection: $cloudID) { ForEach(p.pointClouds) { c in Text("\(c.name) (\(c.pointCount.formatted()) points)").tag(Optional(c.id)) } }
                Picker("Ground surface", selection: $surfaceID) { ForEach(p.surfaces) { s in Text(s.name).tag(Optional(s.id)) } }
                NumberField(label: "Tolerance above/below (\(p.linearUnit.abbreviation))", value: $tolerance, format: "%.2f")
                Text("Points within the tolerance of the surface become Ground (2); ground points farther away become Unclassified (1); other classes are kept, and classification regions are baked in. A new COPC file is written next to the cloud's file and the cloud is switched to it.").font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            if running { ProgressView(value: fraction) { Text("Classifying…") } }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancel") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Classify") { classify() }.keyboardShortcut(.defaultAction).disabled(cloud == nil || surfaceID == nil || running || tolerance <= 0)
            }
        }
        .padding(20).frame(width: 500)
        .onAppear {
            cloudID = preselected ?? p.pointClouds.first?.id
            surfaceID = p.surfaces.last?.id
            tolerance = p.linearUnit.isMetric ? 0.15 : 0.5
        }
    }

    private func classify() {
        guard let c = cloud, let l = document.pointClouds.loaded(c), let s = p.surfaces.first(where: { $0.id == surfaceID }), let url = c.fileURL(hostURL: document.fileURL) else { error = "The point cloud or surface is not available."; return }
        running = true; error = nil; cancel.value = false; fraction = 0
        let out = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().deletingPathExtension().lastPathComponent + "-classified.copc.laz")
        let unit = p.linearUnit, flag = cancel, tol = tolerance
        let query = document.cache.query(for: s)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let (n, g) = try GroundClassifier.classify(file: l.file, hierarchy: l.hierarchy, ground: query, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, tolerance: tol, to: out, classification: c.hasClassRegions ? { q, k in UInt8(c.classification(of: c.toDrawing(q, drawingUnit: unit), original: Int(k))) } : nil, progress: { fr in DispatchQueue.main.async { fraction = fr } }, isCancelled: { flag.value })
                DispatchQueue.main.async {
                    commands.setPointCloudPath(c.id, path: out.path, relative: false)
                    if c.hasClassRegions { commands.clearPointCloudClassRegions(c.id) }   // baked into the new file
                    commands.setPointCloudStyle(c.id, { var st = c.style; st.colorMode = .classification; return st }())
                    document.viewState.log("Classified \(n.formatted()) points: \(g.formatted()) ground (\(String(format: "%.1f", Double(g) / Double(max(n, 1)) * 100)) %). The cloud now uses \(out.lastPathComponent), coloured by classification.")
                    dismiss()
                }
            } catch is PointCloudIndexer.Cancelled {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { dismiss() }
            } catch {
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }
}
