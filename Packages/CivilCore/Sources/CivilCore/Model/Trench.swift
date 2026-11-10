import Foundation

// MARK: - Trench template

/// One material layer of a pipe trench: bedding under the pipe, the pipe
/// zone (embedment) around and over it, or the backfill up to grade.
public struct TrenchLayer: Hashable, Codable, Sendable {
    public var name: String
    /// What goes in the layer ("Crushed stone", "Sand", "Native backfill").
    public var material: String
    /// Grade or specification of the material ("#57", "Class I", "95% compaction").
    public var grade: String
    /// Side slope of the trench wall through this layer, horizontal per 1
    /// vertical; 0 = vertical walls.
    public var sideSlope: Double
    /// Cost per reporting volume unit (cubic yard in foot drawings, cubic
    /// metre in metric ones), for the materials report.
    public var unitCost: Double?
    /// Unit weight in tons per reporting volume unit (short tons per cubic
    /// yard in foot drawings, tonnes per cubic metre in metric ones), for the
    /// tonnage in the materials report; nil = not reported.
    public var unitWeight: Double?

    public init(name: String, material: String, grade: String = "", sideSlope: Double = 0, unitCost: Double? = nil, unitWeight: Double? = nil) {
        self.name = name
        self.material = material
        self.grade = grade
        self.sideSlope = sideSlope
        self.unitCost = unitCost
        self.unitWeight = unitWeight
    }

    private enum CodingKeys: String, CodingKey { case name, material, grade, sideSlope, unitCost, unitWeight }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? ""
        grade = try c.decodeIfPresent(String.self, forKey: .grade) ?? ""
        sideSlope = try c.decodeIfPresent(Double.self, forKey: .sideSlope) ?? 0
        unitCost = try c.decodeIfPresent(Double.self, forKey: .unitCost)
        unitWeight = try c.decodeIfPresent(Double.self, forKey: .unitWeight)
    }

    /// "Crushed stone #57" / "Sand".
    public var label: String { grade.isEmpty ? material : "\(material) \(grade)" }
}

/// The trench cross-section applied along every run of a pipe network: the
/// pipe sits on `beddingDepth` of bedding, the pipe zone reaches
/// `pipeZoneCover` above the outside crown, backfill fills to the existing
/// surface. The trench is the pipe's outside diameter plus `clearance` each
/// side; each layer's walls follow its own side slope. Structures get an
/// excavation box: footprint plus `structureClearance` each side, from the
/// sump minus the bedding depth up to grade.
public struct TrenchTemplate: Hashable, Codable, Sendable {
    public var name: String
    /// Clear space between the pipe outside wall and the trench wall, each side.
    public var clearance: Double
    /// Bedding thickness below the pipe outside bottom.
    public var beddingDepth: Double
    public var bedding: TrenchLayer
    /// Pipe zone height above the outside crown.
    public var pipeZoneCover: Double
    public var pipeZone: TrenchLayer
    public var backfill: TrenchLayer
    /// Clear space around a structure's footprint.
    public var structureClearance: Double
    /// Station interval of the cross-sections used for volumes and surfaces.
    public var stationInterval: Double

    public init(name: String = "Trench", clearance: Double, beddingDepth: Double, bedding: TrenchLayer, pipeZoneCover: Double, pipeZone: TrenchLayer, backfill: TrenchLayer, structureClearance: Double, stationInterval: Double) {
        self.name = name
        self.clearance = clearance
        self.beddingDepth = beddingDepth
        self.bedding = bedding
        self.pipeZoneCover = pipeZoneCover
        self.pipeZone = pipeZone
        self.backfill = backfill
        self.structureClearance = structureClearance
        self.stationInterval = stationInterval
    }

    /// Default template in the drawing's units: 6" (150 mm) of crushed stone
    /// bedding, sand pipe zone to 12" (300 mm) over the crown, native backfill
    /// to grade, 12" (300 mm) clearance each side, vertical walls, sections
    /// every 10 ft (5 m).
    public static func stock(metric: Bool) -> TrenchTemplate {
        TrenchTemplate(
            name: "Trench",
            clearance: metric ? 0.3 : 1,
            beddingDepth: metric ? 0.15 : 0.5,
            bedding: TrenchLayer(name: "Bedding", material: "Crushed stone", grade: "#57", unitWeight: MaterialWeight.stock(metric: metric)[0].weight),
            pipeZoneCover: metric ? 0.3 : 1,
            pipeZone: TrenchLayer(name: "Pipe zone", material: "Sand", grade: "Class I", unitWeight: MaterialWeight.stock(metric: metric)[1].weight),
            backfill: TrenchLayer(name: "Backfill", material: "Native backfill", grade: "95% compaction", unitWeight: MaterialWeight.stock(metric: metric)[2].weight),
            structureClearance: metric ? 0.3 : 1,
            stationInterval: metric ? 5 : 10
        )
    }

    public var layers: [TrenchLayer] { [bedding, pipeZone, backfill] }

    private enum CodingKeys: String, CodingKey { case name, clearance, beddingDepth, bedding, pipeZoneCover, pipeZone, backfill, structureClearance, stationInterval }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let stock = TrenchTemplate.stock(metric: true)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? stock.name
        clearance = try c.decodeIfPresent(Double.self, forKey: .clearance) ?? stock.clearance
        beddingDepth = try c.decodeIfPresent(Double.self, forKey: .beddingDepth) ?? stock.beddingDepth
        bedding = try c.decodeIfPresent(TrenchLayer.self, forKey: .bedding) ?? stock.bedding
        pipeZoneCover = try c.decodeIfPresent(Double.self, forKey: .pipeZoneCover) ?? stock.pipeZoneCover
        pipeZone = try c.decodeIfPresent(TrenchLayer.self, forKey: .pipeZone) ?? stock.pipeZone
        backfill = try c.decodeIfPresent(TrenchLayer.self, forKey: .backfill) ?? stock.backfill
        structureClearance = try c.decodeIfPresent(Double.self, forKey: .structureClearance) ?? stock.structureClearance
        stationInterval = try c.decodeIfPresent(Double.self, forKey: .stationInterval) ?? stock.stationInterval
    }
}

// MARK: - Material weights

/// A common material unit weight (tons per cubic yard in foot drawings,
/// tonnes per cubic metre in metric ones) a user can pick for a trench layer
/// instead of typing it. The app keeps the user's own list; `stock` is the
/// starting set.
public struct MaterialWeight: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Tons per cubic yard (`metric == false`) or tonnes per cubic metre.
    public var weight: Double

    public init(id: UUID = UUID(), name: String, weight: Double) {
        self.id = id
        self.name = name
        self.weight = weight
    }

    /// Typical in-place unit weights; the first three match the stock
    /// template's bedding, pipe zone and backfill.
    public static func stock(metric: Bool) -> [MaterialWeight] {
        let pairs: [(String, Double, Double)] = [   // (name, t/yd³, t/m³)
            ("Crushed stone #57", 1.40, 1.66),
            ("Sand", 1.35, 1.60),
            ("Native soil, compacted", 1.50, 1.78),
            ("Gravel", 1.40, 1.66),
            ("Pea gravel", 1.35, 1.60),
            ("Topsoil", 1.10, 1.30),
            ("Clay, compacted", 1.55, 1.84),
            ("Rip rap", 1.35, 1.60),
            ("Flowable fill", 1.85, 2.20),
            ("Asphalt", 1.95, 2.32),
            ("Concrete", 2.00, 2.40),
        ]
        return pairs.map { MaterialWeight(id: PipeNetwork.stableID("material-weight|\($0.0)"), name: $0.0, weight: metric ? $0.2 : $0.1) }
    }
}
