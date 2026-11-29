import SwiftUI
import AppKit
import CivilCore

// Point cloud sheets: Attach (indexes a LAS/LAZ into COPC with progress),
// Point Cloud Manager, Style, and the Inspector editor.

struct AttachPointCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let url: URL
    @Environment(\.closeDialog) private var dismiss

    struct Info {
        var pointCount: UInt64
        var version: String
        var format: Int
        var compressed: Bool
        var isCOPC: Bool
        var unit: LinearUnit?
        var crs: String?
        var minimum: Point3D
        var maximum: Point3D
        var fileSize: Int
        var hasColor: Bool
        var needsConversion = false
        var formatText: String? = nil
    }

    @State private var info: Info?
    @State private var loadError: String?
    @State private var name = ""
    @State private var layer = ""
    @State private var unitChoice = "auto"
    @State private var output: URL?
    @State private var useInPlace = true
    @State private var indexing = false
    @State private var phase = ""
    @State private var fraction = 0.0
    @State private var cancelled = false
    @State private var indexError: String?

    private var p: Project { document.project }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Attach Point Cloud").font(.headline)
            Text(url.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            Form {
                if let i = info {
                    Section("File") {
                        LabeledContent("Points", value: i.pointCount > 0 ? i.pointCount.formatted() : "unknown until converted")
                        LabeledContent("Format", value: i.formatText ?? "LAS \(i.version), point format \(i.format)\(i.compressed ? ", LAZ" : "")\(i.isCOPC ? ", COPC octree" : "")\(i.hasColor ? ", RGB" : "")")
                        if !i.needsConversion {
                            LabeledContent("Coordinate system", value: i.crs ?? "none in file")
                            LabeledContent("Extents", value: String(format: "X %.2f–%.2f  Y %.2f–%.2f  Z %.2f–%.2f", i.minimum.x, i.maximum.x, i.minimum.y, i.maximum.y, i.minimum.z, i.maximum.z))
                        } else {
                            Text("Converted to LAS (1 mm resolution), then indexed. The file carries no coordinate system; choose the unit below.").font(.caption).foregroundStyle(.secondary)
                        }
                        LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(i.fileSize), countStyle: .file))
                    }
                    Section("Attach as") {
                        TextField("Name", text: $name)
                        Picker("Layer", selection: $layer) { ForEach(p.layers) { l in Text(l.name).tag(l.name) } }
                        Picker("File unit", selection: $unitChoice) {
                            Text(i.unit.map { "Detected: \($0.rawValue)" } ?? "Same as drawing (\(p.linearUnit.rawValue))").tag("auto")
                            ForEach(LinearUnit.allCases, id: \.rawValue) { u in Text(u.rawValue).tag(u.rawValue) }
                        }
                        if i.unit != nil, i.unit != p.linearUnit, unitChoice == "auto" {
                            Text("Coordinates will be converted to the drawing's \(p.linearUnit.rawValue).").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section("Index") {
                        if i.isCOPC { Toggle("Use the COPC file where it is", isOn: $useInPlace) }
                        if !i.isCOPC || !useInPlace {
                            HStack {
                                Text(output?.path ?? "").font(.caption).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Choose…") { chooseOutput() }
                            }
                            Text(i.isCOPC ? "The file is re-indexed into a new COPC file." : "The file is indexed once into a COPC octree (a standard LAZ 1.4 any GIS tool can read); the drawing references that file.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if let e = loadError {
                    Text(e).foregroundStyle(.red)
                } else {
                    ProgressView("Reading header…")
                }
            }
            .formStyle(.grouped)
            if indexing {
                ProgressView(value: fraction) { Text(phase.isEmpty ? "Indexing…" : phase) }
            }
            if let e = indexError { Text(e).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancel") { cancelled = true; if !indexing { dismiss() } }.keyboardShortcut(.cancelAction)
                Button(indexing ? "Indexing…" : "Attach") { attach() }.keyboardShortcut(.defaultAction).disabled(info == nil || indexing || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { load() }
    }

    private func load() {
        layer = p.currentLayer
        name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".copc", with: "")
        output = commands.defaultCopcURL(for: url)
        let u = url
        DispatchQueue.global(qos: .userInitiated).async {
            if PointCloudConverter.needsConversion(u) {
                do {
                    let pr = try PointCloudConverter.probe(u)
                    let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
                    let i = Info(pointCount: pr.pointCount ?? 0, version: "", format: 0, compressed: false, isCOPC: false, unit: nil, crs: nil, minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 0, y: 0, z: 0), fileSize: size, hasColor: pr.hasColor, needsConversion: true, formatText: pr.format + (pr.scans > 1 ? ", \(pr.scans) scans" : "") + (pr.hasColor ? ", RGB" : ""))
                    DispatchQueue.main.async { info = i }
                } catch {
                    DispatchQueue.main.async { loadError = error.localizedDescription }
                }
                return
            }
            do {
                let f = try LasFile(url: u)
                let i = Info(pointCount: f.header.pointCount, version: f.header.version, format: Int(f.header.pointFormat), compressed: f.header.isCompressed, isCOPC: f.isCOPC, unit: f.crsUnit, crs: f.wkt.flatMap { AttachPointCloudSheet.crsName(fromWKT: $0) }, minimum: f.header.min, maximum: f.header.max, fileSize: f.fileSize, hasColor: f.header.layout.rgbOffset != nil)
                DispatchQueue.main.async { info = i }
            } catch {
                DispatchQueue.main.async { loadError = error.localizedDescription }
            }
        }
    }

    private func chooseOutput() {
        let panel = NSSavePanel()
        panel.title = "Index Point Cloud"
        panel.nameFieldStringValue = output?.lastPathComponent ?? "cloud.copc.laz"
        panel.directoryURL = output?.deletingLastPathComponent()
        if panel.runModal() == .OK, let u = panel.url { output = u }
    }

    private var chosenUnit: LinearUnit? { unitChoice == "auto" ? info?.unit : LinearUnit(rawValue: unitChoice) }

    private func attach() {
        guard let i = info else { return }
        let unit = chosenUnit
        let crs = i.crs
        let cloudName = name.trimmingCharacters(in: .whitespaces)
        let cloudLayer = layer
        if i.isCOPC && useInPlace {
            commands.addPointCloud(PointCloud(name: cloudName, path: url.path, sourcePath: url.path, layer: cloudLayer, unit: unit, coordinateSystem: crs, pointCount: i.pointCount, minimum: i.minimum, maximum: i.maximum))
            dismiss()
            return
        }
        guard let out = output else { return }
        indexing = true; indexError = nil; cancelled = false; fraction = 0; phase = PointCloudIndexer.Phase.counting.rawValue
        let src = url
        let cancelledFlag = CancelFlag()
        cancelFlag = cancelledFlag
        DispatchQueue.global(qos: .userInitiated).async {
            var temp: URL? = nil
            defer { if let t = temp { try? FileManager.default.removeItem(at: t) } }
            do {
                var sourceURL = src
                if PointCloudConverter.needsConversion(src) {
                    let t = out.deletingLastPathComponent().appendingPathComponent(".\(out.deletingPathExtension().deletingPathExtension().lastPathComponent)-convert-\(UUID().uuidString.prefix(6)).las")
                    temp = t
                    DispatchQueue.main.async { phase = "Converting \(src.pathExtension.uppercased())…" }
                    let cr = try PointCloudConverter.convertToLAS(src, to: t, progress: { fr in DispatchQueue.main.async { fraction = fr * 0.3 } }, isCancelled: { cancelledFlag.value })
                    if cr.skipped > 0 { DispatchQueue.main.async { document.viewState.log("\(cr.skipped) invalid or unreadable points skipped in \(src.lastPathComponent).") } }
                    sourceURL = t
                }
                let f = try LasFile(url: sourceURL)
                let convertShare = temp == nil ? 0.0 : 0.3
                let r = try PointCloudIndexer.build(source: f, to: out, progress: { ph, fr in
                    DispatchQueue.main.async { phase = "\(ph.rawValue)…"; fraction = convertShare + fr * (1 - convertShare) }
                }, isCancelled: { cancelledFlag.value })
                DispatchQueue.main.async {
                    commands.addPointCloud(PointCloud(name: cloudName, path: out.path, sourcePath: src.path, layer: cloudLayer, unit: unit, coordinateSystem: crs, pointCount: r.pointCount, minimum: r.minimum, maximum: r.maximum))
                    document.viewState.log("Indexed \(r.pointCount.formatted()) points into \(r.nodeCount) octree nodes (\(r.levels) levels), \(ByteCountFormatter.string(fromByteCount: Int64(r.byteCount), countStyle: .file)).")
                    dismiss()
                }
            } catch is PointCloudIndexer.Cancelled {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { dismiss() }
            } catch {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { indexing = false; indexError = error.localizedDescription }
            }
        }
    }

    @State private var cancelFlag: CancelFlag?
    final class CancelFlag { var value = false }

    /// The first name in a WKT string (`PROJCS["NAD83 / California zone 5 (ftUS)",…`).
    static func crsName(fromWKT wkt: String) -> String? {
        guard let open = wkt.firstIndex(of: "\""), let close = wkt[wkt.index(after: open)...].firstIndex(of: "\"") else { return nil }
        let s = String(wkt[wkt.index(after: open)..<close])
        return s.isEmpty ? nil : s
    }
}

extension AttachPointCloudSheet {
    /// Keeps the cancel flag alive while indexing.
    fileprivate var isCancelled: Bool { cancelFlag?.value ?? false }
}

// MARK: - Point Cloud Manager

struct PointCloudManagerSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @ObservedObject var cache: PointCloudCache
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: UUID?

    init(document: ProjectDocument, commands: AppCommands) {
        self.document = document; self.commands = commands; self.cache = document.pointClouds
    }

    private var p: Project { document.project }
    private var current: PointCloud? { p.pointCloud(id: selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Point Cloud Manager").font(.headline)
            Table(p.pointClouds, selection: $selected) {
                TableColumn("Name") { c in Text(c.name) }
                TableColumn("Status") { c in Text(cache.status(of: c).text) }
                TableColumn("Points") { c in Text(c.pointCount.formatted()) }
                TableColumn("Unit") { c in Text((c.unit ?? p.linearUnit).rawValue) }
                TableColumn("Layer") { c in Text(c.layer) }
                TableColumn("Style") { c in Text(c.style.colorMode.rawValue) }
                TableColumn("Crops") { c in Text("\(c.crops.count)") }
            }
            .frame(minHeight: 180)
            if let c = current {
                VStack(alignment: .leading, spacing: 4) {
                    Text("File: \(c.path)" + (c.isRelative ? " (relative)" : "")).font(.caption).lineLimit(1).truncationMode(.middle)
                    if let s = c.sourcePath { Text("Source: \(s)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    if let l = cache.loaded(c) { Text("Octree: \(l.hierarchy.entries.count) nodes, \(l.hierarchy.maxLevel + 1) levels; \(l.loadedCount) loaded, \(ByteCountFormatter.string(fromByteCount: Int64(l.bytesLoaded), countStyle: .memory)) in memory").font(.caption).foregroundStyle(.secondary) }
                }
            }
            HStack {
                Button("Attach…") { dismiss(); commands.attachPointCloud() }
                Button("Style…") { if let c = current { dismiss(); commands.present(.pointCloudStyle(c.id)) } }.disabled(current == nil)
                Button(current?.isUnloaded == true ? "Reload" : "Unload") { if let c = current { commands.setPointCloudUnloaded(c.id, !c.isUnloaded) } }.disabled(current == nil)
                Button("Re-read File") { commands.reloadPointCloud(current?.id) }
                Button("Zoom to") { if let c = current { document.viewState.selectedRefs = [.pointCloud(c.id)]; document.viewState.selection = .pointCloud(c.id); commands.zoomExtents() } }.disabled(current == nil)
                Button("Detach", role: .destructive) { if let c = current { commands.detachPointCloud(c.id); selected = nil } }.disabled(current == nil)
                Spacer()
                Picker("Budget", selection: Binding(get: { PointCloudSettings.budget }, set: { PointCloudSettings.budget = $0; document.objectWillChange.send() })) {
                    ForEach(PointCloudSettings.budgetChoices, id: \.self) { Text("\($0 / 1_000_000) M points").tag($0) }
                }.frame(width: 190)
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 820, height: 420)
        .onAppear { selected = p.pointClouds.first?.id }
    }
}

// MARK: - Style

struct PointCloudStyleSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let cloudID: UUID
    @Environment(\.closeDialog) private var dismiss

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Point Cloud Style").font(.headline)
            if let c = cloud { editor(c) } else { Text("The point cloud is no longer in the drawing.") }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 560, height: 620)
    }

    private func set(_ c: PointCloud, _ change: (inout PointCloudStyle) -> Void) {
        var s = c.style; change(&s); commands.setPointCloudStyle(c.id, s)
    }

    @ViewBuilder private func editor(_ c: PointCloud) -> some View {
        let s = c.style
        let zr = c.elevationRange(drawingUnit: p.linearUnit)
        let loaded = document.pointClouds.loaded(c)
        Form {
            Section("Colour") {
                Picker("Colour by", selection: Binding(get: { s.colorMode }, set: { v in set(c) { $0.colorMode = v } })) {
                    ForEach(PointCloudStyle.ColorMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                if s.colorMode == .scan, let l = loaded, !l.hasColor { Text("The file has no RGB; intensity is shown instead.").font(.caption).foregroundStyle(.secondary) }
                if s.colorMode == .single { NumberField(label: "Colour (ACI)", value: Binding(get: { Double(s.singleColor) }, set: { v in set(c) { $0.singleColor = max(1, min(255, Int(v))) } })) }
                if s.colorMode == .elevation {
                    Toggle("Range from the cloud (\(String(format: "%.2f – %.2f", zr.lowerBound, zr.upperBound)))", isOn: Binding(get: { s.elevationMin == nil }, set: { auto in set(c) { $0.elevationMin = auto ? nil : zr.lowerBound; $0.elevationMax = auto ? nil : zr.upperBound } }))
                    if s.elevationMin != nil {
                        NumberField(label: "Minimum elevation", value: Binding(get: { s.elevationMin ?? zr.lowerBound }, set: { v in set(c) { $0.elevationMin = v } }))
                        NumberField(label: "Maximum elevation", value: Binding(get: { s.elevationMax ?? zr.upperBound }, set: { v in set(c) { $0.elevationMax = v } }))
                    }
                }
                if s.colorMode == .intensity {
                    let auto = loaded?.intensityRange ?? (0, 65535)
                    Toggle("Stretch from the data (\(Int(auto.0)) – \(Int(auto.1)))", isOn: Binding(get: { s.intensityMin == nil }, set: { a in set(c) { $0.intensityMin = a ? nil : auto.0; $0.intensityMax = a ? nil : auto.1 } }))
                    if s.intensityMin != nil {
                        NumberField(label: "Minimum intensity", value: Binding(get: { s.intensityMin ?? auto.0 }, set: { v in set(c) { $0.intensityMin = v } }))
                        NumberField(label: "Maximum intensity", value: Binding(get: { s.intensityMax ?? auto.1 }, set: { v in set(c) { $0.intensityMax = v } }))
                    }
                }
            }
            Section("Points") {
                HStack { Text("Point size"); Slider(value: Binding(get: { s.pointSize }, set: { v in set(c) { $0.pointSize = v.rounded() } }), in: 1...8, step: 1); Text("\(Int(s.pointSize)) px").frame(width: 40) }
                Toggle("Eye-Dome Lighting (relief shading)", isOn: Binding(get: { s.eyeDomeLighting }, set: { v in set(c) { $0.eyeDomeLighting = v } }))
                HStack { Text("Density"); Slider(value: Binding(get: { s.density }, set: { v in set(c) { $0.density = v } }), in: 0.05...1); Text("\(Int(s.density * 100)) %").frame(width: 40) }
                Text("Density is the share of the \(PointCloudSettings.budget / 1_000_000) M-point budget this cloud may draw per frame (POINTCLOUDDENSITY).").font(.caption).foregroundStyle(.secondary)
            }
            Section("Classification") {
                Picker("Show", selection: Binding(get: { s.classFilter }, set: { f in set(c) { $0.setClassFilter(f) } })) {
                    ForEach(PointCloudStyle.ClassFilter.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                }
                Text("Ground is class 2. Custom keeps the checkboxes below; Classify Ground and Classify Region give an unclassified scan its classes.").font(.caption).foregroundStyle(.secondary)
                let codes = Array(Set(Array(0...18) + Array(s.classificationColors.keys) + Array(s.hiddenClasses.filter { $0 > 18 && s.classFilter == .custom }) + c.classRegions.map(\.toClass))).sorted()
                ForEach(codes, id: \.self) { code in
                    HStack {
                        Toggle("", isOn: Binding(get: { !s.hiddenClasses.contains(code) }, set: { on in set(c) { if on { $0.hiddenClasses.remove(code) } else { $0.hiddenClasses.insert(code) } } })).labelsHidden()
                        Text("\(code)").frame(width: 28, alignment: .trailing).monospacedDigit()
                        Text(p.pointCloudClassName(code)).frame(maxWidth: .infinity, alignment: .leading)
                        Circle().fill(Color(nsColor: ThemeStore.shared.canvas.aci(s.color(forClass: code)))).frame(width: 12, height: 12)
                        TextField("ACI", value: Binding(get: { s.color(forClass: code) }, set: { v in set(c) { $0.classificationColors[code] = max(1, min(255, v)) } }), format: .number).frame(width: 50)
                    }
                }
                Button("Reset colours") { set(c) { $0.classificationColors = [:]; $0.hiddenClasses = [] } }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Inspector editor

struct PointCloudEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @ObservedObject var cache: PointCloudCache
    let index: Int
    @State private var name = ""

    init(document: ProjectDocument, commands: AppCommands, index: Int) {
        self.document = document; self.commands = commands; self.index = index; self.cache = document.pointClouds
    }

    private var p: Project { document.project }

    var body: some View {
        if index < p.pointClouds.count { editor(p.pointClouds[index]) }
    }

    private func edit(_ c: PointCloud, _ change: (inout PointCloud) -> Void) {
        var n = c; change(&n); commands.updatePointCloud(n)
    }

    @ViewBuilder private func editor(_ c: PointCloud) -> some View {
        let st = cache.status(of: c)
        SectionHeader("Point Cloud")
        Form {
            Section("Cloud") {
                TextField("Name", text: Binding(get: { name.isEmpty ? c.name : name }, set: { name = $0 }), onCommit: { commands.renamePointCloud(c.id, to: name); name = "" })
                LabeledContent("Status", value: st.text)
                LabeledContent("Points", value: c.pointCount.formatted())
                LabeledContent("File", value: c.path + (c.isRelative ? " (relative)" : ""))
                if let s = c.sourcePath, s != c.path { LabeledContent("Source", value: s) }
                LabeledContent("Coordinate system", value: c.coordinateSystem ?? "—")
                Picker("File unit", selection: Binding(get: { c.unit?.rawValue ?? "drawing" }, set: { v in edit(c) { $0.unit = LinearUnit(rawValue: v) } })) {
                    Text("Same as drawing").tag("drawing")
                    ForEach(LinearUnit.allCases, id: \.rawValue) { u in Text(u.rawValue).tag(u.rawValue) }
                }
                Picker("Layer", selection: Binding(get: { c.layer }, set: { v in edit(c) { $0.layer = v } })) { ForEach(p.layers) { l in Text(l.name).tag(l.name) } }
                Toggle("Unloaded", isOn: Binding(get: { c.isUnloaded }, set: { v in commands.setPointCloudUnloaded(c.id, v) }))
            }
            Section("Placement") {
                NumberField(label: "Insertion X", value: Binding(get: { c.placement.position.x }, set: { v in edit(c) { $0.placement.position.x = v } }))
                NumberField(label: "Insertion Y", value: Binding(get: { c.placement.position.y }, set: { v in edit(c) { $0.placement.position.y = v } }))
                NumberField(label: "Scale", value: Binding(get: { c.placement.scale.dx }, set: { v in guard v != 0 else { return }; edit(c) { $0.placement.scale = Vector2D(dx: v, dy: v) } }))
                NumberField(label: "Rotation", value: Binding(get: { c.placement.rotation * 180 / .pi }, set: { v in edit(c) { $0.placement.rotation = v * .pi / 180 } }))
                LabeledContent("Extents (file)", value: String(format: "X %.2f–%.2f  Y %.2f–%.2f  Z %.2f–%.2f", c.minimum.x, c.maximum.x, c.minimum.y, c.maximum.y, c.minimum.z, c.maximum.z))
            }
            Section("Display") {
                Picker("Colour by", selection: Binding(get: { c.style.colorMode }, set: { v in edit(c) { $0.style.colorMode = v } })) { ForEach(PointCloudStyle.ColorMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) } }
                HStack { Text("Point size"); Slider(value: Binding(get: { c.style.pointSize }, set: { v in edit(c) { $0.style.pointSize = v.rounded() } }), in: 1...8, step: 1); Text("\(Int(c.style.pointSize)) px").frame(width: 40) }
                Toggle("Eye-Dome Lighting", isOn: Binding(get: { c.style.eyeDomeLighting }, set: { v in edit(c) { $0.style.eyeDomeLighting = v } }))
                HStack { Text("Density"); Slider(value: Binding(get: { c.style.density }, set: { v in edit(c) { $0.style.density = v } }), in: 0.05...1); Text("\(Int(c.style.density * 100)) %").frame(width: 40) }
                Picker("Show", selection: Binding(get: { c.style.classFilter }, set: { f in commands.setPointCloudClassFilter(c.id, f) })) {
                    ForEach(PointCloudStyle.ClassFilter.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                }
                HStack {
                    NumberField(label: "Draw order", value: Binding(get: { Double(c.drawOrder) }, set: { v in edit(c) { $0.drawOrder = Int(v.rounded()) } }), format: "%.0f")
                    Button("Front") { commands.drawOrder([.pointCloud(c.id)], .front) }
                    Button("Back") { commands.drawOrder([.pointCloud(c.id)], .back) }
                }
                Button("Style…") { commands.present(.pointCloudStyle(c.id)) }
            }
            Section("Classification regions (\(c.classRegions.count))") {
                if c.classRegions.isEmpty { Text("No regions — Classify Region (POINTCLOUDCLASSIFY) assigns a class to the points inside a drawn polygon. Regions apply on top of the file; Export and Classify Ground bake them in.").font(.caption).foregroundStyle(.secondary) }
                ForEach(c.classRegions) { r in
                    HStack {
                        Toggle(r.name + " (\(r.vertices.count) vertices" + (r.fromClass.map { ", from \($0)" } ?? "") + (r.minZ != nil || r.maxZ != nil ? String(format: ", Z %@–%@", r.minZ.map { String(format: "%.2f", $0) } ?? "−∞", r.maxZ.map { String(format: "%.2f", $0) } ?? "∞") : "") + ")", isOn: Binding(get: { r.isEnabled }, set: { v in var n = r; n.isEnabled = v; commands.updatePointCloudClassRegion(c.id, n) }))
                        Picker("", selection: Binding(get: { r.toClass }, set: { v in var n = r; n.toClass = v; n.name = document.project.pointCloudClassName(v); commands.updatePointCloudClassRegion(c.id, n) })) {
                            ForEach(document.project.pointCloudClassCodes(for: c), id: \.self) { k in Text("\(k) \(document.project.pointCloudClassName(k))").tag(k) }
                        }.labelsHidden().frame(width: 150)
                        Button(role: .destructive) { commands.removePointCloudClassRegion(c.id, r.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Classify Region…") { commands.run("POINTCLOUDCLASSIFY") }
                    Button("Remove All") { commands.clearPointCloudClassRegions(c.id) }.disabled(c.classRegions.isEmpty)
                }
            }
            let listed = document.project.cropBoundaries + c.ownCrops
            Section("Crops (\(listed.count))") {
                let boxes = document.project.cropBoxes
                if !boxes.isEmpty {
                    Text("\(boxes.count) crop box\(boxes.count == 1 ? "" : "es") in the drawing crop\(boxes.count == 1 ? "s" : "") this cloud with every other. Click a box's outline to select it: its numbers are its own Properties.").font(.caption).foregroundStyle(.secondary)
                }
                if !document.project.cropBoundaries.isEmpty, document.project.pointClouds.count > 1 {
                    Text("Boundaries crop every cloud in the drawing; a selected piece is this cloud's own.").font(.caption).foregroundStyle(.secondary)
                }
                if listed.isEmpty { Text("No crops — Crop Box puts a box with grips round the cloud; POINTCLOUDCROP adds a rectangular, polygonal or circular boundary.").font(.caption).foregroundStyle(.secondary) }
                ForEach(listed) { crop in
                    HStack {
                        Toggle(crop.name + (crop.box != nil ? "" : crop.volume.map { " (selected piece, \($0.pieces.count) shape\($0.pieces.count == 1 ? "" : "s"))" } ?? " (\(crop.vertices.count) vertices)"), isOn: Binding(get: { crop.isEnabled }, set: { v in var n = crop; n.isEnabled = v; commands.updatePointCloudCrop(c.id, n) }))
                        Toggle("Invert", isOn: Binding(get: { crop.inverted }, set: { v in var n = crop; n.inverted = v; commands.updatePointCloudCrop(c.id, n) }))
                        Button(role: .destructive) { commands.removePointCloudCrop(c.id, crop.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                    if crop.minZ != nil || crop.maxZ != nil {
                        HStack {
                            NumberField(label: "Min Z", value: Binding(get: { crop.minZ ?? -1e9 }, set: { v in var n = crop; n.minZ = v; commands.updatePointCloudCrop(c.id, n) }))
                            NumberField(label: "Max Z", value: Binding(get: { crop.maxZ ?? 1e9 }, set: { v in var n = crop; n.maxZ = v; commands.updatePointCloudCrop(c.id, n) }))
                        }
                    }
                }
                HStack {
                    Button("Crop Box") { document.viewState.selectedRefs = [.pointCloud(c.id)]; commands.run("POINTCLOUDCROPBOX") }
                    Button("Crop…") { commands.run("POINTCLOUDCROP") }
                    Button("Remove All") { commands.clearPointCloudCrops(c.id) }.disabled(listed.isEmpty)
                    Button("Create Surface…") { commands.present(.createSurfaceFromPointCloud(c.id)) }
                }
            }
            Section("Octree") {
                if let l = st.loaded {
                    LabeledContent("Nodes", value: "\(l.hierarchy.entries.count) (\(l.hierarchy.maxLevel + 1) levels)")
                    LabeledContent("Loaded", value: "\(l.loadedCount) nodes, \(ByteCountFormatter.string(fromByteCount: Int64(l.bytesLoaded), countStyle: .memory))")
                    LabeledContent("Root spacing", value: String(format: "%.3f %@", l.hierarchy.info.spacing, (c.unit ?? p.linearUnit).abbreviation))
                }
                HStack {
                    Button("Re-read File") { commands.reloadPointCloud(c.id) }
                    Button("Zoom to") { document.viewState.selection = .pointCloud(c.id); commands.zoomExtents() }
                    Button("Detach", role: .destructive) { commands.detachPointCloud(c.id) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
