import Foundation

/// Streaming reader for LandXML 1.0–1.2 as written by Civil 3D's
/// `AeccLandXmlSvc`: `<CgPoints>`, `<Surfaces>`, `<Alignments>` (with
/// `<CoordGeom>` and `<Profile>`). Coordinates in LandXML are
/// "northing easting [elevation]".
public final class LandXMLReader: NSObject, XMLParserDelegate {
    public struct Result: Sendable {
        public var unit: LinearUnit?
        public var projectName: String?
        public var points: [CogoPoint] = []
        public var surfaces: [TinSurface] = []
        public var alignments: [Alignment] = []
        public var parcels: [Parcel] = []
        public var pipeNetworks: [PipeNetwork] = []
        public var warnings: [String] = []
    }

    public enum ReadError: Error, LocalizedError {
        case parse(String)
        public var errorDescription: String? {
            if case .parse(let s) = self { return s }
            return nil
        }
    }

    public static func read(data: Data) throws -> Result {
        let reader = LandXMLReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        guard parser.parse() || reader.sawRoot else {
            throw ReadError.parse(parser.parserError?.localizedDescription ?? "Invalid LandXML")
        }
        reader.finish()
        return reader.result
    }

    public static func read(url: URL) throws -> Result {
        try read(data: Data(contentsOf: url))
    }

    private var result = Result()
    private var sawRoot = false
    private var path: [String] = []
    private var text = ""
    private var attrs: [[String: String]] = []

    // Point state
    private var nextAutoNumber = 1

    // Surface state
    private var surfaceName = ""
    private var surfaceDesc = ""
    private var pntIDs: [String: Int] = [:]
    private var pnts: [Point3D] = []
    private var faces: [TinTriangle] = []
    private var faceSkipped = 0

    // Alignment state
    private var alignName = ""
    private var alignStaStart = 0.0
    private var alignDesc = ""
    private var entities: [AlignmentEntity] = []
    private var curveAttrs: [String: String] = [:]
    private var curveStart: Point2D?, curveEnd: Point2D?, curveCenter: Point2D?, curvePI: Point2D?
    private var lineStart: Point2D?, lineEnd: Point2D?
    private var spiralStart: Point2D?, spiralEnd: Point2D?, spiralPI: Point2D?
    private var spiralAttrs: [String: String] = [:]
    private var profiles: [Profile] = []
    private var profileName = ""
    private var profAlignName = ""
    private var pvis: [ProfilePVI] = []
    private var pendingCurveLength: Double? = nil
    private var profSurfaceSamples: [ProfileSample] = []

    // Parcel state
    private var parcelName = ""
    private var parcelAttrs: [String: String] = [:]
    private var parcelPoints: [Point2D] = []
    private var inParcel = false

    // Pipe network state
    private var network: PipeNetwork?
    private var structNames: [String: UUID] = [:]
    private var structName = ""
    private var structAttrs: [String: String] = [:]
    private var structCenter: Point2D?
    private var structDiameter: Double?
    private var structInverts: [(pipe: String, elev: Double)] = []
    private var pendingInverts: [(structure: UUID, pipe: String, elev: Double)] = []
    private var pipeName = ""
    private var pipeAttrs: [String: String] = [:]
    private var pipeDiameter: Double?
    private var pipeThickness: Double?
    private var pipeMaterial: String?
    private var pipeShape: PipeType.Shape = .circular
    private var pipeHeight: Double?
    private var legacyStructs: [(id: UUID, name: String, kind: String, location: Point2D, rim: Double, sump: Double)] = []
    private var legacyPipes: [(id: UUID, name: String, start: UUID, end: UUID, innerDiameter: Double, wall: Double, startInvert: Double, endInvert: Double, material: String)] = []
    private var structKind = "Null Structure"

    private func finish() {}

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(elementName)
        attrs.append(attributes)
        text = ""
        switch elementName {
        case "LandXML": sawRoot = true
        case "Metric": result.unit = .meter
        case "Imperial":
            let lu = attributes["linearUnit"]?.lowercased() ?? "foot"
            result.unit = lu.contains("ussurvey") ? .usSurveyFoot : .foot
        case "Project": result.projectName = attributes["name"]
        case "Surface":
            surfaceName = attributes["name"] ?? "Surface"
            surfaceDesc = attributes["desc"] ?? ""
            pntIDs = [:]; pnts = []; faces = []; faceSkipped = 0
        case "Alignment":
            alignName = attributes["name"] ?? "Alignment"
            alignStaStart = Double(attributes["staStart"] ?? "") ?? 0
            alignDesc = attributes["desc"] ?? ""
            entities = []; profiles = []
        case "Curve":
            curveAttrs = attributes
            curveStart = nil; curveEnd = nil; curveCenter = nil; curvePI = nil
        case "Line": lineStart = nil; lineEnd = nil
        case "Spiral": spiralStart = nil; spiralEnd = nil; spiralPI = nil; spiralAttrs = attributes
        case "Profile": profileName = attributes["name"] ?? ""
        case "ProfAlign":
            profAlignName = attributes["name"] ?? (profileName.isEmpty ? "Layout" : profileName)
            pvis = []; pendingCurveLength = nil
        case "ProfSurf":
            profAlignName = attributes["name"] ?? "Surface"
            profSurfaceSamples = []
        case "Parcel":
            parcelName = attributes["name"] ?? "Parcel"
            parcelAttrs = attributes
            parcelPoints = []
            inParcel = true
        case "PipeNetwork":
            network = PipeNetwork(name: attributes["name"] ?? "Network", description: attributes["desc"] ?? "")
            structNames = [:]; pendingInverts = []; legacyStructs = []; legacyPipes = []
        case "Struct":
            structName = attributes["name"] ?? "Structure"
            structAttrs = attributes
            structCenter = nil; structDiameter = nil; structInverts = []; structKind = "Null Structure"
        case "CircStruct": structDiameter = Double(attributes["diameter"] ?? ""); structKind = "Concentric Cylindrical Structure"
        case "RectStruct":
            structDiameter = Double(attributes["length"] ?? attributes["width"] ?? ""); structKind = "Rectangular Structure"
        case "Invert":
            if let e = Double(attributes["elev"] ?? ""), let ref = attributes["refPipe"] { structInverts.append((ref, e)) }
        case "Pipe":
            pipeName = attributes["name"] ?? "Pipe"
            pipeAttrs = attributes
            pipeDiameter = nil; pipeThickness = nil; pipeMaterial = nil; pipeShape = .circular; pipeHeight = nil
        case "CircPipe":
            pipeDiameter = Double(attributes["diameter"] ?? "")
            pipeThickness = Double(attributes["thickness"] ?? "")
            pipeMaterial = attributes["material"]
        case "RectPipe", "EggPipe", "ElliPipe":
            pipeDiameter = Double(attributes["width"] ?? attributes["height"] ?? "")
            pipeHeight = Double(attributes["height"] ?? attributes["width"] ?? "")
            pipeThickness = Double(attributes["thickness"] ?? "")
            pipeMaterial = attributes["material"]
            pipeShape = elementName == "RectPipe" ? .rectangular : .elliptical
        default: break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    private func numbers(_ s: String) -> [Double] {
        s.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }).compactMap { Double($0) }
    }

    /// LandXML "N E [Z]" to a drawing point.
    private func point2(_ s: String) -> Point2D? {
        let v = numbers(s)
        guard v.count >= 2 else { return nil }
        return Point2D(easting: v[1], northing: v[0])
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let a = attrs.last ?? [:]
        let parent = path.count >= 2 ? path[path.count - 2] : ""
        switch elementName {
        case "CgPoint":
            if parent == "CgPoints" {
                let v = numbers(text)
                if v.count >= 2 {
                    let name = a["name"]
                    let number = name.flatMap { Int($0) } ?? nextAutoNumber
                    nextAutoNumber = max(nextAutoNumber, number + 1)
                    let p = Point3D(easting: v[1], northing: v[0], elevation: v.count > 2 ? v[2] : 0)
                    result.points.append(CogoPoint(number: number, name: (name != nil && Int(name!) == nil) ? name : nil, location: p, rawDescription: a["desc"] ?? a["code"] ?? ""))
                }
            }
        case "P":
            if parent == "Pnts" {
                let v = numbers(text)
                if v.count >= 3, let id = a["id"] {
                    pntIDs[id] = pnts.count
                    pnts.append(Point3D(easting: v[1], northing: v[0], elevation: v[2]))
                }
            }
        case "F":
            if parent == "Faces" {
                // Faces flagged i="1" are invisible (outside boundary) in LandXML 1.1+.
                if a["i"] == "1" { break }
                let ids = text.split(separator: " ").map(String.init)
                if ids.count >= 3, let i0 = pntIDs[ids[0]], let i1 = pntIDs[ids[1]], let i2 = pntIDs[ids[2]] {
                    faces.append(TinTriangle(i0, i1, i2))
                } else { faceSkipped += 1 }
            }
        case "Surface":
            var s = TinSurface(name: surfaceName, description: surfaceDesc, vertices: pnts, triangles: faces)
            if faces.isEmpty, pnts.count >= 3 {
                let r = DelaunayTriangulator.triangulate(pnts)
                s.vertices = r.vertices; s.triangles = r.triangles
                result.warnings.append("Surface \(surfaceName) had no faces; triangulated \(pnts.count) points.")
            }
            if faceSkipped > 0 { result.warnings.append("Surface \(surfaceName): \(faceSkipped) faces referenced unknown points.") }
            if let r = result.unit { s.majorContourInterval = r.defaultMajorContourInterval; s.minorContourInterval = r.defaultMinorContourInterval }
            result.surfaces.append(s)
        case "Start":
            let p = point2(text)
            if inParcel, let p, parcelPoints.last.map({ $0.distance(to: p) > 1e-6 }) ?? true, parent == "Line" || parent == "Curve" { parcelPoints.append(p) }
            switch parent {
            case "Line": lineStart = p
            case "Curve": curveStart = p
            case "Spiral": spiralStart = p
            default: break
            }
        case "End":
            let p = point2(text)
            if inParcel, let p, parent == "Line" || parent == "Curve" {
                if parcelPoints.last.map({ $0.distance(to: p) > 1e-6 }) ?? true { parcelPoints.append(p) }
            }
            switch parent {
            case "Line": lineEnd = p
            case "Curve": curveEnd = p
            case "Spiral": spiralEnd = p
            default: break
            }
        case "Center":
            if parent == "Curve" { curveCenter = point2(text) } else if parent == "Struct" { structCenter = point2(text) }
        case "PntList2D" where parent == "Parcel" || (inParcel && parent == "CoordGeom"):
            let v = numbers(text)
            var i = 0
            while i + 1 < v.count { parcelPoints.append(Point2D(easting: v[i + 1], northing: v[i])); i += 2 }
        case "Parcel":
            inParcel = false
            if let f = parcelPoints.first, let l = parcelPoints.last, parcelPoints.count > 3, f.distance(to: l) < 1e-6 { parcelPoints.removeLast() }
            if parcelPoints.count >= 3 {
                var pc = Parcel(number: result.parcels.count + 1, name: parcelName, description: parcelAttrs["desc"] ?? "", style: parcelAttrs["class"] ?? "Property", vertices: parcelPoints)
                if let n = Int(parcelAttrs["parcelNumber"] ?? "") { pc.number = n }
                result.parcels.append(pc)
            } else {
                result.warnings.append("Parcel \(parcelName) has fewer than 3 vertices; skipped.")
            }
        case "Struct":
            if network != nil, let c = structCenter {
                let rim = Double(structAttrs["elevRim"] ?? "") ?? 0
                let sump = Double(structAttrs["elevSump"] ?? "") ?? rim - 2
                let id = UUID()
                legacyStructs.append((id, structName, structKind, c, rim, sump))
                structNames[structName] = id
                for inv in structInverts { pendingInverts.append((id, inv.pipe, inv.elev)) }
            }
        case "Pipe":
            if network != nil, let rs = pipeAttrs["refStart"], let re = pipeAttrs["refEnd"], let sid = structNames[rs], let eid = structNames[re] {
                let d = pipeDiameter ?? 0.3
                let invs = pendingInverts.filter { $0.pipe == pipeName }
                let a = legacyStructs.first { $0.id == sid }!, b = legacyStructs.first { $0.id == eid }!
                let si = invs.first { $0.structure == sid }?.elev ?? a.sump
                let ei = invs.first { $0.structure == eid }?.elev ?? b.sump
                legacyPipes.append((UUID(), pipeName, sid, eid, d, pipeThickness ?? d * 0.1, si, ei, pipeMaterial ?? "Concrete"))
                if pipeShape != .circular { result.warnings.append("Pipe \(pipeName): \(pipeShape.rawValue) section imported as circular of its width.") }
            } else if network != nil {
                result.warnings.append("Pipe \(pipeName) references unknown structures; skipped.")
            }
        case "PipeNetwork":
            if var net = network {
                let m = PipeNetwork.migrate(structures: legacyStructs, pipes: legacyPipes)
                net.runs = m.runs; net.structures = m.structures; net.pendingPipeTypes = m.types
                result.pipeNetworks.append(net)
            }
            network = nil
        case "PI":
            if parent == "Curve" { curvePI = point2(text) } else if parent == "Spiral" { spiralPI = point2(text) }
        case "Line":
            if parent == "CoordGeom", !inParcel, let s = lineStart, let e = lineEnd { entities.append(.line(start: s, end: e)) }
        case "Curve":
            if parent == "CoordGeom", !inParcel, let s = curveStart, let e = curveEnd {
                let r = Double(curveAttrs["radius"] ?? "") ?? 0
                let rot = (curveAttrs["rot"] ?? "cw").lowercased()
                let cw = rot == "cw"
                var c = curveCenter
                if c == nil, r > 0 {
                    // Reconstruct the center from the chord and radius.
                    let mid = s.interpolated(to: e, t: 0.5)
                    let chord = s.distance(to: e)
                    let h = max(0, r * r - chord * chord / 4).squareRoot()
                    let d = (e - s).normalized
                    let n = cw ? Vector2D(dx: d.dy, dy: -d.dx) : d.leftNormal
                    c = mid + n * h
                }
                if let c, r > 0 {
                    let pi = curvePI ?? AlignmentGeometry.piFor(start: s, end: e, center: c, clockwise: cw)
                    entities.append(.arc(start: s, end: e, center: c, radius: r, clockwise: cw, pi: pi))
                } else {
                    entities.append(.line(start: s, end: e))
                }
            }
        case "Spiral":
            if parent == "CoordGeom", let s = spiralStart, let e = spiralEnd {
                let chords = LandXMLReader.spiralChords(start: s, end: e, pi: spiralPI, attrs: spiralAttrs)
                for i in 0..<(chords.count - 1) { entities.append(.line(start: chords[i], end: chords[i + 1])) }
                result.warnings.append("Alignment \(alignName): spiral approximated by \(chords.count - 1) chords.")
            }
        case "PVI":
            if parent == "ProfAlign" {
                let v = numbers(text)
                if v.count >= 2 { pvis.append(ProfilePVI(station: v[0], elevation: v[1], curveLength: 0)) }
            }
        case "ParaCurve":
            if parent == "ProfAlign" {
                let v = numbers(text)
                if v.count >= 2 { pvis.append(ProfilePVI(station: v[0], elevation: v[1], curveLength: Double(a["length"] ?? "") ?? 0)) }
            }
        case "CircCurve":
            if parent == "ProfAlign" {
                let v = numbers(text)
                // Approximate a circular vertical curve by a parabola of the same length.
                if v.count >= 2 { pvis.append(ProfilePVI(station: v[0], elevation: v[1], curveLength: Double(a["length"] ?? "") ?? 0)) }
            }
        case "ProfAlign":
            if !pvis.isEmpty {
                // Civil 3D writes sampled surface profiles as ProfAlign too: no
                // vertical curves and one PVI per sample. Keep those as surface
                // profiles so they draw and behave like existing ground.
                let hasCurves = pvis.contains { $0.curveLength > 0 }
                if !hasCurves, pvis.count > 60 || profAlignName.localizedCaseInsensitiveContains("surface") {
                    profiles.append(Profile(name: profAlignName, kind: .surface, samples: pvis.map { ProfileSample(station: $0.station, elevation: $0.elevation) }))
                } else {
                    profiles.append(Profile(name: profAlignName, kind: .layout, pvis: pvis))
                }
            }
        case "PntList2D":
            if parent == "ProfSurf" {
                let v = numbers(text)
                var i = 0
                while i + 1 < v.count { profSurfaceSamples.append(ProfileSample(station: v[i], elevation: v[i + 1])); i += 2 }
            }
        case "ProfSurf":
            if !profSurfaceSamples.isEmpty { profiles.append(Profile(name: profAlignName, kind: .surface, samples: profSurfaceSamples)) }
        case "Alignment":
            var al = Alignment(name: alignName, description: alignDesc, startingStation: alignStaStart)
            al.pis = LandXMLReader.pis(from: entities)
            al.importedEntities = entities.isEmpty ? nil : entities
            al.profiles = profiles
            if let u = result.unit { al.majorStationInterval = u.defaultMajorStationInterval; al.minorStationInterval = u.defaultMinorStationInterval }
            result.alignments.append(al)
        default: break
        }
        path.removeLast()
        attrs.removeLast()
        text = ""
    }

    /// Approximates a clothoid (LandXML `Spiral`) by chords. Curvature varies
    /// linearly from 1/radiusStart to 1/radiusEnd over the length; the heading
    /// at the start is the direction from Start to the PI. Residual closure
    /// error against the declared End is distributed along the chords.
    static func spiralChords(start: Point2D, end: Point2D, pi: Point2D?, attrs: [String: String], segments: Int = 16) -> [Point2D] {
        func radius(_ key: String) -> Double {
            let v = (attrs[key] ?? "INF").uppercased()
            if v == "INF" { return .infinity }
            return Double(v) ?? .infinity
        }
        let length = Double(attrs["length"] ?? "") ?? start.distance(to: end)
        guard length > 0, let pi, pi.distance(to: start) > 1e-9 else { return [start, end] }
        let cw = (attrs["rot"] ?? "cw").lowercased() == "cw"
        let sign: Double = cw ? -1 : 1
        let r1 = radius("radiusStart"), r2 = radius("radiusEnd")
        let k1 = r1.isFinite ? sign / r1 : 0, k2 = r2.isFinite ? sign / r2 : 0
        let theta0 = (pi - start).angle
        // Integrate heading with fine steps, emit `segments` chords.
        let steps = segments * 8
        let ds = length / Double(steps)
        var x = start.x, y = start.y
        var pts: [Point2D] = [start]
        for i in 0..<steps {
            let sMid = (Double(i) + 0.5) * ds
            let theta = theta0 + k1 * sMid + (k2 - k1) * sMid * sMid / (2 * length)
            x += cos(theta) * ds; y += sin(theta) * ds
            if (i + 1) % 8 == 0 { pts.append(Point2D(x: x, y: y)) }
        }
        // Close onto the declared end point.
        if let last = pts.last {
            let ex = end.x - last.x, ey = end.y - last.y
            let n = Double(pts.count - 1)
            for i in 1..<pts.count { pts[i] = Point2D(x: pts[i].x + ex * Double(i) / n, y: pts[i].y + ey * Double(i) / n) }
        }
        return pts
    }

    /// Recovers a PI layout from solved entities: tangents meet at PIs, arcs
    /// contribute their PI and radius.
    static func pis(from entities: [AlignmentEntity]) -> [AlignmentPI] {
        guard let first = entities.first else { return [] }
        var pis: [AlignmentPI] = [AlignmentPI(location: first.start)]
        for (i, e) in entities.enumerated() {
            switch e {
            case .arc(_, _, _, let r, _, let pi):
                pis.append(AlignmentPI(location: pi, radius: r))
            case .line(_, let end):
                let nextIsArc = i + 1 < entities.count && entities[i + 1].isCurve
                if !nextIsArc { pis.append(AlignmentPI(location: end)) }
            }
        }
        // Remove consecutive duplicates.
        var out: [AlignmentPI] = []
        for p in pis where out.last.map({ $0.location.distance(to: p.location) > 1e-6 }) ?? true { out.append(p) }
        return out
    }
}

extension AlignmentGeometry {
    /// PI of an arc from its start, end and center: intersection of the tangents.
    static func piFor(start: Point2D, end: Point2D, center: Point2D, clockwise: Bool) -> Point2D {
        let rs = start - center, re = end - center
        let ts = clockwise ? Vector2D(dx: rs.dy, dy: -rs.dx) : rs.leftNormal
        let te = clockwise ? Vector2D(dx: re.dy, dy: -re.dx) : re.leftNormal
        let denom = ts.cross(te)
        guard abs(denom) > 1e-12 else { return start.interpolated(to: end, t: 0.5) }
        let t = (end - start).cross(te) / denom
        return start + ts * t
    }
}
