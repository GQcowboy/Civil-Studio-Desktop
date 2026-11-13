import Foundation

/// DWG import: reads AutoCAD drawings (2000, 2004, 2010, 2013 and 2018
/// formats) and hands their layers, blocks and entities to the same
/// conversion DXF import uses, so a DWG comes in exactly as its DXF would.
public enum DWGReader {
    /// The fixed object type numbers and their DXF names.
    static let typeNames: [Int: String] = [
        1: "TEXT", 2: "ATTRIB", 3: "ATTDEF", 4: "BLOCK", 5: "ENDBLK", 6: "SEQEND", 7: "INSERT", 8: "MINSERT",
        0x0A: "VERTEX_2D", 0x0B: "VERTEX_3D", 0x0C: "VERTEX_MESH", 0x0D: "VERTEX_PFACE", 0x0E: "VERTEX_PFACE_FACE",
        0x0F: "POLYLINE_2D", 0x10: "POLYLINE_3D", 0x11: "ARC", 0x12: "CIRCLE", 0x13: "LINE",
        0x14: "DIMENSION_ORDINATE", 0x15: "DIMENSION_LINEAR", 0x16: "DIMENSION_ALIGNED", 0x17: "DIMENSION_ANG3PT", 0x18: "DIMENSION_ANG2LN",
        0x19: "DIMENSION_RADIUS", 0x1A: "DIMENSION_DIAMETER", 0x1B: "POINT", 0x1C: "3DFACE", 0x1D: "POLYLINE_PFACE", 0x1E: "POLYLINE_MESH",
        0x1F: "SOLID", 0x20: "TRACE", 0x21: "SHAPE", 0x22: "VIEWPORT", 0x23: "ELLIPSE", 0x24: "SPLINE", 0x25: "REGION", 0x26: "3DSOLID", 0x27: "BODY",
        0x28: "RAY", 0x29: "XLINE", 0x2A: "DICTIONARY", 0x2B: "OLEFRAME", 0x2C: "MTEXT", 0x2D: "LEADER", 0x2E: "TOLERANCE", 0x2F: "MLINE",
        0x30: "BLOCK_CONTROL", 0x31: "BLOCK_HEADER", 0x32: "LAYER_CONTROL", 0x33: "LAYER", 0x34: "STYLE_CONTROL", 0x35: "STYLE",
        0x38: "LTYPE_CONTROL", 0x39: "LTYPE", 0x3C: "VIEW_CONTROL", 0x3D: "VIEW", 0x3E: "UCS_CONTROL", 0x3F: "UCS", 0x40: "VPORT_CONTROL", 0x41: "VPORT",
        0x42: "APPID_CONTROL", 0x43: "APPID", 0x44: "DIMSTYLE_CONTROL", 0x45: "DIMSTYLE", 0x46: "VP_ENT_HDR_CONTROL", 0x47: "VP_ENT_HDR",
        0x48: "GROUP", 0x49: "MLINESTYLE", 0x4A: "OLE2FRAME", 0x4C: "LONG_TRANSACTION", 0x4D: "LWPOLYLINE", 0x4E: "HATCH", 0x4F: "XRECORD",
        0x50: "ACDBPLACEHOLDER", 0x51: "VBA_PROJECT", 0x52: "LAYOUT",
    ]

    /// Where an object's own data starts and how it is laid out.
    struct ObjectHead {
        var type: Int
        /// Bit position of the start of the object's data (its type field).
        var start: Int
        /// Bit position where the handle references start.
        var handles: Int
        /// Bit position just past the object.
        var end: Int
    }

    /// Reads an object's size and type at an offset in the object data.
    static func head(_ c: DWGContainer, at offset: Int) -> (ObjectHead, DWGBits)? {
        guard offset >= 0, offset + 4 <= c.objectData.count else { return nil }
        var r = DWGBits(c.objectData, bit: offset * 8)
        let size = r.ms()
        guard size > 0 else { return nil }
        var handleBits = 0
        if c.version.atLeast(.r2010) { handleBits = r.umc() }
        let start = r.pos
        let end = start + size * 8
        guard end <= c.objectData.count * 8 else { return nil }
        r.end = end
        let type: Int
        var handles = end - handleBits
        if c.version.atLeast(.r2010) {
            switch r.bits(2) {
            case 0: type = Int(r.rc())
            case 1: type = Int(r.rc()) + 0x1F0
            default: type = r.rs()
            }
        } else {
            type = r.bs()
            handles = start + r.rl()
        }
        guard handles >= r.pos, handles <= end else { return nil }
        return (ObjectHead(type: type, start: start, handles: handles, end: end), r)
    }

    /// How many objects of each type the drawing holds (types above the fixed range are custom classes).
    public static func objectCounts(_ c: DWGContainer) -> [String: Int] {
        var out: [String: Int] = [:]
        for entry in c.objectMap {
            guard let (h, _) = head(c, at: entry.offset) else { out["(unreadable)", default: 0] += 1; continue }
            out[typeNames[h.type] ?? (h.type >= 500 ? "class \(h.type)" : "type \(h.type)"), default: 0] += 1
        }
        return out
    }

    /// Every object's handle and type name, in file order.
    public static func objectTypes(_ c: DWGContainer) -> [(UInt64, String)] {
        c.objectMap.map { entry in
            guard let (h, _) = head(c, at: entry.offset) else { return (entry.handle, "(unreadable)") }
            return (entry.handle, typeNames[h.type] ?? "class \(h.type)")
        }
    }

    /// Where every entity of a drawing ended up, for checking the reader: how many of each type are in
    /// model space, in blocks, in paper space, hang off a polyline or insert, are invisible, or failed to read.
    public static func audit(_ c: DWGContainer) -> [String] {
        let d = decode(c)
        var failed: [String: Int] = [:]
        for entry in c.objectMap {
            guard let (h, _) = head(c, at: entry.offset), (1...0x2F).contains(h.type) || h.type == 0x4D || h.type == 0x4E, h.type != 0x2A else { continue }
            if d.entities[entry.handle] == nil { failed[typeNames[h.type] ?? "?", default: 0] += 1 }
        }
        let modelSpace = d.blocks.values.first { $0.name.uppercased() == "*MODEL_SPACE" }?.handle
        let paperSpaces = Set(d.blocks.values.filter { $0.name.uppercased().hasPrefix("*PAPER_SPACE") }.map(\.handle))
        var rows: [String: [String: Int]] = [:]
        var badLayer = 0
        for e in d.entities.values {
            let place: String
            if e.invisible { place = "invisible" }
            else if e.mode == 2 || (e.mode == 0 && e.owner == modelSpace) { place = "model" }
            else if e.mode == 1 || paperSpaces.contains(e.owner) { place = "paper" }
            else if d.blocks[e.owner] != nil { place = "block" }
            else if d.entities[e.owner] != nil { place = "child" }
            else { place = "orphan" }
            rows[e.type, default: [:]][place, default: 0] += 1
            if d.layers[e.layer] == nil { badLayer += 1 }
        }
        var out = ["\(d.layers.count) layers, \(d.blocks.count) block records, \(d.entities.count) entities read, \(d.unreadable) unreadable, \(badLayer) with no layer found"]
        for (type, places) in rows.sorted(by: { $0.key < $1.key }) {
            out.append("  " + type.padding(toLength: 12, withPad: " ", startingAt: 0) + places.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
        if !failed.isEmpty { out.append("  failed: " + failed.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")) }
        // Block records that share a name (the import can keep only one definition a name).
        let named = Dictionary(grouping: d.blocks.values, by: { $0.name })
        let owned = Dictionary(d.entities.values.map { ($0.owner, 1) }, uniquingKeysWith: +)
        for (name, records) in named.sorted(by: { $0.key < $1.key }) where records.count > 1 {
            out.append("  \(records.count) block records named \"\(name)\": " + records.sorted { $0.handle < $1.handle }.map { "\(String($0.handle, radix: 16)) with \(owned[$0.handle] ?? 0)" }.joined(separator: ", "))
        }
        return out
    }

    /// The drawing's unit, where the reader can tell: the INSUNITS header variable of an AutoCAD 2000 drawing
    /// (feet, metres or US survey feet; anything else, and the later formats, give nil).
    static func unit(of data: Data) -> LinearUnit? {
        guard DWGContainer.version(of: data) == .r2000 else { return nil }
        let b = [UInt8](data)
        let count = DWGContainer.le32(b, 0x15)
        guard count > 0, count < 16, 0x19 + count * 9 <= b.count else { return nil }
        for k in 0..<count where b[0x19 + k * 9] == 0 {
            let seek = DWGContainer.le32(b, 0x19 + k * 9 + 1)
            let size = DWGContainer.le32(b, seek + 16)
            guard seek > 0, size > 0, seek + 20 + size <= b.count else { return nil }
            var r = DWGBits(b, bit: (seek + 20) * 8, end: (seek + 20 + size) * 8)
            var inline: DWGBits? = nil
            let values = DWGSchema.header2000.read(&r, handles: &inline)
            guard !r.overflow else { return nil }
            switch values["INSUNITS"]?.int {
            case 2: return .foot
            case 6: return .meter
            case 21: return .usSurveyFoot
            default: return nil
            }
        }
        return nil
    }

    // MARK: Reading

    public static func read(url: URL, expandInserts: Bool = false) throws -> DXFReader.Result {
        try read(data: try Data(contentsOf: url), expandInserts: expandInserts)
    }

    public static func read(data: Data, expandInserts: Bool = false) throws -> DXFReader.Result {
        let c = try DWGContainer(data: data)
        let drawing = decode(c)
        guard !drawing.layers.isEmpty || !drawing.entities.isEmpty else { throw DWGError("No layers or entities could be read from the drawing.") }
        let ctx = DXFReader.Context()
        ctx.expandInserts = expandInserts
        ctx.result.version = c.version.rawValue
        ctx.result.unit = unit(of: data)
        let model = assemble(drawing, into: ctx)
        var result = DXFReader.finish(ctx, modelSpace: model, expandInserts: expandInserts)
        if drawing.unreadable > 0 { result.warnings.append("\(drawing.unreadable) object\(drawing.unreadable == 1 ? "" : "s") could not be read.") }
        return result
    }

    // MARK: What a drawing holds

    struct LayerRecord { var name: String; var color: Int; var isOn: Bool; var isFrozen: Bool; var isLocked: Bool }

    struct BlockRecord {
        var handle: UInt64
        var name: String
        var base: (Double, Double)
        var isXref: Bool
        var description: String
    }

    struct Entity {
        var handle: UInt64
        var type: String
        var groups: [DXFReader.Pair] = []
        /// 0 = owned by the object in `owner`, 1 = paper space, 2 = model space.
        var mode = 2
        var owner: UInt64 = 0
        var layer: UInt64 = 0
        /// AutoCAD colour index: 256 = by layer, 0 = by block.
        var color = 256
        var invisible = false
        /// The block an INSERT or DIMENSION draws.
        var block: UInt64?
        /// Vertices of a polyline or attributes of an insert, in order (2004 and later).
        var children: [UInt64] = []
        /// The first and last of them (2000), reached through `next`.
        var firstChild: UInt64?
        var lastChild: UInt64?
        /// The entity after this one in its owner (2000); nil = the next handle.
        var next: UInt64?
    }

    struct Drawing {
        var version: DWGVersion
        var layers: [UInt64: LayerRecord] = [:]
        var blocks: [UInt64: BlockRecord] = [:]
        var entities: [UInt64: Entity] = [:]
        /// Entity handles in file order.
        var order: [UInt64] = []
        var unreadable = 0
        /// DXF names of the custom classes, by type number.
        var classes: [Int: (name: String, isEntity: Bool)] = [:]
    }

    // MARK: Decoding

    /// The streams an object is read from: its data, its text (2007 and later keep text apart) and its handles.
    struct Streams {
        var data: DWGBits
        var text: DWGBits?
        var handles: DWGBits
        let version: DWGVersion

        mutating func string() -> String {
            if version.atLeast(.r2007) { return text?.tu() ?? "" }
            return data.tv()
        }
    }

    static func streams(_ c: DWGContainer, _ h: ObjectHead, _ r: DWGBits) -> Streams {
        var data = r
        data.end = h.handles
        var text: DWGBits?
        if c.version.atLeast(.r2007) {
            // Text sits at the end of the data: a flag bit, a size before it, the text before that.
            var flag = DWGBits(c.objectData, bit: h.handles - 1, end: h.handles)
            if h.handles - 1 > h.start, flag.bit() == 1 {
                var at = h.handles - 17
                var sizeReader = DWGBits(c.objectData, bit: at, end: h.handles)
                var size = sizeReader.rs()
                if size & 0x8000 != 0 {
                    at -= 16
                    var highReader = DWGBits(c.objectData, bit: at, end: h.handles)
                    size = (size & 0x7FFF) | highReader.rs() << 15
                }
                let start = at - size
                if start >= h.start { text = DWGBits(c.objectData, bit: start, end: at); data.end = start }
            }
        }
        return Streams(data: data, text: text, handles: DWGBits(c.objectData, bit: h.handles, end: h.end), version: c.version)
    }

    /// Extended entity data: runs of application data, each behind a size.
    static func skipExtendedData(_ d: inout DWGBits) {
        for _ in 0..<64 {
            let size = d.bs()
            if size == 0 || d.overflow { return }
            _ = d.handle()
            d.skipBytes(size)
        }
    }

    static func decode(_ c: DWGContainer) -> Drawing {
        var out = Drawing(version: c.version)
        for entry in c.objectMap {
            guard let (head, reader) = head(c, at: entry.offset) else { out.unreadable += 1; continue }
            var s = streams(c, head, reader)
            switch head.type {
            case 0x33:
                if let l = layer(&s) { out.layers[entry.handle] = l }
            case 0x31:
                if let b = blockHeader(&s, handle: entry.handle) { out.blocks[entry.handle] = b }
            case 1...0x2F, 0x4D, 0x4E:
                // 0x2A is DICTIONARY, the one non-entity in the range.
                guard head.type != 0x2A, let name = typeNames[head.type] else { continue }
                if var e = entity(&s, type: head.type, name: name, version: c.version) {
                    e.handle = entry.handle
                    out.entities[entry.handle] = e
                    out.order.append(entry.handle)
                } else { out.unreadable += 1 }
            default:
                continue
            }
        }
        return out
    }

    // MARK: Table records

    /// The start every non-entity object shares: its handle, extended data, reactor count and flags.
    static func objectCommon(_ s: inout Streams) {
        _ = s.data.handle()
        skipExtendedData(&s.data)
        _ = s.data.bl()
        if s.version.atLeast(.r2004) { _ = s.data.bit() }
        if s.version.atLeast(.r2013) { _ = s.data.bit() }
    }

    /// The name and reference flags every table record starts with.
    static func tableName(_ s: inout Streams) -> String {
        let name = s.string()
        if s.version.atLeast(.r2007) { _ = s.data.bs() }
        else { _ = s.data.bit(); _ = s.data.bs(); _ = s.data.bit() }
        return name
    }

    static func layer(_ s: inout Streams) -> LayerRecord? {
        objectCommon(&s)
        let name = tableName(&s)
        let flags = s.data.bs()
        let color = colorCMC(&s)
        guard !s.data.overflow, !name.isEmpty else { return nil }
        return LayerRecord(name: name, color: color, isOn: flags & 2 == 0, isFrozen: flags & 1 != 0, isLocked: flags & 8 != 0)
    }

    static func blockHeader(_ s: inout Streams, handle: UInt64) -> BlockRecord? {
        objectCommon(&s)
        let name = tableName(&s)
        _ = s.data.bit()                      // anonymous
        _ = s.data.bit()                      // has attributes
        let isXref = s.data.bit() == 1
        let overlaid = s.data.bit() == 1
        _ = s.data.bit()                      // loaded
        if s.version.atLeast(.r2004), !isXref, !overlaid { _ = s.data.bl() }
        let base = s.data.bd3()
        _ = s.string()                        // xref path
        var inserts = 0
        while s.data.rc() != 0, !s.data.overflow, inserts < 100_000 { inserts += 1 }
        let description = s.string()
        guard !s.data.overflow, !name.isEmpty else { return nil }
        return BlockRecord(handle: handle, name: name, base: (base.0, base.1), isXref: isXref || overlaid, description: description)
    }

    // MARK: Colours

    /// CMC: a colour as stored in table records. The index is what is kept.
    static func colorCMC(_ s: inout Streams) -> Int {
        let index = s.data.bs()
        guard s.version.atLeast(.r2004) else { return index }
        let rgb = s.data.bl()
        let flags = Int(s.data.rc())
        if flags & 1 != 0 { _ = s.string() }
        if flags & 2 != 0 { _ = s.string() }
        return index == 0 || index > 256 ? (nearestIndex(rgb: rgb) ?? 7) : index
    }

    /// ENC: an entity's colour: an index with flags for a true colour, a colour book entry and transparency.
    static func colorENC(_ d: inout DWGBits) -> (index: Int, hasBook: Bool) {
        let raw = d.bs()
        let flags = raw >> 8
        var index = raw & 0x1FF
        if flags & 0x80 != 0 {
            let rgb = d.bl()
            index = nearestIndex(rgb: rgb) ?? 256
        }
        if flags & 0x20 != 0 { _ = d.bl() }
        if flags & 0x40 != 0, flags & 0x80 == 0 { index = 256 }
        return (index > 256 ? 256 : index, flags & 0x40 != 0)
    }

    /// The colour index nearest a true colour (0xC2RRGGBB), among the nine basic colours and greys.
    static func nearestIndex(rgb value: Int) -> Int? {
        guard (value >> 24) & 0xFF == 0xC2 else { return nil }
        let r = Double((value >> 16) & 0xFF), g = Double((value >> 8) & 0xFF), b = Double(value & 0xFF)
        let table: [(Int, Double, Double, Double)] = [(1, 255, 0, 0), (2, 255, 255, 0), (3, 0, 255, 0), (4, 0, 255, 255), (5, 0, 0, 255), (6, 255, 0, 255), (7, 255, 255, 255),
                                                      (8, 128, 128, 128), (9, 192, 192, 192), (30, 255, 127, 0), (250, 51, 51, 51), (32, 127, 63, 0), (94, 0, 127, 0), (140, 0, 191, 255), (200, 127, 0, 255)]
        return table.min { a, c in
            let da = (a.1 - r) * (a.1 - r) + (a.2 - g) * (a.2 - g) + (a.3 - b) * (a.3 - b)
            let dc = (c.1 - r) * (c.1 - r) + (c.2 - g) * (c.2 - g) + (c.3 - b) * (c.3 - b)
            return da < dc
        }?.0
    }

    // MARK: Entities

    static func pair(_ code: Int, _ v: Double) -> DXFReader.Pair { DXFReader.Pair(code: code, value: String(v)) }
    static func pair(_ code: Int, _ v: Int) -> DXFReader.Pair { DXFReader.Pair(code: code, value: String(v)) }
    static func pair(_ code: Int, _ v: String) -> DXFReader.Pair { DXFReader.Pair(code: code, value: v) }
    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    /// The start every entity shares, then the entity's own data as DXF groups.
    static func entity(_ s: inout Streams, type: Int, name: String, version v: DWGVersion) -> Entity? {
        var e = Entity(handle: 0, type: name)
        let own = s.data.handle().value
        skipExtendedData(&s.data)
        if s.data.bit() == 1 {
            // Proxy graphics: a picture of the entity for programs that cannot draw it.
            let size = v.atLeast(.r2010) ? Int(truncatingIfNeeded: s.data.bll()) : s.data.rl()
            s.data.skipBytes(size)
        }
        e.mode = s.data.bits(2)
        let reactors = s.data.bl()
        let noDictionary = v.atLeast(.r2004) ? s.data.bit() == 1 : false
        if v.atLeast(.r2013) { _ = s.data.bit() }
        let noLinks = v.atLeast(.r2004) ? true : s.data.bit() == 1
        var hasColorBook = false
        if v.atLeast(.r2004) { let c = colorENC(&s.data); e.color = c.index; hasColorBook = c.hasBook } else { e.color = s.data.bs() }
        _ = s.data.bd()                       // linetype scale
        let linetypeFlags = s.data.bits(2)
        let plotStyleFlags = s.data.bits(2)
        var materialFlags = 0
        if v.atLeast(.r2007) { materialFlags = s.data.bits(2); _ = s.data.rc() }
        var visualStyles = 0
        if v.atLeast(.r2010) { visualStyles = s.data.bit() + s.data.bit() + s.data.bit() }
        e.invisible = s.data.bs() & 1 != 0
        _ = s.data.rc()                       // lineweight
        guard !s.data.overflow, reactors >= 0, reactors < 100_000 else { return nil }

        // The handles every entity has: its owner, reactors, dictionary, links, layer and styles.
        if e.mode == 0 { e.owner = s.handles.reference(from: own) }
        for _ in 0..<reactors { _ = s.handles.handle() }
        if !noDictionary { _ = s.handles.handle() }
        if !v.atLeast(.r2004), !noLinks {
            _ = s.handles.reference(from: own)
            e.next = s.handles.reference(from: own)
        }
        if hasColorBook { _ = s.handles.handle() }
        e.layer = s.handles.reference(from: own)
        if linetypeFlags == 3 { _ = s.handles.handle() }
        if materialFlags == 3 { _ = s.handles.handle() }
        if plotStyleFlags == 3 { _ = s.handles.handle() }
        for _ in 0..<visualStyles { _ = s.handles.handle() }

        var g: [DXFReader.Pair] = []
        func point(_ code: Int, _ p: (Double, Double, Double)) { g.append(pair(code, p.0)); g.append(pair(code + 10, p.1)); g.append(pair(code + 20, p.2)) }
        func point(_ code: Int, _ p: (Double, Double)) { g.append(pair(code, p.0)); g.append(pair(code + 10, p.1)) }
        func extrusion(_ n: (Double, Double, Double)) { if n.2 != 1 || n.0 != 0 || n.1 != 0 { point(210, n) } }
        /// The children of a polyline or insert: a list (2004 and later) or the first and last (2000).
        func children(_ count: Int) {
            if v.atLeast(.r2004) { for _ in 0..<min(count, 5_000_000) { e.children.append(s.handles.reference(from: own)) } }
            else { e.firstChild = s.handles.reference(from: own); e.lastChild = s.handles.reference(from: own) }
        }

        switch type {
        case 0x13:   // LINE
            let flat = s.data.bit() == 1
            let x1 = s.data.rd(), x2 = s.data.dd(x1), y1 = s.data.rd(), y2 = s.data.dd(y1)
            var z1 = 0.0, z2 = 0.0
            if !flat { z1 = s.data.rd(); z2 = s.data.dd(z1) }
            point(10, (x1, y1, z1)); point(11, (x2, y2, z2))
            _ = s.data.bt(); extrusion(s.data.be())
        case 0x1B:   // POINT
            point(10, s.data.bd3())
            _ = s.data.bt(); extrusion(s.data.be())
        case 0x12, 0x11:   // CIRCLE, ARC
            point(10, s.data.bd3())
            g.append(pair(40, s.data.bd()))
            _ = s.data.bt(); extrusion(s.data.be())
            if type == 0x11 { g.append(pair(50, degrees(s.data.bd()))); g.append(pair(51, degrees(s.data.bd()))) }
        case 0x23:   // ELLIPSE
            point(10, s.data.bd3()); point(11, s.data.bd3())
            extrusion(s.data.bd3())
            g.append(pair(40, s.data.bd())); g.append(pair(41, s.data.bd())); g.append(pair(42, s.data.bd()))
        case 0x28, 0x29:   // RAY, XLINE
            point(10, s.data.bd3()); point(11, s.data.bd3())
        case 1, 2, 3:   // TEXT, ATTRIB, ATTDEF
            let flags = Int(s.data.rc())
            let elevation = flags & 1 == 0 ? s.data.rd() : 0
            let ins = s.data.rd2()
            point(10, (ins.0, ins.1, elevation))
            if flags & 2 == 0 { point(11, (s.data.dd(ins.0), s.data.dd(ins.1))) }
            extrusion(s.data.be()); _ = s.data.bt()
            if flags & 4 == 0 { _ = s.data.rd() }
            if flags & 8 == 0 { g.append(pair(50, degrees(s.data.rd()))) }
            g.append(pair(40, s.data.rd()))
            if flags & 0x10 == 0 { _ = s.data.rd() }
            g.append(pair(1, s.string()))
            if flags & 0x20 == 0 { _ = s.data.bs() }
            if flags & 0x40 == 0 { g.append(pair(72, s.data.bs())) }
            if flags & 0x80 == 0 { g.append(pair(73, s.data.bs())) }
            if type != 1 {
                if v.atLeast(.r2010) { _ = s.data.rc() }
                if v.atLeast(.r2018) { _ = s.data.rc() }
                g.append(pair(2, s.string()))
                _ = s.data.bs()
                g.append(pair(70, Int(s.data.rc())))
                if type == 3 { g.append(pair(3, s.string())) }
            }
        case 0x2C:   // MTEXT
            point(10, s.data.bd3())
            extrusion(s.data.bd3())
            let axis = s.data.bd3()
            _ = s.data.bd()
            if v.atLeast(.r2007) { _ = s.data.bd() }
            g.append(pair(40, s.data.bd()))
            g.append(pair(71, s.data.bs()))
            _ = s.data.bs(); _ = s.data.bd(); _ = s.data.bd()
            g.append(pair(1, s.string()))
            point(11, (axis.0, axis.1))
        case 7, 8:   // INSERT, MINSERT
            e.type = "INSERT"
            point(10, s.data.bd3())
            var sx = 1.0, sy = 1.0, sz = 1.0
            switch s.data.bits(2) {
            case 0: sx = s.data.rd(); sy = s.data.dd(sx); sz = s.data.dd(sx)
            case 1: sy = s.data.dd(1); sz = s.data.dd(1)
            case 2: sx = s.data.rd(); sy = sx; sz = sx
            default: break
            }
            g.append(pair(41, sx)); g.append(pair(42, sy)); g.append(pair(43, sz))
            g.append(pair(50, degrees(s.data.bd())))
            extrusion(s.data.bd3())
            let hasAttributes = s.data.bit() == 1
            let owned = hasAttributes && v.atLeast(.r2004) ? s.data.bl() : 0
            if type == 8 {
                g.append(pair(70, s.data.bs())); g.append(pair(71, s.data.bs()))
                g.append(pair(44, s.data.bd())); g.append(pair(45, s.data.bd()))
            }
            e.block = s.handles.reference(from: own)
            if hasAttributes { g.append(pair(66, 1)); children(owned) }
        case 0x4D:   // LWPOLYLINE
            let flags = s.data.bs()
            if flags & 4 != 0 { _ = s.data.bd() }
            if flags & 8 != 0 { g.append(pair(38, s.data.bd())) }
            if flags & 2 != 0 { _ = s.data.bd() }
            if flags & 1 != 0 { extrusion(s.data.bd3()) }
            let count = s.data.bl()
            let bulgeCount = flags & 16 != 0 ? s.data.bl() : 0
            let idCount = v.atLeast(.r2010) && flags & 1024 != 0 ? s.data.bl() : 0
            let widthCount = flags & 32 != 0 ? s.data.bl() : 0
            guard count >= 0, count < 20_000_000, bulgeCount <= count, !s.data.overflow else { return nil }
            var points: [(Double, Double)] = []
            points.reserveCapacity(count)
            for i in 0..<count {
                if i == 0 { points.append(s.data.rd2()) }
                else { let p = points[i - 1]; points.append((s.data.dd(p.0), s.data.dd(p.1))) }
            }
            var bulges: [Double] = []
            for _ in 0..<bulgeCount { bulges.append(s.data.bd()) }
            for _ in 0..<idCount { _ = s.data.bl() }
            for _ in 0..<widthCount { _ = s.data.bd(); _ = s.data.bd() }
            g.append(pair(90, count))
            g.append(pair(70, (flags & 512 != 0 ? 1 : 0) | (flags & 256 != 0 ? 128 : 0)))
            for (i, p) in points.enumerated() {
                point(10, p)
                if i < bulges.count, bulges[i] != 0 { g.append(pair(42, bulges[i])) }
            }
        case 0x0F:   // POLYLINE_2D
            e.type = "POLYLINE"
            g.append(pair(70, s.data.bs()))
            _ = s.data.bs(); _ = s.data.bd(); _ = s.data.bd(); _ = s.data.bt()
            g.append(pair(30, s.data.bd()))
            extrusion(s.data.be())
            children(v.atLeast(.r2004) ? s.data.bl() : 0)
        case 0x10:   // POLYLINE_3D
            e.type = "POLYLINE"
            _ = s.data.rc()
            g.append(pair(70, 8 | (Int(s.data.rc()) & 1)))
            children(v.atLeast(.r2004) ? s.data.bl() : 0)
        case 0x1D, 0x1E:   // POLYLINE_PFACE, POLYLINE_MESH: not drawn, counted as skipped
            e.type = "POLYLINE"
            g.append(pair(70, type == 0x1D ? 64 : 16))
        case 0x0A:   // VERTEX_2D
            e.type = "VERTEX"
            g.append(pair(70, Int(s.data.rc())))
            point(10, s.data.bd3())
            let width = s.data.bd()
            if width >= 0 { _ = s.data.bd() }
            g.append(pair(42, s.data.bd()))
        case 0x0B, 0x0C, 0x0D:   // VERTEX_3D, _MESH, _PFACE
            e.type = "VERTEX"
            g.append(pair(70, Int(s.data.rc()) | 32))
            point(10, s.data.bd3())
        case 0x0E:
            e.type = "VERTEX"
            g.append(pair(70, 128))
        case 0x24:   // SPLINE
            var scenario = s.data.bl()
            if v.atLeast(.r2013) {
                let flags = s.data.bl(), knots = s.data.bl()
                if flags & 1 != 0 { scenario = 2 }
                if knots == 15 { scenario = 1 }
            }
            g.append(pair(71, s.data.bl()))
            var knotCount = 0, controlCount = 0, fitCount = 0
            var weighted = false, closed = false
            if scenario == 2 {
                _ = s.data.bd(); _ = s.data.bd3(); _ = s.data.bd3()
                fitCount = s.data.bl()
            } else {
                _ = s.data.bit(); closed = s.data.bit() == 1; _ = s.data.bit()
                _ = s.data.bd(); _ = s.data.bd()
                knotCount = s.data.bl(); controlCount = s.data.bl()
                weighted = s.data.bit() == 1
            }
            guard knotCount >= 0, knotCount < 5_000_000, controlCount >= 0, controlCount < 5_000_000, fitCount >= 0, fitCount < 5_000_000, !s.data.overflow else { return nil }
            g.append(pair(70, closed ? 1 : 0))
            for _ in 0..<knotCount { _ = s.data.bd() }
            for _ in 0..<controlCount { point(10, s.data.bd3()); if weighted { _ = s.data.bd() } }
            for _ in 0..<fitCount { point(11, s.data.bd3()) }
        case 0x1F, 0x20:   // SOLID, TRACE
            _ = s.data.bt()
            g.append(pair(30, s.data.bd()))
            for k in 0..<4 { point(10 + k, s.data.rd2()) }
            extrusion(s.data.be())
        case 0x1C:   // 3DFACE
            let noFlags = s.data.bit() == 1, flat = s.data.bit() == 1
            let x = s.data.rd(), y = s.data.rd(), z = flat ? 0 : s.data.rd()
            var corner = (x, y, z)
            point(10, corner)
            for k in 1..<4 { corner = (s.data.dd(corner.0), s.data.dd(corner.1), s.data.dd(corner.2)); point(10 + k, corner) }
            if !noFlags { _ = s.data.bs() }
        case 0x14...0x1A:   // DIMENSION: drawn by its anonymous block
            e.type = "DIMENSION"
            _ = s.handles.handle()                 // dimension style
            e.block = s.handles.reference(from: own)
        case 0x4E:   // HATCH
            guard hatch(&s, into: &g, version: v) else { return nil }
        case 4, 5, 6:   // BLOCK, ENDBLK, SEQEND carry nothing the import needs
            break
        default:
            // An entity this reader does not draw: kept by name so the import can say how many were skipped.
            break
        }
        guard !s.data.overflow else { return nil }
        e.groups = g
        return e
    }

    /// A HATCH's boundary paths, written out as their DXF groups.
    static func hatch(_ s: inout Streams, into g: inout [DXFReader.Pair], version v: DWGVersion) -> Bool {
        if v.atLeast(.r2004) {
            let gradient = s.data.bl()
            _ = s.data.bl(); _ = s.data.bd(); _ = s.data.bd(); _ = s.data.bl(); _ = s.data.bd()
            let colors = s.data.bl()
            guard colors >= 0, colors < 1000 else { return false }
            for _ in 0..<colors {
                _ = s.data.bd()
                var stream = s
                _ = colorCMC(&stream)
                s = stream
            }
            _ = s.string()
            _ = gradient
        }
        g.append(pair(30, s.data.bd()))
        let n = s.data.bd3()
        if n.2 != 1 || n.0 != 0 || n.1 != 0 { g.append(pair(210, n.0)); g.append(pair(220, n.1)); g.append(pair(230, n.2)) }
        _ = s.string()
        g.append(pair(70, s.data.bit()))
        _ = s.data.bit()
        let paths = s.data.bl()
        guard paths >= 0, paths < 1_000_000, !s.data.overflow else { return false }
        g.append(pair(91, paths))
        for _ in 0..<paths {
            let flags = s.data.bl()
            g.append(pair(92, flags))
            if flags & 2 == 0 {
                let edges = s.data.bl()
                guard edges >= 0, edges < 5_000_000 else { return false }
                g.append(pair(93, edges))
                for _ in 0..<edges {
                    let kind = Int(s.data.rc())
                    g.append(pair(72, kind))
                    switch kind {
                    case 1:
                        let a = s.data.rd2(), b = s.data.rd2()
                        g += [pair(10, a.0), pair(20, a.1), pair(11, b.0), pair(21, b.1)]
                    case 2:
                        let c = s.data.rd2()
                        g += [pair(10, c.0), pair(20, c.1), pair(40, s.data.bd())]
                        g += [pair(50, degrees(s.data.bd())), pair(51, degrees(s.data.bd())), pair(73, s.data.bit())]
                    case 3:
                        let c = s.data.rd2(), m = s.data.rd2()
                        g += [pair(10, c.0), pair(20, c.1), pair(11, m.0), pair(21, m.1), pair(40, s.data.bd())]
                        g += [pair(50, degrees(s.data.bd())), pair(51, degrees(s.data.bd())), pair(73, s.data.bit())]
                    case 4:
                        _ = s.data.bl()
                        let rational = s.data.bit() == 1
                        _ = s.data.bit()
                        let knots = s.data.bl(), controls = s.data.bl()
                        guard knots >= 0, knots < 1_000_000, controls >= 0, controls < 1_000_000 else { return false }
                        for _ in 0..<knots { _ = s.data.bd() }
                        for _ in 0..<controls {
                            let p = s.data.rd2()
                            g += [pair(10, p.0), pair(20, p.1)]
                            if rational { _ = s.data.bd() }
                        }
                        if v.atLeast(.r2010) {
                            let fits = s.data.bl()
                            guard fits >= 0, fits < 1_000_000 else { return false }
                            for _ in 0..<fits { let p = s.data.rd2(); g += [pair(11, p.0), pair(21, p.1)] }
                            if fits > 0 { _ = s.data.rd2(); _ = s.data.rd2() }
                        }
                    default:
                        return false
                    }
                    if s.data.overflow { return false }
                }
            } else {
                let bulges = s.data.bit() == 1
                g.append(pair(72, bulges ? 1 : 0))
                g.append(pair(73, s.data.bit()))
                let count = s.data.bl()
                guard count >= 0, count < 5_000_000 else { return false }
                g.append(pair(93, count))
                for _ in 0..<count {
                    let p = s.data.rd2()
                    g += [pair(10, p.0), pair(20, p.1)]
                    if bulges { let b = s.data.bd(); if b != 0 { g.append(pair(42, b)) } }
                }
            }
            g.append(pair(97, s.data.bl()))
            if s.data.overflow { return false }
        }
        return true
    }

    // MARK: Putting the drawing together

    /// Names the layers and blocks, hangs vertices and attributes on their
    /// owners, and sorts the entities into model space and the blocks.
    /// Returns model space; the blocks and layers go into the context.
    static func assemble(_ d: Drawing, into ctx: DXFReader.Context) -> [DXFReader.Raw] {
        for l in d.layers.values.sorted(by: { $0.name.lowercased() < $1.name.lowercased() }) {
            ctx.result.layers.append(Layer(name: l.name, color: max(1, min(255, l.color)), isOn: l.isOn, isFrozen: l.isFrozen, isLocked: l.isLocked))
        }
        let modelSpace = d.blocks.values.first { $0.name.uppercased() == "*MODEL_SPACE" }?.handle
        let paperSpaces = Set(d.blocks.values.filter { $0.name.uppercased().hasPrefix("*PAPER_SPACE") }.map(\.handle))

        // Anonymous blocks share a name in the block table ("*U", "*X": AutoCAD numbers them when it loads the
        // drawing), and an insert names its block by handle. Blocks that share a name are told apart by handle here.
        var sharing: [String: Int] = [:]
        for b in d.blocks.values { sharing[b.name.uppercased(), default: 0] += 1 }
        func blockName(_ b: BlockRecord) -> String { (sharing[b.name.uppercased()] ?? 0) > 1 ? b.name + String(b.handle, radix: 16, uppercase: true) : b.name }

        /// The vertices of a polyline or attributes of an insert, in order.
        func childrenOf(_ e: Entity) -> [Entity] {
            if !e.children.isEmpty { return e.children.compactMap { d.entities[$0] } }
            guard var at = e.firstChild, let last = e.lastChild, at != 0 else { return [] }
            var out: [Entity] = []
            for _ in 0..<5_000_000 {
                guard let child = d.entities[at] else { break }
                out.append(child)
                if at == last { break }
                at = child.next ?? at + 1
            }
            return out
        }

        func raw(_ e: Entity, paper: Bool) -> DXFReader.Raw {
            var g = e.groups
            g.append(pair(8, d.layers[e.layer]?.name ?? "0"))
            if e.color != 256 { g.append(pair(62, e.color)) }
            if paper { g.append(pair(67, 1)) }
            if let b = e.block, let record = d.blocks[b] { g.append(pair(2, blockName(record))) }
            var r = DXFReader.Raw(type: e.type, groups: g)
            if e.type == "POLYLINE" || e.type == "INSERT" {
                r.children = childrenOf(e).filter { !$0.invisible && ($0.type == "VERTEX" || $0.type == "ATTRIB") }.map { raw($0, paper: paper) }
            }
            return r
        }

        var model: [DXFReader.Raw] = []
        var inBlock: [UInt64: [DXFReader.Raw]] = [:]
        let parts: Set<String> = ["VERTEX", "ATTRIB", "SEQEND", "BLOCK", "ENDBLK"]
        for h in d.order {
            guard let e = d.entities[h], !e.invisible, !parts.contains(e.type) else { continue }
            switch e.mode {
            case 2: model.append(raw(e, paper: false))
            case 1: continue
            default:
                if e.owner == modelSpace { model.append(raw(e, paper: false)) }
                else if paperSpaces.contains(e.owner) { continue }
                else if d.blocks[e.owner] != nil { inBlock[e.owner, default: []].append(raw(e, paper: false)) }
            }
        }
        for b in d.blocks.values where b.handle != modelSpace && !paperSpaces.contains(b.handle) {
            ctx.blocks[blockName(b)] = DXFReader.Block(name: blockName(b), base: Point2D(x: b.base.0, y: b.base.1), flags: b.isXref ? 4 : 0, description: b.description, entities: inBlock[b.handle] ?? [])
        }
        return model
    }
}

/// Reads a CAD drawing whichever way it is stored: DWG (binary) or DXF.
public enum CADFileReader {
    public static let extensions = ["dwg", "dxf"]

    public static func isCAD(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// DWG files start with their version tag; DXF files never do.
    public static func isDWG(_ data: Data) -> Bool { DWGContainer.version(of: data) != nil }

    public static func read(url: URL, expandInserts: Bool = false) throws -> DXFReader.Result {
        try read(data: try Data(contentsOf: url), expandInserts: expandInserts)
    }

    public static func read(data: Data, expandInserts: Bool = false) throws -> DXFReader.Result {
        isDWG(data) ? try DWGReader.read(data: data, expandInserts: expandInserts) : try DXFReader.read(data: data, expandInserts: expandInserts)
    }

    /// What kind of file a result came from, for messages: "AutoCAD 2018 DWG", "DXF".
    public static func describe(_ data: Data) -> String {
        DWGContainer.version(of: data).map { "AutoCAD \($0.release) DWG" } ?? "DXF"
    }

    /// A new drawing holding a CAD file's layers, blocks, entities and 3D-face surfaces.
    public static func project(data: Data, name: String, defaultUnit: LinearUnit = .meter) throws -> (project: Project, result: DXFReader.Result) {
        let r = try read(data: data)
        var p = Project(name: name, linearUnit: r.unit ?? defaultUnit)
        p.layers = r.layers.isEmpty ? [Layer.zero()] : r.layers
        if !p.layers.contains(where: { $0.name == "0" }) { p.layers.insert(Layer.zero(), at: 0) }
        p.blocks = r.blocks
        p.entities = r.entities
        p.surfaces = r.surfaces
        return (p, r)
    }

    public static func project(url: URL, defaultUnit: LinearUnit = .meter) throws -> Project {
        try project(data: try Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent, defaultUnit: defaultUnit).project
    }
}
