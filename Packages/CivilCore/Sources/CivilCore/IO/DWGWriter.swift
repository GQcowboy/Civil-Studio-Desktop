import Foundation

// Writing DWG: the AutoCAD 2000 format (AC1015), which every AutoCAD since
// opens. Everything here mirrors what the reader takes apart, and is checked
// against real AutoCAD 2000 drawings: the checksum, the section layout, and
// each kind of object decoded and written back bit for bit.

/// The 16-bit checksum DWG puts after its header, its sections and every object.
enum DWGChecksum {
    static let table: [UInt16] = (0..<256).map { i -> UInt16 in
        var c = UInt16(i)
        for _ in 0..<8 { c = c & 1 != 0 ? (c >> 1) ^ 0xA001 : c >> 1 }
        return c
    }

    static func crc(_ bytes: ArraySlice<UInt8>, seed: UInt16) -> UInt16 {
        var c = seed
        for b in bytes { c = (c >> 8) ^ table[Int((c ^ UInt16(b)) & 0xFF)] }
        return c
    }
}

/// Packs bits most significant first: the writing side of `DWGBits`.
struct DWGBitWriter {
    private(set) var bytes: [UInt8] = []
    /// Bits written.
    private(set) var count = 0

    mutating func bit(_ b: Int) {
        if count & 7 == 0 { bytes.append(0) }
        if b != 0 { bytes[count >> 3] |= UInt8(0x80 >> (count & 7)) }
        count += 1
    }
    mutating func bits(_ v: Int, _ n: Int) { for k in stride(from: n - 1, through: 0, by: -1) { bit((v >> k) & 1) } }
    mutating func rc(_ v: UInt8) {
        let shift = count & 7
        if shift == 0 { bytes.append(v) } else { bytes[bytes.count - 1] |= v >> UInt8(shift); bytes.append(v << UInt8(8 - shift)) }
        count += 8
    }
    /// Adds another run of bits after this one.
    mutating func append(_ other: DWGBitWriter) {
        let whole = other.count >> 3
        for k in 0..<whole { rc(other.bytes[k]) }
        let rest = other.count & 7
        if rest != 0 { bits(Int(other.bytes[whole]) >> (8 - rest), rest) }
    }
    /// Zero bits up to the next whole byte.
    mutating func alignToByte() { while count & 7 != 0 { bit(0) } }
    mutating func rs(_ v: Int) { rc(UInt8(truncatingIfNeeded: v)); rc(UInt8(truncatingIfNeeded: v >> 8)) }
    mutating func rl(_ v: Int) { rs(v & 0xFFFF); rs((v >> 16) & 0xFFFF) }
    mutating func rd(_ v: Double) { let raw = v.bitPattern; for k in 0..<8 { rc(UInt8(truncatingIfNeeded: raw >> UInt64(8 * k))) } }

    mutating func bs(_ v: Int) {
        let u = v & 0xFFFF
        if u == 0 { bits(2, 2) } else if u == 256 { bits(3, 2) } else if u < 256 { bits(1, 2); rc(UInt8(u)) } else { bits(0, 2); rs(u) }
    }
    mutating func bl(_ v: Int) {
        let u = v & 0xFFFF_FFFF
        if u == 0 { bits(2, 2) } else if u < 256 { bits(1, 2); rc(UInt8(u)) } else { bits(0, 2); rl(u) }
    }
    mutating func bd(_ v: Double) {
        if v == 0, v.sign == .plus { bits(2, 2) } else if v == 1 { bits(1, 2) } else { bits(0, 2); rd(v) }
    }
    mutating func bd3(_ p: (Double, Double, Double)) { bd(p.0); bd(p.1); bd(p.2) }
    mutating func rd2(_ p: (Double, Double)) { rd(p.0); rd(p.1) }
    /// DD: the default when it matches, else the whole double.
    mutating func dd(_ v: Double, default d: Double) {
        let a = v.bitPattern, b = d.bitPattern
        if a == b { bits(0, 2) }
        else if a >> 32 == b >> 32 { bits(1, 2); for k in 0..<4 { rc(UInt8(truncatingIfNeeded: a >> UInt64(8 * k))) } }
        else if a >> 48 == b >> 48 {
            bits(2, 2); rc(UInt8(truncatingIfNeeded: a >> 32)); rc(UInt8(truncatingIfNeeded: a >> 40))
            for k in 0..<4 { rc(UInt8(truncatingIfNeeded: a >> UInt64(8 * k))) }
        } else { bits(3, 2); rd(v) }
    }
    mutating func bt(_ v: Double) { if v == 0 { bit(1) } else { bit(0); bd(v) } }
    mutating func be(_ n: (Double, Double, Double)) { if n.0 == 0, n.1 == 0, n.2 == 1 { bit(1) } else { bit(0); bd3(n) } }

    /// H: a handle reference with the fewest bytes that hold the value.
    mutating func handle(_ code: Int, _ value: UInt64) {
        var n = 0
        var v = value
        while v != 0 { n += 1; v >>= 8 }
        bits(code, 4); bits(n, 4)
        for k in stride(from: n - 1, through: 0, by: -1) { rc(UInt8(truncatingIfNeeded: value >> UInt64(8 * k))) }
    }

    /// TV: text in the Windows Latin code page behind its length.
    mutating func tv(_ s: String) {
        let raw = [UInt8](s.data(using: .windowsCP1252, allowLossyConversion: true) ?? Data())
        bs(raw.count)
        for b in raw { rc(b) }
    }

    /// MS: a size in 15-bit groups.
    static func modularShort(_ v: Int) -> [UInt8] {
        var out: [UInt8] = []
        var rest = v
        repeat {
            var w = rest & 0x7FFF
            rest >>= 15
            if rest != 0 { w |= 0x8000 }
            out.append(UInt8(w & 0xFF)); out.append(UInt8(w >> 8))
        } while rest != 0
        return out
    }

    /// MC: a signed step in 7-bit groups, the sign in the last byte.
    static func modularChar(_ v: Int, signed: Bool) -> [UInt8] {
        var out: [UInt8] = []
        var rest = abs(v)
        if signed {
            while rest >= 0x40 { out.append(UInt8(rest & 0x7F) | 0x80); rest >>= 7 }
            out.append(UInt8(rest) | (v < 0 ? 0x40 : 0))
        } else {
            repeat {
                var b = UInt8(rest & 0x7F)
                rest >>= 7
                if rest != 0 { b |= 0x80 }
                out.append(b)
            } while rest != 0
        }
        return out
    }
}


// MARK: - The drawing as a DWG holds it

/// Writes a drawing as an AutoCAD 2000 DWG: layers, linetypes, block definitions and model space entities,
/// with the same choice of civil objects the DXF export offers.
public enum DWGWriter {
    public typealias Options = DXFWriter.Options

    public static func write(project p: Project, options: Options = Options(), date: Date = Date()) -> Data {
        export(project: p, options: options, date: date).data
    }

    /// The file, and how much went into it.
    public static func export(project p: Project, options: Options = Options(), date: Date = Date()) -> (data: Data, layers: Int, blocks: Int, entities: Int) {
        let d = drawing(project: p, options: options)
        return (Data(encode(d, date: date)), max(1, d.layers.count), d.blocks.count, d.model.count)
    }

    struct P3 { var x, y, z: Double }

    struct Attribute {
        var tag, value, prompt: String
        var at: Point2D
        var height, rotation: Double
        var flags: Int
    }

    enum Shape {
        case line(P3, P3)
        case circle(P3, Double)
        case arc(P3, Double, Double, Double)
        case point(P3)
        case text(P3, height: Double, rotation: Double, value: String)
        case attributeDefinition(Attribute, z: Double)
        case ray(P3, Vector2D, infinite: Bool)
        case polyline([PolylineVertex], closed: Bool, z: Double)
        case polyline3D([P3], closed: Bool)
        case insert(block: String, at: P3, scale: Vector2D, rotation: Double, attributes: [Attribute], z: Double)
        case face(P3, P3, P3, P3)
    }

    struct Item {
        var layer: String
        var color: Int?
        var linetype: String?
        var shape: Shape
    }

    struct Block {
        var name, description: String
        var base: Point2D
        var hasAttributes: Bool
        var items: [Item]
    }

    struct Drawing {
        var layers: [Layer]
        var blocks: [Block]
        var model: [Item]
        var unit: LinearUnit
        var currentLayer: String
        var extents: Bounds2D?
    }

    /// The linetypes every drawing gets beside Continuous: dash lengths, gaps negative.
    static let linetypes: [(name: String, description: String, pattern: [Double])] = [
        ("DASHED", "Dashed __ __ __ __ __ __ __ __ __ __ __ __ __ _", [12, -6]),
        ("HIDDEN", "Hidden __ __ __ __ __ __ __ __ __ __ __ __ __ __", [6, -3]),
        ("CENTER", "Center ____ _ ____ _ ____ _ ____ _ ____ _ ____", [30, -6, 6, -6]),
        ("PHANTOM", "Phantom ______  __  __  ______  __  __  ______", [30, -6, 6, -6, 6, -6]),
        ("DOT", "Dot . . . . . . . . . . . . . . . . . . . . . .", [0, -6]),
    ]

    /// A layer or block name with the characters AutoCAD refuses replaced by underscores.
    public static func name(_ s: String) -> String {
        let cleaned = String(s.map { "<>/\\\":;?*|=`,".contains($0) && !(s.hasPrefix("*") && $0 == "*") ? "_" : $0 }).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "_" : cleaned
    }

    /// What the project puts in a drawing: what the DXF export writes, at full precision.
    static func drawing(project p: Project, options: Options) -> Drawing {
        var model: [Item] = []
        func p3(_ q: Point2D, _ z: Double) -> P3 { P3(x: q.x, y: q.y, z: z) }
        func attribute(_ a: AttributeDefinition, value: String? = nil) -> Attribute {
            Attribute(tag: a.tag, value: value ?? a.defaultValue, prompt: a.prompt, at: a.insertion, height: a.height, rotation: a.rotation, flags: (a.isInvisible ? 1 : 0) | (a.isConstant ? 2 : 0))
        }
        func items(_ e: DrawingEntity) -> [Item] {
            func item(_ s: Shape) -> [Item] { [Item(layer: e.layer, color: e.color, linetype: e.linetype, shape: s)] }
            let z = e.elevation
            switch e.geometry {
            case .line(let a, let b): return item(.line(p3(a, z), p3(b, z)))
            case .polyline(let v, let closed): return v.count >= 2 ? item(.polyline(v, closed: closed, z: z)) : []
            case .circle(let c, let r): return item(.circle(p3(c, z), r))
            case .arc(let c, let r, let a0, let a1): return item(.arc(p3(c, z), r, a0, a1))
            case .point(let q): return item(.point(p3(q, z)))
            case .text(let q, let h, let rotation, let value): return item(.text(p3(q, z), height: h, rotation: rotation, value: value))
            case .xline(let q, let d): return item(.ray(p3(q, z), d, infinite: true))
            case .ray(let q, let d): return item(.ray(p3(q, z), d, infinite: false))
            case .attributeDefinition(let a): return item(.attributeDefinition(attribute(a), z: z))
            case .insert(let blockID, let placement, let values):
                guard let definition = p.block(id: blockID) else { return [] }
                let t = placement.transform(basePoint: definition.basePoint)
                var attributes: [Attribute] = []
                for a in definition.attributes {
                    let value = a.isConstant ? a.defaultValue : (values.first { $0.tag == a.tag }?.value ?? a.defaultValue)
                    let placed = t.apply(DrawingEntity(geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: value)))
                    guard case .text(let q, let h, let rotation, _) = placed.geometry else { continue }
                    var one = attribute(a, value: value)
                    one.at = q; one.height = h; one.rotation = rotation
                    attributes.append(one)
                }
                // A value with no definition in the block has no place of its own: kept as an invisible attribute at the insert.
                for value in values where !definition.attributes.contains(where: { $0.tag == value.tag }) {
                    attributes.append(Attribute(tag: value.tag, value: value.value, prompt: "", at: placement.position, height: 1, rotation: 0, flags: 1))
                }
                return item(.insert(block: definition.name, at: p3(placement.position, z), scale: placement.scale, rotation: placement.rotation, attributes: attributes, z: z))
            }
        }

        var blocks: [Block] = []
        for b in p.blocks {
            var inside = b.entities.flatMap(items)
            for a in b.attributes { inside.append(Item(layer: "0", color: nil, linetype: nil, shape: .attributeDefinition(attribute(a), z: 0))) }
            blocks.append(Block(name: b.name, description: b.description, base: b.basePoint, hasAttributes: !b.attributes.isEmpty, items: inside))
        }
        for e in p.entities { model += items(e) }
        func add(_ layer: String, _ s: Shape) { model.append(Item(layer: layer, color: nil, linetype: nil, shape: s)) }
        if options.includeCogoPoints {
            for pt in p.points {
                add("COGO Points", .point(P3(x: pt.location.x, y: pt.location.y, z: pt.location.z)))
                let label = "\(pt.number) \(pt.rawDescription)".trimmingCharacters(in: .whitespaces)
                add("COGO Points", .text(P3(x: pt.location.x + 0.5, y: pt.location.y + 0.5, z: pt.location.z), height: 1.5, rotation: 0, value: label))
            }
        }
        if options.includeParcels {
            for site in p.sites { for parcel in site.parcels where parcel.vertices.count >= 3 {
                add("Parcels", .polyline(parcel.vertices.map { PolylineVertex($0) }, closed: true, z: 0))
            } }
        }
        if options.includeFeatureLines {
            for site in p.sites { for line in site.featureLines where line.points.count >= 2 {
                add("Feature Lines", .polyline3D(line.points.map { P3(x: $0.x, y: $0.y, z: $0.z) }, closed: line.closed))
            } }
        }
        if options.includeAlignments {
            for a in p.alignments {
                let g = AlignmentGeometry(alignment: a)
                var v: [PolylineVertex] = []
                for e in g.entities {
                    switch e {
                    case .line(let s, _): v.append(PolylineVertex(s))
                    case .arc(let s, _, _, _, let clockwise, _):
                        let bulge = tan(abs(e.sweepAngle) / 4)
                        v.append(PolylineVertex(s, bulge: clockwise ? -bulge : bulge))
                    }
                }
                if let last = g.entities.last { v.append(PolylineVertex(last.end)) }
                if v.count >= 2 { add("Alignments", .polyline(v, closed: false, z: 0)) }
            }
        }
        if options.includeSurfaces {
            for s in p.surfaces {
                for t in s.triangles {
                    let a = s.vertices[t.a], b = s.vertices[t.b], c = s.vertices[t.c]
                    let third = P3(x: c.x, y: c.y, z: c.z)
                    add("Surface-\(s.name)", .face(P3(x: a.x, y: a.y, z: a.z), P3(x: b.x, y: b.y, z: b.z), third, third))
                }
            }
        }

        // Layers the civil objects sit on, in the colours the DXF export gives them.
        var layers = p.layers
        var known = Set(layers.map { $0.name.lowercased() })
        let colors = ["parcels": 2, "alignments": 1, "feature lines": 3]
        for item in model + blocks.flatMap(\.items) where !known.contains(item.layer.lowercased()) {
            known.insert(item.layer.lowercased())
            layers.append(Layer(name: item.layer, color: colors[item.layer.lowercased()] ?? (item.layer.hasPrefix("Surface-") ? 8 : 7)))
        }
        return Drawing(layers: layers, blocks: blocks, model: model, unit: p.linearUnit, currentLayer: p.currentLayer, extents: p.bounds)
    }
}

// MARK: - The file

extension DWGWriter {
    // The objects every drawing has, at the handles AutoCAD gives them in a new drawing.
    enum Fixed {
        static let blockControl: UInt64 = 0x1, layerControl: UInt64 = 0x2, styleControl: UInt64 = 0x3, linetypeControl: UInt64 = 0x5
        static let viewControl: UInt64 = 0x6, ucsControl: UInt64 = 0x7, viewportControl: UInt64 = 0x8, appControl: UInt64 = 0x9
        static let dimensionStyleControl: UInt64 = 0xA, viewportEntityControl: UInt64 = 0xB
        static let rootDictionary: UInt64 = 0xC, groups: UInt64 = 0xD, plotStyles: UInt64 = 0xE, plotStyleNormal: UInt64 = 0xF
        static let layer0: UInt64 = 0x10, textStyle: UInt64 = 0x11, app: UInt64 = 0x12
        static let byBlock: UInt64 = 0x14, byLayer: UInt64 = 0x15, continuous: UInt64 = 0x16
        static let multilineStyles: UInt64 = 0x17, multilineStyle: UInt64 = 0x18, plotSettings: UInt64 = 0x19, layouts: UInt64 = 0x1A
        static let paperSpace: UInt64 = 0x1B, paperBlock: UInt64 = 0x1C, paperEnd: UInt64 = 0x1D, paperLayout: UInt64 = 0x1E
        static let modelSpace: UInt64 = 0x1F, modelBlock: UInt64 = 0x20, modelEnd: UInt64 = 0x21, modelLayout: UInt64 = 0x22
        static let dimensionStyle: UInt64 = 0x27, viewport: UInt64 = 0x29
        static let firstFree: UInt64 = 0x30
        // Custom classes, numbered from 500 in the order the classes section lists them.
        static let dictionaryWithDefault = 500, placeholder = 501, layout = 502
    }

    static let headerStart: [UInt8] = [0xCF, 0x7B, 0x1F, 0x23, 0xFD, 0xDE, 0x38, 0xA9, 0x5F, 0x7C, 0x68, 0xB8, 0x4E, 0x6D, 0x33, 0x5F]
    static let headerEnd: [UInt8] = [0x30, 0x84, 0xE0, 0xDC, 0x02, 0x21, 0xC7, 0x56, 0xA0, 0x83, 0x97, 0x47, 0xB1, 0x92, 0xCC, 0xA0]
    static let classesStart: [UInt8] = [0x8D, 0xA1, 0xC4, 0xB8, 0xC4, 0xA9, 0xF8, 0xC5, 0xC0, 0xDC, 0xF4, 0x5F, 0xE7, 0xCF, 0xB6, 0x8A]
    static let classesEnd: [UInt8] = [0x72, 0x5E, 0x3B, 0x47, 0x3B, 0x56, 0x07, 0x3A, 0x3F, 0x23, 0x0B, 0xA0, 0x18, 0x30, 0x49, 0x75]
    static let previewStart: [UInt8] = [0x1F, 0x25, 0x6D, 0x07, 0xD4, 0x36, 0x28, 0x28, 0x9D, 0x57, 0xCA, 0x3F, 0x9D, 0x44, 0x10, 0x2B]
    static let previewEnd: [UInt8] = [0xE0, 0xDA, 0x92, 0xF8, 0x2B, 0xC9, 0xD7, 0xD7, 0x62, 0xA8, 0x35, 0xC0, 0x62, 0xBB, 0xEF, 0xD4]
    static let fileHeaderEnd: [UInt8] = [0x95, 0xA0, 0x4E, 0x28, 0x99, 0x82, 0x1A, 0xE5, 0x5E, 0x41, 0xE0, 0x5F, 0x9D, 0x3A, 0x4D, 0x00]
    static let secondHeaderStart: [UInt8] = [0xD4, 0x7B, 0x21, 0xCE, 0x28, 0x93, 0x9F, 0xBF, 0x53, 0x24, 0x40, 0x09, 0x12, 0x3C, 0xAA, 0x01]
    static let secondHeaderEnd: [UInt8] = [0x2B, 0x84, 0xDE, 0x31, 0xD7, 0x6C, 0x60, 0x40, 0xAC, 0xDB, 0xBF, 0xF6, 0xED, 0xC3, 0x55, 0xFE]

    /// The auxiliary header: version numbers, then the dates (at 63) and the handle seed (at 79).
    static let auxiliaryHeader: [UInt8] = [
        0xFF, 0x77, 0x01, 0x17, 0x00, 0x06, 0x00, 0x01, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x17, 0x00, 0x06, 0x00, 0x17, 0x00, 0x06, 0x00,
        0x05, 0x00, 0x93, 0x08, 0x05, 0x00, 0x93, 0x08, 0x00, 0x00, 0x01, 0x00] + [UInt8](repeating: 0, count: 46) + [0x01, 0x00] + [UInt8](repeating: 0, count: 12) + [0x01, 0x00, 0x00, 0x00]
        + [UInt8](repeating: 0, count: 16)

    static func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
    static func le16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }

    /// Text as an AutoCAD 2000 drawing stores it: characters outside Windows Latin as \U+XXXX, and no zero
    /// byte at the end (drawings in the 2004 and later formats have one; in this format the length is the text's).
    static func text(_ s: String) -> DWGValue {
        var out = ""
        for u in s.unicodeScalars {
            if u.value == 0 { continue }
            if String(u).data(using: .windowsCP1252) != nil { out.unicodeScalars.append(u) }
            else { for unit in String(u).utf16 { out += String(format: "\\U+%04X", unit) } }
        }
        return .text(out)
    }

    static func hard(_ h: UInt64) -> DWGValue { .handle(5, h) }
    static func soft(_ h: UInt64) -> DWGValue { .handle(4, h) }
    static func owned(_ h: UInt64) -> DWGValue { .handle(3, h) }
    static func entry(_ h: UInt64) -> DWGValue { .handle(2, h) }
    static func rows(_ handles: [DWGValue]) -> DWGValue { .list(handles.map { [$0] }) }

    /// One object as the file holds it: its size, type, data, handle references and checksum.
    static func object(type: Int, handle: UInt64, _ schema: DWGSchema, _ values: [String: DWGValue]) -> [UInt8] {
        var body = DWGBitWriter()
        body.handle(0, handle)
        body.bs(0)                                 // no extended data
        var references: DWGBitWriter? = DWGBitWriter()
        schema.write(values, data: &body, handles: &references)
        var typeBits = DWGBitWriter()
        typeBits.bs(type)
        var all = DWGBitWriter()
        all.bs(type)
        all.rl(typeBits.count + 32 + body.count)   // where the handle references start
        all.append(body)
        if let references { all.append(references) }
        all.alignToByte()
        var out = DWGBitWriter.modularShort(all.bytes.count) + all.bytes
        out += le16(Int(DWGChecksum.crc(out[...], seed: 0xC0C1)))
        return out
    }

    /// A section between sentinels: its size, its data, its checksum.
    static func section(_ start: [UInt8], _ data: [UInt8], _ end: [UInt8]) -> [UInt8] {
        let sized = le32(data.count) + data
        return start + sized + le16(Int(DWGChecksum.crc(sized[...], seed: 0xC0C1))) + end
    }

    static func encode(_ d: Drawing, date: Date) -> [UInt8] {
        var next = Fixed.firstFree
        func allocate() -> UInt64 { defer { next += 1 }; return next }

        // Linetypes and layers by lower-cased name.
        var linetypeHandles: [String: UInt64] = ["continuous": Fixed.continuous, "bylayer": Fixed.byLayer, "byblock": Fixed.byBlock]
        var extraLinetypes: [(handle: UInt64, name: String, description: String, pattern: [Double])] = []
        for l in linetypes { let h = allocate(); linetypeHandles[l.name.lowercased()] = h; extraLinetypes.append((h, l.name, l.description, l.pattern)) }

        var layerHandles: [String: UInt64] = ["0": Fixed.layer0]
        var layers: [(handle: UInt64, layer: Layer)] = [(Fixed.layer0, d.layers.first { $0.name == "0" } ?? Layer(name: "0"))]
        var layerNames: Set<String> = ["0"]
        // Names AutoCAD takes as they are keep them; one that has to change then takes a name that is free.
        let wanted = d.layers.filter { $0.name != "0" }
        for l in wanted where name(l.name) == l.name { layerNames.insert(l.name.lowercased()) }
        for l in wanted where layerHandles[l.name.lowercased()] == nil {
            var named = l
            named.name = name(l.name)
            var k = 2
            while named.name != l.name, layerNames.contains(named.name.lowercased()) { named.name = "\(name(l.name))_\(k)"; k += 1 }
            layerNames.insert(named.name.lowercased())
            let h = allocate()
            layerHandles[l.name.lowercased()] = h
            layers.append((h, named))
        }

        // Blocks: the record, then the BLOCK and ENDBLK entities that bracket its contents.
        struct BlockSlot { var header, begin, end: UInt64; var name: String; var block: Block }
        var blockSlots: [BlockSlot] = []
        var blockHandles: [String: UInt64] = [:]
        var blockNames: Set<String> = ["*model_space", "*paper_space"]
        for b in d.blocks where name(b.name) == b.name { blockNames.insert(b.name.lowercased()) }
        for b in d.blocks where blockHandles[b.name.lowercased()] == nil {
            var unique = name(b.name)
            var k = 2
            while unique != b.name, blockNames.contains(unique.lowercased()) { unique = "\(name(b.name))_\(k)"; k += 1 }
            blockNames.insert(unique.lowercased())
            let slot = BlockSlot(header: allocate(), begin: allocate(), end: allocate(), name: unique, block: b)
            blockHandles[b.name.lowercased()] = slot.header
            blockSlots.append(slot)
        }

        var objects: [(handle: UInt64, bytes: [UInt8])] = []
        func put(_ type: Int, _ handle: UInt64, _ schema: DWGSchema, _ values: [String: DWGValue]) { objects.append((handle, object(type: type, handle: handle, schema, values))) }
        var insertsOf: [UInt64: [UInt64]] = [:]

        // MARK: Entities

        /// A link to the entity before or after: none, the handle next door, or a handle.
        func link(_ target: UInt64?, from own: UInt64) -> DWGValue {
            guard let target else { return soft(0) }
            if target == own + 1 { return .handle(6, 0) }
            if target + 1 == own { return .handle(8, 0) }
            return soft(target)
        }

        /// What every entity starts with. `owner` nil = model space.
        func common(_ item: Item, own: UInt64, owner: UInt64?, previous: UInt64?, next: UInt64?) -> [String: DWGValue] {
            var v: [String: DWGValue] = [:]
            v["mode"] = .int(owner == nil ? 2 : 0)
            if let owner { v["owner"] = soft(owner) }
            let adjacent = previous != nil && next != nil && previous! + 1 == own && next! == own + 1
            v["noLinks"] = .int(adjacent ? 1 : 0)
            v["previous"] = link(previous, from: own)
            v["next"] = link(next, from: own)
            v["color"] = .int(max(0, min(256, item.color ?? 256)))
            v["linetypeScale"] = .real(1)
            v["lineweight"] = .int(29)             // ByLayer
            v["dictionary"] = owned(0)
            v["layer"] = hard(layerHandles[item.layer.lowercased()] ?? Fixed.layer0)
            switch item.linetype?.lowercased() {
            case nil, "bylayer"?: break
            case "byblock"?: v["linetypeFlags"] = .int(1)
            case "continuous"?: v["linetypeFlags"] = .int(2)
            case let name?:
                if let h = linetypeHandles[name] { v["linetypeFlags"] = .int(3); v["linetype"] = hard(h) }
            }
            return v
        }

        func point(_ v: inout [String: DWGValue], _ name: String, _ p: P3) { v[name + ".x"] = .real(p.x); v[name + ".y"] = .real(p.y); v[name + ".z"] = .real(p.z) }

        /// TEXT's values, with the flag byte saying which are left out.
        func textValues(_ v: inout [String: DWGValue], at p: P3, height: Double, rotation: Double, value: String) {
            var flags = 0x02 | 0x04 | 0x10 | 0x20 | 0x40 | 0x80   // no alignment point, oblique, width factor, generation or justification
            if p.z == 0 { flags |= 0x01 } else { v["elevation"] = .real(p.z) }
            if rotation == 0 { flags |= 0x08 } else { v["rotation"] = .real(rotation) }
            v["flags"] = .int(flags)
            v["x"] = .real(p.x); v["y"] = .real(p.y)
            v["height"] = .real(height)
            v["value"] = text(value)
            v["style"] = hard(Fixed.textStyle)
        }

        /// How many handles an entity takes: itself, then what it owns (vertices or attributes, and their end marker).
        func span(_ item: Item) -> UInt64 {
            switch item.shape {
            case .polyline3D(let points, _): return UInt64(points.count) + 2
            case .insert(_, _, _, _, let attributes, _): return attributes.isEmpty ? 1 : UInt64(attributes.count) + 2
            default: return 1
            }
        }

        /// Writes a run of entities owned by a block (or model space when `owner` is nil); returns the first and last handles.
        func write(_ items: [Item], owner: UInt64?) -> (first: UInt64, last: UInt64)? {
            guard !items.isEmpty else { return nil }
            var handles: [UInt64] = []
            for item in items { handles.append(next); next += span(item) }
            for (i, item) in items.enumerated() {
                let own = handles[i]
                var v = common(item, own: own, owner: owner, previous: i > 0 ? handles[i - 1] : nil, next: i + 1 < items.count ? handles[i + 1] : nil)
                /// The entities an entity owns come right after it, chained to each other, then an end marker.
                func children(_ count: Int, _ make: (Int, UInt64, inout [String: DWGValue]) -> (Int, DWGSchema)) {
                    let part = Item(layer: item.layer, color: nil, linetype: nil, shape: item.shape)
                    for k in 0..<count {
                        let h = own + 1 + UInt64(k)
                        var c = common(part, own: h, owner: own, previous: k > 0 ? h - 1 : nil, next: k + 1 < count ? h + 1 : nil)
                        let (type, schema) = make(k, h, &c)
                        put(type, h, schema, c)
                    }
                    let end = own + 1 + UInt64(count)
                    put(6, end, DWGSchema.sequenceEnd, common(part, own: end, owner: own, previous: nil, next: nil))
                }
                switch item.shape {
                case .line(let a, let b):
                    let flat = a.z == 0 && b.z == 0
                    v["flat"] = .int(flat ? 1 : 0)
                    v["x1"] = .real(a.x); v["x2"] = .real(b.x); v["y1"] = .real(a.y); v["y2"] = .real(b.y)
                    if !flat { v["z1"] = .real(a.z); v["z2"] = .real(b.z) }
                    put(0x13, own, DWGSchema.line, v)
                case .circle(let c, let r):
                    point(&v, "center", c); v["radius"] = .real(r)
                    put(0x12, own, DWGSchema.circle, v)
                case .arc(let c, let r, let a0, let a1):
                    point(&v, "center", c); v["radius"] = .real(r); v["start"] = .real(a0); v["end"] = .real(a1)
                    put(0x11, own, DWGSchema.arc, v)
                case .point(let p):
                    point(&v, "p", p)
                    put(0x1B, own, DWGSchema.point, v)
                case .text(let p, let height, let rotation, let value):
                    textValues(&v, at: p, height: height, rotation: rotation, value: value)
                    put(1, own, DWGSchema.text, v)
                case .attributeDefinition(let a, let z):
                    textValues(&v, at: P3(x: a.at.x, y: a.at.y, z: z), height: a.height, rotation: a.rotation, value: a.value)
                    v["tag"] = text(a.tag); v["attributeFlags"] = .int(a.flags); v["prompt"] = text(a.prompt)
                    put(3, own, DWGSchema.attributeDefinition, v)
                case .ray(let p, let direction, let infinite):
                    let length = max(direction.length, 1e-12)
                    point(&v, "p", p); point(&v, "direction", P3(x: direction.dx / length, y: direction.dy / length, z: 0))
                    put(infinite ? 0x29 : 0x28, own, DWGSchema.ray, v)
                case .polyline(let vertices, let closed, let z):
                    let bulged = vertices.contains { $0.bulge != 0 }
                    v["flags"] = .int((closed ? 512 : 0) | (bulged ? 16 : 0) | (z != 0 ? 8 : 0))
                    if z != 0 { v["elevation"] = .real(z) }
                    v["count"] = .int(vertices.count)
                    v["points"] = .list(vertices.map { [.real($0.point.x), .real($0.point.y)] })
                    if bulged { v["bulgeCount"] = .int(vertices.count); v["bulges"] = .list(vertices.map { [.real($0.bulge)] }) }
                    put(0x4D, own, DWGSchema.lightPolyline, v)
                case .polyline3D(let points, let closed):
                    v["closedFlags"] = .int(closed ? 1 : 0)
                    v["firstVertex"] = soft(own + 1); v["lastVertex"] = soft(own + UInt64(points.count)); v["seqend"] = owned(own + UInt64(points.count) + 1)
                    put(0x10, own, DWGSchema.polyline3D, v)
                    children(points.count) { k, _, c in
                        c["flags"] = .int(32)
                        point(&c, "p", points[k])
                        return (0x0B, DWGSchema.vertex3D)
                    }
                case .insert(let blockName, let p, let scale, let rotation, let attributes, let z):
                    guard let block = blockHandles[blockName.lowercased()] else { continue }
                    insertsOf[block, default: []].append(own)
                    point(&v, "p", p)
                    if scale.dx == 1, scale.dy == 1 { v["scaleFlags"] = .int(3) }
                    else if scale.dx == 1 { v["scaleFlags"] = .int(1); v["sy"] = .real(scale.dy); v["sz"] = .real(1) }
                    else { v["scaleFlags"] = .int(0); v["sx"] = .real(scale.dx); v["sy"] = .real(scale.dy); v["sz"] = .real(1) }
                    v["rotation"] = .real(rotation)
                    point(&v, "extrusion", P3(x: 0, y: 0, z: 1))
                    v["block"] = hard(block)
                    if !attributes.isEmpty {
                        v["hasAttributes"] = .int(1)
                        v["firstAttribute"] = soft(own + 1); v["lastAttribute"] = soft(own + UInt64(attributes.count)); v["seqend"] = owned(own + UInt64(attributes.count) + 1)
                    }
                    put(7, own, DWGSchema.insert, v)
                    if !attributes.isEmpty {
                        children(attributes.count) { k, _, c in
                            let a = attributes[k]
                            textValues(&c, at: P3(x: a.at.x, y: a.at.y, z: z), height: a.height, rotation: a.rotation, value: a.value)
                            c["tag"] = text(a.tag); c["attributeFlags"] = .int(a.flags)
                            return (2, DWGSchema.attribute)
                        }
                    }
                case .face(let a, let b, let c, let e):
                    v["noFlags"] = .int(1)
                    v["flat"] = .int(a.z == 0 ? 1 : 0)
                    v["x1"] = .real(a.x); v["y1"] = .real(a.y)
                    if a.z != 0 { v["z1"] = .real(a.z) }
                    for (k, q) in [b, c, e].enumerated() { v["x\(k + 2)"] = .real(q.x); v["y\(k + 2)"] = .real(q.y); v["z\(k + 2)"] = .real(q.z) }
                    put(0x1C, own, DWGSchema.face, v)
                }
            }
            return (handles[0], handles[handles.count - 1])
        }

        // An insert whose block is missing is left out, so it must not be counted among the entities either.
        func kept(_ items: [Item]) -> [Item] {
            items.filter { if case .insert(let b, _, _, _, _, _) = $0.shape { return blockHandles[b.lowercased()] != nil } else { return true } }
        }

        var blockRanges: [UInt64: (first: UInt64, last: UInt64)] = [:]
        for slot in blockSlots { if let r = write(kept(slot.block.items), owner: slot.header) { blockRanges[slot.header] = r } }
        let modelRange = write(kept(d.model), owner: nil)

        // MARK: Tables and dictionaries

        func control(_ entries: [UInt64], _ more: [String: DWGValue] = [:]) -> [String: DWGValue] {
            var v: [String: DWGValue] = ["count": .int(entries.count), "null": soft(0), "dictionary": owned(0), "entries": rows(entries.map(entry))]
            for (k, x) in more { v[k] = x }
            return v
        }
        func record(_ name: String, owner: UInt64) -> [String: DWGValue] {
            ["name": text(name), "flag64": .int(1), "owner": soft(owner), "dictionary": owned(0), "xref": hard(0)]
        }
        func dictionary(_ entries: [(String, UInt64)], owner: UInt64?) -> [String: DWGValue] {
            var v: [String: DWGValue] = ["count": .int(entries.count), "cloning": .int(1), "names": .list(entries.map { [text($0.0)] }), "items": rows(entries.map { entry($0.1) }), "dictionary": owned(0)]
            if let owner { v["reactors"] = .int(1); v["owner"] = soft(owner); v["reactorHandles"] = rows([soft(owner)]) } else { v["owner"] = soft(0) }
            return v
        }
        func blockEntity(_ name: String?, mode: Int, owner: UInt64?) -> [String: DWGValue] {
            var v: [String: DWGValue] = ["mode": .int(mode), "color": .int(256), "linetypeScale": .real(1), "lineweight": .int(29), "dictionary": owned(0),
                                         "previous": soft(0), "next": soft(0), "layer": hard(Fixed.layer0)]
            if let name { v["name"] = text(name) }
            if let owner { v["owner"] = soft(owner) }
            return v
        }
        func blockRecord(_ name: String, begin: UInt64, end: UInt64, range: (first: UInt64, last: UInt64)?, layout: UInt64, inserts: [UInt64] = []) -> [String: DWGValue] {
            var v = record(name, owner: Fixed.blockControl)
            v["null"] = hard(0); v["blockEntity"] = owned(begin); v["endBlock"] = owned(end)
            v["firstEntity"] = soft(range?.first ?? 0); v["lastEntity"] = soft(range?.last ?? 0)
            v["layout"] = hard(layout)
            v["inserts"] = .int(inserts.count); v["insertHandles"] = rows(inserts.map(soft))
            return v
        }

        let extents = d.extents
        put(0x30, Fixed.blockControl, DWGSchema.byType[0x30]!, control(blockSlots.map(\.header), ["modelSpace": owned(Fixed.modelSpace), "paperSpace": owned(Fixed.paperSpace)]))
        put(0x32, Fixed.layerControl, DWGSchema.byType[0x32]!, control(layers.map(\.handle)))
        put(0x34, Fixed.styleControl, DWGSchema.byType[0x34]!, control([Fixed.textStyle]))
        put(0x38, Fixed.linetypeControl, DWGSchema.byType[0x38]!, control([Fixed.continuous] + extraLinetypes.map(\.handle), ["byBlock": owned(Fixed.byBlock), "byLayer": owned(Fixed.byLayer)]))
        put(0x3C, Fixed.viewControl, DWGSchema.byType[0x3C]!, control([]))
        put(0x3E, Fixed.ucsControl, DWGSchema.byType[0x3E]!, control([]))
        put(0x40, Fixed.viewportControl, DWGSchema.byType[0x40]!, control([Fixed.viewport]))
        put(0x42, Fixed.appControl, DWGSchema.byType[0x42]!, control([Fixed.app]))
        put(0x44, Fixed.dimensionStyleControl, DWGSchema.byType[0x44]!, control([Fixed.dimensionStyle]))
        put(0x46, Fixed.viewportEntityControl, DWGSchema.byType[0x46]!, control([]))

        put(0x2A, Fixed.rootDictionary, DWGSchema.dictionary, dictionary([("ACAD_GROUP", Fixed.groups), ("ACAD_PLOTSTYLENAME", Fixed.plotStyles), ("ACAD_MLINESTYLE", Fixed.multilineStyles),
                                                                          ("ACAD_PLOTSETTINGS", Fixed.plotSettings), ("ACAD_LAYOUT", Fixed.layouts)], owner: nil))
        put(0x2A, Fixed.groups, DWGSchema.dictionary, dictionary([], owner: Fixed.rootDictionary))
        var plotStyles = dictionary([("Normal", Fixed.plotStyleNormal)], owner: Fixed.rootDictionary)
        plotStyles["default"] = hard(Fixed.plotStyleNormal)
        put(Fixed.dictionaryWithDefault, Fixed.plotStyles, DWGSchema.dictionaryWithDefault, plotStyles)
        put(Fixed.placeholder, Fixed.plotStyleNormal, DWGSchema.placeholder,
            ["reactors": .int(1), "owner": soft(Fixed.plotStyles), "reactorHandles": rows([soft(Fixed.plotStyles)]), "dictionary": owned(0)])

        for (handle, l) in layers {
            var v = record(l.name, owner: Fixed.layerControl)
            // 0x10 = plots, 0x3E0 = the default lineweight.
            v["flags"] = .int(0x3F0 | (l.isFrozen ? 1 : 0) | (l.isOn ? 0 : 2) | (l.isLocked ? 8 : 0))
            v["color"] = .int(max(1, min(255, l.color)))
            v["plotStyle"] = hard(Fixed.plotStyleNormal)
            v["linetype"] = hard(linetypeHandles[l.linetype.lowercased()] ?? Fixed.continuous)
            put(0x33, handle, DWGSchema.layer, v)
        }

        var style = record("Standard", owner: Fixed.styleControl)
        style["widthFactor"] = .real(1); style["lastHeight"] = .real(0.2); style["font"] = text("txt")
        put(0x35, Fixed.textStyle, DWGSchema.style, style)
        put(0x43, Fixed.app, DWGSchema.appID, record("ACAD", owner: Fixed.appControl))

        func linetype(_ name: String, _ description: String, _ pattern: [Double]) -> [String: DWGValue] {
            var v = record(name, owner: Fixed.linetypeControl)
            v["description"] = text(description); v["alignment"] = .int(65)
            v["patternLength"] = .real(pattern.reduce(0) { $0 + abs($1) })
            v["dashCount"] = .int(pattern.count)
            v["dashes"] = .list(pattern.map { [.real($0), .int(0), .real(0), .real(0), .real(0), .real(0), .int(0)] })
            v["shapeFiles"] = rows(pattern.map { _ in hard(0) })
            return v
        }
        put(0x39, Fixed.byBlock, DWGSchema.linetype, linetype("ByBlock", "", []))
        put(0x39, Fixed.byLayer, DWGSchema.linetype, linetype("ByLayer", "", []))
        put(0x39, Fixed.continuous, DWGSchema.linetype, linetype("Continuous", "Solid line", []))
        for l in extraLinetypes { put(0x39, l.handle, DWGSchema.linetype, linetype(l.name, l.description, l.pattern)) }

        put(0x2A, Fixed.multilineStyles, DWGSchema.dictionary, dictionary([("Standard", Fixed.multilineStyle)], owner: Fixed.rootDictionary))
        put(0x49, Fixed.multilineStyle, DWGSchema.multilineStyle,
            ["reactors": .int(1), "name": text("Standard"), "fillColor": .int(256), "startAngle": .real(.pi / 2), "endAngle": .real(.pi / 2), "lineCount": .int(2),
             "lines": .list([[.real(0.5), .int(256), .int(32767)], [.real(-0.5), .int(256), .int(32767)]]),
             "owner": soft(Fixed.multilineStyles), "reactorHandles": rows([soft(Fixed.multilineStyles)]), "dictionary": owned(0)])
        put(0x2A, Fixed.plotSettings, DWGSchema.dictionary, dictionary([], owner: Fixed.rootDictionary))
        put(0x2A, Fixed.layouts, DWGSchema.dictionary, dictionary([("Layout1", Fixed.paperLayout), ("Model", Fixed.modelLayout)], owner: Fixed.rootDictionary))

        func layout(_ name: String, model: Bool, block: UInt64) -> [String: DWGValue] {
            var v: [String: DWGValue] = ["reactors": .int(1), "printer": text("none_device"), "plotFlags": .int(model ? 1712 : 688), "plotType": .int(model ? 0 : 5),
                                         "realUnits": .real(1), "drawingUnits": .real(1), "scaleType": .int(model ? 0 : 16), "scaleFactor": .real(1),
                                         "layoutName": text(name), "tabOrder": .int(model ? 0 : 1), "layoutFlags": .int(1),
                                         "limitsMax.x": .real(12), "limitsMax.y": .real(9), "ucsX.x": .real(1), "ucsY.y": .real(1),
                                         "owner": soft(Fixed.layouts), "reactorHandles": rows([soft(Fixed.layouts)]), "dictionary": owned(0),
                                         "blockRecord": soft(block), "lastViewport": soft(0), "baseUCS": hard(0), "namedUCS": hard(0)]
            let low = model ? extents.map { ($0.minX, $0.minY, 0.0) } : nil, high = model ? extents.map { ($0.maxX, $0.maxY, 0.0) } : nil
            for (k, axis) in ["x", "y", "z"].enumerated() {
                let a = [low?.0, low?.1, low?.2][k] ?? 1e20, b = [high?.0, high?.1, high?.2][k] ?? -1e20
                v["extentsMin." + axis] = .real(a); v["extentsMax." + axis] = .real(b)
            }
            return v
        }
        put(0x31, Fixed.paperSpace, DWGSchema.blockHeader, blockRecord("*Paper_Space", begin: Fixed.paperBlock, end: Fixed.paperEnd, range: nil, layout: Fixed.paperLayout))
        put(4, Fixed.paperBlock, DWGSchema.block, blockEntity("*Paper_Space", mode: 1, owner: nil))
        put(5, Fixed.paperEnd, DWGSchema.endBlock, blockEntity(nil, mode: 1, owner: nil))
        put(Fixed.layout, Fixed.paperLayout, DWGSchema.layout, layout("Layout1", model: false, block: Fixed.paperSpace))
        put(0x31, Fixed.modelSpace, DWGSchema.blockHeader, blockRecord("*Model_Space", begin: Fixed.modelBlock, end: Fixed.modelEnd, range: modelRange, layout: Fixed.modelLayout))
        put(4, Fixed.modelBlock, DWGSchema.block, blockEntity("*Model_Space", mode: 2, owner: nil))
        put(5, Fixed.modelEnd, DWGSchema.endBlock, blockEntity(nil, mode: 2, owner: nil))
        put(Fixed.layout, Fixed.modelLayout, DWGSchema.layout, layout("Model", model: true, block: Fixed.modelSpace))

        for slot in blockSlots {
            var v = blockRecord(slot.name, begin: slot.begin, end: slot.end, range: blockRanges[slot.header], layout: 0, inserts: insertsOf[slot.header] ?? [])
            v["anonymous"] = .int(slot.name.hasPrefix("*") ? 1 : 0)
            v["hasAttributes"] = .int(slot.block.hasAttributes ? 1 : 0)
            v["base.x"] = .real(slot.block.base.x); v["base.y"] = .real(slot.block.base.y)
            v["description"] = text(slot.block.description)
            put(0x31, slot.header, DWGSchema.blockHeader, v)
            put(4, slot.begin, DWGSchema.block, blockEntity(slot.name, mode: 0, owner: slot.header))
            put(5, slot.end, DWGSchema.endBlock, blockEntity(nil, mode: 0, owner: slot.header))
        }

        // The dimension variables, as a new AutoCAD drawing has them (in the header and in the Standard style).
        let dimensions: [String: DWGValue] = [
            "DIMSCALE": .real(1), "DIMASZ": .real(0.18), "DIMEXO": .real(0.0625), "DIMDLI": .real(0.38), "DIMEXE": .real(0.18), "DIMTIH": .int(1), "DIMTOH": .int(1),
            "DIMTXT": .real(0.18), "DIMCEN": .real(0.09), "DIMALTF": .real(25.4), "DIMLFAC": .real(1), "DIMTFAC": .real(1), "DIMGAP": .real(0.09), "DIMALTD": .int(2),
            "DIMDEC": .int(4), "DIMTDEC": .int(4), "DIMALTU": .int(2), "DIMALTTD": .int(2), "DIMLUNIT": .int(2), "DIMDSEP": .int(46), "DIMTOLJ": .int(1), "DIMATFIT": .int(3),
            "DIMLWD": .int(65534), "DIMLWE": .int(65534), "DIMTXSTY": hard(Fixed.textStyle), "DIMLDRBLK": hard(0), "DIMBLK": hard(0), "DIMBLK1": hard(0), "DIMBLK2": hard(0),
        ]
        var dimensionStyle = record("Standard", owner: Fixed.dimensionStyleControl)
        for (k, x) in dimensions { dimensionStyle[k] = x }
        put(0x45, Fixed.dimensionStyle, DWGSchema.dimensionStyle, dimensionStyle)

        // The view: the drawing's extents with a margin.
        let view = extents ?? Bounds2D(minX: 0, minY: 0, maxX: 12, maxY: 9)
        let viewHeight = max(view.maxY - view.minY, (view.maxX - view.minX) / 1.6, 1e-6) * 1.1
        var viewport = record("*Active", owner: Fixed.viewportControl)
        for (k, x) in ["viewHeight": viewHeight, "aspect": viewHeight * 1.6, "center.x": (view.minX + view.maxX) / 2, "center.y": (view.minY + view.maxY) / 2, "direction.z": 1, "lens": 50,
                       "upperRight.x": 1, "upperRight.y": 1, "gridSpacing.x": 0.5, "gridSpacing.y": 0.5, "snapSpacing.x": 0.5, "snapSpacing.y": 0.5, "ucsX.x": 1, "ucsY.y": 1] { viewport[k] = .real(x) }
        for (k, x) in ["viewMode": 1, "circleZoom": 20000, "fastZoom": 1, "ucsIcon": 3, "ucsPerViewport": 1] { viewport[k] = .int(x) }
        viewport["baseUCS"] = hard(0); viewport["namedUCS"] = hard(0)
        put(0x41, Fixed.viewport, DWGSchema.viewport, viewport)

        // MARK: Header variables

        let zone = TimeZone.current.secondsFromGMT(for: date)
        let local = date.timeIntervalSince1970 + Double(zone)
        let day = 2_440_588 + Int((local / 86_400).rounded(.down))
        let milliseconds = Int((local - (local / 86_400).rounded(.down) * 86_400) * 1000)

        var h: [String: DWGValue] = dimensions
        for (k, x) in ["unknown1": 412148564080.0, "unknown2": 1, "unknown3": 1, "unknown4": 1, "LTSCALE": 1, "TEXTSIZE": 0.2, "TRACEWID": 0.05, "SKETCHINC": 0.1, "FILLETRAD": 0.5,
                       "CHAMFERA": 0.5, "CHAMFERB": 0.5, "CHAMFERC": 1, "FACETRES": 0.5, "CMLSCALE": 1, "CELTSCALE": 1,
                       "PEXTMIN.x": 1e20, "PEXTMIN.y": 1e20, "PEXTMIN.z": 1e20, "PEXTMAX.x": -1e20, "PEXTMAX.y": -1e20, "PEXTMAX.z": -1e20, "PLIMMAX.x": 12, "PLIMMAX.y": 9,
                       "PUCSXDIR.x": 1, "PUCSYDIR.y": 1, "UCSXDIR.x": 1, "UCSYDIR.y": 1] { h[k] = .real(x) }
        for (k, x) in ["DIMASO": 1, "DIMSHO": 1, "REGENMODE": 1, "FILLMODE": 1, "PSLTSCALE": 1, "USRTIMER": 1, "MIRRTEXT": 1, "WORLDVIEW": 1, "TILEMODE": 1, "VISRETAIN": 1,
                       "PROXYGRAPHICS": 1, "TREEDEPTH": 3020, "LUNITS": 2, "LUPREC": 4, "ATTMODE": 1, "SPLINESEGS": 8, "SURFU": 6, "SURFV": 6, "SURFTYPE": 6, "SURFTAB1": 6, "SURFTAB2": 6,
                       "SPLINETYPE": 6, "SHADEDGE": 3, "SHADEDIF": 70, "MAXACTVP": 64, "ISOLINES": 4, "TEXTQLTY": 50, "CECOLOR": 256, "TSTACKALIGN": 1, "TSTACKSIZE": 70, "FLAGS": 10781,
                       "TDCREATE.day": day, "TDCREATE.ms": milliseconds, "TDUPDATE.day": day, "TDUPDATE.ms": milliseconds, "TDINDWG.ms": 1, "TDUSRTIMER.ms": 1,
                       "trailing1": 0xFFFF, "trailing2": 0xFFFF, "trailing3": 0xFFFF, "trailing4": 0xFFFF] { h[k] = .int(x) }
        h["INSUNITS"] = .int(d.unit == .meter ? 6 : (d.unit == .usSurveyFoot ? 21 : 2))
        h["unknownText1"] = text("m"); h["MENUNAME"] = text(".")
        h["FINGERPRINTGUID"] = text("{\(UUID().uuidString)}"); h["VERSIONGUID"] = text("{FAEB1C32-E019-11D5-929B-00C0DF256EC4}")
        if let e = extents {
            h["EXTMIN.x"] = .real(e.minX); h["EXTMIN.y"] = .real(e.minY); h["EXTMAX.x"] = .real(e.maxX); h["EXTMAX.y"] = .real(e.maxY)
            h["LIMMIN.x"] = .real(e.minX); h["LIMMIN.y"] = .real(e.minY); h["LIMMAX.x"] = .real(e.maxX); h["LIMMAX.y"] = .real(e.maxY)
        } else {
            for axis in ["x", "y", "z"] { h["EXTMIN." + axis] = .real(1e20); h["EXTMAX." + axis] = .real(-1e20) }
            h["LIMMAX.x"] = .real(12); h["LIMMAX.y"] = .real(9)
        }
        h["HANDSEED"] = .handle(0, next)
        h["currentViewport"] = hard(0)
        h["CLAYER"] = hard(layerHandles[d.currentLayer.lowercased()] ?? Fixed.layer0)
        h["TEXTSTYLE"] = hard(Fixed.textStyle); h["CELTYPE"] = hard(Fixed.byLayer); h["DIMSTYLE"] = hard(Fixed.dimensionStyle); h["CMLSTYLE"] = hard(Fixed.multilineStyle)
        for k in ["PUCSNAME", "PUCSORTHOREF", "PUCSBASE", "UCSNAME", "UCSORTHOREF", "UCSBASE"] { h[k] = hard(0) }
        for (k, x) in ["BLOCK_CONTROL": Fixed.blockControl, "LAYER_CONTROL": Fixed.layerControl, "STYLE_CONTROL": Fixed.styleControl, "LTYPE_CONTROL": Fixed.linetypeControl,
                       "VIEW_CONTROL": Fixed.viewControl, "UCS_CONTROL": Fixed.ucsControl, "VPORT_CONTROL": Fixed.viewportControl, "APPID_CONTROL": Fixed.appControl,
                       "DIMSTYLE_CONTROL": Fixed.dimensionStyleControl, "VP_ENT_HDR_CONTROL": Fixed.viewportEntityControl, "DICTIONARY_NAMED_OBJECTS": Fixed.rootDictionary] { h[k] = owned(x) }
        for (k, x) in ["DICTIONARY_ACAD_GROUP": Fixed.groups, "DICTIONARY_ACAD_MLINESTYLE": Fixed.multilineStyles, "DICTIONARY_LAYOUTS": Fixed.layouts, "DICTIONARY_PLOTSETTINGS": Fixed.plotSettings,
                       "DICTIONARY_PLOTSTYLES": Fixed.plotStyles, "BLOCK_RECORD_PAPER_SPACE": Fixed.paperSpace, "BLOCK_RECORD_MODEL_SPACE": Fixed.modelSpace,
                       "LTYPE_BYLAYER": Fixed.byLayer, "LTYPE_BYBLOCK": Fixed.byBlock, "LTYPE_CONTINUOUS": Fixed.continuous] { h[k] = hard(x) }
        var headerBits = DWGBitWriter()
        var inline: DWGBitWriter? = nil
        DWGSchema.header2000.write(h, data: &headerBits, handles: &inline)
        headerBits.alignToByte()

        // MARK: Classes

        var classBits = DWGBitWriter()
        for (number, cpp, dxf) in [(Fixed.dictionaryWithDefault, "AcDbDictionaryWithDefault", "ACDBDICTIONARYWDFLT"), (Fixed.placeholder, "AcDbPlaceHolder", "ACDBPLACEHOLDER"), (Fixed.layout, "AcDbLayout", "LAYOUT")] {
            classBits.bs(number); classBits.bs(0)
            classBits.tv("ObjectDBX Classes"); classBits.tv(cpp); classBits.tv(dxf)
            classBits.bit(0); classBits.bs(0x1F3)
        }
        classBits.alignToByte()

        // MARK: Assembly

        objects.sort { $0.handle < $1.handle }
        let headerSection = section(headerStart, headerBits.bytes, headerEnd)
        let classSection = section(classesStart, classBits.bytes, classesEnd)
        let preview = previewStart + le32(1) + [0] + previewEnd

        var aux = auxiliaryHeader
        let seed = next <= 0x7FFF_FFFF ? Int(next) : 0xFFFF_FFFF
        aux.replaceSubrange(63..<83, with: le32(day) + le32(milliseconds) + le32(day) + le32(milliseconds) + le32(seed))

        let auxAt = 0x61, previewAt = auxAt + aux.count, headerAt = previewAt + preview.count
        let classesAt = headerAt + headerSection.count + 16
        let objectsAt = classesAt + classSection.count + 0x200

        // The object map: each handle and where its object is, as steps from the one before, in runs.
        var offsets: [Int] = []
        var at = objectsAt
        for o in objects { offsets.append(at); at += o.bytes.count }
        let mapAt = at
        var map: [UInt8] = []
        func closeRun(_ run: [UInt8]) {
            let sized = [UInt8((run.count + 2) >> 8), UInt8((run.count + 2) & 0xFF)] + run
            let c = DWGChecksum.crc(sized[...], seed: 0xC0C1)
            map += sized + [UInt8(c >> 8), UInt8(c & 0xFF)]
        }
        var run: [UInt8] = []
        var lastHandle: UInt64 = 0
        var lastOffset = 0
        for (i, o) in objects.enumerated() {
            var pair = DWGBitWriter.modularChar(Int(o.handle - lastHandle), signed: false) + DWGBitWriter.modularChar(offsets[i] - lastOffset, signed: true)
            if run.count + pair.count > 2030 {
                closeRun(run)
                run = []
                pair = DWGBitWriter.modularChar(Int(o.handle), signed: false) + DWGBitWriter.modularChar(offsets[i], signed: true)
            }
            run += pair
            lastHandle = o.handle; lastOffset = offsets[i]
        }
        if !run.isEmpty { closeRun(run) }
        closeRun([])

        // What follows the object map: counts and dates, then the second header, then the template.
        let freeSpaceAt = mapAt + map.count
        let freeSpace = le32(0) + le32(objects.count) + le32(day) + le32(milliseconds) + le32(objectsAt) + [4]
            + le32(0x32) + le32(0) + le32(0x64) + le32(0) + le32(0x200) + le32(0) + le32(-1) + le32(0)
        let secondAt = freeSpaceAt + freeSpace.count

        var second = DWGBitWriter()
        second.bl(secondAt)
        for b in Array("AC1015".utf8) { second.rc(b) }
        for _ in 0..<5 { second.rc(0) }
        second.rc(6); second.rc(1)
        second.bs(0x0617); second.rs(30)
        second.bs(6)
        for (number, address, size) in [(0, headerAt, headerSection.count), (1, classesAt, classSection.count), (2, mapAt, map.count), (3, freeSpaceAt, freeSpace.count), (4, 0, 1), (5, auxAt, aux.count)] {
            second.rc(UInt8(number)); second.bl(address); second.bl(size)
        }
        let tableHandles: [UInt64] = [next, Fixed.blockControl, Fixed.layerControl, Fixed.styleControl, Fixed.linetypeControl, Fixed.viewControl, Fixed.ucsControl, Fixed.viewportControl,
                                      Fixed.appControl, Fixed.dimensionStyleControl, Fixed.viewportEntityControl, Fixed.rootDictionary, Fixed.multilineStyles, Fixed.groups]
        second.bs(tableHandles.count)
        for (i, value) in tableHandles.enumerated() {
            var bytes: [UInt8] = []
            var rest = value
            while rest != 0 { bytes.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
            second.rc(UInt8(bytes.count)); second.rc(UInt8(i))
            for b in bytes { second.rc(b) }
        }
        second.alignToByte()
        // Its size counts itself, the data, the checksum and the eight bytes after it.
        let secondSized = le32(4 + second.bytes.count + 2 + 8) + second.bytes
        let secondHeader = secondHeaderStart + secondSized + le16(Int(DWGChecksum.crc(secondSized[...], seed: 0xC0C1))) + [UInt8](repeating: 0, count: 8) + secondHeaderEnd
        let templateAt = secondAt + secondHeader.count
        let template = le16(0) + le16(d.unit == .meter ? 1 : 0)

        // The file header: the version, where the preview is, and where each section is.
        var file: [UInt8] = Array("AC1015".utf8) + [0, 0, 0, 0, 0, 6, 1] + le32(previewAt) + [0x1B, 0x19] + le16(30) + le32(6)
        for (number, address, size) in [(0, headerAt, headerSection.count), (1, classesAt, classSection.count), (2, mapAt, map.count), (3, freeSpaceAt, freeSpace.count), (4, templateAt, template.count), (5, auxAt, aux.count)] {
            file += [UInt8(number)] + le32(address) + le32(size)
        }
        file += le16(Int(DWGChecksum.crc(file[...], seed: 0) ^ 0x8461))
        file += fileHeaderEnd
        precondition(file.count == auxAt, "DWG file header is \(file.count) bytes")

        file += aux + preview + headerSection + [UInt8](repeating: 0, count: 16) + classSection + [UInt8](repeating: 0, count: 0x200)
        for o in objects { file += o.bytes }
        file += map + freeSpace + secondHeader + template
        return file
    }
}
