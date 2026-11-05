import XCTest
@testable import CivilCore

final class PointCloudConverterTests: XCTestCase {
    var scratch: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("civil-conv-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true) }
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    func decodeAll(_ url: URL) throws -> (LasFile, PointBlock) {
        let f = try LasFile(url: url)
        var all = PointBlock()
        for c in try f.chunks() {
            let b = f.decode(try f.records(of: c))
            all.count += b.count; all.xyz += b.xyz; all.intensity += b.intensity; all.classification += b.classification
            if let rgb = b.rgb { all.rgb = (all.rgb ?? []) + rgb }
        }
        return (f, all)
    }

    func testTextXYZWithHeaderAndCommas() throws {
        let url = scratch.appendingPathComponent("pts.csv")
        try "X,Y,Z,R,G,B\n1000.5,2000.25,10.125,255,128,0\n1001.5,2001.25,11.125,0,0,255\nbad line\n1002.5,2002.25,12.125,10,20,30\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(PointCloudConverter.needsConversion(url))
        let out = scratch.appendingPathComponent("pts.las")
        let r = try PointCloudConverter.convertToLAS(url, to: out)
        XCTAssertEqual(r.pointCount, 3); XCTAssertTrue(r.hasColor); XCTAssertEqual(r.skipped, 2)
        let (f, b) = try decodeAll(out)
        XCTAssertEqual(f.header.pointFormat, 7)
        XCTAssertEqual(b.point(1, header: f.header).x, 1001.5, accuracy: 0.0005)
        XCTAssertEqual(b.point(2, header: f.header).z, 12.125, accuracy: 0.0005)
        XCTAssertEqual(b.rgb?[0], 255 * 257); XCTAssertEqual(b.rgb?[5], 255 * 257)
        XCTAssertEqual(f.header.min.x, 1000.5, accuracy: 1e-9); XCTAssertEqual(f.header.max.z, 12.125, accuracy: 1e-9)
    }

    func testPTSIntensity() throws {
        let url = scratch.appendingPathComponent("scan.pts")
        try "2\n5.0 6.0 7.0 -2048 10 20 30\n5.5 6.5 7.5 2047 40 50 60\n".write(to: url, atomically: true, encoding: .utf8)
        let out = scratch.appendingPathComponent("scan.las")
        let r = try PointCloudConverter.convertToLAS(url, to: out)
        XCTAssertEqual(r.pointCount, 2); XCTAssertEqual(r.skipped, 1)   // the count line
        let (_, b) = try decodeAll(out)
        XCTAssertEqual(b.intensity[0], 0); XCTAssertEqual(b.intensity[1], 65520)
        XCTAssertEqual(b.rgb?[3], 40 * 257)
    }

    func testPLYBinaryAndASCII() throws {
        var bin = Data("ply\nformat binary_little_endian 1.0\ncomment made by test\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nproperty float intensity\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n".utf8)
        let pts: [(Float, Float, Float, UInt8, UInt8, UInt8, Float)] = [(1, 2, 3, 255, 0, 0, 0.5), (4, 5, 6, 0, 255, 0, 1.0), (7, 8, 9.5, 0, 0, 255, 0.0)]
        for p in pts { bin.appendLE(p.0.bitPattern); bin.appendLE(p.1.bitPattern); bin.appendLE(p.2.bitPattern); bin.append(p.3); bin.append(p.4); bin.append(p.5); bin.appendLE(p.6.bitPattern) }
        bin.append(3); bin.appendLE(Int32(0)); bin.appendLE(Int32(1)); bin.appendLE(Int32(2))
        let url = scratch.appendingPathComponent("mesh.ply")
        try bin.write(to: url)
        let probe = try PointCloudConverter.probe(url)
        XCTAssertEqual(probe.pointCount, 3); XCTAssertTrue(probe.hasColor)
        let out = scratch.appendingPathComponent("mesh.las")
        let r = try PointCloudConverter.convertToLAS(url, to: out)
        XCTAssertEqual(r.pointCount, 3)
        let (f, b) = try decodeAll(out)
        XCTAssertEqual(b.point(2, header: f.header).z, 9.5, accuracy: 0.0005)
        XCTAssertEqual(b.rgb?[4], 65535); XCTAssertEqual(b.intensity[0], 32767); XCTAssertEqual(b.intensity[1], 65535)

        let ascii = scratch.appendingPathComponent("ascii.ply")
        try "ply\nformat ascii 1.0\nelement vertex 2\nproperty double x\nproperty double y\nproperty double z\nproperty uchar classification\nend_header\n100.001 200.002 300.003 2\n101 201 301 6\n".write(to: ascii, atomically: true, encoding: .utf8)
        let out2 = scratch.appendingPathComponent("ascii.las")
        let r2 = try PointCloudConverter.convertToLAS(ascii, to: out2)
        XCTAssertEqual(r2.pointCount, 2); XCTAssertFalse(r2.hasColor)
        let (f2, b2) = try decodeAll(out2)
        XCTAssertEqual(f2.header.pointFormat, 6)
        XCTAssertEqual(b2.point(0, header: f2.header).y, 200.002, accuracy: 0.0005)
        XCTAssertEqual(b2.classification, [2, 6])
    }

    // MARK: E57

    /// Writes a two-scan E57: scaled-integer XYZ, 8-bit colour, float intensity,
    /// an invalid-state field, a pose on the second scan, and continuous bit
    /// streams split across two data packets.
    func writeE57(points: [(Double, Double, Double, Int, Int, Int, Float, Int)], scan2: [(Double, Double, Double)], to url: URL) throws {
        func physical(_ logical: Int) -> Int { (logical / 1020) * 1024 + logical % 1020 }
        var logical = Data(count: 48)   // header patched last
        struct F { let name: String; let bits: Int; let values: [UInt64] }
        func section(_ fields: [F], packets: Int, count: Int) -> (Data, Int) {
            // Continuous bitstreams per field, split across packets at byte boundaries.
            var streams: [[UInt8]] = []
            for f in fields {
                var bytes: [UInt8] = [], acc: UInt64 = 0, nbits = 0
                for v in f.values {
                    acc |= v << UInt64(nbits); nbits += f.bits
                    while nbits >= 8 { bytes.append(UInt8(acc & 0xFF)); acc >>= 8; nbits -= 8 }
                }
                if nbits > 0 { bytes.append(UInt8(acc & 0xFF)) }
                streams.append(bytes)
            }
            var body = Data()
            let sectionStart = logical.count
            body.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, 0])
            body.appendLE(UInt64(0))                       // section length, patched
            body.appendLE(UInt64(physical(sectionStart + 32)))
            body.appendLE(UInt64(0))
            for p in 0..<packets {
                var pk = Data()
                var parts: [[UInt8]] = []
                for s in streams {
                    let lo = s.count * p / packets, hi = s.count * (p + 1) / packets
                    parts.append(Array(s[lo..<hi]))
                }
                let payload = parts.reduce(0) { $0 + $1.count }
                var len = 6 + 2 * streams.count + payload
                let pad = (4 - len % 4) % 4; len += pad
                pk.append(1); pk.append(0); pk.appendLE(UInt16(len - 1)); pk.appendLE(UInt16(streams.count))
                for s in parts { pk.appendLE(UInt16(s.count)) }
                for s in parts { pk.append(contentsOf: s) }
                pk.append(Data(count: pad))
                body.append(pk)
            }
            var len = Data(); len.appendLE(UInt64(body.count))
            body.replaceSubrange(8..<16, with: len)
            return (body, sectionStart)
        }
        // Scan 1 fields.
        let s1 = section([
            F(name: "cartesianX", bits: 18, values: points.map { UInt64(Int64(($0.0 / 0.001).rounded()) + 100_000) }),
            F(name: "cartesianY", bits: 18, values: points.map { UInt64(Int64(($0.1 / 0.001).rounded()) + 100_000) }),
            F(name: "cartesianZ", bits: 18, values: points.map { UInt64(Int64(($0.2 / 0.001).rounded()) + 100_000) }),
            F(name: "colorRed", bits: 8, values: points.map { UInt64($0.3) }),
            F(name: "colorGreen", bits: 8, values: points.map { UInt64($0.4) }),
            F(name: "colorBlue", bits: 8, values: points.map { UInt64($0.5) }),
            F(name: "intensity", bits: 32, values: points.map { UInt64($0.6.bitPattern) }),
            F(name: "cartesianInvalidState", bits: 2, values: points.map { UInt64($0.7) }),
        ], packets: 2, count: points.count)
        logical.append(s1.0)
        while logical.count % 4 != 0 { logical.append(0) }
        let s2 = section([
            F(name: "cartesianX", bits: 18, values: scan2.map { UInt64(Int64(($0.0 / 0.001).rounded()) + 100_000) }),
            F(name: "cartesianY", bits: 18, values: scan2.map { UInt64(Int64(($0.1 / 0.001).rounded()) + 100_000) }),
            F(name: "cartesianZ", bits: 18, values: scan2.map { UInt64(Int64(($0.2 / 0.001).rounded()) + 100_000) }),
        ], packets: 1, count: scan2.count)
        logical.append(s2.0)
        while logical.count % 4 != 0 { logical.append(0) }
        let xmlStart = logical.count
        let scaled = #"type="ScaledInteger" minimum="-100000" maximum="100000" scale="0.001" offset="0""#
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <e57Root type="Structure" xmlns="http://www.astm.org/COMMIT/E57/2010-e57-v1.0">
        <formatName type="String"><![CDATA[ASTM E57 3D Imaging Data File]]></formatName>
        <data3D type="Vector" allowHeterogeneousChildren="1">
        <vectorChild type="Structure">
        <name type="String"><![CDATA[Scan 1]]></name>
        <colorLimits type="Structure"><colorRedMinimum type="Integer">0</colorRedMinimum><colorRedMaximum type="Integer">255</colorRedMaximum></colorLimits>
        <intensityLimits type="Structure"><intensityMinimum type="Float">0</intensityMinimum><intensityMaximum type="Float">1</intensityMaximum></intensityLimits>
        <points type="CompressedVector" fileOffset="\(physical(s1.1))" recordCount="\(points.count)">
        <prototype type="Structure">
        <cartesianX \(scaled)/><cartesianY \(scaled)/><cartesianZ \(scaled)/>
        <colorRed type="Integer" minimum="0" maximum="255"/><colorGreen type="Integer" minimum="0" maximum="255"/><colorBlue type="Integer" minimum="0" maximum="255"/>
        <intensity type="Float" precision="single" minimum="0" maximum="1"/>
        <cartesianInvalidState type="Integer" minimum="0" maximum="2"/>
        </prototype><codecs type="Vector" allowHeterogeneousChildren="1"/>
        </points>
        </vectorChild>
        <vectorChild type="Structure">
        <name type="String"><![CDATA[Scan 2]]></name>
        <pose type="Structure">
        <rotation type="Structure"><w type="Float">0.7071067811865476</w><x type="Float">0</x><y type="Float">0</y><z type="Float">0.7071067811865476</z></rotation>
        <translation type="Structure"><x type="Float">1000</x><y type="Float">2000</y><z type="Float">50</z></translation>
        </pose>
        <points type="CompressedVector" fileOffset="\(physical(s2.1))" recordCount="\(scan2.count)">
        <prototype type="Structure"><cartesianX \(scaled)/><cartesianY \(scaled)/><cartesianZ \(scaled)/></prototype><codecs type="Vector" allowHeterogeneousChildren="1"/>
        </points>
        </vectorChild>
        </data3D>
        </e57Root>
        """
        let xmlData = Data(xml.utf8)
        logical.append(xmlData)
        // Header.
        var h = Data(); h.append(contentsOf: Array("ASTM-E57".utf8)); h.appendLE(UInt32(1)); h.appendLE(UInt32(0))
        h.appendLE(UInt64(0)); h.appendLE(UInt64(physical(xmlStart))); h.appendLE(UInt64(xmlData.count)); h.appendLE(UInt64(1024))
        logical.replaceSubrange(0..<48, with: h)
        // Paginate: 1020 data bytes + 4 CRC bytes (zeros; readers may skip CRC checks).
        var phys = Data()
        var i = 0
        while i < logical.count {
            let n = min(1020, logical.count - i)
            phys.append(logical[i..<(i + n)])
            if n < 1020 { phys.append(Data(count: 1020 - n)) }
            phys.append(Data(count: 4))
            i += n
        }
        var lenData = Data(); lenData.appendLE(UInt64(phys.count))
        phys.replaceSubrange(16..<24, with: lenData)
        try phys.write(to: url)
    }

    func testE57RoundTrip() throws {
        var pts: [(Double, Double, Double, Int, Int, Int, Float, Int)] = []
        var rng = SplitMix(seed: 5)
        for i in 0..<1500 {
            pts.append((rng.next() * 60 - 30, rng.next() * 60 - 30, rng.next() * 20, Int(rng.next() * 255), Int(rng.next() * 255), Int(rng.next() * 255), Float(rng.next()), i % 100 == 0 ? 1 : 0))
        }
        let scan2: [(Double, Double, Double)] = [(1, 0, 0), (0, 1, 0), (2.5, -1.5, 3)]
        let url = scratch.appendingPathComponent("test.e57")
        try writeE57(points: pts, scan2: scan2, to: url)
        let probe = try PointCloudConverter.probe(url)
        XCTAssertEqual(probe.pointCount, 1503); XCTAssertEqual(probe.scans, 2); XCTAssertTrue(probe.hasColor)
        let reader = try E57Reader(url: url)
        XCTAssertEqual(reader.scans[0].fields.count, 8)
        XCTAssertEqual(reader.scans[0].fields[0].bits, 18)
        let out = scratch.appendingPathComponent("test.las")
        let r = try PointCloudConverter.convertToLAS(url, to: out)
        XCTAssertEqual(r.skipped, 15)
        XCTAssertEqual(r.pointCount, 1503 - 15)
        let (f, b) = try decodeAll(out)
        // Scan 1 values round-trip at the 1 mm scale.
        var k = 0
        for p in pts where p.7 == 0 {
            let q = b.point(k, header: f.header)
            XCTAssertEqual(q.x, p.0, accuracy: 0.0011); XCTAssertEqual(q.y, p.1, accuracy: 0.0011); XCTAssertEqual(q.z, p.2, accuracy: 0.0011)
            XCTAssertEqual(Int(b.rgb![3 * k]), p.3 * 257, "red at \(k)")
            XCTAssertEqual(Double(b.intensity[k]), Double(p.6) * 65535, accuracy: 1)
            k += 1
        }
        // Scan 2: rotated 90° about Z and translated.
        let s0 = b.point(k, header: f.header), s1 = b.point(k + 1, header: f.header), s2 = b.point(k + 2, header: f.header)
        XCTAssertEqual(s0.x, 1000, accuracy: 0.002); XCTAssertEqual(s0.y, 2001, accuracy: 0.002); XCTAssertEqual(s0.z, 50, accuracy: 0.002)
        XCTAssertEqual(s1.x, 999, accuracy: 0.002); XCTAssertEqual(s1.y, 2000, accuracy: 0.002)
        XCTAssertEqual(s2.x, 1001.5, accuracy: 0.002); XCTAssertEqual(s2.y, 2002.5, accuracy: 0.002); XCTAssertEqual(s2.z, 53, accuracy: 0.002)
        // The converted LAS indexes like any other.
        let copc = scratch.appendingPathComponent("test.copc.laz")
        var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 300
        let ir = try PointCloudIndexer.build(source: f, to: copc, options: opts)
        XCTAssertEqual(ir.pointCount, 1488)
    }
}
