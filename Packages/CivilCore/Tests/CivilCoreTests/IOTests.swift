import XCTest
@testable import CivilCore

final class PointFileTests: XCTestCase {
    func testPENZDSpaceDelimitedWithQuotedDescriptions() {
        let text = """
        1 19857.2577 20260.4556 100.3058 "GRND"
        2 19875.4801 20207.7198 101.0929 "TOP OF CURB"
        """
        let fmt = PointFileFormat.detect(text)
        XCTAssertEqual(fmt.name, PointFileFormat.penzdSpace.name)
        let r = fmt.parse(text)
        XCTAssertEqual(r.points.count, 2)
        XCTAssertEqual(r.points[0].easting, 19857.2577)
        XCTAssertEqual(r.points[0].northing, 20260.4556)
        XCTAssertEqual(r.points[1].rawDescription, "TOP OF CURB")
    }

    func testENZCommaAutoNumbers() {
        let text = "1639000.3635,1744537.7775,6321.37\n1639000.3635,1744536.7775,6321.38\n"
        let fmt = PointFileFormat.detect(text)
        XCTAssertEqual(fmt.columns.count, 3)
        let r = fmt.parse(text, startingNumber: 100)
        XCTAssertEqual(r.points.map(\.number), [100, 101])
        XCTAssertEqual(r.points[0].elevation, 6321.37)
    }

    func testRoundTrip() {
        let pts = [CogoPoint(number: 7, location: Point3D(easting: 1, northing: 2, elevation: 3), rawDescription: "IP 1")]
        let text = PointFileFormat.pnezdComma.serialize(pts)
        let back = PointFileFormat.pnezdComma.parse(text).points
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].northing, 2); XCTAssertEqual(back[0].easting, 1); XCTAssertEqual(back[0].rawDescription, "IP 1")
    }
}

final class CustomPointFileFormatTests: XCTestCase {
    func testACustomFormatWithHeaderSkippedColumnsAndNames() {
        // A data collector export: two title lines, then name, code to ignore, easting, northing, elevation, description, tab delimited.
        let f = PointFileFormat(name: "Collector", columns: [.name, .skip, .easting, .northing, .elevation, .description], delimiter: .tab, headerLines: 2, writesHeader: true, decimals: 2)
        XCTAssertNil(f.problem)
        XCTAssertEqual(f.columnCode, "Nm-ENZD"); XCTAssertEqual(f.suggestedName, "Nm-ENZD (tab delimited)")
        let text = "Job 42\nName\tCode\tE\tN\tZ\tDesc\nCP1\t7\t500.126\t1000.5\t98.76\tCONTROL POINT, MAG NAIL\n\t\t510\t1010\t\t\nbad line\n"
        let r = f.parse(text, startingNumber: 50)
        XCTAssertEqual(r.points.count, 2); XCTAssertEqual(r.skippedLines, 1)
        XCTAssertEqual(r.points[0].name, "CP1"); XCTAssertEqual(r.points[0].number, 50)
        XCTAssertEqual(r.points[0].easting, 500.126); XCTAssertEqual(r.points[0].northing, 1000.5); XCTAssertEqual(r.points[0].elevation, 98.76)
        XCTAssertEqual(r.points[0].rawDescription, "CONTROL POINT, MAG NAIL")
        // Empty leading columns of a tab-delimited line stay columns; a missing elevation is 0.
        XCTAssertNil(r.points[1].name); XCTAssertEqual(r.points[1].easting, 510); XCTAssertEqual(r.points[1].elevation, 0); XCTAssertEqual(r.points[1].number, 51)
        // Written back: a header line, two decimals, and it reads the same.
        let out = f.serialize(r.points)
        XCTAssertTrue(out.hasPrefix("Point name\t\tEasting\tNorthing\tElevation\tDescription\nCP1\t\t500.13\t1000.50\t98.76\tCONTROL POINT, MAG NAIL\n"))
        var again = f; again.headerLines = 1
        let back = again.parse(out).points
        XCTAssertEqual(back.count, 2); XCTAssertEqual(back[0].name, "CP1"); XCTAssertEqual(back[0].northing, 1000.5); XCTAssertEqual(back[1].easting, 510)
    }

    func testSemicolonsDescriptionsInTheMiddleAndNoElevation() {
        let f = PointFileFormat(name: "DE", columns: [.number, .description, .easting, .northing], delimiter: .semicolon)
        let pts = f.parse("1;IP;10.5;20.25\n2;\"A;B\";11;21\n").points
        XCTAssertEqual(pts.map(\.number), [1, 2]); XCTAssertEqual(pts[0].rawDescription, "IP"); XCTAssertEqual(pts[1].rawDescription, "A;B")
        XCTAssertEqual(pts[1].northing, 21); XCTAssertEqual(pts[0].elevation, 0)
        // A description holding the delimiter is quoted on the way out, so it comes back whole.
        XCTAssertEqual(f.parse(f.serialize(pts)).points.map(\.rawDescription), ["IP", "A;B"])
        // Space delimited with names: an empty name is written as "" and stays its own column.
        let s = PointFileFormat(name: "S", columns: [.number, .name, .northing, .easting, .elevation, .description], delimiter: .space)
        let two = [CogoPoint(number: 1, name: nil, location: Point3D(easting: 1, northing: 2, elevation: 3), rawDescription: "TOP OF CURB"), CogoPoint(number: 2, name: "BM 1", location: Point3D(easting: 4, northing: 5, elevation: 6), rawDescription: "")]
        let round = s.parse(s.serialize(two)).points
        XCTAssertEqual(round.count, 2); XCTAssertNil(round[0].name); XCTAssertEqual(round[0].rawDescription, "TOP OF CURB"); XCTAssertEqual(round[1].name, "BM 1"); XCTAssertEqual(round[1].easting, 4)
    }

    func testProblemsOldFilesAndChoosingAFormat() throws {
        XCTAssertNotNil(PointFileFormat(name: "x", columns: [.number, .northing, .elevation], delimiter: .comma).problem)
        XCTAssertNotNil(PointFileFormat(name: "x", columns: [.northing, .easting, .easting], delimiter: .comma).problem)
        XCTAssertNotNil(PointFileFormat(name: " ", columns: [.northing, .easting], delimiter: .comma).problem)
        XCTAssertNil(PointFileFormat(name: "x", columns: [.skip, .northing, .skip, .easting], delimiter: .comma).problem)
        XCTAssertTrue(PointFileFormat.pnezdComma.isBuiltIn)
        // A format saved before headers and decimals existed still loads.
        let old = try JSONDecoder().decode(PointFileFormat.self, from: Data(#"{"name":"Mine","columns":["P","E","N","Z"],"delimiter":"space"}"#.utf8))
        XCTAssertEqual(old.decimals, 4); XCTAssertEqual(old.headerLines, 0); XCTAssertFalse(old.writesHeader); XCTAssertFalse(old.isBuiltIn)
        XCTAssertEqual(try JSONDecoder().decode(PointFileFormat.self, from: JSONEncoder().encode(old)), old)
        // A file only a user's format reads is matched to it; a standard file still gets the standard format.
        let mine = PointFileFormat(name: "Mine", columns: [.name, .easting, .northing, .elevation], delimiter: .semicolon, headerLines: 1)
        XCTAssertEqual(PointFileFormat.detect("Name;E;N;Z\nA;1;2;3\nB;4;5;6\n", among: [mine]).name, "Mine")
        XCTAssertEqual(PointFileFormat.detect("1,200,100,5,IP\n2,210,110,6,IP\n", among: [mine]).columns, PointFileFormat.pnezdComma.columns)
    }
}

final class LandXMLTests: XCTestCase {
    func testReadsPointsSurfaceAndAlignment() throws {
        let xml = """
        <?xml version="1.0"?>
        <LandXML xmlns="http://www.landxml.org/schema/LandXML-1.2" version="1.2">
          <Units><Metric linearUnit="meter" areaUnit="squareMeter"/></Units>
          <CgPoints><CgPoint name="12" desc="GRND">200.0 100.0 50.5</CgPoint></CgPoints>
          <Surfaces><Surface name="EG"><Definition surfType="TIN">
            <Pnts><P id="1">0 0 10</P><P id="2">0 100 10</P><P id="3">100 0 20</P><P id="4">100 100 20</P></Pnts>
            <Faces><F>1 3 2</F><F>2 3 4</F><F i="1">1 2 4</F></Faces>
          </Definition></Surface></Surfaces>
          <Alignments><Alignment name="Road A" staStart="1000" length="0">
            <CoordGeom>
              <Line><Start>0 0</Start><End>0 50</End></Line>
              <Curve rot="ccw" radius="50"><Start>0 50</Start><Center>50 50</Center><End>50 100</End><PI>0 100</PI></Curve>
              <Line><Start>50 100</Start><End>150 100</End></Line>
            </CoordGeom>
            <Profile name="P"><ProfAlign name="Layout"><PVI>1000 10</PVI><ParaCurve length="40">1100 12</ParaCurve><PVI>1200 10</PVI></ProfAlign></Profile>
          </Alignment></Alignments>
        </LandXML>
        """
        let r = try LandXMLReader.read(data: Data(xml.utf8))
        XCTAssertEqual(r.unit, .meter)
        XCTAssertEqual(r.points.count, 1)
        XCTAssertEqual(r.points[0].number, 12)
        XCTAssertEqual(r.points[0].easting, 100); XCTAssertEqual(r.points[0].northing, 200)
        XCTAssertEqual(r.surfaces.count, 1)
        XCTAssertEqual(r.surfaces[0].triangles.count, 2)  // invisible face dropped
        XCTAssertEqual(r.surfaces[0].vertices[2].easting, 0); XCTAssertEqual(r.surfaces[0].vertices[2].northing, 100)
        XCTAssertEqual(r.alignments.count, 1)
        let a = r.alignments[0]
        XCTAssertEqual(a.startingStation, 1000)
        XCTAssertEqual(a.pis.count, 3)
        XCTAssertEqual(a.pis[1].radius, 50)
        let g = AlignmentGeometry(alignment: a)
        XCTAssertEqual(g.entities.count, 3)
        XCTAssertEqual(g.length, 50 + 50 * .pi / 2 + 100, accuracy: 1e-6)
        XCTAssertEqual(a.profiles.count, 1)
        XCTAssertEqual(a.profiles[0].pvis[1].curveLength, 40)
    }

    func testWriterRoundTrip() throws {
        var project = Project(name: "RT", linearUnit: .meter)
        project.points = [CogoPoint(number: 1, location: Point3D(easting: 10, northing: 20, elevation: 30), rawDescription: "A")]
        let tri = DelaunayTriangulator.triangulate([Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 2), Point3D(x: 0, y: 10, z: 3), Point3D(x: 10, y: 10, z: 4)])
        project.surfaces = [TinSurface(name: "EG", vertices: tri.vertices, triangles: tri.triangles)]
        var al = Alignment(name: "A", startingStation: 0, pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 100, y: 0), radius: 40), AlignmentPI(location: Point2D(x: 100, y: 100))])
        al.profiles = [Profile(name: "FG", kind: .layout, pvis: [ProfilePVI(station: 0, elevation: 10), ProfilePVI(station: 80, elevation: 12, curveLength: 30), ProfilePVI(station: 160, elevation: 10)])]
        project.alignments = [al]
        let data = LandXMLWriter.write(project: project)
        let back = try LandXMLReader.read(data: data)
        XCTAssertEqual(back.points.count, 1)
        XCTAssertEqual(back.points[0].easting, 10, accuracy: 1e-6)
        XCTAssertEqual(back.surfaces[0].triangles.count, 2)
        XCTAssertEqual(back.alignments[0].pis.count, 3)
        XCTAssertEqual(back.alignments[0].pis[1].radius!, 40, accuracy: 1e-6)
        XCTAssertEqual(AlignmentGeometry(alignment: back.alignments[0]).length, AlignmentGeometry(alignment: al).length, accuracy: 1e-4)
        XCTAssertEqual(back.alignments[0].profiles[0].pvis.count, 3)
    }

    func testProjectCodecRoundTrip() throws {
        var p = Project(name: "X")
        p.points = [CogoPoint(number: 1, location: Point3D(x: 1, y: 2, z: 3), rawDescription: "d")]
        let data = try ProjectCodec.encode(p)
        let back = try ProjectCodec.decode(data)
        XCTAssertEqual(back, p)
    }
}

final class CivilContainerTests: XCTestCase {
    private func sample() -> Project {
        var p = Project(name: "Container")
        p.points = (1...50).map { CogoPoint(number: $0, location: Point3D(x: Double($0), y: Double($0 * 2), z: 100 + Double($0) / 10), rawDescription: "GS") }
        p.entities.append(DrawingEntity(geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 10, y: 5))))
        return p
    }

    func testContainerRoundTripAndHeader() throws {
        let p = sample()
        let data = try ProjectCodec.encode(p)
        XCTAssertEqual(Array(data.prefix(4)), Array("CIVL".utf8))
        XCTAssertTrue(ProjectCodec.isContainer(data))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("rawDescription"), "payload must not be plain JSON")
        XCTAssertEqual(try ProjectCodec.decode(data), p)
        let summary = try XCTUnwrap(try ProjectCodec.summary(of: data))
        XCTAssertEqual(summary.name, "Container")
        XCTAssertEqual(summary.points, 50)
        XCTAssertEqual(summary.entities, 1)
        XCTAssertEqual(summary.formatVersion, Project.formatVersion)
        XCTAssertLessThan(data.count, try ProjectCodec.encodeJSON(p).count, "LZFSE should shrink the JSON")
    }

    func testEveryCompressionDecodes() throws {
        let p = sample()
        for c in [ProjectCodec.PayloadCompression.none, .lzfse, .zlib] {
            XCTAssertEqual(try ProjectCodec.decode(try ProjectCodec.encode(p, compression: c)), p, "\(c)")
        }
    }

    func testLegacyJSONStillOpens() throws {
        let p = sample()
        let json = try ProjectCodec.encodeJSON(p)
        XCTAssertEqual(json.first, UInt8(ascii: "{"))
        XCTAssertEqual(try ProjectCodec.decode(json), p)
        XCTAssertNil(try ProjectCodec.summary(of: json))
        XCTAssertEqual(try ProjectCodec.decode(Data("  \n{\"formatVersion\":3,\"name\":\"Old\",\"linearUnit\":\"meter\"}".utf8)).name, "Old")
    }

    func testCorruptionAndForeignFilesAreRejected() throws {
        var data = try ProjectCodec.encode(sample())
        data[data.count / 2] ^= 0xFF
        XCTAssertThrowsError(try ProjectCodec.decode(data)) { e in
            guard case ProjectCodec.CodecError.corrupt = e else { return XCTFail("\(e)") }
        }
        XCTAssertThrowsError(try ProjectCodec.decode(Data("<xml/>".utf8))) { e in
            XCTAssertEqual(e as? ProjectCodec.CodecError, .notACivilFile)
        }
        var newer = try ProjectCodec.encode(sample())
        newer[4] = 9 // container major 9
        // header CRC no longer matches, so it is reported as damaged rather than newer…
        XCTAssertThrowsError(try ProjectCodec.decode(newer))
        // …unless the header checksum is recomputed, when it is reported as a newer container.
        let crc = ProjectCodec.crc32(newer.subdata(in: 0..<12))
        newer.replaceSubrange(12..<16, with: withUnsafeBytes(of: crc.littleEndian) { Data($0) })
        XCTAssertThrowsError(try ProjectCodec.decode(newer)) { e in
            XCTAssertEqual(e as? ProjectCodec.CodecError, .newerContainer(major: 9))
        }
    }

    func testUnknownChunksAreSkipped() throws {
        let p = sample()
        var data = try ProjectCodec.encode(p)
        // Splice a chunk of an unknown type right after the header.
        var chunk = Data("XTRA".utf8); let payload = Data("future".utf8)
        chunk.append(withUnsafeBytes(of: UInt32(payload.count).littleEndian) { Data($0) })
        chunk.append(payload)
        var crcBody = Data("XTRA".utf8); crcBody.append(payload)
        chunk.append(withUnsafeBytes(of: ProjectCodec.crc32(crcBody).littleEndian) { Data($0) })
        data.insert(contentsOf: chunk, at: 16)
        XCTAssertEqual(try ProjectCodec.decode(data), p)
    }
}
