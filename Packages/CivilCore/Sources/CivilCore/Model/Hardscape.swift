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
public struct Hardscape: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var perimeter: SuperlineRef
    public var gradeBreaks: [SuperlineRef]
    public var section: PavementSection
    /// Lists the finish surface (the top of the pavement) with the drawing's surfaces.
    public var finishSurface: Bool
    /// Lists the subgrade surface (the bottom of the lowest course) with the drawing's surfaces.
    public var subgradeSurface: Bool
    public var notes: String

    public init(id: UUID = UUID(), name: String, perimeter: SuperlineRef, gradeBreaks: [SuperlineRef] = [], section: PavementSection, finishSurface: Bool = true, subgradeSurface: Bool = false, notes: String = "") {
        self.id = id; self.name = name; self.perimeter = perimeter; self.gradeBreaks = gradeBreaks; self.section = section
        self.finishSurface = finishSurface; self.subgradeSurface = subgradeSurface; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey { case id, name, perimeter, gradeBreaks, section, finishSurface, subgradeSurface, notes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Hardscape"
        perimeter = try c.decode(SuperlineRef.self, forKey: .perimeter)
        gradeBreaks = try c.decodeIfPresent([SuperlineRef].self, forKey: .gradeBreaks) ?? []
        section = try c.decode(PavementSection.self, forKey: .section)
        finishSurface = try c.decodeIfPresent(Bool.self, forKey: .finishSurface) ?? true
        subgradeSurface = try c.decodeIfPresent(Bool.self, forKey: .subgradeSurface) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }

    /// Ids of the surfaces a hardscape lists, the same from one launch to the next.
    public var finishSurfaceID: UUID { PipeNetwork.stableID("hardscape-finish|\(id.uuidString)") }
    public var subgradeSurfaceID: UUID { PipeNetwork.stableID("hardscape-subgrade|\(id.uuidString)") }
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

    public init(id: UUID = UUID(), name: String, boards: [FormBoard], fixedBoard: String? = nil, stockLengths: [Double], kerf: Double, minimumPiece: Double, stake: FormStake, stakeSpacing: Double, curveStakeSpacing: Double, stakeEmbedment: Double, stakeAtJoints: Bool = true, fastenersPerStake: Int = 2, flexibleForm: String, flexibleLength: Double, cornerAngle: Double = 15, curveChord: Double) {
        self.id = id; self.name = name; self.boards = boards; self.fixedBoard = fixedBoard; self.stockLengths = stockLengths; self.kerf = kerf; self.minimumPiece = minimumPiece
        self.stake = stake; self.stakeSpacing = stakeSpacing; self.curveStakeSpacing = curveStakeSpacing; self.stakeEmbedment = stakeEmbedment; self.stakeAtJoints = stakeAtJoints
        self.fastenersPerStake = fastenersPerStake; self.flexibleForm = flexibleForm; self.flexibleLength = flexibleLength; self.cornerAngle = cornerAngle; self.curveChord = curveChord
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
