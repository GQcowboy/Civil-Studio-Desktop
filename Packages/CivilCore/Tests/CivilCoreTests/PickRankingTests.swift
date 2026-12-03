import XCTest
@testable import CivilCore

final class PickRankingTests: XCTestCase {
    typealias C = PickRanking.Candidate<String>

    func testAPointUnderALineThatEndsOnItIsPickedFirst() {
        // The line ends exactly on the point: it is at distance 0, the point a little off the click.
        let found = PickRanking.ranked([C("line", distance: 0, kind: .line), C("point", distance: 0.4, kind: .spot)], tolerance: 1)
        XCTAssertEqual(found, ["point", "line"])
        // The command that asks for a line still gets the line.
        XCTAssertEqual(PickRanking.nearest([C("line", distance: 0, kind: .line), C("point", distance: 0.4, kind: .spot)], tolerance: 1), "line")
    }

    func testAPointAtTheEdgeOfThePickBoxDoesNotBeatALineUnderTheClick() {
        let found = PickRanking.ranked([C("line", distance: 0.1, kind: .line), C("point", distance: 0.9, kind: .spot)], tolerance: 1)
        XCTAssertEqual(found, ["line", "point"])
    }

    func testNearerSpotFirstThenLinesByDistanceThenUnderlays() {
        let found = PickRanking.ranked([
            C("sheet", distance: 0, kind: .underlay), C("far line", distance: 0.6, kind: .line), C("text", distance: 0, kind: .line),
            C("point 2", distance: 0.5, kind: .spot), C("point 1", distance: 0.2, kind: .spot), C("out of reach", distance: 1.5, kind: .spot),
        ], tolerance: 1)
        XCTAssertEqual(found, ["point 1", "point 2", "text", "far line", "sheet"])
    }

    func testEqualCandidatesKeepTheirOrderAndNothingOutOfReachIsListed() {
        XCTAssertEqual(PickRanking.ranked([C("a", distance: 0, kind: .line), C("b", distance: 0, kind: .line)], tolerance: 1), ["a", "b"])
        XCTAssertEqual(PickRanking.nearest([C("a", distance: 0, kind: .line), C("b", distance: 0, kind: .line)], tolerance: 1), "a")
        XCTAssertTrue(PickRanking.ranked([C("a", distance: 1, kind: .spot)], tolerance: 1).isEmpty)
        XCTAssertNil(PickRanking.nearest([C("a", distance: 2, kind: .line)], tolerance: 1))
    }
}
