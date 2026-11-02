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

    func testPipeRunsStructuresAndTakeoff() throws {
        var p = Project(name: "Pipes", linearUnit: .meter)
        let storm = p.pipeCatalog.types.first { $0.service == "Storm" && $0.nominalSize == "450 mm" }!
        var n = PipeNetwork(name: "Storm", defaultCover: 1)
        var run = PipeRun(name: "Pipe - (1)", pipeTypeID: storm.id, points: [Point3D(x: 0, y: 0, z: 98), Point3D(x: 100, y: 0, z: 97.5), Point3D(x: 100, y: 80, z: 97)])
        XCTAssertEqual(run.length, 180, accuracy: 1e-9)
        XCTAssertEqual(run.slopes()[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(run.slopes()[1], 0.625, accuracy: 1e-9)
        // Insert a node 40 along the first leg: interpolated invert.
        let i = run.insertVertex(near: Point2D(x: 40, y: 0.0004))!
        XCTAssertEqual(i, 1)
        XCTAssertEqual(run.points[1].z, 97.8, accuracy: 1e-9)
        XCTAssertEqual(run.points.count, 4)
        n.runs.append(run)
        n.structures.append(NetworkStructure(name: "CB 1", structureTypeID: StructureCatalog.Stock.catchBasin, location: Point2D(x: 0, y: 0), rimElevation: 100))
        n.structures.append(NetworkStructure(name: "MH 1", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 100, y: 0), rimElevation: 100.2, rotation: 90))
        let c = n.connections(at: n.structures[1].id)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].role, .through)
        XCTAssertEqual(c[0].invert, 97.5, accuracy: 1e-9)
        XCTAssertEqual(c[0].bearing, 90, accuracy: 1e-9)        // leaves northwards
        XCTAssertEqual(c[0].entranceAngle, 0, accuracy: 1e-9)   // structure turned 90° too
        XCTAssertEqual(n.connections(at: n.structures[0].id)[0].role, .outlet)
        // Sump = lowest invert − type sump depth (0.3 m for the stock metric manhole).
        XCTAssertEqual(n.sumpElevation(of: n.structures[1], catalog: p.structureCatalog), 97.2, accuracy: 1e-9)
        // Moving the structure drags the run vertex with it.
        n.moveStructure(n.structures[1].id, to: Point2D(x: 110, y: 0))
        XCTAssertEqual(n.runs[0].points[2].x, 110, accuracy: 1e-9)
        XCTAssertEqual(n.connections(at: n.structures[1].id).count, 1)
        // The manhole stacks frame, cone, riser (stretching) and base from the rim.
        let stack = p.structureCatalog.stack(p.structureCatalog.type(id: StructureCatalog.Stock.manhole)!, rim: 100.2, sump: 97.2)
        XCTAssertEqual(stack.count, 4)
        XCTAssertEqual(stack[0].top, 100.2, accuracy: 1e-9)
        XCTAssertEqual(stack.last!.bottom, 97.2, accuracy: 1e-9)
        XCTAssertTrue(stack[2].part.stretches)
        p.pipeNetworks.append(n)
        let report = TakeoffReport.build(project: p)
        XCTAssertEqual(report.pipes.count, 1)
        XCTAssertEqual(report.pipes[0].length, 110 + (100.0 + 6400.0).squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(report.structures.count, 2)
        XCTAssertEqual(report.structures.first { $0.type.id == StructureCatalog.Stock.manhole }!.parts.count, 4)
        XCTAssertTrue(report.csv(unit: .meter).contains("450 mm Storm RCP"))
        // Save and reload keeps the catalogs and the run.
        let data = try ProjectCodec.encode(p)
        let back = try ProjectCodec.decode(data)
        XCTAssertEqual(back.pipeNetworks[0].runs[0].points.count, 4)
        XCTAssertEqual(back.pipeCatalog.types.count, p.pipeCatalog.types.count)
    }

    func testStructurePortsMatchPipes() {
        let p = Project(name: "Ports", linearUnit: .meter)
        let storm = p.pipeCatalog.types.first { $0.service == "Storm" }!
        var n = PipeNetwork(name: "Storm")
        // Manhole facing east: stock ports are Out at 0°, In 1 at 180°, In 2 at 90°.
        let mh = NetworkStructure(name: "MH", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 100, y: 100), rimElevation: 110)
        n.structures.append(mh)
        n.runs.append(PipeRun(name: "West in", pipeTypeID: storm.id, points: [Point3D(x: 0, y: 100, z: 104.5), Point3D(x: 100, y: 100, z: 104)]))
        n.runs.append(PipeRun(name: "North in", pipeTypeID: storm.id, points: [Point3D(x: 100, y: 200, z: 104.6), Point3D(x: 100, y: 100, z: 104.1)]))
        n.runs.append(PipeRun(name: "Out", pipeTypeID: storm.id, points: [Point3D(x: 100, y: 100, z: 103.9), Point3D(x: 200, y: 100, z: 103)]))
        let a = n.portAssignments(at: mh.id, catalog: p.structureCatalog)
        XCTAssertEqual(a.ports.count, 3)
        XCTAssertTrue(a.unassigned.isEmpty)
        let byName = Dictionary(uniqueKeysWithValues: a.ports.map { ($0.port.name, $0) })
        XCTAssertEqual(n.run(id: byName["Out"]!.connection!.runID)!.name, "Out")
        XCTAssertEqual(n.run(id: byName["In 1"]!.connection!.runID)!.name, "West in")
        XCTAssertEqual(n.run(id: byName["In 2"]!.connection!.runID)!.name, "North in")
        XCTAssertEqual(byName["Out"]!.invert, 103.9, accuracy: 1e-9)
        // Editing the port invert moves the pipe vertex and sticks on the structure.
        n.setPortInvert(structure: mh.id, port: byName["Out"]!.port, to: 103.5, catalog: p.structureCatalog)
        XCTAssertEqual(n.runs[2].points[0].z, 103.5, accuracy: 1e-9)
        XCTAssertEqual(n.structures[0].portInverts.count, 1)
        // An unconnected port reports the type's default depth below the rim.
        var lone = NetworkStructure(name: "CB", structureTypeID: StructureCatalog.Stock.catchBasin, location: Point2D(x: 500, y: 500), rimElevation: 100)
        n.structures.append(lone)
        let b = n.portAssignments(at: lone.id, catalog: p.structureCatalog)
        XCTAssertNil(b.ports[0].connection)
        XCTAssertEqual(b.ports[0].invert, 100 - 1.2, accuracy: 1e-9)
        lone.portInverts[b.ports[0].port.id] = 97
        XCTAssertEqual(lone.invert(of: b.ports[0].port), 97, accuracy: 1e-9)
    }

    func testFormat3PipeNetworkMigrates() throws {
        let json = """
        {"formatVersion":3,"name":"Old","linearUnit":"meter","pipeNetworks":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Storm - (1)","description":"",
        "structures":[{"id":"11111111-1111-4111-8111-111111111111","name":"S1","kind":"Concentric Cylindrical Structure","location":{"x":0,"y":0},"rimElevation":100,"sumpElevation":97.5,"diameter":1.2},
                      {"id":"22222222-2222-4222-8222-222222222222","name":"S2","kind":"Rectangular Structure","location":{"x":50,"y":0},"rimElevation":99.5,"sumpElevation":97.2,"diameter":0.9}],
        "pipes":[{"id":"33333333-3333-4333-8333-333333333333","name":"P1","startStructureID":"11111111-1111-4111-8111-111111111111","endStructureID":"22222222-2222-4222-8222-222222222222","innerDiameter":0.45,"wallThickness":0.05,"startInvert":97.8,"endInvert":97.5,"material":"Concrete"}],
        "defaults":{"pipeDiameter":0.45,"wallThickness":0.05,"structureDiameter":1.2,"structureKind":"Concentric Cylindrical Structure","minimumCover":1.2,"minimumSlope":0.5,"sumpDepth":0.3,"material":"Concrete"}}]}
        """
        let p = try ProjectCodec.decode(Data(json.utf8))
        let n = p.pipeNetworks[0]
        XCTAssertEqual(n.runs.count, 1)
        XCTAssertEqual(n.runs[0].points.map(\.z), [97.8, 97.5])
        XCTAssertEqual(n.structures.map(\.structureTypeID), [StructureCatalog.Stock.manhole, StructureCatalog.Stock.catchBasin])
        XCTAssertEqual(n.defaultCover, 1.2, accuracy: 1e-9)
        // The migrated pipe size became a catalog type the run references.
        let t = p.pipeCatalog.type(id: n.runs[0].pipeTypeID)
        XCTAssertEqual(t?.innerDiameter ?? 0, 0.45, accuracy: 1e-9)
        XCTAssertTrue(n.pendingPipeTypes.isEmpty)
        XCTAssertEqual(n.connections(at: n.structures[0].id).first?.role, .outlet)
    }

    func testLandXMLParcelsAndPipesRoundTrip() throws {
        var p = Project(name: "RT", linearUnit: .meter)
        var site = Site(name: "Site 1")
        site.parcels.append(Parcel(number: 7, name: "Lot 7", style: "Single-Family", vertices: [Point2D(x: 10, y: 10), Point2D(x: 60, y: 10), Point2D(x: 60, y: 40), Point2D(x: 10, y: 40)]))
        p.sites.append(site)
        var n = PipeNetwork(name: "Storm")
        let storm = p.pipeCatalog.types.first { $0.service == "Storm" }!
        n.runs.append(PipeRun(name: "Pipe - (1)", pipeTypeID: storm.id, points: [Point3D(x: 0, y: 0, z: 98), Point3D(x: 25, y: 0, z: 97.8), Point3D(x: 50, y: 0, z: 97.5)]))
        n.structures.append(NetworkStructure(name: "S1", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 0, y: 0), rimElevation: 100))
        n.structures.append(NetworkStructure(name: "S2", structureTypeID: StructureCatalog.Stock.catchBasin, location: Point2D(x: 50, y: 0), rimElevation: 99.5))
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
        // The bend at 25 became a null node, so the run comes back as two pipes
        // between three structs; the real structures keep their rims.
        XCTAssertEqual(rn.structures.count, 3)
        XCTAssertEqual(rn.runs.count, 2)
        XCTAssertEqual(rn.runs[0].points.first!.z, 98, accuracy: 1e-6)
        XCTAssertEqual(rn.runs[1].points.last!.z, 97.5, accuracy: 1e-6)
        XCTAssertEqual(rn.pendingPipeTypes.first?.innerDiameter ?? 0, storm.innerDiameter, accuracy: 1e-6)
        XCTAssertEqual(rn.structures.first { $0.name == "S2" }!.rimElevation, 99.5, accuracy: 1e-6)
        XCTAssertEqual(rn.structures.first { $0.name == "S2" }!.structureTypeID, StructureCatalog.Stock.catchBasin)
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
