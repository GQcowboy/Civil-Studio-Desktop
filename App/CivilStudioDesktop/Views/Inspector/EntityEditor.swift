import SwiftUI
import CivilCore

/// Properties palette for a plain AutoCAD entity: general properties
/// (layer, colour, linetype, elevation) and the geometry fields of its type.
struct EntityEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var engine: CommandEngine
    let index: Int

    private var p: Project { document.project }

    var body: some View {
        // The index can be stale for one pass while model space is replaced (Block Editor, undo).
        if index < p.entities.count { editor(p.entities[index]) }
    }

    @ViewBuilder private func editor(_ e: DrawingEntity) -> some View {
        SectionHeader(e.typeName)
        Form {
            Section("General") {
                Picker("Layer", selection: Binding(get: { e.layer }, set: { v in edit { $0.layer = v } })) {
                    ForEach(p.layers) { l in Text(l.name).tag(l.name) }
                }
                Picker("Color", selection: Binding(get: { e.color ?? -1 }, set: { v in edit { $0.color = v == -1 ? nil : v } })) {
                    Text("ByLayer").tag(-1)
                    Text("ByBlock").tag(0)
                    ForEach(1...9, id: \.self) { i in Text(ACIPalette.names[i] ?? "\(i)").tag(i) }
                    if let c = e.color, c > 9 { Text("\(c)").tag(c) }
                }
                Picker("Linetype", selection: Binding(get: { e.linetype ?? "ByLayer" }, set: { v in edit { $0.linetype = v == "ByLayer" ? nil : v } })) {
                    Text("ByLayer").tag("ByLayer")
                    Text("ByBlock").tag(DrawingEntity.byBlockLinetype)
                    ForEach(Layer.linetypes, id: \.self) { Text($0).tag($0) }
                }
                NumberField(label: "Elevation", value: Binding(get: { e.elevation }, set: { v in edit { $0.elevation = v } }))
            }
            Section("Geometry") { geometry(e) }
        }
        .formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Move") { engine.run("MOVE") }
            Button("Copy") { engine.run("COPY") }
            Button("Rotate") { engine.run("ROTATE") }
            Button("Erase", role: .destructive) { engine.run("ERASE") }
        }.controlSize(.small)
        if e.geometry.isInsert {
            HStack {
                Button("Edit Block") { engine.run("BEDIT") }
                Button("Edit Attributes…") { engine.run("EATTEDIT") }.disabled(p.block(id: e.geometry.blockID)?.attributes.isEmpty ?? true)
                Button("Explode") { engine.run("EXPLODE") }
            }.controlSize(.small)
        }
    }

    @ViewBuilder private func geometry(_ e: DrawingEntity) -> some View {
        switch e.geometry {
        case .line(let a, let b):
            point("Start", a) { q in edit { $0.geometry = .line(start: q, end: b) } }
            point("End", b) { q in edit { $0.geometry = .line(start: a, end: q) } }
            LabeledContent("Length", value: String(format: "%.4f", e.length))
            LabeledContent("Angle", value: String(format: "%.4f°", CadGeometry.normalizeAngle((b - a).angle) * 180 / .pi))
            LabeledContent("Bearing", value: Bearing.quadrantBearing(from: a, to: b))
        case .polyline(let v, let closed):
            Toggle("Closed", isOn: Binding(get: { closed }, set: { c in edit { $0.geometry = .polyline(vertices: v, closed: c) } }))
            LabeledContent("Vertices", value: "\(v.count)")
            LabeledContent("Length", value: String(format: "%.4f", e.length))
            if closed { LabeledContent("Area", value: String(format: "%.4f", e.area)) }
            ForEach(Array(v.enumerated()), id: \.offset) { i, vx in
                HStack {
                    Text("V\(i + 1)").frame(width: 32, alignment: .leading).foregroundStyle(.secondary)
                    NumberField(label: "X", value: Binding(get: { vx.point.x }, set: { x in var nv = v; nv[i].point.x = x; edit { $0.geometry = .polyline(vertices: nv, closed: closed) } }))
                    NumberField(label: "Y", value: Binding(get: { vx.point.y }, set: { y in var nv = v; nv[i].point.y = y; edit { $0.geometry = .polyline(vertices: nv, closed: closed) } }))
                    if abs(vx.bulge) > 1e-12 { Text(String(format: "b %.3f", vx.bulge)).font(.caption).foregroundStyle(.secondary) }
                }
            }
        case .circle(let c, let r):
            point("Center", c) { q in edit { $0.geometry = .circle(center: q, radius: r) } }
            NumberField(label: "Radius", value: Binding(get: { r }, set: { v in edit { $0.geometry = .circle(center: c, radius: max(v, 1e-6)) } }))
            LabeledContent("Diameter", value: String(format: "%.4f", 2 * r))
            LabeledContent("Circumference", value: String(format: "%.4f", 2 * .pi * r))
            LabeledContent("Area", value: String(format: "%.4f", e.area))
        case .arc(let c, let r, let a0, let a1):
            point("Center", c) { q in edit { $0.geometry = .arc(center: q, radius: r, startAngle: a0, endAngle: a1) } }
            NumberField(label: "Radius", value: Binding(get: { r }, set: { v in edit { $0.geometry = .arc(center: c, radius: max(v, 1e-6), startAngle: a0, endAngle: a1) } }))
            NumberField(label: "Start angle", value: Binding(get: { a0 * 180 / .pi }, set: { v in edit { $0.geometry = .arc(center: c, radius: r, startAngle: v * .pi / 180, endAngle: a1) } }))
            NumberField(label: "End angle", value: Binding(get: { a1 * 180 / .pi }, set: { v in edit { $0.geometry = .arc(center: c, radius: r, startAngle: a0, endAngle: v * .pi / 180) } }))
            LabeledContent("Arc length", value: String(format: "%.4f", e.length))
        case .point(let q):
            point("Position", q) { np in edit { $0.geometry = .point(np) } }
        case .text(let q, let h, let rot, let value):
            TextField("Contents", text: Binding(get: { value }, set: { s in edit { $0.geometry = .text(insertion: q, height: h, rotation: rot, value: s) } }))
            point("Insertion", q) { np in edit { $0.geometry = .text(insertion: np, height: h, rotation: rot, value: value) } }
            NumberField(label: "Height", value: Binding(get: { h }, set: { v in edit { $0.geometry = .text(insertion: q, height: max(v, 1e-6), rotation: rot, value: value) } }))
            NumberField(label: "Rotation", value: Binding(get: { rot * 180 / .pi }, set: { v in edit { $0.geometry = .text(insertion: q, height: h, rotation: v * .pi / 180, value: value) } }))
        case .xline(let q, let d):
            point("Base point", q) { np in edit { $0.geometry = .xline(point: np, direction: d) } }
            NumberField(label: "Direction", value: Binding(get: { CadGeometry.normalizeAngle(d.angle) * 180 / .pi }, set: { v in edit { $0.geometry = .xline(point: q, direction: Vector2D(dx: cos(v * .pi / 180), dy: sin(v * .pi / 180))) } }))
        case .ray(let q, let d):
            point("Start", q) { np in edit { $0.geometry = .ray(start: np, direction: d) } }
            NumberField(label: "Direction", value: Binding(get: { CadGeometry.normalizeAngle(d.angle) * 180 / .pi }, set: { v in edit { $0.geometry = .ray(start: q, direction: Vector2D(dx: cos(v * .pi / 180), dy: sin(v * .pi / 180))) } }))
        case .insert(let b, let pl, let values):
            Picker("Block", selection: Binding(get: { b }, set: { nb in edit { $0.geometry = .insert(block: nb, placement: pl, attributes: p.block(id: nb)?.defaultAttributeValues ?? []) } })) {
                ForEach(p.namedBlocks) { Text($0.name).tag($0.id) }
                if p.block(id: b)?.isAnonymous == true { Text(p.block(id: b)?.name ?? "?").tag(b) }
            }
            point("Position", pl.position) { np in var n = pl; n.position = np; edit { $0.geometry = .insert(block: b, placement: n, attributes: values) } }
            NumberField(label: "X scale", value: Binding(get: { pl.scale.dx }, set: { v in guard v != 0 else { return }; var n = pl; n.scale.dx = v; edit { $0.geometry = .insert(block: b, placement: n, attributes: values) } }))
            NumberField(label: "Y scale", value: Binding(get: { pl.scale.dy }, set: { v in guard v != 0 else { return }; var n = pl; n.scale.dy = v; edit { $0.geometry = .insert(block: b, placement: n, attributes: values) } }))
            NumberField(label: "Rotation", value: Binding(get: { pl.rotation * 180 / .pi }, set: { v in var n = pl; n.rotation = v * .pi / 180; edit { $0.geometry = .insert(block: b, placement: n, attributes: values) } }))
            if let def = p.block(id: b) {
                LabeledContent("Objects", value: "\(def.entities.count)")
                ForEach(def.attributes) { a in
                    if a.isConstant {
                        LabeledContent(a.tag, value: a.defaultValue)
                    } else {
                        TextField(a.tag + (a.isInvisible ? " (invisible)" : ""), text: Binding(get: { values.first { $0.tag == a.tag }?.value ?? a.defaultValue }, set: { s in
                            var nv = values.filter { $0.tag != a.tag }; nv.append(AttributeValue(tag: a.tag, value: s))
                            let ordered = def.attributes.compactMap { d in nv.first { $0.tag == d.tag } }
                            edit { $0.geometry = .insert(block: b, placement: pl, attributes: ordered) }
                        }))
                    }
                }
            }
        case .attributeDefinition(let a):
            TextField("Tag", text: Binding(get: { a.tag }, set: { s in var n = a; n.tag = AttributeDefinition.normalized(s); edit { $0.geometry = .attributeDefinition(n) } }))
            TextField("Prompt", text: Binding(get: { a.prompt }, set: { s in var n = a; n.prompt = s; edit { $0.geometry = .attributeDefinition(n) } }))
            TextField("Default", text: Binding(get: { a.defaultValue }, set: { s in var n = a; n.defaultValue = s; edit { $0.geometry = .attributeDefinition(n) } }))
            point("Insertion", a.insertion) { np in var n = a; n.insertion = np; edit { $0.geometry = .attributeDefinition(n) } }
            NumberField(label: "Height", value: Binding(get: { a.height }, set: { v in var n = a; n.height = max(v, 1e-6); edit { $0.geometry = .attributeDefinition(n) } }))
            NumberField(label: "Rotation", value: Binding(get: { a.rotation * 180 / .pi }, set: { v in var n = a; n.rotation = v * .pi / 180; edit { $0.geometry = .attributeDefinition(n) } }))
            Toggle("Invisible", isOn: Binding(get: { a.isInvisible }, set: { v in var n = a; n.isInvisible = v; edit { $0.geometry = .attributeDefinition(n) } }))
            Toggle("Constant", isOn: Binding(get: { a.isConstant }, set: { v in var n = a; n.isConstant = v; edit { $0.geometry = .attributeDefinition(n) } }))
        }
    }

    @ViewBuilder private func point(_ label: String, _ q: Point2D, set: @escaping (Point2D) -> Void) -> some View {
        NumberField(label: "\(label) X", value: Binding(get: { q.x }, set: { x in set(Point2D(x: x, y: q.y)) }))
        NumberField(label: "\(label) Y", value: Binding(get: { q.y }, set: { y in set(Point2D(x: q.x, y: y)) }))
    }

    private func edit(_ change: @escaping (inout DrawingEntity) -> Void) {
        guard index < p.entities.count else { return }
        let id = p.entities[index].id
        document.mutate("Edit \(p.entities[index].typeName)") { proj in if let i = proj.entityIndex(id) { change(&proj.entities[i]) } }
    }
}

/// Shown when the selection set holds several objects.
struct MultiSelectionEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var engine: CommandEngine

    var body: some View {
        let refs = viewState.selectedRefs
        let ents = refs.compactMap { $0.drawingID }.compactMap { document.entity($0) }
        SectionHeader("\(refs.count) objects selected")
        let counts = Dictionary(grouping: refs) { r -> String in
            switch r {
            case .drawing(let id): return document.entity(id)?.typeName ?? "ENTITY"
            case .cogoPoint: return "COGO Point"
            case .parcel: return "Parcel"
            case .featureLine: return "Superline"
            case .alignment: return "Alignment"
            case .structure: return "Structure"
            case .pipeRun: return "Pipe Run"
            case .xref: return "External Reference"
            case .pdf: return "PDF Underlay"
            case .pointCloud: return "Point Cloud"
            }
        }
        ForEach(counts.keys.sorted(), id: \.self) { k in LabeledContent(k, value: "\(counts[k]!.count)") }
        if !ents.isEmpty {
            Form {
                Picker("Layer", selection: Binding(get: { Set(ents.map(\.layer)).count == 1 ? ents[0].layer : "*VARIES*" }, set: { v in
                    let ids = Set(ents.map(\.id))
                    document.mutate("Change Layer") { p in for i in p.entities.indices where ids.contains(p.entities[i].id) { p.entities[i].layer = v } }
                })) {
                    if Set(ents.map(\.layer)).count > 1 { Text("*VARIES*").tag("*VARIES*") }
                    ForEach(document.project.layers) { l in Text(l.name).tag(l.name) }
                }
                Picker("Color", selection: Binding(get: { Set(ents.map { $0.color ?? 0 }).count == 1 ? (ents[0].color ?? 0) : -1 }, set: { v in
                    let ids = Set(ents.map(\.id))
                    document.mutate("Change Color") { p in for i in p.entities.indices where ids.contains(p.entities[i].id) { p.entities[i].color = v == 0 ? nil : v } }
                })) {
                    if Set(ents.map { $0.color ?? 0 }).count > 1 { Text("*VARIES*").tag(-1) }
                    Text("ByLayer").tag(0)
                    ForEach(1...9, id: \.self) { i in Text(ACIPalette.names[i] ?? "\(i)").tag(i) }
                }
            }.formStyle(.grouped).scrollDisabled(true)
        }
        HStack {
            Button("Move") { engine.run("MOVE") }
            Button("Copy") { engine.run("COPY") }
            Button("Rotate") { engine.run("ROTATE") }
            Button("Erase", role: .destructive) { engine.run("ERASE") }
        }.controlSize(.small)
        Button("List") { engine.run("LIST") }.controlSize(.small)
    }
}
