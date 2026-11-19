import XCTest
@testable import CivilCore

final class PointCloudExtractionTests: XCTestCase {
    func noise(_ rng: inout SplitMix, _ a: Double) -> Double { (rng.next() - 0.5) * 2 * a }

    func testPlaneFit() {
        var rng = SplitMix(seed: 1)
        // z = 0.1x + 0.2y + 5 with noise, plus outliers.
        var pts = (0..<400).map { _ -> Point3D in let x = rng.next() * 10, y = rng.next() * 10; return Point3D(x: x, y: y, z: 0.1 * x + 0.2 * y + 5 + noise(&rng, 0.01)) }
        pts += (0..<60).map { _ in Point3D(x: rng.next() * 10, y: rng.next() * 10, z: 20 + rng.next() * 5) }
        let (plane, inl) = PointCloudExtraction.planeRANSAC(pts, tolerance: 0.03)!
        XCTAssertGreaterThanOrEqual(inl.count, 390)
        let n = plane.normal.dz < 0 ? Vector3D(dx: -plane.normal.dx, dy: -plane.normal.dy, dz: -plane.normal.dz) : plane.normal
        let expected = Vector3D(dx: -0.1, dy: -0.2, dz: 1).normalized
        XCTAssertEqual(n.dx, expected.dx, accuracy: 0.01); XCTAssertEqual(n.dy, expected.dy, accuracy: 0.01)
        XCTAssertLessThan(plane.rms, 0.01)
    }

    func testEdgeFromTwoPlanes() {
        var rng = SplitMix(seed: 2)
        // A curb: ground z = 100 for x < 5, a vertical face at x = 5 from z 100 to 100.5, top z = 100.5 for x > 5. Edge along y at x = 5, z = 100.5.
        var pts: [Point3D] = []
        for _ in 0..<600 { let x = rng.next() * 5, y = rng.next() * 20; pts.append(Point3D(x: x + noise(&rng, 0.005), y: y, z: 100.5 + noise(&rng, 0.005))) }   // top
        for _ in 0..<300 { let z = 100 + rng.next() * 0.5, y = rng.next() * 20; pts.append(Point3D(x: 5 + noise(&rng, 0.005), y: y, z: z)) }             // face
        pts = pts.map { Point3D(x: 10 - $0.x, y: $0.y, z: $0.z) }   // top for x > 5
        let edge = PointCloudExtraction.extractEdge(pts, tolerance: 0.02)!
        XCTAssertEqual(abs(edge.direction.dy), 1, accuracy: 0.01)
        XCTAssertEqual(edge.start.x, 5, accuracy: 0.03); XCTAssertEqual(edge.start.z, 100.5, accuracy: 0.03)
        XCTAssertEqual(edge.length, 20, accuracy: 0.5)
    }

    func testCornerFromThreePlanes() {
        var rng = SplitMix(seed: 3)
        var pts: [Point3D] = []
        for _ in 0..<300 { pts.append(Point3D(x: rng.next() * 3, y: rng.next() * 3, z: 10 + noise(&rng, 0.004))) }       // floor z = 10
        for _ in 0..<300 { pts.append(Point3D(x: 3 + noise(&rng, 0.004), y: rng.next() * 3, z: 10 + rng.next() * 3)) }   // wall x = 3
        for _ in 0..<300 { pts.append(Point3D(x: rng.next() * 3, y: 3 + noise(&rng, 0.004), z: 10 + rng.next() * 3)) }   // wall y = 3
        let c = PointCloudExtraction.extractCorner(pts, tolerance: 0.02)!
        XCTAssertEqual(c.point.x, 3, accuracy: 0.02); XCTAssertEqual(c.point.y, 3, accuracy: 0.02); XCTAssertEqual(c.point.z, 10, accuracy: 0.02)
        XCTAssertEqual(c.planes.count, 3)
    }

    func testCylinderAxis() {
        var rng = SplitMix(seed: 4)
        // A tilted pole: axis from (0,0,0) direction (0.1, 0.05, 1) normalised, radius 0.15, scanned on one side only.
        let axis = Vector3D(dx: 0.1, dy: 0.05, dz: 1).normalized
        let (e1, e2) = PointCloudExtraction.basis(perpendicularTo: axis)
        var pts: [Point3D] = []
        for _ in 0..<800 {
            let t = rng.next() * 6, a = rng.next() * .pi   // half the circumference
            let r = 0.15 + noise(&rng, 0.003)
            pts.append(Point3D(x: 1000, y: 2000, z: 50) + axis * t + e1 * (r * cos(a)) + e2 * (r * sin(a)))
        }
        let cyl = PointCloudExtraction.extractCylinder(pts, tolerance: 0.02)!
        XCTAssertEqual(abs(cyl.axis.dot(axis)), 1, accuracy: 0.002)
        XCTAssertEqual(cyl.radius, 0.15, accuracy: 0.01)
        XCTAssertEqual(cyl.length, 6, accuracy: 0.3)
        // Axis passes through the true axis line: distance from the true origin to the fitted axis.
        let v = Point3D(x: 1000, y: 2000, z: 50) - cyl.start
        let off = (v - cyl.axis * cyl.axis.dot(v)).length
        XCTAssertLessThan(off, 0.02)
        XCTAssertLessThan(cyl.rms, 0.01)
    }

    func testExportAndClassify() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("civil-ex-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cs = CloudSurfaceTests()
        try cs.setUpWithError()
        defer { try? cs.tearDownWithError() }
        let copc = try cs.makeTerrainCloud()
        let f = try LasFile(url: copc)
        let hier = PointCloudHierarchy(info: f.copc!, entries: try f.hierarchy())
        // Ground surface from the filter, then classify the full cloud against it.
        let r = try CloudSurfaceBuilder.build(file: f, hierarchy: hier, options: .init(cellSize: 2, filter: .groundFilter, detail: 0, ground: .init(maxWindow: 20, initialThreshold: 0.2, maxThreshold: 2.5), maximumTriangleLength: 6), toDrawing: { $0 })
        let surface = TinSurface(name: "EG", vertices: r.vertices, triangles: r.triangles)
        let out = scratch.appendingPathComponent("classified.copc.laz")
        let (n, ground) = try GroundClassifier.classify(file: f, hierarchy: hier, ground: SurfaceQuery(surface: surface), toDrawing: { $0 }, tolerance: 0.3, to: out)
        XCTAssertEqual(n, 72_000)
        XCTAssertGreaterThan(ground, 55_000); XCTAssertLessThan(ground, 61_000)   // the 60 000 terrain points, minus edges
        let cf = try LasFile(url: out)
        XCTAssertTrue(cf.isCOPC)
        let ch = PointCloudHierarchy(info: cf.copc!, entries: try cf.hierarchy())
        var classes: [UInt8: Int] = [:]
        for e in ch.entries.values { let b = cf.decode(try cf.records(of: e)); for c in b.classification { classes[c, default: 0] += 1 } }
        XCTAssertGreaterThanOrEqual(classes[2] ?? 0, ground)                  // those, and the file's ground beyond the surface's edge, which is left as it was
        XCTAssertEqual(classes[5], 6000); XCTAssertEqual(classes[6], 6000)   // existing object classes are kept
        XCTAssertEqual((classes[2] ?? 0) + (classes[1] ?? 0), 60_000)         // ground over the surface but off it becomes unclassified; nothing else changes
        // PNEZD export of a window.
        let txt = scratch.appendingPathComponent("sub.csv")
        let m = try PointCloudExport.export(file: f, hierarchy: hier, format: .pnezd, to: txt, accept: { p, _ in p.x < 10 && p.y < 10 }, toDrawing: { $0 })
        let lines = try String(contentsOf: txt, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(Int(m), lines.count)
        XCTAssertGreaterThan(m, 500); XCTAssertLessThan(m, 1500)
        XCTAssertEqual(lines[0].split(separator: ",").count, 5)
        // LAS export keeps colour-less format 6 and the count.
        let las = scratch.appendingPathComponent("sub.las")
        let k = try PointCloudExport.export(file: f, hierarchy: hier, format: .las, to: las, accept: { p, _ in p.x < 10 && p.y < 10 }, toDrawing: { $0 })
        XCTAssertEqual(k, m)
        XCTAssertEqual(try LasFile(url: las).header.pointCount, k)
    }
}
