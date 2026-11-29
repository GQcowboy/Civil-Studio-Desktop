import XCTest
@testable import CivilCore

/// The connector's tools that change what is already in the drawing: breakline elevations, moves in plan and
/// in height, hiding and showing, and the drawing's point cloud crops one at a time.
final class AgentEditToolsTests: XCTestCase {
    func server(_ host: AgentHost) -> MCPServer {
        MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: host))
    }

    @discardableResult
    func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:], file: StaticString = #filePath, line: UInt = #line) -> (text: String, isError: Bool) {
        let request: JSONValue = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
        guard let data = server.handle(request.data), let reply = JSONValue(data: data), let content = reply["result"]?["content"]?.array else {
            XCTFail("no result from \(tool)", file: file, line: line)
            return ("", true)
        }
        return (content.first { $0["type"]?.string == "text" }?["text"]?.string ?? "", reply["result"]?["isError"]?.bool ?? false)
    }

    func json(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:], file: StaticString = #filePath, line: UInt = #line) -> JSONValue {
        let r = call(server, tool, arguments, file: file, line: line)
        XCTAssertFalse(r.isError, r.text, file: file, line: line)
        return JSONValue(data: Data(r.text.utf8)) ?? .null
    }

    /// A 40 by 20 pad edge rising 1 along its long sides, a grade break up the middle, a hardscape on them,
    /// two points, a line on a layer and a pipe with a structure at each end.
    func host() -> AgentFileHost {
        var p = Project(name: "T", linearUnit: .foot)
        let edge = FeatureLine(name: "Edge", points: [Point3D(x: 0, y: 0, z: 100), Point3D(x: 40, y: 0, z: 101), Point3D(x: 40, y: 20, z: 101), Point3D(x: 0, y: 20, z: 100)], closed: true)
        let ridge = FeatureLine(name: "Ridge", points: [Point3D(x: 20, y: 0, z: 100.5), Point3D(x: 20, y: 20, z: 100.5)])
        p.sites = [Site(name: "Site 1", featureLines: [edge, ridge]), Site(name: "Roof", featureLines: [FeatureLine(name: "Eave", points: [Point3D(x: 0, y: 50, z: 110), Point3D(x: 10, y: 50, z: 110)])])]
        p.hardscapes = [Hardscape(name: "Pad", perimeter: SuperlineRef(site: p.sites[0].id, line: edge.id), gradeBreaks: [SuperlineRef(site: p.sites[0].id, line: ridge.id)], section: PavementSection.stock(metric: false)[0])]
        p.points = [CogoPoint(number: 1, location: Point3D(x: 5, y: 5, z: 100.2)), CogoPoint(number: 2, location: Point3D(x: 30, y: 5, z: 100.8))]
        _ = p.addEntity(.line(start: Point2D(x: 0, y: -10), end: Point2D(x: 40, y: -10)), layer: p.ensureLayer("Notes", color: 3))
        var n = PipeNetwork(name: "Storm")
        n.runs = [PipeRun(name: "P-1", pipeTypeID: UUID(), points: [Point3D(x: 0, y: 30, z: 96), Point3D(x: 40, y: 30, z: 95.5)])]
        n.structures = [NetworkStructure(name: "MH-1", structureTypeID: UUID(), location: Point2D(x: 0, y: 30), rimElevation: 100),
                        NetworkStructure(name: "CO-1", structureTypeID: UUID(), location: Point2D(x: 60, y: 60), rimElevation: 101)]
        p.pipeNetworks = [n]
        return AgentFileHost(project: p)
    }

    func testTheNewToolsAreListed() {
        let s = server(host())
        let reply = JSONValue(data: s.handle(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8))!)
        let names = Set(reply?["result"]?["tools"]?.array?.compactMap { $0["name"]?.string } ?? [])
        for name in ["get_breakline", "edit_breakline", "move_objects", "set_visibility", "set_point_cloud_crop"] { XCTAssertTrue(names.contains(name), name) }
        XCTAssertTrue(AgentToolbox.instructions.contains("edit_breakline")); XCTAssertTrue(AgentToolbox.instructions.contains("move_objects"))
    }

    func testReadingABreakline() {
        let h = host(), s = server(h)
        // With several lines and no name, they are all listed, with what is built on them.
        let all = json(s, "get_breakline")["breaklines"]?.array ?? []
        XCTAssertEqual(all.compactMap { $0["name"]?.string }, ["Edge", "Ridge", "Eave"])
        XCTAssertEqual(all[0]["used_by"]?.array?.first?["as"]?.string, "edge")
        XCTAssertEqual(all[1]["used_by"]?.array?.first?["as"]?.string, "grade break")
        XCTAssertEqual(all[2]["site"]?.string, "Roof")
        // One line: stations, elevations and grades ahead, the closing stretch included.
        let edge = json(s, "get_breakline", ["name": "edge", "at": [10, 1]])
        let rows = edge["vertices"]?.array ?? []
        XCTAssertEqual(rows.compactMap { $0["station"]?.double }, [0, 40, 60, 100])
        XCTAssertEqual(rows[0]["grade_ahead_percent"]?.double ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertEqual(rows[3]["grade_ahead_percent"]?.double ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(edge["at"]?["station"]?.double ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(edge["at"]?["elevation"]?.double ?? 0, 100.25, accuracy: 1e-9)
        XCTAssertEqual(edge["at"]?["grade_percent"]?.double ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertTrue(call(s, "get_breakline", ["name": "Curb"]).isError)
    }

    func testEditingABreaklineMovesTheHardscape() throws {
        let h = host(), s = server(h)
        let before = HardscapeBuilder.build(h.project.hardscapes[0], project: h.project)
        // An elevation, a grade ahead (the vertex holds, the next one moves), a vertex at a station and one at a place.
        let now = json(s, "edit_breakline", ["name": "Edge", "elevations": [["vertex": 1, "elevation": 100.4]], "grades": [["vertex": 2, "percent": 1]],
                                             "insert": [["station": 10, "elevation": 100.9], ["at": [40, 5]]]])
        let fl = h.project.sites[0].featureLines[0]
        XCTAssertEqual(fl.points.count, 6)
        XCTAssertEqual(fl.points.map(\.z), [100.4, 100.9, 101, 101.05, 101.2, 100], "set, inserted, held, on the line between, moved by the grade, untouched")
        XCTAssertEqual(fl.points[3].plan, Point2D(x: 40, y: 5))
        XCTAssertEqual(now["vertices"]?.array?.count, 6)
        XCTAssertTrue(now["changed"]?.string?.contains("added 2 vertices") ?? false)
        XCTAssertNotEqual(HardscapeBuilder.build(h.project.hardscapes[0], project: h.project).slopeRange, before.slopeRange, "the hardscape is worked out from the line as it now is")
        // The whole line up; a vertex that is not there, and nothing to do, are refused and change nothing.
        XCTAssertFalse(call(s, "edit_breakline", ["name": "Ridge", "raise": 0.25]).isError)
        XCTAssertEqual(h.project.sites[0].featureLines[1].points.map(\.z), [100.75, 100.75])
        let kept = h.project
        XCTAssertTrue(call(s, "edit_breakline", ["name": "Ridge", "elevations": [["vertex": 9, "elevation": 1]]]).isError)
        XCTAssertTrue(call(s, "edit_breakline", ["name": "Ridge"]).isError)
        XCTAssertTrue(call(s, "edit_breakline", ["name": "Ridge", "insert": [["station": 500]]]).isError)
        XCTAssertEqual(h.project, kept)
    }

    func testMovingInPlanAndInHeight() {
        let h = host(), s = server(h)
        // A hardscape is its breaklines; from and to with heights say how far up.
        XCTAssertFalse(call(s, "move_objects", ["hardscapes": ["Pad"], "points": [1], "from": [0, 0, 100], "to": [10, 5, 102.5]]).isError)
        let p = h.project
        XCTAssertEqual(p.sites[0].featureLines[0].points[0], Point3D(x: 10, y: 5, z: 102.5))
        XCTAssertEqual(p.sites[0].featureLines[1].points[1], Point3D(x: 30, y: 25, z: 103))
        XCTAssertEqual(p.points[0].location, Point3D(x: 15, y: 10, z: 102.7)); XCTAssertEqual(p.points[1].location, Point3D(x: 30, y: 5, z: 100.8))
        XCTAssertEqual(p.sites[1].featureLines[0].points[0], Point3D(x: 0, y: 50, z: 110), "a line that was not named stays")
        // A pipe network: its pipes, the structure on a pipe's end with it, the one on no pipe by itself, rims too.
        XCTAssertFalse(call(s, "move_objects", ["pipe_networks": ["Storm"], "layers": ["Notes"], "by": [0, 10, -1]]).isError)
        let n = h.project.pipeNetworks[0]
        XCTAssertEqual(n.runs[0].points, [Point3D(x: 0, y: 40, z: 95), Point3D(x: 40, y: 40, z: 94.5)])
        XCTAssertEqual(n.structures[0].location, Point2D(x: 0, y: 40)); XCTAssertEqual(n.structures[0].rimElevation, 99)
        XCTAssertEqual(n.structures[1].location, Point2D(x: 60, y: 70)); XCTAssertEqual(n.structures[1].rimElevation, 100)
        XCTAssertEqual(h.project.entities[0].elevation, -1)
        // Plan only with two numbers; an unknown name, no objects and no move are refused.
        XCTAssertFalse(call(s, "move_objects", ["breaklines": ["Eave"], "by": [1, 1]]).isError)
        XCTAssertEqual(h.project.sites[1].featureLines[0].points[0], Point3D(x: 1, y: 51, z: 110))
        XCTAssertTrue(call(s, "move_objects", ["breaklines": ["Gutter"], "by": [1, 1]]).isError)
        XCTAssertTrue(call(s, "move_objects", ["by": [1, 1]]).isError)
        XCTAssertTrue(call(s, "move_objects", ["breaklines": ["Eave"], "by": [0, 0, 0]]).isError)
        XCTAssertTrue(call(s, "move_objects", ["breaklines": ["Eave"]]).isError)
    }

    func testHidingAndShowing() {
        let h = host(), s = server(h)
        // A site's name is its breaklines; a name is one object; a kind is all of it.
        var r = json(s, "set_visibility", ["hide": ["Site 1", "Storm"]])
        XCTAssertEqual(Set(r["hidden_now"]?.array?.compactMap { $0["name"]?.string } ?? []), ["Edge", "Ridge", "Storm"])
        XCTAssertTrue(h.project.isOff(h.project.sites[0].featureLines[0].id)); XCTAssertFalse(h.project.isOff(h.project.sites[1].featureLines[0].id))
        XCTAssertEqual(json(s, "get_breakline", ["name": "Edge"])["hidden"]?.bool, true)
        r = json(s, "set_visibility", ["show": ["Edge"], "hide": ["hardscapes"]])
        XCTAssertEqual(Set(r["hidden_now"]?.array?.compactMap { $0["name"]?.string } ?? []), ["Ridge", "Storm", "Pad"])
        r = json(s, "set_visibility", ["show": ["*"]])
        XCTAssertTrue(r["hidden_now"]?.array?.isEmpty ?? false)
        XCTAssertTrue(call(s, "set_visibility", ["hide": ["Nothing Like This"]]).isError)
        XCTAssertTrue(call(s, "set_visibility").isError)
    }

    func testTheDrawingsCropsOneAtATime() throws {
        let h = host()
        h.mutate("clouds") { p in
            p.pointClouds = [PointCloud(name: "a", path: "/a.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50)),
                             PointCloud(name: "b", path: "/b.copc.laz", minimum: Point3D(x: 0, y: 0, z: 0), maximum: Point3D(x: 100, y: 100, z: 50))]
            p.drawingCrops = [PointCloudCrop(name: "Crop Box", box: CropBox(around: Bounds2D(minX: 0, minY: 0, maxX: 40, maxY: 20), z: 0...50)),
                              PointCloudCrop(name: "Rectangular", vertices: [Point2D(x: 0, y: 0), Point2D(x: 80, y: 0), Point2D(x: 80, y: 80), Point2D(x: 0, y: 80)])]
            p.syncCropBoxes()
        }
        let s = server(h)
        XCTAssertEqual(json(s, "get_drawing")["point_cloud_crops"]?.array?.compactMap { $0["kind"]?.string }, ["box", "boundary"])
        // Off: it stays in the drawing and comes off every cloud.
        var r = json(s, "set_point_cloud_crop", ["name": "rectangular", "on": false])
        XCTAssertEqual(r["crops"]?.array?[1]["on"]?.bool, false)
        XCTAssertEqual(h.project.drawingCrops.count, 2)
        XCTAssertTrue(h.project.pointClouds.allSatisfy { $0.crops.map(\.name) == ["Crop Box"] })
        // A box resized and inverted, by its numbers.
        r = json(s, "set_point_cloud_crop", ["name": "Crop Box", "center": [50, 50], "length": 10, "width": 6, "rotation": 90, "bottom": 5, "top": 25, "invert": true])
        let box = try XCTUnwrap(h.project.cropBoxes.first?.box)
        XCTAssertEqual(box.center, Point3D(x: 50, y: 50, z: 15)); XCTAssertEqual(box.length, 10); XCTAssertEqual(box.width, 6); XCTAssertEqual(box.height, 20)
        XCTAssertEqual(box.rotation, .pi / 2, accuracy: 1e-12); XCTAssertTrue(h.project.cropBoxes[0].inverted)
        XCTAssertTrue(h.project.pointClouds.allSatisfy { $0.crops.first?.box == box }, "every cloud has the box as it now is")
        // Refused, and nothing changed: a box upside down, resizing a boundary, an unknown name, nothing to do.
        let kept = h.project
        XCTAssertTrue(call(s, "set_point_cloud_crop", ["name": "Crop Box", "top": 1]).isError)
        XCTAssertTrue(call(s, "set_point_cloud_crop", ["name": "Rectangular", "length": 5]).isError)
        XCTAssertTrue(call(s, "set_point_cloud_crop", ["name": "Circle", "on": true]).isError)
        XCTAssertTrue(call(s, "set_point_cloud_crop", ["name": "Crop Box"]).isError)
        XCTAssertEqual(h.project, kept)
        // All on again, then one removed, then the rest.
        XCTAssertFalse(call(s, "set_point_cloud_crop", ["all": true, "on": true]).isError)
        XCTAssertTrue(h.project.pointClouds.allSatisfy { $0.crops.count == 2 })
        XCTAssertFalse(call(s, "set_point_cloud_crop", ["name": "Rectangular", "remove": true]).isError)
        XCTAssertEqual(h.project.drawingCrops.map(\.name), ["Crop Box"])
        XCTAssertFalse(call(s, "set_point_cloud_crop", ["all": true, "remove": true]).isError)
        XCTAssertTrue(h.project.drawingCrops.isEmpty); XCTAssertTrue(h.project.pointClouds.allSatisfy { $0.crops.isEmpty })
    }
}
