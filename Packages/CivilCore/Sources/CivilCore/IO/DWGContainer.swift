import Foundation

// The DWG file as a container: which version it is, and its sections (the
// object map and the object data are the ones the reader needs). R2000 files
// (AC1015) keep their sections at plain file offsets. R2004 through R2018
// files (AC1018, AC1024, AC1027, AC1032) keep them as compressed pages behind
// an encrypted header: a page map says where each page is, a section map
// says which pages make up each named section. Written from the published
// description of the format (the Open Design Specification for .dwg files);
// no code from other DWG libraries is used.

public enum DWGVersion: String, Sendable, CaseIterable {
    case r13 = "AC1012", r14 = "AC1014", r2000 = "AC1015", r2004 = "AC1018", r2007 = "AC1021", r2010 = "AC1024", r2013 = "AC1027", r2018 = "AC1032"

    /// The AutoCAD release that writes it.
    public var release: String {
        switch self {
        case .r13: return "R13"
        case .r14: return "R14"
        case .r2000: return "2000"
        case .r2004: return "2004"
        case .r2007: return "2007"
        case .r2010: return "2010"
        case .r2013: return "2013"
        case .r2018: return "2018"
        }
    }

    var order: Int { DWGVersion.allCases.firstIndex(of: self)! }
    func atLeast(_ v: DWGVersion) -> Bool { order >= v.order }
    /// Versions this reader can open.
    public var isReadable: Bool { self == .r2000 || self == .r2004 || self == .r2010 || self == .r2013 || self == .r2018 }
}

public struct DWGError: Error, CustomStringConvertible, Sendable {
    public var description: String
    public init(_ description: String) { self.description = description }
}

/// Reads bit-packed DWG data: bits are taken most significant first, and
/// multi-byte values are little-endian wherever they start.
struct DWGBits {
    let bytes: [UInt8]
    /// Position in bits.
    var pos: Int
    /// The first bit that may not be read.
    var end: Int
    /// Set when something was read past the end (zeros are returned).
    var overflow = false

    init(_ bytes: [UInt8], bit: Int = 0, end: Int? = nil) {
        self.bytes = bytes; pos = bit; self.end = min(end ?? bytes.count * 8, bytes.count * 8)
    }

    var remaining: Int { end - pos }

    mutating func bit() -> Int {
        guard pos < end else { overflow = true; return 0 }
        let v = Int(bytes[pos >> 3] >> UInt8(7 - (pos & 7))) & 1
        pos += 1
        return v
    }

    mutating func bits(_ n: Int) -> Int {
        var v = 0
        for _ in 0..<n { v = v << 1 | bit() }
        return v
    }

    /// RC: one byte, wherever the bit position is.
    mutating func rc() -> UInt8 {
        guard pos + 8 <= end else { overflow = true; pos = end; return 0 }
        let i = pos >> 3, s = pos & 7
        pos += 8
        if s == 0 { return bytes[i] }
        return bytes[i] << UInt8(s) | bytes[i + 1] >> UInt8(8 - s)
    }

    mutating func skipBytes(_ n: Int) {
        if pos + n * 8 > end { overflow = true; pos = end } else { pos += n * 8 }
    }

    /// RS: 16 bits, little-endian.
    mutating func rs() -> Int { let a = Int(rc()), b = Int(rc()); return a | b << 8 }
    /// RL: 32 bits, little-endian.
    mutating func rl() -> Int { let a = rs(), b = rs(); return a | b << 16 }
    mutating func rll() -> UInt64 { let a = UInt64(rl()), b = UInt64(rl()); return a | b << 32 }
    /// RD: a double.
    mutating func rd() -> Double {
        var raw: UInt64 = 0
        for k in 0..<8 { raw |= UInt64(rc()) << UInt64(8 * k) }
        return Double(bitPattern: raw)
    }

    /// BS: a short behind a two-bit code (a full short, one byte, 0 or 256).
    mutating func bs() -> Int {
        switch bits(2) {
        case 0: return rs()
        case 1: return Int(rc())
        case 2: return 0
        default: return 256
        }
    }

    /// BL: a long behind a two-bit code (a full long, one byte or 0).
    mutating func bl() -> Int {
        switch bits(2) {
        case 0: return rl()
        case 1: return Int(rc())
        default: return 0
        }
    }

    /// BLL: a three-bit byte count, then that many bytes, least significant first.
    mutating func bll() -> UInt64 {
        let n = bits(3)
        var v: UInt64 = 0
        for k in 0..<n { v |= UInt64(rc()) << UInt64(8 * k) }
        return v
    }

    /// BD: a double behind a two-bit code (a full double, 1.0 or 0.0).
    mutating func bd() -> Double {
        switch bits(2) {
        case 0: return rd()
        case 1: return 1
        default: return 0
        }
    }

    mutating func bd3() -> (Double, Double, Double) { let x = bd(), y = bd(), z = bd(); return (x, y, z) }
    mutating func rd2() -> (Double, Double) { let x = rd(), y = rd(); return (x, y) }

    /// DD: a double stored as a patch over a default.
    mutating func dd(_ def: Double) -> Double {
        switch bits(2) {
        case 0: return def
        case 3: return rd()
        case 1:
            var raw = def.bitPattern & 0xFFFF_FFFF_0000_0000
            for k in 0..<4 { raw |= UInt64(rc()) << UInt64(8 * k) }
            return Double(bitPattern: raw)
        default:
            var raw = def.bitPattern & 0xFFFF_0000_0000_0000
            raw |= UInt64(rc()) << 32
            raw |= UInt64(rc()) << 40
            for k in 0..<4 { raw |= UInt64(rc()) << UInt64(8 * k) }
            return Double(bitPattern: raw)
        }
    }

    /// BT: a thickness, usually 0 (one bit).
    mutating func bt() -> Double { bit() == 1 ? 0 : bd() }
    /// BE: an extrusion direction, usually +Z (one bit).
    mutating func be() -> (Double, Double, Double) { bit() == 1 ? (0, 0, 1) : bd3() }

    /// MC: a signed number in 7-bit groups, the sign in the last byte.
    mutating func mc() -> Int {
        var v = 0, shift = 0
        for _ in 0..<8 {
            let b = Int(rc())
            if b & 0x80 != 0 { v |= (b & 0x7F) << shift; shift += 7 }
            else { v |= (b & 0x3F) << shift; return b & 0x40 != 0 ? -v : v }
        }
        return v
    }

    /// The unsigned form of MC.
    mutating func umc() -> Int {
        var v = 0, shift = 0
        for _ in 0..<8 {
            let b = Int(rc())
            v |= (b & 0x7F) << shift
            shift += 7
            if b & 0x80 == 0 { break }
        }
        return v
    }

    /// MS: an unsigned number in 15-bit groups.
    mutating func ms() -> Int {
        var v = 0, shift = 0
        for _ in 0..<4 {
            let w = rs()
            v |= (w & 0x7FFF) << shift
            shift += 15
            if w & 0x8000 == 0 { break }
        }
        return v
    }

    /// H: a handle reference: a 4-bit code, a 4-bit byte count, then the value, most significant byte first.
    mutating func handle() -> (code: Int, value: UInt64) {
        let code = bits(4), count = bits(4)
        var v: UInt64 = 0
        for _ in 0..<min(count, 8) { v = v << 8 | UInt64(rc()) }
        return (code, v)
    }

    /// A handle reference resolved against the object that holds it.
    mutating func reference(from own: UInt64) -> UInt64 {
        let h = handle()
        switch h.code {
        case 6: return own &+ 1
        case 8: return own &- 1
        case 0xA: return own &+ h.value
        case 0xC: return own &- h.value
        default: return h.value
        }
    }

    /// TV: text in the drawing's code page, behind a BS length.
    mutating func tv() -> String {
        let n = bs()
        guard n > 0, n * 8 <= remaining else { if n > 0 { overflow = true }; return "" }
        var raw = [UInt8](); raw.reserveCapacity(n)
        for _ in 0..<n { raw.append(rc()) }
        while raw.last == 0 { raw.removeLast() }
        return DXFReader.unescapeUnicode(String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .windowsCP1252) ?? String(bytes: raw, encoding: .isoLatin1) ?? "")
    }

    /// TU: UTF-16 text behind a BS length (in characters).
    mutating func tu() -> String {
        let n = bs()
        guard n > 0, n * 16 <= remaining else { if n > 0 { overflow = true }; return "" }
        var units = [UInt16](); units.reserveCapacity(n)
        for _ in 0..<n { units.append(UInt16(rs())) }
        while units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
}

/// A DWG file opened as far as its sections.
public struct DWGContainer: Sendable {
    public var version: DWGVersion
    /// Handle and offset of every object, in file order.
    public var objectMap: [(handle: UInt64, offset: Int)]
    /// The bytes object offsets point into: the whole file (R2000) or the objects section.
    var objectData: [UInt8]
    /// The names and sizes of the sections found, for reporting.
    public var sections: [(name: String, size: Int)]

    public static func version(of data: Data) -> DWGVersion? {
        guard data.count >= 6, let tag = String(data: data.prefix(6), encoding: .ascii) else { return nil }
        return DWGVersion(rawValue: tag)
    }

    public init(data: Data) throws {
        guard data.count >= 0x80, let tag = String(data: data.prefix(6), encoding: .ascii), tag.hasPrefix("AC") else {
            throw DWGError("Not a DWG file: it does not start with an AutoCAD version tag.")
        }
        guard let v = DWGVersion(rawValue: tag) else { throw DWGError("DWG version \(tag) is not known to this reader.") }
        guard v.isReadable else {
            let how = v == .r2007 ? "AutoCAD 2007 drawings use a different file layout that is not read yet" : "drawings older than AutoCAD 2000 are not read"
            throw DWGError("This is an AutoCAD \(v.release) drawing (\(tag)): \(how). Save it as AutoCAD 2018, 2013, 2010, 2004 or 2000 DWG, or as DXF.")
        }
        version = v
        let bytes = [UInt8](data)
        if v == .r2000 {
            (objectMap, sections) = try DWGContainer.readR2000(bytes)
            objectData = bytes
        } else {
            let found = try DWGContainer.readR2004(bytes)
            sections = found.map { ($0.key, $0.value.count) }.sorted { $0.0 < $1.0 }
            guard let handles = found["AcDb:Handles"], let objects = found["AcDb:AcDbObjects"] else { throw DWGError("The drawing has no object sections (AcDb:Handles, AcDb:AcDbObjects).") }
            objectMap = DWGContainer.objectMap(handles, from: 0)
            objectData = objects
        }
        guard !objectMap.isEmpty else { throw DWGError("The drawing's object map is empty.") }
    }

    // MARK: Object map

    /// The object map: runs of (handle step, offset step) pairs, each run behind a big-endian size.
    static func objectMap(_ b: [UInt8], from start: Int) -> [(handle: UInt64, offset: Int)] {
        var out: [(handle: UInt64, offset: Int)] = []
        var at = start
        while at + 2 <= b.count {
            let size = Int(b[at]) << 8 | Int(b[at + 1])
            guard size > 2, at + size <= b.count else { break }
            var r = DWGBits(b, bit: (at + 2) * 8, end: (at + size) * 8)
            var handle: UInt64 = 0
            var offset = 0
            while r.remaining >= 16 {
                handle = handle &+ UInt64(r.umc())
                offset += r.mc()
                if r.overflow { break }
                out.append((handle, offset))
            }
            at += size + 2   // the run, then its CRC
        }
        return out
    }

    // MARK: R2000

    static func readR2000(_ b: [UInt8]) throws -> ([(handle: UInt64, offset: Int)], [(name: String, size: Int)]) {
        var r = DWGBits(b, bit: 0x15 * 8)
        let count = r.rl()
        guard count > 0, count < 16 else { throw DWGError("The drawing's section table is damaged.") }
        var map: [(handle: UInt64, offset: Int)] = []
        var sections: [(name: String, size: Int)] = []
        let names = ["Header", "Classes", "Object map", "Unknown", "Template", "Aux header"]
        for _ in 0..<count {
            let number = Int(r.rc()), seek = r.rl(), size = r.rl()
            sections.append((number < names.count ? names[number] : "Section \(number)", size))
            if number == 2 {
                guard seek > 0, seek + size <= b.count else { throw DWGError("The drawing's object map is outside the file.") }
                map = objectMap(Array(b[seek..<(seek + size)]), from: 0)
            }
        }
        return (map, sections)
    }

    // MARK: R2004 to R2018

    static func le32(_ b: [UInt8], _ at: Int) -> Int {
        guard at >= 0, at + 4 <= b.count else { return 0 }
        return Int(b[at]) | Int(b[at + 1]) << 8 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 24
    }
    static func le64(_ b: [UInt8], _ at: Int) -> Int { le32(b, at) | le32(b, at + 4) << 32 }

    /// The named sections of an R2004-style file, each put back together from its pages.
    static func readR2004(_ b: [UInt8]) throws -> [String: [UInt8]] {
        // The header at 0x80 is XORed with a fixed pseudo-random byte stream.
        guard b.count >= 0x100 else { throw DWGError("The drawing is too short to hold its header.") }
        var head = [UInt8](repeating: 0, count: 0x6C)
        var seed: UInt32 = 1
        for i in 0..<0x6C {
            seed = seed &* 0x343FD &+ 0x269EC3
            head[i] = b[0x80 + i] ^ UInt8(truncatingIfNeeded: seed >> 16)
        }
        guard String(bytes: head.prefix(11), encoding: .ascii) == "AcFssFcAJMB" else { throw DWGError("The drawing's header could not be read (it may be damaged or password protected).") }
        let pageMapAddress = le64(head, 0x54) + 0x100
        let sectionMapID = le32(head, 0x5C)

        // The page map: where every page of the file starts.
        let pageMap = try systemPage(b, at: pageMapAddress, type: 0x4163_0E3B, what: "page map")
        var pages: [Int: Int] = [:]   // page number → file address
        var address = 0x100
        var i = 0
        while i + 8 <= pageMap.count {
            let number = Int(Int32(truncatingIfNeeded: le32(pageMap, i))), size = le32(pageMap, i + 4)
            i += 8
            if number >= 0 { pages[number] = address } else { i += 16 }   // a gap carries four more values
            address += size
        }

        // The section map: the named sections and the pages that hold them.
        guard let mapAddress = pages[sectionMapID] else { throw DWGError("The drawing's section map is missing.") }
        let map = try systemPage(b, at: mapAddress, type: 0x4163_003B, what: "section map")
        let count = le32(map, 0)
        var out: [String: [UInt8]] = [:]
        var at = 0x14
        for _ in 0..<count {
            guard at + 0x60 <= map.count else { break }
            let size = le64(map, at), pageCount = le32(map, at + 0x08), maxSize = le32(map, at + 0x0C), compressed = le32(map, at + 0x14)
            let nameBytes = map[(at + 0x20)..<(at + 0x60)].prefix { $0 != 0 }
            let name = String(bytes: nameBytes, encoding: .ascii) ?? ""
            at += 0x60
            var parts: [(page: Int, dataSize: Int, start: Int)] = []
            for _ in 0..<pageCount {
                guard at + 16 <= map.count else { break }
                parts.append((le32(map, at), le32(map, at + 4), le64(map, at + 8)))
                at += 16
            }
            // Only the sections the reader uses are unpacked.
            guard ["AcDb:Handles", "AcDb:AcDbObjects", "AcDb:Classes", "AcDb:Header"].contains(name), size >= 0, size < 2_000_000_000 else { continue }
            var whole = [UInt8](repeating: 0, count: size)
            for part in parts {
                guard let pageAddress = pages[part.page], pageAddress + 32 <= b.count else { continue }
                // Each data page has a 32-byte header XORed with a mask made from its address.
                let mask = UInt32(truncatingIfNeeded: 0x4164_536B ^ pageAddress)
                func field(_ k: Int) -> Int { Int(UInt32(truncatingIfNeeded: le32(b, pageAddress + 4 * k)) ^ mask) }
                guard field(0) == 0x4163_043B else { continue }
                let dataSize = field(2)
                let from = pageAddress + 32
                guard part.start >= 0, part.start <= size, from + dataSize <= b.count else { continue }
                let room = min(maxSize, size - part.start)
                let chunk = compressed == 2 ? decompress(b, from: from, length: dataSize, expecting: room) : Array(b[from..<(from + min(dataSize, room))])
                let n = min(chunk.count, room)
                if n > 0 { whole.replaceSubrange(part.start..<(part.start + n), with: chunk[0..<n]) }
            }
            out[name] = whole
        }
        return out
    }

    /// A system page (the page map or the section map): a 20-byte header, then compressed data.
    static func systemPage(_ b: [UInt8], at: Int, type: Int, what: String) throws -> [UInt8] {
        guard at > 0, at + 20 <= b.count, le32(b, at) == type else { throw DWGError("The drawing's \(what) is not where its header says.") }
        let size = le32(b, at + 4), compressedSize = le32(b, at + 8), kind = le32(b, at + 12)
        guard size >= 0, size < 500_000_000, at + 20 + compressedSize <= b.count else { throw DWGError("The drawing's \(what) is damaged.") }
        return kind == 2 ? decompress(b, from: at + 20, length: compressedSize, expecting: size) : Array(b[(at + 20)..<(at + 20 + min(size, compressedSize))])
    }

    /// Unpacks a page: runs of literal bytes between copies of bytes already
    /// written, each copy given as a length and a distance back.
    static func decompress(_ b: [UInt8], from: Int, length: Int, expecting: Int) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(expecting)
        var i = from
        let end = min(from + length, b.count)
        func next() -> Int { guard i < end else { i += 1; return 0 }; defer { i += 1 }; return Int(b[i]) }
        func literals(_ n: Int) { for _ in 0..<n where i < end { out.append(b[i]); i += 1 } }
        /// A literal run's length, or the opcode met instead when there is no run.
        func literalLength() -> (count: Int, opcode: Int?) {
            var byte = next()
            if byte >= 0x10 { return (0, byte) }
            var total = byte
            if byte == 0 {
                total = 0x0F
                byte = next()
                while byte == 0, i < end { total += 0xFF; byte = next() }
                total += byte
            }
            return (total + 3, nil)
        }
        func longLength() -> Int {
            var byte = next()
            guard byte == 0 else { return byte }
            var total = 0xFF
            byte = next()
            while byte == 0, i < end { total += 0xFF; byte = next() }
            return total + byte
        }
        var opcode: Int
        let first = literalLength()
        if let op = first.opcode { opcode = op } else { literals(first.count); opcode = next() }
        while i <= end, out.count < expecting {
            var count = 0, distance = 0, tail = 0
            if opcode >= 0x40 {
                count = ((opcode & 0xF0) >> 4) - 1
                let second = next()
                distance = (second << 2 | (opcode & 0x0C) >> 2) + 1
                tail = opcode & 3
            } else if opcode >= 0x20 {
                count = opcode == 0x20 ? longLength() + 0x21 : opcode - 0x1E
                let b0 = next(), b1 = next()
                distance = (b0 >> 2 | b1 << 6) + 1
                tail = b0 & 3
            } else if opcode == 0x11 {
                break
            } else if opcode >= 0x10 {
                count = opcode & 7 == 0 ? longLength() + 9 : (opcode & 7) + 2
                let b0 = next(), b1 = next()
                distance = ((opcode & 8) << 11) + (b0 >> 2 | b1 << 6) + 0x4000
                tail = b0 & 3
            } else {
                break   // not an opcode: the page is damaged
            }
            guard distance <= out.count else { break }
            for _ in 0..<count { out.append(out[out.count - distance]) }
            if tail > 0 {
                literals(tail)
                opcode = next()
            } else {
                let run = literalLength()
                if let op = run.opcode { opcode = op } else { literals(run.count); opcode = next() }
            }
        }
        return out
    }
}
