import XCTest
@testable import CivilCore

final class DWGTests: XCTestCase {
    /// Packs bits most significant first, the way DWG data is stored.
    struct BitWriter {
        var bytes: [UInt8] = []
        var count = 0
        mutating func bit(_ b: Int) {
            if count % 8 == 0 { bytes.append(0) }
            if b != 0 { bytes[count / 8] |= UInt8(0x80 >> (count % 8)) }
            count += 1
        }
        mutating func bits(_ v: Int, _ n: Int) { for k in stride(from: n - 1, through: 0, by: -1) { bit((v >> k) & 1) } }
        mutating func byte(_ v: UInt8) { bits(Int(v), 8) }
        mutating func double(_ v: Double) { let raw = v.bitPattern; for k in 0..<8 { byte(UInt8(truncatingIfNeeded: raw >> UInt64(8 * k))) } }
    }

    func testBitCodes() {
        var w = BitWriter()
        w.bit(1)                                   // put everything off byte boundaries
        w.bits(0b10, 2)                            // BS 0
        w.bits(0b11, 2)                            // BS 256
        w.bits(0b01, 2); w.byte(200)               // BS 200
        w.bits(0b00, 2); w.byte(0x34); w.byte(0x12) // BS 0x1234
        w.bits(0b10, 2)                            // BL 0
        w.bits(0b01, 2); w.byte(7)                 // BL 7
        w.bits(0b00, 2); for b in [0x78, 0x56, 0x34, 0x12] as [UInt8] { w.byte(b) }   // BL 0x12345678
        w.bits(0b01, 2)                            // BD 1.0
        w.bits(0b10, 2)                            // BD 0.0
        w.bits(0b00, 2); w.double(-123.456)        // BD
        w.bit(1)                                   // BT 0
        w.bit(1)                                   // BE (0, 0, 1)
        w.bits(0b00, 2)                            // DD: the default
        w.bits(0b11, 2); w.double(42.5)            // DD: a full double
        var r = DWGBits(w.bytes)
        XCTAssertEqual(r.bit(), 1)
        XCTAssertEqual(r.bs(), 0); XCTAssertEqual(r.bs(), 256); XCTAssertEqual(r.bs(), 200); XCTAssertEqual(r.bs(), 0x1234)
        XCTAssertEqual(r.bl(), 0); XCTAssertEqual(r.bl(), 7); XCTAssertEqual(r.bl(), 0x12345678)
        XCTAssertEqual(r.bd(), 1); XCTAssertEqual(r.bd(), 0); XCTAssertEqual(r.bd(), -123.456)
        XCTAssertEqual(r.bt(), 0)
        let n = r.be(); XCTAssertEqual(n.2, 1); XCTAssertEqual(n.0, 0)
        XCTAssertEqual(r.dd(9.25), 9.25); XCTAssertEqual(r.dd(9.25), 42.5)
        XCTAssertFalse(r.overflow)
        // Reading past the end is flagged and gives zeros.
        _ = r.rd(); _ = r.rd()
        XCTAssertTrue(r.overflow)

        // A default double patched by four or six bytes keeps the rest of the default.
        let base = 1234.5678, near = 1234.5679
        var p = BitWriter()
        p.bits(0b01, 2); for k in 0..<4 { p.byte(UInt8(truncatingIfNeeded: near.bitPattern >> UInt64(8 * k))) }
        p.bits(0b10, 2); p.byte(UInt8(truncatingIfNeeded: near.bitPattern >> 32)); p.byte(UInt8(truncatingIfNeeded: near.bitPattern >> 40))
        for k in 0..<4 { p.byte(UInt8(truncatingIfNeeded: near.bitPattern >> UInt64(8 * k))) }
        var pr = DWGBits(p.bytes)
        XCTAssertEqual(pr.dd(base), near); XCTAssertEqual(pr.dd(base), near)
    }

    func testModularNumbersHandlesAndText() {
        // MC: 7 bits a byte, least significant group first, sign in the last byte.
        var r = DWGBits([0x05, 0x45, 0x80 | 0x12, 0x01, 0xFF, 0x7F])
        XCTAssertEqual(r.mc(), 5); XCTAssertEqual(r.mc(), -5); XCTAssertEqual(r.mc(), 0x12 | 1 << 7)
        XCTAssertEqual(r.umc(), 0x7F | 0x7F << 7)
        // MS: 15 bits a word.
        var m = DWGBits([0x34, 0x12, 0x01, 0x80, 0x02, 0x00])
        XCTAssertEqual(m.ms(), 0x1234); XCTAssertEqual(m.ms(), 1 | 2 << 15)
        // H: code, byte count, value; relative codes are taken from the holder's own handle.
        var h = DWGBits([0x52, 0x01, 0x2C, 0x60, 0x80, 0xA1, 0x03, 0xC1, 0x02])
        XCTAssertEqual(h.reference(from: 0x500), 0x12C)
        XCTAssertEqual(h.reference(from: 0x500), 0x501)
        XCTAssertEqual(h.reference(from: 0x500), 0x4FF)
        XCTAssertEqual(h.reference(from: 0x500), 0x503)
        XCTAssertEqual(h.reference(from: 0x500), 0x4FE)
        // TV: a length, then code page text; TU: a length, then UTF-16.
        var t = DWGBits([0b0100_0001, 0b0101_0010, 0b0001_0011, 0b0011_0000])   // BS 5 then "HELL…" shifted two bits
        XCTAssertEqual(t.bs(), 5)
        var w = BitWriter()
        w.bits(0b01, 2); w.byte(5); for c in "LAYER".utf8 { w.byte(c) }
        w.bits(0b01, 2); w.byte(2); for u in "Ω1".utf16 { w.byte(UInt8(u & 0xFF)); w.byte(UInt8(u >> 8)) }
        var s = DWGBits(w.bytes)
        XCTAssertEqual(s.tv(), "LAYER"); XCTAssertEqual(s.tu(), "Ω1")
    }

    func testPageDecompressionAndObjectMap() {
        // Five literal bytes, then a copy of four from five back, then the end marker.
        let packed: [UInt8] = [0x02] + Array("ABCDE".utf8) + [0x50, 0x01, 0x11]
        XCTAssertEqual(String(bytes: DWGContainer.decompress(packed, from: 0, length: packed.count, expecting: 9), encoding: .ascii), "ABCDEABCD")
        // A copy of three from three back with two literals carried in the opcode, then a copy with a two-byte distance.
        let more: [UInt8] = [0x01] + Array("WXYZ".utf8) + [0x4A, 0x00] + Array("!!".utf8) + [0x21, 0x20, 0x00, 0x11]
        let out = DWGContainer.decompress(more, from: 0, length: more.count, expecting: 64)
        XCTAssertEqual(String(bytes: out, encoding: .ascii), "WXYZXYZ!!WXY")
        // Damaged input stops instead of reading out of bounds.
        XCTAssertTrue(DWGContainer.decompress([0x50, 0x7F], from: 0, length: 2, expecting: 100).isEmpty)

        // The object map: a run of (handle step, offset step) pairs behind a big-endian size, then a CRC; an empty run ends it.
        let run: [UInt8] = [0x00, 0x08, 0x01, 0x40 | 0x00, 0x01, 0x30, 0x02, 0x10]
        let map = DWGContainer.objectMap(run + [0xAA, 0xBB, 0x00, 0x02, 0x00, 0x00], from: 0)
        XCTAssertEqual(map.count, 3)
        XCTAssertEqual(map.map(\.handle), [1, 2, 4]); XCTAssertEqual(map.map(\.offset), [0, 0x30, 0x40])
    }

    func testVersionsAndFilesThatAreNotDrawings() throws {
        func file(_ tag: String) -> Data { Data(tag.utf8) + Data(repeating: 0, count: 0x200) }
        XCTAssertEqual(DWGContainer.version(of: file("AC1032")), .r2018)
        XCTAssertTrue(CADFileReader.isDWG(file("AC1015"))); XCTAssertFalse(CADFileReader.isDWG(Data("  0\nSECTION\n".utf8)))
        XCTAssertEqual(CADFileReader.describe(file("AC1027")), "AutoCAD 2013 DWG"); XCTAssertEqual(CADFileReader.describe(Data("0\nEOF\n".utf8)), "DXF")
        for (tag, word) in [("AC1021", "2007"), ("AC1014", "R14")] {
            XCTAssertThrowsError(try DWGReader.read(data: file(tag))) { e in XCTAssertTrue("\(e)".contains(word), "\(e)") }
        }
        XCTAssertThrowsError(try DWGReader.read(data: file("AC1032")))   // a header that does not decrypt
        XCTAssertThrowsError(try DWGReader.read(data: file("AC1015")))   // no sections
        XCTAssertThrowsError(try DWGReader.read(data: Data("hello".utf8)))
        XCTAssertTrue(DWGVersion.r2018.isReadable); XCTAssertFalse(DWGVersion.r2007.isReadable)
        XCTAssertEqual(DWGReader.nearestIndex(rgb: 0xC2FF_0000), 1); XCTAssertEqual(DWGReader.nearestIndex(rgb: 0xC200_00F0), 5)
        XCTAssertNil(DWGReader.nearestIndex(rgb: 0xC300_0007))
        // A DXF still goes through the same door.
        let dxf = "  0\nSECTION\n  2\nENTITIES\n  0\nLINE\n  8\nA\n 10\n1\n 20\n2\n 11\n3\n 21\n4\n  0\nENDSEC\n  0\nEOF\n"
        let made = try CADFileReader.project(data: Data(dxf.utf8), name: "t", defaultUnit: .foot)
        XCTAssertEqual(made.project.entities.count, 1); XCTAssertEqual(made.project.linearUnit, .foot)
        XCTAssertTrue(made.project.layers.contains { $0.name == "0" })
    }

    /// Reads every drawing in a folder named by CIVILSTUDIO_DWG_SAMPLES: each must come in whole, with
    /// every entity on a layer of the drawing. Skipped when no folder is given (no DWG files are in the repo).
    func testSampleDrawingsReadCompletely() throws {
        guard let folder = ProcessInfo.processInfo.environment["CIVILSTUDIO_DWG_SAMPLES"] else { throw XCTSkip("Set CIVILSTUDIO_DWG_SAMPLES to a folder of DWG files to run this.") }
        let files = (try FileManager.default.contentsOfDirectory(atPath: folder)).filter { $0.lowercased().hasSuffix(".dwg") }
        XCTAssertFalse(files.isEmpty)
        var read = 0
        for name in files {
            let data = try Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name))
            guard let v = DWGContainer.version(of: data), v.isReadable else { continue }
            let c = try DWGContainer(data: data)
            let first = DWGReader.audit(c).first ?? ""
            XCTAssertTrue(first.contains(" 0 unreadable") && first.contains(" 0 with no layer found"), "\(name): \(first)")
            let r = try DWGReader.read(data: data)
            XCTAssertFalse(r.layers.isEmpty, name)
            read += 1
        }
        XCTAssertGreaterThan(read, 0)
    }

    /// Two anonymous blocks share the name "*U" in the block table; each insert must draw its own.
    func testAnonymousBlocksThatShareANameAreToldApart() {
        var d = DWGReader.Drawing(version: .r2018)
        d.layers[0x10] = DWGReader.LayerRecord(name: "0", color: 7, isOn: true, isFrozen: false, isLocked: false)
        d.blocks[0x1F] = DWGReader.BlockRecord(handle: 0x1F, name: "*Model_Space", base: (0, 0), isXref: false, description: "")
        d.blocks[0x40] = DWGReader.BlockRecord(handle: 0x40, name: "*U", base: (0, 0), isXref: false, description: "")
        d.blocks[0x50] = DWGReader.BlockRecord(handle: 0x50, name: "*U", base: (0, 0), isXref: false, description: "")
        func pairs(_ list: [(Int, Double)]) -> [DXFReader.Pair] { list.map { DXFReader.Pair(code: $0.0, value: String($0.1)) } }
        var circle = DWGReader.Entity(handle: 0x41, type: "CIRCLE", groups: pairs([(10, 0), (20, 0), (30, 0), (40, 2)]))
        circle.mode = 0; circle.owner = 0x40; circle.layer = 0x10
        var line = DWGReader.Entity(handle: 0x51, type: "LINE", groups: pairs([(10, 0), (20, 0), (30, 0), (11, 5), (21, 0), (31, 0)]))
        line.mode = 0; line.owner = 0x50; line.layer = 0x10
        var first = DWGReader.Entity(handle: 0x60, type: "INSERT", groups: pairs([(10, 100), (20, 0), (30, 0), (41, 1), (42, 1), (43, 1), (50, 0)]))
        first.layer = 0x10; first.block = 0x40
        var second = DWGReader.Entity(handle: 0x61, type: "INSERT", groups: pairs([(10, 200), (20, 0), (30, 0), (41, 1), (42, 1), (43, 1), (50, 0)]))
        second.layer = 0x10; second.block = 0x50
        for e in [circle, line, first, second] { d.entities[e.handle] = e; d.order.append(e.handle) }

        // Whatever order the block table comes in, the result is the same: a circle at 100 and a line from 200.
        for _ in 0..<8 {
            let ctx = DXFReader.Context()
            let result = DXFReader.finish(ctx, modelSpace: DWGReader.assemble(d, into: ctx), expandInserts: false)
            XCTAssertEqual(result.entities.map(\.geometry), [.circle(center: Point2D(x: 100, y: 0), radius: 2), .line(start: Point2D(x: 200, y: 0), end: Point2D(x: 205, y: 0))])
        }
    }
}
