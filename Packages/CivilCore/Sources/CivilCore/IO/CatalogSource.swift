import Foundation

/// A parts library written out plainly (JSON) for `civilstudio build-catalog` to turn into an IFC library:
/// pipe sizes as rows of numbers, and parts as stacked barrels and slabs or as solids, all in one length unit.
public struct CatalogSource: Codable, Sendable {
    public struct Pipe: Codable, Sendable {
        public var name: String
        public var service: String
        public var material: String
        public var nominal: String
        /// Inside diameter (inside width of a box or elliptical pipe).
        public var id: Double
        public var wall: Double
        public var shape: String?
        /// Inside height of a box or elliptical pipe.
        public var height: Double?
        public var n: Double?
        public var color: Int?
        public var notes: String?
        public var cost: Double?
    }
    public struct Port: Codable, Sendable {
        public var name: String
        /// "in" or "out".
        public var role: String?
        public var angle: Double
        public var depth: Double?
        public var size: String?
    }
    public struct Stack: Codable, Sendable {
        public var name: String
        /// box, cylinder, cone, slab, grate or frame.
        public var shape: String
        public var length: Double
        public var width: Double?
        public var top: Double?
        public var height: Double
        public var wall: Double?
        public var material: String?
        public var stretches: Bool?
        public var dx: Double?
        public var dy: Double?
        public var rotation: Double?
    }
    public struct Solid: Codable, Sendable {
        /// cylinder, box, cone or elbow (see `CatalogSolid.Kind`).
        public var kind: String
        public var p: [Double]
        public var q: [Double]
        public var axis: [Double]?
        public var angle: Double?
        public var r: Double?
        public var r2: Double?
        public var wall: Double?
        public var material: String?
        /// Measured from the rim in a part mounted on the pipe (see `CatalogSolid.atRim`).
        public var rim: Bool?
    }
    public struct Part: Codable, Sendable {
        public var name: String
        /// A `StructureType.Category` name such as "Fitting" or "Catch Basin".
        public var category: String
        /// IFC type class and predefined type, such as "IFCVALVETYPE.ISOLATING".
        public var ifc: String?
        /// "rim" (the default) or "pipe".
        public var mount: String?
        public var description: String?
        public var sump: Double?
        public var cost: Double?
        public var ports: [Port]?
        public var stack: [Stack]?
        public var solids: [Solid]?
    }

    public var name: String
    public var description: String?
    /// inch, foot, metre or millimetre.
    public var unit: String
    public var pipes: [Pipe]?
    public var parts: [Part]?

    public struct BuildError: Error, CustomStringConvertible {
        public var description: String
    }

    /// The library this source describes. Ids come from the library's and each entry's name, so building
    /// it again gives the same library and adding it twice to a drawing adds nothing the second time.
    public func library() throws -> CatalogLibrary {
        let metres: Double
        switch unit.lowercased() {
        case "inch", "in", "inches": metres = 0.0254
        case "foot", "ft", "feet": metres = 0.3048
        case "metre", "meter", "m": metres = 1
        case "millimetre", "millimeter", "mm": metres = 0.001
        default: throw BuildError(description: "\(name): the unit is inch, foot, metre or millimetre, not \"\(unit)\".")
        }
        var lib = CatalogLibrary(name: name, description: description ?? "", metersPerUnit: metres)
        func key(_ kind: String, _ entry: String) -> UUID { PipeNetwork.stableID("catalog|\(name)|\(kind)|\(entry)") }
        var seen: Set<String> = []
        for p in pipes ?? [] {
            guard p.id > 0, p.wall >= 0 else { throw BuildError(description: "\(name): pipe \"\(p.name)\" needs an inside diameter above 0.") }
            guard seen.insert("pipe|" + p.name).inserted else { throw BuildError(description: "\(name): two pipes are called \"\(p.name)\".") }
            var t = PipeType(id: key("pipe", p.name), name: p.name, service: p.service, material: p.material, nominalSize: p.nominal, innerDiameter: p.id, innerHeight: p.height, wallThickness: p.wall, manningN: p.n ?? 0.013, color: p.color ?? IFCReader.serviceColor(p.service), unitCost: p.cost, notes: p.notes ?? "")
            if let s = p.shape { guard let shape = PipeType.Shape.allCases.first(where: { $0.rawValue.lowercased() == s.lowercased() }) else { throw BuildError(description: "\(name): pipe \"\(p.name)\" has no shape \"\(s)\".") }; t.shape = shape }
            lib.pipes.append(t)
        }
        for p in parts ?? [] {
            guard let category = StructureType.Category.allCases.first(where: { $0.rawValue.lowercased() == p.category.lowercased() }) else {
                throw BuildError(description: "\(name): part \"\(p.name)\" has no category \"\(p.category)\". There are: " + StructureType.Category.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            guard seen.insert("part|" + p.name).inserted else { throw BuildError(description: "\(name): two parts are called \"\(p.name)\".") }
            var t = StructureType(id: key("part", p.name), name: p.name, category: category, sumpDepth: p.sump ?? 0, description: p.description ?? "", unitCost: p.cost, ifcType: p.ifc ?? IFC.typeClass(for: category))
            switch p.mount?.lowercased() {
            case "pipe"?: t.mount = .pipe
            case "rim"?, nil: t.mount = .rim
            case let other?: throw BuildError(description: "\(name): part \"\(p.name)\" is mounted at the rim or on the pipe, not \"\(other)\".")
            }
            for port in p.ports ?? [] {
                t.ports.append(StructurePort(id: key("port", p.name + "|" + port.name), name: port.name, role: port.role?.lowercased() == "out" ? .outlet : .inlet, angle: port.angle, depthBelowRim: port.depth ?? 0, pipeSize: port.size ?? ""))
            }
            for (i, s) in (p.stack ?? []).enumerated() {
                let shapes: [String: StructurePart.Shape] = ["box": .box, "cylinder": .cylinder, "cone": .cone, "slab": .slab, "grate": .grate, "frame": .frameAndCover]
                guard let shape = shapes[s.shape.lowercased()] else { throw BuildError(description: "\(name): part \"\(p.name)\" stacks a \"\(s.shape)\"; the shapes are box, cylinder, cone, slab, grate and frame.") }
                let pid = key("stack", p.name + "|\(i)|" + s.name)
                lib.structures.parts.append(StructurePart(id: pid, name: s.name, shape: shape, length: s.length, width: s.width, topDiameter: s.top ?? 0, height: s.height, wallThickness: s.wall ?? 0, material: s.material ?? "Precast concrete", stretches: s.stretches ?? false))
                t.parts.append(StructurePartPlacement(id: key("placement", p.name + "|\(i)"), partID: pid, offsetX: s.dx ?? 0, offsetY: s.dy ?? 0, rotation: s.rotation ?? 0))
            }
            for s in p.solids ?? [] {
                guard let kind = CatalogSolid.Kind(rawValue: s.kind.lowercased()), s.p.count == 3, s.q.count == 3 else { throw BuildError(description: "\(name): part \"\(p.name)\" has a solid that is not a cylinder, box, cone or elbow with two points of three numbers.") }
                let axis = s.axis ?? [0, 0, 1]
                guard axis.count == 3 else { throw BuildError(description: "\(name): part \"\(p.name)\" has an elbow whose axis is not three numbers.") }
                if kind != .box, (s.r ?? 0) <= 0 { throw BuildError(description: "\(name): part \"\(p.name)\" has a \(s.kind) with no radius.") }
                t.solids.append(CatalogSolid(kind: kind, p: Point3D(x: s.p[0], y: s.p[1], z: s.p[2]), q: Point3D(x: s.q[0], y: s.q[1], z: s.q[2]), axis: Point3D(x: axis[0], y: axis[1], z: axis[2]), angle: s.angle ?? 0, radius: s.r ?? 0, endRadius: s.r2 ?? 0, wall: s.wall ?? 0, material: s.material ?? "", atRim: s.rim ?? false))
            }
            guard !t.parts.isEmpty || !t.solids.isEmpty || category == .null else { throw BuildError(description: "\(name): part \"\(p.name)\" has no shape: give it a stack or solids.") }
            lib.structures.types.append(t)
        }
        return lib
    }
}
