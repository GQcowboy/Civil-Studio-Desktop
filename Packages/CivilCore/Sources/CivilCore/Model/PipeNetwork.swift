import Foundation

// MARK: - Pipe catalog

/// A pipe product in the Pipe Catalog: what a drawn pipe run *is*. Plan and
/// 3D draw the run at this size, and the takeoff reports by this type.
public struct PipeType: Identifiable, Hashable, Codable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case circular = "Circular", rectangular = "Rectangular", elliptical = "Elliptical"
    }

    public var id: UUID
    public var name: String
    /// Storm, Sanitary, Water, Fire, Gas, Electrical, Telecom, Irrigation…
    public var service: String
    public var material: String
    public var shape: Shape
    /// Nominal size for labels ("2\"", "450 mm").
    public var nominalSize: String
    /// Inside diameter, or inside width for rectangular/elliptical (drawing units).
    public var innerDiameter: Double
    /// Inside height for rectangular/elliptical; ignored for circular.
    public var innerHeight: Double
    public var wallThickness: Double
    public var manningN: Double
    /// AutoCAD colour index used in plan and 3D.
    public var color: Int
    public var unitCost: Double?
    public var notes: String

    public init(id: UUID = UUID(), name: String, service: String, material: String, shape: Shape = .circular, nominalSize: String = "", innerDiameter: Double, innerHeight: Double? = nil, wallThickness: Double, manningN: Double = 0.013, color: Int = 4, unitCost: Double? = nil, notes: String = "") {
        self.id = id
        self.name = name
        self.service = service
        self.material = material
        self.shape = shape
        self.nominalSize = nominalSize
        self.innerDiameter = innerDiameter
        self.innerHeight = innerHeight ?? innerDiameter
        self.wallThickness = wallThickness
        self.manningN = manningN
        self.color = color
        self.unitCost = unitCost
        self.notes = notes
    }

    public var outerDiameter: Double { innerDiameter + 2 * wallThickness }
    public var outerHeight: Double { (shape == .circular ? innerDiameter : innerHeight) + 2 * wallThickness }
    /// Rise of the inside of the pipe above the invert.
    public var insideRise: Double { shape == .circular ? innerDiameter : innerHeight }

    /// Cross-section flow area.
    public var flowArea: Double {
        switch shape {
        case .circular: return .pi * innerDiameter * innerDiameter / 4
        case .rectangular: return innerDiameter * innerHeight
        case .elliptical: return .pi * innerDiameter * innerHeight / 4
        }
    }

    public var sizeLabel: String {
        if !nominalSize.isEmpty { return nominalSize }
        return shape == .circular ? String(format: "Ø%.3f", innerDiameter) : String(format: "%.3f×%.3f", innerDiameter, innerHeight)
    }

    public static let services = ["Storm", "Sanitary", "Water", "Fire", "Gas", "Electrical", "Telecom", "Irrigation", "Other"]
}

public struct PipeCatalog: Hashable, Codable, Sendable {
    public var types: [PipeType]

    public init(types: [PipeType] = []) { self.types = types }

    public func type(id: UUID?) -> PipeType? {
        guard let id else { return nil }
        return types.first { $0.id == id }
    }

    /// A type matching an imported pipe's size and material, or nil.
    public func matching(shape: PipeType.Shape, innerDiameter: Double, innerHeight: Double? = nil, wallThickness: Double, material: String?, tolerance: Double = 1e-4) -> PipeType? {
        types.first { t in
            t.shape == shape && abs(t.innerDiameter - innerDiameter) < tolerance && abs(t.innerHeight - (innerHeight ?? innerDiameter)) < tolerance
                && abs(t.wallThickness - wallThickness) < tolerance && (material == nil || t.material.caseInsensitiveCompare(material!) == .orderedSame)
        }
    }

    /// Adds `t` unless an equivalent type exists; returns the id to reference.
    @discardableResult
    public mutating func adopt(_ t: PipeType) -> UUID {
        if let e = type(id: t.id) ?? matching(shape: t.shape, innerDiameter: t.innerDiameter, innerHeight: t.innerHeight, wallThickness: t.wallThickness, material: t.material) { return e.id }
        var t = t
        var name = t.name, k = 2
        while types.contains(where: { $0.name == name }) { name = "\(t.name) (\(k))"; k += 1 }
        t.name = name
        types.append(t)
        return t.id
    }

    /// Stock catalog: storm, sanitary, water, fire and gas sizes in the project's units.
    public static func stock(metric: Bool) -> PipeCatalog {
        var out: [PipeType] = []
        let inch = metric ? 0.0254 : 1.0 / 12.0
        let mm = metric ? 0.001 : 1.0 / 304.8
        func imperial(_ sizes: [Int], service: String, material: String, wallInch: (Int) -> Double, color: Int, n: Double = 0.013) {
            for s in sizes {
                let name = "\(s)\" \(service) \(material)"
                out.append(PipeType(id: PipeNetwork.stableID("stock|" + name), name: name, service: service, material: material, nominalSize: "\(s)\"", innerDiameter: Double(s) * inch, wallThickness: wallInch(s) * inch, manningN: n, color: color))
            }
        }
        func metricSizes(_ sizes: [Int], service: String, material: String, wallMM: (Int) -> Double, color: Int, n: Double = 0.013) {
            for s in sizes {
                let name = "\(s) mm \(service) \(material)"
                out.append(PipeType(id: PipeNetwork.stableID("stock|" + name), name: name, service: service, material: material, nominalSize: "\(s) mm", innerDiameter: Double(s) * mm, wallThickness: wallMM(s) * mm, manningN: n, color: color))
            }
        }
        if metric {
            metricSizes([300, 375, 450, 525, 600, 750, 900, 1050, 1200, 1500], service: "Storm", material: "RCP", wallMM: { Double($0) / 12 + 25 }, color: 4)
            metricSizes([150, 200, 250, 300, 375, 450], service: "Storm", material: "HDPE", wallMM: { Double($0) * 0.04 + 3 }, color: 4, n: 0.012)
            metricSizes([150, 200, 250, 300, 375], service: "Sanitary", material: "PVC SDR35", wallMM: { Double($0) / 35 + 2 }, color: 3, n: 0.010)
            metricSizes([50, 100, 150, 200, 250, 300], service: "Water", material: "PVC C900", wallMM: { Double($0) / 18 + 2 }, color: 5, n: 0.010)
            metricSizes([100, 150, 200, 250, 300, 400], service: "Water", material: "DIP", wallMM: { Double($0) / 40 + 6 }, color: 5, n: 0.012)
            metricSizes([150, 200, 250], service: "Fire", material: "DIP", wallMM: { Double($0) / 40 + 6 }, color: 1, n: 0.012)
            metricSizes([50, 100, 150], service: "Gas", material: "PE", wallMM: { Double($0) / 11 + 2 }, color: 2, n: 0.010)
        } else {
            imperial([12, 15, 18, 24, 30, 36, 42, 48, 60], service: "Storm", material: "RCP", wallInch: { Double($0) / 12 + 1 }, color: 4)
            imperial([6, 8, 10, 12, 15, 18], service: "Storm", material: "HDPE", wallInch: { Double($0) * 0.04 + 0.12 }, color: 4, n: 0.012)
            imperial([6, 8, 10, 12, 15], service: "Sanitary", material: "PVC SDR35", wallInch: { Double($0) / 35 + 0.08 }, color: 3, n: 0.010)
            imperial([2, 4, 6, 8, 10, 12], service: "Water", material: "PVC C900", wallInch: { Double($0) / 18 + 0.08 }, color: 5, n: 0.010)
            imperial([4, 6, 8, 10, 12, 16], service: "Water", material: "DIP", wallInch: { Double($0) / 40 + 0.25 }, color: 5, n: 0.012)
            imperial([6, 8, 10], service: "Fire", material: "DIP", wallInch: { Double($0) / 40 + 0.25 }, color: 1, n: 0.012)
            imperial([2, 4, 6], service: "Gas", material: "PE", wallInch: { Double($0) / 11 + 0.08 }, color: 2, n: 0.010)
        }
        return PipeCatalog(types: out)
    }
}

// MARK: - Structure catalog

/// A shape in the Structure Catalog's parts library ("made parts"): a box,
/// cylinder, cone, slab, grate or frame-and-cover that structures are built
/// from. Dimensions are outside dimensions in drawing units.
public struct StructurePart: Identifiable, Hashable, Codable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case box = "Box", cylinder = "Cylinder", cone = "Cone", slab = "Slab", grate = "Grate", frameAndCover = "Frame and Cover"
        public var isRound: Bool { self == .cylinder || self == .cone || self == .frameAndCover }
    }

    public var id: UUID
    public var name: String
    public var shape: Shape
    /// Plan length (x) for box/slab/grate; outside diameter for round shapes.
    public var length: Double
    /// Plan width (y) for box/slab/grate; ignored for round shapes.
    public var width: Double
    /// Top diameter for a cone (bottom is `length`); ignored otherwise.
    public var topDiameter: Double
    public var height: Double
    /// Wall thickness for hollow parts (box, cylinder, cone); 0 = solid.
    public var wallThickness: Double
    public var material: String
    /// The riser/barrel that stretches so the structure reaches its sump.
    public var stretches: Bool
    public var unitCost: Double?

    public init(id: UUID = UUID(), name: String, shape: Shape, length: Double, width: Double? = nil, topDiameter: Double = 0, height: Double, wallThickness: Double = 0, material: String = "Precast concrete", stretches: Bool = false, unitCost: Double? = nil) {
        self.id = id
        self.name = name
        self.shape = shape
        self.length = length
        self.width = width ?? length
        self.topDiameter = topDiameter
        self.height = height
        self.wallThickness = wallThickness
        self.material = material
        self.stretches = stretches
        self.unitCost = unitCost
    }

    /// Plan footprint (length × width, or diameter × diameter).
    public var footprint: (length: Double, width: Double) { shape.isRound ? (length, length) : (length, width) }
    public var innerLength: Double { max(length - 2 * wallThickness, 0) }
    public var innerWidth: Double { max((shape.isRound ? length : width) - 2 * wallThickness, 0) }
}

/// One part placed in a structure, top to bottom.
public struct StructurePartPlacement: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var partID: UUID
    /// Plan offset of the part from the structure centre (structure-local).
    public var offsetX: Double
    public var offsetY: Double
    /// Plan rotation of the part in degrees (structure-local).
    public var rotation: Double

    public init(id: UUID = UUID(), partID: UUID, offsetX: Double = 0, offsetY: Double = 0, rotation: Double = 0) {
        self.id = id
        self.partID = partID
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.rotation = rotation
    }
}

/// An invert the structure is built with: an inlet or outlet at an angle
/// from the structure's front, at a depth below the rim.
public struct StructurePort: Identifiable, Hashable, Codable, Sendable {
    public enum Role: String, Codable, CaseIterable, Sendable { case inlet = "In", outlet = "Out" }
    public var id: UUID
    public var name: String
    public var role: Role
    /// Degrees counter-clockwise from the structure's front (its rotation).
    public var angle: Double
    /// Default invert depth below the rim.
    public var depthBelowRim: Double
    /// Optional nominal pipe size the port is meant for (label only).
    public var pipeSize: String

    public init(id: UUID = UUID(), name: String, role: Role, angle: Double, depthBelowRim: Double, pipeSize: String = "") {
        self.id = id
        self.name = name
        self.role = role
        self.angle = angle
        self.depthBelowRim = depthBelowRim
        self.pipeSize = pipeSize
    }
}

/// A structure product ("structure group"): parts stacked from the rim down,
/// with the inverts (ports) it is built with.
public struct StructureType: Identifiable, Hashable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case catchBasin = "Catch Basin", manhole = "Manhole", inlet = "Inlet", junctionBox = "Junction Box", cleanout = "Cleanout", headwall = "Headwall", valve = "Valve", hydrant = "Hydrant", meter = "Meter", null = "Null Structure", other = "Other"
        // Catalog parts that sit on a pressure pipe, a gas line or a conduit run rather than in a drain.
        case fitting = "Fitting", backflow = "Backflow Preventer", indicatorPost = "Indicator Post", fireConnection = "Fire Department Connection", restraint = "Restraint", tank = "Tank", interceptor = "Interceptor", pullBox = "Pull Box", vault = "Vault", riser = "Riser", pad = "Equipment Pad"
    }

    /// Where a type's own origin is: at the rim (ground) with its parts hanging down from it, or on the pipe
    /// (at the invert of the lowest pipe that meets it) for a fitting or a valve that goes where the pipe goes.
    public enum Mount: String, Codable, CaseIterable, Sendable { case rim = "At the rim", pipe = "On the pipe" }

    public var id: UUID
    public var name: String
    public var category: Category
    /// Parts from the rim downwards.
    public var parts: [StructurePartPlacement]
    /// Depth of the sump below the lowest connected invert.
    public var sumpDepth: Double
    /// Inlets and outlets the structure is built with.
    public var ports: [StructurePort]
    public var description: String
    public var unitCost: Double?
    public var mount: Mount
    /// The product's own shape, for a part that is not a stack of barrels and slabs: a bend, a valve, a
    /// hydrant. In the type's axes (x to its front, y to the left, z up) from its origin (see `mount`).
    public var solids: [CatalogSolid]
    /// The IFC type class and predefined type it is written as, such as "IFCVALVETYPE.ISOLATING"; nil
    /// leaves it to the category.
    public var ifcType: String?

    public init(id: UUID = UUID(), name: String, category: Category, parts: [StructurePartPlacement] = [], sumpDepth: Double = 0, ports: [StructurePort] = [], description: String = "", unitCost: Double? = nil, mount: Mount = .rim, solids: [CatalogSolid] = [], ifcType: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.parts = parts
        self.sumpDepth = sumpDepth
        self.ports = ports
        self.description = description
        self.unitCost = unitCost
        self.mount = mount
        self.solids = solids
        self.ifcType = ifcType
    }

    public var inlets: [StructurePort] { ports.filter { $0.role == .inlet } }
    public var outlets: [StructurePort] { ports.filter { $0.role == .outlet } }
}

extension StructureType: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, category, parts, sumpDepth, ports, description, unitCost, mount, solids, ifcType }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decode(Category.self, forKey: .category)
        parts = try c.decodeIfPresent([StructurePartPlacement].self, forKey: .parts) ?? []
        sumpDepth = try c.decodeIfPresent(Double.self, forKey: .sumpDepth) ?? 0
        ports = try c.decodeIfPresent([StructurePort].self, forKey: .ports) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        unitCost = try c.decodeIfPresent(Double.self, forKey: .unitCost)
        mount = try c.decodeIfPresent(Mount.self, forKey: .mount) ?? .rim
        solids = try c.decodeIfPresent([CatalogSolid].self, forKey: .solids) ?? []
        ifcType = try c.decodeIfPresent(String.self, forKey: .ifcType)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(category, forKey: .category)
        try c.encode(parts, forKey: .parts); try c.encode(sumpDepth, forKey: .sumpDepth); try c.encode(ports, forKey: .ports)
        try c.encode(description, forKey: .description); try c.encodeIfPresent(unitCost, forKey: .unitCost)
        // Written only when used, so a drawing without catalog parts is the file it always was.
        if mount != .rim { try c.encode(mount, forKey: .mount) }
        if !solids.isEmpty { try c.encode(solids, forKey: .solids) }
        try c.encodeIfPresent(ifcType, forKey: .ifcType)
    }
}

/// A part resolved against the catalog with its vertical extent in a built
/// structure (elevations, rim at the top).
public struct PlacedStructurePart: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var part: StructurePart
    public var placement: StructurePartPlacement
    public var top: Double
    public var bottom: Double
    public var height: Double { top - bottom }
}

public struct StructureCatalog: Hashable, Codable, Sendable {
    public var parts: [StructurePart]
    public var types: [StructureType]

    public init(parts: [StructurePart] = [], types: [StructureType] = []) {
        self.parts = parts
        self.types = types
    }

    public func part(id: UUID?) -> StructurePart? {
        guard let id else { return nil }
        return parts.first { $0.id == id }
    }

    public func type(id: UUID?) -> StructureType? {
        guard let id else { return nil }
        return types.first { $0.id == id }
    }

    /// The parts of a type stacked from `rim` down to `sump`: fixed-height parts
    /// keep their height and the stretching part takes up the rest.
    public func stack(_ type: StructureType, rim: Double, sump: Double) -> [PlacedStructurePart] {
        let resolved = type.parts.compactMap { pl in part(id: pl.partID).map { ($0, pl) } }
        guard !resolved.isEmpty else { return [] }
        let fixed = resolved.filter { !$0.0.stretches }.reduce(0.0) { $0 + $1.0.height }
        let stretchers = resolved.filter { $0.0.stretches }.count
        let spare = max(rim - sump - fixed, 0)
        let stretchHeight = stretchers > 0 ? spare / Double(stretchers) : 0
        var z = rim
        var out: [PlacedStructurePart] = []
        for (p, pl) in resolved {
            let h = p.stretches ? max(stretchHeight, 0.05) : p.height
            out.append(PlacedStructurePart(id: pl.id, part: p, placement: pl, top: z, bottom: z - h))
            z -= h
        }
        return out
    }

    /// Largest plan footprint of a type's parts and of its own shape, about its centre.
    public func footprint(of type: StructureType) -> (length: Double, width: Double, round: Bool) {
        var l = 0.0, w = 0.0, round = true
        for pl in type.parts {
            guard let p = part(id: pl.partID) else { continue }
            var f = (length: p.footprint.length, width: p.footprint.width)
            if !p.shape.isRound, pl.rotation != 0 {
                // A part the catalog turns (a headwall set square to its pipe) takes up its turned size.
                let a = pl.rotation * .pi / 180
                f = (abs(f.length * cos(a)) + abs(f.width * sin(a)), abs(f.length * sin(a)) + abs(f.width * cos(a)))
            }
            l = max(l, f.length + 2 * abs(pl.offsetX)); w = max(w, f.width + 2 * abs(pl.offsetY))
            if !p.shape.isRound { round = false }
        }
        if let b = CatalogSolid.bounds(type.solids) {
            l = max(l, 2 * max(abs(b.min.x), abs(b.max.x))); w = max(w, 2 * max(abs(b.min.y), abs(b.max.y)))
            round = false
        }
        return (l, w, round)
    }

    /// The elevation of a type's origin in a structure with this rim and sump (see `StructureType.mount`).
    public func originElevation(of type: StructureType, rim: Double, sump: Double) -> Double {
        type.mount == .pipe ? sump + type.sumpDepth : rim
    }

    /// The top and bottom of everything a structure of this type is made of: its stacked parts and its
    /// own shape. A buried fitting stops well below the rim; a hydrant stands above it.
    public func extent(of type: StructureType, rim: Double, sump: Double) -> (top: Double, bottom: Double) {
        var top = -Double.infinity, bottom = Double.infinity
        for p in stack(type, rim: rim, sump: sump) { top = max(top, p.top); bottom = min(bottom, p.bottom) }
        for atRim in [false, true] {
            guard let b = CatalogSolid.bounds(type.solids.filter { $0.atRim == atRim }) else { continue }
            let z = atRim ? rim : originElevation(of: type, rim: rim, sump: sump)
            top = max(top, z + b.max.z); bottom = min(bottom, z + b.min.z)
        }
        return top.isFinite ? (top, bottom) : (rim, sump)
    }

    /// Stable ids so migrated and imported networks can reference the stock types.
    public enum Stock {
        public static let manhole = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000001")!
        public static let catchBasin = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000002")!
        public static let headwall = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000003")!
        public static let null = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000004")!
        public static let cleanout = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000005")!
        public static let inlet = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000006")!
        public static let valveBox = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000007")!
        public static let hydrant = UUID(uuidString: "C1A7E000-0000-4000-8000-000000000008")!
        static func part(_ n: Int) -> UUID { UUID(uuidString: String(format: "C1A7E000-0000-4000-8000-0000000001%02X", n))! }
    }

    public static func stock(metric: Bool) -> StructureCatalog {
        let inch = metric ? 0.0254 : 1.0 / 12.0
        let ft = metric ? 0.3048 : 1.0
        let s = Stock.self
        let parts: [StructurePart] = [
            StructurePart(id: s.part(1), name: metric ? "600 mm grate" : "20\" grate", shape: .grate, length: metric ? 0.6 : 20 * inch, height: 2 * inch, material: "Cast iron"),
            StructurePart(id: s.part(2), name: metric ? "600×600 catch basin" : "24×24 catch basin", shape: .box, length: metric ? 0.9 : 3 * ft, height: 3 * ft, wallThickness: metric ? 0.15 : 6 * inch, stretches: true),
            StructurePart(id: s.part(3), name: metric ? "900×900 base slab" : "36×36 base slab", shape: .slab, length: metric ? 0.9 : 3 * ft, height: 6 * inch),
            StructurePart(id: s.part(4), name: metric ? "600 mm frame and cover" : "24\" frame and cover", shape: .frameAndCover, length: metric ? 0.7 : 28 * inch, height: 8 * inch, material: "Cast iron"),
            StructurePart(id: s.part(5), name: metric ? "1200 mm eccentric cone" : "48\" eccentric cone", shape: .cone, length: metric ? 1.44 : 58 * inch, topDiameter: metric ? 0.76 : 30 * inch, height: 3 * ft, wallThickness: metric ? 0.12 : 5 * inch),
            StructurePart(id: s.part(6), name: metric ? "1200 mm riser" : "48\" riser", shape: .cylinder, length: metric ? 1.44 : 58 * inch, height: 4 * ft, wallThickness: metric ? 0.12 : 5 * inch, stretches: true),
            StructurePart(id: s.part(7), name: metric ? "1400 mm base" : "54\" base", shape: .cylinder, length: metric ? 1.6 : 64 * inch, height: 8 * inch),
            StructurePart(id: s.part(8), name: metric ? "Headwall 1.8 m" : "Headwall 6 ft", shape: .box, length: metric ? 1.8 : 6 * ft, width: metric ? 0.3 : 1 * ft, height: 4 * ft, material: "Cast-in-place concrete"),
            StructurePart(id: s.part(9), name: metric ? "150 mm cleanout riser" : "6\" cleanout riser", shape: .cylinder, length: metric ? 0.17 : 6.6 * inch, height: 3 * ft, wallThickness: metric ? 0.006 : 0.25 * inch, material: "PVC", stretches: true),
            StructurePart(id: s.part(10), name: metric ? "150 mm cleanout cap" : "6\" cleanout cap", shape: .frameAndCover, length: metric ? 0.2 : 8 * inch, height: 1 * inch, material: "Cast iron"),
            StructurePart(id: s.part(11), name: metric ? "Curb inlet 1.5 m" : "Curb inlet 5 ft", shape: .box, length: metric ? 1.5 : 5 * ft, width: metric ? 0.9 : 3 * ft, height: 3 * ft, wallThickness: metric ? 0.15 : 6 * inch, stretches: true),
            StructurePart(id: s.part(12), name: metric ? "Inlet top slab" : "Inlet top slab", shape: .slab, length: metric ? 1.5 : 5 * ft, width: metric ? 0.9 : 3 * ft, height: 6 * inch),
            StructurePart(id: s.part(13), name: metric ? "Valve box" : "Valve box", shape: .cylinder, length: metric ? 0.25 : 10 * inch, height: 3 * ft, wallThickness: metric ? 0.01 : 0.4 * inch, material: "Cast iron", stretches: true),
            StructurePart(id: s.part(14), name: metric ? "Hydrant" : "Hydrant", shape: .cylinder, length: metric ? 0.2 : 8 * inch, height: 3 * ft, material: "Cast iron"),
        ]
        // Placement ids are stable too, so an untouched catalog equals `stock` again.
        func pl(_ t: String, _ n: Int, turned: Double = 0) -> StructurePartPlacement { StructurePartPlacement(id: PipeNetwork.stableID("stock|\(t)|\(n)"), partID: s.part(n), rotation: turned) }
        func port(_ t: String, _ name: String, _ role: StructurePort.Role, _ angle: Double, _ depth: Double) -> StructurePort {
            StructurePort(id: PipeNetwork.stableID("stock|port|\(t)|\(name)"), name: name, role: role, angle: angle, depthBelowRim: depth)
        }
        let d1 = metric ? 1.2 : 4 * ft, d2 = metric ? 1.8 : 6 * ft
        let types: [StructureType] = [
            StructureType(id: s.catchBasin, name: metric ? "600×600 catch basin, 600 grate" : "24×24 catch basin, 20\" grate", category: .catchBasin, parts: [pl("cb", 1), pl("cb", 2), pl("cb", 3)], sumpDepth: metric ? 0.3 : 1 * ft, ports: [port("cb", "Out", .outlet, 0, d1), port("cb", "In", .inlet, 180, d1)]),
            StructureType(id: s.manhole, name: metric ? "1200 mm manhole" : "48\" manhole", category: .manhole, parts: [pl("mh", 4), pl("mh", 5), pl("mh", 6), pl("mh", 7)], sumpDepth: metric ? 0.3 : 1 * ft, ports: [port("mh", "Out", .outlet, 0, d2), port("mh", "In 1", .inlet, 180, d2 - (metric ? 0.05 : 0.17)), port("mh", "In 2", .inlet, 90, d2 - (metric ? 0.05 : 0.17))]),
            StructureType(id: s.inlet, name: metric ? "Curb inlet 1.5 m" : "Curb inlet 5 ft", category: .inlet, parts: [pl("in", 12), pl("in", 11), pl("in", 3)], sumpDepth: metric ? 0.15 : 0.5 * ft, ports: [port("in", "Out", .outlet, 0, d1)]),
            StructureType(id: s.headwall, name: metric ? "Headwall 1.8 m" : "Headwall 6 ft", category: .headwall, parts: [pl("hw", 8, turned: 90)], ports: [port("hw", "In", .inlet, 180, metric ? 0.9 : 3 * ft)]),
            StructureType(id: s.cleanout, name: metric ? "150 mm cleanout" : "6\" cleanout", category: .cleanout, parts: [pl("co", 10), pl("co", 9)], ports: [port("co", "Out", .outlet, 0, d1), port("co", "In", .inlet, 180, d1)]),
            StructureType(id: s.valveBox, name: "Valve box", category: .valve, parts: [pl("vb", 13)]),
            StructureType(id: s.hydrant, name: "Hydrant", category: .hydrant, parts: [pl("hy", 14)]),
            StructureType(id: s.null, name: "Null structure (bend)", category: .null, parts: []),
        ]
        return StructureCatalog(parts: parts, types: types)
    }

    /// Adds any stock part or type that `ids` reference but this catalog lacks.
    public mutating func ensureStock(typeIDs: Set<UUID>, metric: Bool) {
        let stock = StructureCatalog.stock(metric: metric)
        for id in typeIDs where type(id: id) == nil {
            guard let t = stock.type(id: id) else { continue }
            types.append(t)
            for pl in t.parts where part(id: pl.partID) == nil { if let p = stock.part(id: pl.partID) { parts.append(p) } }
        }
    }
}

// MARK: - Network objects

/// A pipe drawn as a 3D polyline (like a superline): plan vertices with the
/// pipe invert elevation at each one. Flow runs from the first vertex to the last.
public struct PipeRun: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var pipeTypeID: UUID
    public var points: [Point3D]
    public var description: String

    public init(id: UUID = UUID(), name: String, pipeTypeID: UUID, points: [Point3D] = [], description: String = "") {
        self.id = id
        self.name = name
        self.pipeTypeID = pipeTypeID
        self.points = points
        self.description = description
    }

    public var length: Double { PolygonGeometry.perimeter(points.map(\.plan), closed: false) }
    public var slopeLength: Double {
        guard points.count >= 2 else { return 0 }
        return (1..<points.count).reduce(0.0) { acc, i in
            let a = points[i - 1], b = points[i]
            let d = a.plan.distance(to: b.plan), dz = b.z - a.z
            return acc + (d * d + dz * dz).squareRoot()
        }
    }
    public var bounds: Bounds2D? { Bounds2D(points: points.map(\.plan)) }

    /// Slope of each segment in percent, positive when falling in the flow direction.
    public func slopes() -> [Double] {
        guard points.count >= 2 else { return [] }
        return (1..<points.count).map { i in
            let d = points[i - 1].plan.distance(to: points[i].plan)
            return d > 1e-9 ? (points[i - 1].z - points[i].z) / d * 100 : 0
        }
    }

    /// The run as a superline, so the Elevation Editor and SuperlineEditing apply.
    public var asFeatureLine: FeatureLine { FeatureLine(id: id, name: name, points: points, closed: false, style: "Pipe Run") }

    /// Index of the vertex at `p`, if any.
    public func vertexIndex(at p: Point2D, tolerance: Double = 1e-3) -> Int? {
        points.firstIndex { $0.plan.distance(to: p) <= tolerance }
    }

    /// Inserts a vertex on the nearest segment to `p` (interpolated invert);
    /// returns its index, or the existing vertex index when `p` sits on one.
    @discardableResult
    public mutating func insertVertex(near p: Point2D, tolerance: Double = 1e-3) -> Int? {
        if let i = vertexIndex(at: p, tolerance: tolerance) { return i }
        guard points.count >= 2 else { return nil }
        var best: (Int, Double, Double)? = nil   // segment, t, distance
        for i in 1..<points.count {
            let a = points[i - 1].plan, b = points[i].plan
            let ab = b - a
            let len2 = ab.dx * ab.dx + ab.dy * ab.dy
            guard len2 > 1e-18 else { continue }
            let t = max(0, min(1, ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2))
            let q = a + ab * t
            let d = q.distance(to: p)
            if best == nil || d < best!.2 { best = (i, t, d) }
        }
        guard let (i, t, _) = best else { return nil }
        let a = points[i - 1], b = points[i]
        let q = a.plan + (b.plan - a.plan) * t
        points.insert(Point3D(x: q.x, y: q.y, z: a.z + (b.z - a.z) * t), at: i)
        return i
    }
}

/// A node of the network: a structure from the Structure Catalog placed in plan.
public struct NetworkStructure: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var structureTypeID: UUID
    public var location: Point2D
    public var rimElevation: Double
    /// Plan rotation in degrees, counter-clockwise from east: the part's "front".
    public var rotation: Double
    /// Explicit sump; nil = lowest connected invert minus the type's sump depth.
    public var sumpOverride: Double?
    /// Port inverts set on this structure (absolute elevations), keyed by port id.
    public var portInverts: [UUID: Double]
    public var description: String

    public init(id: UUID = UUID(), name: String, structureTypeID: UUID, location: Point2D, rimElevation: Double, rotation: Double = 0, sumpOverride: Double? = nil, portInverts: [UUID: Double] = [:], description: String = "") {
        self.id = id
        self.name = name
        self.structureTypeID = structureTypeID
        self.location = location
        self.rimElevation = rimElevation
        self.rotation = rotation
        self.sumpOverride = sumpOverride
        self.portInverts = portInverts
        self.description = description
    }

    private enum CodingKeys: String, CodingKey { case id, name, structureTypeID, location, rimElevation, rotation, sumpOverride, portInverts, description }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        structureTypeID = try c.decode(UUID.self, forKey: .structureTypeID)
        location = try c.decode(Point2D.self, forKey: .location)
        rimElevation = try c.decode(Double.self, forKey: .rimElevation)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        sumpOverride = try c.decodeIfPresent(Double.self, forKey: .sumpOverride)
        portInverts = try c.decodeIfPresent([UUID: Double].self, forKey: .portInverts) ?? [:]
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }

    /// The invert of a port on this structure: set here, else rim minus the type's depth.
    public func invert(of port: StructurePort) -> Double { portInverts[port.id] ?? (rimElevation - port.depthBelowRim) }
}

/// A port of a placed structure with the pipe run (if any) that uses it.
public struct PortAssignment: Identifiable, Sendable {
    public var id: UUID { port.id }
    public var port: StructurePort
    public var invert: Double
    public var connection: PipeConnection?
}

/// How a pipe run meets a structure.
public struct PipeConnection: Hashable, Sendable {
    public enum Role: String, Sendable { case inlet = "In", outlet = "Out", through = "Through" }
    public var runID: UUID
    public var vertexIndex: Int
    public var role: Role
    public var invert: Double
    /// Bearing of the pipe leaving the structure (or arriving, for an inlet), degrees CCW from east.
    public var bearing: Double
    /// Angle of entrance relative to the structure's rotation, 0–360.
    public var entranceAngle: Double
}

/// Mirrors `Network` (`AeccNetwork.dbx`): pipe runs and structures with a
/// reference surface (rims, default cover) and reference alignment (profile).
public struct PipeNetwork: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var runs: [PipeRun]
    public var structures: [NetworkStructure]
    public var referenceSurfaceID: UUID?
    public var referenceAlignmentID: UUID?
    /// Default depth of the pipe crown below the surface for new run vertices.
    public var defaultCover: Double
    /// The trench template applied to the runs (Trench Template sheet); nil until one is saved.
    public var trenchTemplate: TrenchTemplate?
    /// Pipe types that an import or migration needs in the project catalog.
    public var pendingPipeTypes: [PipeType] = []
    /// Structure parts and types an import needs in the project catalog.
    public var pendingParts: [StructurePart] = []
    public var pendingStructureTypes: [StructureType] = []

    public init(id: UUID = UUID(), name: String, description: String = "", runs: [PipeRun] = [], structures: [NetworkStructure] = [], referenceSurfaceID: UUID? = nil, referenceAlignmentID: UUID? = nil, defaultCover: Double = 1) {
        self.id = id
        self.name = name
        self.description = description
        self.runs = runs
        self.structures = structures
        self.referenceSurfaceID = referenceSurfaceID
        self.referenceAlignmentID = referenceAlignmentID
        self.defaultCover = defaultCover
    }

    public func run(id: UUID?) -> PipeRun? {
        guard let id else { return nil }
        return runs.first { $0.id == id }
    }

    public func structure(id: UUID?) -> NetworkStructure? {
        guard let id else { return nil }
        return structures.first { $0.id == id }
    }

    public func structure(at p: Point2D, tolerance: Double = 1e-3) -> NetworkStructure? {
        structures.first { $0.location.distance(to: p) <= tolerance }
    }

    public var bounds: Bounds2D? {
        var b: Bounds2D? = Bounds2D(points: structures.map(\.location))
        for r in runs { b = Bounds2D.union(b, r.bounds) }
        return b
    }

    public static let connectionTolerance = 1e-3

    /// Every run vertex that sits on the structure.
    public func connections(at structureID: UUID) -> [PipeConnection] {
        guard let s = structure(id: structureID) else { return [] }
        var out: [PipeConnection] = []
        for r in runs {
            for (i, p) in r.points.enumerated() where p.plan.distance(to: s.location) <= PipeNetwork.connectionTolerance {
                let role: PipeConnection.Role = i == 0 ? .outlet : (i == r.points.count - 1 ? .inlet : .through)
                let other: Point2D? = role == .inlet ? r.points[i - 1].plan : (i + 1 < r.points.count ? r.points[i + 1].plan : nil)
                let bearing = other.map { ($0 - s.location).angle * 180 / .pi } ?? 0
                var entrance = (bearing - s.rotation).truncatingRemainder(dividingBy: 360)
                if entrance < 0 { entrance += 360 }
                out.append(PipeConnection(runID: r.id, vertexIndex: i, role: role, invert: p.z, bearing: bearing < 0 ? bearing + 360 : bearing, entranceAngle: entrance))
            }
        }
        return out
    }

    /// Matches the structure's ports to the pipes meeting it: same role (a
    /// pass-through vertex can take either), closest entrance angle first.
    /// Pipes without a matching port come last with no port.
    public func portAssignments(at structureID: UUID, catalog: StructureCatalog) -> (ports: [PortAssignment], unassigned: [PipeConnection]) {
        guard let s = structure(id: structureID) else { return ([], []) }
        let ports = catalog.type(id: s.structureTypeID)?.ports ?? []
        var remaining = connections(at: structureID)
        var out: [PortAssignment] = ports.map { PortAssignment(port: $0, invert: s.invert(of: $0), connection: nil) }
        func angleDiff(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: 360); return min(d, 360 - d) }
        // Best pairs first, across all ports.
        var pairs: [(pi: Int, ci: Int, d: Double)] = []
        for (pi, pa) in out.enumerated() {
            for (ci, c) in remaining.enumerated() {
                let roleOK = c.role == .through || (c.role == .inlet && pa.port.role == .inlet) || (c.role == .outlet && pa.port.role == .outlet)
                if roleOK { pairs.append((pi, ci, angleDiff(pa.port.angle, c.entranceAngle))) }
            }
        }
        pairs.sort { $0.d < $1.d }
        var usedPorts = Set<Int>(), usedConns = Set<Int>()
        for p in pairs where !usedPorts.contains(p.pi) && !usedConns.contains(p.ci) {
            out[p.pi].connection = remaining[p.ci]
            out[p.pi].invert = remaining[p.ci].invert
            usedPorts.insert(p.pi); usedConns.insert(p.ci)
        }
        remaining = remaining.enumerated().filter { !usedConns.contains($0.offset) }.map(\.element)
        return (out, remaining)
    }

    /// Sets a port's invert on the structure and on the pipe vertex using it.
    public mutating func setPortInvert(structure structureID: UUID, port: StructurePort, to z: Double, catalog: StructureCatalog) {
        guard let si = structures.firstIndex(where: { $0.id == structureID }) else { return }
        structures[si].portInverts[port.id] = z
        if let c = portAssignments(at: structureID, catalog: catalog).ports.first(where: { $0.port.id == port.id })?.connection,
           let ri = runs.firstIndex(where: { $0.id == c.runID }), c.vertexIndex < runs[ri].points.count {
            runs[ri].points[c.vertexIndex].z = z
        }
    }

    /// Sump elevation: the override, else lowest invert minus sump depth, else
    /// a nominal depth below the rim.
    public func sumpElevation(of s: NetworkStructure, catalog: StructureCatalog) -> Double {
        if let o = s.sumpOverride { return o }
        let depth = catalog.type(id: s.structureTypeID)?.sumpDepth ?? 0
        var inverts = connections(at: s.id).map(\.invert)
        if inverts.isEmpty, let t = catalog.type(id: s.structureTypeID) { inverts = t.ports.map { s.invert(of: $0) } }
        if let low = inverts.min() { return low - depth }
        return s.rimElevation - max(depth, 1) - 1
    }

    /// Moves a structure and every run vertex sitting on it.
    public mutating func moveStructure(_ id: UUID, to p: Point2D) {
        guard let i = structures.firstIndex(where: { $0.id == id }) else { return }
        let old = structures[i].location
        structures[i].location = p
        for ri in runs.indices { for vi in runs[ri].points.indices where runs[ri].points[vi].plan.distance(to: old) <= PipeNetwork.connectionTolerance { runs[ri].points[vi].x = p.x; runs[ri].points[vi].y = p.y } }
    }

    /// Moves one run vertex and any structure sitting on it.
    public mutating func moveVertex(run runID: UUID, index: Int, to p: Point2D) {
        guard let ri = runs.firstIndex(where: { $0.id == runID }), index < runs[ri].points.count else { return }
        let old = runs[ri].points[index].plan
        runs[ri].points[index].x = p.x; runs[ri].points[index].y = p.y
        for si in structures.indices where structures[si].location.distance(to: old) <= PipeNetwork.connectionTolerance { structures[si].location = p }
    }

    public mutating func removeStructure(_ id: UUID) { structures.removeAll { $0.id == id } }
    public mutating func removeRun(_ id: UUID) { runs.removeAll { $0.id == id } }

    public func uniqueRunName(_ base: String = "Pipe") -> String {
        var n = runs.count + 1
        while runs.contains(where: { $0.name == "\(base) - (\(n))" }) { n += 1 }
        return "\(base) - (\(n))"
    }

    public func uniqueStructureName(_ base: String = "Structure") -> String {
        var n = structures.count + 1
        while structures.contains(where: { $0.name == "\(base) - (\(n))" }) { n += 1 }
        return "\(base) - (\(n))"
    }
}

// MARK: Codable with migration from the structure-to-structure format

extension PipeNetwork: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, description, runs, structures, referenceSurfaceID, referenceAlignmentID, defaultCover, trenchTemplate
        // Format 3 and earlier.
        case pipes, defaults
    }

    private struct LegacyStructure: Decodable {
        var id: UUID; var name: String; var kind: String; var location: Point2D; var rimElevation: Double; var sumpElevation: Double; var diameter: Double
    }
    private struct LegacyPipe: Decodable {
        var id: UUID; var name: String; var startStructureID: UUID; var endStructureID: UUID; var innerDiameter: Double; var wallThickness: Double; var startInvert: Double; var endInvert: Double; var material: String
    }
    private struct LegacyDefaults: Decodable { var minimumCover: Double? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        referenceSurfaceID = try c.decodeIfPresent(UUID.self, forKey: .referenceSurfaceID)
        referenceAlignmentID = try c.decodeIfPresent(UUID.self, forKey: .referenceAlignmentID)
        if c.contains(.runs) {
            runs = try c.decode([PipeRun].self, forKey: .runs)
            structures = try c.decodeIfPresent([NetworkStructure].self, forKey: .structures) ?? []
            defaultCover = try c.decodeIfPresent(Double.self, forKey: .defaultCover) ?? 1
            trenchTemplate = try c.decodeIfPresent(TrenchTemplate.self, forKey: .trenchTemplate)
        } else {
            let ls = try c.decodeIfPresent([LegacyStructure].self, forKey: .structures) ?? []
            let lp = try c.decodeIfPresent([LegacyPipe].self, forKey: .pipes) ?? []
            defaultCover = try c.decodeIfPresent(LegacyDefaults.self, forKey: .defaults)?.minimumCover ?? 1
            let m = PipeNetwork.migrate(structures: ls.map { ($0.id, $0.name, $0.kind, $0.location, $0.rimElevation, $0.sumpElevation) },
                                        pipes: lp.map { ($0.id, $0.name, $0.startStructureID, $0.endStructureID, $0.innerDiameter, $0.wallThickness, $0.startInvert, $0.endInvert, $0.material) })
            runs = m.runs; structures = m.structures; pendingPipeTypes = m.types
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(runs, forKey: .runs)
        try c.encode(structures, forKey: .structures)
        try c.encodeIfPresent(referenceSurfaceID, forKey: .referenceSurfaceID)
        try c.encodeIfPresent(referenceAlignmentID, forKey: .referenceAlignmentID)
        try c.encode(defaultCover, forKey: .defaultCover)
        try c.encodeIfPresent(trenchTemplate, forKey: .trenchTemplate)
    }

    /// Converts structure-to-structure pipes (format 3 documents, LandXML) into
    /// runs between structure locations plus the pipe types they need.
    public static func migrate(structures: [(id: UUID, name: String, kind: String, location: Point2D, rim: Double, sump: Double)],
                               pipes: [(id: UUID, name: String, start: UUID, end: UUID, innerDiameter: Double, wall: Double, startInvert: Double, endInvert: Double, material: String)])
        -> (runs: [PipeRun], structures: [NetworkStructure], types: [PipeType]) {
        var types: [PipeType] = []
        func typeID(d: Double, w: Double, material: String) -> UUID {
            if let t = types.first(where: { abs($0.innerDiameter - d) < 1e-6 && abs($0.wallThickness - w) < 1e-6 && $0.material == material }) { return t.id }
            let key = String(format: "%.6f|%.6f|%@", d, w, material)
            let t = PipeType(id: PipeNetwork.stableID(key), name: String(format: "Ø%.3g %@", d, material), service: "Storm", material: material, nominalSize: "", innerDiameter: d, wallThickness: w)
            types.append(t)
            return t.id
        }
        let byID = Dictionary(uniqueKeysWithValues: structures.map { ($0.id, $0) })
        var runs: [PipeRun] = []
        for p in pipes {
            guard let a = byID[p.start], let b = byID[p.end] else { continue }
            runs.append(PipeRun(id: p.id, name: p.name, pipeTypeID: typeID(d: p.innerDiameter, w: p.wall, material: p.material),
                                points: [Point3D(x: a.location.x, y: a.location.y, z: p.startInvert), Point3D(x: b.location.x, y: b.location.y, z: p.endInvert)]))
        }
        let out = structures.map { s -> NetworkStructure in
            let tid: UUID
            switch s.kind {
            case "Rectangular Structure", "catchBasin": tid = StructureCatalog.Stock.catchBasin
            case "Headwall", "headwall": tid = StructureCatalog.Stock.headwall
            case "Null Structure", "null": tid = StructureCatalog.Stock.null
            default: tid = StructureCatalog.Stock.manhole
            }
            return NetworkStructure(id: s.id, name: s.name, structureTypeID: tid, location: s.location, rimElevation: s.rim, sumpOverride: s.sump)
        }
        return (runs, out, types)
    }

    /// A UUID derived from a string (same input, same id) for migrated catalog entries.
    public static func stableID(_ key: String) -> UUID {
        var h1: UInt64 = 0xcbf29ce484222325, h2: UInt64 = 0x84222325cbf29ce4
        for b in key.utf8 { h1 = (h1 ^ UInt64(b)) &* 0x100000001b3; h2 = (h2 &+ UInt64(b)) &* 0x9E3779B97F4A7C15 }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { bytes[i] = UInt8((h1 >> (8 * UInt64(i))) & 0xff); bytes[8 + i] = UInt8((h2 >> (8 * UInt64(i))) & 0xff) }
        bytes[6] = (bytes[6] & 0x0f) | 0x40; bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

// MARK: - Geometry and reports

public enum PipeGeometry {
    /// Full-flow capacity by Manning's equation for a circular run segment
    /// (m³/s or ft³/s).
    public static func manningCapacity(type: PipeType, slopePercent s: Double, metric: Bool) -> Double? {
        guard s > 0 else { return nil }
        let area = type.flowArea
        let perimeter: Double
        switch type.shape {
        case .circular: perimeter = .pi * type.innerDiameter
        case .rectangular: perimeter = 2 * (type.innerDiameter + type.innerHeight)
        case .elliptical: perimeter = .pi * (3 * (type.innerDiameter + type.innerHeight) / 2 - (type.innerDiameter * type.innerHeight).squareRoot())
        }
        guard perimeter > 0 else { return nil }
        let r = area / perimeter
        let k = metric ? 1.0 : 1.486
        return k / type.manningN * area * pow(r, 2.0 / 3.0) * pow(s / 100, 0.5)
    }

    /// Depth of cover over the crown at each vertex of a run against a surface.
    public static func cover(_ run: PipeRun, type: PipeType, surface: SurfaceQuery) -> [Double?] {
        run.points.map { p in surface.elevation(at: p.plan).map { $0 - (p.z + type.outerHeight - type.wallThickness) } }
    }

    /// Run vertices projected onto an alignment: station/offset per vertex index.
    public static func stationOffsets(_ run: PipeRun, alignment: AlignmentGeometry) -> [(station: Double, offset: Double)?] {
        run.points.map { alignment.stationOffset(of: $0.plan).map { ($0.station, $0.offset) } }
    }

    /// Structures projected onto an alignment.
    public static func stationOffsets(_ network: PipeNetwork, alignment: AlignmentGeometry) -> [UUID: (station: Double, offset: Double)] {
        var out: [UUID: (Double, Double)] = [:]
        for s in network.structures { if let so = alignment.stationOffset(of: s.location) { out[s.id] = (so.station, so.offset) } }
        return out
    }
}

/// Quantities of everything drawn in the pipe networks, for takeoff.
public struct TakeoffReport: Sendable {
    public struct PipeLine: Identifiable, Sendable {
        public var id: UUID
        public var type: PipeType
        public var runs: Int
        public var length: Double
        public var slopeLength: Double
        public var cost: Double? { type.unitCost.map { $0 * length } }
    }
    public struct PartLine: Identifiable, Sendable {
        public var id: UUID
        public var part: StructurePart
        public var count: Int
        /// Total height of stretching parts (riser length to order).
        public var totalHeight: Double
    }
    public struct StructureLine: Identifiable, Sendable {
        public var id: UUID
        public var type: StructureType
        public var count: Int
        public var parts: [PartLine]
        public var cost: Double? { type.unitCost.map { $0 * Double(count) } }
    }

    public var networks: [String]
    public var pipes: [PipeLine]
    public var structures: [StructureLine]
    public var totalPipeLength: Double { pipes.reduce(0) { $0 + $1.length } }
    public var totalStructures: Int { structures.reduce(0) { $0 + $1.count } }

    public static func build(project p: Project, networkIDs: Set<UUID>? = nil) -> TakeoffReport {
        let nets = p.pipeNetworks.filter { networkIDs == nil || networkIDs!.contains($0.id) }
        var pipes: [UUID: PipeLine] = [:]
        var structs: [UUID: StructureLine] = [:]
        for n in nets {
            for r in n.runs {
                guard let t = p.pipeCatalog.type(id: r.pipeTypeID) else { continue }
                var line = pipes[t.id] ?? PipeLine(id: t.id, type: t, runs: 0, length: 0, slopeLength: 0)
                line.runs += 1; line.length += r.length; line.slopeLength += r.slopeLength
                pipes[t.id] = line
            }
            for s in n.structures {
                guard let t = p.structureCatalog.type(id: s.structureTypeID) else { continue }
                var line = structs[t.id] ?? StructureLine(id: t.id, type: t, count: 0, parts: [])
                line.count += 1
                let sump = n.sumpElevation(of: s, catalog: p.structureCatalog)
                for placed in p.structureCatalog.stack(t, rim: s.rimElevation, sump: sump) {
                    if let i = line.parts.firstIndex(where: { $0.id == placed.part.id }) {
                        line.parts[i].count += 1
                        if placed.part.stretches { line.parts[i].totalHeight += placed.height }
                    } else {
                        line.parts.append(PartLine(id: placed.part.id, part: placed.part, count: 1, totalHeight: placed.part.stretches ? placed.height : 0))
                    }
                }
                structs[t.id] = line
            }
        }
        let pl = pipes.values.sorted { ($0.type.service, $0.type.innerDiameter, $0.type.name) < ($1.type.service, $1.type.innerDiameter, $1.type.name) }
        let sl = structs.values.sorted { ($0.type.category.rawValue, $0.type.name) < ($1.type.category.rawValue, $1.type.name) }
        return TakeoffReport(networks: nets.map(\.name), pipes: pl, structures: sl)
    }

    /// Comma-separated text of the report.
    public func csv(unit: LinearUnit) -> String {
        func money(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "" }
        var s = "Pipes\nType,Service,Material,Size,Runs,Length (\(unit.abbreviation)),Slope length (\(unit.abbreviation)),Cost\n"
        for l in pipes {
            s += [csvField(l.type.name), csvField(l.type.service), csvField(l.type.material), csvField(l.type.sizeLabel), "\(l.runs)", String(format: "%.2f", l.length), String(format: "%.2f", l.slopeLength), money(l.cost)].joined(separator: ",") + "\n"
        }
        s += "\nStructures\nType,Category,Count,Cost\n"
        for l in structures {
            s += [csvField(l.type.name), csvField(l.type.category.rawValue), "\(l.count)", money(l.cost)].joined(separator: ",") + "\n"
            for pt in l.parts {
                // A part of the structure above: its name under Type, a stretching part's total height beside it.
                s += [csvField("  \(pt.part.name) (\(pt.part.material))"), csvField(pt.part.stretches ? String(format: "%.2f \(unit.abbreviation) total", pt.totalHeight) : ""), "\(pt.count)", ""].joined(separator: ",") + "\n"
            }
        }
        return s
    }
}
