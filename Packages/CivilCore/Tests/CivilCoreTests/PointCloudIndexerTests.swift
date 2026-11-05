import XCTest
@testable import CivilCore

final class PointCloudIndexerTests: XCTestCase {
    var scratch: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("civil-pc-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true) }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    /// Writes an uncompressed LAS 1.2 point format 3 file (xyz, intensity, class, gps, rgb).
    func writeLegacyLAS(points: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)], to url: URL) throws {
        var d = Data()
        var h = LasHeader()
        h.versionMajor = 1; h.versionMinor = 2; h.headerSize = 227
        h.pointFormat = 3; h.recordLength = 34; h.isCompressed = false
        h.pointCount = UInt64(points.count); h.vlrCount = 1
        h.scale = Point3D(x: 0.001, y: 0.001, z: 0.001); h.offset = Point3D(x: 1000, y: 2000, z: 0)
        h.min = Point3D(x: points.map { $0.0 }.min()!, y: points.map { $0.1 }.min()!, z: points.map { $0.2 }.min()!)
        h.max = Point3D(x: points.map { $0.0 }.max()!, y: points.map { $0.1 }.max()!, z: points.map { $0.2 }.max()!)
        let wkt = #"PROJCS["Test",GEOGCS["NAD83",UNIT["degree",0.0174532925199433]],UNIT["metre",1]]"#
        h.pointDataOffset = UInt32(227 + 54 + wkt.utf8.count + 1)
        let full = CopcWriter.headerBytes(h)
        d.append(full.prefix(227))
        d.appendLE(UInt16(0)); d.appendPadded("LASF_Projection", 16); d.appendLE(UInt16(2112)); d.appendLE(UInt16(wkt.utf8.count + 1)); d.appendPadded("WKT", 32)
        d.append(Data((wkt + "\0").utf8))
        for p in points {
            let (ix, iy, iz) = h.integer(Point3D(x: p.0, y: p.1, z: p.2))
            d.appendLE(ix); d.appendLE(iy); d.appendLE(iz)
            d.appendLE(p.3)                          // intensity
            d.append(UInt8(1 | (1 << 3)))            // return 1 of 1
            d.append(p.4)                            // classification
            d.append(UInt8(bitPattern: -5))          // scan angle rank
            d.append(UInt8(0)); d.appendLE(UInt16(7)) // user data, point source
            d.appendLE(Double(123456.5))             // gps time
            d.appendLE(p.5); d.appendLE(p.6); d.appendLE(p.7)
        }
        try d.write(to: url)
    }

    func makePoints(_ n: Int, seed: UInt64 = 7) -> [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] {
        var rng = SplitMix(seed: seed)
        return (0..<n).map { _ in
            let x = 1000 + rng.next() * 500, y = 2000 + rng.next() * 300, z = 10 + rng.next() * 40
            return (x, y, z, UInt16(rng.next() * 4000), UInt8(rng.next() < 0.7 ? 2 : 5), UInt16(rng.next() * 65535), UInt16(rng.next() * 65535), UInt16(rng.next() * 65535))
        }
    }

    func testLegacyLASReadsBack() throws {
        let pts = makePoints(1000)
        let url = scratch.appendingPathComponent("a.las")
        try writeLegacyLAS(points: pts, to: url)
        let f = try LasFile(url: url)
        XCTAssertEqual(f.header.pointFormat, 3)
        XCTAssertEqual(f.header.pointCount, 1000)
        XCTAssertEqual(f.crsUnit, .meter)
        let chunks = try f.chunks()
        XCTAssertEqual(chunks.count, 1)
        let b = f.decode(try f.records(of: chunks[0]))
        XCTAssertEqual(b.count, 1000)
        XCTAssertEqual(b.point(5, header: f.header).x, pts[5].0, accuracy: 0.0006)
        XCTAssertEqual(b.intensity[5], pts[5].3)
        XCTAssertEqual(b.classification[5], pts[5].4)
        XCTAssertEqual(b.rgb?[15], pts[5].5)
    }

    func testIndexesEveryPointExactlyOnce() throws {
        let pts = makePoints(60_000)
        let src = scratch.appendingPathComponent("b.las")
        try writeLegacyLAS(points: pts, to: src)
        let out = scratch.appendingPathComponent("b.copc.laz")
        var opts = PointCloudIndexer.Options()
        opts.leafPointLimit = 2000; opts.chunkPointLimit = 15_000; opts.samplingGrid = 16
        var phases: [PointCloudIndexer.Phase] = []
        let r = try PointCloudIndexer.build(source: try LasFile(url: src), to: out, options: opts, progress: { p, _ in if phases.last != p { phases.append(p) } })
        XCTAssertEqual(r.pointCount, 60_000)
        XCTAssertEqual(phases, PointCloudIndexer.Phase.allCases)
        XCTAssertGreaterThan(r.nodeCount, 8)
        XCTAssertGreaterThan(r.levels, 2)

        let f = try LasFile(url: out)
        XCTAssertTrue(f.isCOPC)
        XCTAssertEqual(f.header.version, "1.4")
        XCTAssertEqual(f.header.pointFormat, 7)
        XCTAssertTrue(f.header.isCompressed)
        XCTAssertEqual(f.header.pointCount, 60_000)
        XCTAssertEqual(f.header.recordLength, 36)
        XCTAssertEqual(f.crsUnit, .meter)
        XCTAssertEqual(f.vlrs.first?.userID, "copc")
        XCTAssertEqual(f.lazChunkSize, LasFile.variableChunkSize)
        let info = f.copc!
        XCTAssertEqual(info.spacing, 2 * info.halfSize / 16, accuracy: 1e-9)
        let hier = try f.hierarchy()
        XCTAssertEqual(hier.count, r.nodeCount)
        XCTAssertEqual(hier.reduce(0) { $0 + Int($1.pointCount) }, 60_000)
        XCTAssertTrue(hier.contains { $0.key == .root })
        // Each node's points lie in its cube; every node's parent exists.
        let keys = Set(hier.map(\.key))
        var seen: [String: Int] = [:]
        var sumIntensity = 0
        for e in hier {
            if let p = e.key.parent { XCTAssertTrue(keys.contains(p), "missing parent of \(e.key)") }
            let b = f.decode(try f.records(of: e))
            XCTAssertEqual(b.count, Int(e.pointCount))
            let cube = info.bounds(of: e.key)
            for i in 0..<b.count {
                let p = b.point(i, header: f.header)
                XCTAssertTrue(p.x >= cube.min.x - 1e-6 && p.x <= cube.max.x + 1e-6 && p.y >= cube.min.y - 1e-6 && p.y <= cube.max.y + 1e-6 && p.z >= cube.min.z - 1e-6 && p.z <= cube.max.z + 1e-6, "point \(p) outside \(e.key) cube \(cube.min) – \(cube.max)")
                let k = String(format: "%.3f|%.3f|%.3f", p.x, p.y, p.z)
                seen[k, default: 0] += 1
                sumIntensity += Int(b.intensity[i])
            }
        }
        var expected: [String: Int] = [:]
        for p in pts { expected[String(format: "%.3f|%.3f|%.3f", p.0, p.1, p.2), default: 0] += 1 }
        XCTAssertEqual(seen, expected)
        XCTAssertEqual(sumIntensity, pts.reduce(0) { $0 + Int($1.3) })
        // The root is a thinned overview, not everything.
        let root = hier.first { $0.key == .root }!
        XCTAssertLessThan(root.pointCount, 60_000)
        XCTAssertGreaterThan(root.pointCount, 100)
        // The whole file also reads sequentially as plain LAZ.
        let chunks = try f.chunks()
        XCTAssertEqual(chunks.count, hier.count)
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.pointCount }, 60_000)
        let firstChunk = f.decode(try f.records(of: chunks[0]))
        XCTAssertEqual(firstChunk.count, chunks[0].pointCount)
        // Legacy → extended record conversion kept the fields.
        let any = f.decode(try f.records(of: hier[0]))
        XCTAssertTrue(any.classification.allSatisfy { $0 == 2 || $0 == 5 })
        XCTAssertNotNil(any.rgb)
    }

    func testCopcInputIsRecognised() throws {
        let pts = makePoints(3000)
        let src = scratch.appendingPathComponent("c.las")
        try writeLegacyLAS(points: pts, to: src)
        let out = scratch.appendingPathComponent("c.copc.laz")
        var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 500
        _ = try PointCloudIndexer.build(source: try LasFile(url: src), to: out, options: opts)
        // Re-indexing a COPC file works too (format 7 → 7, no conversion).
        let out2 = scratch.appendingPathComponent("c2.copc.laz")
        let r2 = try PointCloudIndexer.build(source: try LasFile(url: out), to: out2, options: opts)
        XCTAssertEqual(r2.pointCount, 3000)
        XCTAssertTrue(try LasFile(url: out2).isCOPC)
    }

    func testIndexesAGHS() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: LasFileTests.aghs.path), "sample LAZ not present")
        let out = scratch.appendingPathComponent("aghs.copc.laz")
        let t0 = Date()
        var last: [PointCloudIndexer.Phase: Date] = [:]
        let r = try PointCloudIndexer.build(source: try LasFile(url: LasFileTests.aghs), to: out, progress: { p, f in if f >= 1 { last[p] = Date() } })
        let dt = Date().timeIntervalSince(t0)
        XCTAssertEqual(r.pointCount, 70_690_160)
        let f = try LasFile(url: out)
        let hier = try f.hierarchy()
        XCTAssertEqual(hier.reduce(0) { $0 + Int($1.pointCount) }, 70_690_160)
        let root = hier.first { $0.key == .root }!
        let b = f.decode(try f.records(of: root))
        XCTAssertEqual(b.count, Int(root.pointCount))
        print("AGHS index: \(String(format: "%.1f", dt)) s, \(r.nodeCount) nodes, \(r.levels) levels, root \(root.pointCount) pts, \(r.byteCount / 1_000_000) MB; phases \(last.sorted { $0.value < $1.value }.map { "\($0.key.rawValue) \(String(format: "%.1f", $0.value.timeIntervalSince(t0)))" })")
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
