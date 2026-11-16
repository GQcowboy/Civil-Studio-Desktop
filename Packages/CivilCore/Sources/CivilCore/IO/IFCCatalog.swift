import Foundation

// A parts library as an IFC4 file: every pipe size is an IfcPipeSegmentType (conduit an
// IfcCableCarrierSegmentType) and every fitting, valve, hydrant, chamber and box the IFC type class for
// what it is, each with its shape as a representation map, its sizes in property sets and its material.
// One occurrence of every type is laid out in rows on the site, so any IFC viewer shows the library as a
// sheet of parts. `IFCCatalogReader` turns such a file back into catalog entries.

/// Pipe sizes and parts that can be added to a drawing's Pipe Catalog and Structure Catalog.
public struct CatalogLibrary: Hashable, Sendable {
    public var name: String
    public var description: String
    /// Metres in one unit of the library's lengths (0.0254 when it is in inches).
    public var metersPerUnit: Double
    public var pipes: [PipeType]
    public var structures: StructureCatalog

    public init(name: String, description: String = "", metersPerUnit: Double = 1, pipes: [PipeType] = [], structures: StructureCatalog = StructureCatalog()) {
        self.name = name
        self.description = description
        self.metersPerUnit = metersPerUnit
        self.pipes = pipes
        self.structures = structures
    }

    public var isEmpty: Bool { pipes.isEmpty && structures.types.isEmpty }

    /// The library with every length in a drawing's unit.
    public func scaled(to unit: LinearUnit) -> CatalogLibrary {
        let k = metersPerUnit / unit.metersPerUnit
        var out = self
        out.metersPerUnit = unit.metersPerUnit
        guard abs(k - 1) > 1e-12 else { return out }
        for i in out.pipes.indices { out.pipes[i].innerDiameter *= k; out.pipes[i].innerHeight *= k; out.pipes[i].wallThickness *= k }
        for i in out.structures.parts.indices {
            out.structures.parts[i].length *= k; out.structures.parts[i].width *= k; out.structures.parts[i].topDiameter *= k
            out.structures.parts[i].height *= k; out.structures.parts[i].wallThickness *= k
        }
        for i in out.structures.types.indices {
            out.structures.types[i].sumpDepth *= k
            out.structures.types[i].solids = out.structures.types[i].solids.map { $0.scaled(by: k) }
            for j in out.structures.types[i].parts.indices { out.structures.types[i].parts[j].offsetX *= k; out.structures.types[i].parts[j].offsetY *= k }
            for j in out.structures.types[i].ports.indices { out.structures.types[i].ports[j].depthBelowRim *= k }
        }
        return out
    }
}

public extension Project {
    /// Adds a library's pipe sizes and parts to the drawing's catalogs, in the drawing's units. What is
    /// already there (the same id, as when the library is added twice) is left alone. Returns how many
    /// pipe sizes and parts were new.
    @discardableResult
    mutating func addCatalog(_ library: CatalogLibrary) -> (pipes: Int, parts: Int) {
        let lib = library.scaled(to: linearUnit)
        var pipes = 0, parts = 0
        for t in lib.pipes where pipeCatalog.type(id: t.id) == nil { pipeCatalog.types.append(t); pipes += 1 }
        for p in lib.structures.parts where structureCatalog.part(id: p.id) == nil { structureCatalog.parts.append(p) }
        for t in lib.structures.types where structureCatalog.type(id: t.id) == nil { structureCatalog.types.append(t); parts += 1 }
        return (pipes, parts)
    }
}

public extension IFC {
    /// Text as a STEP string: quotes doubled, and anything outside printable ASCII (a degree sign, an
    /// accent) as the \X2\ escape, which `IFCReader.decodeString` turns back.
    static func string(_ s: String) -> String {
        var out = "'"
        for u in s.unicodeScalars {
            if u == "'" { out += "''" }
            else if u == "\\" { out += "/" }
            else if u.isASCII, u.value >= 32, u.value < 127 { out.unicodeScalars.append(u) }
            else if u.value <= 0xFFFF { out += String(format: "\\X2\\%04X\\X0\\", u.value) }
            else { out += "?" }
        }
        return out + "'"
    }

    /// The UUID a 22-character IFC GUID was made from (the inverse of `guid`).
    static func uuid(fromGuid g: String) -> UUID? {
        let chars = Array(g)
        guard chars.count == 22 else { return nil }
        var bits: [UInt8] = []
        for (i, c) in chars.enumerated() {
            guard let v = guidChars.firstIndex(of: c) else { return nil }
            let n = i == 0 ? 2 : 6
            for b in (0..<n).reversed() { bits.append(UInt8((v >> b) & 1)) }
        }
        guard bits.count == 128 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<128 { bytes[i / 8] = (bytes[i / 8] << 1) | bits[i] }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The IFC type class and predefined type a structure is written as when it names none of its own.
    static func typeClass(for category: StructureType.Category) -> String {
        switch category {
        case .manhole: return "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.MANHOLE"
        case .catchBasin, .inlet, .junctionBox, .vault: return "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.INSPECTIONCHAMBER"
        case .cleanout: return "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.INSPECTIONPIT"
        case .valve: return "IFCVALVETYPE.ISOLATING"
        case .backflow: return "IFCVALVETYPE.DOUBLECHECK"
        case .indicatorPost: return "IFCVALVETYPE.USERDEFINED:Post indicator valve"
        case .hydrant: return "IFCFIRESUPPRESSIONTERMINALTYPE.FIREHYDRANT"
        case .fireConnection: return "IFCFIRESUPPRESSIONTERMINALTYPE.BREECHINGINLET"
        case .meter: return "IFCFLOWMETERTYPE.WATERMETER"
        case .fitting: return "IFCPIPEFITTINGTYPE.JUNCTION"
        case .riser: return "IFCPIPEFITTINGTYPE.TRANSITION"
        case .null: return "IFCPIPEFITTINGTYPE.NOTDEFINED"
        case .restraint: return "IFCDISCRETEACCESSORYTYPE.USERDEFINED:Joint restraint"
        case .tank: return "IFCTANKTYPE.STORAGE"
        case .interceptor: return "IFCINTERCEPTORTYPE.GREASE"
        case .pullBox: return "IFCJUNCTIONBOXTYPE.POWER"
        case .headwall: return "IFCBUILDINGELEMENTPROXYTYPE.USERDEFINED:Headwall"
        case .pad: return "IFCBUILDINGELEMENTPROXYTYPE.USERDEFINED:Equipment pad"
        case .other: return "IFCBUILDINGELEMENTPROXYTYPE.NOTDEFINED"
        }
    }

    /// The catalog category for an IFC type class and predefined type from a library that does not say.
    static func category(forTypeClass cls: String, predefined: String?, name: String) -> StructureType.Category {
        let p = predefined ?? ""
        let n = name.lowercased()
        switch cls {
        case "IFCDISTRIBUTIONCHAMBERELEMENTTYPE":
            switch p {
            case "MANHOLE": return .manhole
            case "INSPECTIONPIT": return .cleanout
            case "VALVECHAMBER": return .valve
            case "METERCHAMBER": return .meter
            default: return n.contains("catch") ? .catchBasin : (n.contains("inlet") ? .inlet : (n.contains("vault") ? .vault : .junctionBox))
            }
        case "IFCVALVETYPE":
            if p == "DOUBLECHECK" || n.contains("backflow") { return .backflow }
            return n.contains("indicator") ? .indicatorPost : .valve
        case "IFCFIRESUPPRESSIONTERMINALTYPE": return p == "BREECHINGINLET" ? .fireConnection : .hydrant
        case "IFCFLOWMETERTYPE": return .meter
        case "IFCPIPEFITTINGTYPE", "IFCCABLECARRIERFITTINGTYPE", "IFCCABLEFITTINGTYPE": return .fitting
        case "IFCTANKTYPE": return .tank
        case "IFCINTERCEPTORTYPE": return .interceptor
        case "IFCJUNCTIONBOXTYPE": return .pullBox
        case "IFCDISCRETEACCESSORYTYPE", "IFCMECHANICALFASTENERTYPE": return .restraint
        case "IFCWASTETERMINALTYPE": return .catchBasin
        default: return .other
        }
    }
}

// MARK: - Writer

public enum IFCCatalogWriter {
    /// Services whose pipe is conduit: written as cable carrier segments.
    static func isConduit(_ t: PipeType) -> Bool { ["electrical", "telecom", "communications", "power"].contains(t.service.lowercased()) }

    /// One solid of a part as an IFC swept solid in the part's axes, written through `add` (which returns
    /// the new entity's number): an extrusion, a tapered extrusion or, for an elbow, a revolved solid.
    static func emit(_ s: CatalogSolid, add: (String) -> Int) -> Int? {
        func f(_ v: Double) -> String {
            var s = String(format: "%.6f", v)
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s += "0" }
            return s == "-0.0" ? "0.0" : s
        }
        func pt(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCCARTESIANPOINT((\(f(x)),\(f(y)),\(f(z))))") }
        func dir(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCDIRECTION((\(f(x)),\(f(y)),\(f(z))))") }
        let zAxis = dir(0, 0, 1), xAxis = dir(1, 0, 0)
        func unit(_ v: (Double, Double, Double)) -> (Double, Double, Double)? {
            let l = (v.0 * v.0 + v.1 * v.1 + v.2 * v.2).squareRoot()
            return l > 1e-12 ? (v.0 / l, v.1 / l, v.2 / l) : nil
        }
        func across(_ a: (Double, Double, Double)) -> (Double, Double, Double) {
            // Any direction square to `a`.
            let c = abs(a.2) < 0.9 ? (-a.1, a.0, 0.0) : (1.0, 0.0, 0.0)
            let d = c.0 * a.0 + c.1 * a.1 + c.2 * a.2
            return unit((c.0 - a.0 * d, c.1 - a.1 * d, c.2 - a.2 * d)) ?? (1, 0, 0)
        }
        func round(_ r: Double) -> Int {
            s.wall > 0 && s.wall < r
                ? add("IFCCIRCLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(r)),\(f(s.wall)))")
                : add("IFCCIRCLEPROFILEDEF(.AREA.,$,$,\(f(r)))")
        }
        switch s.kind {
        case .cylinder, .cone:
            let d = (s.q.x - s.p.x, s.q.y - s.p.y, s.q.z - s.p.z)
            guard let a = unit(d), s.radius > 0 else { return nil }
            let depth = (d.0 * d.0 + d.1 * d.1 + d.2 * d.2).squareRoot()
            let x = across(a)
            let pos = add("IFCAXIS2PLACEMENT3D(#\(pt(s.p.x, s.p.y, s.p.z)),#\(dir(a.0, a.1, a.2)),#\(dir(x.0, x.1, x.2)))")
            if s.kind == .cone, abs(s.endRadius - s.radius) > 1e-9 {
                return add("IFCEXTRUDEDAREASOLIDTAPERED(#\(round(s.radius)),#\(pos),#\(zAxis),\(f(depth)),#\(round(max(s.endRadius, s.wall > 0 ? s.wall * 1.01 : 1e-4))))")
            }
            return add("IFCEXTRUDEDAREASOLID(#\(round(s.radius)),#\(pos),#\(zAxis),\(f(depth)))")
        case .box:
            let lo = s.bounds.min, hi = s.bounds.max
            let dx = hi.x - lo.x, dy = hi.y - lo.y, dz = hi.z - lo.z
            guard dx > 0, dy > 0, dz > 0 else { return nil }
            let profile = s.wall > 0 && 2 * s.wall < min(dx, dy)
                ? add("IFCRECTANGLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(dx)),\(f(dy)),\(f(s.wall)),$,$)")
                : add("IFCRECTANGLEPROFILEDEF(.AREA.,$,$,\(f(dx)),\(f(dy)))")
            let pos = add("IFCAXIS2PLACEMENT3D(#\(pt((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z)),#\(zAxis),#\(xAxis))")
            return add("IFCEXTRUDEDAREASOLID(#\(profile),#\(pos),#\(zAxis),\(f(dz)))")
        case .elbow:
            // Revolved about the bend's axis: the tube's section sits at the start, facing along the run.
            guard var k = unit((s.axis.x, s.axis.y, s.axis.z)), s.radius > 0, abs(s.angle) > 1e-6 else { return nil }
            if s.angle < 0 { k = (-k.0, -k.1, -k.2) }
            let v = (s.q.x - s.p.x, s.q.y - s.p.y, s.q.z - s.p.z)
            let along = v.0 * k.0 + v.1 * k.1 + v.2 * k.2
            let radial = (v.0 - k.0 * along, v.1 - k.1 * along, v.2 - k.2 * along)
            let bend = (radial.0 * radial.0 + radial.1 * radial.1 + radial.2 * radial.2).squareRoot()
            guard let r = unit(radial) else { return nil }
            let t = (k.1 * r.2 - k.2 * r.1, k.2 * r.0 - k.0 * r.2, k.0 * r.1 - k.1 * r.0)
            let pos = add("IFCAXIS2PLACEMENT3D(#\(pt(s.q.x, s.q.y, s.q.z)),#\(dir(t.0, t.1, t.2)),#\(dir(-r.0, -r.1, -r.2)))")
            let axis = add("IFCAXIS1PLACEMENT(#\(pt(bend, 0, 0)),#\(dir(0, 1, 0)))")
            return add("IFCREVOLVEDAREASOLID(#\(round(s.radius)),#\(pos),#\(axis),\(f(abs(s.angle) * .pi / 180)))")
        }
    }

    public static func write(_ lib: CatalogLibrary) -> String {
        var lines: [String] = []
        var next = 1
        @discardableResult func add(_ s: String) -> Int { let id = next; next += 1; lines.append("#\(id)=\(s);"); return id }
        func f(_ v: Double) -> String {
            var s = String(format: "%.6f", v)
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s += "0" }
            return s == "-0.0" ? "0.0" : s
        }
        func str(_ s: String) -> String { IFC.string(s) }
        func pt(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCCARTESIANPOINT((\(f(x)),\(f(y)),\(f(z))))") }
        func dir(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCDIRECTION((\(f(x)),\(f(y)),\(f(z))))") }
        func refs(_ ids: [Int]) -> String { "(" + ids.map { "#\($0)" }.joined(separator: ",") + ")" }

        let header = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('ViewDefinition [ReferenceView]','Civil Studio parts library'),'2;1');
        FILE_NAME(\(str(lib.name + ".ifc")),'\(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 0)))',(''),(''),'Civil Studio Desktop','Civil Studio Desktop','');
        FILE_SCHEMA(('IFC4'));
        ENDSEC;
        DATA;
        """
        let origin = pt(0, 0, 0)
        let zAxis = dir(0, 0, 1), xAxis = dir(1, 0, 0)
        let world = add("IFCAXIS2PLACEMENT3D(#\(origin),#\(zAxis),#\(xAxis))")
        let context = add("IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-05,#\(world),$)")
        let body = add("IFCGEOMETRICREPRESENTATIONSUBCONTEXT('Body','Model',*,*,*,*,#\(context),$,.MODEL_VIEW.,$)")
        var lengthUnit: Int
        let m = lib.metersPerUnit
        if abs(m - 1) < 1e-12 { lengthUnit = add("IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.)") }
        else if abs(m - 0.001) < 1e-12 { lengthUnit = add("IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.)") }
        else {
            let si = add("IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.)")
            let name = abs(m - 0.0254) < 1e-12 ? "INCH" : (abs(m - 0.3048) < 1e-12 ? "FOOT" : "UNIT")
            let dims = add("IFCDIMENSIONALEXPONENTS(1,0,0,0,0,0,0)")
            let mw = add("IFCMEASUREWITHUNIT(IFCLENGTHMEASURE(\(String(format: "%.12g", m))),#\(si))")
            lengthUnit = add("IFCCONVERSIONBASEDUNIT(#\(dims),.LENGTHUNIT.,\(str(name)),#\(mw))")
        }
        let angleUnit = add("IFCSIUNIT(*,.PLANEANGLEUNIT.,$,.RADIAN.)")
        let units = add("IFCUNITASSIGNMENT((#\(lengthUnit),#\(angleUnit)))")
        let project = add("IFCPROJECT('\(IFC.guid(PipeNetwork.stableID("library|" + lib.name)))',$,\(str(lib.name)),\(lib.description.isEmpty ? "$" : str(lib.description)),$,$,$,(#\(context)),#\(units))")
        let sitePlacement = add("IFCLOCALPLACEMENT($,#\(world))")
        let site = add("IFCSITE('\(IFC.guid(PipeNetwork.stableID("library site|" + lib.name)))',$,\(str(lib.name)),$,$,#\(sitePlacement),$,$,.ELEMENT.,$,$,$,$,$)")
        add("IFCRELAGGREGATES('\(IFC.guid(PipeNetwork.stableID("library aggregates|" + lib.name)))',$,$,$,#\(project),(#\(site)))")

        func label(_ s: String) -> String { "IFCLABEL(\(str(s)))" }
        func text(_ s: String) -> String { "IFCTEXT(\(str(s)))" }
        func length(_ v: Double) -> String { "IFCPOSITIVELENGTHMEASURE(\(f(max(v, 1e-6))))" }
        func real(_ v: Double) -> String { "IFCREAL(\(f(v)))" }
        func integer(_ v: Int) -> String { "IFCINTEGER(\(v))" }
        func single(_ name: String, _ value: String) -> Int { add("IFCPROPERTYSINGLEVALUE(\(str(name)),$,\(value),$)") }
        func list(_ name: String, _ values: [String]) -> Int { add("IFCPROPERTYLISTVALUE(\(str(name)),$,(\(values.map { label($0) }.joined(separator: ","))),$)") }
        func pset(_ name: String, key: String, _ props: [Int]) -> Int {
            add("IFCPROPERTYSET('\(IFC.guid(PipeNetwork.stableID("pset|\(name)|\(key)")))',$,\(str(name)),$,\(refs(props)))")
        }

        func solid(_ s: CatalogSolid) -> Int? { IFCCatalogWriter.emit(s, add: { add($0) }) }
        func describe(_ s: CatalogSolid) -> String {
            func p3(_ p: Point3D) -> String { "\(f(p.x)) \(f(p.y)) \(f(p.z))" }
            return [s.kind.rawValue, p3(s.p), p3(s.q), p3(s.axis), f(s.angle), f(s.radius), f(s.endRadius), f(s.wall), s.material, s.atRim ? "rim" : ""].joined(separator: "|")
        }

        var materials: [String: [Int]] = [:]
        var containedIn: [Int] = []
        // Rows of parts on the site: each row holds one family, set out along x.
        var rowY = 0.0
        func place(_ typeID: Int, map: Int, entity: String, name: String, predefined: String, objectType: String, at x: Double, _ y: Double? = nil, key: String) {
            let pos = add("IFCAXIS2PLACEMENT3D(#\(pt(x, y ?? rowY, 0)),#\(zAxis),#\(xAxis))")
            let local = add("IFCLOCALPLACEMENT(#\(sitePlacement),#\(pos))")
            let target = add("IFCCARTESIANTRANSFORMATIONOPERATOR3D($,$,#\(origin),1.0,$)")
            let item = add("IFCMAPPEDITEM(#\(map),#\(target))")
            let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','MappedRepresentation',(#\(item)))")
            let shape = add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))")
            let e = add("\(entity)('\(IFC.guid(PipeNetwork.stableID("occurrence|" + key)))',$,\(str(name)),$,\(objectType.isEmpty ? "$" : str(objectType)),#\(local),#\(shape),$,\(predefined))")
            add("IFCRELDEFINESBYTYPE('\(IFC.guid(PipeNetwork.stableID("typed|" + key)))',$,$,$,(#\(e)),#\(typeID))")
            containedIn.append(e)
        }

        // Pipe sizes: a stick of each, in rows by service and material.
        let k = 1 / lib.metersPerUnit
        var families: [String: [PipeType]] = [:]
        var order: [String] = []
        for t in lib.pipes { let key = t.service + "|" + t.material; if families[key] == nil { order.append(key) }; families[key, default: []].append(t) }
        for key in order {
            var x = 0.0
            var widest = 0.0
            for t in families[key] ?? [] {
                let conduit = isConduit(t)
                let stick = (conduit ? 3.048 : 6.096) * k
                let od = t.outerDiameter, oh = t.outerHeight
                let profile: Int
                switch t.shape {
                case .circular: profile = add("IFCCIRCLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(od / 2)),\(f(max(t.wallThickness, 1e-5))))")
                case .rectangular: profile = add("IFCRECTANGLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(od)),\(f(oh)),\(f(max(t.wallThickness, 1e-5))),$,$)")
                case .elliptical: profile = add("IFCELLIPSEPROFILEDEF(.AREA.,$,$,\(f(od / 2)),\(f(oh / 2)))")
                }
                // The stick runs along y, resting on z = 0.
                let pos = add("IFCAXIS2PLACEMENT3D(#\(pt(0, 0, oh / 2)),#\(dir(0, 1, 0)),#\(xAxis))")
                let item = add("IFCEXTRUDEDAREASOLID(#\(profile),#\(pos),#\(zAxis),\(f(stick)))")
                let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','SweptSolid',(#\(item)))")
                let map = add("IFCREPRESENTATIONMAP(#\(world),#\(rep))")
                let id = t.id.uuidString
                var common = [single("Reference", "IFCIDENTIFIER(\(str(t.name)))"), single("NominalDiameter", length(t.innerDiameter)), single("InnerDiameter", length(t.innerDiameter)), single("OuterDiameter", length(od))]
                if conduit { common = [single("Reference", "IFCIDENTIFIER(\(str(t.name)))"), single("NominalWidth", length(od)), single("NominalHeight", length(oh)), single("ConduitShapeType", "IFCLABEL('CIRCULAR')")] }
                var own = [single("Service", label(t.service)), single("Material", label(t.material)), single("Shape", label(t.shape.rawValue)), single("NominalSize", label(t.nominalSize)),
                           single("InnerDiameter", length(t.innerDiameter)), single("InnerHeight", length(t.innerHeight)), single("WallThickness", length(t.wallThickness)),
                           single("OuterDiameter", length(od)), single("ManningN", real(t.manningN)), single("Color", integer(t.color)), single("Notes", text(t.notes))]
                if let c = t.unitCost { own.append(single("UnitCost", real(c))) }
                let sets = [pset(conduit ? "Pset_CableCarrierSegmentTypeConduitSegment" : "Pset_PipeSegmentTypeCommon", key: id, common), pset("CivilStudio_Pipe", key: id, own)]
                let cls = conduit ? "IFCCABLECARRIERSEGMENTTYPE" : "IFCPIPESEGMENTTYPE"
                let predefined = conduit ? ".CONDUITSEGMENT." : ".RIGIDSEGMENT."
                let type = add("\(cls)('\(IFC.guid(t.id))',$,\(str(t.name)),\(t.notes.isEmpty ? "$" : str(t.notes)),$,\(refs(sets)),(#\(map)),$,\(str(t.nominalSize)),\(predefined))")
                materials[t.material, default: []].append(type)
                place(type, map: map, entity: conduit ? "IFCCABLECARRIERSEGMENT" : "IFCPIPESEGMENT", name: t.name, predefined: predefined, objectType: t.nominalSize, at: x + od / 2, key: id)
                x += od + max(od, 0.3048 * k)
                widest = max(widest, stick)
            }
            rowY -= widest + 0.6096 * k
        }

        // Parts: a row for each category, in the catalog's order of categories; the types themselves are
        // written in the library's order, so it reads back in the order it was made.
        var slots: [UUID: (x: Double, y: Double)] = [:]
        for category in StructureType.Category.allCases {
            var x = 0.0, deepest = 0.0
            for t in lib.structures.types where t.category == category {
                let fp = lib.structures.footprint(of: t)
                let half = max(fp.length, 0.1) / 2
                slots[t.id] = (x + half, rowY)
                x += 2 * half + max(half, 0.6096 * k)
                deepest = max(deepest, max(fp.width, 0.1))
            }
            if deepest > 0 { rowY -= deepest + 1.2192 * k }
        }
        do {
            for t in lib.structures.types {
                var items: [Int] = []
                var tall = 0.0
                // Stacked parts at their own heights, rim at z = 0.
                let fixed = t.parts.compactMap { lib.structures.part(id: $0.partID) }.reduce(0.0) { $0 + $1.height }
                for placed in lib.structures.stack(t, rim: 0, sump: -fixed) {
                    let part = placed.part
                    let hollow = part.wallThickness > 0 && part.shape != .slab && part.shape != .grate && part.shape != .frameAndCover
                    let bottom = Point3D(x: placed.placement.offsetX, y: placed.placement.offsetY, z: placed.bottom)
                    let top = Point3D(x: bottom.x, y: bottom.y, z: placed.top)
                    let wall = hollow ? part.wallThickness : 0
                    var s: CatalogSolid
                    if part.shape == .cone { s = .cone(from: bottom, to: top, radius: part.length / 2, endRadius: part.topDiameter / 2, wall: wall) }
                    else if part.shape.isRound { s = .cylinder(from: bottom, to: top, radius: part.length / 2, wall: wall) }
                    else { s = .box(min: Point3D(x: bottom.x - part.length / 2, y: bottom.y - part.width / 2, z: bottom.z), max: Point3D(x: bottom.x + part.length / 2, y: bottom.y + part.width / 2, z: top.z), wall: wall) }
                    s.material = part.material
                    if let i = solid(s) { items.append(i) }
                    tall = max(tall, fixed)
                }
                // In the library's own picture of a part on the pipe, the rim is where its stack starts, or a
                // metre over the top of what sits on the pipe.
                let onPipe = CatalogSolid.bounds(t.solids.filter { !$0.atRim })
                let lift = t.mount == .pipe && (fixed > 0 || t.solids.contains { $0.atRim }) ? (onPipe?.max.z ?? 0) + (fixed > 0 ? fixed : k) : 0
                for s in t.solids {
                    var s = s
                    if t.mount == .pipe, !s.atRim { s.p.z -= lift; s.q.z -= lift }
                    if let i = solid(s) { items.append(i) }
                }
                let id = t.id.uuidString
                let spec = t.ifcType ?? IFC.typeClass(for: t.category)
                let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
                let head = parts[0].split(separator: ".", maxSplits: 1).map(String.init)
                let cls = head[0].uppercased(), predefined = "." + (head.count > 1 ? head[1].uppercased() : "NOTDEFINED") + "."
                let elementType = parts.count > 1 ? parts[1] : (predefined == ".USERDEFINED." ? t.category.rawValue : "")
                var own = [single("Category", label(t.category.rawValue)), single("Mount", label(t.mount.rawValue)), single("SumpDepth", real(t.sumpDepth)), single("Description", text(t.description))]
                if let c = t.unitCost { own.append(single("UnitCost", real(c))) }
                if !t.ports.isEmpty { own.append(list("Ports", t.ports.map { [$0.name, $0.role.rawValue, f($0.angle), f($0.depthBelowRim), $0.pipeSize, $0.id.uuidString].joined(separator: "|") })) }
                if !t.parts.isEmpty {
                    own.append(list("StackedParts", t.parts.compactMap { pl in
                        guard let p = lib.structures.part(id: pl.partID) else { return nil }
                        return [p.name, p.shape.rawValue, f(p.length), f(p.width), f(p.topDiameter), f(p.height), f(p.wallThickness), p.material, p.stretches ? "stretches" : "fixed", f(pl.offsetX), f(pl.offsetY), f(pl.rotation), p.id.uuidString, pl.id.uuidString].joined(separator: "|")
                    }))
                }
                if !t.solids.isEmpty { own.append(list("Solids", t.solids.map(describe))) }
                var sets = [pset("CivilStudio_Part", key: id, own)]
                if let b = CatalogSolid.bounds(t.solids) {
                    sets.append(pset("Qto_CivilStudioEnvelope", key: id, [single("Length", length(b.max.x - b.min.x)), single("Width", length(b.max.y - b.min.y)), single("Height", length(b.max.z - b.min.z))]))
                }
                var maps = "$"
                var map: Int? = nil
                if !items.isEmpty {
                    let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','SweptSolid',\(refs(items)))")
                    map = add("IFCREPRESENTATIONMAP(#\(world),#\(rep))")
                    maps = "(#\(map!))"
                }
                let type = add("\(cls)('\(IFC.guid(t.id))',$,\(str(t.name)),\(t.description.isEmpty ? "$" : str(t.description)),$,\(refs(sets)),\(maps),$,\(elementType.isEmpty ? "$" : str(elementType)),\(predefined))")
                let material = t.solids.first(where: { !$0.material.isEmpty })?.material ?? t.parts.compactMap { lib.structures.part(id: $0.partID)?.material }.first ?? ""
                if !material.isEmpty { materials[material, default: []].append(type) }
                if let map, let slot = slots[t.id] {
                    place(type, map: map, entity: String(cls.dropLast(4)), name: t.name, predefined: predefined, objectType: elementType, at: slot.x, slot.y, key: id)
                }
            }
        }
        if !containedIn.isEmpty {
            add("IFCRELCONTAINEDINSPATIALSTRUCTURE('\(IFC.guid(PipeNetwork.stableID("library contents|" + lib.name)))',$,$,$,\(refs(containedIn)),#\(site))")
        }
        for (material, ids) in materials.sorted(by: { $0.key < $1.key }) {
            let mat = add("IFCMATERIAL(\(str(material)),$,$)")
            add("IFCRELASSOCIATESMATERIAL('\(IFC.guid(PipeNetwork.stableID("material|\(lib.name)|\(material)")))',$,$,$,\(refs(ids)),#\(mat))")
        }
        return header + "\n" + lines.joined(separator: "\n") + "\nENDSEC;\nEND-ISO-10303-21;\n"
    }
}

// MARK: - Reader

public enum IFCCatalogReader {
    public static func read(url: URL) throws -> CatalogLibrary {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw IFCReader.ReadError("Not a text file.") }
        var lib = try read(text: text)
        if lib.name.isEmpty { lib.name = url.deletingPathExtension().lastPathComponent }
        return lib
    }

    /// Every pipe segment type, conduit type and part type in an IFC file as catalog entries, in the
    /// file's own length unit. A file written by `IFCCatalogWriter` comes back as it went out; one from
    /// elsewhere gives sizes from the standard property sets and each part's shape as its bounding box.
    public static func read(text: String) throws -> CatalogLibrary {
        let ctx = try IFCReader.parse(text: text)
        var geometry = ctx
        var lib = CatalogLibrary(name: "", metersPerUnit: ctx.lengthFactor)
        for (_, e) in ctx.entities where e.type == "IFCPROJECT" || e.type == "IFCPROJECTLIBRARY" {
            lib.name = ctx.str(ctx.arg(e, 2)) ?? ""
            lib.description = ctx.str(ctx.arg(e, 3)) ?? ""
        }
        // Materials by the object they are associated with.
        var materialOf: [Int: String] = [:]
        for (_, e) in ctx.entities where e.type == "IFCRELASSOCIATESMATERIAL" {
            guard let name = IFCReader.materialName(ctx, ctx.arg(e, 5)) else { continue }
            for o in ctx.list(ctx.arg(e, 4)) { if let id = ctx.ref(o) { materialOf[id] = name } }
        }
        // A type's property sets as [set name: [property name: value]].
        func properties(_ e: IFCReader.Entity) -> [String: [String: IFCReader.Tok]] {
            var out: [String: [String: IFCReader.Tok]] = [:]
            for s in ctx.list(ctx.arg(e, 5)) {
                guard let ps = ctx.entity(s), ps.type == "IFCPROPERTYSET", let name = ctx.str(ctx.arg(ps, 2)) else { continue }
                for p in ctx.list(ctx.arg(ps, 4)) {
                    guard let pe = ctx.entity(p), let pn = ctx.str(ctx.arg(pe, 0)) else { continue }
                    if pe.type == "IFCPROPERTYSINGLEVALUE" || pe.type == "IFCPROPERTYLISTVALUE" { out[name, default: [:]][pn] = ctx.arg(pe, 2) }
                }
            }
            return out
        }
        func number(_ t: IFCReader.Tok?) -> Double? { ctx.num(t) }
        func string(_ t: IFCReader.Tok?) -> String? { ctx.str(t) }
        func strings(_ t: IFCReader.Tok?) -> [String] { ctx.list(t).compactMap { ctx.str($0) } }

        let ordered = ctx.entities.keys.sorted()
        for id in ordered {
            guard let e = ctx.entities[id], e.type.hasSuffix("TYPE"), e.args.count >= 9 else { continue }
            let name = ctx.str(ctx.arg(e, 2)) ?? e.type
            let uuid = ctx.str(ctx.arg(e, 0)).flatMap { IFC.uuid(fromGuid: $0) } ?? UUID()
            let props = properties(e)
            let predefined = ctx.enumName(e.args.last)
            let material = materialOf[id]

            if e.type == "IFCPIPESEGMENTTYPE" || e.type == "IFCCABLECARRIERSEGMENTTYPE" || e.type == "IFCDUCTSEGMENTTYPE" {
                let own = props["CivilStudio_Pipe"] ?? [:]
                let common = props["Pset_PipeSegmentTypeCommon"] ?? props["Pset_CableCarrierSegmentTypeConduitSegment"] ?? [:]
                let outer = number(own["OuterDiameter"]) ?? number(common["OuterDiameter"]) ?? number(common["NominalWidth"])
                let inner = number(own["InnerDiameter"]) ?? number(common["InnerDiameter"]) ?? number(common["NominalDiameter"])
                guard let inside = inner ?? outer.map({ $0 * 0.9 }), inside > 0 else { continue }
                let wall = number(own["WallThickness"]) ?? outer.map { max(($0 - inside) / 2, 0) } ?? inside * 0.05
                let conduit = e.type == "IFCCABLECARRIERSEGMENTTYPE"
                let service = string(own["Service"]) ?? (conduit ? "Electrical" : IFCReader.guessService(name))
                var t = PipeType(id: uuid, name: name, service: service, material: string(own["Material"]) ?? material ?? "", innerDiameter: inside, wallThickness: wall)
                t.shape = string(own["Shape"]).flatMap { PipeType.Shape(rawValue: $0) } ?? .circular
                t.innerHeight = number(own["InnerHeight"]) ?? inside
                t.nominalSize = string(own["NominalSize"]) ?? ctx.str(ctx.arg(e, 8)) ?? ""
                t.manningN = number(own["ManningN"]) ?? 0.013
                t.color = number(own["Color"]).map { Int($0) } ?? IFCReader.serviceColor(service)
                t.unitCost = number(own["UnitCost"])
                t.notes = string(own["Notes"]) ?? ctx.str(ctx.arg(e, 3)) ?? ""
                lib.pipes.append(t)
                continue
            }

            let own = props["CivilStudio_Part"]
            // Only type classes that are parts: no walls, slabs or furniture from a building model.
            let known: Set<String> = ["IFCPIPEFITTINGTYPE", "IFCVALVETYPE", "IFCFIRESUPPRESSIONTERMINALTYPE", "IFCDISTRIBUTIONCHAMBERELEMENTTYPE", "IFCFLOWMETERTYPE", "IFCTANKTYPE", "IFCINTERCEPTORTYPE",
                                      "IFCJUNCTIONBOXTYPE", "IFCDISCRETEACCESSORYTYPE", "IFCMECHANICALFASTENERTYPE", "IFCWASTETERMINALTYPE", "IFCCABLECARRIERFITTINGTYPE", "IFCCABLEFITTINGTYPE", "IFCPUMPTYPE"]
            guard own != nil || known.contains(e.type) else { continue }
            let category = string(own?["Category"]).flatMap { StructureType.Category(rawValue: $0) } ?? IFC.category(forTypeClass: e.type, predefined: predefined, name: name)
            var t = StructureType(id: uuid, name: name, category: category)
            t.description = string(own?["Description"]) ?? ctx.str(ctx.arg(e, 3)) ?? ""
            t.mount = string(own?["Mount"]).flatMap { StructureType.Mount(rawValue: $0) } ?? .rim
            t.sumpDepth = number(own?["SumpDepth"]) ?? 0
            t.unitCost = number(own?["UnitCost"])
            let elementType = ctx.str(ctx.arg(e, 8)) ?? ""
            t.ifcType = e.type + "." + (predefined ?? "NOTDEFINED") + (predefined == "USERDEFINED" && !elementType.isEmpty ? ":" + elementType : "")
            for line in strings(own?["Ports"]) {
                let c = line.components(separatedBy: "|")
                guard c.count >= 5 else { continue }
                t.ports.append(StructurePort(id: (c.count > 5 ? UUID(uuidString: c[5]) : nil) ?? PipeNetwork.stableID("port|\(uuid.uuidString)|\(c[0])"), name: c[0], role: StructurePort.Role(rawValue: c[1]) ?? .inlet, angle: Double(c[2]) ?? 0, depthBelowRim: Double(c[3]) ?? 0, pipeSize: c[4]))
            }
            for line in strings(own?["StackedParts"]) {
                let c = line.components(separatedBy: "|")
                guard c.count >= 14, let shape = StructurePart.Shape(rawValue: c[1]) else { continue }
                let pid = UUID(uuidString: c[12]) ?? PipeNetwork.stableID("part|\(uuid.uuidString)|\(c[0])")
                if lib.structures.part(id: pid) == nil {
                    lib.structures.parts.append(StructurePart(id: pid, name: c[0], shape: shape, length: Double(c[2]) ?? 0, width: Double(c[3]) ?? 0, topDiameter: Double(c[4]) ?? 0, height: Double(c[5]) ?? 0, wallThickness: Double(c[6]) ?? 0, material: c[7], stretches: c[8] == "stretches"))
                }
                t.parts.append(StructurePartPlacement(id: UUID(uuidString: c[13]) ?? UUID(), partID: pid, offsetX: Double(c[9]) ?? 0, offsetY: Double(c[10]) ?? 0, rotation: Double(c[11]) ?? 0))
            }
            for line in strings(own?["Solids"]) {
                let c = line.components(separatedBy: "|")
                guard c.count >= 9, let kind = CatalogSolid.Kind(rawValue: c[0]) else { continue }
                func p3(_ s: String) -> Point3D { let v = s.split(separator: " ").compactMap { Double($0) }; return v.count == 3 ? Point3D(x: v[0], y: v[1], z: v[2]) : Point3D(x: 0, y: 0, z: 0) }
                t.solids.append(CatalogSolid(kind: kind, p: p3(c[1]), q: p3(c[2]), axis: p3(c[3]), angle: Double(c[4]) ?? 0, radius: Double(c[5]) ?? 0, endRadius: Double(c[6]) ?? 0, wall: Double(c[7]) ?? 0, material: c[8], atRim: c.count > 9 && c[9] == "rim"))
            }
            if own == nil {
                // A library from elsewhere: the part's shape is the box its geometry fits in.
                for mapRef in ctx.list(ctx.arg(e, 6)) {
                    guard let map = ctx.entity(mapRef), map.type == "IFCREPRESENTATIONMAP", let rep = ctx.arg(map, 1) else { continue }
                    if let b = IFCReader.bbox(&geometry, rep, ctx.axis2(ctx.arg(map, 0))) {
                        t.solids.append(.box(min: Point3D(x: b.min.x, y: b.min.y, z: b.min.z), max: Point3D(x: b.max.x, y: b.max.y, z: b.max.z), material: material ?? ""))
                    }
                }
            }
            lib.structures.types.append(t)
        }
        return lib
    }
}
