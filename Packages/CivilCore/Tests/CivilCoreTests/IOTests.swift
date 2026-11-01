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
