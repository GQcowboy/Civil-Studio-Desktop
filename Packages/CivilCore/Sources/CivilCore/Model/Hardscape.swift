import Foundation

// Site hardscape: paved areas (walks, slabs, drives, pads) defined by superlines. A closed superline is the
// perimeter at finish grade, more superlines are grade breaks inside it, and a pavement section says what
// the pavement is made of, top down: the surface course (concrete, asphalt, pavers) and any base courses
// under it. Thickness is measured straight down from finish grade.

/// What a pavement layer is made of, for colours, formwork (concrete is formed) and stock unit weights.
public enum PavingMaterial: String, Codable, CaseIterable, Identifiable, Sendable {
    case concrete, asphalt, pavers, aggregate, sand, soil, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .concrete: return "Concrete"
        case .asphalt: return "Asphalt"
        case .pavers: return "Pavers"
        case .aggregate: return "Aggregate base"
        case .sand: return "Sand"
        case .soil: return "Compacted soil"
        case .other: return "Other"
        }
    }

    /// Loose material placed and compacted under a pavement (base, bedding, fill), as against the pavement
    /// itself.
    public var isGranular: Bool { self == .aggregate || self == .sand || self == .soil }

    /// In-place unit weight: short tons per cubic yard, or tonnes per cubic metre.
    public func stockUnitWeight(metric: Bool) -> Double {
        switch self {
        case .concrete: return metric ? 2.40 : 2.00
        case .asphalt: return metric ? 2.32 : 1.95
        case .pavers: return metric ? 2.20 : 1.85
        case .aggregate: return metric ? 1.66 : 1.40
        case .sand: return metric ? 1.60 : 1.35
        case .soil: return metric ? 1.78 : 1.50
        case .other: return metric ? 1.66 : 1.40
        }
    }

    /// The IFC material name.
    public var ifcName: String { label }
}

/// One course of a pavement section.
public struct PavementLayer: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// What the course is called on reports ("Surface", "Base", "Bedding").
    public var name: String
    public var material: PavingMaterial
    /// Mix, grade or specification ("4000 psi", "Type S", "ABC", "#57").
    public var spec: String
    /// Thickness, straight down, in drawing units.
    public var thickness: Double
    /// Tons per reporting volume unit (short tons per cubic yard, tonnes per cubic metre); nil = no tonnage.
    public var unitWeight: Double?
    /// Cost per reporting volume unit; nil = none.
    public var unitCost: Double?

    public init(id: UUID = UUID(), name: String, material: PavingMaterial, spec: String = "", thickness: Double, unitWeight: Double? = nil, unitCost: Double? = nil) {
        self.id = id; self.name = name; self.material = material; self.spec = spec; self.thickness = thickness; self.unitWeight = unitWeight; self.unitCost = unitCost
    }

    /// "Concrete 4000 psi" / "Sand".
    public var label: String { spec.isEmpty ? material.label : "\(material.label) \(spec)" }
}

/// A pavement section: its courses from the finish surface down.
public struct PavementSection: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Top first.
    public var layers: [PavementLayer]

    public init(id: UUID = UUID(), name: String, layers: [PavementLayer]) { self.id = id; self.name = name; self.layers = layers }

    public var totalThickness: Double { layers.reduce(0) { $0 + max($1.thickness, 0) } }
    public var surface: PavementLayer? { layers.first }
    /// The surface course is concrete, so its edges are formed.
    public var isConcrete: Bool { layers.first?.material == .concrete }
    /// How deep the concrete at the top goes: what the forms hold.
    public var concreteThickness: Double {
        var t = 0.0
        for l in layers { if l.material == .concrete { t += max(l.thickness, 0) } else { break } }
        return t
    }

    /// How deep the hardscape itself goes: the surface course and the bound courses under it (concrete,
    /// asphalt, pavers), down to the top of the first base or bedding course. Its bottom is finish grade.
    public var pavingThickness: Double {
        var t = 0.0
        for (i, l) in layers.enumerated() { if i == 0 || !l.material.isGranular { t += max(l.thickness, 0) } else { break } }
        return t
    }
    /// Whether there is a base or bedding course under the hardscape (so finish grade is above subgrade).
    public var hasBase: Bool { totalThickness - pavingThickness > 1e-9 }

    /// A one-course section: just a material and a thickness.
    public static func single(_ material: PavingMaterial, thickness: Double, metric: Bool) -> PavementSection {
        PavementSection(name: material.label, layers: [PavementLayer(name: "Surface", material: material, thickness: thickness, unitWeight: material.stockUnitWeight(metric: metric))])
    }

    /// Common sections to start from, in the drawing's units (thicknesses in feet or metres).
    public static func stock(metric: Bool) -> [PavementSection] {
        func t(_ inches: Double, _ mm: Double) -> Double { metric ? mm / 1000 : inches / 12 }
        func layer(_ name: String, _ m: PavingMaterial, _ spec: String, _ inches: Double, _ mm: Double) -> PavementLayer {
            PavementLayer(id: PipeNetwork.stableID("pavement-layer|\(name)|\(m.rawValue)|\(spec)|\(inches)"), name: name, material: m, spec: spec, thickness: t(inches, mm), unitWeight: m.stockUnitWeight(metric: metric))
        }
        func section(_ name: String, _ layers: [PavementLayer]) -> PavementSection { PavementSection(id: PipeNetwork.stableID("pavement-section|\(name)"), name: name, layers: layers) }
        return [
            section("Concrete walk, 4 in on 4 in base", [layer("Surface", .concrete, "3000 psi", 4, 100), layer("Base", .aggregate, "ABC", 4, 100)]),
            section("Concrete pavement, 6 in on 6 in base", [layer("Surface", .concrete, "4000 psi", 6, 150), layer("Base", .aggregate, "ABC", 6, 150)]),
            section("Heavy concrete, 8 in on 6 in base", [layer("Surface", .concrete, "4500 psi", 8, 200), layer("Base", .aggregate, "ABC", 6, 150)]),
            section("Asphalt drive, 3 in on 8 in base", [layer("Surface", .asphalt, "Surface course", 3, 75), layer("Base", .aggregate, "ABC", 8, 200)]),
            section("Asphalt road, 2 in over 4 in on 10 in base", [layer("Surface", .asphalt, "Surface course", 2, 50), layer("Binder", .asphalt, "Binder course", 4, 100), layer("Base", .aggregate, "ABC", 10, 250)]),
            section("Pavers on sand and base", [layer("Surface", .pavers, "Unit pavers", 2.375, 60), layer("Bedding", .sand, "Concrete sand", 1, 25), layer("Base", .aggregate, "ABC", 6, 150)]),
            section("Gravel, 6 in", [layer("Surface", .aggregate, "#57 stone", 6, 150)]),
        ]
    }
}

/// A superline by its site and id.
public struct SuperlineRef: Hashable, Codable, Sendable {
    public var site: UUID
    public var line: UUID
    public init(site: UUID, line: UUID) { self.site = site; self.line = line }
}

/// A paved area: a closed superline for the perimeter at finish grade, superlines inside it for grade
/// breaks, and the pavement section under it. The solid, the surfaces and the quantities are worked out
/// from the superlines as they are now, so editing a superline moves the hardscape with it.
/// The three levels of a hardscape that can be listed as surfaces, from the top down.
public enum HardscapeLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The top of the hardscape.
    case finishSurface
    /// The top of the base, which is the bottom of the hardscape (the concrete, asphalt or pavers).
    case finishGrade
    /// The bottom of the base: the bottom of the lowest course.
    case subgrade

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .finishSurface: return "Finish Surface"
        case .finishGrade: return "Finish Grade"
        case .subgrade: return "Subgrade"
        }
    }
    /// What the level is, in a few words.
    public var meaning: String {
        switch self {
        case .finishSurface: return "top of the hardscape"
        case .finishGrade: return "top of the base, under the hardscape"
        case .subgrade: return "bottom of the base"
        }
    }
    /// How far below the finish surface the level is, for a pavement section.
    public func depth(in section: PavementSection) -> Double {
        switch self {
        case .finishSurface: return 0
        case .finishGrade: return section.pavingThickness
        case .subgrade: return section.totalThickness
        }
    }
}

public struct Hardscape: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var perimeter: SuperlineRef
    public var gradeBreaks: [SuperlineRef]
    public var section: PavementSection
    /// Lists the finish surface (the top of the hardscape) with the drawing's surfaces.
    public var finishSurface: Bool
    /// Lists the subgrade surface (the bottom of the lowest course) with the drawing's surfaces.
    public var subgradeSurface: Bool
    /// Lists the finish grade surface (the top of the base, under the hardscape) with the drawing's surfaces.
    public var finishGradeSurface: Bool = false
    public var notes: String
    /// Closed superlines inside the perimeter that are left out of the pavement: a planter, a tree well, a
    /// column pad. Their elevations are the finish grade along the cut-out.
    public var islands: [SuperlineRef] = []
    /// Control joints across the slab and an isolation joint round it; nil for none.
    public var joints: JointSpec?
    /// What reinforces the concrete; nil for none.
    public var reinforcement: Reinforcement?
    /// Curbs and thickened edges along the perimeter or along other superlines.
    public var edges: [HardscapeEdge] = []
    /// Expansion joints across the slab; nil for none.
    public var expansionJoints: ExpansionJointSpec?

    public init(id: UUID = UUID(), name: String, perimeter: SuperlineRef, gradeBreaks: [SuperlineRef] = [], section: PavementSection, finishSurface: Bool = true, subgradeSurface: Bool = false, notes: String = "",
                islands: [SuperlineRef] = [], joints: JointSpec? = nil, reinforcement: Reinforcement? = nil, edges: [HardscapeEdge] = [], finishGradeSurface: Bool = false) {
        self.id = id; self.name = name; self.perimeter = perimeter; self.gradeBreaks = gradeBreaks; self.section = section
        self.finishSurface = finishSurface; self.subgradeSurface = subgradeSurface; self.finishGradeSurface = finishGradeSurface; self.notes = notes
        self.islands = islands; self.joints = joints; self.reinforcement = reinforcement; self.edges = edges
    }

    private enum CodingKeys: String, CodingKey { case id, name, perimeter, gradeBreaks, section, finishSurface, subgradeSurface, finishGradeSurface, notes, islands, joints, reinforcement, edges, expansionJoints }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Hardscape"
        perimeter = try c.decode(SuperlineRef.self, forKey: .perimeter)
        gradeBreaks = try c.decodeIfPresent([SuperlineRef].self, forKey: .gradeBreaks) ?? []
        section = try c.decode(PavementSection.self, forKey: .section)
        finishSurface = try c.decodeIfPresent(Bool.self, forKey: .finishSurface) ?? true
        subgradeSurface = try c.decodeIfPresent(Bool.self, forKey: .subgradeSurface) ?? false
        finishGradeSurface = try c.decodeIfPresent(Bool.self, forKey: .finishGradeSurface) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        islands = try c.decodeIfPresent([SuperlineRef].self, forKey: .islands) ?? []
        joints = try c.decodeIfPresent(JointSpec.self, forKey: .joints)
        reinforcement = try c.decodeIfPresent(Reinforcement.self, forKey: .reinforcement)
        edges = try c.decodeIfPresent([HardscapeEdge].self, forKey: .edges) ?? []
        expansionJoints = try c.decodeIfPresent(ExpansionJointSpec.self, forKey: .expansionJoints)
    }

    /// Ids of the surfaces a hardscape lists, the same from one launch to the next.
    public var finishSurfaceID: UUID { PipeNetwork.stableID("hardscape-finish|\(id.uuidString)") }
    public var subgradeSurfaceID: UUID { PipeNetwork.stableID("hardscape-subgrade|\(id.uuidString)") }
    public var finishGradeSurfaceID: UUID { PipeNetwork.stableID("hardscape-finish-grade|\(id.uuidString)") }

    /// Whether a level is listed as a surface.
    public subscript(lists level: HardscapeLevel) -> Bool {
        get {
            switch level {
            case .finishSurface: return finishSurface
            case .finishGrade: return finishGradeSurface
            case .subgrade: return subgradeSurface
            }
        }
        set {
            switch level {
            case .finishSurface: finishSurface = newValue
            case .finishGrade: finishGradeSurface = newValue
            case .subgrade: subgradeSurface = newValue
            }
        }
    }
    /// The levels listed as surfaces, from the top down.
    public var listedLevels: [HardscapeLevel] { HardscapeLevel.allCases.filter { self[lists: $0] } }
    public func surfaceID(_ level: HardscapeLevel) -> UUID {
        switch level {
        case .finishSurface: return finishSurfaceID
        case .finishGrade: return finishGradeSurfaceID
        case .subgrade: return subgradeSurfaceID
        }
    }
    /// What a level's surface is called: "Patio Finish Grade".
    public func surfaceName(_ level: HardscapeLevel) -> String { "\(name) \(level.label)" }
}

// MARK: - Joints, reinforcement, curbs

/// Joints in a concrete hardscape: control joints in a grid across it, and an isolation joint round it.
public struct JointSpec: Hashable, Codable, Sendable {
    /// The most between control joints, in drawing units.
    public var spacing: Double
    /// How deep a control joint is cut, as a share of the concrete thickness (a quarter is usual).
    public var depthRatio: Double
    /// "Sawcut" or "Tooled".
    public var kind: String
    /// An isolation (expansion) joint along the whole edge, islands included.
    public var isolation: Bool
    public var isolationMaterial: String

    public init(spacing: Double, depthRatio: Double = 0.25, kind: String = "Sawcut", isolation: Bool = false, isolationMaterial: String = "") {
        self.spacing = spacing; self.depthRatio = depthRatio; self.kind = kind; self.isolation = isolation; self.isolationMaterial = isolationMaterial
    }

    /// The usual spacing for a slab: 30 times its thickness (2.5 ft for each inch), no more than 15 ft (4.5 m).
    public static func suggested(thickness: Double, metric: Bool) -> JointSpec {
        let most = metric ? 4.5 : 15.0, least = metric ? 1.2 : 4.0
        return JointSpec(spacing: max(least, min(most, thickness * 30)), isolationMaterial: metric ? "12 mm fibre expansion joint" : "1/2 in fibre expansion joint")
    }
}

/// A size of expansion joint filler (fibre board, foam): how wide the joint is and how deep the filler goes.
public struct ExpansionJointSize: Identifiable, Hashable, Codable, Sendable {
    public var id: String { name }
    public var name: String
    /// The joint's width (the filler's thickness) and the filler's depth, in drawing units.
    public var width: Double
    public var depth: Double
    public init(name: String, width: Double, depth: Double) { self.name = name; self.width = width; self.depth = depth }

    /// The joint's width as the size names it: "1/2 in", "12 mm". A void cap is sold by this width.
    public var widthLabel: String {
        let first = name.components(separatedBy: " x ").first ?? name
        return first.hasSuffix("in") || first.hasSuffix("mm") ? first : first + " mm"
    }

    /// The sizes filler is sold in.
    public static func stock(metric: Bool) -> [ExpansionJointSize] {
        if metric {
            return [(10, 100), (12, 100), (12, 150), (20, 100), (20, 150), (25, 150), (25, 200)].map { ExpansionJointSize(name: "\($0.0) x \($0.1) mm", width: Double($0.0) / 1000, depth: Double($0.1) / 1000) }
        }
        return [("3/8", 0.375, 4.0), ("1/2", 0.5, 3.5), ("1/2", 0.5, 4), ("1/2", 0.5, 6), ("1/2", 0.5, 8), ("3/4", 0.75, 4), ("3/4", 0.75, 6), ("3/4", 0.75, 8), ("1", 1, 4), ("1", 1, 6), ("1", 1, 8)].map {
            ExpansionJointSize(name: "\($0.0) in x \($0.2 == $0.2.rounded() ? String(Int($0.2)) : "3-1/2") in", width: $0.1 / 12, depth: $0.2 / 12)
        }
    }
    /// The size to start from for a slab: the usual width (1/2 in or 12 mm), as deep as the slab or the
    /// nearest size that is not deeper.
    public static func suggested(thickness: Double, metric: Bool) -> ExpansionJointSize {
        let all = stock(metric: metric), usual = metric ? 0.012 : 0.5 / 12
        let same = all.filter { abs($0.width - usual) < 1e-9 }
        return same.filter { $0.depth <= thickness + 1e-9 }.max { $0.depth < $1.depth } ?? same.min { $0.depth < $1.depth } ?? all[0]
    }
}

/// A size of sealant tube and how much joint one tube seals. The lengths are the drawing's to set: they
/// depend on how wide and deep the bead is.
public struct SealantTube: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// How much joint one tube seals, in drawing units of length (feet per tube, or metres per tube).
    public var coverage: Double
    public init(id: UUID = UUID(), name: String, coverage: Double) { self.id = id; self.name = name; self.coverage = coverage }

    /// The usual tubes, with what each seals of a 1/2 in joint filled 1/4 in deep (12 mm by 6 mm).
    public static func stock(metric: Bool) -> [SealantTube] {
        let sizes: [(String, Double)] = metric
            ? [("300 mL cartridge", 4.2), ("600 mL sausage", 8.3), ("850 mL cartridge", 11.8)]
            : [("10.1 oz cartridge", 12), ("20 oz sausage", 24), ("29 oz cartridge", 35)]
        return sizes.map { SealantTube(id: PipeNetwork.stableID("sealant-tube|\($0.0)"), name: $0.0, coverage: $0.1) }
    }
}

/// Expansion joints across a concrete hardscape: full-depth joints with a filler, at a spacing, one way or
/// both, with an optional void cap over the filler and sealant in the joint.
public struct ExpansionJointSpec: Hashable, Codable, Sendable {
    public enum Direction: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Joints across the slab, spaced along its length (the usual way for a walk or a drive).
        case across
        /// Joints running the length of the slab, spaced across its width.
        case along
        case both
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .across: return "Across"
            case .along: return "Lengthwise"
            case .both: return "Both ways"
            }
        }
    }
    /// The most between expansion joints, in drawing units.
    public var spacing: Double
    public var direction: Direction
    public var size: ExpansionJointSize
    /// A void cap over the filler: a strip that is pulled after the pour to leave room for the sealant.
    public var voidCap: Bool
    /// Sikaflex in the joint, and the tube it comes in.
    public var sealant: Bool
    public var tube: SealantTube

    public init(spacing: Double, direction: Direction = .across, size: ExpansionJointSize, voidCap: Bool = false, sealant: Bool = false, tube: SealantTube) {
        self.spacing = spacing; self.direction = direction; self.size = size; self.voidCap = voidCap; self.sealant = sealant; self.tube = tube
    }

    /// What to start from for a slab: every 40 ft (12 m), across the length, filler as deep as the slab.
    public static func suggested(thickness: Double, metric: Bool, tubes: [SealantTube]? = nil) -> ExpansionJointSpec {
        ExpansionJointSpec(spacing: metric ? 12 : 40, size: .suggested(thickness: thickness, metric: metric), tube: (tubes ?? SealantTube.stock(metric: metric)).first ?? SealantTube.stock(metric: metric)[0])
    }
    /// The length filler and void cap are sold in: 10 ft, or 3 m.
    public static func stockLength(metric: Bool) -> Double { metric ? 3 : 10 }
}

/// A reinforcing bar size: its diameter in drawing units and its weight per drawing unit of length
/// (pounds per foot, or kilograms per metre).
public struct RebarSize: Hashable, Sendable {
    public var name: String
    public var diameter: Double
    public var weight: Double

    public static func table(metric: Bool) -> [RebarSize] {
        metric
            ? [RebarSize(name: "10M", diameter: 0.0113, weight: 0.785), RebarSize(name: "15M", diameter: 0.0160, weight: 1.570), RebarSize(name: "20M", diameter: 0.0195, weight: 2.355), RebarSize(name: "25M", diameter: 0.0252, weight: 3.925)]
            : [RebarSize(name: "#3", diameter: 0.375 / 12, weight: 0.376), RebarSize(name: "#4", diameter: 0.5 / 12, weight: 0.668), RebarSize(name: "#5", diameter: 0.625 / 12, weight: 1.043), RebarSize(name: "#6", diameter: 0.75 / 12, weight: 1.502)]
    }
}

/// What reinforces the concrete of a hardscape.
public struct Reinforcement: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case mesh, rebar, fibre
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .mesh: return "Welded wire mesh"
            case .rebar: return "Rebar grid"
            case .fibre: return "Fibre"
            }
        }
    }
    public var kind: Kind
    /// Mesh: its designation ("6x6 W1.4xW1.4"), the sheet it comes in and how far sheets overlap.
    public var mesh: String
    public var sheetLength: Double
    public var sheetWidth: Double
    public var meshLap: Double
    /// Rebar: the bar ("#4"), the spacing each way, the length bars are bought in, the clear distance to
    /// the edge, and how many mats.
    public var bar: String
    public var barSpacing: Double
    public var barStock: Double
    public var cover: Double
    public var layers: Int
    /// Fibre: pounds per cubic yard, or kilograms per cubic metre.
    public var fibreDosage: Double

    public init(kind: Kind, mesh: String, sheetLength: Double, sheetWidth: Double, meshLap: Double, bar: String, barSpacing: Double, barStock: Double, cover: Double, layers: Int = 1, fibreDosage: Double) {
        self.kind = kind; self.mesh = mesh; self.sheetLength = sheetLength; self.sheetWidth = sheetWidth; self.meshLap = meshLap
        self.bar = bar; self.barSpacing = barSpacing; self.barStock = barStock; self.cover = cover; self.layers = layers; self.fibreDosage = fibreDosage
    }

    /// The usual values for a kind, in the drawing's units.
    public static func stock(_ kind: Kind, metric: Bool) -> Reinforcement {
        metric
            ? Reinforcement(kind: kind, mesh: "152x152 MW9.1xMW9.1", sheetLength: 6.0, sheetWidth: 2.4, meshLap: 0.15, bar: "10M", barSpacing: 0.45, barStock: 6.0, cover: 0.075, fibreDosage: 0.9)
            : Reinforcement(kind: kind, mesh: "6x6 W1.4xW1.4", sheetLength: 20, sheetWidth: 8, meshLap: 0.5, bar: "#4", barSpacing: 1.5, barStock: 20, cover: 0.25, fibreDosage: 1.5)
    }
}

/// The cross-section of a curb, as seen looking along it with the pavement on the left: where it meets
/// the pavement is the origin, `width` runs away from the pavement, `height` stands above finish grade and
/// `depth` goes below it. A thickened edge is the other way round: it hangs under the slab, inside the edge.
public struct CurbSection: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case vertical, curbAndGutter, band, thickenedEdge
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .vertical: return "Vertical curb"
            case .curbAndGutter: return "Curb and gutter"
            case .band: return "Flush band"
            case .thickenedEdge: return "Thickened edge"
            }
        }
    }
    public var id: UUID
    public var name: String
    public var kind: Kind
    /// Vertical curb and band: the width. Curb and gutter: the top of the curb. Thickened edge: how far it
    /// reaches in under the slab from the edge, at its full depth.
    public var width: Double
    /// How far the top stands above finish grade (zero for a band or a thickened edge).
    public var height: Double
    /// How far the bottom is below finish grade. For a thickened edge, the full depth of the edge.
    public var depth: Double
    /// Curb and gutter: the width of the gutter pan from its lip to the face of the curb, and how far the
    /// flow line drops below the lip.
    public var gutterWidth: Double
    public var gutterDrop: Double
    public var unitWeight: Double?
    public var unitCost: Double?
    /// Thickened edge: how far the inside face leans back for each unit it rises to the slab (1 = a haunch at
    /// one to one). Nothing: the inside face is plumb, and the edge is exactly its width.
    public var taper: Double?

    public init(id: UUID = UUID(), name: String, kind: Kind, width: Double, height: Double, depth: Double, gutterWidth: Double = 0, gutterDrop: Double = 0, unitWeight: Double? = nil, unitCost: Double? = nil, taper: Double? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.width = width; self.height = height; self.depth = depth
        self.gutterWidth = gutterWidth; self.gutterDrop = gutterDrop; self.unitWeight = unitWeight; self.unitCost = unitCost; self.taper = taper
    }

    /// How far a thickened edge reaches in under a slab of this thickness, at the slab's underside: its width,
    /// and the lean of its inside face when it has one.
    public func insideWidth(slab: Double) -> Double {
        guard kind == .thickenedEdge else { return 0 }
        return width + max(taper ?? 0, 0) * max(depth - slab, 0)
    }

    /// The outline of the section, counter-clockwise: offset away from the pavement, and height above finish
    /// grade. A thickened edge needs the slab's thickness (it is what hangs below the slab, as wide as its
    /// width, with its inside face plumb or leaning back by its taper), and runs to negative offsets, under
    /// the slab.
    public func profile(slab: Double = 0) -> [(offset: Double, z: Double)] {
        switch kind {
        case .vertical, .band:
            return [(0, -depth), (width, -depth), (width, height), (0, height)]
        case .curbAndGutter:
            let face = gutterWidth
            return [(0, -depth), (face + width, -depth), (face + width, height), (face, height), (face, -gutterDrop), (0, 0)]
        case .thickenedEdge:
            let extra = max(depth - slab, 0)
            guard extra > 0 else { return [] }
            return [(0, -depth), (0, -slab), (-insideWidth(slab: slab), -slab), (-width, -depth)]
        }
    }

    /// The area of the section (for a thickened edge, of what hangs below the slab).
    public func area(slab: Double = 0) -> Double {
        let pts = profile(slab: slab)
        guard pts.count >= 3 else { return 0 }
        var a = 0.0
        for i in pts.indices { let p = pts[i], q = pts[(i + 1) % pts.count]; a += p.offset * q.z - q.offset * p.z }
        return abs(a) / 2
    }

    /// The whole width the section takes beside the pavement (nothing for a thickened edge, which is under it).
    public var outsideWidth: Double { kind == .thickenedEdge ? 0 : width + (kind == .curbAndGutter ? gutterWidth : 0) }

    public static func stock(metric: Bool) -> [CurbSection] {
        func d(_ inches: Double, _ mm: Double) -> Double { metric ? mm / 1000 : inches / 12 }
        let w = PavingMaterial.concrete.stockUnitWeight(metric: metric)
        func make(_ name: String, _ kind: Kind, width: Double, height: Double, depth: Double, gutter: Double = 0, drop: Double = 0) -> CurbSection {
            CurbSection(id: PipeNetwork.stableID("curb-section|\(name)"), name: name, kind: kind, width: width, height: height, depth: depth, gutterWidth: gutter, gutterDrop: drop, unitWeight: w)
        }
        return [
            make(metric ? "Vertical curb 150 x 450" : "Vertical curb 6 x 18", .vertical, width: d(6, 150), height: d(6, 150), depth: d(12, 300)),
            make(metric ? "Curb and gutter 600" : "Curb and gutter 24 in", .curbAndGutter, width: d(6, 150), height: d(6, 150), depth: d(6, 150), gutter: d(18, 450), drop: d(1, 25)),
            make(metric ? "Flush band 300 x 300" : "Flush band 12 x 12", .band, width: d(12, 300), height: 0, depth: d(12, 300)),
            make(metric ? "Thickened edge 300 x 300" : "Thickened edge 12 x 12", .thickenedEdge, width: d(12, 300), height: 0, depth: d(12, 300)),
        ]
    }
}

/// A curb or thickened edge of a hardscape: along the whole perimeter, or along another superline.
public struct HardscapeEdge: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// The superline it follows; nil for the whole perimeter.
    public var line: SuperlineRef?
    public var section: CurbSection
    /// Along a superline, the curb stands to the right of the line's direction; flipped, to the left. Round
    /// the perimeter, a curb stands inside it, its back on the perimeter; flipped, beyond it.
    public var flip: Bool

    public init(id: UUID = UUID(), line: SuperlineRef? = nil, section: CurbSection, flip: Bool = false) {
        self.id = id; self.line = line; self.section = section; self.flip = flip
    }
}

// MARK: - Formwork template

/// A board the forms can be made of: its name and how tall it stands on edge.
public struct FormBoard: Identifiable, Hashable, Codable, Sendable {
    public var id: String { name }
    public var name: String
    /// Actual height on edge, in drawing units.
    public var height: Double
    public init(name: String, height: Double) { self.name = name; self.height = height }
}

/// A stake that holds the forms, and the lengths it comes in.
public struct FormStake: Hashable, Codable, Sendable {
    public var name: String
    /// Stock lengths, in drawing units.
    public var lengths: [Double]
    public init(name: String, lengths: [Double]) { self.name = name; self.lengths = lengths }
}

/// How concrete edges are formed: the lumber, the lengths it is bought in, the stakes and their spacing.
/// All lengths are in drawing units (feet or metres); the dialogs show boards and stakes in inches or
/// millimetres.
public struct FormworkTemplate: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Board sizes that may be used; the takeoff takes the shortest one that is as tall as the slab edge,
    /// or stacks boards when none is.
    public var boards: [FormBoard]
    /// Use this board whatever the slab thickness (nil = pick by thickness).
    public var fixedBoard: String?
    /// Lengths boards are bought in.
    public var stockLengths: [Double]
    /// What the saw takes out of each cut.
    public var kerf: Double
    /// The shortest piece worth setting as a form; a shorter remainder is shared with the board before it.
    public var minimumPiece: Double
    public var stake: FormStake
    /// The most between stakes along a straight form.
    public var stakeSpacing: Double
    /// The most between stakes along a curved form.
    public var curveStakeSpacing: Double
    /// How far a stake goes into the ground below the form.
    public var stakeEmbedment: Double
    /// An extra stake where two boards meet end to end.
    public var stakeAtJoints: Bool
    /// Nails or screws through each stake into the form.
    public var fastenersPerStake: Int
    /// What curved edges are formed with (strips ripped to the slab thickness), and the length it comes in.
    public var flexibleForm: String
    public var flexibleLength: Double
    /// A bend sharper than this, in degrees, is a corner: boards are cut there. Gentler bends in short
    /// segments are a curve.
    public var cornerAngle: Double
    /// Segments longer than this are straight forms even between gentle bends.
    public var curveChord: Double
    /// Forms are stripped and set again on the next hardscape, in the order chosen, so only what an
    /// earlier pour cannot supply is bought.
    public var reuseForms = false
    /// Cost per drawing unit of length, by board name; the curved form's cost per unit of length; the
    /// cost of a stake and of a fastener. Zero or missing = not priced.
    public var boardCosts: [String: Double] = [:]
    public var flexibleCost = 0.0
    public var stakeCost = 0.0
    public var fastenerCost = 0.0

    public init(id: UUID = UUID(), name: String, boards: [FormBoard], fixedBoard: String? = nil, stockLengths: [Double], kerf: Double, minimumPiece: Double, stake: FormStake, stakeSpacing: Double, curveStakeSpacing: Double, stakeEmbedment: Double, stakeAtJoints: Bool = true, fastenersPerStake: Int = 2, flexibleForm: String, flexibleLength: Double, cornerAngle: Double = 15, curveChord: Double) {
        self.id = id; self.name = name; self.boards = boards; self.fixedBoard = fixedBoard; self.stockLengths = stockLengths; self.kerf = kerf; self.minimumPiece = minimumPiece
        self.stake = stake; self.stakeSpacing = stakeSpacing; self.curveStakeSpacing = curveStakeSpacing; self.stakeEmbedment = stakeEmbedment; self.stakeAtJoints = stakeAtJoints
        self.fastenersPerStake = fastenersPerStake; self.flexibleForm = flexibleForm; self.flexibleLength = flexibleLength; self.cornerAngle = cornerAngle; self.curveChord = curveChord
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, boards, fixedBoard, stockLengths, kerf, minimumPiece, stake, stakeSpacing, curveStakeSpacing, stakeEmbedment, stakeAtJoints, fastenersPerStake, flexibleForm, flexibleLength, cornerAngle, curveChord
        case reuseForms, boardCosts, flexibleCost, stakeCost, fastenerCost
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        boards = try c.decode([FormBoard].self, forKey: .boards)
        fixedBoard = try c.decodeIfPresent(String.self, forKey: .fixedBoard)
        stockLengths = try c.decode([Double].self, forKey: .stockLengths)
        kerf = try c.decode(Double.self, forKey: .kerf)
        minimumPiece = try c.decode(Double.self, forKey: .minimumPiece)
        stake = try c.decode(FormStake.self, forKey: .stake)
        stakeSpacing = try c.decode(Double.self, forKey: .stakeSpacing)
        curveStakeSpacing = try c.decode(Double.self, forKey: .curveStakeSpacing)
        stakeEmbedment = try c.decode(Double.self, forKey: .stakeEmbedment)
        stakeAtJoints = try c.decodeIfPresent(Bool.self, forKey: .stakeAtJoints) ?? true
        fastenersPerStake = try c.decodeIfPresent(Int.self, forKey: .fastenersPerStake) ?? 2
        flexibleForm = try c.decode(String.self, forKey: .flexibleForm)
        flexibleLength = try c.decode(Double.self, forKey: .flexibleLength)
        cornerAngle = try c.decodeIfPresent(Double.self, forKey: .cornerAngle) ?? 15
        curveChord = try c.decode(Double.self, forKey: .curveChord)
        reuseForms = try c.decodeIfPresent(Bool.self, forKey: .reuseForms) ?? false
        boardCosts = try c.decodeIfPresent([String: Double].self, forKey: .boardCosts) ?? [:]
        flexibleCost = try c.decodeIfPresent(Double.self, forKey: .flexibleCost) ?? 0
        stakeCost = try c.decodeIfPresent(Double.self, forKey: .stakeCost) ?? 0
        fastenerCost = try c.decodeIfPresent(Double.self, forKey: .fastenerCost) ?? 0
    }

    /// Dimension lumber on edge, by its actual height.
    public static func lumber(metric: Bool) -> [FormBoard] {
        metric
            ? [FormBoard(name: "38 x 89", height: 0.089), FormBoard(name: "38 x 140", height: 0.140), FormBoard(name: "38 x 184", height: 0.184), FormBoard(name: "38 x 235", height: 0.235), FormBoard(name: "38 x 286", height: 0.286)]
            : [FormBoard(name: "2x4", height: 3.5 / 12), FormBoard(name: "2x6", height: 5.5 / 12), FormBoard(name: "2x8", height: 7.25 / 12), FormBoard(name: "2x10", height: 9.25 / 12), FormBoard(name: "2x12", height: 11.25 / 12)]
    }

    public static func stakes(metric: Bool) -> [FormStake] {
        metric
            ? [FormStake(name: "Wood stake 19 x 38", lengths: [0.45, 0.6, 0.9]), FormStake(name: "Wood stake 38 x 38", lengths: [0.45, 0.6, 0.9, 1.2]), FormStake(name: "Steel nail stake 19 mm", lengths: [0.45, 0.6, 0.75, 0.9])]
            : [FormStake(name: "Wood stake 1x2", lengths: [1.5, 2, 3]), FormStake(name: "Wood stake 2x2", lengths: [1.5, 2, 3, 4]), FormStake(name: "Steel nail stake 3/4 in", lengths: [1.5, 2, 2.5, 3])]
    }

    /// Templates to start from.
    public static func stock(metric: Bool) -> [FormworkTemplate] {
        let boards = lumber(metric: metric), st = stakes(metric: metric)
        func make(_ name: String, stake: FormStake, spacing: Double) -> FormworkTemplate {
            FormworkTemplate(id: PipeNetwork.stableID("formwork-template|\(name)"), name: name, boards: boards,
                             stockLengths: metric ? [2.4, 3.0, 3.6, 4.2, 4.8] : [8, 10, 12, 14, 16],
                             kerf: metric ? 0.003 : 0.125 / 12, minimumPiece: metric ? 0.6 : 2,
                             stake: stake, stakeSpacing: spacing, curveStakeSpacing: metric ? 0.6 : 2, stakeEmbedment: metric ? 0.3 : 1,
                             flexibleForm: metric ? "6 mm hardboard strip" : "1/4 in hardboard strip", flexibleLength: metric ? 2.4 : 8,
                             curveChord: metric ? 1.8 : 6)
        }
        return [
            make("Lumber and wood stakes", stake: st[0], spacing: metric ? 0.9 : 3),
            make("Lumber and steel stakes", stake: st[2], spacing: metric ? 1.2 : 4),
        ]
    }
}
