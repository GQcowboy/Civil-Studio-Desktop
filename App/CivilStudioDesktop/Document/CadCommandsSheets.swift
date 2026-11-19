import AppKit
import UniformTypeIdentifiers
import CivilCore

// Plan sheets (Civil 3D's layouts and Plan Production): pages with a border,
// a title block and one viewport of the model at a plan scale, kept in the
// drawing and exported as a PDF sheet set.

/// SHEETS: the Plan Sheets manager.
final class SheetsCommand: CadCommand {
    static let names = ["SHEETS", "PLANSHEETS", "LAYOUT", "SHEETSET"]
    static let title = "Plan Sheets"
    static let help = "Opens the Plan Sheets manager: paper, scale, viewport, title block, preview and PDF export"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.planSheets); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// What the New Sheet dialog (and the commands behind it) decides.
struct NewSheetOptions {
    var layout: SheetLayout = .plan
    /// A saved template to start from instead of a layout.
    var templateID: UUID?
    var paper: PaperSize = .ansiD
    var portrait = false
    /// nil = the standard strip.
    var titleBlockID: UUID?
    /// nil = the largest standard scale that fits the area.
    var unitsPerInch: Double?
    var alignmentID: UUID?
    var number = ""
    var title = ""
}

/// CREATESHEET: the New Sheet dialog.
final class NewSheetCommand: CadCommand {
    static let names = ["CREATESHEET", "NEWSHEET", "MVIEW"]
    static let title = "New Sheet"
    static let help = "Opens the New Sheet dialog: pick a layout, the paper, title block, area and scale (-CREATESHEET is the command-line version)"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.newSheet); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// SHEETSALONGALIGNMENT: the New Sheet dialog set to a series along an alignment.
final class SheetSeriesCommand: CadCommand {
    static let names = ["SHEETSALONGALIGNMENT", "CREATEVIEWFRAMES", "PLANPRODUCTION"]
    static let title = "Sheets Along Alignment"
    static let help = "Opens the New Sheet dialog set to a series of plan (or plan and profile) sheets along an alignment, with match lines (-SHEETSALONGALIGNMENT is the command-line version)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.alignments.isEmpty else { ctx.error("No alignments in the drawing."); return .done }
        ctx.viewState.newSheetSeries = true
        ctx.document.commands.present(.newSheet)
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// SHEETWINDOW: a sheet over a window picked in the plan view, with the New Sheet dialog's choices.
final class SheetWindowCommand: CadCommand {
    static let names = ["SHEETWINDOW"]
    static let title = "Sheet of a Window"
    static let help = "Creates a sheet over a window picked in the plan view, using the choices made in the New Sheet dialog"
    private var first: Point2D?
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Specify first corner of the area to plot", kind: .point(base: nil))) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { ctx.viewState.pendingSheetOptions = nil; return .done }
        guard let a = first else { first = p; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p))) }
        guard let b = Bounds2D(points: [a, p]), b.width > 1e-9, b.height > 1e-9 else { ctx.error("The area has no size."); return .done }
        let commands = ctx.document.commands
        commands.addSheet(commands.makeSheet(ctx.viewState.pendingSheetOptions ?? commands.defaultSheetOptions(), covering: b, padded: false))
        ctx.viewState.pendingSheetOptions = nil
        commands.present(.planSheets)
        return .done
    }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let a = first, let c = cursor else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
    }
}

/// What can be taken from the screen onto a sheet.
enum SheetGrab { case plan, profile, model3D }

/// PLANTOSHEET / PROFILETOSHEET / MODELTOSHEET: what a view shows, onto the sheet last worked on (or a new one).
class GrabToSheetCommand: CadCommand {
    class var names: [String] { [] }
    class var title: String { "" }
    class var help: String { "" }
    class var isTransparent: Bool { false }
    class var grab: SheetGrab { .plan }
    required init() {}
    func begin(_ ctx: CommandContext) -> CommandStep {
        let target = ctx.project.sheet(id: ctx.viewState.selectedSheetID)?.id
        ctx.document.commands.grab(type(of: self).grab, toSheet: target)
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
final class PlanToSheetCommand: GrabToSheetCommand {
    override class var names: [String] { ["PLANTOSHEET", "VIEWTOSHEET"] }
    override class var title: String { "Plan View to Sheet" }
    override class var help: String { "Adds what the plan view shows to the sheet last worked on, or to a new sheet, as a plan view" }
    override class var grab: SheetGrab { .plan }
}
final class ProfileToSheetCommand: GrabToSheetCommand {
    override class var names: [String] { ["PROFILETOSHEET"] }
    override class var title: String { "Profile to Sheet" }
    override class var help: String { "Adds the profile view (the alignment's profiles, or the quick profile showing) to the sheet last worked on, or to a new sheet" }
    override class var grab: SheetGrab { .profile }
}
final class ModelToSheetCommand: GrabToSheetCommand {
    override class var names: [String] { ["MODELTOSHEET", "3DTOSHEET"] }
    override class var title: String { "3D View to Sheet" }
    override class var help: String { "Adds the 3D model, turned as the 3D view is now, to the sheet last worked on, or to a new sheet" }
    override class var grab: SheetGrab { .model3D }
}

/// Where a view taken from the screen goes: a new sheet, or one in the drawing.
enum SheetGrabTarget: Equatable { case new, sheet(UUID) }

/// PLANWINDOWTOSHEET / PROFILERANGETOSHEET / MODELWINDOWTOSHEET: part of a view, picked on screen, onto a
/// sheet: a window of the plan view, a stretch of the profile view, or a window of the 3D view. The sheet is
/// the one a To Sheet menu named, else the one last worked on, else a new one.
class PickToSheetCommand: CadCommand {
    class var names: [String] { [] }
    class var title: String { "" }
    class var help: String { "" }
    class var isTransparent: Bool { false }
    required init() {}
    var target: UUID?

    /// Takes the sheet the menu named (once), or the one last worked on.
    func takeTarget(_ ctx: CommandContext) {
        switch ctx.viewState.sheetGrabTarget {
        case .new?: target = nil
        case .sheet(let id)?: target = ctx.project.sheet(id: id)?.id
        case nil: target = ctx.project.sheet(id: ctx.viewState.selectedSheetID)?.id
        }
        ctx.viewState.sheetGrabTarget = nil
    }
    var targetName: String { target == nil ? "a new sheet" : "the sheet" }
    func begin(_ ctx: CommandContext) -> CommandStep { .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] { [] }
    func cancelled(_ ctx: CommandContext) { ctx.viewState.profileRangeDrag = nil }
}

final class PlanWindowToSheetCommand: PickToSheetCommand {
    override class var names: [String] { ["PLANWINDOWTOSHEET", "WINDOWTOSHEET"] }
    override class var title: String { "Plan Window to Sheet" }
    override class var help: String { "Adds a window picked in the plan view to a sheet as a plan view, at the nearest standard scale that shows all of it" }
    private var first: Point2D?
    override func begin(_ ctx: CommandContext) -> CommandStep {
        takeTarget(ctx)
        return .prompt(Prompt(message: "Specify first corner of the window to put on \(target.flatMap { ctx.project.sheet(id: $0)?.number } ?? "a new sheet")", kind: .point(base: nil)))
    }
    override func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .point(let p) = input else { return .done }
        guard let a = first else { first = p; return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p))) }
        guard let b = Bounds2D(points: [a, p]), b.width > 1e-9, b.height > 1e-9 else { ctx.error("The window has no size."); return .done }
        ctx.document.commands.grab(.plan, toSheet: target, window: b)
        return .done
    }
    override func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let a = first, let c = cursor else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
    }
}

final class ProfileRangeToSheetCommand: PickToSheetCommand {
    override class var names: [String] { ["PROFILERANGETOSHEET", "PROFILEWINDOWTOSHEET"] }
    override class var title: String { "Profile Stretch to Sheet" }
    override class var help: String { "Adds a stretch of the profile view (dragged across it, or typed as start,end) to a sheet: the alignment's profile, or the quick profile showing" }
    override func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.viewState.quickProfile != nil || ctx.document.contextAlignmentID != nil else {
            ctx.error("Nothing in the profile view: select an alignment, or draw a quick profile (CREATEQUICKPROFILE) first."); return .done
        }
        takeTarget(ctx)
        ctx.viewState.showProfileView = true
        return .prompt(Prompt(message: "Drag across the stretch to show in the profile view, or type start,end", kind: .screen(.stationRange)))
    }
    override func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        ctx.viewState.profileRangeDrag = nil
        guard case .screen(.stationRange(let a, let b)) = input else { return .done }
        ctx.document.commands.grab(.profile, toSheet: target, range: a...b)
        return .done
    }
}

final class ModelWindowToSheetCommand: PickToSheetCommand {
    override class var names: [String] { ["MODELWINDOWTOSHEET", "3DWINDOWTOSHEET"] }
    override class var title: String { "3D Window to Sheet" }
    override class var help: String { "Adds a window dragged in the 3D view to a sheet: the model seen from where the 3D view is, looking through that window" }
    override func begin(_ ctx: CommandContext) -> CommandStep {
        takeTarget(ctx)
        // The window is dragged in the 3D view, so it has to be showing.
        if ctx.viewState.modelLayout == .plan { ctx.viewState.modelLayout = .planAndModel }
        return .prompt(Prompt(message: "Drag a window in the 3D view", kind: .screen(.modelWindow)))
    }
    override func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .screen(.modelWindow(let camera)) = input else { return .done }
        ctx.document.commands.grab(.model3D, toSheet: target, camera: camera)
        return .done
    }
}

/// -CREATESHEET: a sheet over a window picked in the plan view, the extents, the current view or a layout, from the command line.
final class CreateSheetCommand: CadCommand {
    static let names = ["-CREATESHEET", "-NEWSHEET"]
    static let title = "Create Sheet (command line)"
    static let help = "Creates a sheet over a window picked in the plan view (or the drawing extents, or the current view, or from a layout) at the largest standard scale that fits"
    private var first: Point2D?
    private var choosingLayout = false

    /// The layouts by the keyword typed for them.
    static let layouts: [(String, SheetLayout)] = [("P", .plan), ("PP", .planProfile), ("3D", .plan3D), ("S", .sections), ("D4", .details4), ("D6", .details6), ("D12", .details12), ("N", .notesDetails), ("C", .cover)]

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify first corner of the area to plot", kind: .point(base: nil), options: [PromptOption("E", "Extents"), PromptOption("V", "View"), PromptOption("L", "Layout")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        if choosingLayout {
            // A sheet of the drawing extents with a layout: plan and profile, 3D, sections, details, notes, cover.
            guard case .keyword(let k) = input, let layout = CreateSheetCommand.layouts.first(where: { $0.0 == k })?.1 else { return .done }
            commands.addSheet(commands.makeSheet(covering: ctx.document.xrefs.bounds, layout: layout)); commands.present(.planSheets)
            return .done
        }
        switch input {
        case .keyword("L"):
            choosingLayout = true
            return .prompt(Prompt(message: "Sheet layout", kind: .keyword, options: [PromptOption("P", "Plan"), PromptOption("PP", "Plan and profile"), PromptOption("3D", "plan with 3D view"), PromptOption("S", "Sections"), PromptOption("D4", "Details 2x2"), PromptOption("D6", "Details 3x2"), PromptOption("D12", "Details 4x3"), PromptOption("N", "Notes and details"), PromptOption("C", "Cover")]))
        case .keyword("E"), .enter:
            guard let b = ctx.document.xrefs.bounds else { ctx.error("The drawing is empty."); return .done }
            commands.addSheet(commands.makeSheet(covering: b)); commands.present(.planSheets); return .done
        case .keyword("V"):
            guard let b = ctx.viewState.planVisibleBounds else { ctx.error("No plan view to take the area from."); return .done }
            commands.addSheet(commands.makeSheet(covering: b, padded: false)); commands.present(.planSheets); return .done
        case .point(let p):
            if let a = first {
                guard let b = Bounds2D(points: [a, p]), b.width > 1e-9, b.height > 1e-9 else { ctx.error("The area has no size."); return .done }
                commands.addSheet(commands.makeSheet(covering: b, padded: false)); commands.present(.planSheets); return .done
            }
            first = p
            return .prompt(Prompt(message: "Specify opposite corner", kind: .point(base: p)))
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let a = first, let c = cursor else { return [] }
        return [.entity(DrawingEntity(geometry: .polyline(vertices: [a, Point2D(x: c.x, y: a.y), c, Point2D(x: a.x, y: c.y)].map { PolylineVertex($0) }, closed: true)))]
    }
}

/// SHEETSALONGALIGNMENT: a series of sheets that follow an alignment.
final class SheetsAlongAlignmentCommand: CadCommand {
    static let names = ["-SHEETSALONGALIGNMENT"]
    static let title = "Sheets Along Alignment (command line)"
    static let help = "Creates a series of plan (or plan and profile) sheets that follow an alignment left to right at a scale, each overlapping the next, with match lines (Civil 3D's Create View Frames and Create Sheets)"
    private enum Stage { case pick, kind, scale }
    private var stage = Stage.pick
    private var alignmentID: UUID?
    private var withProfile = false

    private func kindPrompt() -> CommandStep {
        stage = .kind
        return .prompt(Prompt(message: "Sheet type", kind: .keyword, options: [PromptOption("P", "Plan"), PromptOption("PP", "Plan and profile")], defaultValue: "Plan"))
    }

    private func scalePrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .scale
        let unit = ctx.project.linearUnit
        let current = ctx.project.sheets.last?.plan?.unitsPerInch ?? SheetScale.unitsPerInch(number: unit.isMetric ? 500 : 40, unit: unit)
        return .prompt(Prompt(message: unit.isMetric ? "Enter the scale (500 for 1:500)" : "Enter the scale in feet per inch (40 for 1\" = 40')", kind: .distance(base: nil), defaultValue: SheetScale.trimmed(SheetScale.number(current, unit: unit))))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.alignments.isEmpty else { ctx.error("No alignments in the drawing."); return .done }
        if let id = ctx.viewState.selection?.alignmentID ?? (ctx.project.alignments.count == 1 ? ctx.project.alignments[0].id : nil) { alignmentID = id; return kindPrompt() }
        return .prompt(Prompt(message: "Select alignment", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let unit = ctx.project.linearUnit
        func make(_ u: Double?) -> CommandStep {
            if let id = alignmentID { ctx.document.commands.createSheetsAlongAlignment(id, unitsPerInch: u, withProfile: withProfile); ctx.document.commands.present(.planSheets) }
            return .done
        }
        switch (stage, input) {
        case (.pick, .pick(.alignment(let id), _)): alignmentID = id; return kindPrompt()
        case (.pick, .pick): ctx.error("That is not an alignment."); return .done
        case (.kind, .keyword("PP")): withProfile = true; return scalePrompt(ctx)
        case (.kind, .keyword("P")), (.kind, .enter): withProfile = false; return scalePrompt(ctx)
        case (.scale, .number(let n)) where n > 0: return make(SheetScale.unitsPerInch(number: n, unit: unit))
        case (.scale, .enter): return make(nil)
        default: return .done
        }
    }
}

/// TITLEBLOCK: the title block builder.
final class TitleBlockCommand: CadCommand {
    static let names = ["TITLEBLOCK", "TITLEBLOCKBUILDER"]
    static let title = "Title Block Builder"
    static let help = "Opens the title block builder: divide a strip or side block into cells holding sheet fields, text and logos"
    func begin(_ ctx: CommandContext) -> CommandStep {
        ctx.viewState.sheetsOpenInBuilder = true
        ctx.document.commands.present(.planSheets)
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -TITLEBLOCK: puts a title block, by name, on every sheet.
final class TitleBlockCLICommand: CadCommand {
    static let names = ["-TITLEBLOCK"]
    static let title = "Set Title Block (command line)"
    static let help = "Puts the title block with the typed name on every sheet"
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Enter title block name (" + ctx.project.allTitleBlocks.map(\.name).joined(separator: ", ") + ")", kind: .text))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let t) = input else { return .done }
        let name = t.trimmingCharacters(in: .whitespaces)
        guard let tb = ctx.project.allTitleBlocks.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { ctx.error("No title block named \"\(name)\"."); return .done }
        ctx.document.commands.setTitleBlock(tb.id == TitleBlockTemplate.standardID ? nil : tb.id, onSheets: ctx.project.sheets.map(\.id))
        ctx.log("Title block \"\(tb.name)\" set on \(ctx.project.sheets.count) sheet(s).")
        return .done
    }
}

/// -SHEETLOGO: imports an image by path and puts it in the sheets' title block.
final class SheetLogoCLICommand: CadCommand {
    static let names = ["-SHEETLOGO", "SHEETLOGO"]
    static let title = "Set Sheet Logo"
    static let help = "Imports a logo (PNG, JPEG, TIFF, PDF, SVG) into the drawing and puts it in the image cell of the sheets' title block; a bare file name is looked for next to the drawing"
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the image file path, or press Return to choose a file", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch input {
        case .text(let t) where !t.trimmingCharacters(in: .whitespaces).isEmpty:
            let path = (t.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : (ctx.document.fileURL?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(path)
            guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { ctx.error("Cannot read an image from \(url.lastPathComponent)."); return .done }
            commands.setSheetLogo(commands.addSheetImage(name: url.lastPathComponent, data: data))
        case .enter:
            if let id = commands.importSheetImage() { commands.setSheetLogo(id) }
        default: break
        }
        return .done
    }
}

/// -SHEETFIELD: sets one title block value on every sheet.
final class SheetFieldCLICommand: CadCommand {
    static let names = ["-SHEETFIELD"]
    static let title = "Set Sheet Field (command line)"
    static let help = "Sets a title block value (Project, Client, Company, Drawn, Checked, Date, Revision) on every sheet"
    private var field: String?
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Field", kind: .keyword, options: [PromptOption("P", "Project"), PromptOption("CL", "CLient"), PromptOption("CO", "COmpany"), PromptOption("DR", "DRawn"), PromptOption("CH", "CHecked"), PromptOption("DA", "DAte"), PromptOption("R", "Revision")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword(let k) where field == nil:
            field = k
            return .prompt(Prompt(message: "Enter the value", kind: .text))
        case .text(let v):
            guard let f = field else { return .done }
            ctx.document.mutate("Set Sheet Field") { p in
                for i in p.sheets.indices {
                    switch f {
                    case "P": p.sheets[i].titleBlock.project = v
                    case "CL": p.sheets[i].titleBlock.client = v
                    case "CO": p.sheets[i].titleBlock.company = v
                    case "DR": p.sheets[i].titleBlock.drawnBy = v
                    case "CH": p.sheets[i].titleBlock.checkedBy = v
                    case "DA": p.sheets[i].titleBlock.date = v
                    default: p.sheets[i].titleBlock.revision = v
                    }
                }
            }
            return .done
        default: return .done
        }
    }
}

/// EXPORTPDF: every sheet to one PDF, chosen with a save panel.
final class ExportPdfCommand: CadCommand {
    static let names = ["EXPORTPDF", "PLOT", "PUBLISH"]
    static let title = "Export Sheets to PDF"
    static let help = "Writes every plan sheet to one PDF (vectors for the drawing, images for point clouds, maps and underlays)"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.exportSheetsWithPanel(nil); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -EXPORTPDF: the same to a typed path (scripts).
final class ExportPdfCLICommand: CadCommand {
    static let names = ["-EXPORTPDF", "-PLOT"]
    static let title = "Export Sheets to PDF (command line)"
    static let help = "Writes every plan sheet to the PDF file whose path is typed (a bare file name lands next to the drawing)"
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the PDF file path", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .text(let t) = input, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            let path = (t.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : (ctx.document.fileURL?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(path)
            ctx.document.commands.exportSheets(nil, to: url)
        }
        return .done
    }
}

extension AppCommands {
    private static var today: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// The New Sheet choices that follow the last sheet: its paper, orientation and title block.
    func defaultSheetOptions(layout: SheetLayout = .plan) -> NewSheetOptions {
        let last = document.project.sheets.last
        var o = NewSheetOptions()
        o.layout = layout
        o.paper = last?.paper ?? .ansiD; o.portrait = last?.portrait ?? false; o.titleBlockID = last?.titleBlockTemplateID
        return o
    }

    /// A new sheet in the style of the last one, its views laid out from a layout.
    func makeSheet(covering b: Bounds2D?, padded: Bool = true, layout: SheetLayout = .plan) -> PlanSheet {
        makeSheet(defaultSheetOptions(layout: layout), covering: b, padded: padded)
    }

    /// A new sheet from a saved template.
    func makeSheet(from t: SheetTemplate, covering b: Bounds2D?) -> PlanSheet {
        var o = defaultSheetOptions()
        o.templateID = t.id; o.paper = t.paper; o.portrait = t.portrait; o.titleBlockID = t.titleBlockTemplateID
        return makeSheet(o, covering: b, padded: true)
    }

    /// A new sheet from the New Sheet choices: the views of a layout or a
    /// saved template on the chosen paper and title block, the plan fitted to
    /// a model area (or set to a scale), and profile and section views pointed
    /// at the alignment.
    func makeSheet(_ o: NewSheetOptions, covering b: Bounds2D?, padded: Bool) -> PlanSheet {
        let p = document.project
        let template = p.sheetTemplates.first { $0.id == o.templateID }
        let defaultTitle = template?.name ?? (o.layout == .plan ? (p.sheets.isEmpty ? "Site Plan" : "Plan") : o.layout.sheetTitle)
        var s = PlanSheet(number: o.number.isEmpty ? p.nextSheetNumber() : o.number, title: o.title.isEmpty ? defaultTitle : o.title, paper: o.paper, portrait: o.portrait,
                          titleBlock: p.sheets.last?.titleBlock ?? SheetTitleBlock(project: p.name, date: AppCommands.today), titleBlockTemplateID: o.titleBlockID, views: [])
        let content = s.contentFrame(p.titleBlock(for: s))
        if let t = template {
            // The template's views, moved from the page they were made on to this one.
            var made = PlanSheet(paper: t.paper, portrait: t.portrait, titleBlockTemplateID: t.titleBlockTemplateID, views: t.freshViews)
            made.refit(from: made.contentFrame(p.titleBlock(for: made)), to: content)
            s.views = made.views
        } else {
            s.views = o.layout.views(in: content)
        }
        prepare(&s, covering: b, padded: padded, keepScales: template != nil, scale: o.unitsPerInch, alignmentID: o.alignmentID)
        return s
    }

    /// Points a new sheet's views at the drawing: plan scale and area, the alignment, section stations.
    private func prepare(_ s: inout PlanSheet, covering b: Bounds2D?, padded: Bool, keepScales: Bool = false, scale chosen: Double? = nil, alignmentID: UUID? = nil) {
        let p = document.project
        let unit = p.linearUnit
        let scale = chosen ?? p.sheets.last?.plan?.unitsPerInch ?? SheetScale.unitsPerInch(number: unit.isMetric ? 500 : 40, unit: unit)
        let alignment = document.alignment(alignmentID) ?? document.alignment(document.contextAlignmentID) ?? p.alignments.first
        let g = alignment.map { document.cache.geometry(for: $0) }
        let sections = s.views.filter { $0.kind == .section }.count
        var sectionIndex = 0
        for i in s.views.indices {
            switch s.views[i].kind {
            case .plan:
                if !keepScales || chosen != nil { s.views[i].unitsPerInch = scale }
                if let b {
                    if chosen != nil { s.views[i].center = b.center; s.views[i].twist = 0 }
                    else { s.views[i].fit(padded ? b.expanded(by: max(b.width, b.height) * 0.03) : b, unit: unit) }
                }
            case .profile:
                s.views[i].alignmentID = alignment?.id
                if let g, !keepScales {
                    // The whole alignment at the largest standard scale that fits the view.
                    let plotWidth = max(s.views[i].contentFrame.width - 0.9, 1)
                    s.views[i].unitsPerInch = SheetScale.fitting(width: g.length, height: 0, frameWidth: plotWidth, frameHeight: 1, unit: unit)
                }
            case .section:
                s.views[i].alignmentID = alignment?.id
                if let g, sections > 0 {
                    // Stations spread evenly along the alignment.
                    s.views[i].station = g.startingStation + g.length * (Double(sectionIndex) + 0.5) / Double(sections)
                }
                if !keepScales {
                    let plotWidth = max(s.views[i].contentFrame.width - 0.9, 1)
                    s.views[i].unitsPerInch = SheetScale.fitting(width: s.views[i].leftSwath + s.views[i].rightSwath, height: 0, frameWidth: plotWidth, frameHeight: 1, unit: unit)
                }
                sectionIndex += 1
            default: break
            }
        }
        if !keepScales { fitVertical(&s) }
    }

    /// Gives the profile and section views of a sheet the largest usual
    /// vertical exaggeration that shows all their elevations; the sections of
    /// a sheet share one, so they read alike.
    func fitVertical(_ s: inout PlanSheet) {
        var sectionFit = Double.infinity
        for i in s.views.indices where s.views[i].kind == .profile || s.views[i].kind == .section || s.views[i].kind == .quickProfile {
            guard let e = PlanSheetRenderer.fittedExaggeration(for: s.views[i], sheet: s, document: document) else { continue }
            if s.views[i].kind == .section { sectionFit = min(sectionFit, e) } else { s.views[i].verticalExaggeration = e }
        }
        if sectionFit.isFinite { for i in s.views.indices where s.views[i].kind == .section { s.views[i].verticalExaggeration = sectionFit } }
    }

    /// Takes what a view shows on screen onto a sheet (a new one when `id`
    /// is nil): the plan view's area as a plan view, the profile view as a
    /// profile (or the quick profile showing, with its line), the 3D view as
    /// it is turned. An empty detail box on the sheet takes it; otherwise it
    /// docks beside the views already there. Returns the new view's id.
    @discardableResult
    func grab(_ what: SheetGrab, toSheet id: UUID?, open: Bool = true, window: Bounds2D? = nil, range: ClosedRange<Double>? = nil, camera: SheetCamera? = nil) -> UUID? {
        let p = document.project
        let unit = p.linearUnit
        let vs = document.viewState
        let stub = SheetRect(x: 0, y: 0, width: 1, height: 1)
        var view: SheetView
        var dock = SheetDock.right
        var what_ = "plan view"
        switch what {
        case .plan:
            guard window != nil || vs.planVisibleBounds != nil else { document.engine.log("There is no plan view to take the area from."); return nil }
            view = SheetView(kind: .plan, frame: stub)
            if window != nil { what_ = "window of the plan view" }
        case .profile:
            dock = .bottom
            if let qp = vs.quickProfile {
                view = SheetView(kind: .quickProfile, frame: stub, path: qp.path.points, slabThickness: qp.thickness)
                what_ = "quick profile"
                if let r = range {
                    let s = max(0, r.lowerBound), e = min(qp.length, r.upperBound)
                    guard e - s > 1e-6 else { document.engine.log("That stretch is off the quick profile (0 to \(String(format: "%.2f", qp.length)))."); return nil }
                    view.stationStart = s; view.stationEnd = e
                    what_ = "quick profile from \(stationText(s)) to \(stationText(e))"
                }
            } else if let aid = document.contextAlignmentID, let a = document.alignment(aid) {
                view = SheetView(kind: .profile, frame: stub, alignmentID: aid)
                what_ = "profile of \(a.name)"
                if let r = range {
                    let g = document.cache.geometry(for: a)
                    let s = max(g.startingStation, r.lowerBound), e = min(g.endStation, r.upperBound)
                    guard e - s > 1e-6 else { document.engine.log("That stretch is off the alignment (\(stationText(g.startingStation)) to \(stationText(g.endStation)))."); return nil }
                    view.stationStart = s; view.stationEnd = e
                    what_ += " from \(stationText(s)) to \(stationText(e))"
                }
            } else {
                document.engine.log("Nothing in the profile view: select an alignment, or draw a quick profile (CREATEQUICKPROFILE) first.")
                return nil
            }
        case .model3D:
            view = SheetView(kind: .model3D, frame: stub, showNorthArrow: false, yaw: vs.modelCamera?.yaw ?? .pi / 4, pitch: vs.modelCamera?.pitch ?? 0.55, camera: camera)
            // The whole model goes onto the sheet in the projection the 3D view is in; a window carries its own.
            view.parallel = camera == nil && vs.orthographic3D
            what_ = (camera == nil ? "3D view" : "window of the 3D view") + ((camera?.parallelHeight != nil || view.parallel) ? " (orthographic)" : "")
        }
        var sheet: PlanSheet
        let isNew: Bool
        if let s = p.sheet(id: id) { sheet = s; isNew = false }
        else {
            sheet = makeSheet(defaultSheetOptions(), covering: nil, padded: false)
            sheet.views = []
            sheet.title = what == .plan ? "Plan" : (what == .profile ? "Profile" : "3D View")
            isNew = true
        }
        let vid = sheet.place(view, dock, in: sheet.contentFrame(p.titleBlock(for: sheet)))
        if let i = sheet.viewIndex(vid) {
            let plotWidth = max(sheet.views[i].contentFrame.width - 0.9, 1)
            switch sheet.views[i].kind {
            case .plan:
                if let b = window ?? vs.planVisibleBounds { sheet.views[i].fit(b, unit: unit) }
                // A picked window becomes a viewport of its own shape: the box it was given, cut down to the
                // window's size on paper at that scale.
                if let b = window { sheet.views[i].shrinkContent(toWidth: b.width / sheet.views[i].unitsPerInch, height: b.height / sheet.views[i].unitsPerInch) }
            case .model3D:
                // Likewise a window of the 3D view keeps its shape.
                if let c = camera, c.aspect > 1e-9 {
                    let f = sheet.views[i].contentFrame
                    let w = min(f.width, f.height * c.aspect)
                    sheet.views[i].shrinkContent(toWidth: w, height: w / c.aspect)
                }
            case .profile, .quickProfile:
                if let length = profileLength(sheet.views[i]) { sheet.views[i].unitsPerInch = SheetScale.fitting(width: length, height: 0, frameWidth: plotWidth, frameHeight: 1, unit: unit) }
            default: break
            }
            if let e = PlanSheetRenderer.fittedExaggeration(for: sheet.views[i], sheet: sheet, document: document), sheet.views[i].kind != .plan { sheet.views[i].verticalExaggeration = e }
        }
        // Making room narrows the views already there: a plan simply shows less, but a profile that no longer
        // fits its box would lose its end, so those go to the next scale that shows all of it.
        for j in sheet.views.indices where sheet.views[j].id != vid {
            let v = sheet.views[j]
            guard let length = profileLength(v) else { continue }
            let plotWidth = max(v.contentFrame.width - 0.9, 1)
            guard length > v.unitsPerInch * plotWidth + 1e-6 else { continue }
            sheet.views[j].unitsPerInch = SheetScale.fitting(width: length, height: 0, frameWidth: plotWidth, frameHeight: 1, unit: unit)
            if let e = PlanSheetRenderer.fittedExaggeration(for: sheet.views[j], sheet: sheet, document: document) { sheet.views[j].verticalExaggeration = e }
        }
        if isNew { document.mutate("Add View to Sheet") { $0.sheets.append(sheet) } } else { updateSheet(sheet) }
        document.engine.log("The \(what_) was added to \(isNew ? "new sheet " : "sheet ")\(sheet.number).")
        vs.selectedSheetID = sheet.id
        vs.selectedSheetViewID = vid
        vs.sheetsOpenOnViews = true
        if open { present(.planSheets) }
        return vid
    }

    /// Starts picking part of a view on screen for a sheet: a window of the plan view, a stretch of the
    /// profile view or a window of the 3D view. The sheet manager steps aside while the pick is made (the
    /// pick opens it again on the view it added) and the keyboard goes to the drawing.
    func pickForSheet(_ what: SheetGrab, target: SheetGrabTarget) {
        dialogs.dismiss(family: "planSheets")
        dialogs.hostWindow?.makeKey()
        document.viewState.sheetGrabTarget = target
        switch what {
        case .plan: run("PLANWINDOWTOSHEET")
        case .profile: run("PROFILERANGETOSHEET")
        case .model3D: run("MODELWINDOWTOSHEET")
        }
    }

    /// The length a profile or quick profile view shows: its stretch, or the whole alignment or line.
    func profileLength(_ v: SheetView) -> Double? {
        switch v.kind {
        case .quickProfile:
            let r = v.stretch(ofLength: PolylinePath(v.path).length)
            return r.upperBound - r.lowerBound
        case .profile:
            guard let a = document.alignment(v.alignmentID) ?? document.project.alignments.first else { return nil }
            let g = document.cache.geometry(for: a)
            return min(g.endStation, v.stationEnd ?? g.endStation) - max(g.startingStation, v.stationStart ?? g.startingStation)
        default: return nil
        }
    }

    private func stationText(_ s: Double) -> String { StationFormatter(unit: document.project.linearUnit, decimals: 0).string(for: s) }

    @discardableResult
    func addSheet(_ s: PlanSheet) -> PlanSheet {
        document.mutate("Create Sheet") { $0.sheets.append(s) }
        document.viewState.selectedSheetID = s.id
        let scale = s.plan.map { ", " + SheetScale.label($0.unitsPerInch, unit: document.project.linearUnit) } ?? ""
        document.engine.log("Sheet \(s.number) \"\(s.title)\" created: \(s.paper.name), \(s.views.count) view\(s.views.count == 1 ? "" : "s")\(scale).")
        return s
    }

    func updateSheet(_ s: PlanSheet) {
        document.mutate("Edit Sheet") { p in if let i = p.sheets.firstIndex(where: { $0.id == s.id }) { p.sheets[i] = s } }
    }

    func removeSheet(_ id: UUID) {
        document.mutate("Delete Sheet") { $0.sheets.removeAll { $0.id == id } }
    }

    func moveSheet(_ id: UUID, by delta: Int) {
        document.mutate("Reorder Sheets") { p in
            guard let i = p.sheets.firstIndex(where: { $0.id == id }), p.sheets.indices.contains(i + delta) else { return }
            p.sheets.swapAt(i, i + delta)
        }
    }

    /// Sheets along an alignment at a scale (the last sheet's, or 1" = 40' / 1:500), plan only or plan over profile.
    @discardableResult
    func createSheetsAlongAlignment(_ id: UUID, unitsPerInch: Double?, withProfile: Bool = false, options: NewSheetOptions? = nil) -> Int {
        let p = document.project
        guard let a = p.alignments.first(where: { $0.id == id }) else { return 0 }
        var o = options ?? defaultSheetOptions()
        o.layout = withProfile ? .planProfile : .plan; o.templateID = nil; o.alignmentID = id; o.unitsPerInch = nil; o.number = ""; o.title = ""
        var template = makeSheet(o, covering: nil, padded: false)
        if let u = unitsPerInch { for i in template.views.indices where template.views[i].kind == .plan { template.views[i].unitsPerInch = u } }
        let first = Int(p.nextSheetNumber().dropFirst(2)) ?? 101
        var made = PlanSheetSeries.along(document.cache.geometry(for: a), alignmentID: a.id, template: template, overlap: 0.1, firstNumber: first, titlePrefix: a.name, unit: p.linearUnit)
        guard !made.isEmpty else { document.engine.log("The alignment has no length."); return 0 }
        // One vertical scale for the profiles of the series: the one that fits the steepest stretch.
        var shared = Double.infinity
        for i in made.indices { for v in made[i].views where v.kind == .profile { if let e = PlanSheetRenderer.fittedExaggeration(for: v, sheet: made[i], document: document) { shared = min(shared, e) } } }
        if shared.isFinite { for i in made.indices { for k in made[i].views.indices where made[i].views[k].kind == .profile { made[i].views[k].verticalExaggeration = shared } } }
        document.mutate("Sheets Along Alignment") { $0.sheets.append(contentsOf: made) }
        document.viewState.selectedSheetID = made.first?.id
        document.engine.log("\(made.count) \(withProfile ? "plan and profile " : "")sheet(s) \(made.first!.number)–\(made.last!.number) created along \(a.name) at \(SheetScale.label(template.plan?.unitsPerInch ?? 0, unit: p.linearUnit)), with match lines.")
        return made.count
    }

    // MARK: Title blocks, images, templates

    /// Adds or replaces a title block of the drawing; sheets that use it keep
    /// their views in place when its edge or size changes.
    func saveTitleBlock(_ t: TitleBlockTemplate) {
        document.mutate("Edit Title Block") { p in
            if let i = p.titleBlocks.firstIndex(where: { $0.id == t.id }) {
                let old = p.titleBlocks[i]
                p.titleBlocks[i] = t
                if old.edge != t.edge || old.size != t.size {
                    for k in p.sheets.indices where p.sheets[k].titleBlockTemplateID == t.id { p.sheets[k].refit(from: p.sheets[k].contentFrame(old), to: p.sheets[k].contentFrame(t)) }
                }
            } else {
                p.titleBlocks.append(t)
            }
        }
    }

    func removeTitleBlock(_ id: UUID) {
        document.mutate("Delete Title Block") { p in
            guard let old = p.titleBlocks.first(where: { $0.id == id }) else { return }
            p.titleBlocks.removeAll { $0.id == id }
            for k in p.sheets.indices where p.sheets[k].titleBlockTemplateID == id {
                p.sheets[k].refit(from: p.sheets[k].contentFrame(old), to: p.sheets[k].contentFrame(.standard))
                p.sheets[k].titleBlockTemplateID = nil
            }
        }
    }

    /// Gives a sheet (or every sheet) a title block, keeping its views in place.
    func setTitleBlock(_ id: UUID?, onSheets ids: [UUID]) {
        document.mutate("Set Title Block") { p in
            for k in p.sheets.indices where ids.contains(p.sheets[k].id) {
                let old = p.titleBlock(for: p.sheets[k])
                p.sheets[k].titleBlockTemplateID = id
                let new = p.titleBlock(for: p.sheets[k])
                p.sheets[k].refit(from: p.sheets[k].contentFrame(old), to: p.sheets[k].contentFrame(new))
            }
        }
    }

    @discardableResult
    func addSheetImage(name: String, data: Data) -> UUID {
        let image = SheetImage(name: name, data: data)
        document.mutate("Import Image") { $0.sheetImages.append(image) }
        document.engine.log("Image \"\(name)\" added to the drawing (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).")
        return image.id
    }

    /// Asks for a logo or detail image (PNG, JPEG, TIFF, PDF, SVG) and keeps it in the drawing.
    func importSheetImage() -> UUID? {
        let panel = NSOpenPanel()
        panel.title = "Import Image"
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .pdf, .svg, .gif, .bmp, .heic]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return nil }
        guard NSImage(data: data) != nil else { document.engine.log("\(url.lastPathComponent) is not an image this Mac can draw."); return nil }
        return addSheetImage(name: url.lastPathComponent, data: data)
    }

    /// Puts an image in the title block the sheets use: its first image cell
    /// (every image cell without a picture). A built-in block is copied into
    /// the drawing first, and the sheets that used it move to the copy.
    func setSheetLogo(_ imageID: UUID) {
        let p = document.project
        let current = p.sheet(id: document.viewState.selectedSheetID).map { p.titleBlock(for: $0) } ?? p.sheets.last.map { p.titleBlock(for: $0) } ?? .logoStrip
        var target = current.cells.contains { if case .image = $0.content { return true } else { return false } } ? current : TitleBlockTemplate.logoStrip
        let wasBuiltIn = target.isBuiltIn
        let sourceID = target.id
        if wasBuiltIn {
            target.id = UUID()
            target.name = p.uniqueName("My " + target.name, existing: p.titleBlocks.map(\.name))
            target.cells = target.cells.map { var c = $0; c.id = UUID(); return c }
        }
        var placed = false
        for i in target.cells.indices {
            if case .image(let existing) = target.cells[i].content, existing == nil || !placed { target.cells[i].content = .image(imageID); placed = true }
        }
        saveTitleBlock(target)
        if wasBuiltIn {
            // Sheets on the built-in block (or, when the logo strip was chosen for want of an image cell, every sheet) take the copy.
            let ids = p.sheets.filter { p.titleBlock(for: $0).id == sourceID || current.id != sourceID }.map(\.id)
            setTitleBlock(target.id, onSheets: ids)
        }
        document.engine.log("Logo placed in title block \"\(target.name)\".")
    }

    func removeSheetImage(_ id: UUID) {
        document.mutate("Remove Image") { $0.sheetImages.removeAll { $0.id == id } }
    }

    func saveSheetTemplate(from sheet: PlanSheet, name: String) {
        let t = SheetTemplate(name: name.isEmpty ? sheet.title : name, from: sheet)
        document.mutate("Save Sheet Template") { $0.sheetTemplates.append(t) }
        document.engine.log("Sheet template \"\(t.name)\" saved (\(t.views.count) views).")
    }

    func removeSheetTemplate(_ id: UUID) {
        document.mutate("Delete Sheet Template") { $0.sheetTemplates.removeAll { $0.id == id } }
    }

    // MARK: Export

    /// Writes the sheets (all of them when `ids` is nil) to one PDF.
    @discardableResult
    func exportSheets(_ ids: [UUID]?, to url: URL) -> Bool {
        let sheets = document.project.sheets.filter { ids?.contains($0.id) ?? true }
        guard !sheets.isEmpty else { document.engine.log("There are no sheets to export: create one with Create Sheet."); return false }
        let data = PlanSheetRenderer.pdfData(sheets, document: document)
        do {
            try data.write(to: url)
            document.engine.log("Exported \(sheets.count) sheet(s) to \(url.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).")
            return true
        } catch {
            document.engine.log("PDF export failed: \(error.localizedDescription)")
            return false
        }
    }

    func exportSheetsWithPanel(_ ids: [UUID]?) {
        guard !document.project.sheets.isEmpty else { document.engine.log("There are no sheets to export: create one with Create Sheet."); return }
        let panel = NSSavePanel()
        panel.title = "Export Sheets to PDF"
        panel.allowedContentTypes = [.pdf]
        let one = ids?.count == 1 ? document.project.sheet(id: ids?.first) : nil
        panel.nameFieldStringValue = one.map { "\(document.project.name) \($0.number).pdf" } ?? "\(document.project.name) Sheets.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if exportSheets(ids, to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

/// Title blocks kept on this Mac for every drawing: each with the images it uses.
enum TitleBlockLibrary {
    struct Entry: Codable, Identifiable {
        var template: TitleBlockTemplate
        var images: [SheetImage]
        var id: UUID { template.id }
    }

    private static var url: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Civil Studio Desktop", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("TitleBlocks.json")
    }

    static func load() -> [Entry] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    /// Saves a title block with its images, replacing one of the same name.
    static func save(_ t: TitleBlockTemplate, project: Project) {
        var entries = load().filter { $0.template.name != t.name }
        let used = t.cells.compactMap { c -> UUID? in if case .image(let id) = c.content { return id } else { return nil } }
        entries.append(Entry(template: t, images: project.sheetImages.filter { used.contains($0.id) }))
        if let url, let data = try? JSONEncoder().encode(entries) { try? data.write(to: url) }
    }

    static func remove(_ id: UUID) {
        let entries = load().filter { $0.id != id }
        if let url, let data = try? JSONEncoder().encode(entries) { try? data.write(to: url) }
    }
}
