import XCTest
@testable import CivilCore

final class PointCloudVolumeTests: XCTestCase {
    func testPrismKeepsTheInsideBetweenElevations() {
        let v = PointCloudVolume.prism([Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)], minZ: 5, maxZ: 15)
        XCTAssertEqual(v.pieces.count, 1, "a convex window is one piece")
        XCTAssertEqual(v.pieces[0].planes.count, 6)
        XCTAssertTrue(v.contains(Point3D(x: 5, y: 5, z: 10)))
        XCTAssertFalse(v.contains(Point3D(x: 5, y: 5, z: 20)))
        XCTAssertFalse(v.contains(Point3D(x: 5, y: 5, z: 1)))
        XCTAssertFalse(v.contains(Point3D(x: 11, y: 5, z: 10)))
        XCTAssertFalse(v.contains(Point3D(x: -1, y: 5, z: 10)))
        XCTAssertEqual(v.bounds?.maxX, 10)
        // Vertex order does not matter.
        let cw = PointCloudVolume.prism([Point2D(x: 0, y: 10), Point2D(x: 10, y: 10), Point2D(x: 10, y: 0), Point2D(x: 0, y: 0)])
        XCTAssertTrue(cw.contains(Point3D(x: 5, y: 5, z: -100)))
        XCTAssertFalse(cw.contains(Point3D(x: 15, y: 5, z: 0)))
    }

    func testConcavePolygonIsSplitIntoTriangles() {
        // An L shape: the notch at the top right is outside.
        let l = [Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 4), Point2D(x: 4, y: 4), Point2D(x: 4, y: 10), Point2D(x: 0, y: 10)]
        let v = PointCloudVolume.prism(l)
        XCTAssertGreaterThan(v.pieces.count, 1)
        XCTAssertTrue(v.contains(Point3D(x: 2, y: 8, z: 0)))
        XCTAssertTrue(v.contains(Point3D(x: 8, y: 2, z: 0)))
        XCTAssertTrue(v.contains(Point3D(x: 2, y: 2, z: 0)))
        XCTAssertFalse(v.contains(Point3D(x: 8, y: 8, z: 0)))
        XCTAssertEqual(v.footprints.count, 1, "the pieces share the polygon as their outline")
    }

    func testPyramidSelectsWhatTheEyeSeesThroughTheWindow() {
        // Eye 100 up, looking straight down through a 10×10 square 100 below it (z = 0).
        let apex = Point3D(x: 5, y: 5, z: 100)
        let base = [Point3D(x: 0, y: 0, z: 0), Point3D(x: 10, y: 0, z: 0), Point3D(x: 10, y: 10, z: 0), Point3D(x: 0, y: 10, z: 0)]
        let v = PointCloudVolume.pyramid(apex: apex, base: base, near: 1)
        XCTAssertEqual(v.pieces.count, 1)
        XCTAssertTrue(v.contains(Point3D(x: 5, y: 5, z: 0)))
        XCTAssertTrue(v.contains(Point3D(x: 5, y: 5, z: 50)), "halfway down the pyramid is inside")
        XCTAssertTrue(v.contains(Point3D(x: 7, y: 7, z: 50)), "the pyramid is 5 wide halfway down")
        XCTAssertFalse(v.contains(Point3D(x: 9, y: 9, z: 50)), "outside the pyramid halfway down")
        XCTAssertTrue(v.contains(Point3D(x: 5, y: 5, z: -100)), "beyond the base the pyramid keeps widening")
        XCTAssertFalse(v.contains(Point3D(x: 5, y: 5, z: 101)), "behind the eye")
        XCTAssertFalse(v.contains(Point3D(x: 5, y: 5, z: 99.5)), "closer than the near distance")
        XCTAssertNil(v.bounds, "a pyramid has no plan extents")
    }

    func testSubtractedPiecesTakePointsAway() {
        var v = PointCloudVolume.prism([Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)])
        v.append(PointCloudVolume.prism([Point2D(x: 4, y: 4), Point2D(x: 6, y: 4), Point2D(x: 6, y: 6), Point2D(x: 4, y: 6)]), subtracting: true)
        XCTAssertTrue(v.contains(Point3D(x: 1, y: 1, z: 0)))
        XCTAssertFalse(v.contains(Point3D(x: 5, y: 5, z: 0)))
        // Adding it back afterwards wins again.
        v.append(PointCloudVolume.prism([Point2D(x: 4, y: 4), Point2D(x: 6, y: 4), Point2D(x: 6, y: 6), Point2D(x: 4, y: 6)]))
        XCTAssertTrue(v.contains(Point3D(x: 5, y: 5, z: 0)))
        XCTAssertEqual(v.pieces.count, 3)
    }

    func testVolumeCropsAndRegionsApplyToTheCloud() throws {
        var c = PointCloud(name: "scan", path: "/tmp/scan.copc.laz")
        let piece = PointCloudVolume.prism([Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10), Point2D(x: 0, y: 10)])
        c.crops = [PointCloudCrop(name: "Deleted points", vertices: [], inverted: true, volume: piece)]
        XCTAssertFalse(c.passesCrops(Point3D(x: 5, y: 5, z: 0)), "deleted piece")
        XCTAssertTrue(c.passesCrops(Point3D(x: 50, y: 50, z: 0)))
        c.crops = [PointCloudCrop(name: "Kept points", vertices: [], volume: piece)]
        XCTAssertTrue(c.passesCrops(Point3D(x: 5, y: 5, z: 0)))
        XCTAssertFalse(c.passesCrops(Point3D(x: 50, y: 50, z: 0)), "keep only the piece")
        c.crops = []
        c.classRegions = [PointCloudClassRegion(vertices: [], toClass: 6, volume: piece)]
        XCTAssertTrue(c.hasClassRegions)
        XCTAssertEqual(c.classification(of: Point3D(x: 5, y: 5, z: 3), original: 1), 6)
        XCTAssertEqual(c.classification(of: Point3D(x: 50, y: 5, z: 3), original: 1), 1)
        // Round trip, and older records without a volume still decode.
        let data = try JSONEncoder().encode(c)
        let back = try JSONDecoder().decode(PointCloud.self, from: data)
        XCTAssertEqual(back.classRegions[0].volume, piece)
        let legacy = #"{"id":"0F0E0D0C-0B0A-0908-0706-050403020100","name":"Crop","vertices":[{"x":0,"y":0},{"x":1,"y":0},{"x":1,"y":1}],"inverted":false,"isEnabled":true}"#
        let old = try JSONDecoder().decode(PointCloudCrop.self, from: legacy.data(using: .utf8)!)
        XCTAssertNil(old.volume)
        XCTAssertTrue(old.isUsable)
    }
}
