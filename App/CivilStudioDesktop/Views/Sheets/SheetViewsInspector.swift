import SwiftUI
import CivilCore

/// The views of one sheet: the list (add, duplicate, remove, arrange from a
/// layout) and the selected view's settings, which depend on its kind.
struct SheetViewsInspector: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    let sheetID: UUID
    @Binding var viewID: UUID?

    private var p: Project { document.project }
    private var unit: LinearUnit { p.linearUnit }
    private var sheet: PlanSheet? { p.sheet(id: sheetID) }
    private var view: SheetView? { sheet?.views.first { $0.id == viewID } }

    static func icon(_ kind: SheetView.Kind) -> String {
        switch kind {
        case .plan: return "map"
        case .profile: return "chart.xyaxis.line"
        case .quickProfile: return "waveform.path.ecg"
        case .section: return "chart.line.flattrend.xyaxis"
        case .model3D: return "cube"
        case .image: return "photo"
        case .notes: return "text.alignleft"
        case .sheetIndex: return "list.number"
        case .blank: return "square.dashed"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            List(selection: $viewID) {
                ForEach(sheet?.views ?? []) { v in
                    HStack(spacing: 6) {
                        Image(systemName: SheetViewsInspector.icon(v.kind)).frame(width: 18)
                        if !v.detailNumber.isEmpty { Text(v.detailNumber).font(.caption.weight(.semibold)) }
                        Text(v.title.isEmpty ? v.kind.rawValue : v.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(v.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(v.id)
                }
            }
            .listStyle(.bordered).alternatingRowBackgrounds()
            .frame(height: 132)
            HStack(spacing: 4) {
                Menu {
                    // What is on screen right now, straight onto this sheet.
                    Button { take(.plan) } label: { Label("The Plan View as Shown", systemImage: "map") }.disabled(viewState.planVisibleBounds == nil)
                    Button { take(.profile) } label: { Label(viewState.quickProfile != nil ? "The Quick Profile as Shown" : "The Profile View as Shown", systemImage: "chart.xyaxis.line") }
                        .disabled(viewState.quickProfile == nil && document.contextAlignmentID == nil)
                    Button { take(.model3D) } label: { Label("The 3D View as Shown", systemImage: "cube") }
                    Divider()
                    // A part picked on screen: the manager closes for the pick and reopens on the new view.
                    Button { commands.pickForSheet(.plan, target: .sheet(sheetID)) } label: { Label("A Window Picked in the Plan View…", systemImage: "rectangle.dashed") }
                    Button { commands.pickForSheet(.profile, target: .sheet(sheetID)) } label: { Label("A Stretch Dragged in the Profile View…", systemImage: "arrow.left.and.right") }
                        .disabled(viewState.quickProfile == nil && document.contextAlignmentID == nil)
                    Button { commands.pickForSheet(.model3D, target: .sheet(sheetID)) } label: { Label("A Window Dragged in the 3D View…", systemImage: "cube.transparent") }
                    Divider()
                    ForEach(SheetView.Kind.allCases.filter { $0 != .quickProfile }, id: \.self) { kind in Button { addView(kind) } label: { Label(kind.rawValue, systemImage: SheetViewsInspector.icon(kind)) } }
                } label: { Image(systemName: "plus") }
                    .menuIndicator(.hidden).fixedSize().help("Add a view: what the plan, profile or 3D view shows now, or a view to set up here")
                Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.disabled(view == nil).help("Duplicate the view")
                Button { remove() } label: { Image(systemName: "minus") }.disabled(view == nil).help("Remove the view")
                Spacer()
                Menu("Arrange") {
                    ForEach(SheetLayout.allCases) { layout in Button(layout.rawValue) { arrange(layout) } }
                }
                .fixedSize().help("Replace the views with a layout")
            }
            .controlSize(.small)
            if let v = view { settings(v) }
            else {
                Text("Select a view in the list or click it on the page. Drag a view to move it and drag its lower-right corner to resize it.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                Spacer()
            }
        }
    }

    // MARK: Editing

    private func update(_ change: (inout PlanSheet) -> Void) {
        guard let s = sheet else { return }
        var n = s; change(&n)
        if n != s { commands.updateSheet(n) }
    }

    private func set(_ change: @escaping (inout SheetView) -> Void) {
        guard let id = viewID else { return }
        update { s in if let i = s.viewIndex(id) { change(&s.views[i]) } }
    }

    /// What a view shows on screen, onto this sheet.
    private func take(_ what: SheetGrab) {
        if let id = commands.grab(what, toSheet: sheetID, open: false) { viewID = id }
    }

    private func addView(_ kind: SheetView.Kind) {
        guard var s = sheet else { return }
        let c = s.contentFrame(p.titleBlock(for: s))
        // Docked beside the views already there: profiles and sections along the bottom, a plan or 3D view down
        // the right, the rest set into the corner; to be dragged from there.
        let dock: SheetDock = (kind == .profile || kind == .section) ? .bottom : ((kind == .plan || kind == .model3D) ? .right : .inset)
        let placed = s.place(SheetView(kind: kind, frame: c), dock, in: c, fillBlank: false)
        var v = s.views[s.viewIndex(placed)!]
        let alignment = document.alignment(document.contextAlignmentID) ?? p.alignments.first
        switch kind {
        case .plan:
            v.unitsPerInch = s.plan?.unitsPerInch ?? SheetScale.unitsPerInch(number: unit.isMetric ? 500 : 40, unit: unit)
            if let b = document.xrefs.bounds { v.fit(b, unit: unit) }
        case .profile:
            v.alignmentID = alignment?.id
            if let a = alignment { v.unitsPerInch = SheetScale.fitting(width: document.cache.geometry(for: a).length, height: 0, frameWidth: max(v.contentFrame.width - 0.9, 1), frameHeight: 1, unit: unit) }
        case .section:
            v.alignmentID = alignment?.id
            v.verticalExaggeration = 2
            if let a = alignment { let g = document.cache.geometry(for: a); v.station = viewState.sectionStation ?? (g.startingStation + g.length / 2) }
            v.unitsPerInch = SheetScale.fitting(width: v.leftSwath + v.rightSwath, height: 0, frameWidth: max(v.contentFrame.width - 0.9, 1), frameHeight: 1, unit: unit)
        case .blank, .image:
            v.detailNumber = "\((s.views.compactMap { Int($0.detailNumber) }.max() ?? 0) + 1)"
        default: break
        }
        if (kind == .profile || kind == .section), let e = PlanSheetRenderer.fittedExaggeration(for: v, sheet: s, document: document) { v.verticalExaggeration = e }
        s.views[s.viewIndex(placed)!] = v
        commands.updateSheet(s)
        viewID = v.id
    }

    /// The largest usual vertical exaggeration that shows the whole of a profile or section.
    private func fitVertical(_ v: SheetView) {
        guard let s = sheet, let e = PlanSheetRenderer.fittedExaggeration(for: v, sheet: s, document: document) else { return }
        set { $0.verticalExaggeration = e }
    }

    private func duplicate() {
        guard let v = view else { return }
        var c = v
        c.id = UUID()
        c.frame.x += 0.5; c.frame.y -= 0.5
        update { $0.views.append(c) }
        viewID = c.id
    }

    private func remove() {
        guard let id = viewID else { return }
        update { $0.views.removeAll { $0.id == id } }
        viewID = nil
    }

    private func arrange(_ layout: SheetLayout) {
        guard let s = sheet else { return }
        // A fresh sheet of that layout gives the views; this sheet keeps its number, title and title block.
        var made = commands.makeSheet(covering: document.xrefs.bounds, layout: layout)
        made.paper = s.paper; made.portrait = s.portrait; made.titleBlockTemplateID = s.titleBlockTemplateID
        var n = s
        n.apply(layout, titleBlock: p.titleBlock(for: s))
        // Carry over what makeSheet worked out (scales, alignment, stations) view by view.
        for i in n.views.indices where i < made.views.count && made.views[i].kind == n.views[i].kind {
            var v = made.views[i]; v.id = n.views[i].id; v.frame = n.views[i].frame
            if v.kind == .plan, let b = document.xrefs.bounds { v.fit(b.expanded(by: max(b.width, b.height) * 0.03), unit: unit) }
            n.views[i] = v
        }
        commands.updateSheet(n)
        viewID = nil
    }

    // MARK: Settings

    private func text(_ get: @escaping (SheetView) -> String, _ put: @escaping (inout SheetView, String) -> Void) -> Binding<String> {
        Binding(get: { view.map(get) ?? "" }, set: { v in set { put(&$0, v) } })
    }

    private func number(_ get: @escaping (SheetView) -> Double, _ put: @escaping (inout SheetView, Double) -> Void) -> Binding<Double> {
        Binding(get: { view.map(get) ?? 0 }, set: { v in set { put(&$0, v) } })
    }

    private func flag(_ get: @escaping (SheetView) -> Bool, _ put: @escaping (inout SheetView, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { view.map(get) ?? false }, set: { v in set { put(&$0, v) } })
    }

    private func field(_ label: String, _ b: Binding<Double>, digits: Int = 2, width: CGFloat = 90) -> some View {
        LabeledContent(label) { TextField("", value: b, format: .number.precision(.fractionLength(0...digits))).frame(width: width).multilineTextAlignment(.trailing) }
    }

    @ViewBuilder private func scaleRows(_ v: SheetView) -> some View {
        let scales = SheetScale.standard(for: unit)
        let listed = scales.contains { abs($0 - v.unitsPerInch) < 1e-9 }
        Picker("Scale", selection: Binding(get: { v.unitsPerInch }, set: { u in set { $0.unitsPerInch = u } })) {
            ForEach(scales, id: \.self) { Text(SheetScale.label($0, unit: unit)).tag($0) }
            if !listed { Text(SheetScale.label(v.unitsPerInch, unit: unit)).tag(v.unitsPerInch) }
        }
        field(unit.isMetric ? "Custom 1:" : "Custom ft per inch", number({ SheetScale.number($0.unitsPerInch, unit: unit) }, { if $1 > 0 { $0.unitsPerInch = SheetScale.unitsPerInch(number: $1, unit: unit) } }))
    }

    @ViewBuilder private func alignmentRow(_ v: SheetView) -> some View {
        Picker("Alignment", selection: Binding(get: { v.alignmentID ?? document.contextAlignmentID ?? p.alignments.first?.id }, set: { id in set { $0.alignmentID = id } })) {
            ForEach(p.alignments) { Text($0.name).tag(UUID?.some($0.id)) }
            if p.alignments.isEmpty { Text("No alignments").tag(UUID?.none) }
        }
    }

    private func settings(_ v: SheetView) -> some View {
        Form {
            Section("View") {
                Picker("Shows", selection: Binding(get: { v.kind }, set: { k in set { $0.kind = k; if $0.title == SheetView.defaultTitle(v.kind) { $0.title = SheetView.defaultTitle(k) } } })) {
                    ForEach(SheetView.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Title", text: text({ $0.title }, { $0.title = $1 }))
                TextField("Detail number", text: text({ $0.detailNumber }, { $0.detailNumber = $1 }), prompt: Text("none"))
                Toggle("Label under the view", isOn: flag({ $0.showLabel }, { $0.showLabel = $1 }))
                Toggle("Border", isOn: flag({ $0.showBorder }, { $0.showBorder = $1 }))
            }
            switch v.kind {
            case .plan:
                Section("Plan") {
                    scaleRows(v)
                    field("Centre E", number({ $0.center.x }, { $0.center.x = $1 }), width: 120)
                    field("Centre N", number({ $0.center.y }, { $0.center.y = $1 }), width: 120)
                    field("Rotation (°)", number({ $0.twist * 180 / .pi }, { $0.twist = $1 * .pi / 180 }))
                    HStack {
                        Button("Fit Extents") { if let b = document.xrefs.bounds { set { $0.fit(b.expanded(by: max(b.width, b.height) * 0.03), unit: unit) } } }.disabled(document.xrefs.bounds == nil)
                        Button("Use Plan View") { if let b = viewState.planVisibleBounds { set { $0.fit(b, unit: unit) } } }.disabled(viewState.planVisibleBounds == nil)
                    }
                    .controlSize(.small)
                    Text(String(format: "Shows %.0f × %.0f %@ of the model. Draw details in model space and point a plan view at them.", v.modelWidth, v.modelHeight, unit.isMetric ? "m" : "ft")).font(.caption).foregroundStyle(.secondary)
                    Toggle("North arrow", isOn: flag({ $0.showNorthArrow }, { $0.showNorthArrow = $1 }))
                    Toggle("Scale bar", isOn: flag({ $0.showScaleBar }, { $0.showScaleBar = $1 }))
                    Toggle("Background map", isOn: flag({ $0.showMap }, { $0.showMap = $1 }))
                    Toggle("Match lines", isOn: flag({ $0.showMatchLines }, { $0.showMatchLines = $1 })).disabled(v.alignmentID == nil)
                    if v.alignmentID == nil { Text("Match lines are drawn on sheets made with Sheets Along Alignment.").font(.caption).foregroundStyle(.secondary) }
                }
            case .profile:
                Section("Profile") {
                    alignmentRow(v)
                    scaleRows(v)
                    field("Vertical exaggeration", number({ $0.verticalExaggeration }, { $0.verticalExaggeration = max($1, 0.1) }))
                    Button("Fit Vertical") { fitVertical(v) }.controlSize(.small)
                    LabeledContent("From station") { TextField("start", value: Binding(get: { v.stationStart }, set: { s in set { $0.stationStart = s } }), format: .number).frame(width: 110).multilineTextAlignment(.trailing) }
                    LabeledContent("To station") { TextField("end", value: Binding(get: { v.stationEnd }, set: { s in set { $0.stationEnd = s } }), format: .number).frame(width: 110).multilineTextAlignment(.trailing) }
                    Button("Whole Alignment, Fitted") {
                        guard let a = document.alignment(v.alignmentID) ?? document.alignment(document.contextAlignmentID) ?? p.alignments.first else { return }
                        let len = document.cache.geometry(for: a).length
                        set { $0.stationStart = nil; $0.stationEnd = nil; $0.unitsPerInch = SheetScale.fitting(width: len, height: 0, frameWidth: max($0.contentFrame.width - 0.9, 1), frameHeight: 1, unit: unit) }
                    }
                    .controlSize(.small).disabled(p.alignments.isEmpty)
                    Text("Ground and design profiles of the alignment, with the pipe networks that reference it.").font(.caption).foregroundStyle(.secondary)
                }
            case .quickProfile:
                Section("Quick profile") {
                    let length = PolylinePath(v.path).length
                    LabeledContent("Line", value: v.path.count < 2 ? "none" : String(format: "%.2f %@, %d points", length, unit.abbreviation, v.path.count))
                    Button("Use the Quick Profile on Screen") { if let qp = viewState.quickProfile { set { $0.path = qp.path.points; $0.slabThickness = qp.thickness } } }
                        .controlSize(.small).disabled(viewState.quickProfile == nil)
                    scaleRows(v)
                    field("Vertical exaggeration", number({ $0.verticalExaggeration }, { $0.verticalExaggeration = max($1, 0.1) }))
                    Button("Fit Vertical") { fitVertical(v) }.controlSize(.small)
                    LabeledContent("From") { TextField("start", value: Binding(get: { v.stationStart }, set: { s in set { $0.stationStart = s } }), format: .number).frame(width: 110).multilineTextAlignment(.trailing) }
                    LabeledContent("To") { TextField("end", value: Binding(get: { v.stationEnd }, set: { s in set { $0.stationEnd = s } }), format: .number).frame(width: 110).multilineTextAlignment(.trailing) }
                    field("Point cloud slab", number({ $0.slabThickness }, { $0.slabThickness = max($1, 0.05) }))
                    Text("Every surface along a line drawn in the plan (Quick Profile), with the point cloud points within the slab. It is recomputed when the sheet is drawn.").font(.caption).foregroundStyle(.secondary)
                }
            case .section:
                Section("Section") {
                    alignmentRow(v)
                    field("Station", number({ $0.station }, { $0.station = $1 }), width: 110)
                    field("Left swath", number({ $0.leftSwath }, { $0.leftSwath = max($1, 0) }))
                    field("Right swath", number({ $0.rightSwath }, { $0.rightSwath = max($1, 0) }))
                    scaleRows(v)
                    field("Vertical exaggeration", number({ $0.verticalExaggeration }, { $0.verticalExaggeration = max($1, 0.1) }))
                    Button("Fit Vertical") { fitVertical(v) }.controlSize(.small)
                    Text("Every surface (ground, corridor, grading) cut across the alignment at the station.").font(.caption).foregroundStyle(.secondary)
                }
            case .model3D:
                Section("3D view") {
                    if v.camera != nil {
                        Text("A window picked in the 3D view: the model seen from where the view was, looking through that window.").font(.caption).foregroundStyle(.secondary)
                        Button("Show the Whole Model Instead") { set { $0.camera = nil } }.controlSize(.small)
                    } else {
                    HStack { Text("Turn"); Slider(value: number({ $0.yaw * 180 / .pi }, { $0.yaw = $1 * .pi / 180 }), in: -180...180); Text("\(Int((v.yaw * 180 / .pi).rounded()))°").monospacedDigit().frame(width: 44, alignment: .trailing) }
                    HStack { Text("Tilt"); Slider(value: number({ $0.pitch * 180 / .pi }, { $0.pitch = $1 * .pi / 180 }), in: 5...89); Text("\(Int((v.pitch * 180 / .pi).rounded()))°").monospacedDigit().frame(width: 44, alignment: .trailing) }
                    Text("The whole model as the 3D view shows it (surfaces, pipes, structures, point clouds), framed to fit, as an image.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .image:
                Section("Image") {
                    Picker("Image", selection: Binding(get: { v.imageID }, set: { id in set { $0.imageID = id } })) {
                        Text("None").tag(UUID?.none)
                        ForEach(p.sheetImages) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Button("Import Image…") { if let id = commands.importSheetImage() { set { $0.imageID = id } } }.controlSize(.small)
                    Text("PNG, JPEG, TIFF, PDF or SVG, kept in the drawing. A PDF stays vector.").font(.caption).foregroundStyle(.secondary)
                }
            case .notes:
                Section("Notes") {
                    TextEditor(text: text({ $0.text }, { $0.text = $1 })).font(.system(size: 11)).frame(height: 130)
                    field("Text height (pt)", number({ $0.textSize }, { $0.textSize = max(4, min(96, $1)) }), digits: 1)
                }
            case .sheetIndex:
                Section("Sheet index") {
                    field("Text height (pt)", number({ $0.textSize }, { $0.textSize = max(4, min(48, $1)) }), digits: 1)
                    Text("Lists every sheet's number and title.").font(.caption).foregroundStyle(.secondary)
                }
            case .blank:
                Section("Detail box") {
                    Text("An empty box with a label. Set Shows to Plan to show a part of the model (a detail drawn in model space) at a scale, or to Image for an imported detail.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Position on the page (inches)") {
                field("Left", number({ $0.frame.x }, { $0.frame.x = $1 }), digits: 3)
                field("Bottom", number({ $0.frame.y }, { $0.frame.y = $1 }), digits: 3)
                field("Width", number({ $0.frame.width }, { $0.frame.width = max($1, 0.5) }), digits: 3)
                field("Height", number({ $0.frame.height }, { $0.frame.height = max($1, 0.5) }), digits: 3)
            }
        }
        .formStyle(.grouped)
    }
}
