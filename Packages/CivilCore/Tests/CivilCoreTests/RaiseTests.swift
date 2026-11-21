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
}
