import XCTest
import CoreGraphics
import CoreText
@testable import CivilCore

final class AgentConnectorTests: XCTestCase {
    // MARK: Helpers

    func server(_ host: AgentHost) -> MCPServer {
        MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: host))
    }

    /// Calls a tool the way a client does and returns its text (and whether it reported an error).
    @discardableResult
    func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:], file: StaticString = #filePath, line: UInt = #line) -> (text: String, isError: Bool, images: Int) {
        let request: JSONValue = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
        guard let data = server.handle(request.data), let reply = JSONValue(data: data), let content = reply["result"]?["content"]?.array else {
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

    // MARK: JSON and the protocol

    func testJSONValueReadsAndWrites() {
        let text = #"{"a":[1,2.5,-3e2,true,null,"x\"y\n"],"b":{"c":false},"n":1000000}"#
        let v = JSONValue(data: Data(text.utf8))!
        XCTAssertEqual(v["a"]?.array?.count, 6)
        XCTAssertEqual(v["a"]?.array?[3], .bool(true))          // a boolean stays a boolean, not the number 1
        XCTAssertEqual(v["a"]?.array?[0], .number(1))
        XCTAssertEqual(v["a"]?.array?[2].double, -300)
        XCTAssertEqual(v["b"]?["c"]?.bool, false)
        XCTAssertEqual(JSONValue(data: v.data), v)
        // Whole numbers print without a fraction, others as the shortest text that reads back the same.
        XCTAssertEqual(JSONValue.array([.number(5), .number(0.1), .number(-2.5), .number(1e20), .number(.infinity)]).text, "[5,0.1,-2.5,1e+20,null]")
        XCTAssertEqual(JSONValue.string("tab\tquote\"back\\").text, #""tab\tquote\"back\\""#)
        XCTAssertEqual(JSONValue.rounded(1012.23456, 2), .number(1012.23))
        XCTAssertEqual(JSONValue.string("12.5").double, 12.5)   // an agent that quotes a number is still understood
        XCTAssertNil(JSONValue(data: Data("{oops".utf8)))
    }

    func testProtocol() throws {
        let s = server(AgentFileHost(project: Project(name: "T")))
        func send(_ text: String) -> JSONValue? { s.handle(Data(text.utf8)).flatMap { JSONValue(data: $0) } }

        // A version this server knows is agreed; one it does not know gets the one it prefers.
        let hello = try XCTUnwrap(send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#))
        XCTAssertEqual(hello["result"]?["protocolVersion"]?.string, "2025-03-26")
        XCTAssertEqual(hello["result"]?["serverInfo"]?["name"]?.string, "civil-studio")
        XCTAssertNotNil(hello["result"]?["capabilities"]?["tools"])
        XCTAssertTrue(hello["result"]?["instructions"]?.string?.contains("place_pdf") ?? false)
        XCTAssertEqual(send(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)?["result"]?["protocolVersion"]?.string, MCPServer.preferredVersion)

        // Notifications get no answer; ping gets an empty one; an unknown method an error.
        XCTAssertNil(s.handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)))
        XCTAssertEqual(send(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#)?["result"], .object([:]))
        XCTAssertEqual(send(#"{"jsonrpc":"2.0","id":4,"method":"nope"}"#)?["error"]?["code"]?.int, -32601)
        XCTAssertEqual(send("not json")?["error"]?["code"]?.int, -32700)

        // The tool list: every tool has a name, a description and an object schema.
        let tools = try XCTUnwrap(send(#"{"jsonrpc":"2.0","id":5,"method":"tools/list"}"#)?["result"]?["tools"]?.array)
        let names = tools.compactMap { $0["name"]?.string }
        for wanted in ["get_drawing", "set_unit", "add_points", "create_surface", "sample_surface", "create_pipe_network", "add_structures", "add_pipes", "get_pipe_network",
                       "pdf_info", "pdf_render", "pdf_text", "pdf_linework", "pdf_crossings", "place_pdf", "import_pdf_linework", "run_command", "render_plan", "undo"] {
            XCTAssertTrue(names.contains(wanted), "no \(wanted) tool")
        }
        XCTAssertEqual(Set(names).count, names.count)
        for t in tools {
            XCTAssertEqual(t["inputSchema"]?["type"]?.string, "object", t["name"]?.string ?? "")
            XCTAssertGreaterThan(t["description"]?.string?.count ?? 0, 40)
        }
        XCTAssertEqual(tools.first { $0["name"]?.string == "get_drawing" }?["annotations"]?["readOnlyHint"]?.bool, true)
        XCTAssertEqual(tools.first { $0["name"]?.string == "add_points" }?["annotations"]?["readOnlyHint"]?.bool, false)

        // A tool that does not exist is a protocol error; a tool that fails says why in its result.
        XCTAssertEqual(send(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"fly"}}"#)?["error"]?["code"]?.int, -32602)
        let failed = call(s, "create_surface", ["name": "EG"])
        XCTAssertTrue(failed.isError)
        XCTAssertTrue(failed.text.contains("Say what to build the surface from"), failed.text)

        // A batch gets a batch back, without the notification.
        let batch = try XCTUnwrap(send(#"[{"jsonrpc":"2.0","id":8,"method":"ping"},{"jsonrpc":"2.0","method":"notifications/initialized"},{"jsonrpc":"2.0","id":9,"method":"ping"}]"#)?.array)
        XCTAssertEqual(batch.compactMap { $0["id"]?.int }, [8, 9])

        // The app's own tools say what they need when there is no app behind the connector.
        XCTAssertTrue(call(s, "render_plan").text.contains("needs the drawing open in Civil Studio Desktop"))
        XCTAssertTrue(call(s, "run_command", ["lines": ["LINE"]]).isError)

        // Every call is reported to whoever is listening (the app's activity list).
        var seen: [String] = []
        s.onCall = { tool, _, result in seen.append("\(tool):\(result.isError)") }
        call(s, "get_drawing"); call(s, "undo")
        XCTAssertEqual(seen, ["get_drawing:false", "undo:true"])
    }

    func testBridgeAnswersTheToolListWithoutTheApp() {
        let s = server(MCPBridge.OfflineHost())
        let tools = JSONValue(data: s.handle(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8))!)?["result"]?["tools"]?.array
        XCTAssertGreaterThan(tools?.count ?? 0, 20)
        let r = call(s, "get_drawing")
        XCTAssertTrue(r.isError)
        XCTAssertEqual(r.text, MCPBridge.offline)
    }

    func testConnectorInfoIsPrivate() throws {
        let path = NSTemporaryDirectory() + "agent-info-\(UUID().uuidString).json"
        setenv("CIVILSTUDIO_AGENT_INFO", path, 1)
        defer { unsetenv("CIVILSTUDIO_AGENT_INFO"); try? FileManager.default.removeItem(atPath: path) }
        XCTAssertNil(AgentConnectorInfo.read())
        let info = AgentConnectorInfo(port: 47821, token: "abc", pid: 42)
        try info.write()
        XCTAssertEqual(AgentConnectorInfo.read(), info)
        XCTAssertEqual(info.url.absoluteString, "http://127.0.0.1:47821/mcp")
        // Only the user can read the file that holds the token.
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777, 0o600)
    }

    // MARK: Points and surfaces

    func testPointsAndSurfaceTools() throws {
        let host = AgentFileHost(project: Project(name: "Job"))
        let s = server(host)
        XCTAssertTrue(call(s, "set_unit", ["unit": "feet"]).text.contains("now in feet"))
        XCTAssertEqual(host.project.linearUnit, .foot)
        XCTAssertEqual(host.project.pipeCatalog, .stock(metric: false))      // the stock catalog follows the unit

        // Points as lists or as objects; the description is whatever follows the numbers.
        let added = call(s, "add_points", ["group": "EG", "points": [[0, 0, 100, "GND"], [100, 0, 101], ["x": 100, "y": 80, "z": 103], ["easting": 0, "northing": 80, "elevation": 102, "description": "FL"], [50, 40, 104.5, "HP"]]])
        XCTAssertEqual(added.text, "Added 5 points, numbers 1 to 5, in point group \"EG\".")
        XCTAssertEqual(host.project.points.map(\.rawDescription), ["GND", "", "", "FL", "HP"])
        XCTAssertEqual(host.project.points[3].location, Point3D(x: 0, y: 80, z: 102))
        XCTAssertTrue(call(s, "add_points", ["points": [[1, 2]]]).isError)

        let built = json(s, "create_surface", ["name": "EG", "point_groups": ["EG"]])
        XCTAssertEqual(built["triangles"]?.int, 4)
        XCTAssertEqual(built["lowest"]?.double, 100); XCTAssertEqual(built["highest"]?.double, 104.5)
        let read = json(s, "sample_surface", ["points": [[50, 40], [25, 20], [500, 500]]])
        XCTAssertEqual(read["elevations"]?.array, [.number(104.5), .number(102.25), .null])

        // Contours: flat polylines on a layer, each at its elevation; and a breakline with its own elevations.
        call(s, "add_polylines", ["layer": "Contours", "polylines": [["vertices": [[0, 100], [100, 100]], "elevation": 110], ["vertices": [[0, 120], [100, 120]], "elevation": 112]]])
        XCTAssertEqual(host.project.entities.map(\.elevation), [110, 112])
        XCTAssertTrue(call(s, "add_breaklines", ["lines": [["name": "Curb", "vertices": [[0, 90, 105], [100, 90, 106]]]]]).text.contains("Curb"))
        let second = json(s, "create_surface", ["name": "FG", "contour_layers": ["Contours"], "breaklines": ["*"], "all_points": true])
        XCTAssertEqual(second["highest"]?.double, 112)
        XCTAssertEqual(second["built_from"]?.array?.count, 3)
        XCTAssertEqual(json(s, "sample_surface", ["surface": "FG", "points": [[50, 110]]])["elevations"]?.array?.first?.double ?? 0, 111, accuracy: 1e-6)

        // The same name again makes a new surface unless it is to be replaced.
        XCTAssertEqual(json(s, "create_surface", ["name": "FG", "all_points": true])["name"]?.string, "FG (1)")
        XCTAssertEqual(json(s, "create_surface", ["name": "FG", "all_points": true, "replace": true])["name"]?.string, "FG")
        XCTAssertEqual(host.project.surfaces.map(\.name), ["EG", "FG", "FG (1)"])
        XCTAssertEqual(json(s, "get_drawing")["surfaces"]?.array?.count, 3)

        XCTAssertTrue(call(s, "delete_objects", ["surfaces": ["FG (1)"], "points": [5], "layers": ["Contours"]]).text.contains("Deleted"))
        XCTAssertEqual(host.project.surfaces.count, 2); XCTAssertEqual(host.project.points.count, 4); XCTAssertTrue(host.project.entities.isEmpty)
        XCTAssertEqual(json(s, "list_points", ["group": "EG"])["total"]?.int, 4)
    }

    func testPointGroupsAreMadeAndChanged() throws {
        let host = AgentFileHost(project: Project(name: "Job"))
        let s = server(host)
        call(s, "add_points", ["points": [[0, 0, 100, "TC 1"], [10, 0, 100.2, "TC 2"], [10, 10, 100.5, "EP"], [0, 10, 100.4, "EP"], [5, 5, 100.3, "CB"]]])
        // Made with a description to look for and two points by number.
        let made = json(s, "set_point_group", ["name": "Curb", "description": "TC*", "add": [3, 5]])
        XCTAssertEqual(made["made"]?.bool, true)
        XCTAssertEqual(made["points"]?.int, 4)
        XCTAssertEqual(made["added"]?.int, 4)
        XCTAssertEqual(json(s, "list_points", ["group": "curb"])["total"]?.int, 4)
        XCTAssertEqual(json(s, "get_drawing", [:])["point_groups"]?.array?.first { $0["name"]?.string == "Curb" }?["description"]?.string, "TC*")
        // One comes out by number; one that is in by its description stays, and the reply says so.
        let changed = json(s, "set_point_group", ["name": "Curb", "remove": [1, 3]])
        XCTAssertEqual(changed["made"]?.bool, false)
        XCTAssertEqual(changed["removed"]?.int, 1)
        XCTAssertEqual(changed["points"]?.int, 3)
        XCTAssertEqual(changed["still_in_by_description"]?.array?.compactMap(\.int), [1])
        XCTAssertEqual(host.project.pointGroups.first { $0.name == "Curb" }?.explicitPointNumbers, [5])
        // Renamed, the description dropped: only the point by number is left.
        let renamed = json(s, "set_point_group", ["name": "curb", "rename": "Basins", "description": ""])
        XCTAssertEqual(renamed["group"]?.string, "Basins")
        XCTAssertEqual(renamed["points"]?.int, 1)
        // What cannot be done is refused, and nothing changes.
        XCTAssertTrue(call(s, "set_point_group", ["name": "Basins", "add": [99]]).isError)
        XCTAssertTrue(call(s, "set_point_group", ["name": "Basins", "add": [2], "remove": [2]]).isError)
        XCTAssertTrue(call(s, "set_point_group", ["name": "_All Points", "add": [2]]).isError)
        XCTAssertEqual(json(s, "list_points", ["group": "Basins"])["total"]?.int, 1)
    }

    func testFileHostSavesEveryChange() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agent-\(UUID().uuidString).civil")
        defer { try? FileManager.default.removeItem(at: url) }
        let host = AgentFileHost(project: Project(name: "Saved"), url: url)
        call(server(host), "add_points", ["points": [[1, 2, 3, "A"]]])
        XCTAssertNil(host.saveError)
        let back = try ProjectCodec.decode(try Data(contentsOf: url))
        XCTAssertEqual(back.points.map(\.location), [Point3D(x: 1, y: 2, z: 3)])
    }

    // MARK: Pipe networks

    func testPipeAndStructureTypesAreFoundFromPlanLabels() throws {
        var p = Project(name: "T")
        p.setLinearUnit(.foot)
        XCTAssertEqual(try AgentToolbox.pipeType("18\" Storm RCP", in: p).name, "18\" Storm RCP")
        XCTAssertEqual(try AgentToolbox.pipeType("18 RCP", in: p).name, "18\" Storm RCP")
        XCTAssertEqual(try AgentToolbox.pipeType("8 in PVC sanitary", in: p).name, "8\" Sanitary PVC SDR35")
        XCTAssertEqual(try AgentToolbox.pipeType("12\" HDPE", in: p).name, "12\" Storm HDPE")
        XCTAssertThrowsError(try AgentToolbox.pipeType("450 mm RCP", in: p)) { XCTAssertTrue("\($0)".contains("Storm RCP: 12\"")) }
        XCTAssertEqual(try AgentToolbox.structureType("MH", in: p).category, .manhole)
        XCTAssertEqual(try AgentToolbox.structureType("48\" MANHOLE", in: p).category, .manhole)
        XCTAssertEqual(try AgentToolbox.structureType("catch basin", in: p).category, .catchBasin)
        XCTAssertEqual(try AgentToolbox.structureType("CB-3", in: p).category, .catchBasin)
        XCTAssertEqual(try AgentToolbox.structureType("Headwall", in: p).category, .headwall)
        XCTAssertThrowsError(try AgentToolbox.structureType("gazebo", in: p))
    }

    func testPipeNetworkToolsAndTheirChecks() throws {
        var p = Project(name: "Job")
        p.setLinearUnit(.foot)
        let host = AgentFileHost(project: p)
        let s = server(host)
        // Flat ground at 100, falling to 96 at the east end.
        call(s, "add_points", ["group": "EG", "points": [[0, -50, 100], [0, 50, 100], [200, -50, 100], [200, 50, 100], [300, -50, 96], [300, 50, 96]]])
        call(s, "create_surface", ["name": "EG", "point_groups": ["EG"]])
        XCTAssertTrue(call(s, "create_pipe_network", ["name": "Storm", "surface": "EG", "cover": 3]).text.contains("under surface EG"))

        // A rim not given comes from the ground; a name used twice is refused.
        let placed = call(s, "add_structures", ["structures": [["name": "CB-1", "type": "catch basin", "x": 0, "y": 0], ["name": "MH-1", "type": "MH", "x": 100, "y": 0, "rim": 100.2],
                                                              ["name": "MH-2", "type": "manhole", "x": 200, "y": 0, "sump": 90], ["name": "HW-1", "type": "headwall", "x": 300, "y": 0]]])
        XCTAssertTrue(placed.text.contains("CB-1 rim 100.00 from the ground"), placed.text)
        XCTAssertTrue(call(s, "add_structures", ["structures": [["name": "cb-1", "type": "catch basin", "x": 5, "y": 5]]]).isError)
        let network = host.project.pipeNetworks[0]
        XCTAssertEqual(network.structures.map(\.rimElevation), [100, 100.2, 100, 96])
        XCTAssertEqual(network.structures[2].sumpOverride, 90)

        // Both inverts; one invert and a slope; no invert (laid under the cover); a bend on the way.
        let laid = call(s, "add_pipes", ["pipes": [["name": "P-1", "type": "12 RCP", "from": "CB-1", "to": "MH-1", "invert_start": 95, "invert_end": 94],
                                                   ["name": "P-2", "type": "15 RCP", "from": "MH-1", "to": "MH-2", "invert_start": 93.9, "slope": 1.0, "via": [[150, 10]]],
                                                   ["name": "P-3", "type": "18 RCP", "from": "MH-2", "to": "HW-1"]]])
        XCTAssertFalse(laid.isError, laid.text)
        XCTAssertTrue(laid.text.contains("P-3 had no inverts given"), laid.text)
        let runs = host.project.pipeNetworks[0].runs
        XCTAssertEqual(runs[0].points.map(\.z), [95, 94])
        XCTAssertEqual(runs[1].points.count, 3)
        XCTAssertEqual(runs[1].points[2].z, 93.9 - 0.01 * runs[1].length, accuracy: 1e-9)       // 1 % over the bent length
        XCTAssertEqual(runs[1].points[1].z, 93.9 - 0.01 * runs[1].points[0].plan.distance(to: runs[1].points[1].plan), accuracy: 1e-9)
        XCTAssertTrue(call(s, "add_pipes", ["pipes": [["type": "12 RCP", "from": "CB-1", "to": "CB-9"]]]).text.contains("no structure called \"CB-9\""))

        // A sound network has nothing to report, and the headwall end is not held to the cover.
        let report = json(s, "get_pipe_network")
        XCTAssertEqual(report["pipes"]?.array?.first?["slope_percent"]?.double ?? 0, 1.0, accuracy: 1e-6)
        XCTAssertEqual(report["pipes"]?.array?.first?["from"]?.string, "CB-1")
        XCTAssertEqual(report["structures"]?.array?[1]["pipes"]?.array?.count, 2)
        XCTAssertEqual(report["problems"]?.array?.compactMap(\.string).filter { !$0.hasPrefix("MH-2: P-2 comes in") && !$0.hasPrefix("P-3") }, [], "\(report["problems"]?.text ?? "")")

        // What looks wrong is said: uphill, out of the ground, on no structure, a rim off the ground, a structure alone.
        call(s, "add_pipes", ["pipes": [["name": "UP", "type": "12 RCP", "vertices": [[0, 30, 94], [100, 30, 95]]], ["name": "HIGH", "type": "12 RCP", "vertices": [[0, 40, 99.8], [100, 40, 99.5]]]]])
        call(s, "add_structures", ["structures": [["name": "MH-9", "type": "manhole", "x": 50, "y": -40, "rim": 104]]])
        let problems = (json(s, "get_pipe_network")["problems"]?.array ?? []).compactMap(\.string)
        XCTAssertTrue(problems.contains { $0.hasPrefix("UP runs uphill") }, "\(problems)")
        XCTAssertTrue(problems.contains { $0.hasPrefix("UP starts at no structure") })
        XCTAssertTrue(problems.contains { $0.hasPrefix("HIGH: only") && $0.contains("out of the ground") })
        XCTAssertTrue(problems.contains { $0.hasPrefix("MH-9: rim 104.00 is 4.00 above the ground") })
        XCTAssertTrue(problems.contains("MH-9 has no pipe."))

        XCTAssertEqual(call(s, "remove_from_network", ["pipes": ["UP", "high"], "structures": ["MH-9"]]).text, "Removed 2 pipes and 1 structure.")
        XCTAssertEqual(host.project.pipeNetworks[0].runs.count, 3)
        XCTAssertEqual(json(s, "list_catalog", ["service": "storm"])["pipe_types"]?.array?.count, 15)
    }

    // MARK: PDF

    /// A small plan sheet: three brown contours (the first labelled on the line, the second broken for its
    /// label, the third unlabelled), a spot elevation, a dashed boundary, a blue pipe, a table row.
    func makeSheet() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sheet-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 800, height: 600)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 9, angle: CGFloat = 0) {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: angle); ctx.textPosition = .zero; CTLineDraw(line, ctx); ctx.restoreGState()
        }
        func stroke(_ points: [CGPoint]) { ctx.move(to: points[0]); for p in points.dropFirst() { ctx.addLine(to: p) }; ctx.strokePath() }
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [10, 4])
        ctx.stroke(CGRect(x: 100, y: 100, width: 600, height: 400))
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setStrokeColor(CGColor(red: 0.6, green: 0.3, blue: 0.1, alpha: 1)); ctx.setLineWidth(0.5)
        stroke([CGPoint(x: 100, y: 200), CGPoint(x: 400, y: 210), CGPoint(x: 700, y: 200)])          // 100: label written on the line
        text("100", 240, 201)
        stroke([CGPoint(x: 100, y: 300), CGPoint(x: 370, y: 300)])                                   // 102: broken for its label
        stroke([CGPoint(x: 430, y: 300), CGPoint(x: 700, y: 300)])
        text("102", 392, 297)
        stroke([CGPoint(x: 100, y: 250), CGPoint(x: 700, y: 250)])                                   // 101: no label
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); ctx.setLineWidth(0.6)
        stroke([CGPoint(x: 497, y: 397), CGPoint(x: 503, y: 403)]); stroke([CGPoint(x: 497, y: 403), CGPoint(x: 503, y: 397)])
        text("103.45", 506, 402, size: 7)                                                            // a spot elevation beside its cross
        text("101.2", 300, 262, size: 7)                                                             // a number near the 101 contour that is not its label
        ctx.setStrokeColor(CGColor(red: 0, green: 0.2, blue: 0.8, alpha: 1)); ctx.setLineWidth(2)
        stroke([CGPoint(x: 150, y: 450), CGPoint(x: 650, y: 150)])
        text("MH-1", 120, 60); text("48\" MANHOLE", 200, 60); text("5110.00", 320, 60); text("1009.31", 420, 60)
        text("SCALE: 1\" = 20'", 600, 40, size: 11)
        ctx.endPDFPage(); ctx.closePDF()
        return url
    }

    func testPDFToolsReadPlaceAndImport() throws {
        let sheet = try makeSheet()
        defer { try? FileManager.default.removeItem(at: sheet) }
        var p = Project(name: "Job")
        p.setLinearUnit(.foot)
        let host = AgentFileHost(project: p)
        let s = server(host)
        let file: JSONValue = .string(sheet.path)

        let info = json(s, "pdf_info", ["path": file])
        XCTAssertEqual(info["page_count"]?.int, 1)
        XCTAssertEqual(info["pages"]?.array?.first?["width"]?.double, 800)
        XCTAssertTrue(call(s, "pdf_info", ["path": "/nowhere/plan.pdf"]).text.contains("There is no file"))
        let picture = call(s, "pdf_render", ["path": file, "region": [450, 350, 600, 450], "width": 600])
        XCTAssertEqual(picture.images, 1)

        // Text comes out whole with its place: a table row is its cells, a label is where it is written.
        let rows = json(s, "pdf_text", ["path": file, "marks": true])["text"]?.array ?? []
        func row(_ text: String) -> [JSONValue]? { rows.first { $0.array?.first?.string == text }?.array }
        for cell in ["MH-1", "48\" MANHOLE", "5110.00", "1009.31", "100", "102", "103.45", "SCALE: 1\" = 20'"] { XCTAssertNotNil(row(cell), "no text \"\(cell)\" in \(rows.map { $0.array?.first?.string ?? "" })") }
        let spot = try XCTUnwrap(row("103.45"))
        XCTAssertEqual(spot[1].double ?? 0, 518, accuracy: 6)                    // the number's own middle
        XCTAssertEqual(spot[5].array?.compactMap(\.double) ?? [], [500, 400])    // the cross it sits beside: where the point is
        XCTAssertEqual(row("48\" MANHOLE")?[5], .null)
        XCTAssertEqual(json(s, "pdf_text", ["path": file, "numbers_only": true])["matching"]?.int, 6)
        XCTAssertEqual(json(s, "pdf_text", ["path": file, "contains": "manhole"])["matching"]?.int, 1)

        // The kinds of line, by colour and width.
        let kinds = json(s, "pdf_linework", ["path": file])["kinds_of_line"]?.array ?? []
        let brown = try XCTUnwrap(kinds.first { $0["stroke"]?.string == "#994d1a" })
        XCTAssertEqual(brown["paths"]?.int, 4); XCTAssertEqual(brown["width"]?.double, 0.5); XCTAssertEqual(brown["dashed"]?.bool, false)
        XCTAssertNotNil(kinds.first { $0["stroke"]?.string == "#0033cc" && $0["width"]?.double == 2 })
        XCTAssertNotNil(kinds.first { $0["stroke"]?.string == "#000000" && $0["dashed"]?.bool == true })

        // A cut across the contours: in order, with the labels that are labels (not the 101.2 beside the middle line).
        let cut = json(s, "pdf_crossings", ["path": file, "stroke": "#994d1a", "from": [400, 150], "to": [400, 350]])["crossed"]?.array ?? []
        XCTAssertEqual(cut.count, 2)                                              // the cut runs through the gap in the 102 contour
        XCTAssertEqual(cut.first?["label"]?.double, 100)
        XCTAssertNil(cut.last?["label"])
        let across = json(s, "pdf_crossings", ["path": file, "stroke": "#994d1a", "from": [250, 150], "to": [250, 350]])["crossed"]?.array ?? []
        XCTAssertEqual(across.map { $0["label"]?.double }, [100, nil, 102])
        let middle = try XCTUnwrap(across[1]["id"]?.int)

        // Not placed yet: nothing can be imported, and drawing coordinates are refused.
        XCTAssertTrue(call(s, "import_pdf_linework", ["path": file, "layer": "C", "stroke": "#994d1a"]).text.contains("Place the sheet first"))
        XCTAssertTrue(call(s, "pdf_text", ["path": file, "coordinates": "drawing"]).isError)

        // Placed by two corners of the boundary at 1 in = 20 ft: 600 points are 166.67 ft.
        let where_ = call(s, "place_pdf", ["path": file, "page_points": [[100, 100], [700, 500]], "drawing_points": [[5000, 5000], [5166.6667, 5111.1111]]])
        XCTAssertTrue(where_.text.contains("1 in on the page = 20.000 feet"), where_.text)
        XCTAssertEqual(host.project.pdfUnderlays.count, 1)
        let placedSpot = try XCTUnwrap((json(s, "pdf_text", ["path": file, "contains": "103.45", "marks": true])["text"]?.array?.first?.array)?[5].array?.compactMap(\.double))
        XCTAssertEqual(placedSpot[0], 5000 + 400 / 3.6, accuracy: 0.01); XCTAssertEqual(placedSpot[1], 5000 + 300 / 3.6, accuracy: 0.01)
        call(s, "place_pdf", ["path": file, "page_points": [[100, 100], [700, 500]], "drawing_points": [[5000, 5000], [5166.6667, 5111.1111]]])
        XCTAssertEqual(host.project.pdfUnderlays.count, 1)                        // placing again re-places

        // Contours come in at their labels; the broken one gets its label on both pieces; the unlabelled one is listed.
        let first = json(s, "import_pdf_linework", ["path": file, "layer": "Try", "stroke": "#994d1a", "elevations": "labels"])
        XCTAssertEqual(first["drawn"]?.int, 3)
        XCTAssertEqual(first["left_out_no_elevation"]?.array?.first?["id"]?.int, middle)
        call(s, "delete_objects", ["layers": ["Try"]])
        let all = json(s, "import_pdf_linework", ["path": file, "layer": "EG Contours", "stroke": "#994d1a", "elevations": "labels", "more_elevations": .object([String(middle): 101])])
        XCTAssertEqual(all["drawn"]?.int, 4)
        XCTAssertNil(all["left_out_no_elevation"])
        XCTAssertEqual(host.project.entities.map(\.elevation).sorted(), [100, 101, 102, 102])
        XCTAssertTrue(host.project.entities.allSatisfy { $0.layer == "EG Contours" })
        // In drawing coordinates: the 100 contour starts at the boundary's west side, 100 points up the page.
        let lowest = try XCTUnwrap(host.project.entities.first { $0.elevation == 100 })
        guard case .polyline(let vertices, _) = lowest.geometry else { return XCTFail("not a polyline") }
        XCTAssertEqual(vertices.first?.point.x ?? 0, 5000, accuracy: 0.01); XCTAssertEqual(vertices.first?.point.y ?? 0, 5000 + 100 / 3.6, accuracy: 0.01)

        // And a surface builds from them.
        let built = json(s, "create_surface", ["name": "EG", "contour_layers": ["EG Contours"]])
        XCTAssertEqual(built["lowest"]?.double, 100); XCTAssertEqual(built["highest"]?.double, 102)
        // Between the 100 and 101 contours the ground is between 100 and 101.
        let between: JSONValue = [.number(5000 + 300 / 3.6), .number(5000 + 125 / 3.6)]
        let z = json(s, "sample_surface", ["points": [between]])["elevations"]?.array?.first?.double ?? 0
        XCTAssertGreaterThan(z, 100.2); XCTAssertLessThan(z, 100.8)
    }

    func testContourLabelRules() {
        XCTAssertEqual(AgentToolbox.number("1,012.5"), 1012.5)
        XCTAssertEqual(AgentToolbox.number("98.40'"), 98.4)
        XCTAssertNil(AgentToolbox.number("MH-1"))
        XCTAssertNil(AgentToolbox.number("12\" RCP"))
        let line = PDFPath(id: 0, points: [Point2D(x: 0, y: 0), Point2D(x: 100, y: 0)], closed: false, stroke: "#000000", fill: nil, lineWidth: 1, dashed: false)
        func label(_ text: String, _ x: Double, _ y: Double) -> PDFTextItem {
            PDFTextItem(text: text, center: Point2D(x: x, y: y), bounds: Bounds2D(minX: x - 8, minY: y - 4, maxX: x + 8, maxY: y + 4), height: 8, angle: 0)
        }
        // A whole number on the line is its label; a number with decimals is not, unless any multiple is allowed.
        XCTAssertEqual(AgentToolbox.labelled([line], texts: [label("105", 50, 3)], reach: 10, multiple: nil, region: nil).elevation, [0: 105])
        XCTAssertEqual(AgentToolbox.labelled([line], texts: [label("105.50", 50, 3)], reach: 10, multiple: nil, region: nil).elevation, [:])
        XCTAssertEqual(AgentToolbox.labelled([line], texts: [label("105.50", 50, 3)], reach: 10, multiple: 0.5, region: nil).elevation, [0: 105.5])
        XCTAssertEqual(AgentToolbox.labelled([line], texts: [label("105", 50, 30)], reach: 10, multiple: nil, region: nil).elevation, [:])          // too far
        // Two different numbers on one line: it gets neither.
        let two = AgentToolbox.labelled([line], texts: [label("105", 30, 2), label("110", 70, 2)], reach: 10, multiple: nil, region: nil)
        XCTAssertEqual(two.elevation, [:]); XCTAssertEqual(two.conflicts, [0])
        // A piece with no label takes the elevation of the piece it carries on from, but not of a line beside it.
        let next = PDFPath(id: 1, points: [Point2D(x: 130, y: 0), Point2D(x: 200, y: 2)], closed: false, stroke: "#000000", fill: nil, lineWidth: 1, dashed: false)
        let beside = PDFPath(id: 2, points: [Point2D(x: 0, y: 20), Point2D(x: 100, y: 20)], closed: false, stroke: "#000000", fill: nil, lineWidth: 1, dashed: false)
        var elevation = [0: 105.0]
        AgentToolbox.joinPieces([line, next, beside], elevation: &elevation, reach: 40)
        XCTAssertEqual(elevation, [0: 105, 1: 105])
    }
}
