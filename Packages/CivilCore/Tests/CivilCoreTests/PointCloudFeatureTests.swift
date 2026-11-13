import XCTest
@testable import CivilCore

final class PointCloudFeatureTests: XCTestCase {
    func testTheCatalogListsAlgorithmsWithSettings() {
        let all = PointCloudFeatureCatalog.all
        XCTAssertGreaterThanOrEqual(all.count, 5)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for a in all {
            XCTAssertFalse(a.name.isEmpty); XCTAssertFalse(a.summary.isEmpty)
            XCTAssertEqual(Set(a.parameters.map(\.id)).count, a.parameters.count)
            for p in a.parameters { XCTAssertTrue(p.range.contains(p.defaultValue), "\(a.id).\(p.id)") }
            // A pick algorithm takes its points from a radius around the pick.
            if a.input == .pick { XCTAssertNotNil(a.parameters.first { $0.id == "radius" }, a.id) }
        }
        // Lengths default in feet and follow the drawing unit.
        let edge = PointCloudFeatureCatalog.algorithm(id: "edge")!
        XCTAssertEqual(edge.defaults(unit: .foot)["radius"]!, 2, accuracy: 1e-12)
        XCTAssertEqual(edge.defaults(unit: .meter)["radius"]!, 0.6096, accuracy: 1e-9)
        XCTAssertNil(PointCloudFeatureCatalog.algorithm(id: "nope"))
    }

    func testEdgeAndFlatSurface() {
        // A curb: a road at z = 0 and a 0.5 ft face rising at x = 0.
        var pts: [Point3D] = []
        for i in 0..<30 { for j in 0..<30 {
            pts.append(Point3D(x: -Double(i) * 0.05 - 0.02, y: Double(j) * 0.1, z: 0))
            if i < 10 { pts.append(Point3D(x: 0, y: Double(j) * 0.1, z: Double(i) * 0.05 + 0.02)) }
        } }
        let edge = PointCloudFeatureCatalog.algorithm(id: "edge")!.run(points: pts, pick: Point3D(x: 0, y: 1.5, z: 0), unit: .foot)
        guard case .line(let line, let closed, _)? = edge.features.first else { return XCTFail(edge.message) }
        XCTAssertFalse(closed)
        XCTAssertEqual(line[0].x, 0, accuracy: 0.02); XCTAssertEqual(line[0].z, 0, accuracy: 0.02)
        XCTAssertEqual(abs(line[1].y - line[0].y), 2.9, accuracy: 0.1)
        // Too few points says so instead of guessing.
        let none = PointCloudFeatureCatalog.algorithm(id: "edge")!.run(points: Array(pts.prefix(5)), unit: .foot)
        XCTAssertFalse(none.found); XCTAssertTrue(none.message.contains("Radius"))

        // A slab falling 2 % toward the east, with some clutter above it.
        var slab: [Point3D] = []
        for i in 0...40 { for j in 0...20 { slab.append(Point3D(x: Double(i) * 0.5, y: Double(j) * 0.5, z: 100 - 0.02 * Double(i) * 0.5)) } }
        for k in 0..<40 { slab.append(Point3D(x: 3 + Double(k % 5) * 0.2, y: 4 + Double(k / 5) * 0.2, z: 103 + Double(k) * 0.01)) }
        let out = PointCloudFeatureCatalog.algorithm(id: "plane-outline")!.run(points: slab, unit: .foot)
        guard case .line(let outline, let isClosed, _)? = out.features.first else { return XCTFail(out.message) }
        XCTAssertTrue(isClosed)
        XCTAssertEqual(PointCloudFeatureCatalog.hullArea(outline), 200, accuracy: 2)
        XCTAssertEqual(outline.map(\.x).min()!, 0, accuracy: 1e-6); XCTAssertEqual(outline.map(\.x).max()!, 20, accuracy: 1e-6)
        XCTAssertTrue(out.message.contains("falls 2.00 %"), out.message)
        XCTAssertTrue(out.message.contains("azimuth 90°"), out.message)
    }

    func testSpotElevationsOnAGrid() {
        // Ground at z = 10 + 0.1x with grass 0 to 1 above it.
        var pts: [Point3D] = []
        for i in 0..<200 { for j in 0..<100 {
            let x = Double(i) * 0.1, y = Double(j) * 0.1
            pts.append(Point3D(x: x, y: y, z: 10 + 0.1 * x + Double((i * 7 + j * 13) % 10) * 0.1))
        } }
        let alg = PointCloudFeatureCatalog.algorithm(id: "grid-spots")!
        let out = alg.run(points: pts, values: ["spacing": 5, "level": 0], unit: .foot)
        let spots = out.features.compactMap { f -> Point3D? in if case .point(let p, _) = f { return p } else { return nil } }
        XCTAssertEqual(spots.count, 8)   // 20 × 10 ft at 5 ft
        for s in spots {
            // The lowest point of a cell is its lowest ground, at the cell's low edge.
            XCTAssertEqual(s.z, 10 + 0.1 * (s.x - 2.5), accuracy: 0.11)
            XCTAssertEqual((s.x - 2.5).truncatingRemainder(dividingBy: 5), 0, accuracy: 1e-9)
        }
        // The middle elevation sits above the lowest.
        let mid = alg.run(points: pts, values: ["spacing": 5, "level": 50], unit: .foot)
        if case .point(let a, _)? = out.features.first, case .point(let b, _)? = mid.features.first { XCTAssertGreaterThan(b.z, a.z + 0.3) } else { XCTFail() }
        XCTAssertFalse(alg.run(points: [], unit: .foot).found)
        XCTAssertFalse(alg.run(points: pts, values: ["spacing": 0.3, "minimum": 500], unit: .foot).found)
    }
}
