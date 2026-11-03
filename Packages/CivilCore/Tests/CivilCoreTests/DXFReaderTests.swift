import XCTest
@testable import CivilCore

final class DXFReaderTests: XCTestCase {
    /// Pairs joined with CRLF, as AutoCAD writes them.
    func dxf(_ groups: [(Int, String)], newline: String = "\r\n") -> String {
        groups.map { String(format: "%3d", $0.0) + newline + $0.1 }.joined(separator: newline) + newline
    }

    func testCRLFAndCROnlyLineEndings() throws {
        let groups: [(Int, String)] = [(0, "SECTION"), (2, "ENTITIES"), (0, "LINE"), (8, "A"), (10, "1"), (20, "2"), (30, "0"), (11, "3"), (21, "4"), (31, "0"), (0, "ENDSEC"), (0, "EOF")]
        for nl in ["\r\n", "\n", "\r"] {
            let r = try DXFReader.read(text: dxf(groups, newline: nl))
            XCTAssertEqual(r.entities.count, 1, "newline \(nl.debugDescription)")
            guard case .line(let a, let b) = r.entities[0].geometry else { return XCTFail() }
            XCTAssertEqual(a.x, 1); XCTAssertEqual(b.y, 4)
        }
    }

    func testWindows1252Bytes() throws {
        let text = dxf([(0, "SECTION"), (2, "ENTITIES"), (0, "TEXT"), (8, "0"), (10, "0"), (20, "0"), (40, "2"), (1, "Caf\u{E9} 5\u{B0}"), (0, "ENDSEC"), (0, "EOF")])
        let data = text.data(using: .windowsCP1252)!
        XCTAssertNil(String(data: data, encoding: .utf8))
        let r = try DXFReader.read(data: data)
        guard case .text(_, _, _, let s) = r.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(s, "Café 5°")
    }

    func testBlocksInsertsAndDimensions() throws {
        var g: [(Int, String)] = [(0, "SECTION"), (2, "BLOCKS")]
        g += [(0, "BLOCK"), (8, "0"), (2, "SQ"), (10, "0"), (20, "0"), (0, "LINE"), (8, "B"), (10, "0"), (20, "0"), (11, "1"), (21, "0"), (0, "CIRCLE"), (8, "B"), (10, "0"), (20, "0"), (40, "1"), (0, "ENDBLK")]
        g += [(0, "BLOCK"), (8, "0"), (2, "NEST"), (10, "0"), (20, "0"), (0, "INSERT"), (8, "0"), (2, "SQ"), (10, "10"), (20, "0"), (0, "ENDBLK")]
        g += [(0, "BLOCK"), (8, "0"), (2, "*D1"), (10, "0"), (20, "0"), (0, "LINE"), (8, "DIM"), (10, "5"), (20, "5"), (11, "6"), (21, "5"), (0, "ENDBLK")]
        g += [(0, "ENDSEC"), (0, "SECTION"), (2, "ENTITIES")]
        // Rotated 90°, scaled 2, at (100, 100): the line (0,0)-(1,0) becomes (100,100)-(100,102).
        g += [(0, "INSERT"), (8, "0"), (2, "SQ"), (10, "100"), (20, "100"), (41, "2"), (42, "2"), (50, "90")]
        // Nested insert, 2 columns 3 units apart.
        g += [(0, "INSERT"), (8, "0"), (2, "NEST"), (10, "0"), (20, "0"), (70, "2"), (71, "1"), (44, "3")]
        // Paper-space entity is skipped.
        g += [(0, "LINE"), (8, "PS"), (67, "1"), (10, "0"), (20, "0"), (11, "1"), (21, "1")]
        g += [(0, "DIMENSION"), (8, "DIM"), (2, "*D1"), (10, "0"), (20, "0")]
        g += [(0, "ENDSEC"), (0, "EOF")]
        // Default: named blocks are kept as definitions and INSERTs become references.
        let kept = try DXFReader.read(text: dxf(g))
        XCTAssertEqual(kept.blockCount, 3)
        XCTAssertEqual(kept.blocks.map(\.name).sorted(), ["NEST", "SQ"])
        XCTAssertEqual(kept.insertCount, 1 + 1 + 2)  // the reference inside NEST, SQ at (100,100), the two NEST array cells
        let inserts = kept.entities.filter { $0.geometry.isInsert }
        XCTAssertEqual(inserts.count, 3)
        XCTAssertEqual(kept.entities.count, 3 + 1)  // + the dimension's line (anonymous blocks still expand)
        let sq = try XCTUnwrap(kept.blocks.first { $0.name == "SQ" })
        XCTAssertEqual(sq.entities.count, 2)
        let nest = try XCTUnwrap(kept.blocks.first { $0.name == "NEST" })
        XCTAssertEqual(nest.entities.first?.geometry.blockID, sq.id)
        guard case .insert(let bid, let pl, _) = inserts[0].geometry else { return XCTFail() }
        XCTAssertEqual(bid, sq.id)
        XCTAssertEqual(pl.position.x, 100); XCTAssertEqual(pl.scale.dx, 2); XCTAssertEqual(pl.rotation, .pi / 2, accuracy: 1e-9)
        var project = Project()
        project.blocks = kept.blocks
        let resolved = BlockResolver.resolve(inserts[0], in: project)
        guard case .line(let ra, let rb) = resolved[0].geometry else { return XCTFail() }
        XCTAssertEqual(ra.x, 100, accuracy: 1e-9); XCTAssertEqual(rb.y, 102, accuracy: 1e-9)
        XCTAssertFalse(kept.entities.contains { $0.layer == "PS" })
        XCTAssertTrue(kept.entities.contains { $0.layer == "DIM" })

        // expandInserts flattens everything, as the importer did before blocks existed.
        let r = try DXFReader.read(text: dxf(g), expandInserts: true)
        XCTAssertTrue(r.blocks.isEmpty)
        XCTAssertEqual(r.blockCount, 3)
        XCTAssertEqual(r.insertCount, 1 + 1 + 2)  // top-level, the nested block's insert evaluated once per array column
        // 2 from the first insert, 2×2 from the nested arrayed insert, 1 from the dimension.
        XCTAssertEqual(r.entities.count, 2 + 4 + 1)
        let lines = r.entities.filter { if case .line = $0.geometry { return true } else { return false } }
        guard case .line(let a, let b) = lines[0].geometry else { return XCTFail() }
        XCTAssertEqual(a.x, 100, accuracy: 1e-9); XCTAssertEqual(a.y, 100, accuracy: 1e-9)
        XCTAssertEqual(b.x, 100, accuracy: 1e-9); XCTAssertEqual(b.y, 102, accuracy: 1e-9)
        let circles = r.entities.filter { if case .circle = $0.geometry { return true } else { return false } }
        guard case .circle(_, let rad) = circles[0].geometry else { return XCTFail() }
        XCTAssertEqual(rad, 2, accuracy: 1e-9)
        // Nested: block NEST inserts SQ at (10,0); the array puts a second copy at (13,0).
        let nestedCircles = circles.dropFirst().map { e -> Double in if case .circle(let c, _) = e.geometry { return c.x } else { return 0 } }.sorted()
        XCTAssertEqual(nestedCircles, [10, 13])
        XCTAssertFalse(r.entities.contains { $0.layer == "PS" })
        XCTAssertTrue(r.entities.contains { $0.layer == "DIM" })
    }

    func testHatchSolidAndFaces() throws {
        var g: [(Int, String)] = [(0, "SECTION"), (2, "ENTITIES")]
        g += [(0, "HATCH"), (8, "H"), (2, "SOLID"), (70, "1"), (91, "1"), (92, "3"), (72, "0"), (73, "1"), (93, "3"), (10, "0"), (20, "0"), (10, "4"), (20, "0"), (10, "0"), (20, "3"), (97, "0")]
        g += [(0, "SOLID"), (8, "S"), (10, "0"), (20, "0"), (11, "2"), (21, "0"), (12, "0"), (22, "2"), (13, "2"), (23, "2")]
        for k in 0..<3 {
            let x = Double(k * 10)
            g += [(0, "3DFACE"), (8, "TIN"), (10, "\(x)"), (20, "0"), (30, "5"), (11, "\(x + 10)"), (21, "0"), (31, "6"), (12, "\(x)"), (22, "10"), (32, "7"), (13, "\(x)"), (23, "10"), (33, "7")]
        }
        g += [(0, "ENDSEC"), (0, "EOF")]
        let r = try DXFReader.read(text: dxf(g))
        let hatch = r.entities.first { $0.layer == "H" }!
        XCTAssertEqual(hatch.area, 6, accuracy: 1e-9)
        let solid = r.entities.first { $0.layer == "S" }!
        XCTAssertEqual(solid.area, 4, accuracy: 1e-9)
        XCTAssertEqual(r.surfaces.count, 1)
        XCTAssertEqual(r.surfaces[0].triangles.count, 3)
        XCTAssertEqual(r.surfaces[0].name, "DXF TIN")
    }

    func testBinaryDXF() throws {
        var bytes: [UInt8] = Array("AutoCAD Binary DXF\r\n".utf8) + [0x1A, 0x00]
        func code(_ c: Int) { bytes += [UInt8(c & 0xFF), UInt8(c >> 8)] }
        func str(_ s: String) { bytes += Array(s.utf8) + [0] }
        func dbl(_ v: Double) { bytes += withUnsafeBytes(of: v.bitPattern.littleEndian) { Array($0) } }
        func i16(_ v: Int16) { bytes += withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        code(0); str("SECTION"); code(2); str("ENTITIES")
        code(0); str("CIRCLE"); code(8); str("BIN"); code(10); dbl(3); code(20); dbl(4); code(30); dbl(0); code(40); dbl(2.5); code(62); i16(1)
        code(0); str("ENDSEC"); code(0); str("EOF")
        let r = try DXFReader.read(data: Data(bytes))
        XCTAssertEqual(r.entities.count, 1)
        guard case .circle(let c, let rad) = r.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(c.x, 3); XCTAssertEqual(c.y, 4); XCTAssertEqual(rad, 2.5)
        XCTAssertEqual(r.entities[0].color, 1)
        XCTAssertEqual(r.entities[0].layer, "BIN")
    }

    func testMirroredOCSArc() throws {
        // Extrusion (0,0,-1): OCS x is negated; the CCW arc 0→90° about (1,0) maps to 90→180° about (-1,0).
        let g: [(Int, String)] = [(0, "SECTION"), (2, "ENTITIES"), (0, "ARC"), (8, "0"), (10, "1"), (20, "0"), (30, "0"), (40, "1"), (50, "0"), (51, "90"), (210, "0"), (220, "0"), (230, "-1"), (0, "ENDSEC"), (0, "EOF")]
        let r = try DXFReader.read(text: dxf(g))
        guard case .arc(let c, _, let a0, let a1) = r.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(c.x, -1, accuracy: 1e-9)
        XCTAssertEqual(a0, .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(a1, .pi, accuracy: 1e-9)
    }
}
