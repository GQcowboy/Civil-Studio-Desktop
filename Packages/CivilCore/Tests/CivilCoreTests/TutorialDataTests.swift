import XCTest
@testable import CivilCore

/// Reads the real Civil 3D 2025 tutorial datasets when the Parallels Windows
/// volume is mounted; skipped otherwise.
final class TutorialDataTests: XCTestCase {
    let dir = URL(fileURLWithPath: "/Volumes/[C] Windows 11.hidden/Program Files/Autodesk/AutoCAD 2025/C3D/Help/Civil Tutorials")

    private func require(_ name: String) throws -> URL {
        let u = dir.appendingPathComponent(name)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: u.path), "Civil 3D tutorial data not mounted")
        return u
    }

    func testExistingGroundPointsPENZD() throws {
        let u = try require("Existing Ground Points - PENZD.txt")
        let text = try String(contentsOf: u, encoding: .utf8)
        let fmt = PointFileFormat.detect(text)
        XCTAssertEqual(fmt.name, PointFileFormat.penzdSpace.name)
        let r = fmt.parse(text)
        XCTAssertEqual(r.points.count, 2405)
        XCTAssertEqual(r.points[0].number, 1)
        XCTAssertEqual(r.points[0].easting, 19857.2577, accuracy: 1e-9)
        XCTAssertEqual(r.points[0].northing, 20260.4556, accuracy: 1e-9)
        XCTAssertEqual(r.points[0].rawDescription, "GRND")
        let tri = DelaunayTriangulator.triangulate(r.points.map(\.location))
        XCTAssertGreaterThan(tri.triangles.count, 4000)
        let s = TinSurface(name: "EG", vertices: tri.vertices, triangles: tri.triangles)
        let st = s.statistics()!
        XCTAssertEqual(st.pointCount, tri.vertices.count)
        let contours = ContourBuilder.contours(for: s, minorInterval: 1, majorInterval: 5)
        XCTAssertGreaterThan(contours.count, 10)
    }

    func testEGSurfaceMetricLandXML() throws {
        let u = try require("EG_Surface_Metric.xml")
        let r = try LandXMLReader.read(url: u)
        XCTAssertEqual(r.unit, .meter)
        XCTAssertEqual(r.surfaces.count, 1)
        let s = r.surfaces[0]
        XCTAssertGreaterThan(s.vertices.count, 100)
        XCTAssertGreaterThan(s.triangles.count, 100)
        let q = SurfaceQuery(surface: s)
        let c = s.bounds!.center
        XCTAssertNotNil(q.elevation(at: c) ?? q.elevation(at: s.vertices[0].plan))
    }

    func testSurfaceAndAlignmentLandXML() throws {
        let u = try require("EG Surface and Alignment.xml")
        let r = try LandXMLReader.read(url: u)
        XCTAssertEqual(r.surfaces.count, 1)
        XCTAssertGreaterThanOrEqual(r.alignments.count, 1)
        for a in r.alignments {
            let g = AlignmentGeometry(alignment: a)
            XCTAssertGreaterThan(g.length, 0, a.name)
            XCTAssertTrue(g.warnings.isEmpty, "\(a.name): \(g.warnings)")
            // The sampled surface profile must cover the alignment.
            let p = ProfileGeometry.surfaceProfile(alignment: a, surface: r.surfaces[0], interval: 5)
            XCTAssertGreaterThan(p.samples.count, 10, a.name)
        }
    }

    func testGSGAlignmentsRoundTripThroughWriter() throws {
        let u = try require("GSG_alignments.xml")
        let r = try LandXMLReader.read(url: u)
        XCTAssertGreaterThan(r.alignments.count, 0)
        var p = Project(name: "GSG", linearUnit: r.unit ?? .foot)
        p.alignments = r.alignments
        let back = try LandXMLReader.read(data: LandXMLWriter.write(project: p))
        XCTAssertEqual(back.alignments.count, r.alignments.count)
        for (a, b) in zip(r.alignments, back.alignments) {
            XCTAssertEqual(AlignmentGeometry(alignment: a).length, AlignmentGeometry(alignment: b).length, accuracy: 1e-3, a.name)
        }
    }
}
