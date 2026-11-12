import XCTest
@testable import CivilCore

final class PlanSheetTests: XCTestCase {
    func testPageAndViewportGeometry() {
        var s = PlanSheet(paper: .ansiD, center: Point2D(x: 1000, y: 2000), unitsPerInch: 40)
        XCTAssertEqual(s.pageWidth, 34); XCTAssertEqual(s.pageHeight, 22)
        let f = s.viewportFrame
        XCTAssertEqual(f.x, 0.5); XCTAssertEqual(f.width, 33)
        XCTAssertEqual(f.y, 0.5 + s.titleBlockHeight, accuracy: 1e-9)
        XCTAssertEqual(f.height, 22 - 1 - s.titleBlockHeight, accuracy: 1e-9)
        XCTAssertEqual(s.modelWidth, 33 * 40, accuracy: 1e-9)
        // North up: the corners are an axis-aligned box about the centre.
        let c = s.modelCorners
        XCTAssertEqual(c[0].x, 1000 - 660, accuracy: 1e-6); XCTAssertEqual(c[2].x, 1000 + 660, accuracy: 1e-6)
        XCTAssertEqual(c[0].y, 2000 - s.modelHeight / 2, accuracy: 1e-6)
        let p = s.pagePoint(of: s.center)
        XCTAssertEqual(p.x, f.x + f.width / 2, accuracy: 1e-9); XCTAssertEqual(p.y, f.y + f.height / 2, accuracy: 1e-9)
        XCTAssertTrue(s.shows(Point2D(x: 1500, y: 2100))); XCTAssertFalse(s.shows(Point2D(x: 1700, y: 2000)))
        s.portrait = true
        XCTAssertEqual(s.pageWidth, 22); XCTAssertEqual(s.pageHeight, 34)
    }

    func testTwistTurnsTheModelOnThePage() {
        // Twist −90°: model north (+y) points right on the page, as when a north-running alignment is laid left to right.
        let s = PlanSheet(paper: .ansiB, center: .zero, unitsPerInch: 20, twist: -.pi / 2)
        let f = s.viewportFrame
        let p = s.pagePoint(of: Point2D(x: 0, y: 100))
        XCTAssertEqual(p.x, f.x + f.width / 2 + 5, accuracy: 1e-9)
        XCTAssertEqual(p.y, f.y + f.height / 2, accuracy: 1e-9)
        // The model corners map back onto the frame's corners.
        for (corner, expect) in zip(s.modelCorners, [(f.x, f.y), (f.x + f.width, f.y), (f.x + f.width, f.y + f.height), (f.x, f.y + f.height)]) {
            let q = s.pagePoint(of: corner)
            XCTAssertEqual(q.x, expect.0, accuracy: 1e-9); XCTAssertEqual(q.y, expect.1, accuracy: 1e-9)
        }
        XCTAssertEqual(s.modelBounds.width, s.modelHeight, accuracy: 1e-6, "turned a quarter, the frame's height runs east–west")
    }

    func testScalesLabelsAndFitting() {
        XCTAssertEqual(SheetScale.label(40, unit: .foot), "1\" = 40'")
        XCTAssertEqual(SheetScale.label(500 * 0.0254, unit: .meter), "1:500")
        XCTAssertEqual(SheetScale.unitsPerInch(number: 500, unit: .meter), 12.7, accuracy: 1e-12)
        // 1 200 ft across a 33-inch frame needs 36.4 ft/in: 1" = 40'.
        XCTAssertEqual(SheetScale.fitting(width: 1200, height: 300, frameWidth: 33, frameHeight: 20, unit: .foot), 40)
        // Height can govern.
        XCTAssertEqual(SheetScale.fitting(width: 100, height: 900, frameWidth: 33, frameHeight: 20, unit: .foot), 50)
        // Beyond the standard list: rounded up to two figures.
        XCTAssertEqual(SheetScale.fitting(width: 33 * 1234, height: 10, frameWidth: 33, frameHeight: 20, unit: .foot), 1300)
        XCTAssertEqual(SheetScale.barDivision(40, unit: .foot), 40)
        XCTAssertEqual(SheetScale.barDivision(30, unit: .foot), 25)
        var s = PlanSheet(paper: .ansiD)
        s.twist = 1
        s.fit(Bounds2D(minX: 0, minY: 0, maxX: 600, maxY: 500), unit: .foot)
        XCTAssertEqual(s.center, Point2D(x: 300, y: 250)); XCTAssertEqual(s.twist, 0)
        XCTAssertEqual(s.unitsPerInch, 30, "500 ft over a 19.9-inch-high frame needs 25.2 ft/in")
        XCTAssertTrue(s.shows(Point2D(x: 0, y: 0)) && s.shows(Point2D(x: 600, y: 500)))
    }

    func testSheetsAlongAnAlignment() {
        var a = Alignment(name: "Main St")
        a.pis = [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 0, y: 3000))]
        let g = AlignmentGeometry(alignment: a)
        let template = PlanSheet(paper: .ansiD, unitsPerInch: 40)     // 33 in × 40 = 1 320 ft across
        let sheets = PlanSheetSeries.along(g, template: template, overlap: 0.1, unit: .foot)
        XCTAssertEqual(sheets.count, 3, "3 000 ft at 1 188 ft a sheet")
        XCTAssertEqual(sheets.map(\.number), ["C-101", "C-102", "C-103"])
        XCTAssertEqual(sheets[0].center.y, 594, accuracy: 1e-6)
        XCTAssertEqual(sheets[0].center.x, 0, accuracy: 1e-6)
        XCTAssertEqual(sheets[0].twist, -.pi / 2, accuracy: 1e-9, "a north-running alignment is turned to run left to right")
        XCTAssertTrue(sheets[0].title.contains("0+00") && sheets[0].title.contains("11+88"), sheets[0].title)
        // Every point of the alignment is on some sheet, and neighbours overlap.
        for sta in stride(from: 0.0, through: 3000, by: 50) {
            let p = g.point(at: sta)!.point
            XCTAssertTrue(sheets.contains { $0.shows(p) }, "station \(sta)")
        }
        XCTAssertTrue(sheets[0].shows(g.point(at: 1200)!.point) && sheets[1].shows(g.point(at: 1200)!.point))
        XCTAssertEqual(Set(sheets.map(\.id)).count, 3)
    }

    func testSheetsRoundTripAndNumbering() throws {
        var p = Project(name: "t", linearUnit: .foot)
        XCTAssertEqual(p.nextSheetNumber(), "C-101")
        p.sheets = [PlanSheet(number: "C-101", title: "Site Plan"), PlanSheet(number: "C-104"), PlanSheet(number: "G-001")]
        XCTAssertEqual(p.nextSheetNumber(), "C-105")
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data).sheets, p.sheets)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "sheets")
        XCTAssertTrue(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json)).sheets.isEmpty)
        XCTAssertEqual(PaperSize.all.count, 13)
        XCTAssertTrue(PaperSize.all.allSatisfy { $0.width >= $0.height })
    }
}
