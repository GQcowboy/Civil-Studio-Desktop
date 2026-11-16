import Foundation

// How COGO points are shown (Civil 3D's point styles and point label styles):
// a marker from a list of standard survey symbols or a design the user
// brought in, its size and colour, and a label built from the point's number,
// name, elevation, description and coordinates. Styles live in the drawing;
// a point takes its own style, else the style of a point group that has one
// and contains it (the group lowest in the list wins, so "_All Points" at the
// top is the broadest fallback), else the drawing's default.

// MARK: - Standard survey markers

/// A piece of a marker, in a box from -0.5 to 0.5 each way (y up).
public enum MarkerPrimitive: Hashable, Sendable {
    case line(Point2D, Point2D)
    /// An open run of segments.
    case polyline([Point2D])
    /// A closed shape, outlined or filled.
    case polygon([Point2D], filled: Bool)
    case circle(center: Point2D, radius: Double, filled: Bool)
}

/// One of the standard survey markers.
public struct SurveyMarker: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var primitives: [MarkerPrimitive]
}

public enum SurveyMarkerCatalog {
    public static let categories = ["Basic", "Control and boundary", "Utilities", "Vegetation", "Site"]

    public static func marker(id: String) -> SurveyMarker? { byID[id] }
    private static let byID: [String: SurveyMarker] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    private static func p(_ x: Double, _ y: Double) -> Point2D { Point2D(x: x, y: y) }
    private static func ring(_ r: Double, _ n: Int, start: Double = .pi / 2, center: Point2D = .zero) -> [Point2D] {
        (0..<n).map { i in let a = start + Double(i) * 2 * .pi / Double(n); return Point2D(x: center.x + r * cos(a), y: center.y + r * sin(a)) }
    }
    /// A pie slice of a circle as a polygon (angles in degrees, counter-clockwise from east).
    private static func sector(_ r: Double, _ a0: Double, _ a1: Double) -> [Point2D] {
        let n = max(Int(abs(a1 - a0) / 6), 2)
        return [.zero] + (0...n).map { i in let a = (a0 + (a1 - a0) * Double(i) / Double(n)) * .pi / 180; return Point2D(x: r * cos(a), y: r * sin(a)) }
    }
    /// A closed wavy outline: radius r with `lobes` bumps of depth d.
    private static func scalloped(_ r: Double, _ d: Double, lobes: Int) -> [Point2D] {
        (0..<96).map { i in let a = Double(i) * 2 * .pi / 96; let rr = r - d / 2 + d / 2 * abs(cos(Double(lobes) * a / 2)) * 2 - d / 2; return Point2D(x: rr * cos(a), y: rr * sin(a)) }
    }
    /// A star: points alternating between two radii.
    private static func star(_ outer: Double, _ inner: Double, points n: Int) -> [Point2D] {
        (0..<(2 * n)).map { i in let a = .pi / 2 + Double(i) * .pi / Double(n); let r = i % 2 == 0 ? outer : inner; return Point2D(x: r * cos(a), y: r * sin(a)) }
    }
    private static let cross: [MarkerPrimitive] = [.line(p(-0.5, 0), p(0.5, 0)), .line(p(0, -0.5), p(0, 0.5))]
    private static let saltire: [MarkerPrimitive] = [.line(p(-0.42, -0.42), p(0.42, 0.42)), .line(p(-0.42, 0.42), p(0.42, -0.42))]
    private static func circle(_ r: Double, filled: Bool = false) -> MarkerPrimitive { .circle(center: .zero, radius: r, filled: filled) }
    private static func square(_ h: Double, filled: Bool = false) -> MarkerPrimitive { .polygon([p(-h, -h), p(h, -h), p(h, h), p(-h, h)], filled: filled) }
    private static func m(_ id: String, _ name: String, _ category: String, _ prims: [MarkerPrimitive]) -> SurveyMarker { SurveyMarker(id: id, name: name, category: category, primitives: prims) }

    public static let all: [SurveyMarker] = [
        // Basic
        m("cross", "Cross", "Basic", cross),
        m("x", "X", "Basic", saltire),
        m("dot", "Dot", "Basic", [circle(0.2, filled: true)]),
        m("circle", "Circle", "Basic", [circle(0.5)]),
        m("circle-cross", "Circle with Cross", "Basic", [circle(0.34)] + cross),
        m("circle-x", "Circle with X", "Basic", [circle(0.5), .line(p(-0.354, -0.354), p(0.354, 0.354)), .line(p(-0.354, 0.354), p(0.354, -0.354))]),
        m("circle-dot", "Circle with Dot", "Basic", [circle(0.5), circle(0.1, filled: true)]),
        m("square", "Square", "Basic", [square(0.45)]),
        m("square-cross", "Square with Cross", "Basic", [square(0.36)] + cross),
        m("square-x", "Square with X", "Basic", [square(0.45), .line(p(-0.45, -0.45), p(0.45, 0.45)), .line(p(-0.45, 0.45), p(0.45, -0.45))]),
        m("diamond", "Diamond", "Basic", [.polygon([p(0, 0.5), p(0.4, 0), p(0, -0.5), p(-0.4, 0)], filled: false)]),
        m("triangle", "Triangle", "Basic", [.polygon(ring(0.5, 3), filled: false)]),
        m("hexagon", "Hexagon", "Basic", [.polygon(ring(0.5, 6, start: 0), filled: false)]),
        m("star", "Star", "Basic", [.polygon(star(0.5, 0.2, points: 5), filled: false)]),
        // Control and boundary
        m("control-point", "Control Point", "Control and boundary", [.polygon(ring(0.5, 3), filled: false), circle(0.08, filled: true)]),
        m("benchmark", "Benchmark", "Control and boundary", [circle(0.5), .polygon(sector(0.5, 0, 90), filled: true), .polygon(sector(0.5, 180, 270), filled: true)]),
        m("traverse", "Traverse Station", "Control and boundary", [circle(0.5), .polygon(ring(0.34, 3), filled: false), circle(0.06, filled: true)]),
        m("iron-pin-found", "Iron Pin Found", "Control and boundary", [circle(0.3, filled: true)]),
        m("iron-pin-set", "Iron Pin Set", "Control and boundary", [circle(0.32), circle(0.09, filled: true)]),
        m("rebar-cap", "Rebar and Cap", "Control and boundary", [circle(0.42), circle(0.22, filled: true)]),
        m("monument", "Concrete Monument", "Control and boundary", [square(0.42), square(0.2, filled: true)]),
        m("monument-found", "Monument Found", "Control and boundary", [square(0.36, filled: true)]),
        m("hub-tack", "Hub and Tack", "Control and boundary", [square(0.38), circle(0.08, filled: true)]),
        m("nail", "Nail", "Control and boundary", [circle(0.12, filled: true)] + cross),
        m("section-corner", "Section Corner", "Control and boundary", [circle(0.36), circle(0.5)] + cross),
        m("target", "Target", "Control and boundary", [circle(0.5), circle(0.25), .line(p(-0.5, 0), p(0.5, 0)), .line(p(0, -0.5), p(0, 0.5))]),
        // Utilities
        m("manhole", "Manhole", "Utilities", [circle(0.5), circle(0.3)]),
        m("storm-manhole", "Storm Manhole", "Utilities", [circle(0.5), .line(p(-0.433, 0.25), p(0.433, 0.25)), .line(p(-0.5, 0), p(0.5, 0)), .line(p(-0.433, -0.25), p(0.433, -0.25))]),
        m("catch-basin", "Catch Basin", "Utilities", [square(0.45), .line(p(-0.15, -0.45), p(-0.15, 0.45)), .line(p(0.15, -0.45), p(0.15, 0.45)), .line(p(-0.45, -0.15), p(0.45, -0.15)), .line(p(-0.45, 0.15), p(0.45, 0.15))]),
        m("curb-inlet", "Curb Inlet", "Utilities", [.polygon([p(-0.5, -0.28), p(0.5, -0.28), p(0.5, 0.28), p(-0.5, 0.28)], filled: false), .polygon([p(-0.5, -0.28), p(0.5, -0.28), p(0.5, 0), p(-0.5, 0)], filled: true)]),
        m("cleanout", "Cleanout", "Utilities", [circle(0.36), circle(0.12, filled: true)]),
        m("water-valve", "Water Valve", "Utilities", [.polygon([p(-0.5, 0.32), p(-0.5, -0.32), p(0, 0)], filled: false), .polygon([p(0.5, 0.32), p(0.5, -0.32), p(0, 0)], filled: false)]),
        m("gas-valve", "Gas Valve", "Utilities", [.polygon([p(-0.5, 0.32), p(-0.5, -0.32), p(0, 0)], filled: true), .polygon([p(0.5, 0.32), p(0.5, -0.32), p(0, 0)], filled: true)]),
        m("fire-hydrant", "Fire Hydrant", "Utilities", [circle(0.3), circle(0.12, filled: true), .line(p(-0.5, 0), p(-0.3, 0)), .line(p(0.3, 0), p(0.5, 0)), .line(p(0, 0.3), p(0, 0.5))]),
        m("water-meter", "Meter", "Utilities", [square(0.45), circle(0.3)]),
        m("utility-pole", "Utility Pole", "Utilities", [circle(0.26), .line(p(-0.5, 0), p(0.5, 0))]),
        m("light-pole", "Light Pole", "Utilities", [circle(0.2)] + (0..<8).map { i in let a = Double(i) * .pi / 4; return MarkerPrimitive.line(p(0.3 * cos(a), 0.3 * sin(a)), p(0.5 * cos(a), 0.5 * sin(a))) }),
        m("guy-anchor", "Guy Anchor", "Utilities", [.line(p(-0.5, 0), p(0.2, 0)), .polygon([p(0.2, 0.22), p(0.5, 0), p(0.2, -0.22)], filled: false)]),
        m("well", "Well", "Utilities", [circle(0.32), circle(0.08, filled: true), .line(p(0, 0.32), p(0, 0.5)), .line(p(0, -0.32), p(0, -0.5)), .line(p(0.32, 0), p(0.5, 0)), .line(p(-0.32, 0), p(-0.5, 0))]),
        // Vegetation
        m("tree-deciduous", "Deciduous Tree", "Vegetation", [.polygon(scalloped(0.5, 0.1, lobes: 9), filled: false), circle(0.07, filled: true)]),
        m("tree-conifer", "Conifer Tree", "Vegetation", [.polygon(star(0.5, 0.26, points: 10), filled: false), circle(0.07, filled: true)]),
        m("shrub", "Shrub", "Vegetation", [.polygon(scalloped(0.42, 0.14, lobes: 5), filled: false)]),
        m("stump", "Stump", "Vegetation", [circle(0.36), .line(p(-0.2, -0.2), p(0.2, 0.2)), .line(p(-0.2, 0.2), p(0.2, -0.2))]),
        // Site
        m("bore-hole", "Bore Hole", "Site", [circle(0.5), .polygon(sector(0.5, 90, 270), filled: true)]),
        m("test-pit", "Test Pit", "Site", [square(0.45), .polygon([p(-0.45, -0.45), p(0.45, -0.45), p(-0.45, 0.45)], filled: true)]),
        m("sign", "Sign", "Site", [.line(p(0, -0.5), p(0, 0.08)), .polygon([p(-0.32, 0.08), p(0.32, 0.08), p(0.32, 0.5), p(-0.32, 0.5)], filled: false)]),
        m("flag", "Flag", "Site", [.line(p(-0.25, -0.5), p(-0.25, 0.5)), .polygon([p(-0.25, 0.5), p(0.4, 0.3), p(-0.25, 0.1)], filled: true)]),
        m("mailbox", "Mailbox", "Site", [.polygon([p(-0.4, -0.25), p(0.4, -0.25), p(0.4, 0.25), p(-0.4, 0.25)], filled: false), .line(p(-0.4, 0.25), p(0, -0.02)), .line(p(0.4, 0.25), p(0, -0.02))]),
    ]
}

// MARK: - Styles

/// A design the user brought in to use as a marker (PNG, JPEG, PDF, SVG…), kept in the drawing.
public struct PointSymbolImage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var data: Data

    public init(id: UUID = UUID(), name: String, data: Data) {
        self.id = id; self.name = name; self.data = data
    }
}

/// How a size is measured: a constant size on screen and on paper, or a real size in the drawing.
public enum PointSizeMode: String, Codable, CaseIterable, Sendable {
    /// Points on screen (1/72 inch on a plotted sheet), whatever the zoom.
    case screen = "Screen size"
    /// Drawing units: the marker or text is a real size and scales with the view.
    case model = "Drawing units"
}

/// How a point is marked.
public struct PointStyle: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// A standard survey marker (`SurveyMarkerCatalog`).
    public var markerID: String
    /// A design of the user's, drawn instead of the standard marker.
    public var imageID: UUID?
    public var size: Double
    public var sizeMode: PointSizeMode
    /// Degrees counter-clockwise.
    public var rotation: Double
    /// AutoCAD colour index; nil = the point's layer colour (or the default marker colour).
    public var color: Int?
    /// Line width in screen points.
    public var lineWeight: Double
    /// Draw the user's design in the marker colour (for one-colour artwork) instead of its own colours.
    public var tintImage: Bool

    public init(id: UUID = UUID(), name: String, markerID: String = "cross", imageID: UUID? = nil, size: Double = 6, sizeMode: PointSizeMode = .screen, rotation: Double = 0, color: Int? = nil, lineWeight: Double = 1, tintImage: Bool = false) {
        self.id = id; self.name = name; self.markerID = markerID; self.imageID = imageID
        self.size = size; self.sizeMode = sizeMode; self.rotation = rotation; self.color = color; self.lineWeight = lineWeight; self.tintImage = tintImage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Point Style"
        markerID = try c.decodeIfPresent(String.self, forKey: .markerID) ?? "cross"
        imageID = try c.decodeIfPresent(UUID.self, forKey: .imageID)
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 6
        sizeMode = try c.decodeIfPresent(PointSizeMode.self, forKey: .sizeMode) ?? .screen
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        color = try c.decodeIfPresent(Int.self, forKey: .color)
        lineWeight = try c.decodeIfPresent(Double.self, forKey: .lineWeight) ?? 1
        tintImage = try c.decodeIfPresent(Bool.self, forKey: .tintImage) ?? false
    }

    /// The marker's size on screen at a view scale (screen points per drawing unit).
    public func screenSize(scale: Double) -> Double { sizeMode == .screen ? size : size * scale }

    public static let standardID = UUID(uuidString: "50494E54-5354-594C-4500-000000000001")!
    /// What points looked like before styles: a small cross.
    public static let standard = PointStyle(id: standardID, name: "Standard", markerID: "cross", size: 6)
}

/// How a point is labelled.
public struct PointLabelStyle: Identifiable, Codable, Hashable, Sendable {
    public struct Component: Identifiable, Codable, Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case number = "Point number", name = "Point name", elevation = "Elevation"
            case description = "Description", rawDescription = "Raw description"
            case northing = "Northing", easting = "Easting"

            public var isNumeric: Bool { self == .elevation || self == .northing || self == .easting }
        }
        public var id: UUID
        public var kind: Kind
        public var prefix: String
        public var suffix: String
        /// Decimals of an elevation, northing or easting.
        public var decimals: Int

        public init(id: UUID = UUID(), _ kind: Kind, prefix: String = "", suffix: String = "", decimals: Int = 2) {
            self.id = id; self.kind = kind; self.prefix = prefix; self.suffix = suffix; self.decimals = decimals
        }

        /// The component's text for a point; nil when the point has nothing to show for it.
        public func text(for p: CogoPoint) -> String? {
            let d = max(0, min(decimals, 8))
            let value: String
            switch kind {
            case .number: value = String(p.number)
            case .name: value = p.name ?? ""
            case .elevation: value = String(format: "%.\(d)f", p.elevation)
            case .description: value = p.displayDescription
            case .rawDescription: value = p.rawDescription
            case .northing: value = String(format: "%.\(d)f", p.northing)
            case .easting: value = String(format: "%.\(d)f", p.easting)
            }
            return value.isEmpty ? nil : prefix + value + suffix
        }
    }

    /// Where the label sits relative to the marker.
    public enum Position: String, Codable, CaseIterable, Sendable {
        case right = "Right", left = "Left", above = "Above", below = "Below"
        case upperRight = "Upper right", lowerRight = "Lower right", upperLeft = "Upper left", lowerLeft = "Lower left"

        /// The side of the marker the label is on: -1, 0 or 1 across and up.
        public var direction: (x: Double, y: Double) {
            switch self {
            case .right: return (1, 0)
            case .left: return (-1, 0)
            case .above: return (0, 1)
            case .below: return (0, -1)
            case .upperRight: return (1, 1)
            case .lowerRight: return (1, -1)
            case .upperLeft: return (-1, 1)
            case .lowerLeft: return (-1, -1)
            }
        }
    }

    public var id: UUID
    public var name: String
    public var isVisible: Bool
    public var components: [Component]
    /// One line per component, or all on one line.
    public var stacked: Bool
    public var textHeight: Double
    public var sizeMode: PointSizeMode
    public var color: Int?
    public var bold: Bool
    public var position: Position
    /// Space between the marker and the label, in text heights.
    public var gap: Double
    /// Leave labels out when the view is zoomed so far out that they would pile up.
    public var hideWhenZoomedOut: Bool

    public init(id: UUID = UUID(), name: String, isVisible: Bool = true, components: [Component] = [Component(.number), Component(.elevation), Component(.description)], stacked: Bool = true,
                textHeight: Double = 9, sizeMode: PointSizeMode = .screen, color: Int? = nil, bold: Bool = false, position: Position = .right, gap: Double = 0.5, hideWhenZoomedOut: Bool = true) {
        self.id = id; self.name = name; self.isVisible = isVisible; self.components = components; self.stacked = stacked
        self.textHeight = textHeight; self.sizeMode = sizeMode; self.color = color; self.bold = bold; self.position = position; self.gap = gap; self.hideWhenZoomedOut = hideWhenZoomedOut
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Label Style"
        isVisible = try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        components = try c.decodeIfPresent([Component].self, forKey: .components) ?? []
        stacked = try c.decodeIfPresent(Bool.self, forKey: .stacked) ?? true
        textHeight = try c.decodeIfPresent(Double.self, forKey: .textHeight) ?? 9
        sizeMode = try c.decodeIfPresent(PointSizeMode.self, forKey: .sizeMode) ?? .screen
        color = try c.decodeIfPresent(Int.self, forKey: .color)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        position = try c.decodeIfPresent(Position.self, forKey: .position) ?? .right
        gap = try c.decodeIfPresent(Double.self, forKey: .gap) ?? 0.5
        hideWhenZoomedOut = try c.decodeIfPresent(Bool.self, forKey: .hideWhenZoomedOut) ?? true
    }

    /// The label's lines for a point: one per component that has something to
    /// show, or a single line of them all.
    public func lines(for p: CogoPoint) -> [String] {
        let parts = components.compactMap { $0.text(for: p) }
        guard !parts.isEmpty else { return [] }
        return stacked ? parts : [parts.joined(separator: "  ")]
    }

    /// The text height on screen at a view scale (screen points per drawing unit).
    public func screenHeight(scale: Double) -> Double { sizeMode == .screen ? textHeight : textHeight * scale }

    public static let standardID = UUID(uuidString: "50494E54-4C42-4C00-0000-000000000001")!
    /// What labels looked like before styles: number, elevation and description, stacked to the right.
    public static let standard = PointLabelStyle(id: standardID, name: "Standard")
    public static let noLabelID = UUID(uuidString: "50494E54-4C42-4C00-0000-000000000002")!
    public static let noLabel = PointLabelStyle(id: noLabelID, name: "No Label", isVisible: false, components: [])
}

/// The drawing's point styles, label styles, the user's marker designs, and
/// the styles points get when nothing else says otherwise.
public struct PointDisplay: Codable, Hashable, Sendable {
    public var styles: [PointStyle]
    public var labelStyles: [PointLabelStyle]
    public var symbols: [PointSymbolImage]
    public var defaultStyleID: UUID
    public var defaultLabelStyleID: UUID

    public init(styles: [PointStyle] = [.standard], labelStyles: [PointLabelStyle] = [.standard, .noLabel], symbols: [PointSymbolImage] = [],
                defaultStyleID: UUID = PointStyle.standardID, defaultLabelStyleID: UUID = PointLabelStyle.standardID) {
        self.styles = styles; self.labelStyles = labelStyles; self.symbols = symbols
        self.defaultStyleID = defaultStyleID; self.defaultLabelStyleID = defaultLabelStyleID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        styles = try c.decodeIfPresent([PointStyle].self, forKey: .styles) ?? [.standard]
        labelStyles = try c.decodeIfPresent([PointLabelStyle].self, forKey: .labelStyles) ?? [.standard, .noLabel]
        symbols = try c.decodeIfPresent([PointSymbolImage].self, forKey: .symbols) ?? []
        defaultStyleID = try c.decodeIfPresent(UUID.self, forKey: .defaultStyleID) ?? PointStyle.standardID
        defaultLabelStyleID = try c.decodeIfPresent(UUID.self, forKey: .defaultLabelStyleID) ?? PointLabelStyle.standardID
        if styles.isEmpty { styles = [.standard] }
        if labelStyles.isEmpty { labelStyles = [.standard, .noLabel] }
    }

    public func style(id: UUID?) -> PointStyle? { id.flatMap { id in styles.first { $0.id == id } } }
    public func labelStyle(id: UUID?) -> PointLabelStyle? { id.flatMap { id in labelStyles.first { $0.id == id } } }
    public func symbol(id: UUID?) -> PointSymbolImage? { id.flatMap { id in symbols.first { $0.id == id } } }

    public var defaultStyle: PointStyle { style(id: defaultStyleID) ?? styles.first ?? .standard }
    public var defaultLabelStyle: PointLabelStyle { labelStyle(id: defaultLabelStyleID) ?? labelStyles.first ?? .standard }
}

/// Works out each point's marker and label style: the point's own, else that
/// of a point group with one that contains it, else the default. Groups lower
/// in the list win over those above them, so a group made for a few points
/// overrides "_All Points" at the top.
public struct PointDisplayResolver: Sendable {
    let display: PointDisplay
    let styleGroups: [(PointGroupMatcher, PointStyle)]
    let labelGroups: [(PointGroupMatcher, PointLabelStyle)]
    let defaultStyle: PointStyle
    let defaultLabel: PointLabelStyle
    /// Whether any group asks by description (so a point's description is upper-cased once, or not at all).
    let matchesText: Bool

    public init(project p: Project) {
        let d = p.pointDisplay
        display = d
        styleGroups = p.pointGroups.reversed().compactMap { g in d.style(id: g.pointStyleID).map { (PointGroupMatcher(g), $0) } }
        labelGroups = p.pointGroups.reversed().compactMap { g in d.labelStyle(id: g.labelStyleID).map { (PointGroupMatcher(g), $0) } }
        defaultStyle = d.defaultStyle
        defaultLabel = d.defaultLabelStyle
        matchesText = (styleGroups.map(\.0) + labelGroups.map(\.0)).contains { $0.matchesText }
    }

    public func style(for p: CogoPoint) -> PointStyle { resolve(p).style }
    public func labelStyle(for p: CogoPoint) -> PointLabelStyle { resolve(p).label }

    /// A point's marker and label style: its own, else its point group's (the last group listed wins), else
    /// the drawing's default.
    public func resolve(_ p: CogoPoint) -> (style: PointStyle, label: PointLabelStyle) {
        let own = display.style(id: p.pointStyleID), ownLabel = display.labelStyle(id: p.labelStyleID)
        if let own, let ownLabel { return (own, ownLabel) }
        let text = matchesText ? p.rawDescription.uppercased() : ""
        let style = own ?? styleGroups.first { $0.0.contains(p, description: text) }?.1 ?? defaultStyle
        let label = ownLabel ?? labelGroups.first { $0.0.contains(p, description: text) }?.1 ?? defaultLabel
        return (style, label)
    }
}

public extension Project {
    /// Removes a point style, sending everything that used it back to the group or default style.
    mutating func removePointStyle(_ id: UUID) {
        guard pointDisplay.styles.count > 1 else { return }
        pointDisplay.styles.removeAll { $0.id == id }
        if pointDisplay.defaultStyleID == id { pointDisplay.defaultStyleID = pointDisplay.styles[0].id }
        for i in points.indices where points[i].pointStyleID == id { points[i].pointStyleID = nil }
        for i in pointGroups.indices where pointGroups[i].pointStyleID == id { pointGroups[i].pointStyleID = nil }
        for i in descriptionKeys.indices where descriptionKeys[i].pointStyleID == id { descriptionKeys[i].pointStyleID = nil }
    }

    mutating func removePointLabelStyle(_ id: UUID) {
        guard pointDisplay.labelStyles.count > 1 else { return }
        pointDisplay.labelStyles.removeAll { $0.id == id }
        if pointDisplay.defaultLabelStyleID == id { pointDisplay.defaultLabelStyleID = pointDisplay.labelStyles[0].id }
        for i in points.indices where points[i].labelStyleID == id { points[i].labelStyleID = nil }
        for i in pointGroups.indices where pointGroups[i].labelStyleID == id { pointGroups[i].labelStyleID = nil }
        for i in descriptionKeys.indices where descriptionKeys[i].labelStyleID == id { descriptionKeys[i].labelStyleID = nil }
    }

    /// Removes a marker design; styles that used it go back to their standard marker.
    mutating func removePointSymbol(_ id: UUID) {
        pointDisplay.symbols.removeAll { $0.id == id }
        for i in pointDisplay.styles.indices where pointDisplay.styles[i].imageID == id { pointDisplay.styles[i].imageID = nil }
    }
}
