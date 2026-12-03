import XCTest
@testable import CivilCore

final class PointStyleTests: XCTestCase {
    func testStandardMarkersFitTheirBoxAndAreNamedOnce() {
        let all = SurveyMarkerCatalog.all
        XCTAssertGreaterThanOrEqual(all.count, 40)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        for m in all {
            XCTAssertTrue(SurveyMarkerCatalog.categories.contains(m.category), m.id)
            XCTAssertFalse(m.primitives.isEmpty, m.id)
            var pts: [Point2D] = []
            for prim in m.primitives {
                switch prim {
                case .line(let a, let b): pts += [a, b]
                case .polyline(let p), .polygon(let p, _): pts += p
                case .circle(let c, let r, _): pts += [Point2D(x: c.x - r, y: c.y - r), Point2D(x: c.x + r, y: c.y + r)]
                }
            }
            for p in pts { XCTAssertTrue(abs(p.x) <= 0.5 + 1e-9 && abs(p.y) <= 0.5 + 1e-9, "\(m.id) leaves its box at \(p)") }
            // Every marker reaches most of the way across its box, so sizes mean the same for all of them.
            let reach = pts.map { max(abs($0.x), abs($0.y)) }.max() ?? 0
            XCTAssertGreaterThanOrEqual(reach, 0.19, m.id)
        }
        XCTAssertEqual(SurveyMarkerCatalog.marker(id: "benchmark")?.name, "Benchmark")
        XCTAssertNil(SurveyMarkerCatalog.marker(id: "nope"))
    }

    func testAPointTakesItsOwnStyleThenItsGroupsThenTheDefault() {
        var p = Project(name: "S", linearUnit: .foot)
        let tree = PointStyle(name: "Tree", markerID: "tree-deciduous", size: 12, sizeMode: .model)
        let pin = PointStyle(name: "Pin", markerID: "iron-pin-found", size: 8)
        let elev = PointLabelStyle(name: "Elevation only", components: [.init(.elevation, prefix: "EL ", decimals: 1)])
        p.pointDisplay.styles += [tree, pin]
        p.pointDisplay.labelStyles.append(elev)
        p.points = [
            CogoPoint(number: 1, location: Point3D(x: 0, y: 0, z: 101.26), rawDescription: "GRND"),
            CogoPoint(number: 2, location: Point3D(x: 5, y: 0, z: 99), rawDescription: "TREE 12"),
            CogoPoint(number: 3, location: Point3D(x: 9, y: 0, z: 98), rawDescription: "TREE 8"),
        ]
        var trees = PointGroup(name: "Trees", descriptionPattern: "TREE*")
        trees.pointStyleID = tree.id; trees.labelStyleID = elev.id
        p.pointGroups.append(trees)
        p.points[2].pointStyleID = pin.id
        let r = PointDisplayResolver(project: p)
        XCTAssertEqual(r.style(for: p.points[0]).id, PointStyle.standardID)
        XCTAssertEqual(r.style(for: p.points[1]).id, tree.id)
        XCTAssertEqual(r.style(for: p.points[2]).id, pin.id)
        XCTAssertEqual(r.labelStyle(for: p.points[0]).id, PointLabelStyle.standardID)
        XCTAssertEqual(r.labelStyle(for: p.points[2]).id, elev.id)
        // A style on "_All Points" (first in the list) is the fallback: the Trees group below it still wins.
        p.pointGroups[0].pointStyleID = pin.id
        let r2 = PointDisplayResolver(project: p)
        XCTAssertEqual(r2.style(for: p.points[0]).id, pin.id)
        XCTAssertEqual(r2.style(for: p.points[1]).id, tree.id)
        p.pointGroups[0].pointStyleID = nil
        // The default can be changed; removing a style sends its points back to the group or default.
        p.pointDisplay.defaultStyleID = pin.id
        XCTAssertEqual(PointDisplayResolver(project: p).style(for: p.points[0]).id, pin.id)
        p.removePointStyle(pin.id)
        XCTAssertNil(p.points[2].pointStyleID)
        XCTAssertEqual(p.pointDisplay.defaultStyleID, PointStyle.standardID)
        XCTAssertEqual(PointDisplayResolver(project: p).style(for: p.points[2]).id, tree.id)
        p.removePointLabelStyle(elev.id)
        XCTAssertNil(p.pointGroups.last?.labelStyleID)
        // Sizes: a screen size holds, a drawing size follows the zoom.
        XCTAssertEqual(pin.screenSize(scale: 3), 8); XCTAssertEqual(tree.screenSize(scale: 3), 36)
    }

    func testLabelTextDescriptionKeysAndOldDrawings() throws {
        let pt = CogoPoint(number: 7, name: nil, location: Point3D(easting: 1234.567, northing: 987.654, elevation: 101.256), rawDescription: "EP 12", fullDescription: "EDGE OF PAVEMENT 12")
        XCTAssertEqual(PointLabelStyle.standard.lines(for: pt), ["7", "101.26", "EDGE OF PAVEMENT 12"])
        var s = PointLabelStyle(name: "Full", components: [.init(.name), .init(.number, prefix: "#"), .init(.northing, prefix: "N ", decimals: 1), .init(.easting, prefix: "E ", decimals: 0), .init(.rawDescription, suffix: "!")])
        // A point with no name has no line for it.
        XCTAssertEqual(s.lines(for: pt), ["#7", "N 987.7", "E 1235", "EP 12!"])
        s.stacked = false
        XCTAssertEqual(s.lines(for: pt), ["#7  N 987.7  E 1235  EP 12!"])
        XCTAssertEqual(PointLabelStyle.noLabel.lines(for: pt), [])
        XCTAssertEqual(PointLabelStyle(name: "m", textHeight: 2, sizeMode: .model).screenHeight(scale: 4), 8)

        // A description key hands matching points its styles.
        var p = Project(name: "K", linearUnit: .foot)
        let tree = PointStyle(name: "Tree", markerID: "tree-deciduous")
        p.pointDisplay.styles.append(tree)
        let i = try XCTUnwrap(p.descriptionKeys.firstIndex { $0.code == "TREE*" })
        p.descriptionKeys[i].pointStyleID = tree.id
        p.descriptionKeys[i].labelStyleID = PointLabelStyle.noLabelID
        p.points = [CogoPoint(number: 1, location: .init(x: 0, y: 0, z: 0), rawDescription: "TREE 14"), CogoPoint(number: 2, location: .init(x: 1, y: 0, z: 0), rawDescription: "GRND")]
        XCTAssertEqual(p.applyDescriptionKeys(), 2)
        XCTAssertEqual(p.points[0].pointStyleID, tree.id); XCTAssertEqual(p.points[0].labelStyleID, PointLabelStyle.noLabelID)
        XCTAssertNil(p.points[1].pointStyleID)

        // The drawing keeps its styles, and one saved before styles existed opens with the standard look.
        p.pointDisplay.symbols.append(PointSymbolImage(name: "logo.svg", data: Data([1, 2, 3])))
        p.pointDisplay.styles[1].imageID = p.pointDisplay.symbols[0].id
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.pointDisplay, p.pointDisplay); XCTAssertEqual(back.points[0].pointStyleID, tree.id)
        XCTAssertEqual(back.descriptionKeys[i].pointStyleID, tree.id)
        let old = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"Old","points":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","number":1,"location":{"x":1,"y":2,"z":3}}]}"#.utf8))
        XCTAssertEqual(old.pointDisplay.defaultStyle, .standard); XCTAssertEqual(old.pointDisplay.defaultLabelStyle, .standard)
        XCTAssertNil(old.points[0].pointStyleID)
        var q = back
        q.removePointSymbol(p.pointDisplay.symbols[0].id)
        XCTAssertNil(q.pointDisplay.styles[1].imageID); XCTAssertTrue(q.pointDisplay.symbols.isEmpty)
    }

    // MARK: The eye on a point group

    private func survey() -> (Project, ground: PointGroup, trees: PointGroup, picked: PointGroup) {
        var p = Project(name: "Survey", linearUnit: .foot)
        let codes = ["GND", "GND", "TREE 12 OAK", "EP", "gnd", "TREE 8 PINE", "MH"]
        p.points = codes.enumerated().map { CogoPoint(number: $0.offset + 1, location: Point3D(x: Double($0.offset) * 10, y: 0, z: 100), rawDescription: $0.element) }
        let ground = PointGroup(name: "Ground", descriptionPattern: "GND*"), trees = PointGroup(name: "Trees", descriptionPattern: "TREE*")
        let picked = PointGroup(name: "Picked", explicitPointNumbers: [4, 5])
        p.pointGroups += [ground, trees, picked]
        return (p, ground, trees, picked)
    }

    func testAPointGroupSwitchedOffHidesItsPoints() throws {
        var (p, ground, trees, picked) = survey()
        func hidden() -> [Int] { let off = p.pointIDsHiddenByGroups; return p.points.filter { off.contains($0.id) }.map(\.number) }
        XCTAssertTrue(p.pointIDsHiddenByGroups.isEmpty)

        // A group takes its points with it, whatever case the description was typed in.
        p.setHidden([ground.id], true)
        XCTAssertEqual(hidden(), [1, 2, 5])
        XCTAssertTrue(p.isOff(ground.id)); XCTAssertEqual(p.points.count, 7)                       // still in the drawing

        // A point in two groups goes when either is off: 5 is ground, and picked by number.
        p.setHidden([ground.id], false); p.setHidden([picked.id], true)
        XCTAssertEqual(hidden(), [4, 5])
        p.setHidden([trees.id], true)
        XCTAssertEqual(hidden(), [3, 4, 5, 6])
        p.setHidden([trees.id, picked.id], false)
        XCTAssertTrue(hidden().isEmpty)

        // Saved with the drawing, and a deleted group is forgotten.
        p.setHidden([trees.id], true)
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.pointIDsHiddenByGroups, p.pointIDsHiddenByGroups)
        p.pointGroups.removeAll { $0.id == trees.id }
        p.setHidden([ground.id], true)
        XCTAssertEqual(p.hidden.ids, [ground.id])
    }

    func testAllPointsOffHidesEveryPoint() throws {
        var (p, ground, trees, _) = survey()
        let all = try XCTUnwrap(p.pointGroups.first { $0.includeAll })
        func shown() -> [Int] { let off = p.pointIDsHiddenByGroups; return p.points.filter { !off.contains($0.id) }.map(\.number) }

        // The group of every point takes them all, whatever else is on.
        p.setHidden([all.id], true)
        XCTAssertTrue(shown().isEmpty)
        p.setHidden([all.id], false)
        XCTAssertEqual(shown().count, 7)
        // Two groups off: what is left is in neither (4 EP and 7 MH; 5 is ground).
        p.setHidden([ground.id, trees.id], true)
        XCTAssertEqual(shown(), [4, 7])
        // Everything back.
        p.setHidden(p.pointGroups.map(\.id), false)
        XCTAssertEqual(shown().count, 7); XCTAssertTrue(p.hidden.isEmpty)

        // By name, as OBJECTOFF and agents ask.
        XCTAssertEqual(p.switchables(matching: "trees").map(\.kind), ["point group"])
        XCTAssertEqual(p.switchables(matching: "point groups").count, 4)
    }

    func testResolverAgreesWithTheGroups() {
        var (p, _, trees, picked) = survey()
        var tree = PointStyle(name: "Tree", markerID: "circle", size: 9); tree.color = 3
        var pick = PointStyle(name: "Pick", markerID: "square", size: 7); pick.color = 1
        p.pointDisplay.styles += [tree, pick]
        p.pointGroups[p.pointGroups.firstIndex { $0.id == trees.id }!].pointStyleID = tree.id
        p.pointGroups[p.pointGroups.firstIndex { $0.id == picked.id }!].pointStyleID = pick.id
        let r = PointDisplayResolver(project: p)
        XCTAssertEqual(p.points.map { r.resolve($0).style.name }, ["Standard", "Standard", "Tree", "Pick", "Pick", "Tree", "Standard"])
        XCTAssertEqual(p.points.map { r.style(for: $0).id }, p.points.map { r.resolve($0).style.id })
        // The matcher and the group agree on every point.
        for g in p.pointGroups {
            let m = PointGroupMatcher(g)
            XCTAssertEqual(p.points.map { m.contains($0, description: $0.rawDescription.uppercased()) }, p.points.map(g.contains), g.name)
        }
    }

    func testPointGroupMembersAndRemovingByNumber() {
        let pts = [CogoPoint(number: 1, location: Point3D(x: 0, y: 0, z: 0), rawDescription: "TC 1"),
                   CogoPoint(number: 2, location: Point3D(x: 1, y: 0, z: 0), rawDescription: "tree oak"),
                   CogoPoint(number: 3, location: Point3D(x: 2, y: 0, z: 0), rawDescription: "GND"),
                   CogoPoint(number: 4, location: Point3D(x: 3, y: 0, z: 0), rawDescription: "TC 2")]
        var curb = PointGroup(name: "Curb", descriptionPattern: "TC*", explicitPointNumbers: [2, 3])
        // In the drawing's order, by description (whatever its case) or by number.
        XCTAssertEqual(curb.members(in: pts).map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(PointGroup(name: "Trees", descriptionPattern: "TREE*").members(in: pts).map(\.number), [2])
        XCTAssertEqual(PointGroup.allPoints().members(in: pts).count, 4)
        // Points listed by number come out; one found by its description stays, and is reported.
        let r = curb.remove(numbers: [1, 2, 9], from: pts)
        XCTAssertEqual(r.removed, 1)
        XCTAssertEqual(r.stay, 1)
        XCTAssertEqual(curb.members(in: pts).map(\.number), [1, 3, 4])
        XCTAssertEqual(curb.explicitPointNumbers, [3])
        let again = curb.remove(numbers: [3], from: pts)
        XCTAssertEqual(again.removed, 1)
        XCTAssertEqual(again.stay, 0)
        XCTAssertEqual(curb.members(in: pts).map(\.number), [1, 4])
    }
}
