import XCTest
import simd
@testable import CivilCore

/// What round parts, boxes and fittings offer the cursor in the 3D view.
final class SolidSnapsTests: XCTestCase {
    private func near(_ a: Point3D, _ b: Point3D, _ tol: Double = 1e-9) -> Bool { abs(a.x - b.x) < tol && abs(a.y - b.y) < tol && abs(a.z - b.z) < tol }

    func testManholeSnapsAtTheCentreOfEveryJointAndRoundItsTopAndBottom() throws {
        let cat = StructureCatalog.stock(metric: false)
        let mh = try XCTUnwrap(cat.types.first { $0.category == .manhole })
        let rim = 100.0, sump = 88.0
        let stack = cat.stack(mh, rim: rim, sump: sump)
        XCTAssertEqual(stack.count, 4)
        let s = cat.snaps(of: mh, rim: rim, sump: sump)
        // A centre at the top, at each of the three joints and at the bottom: five, each once.
        let centres = s.spots.filter { $0.mode == .center }
        XCTAssertEqual(centres.count, 5)
        for z in [rim] + stack.map(\.bottom) { XCTAssertEqual(centres.filter { near($0.point, Point3D(x: 0, y: 0, z: z)) }.count, 1, "one centre at \(z)") }
        XCTAssertTrue(centres.contains { $0.label.hasPrefix("Top of") && $0.label.hasSuffix(", centre") && abs($0.point.z - rim) < 1e-9 })
        // Quadrants only round the cover and round the base: four each, on the part's front, left, back and right.
        let quads = s.spots.filter { $0.mode == .quadrant }
        XCTAssertEqual(quads.count, 8)
        let cover = stack[0].part.length / 2, base = stack[3].part.length / 2
        for (dx, dy) in [(1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0)] {
            XCTAssertTrue(quads.contains { near($0.point, Point3D(x: dx * cover, y: dy * cover, z: rim)) })
            XCTAssertTrue(quads.contains { near($0.point, Point3D(x: dx * base, y: dy * base, z: stack[3].bottom)) })
        }
        // Every circle a person can see: the cover top, the cover's foot, the cone's top where it is a
        // different size, the cone's foot, the riser's foot, the base's top (wider) and the base's foot.
        XCTAssertEqual(s.circles.count, 7)
        for c in s.circles {
            XCTAssertEqual(c.u.z, 0, accuracy: 1e-12); XCTAssertEqual(c.v.z, 0, accuracy: 1e-12)
            let p = c.point(at: 1.1)
            XCTAssertEqual(((p.x - c.centre.x) * (p.x - c.centre.x) + (p.y - c.centre.y) * (p.y - c.centre.y)).squareRoot(), c.radius, accuracy: 1e-9)
        }
        // The cone narrows: its top circle is the size of its top, its foot the size of the riser.
        XCTAssertTrue(s.circles.contains { abs($0.radius - stack[1].part.topDiameter / 2) < 1e-9 && abs($0.centre.z - stack[1].top) < 1e-9 })
        XCTAssertTrue(s.circles.contains { abs($0.radius - stack[1].part.length / 2) < 1e-9 && abs($0.centre.z - stack[1].bottom) < 1e-9 })
        XCTAssertTrue(s.edges.isEmpty)
    }

    func testCatchBasinSnapsAtItsCornersTurnedAsItStands() throws {
        let cat = StructureCatalog.stock(metric: false)
        let cb = try XCTUnwrap(cat.types.first { $0.category == .catchBasin })
        let local = cat.snaps(of: cb, rim: 50, sump: 45)
        // A grate, a box and a slab: eight corners each, the ones they share counted once.
        let corners = local.spots.filter { $0.mode == .endpoint }
        XCTAssertTrue(corners.contains { near($0.point, Point3D(x: 1.5, y: 1.5, z: 45)) }, "a corner of the base slab at the sump")
        XCTAssertTrue(corners.contains { near($0.point, Point3D(x: 10.0 / 12, y: -10.0 / 12, z: 50)) }, "a corner of the grate at the rim")
        XCTAssertEqual(Set(corners.map { "\($0.point.x.rounded(toPlaces: 6)),\($0.point.y.rounded(toPlaces: 6)),\($0.point.z.rounded(toPlaces: 6))" }).count, corners.count)
        XCTAssertFalse(local.edges.isEmpty)
        XCTAssertTrue(local.spots.contains { $0.mode == .midpoint && near($0.point, Point3D(x: 0, y: 1.5, z: 45)) })
        // No middle is offered halfway down a wall.
        XCTAssertFalse(local.spots.contains { $0.mode == .midpoint && abs($0.point.x) > 0.1 && abs($0.point.y) > 0.1 })
        // Stood at 200,300 and turned a quarter turn: the corner that was to the front right is now front left.
        let world = local.placed(at: Point2D(x: 200, y: 300), rotation: 90)
        XCTAssertTrue(world.spots.contains { $0.mode == .endpoint && near($0.point, Point3D(x: 200 + 1.5, y: 300 + 1.5, z: 45)) })
        XCTAssertTrue(world.spots.contains { $0.mode == .endpoint && near($0.point, Point3D(x: 200 + 10.0 / 12, y: 300 + 10.0 / 12, z: 50)) })
        XCTAssertEqual(world.spots.count, local.spots.count)
    }

    func testAPartTurnedInItsStructureKeepsItsTurn() throws {
        // The stock headwall is a 6 ft by 1 ft box set square to its pipe (turned 90° in the structure).
        let cat = StructureCatalog.stock(metric: false)
        let hw = try XCTUnwrap(cat.types.first { $0.category == .headwall })
        let s = cat.snaps(of: hw, rim: 20, sump: 16)
        XCTAssertTrue(s.spots.contains { $0.mode == .endpoint && near($0.point, Point3D(x: 0.5, y: 3, z: 20)) })
        XCTAssertFalse(s.spots.contains { $0.mode == .endpoint && near($0.point, Point3D(x: 3, y: 0.5, z: 20)) })
    }

    func testAHorizontalBarrelGivesItsCrownInvertAndSpringLines() {
        // A fitting on the pipe: a 1 ft diameter body 2 ft long along the pipe, with a wider bell at each end.
        let body = CatalogSolid.cylinder(from: Point3D(x: -1, y: 0, z: 0.5), to: Point3D(x: 1, y: 0, z: 0.5), radius: 0.5)
        let bellA = CatalogSolid.cylinder(from: Point3D(x: -1.2, y: 0, z: 0.5), to: Point3D(x: -0.9, y: 0, z: 0.5), radius: 0.6)
        let bellB = CatalogSolid.cylinder(from: Point3D(x: 0.9, y: 0, z: 0.5), to: Point3D(x: 1.2, y: 0, z: 0.5), radius: 0.6)
        let type = StructureType(name: "Coupling", category: .fitting, mount: .pipe, solids: [body, bellA, bellB])
        let cat = StructureCatalog(parts: [], types: [type])
        // On the pipe: the origin is the invert of the lowest pipe (the sump plus the type's sump depth).
        let s = cat.snaps(of: type, rim: 110, sump: 100)
        // Six ends, a centre at each.
        XCTAssertEqual(s.spots.filter { $0.mode == .center }.count, 6)
        // Only the two outer faces of the bells are open: the body's ends are inside the bells and the
        // bells' inner ends are inside the body.
        XCTAssertEqual(s.circles.count, 2)
        XCTAssertEqual(Set(s.circles.map { $0.centre.x.rounded(toPlaces: 6) }), [-1.2, 1.2])
        let quads = s.spots.filter { $0.mode == .quadrant }
        XCTAssertEqual(quads.count, 8)
        // Round the face at x = 1.2: the crown, the invert and the two spring lines.
        for p in [Point3D(x: 1.2, y: 0, z: 101.1), Point3D(x: 1.2, y: 0, z: 99.9), Point3D(x: 1.2, y: 0.6, z: 100.5), Point3D(x: 1.2, y: -0.6, z: 100.5)] {
            XCTAssertTrue(quads.contains { near($0.point, p) }, "\(p)")
        }
        XCTAssertTrue(s.spots.contains { $0.label == "Fitting end, centre" })
    }

    func testABendGivesItsEndsAndWhereItsCentreLinesMeet() throws {
        // A quarter bend lying flat, turning counter-clockwise about the vertical through (0,2): from (0,0)
        // heading east round to (2,2) heading north.
        let bend = CatalogSolid.elbow(about: Point3D(x: 0, y: 2, z: 0), axis: Point3D(x: 0, y: 0, z: 1), start: Point3D(x: 0, y: 0, z: 0), angle: 90, radius: 0.25)
        let type = StructureType(name: "90 bend", category: .fitting, mount: .pipe, solids: [bend])
        let cat = StructureCatalog(parts: [], types: [type])
        let s = cat.snaps(of: type, rim: 60, sump: 50)
        let centres = s.spots.filter { $0.mode == .center }
        XCTAssertEqual(centres.count, 2)
        XCTAssertTrue(centres.contains { near($0.point, Point3D(x: 0, y: 0, z: 50), 1e-9) })
        XCTAssertTrue(centres.contains { near($0.point, Point3D(x: 2, y: 2, z: 50), 1e-9) })
        // The two centre lines (east from the start, south from the end) meet at 2,0.
        let pi = try XCTUnwrap(s.spots.first { $0.mode == .intersection })
        XCTAssertTrue(near(pi.point, Point3D(x: 2, y: 0, z: 50), 1e-9), "\(pi.point)")
        // Both ends are open: a circle square to the pipe at each, with a crown and an invert.
        XCTAssertEqual(s.circles.count, 2)
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: 0, y: 0, z: 50.25), 1e-9) })
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: 2, y: 2, z: 49.75), 1e-9) })
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: 0, y: 0.25, z: 50), 1e-9) })
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: 2.25, y: 2, z: 50), 1e-9) })
        // A bend that turns the other way meets on the other side.
        let other = CatalogSolid.elbow(about: Point3D(x: 0, y: -2, z: 0), axis: Point3D(x: 0, y: 0, z: 1), start: Point3D(x: 0, y: 0, z: 0), angle: -90, radius: 0.25)
        let t2 = StructureType(name: "90 bend", category: .fitting, mount: .pipe, solids: [other])
        let pi2 = try XCTUnwrap(StructureCatalog(parts: [], types: [t2]).snaps(of: t2, rim: 60, sump: 50).spots.first { $0.mode == .intersection })
        XCTAssertTrue(near(pi2.point, Point3D(x: 2, y: 0, z: 50), 1e-9), "\(pi2.point)")
    }

    func testABellThatStartsWhereItsBarrelDoesIsTheFace() throws {
        // A mechanical-joint 45° bend as the catalogs draw it (inches): the bend, a straight leg each end,
        // and a bell on each leg that starts at the very end of the leg.
        let z = 3.09, d = 0.5.squareRoot()
        let solids = [
            CatalogSolid.elbow(about: Point3D(x: -2.8581, y: 6.9, z: z), axis: Point3D(x: 0, y: 0, z: 1), start: Point3D(x: -2.8581, y: 0, z: z), angle: 45, radius: 3.45),
            CatalogSolid.cylinder(from: Point3D(x: -5.5, y: 0, z: z), to: Point3D(x: -2.8581, y: 0, z: z), radius: 3.45),
            CatalogSolid.cylinder(from: Point3D(x: 2.021, y: 2.021, z: z), to: Point3D(x: 5.5 * d, y: 5.5 * d, z: z), radius: 3.45),
            CatalogSolid.cylinder(from: Point3D(x: -5.5, y: 0, z: z), to: Point3D(x: -3.0, y: 0, z: z), radius: 5.53),
            CatalogSolid.cylinder(from: Point3D(x: 5.5 * d, y: 5.5 * d, z: z), to: Point3D(x: 3 * d, y: 3 * d, z: z), radius: 5.53),
        ]
        let type = StructureType(name: "45 bend", category: .fitting, mount: .pipe, solids: solids)
        let s = StructureCatalog(parts: [], types: [type]).snaps(of: type, rim: 20, sump: 10)
        // Two faces, each the bell's: one circle and four quadrants at each, none on the joints inside.
        XCTAssertEqual(s.circles.count, 2)
        for c in s.circles { XCTAssertEqual(c.radius, 5.53, accuracy: 1e-9) }
        XCTAssertEqual(s.spots.filter { $0.mode == .quadrant }.count, 8)
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: -5.5, y: 0, z: 10 + z + 5.53)) }, "the crown of the bell's face")
        XCTAssertTrue(s.spots.contains { $0.mode == .center && near($0.point, Point3D(x: -5.5, y: 0, z: 10 + z)) })
        XCTAssertEqual(s.spots.filter { $0.mode == .center && near($0.point, Point3D(x: -5.5, y: 0, z: 10 + z)) }.count, 1, "the barrel and the bell share that centre: once")
        // The centre lines meet at the fitting's origin, where the run's vertex is.
        let pi = try XCTUnwrap(s.spots.first { $0.mode == .intersection })
        XCTAssertTrue(near(pi.point, Point3D(x: 0, y: 0, z: 10 + z), 1e-3), "\(pi.point)")
    }

    func testAnUprightPieceMeasuredFromTheRimHasATopAndABottom() {
        // A hydrant barrel standing 2.5 ft out of the ground from 1 ft below it, on a part that sits on the pipe.
        let barrel = CatalogSolid(kind: .cylinder, p: Point3D(x: 0, y: 0, z: -1), q: Point3D(x: 0, y: 0, z: 2.5), radius: 0.3, atRim: true)
        let nozzle = CatalogSolid(kind: .cylinder, p: Point3D(x: 0.25, y: 0, z: 1.8), q: Point3D(x: 0.6, y: 0, z: 1.8), radius: 0.12, atRim: true)
        let type = StructureType(name: "Hydrant", category: .hydrant, mount: .pipe, solids: [barrel, nozzle])
        let s = StructureCatalog(parts: [], types: [type]).snaps(of: type, rim: 200, sump: 195)
        XCTAssertTrue(s.spots.contains { $0.label == "Hydrant top, centre" && near($0.point, Point3D(x: 0, y: 0, z: 202.5)) })
        XCTAssertTrue(s.spots.contains { $0.label == "Hydrant bottom, centre" && near($0.point, Point3D(x: 0, y: 0, z: 199)) })
        // The nozzle's face is open and has quadrants; its root is inside the barrel and has only a centre.
        XCTAssertTrue(s.spots.contains { $0.mode == .quadrant && near($0.point, Point3D(x: 0.6, y: 0, z: 201.92)) })
        XCTAssertFalse(s.spots.contains { $0.mode == .quadrant && abs($0.point.x - 0.25) < 1e-9 })
        XCTAssertTrue(s.spots.contains { $0.mode == .center && near($0.point, Point3D(x: 0.25, y: 0, z: 201.8)) })
    }

    func testPipesCrossTheWallWhereTheirOwnLineLeavesTheStructure() throws {
        let cat = StructureCatalog.stock(metric: false)
        let mh = try XCTUnwrap(cat.types.first { $0.category == .manhole })
        let cb = try XCTUnwrap(cat.types.first { $0.category == .catchBasin })
        var n = PipeNetwork(name: "N")
        // A run from a catch basin at the origin east to a manhole 100 ft away, falling 1 ft, and on north.
        let run = PipeRun(name: "R", pipeTypeID: UUID(), points: [Point3D(x: 0, y: 0, z: 96), Point3D(x: 100, y: 0, z: 95), Point3D(x: 100, y: 80, z: 94.2)])
        n.runs = [run]
        let a = NetworkStructure(name: "CB", structureTypeID: cb.id, location: Point2D(x: 0, y: 0), rimElevation: 100, rotation: 45)
        let b = NetworkStructure(name: "MH", structureTypeID: mh.id, location: Point2D(x: 100, y: 0), rimElevation: 101)
        n.structures = [a, b]
        // The manhole is round, 64 in across at its base: both pipes cross 32 in from its middle.
        let r = 32.0 / 12
        let atMH = n.wallCrossings(of: b, catalog: cat)
        XCTAssertEqual(atMH.count, 2)
        XCTAssertTrue(atMH.contains { near($0.invert, Point3D(x: 100 - r, y: 0, z: 95 + r / 100), 1e-9) })
        XCTAssertTrue(atMH.contains { near($0.invert, Point3D(x: 100, y: r, z: 95 - 0.8 * r / 80), 1e-9) })
        // The catch basin is 3 ft square, turned 45°: the pipe leaves through a corner, 1.5·√2 out.
        let atCB = n.wallCrossings(of: a, catalog: cat)
        XCTAssertEqual(atCB.count, 1)
        let reach = 1.5 * 2.0.squareRoot()
        XCTAssertTrue(near(atCB[0].invert, Point3D(x: reach, y: 0, z: 96 - reach / 100), 1e-9), "\(atCB[0].invert)")
        // Square on, it leaves through the middle of a side.
        var square = a; square.rotation = 0
        XCTAssertEqual(n.wallCrossings(of: square, catalog: cat).first?.invert.x ?? 0, 1.5, accuracy: 1e-9)
        // A fitting on the pipe has no wall to cross.
        let fit = StructureType(name: "Tee", category: .fitting, mount: .pipe, solids: [.cylinder(from: Point3D(x: -1, y: 0, z: 0), to: Point3D(x: 1, y: 0, z: 0), radius: 0.3)])
        var cat2 = cat; cat2.types.append(fit)
        XCTAssertTrue(n.wallCrossings(of: NetworkStructure(name: "T", structureTypeID: fit.id, location: Point2D(x: 100, y: 0), rimElevation: 101), catalog: cat2).isEmpty)
    }
}

private extension Double {
    func rounded(toPlaces n: Int) -> Double { let k = pow(10.0, Double(n)); return (self * k).rounded() / k }
}
