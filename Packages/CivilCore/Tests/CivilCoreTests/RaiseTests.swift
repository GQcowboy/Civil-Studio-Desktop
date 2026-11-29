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

    /// Crops are the drawing's: a box or a boundary crops every cloud, and several narrow what shows to
    /// what is in all of them. Only a piece selected out of a cloud is that cloud's own.
    func testCropsOfTheDrawingCropEveryCloud() throws {
        var p = Project()
        var a = PointCloud(name: "a", path: "/a.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let piece = PointCloudCrop(name: "Deleted points", vertices: [], inverted: true, volume: PointCloudVolume.prism([Point2D(x: 90, y: 90), Point2D(x: 100, y: 90), Point2D(x: 100, y: 100), Point2D(x: 90, y: 100)]))
        a.crops = [piece]
        let b = PointCloud(name: "b", path: "/b.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        p.pointClouds = [a, b]
        p.syncCropBoxes()
        XCTAssertEqual(p.pointClouds[0].crops, [piece], "with no crop of the drawing's nothing changes")
        XCTAssertTrue(p.pointClouds[1].crops.isEmpty)
        func shows(_ c: PointCloud, _ x: Double, _ y: Double) -> Bool { c.crops.filter(\.isUsable).allSatisfy { $0.shapeContains(Point3D(x: x, y: y, z: 10)) != $0.inverted } }

        // A boundary (POINTCLOUDCROP) crops both clouds.
        let outline = PointCloudCrop(name: "Rectangular", vertices: [Point2D(x: 0, y: 0), Point2D(x: 85, y: 0), Point2D(x: 85, y: 30), Point2D(x: 0, y: 30)])
        p.drawingCrops = [outline]
        p.syncCropBoxes()
        for c in p.pointClouds { XCTAssertTrue(shows(c, 50, 10)); XCTAssertFalse(shows(c, 50, 40), "outside the boundary, in either cloud") }
        XCTAssertEqual(p.cropBoundaries, [outline]); XCTAssertTrue(p.cropBoxes.isEmpty)

        // Two boxes that overlap from x 10 to 20: with the boundary, what shows is inside all three.
        let west = PointCloudCrop(name: "Crop Box", box: CropBox(around: Bounds2D(minX: 0, minY: 0, maxX: 20, maxY: 20), z: 0...50))
        let east = PointCloudCrop(name: "Crop Box 2", box: CropBox(around: Bounds2D(minX: 10, minY: 0, maxX: 80, maxY: 20), z: 0...50))
        p.cropBoxes = [west, east]
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoundaries, [outline], "setting the boxes leaves the boundaries")
        for c in p.pointClouds {
            XCTAssertTrue(shows(c, 15, 10), "inside both boxes")
            XCTAssertFalse(shows(c, 5, 10), "inside the first only"); XCTAssertFalse(shows(c, 70, 10), "inside the second only")
            XCTAssertFalse(shows(c, 90, 10), "inside neither")
        }
        XCTAssertEqual(p.pointClouds[0].ownCrops, [piece], "the piece selected out of a cloud is still its own")
        XCTAssertTrue(p.pointClouds[1].ownCrops.isEmpty)
        XCTAssertEqual(p.pointClouds[1].crops.map(\.id), [outline.id, west.id, east.id], "the cloud carries a copy of each of the drawing's crops")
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

        // A cloud that is moved does not take the crops with it, and one attached later is cropped too.
        p.transformPointClouds([b.id], by: .translation(Vector2D(dx: 500, dy: 0)))
        p.pointClouds.append(PointCloud(name: "c", path: "/c.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50)))
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoxes[0].box, west.box); XCTAssertEqual(p.cropBoundaries[0].vertices, outline.vertices)
        XCTAssertTrue(shows(p.pointClouds[1], 15, 10)); XCTAssertFalse(shows(p.pointClouds[1], 515, 10), "the crops stayed where they were in the drawing")
        XCTAssertTrue(shows(p.pointClouds[2], 15, 10)); XCTAssertFalse(shows(p.pointClouds[2], 70, 10))

        // A crop deleted from the drawing is gone from every cloud, and does not come back from a cloud's copy.
        p.cropBoxes.removeAll { $0.id == east.id }
        p.syncCropBoxes()
        XCTAssertEqual(p.cropBoxes.map(\.name), ["Crop Box", "Hole"])
        XCTAssertTrue(shows(p.pointClouds[2], 5, 10))
        p.cropBoundaries = []
        p.syncCropBoxes()
        XCTAssertTrue(p.cropBoundaries.isEmpty); XCTAssertEqual(p.cropBoxes.count, 2)
        XCTAssertTrue(shows(p.pointClouds[2], 5, 10)); XCTAssertFalse(shows(p.pointClouds[2], 50, 10), "the box still crops")

        // Saved with the drawing; with the drawing's crops gone every cloud is whole, bar its own pieces.
        var back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.drawingCrops.map(\.name), ["Crop Box", "Hole"])
        back.drawingCrops = []
        back.syncCropBoxes()
        XCTAssertEqual(back.pointClouds[0].crops, [piece]); XCTAssertTrue(back.pointClouds[1].crops.isEmpty)
    }

    /// An older drawing kept a crop on the cloud it was made for: opened now, a box or a boundary is the
    /// drawing's and crops every cloud. A piece selected out of the cloud stays its own.
    func testACropFoundOnACloudBecomesTheDrawings() {
        var p = Project()
        var a = PointCloud(name: "a", path: "/a.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))
        let box = PointCloudCrop(name: "Crop Box", box: CropBox(around: Bounds2D(minX: 0, minY: 0, maxX: 20, maxY: 20), z: 0...50))
        let outline = PointCloudCrop(name: "Polygonal", vertices: [Point2D(x: 0, y: 0), Point2D(x: 90, y: 0), Point2D(x: 90, y: 90)])
        let piece = PointCloudCrop(name: "Kept points", vertices: [], volume: PointCloudVolume.prism([Point2D(x: 0, y: 0), Point2D(x: 50, y: 0), Point2D(x: 50, y: 50), Point2D(x: 0, y: 50)]))
        a.crops = [outline, box, piece]
        p.pointClouds = [a, PointCloud(name: "b", path: "/b.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))]
        XCTAssertTrue(p.drawingCrops.isEmpty)
        p.syncCropBoxes()
        XCTAssertEqual(p.drawingCrops, [outline, box])
        XCTAssertEqual(p.cropBoxes, [box]); XCTAssertEqual(p.cropBoundaries, [outline])
        XCTAssertEqual(p.pointClouds[0].ownCrops, [piece]); XCTAssertTrue(p.pointClouds[1].ownCrops.isEmpty)
        XCTAssertEqual(p.pointClouds[0].crops.map(\.id), [piece.id, outline.id, box.id])
        XCTAssertEqual(p.pointClouds[1].crops.map(\.id), [outline.id, box.id])
        XCTAssertTrue(p.pointClouds[1].crops.allSatisfy { $0.ofDrawing == true })
        let once = p
        p.syncCropBoxes()
        XCTAssertEqual(p, once, "in step already: nothing changes")
    }
}
