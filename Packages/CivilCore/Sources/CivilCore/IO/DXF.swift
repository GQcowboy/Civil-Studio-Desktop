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
        func attdef(_ a: AttributeDefinition, layer: String, z: Double) {
            pair(0, "ATTDEF"); pair(8, layer); point(a.insertion, z: z); num(40, a.height); pair(1, a.defaultValue); pair(3, a.prompt); pair(2, a.tag)
            pair(70, "\((a.isInvisible ? 1 : 0) | (a.isConstant ? 2 : 0))"); num(50, a.rotation * 180 / .pi)
        }
        func entity(_ e: DrawingEntity) {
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
            case .insert(let blockID, let pl, let values):
                guard let def = p.block(id: blockID) else { return }
                let hasAttributes = !def.attributes.isEmpty
                pair(0, "INSERT"); common(e.layer, color: e.color, linetype: e.linetype)
                if hasAttributes { pair(66, "1") }
                pair(2, def.name); point(pl.position, z: e.elevation); num(41, pl.scale.dx); num(42, pl.scale.dy); num(43, 1); num(50, pl.rotation * 180 / .pi)
                if hasAttributes {
                    let t = pl.transform(basePoint: def.basePoint)
                    for a in def.attributes {
                        let value = a.isConstant ? a.defaultValue : (values.first { $0.tag == a.tag }?.value ?? a.defaultValue)
                        let text = t.apply(DrawingEntity(geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: value)))
                        guard case .text(let q, let h, let rot, _) = text.geometry else { continue }
                        pair(0, "ATTRIB"); pair(8, e.layer); point(q, z: e.elevation); num(40, h); pair(1, value); pair(2, a.tag)
                        pair(70, "\((a.isInvisible ? 1 : 0) | (a.isConstant ? 2 : 0))"); num(50, rot * 180 / .pi)
                    }
                    pair(0, "SEQEND"); pair(8, e.layer)
                }
            case .attributeDefinition(let a):
                attdef(a, layer: e.layer, z: e.elevation)
            }
        }

        pair(0, "SECTION"); pair(2, "BLOCKS")
        for b in p.blocks {
            pair(0, "BLOCK"); pair(8, "0"); pair(2, b.name); pair(70, b.attributes.isEmpty ? "0" : "2"); point(b.basePoint); pair(3, b.name)
            if !b.description.isEmpty { pair(4, b.description) }
            for e in b.entities { entity(e) }
            for a in b.attributes { attdef(a, layer: "0", z: 0) }
            pair(0, "ENDBLK"); pair(8, "0")
        }
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "ENTITIES")
        for e in p.entities { entity(e) }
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
