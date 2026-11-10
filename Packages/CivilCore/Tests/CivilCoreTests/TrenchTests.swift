import XCTest
@testable import CivilCore

final class TrenchTests: XCTestCase {
    /// Flat ground at z = 100 over a 400 × 400 square.
    func flatGround(_ z: Double = 100) -> SurfaceQuery {
        let s = TinSurface(name: "EG", vertices: [Point3D(x: -100, y: -100, z: z), Point3D(x: 300, y: -100, z: z), Point3D(x: 300, y: 300, z: z), Point3D(x: -100, y: 300, z: z)], triangles: [TinTriangle(0, 1, 2), TinTriangle(0, 2, 3)])
        return SurfaceQuery(surface: s)
    }

    /// A 1 m inside, 0.1 m wall pipe (OD 1.2) running 100 m east at invert 95.
    func project(slopes: Double = 0, withManhole: Bool = false) -> (Project, PipeNetwork, TrenchTemplate, PipeType) {
        var p = Project(name: "T", linearUnit: .meter)
        let type = PipeType(name: "1000 RCP", service: "Storm", material: "RCP", innerDiameter: 1, wallThickness: 0.1)
        p.pipeCatalog.types = [type]
        var n = PipeNetwork(name: "Storm")
        n.runs = [PipeRun(name: "Pipe - (1)", pipeTypeID: type.id, points: [Point3D(x: 0, y: 0, z: 95), Point3D(x: 100, y: 0, z: 95)])]
        if withManhole {
            n.structures = [NetworkStructure(name: "MH - (1)", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 50, y: 0), rimElevation: 100)]
            n.runs[0].points.insert(Point3D(x: 50, y: 0, z: 95), at: 1)
        }
        p.pipeNetworks = [n]
        var t = TrenchTemplate.stock(metric: true)
        t.clearance = 0.4; t.beddingDepth = 0.2; t.pipeZoneCover = 0.3; t.stationInterval = 25
        t.bedding.sideSlope = slopes; t.pipeZone.sideSlope = slopes; t.backfill.sideSlope = slopes
        t.bedding.unitCost = 10
        return (p, n, t, type)
    }

    func testVerticalWallVolumesOnFlatGround() {
        let (p, n, t, _) = project()
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        XCTAssertEqual(m.runs.count, 1)
        let r = m.runs[0]
        // Stations: vertices 0 and 100 plus 25, 50, 75.
        XCTAssertEqual(r.sections.map(\.station), [0, 25, 50, 75, 100])
        let w = 1.2 + 2 * 0.4   // trench width
        let sec = r.sections[0]
        XCTAssertEqual(sec.bottomZ, 95 - 0.1 - 0.2, accuracy: 1e-9)
        XCTAssertEqual(sec.beddingTopZ, 94.9, accuracy: 1e-9)
        XCTAssertEqual(sec.pipeZoneTopZ, 94.9 + 1.2 + 0.3, accuracy: 1e-9)
        XCTAssertEqual(sec.gradeZ, 100, accuracy: 1e-9)
        XCTAssertEqual(sec.bottomHalfWidth, w / 2, accuracy: 1e-9)
        XCTAssertEqual(sec.beddingArea, w * 0.2, accuracy: 1e-9)
        XCTAssertEqual(sec.pipeZoneArea, w * 1.5 - .pi * 1.2 * 1.2 / 4, accuracy: 1e-9)
        XCTAssertEqual(sec.backfillArea, w * (100 - 96.4), accuracy: 1e-6)
        XCTAssertEqual(r.volumes.bedding, w * 0.2 * 100, accuracy: 1e-6)
        XCTAssertEqual(r.volumes.pipeZone, (w * 1.5 - .pi * 1.2 * 1.2 / 4) * 100, accuracy: 1e-6)
        XCTAssertEqual(r.volumes.backfill, w * 3.6 * 100, accuracy: 1e-4)
        XCTAssertEqual(r.volumes.excavation, w * (100 - 94.7) * 100, accuracy: 1e-4)
        XCTAssertEqual(m.materials.count, 3)
        XCTAssertEqual(m.materials[0].cost(QuantityUnits(.meter))!, 10 * w * 0.2 * 100, accuracy: 1e-6)
        XCTAssertTrue(m.csv(unit: .meter).contains("Crushed stone"))
        XCTAssertTrue(m.warnings.isEmpty, m.warnings.joined())
    }

    func testSlopedWallsGiveTrapezoids() {
        let (p, n, t, _) = project(slopes: 1)
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        let sec = m.runs[0].sections[0]
        let w0 = 2.0, w1 = w0 + 2 * 0.2, w2 = w1 + 2 * 1.5
        XCTAssertEqual(sec.beddingTopHalfWidth, w1 / 2, accuracy: 1e-9)
        XCTAssertEqual(sec.pipeZoneTopHalfWidth, w2 / 2, accuracy: 1e-9)
        XCTAssertEqual(sec.beddingArea, (w0 + w1) / 2 * 0.2, accuracy: 1e-9)
        XCTAssertEqual(sec.pipeZoneArea, (w1 + w2) / 2 * 1.5 - .pi * 1.2 * 1.2 / 4, accuracy: 1e-9)
        // Backfill: 3.6 high, widening 1:1 → trapezoid with top width w2 + 7.2.
        XCTAssertEqual(sec.gradeHalfWidth, (w2 + 7.2) / 2, accuracy: 1e-9)
        XCTAssertEqual(sec.backfillArea, (w2 + w2 + 7.2) / 2 * 3.6, accuracy: 1e-3)
    }

    func testStructureBoxRemovesStationsAndAddsVolumes() {
        let (p, n, t, _) = project(withManhole: true)
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        XCTAssertEqual(m.structures.count, 1)
        let s = m.structures[0]
        let fp = p.structureCatalog.footprint(of: p.structureCatalog.type(id: StructureCatalog.Stock.manhole)!)
        XCTAssertEqual(s.halfLength, fp.length / 2 + t.structureClearance, accuracy: 1e-9)
        XCTAssertEqual(s.gradeZ, 100, accuracy: 1e-9)
        let sump = n.sumpElevation(of: n.structures[0], catalog: p.structureCatalog)
        XCTAssertEqual(s.sumpZ, sump, accuracy: 1e-9)
        XCTAssertEqual(s.bottomZ, sump - 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.volumes.bedding, s.boxArea * 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.volumes.excavation, s.volumes.bedding + s.volumes.backfill, accuracy: 1e-9)
        XCTAssertGreaterThan(s.volumes.backfill, 0)
        // Run stations skip the box around station 50 and include its edges.
        let st = m.runs[0].sections.map(\.station)
        XCTAssertFalse(st.contains(50))
        let half = max(s.halfLength, s.halfWidth)
        XCTAssertTrue(st.contains { abs($0 - (50 - half)) < 1e-6 })
        XCTAssertTrue(st.contains { abs($0 - (50 + half)) < 1e-6 })
        // Volume is the full-run volume minus the gap.
        let w = 2.0
        XCTAssertEqual(m.runs[0].volumes.bedding, w * 0.2 * (100 - 2 * half), accuracy: 1e-6)
        XCTAssertEqual(m.totals.bedding, m.runs[0].volumes.bedding + s.volumes.bedding, accuracy: 1e-9)
    }

    func testSurfacesFollowTheLayers() {
        let (p, n, t, _) = project()
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        guard let b = m.bottom, let bt = m.beddingTop, let pz = m.pipeZoneTop else { return XCTFail("no surfaces") }
        XCTAssertEqual(b.name, "Storm Trench Bottom")
        XCTAssertEqual(b.id, TrenchBuilder.surfaceID(network: n.id, tag: "bottom"))
        // 5 stations × 3 points, two strips per interval → 4 triangles per interval.
        XCTAssertEqual(b.vertices.count, 15)
        XCTAssertEqual(b.triangles.count, 16)
        let qb = SurfaceQuery(surface: b), qbt = SurfaceQuery(surface: bt), qpz = SurfaceQuery(surface: pz)
        XCTAssertEqual(qb.elevation(at: Point2D(x: 40, y: 0))!, 94.7, accuracy: 1e-9)
        XCTAssertEqual(qb.elevation(at: Point2D(x: 40, y: 0.9))!, 94.7, accuracy: 1e-9)
        XCTAssertNil(qb.elevation(at: Point2D(x: 40, y: 1.5)))
        XCTAssertEqual(qbt.elevation(at: Point2D(x: 10, y: -0.5))!, 94.9, accuracy: 1e-9)
        XCTAssertEqual(qpz.elevation(at: Point2D(x: 99, y: 0))!, 96.4, accuracy: 1e-9)
        // Triangles are counter-clockwise.
        for tri in b.triangles {
            let a = b.vertices[tri.a].plan, c = b.vertices[tri.b].plan, d = b.vertices[tri.c].plan
            XCTAssertGreaterThan((c.x - a.x) * (d.y - a.y) - (c.y - a.y) * (d.x - a.x), 0)
        }
    }

    func testManholeBoxAppearsInBottomSurface() {
        let (p, n, t, _) = project(withManhole: true)
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        let s = m.structures[0]
        let qb = SurfaceQuery(surface: m.bottom!)
        XCTAssertEqual(qb.elevation(at: Point2D(x: 50, y: 0))!, s.bottomZ, accuracy: 1e-9)
        let qbt = SurfaceQuery(surface: m.beddingTop!)
        XCTAssertEqual(qbt.elevation(at: Point2D(x: 50, y: 0))!, s.sumpZ, accuracy: 1e-9)
        XCTAssertNil(SurfaceQuery(surface: m.pipeZoneTop!).elevation(at: Point2D(x: 50, y: 0)))
    }

    func testNoGroundUsesPipeZoneTopAsGrade() {
        let (p, n, t, _) = project()
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: nil)
        XCTAssertEqual(m.runs[0].volumes.backfill, 0, accuracy: 1e-9)
        XCTAssertFalse(m.warnings.isEmpty)
    }

    func testBendMitresTheSurfaceEdge() {
        var (p, n, t, _) = project()
        n.runs[0].points = [Point3D(x: 0, y: 0, z: 95), Point3D(x: 50, y: 0, z: 95), Point3D(x: 50, y: 50, z: 95)]
        p.pipeNetworks = [n]
        t.stationInterval = 0
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        let secs = m.runs[0].sections
        XCTAssertEqual(secs.count, 3)
        XCTAssertEqual(secs[1].mitre, 2.0.squareRoot(), accuracy: 1e-9)
        // The outer edge at the bend sits on both straight edges' lines (x = 51 and y = -1).
        let outer = secs[1].point(offset: 1, z: 0)
        XCTAssertEqual(outer.x, 51, accuracy: 1e-9)
        XCTAssertEqual(outer.y, -1, accuracy: 1e-9)
    }

    func testTemplateRoundTripsOnTheNetwork() throws {
        var (p, n, t, _) = project()
        t.name = "Deep trench"; t.bedding.grade = "#8"
        n.trenchTemplate = t
        p.pipeNetworks = [n]
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.pipeNetworks[0].trenchTemplate, t)
        XCTAssertEqual(TrenchTemplate.stock(metric: false).beddingDepth, 0.5)
        XCTAssertEqual(TrenchTemplate.stock(metric: true).stationInterval, 5)
        XCTAssertEqual(TrenchTemplate.stock(metric: true).bedding.label, "Crushed stone #57")
    }
}

extension TrenchTests {
    /// Foot drawings report cubic yards and short tons from the layers' unit weights; metric ones m³ and tonnes.
    func testReportingUnitsAndTonnage() {
        let (p, n, t, _) = project()
        let m = TrenchBuilder.build(network: n, template: t, project: p, ground: flatGround())
        let metric = QuantityUnits(.meter), feet = QuantityUnits(.foot)
        XCTAssertEqual(metric.volumeLabel, "m³"); XCTAssertEqual(feet.volumeLabel, "yd³")
        XCTAssertEqual(feet.volume(27), 1, accuracy: 1e-12)
        XCTAssertEqual(metric.volume(27), 27, accuracy: 1e-12)
        // Stock metric bedding weighs 1.66 t/m³.
        let bedding = m.materials[0]
        XCTAssertEqual(bedding.layer.unitWeight!, 1.66, accuracy: 1e-9)
        XCTAssertEqual(bedding.tons(metric)!, bedding.volume * 1.66, accuracy: 1e-6)
        XCTAssertEqual(bedding.tons(feet)!, bedding.volume / 27 * 1.66, accuracy: 1e-6)
        XCTAssertEqual(m.totalTons(metric)!, m.materials.reduce(0) { $0 + $1.tons(metric)! }, accuracy: 1e-6)
        var noWeight = t; noWeight.bedding.unitWeight = nil; noWeight.pipeZone.unitWeight = nil; noWeight.backfill.unitWeight = nil
        let m2 = TrenchBuilder.build(network: n, template: noWeight, project: p, ground: flatGround())
        XCTAssertNil(m2.materials[0].tons(metric)); XCTAssertNil(m2.totalTons(metric))
        let csv = m.csv(unit: .foot)
        XCTAssertTrue(csv.contains("Volume (yd³)")); XCTAssertTrue(csv.contains("Weight (tons)")); XCTAssertTrue(csv.contains("t/yd³"))
        XCTAssertTrue(m.csv(unit: .meter).contains("Volume (m³)"))
        // The stock weight library has the three template materials first, in each unit system.
        XCTAssertEqual(MaterialWeight.stock(metric: false).prefix(3).map(\.weight), [1.40, 1.35, 1.50])
        XCTAssertEqual(TrenchTemplate.stock(metric: false).backfill.unitWeight!, 1.50, accuracy: 1e-9)
        XCTAssertEqual(MaterialWeight.stock(metric: true)[0].id, MaterialWeight.stock(metric: false)[0].id)
    }

    func testLayerUnitWeightRoundTrips() throws {
        var t = TrenchTemplate.stock(metric: false)
        t.backfill.unitWeight = 1.62
        let data = try JSONEncoder().encode(t)
        let back = try JSONDecoder().decode(TrenchTemplate.self, from: data)
        XCTAssertEqual(back.backfill.unitWeight!, 1.62, accuracy: 1e-12)
        // Older templates without the key decode with no weight.
        let stripped = try JSONDecoder().decode(TrenchLayer.self, from: Data("{\"name\":\"Bedding\",\"material\":\"Stone\"}".utf8))
        XCTAssertNil(stripped.unitWeight)
    }
}
