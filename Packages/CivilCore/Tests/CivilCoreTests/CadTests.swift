import XCTest
@testable import CivilCore

final class CadTests: XCTestCase {
    func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> DrawingEntity {
        DrawingEntity(geometry: .line(start: Point2D(x: x0, y: y0), end: Point2D(x: x1, y: y1)))
    }

    func testBulgeRoundTrip() {
        let a = Point2D(x: 0, y: 0), b = Point2D(x: 10, y: 0)
        let seg = CurveSegment.segment(from: a, to: b, bulge: 1)  // semicircle, CCW
        guard case .arc(let g, let reversed) = seg else { return XCTFail("expected arc") }
        XCTAssertFalse(reversed)
        XCTAssertEqual(g.radius, 5, accuracy: 1e-9)
        XCTAssertEqual(g.center.x, 5, accuracy: 1e-9)
        XCTAssertEqual(g.center.y, 0, accuracy: 1e-9)
        XCTAssertEqual(seg.bulge, 1, accuracy: 1e-9)
        XCTAssertEqual(seg.start.x, 0, accuracy: 1e-9)
        XCTAssertEqual(seg.end.x, 10, accuracy: 1e-9)
        // CCW from (0,0) to (10,0) about (5,0) passes below the chord.
        XCTAssertEqual(seg.point(at: 0.5).y, -5, accuracy: 1e-9)
        let cw = CurveSegment.segment(from: a, to: b, bulge: -1)
        XCTAssertEqual(cw.point(at: 0.5).y, 5, accuracy: 1e-9)
        XCTAssertEqual(cw.bulge, -1, accuracy: 1e-9)
    }

    func testTransforms() {
        let e = line(0, 0, 10, 0)
        let rot = Transform2D.rotation(angle: .pi / 2, about: .zero).apply(e)
        guard case .line(_, let end) = rot.geometry else { return XCTFail() }
        XCTAssertEqual(end.x, 0, accuracy: 1e-9); XCTAssertEqual(end.y, 10, accuracy: 1e-9)
        let arc = DrawingEntity(geometry: .arc(center: .zero, radius: 5, startAngle: 0, endAngle: .pi / 2))
        let mirrored = Transform2D.mirror(Point2D(x: 0, y: -1), Point2D(x: 0, y: 1)).apply(arc)
        guard case .arc(_, let r, let a0, let a1) = mirrored.geometry else { return XCTFail() }
        XCTAssertEqual(r, 5, accuracy: 1e-9)
        XCTAssertEqual(CadGeometry.normalizeAngle(a0), .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(CadGeometry.normalizeAngle(a1), .pi, accuracy: 1e-9)
        let scaled = Transform2D.scaling(2, about: Point2D(x: 10, y: 0)).apply(e)
        guard case .line(let s, _) = scaled.geometry else { return XCTFail() }
        XCTAssertEqual(s.x, -10, accuracy: 1e-9)
        let al = Transform2D.align(Point2D(x: 0, y: 0), Point2D(x: 1, y: 0), to: Point2D(x: 5, y: 5), Point2D(x: 5, y: 7), scale: true)
        let q = al.apply(Point2D(x: 1, y: 0))
        XCTAssertEqual(q.x, 5, accuracy: 1e-9); XCTAssertEqual(q.y, 7, accuracy: 1e-9)
    }

    func testIntersections() {
        let xs = CadGeometry.intersections(.line(Point2D(x: 0, y: 0), Point2D(x: 10, y: 10)), .line(Point2D(x: 0, y: 10), Point2D(x: 10, y: 0)))
        XCTAssertEqual(xs.count, 1)
        XCTAssertEqual(xs[0].point.x, 5, accuracy: 1e-9)
        let arc = CurveSegment.arc(ArcGeometry(center: .zero, radius: 5, startAngle: 0, endAngle: .pi), reversed: false)
        let hits = CadGeometry.intersections(.line(Point2D(x: -10, y: 3), Point2D(x: 10, y: 3)), arc)
        XCTAssertEqual(hits.count, 2)
        let none = CadGeometry.intersections(.line(Point2D(x: -10, y: -3), Point2D(x: 10, y: -3)), arc)
        XCTAssertEqual(none.count, 0, "lower half is not on the arc")
        let g = CadGeometry.arcThroughPoints(Point2D(x: 5, y: 0), Point2D(x: 0, y: 5), Point2D(x: -5, y: 0))!
        XCTAssertEqual(g.radius, 5, accuracy: 1e-9)
        XCTAssertEqual(g.sweep, .pi, accuracy: 1e-9)
    }

    func testFilletTwoLines() throws {
        let l1 = line(0, 0, 10, 0), l2 = line(10, 0, 10, 10)
        let r = try EntityEditing.fillet(l1, pick: Point2D(x: 2, y: 0), l2, pick: Point2D(x: 10, y: 8), radius: 2)
        guard case .line(_, let e1) = r.first.geometry, case .line(let s2, _) = r.second.geometry, let arc = r.arc, case .arc(let c, let rad, _, _) = arc.geometry else { return XCTFail() }
        XCTAssertEqual(e1.x, 8, accuracy: 1e-6); XCTAssertEqual(e1.y, 0, accuracy: 1e-6)
        XCTAssertEqual(s2.x, 10, accuracy: 1e-6); XCTAssertEqual(s2.y, 2, accuracy: 1e-6)
        XCTAssertEqual(c.x, 8, accuracy: 1e-6); XCTAssertEqual(c.y, 2, accuracy: 1e-6)
        XCTAssertEqual(rad, 2, accuracy: 1e-9)
        XCTAssertEqual(arc.length, .pi, accuracy: 1e-6)
        // Lines that do not yet meet are extended to the corner with radius 0.
        let a = line(0, 0, 5, 0), b = line(10, 2, 10, 10)
        let z = try EntityEditing.fillet(a, pick: Point2D(x: 1, y: 0), b, pick: Point2D(x: 10, y: 9), radius: 0)
        guard case .line(_, let ea) = z.first.geometry, case .line(let sb, _) = z.second.geometry else { return XCTFail() }
        XCTAssertEqual(ea.x, 10, accuracy: 1e-9); XCTAssertEqual(sb.y, 0, accuracy: 1e-9)
    }

    func testChamferAndPolylineFillet() throws {
        let l1 = line(0, 0, 10, 0), l2 = line(10, 0, 10, 10)
        let r = try EntityEditing.chamfer(l1, pick: Point2D(x: 1, y: 0), l2, pick: Point2D(x: 10, y: 9), distance1: 1, distance2: 2)
        guard case .line(let cs, let ce) = r.line!.geometry else { return XCTFail() }
        XCTAssertEqual(cs.x, 9, accuracy: 1e-9); XCTAssertEqual(ce.y, 2, accuracy: 1e-9)
        let rect = DrawingEntity(geometry: .polyline(vertices: [Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)].map { PolylineVertex($0) }, closed: true))
        let rounded = try EntityEditing.filletPolyline(rect, radius: 1)
        guard case .polyline(let v, true) = rounded.geometry else { return XCTFail() }
        XCTAssertEqual(v.count, 8)
        XCTAssertEqual(rounded.length, 4 * 8 + 2 * .pi, accuracy: 1e-6)
        XCTAssertEqual(rounded.area, 100 - 4 + .pi, accuracy: 1e-6)
    }

    func testTrimExtendBreak() throws {
        let target = line(0, 5, 20, 5)
        let cutA = line(5, 0, 5, 10), cutB = line(15, 0, 15, 10)
        let trimmed = try EntityEditing.trim(target, cutters: [cutA, cutB], pick: Point2D(x: 10, y: 5))
        XCTAssertEqual(trimmed.count, 2)
        XCTAssertEqual(trimmed.map(\.length).reduce(0, +), 10, accuracy: 1e-9)
        let endTrim = try EntityEditing.trim(target, cutters: [cutA], pick: Point2D(x: 1, y: 5))
        XCTAssertEqual(endTrim.count, 1)
        XCTAssertEqual(endTrim[0].startPoint!.x, 5, accuracy: 1e-9)
        // Circle trimmed between two cutters becomes an arc.
        let circle = DrawingEntity(geometry: .circle(center: .zero, radius: 5))
        let arcs = try EntityEditing.trim(circle, cutters: [line(-10, 0, 10, 0)], pick: Point2D(x: 0, y: -5))
        XCTAssertEqual(arcs.count, 1)
        XCTAssertEqual(arcs[0].length, 5 * .pi, accuracy: 1e-6)
        XCTAssertEqual(arcs[0].midpoints[0].y, 5, accuracy: 1e-6)
        // Extend to a boundary.
        let short = line(0, 0, 5, 0)
        let ext = try EntityEditing.extend(short, boundaries: [line(12, -5, 12, 5)], pick: Point2D(x: 4.5, y: 0))
        XCTAssertEqual(ext.endPoint!.x, 12, accuracy: 1e-9)
        XCTAssertThrowsError(try EntityEditing.extend(short, boundaries: [line(-12, -5, -12, 5)], pick: Point2D(x: 4.5, y: 0)))
        // Break out a gap.
        let parts = try EntityEditing.breakEntity(line(0, 0, 10, 0), from: Point2D(x: 3, y: 0), to: Point2D(x: 4, y: 0))
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[1].startPoint!.x, 4, accuracy: 1e-9)
    }

    func testOffsetJoinExplode() throws {
        let l = line(0, 0, 10, 0)
        let above = EntityEditing.offset(l, distance: 2, towards: Point2D(x: 5, y: 3))!
        XCTAssertEqual(above.startPoint!.y, 2, accuracy: 1e-9)
        let below = EntityEditing.offset(l, distance: 2, towards: Point2D(x: 5, y: -3))!
        XCTAssertEqual(below.startPoint!.y, -2, accuracy: 1e-9)
        let rect = DrawingEntity(geometry: .polyline(vertices: [Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)].map { PolylineVertex($0) }, closed: true))
        let outer = EntityEditing.offset(rect, distance: 1, towards: Point2D(x: -5, y: 5))!
        XCTAssertEqual(outer.area, 144, accuracy: 1e-6)
        let inner = EntityEditing.offset(rect, distance: 1, towards: Point2D(x: 5, y: 5))!
        XCTAssertEqual(inner.area, 64, accuracy: 1e-6)
        let circle = DrawingEntity(geometry: .circle(center: .zero, radius: 5))
        XCTAssertEqual(EntityEditing.offset(circle, distance: 1, towards: Point2D(x: 10, y: 0))!.area, .pi * 36, accuracy: 1e-6)
        // Join three connected lines into a polyline, collinear ones merge.
        let joined = try EntityEditing.join([line(0, 0, 5, 0), line(5, 0, 10, 0), line(10, 10, 10, 0)])
        guard case .polyline(let v, false) = joined.geometry else { return XCTFail("expected polyline, got \(joined.geometry)") }
        XCTAssertEqual(v.count, 3)
        XCTAssertEqual(joined.length, 20, accuracy: 1e-9)
        XCTAssertEqual(EntityEditing.explode(joined).count, 2)
        XCTAssertThrowsError(try EntityEditing.join([line(0, 0, 1, 0), line(5, 5, 6, 6)]))
    }

    func testDivideMeasureLengthen() throws {
        let l = line(0, 0, 10, 0)
        XCTAssertEqual(EntityEditing.dividePoints(l, count: 4).map(\.x), [2.5, 5, 7.5])
        XCTAssertEqual(EntityEditing.measurePoints(l, interval: 3).count, 3)
        let longer = try EntityEditing.lengthen(l, delta: 5, pick: Point2D(x: 9, y: 0))
        XCTAssertEqual(longer.endPoint!.x, 15, accuracy: 1e-9)
        let shorter = try EntityEditing.lengthen(l, delta: -2, pick: Point2D(x: 1, y: 0))
        XCTAssertEqual(shorter.startPoint!.x, 2, accuracy: 1e-9)
        let arc = DrawingEntity(geometry: .arc(center: .zero, radius: 10, startAngle: 0, endAngle: .pi / 2))
        let arcLonger = try EntityEditing.lengthen(arc, delta: 10 * .pi / 2, pick: Point2D(x: 0, y: 10))
        XCTAssertEqual(arcLonger.length, 10 * .pi, accuracy: 1e-6)
    }

    func testBearingParsing() {
        XCTAssertEqual(CadGeometry.parseAngleDegrees("45.3015")!, 45.504166, accuracy: 1e-5)
        XCTAssertEqual(CadGeometry.parseAngleDegrees("45d30'15\"")!, 45.504166, accuracy: 1e-5)
        XCTAssertEqual(CadGeometry.parseAngleDegrees("30.5")!, 30.5, accuracy: 1e-9)
        let north = CadGeometry.directionFromBearing("N 0.0000 E")!
        XCTAssertEqual(north, .pi / 2, accuracy: 1e-9)
        let east = CadGeometry.directionFromBearing("S 90 E")!
        XCTAssertEqual(CadGeometry.normalizeAngle(east), 0, accuracy: 1e-9)
        XCTAssertEqual(CadGeometry.directionToAzimuth(CadGeometry.directionFromBearing("S 45 W")!), 225, accuracy: 1e-9)
    }

    func testProjectTransformsAndDXFRoundTrip() throws {
        var p = Project(name: "cad", linearUnit: .foot)
        p.ensureLayer("C-ROAD", color: 1)
        p.currentLayer = "C-ROAD"
        let l = p.addEntity(.line(start: .zero, end: Point2D(x: 10, y: 0)))
        p.addEntity(.polyline(vertices: [PolylineVertex(.zero), PolylineVertex(Point2D(x: 10, y: 0), bulge: 0.5), PolylineVertex(Point2D(x: 10, y: 10))], closed: true), layer: "0")
        p.addEntity(.circle(center: Point2D(x: 3, y: 3), radius: 2))
        p.addEntity(.arc(center: .zero, radius: 4, startAngle: 0, endAngle: 1))
        p.addEntity(.text(insertion: Point2D(x: 1, y: 1), height: 2.5, rotation: 0.3, value: "LOT 1"))
        p.points.append(CogoPoint(number: 1, location: Point3D(x: 1, y: 2, z: 3), rawDescription: "IP"))
        p.transformEntities([l.id], by: .translation(Vector2D(dx: 5, dy: 5)))
        XCTAssertEqual(p.entity(id: l.id)!.startPoint!.x, 5, accuracy: 1e-9)
        p.transformPoints([p.points[0].id], by: .rotation(angle: .pi, about: .zero))
        XCTAssertEqual(p.points[0].easting, -1, accuracy: 1e-9)

        let dxf = DXFWriter.write(project: p)
        XCTAssertTrue(dxf.contains("AC1009"))
        let r = try DXFReader.read(text: dxf)
        XCTAssertTrue(r.layers.contains { $0.name == "C-ROAD" && $0.color == 1 })
        XCTAssertEqual(r.unit, .foot)
        // 5 drawing entities + COGO point + its label.
        XCTAssertEqual(r.entities.count, 7)
        let poly = r.entities.first { if case .polyline = $0.geometry { return true } else { return false } }!
        guard case .polyline(let v, true) = poly.geometry else { return XCTFail() }
        XCTAssertEqual(v[1].bulge, 0.5, accuracy: 1e-6)
        XCTAssertTrue(r.entities.contains { if case .text(_, _, _, let s) = $0.geometry { return s == "LOT 1" } else { return false } })

        // JSON round trip including layers/entities (format 3) and format-2 decode.
        let data = try ProjectCodec.encode(p)
        let back = try ProjectCodec.decode(data)
        XCTAssertEqual(back.entities.count, 5)
        XCTAssertEqual(back.currentLayer, "C-ROAD")
        let old = try ProjectCodec.decode(Data("{\"formatVersion\":2,\"name\":\"x\",\"linearUnit\":\"meter\"}".utf8))
        XCTAssertEqual(old.layers.map(\.name), ["0"])
    }

    func testLWPolylineAndMTextImport() throws {
        let dxf = """
        0
        SECTION
        2
        ENTITIES
        0
        LWPOLYLINE
        8
        A
        90
        3
        70
        0
        10
        0.0
        20
        0.0
        42
        1.0
        10
        10.0
        20
        0.0
        10
        10.0
        20
        5.0
        0
        MTEXT
        8
        A
        10
        1
        20
        1
        40
        2
        1
        {\\fArial|b0;Hello\\PWorld}
        0
        ENDSEC
        0
        EOF
        """
        let r = try DXFReader.read(text: dxf)
        XCTAssertEqual(r.entities.count, 2)
        guard case .polyline(let v, false) = r.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(v.count, 3)
        XCTAssertEqual(v[0].bulge, 1, accuracy: 1e-9)
        XCTAssertEqual(v[1].bulge, 0, accuracy: 1e-9)
        guard case .text(_, _, _, let s) = r.entities[1].geometry else { return XCTFail() }
        XCTAssertEqual(s, "Hello World")
    }
}
