import Foundation

/// What a title block cell can show from the sheet and the drawing.
public enum TitleBlockField: String, Codable, CaseIterable, Sendable, Identifiable {
    case project = "Project", client = "Client", company = "Company"
    case sheetTitle = "Sheet Title", sheetNumber = "Sheet Number", sheetCount = "Sheet n of N"
    case scale = "Scale", date = "Date", drawnBy = "Drawn By", checkedBy = "Checked By", revision = "Revision"
    case drawing = "Drawing Name"
    public var id: String { rawValue }
}

/// One cell of a title block: a rectangle (as fractions of the block, origin
/// lower left) holding a field, fixed text or an image, with an optional
/// small caption in its top-left corner.
public struct TitleBlockCell: Identifiable, Codable, Hashable, Sendable {
    public enum Content: Codable, Hashable, Sendable {
        case field(TitleBlockField)
        case text(String)
        /// An image of the drawing (a logo); nil until one is chosen.
        case image(UUID?)
        case empty
    }

    public var id: UUID
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var content: Content
    public var caption: String
    /// Text height as a fraction of the cell's height.
    public var fontScale: Double
    public var bold: Bool
    /// 0 left, 0.5 centred, 1 right.
    public var align: Double

    public init(id: UUID = UUID(), x: Double, y: Double, width: Double, height: Double, content: Content, caption: String = "", fontScale: Double = 0.36, bold: Bool = false, align: Double = 0) {
        self.id = id; self.x = x; self.y = y; self.width = width; self.height = height
        self.content = content; self.caption = caption; self.fontScale = fontScale; self.bold = bold; self.align = align
    }
}

/// A title block layout: a strip along the bottom of the border or a column
/// down its right side, divided into cells. Built with the title block
/// builder; the drawing keeps its own, and three are built in.
public struct TitleBlockTemplate: Identifiable, Codable, Hashable, Sendable {
    public enum Edge: String, Codable, CaseIterable, Sendable { case bottom = "Bottom strip", right = "Right side" }

    public var id: UUID
    public var name: String
    public var edge: Edge
    /// The strip's height, or the column's width, in inches.
    public var size: Double
    public var cells: [TitleBlockCell]

    public init(id: UUID = UUID(), name: String, edge: Edge = .bottom, size: Double = 1.6, cells: [TitleBlockCell]) {
        self.id = id; self.name = name; self.edge = edge; self.size = size; self.cells = cells
    }

    public func cellIndex(_ id: UUID?) -> Int? { cells.firstIndex { $0.id == id } }

    /// The cell under a point of the block (fractions), topmost first.
    public func cell(atX px: Double, y py: Double) -> TitleBlockCell? {
        cells.last { px >= $0.x && px <= $0.x + $0.width && py >= $0.y && py <= $0.y + $0.height }
    }

    /// Splits a cell in two, side by side (`sideBySide`) or one over the other,
    /// at a fraction of its size; the new cell is empty. Returns its id.
    @discardableResult
    public mutating func split(_ id: UUID, sideBySide: Bool, at fraction: Double = 0.5) -> UUID? {
        guard let i = cellIndex(id) else { return nil }
        let f = max(0.05, min(0.95, fraction))
        let c = cells[i]
        var new = TitleBlockCell(x: c.x, y: c.y, width: c.width, height: c.height, content: .empty)
        if sideBySide {
            cells[i].width = c.width * f
            new.x = c.x + c.width * f; new.width = c.width * (1 - f)
        } else {
            // The original keeps the top.
            cells[i].y = c.y + c.height * (1 - f); cells[i].height = c.height * f
            new.height = c.height * (1 - f)
        }
        cells.insert(new, at: i + 1)
        return new.id
    }

    /// Removes a cell and lets a neighbour that shares its whole edge grow into the space.
    public mutating func remove(_ id: UUID) {
        guard let i = cellIndex(id) else { return }
        let c = cells.remove(at: i)
        let eps = 1e-6
        for k in cells.indices {
            let n = cells[k]
            let sameRow = abs(n.y - c.y) < eps && abs(n.height - c.height) < eps
            let sameColumn = abs(n.x - c.x) < eps && abs(n.width - c.width) < eps
            if sameRow, abs(n.x + n.width - c.x) < eps { cells[k].width += c.width; return }
            if sameRow, abs(c.x + c.width - n.x) < eps { cells[k].x = c.x; cells[k].width += c.width; return }
            if sameColumn, abs(n.y + n.height - c.y) < eps { cells[k].height += c.height; return }
            if sameColumn, abs(c.y + c.height - n.y) < eps { cells[k].y = c.y; cells[k].height += c.height; return }
        }
    }

    // MARK: Built in

    public static let standardID = UUID(uuidString: "7B1E0000-0000-4000-8000-000000000001")!
    public static let sideID = UUID(uuidString: "7B1E0000-0000-4000-8000-000000000002")!
    public static let logoStripID = UUID(uuidString: "7B1E0000-0000-4000-8000-000000000003")!

    private static func c(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ content: TitleBlockCell.Content, _ caption: String = "", scale: Double = 0.36, bold: Bool = false, align: Double = 0, n: Int) -> TitleBlockCell {
        // Stable ids so a built-in template is the same value every launch.
        TitleBlockCell(id: UUID(uuidString: String(format: "7B1E0000-0000-4000-9000-%012d", n))!, x: x, y: y, width: w, height: h, content: content, caption: caption, fontScale: scale, bold: bold, align: align)
    }

    /// The strip the first sheets shipped with: project and client, the sheet title, a data grid and the sheet number.
    public static let standard = TitleBlockTemplate(id: standardID, name: "Standard Strip", edge: .bottom, size: 1.6, cells: [
        c(0, 0.5, 0.34, 0.5, .field(.project), "PROJECT", scale: 0.4, bold: true, n: 101),
        c(0, 0, 0.34, 0.5, .field(.client), "CLIENT", n: 102),
        c(0.34, 0, 0.30, 1, .field(.sheetTitle), "SHEET TITLE", scale: 0.24, bold: true, n: 103),
        c(0.64, 0.5, 0.11, 0.5, .field(.scale), "SCALE", n: 104),
        c(0.75, 0.5, 0.11, 0.5, .field(.date), "DATE", n: 105),
        c(0.64, 0, 0.055, 0.5, .field(.drawnBy), "DRAWN", n: 106),
        c(0.695, 0, 0.055, 0.5, .field(.checkedBy), "CHECKED", n: 107),
        c(0.75, 0, 0.11, 0.5, .field(.revision), "REVISION", n: 108),
        c(0.86, 0, 0.14, 1, .field(.sheetNumber), "SHEET", scale: 0.42, bold: true, align: 0.5, n: 109),
    ])

    /// A strip with a logo at the left and the company over the project.
    public static let logoStrip = TitleBlockTemplate(id: logoStripID, name: "Strip with Logo", edge: .bottom, size: 1.8, cells: [
        c(0, 0, 0.14, 1, .image(nil), "", n: 201),
        c(0.14, 0.6, 0.26, 0.4, .field(.company), "", scale: 0.5, bold: true, n: 202),
        c(0.14, 0.3, 0.26, 0.3, .field(.project), "PROJECT", scale: 0.42, n: 203),
        c(0.14, 0, 0.26, 0.3, .field(.client), "CLIENT", scale: 0.42, n: 204),
        c(0.40, 0, 0.28, 1, .field(.sheetTitle), "SHEET TITLE", scale: 0.22, bold: true, n: 205),
        c(0.68, 0.5, 0.10, 0.5, .field(.scale), "SCALE", n: 206),
        c(0.78, 0.5, 0.10, 0.5, .field(.date), "DATE", n: 207),
        c(0.68, 0, 0.05, 0.5, .field(.drawnBy), "DRAWN", n: 208),
        c(0.73, 0, 0.05, 0.5, .field(.checkedBy), "CHECKED", n: 209),
        c(0.78, 0, 0.10, 0.5, .field(.revision), "REVISION", n: 210),
        c(0.88, 0.25, 0.12, 0.75, .field(.sheetNumber), "SHEET", scale: 0.45, bold: true, align: 0.5, n: 211),
        c(0.88, 0, 0.12, 0.25, .field(.sheetCount), "", scale: 0.5, align: 0.5, n: 212),
    ])

    /// A column down the right side, as on most civil plan sets: logo, company, project, title, data and the sheet number.
    public static let side = TitleBlockTemplate(id: sideID, name: "Right Side Block", edge: .right, size: 3.6, cells: [
        c(0, 0.86, 1, 0.14, .image(nil), "", n: 301),
        c(0, 0.79, 1, 0.07, .field(.company), "", scale: 0.4, bold: true, align: 0.5, n: 302),
        c(0, 0.66, 1, 0.13, .field(.project), "PROJECT", scale: 0.22, bold: true, n: 303),
        c(0, 0.59, 1, 0.07, .field(.client), "CLIENT", scale: 0.34, n: 304),
        c(0, 0.44, 1, 0.15, .field(.sheetTitle), "SHEET TITLE", scale: 0.2, bold: true, n: 305),
        c(0, 0.38, 0.5, 0.06, .field(.scale), "SCALE", scale: 0.4, n: 306),
        c(0.5, 0.38, 0.5, 0.06, .field(.date), "DATE", scale: 0.4, n: 307),
        c(0, 0.32, 0.5, 0.06, .field(.drawnBy), "DRAWN", scale: 0.4, n: 308),
        c(0.5, 0.32, 0.5, 0.06, .field(.checkedBy), "CHECKED", scale: 0.4, n: 309),
        c(0, 0.26, 1, 0.06, .field(.revision), "REVISION", scale: 0.4, n: 310),
        c(0, 0.20, 1, 0.06, .field(.drawing), "DRAWING", scale: 0.4, n: 311),
        c(0, 0.04, 1, 0.16, .field(.sheetNumber), "SHEET", scale: 0.5, bold: true, align: 0.5, n: 312),
        c(0, 0, 1, 0.04, .field(.sheetCount), "", scale: 0.55, align: 0.5, n: 313),
    ])

    public static let builtIn: [TitleBlockTemplate] = [standard, logoStrip, side]
    public var isBuiltIn: Bool { TitleBlockTemplate.builtIn.contains { $0.id == id } }
}

/// An image kept in the drawing for sheets: a logo for a title block, or a detail for an image view.
public struct SheetImage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// The file's bytes (PNG, JPEG, TIFF, PDF or SVG).
    public var data: Data

    public init(id: UUID = UUID(), name: String, data: Data) { self.id = id; self.name = name; self.data = data }
}

/// A sheet saved as a starting point: its paper, title block and views.
public struct SheetTemplate: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var paper: PaperSize
    public var portrait: Bool
    public var titleBlockTemplateID: UUID?
    public var views: [SheetView]

    public init(id: UUID = UUID(), name: String, paper: PaperSize, portrait: Bool, titleBlockTemplateID: UUID?, views: [SheetView]) {
        self.id = id; self.name = name; self.paper = paper; self.portrait = portrait; self.titleBlockTemplateID = titleBlockTemplateID; self.views = views
    }

    public init(name: String, from sheet: PlanSheet) {
        self.init(name: name, paper: sheet.paper, portrait: sheet.portrait, titleBlockTemplateID: sheet.titleBlockTemplateID, views: sheet.views)
    }

    /// The template's views with fresh identities, for a new sheet.
    public var freshViews: [SheetView] { views.map { var v = $0; v.id = UUID(); return v } }
}

extension Project {
    /// The drawing's title blocks after the built-in ones.
    public var allTitleBlocks: [TitleBlockTemplate] { TitleBlockTemplate.builtIn + titleBlocks }

    public func titleBlockTemplate(id: UUID?) -> TitleBlockTemplate? {
        guard let id else { return nil }
        return titleBlocks.first { $0.id == id } ?? TitleBlockTemplate.builtIn.first { $0.id == id }
    }

    /// The layout a sheet's title block is drawn with (the standard strip when none is set or it is gone).
    public func titleBlock(for sheet: PlanSheet) -> TitleBlockTemplate { titleBlockTemplate(id: sheet.titleBlockTemplateID) ?? .standard }

    public func sheetImage(id: UUID?) -> SheetImage? { guard let id else { return nil }; return sheetImages.first { $0.id == id } }

    /// What a title block field reads on a sheet.
    public func titleBlockText(_ field: TitleBlockField, sheet: PlanSheet) -> String {
        let tb = sheet.titleBlock
        switch field {
        case .project: return tb.project
        case .client: return tb.client
        case .company: return tb.company
        case .sheetTitle: return sheet.title
        case .sheetNumber: return sheet.number
        case .sheetCount:
            guard let i = sheets.firstIndex(where: { $0.id == sheet.id }) else { return "" }
            return "\(i + 1) OF \(sheets.count)"
        case .scale: return sheet.scaleText(unit: linearUnit)
        case .date: return tb.date
        case .drawnBy: return tb.drawnBy
        case .checkedBy: return tb.checkedBy
        case .revision: return tb.revision
        case .drawing: return name
        }
    }
}
