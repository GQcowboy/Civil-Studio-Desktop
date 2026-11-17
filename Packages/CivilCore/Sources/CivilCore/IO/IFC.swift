import Foundation

// IFC4 (STEP physical file) interchange. Hardscapes go out as IfcSlab pavings, one per course of the
// pavement section, each a triangulated solid. For pipe networks: pipe runs go out as
// IfcPipeSegment extrusions with their catalog size and come back from any
// IFC that carries pipes (IfcPipeSegment / IfcPipeFitting with extruded or
// swept-disk solids) and chambers (IfcDistributionChamberElement), building
// catalog entries for the sizes and parts found.

public extension LinearUnit {
    var metersPerUnit: Double {
        switch self {
        case .meter: return 1
        case .foot: return 0.3048
        case .usSurveyFoot: return 1200.0 / 3937.0
        }
    }
}

public enum IFC {
    static let guidChars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$")

    /// The 22-character compressed form IFC uses for GUIDs.
    public static func guid(_ u: UUID = UUID()) -> String {
        let b = withUnsafeBytes(of: u.uuid) { Array($0) }
        var bits: [UInt8] = []
        for byte in b { for i in (0..<8).reversed() { bits.append((byte >> UInt8(i)) & 1) } }
        var out = ""
        var i = 0
        func take(_ n: Int) -> Int { var v = 0; for _ in 0..<n { v = v * 2 + Int(bits[i]); i += 1 }; return v }
        out.append(guidChars[take(2)])
        for _ in 0..<21 { out.append(guidChars[take(6)]) }
        return out
    }
}

// MARK: - Writer

/// How an IFC file is positioned and what unit it is written in.
public struct IFCExportOptions: Hashable, Sendable {
    public enum Position: String, CaseIterable, Identifiable, Sendable {
        /// The site is placed at its real easting and northing, so every
        /// element's world position is its drawing coordinate in any viewer.
        case drawingCoordinates = "On the drawing's coordinates"
        /// Elements sit near the file origin and the real position is given
        /// by IfcMapConversion, which georeferencing software applies and
        /// many viewers ignore.
        case mapConversion = "At a local origin, with a map conversion"
        /// Elements sit near the file origin with no georeference at all.
        case localOrigin = "At a local origin"
        public var id: String { rawValue }
    }
    public enum Units: String, CaseIterable, Identifiable, Sendable {
        case drawing = "Drawing units"
        case metres = "Metres"
        public var id: String { rawValue }
    }

    public var position: Position
    public var units: Units
    public init(position: Position = .drawingCoordinates, units: Units = .drawing) { self.position = position; self.units = units }

    /// The length unit the file is written in for a drawing in `unit`.
    public func fileUnit(for unit: LinearUnit) -> LinearUnit { units == .metres ? .meter : unit }
}

public enum IFCWriter {
    /// The corner the file's local coordinates are measured from: the lower
    /// left of the networks written (drawing units).
    public static func localOrigin(project p: Project, networkIDs: Set<UUID>? = nil, hardscapeIDs: Set<UUID>? = nil) -> Point2D {
        var b: Bounds2D? = nil
        for n in p.pipeNetworks where networkIDs == nil || networkIDs!.contains(n.id) { b = Bounds2D.union(b, n.bounds) }
        for h in p.hardscapes where hardscapeIDs == nil || hardscapeIDs!.contains(h.id) {
            if let fl = p.site(id: h.perimeter.site)?.featureLine(id: h.perimeter.line) { b = Bounds2D.union(b, fl.bounds) }
        }
        return b.map { Point2D(x: $0.minX, y: $0.minY) } ?? .zero
    }

    /// Writes the pipe networks and the hardscapes named (nil = all of them, an empty set = none).
    public static func write(project p: Project, networkIDs: Set<UUID>? = nil, hardscapeIDs: Set<UUID>? = nil, options: IFCExportOptions = IFCExportOptions()) -> String {
        let fileUnit = options.fileUnit(for: p.linearUnit)
        // Drawing units to file units.
        let k = p.linearUnit.metersPerUnit / fileUnit.metersPerUnit
        let nets = p.pipeNetworks.filter { networkIDs == nil || networkIDs!.contains($0.id) }
        var lines: [String] = []
        var next = 1
        @discardableResult func add(_ s: String) -> Int { let id = next; next += 1; lines.append("#\(id)=\(s);"); return id }
        func f(_ v: Double) -> String {
            var s = String(format: "%.6f", v)
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s += "0" }
            return s
        }
        func str(_ s: String) -> String {
            let ascii = String(s.unicodeScalars.map { $0.isASCII && $0.value >= 32 ? Character($0) : Character("?") })
            return "'" + ascii.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "''") + "'"
        }
        func pt(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCCARTESIANPOINT((\(f(x)),\(f(y)),\(f(z))))") }
        func dir(_ x: Double, _ y: Double, _ z: Double) -> Int { add("IFCDIRECTION((\(f(x)),\(f(y)),\(f(z))))") }

        // Element coordinates are written relative to the network extents, so
        // the numbers in each solid stay small (large ones lose precision in
        // single-precision viewers). Where that corner really is goes in the
        // site's placement (every viewer applies it), in IfcMapConversion
        // (georeferencing software applies it), or nowhere.
        let origin = localOrigin(project: p, networkIDs: networkIDs, hardscapeIDs: hardscapeIDs)

        let stamp = ISO8601DateFormatter().string(from: Date())
        let header = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('ViewDefinition [ReferenceView]'),'2;1');
        FILE_NAME(\(str(p.name + ".ifc")),'\(stamp)',(''),(''),'Civil Studio Desktop','Civil Studio Desktop','');
        FILE_SCHEMA(('IFC4'));
        ENDSEC;
        DATA;
        """
        let worldOrigin = pt(0, 0, 0)
        let zAxis = dir(0, 0, 1), xAxis = dir(1, 0, 0)
        let worldPlacement = add("IFCAXIS2PLACEMENT3D(#\(worldOrigin),#\(zAxis),#\(xAxis))")
        let context = add("IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-05,#\(worldPlacement),$)")
        let body = add("IFCGEOMETRICREPRESENTATIONSUBCONTEXT('Body','Model',*,*,*,*,#\(context),$,.MODEL_VIEW.,$)")
        var lengthUnit = add("IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.)")
        var areaUnit = add("IFCSIUNIT(*,.AREAUNIT.,$,.SQUARE_METRE.)")
        var volumeUnit = add("IFCSIUNIT(*,.VOLUMEUNIT.,$,.CUBIC_METRE.)")
        if fileUnit != .meter {
            // Feet as conversion-based units over the SI ones.
            let m = fileUnit.metersPerUnit
            let name = fileUnit == .usSurveyFoot ? "US SURVEY FOOT" : "FOOT"
            func converted(_ kind: String, _ unitName: String, _ measure: String, _ factor: Double, _ si: Int, _ exponent: Int) -> Int {
                let dims = add("IFCDIMENSIONALEXPONENTS(\(exponent),0,0,0,0,0,0)")
                let mw = add("IFCMEASUREWITHUNIT(\(measure)(\(String(format: "%.12g", factor))),#\(si))")
                return add("IFCCONVERSIONBASEDUNIT(#\(dims),.\(kind).,\(str(unitName)),#\(mw))")
            }
            lengthUnit = converted("LENGTHUNIT", name, "IFCLENGTHMEASURE", m, lengthUnit, 1)
            areaUnit = converted("AREAUNIT", "SQUARE " + name, "IFCAREAMEASURE", m * m, areaUnit, 2)
            volumeUnit = converted("VOLUMEUNIT", "CUBIC " + name, "IFCVOLUMEMEASURE", m * m * m, volumeUnit, 3)
        }
        let angleUnit = add("IFCSIUNIT(*,.PLANEANGLEUNIT.,$,.RADIAN.)")
        let units = add("IFCUNITASSIGNMENT((#\(lengthUnit),#\(areaUnit),#\(volumeUnit),#\(angleUnit)))")
        let project = add("IFCPROJECT('\(IFC.guid())',$,\(str(p.name)),$,$,$,$,(#\(context)),#\(units))")
        if options.position != .localOrigin {
            // The coordinate system by its catalog code and name when the drawing has one. With the site on
            // the drawing's coordinates the conversion is the identity: the file's coordinates are the map's.
            let system = CoordinateSystemCatalog.system(code: p.geoLocation?.systemCode)
            let crsName = system?.code ?? p.geoLocation.map { $0.name.isEmpty ? "Drawing coordinates" : $0.name } ?? "Drawing coordinates"
            let description = (system?.name ?? "Drawing coordinates") + " (\(fileUnit.abbreviation))"
            let crs = add("IFCPROJECTEDCRS(\(str(crsName)),\(str(description)),\(system.map { str($0.datum) } ?? "$"),$,\(system.map { str($0.kindName) } ?? "$"),$,#\(lengthUnit))")
            let shift = options.position == .mapConversion ? origin : .zero
            add("IFCMAPCONVERSION(#\(context),#\(crs),\(f(shift.x * k)),\(f(shift.y * k)),0.0,1.0,0.0,1.0)")
        }
        let siteAxes: Int
        if options.position == .drawingCoordinates {
            siteAxes = add("IFCAXIS2PLACEMENT3D(#\(pt(origin.x * k, origin.y * k, 0)),#\(zAxis),#\(xAxis))")
        } else { siteAxes = worldPlacement }
        let sitePlacement = add("IFCLOCALPLACEMENT($,#\(siteAxes))")
        let site = add("IFCSITE('\(IFC.guid())',$,'Site',$,$,#\(sitePlacement),$,$,.ELEMENT.,$,$,$,$,$)")
        add("IFCRELAGGREGATES('\(IFC.guid())',$,$,$,#\(project),(#\(site)))")

        var elements: [Int] = []
        var byMaterial: [String: [Int]] = [:]
        func label(_ s: String) -> String { "IFCLABEL(\(str(s)))" }
        func length(_ v: Double) -> String { "IFCLENGTHMEASURE(\(f(v)))" }
        func real(_ v: Double) -> String { "IFCREAL(\(f(v)))" }
        func pset(_ name: String, _ element: Int, _ props: [(String, String)]) {
            let ids = props.map { add("IFCPROPERTYSINGLEVALUE(\(str($0.0)),$,\($0.1),$)") }
            let ps = add("IFCPROPERTYSET('\(IFC.guid())',$,\(str(name)),$,(\(ids.map { "#\($0)" }.joined(separator: ","))))")
            add("IFCRELDEFINESBYPROPERTIES('\(IFC.guid())',$,$,$,(#\(element)),#\(ps))")
        }

        for n in nets {
            for r in n.runs where r.points.count >= 2 {
                guard let t = p.pipeCatalog.type(id: r.pipeTypeID) else { continue }
                let slopes = r.slopes()
                for i in 1..<r.points.count {
                    let a = r.points[i - 1], c = r.points[i]
                    let rise = t.insideRise / 2
                    let ax = (a.x - origin.x) * k, ay = (a.y - origin.y) * k, az = (a.z + rise) * k
                    let cx = (c.x - origin.x) * k, cy = (c.y - origin.y) * k, cz = (c.z + rise) * k
                    var dx = cx - ax, dy = cy - ay, dz = cz - az
                    let len = (dx * dx + dy * dy + dz * dz).squareRoot()
                    guard len > 1e-9 else { continue }
                    dx /= len; dy /= len; dz /= len
                    // A reference direction perpendicular to the axis.
                    var rx = 0.0, ry = 0.0, rz = 1.0
                    if abs(dz) < 0.9 { rx = -dy; ry = dx; rz = 0 } else { rx = 1; ry = 0; rz = 0 }
                    let rl = (rx * rx + ry * ry + rz * rz).squareRoot(); rx /= rl; ry /= rl; rz /= rl
                    let placement = add("IFCAXIS2PLACEMENT3D(#\(pt(ax, ay, az)),#\(dir(dx, dy, dz)),#\(dir(rx, ry, rz)))")
                    let local = add("IFCLOCALPLACEMENT(#\(sitePlacement),#\(placement))")
                    let profile: Int
                    switch t.shape {
                    case .circular:
                        profile = t.wallThickness > 0 && t.wallThickness < t.outerDiameter / 2
                            ? add("IFCCIRCLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(t.outerDiameter / 2 * k)),\(f(t.wallThickness * k)))")
                            : add("IFCCIRCLEPROFILEDEF(.AREA.,$,$,\(f(t.outerDiameter / 2 * k)))")
                    case .rectangular:
                        profile = t.wallThickness > 0
                            ? add("IFCRECTANGLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(t.outerDiameter * k)),\(f(t.outerHeight * k)),\(f(t.wallThickness * k)),$,$)")
                            : add("IFCRECTANGLEPROFILEDEF(.AREA.,$,$,\(f(t.outerDiameter * k)),\(f(t.outerHeight * k)))")
                    case .elliptical:
                        profile = add("IFCELLIPSEPROFILEDEF(.AREA.,$,$,\(f(t.outerDiameter / 2 * k)),\(f(t.outerHeight / 2 * k)))")
                    }
                    let solidPos = add("IFCAXIS2PLACEMENT3D(#\(pt(0, 0, 0)),$,$)")
                    let solid = add("IFCEXTRUDEDAREASOLID(#\(profile),#\(solidPos),#\(dir(0, 0, 1)),\(f(len)))")
                    let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','SweptSolid',(#\(solid)))")
                    let shape = add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))")
                    let name = r.points.count == 2 ? r.name : "\(r.name)-\(i)"
                    let e = add("IFCPIPESEGMENT('\(IFC.guid())',$,\(str(name)),\(str(r.description)),\(str(t.name)),#\(local),#\(shape),\(str(t.nominalSize)),.RIGIDSEGMENT.)")
                    elements.append(e)
                    byMaterial[t.material, default: []].append(e)
                    pset("Pset_CivilStudioPipe", e, [
                        ("Network", label(n.name)), ("PipeType", label(t.name)), ("Service", label(t.service)), ("Material", label(t.material)),
                        ("NominalSize", label(t.nominalSize)), ("Shape", label(t.shape.rawValue)),
                        ("InsideDiameter", length(t.innerDiameter * k)), ("InsideHeight", length(t.insideRise * k)), ("WallThickness", length(t.wallThickness * k)),
                        ("StartInvert", length(a.z * k)), ("EndInvert", length(c.z * k)), ("SlopePercent", real(slopes[i - 1])), ("PlanLength", length(a.plan.distance(to: c.plan) * k)),
                    ])
                }
            }
            for s in n.structures {
                guard let t = p.structureCatalog.type(id: s.structureTypeID) else { continue }
                let sump = n.sumpElevation(of: s, catalog: p.structureCatalog)
                let rot = s.rotation * .pi / 180
                let placement = add("IFCAXIS2PLACEMENT3D(#\(pt((s.location.x - origin.x) * k, (s.location.y - origin.y) * k, sump * k)),#\(dir(0, 0, 1)),#\(dir(cos(rot), sin(rot), 0)))")
                let local = add("IFCLOCALPLACEMENT(#\(sitePlacement),#\(placement))")
                var items: [Int] = []
                var partNames: [String] = []
                for placed in p.structureCatalog.stack(t, rim: s.rimElevation, sump: sump) {
                    let part = placed.part
                    let hollow = part.wallThickness > 0 && part.shape != .slab && part.shape != .grate && part.shape != .frameAndCover
                    let profile: Int
                    if part.shape.isRound {
                        let rad = part.length / 2 * k
                        profile = hollow && part.wallThickness < part.length / 2
                            ? add("IFCCIRCLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(rad)),\(f(part.wallThickness * k)))")
                            : add("IFCCIRCLEPROFILEDEF(.AREA.,$,$,\(f(rad)))")
                    } else {
                        profile = hollow
                            ? add("IFCRECTANGLEHOLLOWPROFILEDEF(.AREA.,$,$,\(f(part.length * k)),\(f(part.width * k)),\(f(part.wallThickness * k)),$,$)")
                            : add("IFCRECTANGLEPROFILEDEF(.AREA.,$,$,\(f(part.length * k)),\(f(part.width * k)))")
                    }
                    let pr = placed.placement.rotation * .pi / 180
                    let pos = add("IFCAXIS2PLACEMENT3D(#\(pt(placed.placement.offsetX * k, placed.placement.offsetY * k, (placed.bottom - sump) * k)),#\(dir(0, 0, 1)),#\(dir(cos(pr), sin(pr), 0)))")
                    items.append(add("IFCEXTRUDEDAREASOLID(#\(profile),#\(pos),#\(dir(0, 0, 1)),\(f(max(placed.height, 0.01) * k)))"))
                    partNames.append(part.name)
                }
                // The part's own shape (a bend, a valve, a hydrant), from where it sits: on the pipe or at the rim.
                for own in t.solids {
                    let z = (own.atRim || t.mount == .rim ? s.rimElevation : p.structureCatalog.originElevation(of: t, rim: s.rimElevation, sump: sump)) - sump
                    var placed = own.scaled(by: k)
                    placed.p.z += z * k; placed.q.z += z * k
                    if let item = IFCCatalogWriter.emit(placed, add: { add($0) }) { items.append(item) }
                }
                var predefined: String
                switch t.category {
                case .manhole: predefined = ".MANHOLE."
                case .catchBasin, .inlet, .junctionBox: predefined = ".INSPECTIONCHAMBER."
                case .cleanout: predefined = ".INSPECTIONPIT."
                case .valve: predefined = ".VALVECHAMBER."
                case .meter: predefined = ".METERCHAMBER."
                case .null: predefined = ".NOTDEFINED."
                default: predefined = ".USERDEFINED."
                }
                let shape: String
                if items.isEmpty { shape = "$" } else {
                    let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','SweptSolid',(\(items.map { "#\($0)" }.joined(separator: ","))))")
                    shape = "#\(add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))"))"
                }
                // A part from a library goes out as what it is (a valve, a pipe fitting, a hydrant), not as a chamber.
                var entity = "IFCDISTRIBUTIONCHAMBERELEMENT"
                if let spec = t.ifcType?.split(separator: ":").first.map(String.init) {
                    let head = spec.split(separator: ".", maxSplits: 1).map(String.init)
                    if head[0].uppercased().hasSuffix("TYPE") { entity = String(head[0].uppercased().dropLast(4)); predefined = "." + (head.count > 1 ? head[1].uppercased() : "NOTDEFINED") + "." }
                }
                let e = add("\(entity)('\(IFC.guid())',$,\(str(s.name)),\(str(s.description)),\(str(t.name)),#\(local),\(shape),$,\(predefined))")
                elements.append(e)
                pset("Pset_CivilStudioStructure", e, [
                    ("Network", label(n.name)), ("StructureType", label(t.name)), ("Category", label(t.category.rawValue)),
                    ("RimElevation", length(s.rimElevation * k)), ("SumpElevation", length(sump * k)), ("RotationDegrees", real(s.rotation)),
                    ("Parts", label(partNames.joined(separator: "; "))),
                    ("Inverts", label(n.portAssignments(at: s.id, catalog: p.structureCatalog).ports.map { pa in "\(pa.port.name) \(pa.port.role.rawValue) \(f(pa.port.angle))° inv \(f(pa.invert * k))" }.joined(separator: "; "))),
                    ("Connections", label(n.connections(at: s.id).map { c in "\(n.run(id: c.runID)?.name ?? "?") \(c.role.rawValue) inv \(f(c.invert * k)) at \(f(c.entranceAngle))°" }.joined(separator: "; "))),
                ])
            }
        }
        // Hardscapes: each course of the pavement section is a slab, a closed triangulated solid between
        // its top and bottom with vertical sides along the perimeter.
        for h in p.hardscapes where hardscapeIDs == nil || hardscapeIDs!.contains(h.id) {
            let m = HardscapeBuilder.build(h, project: p)
            guard m.isValid else { continue }
            for (li, q) in m.layers.enumerated() where q.layer.thickness > 0 {
                let mesh = m.solid(of: q)
                let coords = add("IFCCARTESIANPOINTLIST3D((" + mesh.vertices.map { "(\(f(($0.x - origin.x) * k)),\(f(($0.y - origin.y) * k)),\(f($0.z * k)))" }.joined(separator: ",") + "))")
                let faces = add("IFCTRIANGULATEDFACESET(#\(coords),$,.T.,(" + mesh.triangles.map { "(\($0.a + 1),\($0.b + 1),\($0.c + 1))" }.joined(separator: ",") + "),$)")
                let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','Tessellation',(#\(faces)))")
                let shape = add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))")
                let local = add("IFCLOCALPLACEMENT(#\(sitePlacement),#\(add("IFCAXIS2PLACEMENT3D(#\(pt(0, 0, 0)),$,$)")))")
                // The surface course is the paving; the courses under it are slabs of their own kind.
                let kind = li == 0 ? ".PAVING." : ".USERDEFINED."
                let objectType = li == 0 ? h.section.name : q.layer.name.uppercased() + " COURSE"
                let e = add("IFCSLAB('\(IFC.guid())',$,\(str("\(h.name) - \(q.layer.name)")),\(str(q.layer.label)),\(str(objectType)),#\(local),#\(shape),$,\(kind))")
                elements.append(e)
                byMaterial[q.layer.label, default: []].append(e)
                pset("Pset_CivilStudioHardscape", e, [
                    ("Hardscape", label(h.name)), ("Section", label(h.section.name)), ("Course", label(q.layer.name)), ("Material", label(q.layer.material.label)), ("Spec", label(q.layer.spec)),
                    ("Thickness", length(q.layer.thickness * k)), ("DepthBelowFinish", length(q.top * k)),
                    ("PlanArea", "IFCAREAMEASURE(\(f(m.planArea * k * k)))"), ("Volume", "IFCVOLUMEMEASURE(\(f(q.volume * k * k * k)))"),
                ])
                let quantities = [
                    add("IFCQUANTITYLENGTH('Depth',$,$,\(f(q.layer.thickness * k)),$)"),
                    add("IFCQUANTITYLENGTH('Perimeter',$,$,\(f(m.perimeter * k)),$)"),
                    add("IFCQUANTITYAREA('GrossArea',$,$,\(f(m.planArea * k * k)),$)"),
                    add("IFCQUANTITYVOLUME('GrossVolume',$,$,\(f(q.volume * k * k * k)),$)"),
                ]
                let qto = add("IFCELEMENTQUANTITY('\(IFC.guid())',$,'Qto_SlabBaseQuantities',$,$,(\(quantities.map { "#\($0)" }.joined(separator: ","))))")
                add("IFCRELDEFINESBYPROPERTIES('\(IFC.guid())',$,$,$,(#\(e)),#\(qto))")
            }
            // Curbs and thickened edges: each a solid swept along its line.
            for c in m.curbs {
                guard let mesh = c.mesh, !mesh.triangles.isEmpty else { continue }
                let coords = add("IFCCARTESIANPOINTLIST3D((" + mesh.vertices.map { "(\(f(($0.x - origin.x) * k)),\(f(($0.y - origin.y) * k)),\(f($0.z * k)))" }.joined(separator: ",") + "))")
                let faces = add("IFCTRIANGULATEDFACESET(#\(coords),$,.T.,(" + mesh.triangles.map { "(\($0.a + 1),\($0.b + 1),\($0.c + 1))" }.joined(separator: ",") + "),$)")
                let rep = add("IFCSHAPEREPRESENTATION(#\(body),'Body','Tessellation',(#\(faces)))")
                let shape = add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))")
                let local = add("IFCLOCALPLACEMENT(#\(sitePlacement),#\(add("IFCAXIS2PLACEMENT3D(#\(pt(0, 0, 0)),$,$)")))")
                let e = add("IFCBUILDINGELEMENTPROXY('\(IFC.guid())',$,\(str("\(h.name) - \(c.section.name)")),\(str(c.section.kind.label)),\(str(c.section.kind == .thickenedEdge ? "THICKENEDEDGE" : "KERB")),#\(local),#\(shape),$,.USERDEFINED.)")
                elements.append(e)
                byMaterial["Concrete", default: []].append(e)
                pset("Pset_CivilStudioCurb", e, [
                    ("Hardscape", label(h.name)), ("Section", label(c.section.name)), ("Kind", label(c.section.kind.label)),
                    ("Length", length(c.length * k)), ("SectionArea", "IFCAREAMEASURE(\(f(c.area * k * k)))"), ("Volume", "IFCVOLUMEMEASURE(\(f(c.volume * k * k * k)))"),
                    ("Width", length(c.section.width * k)), ("HeightAboveFinish", length(c.section.height * k)), ("DepthBelowFinish", length(c.section.depth * k)),
                ])
            }
        }
        if !elements.isEmpty {
            add("IFCRELCONTAINEDINSPATIALSTRUCTURE('\(IFC.guid())',$,$,$,(\(elements.map { "#\($0)" }.joined(separator: ","))),#\(site))")
        }
        for (material, ids) in byMaterial.sorted(by: { $0.key < $1.key }) {
            let m = add("IFCMATERIAL(\(str(material)))")
            add("IFCRELASSOCIATESMATERIAL('\(IFC.guid())',$,$,$,(\(ids.map { "#\($0)" }.joined(separator: ","))),#\(m))")
        }
        return header + "\n" + lines.joined(separator: "\n") + "\nENDSEC;\nEND-ISO-10303-21;\n"
    }
}

// MARK: - Reader

public enum IFCReader {
    public struct Result {
        /// Everything found, in metres; `scaled(to:)` converts to drawing units.
        public var network: PipeNetwork
        public var schema = ""
        public var pipeSegments = 0
        public var structures = 0
        public var skipped: [String] = []
        public var warnings: [String] = []

        /// Converts every length from metres to the drawing unit.
        public func scaled(to unit: LinearUnit) -> Result {
            let k = 1 / unit.metersPerUnit
            guard abs(k - 1) > 1e-12 else { return self }
            var r = self
            for i in r.network.runs.indices { r.network.runs[i].points = r.network.runs[i].points.map { Point3D(x: $0.x * k, y: $0.y * k, z: $0.z * k) } }
            for i in r.network.structures.indices {
                r.network.structures[i].location = Point2D(x: r.network.structures[i].location.x * k, y: r.network.structures[i].location.y * k)
                r.network.structures[i].rimElevation *= k
                if let s = r.network.structures[i].sumpOverride { r.network.structures[i].sumpOverride = s * k }
            }
            for i in r.network.pendingPipeTypes.indices {
                r.network.pendingPipeTypes[i].innerDiameter *= k; r.network.pendingPipeTypes[i].innerHeight *= k; r.network.pendingPipeTypes[i].wallThickness *= k
            }
            for i in r.network.pendingParts.indices {
                r.network.pendingParts[i].length *= k; r.network.pendingParts[i].width *= k; r.network.pendingParts[i].topDiameter *= k
                r.network.pendingParts[i].height *= k; r.network.pendingParts[i].wallThickness *= k
            }
            for i in r.network.pendingStructureTypes.indices { r.network.pendingStructureTypes[i].sumpDepth *= k }
            r.network.defaultCover *= k
            return r
        }
    }

    public struct ReadError: Error, CustomStringConvertible {
        public var description: String
        init(_ s: String) { description = s }
    }

    // STEP tokens.
    indirect enum Tok {
        case ref(Int), num(Double), str(String), enumv(String), list([Tok]), null, star, typed(String, Tok)
    }

    struct Entity { var type: String; var args: [Tok] }

    public static func read(url: URL) throws -> Result {
        let data = try Data(contentsOf: url)
        return try read(data: data)
    }

    public static func read(data: Data) throws -> Result {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw ReadError("Not a text file.") }
        return try read(text: text)
    }

    public static func read(text: String) throws -> Result {
        let (ctx, schema) = try parsed(text: text)
        var result = Result(network: PipeNetwork(name: "IFC import"))
        result.schema = schema
        convert(ctx, &result)
        return result
    }

    /// The entities of a STEP file, with the file's length unit worked out.
    static func parse(text: String) throws -> Context { try parsed(text: text).0 }

    static func parsed(text: String) throws -> (Context, String) {
        guard text.hasPrefix("ISO-10303-21") || text.contains("ISO-10303-21;") else { throw ReadError("Not an IFC (STEP) file: missing ISO-10303-21 header.") }
        var entities: [Int: Entity] = [:]
        var schema = ""
        if let r = text.range(of: "FILE_SCHEMA((") {
            let rest = text[r.upperBound...]
            if let q = rest.firstIndex(of: "'") { let after = rest[rest.index(after: q)...]; if let q2 = after.firstIndex(of: "'") { schema = String(after[..<q2]) } }
        }
        // Statements end with ';' outside strings; comments /* */ are dropped.
        let bytes = Array(text.utf8)
        var i = 0
        var inData = false
        var stmt: [UInt8] = []
        var inString = false
        while i < bytes.count {
            let c = bytes[i]
            if !inString, c == UInt8(ascii: "/"), i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "*") {
                i += 2
                while i + 1 < bytes.count, !(bytes[i] == UInt8(ascii: "*") && bytes[i + 1] == UInt8(ascii: "/")) { i += 1 }
                i += 2; continue
            }
            if c == UInt8(ascii: "'") { inString.toggle() }
            if c == UInt8(ascii: ";"), !inString {
                let s = String(decoding: stmt, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                stmt = []
                if s == "DATA" { inData = true }
                else if s == "ENDSEC" { inData = false }
                else if inData, s.hasPrefix("#"), let eq = s.firstIndex(of: "=") {
                    let id = Int(s[s.index(after: s.startIndex)..<eq].trimmingCharacters(in: .whitespaces)) ?? -1
                    var body = Array(s[s.index(after: eq)...].utf8)
                    var j = 0
                    skipSpace(body, &j)
                    var name = ""
                    while j < body.count, isNameChar(body[j]) { name.append(Character(UnicodeScalar(body[j]))); j += 1 }
                    skipSpace(body, &j)
                    var args: [Tok] = []
                    if j < body.count, body[j] == UInt8(ascii: "("), case .list(let l) = parseValue(&body, &j) { args = l }
                    if id >= 0 { entities[id] = Entity(type: name.uppercased(), args: args) }
                }
                i += 1; continue
            }
            stmt.append(c)
            i += 1
        }
        guard !entities.isEmpty else { throw ReadError("No entities found in the DATA section.") }
        var ctx = Context(entities: entities)
        ctx.lengthFactor = lengthUnitFactor(ctx)
        ctx.mapConversion = mapConversion(ctx)
        return (ctx, schema)
    }

    // MARK: Tokenizer

    static func isNameChar(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 }
    static func skipSpace(_ b: [UInt8], _ i: inout Int) { while i < b.count, b[i] == 32 || b[i] == 9 || b[i] == 10 || b[i] == 13 { i += 1 } }

    static func parseValue(_ b: inout [UInt8], _ i: inout Int) -> Tok {
        skipSpace(b, &i)
        guard i < b.count else { return .null }
        let c = b[i]
        switch c {
        case UInt8(ascii: "#"):
            i += 1; var n = 0
            while i < b.count, b[i] >= 48, b[i] <= 57 { n = n * 10 + Int(b[i] - 48); i += 1 }
            return .ref(n)
        case UInt8(ascii: "'"):
            i += 1; var s: [UInt8] = []
            while i < b.count {
                if b[i] == UInt8(ascii: "'") {
                    if i + 1 < b.count, b[i + 1] == UInt8(ascii: "'") { s.append(b[i]); i += 2; continue }
                    i += 1; break
                }
                s.append(b[i]); i += 1
            }
            return .str(decodeString(String(decoding: s, as: UTF8.self)))
        case UInt8(ascii: "."):
            i += 1; var s = ""
            while i < b.count, b[i] != UInt8(ascii: ".") { s.append(Character(UnicodeScalar(b[i]))); i += 1 }
            i += 1
            return .enumv(s)
        case UInt8(ascii: "$"): i += 1; return .null
        case UInt8(ascii: "*"): i += 1; return .star
        case UInt8(ascii: "("):
            i += 1; var items: [Tok] = []
            while i < b.count {
                skipSpace(b, &i)
                if i < b.count, b[i] == UInt8(ascii: ")") { i += 1; break }
                items.append(parseValue(&b, &i))
                skipSpace(b, &i)
                if i < b.count, b[i] == UInt8(ascii: ",") { i += 1 }
            }
            return .list(items)
        default:
            if (c >= 48 && c <= 57) || c == UInt8(ascii: "-") || c == UInt8(ascii: "+") {
                var s = ""
                while i < b.count, (b[i] >= 48 && b[i] <= 57) || b[i] == UInt8(ascii: ".") || b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "E") || b[i] == UInt8(ascii: "e") { s.append(Character(UnicodeScalar(b[i]))); i += 1 }
                return .num(Double(s) ?? 0)
            }
            var name = ""
            while i < b.count, isNameChar(b[i]) { name.append(Character(UnicodeScalar(b[i]))); i += 1 }
            skipSpace(b, &i)
            if i < b.count, b[i] == UInt8(ascii: "(") {
                i += 1
                let v = parseValue(&b, &i)
                skipSpace(b, &i)
                if i < b.count, b[i] == UInt8(ascii: ")") { i += 1 }
                return .typed(name.uppercased(), v)
            }
            if name.isEmpty { i += 1 }
            return .null
        }
    }

    /// Decodes STEP string escapes (\X2\…\X0\ unicode, \X\ latin-1, \S\ shifted).
    static func decodeString(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\\", let r = s.range(of: "\\X2\\", range: i..<s.endIndex), r.lowerBound == i, let end = s.range(of: "\\X0\\", range: r.upperBound..<s.endIndex) {
                let hex = s[r.upperBound..<end.lowerBound]
                var h = hex.startIndex
                while h < hex.endIndex, let h4 = hex.index(h, offsetBy: 4, limitedBy: hex.endIndex), let v = UInt32(hex[h..<h4], radix: 16), let u = UnicodeScalar(v) { out.unicodeScalars.append(u); h = h4 }
                i = end.upperBound
            } else if s[i] == "\\", let r = s.range(of: "\\X\\", range: i..<s.endIndex), r.lowerBound == i, let h2 = s.index(r.upperBound, offsetBy: 2, limitedBy: s.endIndex), let v = UInt32(s[r.upperBound..<h2], radix: 16), let u = UnicodeScalar(v) {
                out.unicodeScalars.append(u); i = h2
            } else if s[i] == "\\", let r = s.range(of: "\\S\\", range: i..<s.endIndex), r.lowerBound == i, r.upperBound < s.endIndex {
                let ch = s[r.upperBound]
                if let a = ch.asciiValue, let u = UnicodeScalar(UInt32(a) + 128) { out.unicodeScalars.append(u) }
                i = s.index(after: r.upperBound)
            } else { out.append(s[i]); i = s.index(after: i) }
        }
        return out
    }

    // MARK: Entity access

    struct Transform {
        var o = SIMD3<Double>(0, 0, 0)
        var x = SIMD3<Double>(1, 0, 0), y = SIMD3<Double>(0, 1, 0), z = SIMD3<Double>(0, 0, 1)
        var scale = 1.0
        func apply(_ p: SIMD3<Double>) -> SIMD3<Double> { o + (x * p.x + y * p.y + z * p.z) * scale }
        func rotate(_ v: SIMD3<Double>) -> SIMD3<Double> { x * v.x + y * v.y + z * v.z }
        func then(_ parent: Transform) -> Transform {
            Transform(o: parent.apply(o), x: parent.rotate(x), y: parent.rotate(y), z: parent.rotate(z), scale: scale * parent.scale)
        }
        static let identity = Transform()
    }

    struct Context {
        var entities: [Int: Entity]
        var lengthFactor = 1.0
        var mapConversion: (e: Double, n: Double, h: Double, cosA: Double, sinA: Double, scale: Double)? = nil
        var placements: [Int: Transform] = [:]
        var materials: [Int: String] = [:]

        func entity(_ t: Tok?) -> Entity? { if case .ref(let id)? = t { return entities[id] } else { return nil } }
        func ref(_ t: Tok?) -> Int? { if case .ref(let id)? = t { return id } else { return nil } }
        func num(_ t: Tok?) -> Double? {
            switch t {
            case .num(let v)?: return v
            case .typed(_, let inner)?: return num(inner)
            default: return nil
            }
        }
        func str(_ t: Tok?) -> String? {
            switch t {
            case .str(let s)?: return s
            case .typed(_, let inner)?: return str(inner)
            default: return nil
            }
        }
        func enumName(_ t: Tok?) -> String? { if case .enumv(let s)? = t { return s } else { return nil } }
        func list(_ t: Tok?) -> [Tok] { if case .list(let l)? = t { return l } else { return [] } }
        func arg(_ e: Entity, _ i: Int) -> Tok? { i < e.args.count ? e.args[i] : nil }

        func point(_ t: Tok?) -> SIMD3<Double>? {
            guard let e = entity(t), e.type == "IFCCARTESIANPOINT" else { return nil }
            let c = list(arg(e, 0)).compactMap { num($0) }
            guard c.count >= 2 else { return nil }
            return SIMD3(c[0], c[1], c.count > 2 ? c[2] : 0)
        }
        func direction(_ t: Tok?) -> SIMD3<Double>? {
            guard let e = entity(t), e.type == "IFCDIRECTION" else { return nil }
            let c = list(arg(e, 0)).compactMap { num($0) }
            guard c.count >= 2 else { return nil }
            let v = SIMD3(c[0], c[1], c.count > 2 ? c[2] : 0)
            let l = (v * v).sum().squareRoot()
            return l > 0 ? v / l : nil
        }

        /// IfcAxis2Placement3D (or 2D) as a transform.
        func axis2(_ t: Tok?) -> Transform {
            guard let e = entity(t) else { return .identity }
            var tr = Transform()
            tr.o = point(arg(e, 0)) ?? .zero
            if e.type == "IFCAXIS2PLACEMENT2D" {
                if let d = direction(arg(e, 1)) { tr.x = d; tr.y = SIMD3(-d.y, d.x, 0) }
                return tr
            }
            let z = direction(arg(e, 1)) ?? SIMD3(0, 0, 1)
            var x = direction(arg(e, 2)) ?? SIMD3(1, 0, 0)
            x = x - z * (x * z).sum()
            let xl = (x * x).sum().squareRoot()
            if xl < 1e-9 { x = abs(z.z) < 0.9 ? SIMD3(-z.y, z.x, 0) : SIMD3(1, 0, 0); let l2 = (x * x).sum().squareRoot(); x /= l2 } else { x /= xl }
            let y = SIMD3(z.y * x.z - z.z * x.y, z.z * x.x - z.x * x.z, z.x * x.y - z.y * x.x)
            tr.x = x; tr.y = y; tr.z = z
            return tr
        }

        /// IfcLocalPlacement chain resolved to world (file) coordinates.
        mutating func placement(_ t: Tok?) -> Transform {
            guard let id = ref(t), let e = entities[id] else { return .identity }
            if let cached = placements[id] { return cached }
            var tr: Transform
            if e.type == "IFCLOCALPLACEMENT" {
                let rel = axis2(arg(e, 1))
                let parent = placement(arg(e, 0))
                tr = rel.then(parent)
            } else { tr = axis2(t) }
            placements[id] = tr
            return tr
        }

        func cartesianOperator(_ t: Tok?) -> Transform {
            guard let e = entity(t) else { return .identity }
            var tr = Transform()
            tr.x = direction(arg(e, 0)) ?? SIMD3(1, 0, 0)
            tr.y = direction(arg(e, 1)) ?? SIMD3(0, 1, 0)
            tr.o = point(arg(e, 2)) ?? .zero
            tr.scale = num(arg(e, 3)) ?? 1
            tr.z = e.type == "IFCCARTESIANTRANSFORMATIONOPERATOR3D" ? (direction(arg(e, 4)) ?? SIMD3(0, 0, 1)) : SIMD3(0, 0, 1)
            return tr
        }
    }

    static func lengthUnitFactor(_ ctx: Context) -> Double {
        for (_, e) in ctx.entities where e.type == "IFCUNITASSIGNMENT" {
            for u in ctx.list(ctx.arg(e, 0)) {
                guard let ue = ctx.entity(u) else { continue }
                if ue.type == "IFCSIUNIT", ctx.enumName(ctx.arg(ue, 1)) == "LENGTHUNIT" {
                    switch ctx.enumName(ctx.arg(ue, 2)) {
                    case "MILLI": return 0.001
                    case "CENTI": return 0.01
                    case "DECI": return 0.1
                    case "KILO": return 1000
                    default: return 1
                    }
                }
                if ue.type == "IFCCONVERSIONBASEDUNIT", ctx.enumName(ctx.arg(ue, 1)) == "LENGTHUNIT", let mw = ctx.entity(ctx.arg(ue, 3)), let v = ctx.num(ctx.arg(mw, 0)) {
                    var base = 1.0
                    if let bu = ctx.entity(ctx.arg(mw, 1)), bu.type == "IFCSIUNIT" {
                        switch ctx.enumName(ctx.arg(bu, 2)) { case "MILLI": base = 0.001; case "CENTI": base = 0.01; default: base = 1 }
                    }
                    return v * base
                }
            }
        }
        return 1
    }

    static func mapConversion(_ ctx: Context) -> (e: Double, n: Double, h: Double, cosA: Double, sinA: Double, scale: Double)? {
        for (_, e) in ctx.entities where e.type == "IFCMAPCONVERSION" {
            let east = ctx.num(ctx.arg(e, 2)) ?? 0, north = ctx.num(ctx.arg(e, 3)) ?? 0, h = ctx.num(ctx.arg(e, 4)) ?? 0
            let ab = ctx.num(ctx.arg(e, 5)) ?? 1, ord = ctx.num(ctx.arg(e, 6)) ?? 0
            let l = (ab * ab + ord * ord).squareRoot()
            let sc = ctx.num(ctx.arg(e, 7)) ?? 1
            return (east, north, h, l > 0 ? ab / l : 1, l > 0 ? ord / l : 0, sc == 0 ? 1 : sc)
        }
        return nil
    }

    // MARK: Conversion

    struct Solid {
        enum Kind { case extruded, sweptDisk, other }
        var kind: Kind
        var round: Bool
        /// Outside width (diameter) and height, wall thickness, in file units.
        var width: Double, height: Double, wall: Double
        /// Centreline points in world coordinates (2 for an extrusion).
        var path: [SIMD3<Double>]
        var typeName: String
    }

    static func convert(_ ctx: Context, _ result: inout Result) {
        var ctx = ctx
        // Materials by element.
        for (_, e) in ctx.entities where e.type == "IFCRELASSOCIATESMATERIAL" {
            guard let name = materialName(ctx, ctx.arg(e, 5)) else { continue }
            for r in ctx.list(ctx.arg(e, 4)) { if let id = ctx.ref(r) { ctx.materials[id] = name } }
        }
        let pipeTypes: Set<String> = ["IFCPIPESEGMENT", "IFCPIPEFITTING", "IFCFLOWSEGMENT", "IFCFLOWFITTING"]
        let chamberTypes: Set<String> = ["IFCDISTRIBUTIONCHAMBERELEMENT"]
        let f = ctx.lengthFactor
        func world(_ p: SIMD3<Double>) -> SIMD3<Double> {
            var q = p * f
            if let m = ctx.mapConversion {
                let x = q.x, y = q.y
                q = SIMD3(m.e * f + m.scale * (m.cosA * x - m.sinA * y), m.n * f + m.scale * (m.sinA * x + m.cosA * y), m.h * f + q.z)
            }
            return q
        }
        var runs: [PipeRun] = []
        var types: [PipeType] = []
        var parts: [StructurePart] = []
        var stypes: [StructureType] = []
        var structures: [NetworkStructure] = []
        var unsupported: [String: Int] = [:]
        func pipeType(round: Bool, width: Double, height: Double, wall: Double, material: String, name: String) -> UUID {
            let w = max(wall, 0), inner = max(width - 2 * w, 0.001), innerH = max(height - 2 * w, 0.001)
            if let t = types.first(where: { ($0.shape == .circular) == round && abs($0.innerDiameter - inner) < 1e-4 && abs($0.innerHeight - innerH) < 1e-4 && abs($0.wallThickness - w) < 1e-4 && $0.material == material }) { return t.id }
            let service = guessService(name + " " + material)
            let mm = inner * 1000
            let size = mm >= 1 ? (abs(mm.rounded() - mm) < 0.5 && mm < 3000 ? "\(Int(mm.rounded())) mm" : String(format: "%.0f mm", mm)) : String(format: "%.1f mm", mm)
            let key = String(format: "ifc|%d|%.5f|%.5f|%.5f|%@", round ? 1 : 0, inner, innerH, w, material)
            let t = PipeType(id: PipeNetwork.stableID(key), name: "\(size) \(service) \(material)".trimmingCharacters(in: .whitespaces), service: service, material: material, shape: round ? .circular : .rectangular, nominalSize: size, innerDiameter: inner, innerHeight: innerH, wallThickness: w, color: serviceColor(service))
            types.append(t)
            return t.id
        }
        for (id, e) in ctx.entities.sorted(by: { $0.key < $1.key }) {
            let isPipe = pipeTypes.contains(e.type), isChamber = chamberTypes.contains(e.type)
            guard isPipe || isChamber else { continue }
            let name = ctx.str(ctx.arg(e, 2)) ?? e.type
            let objectType = ctx.str(ctx.arg(e, 4)) ?? ""
            let material = ctx.materials[id] ?? ""
            let placement = ctx.placement(ctx.arg(e, 5))
            var solids: [Solid] = []
            collectSolids(&ctx, ctx.arg(e, 6), placement, &solids, &unsupported)
            if isPipe {
                var made = false
                for s in solids where s.kind != .other && s.path.count >= 2 {
                    let w = s.width * f, h = s.height * f, wall = s.wall * f
                    let tid = pipeType(round: s.round, width: w, height: h, wall: wall, material: material.isEmpty ? (objectType.isEmpty ? "Unknown" : objectType) : material, name: name + " " + objectType)
                    let rise = (s.round ? w : h) / 2 - wall
                    let pts = s.path.map { world($0) }.map { Point3D(x: $0.x, y: $0.y, z: $0.z - rise) }
                    runs.append(PipeRun(name: name, pipeTypeID: tid, points: pts, description: objectType))
                    made = true
                }
                if made { result.pipeSegments += 1 } else { result.skipped.append("\(e.type) \(name)") }
            } else {
                // Chamber: every supported solid becomes a part, stacked by elevation.
                var placed: [(part: StructurePart, top: Double, bottom: Double, centre: SIMD3<Double>)] = []
                for s in solids where s.kind == .extruded && s.path.count == 2 {
                    let a = world(s.path[0]), b = world(s.path[1])
                    let top = max(a.z, b.z), bottom = min(a.z, b.z)
                    let w = s.width * f, h = s.height * f, wall = s.wall * f
                    let key = String(format: "ifc|%d|%.4f|%.4f|%.4f|%.4f", s.round ? 1 : 0, w, h, top - bottom, wall)
                    let pid = PipeNetwork.stableID(key)
                    if !parts.contains(where: { $0.id == pid }) {
                        let pname = s.round ? String(format: "Ø%.2f × %.2f", w, top - bottom) : String(format: "%.2f × %.2f × %.2f", w, h, top - bottom)
                        parts.append(StructurePart(id: pid, name: pname, shape: s.round ? .cylinder : .box, length: w, width: h, height: max(top - bottom, 0.01), wallThickness: wall, material: material.isEmpty ? "Unknown" : material))
                    }
                    placed.append((parts.first { $0.id == pid }!, top, bottom, (a + b) / 2))
                }
                if placed.isEmpty, let bb = bbox(&ctx, ctx.arg(e, 6), placement) {
                    let lo = world(bb.min), hi = world(bb.max)
                    let w = hi.x - lo.x, h = hi.y - lo.y
                    let key = String(format: "ifc|box|%.4f|%.4f|%.4f", w, h, hi.z - lo.z)
                    let pid = PipeNetwork.stableID(key)
                    if !parts.contains(where: { $0.id == pid }) { parts.append(StructurePart(id: pid, name: String(format: "%.2f × %.2f × %.2f", w, h, hi.z - lo.z), shape: .box, length: max(w, 0.01), width: max(h, 0.01), height: max(hi.z - lo.z, 0.01), material: material.isEmpty ? "Unknown" : material)) }
                    placed.append((parts.first { $0.id == pid }!, hi.z, lo.z, (lo + hi) / 2))
                }
                guard !placed.isEmpty else { result.skipped.append("\(e.type) \(name)"); continue }
                placed.sort { $0.top > $1.top }
                let typeKey = "ifc|" + placed.map { $0.part.id.uuidString }.joined(separator: "|")
                let tid = PipeNetwork.stableID(typeKey)
                let category = chamberCategory(ctx.enumName(ctx.arg(e, 8)), name: name)
                if !stypes.contains(where: { $0.id == tid }) {
                    stypes.append(StructureType(id: tid, name: objectType.isEmpty ? "IFC \(category.rawValue) \(placed.map { $0.part.name }.joined(separator: " / "))" : objectType, category: category, parts: placed.map { StructurePartPlacement(id: PipeNetwork.stableID(typeKey + $0.part.id.uuidString), partID: $0.part.id) }))
                }
                let origin = world(placement.o)
                let centre = placed.max { $0.part.length * $0.part.width < $1.part.length * $1.part.width }!.centre
                let xdir = placement.rotate(SIMD3(1, 0, 0))
                structures.append(NetworkStructure(name: name, structureTypeID: tid, location: Point2D(x: centre.x, y: centre.y), rimElevation: placed[0].top, rotation: atan2(xdir.y, xdir.x) * 180 / .pi, sumpOverride: placed.last!.bottom, description: objectType))
                _ = origin
                result.structures += 1
            }
        }
        // Chain segments that meet end to start with the same type into one run.
        var chained: [PipeRun] = []
        var remaining = runs
        while let first = remaining.first {
            remaining.removeFirst()
            var run = first
            var changed = true
            while changed {
                changed = false
                if let i = remaining.firstIndex(where: { $0.pipeTypeID == run.pipeTypeID && $0.points.first!.plan.distance(to: run.points.last!.plan) < 1e-3 && abs($0.points.first!.z - run.points.last!.z) < 1e-3 }) {
                    run.points += remaining[i].points.dropFirst(); remaining.remove(at: i); changed = true
                } else if let i = remaining.firstIndex(where: { $0.pipeTypeID == run.pipeTypeID && $0.points.last!.plan.distance(to: run.points.first!.plan) < 1e-3 && abs($0.points.last!.z - run.points.first!.z) < 1e-3 }) {
                    run.points = remaining[i].points.dropLast() + run.points; run.name = remaining[i].name; remaining.remove(at: i); changed = true
                }
            }
            // Strip the "-n" segment suffix our writer adds.
            if let r = run.name.range(of: "-\\d+$", options: .regularExpression), run.points.count > 2 { run.name = String(run.name[..<r.lowerBound]) }
            chained.append(run)
        }
        var usedNames: Set<String> = []
        for i in chained.indices {
            var n = chained[i].name, k = 2
            while usedNames.contains(n) { n = "\(chained[i].name) (\(k))"; k += 1 }
            usedNames.insert(n); chained[i].name = n
        }
        result.network.runs = chained
        result.network.structures = structures
        result.network.pendingPipeTypes = types
        result.network.pendingParts = parts
        result.network.pendingStructureTypes = stypes
        for (t, c) in unsupported.sorted(by: { $0.key < $1.key }) { result.warnings.append("\(c) \(t) item(s) not understood (only extrusions and swept disks are read).") }
    }

    static func materialName(_ ctx: Context, _ t: Tok?) -> String? {
        guard let e = ctx.entity(t) else { return nil }
        switch e.type {
        case "IFCMATERIAL": return ctx.str(ctx.arg(e, 0))
        case "IFCMATERIALLAYERSETUSAGE": return materialName(ctx, ctx.arg(e, 0))
        case "IFCMATERIALLAYERSET": return ctx.list(ctx.arg(e, 0)).compactMap { materialName(ctx, $0) }.first ?? ctx.str(ctx.arg(e, 1))
        case "IFCMATERIALLAYER": return materialName(ctx, ctx.arg(e, 0))
        case "IFCMATERIALPROFILESETUSAGE": return materialName(ctx, ctx.arg(e, 0))
        case "IFCMATERIALPROFILESET": return ctx.list(ctx.arg(e, 2)).compactMap { materialName(ctx, $0) }.first ?? ctx.str(ctx.arg(e, 0))
        case "IFCMATERIALPROFILE": return materialName(ctx, ctx.arg(e, 2))
        case "IFCMATERIALLIST": return ctx.list(ctx.arg(e, 0)).compactMap { materialName(ctx, $0) }.first
        case "IFCMATERIALCONSTITUENTSET": return ctx.list(ctx.arg(e, 2)).compactMap { materialName(ctx, $0) }.first
        case "IFCMATERIALCONSTITUENT": return materialName(ctx, ctx.arg(e, 2))
        default: return nil
        }
    }

    static func guessService(_ s: String) -> String {
        let l = s.lowercased()
        if l.contains("storm") || l.contains("drain") || l.contains("culvert") { return "Storm" }
        if l.contains("san") || l.contains("sewer") || l.contains("waste") || l.contains("foul") { return "Sanitary" }
        if l.contains("fire") { return "Fire" }
        if l.contains("water") || l.contains("potable") || l.contains("domestic") || l.contains("dip") { return "Water" }
        if l.contains("gas") { return "Gas" }
        if l.contains("elec") || l.contains("conduit") { return "Electrical" }
        if l.contains("tel") || l.contains("comm") || l.contains("fiber") || l.contains("fibre") { return "Telecom" }
        if l.contains("irrig") { return "Irrigation" }
        return "Other"
    }

    static func serviceColor(_ s: String) -> Int {
        switch s { case "Storm": return 4; case "Sanitary": return 3; case "Water": return 5; case "Fire": return 1; case "Gas": return 2; case "Electrical": return 30; case "Telecom": return 6; default: return 8 }
    }

    static func chamberCategory(_ predefined: String?, name: String) -> StructureType.Category {
        switch predefined ?? "" {
        case "MANHOLE": return .manhole
        case "INSPECTIONCHAMBER": return .catchBasin
        case "INSPECTIONPIT": return .cleanout
        case "VALVECHAMBER": return .valve
        case "METERCHAMBER": return .meter
        default:
            let l = name.lowercased()
            if l.contains("manhole") || l.hasPrefix("mh") { return .manhole }
            if l.contains("catch") || l.contains("basin") || l.hasPrefix("cb") || l.contains("inlet") { return .catchBasin }
            if l.contains("clean") { return .cleanout }
            if l.contains("valve") { return .valve }
            if l.contains("hydrant") { return .hydrant }
            return .other
        }
    }

    /// Walks a product's shape representations collecting the solids we understand.
    static func collectSolids(_ ctx: inout Context, _ shapeRef: Tok?, _ tr: Transform, _ out: inout [Solid], _ unsupported: inout [String: Int]) {
        guard let pds = ctx.entity(shapeRef) else { return }
        let reps: [Tok] = pds.type == "IFCPRODUCTDEFINITIONSHAPE" ? ctx.list(ctx.arg(pds, 2)) : [shapeRef!]
        for r in reps {
            guard let rep = ctx.entity(r), rep.type == "IFCSHAPEREPRESENTATION" || rep.type == "IFCTOPOLOGYREPRESENTATION" else { continue }
            for item in ctx.list(ctx.arg(rep, 3)) { collectItem(&ctx, item, tr, &out, &unsupported) }
        }
    }

    static func collectItem(_ ctx: inout Context, _ item: Tok, _ tr: Transform, _ out: inout [Solid], _ unsupported: inout [String: Int]) {
        guard let e = ctx.entity(item) else { return }
        switch e.type {
        case "IFCMAPPEDITEM":
            guard let map = ctx.entity(ctx.arg(e, 0)) else { return }
            let target = ctx.cartesianOperator(ctx.arg(e, 1))
            let origin = ctx.axis2(ctx.arg(map, 0))
            // Items are in the mapping origin's system; map through origin, target, then the product.
            let combined = origin.then(target).then(tr)
            if let mapped = ctx.entity(ctx.arg(map, 1)) { for sub in ctx.list(ctx.arg(mapped, 3)) { collectItem(&ctx, sub, combined, &out, &unsupported) } }
        case "IFCEXTRUDEDAREASOLID":
            guard let prof = ctx.entity(ctx.arg(e, 0)) else { return }
            let pos = ctx.axis2(ctx.arg(e, 1)).then(tr)
            let dirLocal = ctx.direction(ctx.arg(e, 2)) ?? SIMD3(0, 0, 1)
            let depth = ctx.num(ctx.arg(e, 3)) ?? 0
            let start = pos.o
            let end = pos.apply(dirLocal * depth)
            var round = false, w = 0.0, h = 0.0, wall = 0.0
            switch prof.type {
            case "IFCCIRCLEHOLLOWPROFILEDEF": round = true; w = 2 * (ctx.num(ctx.arg(prof, 3)) ?? 0); h = w; wall = ctx.num(ctx.arg(prof, 4)) ?? 0
            case "IFCCIRCLEPROFILEDEF": round = true; w = 2 * (ctx.num(ctx.arg(prof, 3)) ?? 0); h = w
            case "IFCRECTANGLEHOLLOWPROFILEDEF": w = ctx.num(ctx.arg(prof, 3)) ?? 0; h = ctx.num(ctx.arg(prof, 4)) ?? 0; wall = ctx.num(ctx.arg(prof, 5)) ?? 0
            case "IFCRECTANGLEPROFILEDEF": w = ctx.num(ctx.arg(prof, 3)) ?? 0; h = ctx.num(ctx.arg(prof, 4)) ?? 0
            case "IFCELLIPSEPROFILEDEF": round = true; w = 2 * (ctx.num(ctx.arg(prof, 3)) ?? 0); h = 2 * (ctx.num(ctx.arg(prof, 4)) ?? 0)
            default: unsupported[prof.type, default: 0] += 1; return
            }
            // Profile position offsets the section in the extrusion's XY plane.
            var centreStart = start, centreEnd = end
            if let pp = ctx.entity(ctx.arg(prof, 2)) {
                let off = ctx.axis2(.ref(ctx.ref(ctx.arg(prof, 2)) ?? -1)).o
                _ = pp
                let shift = pos.rotate(SIMD3(off.x, off.y, 0)) * pos.scale
                centreStart += shift; centreEnd += shift
            }
            out.append(Solid(kind: .extruded, round: round, width: w * tr.scale, height: h * tr.scale, wall: wall * tr.scale, path: [centreStart, centreEnd], typeName: prof.type))
        case "IFCSWEPTDISKSOLID":
            let radius = ctx.num(ctx.arg(e, 1)) ?? 0
            let inner = ctx.num(ctx.arg(e, 2))
            let pts = curvePoints(ctx, ctx.arg(e, 0)).map { tr.apply($0) }
            guard pts.count >= 2 else { unsupported["IFCSWEPTDISKSOLID directrix", default: 0] += 1; return }
            out.append(Solid(kind: .sweptDisk, round: true, width: 2 * radius * tr.scale, height: 2 * radius * tr.scale, wall: inner.map { (radius - $0) * tr.scale } ?? 0, path: pts, typeName: "IFCSWEPTDISKSOLID"))
        default:
            unsupported[e.type, default: 0] += 1
            out.append(Solid(kind: .other, round: false, width: 0, height: 0, wall: 0, path: [], typeName: e.type))
        }
    }

    static func curvePoints(_ ctx: Context, _ t: Tok?) -> [SIMD3<Double>] {
        guard let e = ctx.entity(t) else { return [] }
        switch e.type {
        case "IFCPOLYLINE": return ctx.list(ctx.arg(e, 0)).compactMap { ctx.point($0) }
        case "IFCINDEXEDPOLYCURVE":
            guard let pl = ctx.entity(ctx.arg(e, 0)) else { return [] }
            return ctx.list(ctx.arg(pl, 0)).map { c in let v = ctx.list(c).compactMap { ctx.num($0) }; return SIMD3(v.count > 0 ? v[0] : 0, v.count > 1 ? v[1] : 0, v.count > 2 ? v[2] : 0) }
        case "IFCTRIMMEDCURVE":
            let a = ctx.list(ctx.arg(e, 1)).compactMap { ctx.point($0) }.first, b = ctx.list(ctx.arg(e, 2)).compactMap { ctx.point($0) }.first
            if let a, let b { return [a, b] }
            return []
        case "IFCCOMPOSITECURVE":
            var pts: [SIMD3<Double>] = []
            for seg in ctx.list(ctx.arg(e, 0)) { if let s = ctx.entity(seg) { let p = curvePoints(ctx, ctx.arg(s, 2)); pts += pts.isEmpty ? p : Array(p.dropFirst()) } }
            return pts
        default: return []
        }
    }

    /// Bounding box of any point-bearing geometry under a shape (faceted breps, tessellations).
    static func bbox(_ ctx: inout Context, _ shapeRef: Tok?, _ tr: Transform) -> (min: SIMD3<Double>, max: SIMD3<Double>)? {
        guard let pds = ctx.entity(shapeRef) else { return nil }
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        var seen: Set<Int> = []
        func visit(_ t: Tok, _ tr: Transform, depth: Int) {
            guard depth < 12, let id = ctx.ref(t), !seen.contains(id), let e = ctx.entities[id] else { return }
            seen.insert(id)
            switch e.type {
            case "IFCCARTESIANPOINT":
                if let p = ctx.point(t) { let w = tr.apply(p); lo = SIMD3(min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)); hi = SIMD3(max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)) }
            case "IFCCARTESIANPOINTLIST3D":
                for c in ctx.list(ctx.arg(e, 0)) { let v = ctx.list(c).compactMap { ctx.num($0) }; if v.count >= 3 { let w = tr.apply(SIMD3(v[0], v[1], v[2])); lo = SIMD3(min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)); hi = SIMD3(max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)) } }
            case "IFCMAPPEDITEM":
                if let map = ctx.entity(ctx.arg(e, 0)) {
                    let combined = ctx.axis2(ctx.arg(map, 0)).then(ctx.cartesianOperator(ctx.arg(e, 1))).then(tr)
                    if let mapped = ctx.entity(ctx.arg(map, 1)) { for sub in ctx.list(ctx.arg(mapped, 3)) { visit(sub, combined, depth: depth + 1) } }
                }
            case "IFCEXTRUDEDAREASOLID":
                let pos = ctx.axis2(ctx.arg(e, 1)).then(tr)
                let depth = ctx.num(ctx.arg(e, 3)) ?? 0
                if let prof = ctx.entity(ctx.arg(e, 0)) {
                    var w = 0.0, h = 0.0
                    switch prof.type {
                    case "IFCCIRCLEHOLLOWPROFILEDEF", "IFCCIRCLEPROFILEDEF": w = 2 * (ctx.num(ctx.arg(prof, 3)) ?? 0); h = w
                    case "IFCRECTANGLEHOLLOWPROFILEDEF", "IFCRECTANGLEPROFILEDEF": w = ctx.num(ctx.arg(prof, 3)) ?? 0; h = ctx.num(ctx.arg(prof, 4)) ?? 0
                    default: break
                    }
                    for (sx, sy, sz) in [(-w / 2, -h / 2, 0.0), (w / 2, h / 2, 0.0), (-w / 2, -h / 2, depth), (w / 2, h / 2, depth)] {
                        let q = pos.apply(SIMD3(sx, sy, sz)); lo = SIMD3(min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)); hi = SIMD3(max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z))
                    }
                }
            default:
                for a in e.args { walk(a, tr, depth: depth + 1) }
            }
        }
        func walk(_ t: Tok, _ tr: Transform, depth: Int) {
            switch t {
            case .ref: visit(t, tr, depth: depth)
            case .list(let l): for x in l { walk(x, tr, depth: depth) }
            default: break
            }
        }
        visit(.ref(ctx.ref(shapeRef) ?? -1), tr, depth: 0)
        _ = pds
        return lo.x.isFinite ? (lo, hi) : nil
    }
}
