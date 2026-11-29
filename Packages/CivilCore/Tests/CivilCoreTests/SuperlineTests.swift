import XCTest
@testable import CivilCore

final class SuperlineTests: XCTestCase {
    func line() -> FeatureLine {
        FeatureLine(name: "SL", points: [Point3D(x: 0, y: 0, z: 10), Point3D(x: 100, y: 0, z: 12), Point3D(x: 100, y: 50, z: 12), Point3D(x: 200, y: 50, z: 20)])
    }

    func testStationsAndGrades() {
        let fl = line()
        XCTAssertEqual(fl.stations(), [0, 100, 150, 250])
        XCTAssertEqual(fl.gradeAhead(0)!, 2, accuracy: 1e-9)
        XCTAssertEqual(fl.gradeAhead(1)!, 0, accuracy: 1e-9)
        XCTAssertEqual(fl.gradeBack(3)!, 8, accuracy: 1e-9)
        XCTAssertNil(fl.gradeAhead(3))
        XCTAssertNil(fl.gradeBack(0))
        XCTAssertEqual(fl.gradeBreakIndices(), [0, 1, 2, 3])
    }

    func testGradeEditsHoldTheRightVertex() {
        var fl = line()
        fl.setGradeAhead(0, percent: 5)
        XCTAssertEqual(fl.points[1].z, 15, accuracy: 1e-9)
        XCTAssertEqual(fl.points[0].z, 10, accuracy: 1e-9)
        fl.setGradeBack(3, percent: -2)
        XCTAssertEqual(fl.points[3].z, fl.points[2].z - 2, accuracy: 1e-9)
        fl.raise(by: 1, rows: [0, 1])
        XCTAssertEqual(fl.points[0].z, 11, accuracy: 1e-9)
        XCTAssertEqual(fl.points[2].z, 12, accuracy: 1e-9)
        fl.flatten(rows: [1, 2, 3])
        XCTAssertEqual(fl.points[3].z, fl.points[1].z, accuracy: 1e-9)
    }

    func testInsertDeleteAndConstantGrade() {
        var fl = line()
        let i = fl.insertElevationPoint(atStation: 50)!
        XCTAssertEqual(i, 1)
        XCTAssertEqual(fl.points[1].x, 50, accuracy: 1e-9)
        XCTAssertEqual(fl.points[1].z, 11, accuracy: 1e-9)
        XCTAssertNil(fl.insertElevationPoint(atStation: 1000))
        fl.flattenToConstantGrade()
        // 0 → 250 with 10 → 20: 4% constant.
        XCTAssertEqual(fl.gradeAhead(0)!, 4, accuracy: 1e-9)
        XCTAssertEqual(fl.gradeAhead(2)!, 4, accuracy: 1e-9)
        XCTAssertEqual(fl.insertMidpoint(after: 0), 1)
        XCTAssertEqual(fl.points.count, 6)
    }

    func testWeed() {
        var fl = FeatureLine(name: "w", points: [Point3D(x: 0, y: 0, z: 0), Point3D(x: 1, y: 0.001, z: 0), Point3D(x: 2, y: 0, z: 0), Point3D(x: 2.1, y: 0, z: 0), Point3D(x: 10, y: 5, z: 1)])
        fl.weed(distance: 0.5, tolerance: 0.01)
        XCTAssertEqual(fl.points.count, 3)
        XCTAssertEqual(fl.points.last!.x, 10, accuracy: 1e-9)
    }

    /// What Quick Elevation Edit reads beside the cursor: the place on the line under it.
    func testWhereAPointFallsOnALine() throws {
        // 100 east rising 2, 50 north level, then 100 east rising 8.
        let fl = FeatureLine(name: "SL", points: [Point3D(x: 0, y: 0, z: 10), Point3D(x: 100, y: 0, z: 12), Point3D(x: 100, y: 50, z: 12), Point3D(x: 200, y: 50, z: 20)])
        let a = try XCTUnwrap(fl.location(nearest: Point2D(x: 25, y: 3)))
        XCTAssertEqual(a.segment, 0); XCTAssertEqual(a.fraction, 0.25, accuracy: 1e-12)
        XCTAssertEqual(a.station, 25, accuracy: 1e-9); XCTAssertEqual(a.point.z, 10.5, accuracy: 1e-9)
        XCTAssertEqual(a.point.plan, Point2D(x: 25, y: 0)); XCTAssertEqual(a.offset, 3, accuracy: 1e-9)
        XCTAssertEqual(a.grade ?? 0, 2, accuracy: 1e-9); XCTAssertEqual(a.vertex, 0)
        // Past a corner: on the next stretch, with the station carried round it.
        let b = try XCTUnwrap(fl.location(nearest: Point2D(x: 104, y: 40)))
        XCTAssertEqual(b.segment, 1); XCTAssertEqual(b.station, 140, accuracy: 1e-9); XCTAssertEqual(b.point.z, 12, accuracy: 1e-9)
        XCTAssertEqual(b.grade ?? 1, 0, accuracy: 1e-9); XCTAssertEqual(b.vertex, 2)
        // Beyond the end: held at the last vertex.
        let c = try XCTUnwrap(fl.location(nearest: Point2D(x: 230, y: 50)))
        XCTAssertEqual(c.segment, 2); XCTAssertEqual(c.fraction, 1); XCTAssertEqual(c.station, 250, accuracy: 1e-9)
        XCTAssertEqual(c.point.z, 20, accuracy: 1e-9); XCTAssertEqual(c.vertex, 3)
        // A closed line: the stretch back to the first vertex counts, and stations run on along it.
        var ring = FeatureLine(name: "R", points: [Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 2), Point3D(x: 10, y: 10, z: 3), Point3D(x: 0, y: 10, z: 5)], closed: true)
        let d = try XCTUnwrap(ring.location(nearest: Point2D(x: -1, y: 5)))
        XCTAssertEqual(d.segment, 3); XCTAssertEqual(d.station, 35, accuracy: 1e-9); XCTAssertEqual(d.point.z, 3, accuracy: 1e-9)
        XCTAssertEqual(d.grade ?? 0, -40, accuracy: 1e-9)
        ring.closed = false
        XCTAssertEqual(ring.location(nearest: Point2D(x: -1, y: 5))?.segment, 0, "open, the nearest stretch is one of the three drawn")
        XCTAssertNil(FeatureLine(name: "none").location(nearest: .zero))
    }

    /// Quick Elevation Edit between two vertices: a vertex goes in where the line was picked.
    func testAVertexGoesInAtAPlaceOnTheLine() throws {
        var fl = FeatureLine(name: "SL", points: [Point3D(x: 0, y: 0, z: 10), Point3D(x: 100, y: 0, z: 12), Point3D(x: 100, y: 50, z: 12)])
        let mid = try XCTUnwrap(fl.location(nearest: Point2D(x: 25, y: 2)))
        XCTAssertEqual(fl.insertVertex(at: mid, elevation: 11.75), 1)
        XCTAssertEqual(fl.points.count, 4)
        XCTAssertEqual(fl.points[1], Point3D(x: 25, y: 0, z: 11.75))
        XCTAssertEqual(fl.stations(), [0, 25, 100, 150])
        // With no elevation given it takes the line's own there, and the line is the shape it was.
        let next = try XCTUnwrap(fl.location(nearest: Point2D(x: 100, y: 20)))
        XCTAssertEqual(fl.insertVertex(at: next), 3)
        XCTAssertEqual(fl.points[3], Point3D(x: 100, y: 20, z: 12))
        // On a vertex that is there already nothing is added: that vertex is given the elevation.
        let on = try XCTUnwrap(fl.location(nearest: Point2D(x: 100, y: -3)))
        XCTAssertEqual(fl.insertVertex(at: on, elevation: 13), 2)
        XCTAssertEqual(fl.points.count, 5); XCTAssertEqual(fl.points[2].z, 13)
        // On the stretch that closes a closed line it goes after the last vertex.
        var ring = FeatureLine(name: "R", points: [Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 2), Point3D(x: 10, y: 10, z: 3), Point3D(x: 0, y: 10, z: 5)], closed: true)
        let closing = try XCTUnwrap(ring.location(nearest: Point2D(x: -1, y: 5)))
        XCTAssertEqual(ring.insertVertex(at: closing), 4)
        XCTAssertEqual(ring.points[4], Point3D(x: 0, y: 5, z: 3))
    }
}
