import XCTest
@testable import CivilCore

final class QuickProfileAndRegionTests: XCTestCase {
    func testPolylinePathStationsAndOffsets() {
        let path = PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10)])
        XCTAssertEqual(path.length, 20, accuracy: 1e-12)
        let (p, d) = path.point(at: 15)!
        XCTAssertEqual(p.x, 10, accuracy: 1e-12); XCTAssertEqual(p.y, 5, accuracy: 1e-12)
        XCTAssertEqual(d.dy, 1, accuracy: 1e-12)
        let so = path.stationOffset(of: Point2D(x: 12, y: 7))!
        XCTAssertEqual(so.station, 17, accuracy: 1e-12)
        XCTAssertEqual(so.offset, 2, accuracy: 1e-12)        // right of a northbound leg
        let so2 = path.stationOffset(of: Point2D(x: 4, y: 3))!
        XCTAssertEqual(so2.station, 4, accuracy: 1e-12)
        XCTAssertEqual(so2.offset, -3, accuracy: 1e-12)      // left of an eastbound leg
        XCTAssertFalse(PolylinePath([Point2D(x: 1, y: 1), Point2D(x: 1, y: 1)]).isValid)
    }

    func testQuickProfileSamplesTiltedPlaneWithGap() {
        // Two separate squares on z = x: a gap between x = 10 and x = 20.
        let v = [Point3D(x: 0, y: -5, z: 0), Point3D(x: 10, y: -5, z: 10), Point3D(x: 10, y: 5, z: 10), Point3D(x: 0, y: 5, z: 0),
                 Point3D(x: 20, y: -5, z: 20), Point3D(x: 30, y: -5, z: 30), Point3D(x: 30, y: 5, z: 30), Point3D(x: 20, y: 5, z: 20)]
        let s = TinSurface(name: "T", vertices: v, triangles: [TinTriangle(0, 1, 2), TinTriangle(0, 2, 3), TinTriangle(4, 5, 6), TinTriangle(4, 6, 7)])
        let runs = QuickProfileGeometry.samples(path: PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 30, y: 0)]), surface: SurfaceQuery(surface: s), interval: 1)
        XCTAssertEqual(runs.count, 2)
        for run in runs { for smp in run { XCTAssertEqual(smp.elevation, smp.offset, accuracy: 1e-9) } }
        XCTAssertEqual(runs[0].first?.offset ?? -1, 0, accuracy: 1e-12)
        XCTAssertEqual(runs[1].last?.offset ?? -1, 30, accuracy: 1e-9)
    }

    func testClassRegionsOverrideAndFilter() {
        var c = PointCloud(name: "c", path: "/x.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let box = [Point2D(x: 10, y: 10), Point2D(x: 20, y: 10), Point2D(x: 20, y: 20), Point2D(x: 10, y: 20)]
        c.classRegions = [PointCloudClassRegion(vertices: box, toClass: 6)]
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 1), original: 1), 6)
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 50, z: 1), original: 1), 1)
        XCTAssertEqual(c.classRegions[0].name, "Building")
        // Only-from and elevation limits.
        c.classRegions = [PointCloudClassRegion(vertices: box, minZ: 5, fromClass: 1, toClass: 5)]
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 6), original: 1), 5)
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 4), original: 1), 1)
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 6), original: 2), 2)
        // Later regions win; disabled ones do nothing.
        c.classRegions = [PointCloudClassRegion(vertices: box, toClass: 6), PointCloudClassRegion(vertices: box, toClass: 9), PointCloudClassRegion(vertices: box, toClass: 3, isEnabled: false)]
        XCTAssertEqual(c.classification(of: Point3D(x: 15, y: 15, z: 1), original: 1), 9)
        // The class filter sees the region's class.
        c.style.setClassFilter(.ground)
        XCTAssertEqual(c.style.classFilter, .ground)
        XCTAssertFalse(c.shows(Point3D(x: 15, y: 15, z: 1), class: 2))     // reclassified to 9, hidden
        XCTAssertTrue(c.shows(Point3D(x: 50, y: 50, z: 1), class: 2))
        c.style.setClassFilter(.nonGround)
        XCTAssertEqual(c.style.hiddenClasses, [2])
        XCTAssertTrue(c.shows(Point3D(x: 15, y: 15, z: 1), class: 2))
        c.style.setClassFilter(.all)
        XCTAssertEqual(c.style.classFilter, .all)
        c.style.hiddenClasses = [7, 18]
        XCTAssertEqual(c.style.classFilter, .custom)
    }

    func testDrawOrderAndRegionsRoundTripAndDecodeWithoutThem() throws {
        var p = Project(name: "d", linearUnit: .meter)
        var c = PointCloud(name: "c", path: "/x.copc.laz")
        c.drawOrder = -1
        c.classRegions = [PointCloudClassRegion(name: "Roof", vertices: [Point2D(x: 0, y: 0), Point2D(x: 1, y: 0), Point2D(x: 1, y: 1)], maxZ: 9, toClass: 6)]
        p.pointClouds = [c]
        var u = PdfUnderlay(name: "sheet", path: "/s.pdf", pagePoints: [Point2D(x: 0, y: 0), Point2D(x: 72, y: 0)], worldPoints: [Point2D(x: 0, y: 0), Point2D(x: 1, y: 0)])
        u.drawOrder = 3
        p.pdfUnderlays = [u]
        var x = ExternalReference(name: "ref", path: "/r.civil")
        x.drawOrder = 2
        p.xrefs = [x]
        let data = try ProjectCodec.encodeJSON(p)
        let back = try ProjectCodec.decode(data)
        XCTAssertEqual(back.pointClouds[0].drawOrder, -1)
        XCTAssertEqual(back.pointClouds[0].classRegions, c.classRegions)
        XCTAssertEqual(back.pdfUnderlays[0].drawOrder, 3)
        XCTAssertEqual(back.xrefs[0].drawOrder, 2)
        // Files written before draw order and regions existed decode with the defaults.
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["pointClouds", "pdfUnderlays", "xrefs"] {
            var items = try XCTUnwrap(dict[key] as? [[String: Any]])
            for i in items.indices { items[i].removeValue(forKey: "drawOrder"); items[i].removeValue(forKey: "classRegions") }
            dict[key] = items
        }
        let json = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("drawOrder"))
        let old = try ProjectCodec.decode(json)
        XCTAssertEqual(old.pointClouds[0].drawOrder, 0)
        XCTAssertTrue(old.pointClouds[0].classRegions.isEmpty)
        XCTAssertEqual(old.pdfUnderlays[0].drawOrder, 0)
        XCTAssertEqual(old.xrefs[0].drawOrder, 0)
    }
}
