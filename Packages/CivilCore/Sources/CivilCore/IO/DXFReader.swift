import Foundation

/// DXF import (DXFIN). Reads ASCII DXF with any line endings and code page,
/// and binary DXF (R12 one-byte and R13+ two-byte group codes), from R12
/// through AutoCAD 2018. Model-space entities, the block table (named blocks
/// become `BlockDefinition`s and INSERTs become block references with their
/// attribute values; anonymous dimension/hatch blocks are expanded in place),
/// hatch boundaries, solids, 3D faces (also collected into surfaces), text
/// and the layer table are imported; paper-space entities are skipped. Pass
/// `expandInserts: true` to flatten every INSERT into plain entities instead.
public enum DXFReader {
    public struct Result: Sendable {
        public var layers: [Layer] = []
        public var entities: [DrawingEntity] = []
        /// TIN surfaces built from 3DFACE meshes, one per layer.
        public var surfaces: [TinSurface] = []
        public var unit: LinearUnit?
        public var version: String = ""
        public var skipped: [String: Int] = [:]
        public var warnings: [String] = []
        /// Named block definitions (anonymous `*…` blocks are expanded, not kept).
        public var blocks: [BlockDefinition] = []
        /// Number of block definitions in the file (named and anonymous).
        public var blockCount = 0
        /// Block references read (one per array cell).
        public var insertCount = 0
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    public struct Pair { public var code: Int; public var value: String }

    /// Drawings older than AutoCAD 2007 spell a character outside their code page as \U+XXXX (UTF-16, so
    /// some take two). This puts the characters back.
    public static func unescapeUnicode(_ s: String) -> String {
        guard s.contains("\\U+") else { return s }
        var units: [UInt16] = []
        let u = Array(s.utf16)
        var i = 0
        func hex(_ c: UInt16) -> UInt16? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        while i < u.count {
            if u[i] == 92, i + 6 < u.count, u[i + 1] == 85, u[i + 2] == 43,
               let a = hex(u[i + 3]), let b = hex(u[i + 4]), let c = hex(u[i + 5]), let d = hex(u[i + 6]) {
                units.append(a << 12 | b << 8 | c << 4 | d)
                i += 7
            } else { units.append(u[i]); i += 1 }
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: Entry points

    public static func read(url: URL, expandInserts: Bool = false) throws -> Result {
        try read(data: try Data(contentsOf: url), expandInserts: expandInserts)
    }

    public static func read(text: String, expandInserts: Bool = false) throws -> Result {
        try read(pairs: tokenize(text), expandInserts: expandInserts)
    }

    public static func read(data: Data, expandInserts: Bool = false) throws -> Result {
        if data.starts(with: Array("AutoCAD Binary DXF".utf8)) { return try read(pairs: try tokenizeBinary(data), expandInserts: expandInserts) }
        // ASCII: AutoCAD writes CRLF and, before 2007, the ANSI code page.
        let text: String
        if let s = String(data: data, encoding: .utf8) { text = s }
        else if let s = String(data: data, encoding: .windowsCP1252) { text = s }
        else if let s = String(data: data, encoding: .isoLatin1) { text = s }
        else if let s = String(data: data, encoding: .utf16) { text = s }
        else { throw Failure(description: "Cannot decode the file as text.") }
        return try read(pairs: tokenize(text), expandInserts: expandInserts)
    }

    // MARK: Tokenizers

    /// Splits group-code/value lines. Works on unicode scalars so "\r\n"
    /// (one Swift Character) and bare "\r" both count as line breaks.
    public static func tokenize(_ text: String) -> [Pair] {
        var lines: [String] = []
        lines.reserveCapacity(text.utf8.count / 8)
        var current = String.UnicodeScalarView()
        var sawCR = false
        for u in text.unicodeScalars {
            if u == "\n" || u == "\r" {
                if u == "\n", sawCR { sawCR = false; continue }   // the \n of a \r\n
                sawCR = u == "\r"
                lines.append(String(current)); current = String.UnicodeScalarView()
            } else {
                sawCR = false
                current.append(u)
            }
        }
        lines.append(String(current))
        var pairs: [Pair] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            var codeText = lines[i].trimmingCharacters(in: .whitespaces)
            if codeText.hasPrefix("\u{FEFF}") { codeText.removeFirst() }
            if let code = Int(codeText) { pairs.append(Pair(code: code, value: unescapeUnicode(lines[i + 1]))) }
            i += 2
        }
        return pairs
    }

    /// Binary DXF: 22-byte sentinel, then (code, value) with value types by code range.
    static func tokenizeBinary(_ data: Data) throws -> [Pair] {
        let bytes = [UInt8](data)
        var i = 22
        guard bytes.count > 24 else { throw Failure(description: "Binary DXF is truncated.") }
        let twoByteCodes = bytes[22] == 0 && bytes[23] == 0   // R13+; R12 uses one byte with 255 escape
        var pairs: [Pair] = []
        func readCode() -> Int? {
            if twoByteCodes {
                guard i + 1 < bytes.count else { return nil }
                let c = Int(bytes[i]) | (Int(bytes[i + 1]) << 8); i += 2; return c
            }
            guard i < bytes.count else { return nil }
            let b = Int(bytes[i]); i += 1
            if b == 255 { guard i + 1 < bytes.count else { return nil }; let c = Int(bytes[i]) | (Int(bytes[i + 1]) << 8); i += 2; return c }
            return b
        }
        func int(_ n: Int) -> Int64 {
            var v: Int64 = 0
            for k in 0..<n { v |= Int64(bytes[i + k]) << (8 * k) }
            i += n
            return v
        }
        while let code = readCode() {
            switch code {
            case 10...59, 110...149, 210...239, 460...469, 1010...1059:
                guard i + 8 <= bytes.count else { break }
                let bits = UInt64(int(8))
                pairs.append(Pair(code: code, value: String(Double(bitPattern: bits))))
            case 60...79, 170...179, 270...289, 370...389, 400...409, 1060...1070:
                guard i + 2 <= bytes.count else { break }
                pairs.append(Pair(code: code, value: String(Int16(truncatingIfNeeded: int(2)))))
            case 90...99, 420...429, 440...459, 1071:
                guard i + 4 <= bytes.count else { break }
                pairs.append(Pair(code: code, value: String(Int32(truncatingIfNeeded: int(4)))))
            case 160...169:
                guard i + 8 <= bytes.count else { break }
                pairs.append(Pair(code: code, value: String(int(8))))
            case 290...299:
                guard i + 1 <= bytes.count else { break }
                pairs.append(Pair(code: code, value: String(int(1))))
            default:
                // NUL-terminated string.
                var end = i
                while end < bytes.count, bytes[end] != 0 { end += 1 }
                let s = String(decoding: bytes[i..<end], as: UTF8.self)
                i = min(end + 1, bytes.count)
                pairs.append(Pair(code: code, value: unescapeUnicode(s)))
            }
            if i >= bytes.count { break }
        }
        return pairs
    }

    // MARK: Raw model

    /// An entity's groups, plus nested entities (VERTEX for POLYLINE, ATTRIB for INSERT).
    struct Raw {
        var type: String
        var groups: [Pair]
        var children: [Raw] = []

        func first(_ c: Int) -> String? { groups.first { $0.code == c }?.value.trimmingCharacters(in: .whitespaces) }
        func all(_ c: Int) -> [String] { groups.filter { $0.code == c }.map { $0.value.trimmingCharacters(in: .whitespaces) } }
        func d(_ c: Int, _ def: Double = 0) -> Double { first(c).flatMap(Double.init) ?? def }
        func i(_ c: Int, _ def: Int = 0) -> Int { first(c).flatMap { Int($0) ?? Double($0).map { Int($0) } } ?? def }
        func point(_ c: Int) -> Point2D { Point2D(x: d(c), y: d(c + 10)) }
        var layer: String { first(8) ?? "0" }
        /// nil = ByLayer (256), 0 = ByBlock.
        var color: Int? { first(62).flatMap { Int($0) }.flatMap { $0 == 256 ? nil : ($0 == 0 ? 0 : abs($0)) } }
        var linetype: String? { first(6).map { $0.capitalized }.flatMap { $0 == "Bylayer" ? nil : ($0 == "Byblock" ? DrawingEntity.byBlockLinetype : $0) } }
        var isPaperSpace: Bool { i(67) == 1 }
        /// Extrusion direction Z; -1 means a mirrored object coordinate system.
        var extrusionZ: Double { d(230, 1) }
    }

    struct Block {
        var name: String
        var base: Point2D
        var flags: Int = 0
        var description: String = ""
        var entities: [Raw]
        var isAnonymous: Bool { name.hasPrefix("*") }
        var isXref: Bool { flags & 4 != 0 }
    }

    final class Context {
        var result = Result()
        var blocks: [String: Block] = [:]
        /// Ids given to the named blocks kept as definitions.
        var blockIDs: [String: UUID] = [:]
        /// Where converted entities go: model space, or the block being defined.
        var sink: [DrawingEntity] = []
        var expandInserts = false
        var faces: [String: [(Point3D, Point3D, Point3D)]] = [:]
        var layersSeen: Set<String> = []
    }

    // MARK: Parsing

    static func read(pairs: [Pair], expandInserts: Bool = false) throws -> Result {
        guard !pairs.isEmpty else { throw Failure(description: "Not a DXF file: no group codes found (the file is neither ASCII DXF nor binary DXF).") }
        let ctx = Context()
        ctx.expandInserts = expandInserts
        var k = 0
        var section = ""
        func trimmed(_ p: Pair) -> String { p.value.trimmingCharacters(in: .whitespaces) }

        /// Collects one entity starting at `k` (which points at its 0 group), with nested VERTEX/ATTRIB.
        func collectEntity() -> Raw {
            let type = trimmed(pairs[k]).uppercased()
            k += 1
            var groups: [Pair] = []
            while k < pairs.count, pairs[k].code != 0 { groups.append(pairs[k]); k += 1 }
            var raw = Raw(type: type, groups: groups)
            if type == "POLYLINE" || (type == "INSERT" && raw.i(66) == 1) {
                while k < pairs.count {
                    let t = trimmed(pairs[k]).uppercased()
                    if t == "SEQEND" { _ = collectEntity(); break }
                    if t == "VERTEX" || t == "ATTRIB" { raw.children.append(collectEntity()) } else { break }
                }
            }
            return raw
        }

        var modelSpace: [Raw] = []
        while k < pairs.count {
            let p = pairs[k]
            let v = trimmed(p)
            if p.code == 0, v == "SECTION", k + 1 < pairs.count { section = trimmed(pairs[k + 1]).uppercased(); k += 2; continue }
            if p.code == 0, v == "ENDSEC" { section = ""; k += 1; continue }
            if p.code == 0, v == "EOF" { break }
            switch section {
            case "HEADER":
                if p.code == 9, k + 1 < pairs.count {
                    let name = v.uppercased(), val = trimmed(pairs[k + 1])
                    if name == "$INSUNITS" {
                        switch Int(val) {
                        case 6: ctx.result.unit = .meter
                        case 1, 2: ctx.result.unit = .foot
                        case 21: ctx.result.unit = .usSurveyFoot
                        default: break
                        }
                    } else if name == "$ACADVER" { ctx.result.version = val }
                    k += 2; continue
                }
                k += 1
            case "TABLES":
                if p.code == 0, v == "LAYER", k + 1 < pairs.count {
                    let raw = collectEntity()
                    if let name = raw.first(2), !name.isEmpty {
                        let color = raw.first(62).flatMap { Int($0) } ?? 7
                        let flags = raw.i(70)
                        ctx.result.layers.append(Layer(name: name, color: max(1, min(255, abs(color))), isOn: color >= 0, isFrozen: flags & 1 != 0, isLocked: flags & 4 != 0, linetype: raw.first(6).map { $0.capitalized } ?? "Continuous"))
                    }
                    continue
                }
                k += 1
            case "BLOCKS":
                if p.code == 0, v == "BLOCK" {
                    let header = collectEntity()
                    var block = Block(name: header.first(2) ?? "", base: header.point(10), flags: header.i(70), description: header.first(4) ?? "", entities: [])
                    while k < pairs.count {
                        let t = trimmed(pairs[k]).uppercased()
                        if t == "ENDBLK" { _ = collectEntity(); break }
                        if t == "ENDSEC" || t == "SECTION" || t == "EOF" { break }
                        block.entities.append(collectEntity())
                    }
                    if !block.name.isEmpty { ctx.blocks[block.name] = block }
                    continue
                }
                k += 1
            case "ENTITIES":
                if p.code == 0 { modelSpace.append(collectEntity()); continue }
                k += 1
            default:
                k += 1
            }
        }
        return finish(ctx, modelSpace: modelSpace, expandInserts: expandInserts)
    }

    /// Turns the blocks and model-space entities gathered in a context into
    /// the result: block definitions, converted entities, 3DFACE surfaces and
    /// the layers used. DWG import gathers the same things from a binary
    /// drawing and finishes here too.
    static func finish(_ ctx: Context, modelSpace: [Raw], expandInserts: Bool) -> Result {
        ctx.result.blockCount = ctx.blocks.count

        // Named blocks become definitions (ids first, so nested references resolve).
        if !expandInserts {
            let kept = ctx.blocks.values.filter { !$0.isAnonymous && !$0.isXref && !["*MODEL_SPACE", "*PAPER_SPACE"].contains($0.name.uppercased()) && !$0.name.uppercased().hasPrefix("*PAPER_SPACE") }
            for b in kept { ctx.blockIDs[b.name] = UUID() }
            for b in kept.sorted(by: { $0.name < $1.name }) {
                var def = BlockDefinition(id: ctx.blockIDs[b.name]!, name: b.name, description: b.description, basePoint: b.base)
                ctx.sink = []
                for child in b.entities where !child.isPaperSpace {
                    if child.type == "ATTDEF" {
                        def.attributes.append(attributeDefinition(child))
                    } else {
                        convert(child, transform: .identity, zOffset: 0, scale: (1, 1), depth: 1, ctx)
                    }
                }
                def.entities = ctx.sink
                ctx.result.blocks.append(def)
            }
            for b in ctx.blocks.values where b.isXref { ctx.result.skipped["BLOCK (xref)", default: 0] += 1 }
        }
        ctx.sink = []
        for raw in modelSpace where !raw.isPaperSpace {
            convert(raw, transform: .identity, zOffset: 0, scale: (1, 1), depth: 0, ctx)
        }
        ctx.result.entities = ctx.sink
        // Surfaces from 3DFACE meshes.
        for (layer, tris) in ctx.faces.sorted(by: { $0.key < $1.key }) where tris.count >= 3 {
            var verts: [Point3D] = []
            var index: [String: Int] = [:]
            var triangles: [TinTriangle] = []
            func idx(_ p: Point3D) -> Int {
                let key = String(format: "%.4f,%.4f,%.4f", p.x, p.y, p.z)
                if let i = index[key] { return i }
                verts.append(p); index[key] = verts.count - 1; return verts.count - 1
            }
            for (a, b, c) in tris { triangles.append(TinTriangle(idx(a), idx(b), idx(c))) }
            ctx.result.surfaces.append(TinSurface(name: "DXF \(layer)", description: "3DFACE mesh from DXF layer \(layer)", vertices: verts, triangles: triangles))
        }
        for name in ctx.layersSeen where !ctx.result.layers.contains(where: { $0.name == name }) { ctx.result.layers.append(Layer(name: name)) }
        if ctx.result.layers.isEmpty { ctx.result.layers = [Layer.zero()] }
        if !ctx.result.skipped.isEmpty {
            ctx.result.warnings.append("Skipped: " + ctx.result.skipped.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ") + ".")
        }
        return ctx.result
    }

    // MARK: Conversion

    /// Converts one raw entity into drawing entities under an INSERT transform.
    /// `scale` carries the (possibly non-uniform) block scale so circles and
    /// arcs can be tessellated when they would not stay circular.
    static func convert(_ raw: Raw, transform t: Transform2D, zOffset: Double, scale: (Double, Double), depth: Int, _ ctx: Context) {
        let r = ctx.result
        _ = r
        let nonUniform = abs(abs(scale.0) - abs(scale.1)) > 1e-9
        let mirroredOCS = raw.extrusionZ < 0
        func ocs(_ p: Point2D) -> Point2D { mirroredOCS ? Point2D(x: -p.x, y: p.y) : p }
        func add(_ geom: EntityGeometry, z: Double = 0) {
            ctx.layersSeen.insert(raw.layer)
            var e = DrawingEntity(layer: raw.layer, color: raw.color, linetype: raw.linetype, elevation: z + zOffset, geometry: geom)
            if nonUniform, case .circle = geom { e = tessellated(e) }
            if nonUniform, case .arc = geom { e = tessellated(e) }
            ctx.sink.append(t.apply(e))
        }
        func addPolyline(_ v: [PolylineVertex], closed: Bool, z: Double = 0) {
            guard v.count >= 2 else { return }
            add(.polyline(vertices: v, closed: closed), z: z)
        }
        switch raw.type {
        case "LINE":
            add(.line(start: raw.point(10), end: raw.point(11)), z: raw.d(30))
        case "CIRCLE":
            var c = raw.point(10)
            if mirroredOCS { c = ocs(c) }
            add(.circle(center: c, radius: raw.d(40)), z: raw.d(30))
        case "ARC":
            var c = raw.point(10)
            var a0 = raw.d(50) * .pi / 180, a1 = raw.d(51) * .pi / 180
            if mirroredOCS { c = ocs(c); let s = a0; a0 = .pi - a1; a1 = .pi - s }
            add(.arc(center: c, radius: raw.d(40), startAngle: a0, endAngle: a1), z: raw.d(30))
        case "POINT":
            add(.point(ocs(raw.point(10))), z: raw.d(30))
        case "TEXT", "ATTRIB", "ATTDEF":
            if raw.type == "ATTDEF" { break }  // attribute prompts are not drawing text
            var ins = raw.point(10)
            if raw.i(72) != 0 || raw.i(73) != 0, raw.first(11) != nil { ins = raw.point(11) }
            var rot = raw.d(50) * .pi / 180
            if mirroredOCS { ins = ocs(ins); rot = .pi - rot }
            let value = raw.first(1) ?? ""
            if !value.isEmpty { add(.text(insertion: ins, height: raw.d(40, 1), rotation: rot, value: value), z: raw.d(30)) }
        case "MTEXT":
            let text = stripMTextFormatting(raw.all(3).joined() + (raw.first(1) ?? ""))
            var rot = raw.d(50) * .pi / 180
            if raw.first(11) != nil, raw.first(50) == nil { rot = Vector2D(dx: raw.d(11), dy: raw.d(21)).angle }
            let h = raw.d(40, 1)
            // MTEXT inserts at its attachment point (1 = top-left by default): move to a baseline-ish origin.
            var ins = raw.point(10)
            let attach = raw.i(71, 1)
            let dir = Vector2D(dx: cos(rot), dy: sin(rot)), up = dir.leftNormal
            let lines = text.components(separatedBy: " ").count > 0 ? max(1, text.components(separatedBy: "\u{2028}").count) : 1
            switch attach {
            case 1, 2, 3: ins = ins + up * (-h * 1.0)
            case 4, 5, 6: ins = ins + up * (-h * 0.5)
            default: break
            }
            _ = lines
            if attach == 2 || attach == 5 || attach == 8 { ins = ins + dir * (-Double(text.count) * h * 0.35) }
            if attach == 3 || attach == 6 || attach == 9 { ins = ins + dir * (-Double(text.count) * h * 0.7) }
            if !text.isEmpty { add(.text(insertion: ins, height: h, rotation: rot, value: text), z: raw.d(30)) }
        case "LWPOLYLINE":
            var verts: [PolylineVertex] = []
            var cur: Point2D? = nil
            var bulge = 0.0
            for g in raw.groups {
                switch g.code {
                case 10:
                    if let p = cur { verts.append(PolylineVertex(p, bulge: bulge)) }
                    cur = Point2D(x: Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0, y: 0); bulge = 0
                case 20: cur?.y = Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0
                case 42: bulge = Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0
                default: break
                }
            }
            if let p = cur { verts.append(PolylineVertex(p, bulge: bulge)) }
            if mirroredOCS { verts = verts.map { PolylineVertex(ocs($0.point), bulge: -$0.bulge) } }
            addPolyline(verts, closed: raw.i(70) & 1 != 0, z: raw.d(38))
        case "POLYLINE":
            let flags = raw.i(70)
            if flags & (16 | 64) != 0 { ctx.result.skipped["POLYLINE mesh", default: 0] += 1; break }
            var verts: [PolylineVertex] = []
            var zs: [Double] = []
            for v in raw.children where v.type == "VERTEX" && v.i(70) & 16 == 0 {
                verts.append(PolylineVertex(v.point(10), bulge: v.d(42)))
                zs.append(v.d(30))
            }
            let z = flags & 8 != 0 && !zs.isEmpty ? zs.reduce(0, +) / Double(zs.count) : raw.d(30)
            addPolyline(verts, closed: flags & 1 != 0, z: z)
        case "SOLID", "TRACE":
            let p1 = raw.point(10), p2 = raw.point(11), p3 = raw.point(12), p4 = raw.point(13)
            var pts = [p1, p2, p4, p3]
            if p3.distance(to: p4) < 1e-9 || raw.first(13) == nil { pts = [p1, p2, p3] }
            addPolyline(pts.map { PolylineVertex(ocs($0)) }, closed: true, z: raw.d(30))
        case "3DFACE":
            let a = Point3D(x: raw.d(10), y: raw.d(20), z: raw.d(30)), b = Point3D(x: raw.d(11), y: raw.d(21), z: raw.d(31)), c = Point3D(x: raw.d(12), y: raw.d(22), z: raw.d(32)), d = Point3D(x: raw.d(13), y: raw.d(23), z: raw.d(33))
            var pts = [a, b, c]
            if raw.first(13) != nil, c.plan.distance(to: d.plan) > 1e-9 { pts.append(d) }
            if depth == 0, t == .identity {
                ctx.faces[raw.layer, default: []].append((a, b, c))
                if pts.count == 4 { ctx.faces[raw.layer, default: []].append((a, c, d)) }
            }
            addPolyline(pts.map { PolylineVertex($0.plan) }, closed: true, z: pts.map(\.z).reduce(0, +) / Double(pts.count))
        case "XLINE":
            add(.xline(point: raw.point(10), direction: Vector2D(dx: raw.d(11, 1), dy: raw.d(21)).normalized), z: raw.d(30))
        case "RAY":
            add(.ray(start: raw.point(10), direction: Vector2D(dx: raw.d(11, 1), dy: raw.d(21)).normalized), z: raw.d(30))
        case "SPLINE":
            let fit = zip(raw.all(11), raw.all(21)).map { Point2D(x: Double($0) ?? 0, y: Double($1) ?? 0) }
            let ctrl = zip(raw.all(10), raw.all(20)).map { Point2D(x: Double($0) ?? 0, y: Double($1) ?? 0) }
            let pts = fit.count >= 2 ? fit : splineApprox(ctrl, degree: raw.i(71, 3))
            addPolyline(pts.map { PolylineVertex($0) }, closed: raw.i(70) & 1 != 0)
            ctx.result.skipped["SPLINE (approximated)", default: 0] += 1
        case "ELLIPSE":
            let c = raw.point(10)
            let major = Vector2D(dx: raw.d(11), dy: raw.d(21))
            let ratio = raw.d(40, 1)
            let t0 = raw.d(41), t1 = raw.d(42, 2 * .pi)
            let minor = major.leftNormal * ratio
            var span = t1 - t0
            if span <= 1e-9 { span += 2 * .pi }
            let n = 64
            var pts = (0...n).map { k in PolylineVertex(c + major * cos(t0 + span * Double(k) / Double(n)) + minor * sin(t0 + span * Double(k) / Double(n))) }
            let closed = abs(span - 2 * .pi) < 1e-6
            if closed { pts.removeLast() }
            addPolyline(pts, closed: closed, z: raw.d(30))
            ctx.result.skipped["ELLIPSE (approximated)", default: 0] += 1
        case "HATCH":
            for (verts, closed) in hatchBoundaries(raw) { addPolyline(verts, closed: closed, z: raw.d(30)) }
        case "INSERT":
            guard let name = raw.first(2), let block = ctx.blocks[name] else { ctx.result.insertCount += 1; ctx.result.skipped["INSERT (missing block)", default: 0] += 1; break }
            guard depth < 12 else { ctx.result.skipped["INSERT (nested too deep)", default: 0] += 1; break }
            let sx = raw.d(41, 1), sy = raw.d(42, 1)
            let rot = raw.d(50) * .pi / 180
            let ins = ocs(raw.point(10))
            let cols = max(raw.i(70, 1), 1), rows = max(raw.i(71, 1), 1)
            let colSpacing = raw.d(44), rowSpacing = raw.d(45)
            if let blockID = ctx.blockIDs[name] {
                // Kept as block references, one per array cell.
                let values = raw.children.filter { $0.type == "ATTRIB" }.compactMap { a -> AttributeValue? in
                    guard let tag = a.first(2), !tag.isEmpty else { return nil }
                    return AttributeValue(tag: tag, value: a.first(1) ?? "")
                }
                for row in 0..<rows {
                    for col in 0..<cols {
                        let offset = Vector2D(dx: Double(col) * colSpacing, dy: Double(row) * rowSpacing)
                        var placement = BlockPlacement(position: ins + offset, scale: Vector2D(dx: sx, dy: sy), rotation: rot)
                        if mirroredOCS { placement = placement.applying(Transform2D(a: -1, b: 0, c: 0, d: 1)) }
                        placement = placement.applying(t)
                        ctx.layersSeen.insert(raw.layer)
                        ctx.sink.append(DrawingEntity(layer: raw.layer, color: raw.color, linetype: raw.linetype, elevation: zOffset + raw.d(30), geometry: .insert(block: blockID, placement: placement, attributes: values)))
                        ctx.result.insertCount += 1
                    }
                }
                break
            }
            ctx.result.insertCount += 1
            for row in 0..<rows {
                for col in 0..<cols {
                    let offset = Vector2D(dx: Double(col) * colSpacing, dy: Double(row) * rowSpacing)
                    // Block space → world: subtract base, scale, rotate, translate.
                    var local = Transform2D.translation(Vector2D(dx: -block.base.x, dy: -block.base.y))
                        .concatenated(Transform2D(a: sx, b: 0, c: 0, d: sy))
                        .concatenated(.rotation(angle: rot, about: .zero))
                        .concatenated(.translation(Vector2D(dx: ins.x + offset.dx, dy: ins.y + offset.dy)))
                    if mirroredOCS { local = local.concatenated(Transform2D(a: -1, b: 0, c: 0, d: 1)) }
                    let combined = local.concatenated(t)
                    for child in block.entities where !child.isPaperSpace {
                        convert(child, transform: combined, zOffset: zOffset + raw.d(30), scale: (scale.0 * sx, scale.1 * sy), depth: depth + 1, ctx)
                    }
                }
            }
            // Attributes travel with the insert in world coordinates.
            for a in raw.children where a.type == "ATTRIB" { convert(a, transform: t, zOffset: zOffset, scale: scale, depth: depth, ctx) }
        case "DIMENSION":
            // The dimension's rendered geometry lives in its anonymous block.
            if let name = raw.first(2), let block = ctx.blocks[name], depth < 12 {
                for child in block.entities { convert(child, transform: t, zOffset: zOffset, scale: scale, depth: depth + 1, ctx) }
            } else {
                ctx.result.skipped["DIMENSION (no block)", default: 0] += 1
            }
        case "VERTEX", "SEQEND", "ENDBLK":
            break
        default:
            ctx.result.skipped[raw.type, default: 0] += 1
        }
    }

    /// ATTDEF → attribute definition (tag 2, prompt 3, default 1, flags 70: 1 invisible, 2 constant).
    static func attributeDefinition(_ raw: Raw) -> AttributeDefinition {
        var ins = raw.point(10)
        if raw.i(72) != 0 || raw.i(74) != 0, raw.first(11) != nil { ins = raw.point(11) }
        let flags = raw.i(70)
        return AttributeDefinition(tag: raw.first(2) ?? "TAG", prompt: raw.first(3) ?? "", defaultValue: raw.first(1) ?? "", insertion: ins, height: raw.d(40, 1), rotation: raw.d(50) * .pi / 180, isInvisible: flags & 1 != 0, isConstant: flags & 2 != 0)
    }

    /// Replaces a circle or arc by a polyline so a non-uniform block scale can distort it.
    static func tessellated(_ e: DrawingEntity) -> DrawingEntity {
        var out = e
        let pts = e.polylinePoints(chordTolerance: 0.02)
        guard pts.count >= 2 else { return e }
        var v = pts.map { PolylineVertex($0) }
        if e.isClosed, v.count > 1, v.first!.point.distance(to: v.last!.point) < 1e-9 { v.removeLast() }
        out.geometry = .polyline(vertices: v, closed: e.isClosed)
        return out
    }

    /// Uniform B-spline evaluation through the control polygon (good enough for display).
    static func splineApprox(_ ctrl: [Point2D], degree: Int) -> [Point2D] {
        guard ctrl.count >= 2 else { return ctrl }
        if ctrl.count <= degree { return ctrl }
        // Chaikin-style subdivision twice approximates a quadratic/cubic B-spline.
        var pts = ctrl
        for _ in 0..<3 {
            var next: [Point2D] = [pts[0]]
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                next.append(a.interpolated(to: b, t: 0.25)); next.append(a.interpolated(to: b, t: 0.75))
            }
            next.append(pts[pts.count - 1])
            pts = next
        }
        return pts
    }

    /// Boundary paths of a HATCH as polylines (polyline paths, or line/arc/
    /// ellipse/spline edges converted to vertices).
    static func hatchBoundaries(_ raw: Raw) -> [([PolylineVertex], Bool)] {
        var out: [([PolylineVertex], Bool)] = []
        let g = raw.groups
        var i = 0
        func val(_ k: Int) -> Double { Double(g[k].value.trimmingCharacters(in: .whitespaces)) ?? 0 }
        // Skip to the boundary path count (91).
        while i < g.count, g[i].code != 91 { i += 1 }
        guard i < g.count else { return out }
        let pathCount = Int(val(i)); i += 1
        for _ in 0..<pathCount {
            while i < g.count, g[i].code != 92 { i += 1 }
            guard i < g.count else { break }
            let flags = Int(val(i)); i += 1
            var verts: [PolylineVertex] = []
            var closed = true
            if flags & 2 != 0 {
                // Polyline path: 72 has-bulge, 73 closed, 93 count, then vertices.
                var count = 0
                var cur: Point2D? = nil
                var bulge = 0.0
                var seen = 0
                while i < g.count, g[i].code != 92, g[i].code != 97 {
                    switch g[i].code {
                    case 73: closed = val(i) != 0
                    case 93: count = Int(val(i))
                    case 10:
                        if let p = cur { verts.append(PolylineVertex(p, bulge: bulge)); seen += 1 }
                        cur = Point2D(x: val(i), y: 0); bulge = 0
                    case 20: cur?.y = val(i)
                    case 42: bulge = val(i)
                    default: break
                    }
                    if count > 0, seen >= count { break }
                    i += 1
                }
                if let p = cur { verts.append(PolylineVertex(p, bulge: bulge)) }
            } else {
                // Edge list: 93 edge count, each edge starts with 72 type.
                var edges = 0
                while i < g.count, g[i].code != 93 { i += 1 }
                if i < g.count { edges = Int(val(i)); i += 1 }
                var segs: [CurveSegment] = []
                for _ in 0..<edges {
                    while i < g.count, g[i].code != 72 { i += 1 }
                    guard i < g.count else { break }
                    let type = Int(val(i)); i += 1
                    var e: [Int: Double] = [:]
                    var xs: [Double] = [], ys: [Double] = [], fitX: [Double] = [], fitY: [Double] = []
                    // Read this edge's groups until the next 72/92/97.
                    while i < g.count, g[i].code != 72, g[i].code != 92, g[i].code != 97 {
                        let c = g[i].code
                        switch c {
                        case 10 where type == 4: xs.append(val(i))
                        case 20 where type == 4: ys.append(val(i))
                        case 11 where type == 4: fitX.append(val(i))
                        case 21 where type == 4: fitY.append(val(i))
                        default: e[c] = val(i)
                        }
                        i += 1
                    }
                    switch type {
                    case 1:
                        segs.append(.line(Point2D(x: e[10] ?? 0, y: e[20] ?? 0), Point2D(x: e[11] ?? 0, y: e[21] ?? 0)))
                    case 2:
                        let c = Point2D(x: e[10] ?? 0, y: e[20] ?? 0), r = e[40] ?? 0
                        var a0 = (e[50] ?? 0) * .pi / 180, a1 = (e[51] ?? 360) * .pi / 180
                        let ccw = (e[73] ?? 1) != 0
                        if !ccw { a0 = .pi - a0; a1 = .pi - a1; swap(&a0, &a1) }
                        segs.append(.arc(ArcGeometry(center: c, radius: r, startAngle: a0, endAngle: a1), reversed: !ccw))
                    case 3:
                        let c = Point2D(x: e[10] ?? 0, y: e[20] ?? 0)
                        let major = Vector2D(dx: e[11] ?? 1, dy: e[21] ?? 0), ratio = e[40] ?? 1
                        let t0 = (e[50] ?? 0) * .pi / 180, t1 = (e[51] ?? 360) * .pi / 180
                        let minor = major.leftNormal * ratio
                        let n = 24
                        var pts: [Point2D] = []
                        for k in 0...n { let tt = t0 + (t1 - t0) * Double(k) / Double(n); pts.append(c + major * cos(tt) + minor * sin(tt)) }
                        for k in 0..<n { segs.append(.line(pts[k], pts[k + 1])) }
                    default:
                        let pts = fitX.count >= 2 ? zip(fitX, fitY).map { Point2D(x: $0, y: $1) } : splineApprox(zip(xs, ys).map { Point2D(x: $0, y: $1) }, degree: 3)
                        for k in 0..<max(pts.count - 1, 0) { segs.append(.line(pts[k], pts[k + 1])) }
                    }
                }
                // Edges are not always head-to-tail ordered; connect what we can.
                if !segs.isEmpty {
                    let (v, c) = CurveSegment.polylineVertices(segs)
                    verts = v; closed = c || segs.count > 1
                }
            }
            if verts.count >= 2 { out.append((verts, closed)) }
        }
        return out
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
                if "fFHhQWATCLOolKkpXSN".contains(c) {
                    if let semi = s[next...].firstIndex(of: ";") { i = s.index(after: semi) } else { i = s.endIndex }
                    continue
                }
                if c == "~" { out.append(" "); i = s.index(after: next); continue }
                out.append(c); i = s.index(after: next); continue
            }
            if ch == "{" || ch == "}" { i = s.index(after: i); continue }
            out.append(ch); i = s.index(after: i)
        }
        return out.replacingOccurrences(of: "%%d", with: "°").replacingOccurrences(of: "%%p", with: "±").replacingOccurrences(of: "%%c", with: "Ø").replacingOccurrences(of: "%%D", with: "°").replacingOccurrences(of: "%%P", with: "±").replacingOccurrences(of: "%%C", with: "Ø").trimmingCharacters(in: .whitespaces)
    }
}
