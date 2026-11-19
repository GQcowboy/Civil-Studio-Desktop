import XCTest
@testable import CivilCore

/// Auto Classify on clouds whose right answer is known: terrain with trees, a building and stray points.
final class CloudAutoClassifierTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("autoclassify-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    static func ground(_ x: Double, _ y: Double) -> Double { 100 + 0.05 * x + 0.02 * y + 0.3 * sin(x / 7) }

    /// What each point of the test cloud is, for scoring: 2 ground, 5 tree, 6 roof, 7 low stray, 18 high stray.
    /// Every point is written as class `written` (0: a file nobody has classified). Lengths are multiplied by
    /// `scale` (3.28084 makes the same site in feet).
    func makeCloud(written: UInt8 = 0, scale: Double = 1, name: String = "site") throws -> (url: URL, truth: [String: Int]) {
        var pts: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] = []
        var truth: [String: Int] = [:]
        var rng = SplitMix(seed: 11)
        func add(_ x: Double, _ y: Double, _ z: Double, _ what: Int) {
            pts.append((x * scale, y * scale, z * scale, 100, written, 0, 0, 0))
            truth[Self.key(x * scale, y * scale, z * scale)] = what
        }
        var n = 0
        while n < 80_000 {
            let x = rng.next() * 100, y = rng.next() * 80
            if x >= 50, x <= 62, y >= 55, y <= 63 { continue }   // nothing is seen under the building
            add(x, y, Self.ground(x, y) + (rng.next() - 0.5) * 0.06, 2); n += 1
        }
        // Two trees: a ball of returns 4 to 9 m up, with some ground seen through them (already added above).
        for (cx, cy) in [(30.0, 40.0), (70.0, 20.0)] {
            for _ in 0..<4000 {
                let a = rng.next() * 2 * .pi, r = rng.next() * 4
                let x = cx + r * cos(a), y = cy + r * sin(a)
                add(x, y, Self.ground(x, y) + 4 + rng.next() * 5, 5)
            }
        }
        // A building 12 by 8 m with a roof pitched 1 in 10, about 6 m up.
        for _ in 0..<9000 {
            let x = 50 + rng.next() * 12, y = 55 + rng.next() * 8
            add(x, y, Self.ground(56, 59) + 6 + (x - 50) * 0.1 + (rng.next() - 0.5) * 0.04, 6)
        }
        // Strays: twenty single returns well under the ground, ten far above it.
        for i in 0..<20 { let x = 5 + Double(i) * 4.5, y = 10 + Double(i % 5) * 14; add(x, y, Self.ground(x, y) - 3 - rng.next() * 2, 7) }
        for i in 0..<10 { let x = 8 + Double(i) * 9, y = 70 - Double(i % 4) * 15; add(x, y, Self.ground(x, y) + 120 + rng.next() * 30, 18) }
        let las = scratch.appendingPathComponent("\(name).las")
        try PointCloudIndexerTests().writeLegacyLAS(points: pts, to: las)
        let copc = scratch.appendingPathComponent("\(name).copc.laz")
        var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 2000; opts.samplingGrid = 32
        _ = try PointCloudIndexer.build(source: try LasFile(url: las), to: copc, options: opts)
        return (copc, truth)
    }

    static func key(_ x: Double, _ y: Double, _ z: Double) -> String { "\(Int((x * 100).rounded())),\(Int((y * 100).rounded())),\(Int((z * 100).rounded()))" }

    /// Runs Auto Classify and reads the result back: for each kind of point in the truth, how its points were classed.
    func run(_ cloud: (url: URL, truth: [String: Int]), metersPerUnit: Double = 1, toDrawing: @escaping (Point3D) -> Point3D = { $0 }, options: CloudAutoClassifier.Options = .init(), after: ((Point3D, Int) -> Int)? = nil) throws -> (result: CloudAutoClassifier.Result, table: [Int: [Int: Int]]) {
        let file = try LasFile(url: cloud.url)
        let hier = PointCloudHierarchy(info: file.copc!, entries: try file.hierarchy())
        let h = file.header
        let corners = [Point3D(x: h.min.x, y: h.min.y, z: 0), Point3D(x: h.max.x, y: h.min.y, z: 0), Point3D(x: h.max.x, y: h.max.y, z: 0), Point3D(x: h.min.x, y: h.max.y, z: 0)].map { toDrawing($0).plan }
        let bounds = try XCTUnwrap(Bounds2D(points: corners))
        let out = scratch.appendingPathComponent("classified-\(UUID().uuidString.prefix(6)).copc.laz")
        let result = try CloudAutoClassifier.classify(file: file, hierarchy: hier, toDrawing: toDrawing, bounds: bounds, metersPerUnit: metersPerUnit, options: options, to: out, after: after)
        let done = try LasFile(url: out)
        let dh = PointCloudHierarchy(info: done.copc!, entries: try done.hierarchy())
        var table: [Int: [Int: Int]] = [:]
        var read = 0
        for e in dh.entries.values where e.pointCount > 0 {
            let b = done.decode(try done.records(of: e))
            for i in 0..<b.count {
                let p = b.point(i, header: done.header)
                read += 1
                guard let what = cloud.truth[Self.key(p.x, p.y, p.z)] else { continue }
                table[what, default: [:]][Int(b.classification[i]), default: 0] += 1
            }
        }
        XCTAssertEqual(UInt64(read), result.points)
        XCTAssertEqual(result.points, file.header.pointCount, "every point is written, none dropped")
        return (result, table)
    }

    private func share(_ table: [Int: [Int: Int]], of what: Int, as classes: Set<Int>) -> Double {
        let row = table[what] ?? [:]
        let total = row.values.reduce(0, +)
        guard total > 0 else { return 0 }
        return Double(row.filter { classes.contains($0.key) }.values.reduce(0, +)) / Double(total)
    }

    func testAnUnclassifiedCloudComesOutClassifiedEverywhere() throws {
        let cloud = try makeCloud()
        let (r, t) = try run(cloud)
        // Ground is found over the whole site, not a patch of it.
        XCTAssertGreaterThan(r.groundCover, 0.97, "ground in \(Int(r.groundCover * 100)) % of the cells with points")
        XCTAssertGreaterThan(share(t, of: 2, as: [2]), 0.98, "ground points classed ground: \(t[2] ?? [:])")
        XCTAssertGreaterThan(share(t, of: 5, as: [5]), 0.97, "tree points classed high vegetation: \(t[5] ?? [:])")
        XCTAssertGreaterThan(share(t, of: 6, as: [6]), 0.95, "roof points classed building: \(t[6] ?? [:])")
        XCTAssertEqual(share(t, of: 7, as: [7]), 1, "strays under the ground are low noise: \(t[7] ?? [:])")
        XCTAssertEqual(share(t, of: 18, as: [18]), 1, "strays far above are high noise: \(t[18] ?? [:])")
        // Trees are not buildings and the roof is not vegetation.
        XCTAssertLessThan(share(t, of: 5, as: [6]), 0.02)
        XCTAssertLessThan(share(t, of: 6, as: [3, 4, 5]), 0.05)
        XCTAssertEqual(r.counts.values.reduce(0, +), Int(r.points))
        XCTAssertEqual(r.count(0) + r.count(1), 0, "nothing is left unclassified")
    }

    /// A building as a scanner on the ground sees it: a wall with windows, an overhang's underside with the
    /// ground in plain sight beneath it and a car parked under it, a fascia; and a tree seen from one side,
    /// its near half thick with returns and its far half a thin shell. What each point is: 2 ground,
    /// 60 wall or fascia, 61 the overhang, 8 the car, 5 the tree.
    func testABuildingScannedFromTheGroundIsWallsAndSlabs() throws {
        var pts: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] = []
        var truth: [String: Int] = [:]
        var rng = SplitMix(seed: 23)
        func ground(_ x: Double, _ y: Double) -> Double { 100 + 0.01 * x }
        func add(_ x: Double, _ y: Double, _ z: Double, _ what: Int) { pts.append((x, y, z, 100, 0, 0, 0, 0)); truth[Self.key(x, y, z)] = what }
        for _ in 0..<96_000 { let x = rng.next() * 40, y = rng.next() * 30; add(x, y, ground(x, y) + (rng.next() - 0.5) * 0.02, 2) }
        // The wall along y = 20, 16 m long and 7 m high, with two windows that return nothing.
        for _ in 0..<45_000 {
            let x = 10 + rng.next() * 16, h = rng.next() * 7
            if h > 1, h < 2.2, (x > 13 && x < 15) || (x > 19 && x < 21) { continue }
            add(x, 20 + (rng.next() - 0.5) * 0.02, ground(x, 20) + h, 60)
        }
        // The overhang: its underside 3.2 m up, 3.5 m deep in front of the wall, and its fascia.
        for _ in 0..<17_000 { let x = 10 + rng.next() * 16, y = 16.5 + rng.next() * 3.5; add(x, y, ground(x, y) + 3.2 + (rng.next() - 0.5) * 0.02, 61) }
        for _ in 0..<4_000 { let x = 10 + rng.next() * 16; add(x, 16.5 + (rng.next() - 0.5) * 0.02, ground(x, 16.5) + 3.2 + rng.next() * 0.6, 60) }
        // A car under the overhang: its roof and its sides.
        for _ in 0..<3_000 { let x = 12 + rng.next() * 4, y = 17 + rng.next() * 2; add(x, y, ground(x, y) + 1.5 + (rng.next() - 0.5) * 0.02, 8) }
        for _ in 0..<3_000 { let x = 12 + rng.next() * 4, h = 0.3 + rng.next() * 1.2; add(x, rng.next() < 0.5 ? 17 : 19, ground(x, 18) + h, 8) }
        // The tree: a crown 3 m in radius, 6 m up. The half toward the scanner (south) is full of returns; the
        // far half is only its outer shell.
        var n = 0
        while n < 9_000 {
            let dx = (rng.next() * 2 - 1) * 3, dy = (rng.next() * 2 - 1) * 3, dz = (rng.next() * 2 - 1) * 3
            let r = (dx * dx + dy * dy + dz * dz).squareRoot()
            guard r <= 3, dy < 0 || r > 2.85 else { continue }
            add(30 + dx, 8 + dy, ground(30, 8) + 6 + dz, 5); n += 1
        }
        for _ in 0..<600 { let a = rng.next() * 2 * .pi; add(30 + 0.15 * cos(a), 8 + 0.15 * sin(a), ground(30, 8) + rng.next() * 3.5, 5) }
        let las = scratch.appendingPathComponent("street-scan.las")
        try PointCloudIndexerTests().writeLegacyLAS(points: pts, to: las)
        let copc = scratch.appendingPathComponent("street-scan.copc.laz")
        var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 2000; opts.samplingGrid = 32
        _ = try PointCloudIndexer.build(source: try LasFile(url: las), to: copc, options: opts)

        let (_, t) = try run((copc, truth))
        XCTAssertGreaterThan(share(t, of: 2, as: [2]), 0.97, "ground: \(t[2] ?? [:])")
        XCTAssertGreaterThan(share(t, of: 60, as: [6]), 0.9, "wall and fascia points classed building: \(t[60] ?? [:])")
        XCTAssertGreaterThan(share(t, of: 61, as: [6]), 0.9, "overhang points classed building: \(t[61] ?? [:])")
        // The car stands on the ground under the overhang: it is not the building.
        XCTAssertLessThan(share(t, of: 8, as: [6]), 0.05, "car: \(t[8] ?? [:])")
        // The tree stays a tree, thin far side and all.
        XCTAssertLessThan(share(t, of: 5, as: [6]), 0.05, "tree points classed building: \(t[5] ?? [:])")
        XCTAssertGreaterThan(share(t, of: 5, as: [4, 5]), 0.9, "tree: \(t[5] ?? [:])")
        // With buildings not looked for, the file is read once and the wall is vegetation by height, as before.
        var plain = CloudAutoClassifier.Options(); plain.findBuildings = false
        let (_, without) = try run((copc, truth), options: plain)
        XCTAssertEqual(share(without, of: 60, as: [6]), 0)
    }

    func testTheSameSiteInFeetGivesTheSameAnswer() throws {
        // A cloud in feet, classified as feet: thresholds are in real lengths, not in file numbers.
        let cloud = try makeCloud(scale: 3.28084, name: "feet")
        let (r, t) = try run(cloud, metersPerUnit: 0.3048)
        XCTAssertGreaterThan(r.groundCover, 0.97)
        XCTAssertGreaterThan(share(t, of: 2, as: [2]), 0.98)
        XCTAssertGreaterThan(share(t, of: 5, as: [5]), 0.97)
        XCTAssertGreaterThan(share(t, of: 6, as: [6]), 0.95)
        XCTAssertEqual(share(t, of: 7, as: [7]), 1)
    }

    func testACloudInMetresInAFootDrawingIsMeasuredInTheDrawing() throws {
        // The file is in metres; the drawing is in feet and the cloud is placed 1000 ft east.
        let cloud = try makeCloud(name: "placed")
        let k = 3.28084
        let (r, t) = try run(cloud, metersPerUnit: 0.3048, toDrawing: { Point3D(x: $0.x * k + 1000, y: $0.y * k, z: $0.z * k) })
        XCTAssertGreaterThan(r.groundCover, 0.97)
        XCTAssertGreaterThan(share(t, of: 2, as: [2]), 0.98)
        XCTAssertGreaterThan(share(t, of: 6, as: [6]), 0.95)
        // The cell is a third of a metre or more, whatever unit it is counted in.
        XCTAssertGreaterThanOrEqual(r.cellSize * 0.3048, 0.329)
    }

    func testClassesToKeepAreKeptAndHandWorkGoesOnTop() throws {
        // A file delivered with everything as class 9 (water) but meant to be kept; and one with it reclassified.
        let cloud = try makeCloud(written: 9, name: "kept")
        var keep = CloudAutoClassifier.Options()
        keep.keepClasses = [9]
        let (r, _) = try run(cloud, options: keep)
        XCTAssertEqual(r.count(9), Int(r.points), "every point was class 9 and 9 is kept")
        // Not kept: reclassified, and a hand region (everything east of x = 90 is road) is applied last.
        let (r2, t2) = try run(cloud, after: { p, c in p.x > 90 ? 11 : c })
        XCTAssertEqual(r2.count(9), 0)
        XCTAssertGreaterThan(r2.count(11), 0)
        XCTAssertGreaterThan(share(t2, of: 2, as: [2, 11]), 0.98)
        // The drawing's own classes (64 and up) are kept unless told otherwise. (The old LAS point formats this
        // test writes hold only classes 0 to 31, so this is asked of the model directly.)
        let file = try LasFile(url: cloud.url)
        let hier = PointCloudHierarchy(info: file.copc!, entries: try file.hierarchy())
        let bounds = Bounds2D(minX: 0, minY: 0, maxX: 100, maxY: 80)
        let model = try CloudAutoClassifier.model(file: file, hierarchy: hier, toDrawing: { $0 }, bounds: bounds, metersPerUnit: 1)
        let onGround = Point3D(x: 20, y: 20, z: Self.ground(20, 20))
        XCTAssertEqual(model.classify(onGround, original: 70), 70)
        XCTAssertEqual(model.classify(onGround, original: 1), 2)
        var not = CloudAutoClassifier.Options(); not.keepUserClasses = false
        let model2 = try CloudAutoClassifier.model(file: file, hierarchy: hier, toDrawing: { $0 }, bounds: bounds, metersPerUnit: 1, options: not)
        XCTAssertEqual(model2.classify(onGround, original: 70), 2)
        // The ground it found is the ground: within a few centimetres all over, the building's footprint included.
        for (x, y) in [(10.0, 10.0), (45.0, 30.0), (90.0, 70.0), (56.0, 59.0)] {
            XCTAssertEqual(model.groundElevation(at: Point2D(x: x, y: y)), Self.ground(x, y), accuracy: (x, y) == (56.0, 59.0) ? 0.25 : 0.08, "ground at \(x),\(y)")
        }
    }

    func testSteepGroundIsStillGround() throws {
        // A bank at 1 in 3 across a flat site: no trees, no buildings. All of it is ground.
        var pts: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] = []
        var rng = SplitMix(seed: 5)
        func z(_ x: Double) -> Double { x < 40 ? 50 : (x < 70 ? 50 + (x - 40) / 3 : 60) }
        for _ in 0..<60_000 { let x = rng.next() * 110, y = rng.next() * 60; pts.append((x, y, z(x) + (rng.next() - 0.5) * 0.05, 100, 0, 0, 0, 0)) }
        let las = scratch.appendingPathComponent("bank.las")
        try PointCloudIndexerTests().writeLegacyLAS(points: pts, to: las)
        let copc = scratch.appendingPathComponent("bank.copc.laz")
        _ = try PointCloudIndexer.build(source: try LasFile(url: las), to: copc)
        let file = try LasFile(url: copc), hier = PointCloudHierarchy(info: file.copc!, entries: try file.hierarchy())
        let out = scratch.appendingPathComponent("bank-classified.copc.laz")
        let r = try CloudAutoClassifier.classify(file: file, hierarchy: hier, toDrawing: { $0 }, bounds: Bounds2D(minX: 0, minY: 0, maxX: 110, maxY: 60), metersPerUnit: 1, to: out)
        XCTAssertGreaterThan(Double(r.count(2)) / Double(r.points), 0.97, "\(r.counts)")
        XCTAssertEqual(r.count(6), 0)
    }

    func testRegionsApplyInOrderEachToTheClassTheLastLeft() {
        var c = PointCloud(name: "c", path: "/x.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let box = [Point2D(x: 10, y: 10), Point2D(x: 20, y: 10), Point2D(x: 20, y: 20), Point2D(x: 10, y: 20)]
        let whole = [Point2D(x: -1, y: -1), Point2D(x: 101, y: -1), Point2D(x: 101, y: 101), Point2D(x: -1, y: 101)]
        // A box made ground by hand; then "the whole cloud, only what is Unclassified, becomes vegetation".
        // The box's points were Unclassified in the file but are ground now, and stay ground.
        c.classRegions = [PointCloudClassRegion(vertices: box, toClass: 2), PointCloudClassRegion(vertices: whole, fromClass: 1, toClass: 5)]
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 1), original: 1), 2)
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 1), original: 1), 5)
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 1), original: 6), 6)
        // One region can build on another: Unclassified → low vegetation everywhere, then low vegetation above 5 → high.
        c.classRegions = [PointCloudClassRegion(vertices: whole, fromClass: 1, toClass: 3), PointCloudClassRegion(vertices: whole, minZ: 5, fromClass: 3, toClass: 5)]
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 2), original: 1), 3)
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 8), original: 1), 5)
        // The other way round the second has nothing to act on yet.
        c.classRegions.reverse()
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 8), original: 1), 3)
    }

    func testClassifyGroundFromASurfaceLeavesTheRestOfTheSiteAlone() throws {
        // A classified cloud (ground, trees, a building) and a surface over its western half only.
        let cs = CloudSurfaceTests()
        try cs.setUpWithError()
        defer { try? cs.tearDownWithError() }
        let copc = try cs.makeTerrainCloud()
        let f = try LasFile(url: copc)
        let hier = PointCloudHierarchy(info: f.copc!, entries: try f.hierarchy())
        let r = try CloudSurfaceBuilder.build(file: f, hierarchy: hier, options: .init(cellSize: 2, filter: .groundFilter, detail: 0, ground: .init(maxWindow: 20, initialThreshold: 0.2, maxThreshold: 2.5)),
                                              window: (Point2D(x: 0, y: 0), Point2D(x: 50, y: 80)), toDrawing: { $0 })
        let surface = TinSurface(name: "West", vertices: r.vertices, triangles: r.triangles)
        let out = scratch.appendingPathComponent("half.copc.laz")
        let (n, ground) = try GroundClassifier.classify(file: f, hierarchy: hier, ground: SurfaceQuery(surface: surface), toDrawing: { $0 }, tolerance: 0.3, to: out)
        XCTAssertEqual(n, 72_000)
        XCTAssertGreaterThan(ground, 24_000); XCTAssertLessThan(ground, 31_000)   // the western half's ground
        let cf = try LasFile(url: out)
        let ch = PointCloudHierarchy(info: cf.copc!, entries: try cf.hierarchy())
        var east = [UInt8: Int](), all = [UInt8: Int]()
        for e in ch.entries.values { let b = cf.decode(try cf.records(of: e)); for i in 0..<b.count { all[b.classification[i], default: 0] += 1; if b.point(i, header: cf.header).x > 52 { east[b.classification[i], default: 0] += 1 } } }
        // East of the surface nothing was touched: its ground is still ground. (It used to be struck off.)
        XCTAssertEqual(east[1] ?? 0, 0)
        XCTAssertGreaterThan(east[2] ?? 0, 24_000)
        XCTAssertGreaterThan(all[2] ?? 0, 55_000)
        XCTAssertEqual(all[5], 6000); XCTAssertEqual(all[6], 6000)
    }

    func testCellSizeFollowsDensityAndStaysInMemory() {
        let b = Bounds2D(minX: 0, minY: 0, maxX: 1000, maxY: 1000)
        // Sparse: 1 point per 4 m² → 2 m spacing → the 2 m ceiling.
        XCTAssertEqual(CloudAutoClassifier.cellSize(bounds: b, points: 250_000, metersPerUnit: 1, options: .init()), 2, accuracy: 1e-9)
        // Dense: the 0.33 m floor would be 9.2 million cells; coarsened until it is under six.
        let dense = CloudAutoClassifier.cellSize(bounds: b, points: 400_000_000, metersPerUnit: 1, options: .init())
        XCTAssertGreaterThan(dense, 0.33)
        XCTAssertLessThanOrEqual((1000 / dense).rounded(.up) * (1000 / dense).rounded(.up), 6_000_000)
        // Asked for outright, in metres, in a foot drawing.
        var o = CloudAutoClassifier.Options(); o.cellSize = 1
        XCTAssertEqual(CloudAutoClassifier.cellSize(bounds: b, points: 1_000_000, metersPerUnit: 0.3048, options: o), 1 / 0.3048, accuracy: 1e-9)
    }

    func testSlidingWindowMatchesTheSlowWay() {
        // The ground filter's fast min and max against the obvious ones.
        var rng = SplitMix(seed: 9)
        let nx = 37, ny = 23
        let z = (0..<(nx * ny)).map { _ in rng.next() * 10 }
        for hw in [1, 3, 7, 40] {
            var fast = z, tmp = z
            GroundFilter.erode(&fast, &tmp, nx: nx, ny: ny, hw: hw)
            var fastMax = z
            GroundFilter.dilate(&fastMax, &tmp, nx: nx, ny: ny, hw: hw)
            for iy in 0..<ny { for ix in 0..<nx {
                var lo = Double.infinity, hi = -Double.infinity
                for y in max(0, iy - hw)...min(ny - 1, iy + hw) { for x in max(0, ix - hw)...min(nx - 1, ix + hw) { lo = min(lo, z[y * nx + x]); hi = max(hi, z[y * nx + x]) } }
                XCTAssertEqual(fast[iy * nx + ix], lo); XCTAssertEqual(fastMax[iy * nx + ix], hi)
            } }
        }
    }
}

/// A cloud's placement in space: unit, attitude (what registration sets), then the plan placement.
final class CloudPlacementTests: XCTestCase {
    private func near(_ a: Point3D, _ b: Point3D, _ tol: Double = 1e-9) -> Bool { abs(a.x - b.x) < tol && abs(a.y - b.y) < tol && abs(a.z - b.z) < tol }

    func testTransform3DTurnsMovesAndUndoes() {
        // A quarter turn about the vertical through (10, 0, 0) takes (11, 0, 5) to (10, 1, 5).
        let turn = Transform3D.rotation(angle: .pi / 2, axis: Point3D(x: 0, y: 0, z: 1), through: Point3D(x: 10, y: 0, z: 0))
        XCTAssertTrue(near(turn.apply(Point3D(x: 11, y: 0, z: 5)), Point3D(x: 10, y: 1, z: 5)))
        XCTAssertTrue(turn.isLevel)
        XCTAssertEqual(turn.tilt, 0, accuracy: 1e-9)
        XCTAssertEqual(turn.heading, 90, accuracy: 1e-9)
        // A 10° lean about the east axis is not level, leans by 10°, and comes undone.
        let lean = Transform3D.rotation(angle: 10 * .pi / 180, axis: Point3D(x: 1, y: 0, z: 0))
        XCTAssertFalse(lean.isLevel)
        XCTAssertEqual(lean.tilt, 10, accuracy: 1e-9)
        let p = Point3D(x: 3, y: -4, z: 12)
        XCTAssertTrue(near(try XCTUnwrap(lean.inverse).apply(lean.apply(p)), p))
        // One after another, in that order.
        let both = turn.then(lean).then(.translation(Point3D(x: 0, y: 0, z: 2)))
        var q = lean.apply(turn.apply(p)); q.z += 2
        XCTAssertTrue(near(both.apply(p), q))
        XCTAssertEqual(both.determinant, 1, accuracy: 1e-12)
        // A plan move carried into space agrees with the plan move and leaves elevations alone.
        let plan = Transform2D.rotation(angle: 0.3, about: Point2D(x: 5, y: 5)).concatenated(.translation(Vector2D(dx: 7, dy: -2)))
        let lifted = Transform3D(plan: plan).apply(p)
        XCTAssertEqual(lifted.x, plan.apply(p.plan).x, accuracy: 1e-12); XCTAssertEqual(lifted.y, plan.apply(p.plan).y, accuracy: 1e-12); XCTAssertEqual(lifted.z, p.z)
    }

    func testARegisteredCloudGoesToTheDrawingAndBack() throws {
        // A cloud in metres in a foot drawing, placed at 1000, 2000 and turned 30° in plan.
        var c = PointCloud(name: "c", path: "/x.copc.laz", placement: BlockPlacement(position: Point2D(x: 1000, y: 2000), rotation: .pi / 6), unit: .meter,
                           minimum: Point3D(x: 0, y: 0, z: 10), maximum: Point3D(x: 50, y: 40, z: 30))
        let p = Point3D(x: 12, y: 7, z: 20)
        let before = c.toDrawing(p, drawingUnit: .foot)
        XCTAssertTrue(c.isLevel)
        XCTAssertTrue(near(c.toFile(before, drawingUnit: .foot), p, 1e-9))
        // Registration: every point of it, where it stands, is leaned 5° about a north line through 1010, 2000, 40 and raised 2.
        let move = Transform3D.rotation(angle: 5 * .pi / 180, axis: Point3D(x: 0, y: 1, z: 0), through: Point3D(x: 1010, y: 2000, z: 40)).then(.translation(Point3D(x: 0, y: 0, z: 2)))
        c = c.applying(move)
        XCTAssertFalse(c.isLevel)
        // Each point is now where the move puts where it was.
        for q in [p, Point3D(x: 0, y: 0, z: 10), Point3D(x: 50, y: 40, z: 30)] {
            var plain = c; plain.attitude = nil
            let was = plain.toDrawing(q, drawingUnit: .foot)
            XCTAssertTrue(near(c.toDrawing(q, drawingUnit: .foot), move.apply(was), 1e-7), "\(q)")
            XCTAssertTrue(near(c.toFile(c.toDrawing(q, drawingUnit: .foot), drawingUnit: .foot), q, 1e-7))
        }
        // The plan placement is what it was: MOVE and ROTATE go on working on top of the registration.
        XCTAssertEqual(c.placement.position, Point2D(x: 1000, y: 2000))
        let shifted = c.applying(Transform2D.translation(Vector2D(dx: 100, dy: 0)))
        XCTAssertTrue(near(shifted.toDrawing(p, drawingUnit: .foot), Point3D(x: c.toDrawing(p, drawingUnit: .foot).x + 100, y: c.toDrawing(p, drawingUnit: .foot).y, z: c.toDrawing(p, drawingUnit: .foot).z), 1e-7))
        // Extents and elevation range come from all eight corners, since a lean lifts one side.
        let level = PointCloud(name: "l", path: "/x", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 10, z: 5))
        let leaned = level.applying(Transform3D.rotation(angle: atan(0.1), axis: Point3D(x: 0, y: -1, z: 0)))   // east end up 1 in 10
        XCTAssertEqual(leaned.elevationRange(drawingUnit: .foot).upperBound, (100 * 0.1 + 5) / (1.01).squareRoot(), accuracy: 1e-6)
        XCTAssertEqual(level.elevationRange(drawingUnit: .foot), 0...5)
        // A level cloud's file box over a window is the window at any elevation; a leaned one's is bounded.
        let window = Bounds2D(minX: 40, minY: 2, maxX: 60, maxY: 8)
        XCTAssertEqual(level.fileBox(over: window, drawingUnit: .foot).lo.z, -.infinity)
        let box = leaned.fileBox(over: window, drawingUnit: .foot)
        XCTAssertTrue(box.lo.z.isFinite && box.hi.z.isFinite)
        // Everything of the leaned cloud that is over the window is inside the box.
        for x in stride(from: 0.0, through: 100, by: 2.5) { for z in [0.0, 2.5, 5] {
            let f = Point3D(x: x, y: 5, z: z), d = leaned.toDrawing(f, drawingUnit: .foot)
            if d.x >= window.minX, d.x <= window.maxX { XCTAssertTrue(f.x >= box.lo.x - 1e-9 && f.x <= box.hi.x + 1e-9 && f.z >= box.lo.z - 1e-9 && f.z <= box.hi.z + 1e-9, "\(f)") }
        } }
        // A drawing saved before clouds could be registered reads as it always did.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(level)) as! [String: Any]
        old["attitude"] = nil
        XCTAssertNil(try JSONDecoder().decode(PointCloud.self, from: JSONSerialization.data(withJSONObject: old)).attitude)
        XCTAssertEqual(try JSONDecoder().decode(PointCloud.self, from: JSONEncoder().encode(leaned)), leaned)
    }

    func testCropsAndRegionsGoWithTheirCloud() {
        var c = PointCloud(name: "c", path: "/x", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 20))
        let box = [Point2D(x: 10, y: 10), Point2D(x: 30, y: 10), Point2D(x: 30, y: 20), Point2D(x: 10, y: 20)]
        c.crops = [PointCloudCrop(vertices: box, minZ: 2, maxZ: 8), PointCloudCrop(vertices: [], volume: .prism(box, minZ: 2, maxZ: 8))]
        c.classRegions = [PointCloudClassRegion(vertices: box, toClass: 6)]
        let inside = Point3D(x: 20, y: 15, z: 5), outside = Point3D(x: 50, y: 50, z: 5)
        XCTAssertTrue(c.passesCrops(inside)); XCTAssertFalse(c.passesCrops(outside))
        // Moved 200 east in plan: the crops and the region are 200 east too.
        let moved = c.applying(Transform2D.translation(Vector2D(dx: 200, dy: 0)))
        XCTAssertTrue(moved.passesCrops(Point3D(x: 220, y: 15, z: 5)))
        XCTAssertFalse(moved.passesCrops(inside))
        XCTAssertEqual(moved.classification(of: Point3D(x: 220, y: 15, z: 5), original: 1), 6)
        // Registered: turned a quarter turn about the origin and raised 3. Where the box was is now north of it, 3 higher.
        let reg = c.applying(Transform3D.rotation(angle: .pi / 2, axis: Point3D(x: 0, y: 0, z: 1)).then(.translation(Point3D(x: 0, y: 0, z: 3))))
        XCTAssertTrue(reg.passesCrops(Point3D(x: -15, y: 20, z: 8)))
        XCTAssertFalse(reg.passesCrops(Point3D(x: -15, y: 20, z: 4.9)), "below the raised bottom of the box")
        XCTAssertFalse(reg.passesCrops(inside))
        XCTAssertEqual(reg.classification(of: Point3D(x: -15, y: 20, z: 8), original: 1), 6)
    }
}

/// The crop box: what is inside it, where its grips are, and what dragging one does.
final class CropBoxTests: XCTestCase {
    private func near(_ a: Point3D, _ b: Point3D, _ tol: Double = 1e-9) -> Bool { abs(a.x - b.x) < tol && abs(a.y - b.y) < tol && abs(a.z - b.z) < tol }

    func testTheVolumeIsTheBoxAtAnyTurn() {
        var rng = SplitMix(seed: 8)
        for turn in [0.0, 0.5, .pi / 2, 2.2, -1.1] {
            let b = CropBox(center: Point3D(x: 100, y: 50, z: 20), length: 30, width: 12, height: 8, rotation: turn)
            let v = b.volume
            XCTAssertEqual(v.pieces.count, 1); XCTAssertEqual(v.pieces[0].planes.count, 6)
            for _ in 0..<400 {
                let p = Point3D(x: 70 + rng.next() * 60, y: 25 + rng.next() * 50, z: 12 + rng.next() * 16)
                XCTAssertEqual(v.contains(p), b.contains(p), "\(p) at turn \(turn)")
            }
            // Its outline in plan is its four corners.
            XCTAssertEqual(v.footprints.first?.count, 4)
            XCTAssertNotNil(v.bounds)
        }
        // Through a crop, kept and inverted.
        var c = PointCloud(name: "c", path: "/x", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 200, y: 100, z: 40))
        let box = CropBox(center: Point3D(x: 100, y: 50, z: 20), length: 30, width: 12, height: 8, rotation: .pi / 2)
        c.crops = [PointCloudCrop(box: box)]
        XCTAssertTrue(c.passesCrops(Point3D(x: 100, y: 60, z: 20)), "turned a quarter turn, the box reaches 15 north")
        XCTAssertFalse(c.passesCrops(Point3D(x: 110, y: 50, z: 20)))
        XCTAssertFalse(c.passesCrops(Point3D(x: 100, y: 50, z: 25)), "above the top")
        c.crops[0].inverted = true
        XCTAssertFalse(c.passesCrops(Point3D(x: 100, y: 60, z: 20)))
        XCTAssertTrue(c.passesCrops(Point3D(x: 100, y: 50, z: 25)), "inverted, what is above the box is kept")
    }

    func testDraggingASideMovesOnlyThatSide() {
        let b = CropBox(center: Point3D(x: 0, y: 0, z: 10), length: 20, width: 10, height: 6, rotation: 0.3)
        // The grip on side 0 is in the middle of that side; dragged 5 further out along the box's own x.
        let grip = b.position(of: .side(0))
        XCTAssertTrue(near(grip, Point3D(x: 10 * cos(0.3), y: 10 * sin(0.3), z: 10)))
        let out = b.dragging(.side(0), to: Point3D(x: 15 * cos(0.3) + 3 * -sin(0.3), y: 15 * sin(0.3) + 3 * cos(0.3), z: 99))
        XCTAssertEqual(out.length, 25, accuracy: 1e-9)
        XCTAssertEqual(out.width, 10, accuracy: 1e-9); XCTAssertEqual(out.height, 6, accuracy: 1e-9); XCTAssertEqual(out.rotation, 0.3)
        // The opposite side has not moved, and the dragged side is under the cursor's reach along x.
        XCTAssertTrue(near(out.position(of: .side(2)), b.position(of: .side(2)), 1e-9))
        XCTAssertEqual(out.local(out.position(of: .side(0)).plan).x + out.local(b.center.plan).x * -1, 15, accuracy: 1e-9)
        // Pushed in past the far side it stops a hair short of it and does not turn inside out.
        let squashed = b.dragging(.side(0), to: Point3D(x: -500, y: 0, z: 0), minimum: 0.5)
        XCTAssertEqual(squashed.length, 0.5, accuracy: 1e-9)
        XCTAssertTrue(near(squashed.position(of: .side(2)), b.position(of: .side(2)), 1e-9))
    }

    func testCornersTopBottomMoveAndTurn() {
        let b = CropBox(center: Point3D(x: 50, y: 50, z: 10), length: 20, width: 10, height: 6)
        // A corner dragged out: the opposite corner stays.
        let c = b.dragging(.corner(0), to: Point3D(x: 70, y: 62, z: 0))
        XCTAssertEqual(c.length, 30, accuracy: 1e-9); XCTAssertEqual(c.width, 17, accuracy: 1e-9)
        XCTAssertTrue(near(c.position(of: .corner(2)), b.position(of: .corner(2)), 1e-9))
        XCTAssertTrue(near(c.position(of: .corner(0)), Point3D(x: 70, y: 62, z: 10), 1e-9))
        // Top up 4: the bottom stays; bottom up 2: the top stays.
        let t = b.dragging(.top, to: Point3D(x: 0, y: 0, z: 17))
        XCTAssertEqual(t.top, 17, accuracy: 1e-12); XCTAssertEqual(t.bottom, 7, accuracy: 1e-12)
        let u = b.dragging(.bottom, to: Point3D(x: 0, y: 0, z: 9))
        XCTAssertEqual(u.bottom, 9, accuracy: 1e-12); XCTAssertEqual(u.top, 13, accuracy: 1e-12)
        XCTAssertEqual(b.dragging(.bottom, to: Point3D(x: 0, y: 0, z: 99), minimum: 1).height, 1, accuracy: 1e-12)
        // Moved: same size, new middle, same height.
        let m = b.dragging(.move, to: Point3D(x: 10, y: -5, z: 123))
        XCTAssertTrue(near(m.center, Point3D(x: 10, y: -5, z: 10))); XCTAssertEqual(m.length, 20)
        // Turned: the middle stays, the turn grip points at the cursor.
        let r = b.dragging(.rotate, to: Point3D(x: 50, y: 80, z: 0))
        XCTAssertEqual(r.rotation, .pi / 2, accuracy: 1e-12)
        XCTAssertTrue(near(r.center, b.center))
        XCTAssertTrue(near(r.position(of: .rotate, arm: 5), Point3D(x: 50, y: 65, z: 10), 1e-9))
        XCTAssertEqual(CropBox.handles.count, 12)
    }

    func testABoxFollowsItsCloudAndSurvivesSaving() throws {
        var c = PointCloud(name: "c", path: "/x", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 200, y: 100, z: 40))
        c.crops = [PointCloudCrop(box: CropBox(around: Bounds2D(minX: 10, minY: 10, maxX: 30, maxY: 20), z: 2...8))]
        XCTAssertEqual(c.crops[0].box?.length, 20); XCTAssertEqual(c.crops[0].box?.center.z, 5)
        XCTAssertTrue(c.passesCrops(Point3D(x: 20, y: 15, z: 5)))
        // The cloud moved in plan: the box with it, still a box with grips.
        let moved = c.applying(Transform2D.rotation(angle: .pi / 2, about: .zero))
        let box = try XCTUnwrap(moved.crops[0].box)
        XCTAssertEqual(box.rotation, .pi / 2, accuracy: 1e-9)
        XCTAssertTrue(near(box.center, Point3D(x: -15, y: 20, z: 5), 1e-9))
        XCTAssertTrue(moved.passesCrops(Point3D(x: -15, y: 20, z: 5)))
        XCTAssertFalse(moved.passesCrops(Point3D(x: 20, y: 15, z: 5)))
        // Leaned by registration: the same piece is still cropped, but it is no longer an upright box.
        let leaned = c.applying(Transform3D.rotation(angle: 0.2, axis: Point3D(x: 1, y: 0, z: 0), through: Point3D(x: 20, y: 15, z: 5)))
        XCTAssertNil(leaned.crops[0].box)
        XCTAssertTrue(leaned.passesCrops(Point3D(x: 20, y: 15, z: 5)))
        // Saved and read back with its box; a crop saved before there were boxes has none.
        let back = try JSONDecoder().decode(PointCloud.self, from: JSONEncoder().encode(moved))
        XCTAssertEqual(back.crops[0].box, moved.crops[0].box)
        XCTAssertEqual(back, moved)
        let plain = try JSONDecoder().decode(PointCloudCrop.self, from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","name":"Crop","vertices":[],"inverted":false,"isEnabled":true}"#.utf8))
        XCTAssertNil(plain.box)
    }
}

/// Draping a line onto a cloud.
final class CloudDrapeTests: XCTestCase {
    static func ground(_ x: Double, _ y: Double) -> Double { 100 + 0.05 * x + 0.02 * y + 0.3 * sin(x / 7) }

    /// A cloud as a list: ground everywhere but under a building (x 50–62, y 20–28), whose roof is 6 up.
    private func cloud() -> [(Point3D, Int)] {
        var rng = SplitMix(seed: 31)
        var out: [(Point3D, Int)] = []
        for _ in 0..<120_000 {
            let x = rng.next() * 100, y = rng.next() * 40
            if x >= 50, x <= 62, y >= 20, y <= 28 { out.append((Point3D(x: x, y: y, z: Self.ground(56, 24) + 6 + (rng.next() - 0.5) * 0.04), 6)) }
            else { out.append((Point3D(x: x, y: y, z: Self.ground(x, y) + (rng.next() - 0.5) * 0.04), 2)) }
        }
        // A patch of bushes over the ground between x 20 and 30 on the line y = 24.
        for _ in 0..<6000 { let x = 20 + rng.next() * 10, y = 22 + rng.next() * 4; out.append((Point3D(x: x, y: y, z: Self.ground(x, y) + 0.3 + rng.next() * 1.5), 4)) }
        return out
    }

    private func strip(_ pts: [(Point3D, Int)], half: Double) -> (Point2D, Point2D) -> [CloudDrape.Sample] {
        { a, b in
            let len = a.distance(to: b), d = (b - a) * (1 / len)
            return pts.compactMap { p, c in
                let v = p.plan - a, along = v.dx * d.dx + v.dy * d.dy, across = abs(v.dx * d.dy - v.dy * d.dx)
                return along >= -half && along <= len + half && across <= half ? CloudDrape.Sample(along: along, z: p.z, cls: c) : nil
            }
        }
    }

    func testALineTakesTheGroundUnderItByEachRule() throws {
        let pts = cloud()
        let line = [Point2D(x: 2, y: 24), Point2D(x: 98, y: 24)]
        var o = CloudDrape.Options(rule: .ground, searchWidth: 0.5, spacing: 2)
        let g = try XCTUnwrap(CloudDrape.drape(line, options: o, strip: strip(pts, half: 0.5)))
        XCTAssertEqual(g.points.count, 49, "a vertex every 2 along 96, and both ends")
        XCTAssertEqual(g.points.first?.plan, line[0]); XCTAssertEqual(g.points.last?.plan, line[1])
        // Ground class: on the ground everywhere, the bushes ignored, and bridged straight under the building.
        for p in g.points where p.x < 49 || p.x > 63 { XCTAssertEqual(p.z, Self.ground(p.x, 24), accuracy: 0.05, "x \(p.x)") }
        let under = g.points.filter { $0.x > 51 && $0.x < 61 }
        XCTAssertFalse(under.isEmpty)
        for p in under { XCTAssertLessThan(p.z, Self.ground(56, 24) + 1, "no ground is seen under the roof: bridged, not on the roof") }
        XCTAssertGreaterThan(g.interpolated, 3)
        XCTAssertEqual(g.longestGap, 12, accuracy: 4.1)
        // Highest: over the bushes and up on the roof.
        o.rule = .highest
        let h = try XCTUnwrap(CloudDrape.drape(line, options: o, strip: strip(pts, half: 0.5)))
        XCTAssertEqual(try XCTUnwrap(h.points.first { abs($0.x - 56) < 1.1 }).z, Self.ground(56, 24) + 6, accuracy: 0.05)
        XCTAssertGreaterThan(try XCTUnwrap(h.points.first { abs($0.x - 26) < 1.1 }).z, Self.ground(26, 24) + 1)
        XCTAssertEqual(h.interpolated, 0)
        // Lowest: under the bushes (their ground is seen through them), on the roof where nothing else is.
        o.rule = .lowest
        let l = try XCTUnwrap(CloudDrape.drape(line, options: o, strip: strip(pts, half: 0.5)))
        XCTAssertEqual(try XCTUnwrap(l.points.first { abs($0.x - 26) < 1.1 }).z, Self.ground(26, 24), accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(l.points.first { abs($0.x - 56) < 1.1 }).z, Self.ground(56, 24) + 6, accuracy: 0.05)
        // The ends are read from both sides of them, so on a slope they are not pulled toward the inside of the line.
        XCTAssertEqual(try XCTUnwrap(g.points.first).z, Self.ground(2, 24), accuracy: 0.012)
        XCTAssertEqual(try XCTUnwrap(g.points.last).z, Self.ground(98, 24), accuracy: 0.012)
        // Median, off the bushes and the building, is the ground.
        o.rule = .median
        let m = try XCTUnwrap(CloudDrape.drape([Point2D(x: 5, y: 8), Point2D(x: 95, y: 8)], options: o, strip: strip(pts, half: 0.5)))
        for p in m.points { XCTAssertEqual(p.z, Self.ground(p.x, 8), accuracy: 0.05) }
    }

    func testVerticesBendsWeedingAndNothingThere() throws {
        let pts = cloud()
        // A line with a bend: its own vertices are kept, and with no spacing they are all there is.
        let bent = [Point2D(x: 5, y: 5), Point2D(x: 40, y: 5), Point2D(x: 40, y: 15)]
        let own = try XCTUnwrap(CloudDrape.drape(bent, options: .init(rule: .median, searchWidth: 0.5, spacing: 0), strip: strip(pts, half: 0.5)))
        XCTAssertEqual(own.points.map(\.plan), bent)
        XCTAssertEqual(own.points[1].z, Self.ground(40, 5), accuracy: 0.05)
        // Spaced, then weeded: on ground that is nearly a plane most of the vertices say nothing and go; the bend stays.
        let spaced = try XCTUnwrap(CloudDrape.drape(bent, options: .init(rule: .median, searchWidth: 0.5, spacing: 1), strip: strip(pts, half: 0.5)))
        XCTAssertEqual(spaced.points.count, 46)
        let weeded = try XCTUnwrap(CloudDrape.drape(bent, options: .init(rule: .median, searchWidth: 0.5, spacing: 1, weed: 0.05), strip: strip(pts, half: 0.5)))
        XCTAssertLessThan(weeded.points.count, 20)
        XCTAssertTrue(weeded.points.contains { $0.plan == bent[1] })
        XCTAssertEqual(weeded.stations, 46)
        // What was dropped was within the tolerance of the line that is left.
        for p in spaced.points {
            guard let k = weeded.points.indices.dropLast().first(where: { i in
                let a = weeded.points[i].plan, b = weeded.points[i + 1].plan
                return abs(a.distance(to: p.plan) + p.plan.distance(to: b) - a.distance(to: b)) < 1e-6
            }) else { return XCTFail("\(p) is off the weeded line") }
            let a = weeded.points[k], b = weeded.points[k + 1]
            let t = a.plan.distance(to: p.plan) / max(a.plan.distance(to: b.plan), 1e-12)
            XCTAssertEqual(p.z, a.z + (b.z - a.z) * t, accuracy: 0.05 + 1e-9)
        }
        // A closed line comes back closed: as many vertices as it has corners, no repeat of the first.
        let square = [Point2D(x: 10, y: 10), Point2D(x: 20, y: 10), Point2D(x: 20, y: 18), Point2D(x: 10, y: 18)]
        let ring = try XCTUnwrap(CloudDrape.drape(square, closed: true, options: .init(rule: .median, searchWidth: 0.5, spacing: 0), strip: strip(pts, half: 0.5)))
        XCTAssertEqual(ring.points.map(\.plan), square)
        // Off the cloud altogether there is nothing to drape onto.
        XCTAssertNil(CloudDrape.drape([Point2D(x: 500, y: 500), Point2D(x: 600, y: 500)], options: .init(searchWidth: 0.5, spacing: 5), strip: strip(pts, half: 0.5)))
        // Half off it: the part off the cloud runs level from the last place something was read.
        let half = try XCTUnwrap(CloudDrape.drape([Point2D(x: 80, y: 10), Point2D(x: 120, y: 10)], options: .init(rule: .median, searchWidth: 0.5, spacing: 5), strip: strip(pts, half: 0.5)))
        XCTAssertEqual(try XCTUnwrap(half.points.last).z, try XCTUnwrap(half.points.first { abs($0.x - 100) < 0.1 }).z, accuracy: 1e-9)
        XCTAssertGreaterThan(half.interpolated, 0)
        // The rule on its own: a stray below does not decide Lowest; Ground with no ground points reads nothing.
        let s = (0..<100).map { CloudDrape.Sample(along: 0, z: 10 + Double($0) * 0.01, cls: 1) } + [CloudDrape.Sample(along: 0, z: -50, cls: 7)]
        XCTAssertEqual(try XCTUnwrap(CloudDrape.elevation(s, rule: .lowest)), 10.04, accuracy: 0.011)
        XCTAssertNil(CloudDrape.elevation(s, rule: .ground))
        XCTAssertNil(CloudDrape.elevation([], rule: .median))
    }
}
