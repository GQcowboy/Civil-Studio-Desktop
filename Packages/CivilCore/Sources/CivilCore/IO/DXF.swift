import Foundation

/// DXF interchange (the AutoCAD drawing exchange format Civil 3D reads and
/// writes with DXFIN/DXFOUT). The writer emits an R12 (AC1009) file, which
/// every CAD package reads; the reader accepts R12 through 2018 group codes
/// for the entity types this app models.
public enum DXFWriter {
    public struct Options: Sendable {
        public var includeCogoPoints = true
        public var includeParcels = true
        public var includeFeatureLines = true
        public var includeAlignments = true
        public var includeSurfaces = false
        public init() {}
    }

    public static func write(project p: Project, options: Options = Options()) -> String {
        var out = ""
        func pair(_ code: Int, _ value: String) { out += "\(code)\n\(value)\n" }
        func num(_ code: Int, _ v: Double) { pair(code, String(format: "%.6f", v)) }
        func point(_ p: Point2D, z: Double = 0, offset: Int = 0) { num(10 + offset, p.x); num(20 + offset, p.y); num(30 + offset, z) }

        let bounds = p.bounds ?? Bounds2D(minX: 0, minY: 0, maxX: 1, maxY: 1)
        var layers = p.layers
        let extra = ["COGO Points", "Parcels", "Feature Lines", "Alignments"]
        for name in extra where !layers.contains(where: { $0.name == name }) {
            layers.append(Layer(name: name, color: name == "Parcels" ? 2 : (name == "Alignments" ? 1 : (name == "Feature Lines" ? 3 : 7))))
        }
        if options.includeSurfaces { for s in p.surfaces where !layers.contains(where: { $0.name == "Surface-\(s.name)" }) { layers.append(Layer(name: "Surface-\(s.name)", color: 8)) } }

        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1009")
        pair(9, "$INSUNITS"); pair(70, p.linearUnit == .meter ? "6" : (p.linearUnit == .usSurveyFoot ? "21" : "2"))
        pair(9, "$EXTMIN"); point(Point2D(x: bounds.minX, y: bounds.minY))
        pair(9, "$EXTMAX"); point(Point2D(x: bounds.maxX, y: bounds.maxY))
        pair(9, "$CLAYER"); pair(8, p.currentLayer)
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "TABLES")
        pair(0, "TABLE"); pair(2, "LTYPE"); pair(70, "6")
        for (name, pattern) in [("CONTINUOUS", [Double]()), ("DASHED", [12.0, -6.0]), ("HIDDEN", [6.0, -3.0]), ("CENTER", [30.0, -6.0, 6.0, -6.0]), ("PHANTOM", [30.0, -6.0, 6.0, -6.0, 6.0, -6.0]), ("DOT", [0.0, -6.0])] {
            pair(0, "LTYPE"); pair(2, name); pair(70, "64"); pair(3, name.capitalized); pair(72, "65"); pair(73, "\(pattern.count)")
            num(40, pattern.reduce(0) { $0 + abs($1) })
            for d in pattern { num(49, d) }
        }
        pair(0, "ENDTAB")
        pair(0, "TABLE"); pair(2, "LAYER"); pair(70, "\(layers.count)")
        for l in layers {
            pair(0, "LAYER"); pair(2, l.name)
            pair(70, "\((l.isFrozen ? 1 : 0) | (l.isLocked ? 4 : 0))")
            pair(62, "\(l.isOn ? l.color : -l.color)")
            pair(6, l.linetype.uppercased())
        }
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "ENTITIES")
        func common(_ layer: String, color: Int?, linetype: String?) {
            pair(8, layer)
            if let c = color { pair(62, "\(c)") }
            if let lt = linetype { pair(6, lt.uppercased()) }
        }
        func polyline(_ v: [PolylineVertex], closed: Bool, layer: String, color: Int?, linetype: String?, z: Double, is3D: [Double]? = nil) {
            pair(0, "POLYLINE"); common(layer, color: color, linetype: linetype); pair(66, "1")
            pair(70, "\((closed ? 1 : 0) | (is3D != nil ? 8 : 0))")
            num(10, 0); num(20, 0); num(30, z)
            for (i, vx) in v.enumerated() {
                pair(0, "VERTEX"); pair(8, layer)
                point(vx.point, z: is3D?[i] ?? z)
                if abs(vx.bulge) > 1e-12 { num(42, vx.bulge) }
                if is3D != nil { pair(70, "32") }
            }
            pair(0, "SEQEND"); pair(8, layer)
        }
        for e in p.entities {
            switch e.geometry {
            case .line(let a, let b):
                pair(0, "LINE"); common(e.layer, color: e.color, linetype: e.linetype); point(a, z: e.elevation); point(b, z: e.elevation, offset: 1)
            case .polyline(let v, let closed):
                polyline(v, closed: closed, layer: e.layer, color: e.color, linetype: e.linetype, z: e.elevation)
            case .circle(let c, let r):
                pair(0, "CIRCLE"); common(e.layer, color: e.color, linetype: e.linetype); point(c, z: e.elevation); num(40, r)
            case .arc(let c, let r, let a0, let a1):
                pair(0, "ARC"); common(e.layer, color: e.color, linetype: e.linetype); point(c, z: e.elevation); num(40, r); num(50, a0 * 180 / .pi); num(51, a1 * 180 / .pi)
            case .point(let q):
                pair(0, "POINT"); common(e.layer, color: e.color, linetype: e.linetype); point(q, z: e.elevation)
            case .text(let q, let h, let rot, let value):
                pair(0, "TEXT"); common(e.layer, color: e.color, linetype: e.linetype); point(q, z: e.elevation); num(40, h); pair(1, value); num(50, rot * 180 / .pi)
            case .xline(let q, let d):
                pair(0, "XLINE"); common(e.layer, color: e.color, linetype: e.linetype); point(q, z: e.elevation); num(11, d.dx); num(21, d.dy); num(31, 0)
            case .ray(let q, let d):
                pair(0, "RAY"); common(e.layer, color: e.color, linetype: e.linetype); point(q, z: e.elevation); num(11, d.dx); num(21, d.dy); num(31, 0)
            }
        }
        if options.includeCogoPoints {
            for pt in p.points {
                pair(0, "POINT"); pair(8, "COGO Points"); point(pt.location.plan, z: pt.location.z)
                pair(0, "TEXT"); pair(8, "COGO Points"); point(pt.location.plan + Vector2D(dx: 0.5, dy: 0.5), z: pt.location.z); num(40, 1.5)
                pair(1, "\(pt.number) \(pt.rawDescription)".trimmingCharacters(in: .whitespaces)); num(50, 0)
            }
        }
        if options.includeParcels {
            for site in p.sites { for pc in site.parcels where pc.vertices.count >= 3 {
                polyline(pc.vertices.map { PolylineVertex($0) }, closed: true, layer: "Parcels", color: nil, linetype: nil, z: 0)
            } }
        }
        if options.includeFeatureLines {
            for site in p.sites { for fl in site.featureLines where fl.points.count >= 2 {
                polyline(fl.points.map { PolylineVertex($0.plan) }, closed: fl.closed, layer: "Feature Lines", color: nil, linetype: nil, z: 0, is3D: fl.points.map(\.z))
            } }
        }
        if options.includeAlignments {
            for a in p.alignments {
                let g = AlignmentGeometry(alignment: a)
                var v: [PolylineVertex] = []
                for e in g.entities {
                    switch e {
                    case .line(let s, _): v.append(PolylineVertex(s))
                    case .arc(let s, _, _, _, let cw, _):
                        let b = tan(abs(e.sweepAngle) / 4)
                        v.append(PolylineVertex(s, bulge: cw ? -b : b))
                    }
                }
                if let last = g.entities.last { v.append(PolylineVertex(last.end)) }
                if v.count >= 2 { polyline(v, closed: false, layer: "Alignments", color: nil, linetype: nil, z: 0) }
            }
        }
        if options.includeSurfaces {
            for s in p.surfaces {
                for t in s.triangles {
                    pair(0, "3DFACE"); pair(8, "Surface-\(s.name)")
                    let a = s.vertices[t.a], b = s.vertices[t.b], c = s.vertices[t.c]
                    for (i, q) in [a, b, c, c].enumerated() { num(10 + i, q.x); num(20 + i, q.y); num(30 + i, q.z) }
                }
            }
        }
        pair(0, "ENDSEC")
        pair(0, "EOF")
        return out
    }
}

public enum DXFReader {
    public struct Result: Sendable {
        public var layers: [Layer] = []
        public var entities: [DrawingEntity] = []
        public var unit: LinearUnit?
        public var skipped: [String: Int] = [:]
        public var warnings: [String] = []
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    public static func read(url: URL) throws -> Result {
        let text = try String(contentsOf: url, encoding: .utf8)
        return try read(text: text)
    }

    public static func read(text: String) throws -> Result {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            if let code = Int(lines[i].trimmingCharacters(in: .whitespaces)) { pairs.append((code, lines[i + 1])) }
            i += 2
        }
        guard !pairs.isEmpty else { throw Failure(description: "Not a DXF file (no group codes).") }
        var r = Result()
        var section = ""
        var k = 0
        var pendingPolyline: (layer: String, color: Int?, linetype: String?, closed: Bool, is3D: Bool, vertices: [PolylineVertex], zs: [Double], elevation: Double)? = nil

        func d(_ s: String) -> Double { Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }

        while k < pairs.count {
            let (code, value) = pairs[k]
            let v = value.trimmingCharacters(in: .whitespaces)
            if code == 0, v == "SECTION", k + 1 < pairs.count { section = pairs[k + 1].1.trimmingCharacters(in: .whitespaces); k += 2; continue }
            if code == 0, v == "ENDSEC" { section = ""; k += 1; continue }
            if code == 0, v == "EOF" { break }
            if section == "HEADER", code == 9, v == "$INSUNITS", k + 1 < pairs.count {
                switch Int(pairs[k + 1].1.trimmingCharacters(in: .whitespaces)) {
                case 6: r.unit = .meter
                case 2, 1: r.unit = .foot
                case 21: r.unit = .usSurveyFoot
                default: break
                }
                k += 2; continue
            }
            if section == "TABLES", code == 0, v == "LAYER" {
                var name = "", color = 7, flags = 0, lt = "Continuous"
                var j = k + 1
                while j < pairs.count, pairs[j].0 != 0 {
                    switch pairs[j].0 {
                    case 2: name = pairs[j].1.trimmingCharacters(in: .whitespaces)
                    case 62: color = Int(pairs[j].1.trimmingCharacters(in: .whitespaces)) ?? 7
                    case 70: flags = Int(pairs[j].1.trimmingCharacters(in: .whitespaces)) ?? 0
                    case 6: lt = pairs[j].1.trimmingCharacters(in: .whitespaces).capitalized
                    default: break
                    }
                    j += 1
                }
                if !name.isEmpty { r.layers.append(Layer(name: name, color: max(1, min(255, abs(color))), isOn: color >= 0, isFrozen: flags & 1 != 0, isLocked: flags & 4 != 0, linetype: lt)) }
                k = j; continue
            }
            if section == "ENTITIES", code == 0 {
                // Collect this entity's groups.
                var g: [(Int, String)] = []
                var j = k + 1
                while j < pairs.count, pairs[j].0 != 0 { g.append(pairs[j]); j += 1 }
                func first(_ c: Int) -> String? { g.first { $0.0 == c }?.1.trimmingCharacters(in: .whitespaces) }
                func all(_ c: Int) -> [String] { g.filter { $0.0 == c }.map { $0.1.trimmingCharacters(in: .whitespaces) } }
                let layer = first(8) ?? "0"
                let color = first(62).flatMap { Int($0) }.flatMap { $0 == 256 || $0 == 0 ? nil : $0 }
                let lt = first(6).map { $0.capitalized }.flatMap { $0 == "Bylayer" ? nil : $0 }
                let z = first(30).map(d) ?? 0
                func add(_ geom: EntityGeometry, z: Double = 0) { r.entities.append(DrawingEntity(layer: layer, color: color, linetype: lt, elevation: z, geometry: geom)) }
                switch v {
                case "LINE":
                    add(.line(start: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), end: Point2D(x: d(first(11) ?? "0"), y: d(first(21) ?? "0"))), z: z)
                case "CIRCLE":
                    add(.circle(center: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), radius: d(first(40) ?? "0")), z: z)
                case "ARC":
                    add(.arc(center: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), radius: d(first(40) ?? "0"), startAngle: d(first(50) ?? "0") * .pi / 180, endAngle: d(first(51) ?? "0") * .pi / 180), z: z)
                case "POINT":
                    add(.point(Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0"))), z: z)
                case "TEXT", "MTEXT":
                    var text = (all(3).joined() + (first(1) ?? ""))
                    if v == "MTEXT" { text = stripMTextFormatting(text) }
                    add(.text(insertion: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), height: d(first(40) ?? "1"), rotation: d(first(50) ?? "0") * .pi / 180, value: text), z: z)
                case "LWPOLYLINE":
                    var verts: [PolylineVertex] = []
                    var cur: Point2D? = nil
                    for (c, val) in g {
                        switch c {
                        case 10:
                            if let p = cur { verts.append(PolylineVertex(p)) }
                            cur = Point2D(x: d(val), y: 0)
                        case 20: cur?.y = d(val)
                        case 42: if let p = cur { verts.append(PolylineVertex(p, bulge: d(val))); cur = nil }
                        default: break
                        }
                    }
                    if let p = cur { verts.append(PolylineVertex(p)) }
                    let flags = Int(first(70) ?? "0") ?? 0
                    add(.polyline(vertices: verts, closed: flags & 1 != 0), z: d(first(38) ?? "0"))
                case "POLYLINE":
                    let flags = Int(first(70) ?? "0") ?? 0
                    if flags & (16 | 64) != 0 { r.skipped["POLYLINE mesh", default: 0] += 1; pendingPolyline = nil }
                    else { pendingPolyline = (layer, color, lt, flags & 1 != 0, flags & 8 != 0, [], [], z) }
                case "VERTEX":
                    if var p = pendingPolyline {
                        let vflags = Int(first(70) ?? "0") ?? 0
                        if vflags & 16 == 0 {  // skip spline frame control points
                            p.vertices.append(PolylineVertex(Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), bulge: d(first(42) ?? "0")))
                            p.zs.append(z)
                        }
                        pendingPolyline = p
                    }
                case "SEQEND":
                    if let p = pendingPolyline, p.vertices.count >= 2 {
                        let elev = p.is3D ? (p.zs.reduce(0, +) / Double(p.zs.count)) : p.elevation
                        r.entities.append(DrawingEntity(layer: p.layer, color: p.color, linetype: p.linetype, elevation: elev, geometry: .polyline(vertices: p.vertices, closed: p.closed)))
                    }
                    pendingPolyline = nil
                case "XLINE":
                    add(.xline(point: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), direction: Vector2D(dx: d(first(11) ?? "1"), dy: d(first(21) ?? "0")).normalized), z: z)
                case "RAY":
                    add(.ray(start: Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0")), direction: Vector2D(dx: d(first(11) ?? "1"), dy: d(first(21) ?? "0")).normalized), z: z)
                case "SPLINE":
                    // Approximate with the fit points when present, else the control points.
                    let fit = zip(all(11), all(21)).map { Point2D(x: d($0), y: d($1)) }
                    let ctrl = zip(all(10), all(20)).map { Point2D(x: d($0), y: d($1)) }
                    let pts = fit.count >= 2 ? fit : ctrl
                    if pts.count >= 2 { add(.polyline(vertices: pts.map { PolylineVertex($0) }, closed: (Int(first(70) ?? "0") ?? 0) & 1 != 0)) }
                    r.skipped["SPLINE (approximated)", default: 0] += 1
                case "ELLIPSE":
                    let c = Point2D(x: d(first(10) ?? "0"), y: d(first(20) ?? "0"))
                    let major = Vector2D(dx: d(first(11) ?? "1"), dy: d(first(21) ?? "0"))
                    let ratio = d(first(40) ?? "1")
                    let t0 = d(first(41) ?? "0"), t1 = d(first(42) ?? "6.283185307")
                    let minor = major.leftNormal * ratio
                    var pts: [PolylineVertex] = []
                    let n = 64
                    var span = t1 - t0
                    if span <= 0 { span += 2 * .pi }
                    for i in 0...n {
                        let t = t0 + span * Double(i) / Double(n)
                        pts.append(PolylineVertex(c + major * cos(t) + minor * sin(t)))
                    }
                    let closed = abs(span - 2 * .pi) < 1e-6
                    if closed { pts.removeLast() }
                    add(.polyline(vertices: pts, closed: closed), z: z)
                    r.skipped["ELLIPSE (approximated)", default: 0] += 1
                default:
                    r.skipped[v, default: 0] += 1
                }
                k = j; continue
            }
            k += 1
        }
        if r.layers.isEmpty { r.layers = [Layer.zero()] }
        if !r.skipped.isEmpty {
            r.warnings.append("Skipped: " + r.skipped.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ") + ".")
        }
        return r
    }

    /// Removes MTEXT inline formatting codes (\P paragraph, \f fonts, {...}).
    static func stripMTextFormatting(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "\\" {
                let next = s.index(after: i)
                guard next < s.endIndex else { break }
                let c = s[next]
                if c == "P" { out.append(" "); i = s.index(after: next); continue }
                if "fFHhQWATCLOolKkpXS".contains(c) {
                    // Skip to the terminating semicolon.
                    if let semi = s[next...].firstIndex(of: ";") { i = s.index(after: semi) } else { i = s.endIndex }
                    continue
                }
                out.append(c); i = s.index(after: next); continue
            }
            if ch == "{" || ch == "}" { i = s.index(after: i); continue }
            out.append(ch); i = s.index(after: i)
        }
        return out
    }
}
