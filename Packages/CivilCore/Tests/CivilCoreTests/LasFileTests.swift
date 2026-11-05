import XCTest
@testable import CivilCore

final class LasFileTests: XCTestCase {
    static let aghs = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/pix4dsurvey/AGHS/exports/AGHS_-_352982-Project-2025-04-25T21_14_32.859Z_-_Point_Cloud_2025-05-02_09-11-06.laz")

    func testUnitFromWKT() {
        XCTAssertEqual(LasFile.unit(fromWKT: #"COMPD_CS["x",PROJCS["NAD83 / California zone 5 (ftUS)",GEOGCS["NAD83",UNIT["degree",0.0174532925199433]],UNIT["US survey foot",0.304800609601219]]]"#), .usSurveyFoot)
        XCTAssertEqual(LasFile.unit(fromWKT: #"PROJCS["UTM",UNIT["metre",1]]"#), .meter)
        XCTAssertEqual(LasFile.unit(fromWKT: #"PROJCS["x",GEOGCS["NAD83",UNIT["degree",0.0174532925199433]],UNIT["foot",0.3048]]"#), .foot)
        XCTAssertNil(LasFile.unit(fromWKT: #"GEOGCS["NAD83",UNIT["degree",0.0174532925199433]]"#))
    }

    func testVoxelKeys() {
        let k = VoxelKey(level: 2, x: 3, y: 1, z: 2)
        XCTAssertEqual(k.parent, VoxelKey(level: 1, x: 1, y: 0, z: 1))
        XCTAssertEqual(k.child(7), VoxelKey(level: 3, x: 7, y: 3, z: 5))
        XCTAssertEqual(VoxelKey.root.children.count, 8)
        let info = CopcInfo(center: Point3D(x: 0, y: 0, z: 0), halfSize: 4, spacing: 1)
        let b = info.bounds(of: VoxelKey(level: 1, x: 1, y: 0, z: 1))
        XCTAssertEqual(b.min.x, 0); XCTAssertEqual(b.min.y, -4); XCTAssertEqual(b.min.z, 0); XCTAssertEqual(b.max.x, 4)
    }

    func testReadsAGHSHeaderAndChunks() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.aghs.path), "sample LAZ not present")
        let f = try LasFile(url: Self.aghs)
        XCTAssertEqual(f.header.version, "1.4")
        XCTAssertEqual(f.header.pointFormat, 7)
        XCTAssertTrue(f.header.isCompressed)
        XCTAssertEqual(f.header.recordLength, 36)
        XCTAssertEqual(f.header.extraBytes, 0)
        XCTAssertEqual(f.header.pointCount, 70_690_160)
        XCTAssertEqual(f.crsUnit, .usSurveyFoot)
        XCTAssertFalse(f.isCOPC)
        let chunks = try f.chunks()
        XCTAssertGreaterThan(chunks.count, 100)
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.pointCount }, 70_690_160)
        let first = try f.records(of: chunks[0])
        XCTAssertEqual(first.count, chunks[0].pointCount * 36)
        let block = f.decode(first)
        XCTAssertEqual(block.count, chunks[0].pointCount)
        XCTAssertNotNil(block.rgb)
        for i in stride(from: 0, to: block.count, by: 97) {
            let p = block.point(i, header: f.header)
            XCTAssertGreaterThanOrEqual(p.x, f.header.min.x - 1e-3); XCTAssertLessThanOrEqual(p.x, f.header.max.x + 1e-3)
            XCTAssertGreaterThanOrEqual(p.y, f.header.min.y - 1e-3); XCTAssertLessThanOrEqual(p.y, f.header.max.y + 1e-3)
            XCTAssertGreaterThanOrEqual(p.z, f.header.min.z - 1e-3); XCTAssertLessThanOrEqual(p.z, f.header.max.z + 1e-3)
        }
        // Full parallel decode: every point once, timing printed for the design numbers.
        let t0 = Date()
        var counts = [Int](repeating: 0, count: chunks.count)
        var failures = 0
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: chunks.count) { i in
            if let d = try? f.records(of: chunks[i]) { counts[i] = d.count / 36 } else { lock.lock(); failures += 1; lock.unlock() }
        }
        let dt = Date().timeIntervalSince(t0)
        XCTAssertEqual(failures, 0)
        XCTAssertEqual(counts.reduce(0, +), 70_690_160)
        print("AGHS decode: \(chunks.count) chunks, \(String(format: "%.1f", dt)) s, \(String(format: "%.1f", 70.69 / dt)) M points/s")
    }
}
