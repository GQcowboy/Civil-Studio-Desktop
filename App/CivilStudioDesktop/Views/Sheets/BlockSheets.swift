import SwiftUI
import CivilCore

// Block sheets: Insert Block (gallery), Edit Attributes (EATTEDIT), Block
// Attribute Manager (BATTMAN), and the block definition properties editor.

/// Thumbnail of a block: its resolved geometry fitted into the view.
struct BlockPreview: View {
    let project: Project
    let block: BlockDefinition
    var lineColor: Color = .primary

    var body: some View {
        Canvas { ctx, size in
            let ghost = DrawingEntity(geometry: .insert(block: block.id, placement: BlockPlacement(position: .zero), attributes: block.defaultAttributeValues))
            let pieces = BlockResolver.resolve(ghost, in: project)
            var b: Bounds2D? = nil
            for e in pieces { b = Bounds2D.union(b, e.bounds) }
            b = Bounds2D.union(b, Bounds2D(points: [.zero]))
            guard let bb = b else { return }
            let w = max(bb.width, 1e-6), h = max(bb.height, 1e-6)
            let k = min((size.width - 12) / w, (size.height - 12) / h)
            func map(_ p: Point2D) -> CGPoint { CGPoint(x: 6 + (p.x - bb.minX) * k + ((size.width - 12) - w * k) / 2, y: size.height - 6 - (p.y - bb.minY) * k - ((size.height - 12) - h * k) / 2) }
            var path = Path()
            for e in pieces {
                switch e.geometry {
                case .text(let p, let th, let rot, let value):
                    let tw = Double(value.count) * th * 0.7
                    let d = Vector2D(dx: cos(rot), dy: sin(rot)), n = d.leftNormal
                    path.move(to: map(p)); path.addLine(to: map(p + d * tw)); path.addLine(to: map(p + d * tw + n * th)); path.addLine(to: map(p + n * th)); path.closeSubpath()
                case .point(let p):
                    path.addEllipse(in: CGRect(x: map(p).x - 1.5, y: map(p).y - 1.5, width: 3, height: 3))
                default:
                    let pts = e.polylinePoints(chordTolerance: max(w, h) / 200)
                    guard let f = pts.first else { continue }
                    path.move(to: map(f))
                    for q in pts.dropFirst() { path.addLine(to: map(q)) }
                    if e.isClosed { path.closeSubpath() }
                }
            }
            ctx.stroke(path, with: .color(lineColor), lineWidth: 1)
            // Base point marker.
            let o = map(.zero)
            var marker = Path()
            marker.move(to: CGPoint(x: o.x - 4, y: o.y)); marker.addLine(to: CGPoint(x: o.x + 4, y: o.y))
            marker.move(to: CGPoint(x: o.x, y: o.y - 4)); marker.addLine(to: CGPoint(x: o.x, y: o.y + 4))
            ctx.stroke(marker, with: .color(.orange), lineWidth: 1)
        }
    }
}

/// INSERT dialog: pick a block from the gallery, set scale/rotation, then
/// place it in the plan view (the INSERT command continues at the insertion point).
struct InsertBlockSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var blockID: UUID?
    @State private var scaleX = 1.0
    @State private var scaleY = 1.0
    @State private var uniform = true
    @State private var rotation = 0.0
    @State private var explode = false
    @State private var filter = ""

    private var p: Project { document.project }
    private var blocks: [BlockDefinition] { p.namedBlocks.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) } }

    var body: some View {
        SheetFrame(title: "Insert Block", primary: "Insert", canSubmit: blockID != nil, onSubmit: {
            guard let id = blockID else { return }
            InsertCommand.lastBlockName = p.block(id: id)?.name ?? ""
            InsertCommand.preset = (id, Vector2D(dx: scaleX, dy: uniform ? scaleX : scaleY), rotation * .pi / 180, explode)
            DispatchQueue.main.async { commands.run("INSERT") }
        }) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Filter", text: $filter).frame(width: 240)
                    List(selection: $blockID) {
                        ForEach(blocks) { b in
                            HStack {
                                BlockPreview(project: p, block: b).frame(width: 44, height: 44).background(Color.secondary.opacity(0.08)).cornerRadius(4)
                                VStack(alignment: .leading) {
                                    Text(b.name).fontWeight(.medium)
                                    Text("\(b.entities.count) object(s)\(b.attributes.isEmpty ? "" : ", \(b.attributes.count) attribute(s)") · \(p.insertCount(of: b.id)) in drawing").font(.caption).foregroundStyle(.secondary)
                                }
                            }.tag(b.id)
                        }
                    }.frame(width: 300, height: 300)
                    HStack {
                        Button("Create Block…") { commands.run("BLOCK") }
                        Button("From File…") { if let id = commands.importBlockFromFile() { blockID = id } }
                    }.controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if let b = p.block(id: blockID) {
                        BlockPreview(project: p, block: b).frame(width: 240, height: 180).background(Color.secondary.opacity(0.08)).cornerRadius(6)
                        Text(b.description.isEmpty ? "Base point \(String(format: "%.3f, %.3f", b.basePoint.x, b.basePoint.y))" : b.description).font(.caption).foregroundStyle(.secondary).frame(width: 240, alignment: .leading)
                    } else {
                        Rectangle().fill(Color.secondary.opacity(0.08)).frame(width: 240, height: 180).cornerRadius(6).overlay(Text(p.namedBlocks.isEmpty ? "No blocks yet. Draw the symbol, run BLOCK, or insert a drawing from a file." : "Choose a block").font(.caption).foregroundStyle(.secondary).padding())
                    }
                    Form {
                        Toggle("Uniform scale", isOn: $uniform)
                        NumberField(label: uniform ? "Scale" : "X scale", value: $scaleX, format: "%.3f")
                        if !uniform { NumberField(label: "Y scale", value: $scaleY, format: "%.3f") }
                        NumberField(label: "Rotation (°)", value: $rotation, format: "%.2f")
                        Toggle("Explode after insertion", isOn: $explode)
                    }.formStyle(.columns).frame(width: 240)
                    Text("The insertion point is picked in the plan view after Insert (or typed on the command line).").font(.caption).foregroundStyle(.secondary).frame(width: 240, alignment: .leading)
                }
            }
        }
        .frame(width: 640)
        .onAppear {
            blockID = p.block(named: InsertCommand.lastBlockName)?.id ?? p.namedBlocks.first?.id
        }
    }
}

/// EATTEDIT: the attribute values of one block reference.
struct EditAttributesSheet: View {
    @ObservedObject var document: ProjectDocument
    let entityID: UUID
    @State private var values: [String: String] = [:]

    private var entity: DrawingEntity? { document.project.entity(id: entityID) }
    private var def: BlockDefinition? { document.project.block(id: entity?.geometry.blockID) }

    var body: some View {
        SheetFrame(title: "Edit Attributes: \(def?.name ?? "")", primary: "OK", canSubmit: def != nil, onSubmit: {
            guard let def, let e = entity, case .insert(let b, let pl, _) = e.geometry else { return }
            let ordered = def.attributes.map { AttributeValue(tag: $0.tag, value: $0.isConstant ? $0.defaultValue : (values[$0.tag] ?? $0.defaultValue)) }
            document.mutate("Edit Attributes") { p in if let i = p.entityIndex(entityID) { p.entities[i].geometry = .insert(block: b, placement: pl, attributes: ordered) } }
        }) {
            if let def {
                Form {
                    ForEach(def.attributes) { a in
                        if a.isConstant {
                            LabeledContent(a.prompt.isEmpty ? a.tag : a.prompt, value: a.defaultValue)
                        } else {
                            TextField((a.prompt.isEmpty ? a.tag : a.prompt) + (a.isInvisible ? " (invisible)" : ""), text: Binding(get: { values[a.tag] ?? a.defaultValue }, set: { values[a.tag] = $0 }))
                        }
                    }
                }.formStyle(.columns)
                Text("Tags: " + def.attributes.map(\.tag).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 460)
        .onAppear {
            if case .insert(_, _, let vals)? = entity?.geometry { for v in vals { values[v.tag] = v.value } }
        }
    }
}

/// BATTMAN: attribute definitions of a block, with sync to its references.
struct BlockAttributeManagerSheet: View {
    @ObservedObject var document: ProjectDocument
    @State var blockID: UUID
    @State private var attributes: [AttributeDefinition] = []
    @State private var selected: UUID?
    /// The block's attributes as they were when loaded here.
    @State private var opened: [AttributeDefinition]?

    private var p: Project { document.project }

    var body: some View {
        SheetFrame(title: "Block Attribute Manager", primary: "Apply", canSubmit: p.block(id: blockID) != nil, onSubmit: apply,
                   stale: StaleCheck(what: "This block's attributes", changed: { opened != nil && p.block(id: blockID)?.attributes != opened }, reload: load)) {
            Picker("Block", selection: Binding(get: { blockID }, set: { blockID = $0; load() })) {
                ForEach(p.namedBlocks) { Text("\($0.name) (\(p.insertCount(of: $0.id)) references)").tag($0.id) }
            }.frame(width: 360)
            Table(attributes, selection: $selected) {
                TableColumn("Tag") { a in TextField("", text: binding(a, \.tag, normalize: true)) }.width(110)
                TableColumn("Prompt") { a in TextField("", text: binding(a, \.prompt)) }
                TableColumn("Default") { a in TextField("", text: binding(a, \.defaultValue)) }
                TableColumn("Height") { a in TextField("", value: Binding(get: { a.height }, set: { v in update(a) { $0.height = max(v, 1e-6) } }), format: .number.precision(.fractionLength(3))) }.width(70)
                TableColumn("Invisible") { a in Toggle("", isOn: Binding(get: { a.isInvisible }, set: { v in update(a) { $0.isInvisible = v } })).labelsHidden() }.width(60)
                TableColumn("Constant") { a in Toggle("", isOn: Binding(get: { a.isConstant }, set: { v in update(a) { $0.isConstant = v } })).labelsHidden() }.width(60)
            }.frame(width: 640, height: 220)
            HStack {
                Button("Add") { attributes.append(AttributeDefinition(tag: "TAG\(attributes.count + 1)", prompt: "", defaultValue: "", insertion: Point2D(x: 0, y: -Double(attributes.count + 1) * 3), height: attributes.last?.height ?? 2.5)) }
                Button("Remove") { attributes.removeAll { $0.id == selected }; selected = nil }.disabled(selected == nil)
                Button("Move Up") { move(-1) }.disabled(selected == nil)
                Button("Move Down") { move(1) }.disabled(selected == nil)
                Spacer()
                Text("Apply syncs every reference: new tags get the default, removed tags drop their values.").font(.caption).foregroundStyle(.secondary)
            }.controlSize(.small)
        }
        .frame(width: 700)
        .onAppear(perform: load)
    }

    private func load() { attributes = p.block(id: blockID)?.attributes ?? []; opened = p.block(id: blockID)?.attributes }

    private func binding(_ a: AttributeDefinition, _ key: WritableKeyPath<AttributeDefinition, String>, normalize: Bool = false) -> Binding<String> {
        Binding(get: { attributes.first { $0.id == a.id }?[keyPath: key] ?? "" }, set: { v in update(a) { $0[keyPath: key] = normalize ? AttributeDefinition.normalized(v) : v } })
    }

    private func update(_ a: AttributeDefinition, _ change: (inout AttributeDefinition) -> Void) {
        if let i = attributes.firstIndex(where: { $0.id == a.id }) { change(&attributes[i]) }
    }

    private func move(_ delta: Int) {
        guard let s = selected, let i = attributes.firstIndex(where: { $0.id == s }) else { return }
        let j = i + delta
        guard j >= 0, j < attributes.count else { return }
        attributes.swapAt(i, j)
    }

    private func apply() {
        let attrs = attributes.filter { !$0.tag.isEmpty }
        let id = blockID
        document.mutate("Block Attribute Manager") { proj in
            guard let bi = proj.blockIndex(id) else { return }
            proj.blocks[bi].attributes = attrs
            // ATTSYNC: every reference carries exactly the definition's tags, in order.
            func sync(_ e: inout DrawingEntity) {
                guard case .insert(let b, let pl, let values) = e.geometry, b == id else { return }
                let synced = attrs.map { a in AttributeValue(tag: a.tag, value: values.first { $0.tag == a.tag }?.value ?? a.defaultValue) }
                e.geometry = .insert(block: b, placement: pl, attributes: synced)
            }
            for i in proj.entities.indices { sync(&proj.entities[i]) }
            for k in proj.blocks.indices { for i in proj.blocks[k].entities.indices { sync(&proj.blocks[k].entities[i]) } }
        }
        document.cache.invalidateBlocks()
    }
}

/// Properties palette for a block definition picked in the Toolspace.
struct BlockDefinitionEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let index: Int
    @State private var name = ""

    private var p: Project { document.project }

    var body: some View {
        if index < p.blocks.count { editor(p.blocks[index]) }
    }

    @ViewBuilder private func editor(_ b: BlockDefinition) -> some View {
        SectionHeader("Block Definition")
        BlockPreview(project: p, block: b).frame(height: 140).background(Color.secondary.opacity(0.08)).cornerRadius(6)
        Form {
            TextField("Name", text: Binding(get: { name.isEmpty ? b.name : name }, set: { name = $0 }), onCommit: { commands.renameBlock(b.id, to: name); name = "" })
            TextField("Description", text: Binding(get: { b.description }, set: { v in document.mutate("Edit Block Description") { if let i = $0.blockIndex(b.id) { $0.blocks[i].description = v } } }))
            LabeledContent("Base point", value: String(format: "%.3f, %.3f", b.basePoint.x, b.basePoint.y))
            LabeledContent("Objects", value: "\(b.entities.count)")
            LabeledContent("References", value: "\(p.insertCount(of: b.id))")
            if !b.attributes.isEmpty {
                LabeledContent("Attributes", value: b.attributes.map { $0.tag + ($0.isConstant ? " (const)" : "") + ($0.isInvisible ? " (inv)" : "") }.joined(separator: ", "))
            }
            let layers = Set(b.entities.map(\.layer)).sorted()
            LabeledContent("Layers", value: layers.joined(separator: ", "))
        }.formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Insert…") { InsertCommand.lastBlockName = b.name; commands.present(.insertBlock) }
            Button("Edit Block") { commands.beginBlockEdit(b.id) }
            Button("Attributes…") { commands.present(.blockAttributes(b.id)) }
        }.controlSize(.small)
        HStack {
            Button("Write Block…") { commands.writeBlock(blockID: b.id) }
            Button("Delete", role: .destructive) { commands.delete(.block(b.id)) }.disabled(p.insertCount(of: b.id) > 0)
        }.controlSize(.small)
    }
}
