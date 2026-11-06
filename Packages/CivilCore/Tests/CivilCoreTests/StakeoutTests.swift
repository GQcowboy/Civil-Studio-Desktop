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
}
