import XCTest
@testable import CivilCore

/// Assemblies, corridors, parcels, grading and pipe networks.
final class DesignTests: XCTestCase {
    /// A flat surface at elevation `z` covering a large square.
    private func flatSurface(z: Double, size: Double = 1000) -> TinSurface {
        let pts = [Point3D(x: -size, y: -size, z: z), Point3D(x: size, y: -size, z: z), Point3D(x: size, y: size, z: z), Point3D(x: -size, y: size, z: z)]
        let r = DelaunayTriangulator.triangulate(pts)
        return TinSurface(name: "Flat", vertices: r.vertices, triangles: r.triangles)
    }

    func testBasicRoadAssemblySection() {
        let a = Assembly.fromTemplate(.basicRoad, name: "Basic", metric: true)
        XCTAssertEqual(a.left.count, 4); XCTAssertEqual(a.right.count, 4)
        // Ground 1 m below the crown: fill daylight at 3:1 beyond the sidewalk.
        let sec = AssemblyEvaluator.evaluate(a, baselineElevation: 101, target: { _ in 100 })
        XCTAssertTrue(sec.warnings.isEmpty, sec.warnings.joined())
        let etw = sec.points(withCode: "ETW")
        XCTAssertEqual(etw.count, 2)
        XCTAssertEqual(etw[0].offset, -3.5, accuracy: 1e-9)
        XCTAssertEqual(etw[1].offset, 3.5, accuracy: 1e-9)
        XCTAssertEqual(etw[1].elevation, 101 - 3.5 * 0.02, accuracy: 1e-9)
        let back = sec.points(withCode: "Back_Curb")
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back[1].offset, 3.5 + 0.45 + 0.15, accuracy: 1e-9)
        let dl = sec.points(withCode: "Daylight")
        XCTAssertEqual(dl.count, 2)
        XCTAssertEqual(dl[1].elevation, 100, accuracy: 1e-6)
        // The daylight attach point sits at the end of the outer buffer; slope 3:1 to ground.
        let attach = sec.points(withCode: "Daylight_Attach")[1]
        let expected = attach.offset + (attach.elevation - 100) * 3
        XCTAssertEqual(dl[1].offset, expected, accuracy: 1e-3)
        XCTAssertFalse(sec.polyline(linkCode: "Top").isEmpty)
        XCTAssertFalse(sec.polyline(linkCode: "Datum").isEmpty)
        XCTAssertEqual(sec.polyline(linkCode: "Top").first!.offset, dl[0].offset, accuracy: 1e-9)
    }

    func testCorridorOnStraightAlignmentVolumes() {
        var p = Project(name: "T", linearUnit: .meter)
        p.surfaces.append(flatSurface(z: 100))
        var al = Alignment(name: "A", pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 200, y: 0))])
        let prof = Profile(name: "FG", kind: .layout, pvis: [ProfilePVI(station: 0, elevation: 101), ProfilePVI(station: 200, elevation: 101)])
        al.profiles = [prof]
        p.alignments.append(al)
        let asm = Assembly.fromTemplate(.laneOnly, name: "Lanes", metric: true)
        p.assemblies.append(asm)
        let region = CorridorRegion(assemblyID: asm.id, startStation: 0, endStation: 200, frequency: 10)
        let c = Corridor(name: "C", baselines: [CorridorBaseline(alignmentID: al.id, profileID: prof.id, regions: [region])], targetSurfaceID: p.surfaces[0].id)
        let m = CorridorBuilder.build(c, project: p, targetQuery: SurfaceQuery(surface: p.surfaces[0]))
        XCTAssertEqual(m.sections.count, 21)
        XCTAssertNotNil(m.topSurface); XCTAssertNotNil(m.datumSurface)
        XCTAssertTrue(m.featureLines.contains { $0.code == "ETW" && $0.side == .right && $0.points.count == 21 })
        // Section is constant: datum trapezoid vs flat ground. Fill area per
        // section: lanes 7 m wide at depth 0.3 below a crown 1 m above ground,
        // so datum sits 0.7 m above ground at the crown; plus daylight wedges.
        let s = m.sections[5]
        XCTAssertEqual(s.cutArea, 0, accuracy: 1e-6)
        XCTAssertGreaterThan(s.fillArea, 7 * 0.6)
        XCTAssertEqual(m.totalFill, s.fillArea * 200, accuracy: 1e-3)
        XCTAssertEqual(m.totalCut, 0, accuracy: 1e-6)
        // Top surface elevation on the crown.
        let q = SurfaceQuery(surface: m.topSurface!)
        XCTAssertEqual(q.elevation(at: Point2D(x: 100, y: 0)) ?? -1, 101, accuracy: 1e-6)
        XCTAssertEqual(q.elevation(at: Point2D(x: 100, y: 3.5)) ?? -1, 101 - 0.07, accuracy: 1e-6)
    }

    func testParcelAreaAndBearings() {
        let pc = Parcel(number: 1, vertices: [Point2D(x: 0, y: 0), Point2D(x: 100, y: 0), Point2D(x: 100, y: 50), Point2D(x: 0, y: 50)])
        XCTAssertEqual(pc.area, 5000, accuracy: 1e-9)
        XCTAssertEqual(pc.perimeter, 300, accuracy: 1e-9)
        XCTAssertEqual(pc.segments.count, 4)
        XCTAssertEqual(pc.segments[0].azimuth, 90, accuracy: 1e-9)
        XCTAssertEqual(pc.segments[0].bearing, "N 90°00'00\" E")
        XCTAssertEqual(pc.segments[1].bearing, "N 00°00'00\" E")
        XCTAssertEqual(pc.segments[2].bearing, "N 90°00'00\" W")
        XCTAssertEqual(pc.segments[3].bearing, "S 00°00'00\" W")
        XCTAssertTrue(pc.contains(Point2D(x: 50, y: 25)))
        XCTAssertFalse(pc.contains(Point2D(x: 150, y: 25)))
        XCTAssertEqual(pc.centroid!.x, 50, accuracy: 1e-9)
        let tris = PolygonGeometry.triangulate(pc.vertices)
        XCTAssertEqual(tris.count, 2)
    }

    func testGradingToFlatSurface() {
        let surf = flatSurface(z: 100)
        var site = Site(name: "Site 1")
        // A square pad 3 m above ground; grade outward (left of this clockwise loop is outside).
        let pad = FeatureLine(name: "Pad", points: [Point3D(x: 0, y: 0, z: 103), Point3D(x: 0, y: 20, z: 103), Point3D(x: 20, y: 20, z: 103), Point3D(x: 20, y: 0, z: 103)], closed: true)
        site.featureLines.append(pad)
        XCTAssertEqual(pad.outsideSide, .left)
        let g = Grading(name: "G", featureLineID: pad.id, side: pad.outsideSide!, criteria: GradingCriteria(target: .surface, cutSlope: 2, fillSlope: 3), targetSurfaceID: surf.id, projectionInterval: 5)
        let m = GradingBuilder.build(g, site: site, targetQuery: SurfaceQuery(surface: surf))
        XCTAssertTrue(m.warnings.isEmpty, m.warnings.joined())
        XCTAssertEqual(m.projections.count, 16)
        // Mid-edge projections daylight 9 m out at elevation 100.
        let midEdge = m.projections.first { abs($0.0.x - 10) < 1e-6 && abs($0.0.y) < 1e-6 }!
        XCTAssertEqual(midEdge.1.y, -9, accuracy: 1e-3)
        XCTAssertEqual(midEdge.1.z, 100, accuracy: 1e-6)
        let group = GradingGroup(name: "GG", gradings: [g])
        var p = Project(); p.surfaces.append(surf); p.sites.append(site)
        let gm = GradingBuilder.build(group: group, site: site, project: p, targetQueries: { _ in SurfaceQuery(surface: surf) })
        XCTAssertNotNil(gm.surface)
        XCTAssertNotNil(gm.volume)
        XCTAssertEqual(gm.volume!.cut, 0, accuracy: 1e-6)
        // Pad volume 20*20*3 = 1200 plus slope wedges; grid sampling is approximate.
        XCTAssertGreaterThan(gm.volume!.fill, 1200)
        XCTAssertEqual(SurfaceQuery(surface: gm.surface!).elevation(at: Point2D(x: 10, y: 10)) ?? 0, 103, accuracy: 1e-6)
    }

    func testPipeNetworkLayout() {
        var n = PipeNetwork(name: "Storm", defaults: PipeNetworkDefaults(pipeDiameter: 0.45, minimumCover: 1, minimumSlope: 0.5, sumpDepth: 0.3))
        n.appendStructure(at: Point2D(x: 0, y: 0), rim: 100)
        n.appendStructure(at: Point2D(x: 100, y: 0), rim: 100)
        n.appendStructure(at: Point2D(x: 200, y: 0), rim: 99)
        XCTAssertEqual(n.structures.count, 3)
        XCTAssertEqual(n.pipes.count, 2)
        let p1 = n.pipes[0]
        XCTAssertEqual(p1.startInvert, 100 - 1 - 0.45, accuracy: 1e-9)
        XCTAssertEqual(PipeGeometry.slopePercent(p1, in: n)!, 0.5, accuracy: 1e-9)
        let p2 = n.pipes[1]
        XCTAssertEqual(p2.startInvert, p1.endInvert, accuracy: 1e-9)
        // Third rim is lower, so cover controls: invert ≤ 99 - 1 - 0.45.
        XCTAssertLessThanOrEqual(p2.endInvert, 99 - 1.45 + 1e-9)
        XCTAssertEqual(n.structures[2].sumpElevation, p2.endInvert - 0.3, accuracy: 1e-9)
        XCTAssertNotNil(PipeGeometry.manningCapacity(p1, in: n, metric: true))
        n.removeStructure(n.structures[1].id)
        XCTAssertEqual(n.pipes.count, 0)
    }

    func testLandXMLParcelsAndPipesRoundTrip() throws {
        var p = Project(name: "RT", linearUnit: .meter)
        var site = Site(name: "Site 1")
        site.parcels.append(Parcel(number: 7, name: "Lot 7", style: "Single-Family", vertices: [Point2D(x: 10, y: 10), Point2D(x: 60, y: 10), Point2D(x: 60, y: 40), Point2D(x: 10, y: 40)]))
        p.sites.append(site)
        var n = PipeNetwork(name: "Storm")
        n.appendStructure(at: Point2D(x: 0, y: 0), rim: 100)
        n.appendStructure(at: Point2D(x: 50, y: 0), rim: 99.5)
        p.pipeNetworks.append(n)
        let data = LandXMLWriter.write(project: p)
        let r = try LandXMLReader.read(data: data)
        XCTAssertEqual(r.parcels.count, 1)
        XCTAssertEqual(r.parcels[0].number, 7)
        XCTAssertEqual(r.parcels[0].vertices.count, 4)
        XCTAssertEqual(r.parcels[0].area, 1500, accuracy: 1e-6)
        XCTAssertEqual(r.parcels[0].style, "Single-Family")
        XCTAssertEqual(r.pipeNetworks.count, 1)
        let rn = r.pipeNetworks[0]
        XCTAssertEqual(rn.structures.count, 2)
        XCTAssertEqual(rn.pipes.count, 1)
        XCTAssertEqual(rn.pipes[0].startInvert, n.pipes[0].startInvert, accuracy: 1e-6)
        XCTAssertEqual(rn.pipes[0].endInvert, n.pipes[0].endInvert, accuracy: 1e-6)
        XCTAssertEqual(rn.pipes[0].innerDiameter, n.pipes[0].innerDiameter, accuracy: 1e-6)
        XCTAssertEqual(rn.structures[1].rimElevation, 99.5, accuracy: 1e-6)
        // Alignments must be untouched by parcel CoordGeom.
        XCTAssertEqual(r.alignments.count, 0)
    }

    func testFormatVersion1DocumentsStillDecode() throws {
        let json = """
        {"formatVersion":1,"name":"Old","linearUnit":"meter","points":[],"pointGroups":[],"surfaces":[],"alignments":[]}
        """
        let p = try ProjectCodec.decode(Data(json.utf8))
        XCTAssertEqual(p.name, "Old")
        XCTAssertTrue(p.sites.isEmpty && p.corridors.isEmpty && p.assemblies.isEmpty && p.pipeNetworks.isEmpty)
        XCTAssertEqual(p.formatVersion, Project.formatVersion)
        let again = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(again, p)
    }
}
