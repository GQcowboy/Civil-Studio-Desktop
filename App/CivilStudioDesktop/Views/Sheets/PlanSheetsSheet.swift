import SwiftUI
import CivilCore

/// Plan Sheets: the drawing's sheets on the left, a live preview of the
/// selected sheet's PDF page in the middle (exactly what Export writes, with
/// its views outlined so they can be dragged and resized), and on the right
/// the sheet's properties or its views. The Title Blocks mode is the title
/// block builder.
struct PlanSheetsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

    enum Mode: String, CaseIterable { case sheets = "Sheets", titleBlocks = "Title Blocks" }
    enum Tab: String, CaseIterable { case sheet = "Sheet", views = "Views" }

    @State private var mode = Mode.sheets
    @State private var tab = Tab.sheet
    @State private var selection: UUID?
    @State private var viewID: UUID?
    @State private var preview = Data()
    @State private var refresh = 0
    /// The view being dragged or resized in the preview, with its frame so far.
    @State private var dragging: (id: UUID, frame: SheetRect)?
    @State private var templateName = ""

    private var p: Project { document.project }
    private var unit: LinearUnit { p.linearUnit }
    private var sheet: PlanSheet? { p.sheet(id: selection) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Plan Sheets").font(.headline)
                Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220).padding(.leading, 12)
                Spacer()
                Text(p.sheets.isEmpty ? "No sheets yet" : "\(p.sheets.count) sheet\(p.sheets.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            if mode == .sheets {
                HStack(alignment: .top, spacing: 12) {
                    list.frame(width: 215)
                    previewPane.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    if sheet != nil { inspector.frame(width: 318) }
                }
            } else {
                TitleBlockBuilder(document: document, commands: commands, sheetID: selection)
            }
            Divider()
            HStack(spacing: 8) {
                Toggle("Show sheet frames in the plan view", isOn: $viewState.showSheetFrames).toggleStyle(.checkbox)
                Spacer()
                Button("Export This Sheet…") { if let id = selection { commands.exportSheetsWithPanel([id]) } }.disabled(sheet == nil)
                Button("Export All to PDF…") { commands.exportSheetsWithPanel(nil) }.disabled(p.sheets.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1240, height: 760)
        .onAppear {
            let opened = viewState.selectedSheetID.flatMap { id in p.sheets.contains { $0.id == id } ? id : nil } ?? p.sheets.first?.id
            selection = opened
            if viewState.sheetsOpenInBuilder { mode = .titleBlocks; viewState.sheetsOpenInBuilder = false }
            if viewState.sheetsOpenOnViews {
                // Opened on a view just added from the plan, profile or 3D view.
                tab = .views
                let views = p.sheet(id: opened)?.views ?? []
                viewID = viewState.selectedSheetViewID.flatMap { id in views.contains { $0.id == id } ? id : nil } ?? views.first?.id
                viewState.sheetsOpenOnViews = false; viewState.selectedSheetViewID = nil
            }
        }
        .onChange(of: selection) { _, new in
            viewState.selectedSheetID = new
            if p.sheet(id: new)?.views.contains(where: { $0.id == viewID }) != true { viewID = nil }
        }
        .onChange(of: p.sheets.map(\.id)) { _, ids in
            // Sheets made while the manager is open (a command, Along Alignment): keep something selected.
            if selection == nil || !ids.contains(selection!) { selection = viewState.selectedSheetID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first }
        }
        .task(id: PreviewKey(sheet: sheet, template: sheet.map { p.titleBlock(for: $0) }, images: p.sheetImages.map(\.id), count: p.sheets.count, refresh: refresh)) {
            // Typing in a field re-renders after a short pause, not on every keystroke.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            preview = sheet.map { PlanSheetRenderer.pdfData([$0], document: document, options: .init(rasterScale: 2, settle: false)) } ?? Data()
        }
    }

    private struct PreviewKey: Hashable { var sheet: PlanSheet?; var template: TitleBlockTemplate?; var images: [UUID]; var count: Int; var refresh: Int }

    // MARK: List

    private var extents: Bounds2D? { document.xrefs.bounds }

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            List(selection: $selection) {
                ForEach(p.sheets) { s in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.number).fontWeight(.semibold)
                        Text(s.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .tag(s.id)
                }
            }
            .listStyle(.bordered).alternatingRowBackgrounds()
            HStack(spacing: 4) {
                Menu {
                    Button("New Sheet…") { commands.present(.newSheet) }
                    Divider()
                    Button("Plan of the Drawing Extents") { add(commands.makeSheet(covering: extents)) }.disabled(extents == nil)
                    Button("Plan of the Current Plan View") { add(commands.makeSheet(covering: viewState.planVisibleBounds, padded: false)) }.disabled(viewState.planVisibleBounds == nil)
                    Button("Pick a Window in the Plan View…") { viewState.pendingSheetOptions = nil; dismiss(); commands.run("SHEETWINDOW") }
                    Divider()
                    Menu("From a Layout") {
                        ForEach(SheetLayout.allCases) { layout in Button(layout.rawValue) { add(commands.makeSheet(covering: extents, layout: layout)) } }
                    }
                    if !p.sheetTemplates.isEmpty {
                        Menu("From a Saved Template") {
                            ForEach(p.sheetTemplates) { t in Button(t.name) { add(commands.makeSheet(from: t, covering: nil)) } }
                            Divider()
                            Menu("Delete Template") { ForEach(p.sheetTemplates) { t in Button(t.name) { commands.removeSheetTemplate(t.id) } } }
                        }
                    }
                    if !p.alignments.isEmpty {
                        Divider()
                        Menu("Sheets Along Alignment") {
                            ForEach(p.alignments) { a in
                                Menu(a.name) {
                                    Button("Plan Sheets") { commands.createSheetsAlongAlignment(a.id, unitsPerInch: sheet?.plan?.unitsPerInch); selection = viewState.selectedSheetID }
                                    Button("Plan and Profile Sheets") { commands.createSheetsAlongAlignment(a.id, unitsPerInch: sheet?.plan?.unitsPerInch, withProfile: true); selection = viewState.selectedSheetID }
                                }
                            }
                        }
                    }
                } label: { Image(systemName: "plus") }
                    .menuIndicator(.hidden).fixedSize().help("New sheet: a plan, a layout (plan and profile, details, sections, cover), a saved template, or a series along an alignment")
                Button { if let s = sheet { var c = s; c.id = UUID(); c.number = p.nextSheetNumber(); c.views = c.views.map { var v = $0; v.id = UUID(); return v }; add(c) } } label: { Image(systemName: "plus.square.on.square") }.disabled(sheet == nil).help("Duplicate the sheet")
                Button { if let id = selection { let i = p.sheets.firstIndex { $0.id == id } ?? 0; commands.removeSheet(id); selection = p.sheets.indices.contains(i) ? p.sheets[i].id : p.sheets.last?.id } } label: { Image(systemName: "minus") }.disabled(sheet == nil).help("Delete the sheet")
                Spacer()
                Button { if let id = selection { commands.moveSheet(id, by: -1) } } label: { Image(systemName: "chevron.up") }.disabled(sheet == nil || p.sheets.first?.id == selection)
                Button { if let id = selection { commands.moveSheet(id, by: 1) } } label: { Image(systemName: "chevron.down") }.disabled(sheet == nil || p.sheets.last?.id == selection)
            }
            .controlSize(.small)
        }
    }

    private func add(_ s: PlanSheet) { selection = commands.addSheet(s).id }

    // MARK: Preview with draggable views

    private var previewPane: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .underPageBackgroundColor))
                if let s = sheet {
                    // The page fitted to the pane: `k` points of the pane per inch of paper.
                    let pad: CGFloat = 16
                    let k = max(1, min((geo.size.width - 2 * pad) / s.pageWidth, (geo.size.height - 2 * pad) / s.pageHeight))
                    let w = s.pageWidth * k, h = s.pageHeight * k
                    let ox = (geo.size.width - w) / 2, oy = (geo.size.height - h) / 2
                    Group {
                        if preview.isEmpty { Rectangle().fill(Color.white) } else { Image(nsImage: NSImage(data: preview) ?? NSImage()).resizable() }
                    }
                    .frame(width: w, height: h)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .position(x: ox + w / 2, y: oy + h / 2)
                    ForEach(s.views) { v in viewOverlay(v, sheet: s, k: k, ox: ox, oy: oy, pageHeight: h) }
                    VStack { Spacer(); HStack { Spacer(); Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }.help("Redraw the preview (point clouds and map tiles keep loading)").padding(10) } }
                } else {
                    VStack(spacing: 8) {
                        Text("Create a sheet to begin").foregroundStyle(.secondary)
                        Text("A sheet is a page with a border and title block and any number of views: plan, profile, section, 3D, images, notes. Use + for a plan of the drawing, a layout such as Plan and Profile or a detail sheet, or a series along an alignment.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func snapped(_ v: Double) -> Double { (v * 8).rounded() / 8 }

    /// A view's outline over the preview: click to select, drag to move, drag the corner to resize.
    @ViewBuilder private func viewOverlay(_ v: SheetView, sheet s: PlanSheet, k: CGFloat, ox: CGFloat, oy: CGFloat, pageHeight h: CGFloat) -> some View {
        let f = dragging?.id == v.id ? dragging!.frame : v.frame
        let selected = viewID == v.id
        let r = CGRect(x: ox + f.x * k, y: oy + h - (f.y + f.height) * k, width: f.width * k, height: f.height * k)
        Rectangle()
            .fill(Color.accentColor.opacity(selected ? 0.07 : 0.001))
            .overlay(Rectangle().stroke(selected ? Color.accentColor : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: dragging?.id == v.id ? [5, 3] : [])))
            .frame(width: max(r.width, 4), height: max(r.height, 4))
            .position(x: r.midX, y: r.midY)
            .onTapGesture { viewID = v.id; tab = .views }
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { g in
                    viewID = v.id; tab = .views
                    var n = v.frame
                    n.x = snapped(max(0, min(s.pageWidth - n.width, v.frame.x + g.translation.width / k)))
                    n.y = snapped(max(0, min(s.pageHeight - n.height, v.frame.y - g.translation.height / k)))
                    dragging = (v.id, n)
                }
                .onEnded { _ in commitDrag(s) })
        if selected {
            // The lower-right corner resizes.
            Rectangle().fill(Color.accentColor)
                .frame(width: 10, height: 10)
                .position(x: r.maxX, y: r.maxY)
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { g in
                        var n = v.frame
                        n.width = snapped(max(0.75, v.frame.width + g.translation.width / k))
                        let newHeight = snapped(max(0.75, v.frame.height + g.translation.height / k))
                        n.y = v.frame.y + v.frame.height - newHeight
                        n.height = newHeight
                        dragging = (v.id, n)
                    }
                    .onEnded { _ in commitDrag(s) })
        }
    }

    private func commitDrag(_ s: PlanSheet) {
        defer { dragging = nil }
        guard let d = dragging, let i = s.viewIndex(d.id), s.views[i].frame != d.frame else { return }
        var n = s
        n.views[i].frame = d.frame
        commands.updateSheet(n)
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: $tab) {
                Text("Sheet").tag(Tab.sheet)
                Text("Views (\(sheet?.views.count ?? 0))").tag(Tab.views)
            }
            .pickerStyle(.segmented).labelsHidden()
            if let s = sheet {
                if tab == .sheet { sheetProperties(s) }
                else { SheetViewsInspector(document: document, viewState: viewState, commands: commands, sheetID: s.id, viewID: $viewID) }
            }
        }
    }

    private func set(_ s: PlanSheet, _ change: (inout PlanSheet) -> Void) {
        var n = s; change(&n)
        if n != s { commands.updateSheet(n) }
    }

    /// Changes the page (paper or orientation) and keeps the views in their places.
    private func setPage(_ s: PlanSheet, _ change: (inout PlanSheet) -> Void) {
        let t = p.titleBlock(for: s)
        var n = s; change(&n)
        n.refit(from: s.contentFrame(t), to: n.contentFrame(t))
        if n != s { commands.updateSheet(n) }
    }

    private func text(_ s: PlanSheet, _ get: @escaping (PlanSheet) -> String, _ put: @escaping (inout PlanSheet, String) -> Void) -> Binding<String> {
        Binding(get: { get(sheet ?? s) }, set: { v in if let cur = sheet { set(cur) { put(&$0, v) } } })
    }

    private func sheetProperties(_ s: PlanSheet) -> some View {
        Form {
            Section("Sheet") {
                TextField("Number", text: text(s, { $0.number }, { $0.number = $1 }))
                TextField("Title", text: text(s, { $0.title }, { $0.title = $1 }))
                Picker("Paper", selection: Binding(get: { s.paper }, set: { v in setPage(s) { $0.paper = v } })) {
                    ForEach(PaperSize.all) { Text($0.name).tag($0) }
                }
                Picker("Orientation", selection: Binding(get: { s.portrait }, set: { v in setPage(s) { $0.portrait = v } })) {
                    Text("Landscape").tag(false); Text("Portrait").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Section("Title block") {
                Picker("Layout", selection: Binding(get: { p.titleBlock(for: s).id }, set: { v in commands.setTitleBlock(v == TitleBlockTemplate.standardID ? nil : v, onSheets: [s.id]) })) {
                    ForEach(p.allTitleBlocks) { Text($0.name).tag($0.id) }
                }
                HStack {
                    Button("Title Block Builder…") { mode = .titleBlocks }
                    Button("Use on All Sheets") { commands.setTitleBlock(s.titleBlockTemplateID, onSheets: p.sheets.map(\.id)) }.disabled(p.sheets.count < 2)
                }
                .controlSize(.small)
                TextField("Project", text: text(s, { $0.titleBlock.project }, { $0.titleBlock.project = $1 }))
                TextField("Client", text: text(s, { $0.titleBlock.client }, { $0.titleBlock.client = $1 }))
                TextField("Company", text: text(s, { $0.titleBlock.company }, { $0.titleBlock.company = $1 }))
                TextField("Drawn by", text: text(s, { $0.titleBlock.drawnBy }, { $0.titleBlock.drawnBy = $1 }))
                TextField("Checked by", text: text(s, { $0.titleBlock.checkedBy }, { $0.titleBlock.checkedBy = $1 }))
                TextField("Date", text: text(s, { $0.titleBlock.date }, { $0.titleBlock.date = $1 }))
                TextField("Revision", text: text(s, { $0.titleBlock.revision }, { $0.titleBlock.revision = $1 }))
                Button("Copy These Values to All Sheets") { for other in p.sheets where other.id != s.id { var n = other; n.titleBlock = s.titleBlock; commands.updateSheet(n) } }
                    .controlSize(.small).disabled(p.sheets.count < 2)
            }
            Section("Template") {
                TextField("Template name", text: $templateName, prompt: Text(s.title))
                Button("Save This Sheet as a Template") { commands.saveSheetTemplate(from: s, name: templateName); templateName = "" }.controlSize(.small)
                Text("A template keeps the paper, title block and views. New sheets from it appear under + ▸ From a Saved Template.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
