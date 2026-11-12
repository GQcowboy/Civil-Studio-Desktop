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

/// CREATESHEET: a sheet over a window picked in the plan view, the extents or the current view.
final class CreateSheetCommand: CadCommand {
    static let names = ["CREATESHEET", "NEWSHEET", "MVIEW"]
    static let title = "Create Sheet"
    static let help = "Creates a plan sheet over a window picked in the plan view (or the drawing extents, or the current view) at the largest standard scale that fits"
    private var first: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Specify first corner of the area to plot", kind: .point(base: nil), options: [PromptOption("E", "Extents"), PromptOption("V", "View")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch input {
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
    static let names = ["SHEETSALONGALIGNMENT", "CREATEVIEWFRAMES", "PLANPRODUCTION"]
    static let title = "Sheets Along Alignment"
    static let help = "Creates a series of plan sheets that follow an alignment left to right at a scale, each overlapping the next (Civil 3D's Create View Frames)"
    private var alignmentID: UUID?

    private func scalePrompt(_ ctx: CommandContext) -> CommandStep {
        let unit = ctx.project.linearUnit
        let current = ctx.project.sheets.last?.unitsPerInch ?? SheetScale.unitsPerInch(number: unit.isMetric ? 500 : 40, unit: unit)
        return .prompt(Prompt(message: unit.isMetric ? "Enter the scale (500 for 1:500)" : "Enter the scale in feet per inch (40 for 1\" = 40')", kind: .distance(base: nil), defaultValue: SheetScale.trimmed(SheetScale.number(current, unit: unit))))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.alignments.isEmpty else { ctx.error("No alignments in the drawing."); return .done }
        if let id = ctx.viewState.selection?.alignmentID ?? (ctx.project.alignments.count == 1 ? ctx.project.alignments[0].id : nil) { alignmentID = id; return scalePrompt(ctx) }
        return .prompt(Prompt(message: "Select alignment", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let unit = ctx.project.linearUnit
        switch input {
        case .pick(.alignment(let id), _): alignmentID = id; return scalePrompt(ctx)
        case .pick: ctx.error("That is not an alignment."); return .done
        case .number(let n) where n > 0:
            if let id = alignmentID { ctx.document.commands.createSheetsAlongAlignment(id, unitsPerInch: SheetScale.unitsPerInch(number: n, unit: unit)); ctx.document.commands.present(.planSheets) }
            return .done
        case .enter:
            if let id = alignmentID { ctx.document.commands.createSheetsAlongAlignment(id, unitsPerInch: nil); ctx.document.commands.present(.planSheets) }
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

    /// A new sheet in the style of the last one (paper, orientation, title
    /// block), fitted to a model area when one is given.
    func makeSheet(covering b: Bounds2D?, padded: Bool = true) -> PlanSheet {
        let p = document.project
        let last = p.sheets.last
        var s = PlanSheet(number: p.nextSheetNumber(), title: p.sheets.isEmpty ? "Site Plan" : "Plan", paper: last?.paper ?? .ansiD, portrait: last?.portrait ?? false)
        s.titleBlock = last?.titleBlock ?? SheetTitleBlock(project: p.name, date: AppCommands.today)
        s.showNorthArrow = last?.showNorthArrow ?? true; s.showScaleBar = last?.showScaleBar ?? true; s.showMap = last?.showMap ?? true
        s.unitsPerInch = last?.unitsPerInch ?? SheetScale.unitsPerInch(number: p.linearUnit.isMetric ? 500 : 40, unit: p.linearUnit)
        if let b { s.fit(padded ? b.expanded(by: max(b.width, b.height) * 0.03) : b, unit: p.linearUnit) }
        return s
    }

    @discardableResult
    func addSheet(_ s: PlanSheet) -> PlanSheet {
        document.mutate("Create Sheet") { $0.sheets.append(s) }
        document.viewState.selectedSheetID = s.id
        document.engine.log("Sheet \(s.number) \"\(s.title)\" created: \(s.paper.name), \(SheetScale.label(s.unitsPerInch, unit: document.project.linearUnit)).")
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

    /// Sheets along an alignment at a scale (the last sheet's, or 1" = 40' / 1:500).
    @discardableResult
    func createSheetsAlongAlignment(_ id: UUID, unitsPerInch: Double?) -> Int {
        let p = document.project
        guard let a = p.alignments.first(where: { $0.id == id }) else { return 0 }
        var template = makeSheet(covering: nil)
        if let u = unitsPerInch { template.unitsPerInch = u }
        let first = Int(p.nextSheetNumber().dropFirst(2)) ?? 101
        let made = PlanSheetSeries.along(document.cache.geometry(for: a), template: template, overlap: 0.1, firstNumber: first, titlePrefix: a.name, unit: p.linearUnit)
        guard !made.isEmpty else { document.engine.log("The alignment has no length."); return 0 }
        document.mutate("Sheets Along Alignment") { $0.sheets.append(contentsOf: made) }
        document.viewState.selectedSheetID = made.first?.id
        document.engine.log("\(made.count) sheet(s) \(made.first!.number)–\(made.last!.number) created along \(a.name) at \(SheetScale.label(template.unitsPerInch, unit: p.linearUnit)).")
        return made.count
    }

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
