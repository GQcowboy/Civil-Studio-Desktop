import XCTest
@testable import CivilCore

final class PdfUnderlayTests: XCTestCase {
    func testTwoPointPlacementScalesAndRotates() {
        // A 36×24 in sheet (2592×1728 pt). Points A and B are 720 pt apart along the page x axis,
        // matched to drawing points 100 units apart heading north: scale 100/720 per point, rotation 90°.
        let u = PdfUnderlay(name: "Sheet 1", path: "/tmp/sheet.pdf", pageWidth: 2592, pageHeight: 1728,
                            pagePoints: [Point2D(x: 100, y: 100), Point2D(x: 820, y: 100)],
                            worldPoints: [Point2D(x: 1000, y: 2000), Point2D(x: 1000, y: 2100)])
        XCTAssertEqual(u.scale, 100.0 / 720.0, accuracy: 1e-12)
        XCTAssertEqual(u.unitsPerInch, 10, accuracy: 1e-9, "1 inch = 10 drawing units")
        XCTAssertEqual(u.rotation, .pi / 2, accuracy: 1e-12)
        let a = u.transform.apply(u.pagePoints[0]), b = u.transform.apply(u.pagePoints[1])
        XCTAssertEqual(a.x, 1000, accuracy: 1e-9); XCTAssertEqual(a.y, 2000, accuracy: 1e-9)
        XCTAssertEqual(b.x, 1000, accuracy: 1e-9); XCTAssertEqual(b.y, 2100, accuracy: 1e-9)
        // The page corner (0,0) sits 100 pt left and 100 pt down from A in page space → rotated 90°.
        let origin = u.worldCorners[0]
        XCTAssertEqual(origin.x, 1000 + 100 * u.scale, accuracy: 1e-9)
        XCTAssertEqual(origin.y, 2000 - 100 * u.scale, accuracy: 1e-9)
        XCTAssertTrue(u.contains(Point2D(x: 900, y: 2100)))
        XCTAssertFalse(u.contains(Point2D(x: 1500, y: 2100)))
        let back = u.pagePoint(of: b)!
        XCTAssertEqual(back.x, 820, accuracy: 1e-6); XCTAssertEqual(back.y, 100, accuracy: 1e-6)
        // Moving the drawing moves the control points and keeps the fit.
        let moved = u.applying(.rotation(angle: -.pi / 2, about: Point2D(x: 1000, y: 2000)))
        XCTAssertEqual(moved.rotation, 0, accuracy: 1e-12)
        XCTAssertEqual(moved.worldPoints[1].x, 1100, accuracy: 1e-9)
    }

    func testCodecRoundTrip() throws {
        var p = Project(name: "P")
        p.pdfUnderlays = [PdfUnderlay(name: "S", path: "sheet.pdf", isRelative: true, pageIndex: 2, pagePoints: [.zero, Point2D(x: 72, y: 0)], worldPoints: [.zero, Point2D(x: 1, y: 0)], opacity: 0.5)]
        p.ensureLayer("PDF")
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.formatVersion, Project.formatVersion)
        XCTAssertEqual(try ProjectCodec.summary(of: try ProjectCodec.encode(p))?.pdfUnderlays, 1)
        XCTAssertTrue(try ProjectCodec.decode(Data("{\"formatVersion\":6,\"name\":\"x\",\"linearUnit\":\"meter\"}".utf8)).pdfUnderlays.isEmpty)
        XCTAssertNotNil(back.pdfBounds)
    }
}
