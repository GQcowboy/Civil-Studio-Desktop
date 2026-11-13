import XCTest
@testable import CivilCore

final class DWGWriterTests: XCTestCase {
    /// A fixed date, so the same drawing always writes the same dates.
    let date = Date(timeIntervalSince1970: 1_780_000_000)

    func testBitWriterIsReadBack() {
        var w = DWGBitWriter()
        w.bit(1)                                   // everything off byte boundaries
        for v in [0, 256, 200, 0x1234] { w.bs(v) }
        for v in [0, 7, 0x12345678] { w.bl(v) }
        for v in [1.0, 0.0, -123.456] { w.bd(v) }
        w.bt(0); w.bt(2.5)
        w.be((0, 0, 1)); w.be((0, 1, 0))
        let base = 1234.5678
        let sameHigh = Double(bitPattern: base.bitPattern ^ 0x0000_0000_00FF_00FF)     // differs in the low four bytes
        let sameTop = Double(bitPattern: base.bitPattern ^ 0x0000_00FF_0000_0001)      // differs in the low six bytes
        for v in [base, sameHigh, sameTop, -9.75] { w.dd(v, default: base) }
        w.handle(5, 0x1F); w.handle(4, 0); w.handle(3, 0x12345)
        w.tv("Layer Ø\0")
        w.rc(0xAB); w.rs(0xBEEF); w.rl(0x7FEEDDCC); w.rd(.pi)

        var r = DWGBits(w.bytes)
        XCTAssertEqual(r.bit(), 1)
        XCTAssertEqual([r.bs(), r.bs(), r.bs(), r.bs()], [0, 256, 200, 0x1234])
        XCTAssertEqual([r.bl(), r.bl(), r.bl()], [0, 7, 0x12345678])
        XCTAssertEqual([r.bd(), r.bd(), r.bd()], [1, 0, -123.456])
        XCTAssertEqual(r.bt(), 0); XCTAssertEqual(r.bt(), 2.5)
        let up = r.be(), side = r.be()
        XCTAssertEqual([up.0, up.1, up.2, side.0, side.1, side.2], [0, 0, 1, 0, 1, 0])
        XCTAssertEqual([r.dd(base), r.dd(base), r.dd(base), r.dd(base)], [base, sameHigh, sameTop, -9.75])
        let a = r.handle(), b = r.handle(), c = r.handle()
        XCTAssertEqual([a.code, Int(a.value), b.code, Int(b.value), c.code, Int(c.value)], [5, 0x1F, 4, 0, 3, 0x12345])
        XCTAssertEqual(r.tv(), "Layer Ø")
        XCTAssertEqual(r.rc(), 0xAB); XCTAssertEqual(r.rs(), 0xBEEF); XCTAssertEqual(r.rl(), 0x7FEEDDCC); XCTAssertEqual(r.rd(), .pi)
        XCTAssertFalse(r.overflow)

        // A default double takes the fewest bytes that hold the change: none, four, six or all eight.
        func bits(_ v: Double) -> Int { var one = DWGBitWriter(); one.dd(v, default: base); return one.count }
        XCTAssertEqual([bits(base), bits(sameHigh), bits(sameTop), bits(-9.75)], [2, 34, 50, 66])

        // Sizes and steps in the object map.
        var sizes = DWGBits(DWGBitWriter.modularShort(5) + DWGBitWriter.modularShort(40_000))
        XCTAssertEqual([sizes.ms(), sizes.ms()], [5, 40_000])
        var steps = DWGBits(DWGBitWriter.modularChar(300, signed: false) + DWGBitWriter.modularChar(-70_000, signed: true) + DWGBitWriter.modularChar(63, signed: true) + DWGBitWriter.modularChar(64, signed: true))
        XCTAssertEqual(steps.umc(), 300)
        XCTAssertEqual([steps.mc(), steps.mc(), steps.mc()], [-70_000, 63, 64])

        // Appending keeps every bit, whatever the alignment.
        var first = DWGBitWriter(); first.bits(0b101, 3)
        var second = DWGBitWriter(); second.rc(0xC3); second.bits(0b01, 2)
        first.append(second)
        var joined = DWGBits(first.bytes)
        XCTAssertEqual([joined.bits(3), Int(joined.rc()), joined.bits(2)], [0b101, 0xC3, 0b01])
        XCTAssertEqual(first.count, 13)
    }

    func testChecksum() {
        // The empty run that ends every real object map: its size (2, high byte first), then this checksum.
        XCTAssertEqual(DWGChecksum.crc([0x00, 0x02][...], seed: 0xC0C1), 0x01D0)
        XCTAssertEqual(DWGChecksum.crc([UInt8]()[...], seed: 0xC0C1), 0xC0C1)
    }

    func testUnicodeEscapes() {
        XCTAssertEqual(DXFReader.unescapeUnicode("\\U+5317 gate \\U+00D8300"), "北 gate Ø300")
        XCTAssertEqual(DXFReader.unescapeUnicode("\\U+D83D\\U+DE00"), "😀")
        XCTAssertEqual(DXFReader.unescapeUnicode("C:\\Users\\U+ZZZZ"), "C:\\Users\\U+ZZZZ")
        XCTAssertEqual(DWGWriter.text("Ø 北"), .text("Ø \\U+5317"))
        XCTAssertEqual(DWGWriter.text(""), .text(""))
    }

    /// A drawing with one of everything the writer writes.
    func sample() -> Project {
        var p = Project(name: "Sample", linearUnit: .foot)
        p.layers = [Layer.zero(), Layer(name: "C-ROAD", color: 1, linetype: "DASHED"), Layer(name: "C-HIDE", color: 5, isOn: false, isFrozen: true, isLocked: true), Layer(name: "V-NODE", color: 3)]
        p.currentLayer = "C-ROAD"
        let tag = AttributeDefinition(tag: "ID", prompt: "Number", defaultValue: "0", insertion: Point2D(x: 0.5, y: 0.25), height: 0.2)
        let tree = BlockDefinition(name: "TREE", description: "A tree", basePoint: Point2D(x: 1, y: 1), entities: [
            DrawingEntity(layer: "0", geometry: .circle(center: Point2D(x: 1, y: 1), radius: 2)),
            DrawingEntity(layer: "0", color: 0, geometry: .line(start: Point2D(x: -1, y: 1), end: Point2D(x: 3, y: 1))),
        ], attributes: [tag])
        let grove = BlockDefinition(name: "GROVE", entities: [
            DrawingEntity(layer: "V-NODE", geometry: .insert(block: tree.id, placement: BlockPlacement(position: Point2D(x: 10, y: 0)), attributes: [AttributeValue(tag: "ID", value: "7")])),
            DrawingEntity(layer: "V-NODE", geometry: .insert(block: tree.id, placement: BlockPlacement(position: Point2D(x: -10, y: 0), scale: Vector2D(dx: 2, dy: 2)), attributes: [])),
        ])
        p.blocks = [tree, grove]
        p.entities = [
            DrawingEntity(layer: "C-ROAD", geometry: .line(start: Point2D(x: 5_000_123.456789, y: 2_000_987.654321), end: Point2D(x: 5_000_223.5, y: 2_000_987.654321))),
            DrawingEntity(layer: "C-ROAD", color: 2, elevation: 101.25, geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 100, y: 50))),
            DrawingEntity(layer: "C-ROAD", linetype: "HIDDEN", geometry: .polyline(vertices: [PolylineVertex(Point2D(x: 0, y: 0), bulge: 0.5), PolylineVertex(Point2D(x: 50, y: 0)), PolylineVertex(Point2D(x: 50, y: 30), bulge: -0.25)], closed: true)),
            DrawingEntity(layer: "V-NODE", elevation: 12, geometry: .polyline(vertices: [PolylineVertex(Point2D(x: 1, y: 2)), PolylineVertex(Point2D(x: 3, y: 4)), PolylineVertex(Point2D(x: 5, y: 9))], closed: false)),
            DrawingEntity(layer: "V-NODE", geometry: .circle(center: Point2D(x: 20, y: 20), radius: 7.5)),
            DrawingEntity(layer: "V-NODE", color: 6, geometry: .arc(center: Point2D(x: 40, y: 40), radius: 12, startAngle: 0.25, endAngle: 2.5)),
            DrawingEntity(layer: "V-NODE", elevation: 3.5, geometry: .point(Point2D(x: 60, y: 61))),
            DrawingEntity(layer: "C-HIDE", geometry: .text(insertion: Point2D(x: 70, y: 71), height: 2.5, rotation: 0.5, value: "MH-1 Ø300")),
            DrawingEntity(layer: "0", geometry: .text(insertion: Point2D(x: 72, y: 73), height: 1, rotation: 0, value: "Plain")),
            DrawingEntity(layer: "0", geometry: .xline(point: Point2D(x: 5, y: 5), direction: Vector2D(dx: 1, dy: 0))),
            DrawingEntity(layer: "0", geometry: .ray(start: Point2D(x: 6, y: 6), direction: Vector2D(dx: 0, dy: 1))),
            DrawingEntity(layer: "V-NODE", geometry: .insert(block: tree.id, placement: BlockPlacement(position: Point2D(x: 200, y: 100), scale: Vector2D(dx: 1.5, dy: 3), rotation: 0.75), attributes: [AttributeValue(tag: "ID", value: "42")])),
            DrawingEntity(layer: "V-NODE", geometry: .insert(block: grove.id, placement: BlockPlacement(position: Point2D(x: 300, y: 100)), attributes: [])),
        ]
        return p
    }

    func testRoundTripKeepsLayersBlocksAndEntitiesExactly() throws {
        let p = sample()
        let data = DWGWriter.write(project: p, date: date)
        XCTAssertEqual(DWGContainer.version(of: data), .r2000)
        let q = try CADFileReader.project(data: data, name: "Back").project

        // Layers: names, colours, states.
        XCTAssertEqual(q.layers.map(\.name).sorted(), ["0", "C-HIDE", "C-ROAD", "V-NODE"])
        let hidden = try XCTUnwrap(q.layers.first { $0.name == "C-HIDE" })
        XCTAssertEqual([hidden.color, hidden.isOn ? 1 : 0, hidden.isFrozen ? 1 : 0, hidden.isLocked ? 1 : 0], [5, 0, 1, 1])
        let road = try XCTUnwrap(q.layers.first { $0.name == "C-ROAD" })
        XCTAssertEqual([road.color, road.isOn ? 1 : 0, road.isFrozen ? 1 : 0, road.isLocked ? 1 : 0], [1, 1, 0, 0])

        // Blocks: names, base points, contents, attribute definitions.
        XCTAssertEqual(q.blocks.map(\.name).sorted(), ["GROVE", "TREE"])
        let tree = try XCTUnwrap(q.blocks.first { $0.name == "TREE" })
        XCTAssertEqual(tree.basePoint, Point2D(x: 1, y: 1))
        XCTAssertEqual(tree.description, "A tree")
        XCTAssertEqual(tree.entities.map(\.geometry), p.blocks[0].entities.map(\.geometry))
        XCTAssertEqual(tree.entities.map(\.color), [nil, 0])
        XCTAssertEqual(tree.attributes.map(\.tag), ["ID"])
        XCTAssertEqual(tree.attributes.first?.prompt, "Number")
        XCTAssertEqual(tree.attributes.first?.insertion, Point2D(x: 0.5, y: 0.25))
        let grove = try XCTUnwrap(q.blocks.first { $0.name == "GROVE" })
        XCTAssertEqual(grove.entities.count, 2)
        XCTAssertEqual(grove.entities.compactMap(\.geometry.blockID), [tree.id, tree.id])
        XCTAssertEqual(grove.entities.compactMap(\.geometry.placement), [BlockPlacement(position: Point2D(x: 10, y: 0)), BlockPlacement(position: Point2D(x: -10, y: 0), scale: Vector2D(dx: 2, dy: 2))])

        // Entities: the same number, in order, with exactly the same coordinates (no rounding).
        XCTAssertEqual(q.entities.count, p.entities.count)
        for (a, b) in zip(p.entities, q.entities) {
            XCTAssertEqual(b.layer, a.layer, a.typeName)
            XCTAssertEqual(b.color, a.color, a.typeName)
            XCTAssertEqual(b.elevation, a.elevation, a.typeName)
            switch (a.geometry, b.geometry) {
            case (.insert(_, let placed, let values), .insert(let block, let back, let read)):
                XCTAssertEqual(back.position, placed.position); XCTAssertEqual(back.scale, placed.scale)
                XCTAssertEqual(back.rotation, placed.rotation, accuracy: 1e-12)
                XCTAssertEqual(read, values)
                XCTAssertEqual(q.block(id: block)?.name, a.geometry.blockID.flatMap { p.block(id: $0)?.name })
            case (.arc(let c, let r, let a0, let a1), .arc(let c2, let r2, let b0, let b1)):
                // Angles pass through degrees when a drawing is read, which can move their last digit.
                XCTAssertEqual(c2, c); XCTAssertEqual(r2, r)
                XCTAssertEqual(b0, a0, accuracy: 1e-12); XCTAssertEqual(b1, a1, accuracy: 1e-12)
            case (.text(let at, let h, let rotation, let value), .text(let at2, let h2, let rotation2, let value2)):
                XCTAssertEqual(at2, at); XCTAssertEqual(h2, h); XCTAssertEqual(value2, value)
                XCTAssertEqual(rotation2, rotation, accuracy: 1e-12)
            default:
                XCTAssertEqual(b.geometry, a.geometry, a.typeName)
            }
        }
    }

    func testCivilObjectsAreWrittenLikeTheDXFExport() throws {
        var p = sample()
        p.points = [CogoPoint(number: 1, location: Point3D(x: 10, y: 20, z: 30), rawDescription: "IP"), CogoPoint(number: 2, location: Point3D(x: 11, y: 21, z: 31))]
        p.sites = [Site(name: "Site", parcels: [Parcel(number: 1, name: "Lot 1", vertices: [Point2D(x: 0, y: 0), Point2D(x: 40, y: 0), Point2D(x: 40, y: 30), Point2D(x: 0, y: 30)])],
                        featureLines: [FeatureLine(name: "Swale", points: [Point3D(x: 0, y: 0, z: 100), Point3D(x: 10, y: 5, z: 99.5), Point3D(x: 20, y: 5, z: 99)])])]
        p.alignments = [Alignment(name: "Road", pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 300, y: 0), radius: 100), AlignmentPI(location: Point2D(x: 300, y: 300))])]

        let dwg = try DWGReader.read(data: DWGWriter.write(project: p, date: date))
        let dxf = try DXFReader.read(text: DXFWriter.write(project: p))
        func kinds(_ r: DXFReader.Result) -> [String: Int] { Dictionary(r.entities.map { ($0.layer + " " + $0.typeName, 1) }, uniquingKeysWith: +) }
        XCTAssertEqual(kinds(dwg), kinds(dxf))
        XCTAssertEqual(dwg.blocks.count, dxf.blocks.count)
        XCTAssertEqual(dwg.entities.count, p.entities.count + 4 + 1 + 1 + 1)
        // The layers the civil objects sit on are made, in the DXF export's colours.
        XCTAssertEqual(dwg.layers.first { $0.name == "Parcels" }?.color, 2)
        XCTAssertEqual(dwg.layers.first { $0.name == "Alignments" }?.color, 1)
        XCTAssertNotNil(dwg.layers.first { $0.name == "COGO Points" })
        // The alignment's curve is an arc segment of the polyline.
        let road = try XCTUnwrap(dwg.entities.first { $0.layer == "Alignments" })
        guard case .polyline(let v, let closed) = road.geometry else { return XCTFail("alignment is \(road.typeName)") }
        XCTAssertFalse(closed)
        XCTAssertTrue(v.contains { $0.bulge != 0 })

        // Surfaces are 3D faces when asked for, and come back as a surface.
        var withSurface = Project(name: "Surface")
        let mesh = DelaunayTriangulator.triangulate([Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 2), Point3D(x: 10, y: 10, z: 3), Point3D(x: 0, y: 10, z: 0), Point3D(x: 5, y: 4, z: 0)])
        withSurface.surfaces = [TinSurface(name: "EG", vertices: mesh.vertices, triangles: mesh.triangles)]
        var options = DWGWriter.Options()
        options.includeSurfaces = true
        let faces = try DWGReader.read(data: DWGWriter.write(project: withSurface, options: options, date: date))
        XCTAssertEqual(faces.surfaces.count, 1)
        XCTAssertEqual(faces.surfaces.first?.triangles.count, withSurface.surfaces[0].triangles.count)
        XCTAssertEqual(try DWGReader.read(data: DWGWriter.write(project: withSurface, date: date)).surfaces.count, 0)
    }

    func testFileIsMadeTheWayRealDrawingsAre() throws {
        let data = DWGWriter.write(project: sample(), date: date)
        let report = DWGInspector.check(data)
        // The header's checksum, with the constant real files fold into it.
        XCTAssertTrue(report.contains { $0.hasPrefix("header crc") && $0.hasSuffix("xor 8461") }, report.joined(separator: "\n"))
        XCTAssertTrue(report.contains { $0.contains("header end sentinel: 95 A0 4E 28") })
        // The header variables use their section up and point at the right objects.
        let header = try XCTUnwrap(report.first { $0.hasPrefix("header:") })
        XCTAssertTrue(header.contains("0 bits left"), header)
        XCTAssertFalse(header.contains("OVERFLOW"))
        let targets = try XCTUnwrap(report.first { $0.contains("CLAYER→") })
        XCTAssertFalse(targets.contains("MISSING"), targets)
        XCTAssertTrue(targets.contains("CLAYER→LAYER") && targets.contains("BLOCK_RECORD_MODEL_SPACE→BLOCK_HEADER") && targets.contains("DICTIONARY_LAYOUTS→DICTIONARY"), targets)
        // Every object reads back with the description it was written with, using its data up exactly.
        let objects = report.filter { $0.contains(" exact ") }
        XCTAssertGreaterThan(objects.count, 25)
        for line in objects { XCTAssertTrue(line.hasSuffix("data left 0, handles left 0, rewritten differently 0, with extended data 0"), line) }
        for kind in ["LINE", "ARC", "CIRCLE", "POINT", "TEXT", "LWPOLYLINE", "INSERT", "ATTRIB", "ATTDEF", "SEQEND", "XLINE", "RAY", "BLOCK_HEADER", "LAYOUT", "LTYPE", "DIMSTYLE", "VPORT"] {
            XCTAssertTrue(objects.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix(kind + " ") }, "no \(kind) in the file")
        }
        let checksums = try XCTUnwrap(report.first { $0.hasPrefix("object checksums") })
        XCTAssertTrue(checksums.contains(" 0 do not"), checksums)

        // Nothing the reader cannot read, and every entity's layer is in the layer table.
        let c = try DWGContainer(data: data)
        let audit = DWGReader.audit(c).joined(separator: "\n")
        XCTAssertTrue(audit.contains("0 unreadable, 0 with no layer found"), audit)

        // The second header after the object map repeats where the sections are.
        let b = [UInt8](data)
        let second = try XCTUnwrap(b.indices.first { $0 + 16 <= b.count && Array(b[$0..<($0 + 16)]) == DWGWriter.secondHeaderStart })
        var r = DWGBits(b, bit: (second + 20) * 8)
        XCTAssertEqual(r.bl(), second)
        XCTAssertEqual(String(bytes: (0..<6).map { _ in r.rc() }, encoding: .ascii), "AC1015")
        let size = DWGContainer.le32(b, second + 16)
        XCTAssertEqual(Array(b[(second + 16 + size)..<(second + 32 + size)]), DWGWriter.secondHeaderEnd)
        XCTAssertEqual(Int(DWGChecksum.crc(b[(second + 16)..<(second + 16 + size - 10)], seed: 0xC0C1)), Int(b[second + 16 + size - 10]) | Int(b[second + 16 + size - 9]) << 8)
        // The template section ends the file.
        XCTAssertEqual(Array(b.suffix(4)), [0, 0, 0, 0])
    }

    func testTheSameDrawingWritesTheSameFile() {
        // Only the drawing's identifier (a new one each time) may differ between two writes.
        let a = [UInt8](DWGWriter.write(project: sample(), date: date)), b = [UInt8](DWGWriter.write(project: sample(), date: date))
        XCTAssertEqual(a.count, b.count)
        let different = zip(a, b).filter { $0 != $1 }.count
        XCTAssertLessThan(different, 80)
    }

    func testEmptyDrawingAndAwkwardNames() throws {
        let empty = try CADFileReader.project(data: DWGWriter.write(project: Project(name: "Empty"), date: date), name: "Empty").project
        XCTAssertEqual(empty.entities.count, 0)
        XCTAssertEqual(empty.layers.map(\.name), ["0"])

        var p = Project(name: "Names")
        p.layers = [Layer.zero(), Layer(name: "Road: centre/line", color: 4), Layer(name: "Road_ centre_line", color: 6)]
        p.entities = [DrawingEntity(layer: "Road: centre/line", geometry: .text(insertion: .zero, height: 1, rotation: 0, value: "北 gate – 12′")),
                      DrawingEntity(layer: "Nowhere", linetype: "NOSUCH", geometry: .point(Point2D(x: 1, y: 1)))]
        let q = try CADFileReader.project(data: DWGWriter.write(project: p, date: date), name: "Names").project
        // Characters AutoCAD refuses in a name become underscores, and a clash gets a number.
        XCTAssertEqual(q.layers.map(\.name).sorted(), ["0", "Nowhere", "Road_ centre_line", "Road_ centre_line_2"])
        XCTAssertEqual(q.entities.first?.layer, "Road_ centre_line_2")
        guard case .text(_, _, _, let value)? = q.entities.first?.geometry else { return XCTFail("no text") }
        XCTAssertEqual(value, "北 gate – 12′")
        XCTAssertEqual(q.entities.last?.layer, "Nowhere")
    }

    func testUnitComesBack() throws {
        for unit in LinearUnit.allCases {
            let p = Project(name: "Unit", linearUnit: unit)
            let back = try CADFileReader.project(data: DWGWriter.write(project: p, date: date), name: "Unit", defaultUnit: unit == .meter ? .foot : .meter)
            XCTAssertEqual(back.result.unit, unit)
            XCTAssertEqual(back.project.linearUnit, unit)
        }
    }

    func testLargeDrawingSpansObjectMapRuns() throws {
        var p = Project(name: "Many")
        for i in 0..<3000 { p.entities.append(DrawingEntity(geometry: .line(start: Point2D(x: Double(i), y: 0), end: Point2D(x: Double(i) + 0.5, y: Double(i % 7))))) }
        let data = DWGWriter.write(project: p, date: date)
        let c = try DWGContainer(data: data)
        XCTAssertEqual(c.objectMap.count, 3000 + 39)       // the lines, and the 39 objects every drawing has
        XCTAssertEqual(c.objectMap.map(\.handle), c.objectMap.map(\.handle).sorted())
        // More than one run: each at most 2032 bytes behind its two size bytes.
        let b = [UInt8](data)
        var at = DWGContainer.le32(b, 0x19 + 2 * 9 + 1), runs = 0
        let end = at + DWGContainer.le32(b, 0x19 + 2 * 9 + 5)
        while at < end { let size = Int(b[at]) << 8 | Int(b[at + 1]); XCTAssertLessThanOrEqual(size, 2032); at += size + 2; runs += 1 }
        XCTAssertEqual(at, end)
        XCTAssertGreaterThan(runs, 3)
        let q = try DWGReader.read(data: data)
        XCTAssertEqual(q.entities.count, 3000)
        XCTAssertEqual(q.entities.last?.geometry, p.entities.last?.geometry)
    }
}
