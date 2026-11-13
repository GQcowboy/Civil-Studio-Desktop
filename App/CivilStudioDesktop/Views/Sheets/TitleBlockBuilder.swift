import SwiftUI
import CivilCore

/// The title block builder: the title blocks on the left (three built in,
/// the drawing's own, and a library on this Mac), the selected block drawn as
/// it prints in the middle with its cells clickable, and the block's and the
/// selected cell's settings on the right. A block is a strip along the bottom
/// of the sheet or a column down its right side, divided into cells by
/// splitting; a cell holds a field of the sheet, fixed text or an image (a
/// logo imported into the drawing).
struct TitleBlockBuilder: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let sheetID: UUID?
    @State private var templateID: UUID?
    @State private var cellID: UUID?
    @State private var library = TitleBlockLibrary.load()

    private var p: Project { document.project }
    private var template: TitleBlockTemplate? { p.titleBlockTemplate(id: templateID) }
    private var editable: Bool { template.map { !$0.isBuiltIn } ?? false }
    private var cell: TitleBlockCell? { template?.cells.first { $0.id == cellID } }
    /// The sheet whose values and paper the preview uses.
    private var sample: PlanSheet {
        p.sheet(id: sheetID) ?? p.sheets.first ?? PlanSheet(number: "C-101", title: "Site Plan", titleBlock: SheetTitleBlock(project: p.name))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            list.frame(width: 215)
            preview.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            inspector.frame(width: 318)
        }
        .onAppear { if templateID == nil { templateID = p.sheet(id: sheetID).map { p.titleBlock(for: $0).id } ?? TitleBlockTemplate.standardID } }
        .onChange(of: templateID) { _, _ in cellID = nil }
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            List(selection: $templateID) {
                Section("Built in") {
                    ForEach(TitleBlockTemplate.builtIn) { t in Label(t.name, systemImage: "lock").tag(t.id) }
                }
                Section("This drawing") {
                    ForEach(p.titleBlocks) { t in Label(t.name, systemImage: t.edge == .bottom ? "rectangle.bottomthird.inset.filled" : "rectangle.righthalf.inset.filled").tag(t.id) }
                    if p.titleBlocks.isEmpty { Text("None yet: duplicate a built-in block to start.").font(.caption).foregroundStyle(.secondary) }
                }
            }
            .listStyle(.bordered)
            HStack(spacing: 4) {
                Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.disabled(template == nil).help("Duplicate the selected title block into this drawing, to edit")
                Button { if let id = templateID { commands.removeTitleBlock(id); templateID = TitleBlockTemplate.standardID } } label: { Image(systemName: "minus") }.disabled(!editable).help("Delete the title block")
                Spacer()
                Menu("Library") {
                    Button("Save to the Library on This Mac") { if let t = template { TitleBlockLibrary.save(t, project: p); library = TitleBlockLibrary.load() } }.disabled(template == nil)
                    if !library.isEmpty {
                        Divider()
                        ForEach(library) { e in Button("Add \u{201C}\(e.template.name)\u{201D} to This Drawing") { addFromLibrary(e) } }
                        Divider()
                        Menu("Remove from the Library") { ForEach(library) { e in Button(e.template.name) { TitleBlockLibrary.remove(e.id); library = TitleBlockLibrary.load() } } }
                    }
                }
                .fixedSize().help("Title blocks kept on this Mac for every drawing, with their logos")
            }
            .controlSize(.small)
        }
    }

    /// A copy with new identities, in this drawing.
    private func duplicate() {
        guard var t = template else { return }
        t.id = UUID()
        t.name = p.uniqueName(t.isBuiltIn ? "My " + t.name : t.name + " Copy", existing: p.titleBlocks.map(\.name))
        t.cells = t.cells.map { var c = $0; c.id = UUID(); return c }
        commands.saveTitleBlock(t)
        templateID = t.id
    }

    private func addFromLibrary(_ e: TitleBlockLibrary.Entry) {
        var t = e.template
        t.id = UUID()
        t.name = p.uniqueName(t.name, existing: p.titleBlocks.map(\.name))
        // Its images come along, under new ids when the drawing does not have them yet.
        for image in e.images where p.sheetImage(id: image.id) == nil { document.mutate("Import Image") { $0.sheetImages.append(image) } }
        commands.saveTitleBlock(t)
        templateID = t.id
    }

    // MARK: Preview

    private var preview: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .underPageBackgroundColor))
                if let t = template {
                    let s = sample
                    let f = s.titleBlockFrame(t)
                    // Fitted to the pane, but never so small that the cells are hard to click:
                    // a long strip is drawn larger and scrolls sideways.
                    let fit = min((geo.size.width - 40) / f.width, (geo.size.height - 70) / f.height)
                    let k = max(1, max(fit, min(56, (geo.size.height - 70) / f.height)))
                    let w = f.width * k, h = f.height * k
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: NSImage(data: PlanSheetRenderer.titleBlockPDF(t, sheet: s, document: document)) ?? NSImage())
                                .resizable().frame(width: w, height: h)
                                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                            ForEach(t.cells) { c in
                                let r = CGRect(x: c.x * w, y: (1 - c.y - c.height) * h, width: c.width * w, height: c.height * h)
                                Rectangle()
                                    .fill(Color.accentColor.opacity(cellID == c.id ? 0.16 : 0.001))
                                    .overlay(Rectangle().stroke(cellID == c.id ? Color.accentColor : Color.clear, lineWidth: 2))
                                    .frame(width: max(r.width, 2), height: max(r.height, 2))
                                    .position(x: r.midX, y: r.midY)
                                    .onTapGesture { cellID = c.id }
                            }
                        }
                        .frame(width: w, height: h)
                        .padding(20)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height - 30)
                    }
                    .frame(height: geo.size.height - 30)
                    Text("\(t.name) — \(t.edge.rawValue.lowercased()), \(String(format: "%.2f", t.size)) in " + (t.edge == .bottom ? "high" : "wide") + ", shown on \(s.paper.name)" + (editable ? ". Click a cell to edit it." : ". Built in: duplicate it to make your own."))
                        .font(.caption).foregroundStyle(.secondary)
                        .position(x: geo.size.width / 2, y: geo.size.height - 14)
                }
            }
        }
    }

    // MARK: Inspector

    private func edit(_ change: (inout TitleBlockTemplate) -> Void) {
        guard var t = template, editable else { return }
        change(&t)
        commands.saveTitleBlock(t)
    }

    private func editCell(_ change: @escaping (inout TitleBlockCell) -> Void) {
        guard let id = cellID else { return }
        edit { t in if let i = t.cellIndex(id) { change(&t.cells[i]) } }
    }

    private func number(_ get: @escaping (TitleBlockCell) -> Double, _ put: @escaping (inout TitleBlockCell, Double) -> Void) -> Binding<Double> {
        Binding(get: { cell.map(get) ?? 0 }, set: { v in editCell { put(&$0, v) } })
    }

    private func percent(_ label: String, _ get: @escaping (TitleBlockCell) -> Double, _ put: @escaping (inout TitleBlockCell, Double) -> Void) -> some View {
        LabeledContent(label) {
            TextField("", value: number({ get($0) * 100 }, { put(&$0, max(0, min(100, $1)) / 100) }), format: .number.precision(.fractionLength(0...1))).frame(width: 70).multilineTextAlignment(.trailing)
        }
    }

    /// The kind of thing a cell holds, for the picker.
    private enum ContentKind: String, CaseIterable { case field = "Sheet field", text = "Text", image = "Image", empty = "Empty" }
    private func kind(_ c: TitleBlockCell) -> ContentKind {
        switch c.content { case .field: return .field; case .text: return .text; case .image: return .image; case .empty: return .empty }
    }

    private var inspector: some View {
        Form {
            if let t = template {
                Section("Title block") {
                    TextField("Name", text: Binding(get: { t.name }, set: { v in edit { $0.name = v } }))
                    Picker("Placed", selection: Binding(get: { t.edge }, set: { v in edit { $0.edge = v; $0.size = v == .right ? max($0.size, 3) : min($0.size, 2.5) } })) {
                        ForEach(TitleBlockTemplate.Edge.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    LabeledContent(t.edge == .bottom ? "Height (in)" : "Width (in)") {
                        TextField("", value: Binding(get: { t.size }, set: { v in edit { $0.size = max(0.5, min(12, v)) } }), format: .number.precision(.fractionLength(0...2))).frame(width: 70).multilineTextAlignment(.trailing)
                    }
                }
                .disabled(!editable)
                if !editable {
                    Section {
                        Text("Built-in title blocks cannot be changed.").font(.caption).foregroundStyle(.secondary)
                        Button("Duplicate to Edit") { duplicate() }.controlSize(.small)
                    }
                }
                if let c = cell {
                    Section("Cell") {
                        Picker("Holds", selection: Binding(get: { kind(c) }, set: { k in
                            editCell {
                                switch k {
                                case .field: $0.content = .field(.project)
                                case .text: $0.content = .text("TEXT")
                                case .image: $0.content = .image(p.sheetImages.first?.id)
                                case .empty: $0.content = .empty
                                }
                            }
                        })) { ForEach(ContentKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        switch c.content {
                        case .field(let f):
                            Picker("Field", selection: Binding(get: { f }, set: { v in editCell { $0.content = .field(v) } })) {
                                ForEach(TitleBlockField.allCases) { Text($0.rawValue).tag($0) }
                            }
                        case .text(let s):
                            TextField("Text", text: Binding(get: { s }, set: { v in editCell { $0.content = .text(v) } }))
                        case .image(let id):
                            Picker("Image", selection: Binding(get: { id }, set: { v in editCell { $0.content = .image(v) } })) {
                                Text("None").tag(UUID?.none)
                                ForEach(p.sheetImages) { Text($0.name).tag(UUID?.some($0.id)) }
                            }
                            Button("Import Logo…") { if let new = commands.importSheetImage() { editCell { $0.content = .image(new) } } }.controlSize(.small)
                            Text("PNG, JPEG, TIFF, PDF or SVG, kept in the drawing and fitted to the cell.").font(.caption).foregroundStyle(.secondary)
                        case .empty: EmptyView()
                        }
                        TextField("Caption", text: Binding(get: { c.caption }, set: { v in editCell { $0.caption = v } }), prompt: Text("small label, e.g. PROJECT"))
                        if kind(c) == .field || kind(c) == .text {
                            HStack { Text("Text height"); Slider(value: number({ $0.fontScale }, { $0.fontScale = $1 }), in: 0.08...0.9); Text("\(Int((c.fontScale * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing) }
                            Toggle("Bold", isOn: Binding(get: { c.bold }, set: { v in editCell { $0.bold = v } }))
                            Picker("Align", selection: Binding(get: { c.align }, set: { v in editCell { $0.align = v } })) {
                                Text("Left").tag(0.0); Text("Centre").tag(0.5); Text("Right").tag(1.0)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .disabled(!editable)
                    Section("Divide") {
                        HStack {
                            Button { edit { if let n = $0.split(c.id, sideBySide: true) { cellID = n } } } label: { Label("Split Left | Right", systemImage: "rectangle.split.2x1") }
                            Button { edit { if let n = $0.split(c.id, sideBySide: false) { cellID = n } } } label: { Label("Split Top | Bottom", systemImage: "rectangle.split.1x2") }
                        }
                        Button(role: .destructive) { edit { $0.remove(c.id) }; cellID = nil } label: { Label("Delete Cell", systemImage: "trash") }.disabled((template?.cells.count ?? 0) <= 1)
                        percent("Left %", { $0.x }, { $0.x = $1 })
                        percent("Bottom %", { $0.y }, { $0.y = $1 })
                        percent("Width %", { $0.width }, { $0.width = max($1, 0.01) })
                        percent("Height %", { $0.height }, { $0.height = max($1, 0.01) })
                        Text("Deleting a cell gives its space to the neighbour that shares its whole edge.").font(.caption).foregroundStyle(.secondary)
                    }
                    .controlSize(.small).disabled(!editable)
                } else {
                    Section("Cell") { Text(editable ? "Click a cell in the preview to set what it holds, or to split it." : "Duplicate this title block to edit its cells.").font(.caption).foregroundStyle(.secondary) }
                }
                Section("Use") {
                    Button("Use on This Sheet") { if let id = sheetID { commands.setTitleBlock(t.id == TitleBlockTemplate.standardID ? nil : t.id, onSheets: [id]) } }.disabled(sheetID == nil)
                    Button("Use on All Sheets") { commands.setTitleBlock(t.id == TitleBlockTemplate.standardID ? nil : t.id, onSheets: p.sheets.map(\.id)) }.disabled(p.sheets.isEmpty)
                }
                .controlSize(.small)
            }
        }
        .formStyle(.grouped)
    }
}
