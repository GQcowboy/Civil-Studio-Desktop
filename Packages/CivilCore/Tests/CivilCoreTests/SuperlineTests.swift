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
}
