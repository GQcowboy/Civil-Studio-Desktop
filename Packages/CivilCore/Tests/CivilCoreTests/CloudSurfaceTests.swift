import XCTest
@testable import CivilCore

final class CloudSurfaceTests: XCTestCase {
    var scratch: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("civil-cs-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true) }
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    /// A sloping terrain with two "trees" and a "building"; returns the COPC file.
    func makeTerrainCloud() throws -> URL {
        var pts: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] = []
        var rng = SplitMix(seed: 3)
        func ground(_ x: Double, _ y: Double) -> Double { 100 + 0.05 * x + 0.02 * y + 0.3 * sin(x / 7) }
        var groundCount = 0
        while groundCount < 60_000 {
            let x = rng.next() * 100, y = rng.next() * 80
            if x >= 50, x <= 62, y >= 55, y <= 63 { continue }   // nothing under the building
            pts.append((x, y, ground(x, y) + rng.next() * 0.05, 100, 2, 0, 0, 0)); groundCount += 1
        }
        // Trees: dense clusters 4–9 m above ground; building: a 12×8 m box 6 m high.
        for (cx, cy) in [(30.0, 40.0), (70.0, 20.0)] {
            for _ in 0..<3000 {
                let a = rng.next() * 2 * .pi, r = rng.next() * 4
                let x = cx + r * cos(a), y = cy + r * sin(a)
                pts.append((x, y, ground(x, y) + 4 + rng.next() * 5, 50, 5, 0, 0, 0))
            }
        }
        for _ in 0..<6000 {
            let x = 50 + rng.next() * 12, y = 55 + rng.next() * 8
            pts.append((x, y, ground(x, y) + 6, 200, 6, 0, 0, 0))
        }
        let las = scratch.appendingPathComponent("terrain.las")
        let t = PointCloudIndexerTests()
        try t.writeLegacyLAS(points: pts, to: las)
        let copc = scratch.appendingPathComponent("terrain.copc.laz")
        var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 2000; opts.samplingGrid = 32
        _ = try PointCloudIndexer.build(source: try LasFile(url: las), to: copc, options: opts)
        return copc
    }

    func testGridAndGroundFilterRemoveObjects() throws {
        let url = try makeTerrainCloud()
        let f = try LasFile(url: url)
        let hier = PointCloudHierarchy(info: f.copc!, entries: try f.hierarchy())
        let g = try PointCloudSampler.grid(file: f, hierarchy: hier, options: .init(cellSize: 2, detail: 0))
        XCTAssertEqual(g.nx, 50); XCTAssertEqual(g.ny, 40)
        XCTAssertEqual(g.pointsRead, 72_000)
        XCTAssertGreaterThan(g.occupied, 1900)
        // Lowest per cell on the tree cell is still ground (points below the canopy exist).
        let treeCell = g.index(15, 20)
        XCTAssertLessThan(g.lowest[treeCell].z, 102 + 0.05 * 30 + 0.02 * 40)
        // Building cell: no ground points under the roof → lowest is the roof.
        let roof = g.index(28, 29)
        XCTAssertGreaterThan(g.lowest[roof].z - (100 + 0.05 * 56 + 0.02 * 58), 5)
        let mask = GroundFilter.classify(g, options: GroundFilter.Options(maxWindow: 20, slope: 0.15, initialThreshold: 0.2, maxThreshold: 2.5))
        XCTAssertFalse(mask[roof], "roof should not be ground")
        XCTAssertTrue(mask[g.index(5, 5)], "open terrain is ground")
        let groundCells = mask.filter { $0 }.count
        XCTAssertGreaterThan(groundCells, 1800)
        XCTAssertLessThan(groundCells, g.occupied)
        // Surface from the filter: every vertex sits within 0.3 of the true ground.
        let r = try CloudSurfaceBuilder.build(file: f, hierarchy: hier, options: .init(cellSize: 2, filter: .groundFilter, detail: 0, ground: .init(maxWindow: 20, initialThreshold: 0.2, maxThreshold: 2.5), maximumTriangleLength: 6), toDrawing: { $0 })
        XCTAssertGreaterThan(r.vertices.count, 1800)
        XCTAssertGreaterThan(r.triangles.count, 3000)
        for v in r.vertices { XCTAssertLessThan(abs(v.z - (100 + 0.05 * v.x + 0.02 * v.y + 0.3 * sin(v.x / 7))), 0.3, "vertex off the ground at \(v)") }
        // Classification-based selection reads only class 2.
        let gc = try PointCloudSampler.grid(file: f, hierarchy: hier, options: .init(cellSize: 2, classes: [2], detail: 0))
        XCTAssertEqual(gc.pointsRead, 60_000)
        // Detail-limited read touches fewer nodes and points.
        let coarse = try PointCloudSampler.grid(file: f, hierarchy: hier, options: .init(cellSize: 8, detail: 2))
        XCTAssertLessThan(coarse.pointsRead, g.pointsRead)
        XCTAssertGreaterThan(coarse.occupied, 100)
    }

    func testDelaunayScale() {
        var rng = SplitMix(seed: 11)
        let pts = (0..<150_000).map { _ in Point3D(x: rng.next() * 1000, y: rng.next() * 1000, z: rng.next() * 10) }
        let t0 = Date()
        let r = DelaunayTriangulator.triangulate(pts, maximumTriangleLength: nil)
        let dt = Date().timeIntervalSince(t0)
        XCTAssertEqual(r.vertices.count, 150_000)
        XCTAssertGreaterThan(r.triangles.count, 290_000)
        print("Delaunay 150k: \(String(format: "%.2f", dt)) s")
    }

    func testAGHSGroundSurface() throws {
        let copc = URL(fileURLWithPath: NSTemporaryDirectory()).deletingLastPathComponent().appendingPathComponent("x")
        _ = copc
        let path = "/private/tmp/claude-501/-Users-ryan-Civil-Studio-Desktop/50920679-d21b-4d9e-b052-ad45c1752dfd/scratchpad/samples/aghs.copc.laz"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "AGHS COPC not present")
        let f = try LasFile(url: URL(fileURLWithPath: path))
        let hier = PointCloudHierarchy(info: f.copc!, entries: try f.hierarchy())
        let t0 = Date()
        let r = try CloudSurfaceBuilder.build(file: f, hierarchy: hier, options: .init(cellSize: 3, filter: .groundFilter, detail: 4, ground: GroundFilter.Options.defaults(metersPerUnit: 0.3048), maximumTriangleLength: 15), toDrawing: { $0 })
        print("AGHS surface @3 ft: \(r.grid.nodesRead) nodes, \(r.grid.pointsRead) points read, \(r.grid.occupied) cells, \(r.groundCells) ground, \(r.vertices.count) vertices, \(r.triangles.count) triangles in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        XCTAssertGreaterThan(r.vertices.count, 50_000)
        XCTAssertLessThan(r.groundCells, r.grid.occupied)
    }
}
