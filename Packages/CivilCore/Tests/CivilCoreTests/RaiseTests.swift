import XCTest
@testable import CivilCore

/// MOVE and COPY between two points that carry elevations raise or lower what they move.
final class RaiseTests: XCTestCase {
    func testEachKindOfObjectGoesUpByTheRise() {
        var p = Project()
        let line = p.addEntity(.line(start: .zero, end: Point2D(x: 10, y: 0)))
        let contour = p.addEntity(.polyline(vertices: [PolylineVertex(.zero), PolylineVertex(Point2D(x: 5, y: 5))], closed: false), elevation: 100)
        p.points.append(CogoPoint(number: 1, location: Point3D(x: 1, y: 2, z: 3)))
        p.points.append(CogoPoint(number: 2, location: Point3D(x: 4, y: 5, z: 6)))
        let fl = FeatureLine(name: "SL", points: [Point3D(x: 0, y: 0, z: 10), Point3D(x: 100, y: 0, z: 12)])
        p.sites.append(Site(name: "S", featureLines: [fl]))
        var n = PipeNetwork(name: "Storm")
        let run = PipeRun(name: "P", pipeTypeID: UUID(), points: [Point3D(x: 0, y: 0, z: 96), Point3D(x: 20, y: 0, z: 95.5)])
        let port = UUID()
        let mh = NetworkStructure(name: "MH", structureTypeID: UUID(), location: Point2D(x: 20, y: 0), rimElevation: 100, sumpOverride: 94, portInverts: [port: 95.5])
        let other = NetworkStructure(name: "MH2", structureTypeID: UUID(), location: .zero, rimElevation: 101)
        n.runs = [run]; n.structures = [mh, other]
        p.pipeNetworks.append(n)

        p.raiseEntities([line.id], by: 2.5)
        XCTAssertEqual(p.entity(id: line.id)?.elevation, 2.5)
        XCTAssertEqual(p.entity(id: contour.id)?.elevation, 100, "an entity that was not named stays")
        p.raisePoints([p.points[0].id], by: -1)
        XCTAssertEqual(p.points[0].location, Point3D(x: 1, y: 2, z: 2))
        XCTAssertEqual(p.points[1].location.z, 6)
        p.raiseFeatureLines([fl.id], by: 4)
        XCTAssertEqual(p.sites[0].featureLines[0].points.map(\.z), [14, 16])
        XCTAssertEqual(p.sites[0].featureLines[0].points.map(\.x), [0, 100], "a rise changes nothing in plan")

        p.raisePipeRuns([run.id], by: 1)
        XCTAssertEqual(p.pipeNetworks[0].runs[0].points.map(\.z), [97, 96.5])
        XCTAssertEqual(p.pipeNetworks[0].structures[0].rimElevation, 100, "the rim is the ground's: it follows only when the structure is named")
        p.raiseStructures([mh.id], by: 1)
        XCTAssertEqual(p.pipeNetworks[0].structures[0].rimElevation, 101)
        XCTAssertEqual(p.pipeNetworks[0].structures[0].sumpOverride, 95)
        XCTAssertEqual(p.pipeNetworks[0].structures[0].portInverts[port], 96.5)
        XCTAssertEqual(p.pipeNetworks[0].structures[1].rimElevation, 101)
    }

    /// The Prospector's eyes on superlines: one each, by name, by site, or all of them.
    func testSuperlinesCanBeSwitchedOffByNameBySiteOrAll() throws {
        var p = Project()
        let a = FeatureLine(name: "Curb", points: [Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 1)])
        let b = FeatureLine(name: "Swale", points: [Point3D(x: 0, y: 5, z: 1), Point3D(x: 10, y: 5, z: 1)])
        let c = FeatureLine(name: "Ridge", points: [Point3D(x: 0, y: 9, z: 2), Point3D(x: 10, y: 9, z: 2)])
        p.sites = [Site(name: "Site 1", featureLines: [a, b]), Site(name: "Roof", featureLines: [c])]
        XCTAssertEqual(p.switchables.filter { $0.kind == "superline" }.map(\.name), ["Curb", "Swale", "Ridge"])
        XCTAssertEqual(p.switchables(matching: "swale").map(\.id), [b.id])
        XCTAssertEqual(p.switchables(matching: "site 1").map(\.id), [a.id, b.id], "a site's name is its superlines")
        XCTAssertEqual(p.switchables(matching: "Superlines").map(\.id), [a.id, b.id, c.id])

        p.setHidden([a.id, c.id], true)
        XCTAssertTrue(p.isOff(a.id)); XCTAssertFalse(p.isOff(b.id)); XCTAssertTrue(p.isOff(c.id))
        // Saved with the drawing, and still off after another change.
        var back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        back.setHidden([b.id], true); back.setHidden([b.id], false)
        XCTAssertTrue(back.isOff(a.id)); XCTAssertTrue(back.isOff(c.id))
        // A superline that is deleted is forgotten.
        back.sites[1].featureLines.removeAll()
        back.setHidden([a.id], false)
        XCTAssertFalse(back.isHidden(c.id)); XCTAssertFalse(back.isOff(a.id))
    }

    func testACloudGoesUpWithItsCropsAndKeepsItsPlanPlacement() {
        var p = Project()
        var c = PointCloud(name: "c", path: "/x.copc.laz", placement: BlockPlacement(position: Point2D(x: 1000, y: 2000), rotation: .pi / 6), minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        c.crops = [PointCloudCrop(vertices: [Point2D(x: 1000, y: 2000), Point2D(x: 1010, y: 2000), Point2D(x: 1010, y: 2010)], minZ: 5, maxZ: 20)]
        p.pointClouds.append(c)
        let q = Point3D(x: 10, y: 20, z: 7)
        let before = c.toDrawing(q, drawingUnit: p.linearUnit)

        p.raisePointClouds([c.id], by: 12.25)
        let after = p.pointClouds[0].toDrawing(q, drawingUnit: p.linearUnit)
        XCTAssertEqual(after.x, before.x, accuracy: 1e-9)
        XCTAssertEqual(after.y, before.y, accuracy: 1e-9)
        XCTAssertEqual(after.z, before.z + 12.25, accuracy: 1e-9)
        XCTAssertEqual(p.pointClouds[0].placement, c.placement)
        XCTAssertTrue(p.pointClouds[0].isLevel)
        XCTAssertEqual(p.pointClouds[0].crops[0].minZ ?? 0, 17.25, accuracy: 1e-9)
        XCTAssertEqual(p.pointClouds[0].crops[0].maxZ ?? 0, 32.25, accuracy: 1e-9)
        // Back down again is where it started, with no attitude left behind.
        p.raisePointClouds([c.id], by: -12.25)
        XCTAssertEqual(p.pointClouds[0].toDrawing(q, drawingUnit: p.linearUnit).z, before.z, accuracy: 1e-9)
    }

    /// Crop boxes are the drawing's: each crops every cloud, and several narrow what shows to what is in all of them.
    func testCropBoxesOfTheDrawingCropEveryCloud() throws {
        var p = Project()
        var a = PointCloud(name: "a", path: "/a.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let outline = PointCloudCrop(name: "Crop", vertices: [Point2D(x: 0, y: 0), Point2D(x: 90, y: 0), Point2D(x: 90, y: 90), Point2D(x: 0, y: 90)])
        a.crops = [outline]
        let b = PointCloud(name: "b", path: "/b.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        p.pointClouds = [a, b]
        p.syncCropBoxes()
        XCTAssertEqual(p.pointClouds[0].crops, [outline], "with no box nothing changes")
        XCTAssertTrue(p.pointClouds[1].crops.isEmpty)

        // Two boxes that overlap from x 10 to 20: what shows is inside both.
        let west = PointCloudCrop(name: "Crop Box", box: CropBox(around: Bounds2D(minX: 0, minY: 0, maxX: 20, maxY: 20), z: 0...50))
        let east = PointCloudCrop(name: "Crop Box 2", box: CropBox(around: Bounds2D(minX: 10, minY: 0, maxX: 80, maxY: 20), z: 0...50))
        p.cropBoxes = [west, east]
        p.syncCropBoxes()
        func shows(_ c: PointCloud, _ x: Double, _ y: Double) -> Bool { c.crops.filter(\.isUsable).allSatisfy { $0.shapeContains(Point3D(x: x, y: y, z: 10)) != $0.inverted } }
        for c in p.pointClouds {
            XCTAssertTrue(shows(c, 15, 10), "inside both boxes")
            XCTAssertFalse(shows(c, 5, 10), "inside the first only"); XCTAssertFalse(shows(c, 70, 10), "inside the second only")
            XCTAssertFalse(shows(c, 90, 10), "inside neither")
        }
        XCTAssertEqual(p.pointClouds[0].ownCrops, [outline], "the cloud's own crop is still its own")
        XCTAssertTrue(p.pointClouds[1].ownCrops.isEmpty)
        XCTAssertEqual(p.pointClouds[1].crops.map(\.id), [west.id, east.id], "the cloud carries a copy of each box")
        XCTAssertTrue(p.pointClouds[1].crops.allSatisfy { $0.ofDrawing == true })

        // An inverted box cuts a hole in what the others keep; one switched off does nothing.
        var hole = PointCloudCrop(name: "Hole", box: CropBox(around: Bounds2D(minX: 14, minY: 5, maxX: 16, maxY: 8), z: 0...50), inverted: true)
        p.cropBoxes.append(hole)
        p.syncCropBoxes()
        XCTAssertFalse(shows(p.pointClouds[1], 15, 6)); XCTAssertTrue(shows(p.pointClouds[1], 15, 10))
        hole.isEnabled = false
        p.cropBoxes[2] = hole
        p.syncCropBoxes()
        XCTAssertTrue(shows(p.pointClouds[1], 15, 6))

        // A cloud that is moved does not take the boxes with it, and one attached later is cropped too.
        p.transformPointClouds([b.id], by: .translation(Vector2D(dx: 500, dy: 0)))
        p.pointClouds.append(PointCloud(name: "c", path: "/c.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50)))
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoxes[0].box, west.box)
        XCTAssertTrue(shows(p.pointClouds[1], 15, 10)); XCTAssertFalse(shows(p.pointClouds[1], 515, 10), "the boxes stayed where they were in the drawing")
        XCTAssertTrue(shows(p.pointClouds[2], 15, 10)); XCTAssertFalse(shows(p.pointClouds[2], 70, 10))

        // A box deleted from the drawing is gone from every cloud, and does not come back from a cloud's copy.
        p.cropBoxes.removeAll { $0.id == east.id }
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoxes.map(\.name), ["Crop Box", "Hole"])
        XCTAssertTrue(shows(p.pointClouds[2], 5, 10))
        p.cropBoxes.insert(east, at: 1)
        p.syncCropBoxes()

        // Saved with the drawing; deleting the boxes uncrops every cloud.
        var back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.cropBoxes.map(\.name), ["Crop Box", "Crop Box 2", "Hole"])
        back.cropBoxes = []
        back.syncCropBoxes()
        XCTAssertEqual(back.pointClouds[0].crops, [outline]); XCTAssertTrue(back.pointClouds[1].crops.isEmpty)
    }

    /// An older drawing kept a crop box on the cloud it was made for: opened now, the box is the drawing's.
    func testABoxFoundOnACloudBecomesTheDrawings() {
        var p = Project()
        var a = PointCloud(name: "a", path: "/a.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let box = PointCloudCrop(name: "Crop Box", box: CropBox(around: Bounds2D(minX: 0, minY: 0, maxX: 20, maxY: 20), z: 0...50))
        a.crops = [box]
        p.pointClouds = [a, PointCloud(name: "b", path: "/b.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))]
        XCTAssertTrue(p.cropBoxes.isEmpty)
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoxes, [box])
        XCTAssertTrue(p.pointClouds.allSatisfy { $0.ownCrops.isEmpty && $0.crops.count == 1 && $0.crops[0].id == box.id && $0.crops[0].ofDrawing == true })
        let once = p
        p.syncCropBoxes()
        XCTAssertEqual(p, once, "in step already: nothing changes")
    }
}
