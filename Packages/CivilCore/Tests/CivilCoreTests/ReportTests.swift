import XCTest
@testable import CivilCore

final class ReportTests: XCTestCase {
    func testVolumeUnits() throws {
        // The usual unit: cubic yards for feet, cubic metres for metres.
        XCTAssertEqual(VolumeUnit.standard(for: .foot), .cubicYard)
        XCTAssertEqual(VolumeUnit.standard(for: .usSurveyFoot), .cubicYard)
        XCTAssertEqual(VolumeUnit.standard(for: .meter), .cubicMeter)
        // Conversions from the drawing's units cubed.
        XCTAssertEqual(VolumeUnit.cubicYard.factor(from: .foot), 1.0 / 27)
        XCTAssertEqual(VolumeUnit.cubicFoot.factor(from: .foot), 1)
        XCTAssertEqual(VolumeUnit.cubicMeter.factor(from: .foot), 0.028316846592, accuracy: 1e-12)
        XCTAssertEqual(VolumeUnit.cubicMeter.factor(from: .meter), 1)
        XCTAssertEqual(VolumeUnit.cubicYard.factor(from: .meter), 1.3079506193, accuracy: 1e-9)
        XCTAssertEqual(VolumeUnit.cubicFoot.factor(from: .meter), 35.3146667215, accuracy: 1e-9)
        XCTAssertEqual(VolumeUnit.cubicYard.factor(from: .usSurveyFoot), 1.0 / 27)

        // One setting on the drawing, which follows the linear unit until one is chosen.
        var p = Project(name: "Job", linearUnit: .foot)
        XCTAssertEqual(p.volumeUnit, .cubicYard)
        XCTAssertEqual(p.volumes.string(2700), "100.0 yd³")
        XCTAssertEqual(p.volumes.string(1_234_567.8 * 27, decimals: 2), "1,234,567.80 yd³")
        p.volumeUnit = .cubicFoot
        XCTAssertEqual(p.volumes.string(2700), "2,700.0 ft³")
        XCTAssertEqual(p.volumeUnitChoice, .cubicFoot)
        p.volumeUnit = .cubicYard
        XCTAssertNil(p.volumeUnitChoice)                 // the usual unit is not a choice: it keeps following the linear unit
        p.setLinearUnit(.meter)
        XCTAssertEqual(p.volumeUnit, .cubicMeter)
        XCTAssertEqual(p.volumes.string(-12.345, decimals: 2), "-12.35 m³")
        XCTAssertEqual(VolumeFormat.grouped(-0.04, decimals: 1), "0.0")
        XCTAssertEqual(VolumeFormat.grouped(999.96, decimals: 1), "1,000.0")

        // The choice is saved with the drawing, and a drawing saved before there was one opens with the usual unit.
        p.volumeUnit = .cubicYard
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.volumeUnit, .cubicYard); XCTAssertEqual(back.volumeUnitChoice, .cubicYard)
        XCTAssertEqual(try ProjectCodec.decode(try ProjectCodec.encode(Project(name: "Old", linearUnit: .foot))).volumeUnit, .cubicYard)

        // Costs and weights stay per cubic yard (or metre) whatever volumes are shown in.
        var foot = Project(name: "Q", linearUnit: .foot)
        foot.volumeUnit = .cubicFoot
        let q = foot.quantities
        XCTAssertEqual(q.reported(27), 27); XCTAssertEqual(q.reportedLabel, "ft³")
        XCTAssertEqual(q.volume(27), 1); XCTAssertEqual(q.volumeLabel, "yd³")
        XCTAssertEqual(q.tons(27, unitWeight: 1.5), 1.5)
    }

    func testReportFromCSVAndBack() {
        let csv = "Trench materials — Storm (Standard)\n\nRuns\nRun,Pipe type,Length (ft)\n\"P-1\",\"12\"\" Storm RCP\",46.10\nP-2,\"15\"\" Storm RCP\",50.00\n\nName,Floor A\nFF,32.5\nNote,\"Scanner noise, mostly\"\n\nStructures\nType,Category,Count\n\"24×24 catch basin, 20\"\" grate\",Catch Basin,6\n\"  20\"\" grate (Cast iron)\",,6\nTotal,,6\n"
        let d = ReportDocument(csv: csv, title: "Trench Materials Report", drawing: "Job")
        XCTAssertEqual(d.tables.count, 2)
        XCTAssertEqual(d.tables[0].heading, "Runs")
        XCTAssertEqual(d.tables[0].columns, ["Run", "Pipe type", "Length (ft)"])
        XCTAssertEqual(d.tables[0].rows, [["P-1", "12\" Storm RCP", "46.10"], ["P-2", "15\" Storm RCP", "50.00"]])          // an inch mark does not split a cell
        XCTAssertEqual(d.tables[1].rows[0], ["24×24 catch basin, 20\" grate", "Catch Basin", "6"])
        XCTAssertEqual(d.tables[1].rows[1][0], "  20\" grate (Cast iron)")                                                 // the indent of a part is kept
        XCTAssertEqual(d.facts.map(\.label), ["Name", "FF"]); XCTAssertEqual(d.facts.map(\.value), ["Floor A", "32.5"])
        XCTAssertEqual(d.notes, ["Trench materials — Storm (Standard)", "Scanner noise, mostly"])
        XCTAssertEqual(d.fileName, "Job - Trench Materials Report")
        // Written out again and read back, it is the same report.
        let again = ReportDocument(csv: d.csv, title: d.title, drawing: "Job")
        XCTAssertEqual(again.tables.map(\.rows), d.tables.map(\.rows))
        XCTAssertTrue(d.text.contains("P-1 | 12\" Storm RCP | 46.10"))
        XCTAssertEqual(csvField("18\" RCP"), "\"18\"\" RCP\""); XCTAssertEqual(csvField("plain"), "plain")
    }

    /// Two flat surfaces a foot apart over 100 ft by 54 ft: 5,400 cubic feet, 200 cubic yards.
    func slab() -> (project: Project, base: TinSurface, top: TinSurface) {
        var p = Project(name: "Pad", linearUnit: .foot)
        func flat(_ name: String, _ z: Double) -> TinSurface {
            let mesh = DelaunayTriangulator.triangulate([Point3D(x: 0, y: 0, z: z), Point3D(x: 100, y: 0, z: z), Point3D(x: 100, y: 54, z: z), Point3D(x: 0, y: 54, z: z)])
            return TinSurface(name: name, vertices: mesh.vertices, triangles: mesh.triangles)
        }
        let base = flat("EG", 100), top = flat("FG", 101)
        p.surfaces = [base, top]
        return (p, base, top)
    }

    func testVolumeReportFollowsTheDrawingsUnit() throws {
        var (p, base, top) = slab()
        let result = try XCTUnwrap(VolumeCalculator.gridVolume(base: base, comparison: top))
        XCTAssertEqual(result.fill, 5400, accuracy: 60)
        let yards = ReportDocument.volumes(base: base, comparison: top, result: result, project: p)
        XCTAssertEqual(yards.title, "Volume Report"); XCTAssertEqual(yards.subtitle, "EG to FG")
        let fill = try XCTUnwrap(yards.facts.first { $0.label == "Fill" }?.value)
        XCTAssertTrue(fill.hasSuffix(" yd³"), fill)
        XCTAssertEqual(Double(fill.dropLast(4)) ?? 0, 200, accuracy: 3)
        XCTAssertTrue(yards.facts.first { $0.label == "Net" }?.value.hasSuffix("yd³ fill") ?? false)
        p.volumeUnit = .cubicFoot
        let feet = ReportDocument.volumes(base: base, comparison: top, result: result, project: p)
        XCTAssertTrue(feet.facts.first { $0.label == "Fill" }?.value.hasSuffix(" ft³") ?? false)
        XCTAssertTrue(feet.text.contains("Cut: 0.0 ft³"))
    }

    func testHiddenObjects() throws {
        var (p, base, top) = slab()
        let network = PipeNetwork(name: "Storm")
        p.pipeNetworks = [network]
        XCTAssertFalse(p.isHidden(base.id)); XCTAssertTrue(p.hidden.isEmpty)
        XCTAssertEqual(p.switchables.map(\.kind), ["point group", "surface", "surface", "pipe network"])

        // Switched off: kept in the drawing, remembered when it is saved.
        p.setHidden([top.id, network.id], true)
        XCTAssertTrue(p.isHidden(top.id) && p.isHidden(network.id) && !p.isHidden(base.id))
        XCTAssertEqual(p.surfaces.count, 2)
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.hidden, p.hidden); XCTAssertTrue(back.isOff(top.id))
        XCTAssertEqual(try ProjectCodec.encode(p), try ProjectCodec.encode(back))                  // written in a fixed order
        XCTAssertTrue(try ProjectCodec.decode(try ProjectCodec.encode(Project(name: "Old"))).hidden.isEmpty)
        p.setHidden([top.id], false)
        XCTAssertFalse(p.isHidden(top.id)); XCTAssertTrue(p.isHidden(network.id))

        // An object that has gone is forgotten the next time anything is switched.
        p.pipeNetworks = []
        p.setHidden([base.id], true)
        XCTAssertEqual(p.hidden.ids, [base.id])

        // By name, by kind, or everything.
        XCTAssertEqual(p.switchables(matching: "fg").map(\.id), [top.id])
        XCTAssertEqual(p.switchables(matching: "Surfaces").count, 2)
        XCTAssertEqual(p.switchables(matching: "*").count, 3)                                      // two surfaces and the group of every point
        XCTAssertEqual(p.switchables(matching: "point groups").map(\.name), ["_All Points"])
        XCTAssertTrue(p.switchables(matching: "nothing").isEmpty)

        // What is hidden does not stop it being used: volumes still come out.
        XCTAssertNotNil(VolumeCalculator.gridVolume(base: p.surfaces[0], comparison: p.surfaces[1]))

        // An agent is told.
        let server = MCPServer(name: "t", version: "1", instructions: "", tools: AgentToolbox.tools(host: AgentFileHost(project: p, url: URL(fileURLWithPath: "/tmp/none.civil"))))
        let request: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "get_drawing", "arguments": [:]]]
        let text = JSONValue(data: server.handle(request.data)!)!["result"]!["content"]?.array?.first?["text"]?.string ?? ""
        XCTAssertEqual(JSONValue(data: Data(text.utf8))?["hidden"]?.array?.first?["name"]?.string, "EG")
    }

    func testAlignmentReport() {
        let p = Project(name: "Road", linearUnit: .foot)
        let a = Alignment(name: "Main St", startingStation: 1000, pis: [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 500, y: 0), radius: 200), AlignmentPI(location: Point2D(x: 900, y: 300))])
        let g = AlignmentGeometry(alignment: a)
        let d = ReportDocument.alignment(name: a.name, geometry: g, project: p)
        XCTAssertEqual(d.title, "Alignment Report"); XCTAssertEqual(d.subtitle, "Main St")
        XCTAssertEqual(d.facts.first { $0.label == "Start station" }?.value, "10+00.00")
        XCTAssertEqual(d.tables[0].rows.count, g.entities.count)
        XCTAssertEqual(d.tables[0].rows.map { $0[1] }, ["Line", "Curve", "Line"])
        XCTAssertEqual(d.tables[0].rows[0][5], "Az 90.0000°")                         // due east
        XCTAssertEqual(d.tables[0].rows[1][4], "200.000"); XCTAssertEqual(d.tables[0].rows[1][5], "Left")
        XCTAssertEqual(d.tables[1].rows.count, g.geometryPoints().count)
    }

    #if canImport(PDFKit)
    func testReportPDF() throws {
        var d = ReportDocument(title: "Volume Report", subtitle: "EG to FG", drawing: "Pad", facts: [.init("Cut", "4,190.6 yd³"), .init("Fill", "894.3 yd³")], notes: ["Grid volume between the two surfaces."])
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("report-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try ReportPDF.write(d, to: url)
        var reader = try XCTUnwrap(PDFExtractor(url: url))
        XCTAssertEqual(reader.pageCount, 1)
        XCTAssertEqual(reader.pageSize(0)?.width, 612)                                   // upright letter
        var words = reader.text(page: 0).map(\.text)
        for wanted in ["Volume Report", "EG to FG", "Cut", "4,190.6 yd³", "894.3 yd³", "Page 1 of 1", "Civil Studio Desktop"] { XCTAssertTrue(words.contains(wanted), "\(wanted) is not on the page: \(words)") }

        // A long table runs onto more pages, each with the column names again; a wide one turns the page on its side.
        d.tables = [ReportDocument.Table(heading: "Stations", columns: ["Station", "Cut (yd³)", "Fill (yd³)"], rows: (0..<150).map { ["\($0)+00.00", "\($0 * 10).5", "3.0"] } + [["Total", "111,825.0", "450.0"]])]
        try ReportPDF.write(d, to: url)
        reader = try XCTUnwrap(PDFExtractor(url: url))
        XCTAssertGreaterThan(reader.pageCount, 2)
        for page in 0..<reader.pageCount {
            words = reader.text(page: page).map(\.text)
            XCTAssertTrue(words.contains("Station") && words.contains("Fill (yd³)"), "page \(page + 1) has no column names")
            XCTAssertTrue(words.contains("Page \(page + 1) of \(reader.pageCount)"))
        }
        XCTAssertTrue(reader.text(page: reader.pageCount - 1).contains { $0.text == "111,825.0" })
        XCTAssertTrue(reader.text(page: 0).contains { $0.text == "0+00.00" })
        d.tables = [ReportDocument.Table(columns: (1...12).map { "A fairly long column name \($0)" }, rows: [(1...12).map { "value \($0)" }])]
        try ReportPDF.write(d, to: url)
        XCTAssertEqual(try XCTUnwrap(PDFExtractor(url: url)).pageSize(0)?.width, 792)
    }

    func testAgentsGetReportsAndPDFs() throws {
        let (p, _, _) = slab()
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("reports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = AgentFileHost(project: p, url: folder.appendingPathComponent("Pad.civil"))
        let server = MCPServer(name: "t", version: "1", instructions: "", tools: AgentToolbox.tools(host: host))
        func call(_ tool: String, _ arguments: JSONValue) -> (text: String, isError: Bool) {
            let request: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
            let reply = JSONValue(data: server.handle(request.data)!)!["result"]!
            return (reply["content"]?.array?.first?["text"]?.string ?? "", reply["isError"]?.bool ?? false)
        }
        XCTAssertEqual(JSONValue(data: Data(call("get_drawing", [:]).text.utf8))?["volume_unit"]?.string, "cubic yards")

        // Text by default; a PDF and a CSV when asked, beside the drawing or where told.
        let plain = call("create_report", ["report": "volumes", "base": "EG", "comparison": "FG"])
        XCTAssertFalse(plain.isError, plain.text)
        XCTAssertTrue(plain.text.contains("yd³") && !plain.text.contains("Saved"), plain.text)
        let saved = call("create_report", ["report": "volumes", "pdf": "auto", "csv": "numbers"])
        XCTAssertTrue(saved.text.contains("Saved as a PDF: \(folder.path)/Pad - Volume Report.pdf"), saved.text)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("numbers.csv").path))
        let pdf = try XCTUnwrap(PDFExtractor(url: folder.appendingPathComponent("Pad - Volume Report.pdf")))
        XCTAssertTrue(pdf.text(page: 0).contains { $0.text.hasSuffix("yd³ fill") })

        // The unit is one setting: change it and every report follows.
        XCTAssertEqual(call("set_unit", ["volume_unit": "cubic feet"]).text, "Volumes are reported in cubic feet.")
        XCTAssertEqual(host.project.volumeUnit, .cubicFoot)
        XCTAssertTrue(call("create_report", ["report": "volumes"]).text.contains("ft³"))
        XCTAssertTrue(call("set_unit", [:]).isError)

        // What cannot be reported says why.
        XCTAssertTrue(call("create_report", ["report": "volumes", "base": "EG", "comparison": "EG"]).text.contains("the same one"))
        XCTAssertTrue(call("create_report", ["report": "takeoff"]).text.contains("no pipe network"))
        XCTAssertTrue(call("create_report", ["report": "weather"]).isError)
        XCTAssertTrue(call("create_report", ["report": "alignment"]).text.contains("no alignments"))
    }
    #endif
}
