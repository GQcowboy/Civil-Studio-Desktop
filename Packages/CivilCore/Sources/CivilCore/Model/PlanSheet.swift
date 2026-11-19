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

/// A rectangle on the page in inches, origin at the lower left.
public struct SheetRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func contains(x px: Double, y py: Double) -> Bool { px >= x - 1e-9 && px <= maxX + 1e-9 && py >= y - 1e-9 && py <= maxY + 1e-9 }

    public func intersects(_ o: SheetRect) -> Bool { x < o.maxX - 1e-9 && o.x < maxX - 1e-9 && y < o.maxY - 1e-9 && o.y < maxY - 1e-9 }

    /// A grid of cells inside the rectangle, row by row from the top left, with a gap between cells.
    public func grid(columns: Int, rows: Int, gap: Double) -> [SheetRect] {
        guard columns > 0, rows > 0 else { return [] }
        let w = (width - gap * Double(columns - 1)) / Double(columns), h = (height - gap * Double(rows - 1)) / Double(rows)
        var out: [SheetRect] = []
        for r in 0..<rows { for c in 0..<columns { out.append(SheetRect(x: x + Double(c) * (w + gap), y: maxY - h - Double(r) * (h + gap), width: w, height: h)) } }
        return out
    }
}

/// One view on a sheet: a rectangle of the page that shows the model in plan
/// The camera of a 3D view taken from a window dragged in the 3D view on
/// screen: where the eye was, the point it looks at through the middle of the
/// window, and the angle and shape of the window. Model coordinates, so the
/// view holds when the drawing grows.
public struct SheetCamera: Codable, Hashable, Sendable {
    public var eye: Point3D
    public var target: Point3D
    /// The vertical angle the window spans, degrees.
    public var fieldOfView: Double
    /// The window's width ÷ height.
    public var aspect: Double
    /// A parallel (orthographic) view: the height of the window in the scene's own units, the eye a point
    /// of the plane it is seen from. Nothing for a perspective view, where `fieldOfView` says how wide.
    public var parallelHeight: Double?

    public init(eye: Point3D, target: Point3D, fieldOfView: Double, aspect: Double, parallelHeight: Double? = nil) {
        self.eye = eye; self.target = target; self.fieldOfView = fieldOfView; self.aspect = aspect; self.parallelHeight = parallelHeight
    }

    /// The height a parallel view shows in a frame of another shape so that all of the window is in it:
    /// unchanged in a frame at least as wide, more in a narrower one.
    public func parallelHeight(fittingAspect frameAspect: Double) -> Double? {
        guard let h = parallelHeight else { return nil }
        guard frameAspect > 1e-9, aspect > 1e-9, frameAspect < aspect else { return h }
        return h * aspect / frameAspect
    }

    /// The vertical field of view (degrees) at which a frame of another shape
    /// shows all of the window: unchanged in a frame at least as wide, opened
    /// up in a narrower one so the sides are not cut off.
    public func fieldOfView(fittingAspect frameAspect: Double) -> Double {
        guard frameAspect > 1e-9, aspect > 1e-9, frameAspect < aspect else { return fieldOfView }
        let half = atan(tan(fieldOfView * .pi / 360) * aspect / frameAspect)
        return min(half * 360 / .pi, 170)
    }
}

/// (at a scale, optionally turned), a profile, a cross-section, the 3D model,
/// an imported image, notes, the sheet index, or nothing yet (a detail box to
/// fill in). A view can carry a label under it with its title, scale and a
/// detail number.
public struct SheetView: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case plan = "Plan", profile = "Profile", quickProfile = "Quick Profile", section = "Section", model3D = "3D View"
        case image = "Image", notes = "Notes", sheetIndex = "Sheet Index", blank = "Blank"
    }

    public var id: UUID
    public var kind: Kind
    /// Where the view sits on the page (inches, origin lower left), label included.
    public var frame: SheetRect
    public var title: String
    public var showLabel: Bool
    public var showBorder: Bool
    /// A detail number shown in a bubble beside the title ("" = none).
    public var detailNumber: String

    // Plan: the model point at the centre, drawing units per inch of paper,
    // and how far the model is turned on the page (radians counter-clockwise).
    public var center: Point2D
    public var unitsPerInch: Double
    public var twist: Double
    public var showNorthArrow: Bool
    public var showScaleBar: Bool
    public var showMap: Bool
    public var showMatchLines: Bool

    // Alignment-based views: the alignment, and the stretch of it the view
    // covers (a plan's stretch gives its match lines; a profile's its range).
    // A quick profile uses the stretch too, as distances along its line.
    public var alignmentID: UUID?
    public var stationStart: Double?
    public var stationEnd: Double?
    /// Profile and section views: vertical scale = horizontal ÷ this.
    public var verticalExaggeration: Double

    // Section: the station and how far it reaches each side.
    public var station: Double
    public var leftSwath: Double
    public var rightSwath: Double

    // Quick profile: the line it is cut along (model points) and the
    // thickness of the slab of point cloud points taken either side of it.
    public var path: [Point2D]
    public var slabThickness: Double

    // 3D view: the camera's turn about the vertical and its height above the horizon (radians), with
    // the whole model framed; or, when a window of the 3D view was picked, that window's camera.
    public var yaw: Double
    public var pitch: Double
    public var camera: SheetCamera?
    /// The whole model drawn as a parallel (orthographic) view instead of in perspective.
    public var parallel = false

    // Image, notes.
    public var imageID: UUID?
    public var text: String
    /// Notes text height in points.
    public var textSize: Double

    public init(id: UUID = UUID(), kind: Kind, frame: SheetRect, title: String? = nil, showLabel: Bool = true, showBorder: Bool = true, detailNumber: String = "",
                center: Point2D = .zero, unitsPerInch: Double = 40, twist: Double = 0, showNorthArrow: Bool = true, showScaleBar: Bool = true, showMap: Bool = true, showMatchLines: Bool = true,
                alignmentID: UUID? = nil, stationStart: Double? = nil, stationEnd: Double? = nil, verticalExaggeration: Double = 10,
                station: Double = 0, leftSwath: Double = 50, rightSwath: Double = 50, path: [Point2D] = [], slabThickness: Double = 1, yaw: Double = .pi / 4, pitch: Double = 0.55,
                camera: SheetCamera? = nil, imageID: UUID? = nil, text: String = "", textSize: Double = 10) {
        self.id = id; self.kind = kind; self.frame = frame
        self.title = title ?? SheetView.defaultTitle(kind)
        self.showLabel = showLabel; self.showBorder = showBorder; self.detailNumber = detailNumber
        self.center = center; self.unitsPerInch = unitsPerInch; self.twist = twist
        self.showNorthArrow = showNorthArrow; self.showScaleBar = showScaleBar; self.showMap = showMap; self.showMatchLines = showMatchLines
        self.alignmentID = alignmentID; self.stationStart = stationStart; self.stationEnd = stationEnd; self.verticalExaggeration = verticalExaggeration
        self.station = station; self.leftSwath = leftSwath; self.rightSwath = rightSwath; self.path = path; self.slabThickness = slabThickness; self.yaw = yaw; self.pitch = pitch; self.camera = camera
        self.imageID = imageID; self.text = text; self.textSize = textSize
    }

    public static func defaultTitle(_ kind: Kind) -> String {
        switch kind {
        case .plan: return "PLAN"
        case .profile: return "PROFILE"
        case .quickProfile: return "QUICK PROFILE"
        case .section: return "SECTION"
        case .model3D: return "3D VIEW"
        case .image: return "DETAIL"
        case .notes: return "NOTES"
        case .sheetIndex: return "SHEET INDEX"
        case .blank: return "DETAIL"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .plan
        self.init(kind: kind, frame: try c.decodeIfPresent(SheetRect.self, forKey: .frame) ?? SheetRect(x: 0.5, y: 2, width: 10, height: 6))
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? title
        showLabel = try c.decodeIfPresent(Bool.self, forKey: .showLabel) ?? showLabel
        showBorder = try c.decodeIfPresent(Bool.self, forKey: .showBorder) ?? showBorder
        detailNumber = try c.decodeIfPresent(String.self, forKey: .detailNumber) ?? ""
        center = try c.decodeIfPresent(Point2D.self, forKey: .center) ?? center
        unitsPerInch = try c.decodeIfPresent(Double.self, forKey: .unitsPerInch) ?? unitsPerInch
        twist = try c.decodeIfPresent(Double.self, forKey: .twist) ?? 0
        showNorthArrow = try c.decodeIfPresent(Bool.self, forKey: .showNorthArrow) ?? true
        showScaleBar = try c.decodeIfPresent(Bool.self, forKey: .showScaleBar) ?? true
        showMap = try c.decodeIfPresent(Bool.self, forKey: .showMap) ?? true
        showMatchLines = try c.decodeIfPresent(Bool.self, forKey: .showMatchLines) ?? true
        alignmentID = try c.decodeIfPresent(UUID.self, forKey: .alignmentID)
        stationStart = try c.decodeIfPresent(Double.self, forKey: .stationStart)
        stationEnd = try c.decodeIfPresent(Double.self, forKey: .stationEnd)
        verticalExaggeration = try c.decodeIfPresent(Double.self, forKey: .verticalExaggeration) ?? 10
        station = try c.decodeIfPresent(Double.self, forKey: .station) ?? 0
        leftSwath = try c.decodeIfPresent(Double.self, forKey: .leftSwath) ?? 50
        rightSwath = try c.decodeIfPresent(Double.self, forKey: .rightSwath) ?? 50
        path = try c.decodeIfPresent([Point2D].self, forKey: .path) ?? []
        slabThickness = try c.decodeIfPresent(Double.self, forKey: .slabThickness) ?? 1
        yaw = try c.decodeIfPresent(Double.self, forKey: .yaw) ?? .pi / 4
        pitch = try c.decodeIfPresent(Double.self, forKey: .pitch) ?? 0.55
        camera = try c.decodeIfPresent(SheetCamera.self, forKey: .camera)
        parallel = try c.decodeIfPresent(Bool.self, forKey: .parallel) ?? false
        imageID = try c.decodeIfPresent(UUID.self, forKey: .imageID)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        textSize = try c.decodeIfPresent(Double.self, forKey: .textSize) ?? 10
    }

    /// Cuts the view's box down so its content area (the part above the label) is at most this size,
    /// keeping its top-left corner where it is. Never grows the box.
    public mutating func shrinkContent(toWidth w: Double, height h: Double) {
        let top = frame.maxY
        let width = min(frame.width, max(w, 0.25))
        // The label takes up to 0.34" (a quarter of a short box) under the content.
        let content = max(h, 0.25)
        let height = min(frame.height, showLabel ? (content >= 1.02 ? content + 0.34 : content / 0.75) : content)
        frame = SheetRect(x: frame.x, y: top - height, width: width, height: height)
    }

    /// The stretch of a line of a given length that a quick profile view shows: all of it, or the part
    /// between `stationStart` and `stationEnd` (distances along the line).
    public func stretch(ofLength length: Double) -> ClosedRange<Double> {
        let a = max(0, min(length, stationStart ?? 0)), b = max(0, min(length, stationEnd ?? length))
        return b - a > 1e-9 ? a...b : 0...max(length, 0)
    }

    /// Height of the label strip under the view, inches.
    public var labelHeight: Double { showLabel ? min(0.34, frame.height * 0.25) : 0 }

    /// The part of the frame the content is drawn in (above the label).
    public var contentFrame: SheetRect { SheetRect(x: frame.x, y: frame.y + labelHeight, width: frame.width, height: max(frame.height - labelHeight, 0.05)) }

    /// Model size a plan view covers (along the page's width and height).
    public var modelWidth: Double { contentFrame.width * unitsPerInch }
    public var modelHeight: Double { contentFrame.height * unitsPerInch }

    /// A plan view's corners in model space: lower left, lower right, upper right, upper left of the page.
    public var modelCorners: [Point2D] {
        let hw = modelWidth / 2, hh = modelHeight / 2
        let c = cos(-twist), s = sin(-twist)
        return [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { dx, dy in
            Point2D(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
        }
    }

    public var modelBounds: Bounds2D { Bounds2D(points: modelCorners) ?? Bounds2D(minX: center.x, minY: center.y, maxX: center.x, maxY: center.y) }

    /// Where a model point lands on the page in a plan view (inches, origin lower left).
    public func pagePoint(of p: Point2D) -> (x: Double, y: Double) {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(twist), s = sin(twist)
        let f = contentFrame
        return (f.midX + (dx * c - dy * s) / unitsPerInch, f.midY + (dx * s + dy * c) / unitsPerInch)
    }

    /// Whether a plan view shows a model point.
    public func shows(_ p: Point2D) -> Bool {
        let q = pagePoint(of: p)
        return contentFrame.contains(x: q.x, y: q.y)
    }

    /// Centres a plan view on a model area at the largest standard scale that shows all of it.
    public mutating func fit(_ b: Bounds2D, unit: LinearUnit) {
        center = b.center
        twist = 0
        let f = contentFrame
        unitsPerInch = SheetScale.fitting(width: b.width, height: b.height, frameWidth: f.width, frameHeight: f.height, unit: unit)
    }

    /// The scale as the label shows it: a plan, profile or section scale, else "NTS".
    public func scaleLabel(unit: LinearUnit) -> String {
        switch kind {
        case .plan: return SheetScale.label(unitsPerInch, unit: unit)
        case .profile, .quickProfile, .section:
            let h = SheetScale.label(unitsPerInch, unit: unit)
            let v = SheetScale.label(unitsPerInch / max(verticalExaggeration, 1e-9), unit: unit)
            return verticalExaggeration == 1 ? h : "H: \(h)  V: \(v)"
        case .model3D, .image, .blank: return "NTS"
        case .notes, .sheetIndex: return ""
        }
    }
}

/// A plan sheet: a page with a border and a title block, and any number of
/// views (Civil 3D's layouts with viewports, and Plan Production's sheets).
public struct PlanSheet: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Sheet number, such as C-101.
    public var number: String
    public var title: String
    public var paper: PaperSize
    public var portrait: Bool
    /// Border inset from the paper edge, inches.
    public var margin: Double
    public var titleBlock: SheetTitleBlock
    /// The title block layout; nil = the standard strip.
    public var titleBlockTemplateID: UUID?
    public var views: [SheetView]

    public init(id: UUID = UUID(), number: String = "C-101", title: String = "Plan", paper: PaperSize = .ansiD, portrait: Bool = false, margin: Double = 0.5,
                titleBlock: SheetTitleBlock = SheetTitleBlock(), titleBlockTemplateID: UUID? = nil, views: [SheetView]) {
        self.id = id; self.number = number; self.title = title; self.paper = paper; self.portrait = portrait; self.margin = margin
        self.titleBlock = titleBlock; self.titleBlockTemplateID = titleBlockTemplateID; self.views = views
    }

    /// A sheet with one plan view filling the page above the standard title block.
    public init(id: UUID = UUID(), number: String = "C-101", title: String = "Plan", paper: PaperSize = .ansiD, portrait: Bool = false, margin: Double = 0.5,
                center: Point2D = .zero, unitsPerInch: Double = 40, twist: Double = 0, titleBlock: SheetTitleBlock = SheetTitleBlock()) {
        self.init(id: id, number: number, title: title, paper: paper, portrait: portrait, margin: margin, titleBlock: titleBlock, views: [])
        views = [SheetView(kind: .plan, frame: contentFrame(.standard), showLabel: false, showBorder: true, center: center, unitsPerInch: unitsPerInch, twist: twist)]
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, title, paper, portrait, margin, titleBlock, titleBlockTemplateID, views
        // Sheets saved before views existed: one plan viewport described on the sheet itself.
        case center, unitsPerInch, twist, showNorthArrow, showScaleBar, showMap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        number = try c.decodeIfPresent(String.self, forKey: .number) ?? "C-101"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Plan"
        paper = try c.decodeIfPresent(PaperSize.self, forKey: .paper) ?? .ansiD
        portrait = try c.decodeIfPresent(Bool.self, forKey: .portrait) ?? false
        margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? 0.5
        titleBlock = try c.decodeIfPresent(SheetTitleBlock.self, forKey: .titleBlock) ?? SheetTitleBlock()
        titleBlockTemplateID = try c.decodeIfPresent(UUID.self, forKey: .titleBlockTemplateID)
        if let v = try c.decodeIfPresent([SheetView].self, forKey: .views) {
            views = v
        } else {
            views = []
            var plan = SheetView(kind: .plan, frame: contentFrame(.standard), showLabel: false)
            plan.center = try c.decodeIfPresent(Point2D.self, forKey: .center) ?? .zero
            plan.unitsPerInch = try c.decodeIfPresent(Double.self, forKey: .unitsPerInch) ?? 40
            plan.twist = try c.decodeIfPresent(Double.self, forKey: .twist) ?? 0
            plan.showNorthArrow = try c.decodeIfPresent(Bool.self, forKey: .showNorthArrow) ?? true
            plan.showScaleBar = try c.decodeIfPresent(Bool.self, forKey: .showScaleBar) ?? true
            plan.showMap = try c.decodeIfPresent(Bool.self, forKey: .showMap) ?? true
            views = [plan]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(number, forKey: .number); try c.encode(title, forKey: .title)
        try c.encode(paper, forKey: .paper); try c.encode(portrait, forKey: .portrait); try c.encode(margin, forKey: .margin)
        try c.encode(titleBlock, forKey: .titleBlock); try c.encodeIfPresent(titleBlockTemplateID, forKey: .titleBlockTemplateID)
        try c.encode(views, forKey: .views)
    }

    /// Page size in inches for the orientation.
    public var pageWidth: Double { portrait ? paper.height : paper.width }
    public var pageHeight: Double { portrait ? paper.width : paper.height }

    /// The area inside the border.
    public var borderFrame: SheetRect { SheetRect(x: margin, y: margin, width: max(pageWidth - 2 * margin, 0.1), height: max(pageHeight - 2 * margin, 0.1)) }

    /// Where a title block sits: a strip along the bottom of the border, or a column down its right side.
    public func titleBlockFrame(_ t: TitleBlockTemplate) -> SheetRect {
        let b = borderFrame
        switch t.edge {
        case .bottom: let h = min(t.size, b.height * 0.5); return SheetRect(x: b.x, y: b.y, width: b.width, height: h)
        case .right: let w = min(t.size, b.width * 0.5); return SheetRect(x: b.maxX - w, y: b.y, width: w, height: b.height)
        }
    }

    /// The area left for views once the title block is in place.
    public func contentFrame(_ t: TitleBlockTemplate) -> SheetRect {
        let b = borderFrame, tb = titleBlockFrame(t)
        switch t.edge {
        case .bottom: return SheetRect(x: b.x, y: tb.maxY, width: b.width, height: max(b.height - tb.height, 0.1))
        case .right: return SheetRect(x: b.x, y: b.y, width: max(b.width - tb.width, 0.1), height: b.height)
        }
    }

    /// The first plan view, if any.
    public var plan: SheetView? { views.first { $0.kind == .plan } }

    /// The view's index.
    public func viewIndex(_ id: UUID?) -> Int? { views.firstIndex { $0.id == id } }

    /// What the title block's Scale field shows: the one plan scale, AS NOTED when views differ, NTS when nothing is to scale.
    public func scaleText(unit: LinearUnit) -> String {
        let scaled = views.filter { $0.kind == .plan || $0.kind == .profile || $0.kind == .quickProfile || $0.kind == .section }
        let labels = Set(scaled.map { $0.scaleLabel(unit: unit) })
        if labels.isEmpty { return "NTS" }
        return labels.count == 1 ? labels.first! : "AS NOTED"
    }

    /// Lays views out in the content area from a layout template (replacing the sheet's views).
    public mutating func apply(_ layout: SheetLayout, titleBlock t: TitleBlockTemplate) {
        views = layout.views(in: contentFrame(t))
    }

    /// Moves and scales the views when the page or title block changes, so they keep their places in the content area.
    public mutating func refit(from old: SheetRect, to new: SheetRect) {
        guard old.width > 1e-9, old.height > 1e-9, old != new else { return }
        let sx = new.width / old.width, sy = new.height / old.height
        for i in views.indices {
            let f = views[i].frame
            views[i].frame = SheetRect(x: new.x + (f.x - old.x) * sx, y: new.y + (f.y - old.y) * sy, width: f.width * sx, height: f.height * sy)
        }
    }
}

/// Where a view added to a sheet goes when no empty box is waiting for it.
public enum SheetDock: Sendable { case bottom, right, inset }

extension PlanSheet {
    /// The largest empty rectangle of an area of the page: one that keeps `gap` clear of every view and is at
    /// least `minWidth` by `minHeight`. nil when the views leave no such room.
    public func largestEmptyRect(in content: SheetRect, gap: Double = 0.25, minWidth: Double = 3, minHeight: Double = 2) -> SheetRect? {
        let inside = views.filter { $0.frame.intersects(content) }
        func edges(_ lo: Double, _ hi: Double, _ spans: [(Double, Double)]) -> [Double] {
            var out: [Double] = [lo, hi]
            for (a, b) in spans { for e in [a - gap, b + gap] where e > lo + 1e-9 && e < hi - 1e-9 { out.append(e) } }
            return Array(Set(out.map { ($0 * 1e6).rounded() / 1e6 })).sorted()
        }
        let xs = edges(content.x, content.maxX, inside.map { ($0.frame.x, $0.frame.maxX) })
        let ys = edges(content.y, content.maxY, inside.map { ($0.frame.y, $0.frame.maxY) })
        // Views grown by the gap (less a hair, so a rectangle exactly a gap away counts as clear).
        let blocked = inside.map { SheetRect(x: $0.frame.x - gap + 1e-6, y: $0.frame.y - gap + 1e-6, width: $0.frame.width + 2 * gap - 2e-6, height: $0.frame.height + 2 * gap - 2e-6) }
        var best: SheetRect?
        for i in xs.indices { for j in xs.indices where j > i && xs[j] - xs[i] >= minWidth {
            for m in ys.indices { for n in ys.indices where n > m && ys[n] - ys[m] >= minHeight {
                let r = SheetRect(x: xs[i], y: ys[m], width: xs[j] - xs[i], height: ys[n] - ys[m])
                if let b = best, b.width * b.height >= r.width * r.height { continue }
                if blocked.contains(where: { $0.intersects(r) }) { continue }
                best = r
            } }
        } }
        return best
    }

    /// Adds a view where it makes sense. An empty detail box takes it over,
    /// keeping its place, label and detail number. Otherwise the views
    /// goes into a sizeable empty area of the page if there is one; failing
    /// that the views already on the sheet are squeezed to make room along
    /// the bottom or the right of the content area, or the view is set into
    /// the upper-right corner. On an empty sheet it fills the content area. Returns the id of
    /// the view as placed.
    @discardableResult
    public mutating func place(_ view: SheetView, _ dock: SheetDock, in content: SheetRect, fraction: Double = 0.38, gap: Double = 0.25, fillBlank: Bool = true) -> UUID {
        var v = view
        if fillBlank, let i = views.firstIndex(where: { $0.kind == .blank }) {
            v.frame = views[i].frame
            v.detailNumber = views[i].detailNumber
            v.showLabel = views[i].showLabel; v.showBorder = views[i].showBorder
            if !views[i].title.isEmpty, views[i].title != SheetView.defaultTitle(.blank) { v.title = views[i].title }
            views[i] = v
            return v.id
        }
        guard !views.isEmpty else { v.frame = content; views.append(v); return v.id }
        // Room that is already there is used before anything is squeezed: a sizeable empty area of the page.
        if var free = largestEmptyRect(in: content, gap: gap), free.width * free.height >= content.width * content.height * 0.05 {
            // A profile or section does not need a tall box: it takes the top of the room and leaves the rest.
            let band = content.height * 0.38
            if [.profile, .quickProfile, .section].contains(v.kind), free.height > band + gap + 2 {
                free = SheetRect(x: free.x, y: free.maxY - band, width: free.width, height: band)
            }
            v.frame = free; views.append(v); return v.id
        }
        let f = max(0.1, min(0.8, fraction))
        switch dock {
        case .bottom:
            let h = (content.height - gap) * f
            refit(from: content, to: SheetRect(x: content.x, y: content.y + h + gap, width: content.width, height: content.height - h - gap))
            v.frame = SheetRect(x: content.x, y: content.y, width: content.width, height: h)
        case .right:
            let w = (content.width - gap) * f
            refit(from: content, to: SheetRect(x: content.x, y: content.y, width: content.width - w - gap, height: content.height))
            v.frame = SheetRect(x: content.maxX - w, y: content.y, width: w, height: content.height)
        case .inset:
            let w = content.width * 0.3, h = content.height * 0.3
            v.frame = SheetRect(x: content.maxX - w - gap, y: content.maxY - h - gap, width: w, height: h)
        }
        views.append(v)
        return v.id
    }
}

/// Built-in arrangements of views: what a new sheet starts from.
public enum SheetLayout: String, CaseIterable, Sendable, Identifiable {
    case plan = "Plan"
    case planProfile = "Plan and Profile"
    case plan3D = "Plan with 3D View"
    case sections = "Cross Sections (3 × 2)"
    case details4 = "Detail Sheet (2 × 2)"
    case details6 = "Detail Sheet (3 × 2)"
    case details12 = "Detail Sheet (4 × 3)"
    case notesDetails = "Notes and Details"
    case cover = "Cover Sheet"

    public var id: String { rawValue }

    /// A sheet title that suits the layout.
    public var sheetTitle: String {
        switch self {
        case .plan: return "Plan"
        case .planProfile: return "Plan and Profile"
        case .plan3D: return "Plan and 3D View"
        case .sections: return "Cross Sections"
        case .details4, .details6, .details12: return "Details"
        case .notesDetails: return "Notes and Details"
        case .cover: return "Cover Sheet"
        }
    }

    public func views(in c: SheetRect) -> [SheetView] {
        let gap = 0.25
        func details(_ columns: Int, _ rows: Int, in r: SheetRect, from first: Int = 1) -> [SheetView] {
            r.grid(columns: columns, rows: rows, gap: gap).enumerated().map { i, f in
                SheetView(kind: .blank, frame: f, title: "DETAIL", detailNumber: "\(first + i)")
            }
        }
        switch self {
        case .plan:
            return [SheetView(kind: .plan, frame: c, showLabel: false)]
        case .planProfile:
            let ph = (c.height - gap) * 0.6
            return [SheetView(kind: .plan, frame: SheetRect(x: c.x, y: c.maxY - ph, width: c.width, height: ph)),
                    SheetView(kind: .profile, frame: SheetRect(x: c.x, y: c.y, width: c.width, height: c.height - gap - ph))]
        case .plan3D:
            let pw = (c.width - gap) * 0.62
            return [SheetView(kind: .plan, frame: SheetRect(x: c.x, y: c.y, width: pw, height: c.height)),
                    SheetView(kind: .model3D, frame: SheetRect(x: c.x + pw + gap, y: c.y, width: c.width - gap - pw, height: c.height), showNorthArrow: false)]
        case .sections:
            return c.grid(columns: 3, rows: 2, gap: gap).map { SheetView(kind: .section, frame: $0, verticalExaggeration: 2) }
        case .details4: return details(2, 2, in: c)
        case .details6: return details(3, 2, in: c)
        case .details12: return details(4, 3, in: c)
        case .notesDetails:
            let nw = (c.width - gap) * 0.3
            var out = [SheetView(kind: .notes, frame: SheetRect(x: c.x, y: c.y, width: nw, height: c.height), title: "GENERAL NOTES",
                                 text: "1. ALL WORK SHALL CONFORM TO THE PROJECT SPECIFICATIONS.\n2. VERIFY ALL DIMENSIONS AND UTILITIES IN THE FIELD BEFORE CONSTRUCTION.\n3. ")]
            out += details(2, 2, in: SheetRect(x: c.x + nw + gap, y: c.y, width: c.width - gap - nw, height: c.height))
            return out
        case .cover:
            let rw = (c.width - gap) * 0.3
            let th = (c.height - gap) * 0.28
            let lw = c.width - gap - rw
            return [SheetView(kind: .notes, frame: SheetRect(x: c.x, y: c.maxY - th, width: lw, height: th), title: "", showLabel: false, showBorder: false, text: "PROJECT TITLE\nCONSTRUCTION PLANS", textSize: 36),
                    SheetView(kind: .plan, frame: SheetRect(x: c.x, y: c.y, width: lw, height: c.height - gap - th), title: "SITE MAP"),
                    SheetView(kind: .sheetIndex, frame: SheetRect(x: c.x + lw + gap, y: c.y, width: rw, height: c.height))]
        }
    }
}

/// Sheets that follow an alignment (Civil 3D's Create View Frames and Create
/// Sheets): each sheet's plan view shows one stretch of the alignment running
/// left to right, overlapping the next, with match lines where the stretches
/// meet; a profile view on the template follows the same stretch.
public enum PlanSheetSeries {
    public static func along(_ g: AlignmentGeometry, alignmentID: UUID? = nil, template: PlanSheet, overlap: Double = 0.1, numberPrefix: String = "C-", firstNumber: Int = 101, titlePrefix: String = "Plan", unit: LinearUnit) -> [PlanSheet] {
        let total = g.endStation - g.startingStation
        guard total > 1e-9, let plan = template.plan else { return [] }
        let lap = max(0, min(0.5, overlap))
        let step = plan.modelWidth * (1 - lap)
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
            let chord = b.point - a.point
            let dir = chord.length > 1e-9 ? chord : a.direction
            for i in sheet.views.indices {
                sheet.views[i].id = UUID()
                switch sheet.views[i].kind {
                case .plan:
                    sheet.views[i].center = Point2D(x: (a.point.x + b.point.x) / 2, y: (a.point.y + b.point.y) / 2)
                    sheet.views[i].twist = -atan2(dir.dy, dir.dx)
                    sheet.views[i].alignmentID = alignmentID
                    sheet.views[i].stationStart = s0; sheet.views[i].stationEnd = s1
                case .profile:
                    // The same stretch at the plan's scale, centred like the plan above it.
                    sheet.views[i].alignmentID = alignmentID
                    sheet.views[i].unitsPerInch = plan.unitsPerInch
                    sheet.views[i].stationStart = s0; sheet.views[i].stationEnd = s1
                default: break
                }
            }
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

    /// The sheet whose plan view continues an alignment where this view's stretch starts or ends (for its match line).
    public func matchNeighbor(of view: SheetView, atStart: Bool) -> PlanSheet? {
        guard let aid = view.alignmentID, let edge = atStart ? view.stationStart : view.stationEnd else { return nil }
        return sheets.first { s in
            s.views.contains { v in
                v.id != view.id && v.kind == .plan && v.alignmentID == aid && abs(((atStart ? v.stationEnd : v.stationStart) ?? .infinity) - edge) < 1e-6
            }
        }
    }
}
