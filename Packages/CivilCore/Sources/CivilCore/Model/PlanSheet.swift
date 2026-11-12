import Foundation

/// A paper size, stored landscape (width ≥ height) in inches.
public struct PaperSize: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var width: Double
    public var height: Double
    public var id: String { name }

    public init(name: String, width: Double, height: Double) { self.name = name; self.width = max(width, height); self.height = min(width, height) }

    public static let ansiA = PaperSize(name: "ANSI A (8.5 × 11)", width: 11, height: 8.5)
    public static let ansiB = PaperSize(name: "ANSI B (11 × 17)", width: 17, height: 11)
    public static let ansiC = PaperSize(name: "ANSI C (17 × 22)", width: 22, height: 17)
    public static let ansiD = PaperSize(name: "ANSI D (22 × 34)", width: 34, height: 22)
    public static let ansiE = PaperSize(name: "ANSI E (34 × 44)", width: 44, height: 34)
    public static let archC = PaperSize(name: "ARCH C (18 × 24)", width: 24, height: 18)
    public static let archD = PaperSize(name: "ARCH D (24 × 36)", width: 36, height: 24)
    public static let archE = PaperSize(name: "ARCH E (36 × 48)", width: 48, height: 36)
    public static let isoA4 = PaperSize(name: "ISO A4 (210 × 297 mm)", width: 297 / 25.4, height: 210 / 25.4)
    public static let isoA3 = PaperSize(name: "ISO A3 (297 × 420 mm)", width: 420 / 25.4, height: 297 / 25.4)
    public static let isoA2 = PaperSize(name: "ISO A2 (420 × 594 mm)", width: 594 / 25.4, height: 420 / 25.4)
    public static let isoA1 = PaperSize(name: "ISO A1 (594 × 841 mm)", width: 841 / 25.4, height: 594 / 25.4)
    public static let isoA0 = PaperSize(name: "ISO A0 (841 × 1189 mm)", width: 1189 / 25.4, height: 841 / 25.4)

    public static let all: [PaperSize] = [ansiA, ansiB, ansiC, ansiD, ansiE, archC, archD, archE, isoA4, isoA3, isoA2, isoA1, isoA0]
}

/// The text of a sheet's title block.
public struct SheetTitleBlock: Codable, Hashable, Sendable {
    public var project: String
    public var client: String
    public var company: String
    public var drawnBy: String
    public var checkedBy: String
    public var date: String
    public var revision: String

    public init(project: String = "", client: String = "", company: String = "", drawnBy: String = "", checkedBy: String = "", date: String = "", revision: String = "") {
        self.project = project; self.client = client; self.company = company
        self.drawnBy = drawnBy; self.checkedBy = checkedBy; self.date = date; self.revision = revision
    }
}

/// Plan scales: drawing units per inch of paper. Foot drawings read
/// 1" = 40'; metre drawings 1:500 (500 × 0.0254 m to the inch).
public enum SheetScale {
    static let imperial: [Double] = [10, 20, 30, 40, 50, 60, 100, 200, 300, 400, 500]
    static let metricRatios: [Double] = [50, 100, 200, 250, 500, 1000, 2000, 2500, 5000]

    public static func standard(for unit: LinearUnit) -> [Double] {
        unit.isMetric ? metricRatios.map { $0 * 0.0254 } : imperial
    }

    public static func label(_ unitsPerInch: Double, unit: LinearUnit) -> String {
        if unit.isMetric { return "1:" + trimmed(unitsPerInch / 0.0254) }
        return "1\" = " + trimmed(unitsPerInch) + "'"
    }

    /// The scale number a user types: 40 for 1" = 40', 500 for 1:500.
    public static func number(_ unitsPerInch: Double, unit: LinearUnit) -> Double { unit.isMetric ? unitsPerInch / 0.0254 : unitsPerInch }
    public static func unitsPerInch(number: Double, unit: LinearUnit) -> Double { unit.isMetric ? number * 0.0254 : number }

    public static func trimmed(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// The largest-scale standard value at which a model area fits a frame (inches).
    public static func fitting(width: Double, height: Double, frameWidth: Double, frameHeight: Double, unit: LinearUnit) -> Double {
        let needed = max(width / max(frameWidth, 1e-9), height / max(frameHeight, 1e-9))
        let list = standard(for: unit)
        if let s = list.first(where: { $0 >= needed - 1e-9 }) { return s }
        // Beyond the list: round up to two significant figures.
        let n = number(needed, unit: unit)
        let mag = pow(10, floor(log10(max(n, 1e-9))) - 1)
        return unitsPerInch(number: ceil(n / mag) * mag, unit: unit)
    }

    /// A graphic scale bar: the model length of one division (a round number
    /// about an inch long on paper).
    public static func barDivision(_ unitsPerInch: Double, unit: LinearUnit) -> Double {
        // Metre drawings are labelled in metres; aim for a division about an inch long.
        let target = unitsPerInch
        let mag = pow(10, floor(log10(max(target, 1e-9))))
        for m in [5.0, 4.0, 2.5, 2.0, 1.0] where m * mag <= target * 1.001 { return m * mag }
        return mag
    }
}

/// A plan sheet: a page with a border and title block, and one viewport that
/// shows the model at a plan scale, centred on a point and optionally
/// turned (Civil 3D's layouts and Plan Production view frames).
public struct PlanSheet: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Sheet number, such as C-101.
    public var number: String
    public var title: String
    public var paper: PaperSize
    public var portrait: Bool
    /// Border inset from the paper edge, inches.
    public var margin: Double
    /// Model point at the centre of the viewport.
    public var center: Point2D
    /// Drawing units per inch of paper.
    public var unitsPerInch: Double
    /// How far the model is turned on the paper, radians counter-clockwise
    /// (0 = north up).
    public var twist: Double
    public var titleBlock: SheetTitleBlock
    public var showNorthArrow: Bool
    public var showScaleBar: Bool
    /// Plot the background map (when the drawing has one) under the plan.
    public var showMap: Bool

    public init(id: UUID = UUID(), number: String = "C-101", title: String = "Plan", paper: PaperSize = .ansiD, portrait: Bool = false, margin: Double = 0.5,
                center: Point2D = .zero, unitsPerInch: Double = 40, twist: Double = 0, titleBlock: SheetTitleBlock = SheetTitleBlock(),
                showNorthArrow: Bool = true, showScaleBar: Bool = true, showMap: Bool = true) {
        self.id = id; self.number = number; self.title = title; self.paper = paper; self.portrait = portrait; self.margin = margin
        self.center = center; self.unitsPerInch = unitsPerInch; self.twist = twist; self.titleBlock = titleBlock
        self.showNorthArrow = showNorthArrow; self.showScaleBar = showScaleBar; self.showMap = showMap
    }

    /// Page size in inches for the orientation.
    public var pageWidth: Double { portrait ? paper.height : paper.width }
    public var pageHeight: Double { portrait ? paper.width : paper.height }

    /// Height of the title block strip along the bottom, inches.
    public var titleBlockHeight: Double { max(0.9, min(1.6, pageHeight * 0.075)) }

    /// The viewport on the page: inside the border, above the title block (inches, origin lower left).
    public var viewportFrame: (x: Double, y: Double, width: Double, height: Double) {
        let w = max(pageWidth - 2 * margin, 0.1)
        let h = max(pageHeight - 2 * margin - titleBlockHeight, 0.1)
        return (margin, margin + titleBlockHeight, w, h)
    }

    /// Model size the viewport covers (along the page's width and height).
    public var modelWidth: Double { viewportFrame.width * unitsPerInch }
    public var modelHeight: Double { viewportFrame.height * unitsPerInch }

    /// The viewport's corners in model space: lower left, lower right, upper right, upper left of the page.
    public var modelCorners: [Point2D] {
        let hw = modelWidth / 2, hh = modelHeight / 2
        let c = cos(-twist), s = sin(-twist)
        return [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { dx, dy in
            Point2D(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
        }
    }

    public var modelBounds: Bounds2D { Bounds2D(points: modelCorners) ?? Bounds2D(minX: center.x, minY: center.y, maxX: center.x, maxY: center.y) }

    /// Where a model point lands on the page (inches, origin lower left).
    public func pagePoint(of p: Point2D) -> (x: Double, y: Double) {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(twist), s = sin(twist)
        let f = viewportFrame
        return (f.x + f.width / 2 + (dx * c - dy * s) / unitsPerInch, f.y + f.height / 2 + (dx * s + dy * c) / unitsPerInch)
    }

    /// Whether a model point is inside the viewport.
    public func shows(_ p: Point2D) -> Bool {
        let q = pagePoint(of: p), f = viewportFrame
        return q.x >= f.x - 1e-9 && q.x <= f.x + f.width + 1e-9 && q.y >= f.y - 1e-9 && q.y <= f.y + f.height + 1e-9
    }

    /// Centres the viewport on a model area at the largest standard scale that shows all of it.
    public mutating func fit(_ b: Bounds2D, unit: LinearUnit) {
        center = b.center
        twist = 0
        let f = viewportFrame
        unitsPerInch = SheetScale.fitting(width: b.width, height: b.height, frameWidth: f.width, frameHeight: f.height, unit: unit)
    }
}

/// Sheets that follow an alignment (Civil 3D's Create View Frames): each
/// sheet shows one stretch of the alignment running left to right across the
/// page, with the next sheet overlapping it.
public enum PlanSheetSeries {
    public static func along(_ g: AlignmentGeometry, template: PlanSheet, overlap: Double = 0.1, numberPrefix: String = "C-", firstNumber: Int = 101, titlePrefix: String = "Plan", unit: LinearUnit) -> [PlanSheet] {
        let total = g.endStation - g.startingStation
        guard total > 1e-9 else { return [] }
        let step = template.modelWidth * (1 - max(0, min(0.5, overlap)))
        guard step > 1e-9 else { return [] }
        let count = max(1, Int(ceil(total / step - 1e-9)))
        let fmt = StationFormatter(unit: unit)
        var out: [PlanSheet] = []
        for k in 0..<count {
            let s0 = g.startingStation + Double(k) * step
            let s1 = min(g.endStation, s0 + step)
            guard let a = g.point(at: s0), let b = g.point(at: s1) else { continue }
            var sheet = template
            sheet.id = UUID()
            sheet.center = Point2D(x: (a.point.x + b.point.x) / 2, y: (a.point.y + b.point.y) / 2)
            let chord = b.point - a.point
            let dir = chord.length > 1e-9 ? chord : a.direction
            sheet.twist = -atan2(dir.dy, dir.dx)
            sheet.number = "\(numberPrefix)\(firstNumber + k)"
            sheet.title = "\(titlePrefix) \(fmt.string(for: s0)) to \(fmt.string(for: s1))"
            out.append(sheet)
        }
        return out
    }
}

extension Project {
    public func sheet(id: UUID?) -> PlanSheet? { guard let id else { return nil }; return sheets.first { $0.id == id } }

    /// The next sheet number after the highest "prefix-nnn" in use (C-101 on an empty set).
    public func nextSheetNumber(prefix: String = "C-") -> String {
        let used = sheets.compactMap { s -> Int? in s.number.hasPrefix(prefix) ? Int(s.number.dropFirst(prefix.count)) : nil }
        return "\(prefix)\((used.max() ?? 100) + 1)"
    }
}
