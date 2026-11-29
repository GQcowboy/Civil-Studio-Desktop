import XCTest
@testable import CivilCore

/// The point cloud tools an agent uses, on a small synthetic street: pavement falling to a curb, the curb's
/// face, and a walk behind it, with a bush standing on the pavement.
final class AgentPointCloudToolsTests: XCTestCase {
    static var scratch: URL!
    static var street: URL!

    /// The curb's flow line in plan, and its elevation.
    static func curb(_ x: Double) -> Double { 6 + 0.8 * sin(x / 9) }
    static func flow(_ x: Double) -> Double { 10 + 0.01 * x }
    static let faceWidth = 0.06, curbHeight = 0.15
    /// The street's surface.
    static func surface(_ x: Double, _ y: Double) -> Double {
        let d = y - curb(x)
        if d < 0 { return flow(x) - 0.02 * d }                               // pavement, rising 2 % away from the curb
        if d < faceWidth { return flow(x) + curbHeight * d / faceWidth }     // the face
        return flow(x) + curbHeight + 0.015 * (d - faceWidth)                // the walk
    }

    override class func setUp() {
        super.setUp()
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("agent-cloud-tools-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        var pts: [(Double, Double, Double, UInt16, UInt8, UInt16, UInt16, UInt16)] = []
        var rng = SplitMix(seed: 5)
        func add(_ x: Double, _ y: Double, _ z: Double, _ cls: UInt8) {
            let onWalk = y - curb(x) >= faceWidth
            let grey: UInt16 = onWalk ? 190 : 60
            pts.append((x, y, z + (rng.next() - 0.5) * 0.006, onWalk ? 900 : 300, cls, grey, grey, grey))
        }
        // The whole street thinly, and a band along the curb densely, as a scanner standing near it sees it.
        for _ in 0..<60_000 { let x = rng.next() * 30, y = rng.next() * 12; add(x, y, surface(x, y), 2) }
        for _ in 0..<110_000 { let x = rng.next() * 30, y = curb(x) - 0.9 + rng.next() * 1.8; add(x, y, surface(x, y), 2) }
        // A bush on the pavement.
        for _ in 0..<3000 { let x = 20 + rng.next() * 2, y = 2 + rng.next() * 1.5; add(x, y, surface(x, y) + 0.3 + rng.next() * 0.9, 4) }
        let las = scratch.appendingPathComponent("street.las")
        street = scratch.appendingPathComponent("street.copc.laz")
        do {
            try PointCloudIndexerTests().writeLegacyLAS(points: pts, to: las)
            var opts = PointCloudIndexer.Options(); opts.leafPointLimit = 4000; opts.samplingGrid = 64
            _ = try PointCloudIndexer.build(source: try LasFile(url: las), to: street, options: opts)
        } catch { XCTFail("could not make the test cloud: \(error)") }
    }

    override class func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
        super.tearDown()
    }

    // MARK: Helpers

    func host(clouds: [String] = ["street"]) throws -> AgentFileHost {
        var p = Project(name: "T")
        p.setLinearUnit(.meter)
        let f = try LasFile(url: Self.street)
        for name in clouds { p.pointClouds.append(PointCloud(name: name, path: Self.street.path, pointCount: f.header.pointCount, minimum: f.header.min, maximum: f.header.max)) }
        return AgentFileHost(project: p)
    }

    func server(_ host: AgentHost) -> MCPServer {
        MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: host))
    }

    @discardableResult
    func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:], threads: MCPServer.Threads = .inline, file: StaticString = #filePath, line: UInt = #line) -> (text: String, isError: Bool, images: Int) {
        let request: JSONValue = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
        guard let data = server.handle(request.data, threads: threads), let reply = JSONValue(data: data), let content = reply["result"]?["content"]?.array else {
            XCTFail("no result from \(tool)", file: file, line: line)
            return ("", true, 0)
        }
        let text = content.first { $0["type"]?.string == "text" }?["text"]?.string ?? ""
        return (text, reply["result"]?["isError"]?.bool ?? false, content.filter { $0["type"]?.string == "image" }.count)
    }

    func json(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:], file: StaticString = #filePath, line: UInt = #line) -> JSONValue {
        let r = call(server, tool, arguments, file: file, line: line)
        XCTAssertFalse(r.isError, r.text, file: file, line: line)
        return JSONValue(data: Data(r.text.utf8)) ?? .null
    }

    // MARK: Looking

    func testDescribingAndLookingAtACloud() throws {
        let h = try host()
        let s = server(h)
        XCTAssertEqual(json(s, "get_drawing")["point_clouds"]?.array?.first?["name"]?.string, "street")
        let about = json(s, "get_point_cloud")
        XCTAssertEqual(about["points"]?.int, 173_000)
        let e = try XCTUnwrap(about["extents"]?.numbers)
        XCTAssertEqual(e[0], 0, accuracy: 0.05); XCTAssertEqual(e[2], 30, accuracy: 0.05); XCTAssertEqual(e[3], 12, accuracy: 0.05)
        XCTAssertEqual(about["has_color"]?.bool, true)
        XCTAssertEqual(about["classes"]?.array?.compactMap { $0["class"]?.int }, [2, 4])
        XCTAssertEqual(try XCTUnwrap(about["point_spacing"]?.double), (30 * 12 / 173_000.0).squareRoot(), accuracy: 0.01)
        XCTAssertEqual(about["shows"]?.string, "all points")

        // A picture by each colouring, with what a pixel is.
        for mode in ["color", "intensity", "elevation", "class", "relief"] {
            let r = call(s, "render_point_cloud", ["color_by": .string(mode), "width": 600])
            XCTAssertFalse(r.isError, r.text); XCTAssertEqual(r.images, 1, mode)
            XCTAssertTrue(r.text.contains("a pixel"), r.text)
        }
        XCTAssertTrue(call(s, "render_point_cloud", ["color_by": "purple"]).isError)
        XCTAssertTrue(call(s, "render_point_cloud", ["extents": [100, 100, 120, 110]]).text.contains("No points"))
        XCTAssertTrue(call(s, "get_point_cloud", ["cloud": "nope"]).isError)

        // The raster itself: the walk is lighter than the pavement, and a pixel is where the reply says.
        let source = try CloudSource.open(Self.street)
        var o = CloudPicture.Options(extents: Bounds2D(minX: 0, minY: 0, maxX: 30, maxY: 12))
        o.pixelWidth = 600; o.coloring = .color; o.shade = false
        let raster = try CloudPicture.raster(h.project.pointClouds[0], source: source, unit: .meter, options: o)
        XCTAssertEqual(raster.unitsPerPixel, 0.05, accuracy: 1e-9)
        func grey(_ x: Double, _ y: Double) -> Int { Int(raster.rgba[4 * (Int((raster.extents.maxY - y) / raster.unitsPerPixel) * raster.width + Int((x - raster.extents.minX) / raster.unitsPerPixel))]) }
        XCTAssertEqual(grey(10, Self.curb(10) - 1), 60, accuracy: 3)
        XCTAssertEqual(grey(10, Self.curb(10) + 1), 190, accuracy: 3)
        XCTAssertGreaterThan(raster.pointsRead, 100_000)
        // Lit from the north-west, the curb's face (it looks south, away from the light) is darker than the pavement beside it.
        o.coloring = .relief; o.shade = true
        o.extents = Bounds2D(minX: 8, minY: Self.curb(10) - 2, maxX: 12, maxY: Self.curb(10) + 2); o.pixelWidth = 400
        let lit = try CloudPicture.raster(h.project.pointClouds[0], source: source, unit: .meter, options: o)
        func shade(_ x: Double, _ y: Double) -> Int { Int(lit.rgba[4 * (Int((lit.extents.maxY - y) / lit.unitsPerPixel) * lit.width + Int((x - lit.extents.minX) / lit.unitsPerPixel))]) }
        XCTAssertLessThan(shade(10, Self.curb(10) + 0.03), shade(10, Self.curb(10) - 1) - 20)
    }

    func testReadingElevationsAndSections() throws {
        let s = server(try host())
        let yc = Self.curb(12)
        // On the pavement, on the walk, and off the cloud.
        let read = json(s, "sample_point_cloud", ["points": [[12, .number(yc - 2)], [12, .number(yc + 2)], [200, 200]], "rule": "median", "radius": 0.15])
        let z = try XCTUnwrap(read["elevations"]?.array)
        XCTAssertEqual(try XCTUnwrap(z[0].double), Self.surface(12, yc - 2), accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(z[1].double), Self.surface(12, yc + 2), accuracy: 0.01)
        XCTAssertTrue(z[2].isNull)
        // Under the bush: the ground by class, the bush by the highest.
        let bush = json(s, "sample_point_cloud", ["points": [[21, 2.75]], "rule": "ground", "radius": 0.2])
        XCTAssertEqual(try XCTUnwrap(bush["elevations"]?.array?[0].double), Self.surface(21, 2.75), accuracy: 0.01)
        let top = json(s, "sample_point_cloud", ["points": [[21, 2.75]], "rule": "highest", "radius": 0.2])
        XCTAssertGreaterThan(try XCTUnwrap(top["elevations"]?.array?[0].double), Self.surface(21, 2.75) + 0.7)
        XCTAssertTrue(call(s, "sample_point_cloud", ["points": [[1, 1]], "rule": "average"]).isError)

        // A section square across the curb: a picture, and a table that steps up the curb's height.
        let cut = call(s, "point_cloud_section", ["from": [12, .number(yc - 1)], "to": [12, .number(yc + 1)], "thickness": 0.3, "step": 0.1])
        XCTAssertFalse(cut.isError, cut.text); XCTAssertEqual(cut.images, 1)
        let table = try XCTUnwrap(JSONValue(data: Data(cut.text.utf8)))
        XCTAssertEqual(table["columns"]?.array?.compactMap(\.string), ["station", "points", "lowest", "median", "highest", "ground"])
        let rows = try XCTUnwrap(table["stations"]?.array)
        XCTAssertEqual(rows.count, 21)
        func median(at station: Double) throws -> Double { try XCTUnwrap(rows.first { abs(($0.array?[0].double ?? -1) - station) < 1e-6 }?.array?[3].double) }
        XCTAssertEqual(try median(at: 0.5), Self.surface(12, yc - 0.5), accuracy: 0.01)
        XCTAssertEqual(try median(at: 1.5) - median(at: 0.5), Self.curbHeight - 0.01 + 0.015 * 0.44, accuracy: 0.015)
        XCTAssertTrue(table["picture"]?.string?.contains("station 0") ?? false)
        XCTAssertTrue(call(s, "point_cloud_section", ["from": [1, 1], "to": [1, 1]]).isError)
    }

    // MARK: Linework

    func testDrapingLinesOntoACloud() throws {
        let h = try host()
        let s = server(h)
        // A line traced along the gutter, 0.3 into the pavement from the curb.
        let traced: [JSONValue] = stride(from: 1.0, through: 29, by: 4).map { [.number($0), .number(Self.curb($0) - 0.3)] }
        let made = json(s, "drape_to_point_cloud", ["lines": [["name": "Gutter", "vertices": .array(traced)]], "rule": "median", "search_distance": 0.1, "spacing": 0.5, "weed": 0, "vertices": true])
        let line = try XCTUnwrap(made["breaklines"]?.array?.first)
        XCTAssertEqual(line["name"]?.string, "Gutter")
        let fl = try XCTUnwrap(h.project.sites.first?.featureLines.first { $0.name == "Gutter" })
        XCTAssertGreaterThan(fl.points.count, 50)
        XCTAssertEqual(line["vertices"]?.int, fl.points.count)
        XCTAssertEqual(line["points"]?.array?.count, fl.points.count)
        // The street is curved between the traced vertices, so each draped vertex is compared where it is.
        for p in fl.points { XCTAssertEqual(p.z, Self.surface(p.x, p.y), accuracy: 0.012, "\(p)") }
        XCTAssertEqual(fl.points.first?.plan, Point2D(x: 1, y: Self.curb(1) - 0.3))

        // The same breakline draped again where it is, by another rule: it is changed, not copied.
        let again = json(s, "drape_to_point_cloud", ["breaklines": ["gutter"], "rule": "highest", "search_distance": 0.1, "spacing": 0.5, "weed": 0])
        XCTAssertEqual(again["breaklines"]?.array?.first?["name"]?.string, "Gutter")
        XCTAssertEqual(h.project.sites.flatMap(\.featureLines).count, 1)

        // Polylines on a layer become breaklines; the polylines stay.
        call(s, "add_polylines", ["polylines": [["vertices": [[2, 10], [28, 10]]]], "layer": "TRACE"])
        let fromLayer = json(s, "drape_to_point_cloud", ["layer": "trace", "spacing": 2])
        XCTAssertEqual(fromLayer["breaklines"]?.array?.count, 1)
        XCTAssertEqual(h.project.entities.count, 1)
        let walk = try XCTUnwrap(h.project.sites.first?.featureLines.last)
        XCTAssertEqual(walk.name, "TRACE")
        for p in walk.points { XCTAssertEqual(p.z, Self.surface(p.x, p.y), accuracy: 0.02) }

        // A line off the cloud is reported, not drawn; and the arguments are checked.
        let off = json(s, "drape_to_point_cloud", ["lines": [["name": "Far", "vertices": [[100, 100], [120, 100]]]]])
        XCTAssertEqual(off["not_draped"]?.array?.compactMap(\.string), ["Far"])
        XCTAssertEqual(off["breaklines"]?.array?.count, 0)
        XCTAssertTrue(call(s, "drape_to_point_cloud").isError)
        XCTAssertTrue(call(s, "drape_to_point_cloud", ["breaklines": ["none such"]]).isError)
        XCTAssertTrue(call(s, "drape_to_point_cloud", ["lines": [["vertices": [[1, 1]]]]]).isError)
    }

    func testFollowingTheCurbFromOnePlaceOnIt() throws {
        let h = try host()
        let s = server(h)
        // Just the stretch round the pick.
        let one = json(s, "extract_point_cloud_feature", ["kind": "edge", "at": [[15, .number(Self.curb(15) + 0.02)]], "radius": 0.4, "tolerance": 0.01])
        XCTAssertEqual(one["results"]?.array?.first?["found"]?.string, "edge", one.text)
        // Followed: most of the 30 units of curb from the one place, every vertex on the curb's face.
        let followed = json(s, "extract_point_cloud_feature", ["kind": "edge", "at": [[15, .number(Self.curb(15) + 0.02)]], "radius": 0.4, "tolerance": 0.01, "follow": true, "step": 0.5, "name": "Curb"])
        let result = try XCTUnwrap(followed["results"]?.array?.first)
        XCTAssertEqual(result["found"]?.string, "edge", followed.text)
        XCTAssertGreaterThan(try XCTUnwrap(result["length"]?.double), 24, followed.text)
        let fl = try XCTUnwrap(h.project.sites.first?.featureLines.first { $0.name == "Curb" })
        for p in fl.points {
            let d = p.y - Self.curb(p.x)
            XCTAssertTrue(d > -0.04 && d < Self.faceWidth + 0.04, "vertex \(p) is \(d) from the flow line")
            XCTAssertTrue(p.z > Self.flow(p.x) - 0.03 && p.z < Self.flow(p.x) + Self.curbHeight + 0.03, "vertex \(p)")
        }
        // The line stays on one edge: it does not hop between the top of the curb and its foot.
        let rises = zip(fl.points, fl.points.dropFirst()).map { abs(($1.z - Self.flow($1.x)) - ($0.z - Self.flow($0.x))) }
        XCTAssertLessThan(rises.max() ?? 1, 0.06)
        // Out on the open pavement there is no edge to find.
        let none = json(s, "extract_point_cloud_feature", ["kind": "edge", "at": [[10, 1]], "radius": 0.4, "tolerance": 0.01, "follow": true])
        XCTAssertTrue(none["results"]?.array?.first?["found"]?.isNull ?? false, none.text)
        XCTAssertNotNil(none["results"]?.array?.first?["why"]?.string)
        XCTAssertTrue(call(s, "extract_point_cloud_feature", ["kind": "blob", "at": [[1, 1]]]).isError)
    }

    // MARK: Changing the cloud

    func testCropAndDisplayDecideWhatIsRead() throws {
        let h = try host()
        let s = server(h)
        let yc = Self.curb(5)
        // Only the pavement half shows.
        XCTAssertFalse(call(s, "crop_point_cloud", ["around": [0, 0, 30, 4]]).isError)
        // A box is the drawing's (it crops every cloud); the cloud carries what stands for the boxes.
        XCTAssertEqual(h.project.pointClouds[0].crops.count, 1)
        XCTAssertEqual(h.project.cropBoxes.count, 1)
        XCTAssertNotNil(h.project.cropBoxes[0].box)
        XCTAssertTrue(h.project.pointClouds[0].ownCrops.isEmpty)
        let read = json(s, "sample_point_cloud", ["points": [[5, 2], [5, .number(yc + 2)]], "radius": 0.2])
        XCTAssertNotNil(read["elevations"]?.array?[0].double)
        XCTAssertTrue(read["elevations"]?.array?[1].isNull ?? false)
        XCTAssertEqual(json(s, "get_point_cloud")["crops"]?.array?.first?["kind"]?.string, "box")
        // A turned box, a slice by elevation kept with it, an outline, and clearing them.
        XCTAssertFalse(call(s, "crop_point_cloud", ["box": ["center": [15, 6], "length": 10, "width": 4, "rotation": 30], "bottom": 9, "top": 11]).isError)
        XCTAssertEqual(h.project.pointClouds[0].crops.count, 1)
        XCTAssertEqual(h.project.cropBoxes.count, 1, "without keep_existing the new box replaces the old")
        XCTAssertEqual(try XCTUnwrap(h.project.cropBoxes[0].box).rotation, .pi / 6, accuracy: 1e-9)
        XCTAssertFalse(call(s, "crop_point_cloud", ["polygon": [[0, 0], [30, 0], [30, 12]], "keep_existing": true, "invert": true]).isError)
        XCTAssertEqual(h.project.pointClouds[0].crops.count, 2)
        XCTAssertEqual(h.project.cropBoundaries.count, 1, "an outline is the drawing's too: it crops every cloud")
        XCTAssertTrue(h.project.cropBoundaries[0].inverted)
        XCTAssertTrue(h.project.pointClouds[0].ownCrops.isEmpty)
        XCTAssertTrue(call(s, "crop_point_cloud").isError)
        XCTAssertTrue(call(s, "crop_point_cloud", ["bottom": 5, "top": 4]).isError)
        XCTAssertFalse(call(s, "crop_point_cloud", ["clear": true]).isError)
        XCTAssertTrue(h.project.pointClouds[0].crops.isEmpty)
        XCTAssertTrue(h.project.drawingCrops.isEmpty)

        // Ground only: the bush is no longer read.
        XCTAssertFalse(call(s, "set_point_cloud_display", ["show": "ground", "color_by": "class"]).isError)
        XCTAssertEqual(h.project.pointClouds[0].style.classFilter, .ground)
        XCTAssertEqual(h.project.pointClouds[0].style.colorMode, .classification)
        let top = json(s, "sample_point_cloud", ["points": [[21, 2.75]], "rule": "highest", "radius": 0.2])
        XCTAssertEqual(try XCTUnwrap(top["elevations"]?.array?[0].double), Self.surface(21, 2.75), accuracy: 0.02)
        XCTAssertFalse(call(s, "set_point_cloud_display", ["classes": [4]]).isError)
        XCTAssertEqual(json(s, "get_point_cloud")["shows"]?.string, "classes 4")
        XCTAssertTrue(call(s, "set_point_cloud_display").isError)
    }

    func testRegisteringAndFittingClouds() throws {
        let h = try host(clouds: ["street", "second"])
        let s = server(h)
        // What a pair would do, without doing it.
        let dry = json(s, "register_point_cloud", ["cloud": "second", "pairs": [["from": [5, 5], "to": [5.2, 5.1, 10.6]]], "apply": false])
        XCTAssertEqual(dry["applied"]?.bool, false)
        XCTAssertNil(h.project.pointClouds[1].attitude)
        XCTAssertEqual(try XCTUnwrap(dry["move"]?["east"]?.double), 0.2, accuracy: 1e-6)
        // The cloud's elevation at "from" was read from it.
        XCTAssertEqual(try XCTUnwrap(dry["move"]?["up"]?.double), 10.6 - Self.surface(5, 5), accuracy: 0.02)
        // Two pairs turn it; the fit misses neither.
        let turned = json(s, "register_point_cloud", ["cloud": "second", "pairs": [["from": [5, 5, 10], "to": [5, 5, 10]], ["from": [15, 5, 10], "to": [5, 15, 10]]]])
        XCTAssertEqual(try XCTUnwrap(turned["move"]?["turned_degrees"]?.double), 90, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(turned["rms"]?.double), 0, accuracy: 1e-6)
        XCTAssertNotNil(h.project.pointClouds[1].attitude)
        XCTAssertTrue(call(s, "register_point_cloud", ["cloud": "second", "pairs": []]).isError)
        XCTAssertTrue(call(s, "register_point_cloud", ["cloud": "second", "pairs": [["from": [500, 500], "to": [1, 1, 1]]]]).isError)

        // Put back, knocked a little out of place, and fitted to the first cloud.
        h.mutate("reset") { $0.pointClouds[1].attitude = nil }
        _ = json(s, "register_point_cloud", ["cloud": "second", "pairs": [["from": [0, 0, 0], "to": [0, 0.08, 0.05]]]])
        let fit = json(s, "fit_point_clouds", ["cloud": "second", "to": "street", "search_distance": 0.4])
        XCTAssertLessThan(try XCTUnwrap(fit["gap_after"]?.double), try XCTUnwrap(fit["gap_before"]?.double) * 0.4, fit.text)
        XCTAssertEqual(try XCTUnwrap(fit["move"]?["up"]?.double), -0.05, accuracy: 0.01, fit.text)
        XCTAssertEqual(try XCTUnwrap(fit["move"]?["north"]?.double), -0.08, accuracy: 0.03, fit.text)
        XCTAssertEqual(fit["applied"]?.bool, true)
        XCTAssertTrue(call(s, "fit_point_clouds", ["cloud": "second", "to": "second", "search_distance": 1]).isError)
        XCTAssertTrue(call(s, "fit_point_clouds", ["cloud": "second", "to": "street"]).isError)
    }

    func testAttachingAndClassifying() throws {
        let h = AgentFileHost(project: { var p = Project(name: "T"); p.setLinearUnit(.meter); return p }())
        let s = server(h)
        XCTAssertTrue(call(s, "get_point_cloud").isError)
        // An indexed file is used where it is; a text file is indexed first.
        let attached = json(s, "attach_point_cloud", ["path": .string(Self.street.path)])
        XCTAssertEqual(attached["attached"]?.string, "street")
        XCTAssertEqual(attached["indexed"]?.bool, false)
        XCTAssertEqual(h.project.pointClouds.count, 1)
        let text = Self.scratch.appendingPathComponent("spots.xyz")
        var lines = ""
        var rng = SplitMix(seed: 9)
        for _ in 0..<5000 { let x = rng.next() * 10, y = rng.next() * 10; lines += String(format: "%.3f %.3f %.3f\n", x, y, 50 + 0.1 * x) }
        try lines.write(to: text, atomically: true, encoding: .utf8)
        let indexed = json(s, "attach_point_cloud", ["path": .string(text.path), "name": "Spots", "unit": "metres"])
        XCTAssertEqual(indexed["indexed"]?.bool, true)
        XCTAssertEqual(indexed["points"]?.int, 5000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Self.scratch.appendingPathComponent("spots.copc.laz").path))
        XCTAssertEqual(try XCTUnwrap(json(s, "sample_point_cloud", ["cloud": "Spots", "points": [[5, 5]], "rule": "median", "radius": 0.5])["elevations"]?.array?[0].double), 50.5, accuracy: 0.05)
        XCTAssertTrue(call(s, "attach_point_cloud", ["path": "/nowhere/at/all.las"]).isError)
        XCTAssertTrue(call(s, "attach_point_cloud", ["path": .string(Self.scratch.appendingPathComponent("street.las").path), "unit": "cubits"]).isError)

        // Auto Classify: a classified copy beside the file, the cloud switched to it and coloured by class.
        let done = json(s, "auto_classify_point_cloud", ["cloud": "street"])
        XCTAssertEqual(done["points"]?.int, 173_000)
        XCTAssertTrue(done["file"]?.string?.hasSuffix("street-classified.copc.laz") ?? false)
        let ground = try XCTUnwrap(done["classes"]?.array?.first { $0["class"]?.int == 2 }?["points"]?.double)
        XCTAssertGreaterThan(ground, 150_000)
        XCTAssertTrue(h.project.pointClouds[0].path.hasSuffix("street-classified.copc.laz"))
        XCTAssertEqual(h.project.pointClouds[0].style.colorMode, .classification)
        XCTAssertEqual(json(s, "get_point_cloud", ["cloud": "street"])["points"]?.int, 173_000)
    }

    // MARK: Long work

    func testLongWorkAnswersStillWorkingAndFinishesInTheBackground() throws {
        let h = try host()
        let slow = AgentTool(name: "slow_work", title: "Slow", description: "", inputSchema: Schema.object([:]), readOnly: false, staged: { _ in
            let before = h.project.points.count
            return AgentWork("Counting slowly") { progress, _ in
                progress(0.5)
                Thread.sleep(forTimeInterval: 0.5)
                return {
                    h.mutate("Slow") { $0.points.append(CogoPoint(number: before + 1, location: Point3D(x: 1, y: 2, z: 3))) }
                    return AgentToolResult("One point added.")
                }
            }
        })
        let s = MCPServer(name: "t", version: "1", instructions: "", tools: [slow] + AgentToolbox.tools(host: h))
        var logged: [String] = []
        let lock = NSLock()
        s.onCall = { tool, _, result in lock.lock(); logged.append(tool + ": " + result.text); lock.unlock() }
        // The drawing's thread, stood in for by a lock: only one block at a time touches the drawing.
        let drawing = NSLock()
        let threads = MCPServer.Threads(patience: 0.1) { block in drawing.lock(); block(); drawing.unlock(); return true }

        // The call comes back before the work is done, saying so; the drawing is not changed yet.
        let early = call(s, "slow_work", threads: threads)
        XCTAssertFalse(early.isError)
        XCTAssertTrue(early.text.hasPrefix("Still working"), early.text)
        XCTAssertEqual(h.project.points.count, 0)
        // Meanwhile another call is answered, and says what is going on.
        let during = json(s, "get_drawing")
        XCTAssertEqual(during["working"]?.array?.first?["task"]?.string, "Counting slowly")
        XCTAssertEqual(during["working"]?.array?.first?["done"]?.string, "50 %")
        // Then it finishes by itself: the drawing is changed, the log says so, and get_drawing reports it.
        let deadline = Date().addingTimeInterval(5)
        while h.project.points.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(h.project.points.count, 1)
        lock.lock(); let said = logged; lock.unlock()
        XCTAssertTrue(said.contains { $0.contains("Finished in the background: One point added.") }, "\(said)")
        let after = json(s, "get_drawing")
        XCTAssertNil(after["working"])
        XCTAssertEqual(after["finished_in_background"]?.array?.last?["result"]?.string, "One point added.")

        // With patience enough, the same tool answers with its result; and on one thread it is all done in a row.
        let patient = MCPServer.Threads(patience: 5) { block in drawing.lock(); block(); drawing.unlock(); return true }
        XCTAssertEqual(call(s, "slow_work", threads: patient).text, "One point added.")
        XCTAssertEqual(call(s, "slow_work").text, "One point added.")
        XCTAssertEqual(h.project.points.count, 3)
        // A drawing thread that never answers is said to be busy, not waited on for ever.
        let stuck = MCPServer.Threads(patience: 0.1, busy: "The app is busy.") { _ in false }
        let request: JSONValue = ["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "get_drawing", "arguments": [:]]]
        let reply = try XCTUnwrap(s.handle(request.data, threads: stuck).flatMap { JSONValue(data: $0) })
        XCTAssertEqual(reply["error"]?["message"]?.string, "The app is busy.")
    }
}
