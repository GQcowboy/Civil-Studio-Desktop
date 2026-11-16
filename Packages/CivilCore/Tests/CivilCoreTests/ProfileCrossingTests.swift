import XCTest
@testable import CivilCore

final class ProfileCrossingTests: XCTestCase {
    /// "Main" runs 200 east from the origin, stations 1000 to 1200.
    func main() -> Alignment {
        Alignment(name: "Main", startingStation: 1000, pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 200, y: 0))])
    }

    func pipe() -> PipeType { PipeType(name: "1000 RCP", service: "Storm", material: "RCP", innerDiameter: 1, wallThickness: 0.1) }

    func find(_ p: Project, _ a: Alignment, _ o: ProfileCrossings.Options = .init()) -> [ProfileCrossing] {
        ProfileCrossings.find(alignment: a, geometry: AlignmentGeometry(alignment: a), project: p, options: o)
    }

    func testPipesCrossAtTheirInvertAndStretchWithTheSkew() {
        var p = Project(name: "T", linearUnit: .meter)
        let a = main(), t = pipe()
        p.alignments = [a]; p.pipeCatalog.types = [t]
        var n = PipeNetwork(name: "Storm")
        // Square across at x = 50, rising from 94 to 96: invert 95 on the centreline.
        n.runs.append(PipeRun(name: "P-1", pipeTypeID: t.id, points: [Point3D(x: 50, y: -20, z: 94), Point3D(x: 50, y: 20, z: 96)]))
        // 30 degrees to the alignment, through (100, 0).
        let dx = 20 / tan(Double.pi / 6)
        n.runs.append(PipeRun(name: "P-2", pipeTypeID: t.id, points: [Point3D(x: 100 - dx, y: -20, z: 90), Point3D(x: 100 + dx, y: 20, z: 90)]))
        // A few degrees off it: the stretch stops at eight spans.
        n.runs.append(PipeRun(name: "P-3", pipeTypeID: t.id, points: [Point3D(x: 120, y: -1.5, z: 90), Point3D(x: 180, y: 1.5, z: 90)]))
        // Down the centreline, wandering a hair either side: it runs along the profile and is not a crossing.
        n.runs.append(PipeRun(name: "P-5", pipeTypeID: t.id, points: [Point3D(x: 20, y: -0.02, z: 90), Point3D(x: 40, y: 0.02, z: 90), Point3D(x: 60, y: -0.02, z: 90)]))
        // Does not reach the alignment.
        n.runs.append(PipeRun(name: "P-4", pipeTypeID: t.id, points: [Point3D(x: 10, y: 5, z: 90), Point3D(x: 10, y: 50, z: 90)]))
        p.pipeNetworks = [n]

        let c = find(p, a)
        XCTAssertEqual(c.map(\.name), ["P-1", "P-2", "P-3"])
        XCTAssertTrue(c.allSatisfy { $0.kind == .pipe && $0.containerID == n.id })
        XCTAssertEqual(c[0].station, 1050, accuracy: 1e-6)
        XCTAssertEqual(c[0].elevation!, 95, accuracy: 1e-9)
        XCTAssertEqual(c[0].top!, 96, accuracy: 1e-9)
        XCTAssertEqual(c[0].skew, 90, accuracy: 1e-6)
        XCTAssertEqual(c[0].width, 1, accuracy: 1e-9)
        XCTAssertEqual(c[0].wall, 0.1); XCTAssertTrue(c[0].round)
        XCTAssertEqual(c[0].detail, "\(t.sizeLabel) RCP")
        XCTAssertEqual(c[1].station, 1100, accuracy: 1e-6)
        XCTAssertEqual(c[1].skew, 30, accuracy: 1e-6)
        XCTAssertEqual(c[1].width, 2, accuracy: 1e-6)          // 1 / sin 30
        XCTAssertEqual(c[2].station, 1150, accuracy: 1e-6)
        XCTAssertEqual(c[2].width, ProfileCrossings.widestSkewedPipe, accuracy: 1e-9)

        // A network already drawn along the profile: only what crosses it steeply.
        XCTAssertEqual(find(p, a, .init(along: [n.id])).map(\.name), ["P-1", "P-2"])
        XCTAssertEqual(find(p, a, .init(along: [n.id], alongSkew: 45)).map(\.name), ["P-1"])
        // Kinds can be left out, and a network that is switched off is.
        XCTAssertTrue(find(p, a, .init(kinds: [.structure, .linework])).isEmpty)
        p.setHidden([n.id], true)
        XCTAssertTrue(find(p, a).isEmpty)
    }

    func testAVertexOnTheProfileCountsOnce() {
        var p = Project(name: "T", linearUnit: .meter)
        let t = pipe()
        p.pipeCatalog.types = [t]
        var n = PipeNetwork(name: "Storm")
        n.runs = [PipeRun(name: "P-1", pipeTypeID: t.id, points: [Point3D(x: 50, y: -20, z: 94), Point3D(x: 50, y: 0, z: 95), Point3D(x: 50, y: 20, z: 96)])]
        p.pipeNetworks = [n]
        // The profile's own corner sits on the pipe as well.
        let path = PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 50, y: 0), Point2D(x: 100, y: 0)])
        let c = ProfileCrossings.find(path: path, project: p)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].station, 50, accuracy: 1e-9)
        XCTAssertEqual(c[0].elevation!, 95, accuracy: 1e-9)
    }

    func testStructuresTheProfilePassesThrough() {
        var p = Project(name: "T", linearUnit: .meter)
        let a = main()
        var n = PipeNetwork(name: "Sanitary")
        n.structures = [
            NetworkStructure(name: "MH-1", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 150, y: 0.3), rimElevation: 100),
            NetworkStructure(name: "MH-2", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 160, y: 5), rimElevation: 100),
        ]
        p.pipeNetworks = [n]
        let c = find(p, a)
        XCTAssertEqual(c.map(\.name), ["MH-1"])
        XCTAssertEqual(c[0].kind, .structure)
        XCTAssertEqual(c[0].station, 1150, accuracy: 1e-6)
        XCTAssertEqual(c[0].top, 100)
        XCTAssertEqual(c[0].elevation!, n.sumpElevation(of: n.structures[0], catalog: p.structureCatalog), accuracy: 1e-9)
        XCTAssertLessThan(c[0].elevation!, 100)
        XCTAssertGreaterThan(c[0].width, 0.5)
        XCTAssertEqual(c[0].detail, "Sanitary")
        // Drawn lengthwise with its network, it is not a crossing as well.
        XCTAssertTrue(find(p, a, .init(along: [n.id])).isEmpty)
    }

    func testSuperlinesAlignmentsAndLotLines() {
        var p = Project(name: "T", linearUnit: .foot)
        let a = main()
        var side = Alignment(name: "Side St", startingStation: 0, pis: [AlignmentPI(location: Point2D(x: 60, y: -50)), AlignmentPI(location: Point2D(x: 60, y: 50))])
        side.profiles = [Profile(name: "Side FG", kind: .layout, pvis: [ProfilePVI(station: 0, elevation: 100), ProfilePVI(station: 100, elevation: 110)])]
        p.alignments = [a, side]
        var site = Site(name: "Site 1")
        site.featureLines = [FeatureLine(name: "Curb", points: [Point3D(x: 120, y: -10, z: 101), Point3D(x: 120, y: 10, z: 103)])]
        site.parcels = [
            Parcel(number: 1, name: "Lot 1", vertices: [Point2D(x: 140, y: -30), Point2D(x: 170, y: -30), Point2D(x: 170, y: 30), Point2D(x: 140, y: 30)]),
            Parcel(number: 2, name: "Lot 2", vertices: [Point2D(x: 170, y: -30), Point2D(x: 190, y: -30), Point2D(x: 190, y: 30), Point2D(x: 170, y: 30)]),
        ]
        p.sites = [site]

        let c = find(p, a)
        XCTAssertEqual(c.map(\.kind), [.alignment, .superline, .parcel, .parcel, .parcel])
        // The other alignment, at its own design grade where they meet (its station 50).
        XCTAssertEqual(c[0].name, "Side St")
        XCTAssertEqual(c[0].station, 1060, accuracy: 1e-6)
        XCTAssertEqual(c[0].otherStation!, 50, accuracy: 1e-6)
        XCTAssertEqual(c[0].elevation!, 105, accuracy: 1e-6)
        // The superline halfway up its rise.
        XCTAssertEqual(c[1].name, "Curb")
        XCTAssertEqual(c[1].station, 1120, accuracy: 1e-6)
        XCTAssertEqual(c[1].elevation!, 102, accuracy: 1e-9)
        XCTAssertEqual(c[1].containerID, site.id)
        // The line the two lots share is one crossing.
        XCTAssertEqual(c[2...].map(\.name), ["Lot 1", "Lot 1 / Lot 2", "Lot 2"])
        XCTAssertEqual(c[2...].map { ($0.station * 1000).rounded() / 1000 }, [1140, 1170, 1190])
        XCTAssertTrue(c[2...].allSatisfy { $0.elevation == nil })

        // The profile's own alignment never crosses itself; seen from the side street, Main does (no design: no elevation).
        let back = find(p, side, .init(kinds: [.alignment]))
        XCTAssertEqual(back.map(\.name), ["Main"])
        XCTAssertEqual(back[0].station, 50, accuracy: 1e-6)
        XCTAssertNil(back[0].elevation)
        p.setHidden([side.id], true)
        XCTAssertTrue(find(p, a, .init(kinds: [.alignment])).isEmpty)
    }

    func testLineworkOnShowingLayers() {
        var p = Project(name: "T", linearUnit: .foot)
        p.layers.append(Layer(name: "V-UTIL-WATR"))
        p.layers.append(Layer(name: "OFF", isOn: false))
        p.entities = [
            DrawingEntity(layer: "V-UTIL-WATR", geometry: .line(start: Point2D(x: 20, y: -5), end: Point2D(x: 20, y: 5))),
            DrawingEntity(layer: "0", elevation: 98.5, geometry: .circle(center: Point2D(x: 30, y: 0), radius: 2)),
            DrawingEntity(layer: "0", geometry: .polyline(vertices: [PolylineVertex(Point2D(x: 10, y: -5)), PolylineVertex(Point2D(x: 10, y: 0)), PolylineVertex(Point2D(x: 10, y: 5))], closed: false)),
            DrawingEntity(layer: "OFF", geometry: .line(start: Point2D(x: 40, y: -5), end: Point2D(x: 40, y: 5))),
            DrawingEntity(layer: "0", geometry: .text(insertion: Point2D(x: 45, y: 0), height: 1, rotation: 0, value: "note")),
            DrawingEntity(layer: "0", geometry: .xline(point: Point2D(x: 46, y: 0), direction: Vector2D(dx: 0, dy: 1))),
        ]
        let path = PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 100, y: 0)])
        let c = ProfileCrossings.find(path: path, project: p)
        XCTAssertEqual(c.map { ($0.station * 1000).rounded() / 1000 }, [10, 20, 28, 32])
        XCTAssertTrue(c.allSatisfy { $0.kind == .linework })
        XCTAssertEqual(c[1].name, "V-UTIL-WATR")
        XCTAssertNil(c[1].elevation)                       // drawn flat: no elevation to show
        XCTAssertEqual(c[2].elevation, 98.5); XCTAssertEqual(c[3].elevation, 98.5)
        XCTAssertEqual(Set(c.map(\.id)).count, c.count)
    }

    func testAlongACurveAndAQuickProfilesLine() {
        var p = Project(name: "T", linearUnit: .foot)
        // A quarter turn of radius 50 between two tangents.
        let a = Alignment(name: "Loop", startingStation: 0, pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 100, y: 0), radius: 50), AlignmentPI(location: Point2D(x: 100, y: 100))])
        let g = AlignmentGeometry(alignment: a)
        // A line from the curve's centre out through its middle crosses it square.
        p.entities = [DrawingEntity(layer: "0", geometry: .line(start: Point2D(x: 50, y: 50), end: Point2D(x: 100, y: 0)))]
        let c = find(p, a)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].station, 50 + 50 * Double.pi / 4, accuracy: 0.01)      // the station on the arc, not on its chords
        XCTAssertEqual(c[0].station, g.stationOffset(of: c[0].location)!.station, accuracy: 1e-9)
        XCTAssertEqual(c[0].skew, 90, accuracy: 0.5)

        // A quick profile's line measures by distance along its legs.
        p.entities = [DrawingEntity(layer: "0", geometry: .line(start: Point2D(x: 90, y: 30), end: Point2D(x: 110, y: 30)))]
        let q = ProfileCrossings.find(path: PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 100, y: 0), Point2D(x: 100, y: 100)]), project: p)
        XCTAssertEqual(q.map(\.station), [130])

        // A quick profile made along an alignment: the alignment runs along it and is not a crossing.
        p.entities = []
        p.alignments = [a]
        XCTAssertTrue(ProfileCrossings.find(path: PolylinePath(g.polyline(chordTolerance: 0.05)), project: p).isEmpty)
        XCTAssertTrue(ProfileCrossings.find(path: PolylinePath(g.polyline(chordTolerance: 0.005)), project: p).isEmpty)
        // The same along a superline with a bend: its own corner is not where it crosses itself.
        p.alignments = []
        var site = Site(name: "Site 1")
        site.featureLines = [FeatureLine(name: "Edge", points: [Point3D(x: 0, y: 0, z: 1), Point3D(x: 50, y: 0, z: 2), Point3D(x: 80, y: 40, z: 3)])]
        p.sites = [site]
        XCTAssertTrue(ProfileCrossings.find(path: PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 50, y: 0), Point2D(x: 80, y: 40)]), project: p).isEmpty)
        // One that stops on the profile's line (a lateral into a main) still meets it.
        site.featureLines = [FeatureLine(name: "Lateral", points: [Point3D(x: 25, y: 30, z: 5), Point3D(x: 25, y: 0, z: 4)])]
        p.sites = [site]
        XCTAssertEqual(ProfileCrossings.find(path: PolylinePath([Point2D(x: 0, y: 0), Point2D(x: 50, y: 0)]), project: p).map(\.elevation), [4])
    }

    func testTheDrawingRemembersWhichKindsShow() throws {
        var p = Project(name: "T", linearUnit: .foot)
        XCTAssertEqual(p.profileCrossingKinds, Set(ProfileCrossing.Kind.allCases))
        let plain = try ProjectCodec.encode(p)
        p.profileCrossingKinds.remove(.linework); p.profileCrossingKinds.remove(.parcel)
        XCTAssertEqual(p.profileCrossingsOff, [.parcel, .linework])
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.profileCrossingKinds, [.pipe, .structure, .superline, .alignment])
        // Everything showing again leaves nothing behind in the file.
        p.profileCrossingKinds = Set(ProfileCrossing.Kind.allCases)
        XCTAssertNil(p.profileCrossingsOff)
        XCTAssertEqual(try ProjectCodec.encode(p), plain)
    }
}
