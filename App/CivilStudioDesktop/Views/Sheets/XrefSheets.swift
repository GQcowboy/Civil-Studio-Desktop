import SwiftUI
import UniformTypeIdentifiers
import CivilCore

// External reference sheets: Attach External Reference, the External
// References palette, and the reference properties editor.

/// XATTACH's dialog after the file is chosen.
struct AttachXrefSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let url: URL
    @State var kind: ExternalReference.Kind
    @State private var name = ""
    @State private var relative = true
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var scale = 1.0
    @State private var rotation = 0.0
    @State private var pointOnScreen = true
    @State private var scaleOnScreen = false
    @State private var rotationOnScreen = false
    @State private var summary: ProjectCodec.Summary?

    private var relativePath: String? { ExternalReference.relativePath(of: url, to: document.fileURL) }

    var body: some View {
        SheetFrame(title: "Attach External Reference", primary: "Attach", canSubmit: !name.trimmingCharacters(in: .whitespaces).isEmpty, onSubmit: {
            let useRelative = relative && relativePath != nil
            var xref = ExternalReference(name: document.project.uniqueXrefName(name.trimmingCharacters(in: .whitespaces)), path: useRelative ? relativePath! : url.path, isRelative: useRelative, kind: kind, placement: BlockPlacement(position: Point2D(x: x, y: y), scale: Vector2D(dx: scale, dy: scale), rotation: rotation * .pi / 180), layer: document.project.currentLayer)
            xref.description = summary.map { "\($0.application), \($0.linearUnit.rawValue)" } ?? url.pathExtension.uppercased()
            if pointOnScreen || scaleOnScreen || rotationOnScreen {
                XrefPlaceCommand.preset = (xref, pointOnScreen, scaleOnScreen, rotationOnScreen)
                DispatchQueue.main.async { commands.run("-XATTACHPLACE") }
            } else {
                commands.addXref(xref)
            }
        }) {
            Form {
                LabeledContent("File", value: url.path)
                if let s = summary {
                    LabeledContent("Contents", value: "\(s.entities) entities, \(s.blocks) blocks, \(s.points) points, \(s.surfaces) surfaces, \(s.alignments) alignments, \(s.pipeNetworks) pipe networks · \(s.linearUnit.rawValue)" + (s.linearUnit != document.project.linearUnit ? " (converted to \(document.project.linearUnit.rawValue))" : ""))
                } else if CADFileReader.isCAD(url) {
                    LabeledContent("Contents", value: "\(url.pathExtension.uppercased()): entities, blocks and layers are referenced")
                }
                TextField("Reference name", text: $name)
                Picker("Reference type", selection: $kind) { ForEach(ExternalReference.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Path type", selection: $relative) {
                    Text("Relative path" + (relativePath.map { " (\($0))" } ?? " (not available: save the drawing near the file first)")).tag(true)
                    Text("Full path").tag(false)
                }.disabled(relativePath == nil)
                Section("Insertion point") {
                    Toggle("Specify on-screen", isOn: $pointOnScreen)
                    if !pointOnScreen { NumberField(label: "X", value: $x, format: "%.3f"); NumberField(label: "Y", value: $y, format: "%.3f") }
                }
                Section("Scale") {
                    Toggle("Specify on-screen", isOn: $scaleOnScreen)
                    if !scaleOnScreen { NumberField(label: "Uniform scale", value: $scale, format: "%.4f") }
                }
                Section("Rotation") {
                    Toggle("Specify on-screen", isOn: $rotationOnScreen)
                    if !rotationOnScreen { NumberField(label: "Angle (°)", value: $rotation, format: "%.2f") }
                }
            }.formStyle(.columns)
            Text("Attach: the reference comes along when this drawing is itself referenced. Overlay: it does not. The referenced file stays on disk and is re-read when it changes; nothing in it can be edited here.").font(.caption).foregroundStyle(.secondary).frame(width: 560, alignment: .leading)
        }
        .frame(width: 620)
        .onAppear {
            name = url.deletingPathExtension().lastPathComponent
            if !CADFileReader.isCAD(url), let d = try? Data(contentsOf: url) { summary = try? ProjectCodec.summary(of: d) }
            if relativePath == nil { relative = false }
        }
    }
}

/// XREF: the External References palette.
struct XrefManagerSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @ObservedObject var cache: XrefCache
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: UUID?

    init(document: ProjectDocument, commands: AppCommands) {
        self.document = document; self.commands = commands; self.cache = document.xrefs
    }

    private var p: Project { document.project }
    private var current: ExternalReference? { p.xref(id: selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("External References").font(.headline)
                Spacer()
                Button("Attach…") { commands.attachXref(kind: .attach) }
                Button("Overlay…") { commands.attachXref(kind: .overlay) }
                Button("Reload All") { commands.reloadXref(nil) }.disabled(p.xrefs.isEmpty)
            }
            Table(p.xrefs, selection: $selected) {
                TableColumn("Name") { x in Text(x.name) }.width(140)
                TableColumn("Status") { x in
                    let r = cache.resolved(x)
                    HStack(spacing: 4) {
                        Image(systemName: r.status.isLoaded ? (cache.changedPaths.contains(r.url?.standardizedFileURL.path ?? "") ? "exclamationmark.arrow.circlepath" : "checkmark.circle") : (x.isUnloaded ? "pause.circle" : "xmark.octagon")).foregroundStyle(r.status.isLoaded ? (cache.changedPaths.contains(r.url?.standardizedFileURL.path ?? "") ? .orange : .green) : (x.isUnloaded ? .secondary : .red))
                        Text(cache.changedPaths.contains(r.url?.standardizedFileURL.path ?? "") ? "Needs reloading" : r.status.text)
                    }
                }.width(130)
                TableColumn("Type") { x in Text(x.kind.rawValue) }.width(60)
                TableColumn("Size / date") { x in
                    let r = cache.resolved(x)
                    Text(r.url.flatMap { u -> String? in
                        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return nil }
                        let size = (a[.size] as? Int64).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
                        let date = (a[.modificationDate] as? Date).map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
                        return "\(size) · \(date)"
                    } ?? "—").foregroundStyle(.secondary)
                }.width(170)
                TableColumn("Saved path") { x in Text(x.path).foregroundStyle(.secondary) }
                TableColumn("Found at") { x in Text(cache.resolved(x).url?.path ?? "—").foregroundStyle(.secondary) }
            }
            .frame(minHeight: 200)
            if p.xrefs.isEmpty { Text("No external references. Attach… adds a .civil, .civilstudio, .dwg or .dxf drawing that stays linked to its file.").font(.caption).foregroundStyle(.secondary) }
            if let x = current {
                let r = cache.resolved(x)
                HStack {
                    Button("Reload") { commands.reloadXref(x.id) }
                    Button(x.isUnloaded ? "Load" : "Unload") { commands.setXrefUnloaded(x.id, !x.isUnloaded) }
                    Button("Detach") { commands.detachXref(x.id); selected = nil }
                    Menu("Bind") {
                        Button("Bind (block, layers Name$0$Layer)") { commands.bindXref(x.id, asInsert: false); selected = nil }
                        Button("Insert (merge as-is)") { commands.bindXref(x.id, asInsert: true); selected = nil }
                    }.disabled(!r.status.isLoaded).fixedSize()
                    Button("Open") { commands.openXref(x.id) }.disabled(r.url == nil)
                    Divider().frame(height: 16)
                    Button("Change Path…") { commands.browseXrefPath(x.id) }
                    if x.isRelative { Button("Make Absolute") { commands.setXrefRelative(x.id, false) } }
                    else { Button("Make Relative") { commands.setXrefRelative(x.id, true) }.disabled(ExternalReference.relativePath(of: r.url ?? URL(fileURLWithPath: x.path), to: document.fileURL) == nil) }
                    Button("Zoom to") { document.viewState.selectedRefs = [.xref(x.id)]; commands.zoomExtents(); dismiss() }
                }.controlSize(.small)
                if case .error(let e) = r.status { Text(e).font(.caption).foregroundStyle(.red) }
                if case .notFound(let path) = r.status { Text("Not found: \(path)").font(.caption).foregroundStyle(.red) }
                if !r.nested.isEmpty { Text("Nested: " + r.nested.map { "\($0.xref.name) (\($0.status.text))" }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 860)
        .onAppear { selected = p.xrefs.first?.id }
    }
}

/// Properties palette for a selected external reference.
struct XrefEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @ObservedObject var cache: XrefCache
    let index: Int
    @State private var name = ""

    init(document: ProjectDocument, commands: AppCommands, index: Int) {
        self.document = document; self.commands = commands; self.index = index; self.cache = document.xrefs
    }

    private var p: Project { document.project }

    var body: some View {
        if index < p.xrefs.count { editor(p.xrefs[index]) }
    }

    @ViewBuilder private func editor(_ x: ExternalReference) -> some View {
        let r = cache.resolved(x)
        SectionHeader("External Reference")
        Form {
            Section("Reference") {
                TextField("Name", text: Binding(get: { name.isEmpty ? x.name : name }, set: { name = $0 }), onCommit: { commands.renameXref(x.id, to: name); name = "" })
                Picker("Type", selection: Binding(get: { x.kind }, set: { k in edit(x) { $0.kind = k } })) { ForEach(ExternalReference.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                LabeledContent("Status", value: cache.changedPaths.contains(r.url?.standardizedFileURL.path ?? "") ? "Changed on disk — reload" : r.status.text)
                LabeledContent("Saved path", value: x.path + (x.isRelative ? " (relative)" : ""))
                if let u = r.url { LabeledContent("Found at", value: u.path) }
                Toggle("Unloaded", isOn: Binding(get: { x.isUnloaded }, set: { v in commands.setXrefUnloaded(x.id, v) }))
                Picker("Layer", selection: Binding(get: { x.layer }, set: { v in edit(x) { $0.layer = v } })) { ForEach(p.layers) { l in Text(l.name).tag(l.name) } }
            }
            Section("Placement") {
                NumberField(label: "Insertion X", value: Binding(get: { x.placement.position.x }, set: { v in edit(x) { $0.placement.position.x = v } }))
                NumberField(label: "Insertion Y", value: Binding(get: { x.placement.position.y }, set: { v in edit(x) { $0.placement.position.y = v } }))
                NumberField(label: "X scale", value: Binding(get: { x.placement.scale.dx }, set: { v in guard v != 0 else { return }; edit(x) { $0.placement.scale.dx = v } }))
                NumberField(label: "Y scale", value: Binding(get: { x.placement.scale.dy }, set: { v in guard v != 0 else { return }; edit(x) { $0.placement.scale.dy = v } }))
                NumberField(label: "Rotation", value: Binding(get: { x.placement.rotation * 180 / .pi }, set: { v in edit(x) { $0.placement.rotation = v * .pi / 180 } }))
                if r.status.isLoaded {
                    LabeledContent("Source unit", value: r.sourceUnit.rawValue + (r.sourceUnit != p.linearUnit ? " → \(p.linearUnit.rawValue)" : ""))
                    LabeledContent("Contents", value: "\(r.project.entities.count) entities, \(r.project.points.count) points, \(r.project.surfaces.count) surfaces, \(r.project.alignments.count) alignments, \(r.project.pipeNetworks.count) networks" + (r.nested.isEmpty ? "" : ", \(r.nested.count) nested"))
                }
            }
            Section("Clip") {
                if let c = x.clip {
                    LabeledContent("Boundary", value: "\(c.polygon.count) vertices" + (c.inverted ? ", inverted" : "") + (c.isEnabled ? "" : ", off"))
                    HStack {
                        Toggle("Enabled", isOn: Binding(get: { c.isEnabled }, set: { v in var n = c; n.isEnabled = v; commands.setXrefClip(x.id, n) }))
                        Toggle("Inverted", isOn: Binding(get: { c.inverted }, set: { v in var n = c; n.inverted = v; commands.setXrefClip(x.id, n) }))
                        Button("Delete") { commands.setXrefClip(x.id, nil) }
                    }.controlSize(.small)
                } else {
                    Button("New Boundary (XCLIP)") { document.viewState.selectedRefs = [.xref(x.id)]; commands.run("XCLIP") }.controlSize(.small)
                }
            }
            if r.status.isLoaded, !r.source.layers.isEmpty {
                Section("Reference layers") {
                    ForEach(r.source.layers) { l in
                        let o = x.layerOverrides[l.name] ?? LayerOverride(isOn: true, isFrozen: false)
                        HStack {
                            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(l.color))).frame(width: 10, height: 10)
                            Text(x.name + "|" + l.name)
                            Spacer()
                            Toggle("On", isOn: Binding(get: { o.isOn }, set: { v in var n = o; n.isOn = v; commands.setXrefLayerOverride(x.id, layer: l.name, n) })).toggleStyle(.checkbox)
                            Toggle("Frozen", isOn: Binding(get: { o.isFrozen }, set: { v in var n = o; n.isFrozen = v; commands.setXrefLayerOverride(x.id, layer: l.name, n) })).toggleStyle(.checkbox)
                        }.font(.caption)
                    }
                }
            }
        }.formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Reload") { commands.reloadXref(x.id) }
            Button("Open") { commands.openXref(x.id) }.disabled(r.url == nil)
            Button("Bind…") { commands.run("XBIND") }
            Button("Detach", role: .destructive) { commands.detachXref(x.id) }
        }.controlSize(.small)
        HStack {
            Button("Move") { commands.run("MOVE") }
            Button("Rotate") { commands.run("ROTATE") }
            Button("Scale") { commands.run("SCALE") }
            Button("Manager…") { commands.present(.xrefManager) }
        }.controlSize(.small)
    }

    private func edit(_ x: ExternalReference, _ change: @escaping (inout ExternalReference) -> Void) {
        document.mutate("Edit External Reference") { proj in if let i = proj.xrefIndex(x.id) { change(&proj.xrefs[i]) } }
    }
}
