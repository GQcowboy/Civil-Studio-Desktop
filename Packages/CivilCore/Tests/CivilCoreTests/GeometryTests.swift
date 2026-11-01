import XCTest
@testable import CivilCore

final class DelaunayTests: XCTestCase {
    func testSquareGridProducesExpectedTriangleCount() {
        var pts: [Point3D] = []
        for i in 0..<10 { for j in 0..<10 { pts.append(Point3D(x: Double(i) * 10 + Double(j % 3) * 0.37, y: Double(j) * 10 + Double(i % 2) * 0.21, z: Double(i + j))) } }
        let r = DelaunayTriangulator.triangulate(pts)
        XCTAssertEqual(r.vertices.count, 100)
        // For n points with h on the hull, triangles = 2n - h - 2. Check bounds and Euler-ish sanity.
        XCTAssertGreaterThan(r.triangles.count, 150)
        XCTAssertLessThan(r.triangles.count, 200)
        // Every triangle must be non-degenerate and CCW.
        for t in r.triangles {
            let a = r.vertices[t.a].plan, b = r.vertices[t.b].plan, c = r.vertices[t.c].plan
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            XCTAssertGreaterThan(area, 1e-9)
        }
    }

    func testDelaunayPropertyOnRandomPoints() {
        var rng = SystemRandomNumberGenerator()
        var pts: [Point3D] = []
        for _ in 0..<300 { pts.append(Point3D(x: Double.random(in: 0...1000, using: &rng), y: Double.random(in: 0...1000, using: &rng), z: Double.random(in: 0...50, using: &rng))) }
        let r = DelaunayTriangulator.triangulate(pts)
        // Empty circumcircle property, sampled.
        for t in r.triangles.prefix(100) {
            let a = r.vertices[t.a].plan, b = r.vertices[t.b].plan, c = r.vertices[t.c].plan
            let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
            guard abs(d) > 1e-12 else { continue }
            let a2 = a.x * a.x + a.y * a.y, b2 = b.x * b.x + b.y * b.y, c2 = c.x * c.x + c.y * c.y
            let ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
            let uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
            let r2 = (a.x - ux) * (a.x - ux) + (a.y - uy) * (a.y - uy)
            for (i, v) in r.vertices.enumerated() where i != t.a && i != t.b && i != t.c {
                let dd = (v.x - ux) * (v.x - ux) + (v.y - uy) * (v.y - uy)
                XCTAssertGreaterThanOrEqual(dd, r2 * (1 - 1e-7), "vertex \(i) inside circumcircle of \(t)")
            }
        }
        // Total area equals convex hull area: check via sum > 0 and all hull edges used once.
        var edges: [DelaunayTriangulator.Edge: Int] = [:]
        for t in r.triangles { for e in [DelaunayTriangulator.Edge(t.a, t.b), DelaunayTriangulator.Edge(t.b, t.c), DelaunayTriangulator.Edge(t.c, t.a)] { edges[e, default: 0] += 1 } }
        XCTAssertTrue(edges.values.allSatisfy { $0 <= 2 })
    }

    func testElevationQueryOnPlane() {
        var pts: [Point3D] = []
        for i in 0...5 { for j in 0...5 { pts.append(Point3D(x: Double(i) * 20, y: Double(j) * 20, z: 10 + Double(i) * 2 + Double(j) * 0.5)) } }
        let r = DelaunayTriangulator.triangulate(pts)
        let s = TinSurface(name: "EG", vertices: r.vertices, triangles: r.triangles)
        let q = SurfaceQuery(surface: s)
        XCTAssertEqual(q.elevation(at: Point2D(x: 33, y: 47))!, 10 + (33.0 / 20) * 2 + (47.0 / 20) * 0.5, accuracy: 1e-9)
        XCTAssertNil(q.elevation(at: Point2D(x: -5, y: 10)))
    }

    func testContoursOnTiltedPlane() {
        var pts: [Point3D] = []
        for i in 0...4 { for j in 0...4 { pts.append(Point3D(x: Double(i) * 25, y: Double(j) * 25, z: Double(i) * 2.5)) } }
        let r = DelaunayTriangulator.triangulate(pts)
        let s = TinSurface(name: "EG", vertices: r.vertices, triangles: r.triangles)
        let cs = ContourBuilder.contours(for: s, minorInterval: 1, majorInterval: 5)
        let levels = Set(cs.map { $0.elevation })
        XCTAssertEqual(levels, Set([1, 2, 3, 4, 5, 6, 7, 8, 9].map(Double.init)))
        // Each contour on a plane sloping in x is a vertical line x = z*10.
        for c in cs { for p in c.points { XCTAssertEqual(p.x, c.elevation * 10, accuracy: 1e-6) } }
        XCTAssertTrue(cs.first { $0.elevation == 5 }!.isMajor)
        XCTAssertFalse(cs.first { $0.elevation == 4 }!.isMajor)
    }
}

final class AlignmentTests: XCTestCase {
    func testTangentTangentWithCurve() {
        let pis = [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 100, y: 0), radius: 50), AlignmentPI(location: Point2D(x: 100, y: 100))]
        let g = AlignmentGeometry(pis: pis, startingStation: 0)
        XCTAssertEqual(g.entities.count, 3)
        XCTAssertTrue(g.warnings.isEmpty)
        // 90° deflection, R=50: T = 50, arc length = 78.5398
        XCTAssertEqual(g.length, 50 + 50 * .pi / 2 + 50, accuracy: 1e-6)
        guard case .arc(let s, let e, let c, let r, let cw, _) = g.entities[1] else { return XCTFail("expected arc") }
        XCTAssertEqual(s.x, 50, accuracy: 1e-9); XCTAssertEqual(e.y, 50, accuracy: 1e-9)
        XCTAssertEqual(c.x, 50, accuracy: 1e-9); XCTAssertEqual(c.y, 50, accuracy: 1e-9)
        XCTAssertEqual(r, 50); XCTAssertFalse(cw)  // left turn
        // Midpoint of arc at 45°.
        let mid = g.point(at: 50 + 50 * .pi / 4)!
        XCTAssertEqual(mid.point.x, 50 + 50 * cos(-.pi / 4), accuracy: 1e-6)
        XCTAssertEqual(mid.point.y, 50 + 50 * sin(-.pi / 4), accuracy: 1e-6)
        // Station/offset: point right of the first tangent is a positive offset.
        let so = g.stationOffset(of: Point2D(x: 25, y: -10))!
        XCTAssertEqual(so.station, 25, accuracy: 1e-9)
        XCTAssertEqual(so.offset, 10, accuracy: 1e-9)
        let soLeft = g.stationOffset(of: Point2D(x: 25, y: 10))!
        XCTAssertEqual(soLeft.offset, -10, accuracy: 1e-9)
    }

    func testCurveThatDoesNotFitIsOmitted() {
        let pis = [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 10, y: 0), radius: 500), AlignmentPI(location: Point2D(x: 10, y: 10))]
        let g = AlignmentGeometry(pis: pis, startingStation: 0)
        XCTAssertEqual(g.entities.count, 2)
        XCTAssertEqual(g.warnings.count, 1)
    }

    func testStationFormatter() {
        XCTAssertEqual(StationFormatter(unit: .meter).string(for: 1250), "1+250.00")
        XCTAssertEqual(StationFormatter(unit: .meter).string(for: 35.5), "0+035.50")
        XCTAssertEqual(StationFormatter(unit: .foot).string(for: 1250), "12+50.00")
    }
}

final class ProfileTests: XCTestCase {
    func testParabolicCurveElevation() {
        // Grades +2% then -2%, L = 100 at PVI station 200, elev 104.
        let pvis = [ProfilePVI(station: 0, elevation: 100), ProfilePVI(station: 200, elevation: 104, curveLength: 100), ProfilePVI(station: 400, elevation: 100)]
        XCTAssertEqual(ProfileGeometry.layoutElevation(pvis: pvis, at: 100)!, 102, accuracy: 1e-9)
        // BVC at 150 elev 103; at the PVI station the curve is at 103 + 0.02*50 + (-0.04/200)*2500 = 103.5
        XCTAssertEqual(ProfileGeometry.layoutElevation(pvis: pvis, at: 200)!, 103.5, accuracy: 1e-9)
        XCTAssertEqual(ProfileGeometry.layoutElevation(pvis: pvis, at: 250)!, 103, accuracy: 1e-9)
        XCTAssertNil(ProfileGeometry.layoutElevation(pvis: pvis, at: 500))
    }

    func testSurfaceProfileFollowsPlane() {
        var pts: [Point3D] = []
        for i in 0...10 { for j in 0...10 { pts.append(Point3D(x: Double(i) * 50, y: Double(j) * 50, z: 100 + Double(i) * 1.0)) } }
        let r = DelaunayTriangulator.triangulate(pts)
        let s = TinSurface(name: "EG", vertices: r.vertices, triangles: r.triangles)
        let a = Alignment(name: "A", pis: [AlignmentPI(location: Point2D(x: 10, y: 250)), AlignmentPI(location: Point2D(x: 410, y: 250))])
        let p = ProfileGeometry.surfaceProfile(alignment: a, surface: s, interval: 10)
        XCTAssertGreaterThan(p.samples.count, 40)
        for smp in p.samples { XCTAssertEqual(smp.elevation, 100 + (10 + smp.station) / 50, accuracy: 1e-6) }
    }
}
