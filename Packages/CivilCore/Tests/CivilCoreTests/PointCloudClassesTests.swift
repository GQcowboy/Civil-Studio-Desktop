import XCTest
@testable import CivilCore

final class PointCloudClassesTests: XCTestCase {
    func testUserClassesTakeTheNextFreeUserCode() {
        var p = Project(name: "t", linearUnit: .foot)
        let cars = p.addPointCloudClass(name: "Cars")
        let curbs = p.addPointCloudClass(name: " Curbs ")
        XCTAssertEqual(cars?.code, 64)
        XCTAssertEqual(curbs?.code, 65)
        XCTAssertEqual(curbs?.name, "Curbs")
        XCTAssertNotEqual(cars?.color, curbs?.color, "new classes walk the palette")
        XCTAssertEqual(p.addPointCloudClass(name: "cars")?.name, "cars 2", "names stay unique")
        XCTAssertEqual(p.addPointCloudClass(name: "")?.name, "Class 67")
        XCTAssertEqual(p.pointCloudClassName(64), "Cars")
        XCTAssertEqual(p.pointCloudClassName(2), "Ground")
        XCTAssertEqual(p.pointCloudClassName(200), "Class 200")
        // A freed code is reused.
        p.removePointCloudClass(code: 64)
        XCTAssertEqual(p.addPointCloudClass(name: "Signs")?.code, 64)
    }

    func testClassColoursAndListsReachTheClouds() {
        var p = Project(name: "t", linearUnit: .foot)
        var c = PointCloud(name: "scan", path: "/tmp/scan.copc.laz")
        let piece = PointCloudVolume.prism([Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)])
        let cars = p.addPointCloudClass(name: "Cars", color: 30)!
        c.classRegions = [PointCloudClassRegion(name: cars.name, vertices: [], toClass: cars.code, volume: piece)]
        c.style.hiddenClasses = [cars.code]
        p.pointClouds = [c]
        XCTAssertEqual(p.displayed(c).style.color(forClass: cars.code), 30)
        XCTAssertEqual(p.pointCloudClassColor(cars.code, on: c), 30)
        XCTAssertEqual(p.pointCloudClassColor(2, on: c), PointCloudStyle.defaultClassificationColors[2])
        var own = c; own.style.classificationColors[cars.code] = 5
        XCTAssertEqual(p.displayed(own).style.color(forClass: cars.code), 5, "a cloud's own colour wins")
        let codes = p.pointCloudClassCodes(for: c, extra: [40])
        XCTAssertTrue(codes.contains(2) && codes.contains(cars.code) && codes.contains(40))
        XCTAssertFalse(codes.contains(8), "reserved codes are not listed")
        XCTAssertEqual(codes, codes.sorted())
        // The class hides its points through the ordinary filter.
        XCTAssertFalse(p.pointClouds[0].shows(Point3D(x: 5, y: 5, z: 0), class: 1))
        XCTAssertTrue(p.pointClouds[0].shows(Point3D(x: 50, y: 5, z: 0), class: 1))
        // Deleting the class drops its regions and filter entry.
        p.removePointCloudClass(code: cars.code)
        XCTAssertTrue(p.pointClouds[0].classRegions.isEmpty)
        XCTAssertTrue(p.pointClouds[0].style.hiddenClasses.isEmpty)
        XCTAssertTrue(p.pointClouds[0].shows(Point3D(x: 5, y: 5, z: 0), class: 1))
    }

    func testClassesRoundTripAndOlderDrawingsDecode() throws {
        var p = Project(name: "t", linearUnit: .foot)
        p.addPointCloudClass(name: "Cars")
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data).pointCloudClasses, p.pointCloudClasses)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "pointCloudClasses")
        let old = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(old.pointCloudClasses.isEmpty)
    }
}
