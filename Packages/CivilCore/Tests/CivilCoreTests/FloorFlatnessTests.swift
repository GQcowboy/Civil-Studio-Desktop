import XCTest
@testable import CivilCore

final class FloorFlatnessTests: XCTestCase {
    func testFNumbersFromReadings() {
        // A profile that rises 0.01 in. more each foot: q is 0.02 in. everywhere but for one bump.
        // q = h[i] - 2h[i-1] + h[i-2]; with h = 0, 0.1, 0.1, 0.3 → q = -0.1, 0.2.
        let (q, z) = FloorFlatness.differences([0, 0.1, 0.1, 0.3])
        XCTAssertEqual(q.count, 2); XCTAssertEqual(q[0], -0.1, accuracy: 1e-12); XCTAssertEqual(q[1], 0.2, accuracy: 1e-12)
        XCTAssertTrue(z.isEmpty)
        // FF = 4.57 / (3·S + |mean|): mean 0.05, S = sqrt(((−0.15)² + 0.15²)/1) = 0.2121.
        XCTAssertEqual(FloorFlatness.ff(q: q)!, 4.57 / (3 * 0.045.squareRoot() + 0.05), accuracy: 1e-9)
        // z spans ten steps; a steady slope of 0.02 in. per foot gives z = 0.2 in. with no spread: FL = 12.5 / 0.2.
        let ramp = (0..<21).map { Double($0) * 0.02 }
        let d = FloorFlatness.differences(ramp)
        XCTAssertEqual(d.z.count, 11); XCTAssertEqual(d.q.count, 19)
        XCTAssertEqual(FloorFlatness.fl(z: d.z)!, 12.5 / 0.2, accuracy: 1e-6)
        // A perfectly straight ramp has no curvature: FF is capped rather than infinite.
        XCTAssertEqual(FloorFlatness.ff(q: d.q)!, 999)
        // A gap breaks both: nothing spans it.
        var gap: [Double?] = ramp.map { Optional($0) }
        gap[10] = nil
        let g = FloorFlatness.differences(gap)
        XCTAssertEqual(g.q.count, 19 - 3); XCTAssertEqual(g.z.count, 0)
        XCTAssertNil(FloorFlatness.ff(q: [0.1])); XCTAssertNil(FloorFlatness.fl(z: []))
    }

    func testCombiningLinesAndMinimumReadings() {
        // Two lines with the same number and readings combine to that number.
        XCTAssertEqual(FloorFlatness.combine([(30, 40), (30, 40)])!, 30, accuracy: 1e-9)
        // F(a+b) = Fa·Fb·sqrt((ra+rb)/(rb·Fa² + ra·Fb²)).
        let c = FloorFlatness.combine([(40, 30), (20, 10)])!
        let ratio: Double = 40.0 / (10.0 * 1600.0 + 30.0 * 400.0)
        let expected: Double = 800.0 * ratio.squareRoot()
        XCTAssertEqual(c, expected, accuracy: 1e-9)
        XCTAssertTrue(c > 20 && c < 40)
        // The order of the lines does not change a three-line composite much; it is the same pairwise rule.
        XCTAssertNil(FloorFlatness.combine([]))
        XCTAssertEqual(FloorFlatness.minimumReadings(areaSquareFeet: 400), 40)
        XCTAssertEqual(FloorFlatness.minimumReadings(areaSquareFeet: 1600), 80)
        XCTAssertEqual(FloorFlatness.minimumReadings(areaSquareFeet: 3000), 100)
        XCTAssertEqual(FloorFlatnessOptions.minimumLocal(35), 21)
        XCTAssertEqual(FloorFlatness.foot(in: .foot), 1); XCTAssertEqual(FloorFlatness.foot(in: .meter), 0.3048, accuracy: 1e-12)
        XCTAssertEqual(FloorFlatness.inches(per: .foot), 12, accuracy: 1e-9)
    }

    func testLayoutStaysClearOfTheEdgeAndReportsAFloor() {
        // A 40 × 30 ft slab, turned 20°.
        let a = 20.0 * .pi / 180
        func turn(_ x: Double, _ y: Double) -> Point2D { Point2D(x: 1000 + x * cos(a) - y * sin(a), y: 500 + x * sin(a) + y * cos(a)) }
        let slab = [turn(0, 0), turn(40, 0), turn(40, 30), turn(0, 30)]
        let o = FloorFlatnessOptions.defaults(unit: .foot)
        let lines = FloorFlatness.layout(polygon: slab, unit: .foot, options: o)
        XCTAssertFalse(lines.isEmpty)
        // Along the long side: 30 − 4 = 26 ft across at 4 ft → 7 lines of 37 readings; across: 36 ft → 10 lines of 27.
        XCTAssertEqual(lines.filter { $0.count == 37 }.count, 7)
        XCTAssertEqual(lines.filter { $0.count == 27 }.count, 10)
        for l in lines {
            XCTAssertGreaterThanOrEqual(l.count, 12)
            XCTAssertEqual(l.length, Double(l.count - 1), accuracy: 1e-6)
            for i in 0..<l.count {
                let p = l.point(i)
                XCTAssertTrue(FloorFlatness.contains(slab, p))
                XCTAssertGreaterThanOrEqual(FloorFlatness.distanceToBoundary(slab, p), 2 - 1e-6)
            }
        }
        // Diagonal lines are fewer or shorter but still fit.
        var diag = o; diag.orientation = .diagonal
        XCTAssertFalse(FloorFlatness.layout(polygon: slab, unit: .foot, options: diag).isEmpty)
        // An area too small for an 11 ft line has none.
        XCTAssertTrue(FloorFlatness.layout(polygon: [turn(0, 0), turn(12, 0), turn(12, 12), turn(0, 12)], unit: .foot, options: o).isEmpty)

        // A floor that is a plane with a gentle wave: 1/16 in. amplitude over an 8 ft wavelength.
        func floor(_ p: Point2D) -> Double { 100 + (0.0625 / 12) * sin(2 * .pi * (p.x + p.y) / 8) }
        var read = lines
        for i in read.indices { for j in 0..<read[i].count { read[i].elevations[j] = floor(read[i].point(j)) } }
        let r = FloorFlatness.report(name: "Slab", cloudName: "scan", polygon: slab, unit: .foot, options: o, lines: read)
        XCTAssertEqual(r.areaSquareFeet, 1200, accuracy: 1e-6)
        XCTAssertEqual(r.minimumReadings, 70)
        XCTAssertEqual(r.qCount, lines.reduce(0) { $0 + $1.count - 2 })
        XCTAssertEqual(r.zCount, lines.reduce(0) { $0 + $1.count - 10 })
        let ff = try! XCTUnwrap(r.ff), fl = try! XCTUnwrap(r.fl)
        XCTAssertTrue(ff > 20 && ff < 120, "FF \(ff)"); XCTAssertTrue(fl > 20 && fl < 200, "FL \(fl)")
        XCTAssertTrue(r.warnings.isEmpty, "\(r.warnings)")
        // A rougher floor scores lower; a tilted one keeps its flatness and loses levelness.
        var rough = lines, tilted = lines
        for i in rough.indices { for j in 0..<rough[i].count {
            let p = rough[i].point(j)
            rough[i].elevations[j] = 100 + 3 * (floor(p) - 100)
            tilted[i].elevations[j] = floor(p) + 0.004 * p.x
        } }
        let rr = FloorFlatness.report(name: "R", cloudName: "", polygon: slab, unit: .foot, options: o, lines: rough)
        let rt = FloorFlatness.report(name: "T", cloudName: "", polygon: slab, unit: .foot, options: o, lines: tilted)
        XCTAssertEqual(rr.ff!, ff / 3, accuracy: ff * 0.02)
        XCTAssertEqual(rt.ff!, ff, accuracy: ff * 0.02)
        XCTAssertLessThan(rt.fl!, fl * 0.6)
        // Metres give the same numbers as feet for the same floor.
        let m = 0.3048
        let slabM = slab.map { Point2D(x: $0.x * m, y: $0.y * m) }
        var linesM = FloorFlatness.layout(polygon: slabM, unit: .meter, options: .defaults(unit: .meter))
        XCTAssertEqual(linesM.count, lines.count)
        for i in linesM.indices { for j in 0..<linesM[i].count { let p = linesM[i].point(j); linesM[i].elevations[j] = floor(Point2D(x: p.x / m, y: p.y / m)) * m } }
        let rm = FloorFlatness.report(name: "M", cloudName: "", polygon: slabM, unit: .meter, options: .defaults(unit: .meter), lines: linesM)
        XCTAssertEqual(rm.ff!, ff, accuracy: ff * 1e-6); XCTAssertEqual(rm.fl!, fl, accuracy: fl * 1e-6)
        // Missing readings are counted and warned about; the report survives a round trip and writes a CSV.
        read[0].elevations[5] = nil
        let gappy = FloorFlatness.report(name: "G", cloudName: "scan", polygon: slab, unit: .foot, options: o, lines: read)
        XCTAssertTrue(gappy.warnings.contains { $0.contains("found no cloud points") })
        let back = try! JSONDecoder().decode(FloorFlatnessReport.self, from: JSONEncoder().encode(gappy))
        XCTAssertEqual(back, gappy)
        let csv = gappy.csv()
        XCTAssertTrue(csv.contains("FF,")); XCTAssertTrue(csv.contains("Line,Reading,E,N,Elevation (ft)"))
        XCTAssertEqual(gappy.passesFF, gappy.ff! >= 35)
    }
}
