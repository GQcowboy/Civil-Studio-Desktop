import Foundation

// Checking the DWG writer's assumptions against real drawings: every record
// description is read from a real file, must use the record up exactly, and
// must write the same bits back.

extension DWGValue {
    /// A compact form for dumps.
    var summary: String {
        switch self {
        case .int(let v): return String(v)
        case .real(let v): return String(v)
        case .text(let v): return "\"\(v)\""
        case .handle(let c, let v): return "h\(c):\(String(v, radix: 16))"
        case .list(let rows): return "[" + rows.prefix(12).map { "(" + $0.prefix(8).map(\.summary).joined(separator: " ") + ($0.count > 8 ? " …\($0.count)" : "") + ")" }.joined(separator: " ") + (rows.count > 12 ? " …\(rows.count)" : "") + "]"
        }
    }
}

extension DWGSchema {
    /// A record's values in field order, leaving out zeros, for dumps.
    func dump(_ v: [String: DWGValue]) -> String {
        var out: [String] = []
        func walk(_ list: [(String, DWGField)]) {
            for (name, f) in list {
                if case .when(_, _, let inner) = f { walk(inner); continue }
                if case .mask(_, _, _, let inner) = f { walk(inner); continue }
                guard let value = v[name] else { continue }
                if value == .int(0) || value == .real(0) || value == .text("") || value == .list([]) { continue }
                out.append("\(name)=\(value.summary)")
            }
        }
        walk(fields)
        return out.joined(separator: " ")
    }
}

public enum DWGInspector {
    /// The header variables and the first objects of an AutoCAD 2000 drawing, as values (for choosing defaults).
    public static func dump(_ data: Data, objects limit: Int) -> [String] {
        let b = [UInt8](data)
        guard let c = try? DWGContainer(data: data), c.version == .r2000 else { return ["not an AutoCAD 2000 drawing"] }
        var out: [String] = []
        func hex(_ s: ArraySlice<UInt8>) -> String { s.map { String(format: "%02X", $0) }.joined(separator: " ") }
        let count = DWGContainer.le32(b, 0x15)
        var sections: [(Int, Int, Int)] = []
        var at = 0x19
        for _ in 0..<count { sections.append((Int(b[at]), DWGContainer.le32(b, at + 1), DWGContainer.le32(b, at + 5))); at += 9 }
        for n in [5, 3, 4] { if let s = sections.first(where: { $0.0 == n }) { out.append("section \(n): " + hex(b[s.1..<(s.1 + s.2)])) } }
        if let s = sections.first(where: { $0.0 == 1 }) {
            let size = DWGContainer.le32(b, s.1 + 16)
            var r = DWGBits(b, bit: (s.1 + 20) * 8, end: (s.1 + 20 + size) * 8)
            while r.remaining > 16, !r.overflow {
                let number = r.bs(), flags = r.bs(), app = r.tv(), cpp = r.tv(), dxf = r.tv(), zombie = r.bit(), item = r.bs()
                if !r.overflow { out.append("class \(number): flags \(flags) app \"\(app)\" cpp \"\(cpp)\" dxf \"\(dxf)\" zombie \(zombie) item \(String(item, radix: 16))") }
            }
            out.append("classes: \(size) bytes, \(r.remaining) bits left")
        }
        if let h = sections.first(where: { $0.0 == 0 }) {
            let size = DWGContainer.le32(b, h.1 + 16)
            var r = DWGBits(b, bit: (h.1 + 20) * 8, end: (h.1 + 20 + size) * 8)
            var none: DWGBits? = nil
            out.append("header: " + DWGSchema.header2000.dump(DWGSchema.header2000.read(&r, handles: &none)))
        }
        let classes = classNames(b, sections)
        for e in c.objectMap.prefix(limit) {
            guard let (head, reader) = DWGReader.head(c, at: e.offset) else { continue }
            let name = DWGReader.typeNames[head.type] ?? classes[head.type] ?? "class \(head.type)"
            guard let schema = DWGSchema.byType[head.type] ?? classes[head.type].flatMap({ DWGSchema.byClass[$0] }) else { out.append("\(String(e.handle, radix: 16)) \(name)"); continue }
            var d = reader
            d.end = head.handles
            let own = d.handle()
            let eed = d.bs()
            var h: DWGBits? = DWGBits(c.objectData, bit: head.handles, end: head.end)
            out.append("\(String(e.handle, radix: 16)) \(name) own h\(own.code):\(String(own.value, radix: 16))\(eed != 0 ? " EED" : ""): " + schema.dump(schema.read(&d, handles: &h)))
        }
        return out
    }


    /// The custom classes of an AutoCAD 2000 drawing: DXF name by type number.
    static func classNames(_ b: [UInt8], _ sections: [(Int, Int, Int)]) -> [Int: String] {
        guard let s = sections.first(where: { $0.0 == 1 }), s.1 + 20 <= b.count else { return [:] }
        let size = DWGContainer.le32(b, s.1 + 16)
        var r = DWGBits(b, bit: (s.1 + 20) * 8, end: (s.1 + 20 + size) * 8)
        var out: [Int: String] = [:]
        while r.remaining > 16, !r.overflow {
            let number = r.bs()
            _ = r.bs(); _ = r.tv(); _ = r.tv()
            let dxf = r.tv()
            _ = r.bit(); _ = r.bs()
            if !r.overflow { out[number] = dxf }
        }
        return out
    }


    /// Checks entity bodies on a drawing newer than AutoCAD 2000 (2004 to 2018): each is read with its
    /// description from where its shared start ends, must use the data up, and is written back bit for bit.
    public static func checkBodies(_ data: Data) -> [String] {
        guard let c = try? DWGContainer(data: data), c.version != .r2000 else { return ["not a drawing newer than AutoCAD 2000"] }
        let v = c.version
        var tally: [String: (ok: Int, left: Int, different: Int, skipped: Int)] = [:]
        var firstProblem: [String: String] = [:]
        for e in c.objectMap {
            guard let (head, reader) = DWGReader.head(c, at: e.offset), let schema = DWGSchema.body(head.type), let name = DWGReader.typeNames[head.type] else { continue }
            // Text sits in a stream of its own from 2007 on: the text entities are checked on 2004 drawings only.
            if v.atLeast(.r2007), [1, 2, 3].contains(head.type) { continue }
            var s = DWGReader.streams(c, head, reader)
            _ = s.data.handle()
            DWGReader.skipExtendedData(&s.data)
            if s.data.bit() == 1 { let size = v.atLeast(.r2010) ? Int(truncatingIfNeeded: s.data.bll()) : s.data.rl(); s.data.skipBytes(size) }
            _ = s.data.bits(2); _ = s.data.bl()
            if v.atLeast(.r2004) { _ = s.data.bit() }
            if v.atLeast(.r2013) { _ = s.data.bit() }
            if v.atLeast(.r2004) { _ = DWGReader.colorENC(&s.data) } else { _ = s.data.bit(); _ = s.data.bs() }
            _ = s.data.bd(); _ = s.data.bits(2); _ = s.data.bits(2)
            if v.atLeast(.r2007) { _ = s.data.bits(2); _ = s.data.rc() }
            if v.atLeast(.r2010) { _ = s.data.bits(3) }
            _ = s.data.bs(); _ = s.data.rc()
            var t = tally[name, default: (0, 0, 0, 0)]
            // 2010 and later number a lightweight polyline's vertices when a flag says so: not described.
            let start = s.data.pos
            var d = s.data
            var none: DWGBits? = nil
            let values = schema.read(&d, handles: &none)
            if head.type == 0x4D, (values["flags"]?.int ?? 0) & 1024 != 0 { t.skipped += 1; tally[name] = t; continue }
            let spare = v.atLeast(.r2007) ? 1 : 0
            if d.overflow || d.remaining != spare {
                t.left += 1
                if firstProblem[name] == nil { firstProblem[name] = "handle \(String(e.handle, radix: 16)): \(d.remaining) bits left\(d.overflow ? " (overflow)" : "")" }
            } else {
                var w = DWGBitWriter()
                var noHandles: DWGBitWriter? = nil
                schema.write(values, data: &w, handles: &noHandles)
                var same = w.count == d.pos - start
                if same { var o = DWGBits(c.objectData, bit: start, end: d.pos); var r = DWGBits(w.bytes, bit: 0, end: w.count); while o.remaining > 0 { if o.bit() != r.bit() { same = false; break } } }
                if same { t.ok += 1 } else { t.different += 1; if firstProblem[name] == nil { firstProblem[name] = "handle \(String(e.handle, radix: 16)): body \(d.pos - start) bits, rewritten \(w.count); " + schema.dump(values) } }
            }
            tally[name] = t
        }
        // The tables' control objects: is the count of records a long or a short? (They differ from 256 up.)
        var controls: [String] = []
        for e in c.objectMap {
            guard let (head, reader) = DWGReader.head(c, at: e.offset), [0x30, 0x32, 0x34, 0x38, 0x3C, 0x3E, 0x40, 0x42, 0x44, 0x46].contains(head.type) else { continue }
            var s = DWGReader.streams(c, head, reader)
            _ = s.data.handle()
            DWGReader.skipExtendedData(&s.data)
            _ = s.data.bl()
            if v.atLeast(.r2004) { _ = s.data.bit() }
            if v.atLeast(.r2013) { _ = s.data.bit() }
            var long = s.data, short = s.data
            let asLong = long.bl(), asShort = short.bs()
            if head.type == 0x44 { _ = long.rc(); _ = short.rc() }
            var handles = s.handles
            var count = 0
            while handles.remaining >= 8, !handles.overflow { _ = handles.handle(); count += 1 }
            controls.append("  control \(DWGReader.typeNames[head.type] ?? String(head.type)): as a long \(asLong) leaving \(long.remaining) bits, as a short \(asShort) leaving \(short.remaining) bits; \(count) handles")
        }
        return controls + tally.sorted { $0.key < $1.key }.map { name, t in
            "  \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) exact \(t.ok), data left \(t.left), handles left 0, rewritten differently \(t.different), with extended data \(t.skipped)" + (firstProblem[name].map { "   [\($0)]" } ?? "")
        }
    }

    /// Checks a real AutoCAD 2000 drawing against what the writer assumes: the header checksum, the
    /// sentinels, and the checksum after every object. Returns what it found, line by line.
    public static func check(_ data: Data) -> [String] {
        let b = [UInt8](data)
        guard b.count > 0x100, String(bytes: b.prefix(6), encoding: .ascii) == "AC1015" else { return ["not an AutoCAD 2000 drawing"] }
        var out: [String] = []
        func hex(_ s: ArraySlice<UInt8>) -> String { s.map { String(format: "%02X", $0) }.joined(separator: " ") }
        out.append("bytes 6..0x18: " + hex(b[6..<0x19]))
        let count = DWGContainer.le32(b, 0x15)
        var at = 0x19
        var sections: [(Int, Int, Int)] = []
        for _ in 0..<count { sections.append((Int(b[at]), DWGContainer.le32(b, at + 1), DWGContainer.le32(b, at + 5))); at += 9 }
        out.append("sections: " + sections.map { "\($0.0)@\(String($0.1, radix: 16))+\($0.2)" }.joined(separator: " "))
        let stored = Int(b[at]) | Int(b[at + 1]) << 8
        let plain = DWGChecksum.crc(b[0..<at], seed: 0)
        out.append(String(format: "header crc stored %04X, computed %04X, xor %04X", stored, plain, Int(plain) ^ stored))
        out.append("header end sentinel: " + hex(b[(at + 2)..<(at + 18)]))
        // Each section's first 16 bytes and how it ends.
        for s in sections where s.1 > 0 && s.1 + s.2 <= b.count {
            let body = b[s.1..<(s.1 + s.2)]
            out.append("section \(s.0): starts " + hex(body.prefix(20)) + " … ends " + hex(body.suffix(18)))
        }
        // The header variables: the field list must use the section up, and its handles must point at the right objects.
        if let h = sections.first(where: { $0.0 == 0 }), let c = try? DWGContainer(data: data) {
            let size = DWGContainer.le32(b, h.1 + 16)
            var r = DWGBits(b, bit: (h.1 + 20) * 8, end: (h.1 + 20 + size) * 8)
            var none: DWGBits? = nil
            let v = DWGSchema.header2000.read(&r, handles: &none)
            let types = Dictionary(DWGReader.objectTypes(c).map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
            func kind(_ name: String) -> String { let id = v[name]?.handleValue ?? 0; return id == 0 ? "null" : (types[id] ?? "MISSING(\(String(id, radix: 16)))") }
            out.append("header: \(size) bytes, \(r.remaining) bits left\(r.overflow ? " OVERFLOW" : ""); HANDSEED \(String(v["HANDSEED"]?.handleValue ?? 0, radix: 16)), INSUNITS \(v["INSUNITS"]?.int ?? -1), LTSCALE \(v["LTSCALE"]?.real ?? -1), MENUNAME \"\(v["MENUNAME"]?.text ?? "")\"")
            out.append("  " + ["CLAYER", "TEXTSTYLE", "CELTYPE", "DIMSTYLE", "CMLSTYLE", "BLOCK_CONTROL", "LAYER_CONTROL", "VP_ENT_HDR_CONTROL", "DICTIONARY_ACAD_GROUP", "DICTIONARY_NAMED_OBJECTS", "DICTIONARY_LAYOUTS", "DICTIONARY_PLOTSTYLES", "BLOCK_RECORD_PAPER_SPACE", "BLOCK_RECORD_MODEL_SPACE", "LTYPE_BYLAYER", "LTYPE_CONTINUOUS"].map { "\($0)→\(kind($0))" }.joined(separator: " "))
            // Written back, it should be the same bits.
            var w = DWGBitWriter()
            var noHandles: DWGBitWriter? = nil
            DWGSchema.header2000.write(v, data: &w, handles: &noHandles)
            let original = Array(b[(h.1 + 20)..<(h.1 + 20 + size)])
            let same = zip(w.bytes, original).prefix { $0 == $1 }.count
            out.append("  written back: \(w.count) bits; first \(same) of \(original.count) bytes identical; trailing \((1...4).map { String(v["trailing\($0)"]?.int ?? -1) }.joined(separator: ",")); last bytes " + hex(original.suffix(11)))
        }
        // Objects the writer makes: each one read with its description, which must use it up exactly, and written back.
        if let c = try? DWGContainer(data: data) {
            let classes = classNames(b, sections)
            var tally: [String: (ok: Int, dataLeft: Int, handleLeft: Int, different: Int, skipped: Int)] = [:]
            var firstProblem: [String: String] = [:]
            for e in c.objectMap {
                guard let (head, reader) = DWGReader.head(c, at: e.offset) else { continue }
                let name = DWGReader.typeNames[head.type] ?? classes[head.type] ?? "class \(head.type)"
                guard let schema = DWGSchema.byType[head.type] ?? classes[head.type].flatMap({ DWGSchema.byClass[$0] }) else { continue }
                var d = reader
                d.end = head.handles
                _ = d.handle()
                // Extended data is not described: objects carrying it are left out of the check.
                let eedStart = d.pos
                if d.bs() != 0 { tally[name, default: (0, 0, 0, 0, 0)].skipped += 1; continue }
                _ = eedStart
                let dataStart = d.pos
                var h: DWGBits? = DWGBits(c.objectData, bit: head.handles, end: head.end)
                let v = schema.read(&d, handles: &h)
                var t = tally[name, default: (0, 0, 0, 0, 0)]
                let dataLeft = d.remaining, handleLeft = h?.remaining ?? 0
                if d.overflow || dataLeft != 0 { t.dataLeft += 1; if firstProblem[name] == nil { firstProblem[name] = "handle \(String(e.handle, radix: 16)): \(dataLeft) data bits left\(d.overflow ? " (overflow)" : "")" } }
                else if h?.overflow == true || handleLeft >= 8 { t.handleLeft += 1; if firstProblem[name] == nil { firstProblem[name] = "handle \(String(e.handle, radix: 16)): \(handleLeft) handle bits left" } }
                else {
                    var wd = DWGBitWriter()
                    var wh: DWGBitWriter? = DWGBitWriter()
                    schema.write(v, data: &wd, handles: &wh)
                    let original = DWGBits(c.objectData, bit: dataStart, end: head.handles)
                    var same = wd.count == head.handles - dataStart
                    if same { var o = original; var w = DWGBits(wd.bytes, bit: 0, end: wd.count); while o.remaining > 0 { if o.bit() != w.bit() { same = false; break } } }
                    if same, let wh { var o = DWGBits(c.objectData, bit: head.handles, end: head.handles + wh.count); var w = DWGBits(wh.bytes, bit: 0, end: wh.count); while w.remaining > 0 { if o.bit() != w.bit() { same = false; break } } }
                    if same { t.ok += 1 } else {
                        t.different += 1
                        if firstProblem[name] == nil {
                            var o = original, w = DWGBits(wd.bytes, bit: 0, end: wd.count)
                            var at = 0
                            while o.remaining > 0, w.remaining > 0, o.bit() == w.bit() { at += 1 }
                            firstProblem[name] = "handle \(String(e.handle, radix: 16)): written back differently: data \(head.handles - dataStart) bits, rewritten \(wd.count), first difference at bit \(at); " + schema.dump(v)
                        }
                    }
                }
                tally[name] = t
            }
            for (name, t) in tally.sorted(by: { $0.key < $1.key }) {
                out.append("  \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) exact \(t.ok), data left \(t.dataLeft), handles left \(t.handleLeft), rewritten differently \(t.different), with extended data \(t.skipped)" + (firstProblem[name].map { "   [\($0)]" } ?? ""))
            }
        }
        // Objects: the checksum after each.
        if let c = try? DWGContainer(data: data) {
            var good = 0, bad = 0
            var lowest = Int.max, highest = 0
            for e in c.objectMap {
                var r = DWGBits(b, bit: e.offset * 8)
                let size = r.ms()
                let start = r.pos / 8
                guard start + size + 2 <= b.count else { bad += 1; continue }
                let stored = Int(b[start + size]) | Int(b[start + size + 1]) << 8
                if Int(DWGChecksum.crc(b[e.offset..<(start + size)], seed: 0xC0C1)) == stored { good += 1 } else { bad += 1 }
                lowest = min(lowest, e.offset); highest = max(highest, start + size + 2)
            }
            out.append("object checksums: \(good) match, \(bad) do not; objects span \(String(lowest, radix: 16))..\(String(highest, radix: 16)) of \(String(b.count, radix: 16))")
            // What follows the object map.
            if let map = sections.first(where: { $0.0 == 2 }) {
                let after = map.1 + map.2
                out.append("after the object map (\(String(after, radix: 16))): " + hex(b[after..<min(after + 48, b.count)]))
            }
            let seeker = DWGContainer.le32(b, 0x0D)
            if seeker > 0, seeker + 40 <= b.count { out.append("at the image seeker (\(String(seeker, radix: 16))): " + hex(b[seeker..<(seeker + 40)])) }
        }
        return out
    }
}
