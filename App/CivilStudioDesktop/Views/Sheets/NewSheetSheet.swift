import SwiftUI
import CivilCore

/// New Sheet: what CREATESHEET used to ask on the command line, as one
/// dialog. Pick a layout from pictures of the page (or a saved template),
/// then the paper, title block, what the plan shows and at what scale, and
/// the alignment for profiles and sections; or make a series of sheets along
/// the alignment.
struct NewSheetSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

    enum Area: String, CaseIterable { case extents = "The whole drawing", view = "What the plan view shows now" }

    @State private var o = NewSheetOptions()
    @State private var area = Area.extents
    @State private var series = false
    /// nil = fit the area.
    @State private var scale: Double?

    private var p: Project { document.project }
    private var unit: LinearUnit { p.linearUnit }
    private var template: SheetTemplate? { p.sheetTemplates.first { $0.id == o.templateID } }
    /// A sheet of the chosen paper and title block, to lay pictures out on.
    private var probe: PlanSheet { PlanSheet(paper: o.paper, portrait: o.portrait, titleBlockTemplateID: o.titleBlockID, views: []) }
    private var content: SheetRect { probe.contentFrame(p.titleBlock(for: probe)) }
    private var chosenViews: [SheetView] { template.map { views(of: $0) } ?? o.layout.views(in: content) }
    private var hasPlan: Bool { chosenViews.contains { $0.kind == .plan } }
    private var usesAlignment: Bool { series || chosenViews.contains { $0.kind == .profile || $0.kind == .section } }
    private var canSeries: Bool { template == nil && (o.layout == .plan || o.layout == .planProfile) && !p.alignments.isEmpty }
    private var defaultScale: Double { p.sheets.last?.plan?.unitsPerInch ?? SheetScale.unitsPerInch(number: unit.isMetric ? 500 : 40, unit: unit) }

    private func views(of t: SheetTemplate) -> [SheetView] {
        var made = PlanSheet(paper: t.paper, portrait: t.portrait, titleBlockTemplateID: t.titleBlockTemplateID, views: t.views)
        made.refit(from: made.contentFrame(p.titleBlock(for: made)), to: content)
        return made.views
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Sheet").font(.headline)
            HStack(alignment: .top, spacing: 14) {
                layouts.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                options.frame(width: 330)
            }
            Divider()
            HStack(spacing: 8) {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pick a Window in the Plan View") { pickWindow() }.disabled(!hasPlan || series).help("Close this dialog and drag the area the plan shows; the sheet is then created with these choices")
                Button(series ? "Create Sheets" : "Create Sheet") { create() }.keyboardShortcut(.defaultAction).disabled(series && p.alignments.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 960, height: 660)
        .onAppear {
            o = commands.defaultSheetOptions()
            o.alignmentID = document.contextAlignmentID ?? p.alignments.first?.id
            if viewState.newSheetSeries { series = !p.alignments.isEmpty; viewState.newSheetSeries = false }
            if series { scale = defaultScale }
        }
        .onChange(of: series) { _, on in if on, scale == nil { scale = defaultScale } }
    }

    private var summary: String {
        if series {
            guard let a = document.alignment(o.alignmentID) ?? p.alignments.first else { return "There is no alignment to follow." }
            return "\(o.layout == .planProfile ? "Plan and profile" : "Plan") sheets along \(a.name) at \(SheetScale.label(scale ?? defaultScale, unit: unit)), each overlapping the next, with match lines."
        }
        let kinds = Dictionary(grouping: chosenViews, by: \.kind).map { "\($0.value.count) \($0.key.rawValue.lowercased())" }.sorted().joined(separator: ", ")
        return "\(template?.name ?? o.layout.rawValue) on \(o.paper.name): \(kinds)."
    }

    // MARK: Layout pictures

    private var layouts: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Layout").font(.subheadline.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach(SheetLayout.allCases) { layout in
                        card(layout.rawValue, layout.views(in: content), selected: o.templateID == nil && o.layout == layout) { o.templateID = nil; o.layout = layout; if !canSeries { series = false } }
                    }
                }
                if !p.sheetTemplates.isEmpty {
                    Text("Your templates").font(.subheadline.weight(.semibold)).padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 10)], alignment: .leading, spacing: 10) {
                        ForEach(p.sheetTemplates) { t in
                            card(t.name, views(of: t), selected: o.templateID == t.id) { o.templateID = t.id; series = false }
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private func card(_ title: String, _ views: [SheetView], selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                SheetThumbnail(sheet: probe, titleBlock: probe.titleBlockFrame(p.titleBlock(for: probe)), views: views).frame(height: 100)
                Text(title).font(.caption).fontWeight(selected ? .semibold : .regular).lineLimit(1)
            }
            .padding(7)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Options

    private var options: some View {
        Form {
            Section("Sheet") {
                TextField("Number", text: $o.number, prompt: Text(p.nextSheetNumber()))
                TextField("Title", text: $o.title, prompt: Text(template?.name ?? o.layout.sheetTitle))
                    .disabled(series)
                Picker("Paper", selection: $o.paper) { ForEach(PaperSize.all) { Text($0.name).tag($0) } }
                Picker("Orientation", selection: $o.portrait) { Text("Landscape").tag(false); Text("Portrait").tag(true) }.pickerStyle(.segmented)
                Picker("Title block", selection: Binding(get: { o.titleBlockID ?? TitleBlockTemplate.standardID }, set: { o.titleBlockID = $0 == TitleBlockTemplate.standardID ? nil : $0 })) {
                    ForEach(p.allTitleBlocks) { Text($0.name).tag($0.id) }
                }
            }
            if hasPlan {
                Section("Plan view") {
                    if !series {
                        Picker("Shows", selection: $area) { ForEach(Area.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                            .disabled(viewState.planVisibleBounds == nil)
                    }
                    Picker("Scale", selection: $scale) {
                        if !series { Text("Fit the area").tag(Double?.none) }
                        ForEach(SheetScale.standard(for: unit), id: \.self) { Text(SheetScale.label($0, unit: unit)).tag(Double?.some($0)) }
                    }
                }
            }
            if usesAlignment || canSeries {
                Section("Alignment") {
                    if p.alignments.isEmpty {
                        Text("The drawing has no alignment yet: profile and section views stay empty until one exists.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Picker("Alignment", selection: $o.alignmentID) { ForEach(p.alignments) { Text($0.name).tag(UUID?.some($0.id)) } }
                        if canSeries {
                            Toggle("A series of sheets along it", isOn: $series)
                                .help("One sheet per stretch, turned so the alignment runs left to right, with match lines where sheets meet")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Actions

    private func choices() -> NewSheetOptions {
        var out = o
        out.unitsPerInch = scale
        return out
    }

    private func create() {
        let opts = choices()
        if series, let aid = opts.alignmentID ?? p.alignments.first?.id {
            commands.createSheetsAlongAlignment(aid, unitsPerInch: scale ?? defaultScale, withProfile: opts.layout == .planProfile, options: opts)
        } else {
            let b = area == .view ? (viewState.planVisibleBounds ?? document.xrefs.bounds) : document.xrefs.bounds
            commands.addSheet(commands.makeSheet(opts, covering: b, padded: area == .extents && scale == nil))
        }
        commands.present(.planSheets)
    }

    private func pickWindow() {
        viewState.pendingSheetOptions = choices()
        dismiss()
        commands.run("SHEETWINDOW")
    }
}

/// A small picture of a sheet: the page, its title block, and the views as
/// tinted boxes with the symbol of what each shows.
struct SheetThumbnail: View {
    let sheet: PlanSheet
    let titleBlock: SheetRect
    let views: [SheetView]

    static func tint(_ kind: SheetView.Kind) -> Color {
        switch kind {
        case .plan: return .blue
        case .profile, .quickProfile: return .green
        case .section: return .orange
        case .model3D: return .purple
        case .image: return .pink
        case .notes, .sheetIndex: return .gray
        case .blank: return .secondary
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let pw = sheet.pageWidth, ph = sheet.pageHeight
            let k = min(size.width / pw, size.height / ph)
            let ox = (size.width - pw * k) / 2, oy = (size.height - ph * k) / 2
            func r(_ f: SheetRect) -> CGRect { CGRect(x: ox + f.x * k, y: oy + (ph - f.y - f.height) * k, width: f.width * k, height: f.height * k) }
            let page = CGRect(x: ox, y: oy, width: pw * k, height: ph * k)
            ctx.fill(Path(page), with: .color(.white))
            ctx.stroke(Path(page), with: .color(.gray.opacity(0.7)), lineWidth: 1)
            ctx.fill(Path(r(titleBlock)), with: .color(.gray.opacity(0.35)))
            for v in views {
                let box = r(v.frame).insetBy(dx: 1, dy: 1)
                let c = SheetThumbnail.tint(v.kind)
                ctx.fill(Path(box), with: .color(c.opacity(v.kind == .blank ? 0.06 : 0.2)))
                ctx.stroke(Path(box), with: .color(c.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: v.kind == .blank ? [3, 2] : []))
                if box.width > 15, box.height > 13 {
                    ctx.draw(Text(Image(systemName: SheetViewsInspector.icon(v.kind))).font(.system(size: min(15, box.height * 0.45))).foregroundColor(c), at: CGPoint(x: box.midX, y: box.midY))
                }
            }
        }
    }
}

/// "To Sheet": puts a view on a new sheet or one that exists, either all of what it shows or a part picked
/// on screen (a window of the plan or 3D view, a stretch of the profile view). With no view named it offers
/// all three.
struct AddToSheetMenu: View {
    @ObservedObject var document: ProjectDocument
    var grab: SheetGrab?
    var label = "To Sheet"

    private var quick: Bool { document.viewState.quickProfile != nil }

    var body: some View {
        Menu {
            if let g = grab { choices(g) }
            else {
                Menu("Plan View") { choices(.plan) }
                Menu(quick ? "Quick Profile" : "Profile View") { choices(.profile) }
                Menu("3D View") { choices(.model3D) }
            }
        } label: { Label(label, systemImage: "doc.badge.plus") }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Add this view to a plan sheet: all of what it shows, or a part you pick on screen")
    }

    /// The two ways to take a view, each with the sheets it can go to.
    @ViewBuilder private func choices(_ g: SheetGrab) -> some View {
        Section(AddToSheetMenu.wholeTitle(g, quick: quick)) {
            targets { t in
                if case .sheet(let id) = t { document.commands.grab(g, toSheet: id) } else { document.commands.grab(g, toSheet: nil) }
            }
        }
        Section(AddToSheetMenu.pickTitle(g)) {
            targets(suffix: "…") { document.commands.pickForSheet(g, target: $0) }
        }
    }

    static func wholeTitle(_ g: SheetGrab, quick: Bool) -> String {
        switch g {
        case .plan: return "What the Plan View Shows Now"
        case .profile: return quick ? "The Whole Quick Profile" : "The Whole Profile"
        case .model3D: return "The Whole Model, Turned as Shown"
        }
    }

    static func pickTitle(_ g: SheetGrab) -> String {
        switch g {
        case .plan: return "A Window I Pick in the Plan View"
        case .profile: return "A Stretch I Drag in the Profile View"
        case .model3D: return "A Window I Drag in the 3D View"
        }
    }

    @ViewBuilder private func targets(suffix: String = "", _ action: @escaping (SheetGrabTarget) -> Void) -> some View {
        Button("New Sheet" + suffix) { action(.new) }
        ForEach(document.project.sheets) { s in Button("\(s.number)   \(s.title)" + suffix) { action(.sheet(s.id)) } }
    }
}
