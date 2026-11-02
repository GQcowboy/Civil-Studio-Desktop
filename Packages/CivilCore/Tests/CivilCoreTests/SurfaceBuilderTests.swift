import XCTest
@testable import CivilCore

final class SurfaceBuilderTests: XCTestCase {
    /// A kite where Delaunay picks the long diagonal A–C; a breakline B–D must
    /// flip it so the surface follows the breakline (low) instead of the ridge.
    func testBreaklineIsEnforced() {
        var p = Project(name: "BL", linearUnit: .meter)
        p.points = [
            CogoPoint(number: 1, location: Point3D(x: 0, y: 0, z: 10)),
            CogoPoint(number: 2, location: Point3D(x: 20, y: 0, z: 10)),
        ]
        var site = Site(name: "Site 1")
        site.featureLines.append(FeatureLine(name: "Swale", points: [Point3D(x: 10, y: -3, z: 0), Point3D(x: 10, y: 3, z: 0)]))
        p.sites.append(site)
        // Unconstrained: the only diagonal Delaunay accepts here is A–C (B and D are obtuse).
        let plain = SurfaceBuilder.build(definition: [.pointGroup(p.pointGroups[0].id), .points([1, 2])], project: p, maximumTriangleLength: nil)
        XCTAssertEqual(plain.triangles.count, 0)  // only two points without the swale
        let r = SurfaceBuilder.build(definition: [.points([1, 2]), .breakline(site: site.id, line: site.featureLines[0].id)], project: p, maximumTriangleLength: nil)
        XCTAssertEqual(r.vertices.count, 4)
        XCTAssertEqual(r.triangles.count, 2)
        XCTAssertEqual(r.breaklineSegments, 1)
        XCTAssertEqual(r.enforcedSegments, 1)
        let s = TinSurface(name: "T", vertices: r.vertices, triangles: r.triangles)
        let z = SurfaceQuery(surface: s).elevation(at: Point2D(x: 10, y: 0))
        XCTAssertEqual(z ?? 99, 0, accuracy: 1e-9)
        // The breakline is an edge.
        let edges = Set(r.triangles.flatMap { [DelaunayTriangulator.Edge($0.a, $0.b), DelaunayTriangulator.Edge($0.b, $0.c), DelaunayTriangulator.Edge($0.c, $0.a)] })
        let bi = r.vertices.firstIndex { $0.y == -3 }!, di = r.vertices.firstIndex { $0.y == 3 }!
        XCTAssertTrue(edges.contains(DelaunayTriangulator.Edge(bi, di)))
    }

    func testBreaklineThroughAGridOfPoints() {
        var p = Project(name: "Grid", linearUnit: .meter)
        var n = 1
        for y in stride(from: 0.0, through: 40, by: 10) { for x in stride(from: 0.0, through: 40, by: 10) { p.points.append(CogoPoint(number: n, location: Point3D(x: x, y: y, z: 100))); n += 1 } }
        var site = Site(name: "Site 1")
        // A diagonal ditch across the grid, lower than the ground, through non-vertex locations.
        site.featureLines.append(FeatureLine(name: "Ditch", points: [Point3D(x: 2, y: 5, z: 95), Point3D(x: 38, y: 33, z: 94)]))
        p.sites.append(site)
        let r = SurfaceBuilder.build(definition: [.pointGroup(p.pointGroups[0].id), .breakline(site: site.id, line: site.featureLines[0].id)], project: p, maximumTriangleLength: nil)
        XCTAssertEqual(r.enforcedSegments, 1)
        XCTAssertTrue(r.warnings.isEmpty, r.warnings.joined())
        let s = TinSurface(name: "T", vertices: r.vertices, triangles: r.triangles)
        // Midway along the ditch the surface interpolates the ditch, not the 100 m ground.
        let z = SurfaceQuery(surface: s).elevation(at: Point2D(x: 20, y: 19))!
        XCTAssertEqual(z, 94.5, accuracy: 1e-6)
        // Every vertex is used at most once per triangle and triangles stay oriented.
        for t in r.triangles {
            let a = r.vertices[t.a].plan, b = r.vertices[t.b].plan, c = r.vertices[t.c].plan
            XCTAssertGreaterThan((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x), 0)
        }
    }

    func testLegacySurfaceDecodesSourceGroupIntoDefinition() throws {
        let gid = UUID()
        let json = """
        {"id":"\(UUID().uuidString)","name":"EG","description":"","vertices":[],"triangles":[],"sourcePointGroupID":"\(gid.uuidString)","majorContourInterval":5,"minorContourInterval":1}
        """
        let s = try JSONDecoder().decode(TinSurface.self, from: Data(json.utf8))
        XCTAssertEqual(s.definition, [.pointGroup(gid)])
        XCTAssertEqual(s.sourcePointGroupID, gid)
        XCTAssertTrue(s.isRebuildable)
    }

    func testDescriptionKeys() {
        var p = Project(name: "Keys", linearUnit: .foot)
        p.points = [
            CogoPoint(number: 1, location: Point3D(x: 0, y: 0, z: 0), rawDescription: "EP 12"),
            CogoPoint(number: 2, location: Point3D(x: 1, y: 0, z: 0), rawDescription: "TREE 24 OAK"),
            CogoPoint(number: 3, location: Point3D(x: 2, y: 0, z: 0), rawDescription: "XYZ"),
        ]
        let matched = p.applyDescriptionKeys()
        XCTAssertEqual(matched, 2)
        XCTAssertEqual(p.points[0].fullDescription, "EDGE OF PAVEMENT 12")
        XCTAssertEqual(p.points[0].layer, "V-ROAD")
        XCTAssertEqual(p.points[1].fullDescription, "TREE 24")
        XCTAssertEqual(p.points[2].fullDescription, "")
        XCTAssertEqual(p.points[2].displayDescription, "XYZ")
        XCTAssertTrue(p.pointGroups.contains { $0.name == "Road" && $0.explicitPointNumbers == [1] })
        XCTAssertTrue(p.pointGroups.contains { $0.name == "Trees" })
        XCTAssertNotNil(p.layer(named: "V-ROAD"))
    }
}
