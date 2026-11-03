import XCTest
@testable import CivilCore

final class XrefTests: XCTestCase {
    private var dir: URL!
    private let loader: XrefResolver.Loader = { try ProjectCodec.decode(Data(contentsOf: $0)) }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("xref-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// A site drawing in feet: a line, a point, a surface, a parcel, a pipe run.
    private func siteProject() -> Project {
        var p = Project(name: "Site", linearUnit: .foot)
        p.ensureLayer("ROAD", color: 1)
        p.entities.append(DrawingEntity(layer: "ROAD", geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 100, y: 0))))
        p.points = [CogoPoint(number: 1, location: Point3D(x: 50, y: 50, z: 1000), rawDescription: "EP")]
        p.surfaces.append(TinSurface(name: "EG", description: "", vertices: [Point3D(x: 0, y: 0, z: 1000), Point3D(x: 100, y: 0, z: 1010), Point3D(x: 0, y: 100, z: 1020)], triangles: [TinTriangle(0, 1, 2)]))
        p.sites.append(Site(name: "Lots", parcels: [Parcel(number: 1, name: "Lot 1", vertices: [Point2D(x: 0, y: 0), Point2D(x: 10, y: 0), Point2D(x: 10, y: 10)])]))
        var n = PipeNetwork(name: "Storm")
        n.runs.append(PipeRun(name: "P1", pipeTypeID: p.pipeCatalog.types[0].id, points: [Point3D(x: 0, y: 20, z: 990), Point3D(x: 100, y: 20, z: 980)]))
        p.pipeNetworks.append(n)
        return p
    }

    private func write(_ p: Project, _ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try ProjectCodec.encode(p).write(to: url)
        return url
    }

    func testResolveConvertsUnitsAndPlaces() throws {
        let child = try write(siteProject(), "site.civil")
        let hostURL = dir.appendingPathComponent("host.civil")
        // Metre host, reference placed at (1000, 2000) rotated 90°, scaled 2.
        let x = ExternalReference(name: "site", path: "site.civil", isRelative: true, placement: BlockPlacement(position: Point2D(x: 1000, y: 2000), scale: Vector2D(dx: 2, dy: 2), rotation: .pi / 2))
        let r = XrefResolver.resolve(x, hostURL: hostURL, hostUnit: .meter, loader: loader)
        XCTAssertEqual(r.status, .loaded)
        XCTAssertEqual(r.url?.lastPathComponent, child.lastPathComponent)
        XCTAssertEqual(r.sourceUnit, .foot)
        // Source: feet → metres only. The 100 ft line is 30.48 m.
        guard case .line(_, let se) = r.source.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(se.x, 30.48, accuracy: 1e-9)
        XCTAssertEqual(r.source.points[0].location.z, 304.8, accuracy: 1e-9)
        // Host space: scaled 2 and rotated 90° about the origin, then moved.
        guard case .line(let a, let b) = r.project.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(a.x, 1000, accuracy: 1e-9); XCTAssertEqual(a.y, 2000, accuracy: 1e-9)
        XCTAssertEqual(b.x, 1000, accuracy: 1e-6); XCTAssertEqual(b.y, 2000 + 60.96, accuracy: 1e-6)
        XCTAssertEqual(r.project.surfaces[0].vertices[1].z, 1010 * 0.3048, accuracy: 1e-9)
        XCTAssertEqual(r.project.pipeNetworks[0].runs[0].points[1].z, 980 * 0.3048, accuracy: 1e-9)
        XCTAssertEqual(r.project.sites[0].parcels[0].vertices[1].y, 2000 + 2 * 10 * 0.3048, accuracy: 1e-9)
        XCTAssertEqual(r.project.linearUnit, .meter)
        let b2 = try XCTUnwrap(r.bounds)
        XCTAssertEqual(b2.minX, 1000 - 2 * 100 * 0.3048, accuracy: 1e-6)
    }

    func testRelativePathSurvivesMovingBothFiles() throws {
        _ = try write(siteProject(), "site.civil")
        let hostURL = dir.appendingPathComponent("host.civil")
        let rel = ExternalReference.relativePath(of: dir.appendingPathComponent("site.civil"), to: hostURL)
        XCTAssertEqual(rel, "site.civil")
        let sub = dir.appendingPathComponent("refs", isDirectory: true)
        XCTAssertEqual(ExternalReference.relativePath(of: sub.appendingPathComponent("a.civil"), to: hostURL), "refs/a.civil")
        XCTAssertNil(ExternalReference.relativePath(of: URL(fileURLWithPath: "/Volumes/Other/a.civil"), to: hostURL))
        // Move the pair to another folder: the relative reference still resolves, an absolute one does not.
        let moved = dir.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: dir.appendingPathComponent("site.civil"), to: moved.appendingPathComponent("site.civil"))
        let relative = ExternalReference(name: "site", path: "site.civil", isRelative: true)
        XCTAssertEqual(XrefResolver.resolve(relative, hostURL: moved.appendingPathComponent("host.civil"), hostUnit: .meter, loader: loader).status, .loaded)
        let absolute = ExternalReference(name: "site", path: dir.appendingPathComponent("site.civil").path)
        guard case .notFound = XrefResolver.resolve(absolute, hostURL: moved.appendingPathComponent("host.civil"), hostUnit: .meter, loader: loader).status else { return XCTFail("absolute path should be stale") }
    }

    func testNestedAttachOverlayAndCycles() throws {
        // leaf ← mid (attach leaf, overlay leaf2) ← host (attach mid)
        var leaf = Project(name: "Leaf"); leaf.entities.append(DrawingEntity(geometry: .circle(center: Point2D(x: 5, y: 5), radius: 1)))
        _ = try write(leaf, "leaf.civil")
        var leaf2 = Project(name: "Leaf2"); leaf2.entities.append(DrawingEntity(geometry: .point(Point2D(x: 9, y: 9))))
        _ = try write(leaf2, "leaf2.civil")
        var mid = Project(name: "Mid")
        mid.xrefs = [ExternalReference(name: "leaf", path: "leaf.civil", isRelative: true, kind: .attach, placement: BlockPlacement(position: Point2D(x: 100, y: 0))),
                     ExternalReference(name: "leaf2", path: "leaf2.civil", isRelative: true, kind: .overlay)]
        _ = try write(mid, "mid.civil")
        let hostURL = dir.appendingPathComponent("host.civil")
        let r = XrefResolver.resolve(ExternalReference(name: "mid", path: "mid.civil", isRelative: true, placement: BlockPlacement(position: Point2D(x: 0, y: 1000))), hostURL: hostURL, hostUnit: .meter, loader: loader)
        XCTAssertEqual(r.status, .loaded)
        XCTAssertEqual(r.nested.count, 1, "overlays of the referenced drawing are not carried")
        XCTAssertEqual(r.nested[0].xref.name, "leaf")
        guard case .circle(let c, _) = r.nested[0].project.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(c.x, 105, accuracy: 1e-9); XCTAssertEqual(c.y, 1005, accuracy: 1e-9)
        XCTAssertEqual(r.allProjects.count, 2)
        // A drawing referencing its host is a cycle.
        var loopy = Project(name: "Loop"); loopy.xrefs = [ExternalReference(name: "host", path: "host.civil", isRelative: true)]
        _ = try write(loopy, "loop.civil")
        var host = Project(name: "Host"); host.xrefs = [ExternalReference(name: "loop", path: "loop.civil", isRelative: true)]
        _ = try write(host, "host.civil")
        let lr = XrefResolver.resolve(host.xrefs[0], hostURL: hostURL, hostUnit: .meter, loader: loader)
        XCTAssertEqual(lr.status, .loaded)
        XCTAssertEqual(lr.nested.first?.status, .cycle)
        // Self reference.
        XCTAssertEqual(XrefResolver.resolve(ExternalReference(name: "self", path: "host.civil", isRelative: true), hostURL: hostURL, hostUnit: .meter, loader: loader).status, .cycle)
        // Missing and unloaded.
        guard case .notFound = XrefResolver.resolve(ExternalReference(name: "x", path: "nope.civil", isRelative: true), hostURL: hostURL, hostUnit: .meter, loader: loader).status else { return XCTFail() }
        XCTAssertEqual(XrefResolver.resolve(ExternalReference(name: "x", path: "mid.civil", isRelative: true, isUnloaded: true), hostURL: hostURL, hostUnit: .meter, loader: loader).status, .unloaded)
    }

    func testClipAndLayerOverrides() throws {
        var p = siteProject(); p.linearUnit = .meter
        _ = try write(p, "site.civil")
        let hostURL = dir.appendingPathComponent("host.civil")
        var x = ExternalReference(name: "site", path: "site.civil", isRelative: true, placement: BlockPlacement(position: Point2D(x: 10, y: 10)))
        x.clip = ClipBoundary.rectangle(Point2D(x: 0, y: -5), Point2D(x: 40, y: 5))
        XCTAssertTrue(x.clip!.shows(Point2D(x: 20, y: 0)))
        XCTAssertFalse(x.clip!.shows(Point2D(x: 60, y: 0)))
        x.clip!.inverted = true
        XCTAssertTrue(x.clip!.shows(Point2D(x: 60, y: 0)))
        x.layerOverrides["road"] = LayerOverride(isOn: true, isFrozen: true, color: 5)
        let r = XrefResolver.resolve(x, hostURL: hostURL, hostUnit: .meter, loader: loader)
        XCTAssertEqual(r.hostClip?.first?.x ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(r.hostClip?.first?.y ?? -1, 5, accuracy: 1e-9)
        let road = try XCTUnwrap(r.project.layer(named: "ROAD"))
        XCTAssertTrue(road.isFrozen); XCTAssertEqual(road.color, 5)
    }

    func testBindMakesABlockAndRenamesLayers() throws {
        var p = siteProject(); p.linearUnit = .meter
        var sq = BlockDefinition(name: "SQ"); sq.entities = [DrawingEntity(geometry: .line(start: .zero, end: Point2D(x: 1, y: 1)))]
        p.blocks = [sq]; p.insertBlock(sq.id, at: BlockPlacement(position: Point2D(x: 3, y: 3)))
        _ = try write(p, "site.civil")
        let hostURL = dir.appendingPathComponent("host.civil")
        var host = Project(name: "Host")
        host.xrefs = [ExternalReference(name: "site", path: "site.civil", isRelative: true, placement: BlockPlacement(position: Point2D(x: 500, y: 500), rotation: 0.3))]
        let r = XrefResolver.resolve(host.xrefs[0], hostURL: hostURL, hostUnit: .meter, loader: loader)
        let id = try XCTUnwrap(XrefResolver.bind(r, into: &host, asInsert: false))
        XCTAssertTrue(host.xrefs.isEmpty)
        let def = try XCTUnwrap(host.block(id: id))
        XCTAssertEqual(def.name, "site")
        XCTAssertEqual(def.entities.count, 2)
        XCTAssertEqual(def.entities[0].layer, "site$0$ROAD")
        XCTAssertNotNil(host.layer(named: "site$0$ROAD"))
        XCTAssertNotNil(host.block(named: "site$0$SQ"))
        let nestedID = try XCTUnwrap(host.block(named: "site$0$SQ")?.id)
        XCTAssertEqual(def.entities[1].geometry.blockID, nestedID)
        // The reference is replaced by one insert at the same placement, and the civil objects are copied in host space.
        let ins = try XCTUnwrap(host.entities.first { $0.geometry.isInsert })
        XCTAssertEqual(ins.geometry.placement?.rotation ?? 0, 0.3, accuracy: 1e-12)
        let resolved = BlockResolver.resolve(ins, in: host)
        guard case .line(let a, _) = resolved[0].geometry else { return XCTFail() }
        XCTAssertEqual(a.x, 500, accuracy: 1e-9)
        XCTAssertEqual(host.points.count, 1); XCTAssertEqual(host.surfaces.first?.name, "site EG"); XCTAssertEqual(host.pipeNetworks.count, 1)
        XCTAssertEqual(host.points[0].location.x, 500 + 50 * cos(0.3) - 50 * sin(0.3), accuracy: 1e-9)
        // Insert flavour keeps names and merges entities directly.
        var host2 = Project(name: "Host2")
        host2.xrefs = [ExternalReference(name: "site", path: "site.civil", isRelative: true)]
        let r2 = XrefResolver.resolve(host2.xrefs[0], hostURL: hostURL, hostUnit: .meter, loader: loader)
        XCTAssertNil(XrefResolver.bind(r2, into: &host2, asInsert: true))
        XCTAssertEqual(host2.entities.count, 2)
        XCTAssertNotNil(host2.layer(named: "ROAD")); XCTAssertNotNil(host2.block(named: "SQ"))
    }

    func testTransformAndCodecRoundTrip() throws {
        var host = Project(name: "Host")
        host.xrefs = [ExternalReference(name: "a", path: "/tmp/a.civil", placement: BlockPlacement(position: Point2D(x: 10, y: 0)), clip: ClipBoundary.rectangle(.zero, Point2D(x: 1, y: 1)), layerOverrides: ["X": LayerOverride(isOn: false)])]
        host.transformXrefs([host.xrefs[0].id], by: .rotation(angle: .pi / 2, about: .zero))
        XCTAssertEqual(host.xrefs[0].placement.position.y, 10, accuracy: 1e-9)
        XCTAssertEqual(host.xrefs[0].placement.rotation, .pi / 2, accuracy: 1e-9)
        let back = try ProjectCodec.decode(try ProjectCodec.encode(host))
        XCTAssertEqual(back, host)
        XCTAssertEqual(back.formatVersion, Project.formatVersion)
        XCTAssertTrue(try ProjectCodec.decode(Data("{\"formatVersion\":5,\"name\":\"x\",\"linearUnit\":\"meter\"}".utf8)).xrefs.isEmpty)
    }
}
