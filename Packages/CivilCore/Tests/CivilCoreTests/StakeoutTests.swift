import XCTest
@testable import CivilCore

final class StakeoutTests: XCTestCase {
    /// A straight 100 m run east along y = 0 falling from 10 to 9.
    let path = [Point3D(x: 0, y: 0, z: 10), Point3D(x: 100, y: 0, z: 9)]

    func testIntervalAndOffsetsBothSides() {
        var o = StakeoutOptions()
        o.interval = 25; o.horizontalOffset = 5; o.verticalOffset = 0.5
        let pts = StakeoutBuilder.stake(path: path, closed: false, options: o, surface: nil)
        XCTAssertEqual(pts.count, 15)
        let centre = pts.filter { $0.offset == 0 }
        XCTAssertEqual(centre.map(\.station), [0, 25, 50, 75, 100])
        XCTAssertEqual(centre.map(\.kind), [.vertex, .interval, .interval, .interval, .vertex])
        // Elevation = invert + vertical offset, interpolated along the run.
        XCTAssertEqual(centre[2].location.z, 9.5 + 0.5, accuracy: 1e-9)
        // Offsets are perpendicular: left is +y (travelling east), right is −y.
        let left = pts.filter { $0.kind == .offsetLeft }, right = pts.filter { $0.kind == .offsetRight }
        XCTAssertEqual(left.count, 5); XCTAssertEqual(right.count, 5)
        XCTAssertEqual(left[1].location.y, 5, accuracy: 1e-9)
        XCTAssertEqual(right[1].location.y, -5, accuracy: 1e-9)
        XCTAssertEqual(left[1].offset, -5); XCTAssertEqual(right[1].offset, 5)
        XCTAssertEqual(left[1].location.x, 25, accuracy: 1e-9)
        XCTAssertEqual(left[1].description, "STK 0+025.00 L5.00")
        XCTAssertEqual(right[4].description, "STK 0+100.00 R5.00")
    }

    func testVerticesOnlyAndOneSide() {
        var o = StakeoutOptions()
        o.interval = nil; o.horizontalOffset = 3; o.side = .right; o.includeCentreline = false
        let pts = StakeoutBuilder.stake(path: [Point3D(x: 0, y: 0, z: 1), Point3D(x: 10, y: 0, z: 1), Point3D(x: 10, y: 10, z: 1)], closed: false, options: o, surface: nil)
        XCTAssertEqual(pts.count, 3)
        XCTAssertTrue(pts.allSatisfy { $0.kind == .offsetRight })
        // At the bend the offset follows the bisector (east then north → right is south-east).
        let bend = pts[1]
        XCTAssertEqual(bend.location.x, 10 + 3 / 2.0.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(bend.location.y, 0 - 3 / 2.0.squareRoot(), accuracy: 1e-9)
    }

    func testClosedSquareDoesNotRepeatTheFirstVertex() {
        var o = StakeoutOptions(); o.interval = nil
        let sq = [Point3D(x: 0, y: 0, z: 0), Point3D(x: 10, y: 0, z: 0), Point3D(x: 10, y: 10, z: 0), Point3D(x: 0, y: 10, z: 0)]
        let pts = StakeoutBuilder.stake(path: sq, closed: true, options: o, surface: nil)
        XCTAssertEqual(pts.count, 4)
        o.interval = 5
        let more = StakeoutBuilder.stake(path: sq, closed: true, options: o, surface: nil)
        XCTAssertEqual(more.count, 8)
    }

    func testSurfaceAndFixedElevationSources() {
        let s = TinSurface(name: "Flat", vertices: [Point3D(x: -10, y: -10, z: 50), Point3D(x: 200, y: -10, z: 50), Point3D(x: 200, y: 200, z: 50), Point3D(x: -10, y: 200, z: 50)], triangles: [TinTriangle(0, 1, 2), TinTriangle(0, 2, 3)])
        let q = SurfaceQuery(surface: s)
        var o = StakeoutOptions(); o.interval = 50; o.elevation = .surface; o.verticalOffset = -1
        let pts = StakeoutBuilder.stake(path: path, closed: false, options: o, surface: q)
        XCTAssertEqual(pts.count, 3)
        XCTAssertTrue(pts.allSatisfy { abs($0.location.z - 49) < 1e-9 })
        o.elevation = .fixed(12.25); o.verticalOffset = 0
        XCTAssertTrue(StakeoutBuilder.stake(path: path, closed: false, options: o, surface: q).allSatisfy { $0.location.z == 12.25 })
    }

    func testAlignmentWithArcOffsetsStayAtDistance() {
        var a = Alignment(name: "A")
        a.pis = [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 100, y: 0), radius: 50), AlignmentPI(location: Point2D(x: 100, y: 100))]
        let g = AlignmentGeometry(alignment: a)
        var o = StakeoutOptions(); o.interval = 10; o.horizontalOffset = 5; o.includeCentreline = false
        let pts = StakeoutBuilder.stake(alignment: g, options: o, surface: nil)
        XCTAssertFalse(pts.isEmpty)
        for p in pts {
            let so = g.stationOffset(of: p.location.plan)!
            XCTAssertEqual(abs(so.offset), 5, accuracy: 1e-6, "station \(p.station)")
        }
        // Geometry points (PC/PT) are staked too.
        for gp in g.geometryPoints() { XCTAssertTrue(pts.contains { abs($0.station - gp.station) < 1e-6 }, gp.label) }
    }

    func testStructureRimSumpBoth() {
        var p = Project(name: "S", linearUnit: .meter)
        var n = PipeNetwork(name: "Storm")
        let mh = NetworkStructure(name: "MH - (1)", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 5, y: 5), rimElevation: 100, sumpOverride: 96.5)
        n.structures = [mh]
        p.pipeNetworks = [n]
        var o = StakeoutOptions()
        var pts = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o)
        XCTAssertEqual(pts.count, 1); XCTAssertEqual(pts[0].kind, .rim); XCTAssertEqual(pts[0].location.z, 100)
        XCTAssertEqual(pts[0].description, "STK MH - (1) RIM")
        o.structureElevation = .sump
        pts = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o)
        XCTAssertEqual(pts.count, 1); XCTAssertEqual(pts[0].location.z, 96.5)
        o.structureElevation = .both; o.verticalOffset = 1
        pts = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o)
        XCTAssertEqual(pts.map(\.location.z), [101, 97.5])
    }

    func testStakeoutSetRoundTripsThroughProject() throws {
        var p = Project(name: "S", linearUnit: .foot)
        var o = StakeoutOptions(); o.interval = 25; o.horizontalOffset = 5; o.elevation = .fixed(3)
        p.stakeoutSets = [StakeoutSet(name: "Stakeout 1", source: "Pipe - (1)", options: o, entries: [.init(number: 1, station: 0, offset: -5, kind: .offsetLeft)])]
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.stakeoutSets.count, 1)
        XCTAssertEqual(back.stakeoutSets[0].options, o)
        XCTAssertEqual(back.stakeoutSets[0].entries[0].kind, .offsetLeft)
        // Older documents without the key decode to no sets.
        let old = try JSONDecoder().decode(Project.self, from: Data("{\"name\":\"Old\"}".utf8))
        XCTAssertTrue(old.stakeoutSets.isEmpty)
    }

    /// Structure offsets in grid directions: N/S, E/W or all four, at the rim and/or sump.
    func testStructureDirectionOffsets() {
        var p = Project(name: "S", linearUnit: .foot)
        var n = PipeNetwork(name: "Storm")
        let mh = NetworkStructure(name: "MH - (1)", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 100, y: 200), rimElevation: 50, sumpOverride: 40)
        n.structures = [mh]
        p.pipeNetworks = [n]
        var o = StakeoutOptions()
        o.horizontalOffset = 5; o.structureDirections = StakeoutOptions.Direction.northSouth
        let ns = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o, unit: .foot)
        XCTAssertEqual(ns.map(\.kind), [.rim, .north, .south])
        XCTAssertEqual(ns[1].location.x, 100, accuracy: 1e-9); XCTAssertEqual(ns[1].location.y, 205, accuracy: 1e-9)
        XCTAssertEqual(ns[2].location.y, 195, accuracy: 1e-9)
        XCTAssertTrue(ns.allSatisfy { $0.location.z == 50 })
        XCTAssertEqual(ns[1].description, "STK MH - (1) RIM N5.00")
        XCTAssertEqual(ns[1].offset, 5)
        o.structureDirections = StakeoutOptions.Direction.all; o.structureElevation = .both; o.includeCentreline = false
        let all = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o, unit: .foot)
        XCTAssertEqual(all.count, 8)
        XCTAssertEqual(all.filter { $0.kind == .east }.map(\.location.z), [50, 40])
        XCTAssertEqual(all.first { $0.kind == .west }!.location.x, 95, accuracy: 1e-9)
        // No offset distance → centre only, whatever the directions.
        o.horizontalOffset = 0; o.includeCentreline = true
        XCTAssertEqual(StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o, unit: .foot).map(\.kind), [.rim, .sump])
        // Offset points take the ground when the elevation source is the surface.
        let flat = TinSurface(name: "G", vertices: [Point3D(x: 0, y: 0, z: 52), Point3D(x: 300, y: 0, z: 52), Point3D(x: 300, y: 300, z: 52), Point3D(x: 0, y: 300, z: 52)], triangles: [TinTriangle(0, 1, 2), TinTriangle(0, 2, 3)])
        o.horizontalOffset = 5; o.structureElevation = .rim; o.elevation = .surface; o.structureDirections = [.east]
        let g = StakeoutBuilder.stake(structure: mh, network: n, catalog: p.structureCatalog, options: o, surface: SurfaceQuery(surface: flat), unit: .foot)
        XCTAssertEqual(g.map(\.location.z), [52, 52])
        XCTAssertTrue(StakeoutPoint.Kind.east.isStructure); XCTAssertFalse(StakeoutPoint.Kind.interval.isStructure)
    }

    func testDirectionsRoundTripInTheOptions() throws {
        var o = StakeoutOptions(); o.structureDirections = [.west, .north]
        let back = try JSONDecoder().decode(StakeoutOptions.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.structureDirections, [.north, .west])
        let old = try JSONDecoder().decode(StakeoutOptions.self, from: Data("{\"horizontalOffset\":2}".utf8))
        XCTAssertTrue(old.structureDirections.isEmpty)
    }
}
