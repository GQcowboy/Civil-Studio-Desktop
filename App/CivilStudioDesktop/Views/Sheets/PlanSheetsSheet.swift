import SwiftUI
import CivilCore

/// Plan Sheets: the drawing's sheets on the left, a live preview of the
/// selected sheet's PDF page in the middle (exactly what Export writes), and
/// its paper, scale, viewport and title block on the right.
struct PlanSheetsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?
    @State private var preview = Data()
    @State private var refresh = 0

    private var p: Project { document.project }
    private var unit: LinearUnit { p.linearUnit }
    private var sheet: PlanSheet? { p.sheet(id: selection) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Plan Sheets").font(.headline)
                Spacer()
                Text(p.sheets.isEmpty ? "No sheets yet" : "\(p.sheets.count) sheet\(p.sheets.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                list.frame(width: 215)
                previewPane.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                if let s = sheet { properties(s).frame(width: 300) }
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
        .frame(width: 1180, height: 720)
        .onAppear { selection = viewState.selectedSheetID.flatMap { id in p.sheets.contains { $0.id == id } ? id : nil } ?? p.sheets.first?.id }
        .onChange(of: selection) { _, new in viewState.selectedSheetID = new }
        .onChange(of: p.sheets.map(\.id)) { _, ids in
            // Sheets made while the manager is open (a command, Along Alignment): keep something selected.
            if selection == nil || !ids.contains(selection!) { selection = viewState.selectedSheetID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first }
        }
        .task(id: PreviewKey(sheet: sheet, refresh: refresh)) {
            // Typing in a field re-renders after a short pause, not on every keystroke.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            preview = sheet.map { PlanSheetRenderer.pdfData([$0], document: document, options: .init(rasterScale: 2, settle: false)) } ?? Data()
        }
    }

    private struct PreviewKey: Hashable { var sheet: PlanSheet?; var refresh: Int }

    // MARK: List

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
                    Button("Sheet of the Drawing Extents") { add(document.xrefs.bounds, padded: true) }.disabled(document.xrefs.bounds == nil)
                    Button("Sheet of the Current Plan View") { add(viewState.planVisibleBounds, padded: false) }.disabled(viewState.planVisibleBounds == nil)
                    Button("Pick a Window in the Plan View…") { dismiss(); commands.run("CREATESHEET") }
                    if !p.alignments.isEmpty {
                        Divider()
                        Menu("Sheets Along Alignment") {
                            ForEach(p.alignments) { a in Button(a.name) { commands.createSheetsAlongAlignment(a.id, unitsPerInch: sheet?.unitsPerInch); selection = viewState.selectedSheetID } }
                        }
                    }
                } label: { Image(systemName: "plus") }
                    .menuIndicator(.hidden).fixedSize().help("New sheet")
                Button { if let s = sheet { var c = s; c.id = UUID(); c.number = p.nextSheetNumber(); selection = commands.addSheet(c).id } } label: { Image(systemName: "plus.square.on.square") }.disabled(sheet == nil).help("Duplicate the sheet")
                Button { if let id = selection { let i = p.sheets.firstIndex { $0.id == id } ?? 0; commands.removeSheet(id); selection = p.sheets.indices.contains(i) ? p.sheets[i].id : p.sheets.last?.id } } label: { Image(systemName: "minus") }.disabled(sheet == nil).help("Delete the sheet")
                Spacer()
                Button { if let id = selection { commands.moveSheet(id, by: -1) } } label: { Image(systemName: "chevron.up") }.disabled(sheet == nil || p.sheets.first?.id == selection)
                Button { if let id = selection { commands.moveSheet(id, by: 1) } } label: { Image(systemName: "chevron.down") }.disabled(sheet == nil || p.sheets.last?.id == selection)
            }
            .controlSize(.small)
        }
    }

    private func add(_ b: Bounds2D?, padded: Bool) {
        selection = commands.addSheet(commands.makeSheet(covering: b, padded: padded)).id
    }

    // MARK: Preview

    private var previewPane: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .underPageBackgroundColor))
            if sheet == nil {
                VStack(spacing: 8) {
                    Text("Create a sheet to begin").foregroundStyle(.secondary)
                    Text("A sheet is a page with a border and title block and one viewport of the model at a plan scale. Use + for the drawing extents, the current plan view, a picked window, or a series along an alignment.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                }
            } else if preview.isEmpty {
                ProgressView()
            } else {
                // The PDF page itself as a vector image, fitted to the pane.
                Image(nsImage: NSImage(data: preview) ?? NSImage())
                    .resizable().aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .padding(14)
            }
            if sheet != nil {
                VStack { Spacer(); HStack { Spacer(); Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }.help("Redraw the preview (point clouds and map tiles keep loading)").padding(10) } }
            }
        }
    }

    // MARK: Properties

    private func set(_ s: PlanSheet, _ change: (inout PlanSheet) -> Void) {
        var n = s; change(&n)
        if n != s { commands.updateSheet(n) }
    }

    private func text(_ s: PlanSheet, _ get: @escaping (PlanSheet) -> String, _ put: @escaping (inout PlanSheet, String) -> Void) -> Binding<String> {
        Binding(get: { get(sheet ?? s) }, set: { v in if let cur = sheet { set(cur) { put(&$0, v) } } })
    }

    private func number(_ s: PlanSheet, _ get: @escaping (PlanSheet) -> Double, _ put: @escaping (inout PlanSheet, Double) -> Void) -> Binding<Double> {
        Binding(get: { get(sheet ?? s) }, set: { v in if let cur = sheet { set(cur) { put(&$0, v) } } })
    }

    private func flag(_ s: PlanSheet, _ get: @escaping (PlanSheet) -> Bool, _ put: @escaping (inout PlanSheet, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { get(sheet ?? s) }, set: { v in if let cur = sheet { set(cur) { put(&$0, v) } } })
    }

    private func properties(_ s: PlanSheet) -> some View {
        let scales = SheetScale.standard(for: unit)
        let listed = scales.contains { abs($0 - s.unitsPerInch) < 1e-9 }
        return Form {
            Section("Sheet") {
                TextField("Number", text: text(s, { $0.number }, { $0.number = $1 }))
                TextField("Title", text: text(s, { $0.title }, { $0.title = $1 }))
                Picker("Paper", selection: Binding(get: { s.paper }, set: { v in set(s) { $0.paper = v } })) {
                    ForEach(PaperSize.all) { Text($0.name).tag($0) }
                }
                Picker("Orientation", selection: flag(s, { $0.portrait }, { $0.portrait = $1 })) {
                    Text("Landscape").tag(false); Text("Portrait").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Section("Viewport") {
                Picker("Scale", selection: Binding(get: { s.unitsPerInch }, set: { v in set(s) { $0.unitsPerInch = v } })) {
                    ForEach(scales, id: \.self) { Text(SheetScale.label($0, unit: unit)).tag($0) }
                    if !listed { Text(SheetScale.label(s.unitsPerInch, unit: unit)).tag(s.unitsPerInch) }
                }
                LabeledContent(unit.isMetric ? "Custom 1:" : "Custom ft per inch") {
                    TextField("", value: number(s, { SheetScale.number($0.unitsPerInch, unit: unit) }, { if $1 > 0 { $0.unitsPerInch = SheetScale.unitsPerInch(number: $1, unit: unit) } }), format: .number).frame(width: 90)
                }
                LabeledContent("Centre E") { TextField("", value: number(s, { $0.center.x }, { $0.center.x = $1 }), format: .number.precision(.fractionLength(2))).frame(width: 120) }
                LabeledContent("Centre N") { TextField("", value: number(s, { $0.center.y }, { $0.center.y = $1 }), format: .number.precision(.fractionLength(2))).frame(width: 120) }
                LabeledContent("Rotation (°)") { TextField("", value: number(s, { $0.twist * 180 / .pi }, { $0.twist = $1 * .pi / 180 }), format: .number.precision(.fractionLength(2))).frame(width: 90) }
                HStack {
                    Button("Fit Extents") { if let b = document.xrefs.bounds { set(s) { $0.fit(b.expanded(by: max(b.width, b.height) * 0.03), unit: unit) } } }.disabled(document.xrefs.bounds == nil)
                    Button("Use Plan View") { if let b = viewState.planVisibleBounds { set(s) { $0.fit(b, unit: unit) } } }.disabled(viewState.planVisibleBounds == nil)
                }
                .controlSize(.small)
                Text(String(format: "Shows %.0f × %.0f %@ of the model.", s.modelWidth, s.modelHeight, unit.isMetric ? "m" : "ft")).font(.caption).foregroundStyle(.secondary)
            }
            Section("Title block") {
                TextField("Project", text: text(s, { $0.titleBlock.project }, { $0.titleBlock.project = $1 }))
                TextField("Client", text: text(s, { $0.titleBlock.client }, { $0.titleBlock.client = $1 }))
                TextField("Company", text: text(s, { $0.titleBlock.company }, { $0.titleBlock.company = $1 }))
                TextField("Drawn by", text: text(s, { $0.titleBlock.drawnBy }, { $0.titleBlock.drawnBy = $1 }))
                TextField("Checked by", text: text(s, { $0.titleBlock.checkedBy }, { $0.titleBlock.checkedBy = $1 }))
                TextField("Date", text: text(s, { $0.titleBlock.date }, { $0.titleBlock.date = $1 }))
                TextField("Revision", text: text(s, { $0.titleBlock.revision }, { $0.titleBlock.revision = $1 }))
                Button("Apply Title Block to All Sheets") { for other in p.sheets where other.id != s.id { var n = other; n.titleBlock = s.titleBlock; commands.updateSheet(n) } }
                    .controlSize(.small).disabled(p.sheets.count < 2)
            }
            Section("Show") {
                Toggle("North arrow", isOn: flag(s, { $0.showNorthArrow }, { $0.showNorthArrow = $1 }))
                Toggle("Scale bar", isOn: flag(s, { $0.showScaleBar }, { $0.showScaleBar = $1 }))
                Toggle("Background map", isOn: flag(s, { $0.showMap }, { $0.showMap = $1 }))
            }
        }
        .formStyle(.grouped)
    }
}
