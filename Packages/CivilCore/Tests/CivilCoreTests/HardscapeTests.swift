import XCTest
@testable import CivilCore

final class HardscapeTests: XCTestCase {
    private let ft = { (inches: Double) in inches / 12 }

    private func section(_ top: Double = 0.5, base: Double? = 0.5) -> PavementSection {
        var layers = [PavementLayer(name: "Surface", material: .concrete, spec: "4000 psi", thickness: top, unitWeight: 2, unitCost: 150)]
        if let base { layers.append(PavementLayer(name: "Base", material: .aggregate, spec: "ABC", thickness: base, unitWeight: 1.4)) }
        return PavementSection(name: "Test", layers: layers)
    }

    private func hardscape(_ s: PavementSection? = nil) -> Hardscape {
        Hardscape(name: "Slab", perimeter: SuperlineRef(site: UUID(), line: UUID()), section: s ?? section())
    }

    private func rect(_ w: Double, _ d: Double, z: (Double, Double) -> Double = { _, _ in 100 }, x0: Double = 0, y0: Double = 0) -> [Point3D] {
        [(0.0, 0.0), (w, 0), (w, d), (0, d)].map { Point3D(x: x0 + $0.0, y: y0 + $0.1, z: z($0.0, $0.1)) }
    }

    func testFlatSlabAreasVolumesAndSolids() {
        let m = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertTrue(m.isValid); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        XCTAssertEqual(m.planArea, 800, accuracy: 1e-9); XCTAssertEqual(m.surfaceArea, 800, accuracy: 1e-9)
        XCTAssertEqual(m.perimeter, 120, accuracy: 1e-9); XCTAssertEqual(m.perimeter3D, 120, accuracy: 1e-9)
        XCTAssertEqual(m.layers.map(\.volume), [400, 400]); XCTAssertEqual(m.layers.map(\.top), [0, 0.5])
        XCTAssertEqual(m.slopeRange?.upperBound ?? 1, 0, accuracy: 1e-12)
        // Each course is a closed solid facing outward, as big as its quantity says.
        for q in m.layers {
            let mesh = m.solid(of: q)
            XCTAssertEqual(mesh.volume, q.volume, accuracy: 1e-9)
            var edges: [String: Int] = [:]
            for t in mesh.triangles { for (a, b) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] { edges["\(min(a, b))-\(max(a, b))", default: 0] += 1 } }
            XCTAssertTrue(edges.values.allSatisfy { $0 == 2 }, "the solid is not closed")
        }
        let top = m.solid(of: m.layers[0]), base = m.solid(of: m.layers[1])
        XCTAssertEqual(top.vertices.map(\.z).min()!, 99.5, accuracy: 1e-12); XCTAssertEqual(base.vertices.map(\.z).max()!, 99.5, accuracy: 1e-12)
        XCTAssertEqual(base.vertices.map(\.z).min()!, 99, accuracy: 1e-12)
        // The surfaces: finish at grade, subgrade under every course.
        let finish = m.finishSurface(unit: .foot), sub = m.subgradeSurface(unit: .foot)
        XCTAssertEqual(SurfaceQuery(surface: finish).elevation(at: Point2D(x: 13, y: 7))!, 100, accuracy: 1e-9)
        XCTAssertEqual(SurfaceQuery(surface: sub).elevation(at: Point2D(x: 13, y: 7))!, 99, accuracy: 1e-9)
        XCTAssertEqual(finish.id, m.hardscape.finishSurfaceID); XCTAssertNotEqual(finish.id, sub.id)
        XCTAssertEqual(finish.name, "Slab Finish Surface"); XCTAssertEqual(sub.name, "Slab Subgrade")
        // Drawn the other way round, or with the first point repeated at the end, it is the same slab.
        let closed = rect(40, 20).reversed() + [rect(40, 20).reversed().first!]
        let again = HardscapeBuilder.build(hardscape(), perimeter: Array(closed), gradeBreaks: [])
        XCTAssertEqual(again.planArea, 800, accuracy: 1e-9); XCTAssertEqual(again.ring.count, 4)
        XCTAssertGreaterThan(PolygonGeometry.signedArea(again.ring.map(\.plan)), 0)
        XCTAssertEqual(again.solid(of: again.layers[0]).volume, 400, accuracy: 1e-9)
    }

    func testThicknessIsStraightDownOnASlope() {
        let m = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20) { x, _ in 100 + 0.02 * x }, gradeBreaks: [])
        XCTAssertEqual(m.planArea, 800, accuracy: 1e-9)
        XCTAssertEqual(m.surfaceArea, 800 * (1 + 0.02 * 0.02).squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(m.layers[0].volume, 400, accuracy: 1e-9)
        XCTAssertEqual(m.solid(of: m.layers[0]).volume, 400, accuracy: 1e-9)
        XCTAssertEqual(m.slopeRange!.lowerBound, 2, accuracy: 1e-9); XCTAssertEqual(m.slopeRange!.upperBound, 2, accuracy: 1e-9)
        let sloped: Double = (1600.64).squareRoot()
        XCTAssertEqual(m.perimeter3D, 40 + 2 * sloped, accuracy: 1e-9)
    }

    func testAGradeBreakIsHeldAndCutToThePerimeter() {
        // A ridge up the middle, drawn past both edges: it puts a point on each edge it crosses.
        let ridge = [Point3D(x: 20, y: -5, z: 101), Point3D(x: 20, y: 25, z: 101)]
        let outside = [Point3D(x: 60, y: 0, z: 90), Point3D(x: 70, y: 10, z: 90)]
        let m = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [ridge, outside])
        XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        XCTAssertEqual(m.ring.count, 6)
        XCTAssertEqual(m.breakSegments, 1); XCTAssertEqual(m.enforcedSegments, 1)
        XCTAssertEqual(m.planArea, 800, accuracy: 1e-9)
        let q = SurfaceQuery(surface: m.finishSurface(unit: .foot))
        XCTAssertEqual(q.elevation(at: Point2D(x: 20, y: 10))!, 101, accuracy: 1e-9)
        XCTAssertEqual(q.elevation(at: Point2D(x: 10, y: 10))!, 100.5, accuracy: 1e-9)
        XCTAssertEqual(q.elevation(at: Point2D(x: 30, y: 4))!, 100.5, accuracy: 1e-9)
        XCTAssertEqual(m.slopeRange!.upperBound, 5, accuracy: 1e-9)
        XCTAssertGreaterThan(m.perimeter3D, m.perimeter)
        // The solid follows the ridge and is still plan area times thickness.
        XCTAssertEqual(m.solid(of: m.layers[0]).volume, 400, accuracy: 1e-9)
        // A break that ends inside stays inside; one that meets a corner at another elevation yields to it.
        let short = [Point3D(x: 10, y: 10, z: 100.4), Point3D(x: 30, y: 10, z: 100.4)]
        let inside = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [short])
        XCTAssertEqual(inside.ring.count, 4); XCTAssertEqual(inside.enforcedSegments, 1)
        XCTAssertEqual(SurfaceQuery(surface: inside.finishSurface(unit: .foot)).elevation(at: Point2D(x: 20, y: 10))!, 100.4, accuracy: 1e-9)
        let corner = [Point3D(x: 0, y: 0, z: 103), Point3D(x: 40, y: 20, z: 103)]
        let yielded = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [corner])
        XCTAssertTrue(yielded.warnings.contains { $0.contains("different elevation") })
        XCTAssertEqual(yielded.vertices.map(\.z).max()!, 100, accuracy: 1e-9)
    }

    func testConcaveAndBadPerimeters() {
        let l = [(0.0, 0.0), (30, 0), (30, 10), (10, 10), (10, 30), (0, 30)].map { Point3D(x: $0.0, y: $0.1, z: 50) }
        let m = HardscapeBuilder.build(hardscape(), perimeter: l, gradeBreaks: [])
        XCTAssertEqual(m.planArea, 500, accuracy: 1e-9); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        XCTAssertEqual(m.solid(of: m.layers[1]).volume, 250, accuracy: 1e-9)
        XCTAssertFalse(HardscapeBuilder.build(hardscape(), perimeter: Array(l.prefix(2)), gradeBreaks: []).isValid)
        let line = [Point3D(x: 0, y: 0, z: 0), Point3D(x: 5, y: 0, z: 0), Point3D(x: 10, y: 0, z: 0)]
        XCTAssertFalse(HardscapeBuilder.build(hardscape(), perimeter: line, gradeBreaks: []).isValid)
        let bow = [(0.0, 0.0), (10, 0), (2, 8), (8, 8)].map { Point3D(x: $0.0, y: $0.1, z: 0) }
        XCTAssertTrue(HardscapeBuilder.build(hardscape(), perimeter: bow, gradeBreaks: []).warnings.contains { $0.contains("crosses itself") })
    }

    private func drawing() -> (Project, Hardscape) {
        var p = Project(name: "Site", linearUnit: .foot)
        var site = Site(name: "Site 1")
        let edge = FeatureLine(name: "Slab edge", points: rect(40, 20), closed: true)
        let ridge = FeatureLine(name: "Ridge", points: [Point3D(x: 20, y: 0, z: 100.5), Point3D(x: 20, y: 20, z: 100.5)])
        site.featureLines = [edge, ridge]
        p.sites = [site]
        let h = Hardscape(name: "Pad", perimeter: SuperlineRef(site: site.id, line: edge.id), gradeBreaks: [SuperlineRef(site: site.id, line: ridge.id)],
                          section: PavementSection.stock(metric: false)[1], finishSurface: true, subgradeSurface: true)
        p.hardscapes = [h]
        return (p, h)
    }

    func testFinishSurfaceFinishGradeAndSubgrade() throws {
        // The hardscape is the surface course and the bound courses under it; finish grade is its bottom,
        // the top of the base; subgrade is the bottom of the base.
        let stock = PavementSection.stock(metric: false)
        XCTAssertEqual(stock[1].pavingThickness, 0.5, accuracy: 1e-12); XCTAssertTrue(stock[1].hasBase)                // 6 in concrete on 6 in base
        XCTAssertEqual(stock[4].pavingThickness, 0.5, accuracy: 1e-12); XCTAssertEqual(stock[4].totalThickness, 16.0 / 12, accuracy: 1e-12)   // 2 in over 4 in asphalt on 10 in base
        XCTAssertEqual(stock[5].pavingThickness, 2.375 / 12, accuracy: 1e-12)                                          // pavers, on sand and base
        XCTAssertEqual(stock[6].pavingThickness, 0.5, accuracy: 1e-12); XCTAssertFalse(stock[6].hasBase)               // gravel is its own surface
        let plain = PavementSection.single(.concrete, thickness: 4.0 / 12, metric: false)
        XCTAssertFalse(plain.hasBase); XCTAssertEqual(HardscapeLevel.finishGrade.depth(in: plain), HardscapeLevel.subgrade.depth(in: plain), accuracy: 1e-12)
        XCTAssertEqual(HardscapeLevel.allCases.map { $0.depth(in: stock[1]) }, [0, 0.5, 1])
        XCTAssertEqual(HardscapeLevel.allCases.map(\.label), ["Finish Surface", "Finish Grade", "Subgrade"])

        var (p, h) = drawing()
        XCTAssertEqual(h.listedLevels, [.finishSurface, .subgrade]); XCTAssertFalse(h.finishGradeSurface)
        XCTAssertEqual(p.hardscapeSurfaces.map(\.name), ["Pad Finish Surface", "Pad Subgrade"])
        // One hardscape, or all of them: each level named is switched; one left out stays as it was.
        XCTAssertEqual(p.setHardscapeSurfaces([h.id], levels: [.finishGrade: true]), ["Pad Finish Surface", "Pad Finish Grade", "Pad Subgrade"])
        h = p.hardscapes[0]
        let m = HardscapeBuilder.build(h, project: p)
        let surfaces = m.listedSurfaces(unit: .foot)
        XCTAssertEqual(surfaces.map(\.name), ["Pad Finish Surface", "Pad Finish Grade", "Pad Subgrade"])
        XCTAssertEqual(Set(surfaces.map(\.id)).count, 3); XCTAssertEqual(surfaces[1].id, h.finishGradeSurfaceID)
        XCTAssertEqual(surfaces.map(\.triangles.count), [m.triangles.count, m.triangles.count, m.triangles.count])
        // Under the ridge at 100.5 the finish grade is 6 in down and the subgrade a foot down.
        let at = Point2D(x: 20, y: 10)
        XCTAssertEqual(surfaces.map { SurfaceQuery(surface: $0).elevation(at: at)! }, [100.5, 100, 99.5])
        XCTAssertEqual(m.finishGradeSurface(unit: .foot).vertices.map(\.z).min()!, 99.5, accuracy: 1e-9)
        // Saved and read back; a drawing saved before finish grade was a level reads it as not listed.
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.hardscapes[0].listedLevels, HardscapeLevel.allCases)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(h)) as? [String: Any])
        old["finishGradeSurface"] = nil
        XCTAssertEqual(try JSONDecoder().decode(Hardscape.self, from: JSONSerialization.data(withJSONObject: old)).listedLevels, [.finishSurface, .subgrade])
        // Each surface has an eye of its own: off, it stays off; no longer listed, it is forgotten.
        XCTAssertEqual(p.switchables(matching: "Pad Finish Grade").map(\.id), [h.finishGradeSurfaceID])
        p.setHidden([h.finishGradeSurfaceID, h.subgradeSurfaceID], true)
        XCTAssertTrue(p.isHidden(h.finishGradeSurfaceID)); XCTAssertTrue(p.isOff(h.subgradeSurfaceID)); XCTAssertFalse(p.isHidden(h.id))
        XCTAssertTrue(try ProjectCodec.decode(try ProjectCodec.encode(p)).isHidden(h.finishGradeSurfaceID))
        p.setHardscapeSurfaces([h.id], levels: [.subgrade: false])
        p.setHidden([h.finishSurfaceID], true)
        XCTAssertFalse(p.isHidden(h.subgradeSurfaceID)); XCTAssertTrue(p.isHidden(h.finishGradeSurfaceID))
        p.setHidden([h.finishSurfaceID, h.finishGradeSurfaceID], false)
        // Switched off again, for every hardscape.
        XCTAssertEqual(p.setHardscapeSurfaces(Set(p.hardscapes.map(\.id)), levels: [.finishSurface: false, .finishGrade: false, .subgrade: false]), [])
        XCTAssertTrue(p.hardscapeSurfaces.isEmpty)
        // The quantities report says which levels are surfaces.
        p.setHardscapeSurfaces([h.id], levels: [.finishGrade: true, .subgrade: true])
        XCTAssertEqual(ReportDocument.hardscapes([HardscapeBuilder.build(p.hardscapes[0], project: p)], project: p).tables[0].rows[0].last, "Finish Grade, Subgrade")
    }

    func testAHardscapeOfADrawingFollowsItsSuperlines() throws {
        var (p, h) = drawing()
        let m = HardscapeBuilder.build(h, project: p)
        XCTAssertEqual(m.planArea, 800, accuracy: 1e-9); XCTAssertEqual(m.enforcedSegments, 1)
        XCTAssertEqual(h.section.totalThickness, 1, accuracy: 1e-12); XCTAssertTrue(h.section.isConcrete)
        XCTAssertEqual(h.section.concreteThickness, 0.5, accuracy: 1e-12)
        XCTAssertEqual(m.layers.map(\.volume), [400, 400])
        XCTAssertEqual(m.layers[0].tons(p.quantities)!, 400.0 / 27 * 2, accuracy: 1e-9)
        // Saved and read back.
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.hardscapes, p.hardscapes)
        XCTAssertNil(back.pavementSectionLibrary); XCTAssertEqual(back.pavementSections.count, PavementSection.stock(metric: false).count)
        XCTAssertEqual(back.formworkTemplates.first?.name, "Lumber and wood stakes")
        XCTAssertTrue(p.switchables.contains { $0.kind == "hardscape" && $0.name == "Pad" })
        XCTAssertEqual(p.switchables(matching: "hardscapes").map(\.id), [h.id])
        XCTAssertEqual(p.hardscapes(using: h.perimeter.line).map(\.id), [h.id])
        // Moving the superline moves the hardscape; losing it leaves a warning, not a crash.
        p.sites[0].featureLines[0].points = rect(50, 20)
        XCTAssertEqual(HardscapeBuilder.build(h, project: p).planArea, 1000, accuracy: 1e-9)
        p.sites[0].featureLines.removeLast()
        XCTAssertTrue(HardscapeBuilder.build(h, project: p).warnings.contains { $0.contains("grade break") })
        p.sites[0].featureLines = []
        let gone = HardscapeBuilder.build(h, project: p)
        XCTAssertFalse(gone.isValid); XCTAssertTrue(gone.warnings.first!.contains("perimeter"))
    }

    func testStockSectionsInBothUnits() {
        let feet = PavementSection.stock(metric: false), metres = PavementSection.stock(metric: true)
        XCTAssertEqual(feet.count, metres.count)
        XCTAssertEqual(feet[0].layers[0].thickness, 4.0 / 12, accuracy: 1e-12); XCTAssertEqual(metres[0].layers[0].thickness, 0.1, accuracy: 1e-12)
        XCTAssertEqual(feet.map(\.id), metres.map(\.id))
        XCTAssertFalse(feet[3].isConcrete); XCTAssertEqual(feet[3].concreteThickness, 0)
        XCTAssertEqual(PavementSection.single(.asphalt, thickness: 0.25, metric: false).layers.count, 1)
        XCTAssertEqual(ReportDocument.thickness(0.5, .foot), "6 in"); XCTAssertEqual(ReportDocument.thickness(0.15, .meter), "150 mm")
        XCTAssertEqual(ReportDocument.stockLength(1.5, .foot), "18 in"); XCTAssertEqual(ReportDocument.stockLength(16, .foot), "16 ft")
    }

    // MARK: Formwork

    func testCutPlanWastesAsLittleAsItCan() {
        let stock = [8.0, 10, 12, 14, 16]
        // 27 ft of pieces fit 28 ft of boards (16 = 7 + 5 + 3, 12 = 7 + 5); one board each would take 40.
        let plan = CutOptimizer.plan(pieces: [7, 7, 5, 5, 3], stock: stock, kerf: 0)
        XCTAssertEqual(plan.needed, 27, accuracy: 1e-9); XCTAssertEqual(plan.purchased, 28, accuracy: 1e-9)
        XCTAssertEqual(plan.waste, 1, accuracy: 1e-9); XCTAssertTrue(plan.unplaced.isEmpty)
        XCTAssertEqual(CutOptimizer.naivePurchase(pieces: [7, 7, 5, 5, 3], stock: stock), 40, accuracy: 1e-9)
        // Whole stock lengths are their own boards, and a saw cut takes its width.
        let whole = CutOptimizer.plan(pieces: [16, 16, 8, 10, 10], stock: stock, kerf: 0.01)
        XCTAssertEqual(whole.purchased, 60, accuracy: 1e-9); XCTAssertEqual(whole.boards.count, 5)
        let kerf = CutOptimizer.plan(pieces: [7, 7], stock: stock, kerf: 0.01)
        XCTAssertEqual(kerf.purchased, 16, accuracy: 1e-9)       // 14 cannot give two sevens and a cut
        XCTAssertEqual(CutOptimizer.plan(pieces: [7, 7], stock: stock, kerf: 0).purchased, 14, accuracy: 1e-9)
        XCTAssertEqual(CutOptimizer.plan(pieces: [20, 4], stock: stock, kerf: 0).unplaced, [20])
        // A large job: every piece placed, no board over its length, never worse than a board a piece.
        var seed: UInt64 = 42
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
        let many = (0..<60).map { _ in (2 + random() * 13.5 * 8).rounded() / 8 }.map { min($0, 15.9) }
        let big = CutOptimizer.plan(pieces: many, stock: stock, kerf: 0.01)
        XCTAssertEqual(big.boards.reduce(0) { $0 + $1.cuts.count }, 60)
        XCTAssertEqual(big.needed, many.reduce(0, +), accuracy: 1e-6)
        XCTAssertTrue(big.boards.allSatisfy { $0.used <= $0.stock + 1e-9 })
        XCTAssertLessThanOrEqual(big.purchased, CutOptimizer.naivePurchase(pieces: many, stock: stock) + 1e-9)
        XCTAssertLessThan(big.wastePercent, 12)
    }

    func testARunIsMadeOfStockLengths() {
        let stock = [8.0, 10, 12, 14, 16]
        XCTAssertEqual(CutOptimizer.pieces(forRun: 20, stock: stock, minimumPiece: 2), [12, 8])
        XCTAssertEqual(CutOptimizer.pieces(forRun: 40, stock: stock, minimumPiece: 2), [16, 16, 8])
        XCTAssertEqual(CutOptimizer.pieces(forRun: 12, stock: stock, minimumPiece: 2), [12])
        XCTAssertEqual(CutOptimizer.pieces(forRun: 5.5, stock: stock, minimumPiece: 2), [5.5])
        for l in [17.0, 23, 33.3, 71.25, 100] {
            let p = CutOptimizer.pieces(forRun: l, stock: stock, minimumPiece: 2)
            XCTAssertEqual(p.reduce(0, +), l, accuracy: 1e-9)
            XCTAssertTrue(p.allSatisfy { $0 <= 16 + 1e-9 && $0 >= 2 - 1e-9 }, "\(l): \(p)")
        }
        // A hair over a stock length is that board, not the next size up cut down.
        XCTAssertEqual(CutOptimizer.pieces(forRun: 12.01, stock: stock, minimumPiece: 2, slack: 0.04), [12])
        XCTAssertEqual(CutOptimizer.pieces(forRun: 80.03, stock: stock, minimumPiece: 2, slack: 0.04), [16, 16, 16, 16, 16])
        XCTAssertEqual(CutOptimizer.pieces(forRun: 12.01, stock: stock, minimumPiece: 2).count, 1)
        XCTAssertEqual(CutOptimizer.pieces(forRun: 12.01, stock: stock, minimumPiece: 2)[0], 12.01, accuracy: 1e-9)
        // A sliver at the end is evened out with the board before it.
        XCTAssertEqual(CutOptimizer.pieces(forRun: 16.5, stock: [16], minimumPiece: 2), [8.25, 8.25])
    }

    func testBoardsForASlabEdge() {
        let t = FormworkTemplate.stock(metric: false)[0], a = 0.75 / 12
        func names(_ inches: Double) -> [String] { FormworkBuilder.boards(forHeight: inches / 12, template: t, allowance: a).map(\.name) }
        XCTAssertEqual(names(4), ["2x4"]); XCTAssertEqual(names(6), ["2x6"]); XCTAssertEqual(names(8), ["2x8"]); XCTAssertEqual(names(12), ["2x12"])
        XCTAssertEqual(names(14), ["2x8", "2x8"])
        var fixed = t; fixed.fixedBoard = "2x6"
        XCTAssertEqual(FormworkBuilder.boards(forHeight: 11.0 / 12, template: fixed, allowance: a).map(\.name), ["2x6", "2x6"])
        let m = FormworkTemplate.stock(metric: true)[0]
        XCTAssertEqual(FormworkBuilder.boards(forHeight: 0.15, template: m, allowance: 0.019).map(\.name), ["38 x 140"])
    }

    func testFormworkForASlab() {
        let t = FormworkTemplate.stock(metric: false)[0]
        let slab = FormworkBuilder.Edge(owner: "Slab", ring: rect(40, 20), thickness: 0.5)
        let f = FormworkBuilder.takeoff(edges: [slab], template: t, metric: false)
        XCTAssertEqual(f.runs.count, 4); XCTAssertTrue(f.runs.allSatisfy { $0.kind == .straight && $0.boards == ["2x6"] })
        XCTAssertEqual(f.runs.map(\.length).sorted(), [20, 20, 40, 40])
        XCTAssertEqual(f.formLength, 120, accuracy: 1e-9); XCTAssertEqual(f.contactArea, 60, accuracy: 1e-9)
        // 40 ft: a stake every 3 ft is 15, and one at each of two joints; 20 ft: 8 and one.
        XCTAssertEqual(f.runs.first { $0.length == 40 }!.stakes, 17); XCTAssertEqual(f.runs.first { $0.length == 20 }!.stakes, 9)
        XCTAssertEqual(f.stakeCount, 52); XCTAssertEqual(f.fasteners, 104)
        XCTAssertEqual(f.stakes.count, 1); XCTAssertEqual(f.stakes[0].length, 1.5)        // 6 in of form and 12 in in the ground
        XCTAssertEqual(f.lumber.count, 1); XCTAssertEqual(f.lumberPurchased, 120, accuracy: 1e-9); XCTAssertEqual(f.lumberWaste, 0, accuracy: 1e-9)
        XCTAssertEqual(f.lumber[0].plan.byStock.map(\.count), [4, 2, 4])       // 16s, 12s and 8s
        XCTAssertTrue(f.warnings.isEmpty)
        // An odd size leaves offcuts, which the cut plan shares between runs.
        let odd = FormworkBuilder.takeoff(edges: [FormworkBuilder.Edge(owner: "Walk", ring: rect(33, 5), thickness: 4.0 / 12)], template: t, metric: false)
        XCTAssertEqual(odd.runs.first!.boards, ["2x4"])
        XCTAssertEqual(odd.lumberNeeded, 76, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(odd.lumberPurchased, odd.naivePurchase + 1e-9)
        XCTAssertLessThan(odd.wastePercent, 10)
        // Two slabs side by side: the edge between them is formed once.
        let next = FormworkBuilder.Edge(owner: "Next", ring: rect(40, 20, x0: 40), thickness: 0.5)
        let two = FormworkBuilder.takeoff(edges: [slab, next], template: t, metric: false)
        XCTAssertEqual(two.sharedLength, 20, accuracy: 1e-9); XCTAssertEqual(two.formLength, 220, accuracy: 1e-9)
        XCTAssertEqual(two.runs.filter { $0.owner == "Next" }.map(\.length).sorted(), [20, 40, 40])
    }

    func testCurvedEdgesTakeFlexibleForms() {
        let t = FormworkTemplate.stock(metric: false)[0]
        let circle = (0..<36).map { i -> Point3D in let a = Double(i) * .pi / 18; return Point3D(x: 10 * cos(a), y: 10 * sin(a), z: 10) }
        let f = FormworkBuilder.takeoff(edges: [FormworkBuilder.Edge(owner: "Pad", ring: circle, thickness: 0.5)], template: t, metric: false)
        XCTAssertEqual(f.runs.count, 1); XCTAssertEqual(f.runs[0].kind, .curved)
        let length = 36 * 2 * 10 * sin(Double.pi / 36)
        XCTAssertEqual(f.flexibleLength, length, accuracy: 1e-9); XCTAssertEqual(f.flexiblePieces, 8)
        XCTAssertEqual(f.stakeCount, Int((length / 2).rounded(.up)) + 1)
        XCTAssertTrue(f.lumber.isEmpty)
        // A straight side with rounded ends: straight boards on the long sides, flexible form round the ends.
        var track: [Point3D] = []
        for i in 0...18 { let a = -Double.pi / 2 + Double(i) * .pi / 18; track.append(Point3D(x: 30 + 6 * cos(a), y: 6 + 6 * sin(a), z: 0)) }
        for i in 0...18 { let a = Double.pi / 2 + Double(i) * .pi / 18; track.append(Point3D(x: 6 * cos(a), y: 6 + 6 * sin(a), z: 0)) }
        let g = FormworkBuilder.takeoff(edges: [FormworkBuilder.Edge(owner: "Track", ring: track, thickness: 0.5)], template: t, metric: false)
        XCTAssertEqual(g.runs.filter { $0.kind == .straight }.map(\.length).sorted(), [30, 30])
        XCTAssertEqual(g.runs.filter { $0.kind == .curved }.count, 2)
        XCTAssertEqual(g.lumberNeeded, 60, accuracy: 1e-9)
    }

    func testReportsAndIFC() {
        let (p, h) = drawing()
        let m = HardscapeBuilder.build(h, project: p)
        let r = ReportDocument.hardscapes([m], project: p)
        XCTAssertEqual(r.title, "Hardscape Quantities"); XCTAssertEqual(r.tables.map { $0.heading ?? "" }, ["Hardscapes", "Courses", "Materials"])
        XCTAssertEqual(r.tables[0].rows[0][2], "800.00"); XCTAssertEqual(r.tables[1].rows.count, 2)
        XCTAssertEqual(r.tables[1].rows[0][4], "6 in"); XCTAssertEqual(r.tables[1].rows[0][6], String(format: "%.2f", 400.0 / 27))
        XCTAssertTrue(r.csv.contains("Concrete 4000 psi")); XCTAssertTrue(r.text.contains("Plan area: 800.00 ft²"))
        let f = FormworkBuilder.takeoff(edges: [FormworkBuilder.Edge(owner: h.name, ring: m.ring, thickness: h.section.concreteThickness)], template: p.formworkTemplates[0], metric: false)
        let fr = ReportDocument.formwork(f, subtitle: h.name, project: p)
        XCTAssertEqual(fr.tables.map { $0.heading ?? "" }, ["Materials to buy", "Cut list", "Forms"])
        XCTAssertTrue(fr.tables[0].rows.contains { $0[0] == "Form board 2x6" && $0[1] == "16 ft" })
        XCTAssertTrue(fr.tables[0].rows.contains { $0[0] == "Wood stake 1x2" && $0[1] == "18 in" })
        XCTAssertTrue(fr.facts.contains { $0.label == "Form length" && $0.value.hasPrefix("120.0") })

        let ifc = IFCWriter.write(project: p)
        XCTAssertEqual(ifc.components(separatedBy: "=IFCSLAB(").count - 1, 2)
        XCTAssertTrue(ifc.contains(".PAVING.")); XCTAssertTrue(ifc.contains("IFCTRIANGULATEDFACESET")); XCTAssertTrue(ifc.contains("'Pad - Surface'"))
        XCTAssertTrue(ifc.contains("Qto_SlabBaseQuantities")); XCTAssertTrue(ifc.contains("IFCMATERIAL('Concrete 4000 psi')"))
        XCTAssertFalse(IFCWriter.write(project: p, hardscapeIDs: []).contains("IFCSLAB"))
        XCTAssertEqual(IFCWriter.localOrigin(project: p), Point2D(x: 0, y: 0))
    }
    func testAgentsGetHardscapeAndFormworkReports() throws {
        let (p, _) = drawing()
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hardscape-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = AgentFileHost(project: p, url: folder.appendingPathComponent("Site.civil"))
        let server = MCPServer(name: "t", version: "1", instructions: "", tools: AgentToolbox.tools(host: host))
        func call(_ tool: String, _ arguments: JSONValue) -> (text: String, isError: Bool) {
            let request: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
            let reply = JSONValue(data: server.handle(request.data)!)!["result"]!
            return (reply["content"]?.array?.first?["text"]?.string ?? "", reply["isError"]?.bool ?? false)
        }
        XCTAssertEqual(JSONValue(data: Data(call("get_drawing", [:]).text.utf8))?["hardscapes"]?.array?.first?["name"]?.string, "Pad")
        let quantities = call("create_report", ["report": "hardscape"])
        XCTAssertFalse(quantities.isError, quantities.text)
        XCTAssertTrue(quantities.text.contains("Hardscape Quantities")); XCTAssertTrue(quantities.text.contains("Concrete 4000 psi"))
        let forms = call("create_report", ["report": "formwork", "hardscape": "pad", "template": "Lumber and steel stakes", "pdf": "auto"])
        XCTAssertFalse(forms.isError, forms.text)
        XCTAssertTrue(forms.text.contains("Form board 2x6")); XCTAssertTrue(forms.text.contains("Steel nail stake"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Site - Formwork Report.pdf").path))
        XCTAssertTrue(call("create_report", ["report": "hardscape", "hardscape": "Patio"]).text.contains("There are: Pad"))
        XCTAssertTrue(call("create_report", ["report": "formwork", "template": "Steel"]).text.contains("no formwork template"))
    }
    func testAgentsBuildHardscapes() throws {
        var p = Project(name: "Site", linearUnit: .foot)
        p.points = [(0.0, 0.0), (100, 0), (100, 100), (0, 100)].enumerated().map { CogoPoint(number: $0.offset + 1, location: Point3D(x: $0.element.0, y: $0.element.1, z: 100), rawDescription: "G") }
        let ground = SurfaceBuilder.build(definition: [.points([1, 2, 3, 4])], project: p, maximumTriangleLength: nil)
        p.surfaces = [TinSurface(name: "EG", vertices: ground.vertices, triangles: ground.triangles)]
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hardscape-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = AgentFileHost(project: p, url: folder.appendingPathComponent("Site.civil"))
        let server = MCPServer(name: "t", version: "1", instructions: "", tools: AgentToolbox.tools(host: host))
        func call(_ tool: String, _ arguments: JSONValue) -> (text: String, isError: Bool) {
            let request: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": .string(tool), "arguments": arguments]]
            let reply = JSONValue(data: server.handle(request.data)!)!["result"]!
            return (reply["content"]?.array?.first?["text"]?.string ?? "", reply["isError"]?.bool ?? false)
        }
        func json(_ r: (text: String, isError: Bool), file: StaticString = #filePath, line: UInt = #line) -> JSONValue {
            XCTAssertFalse(r.isError, r.text, file: file, line: line)
            return JSONValue(data: Data(r.text.utf8)) ?? .null
        }
        // The catalog says what there is to build with.
        let catalog = json(call("list_catalog", [:]))
        XCTAssertEqual(catalog["pavement_sections"]?.array?.count, 7); XCTAssertEqual(catalog["thickness_unit"]?.string, "inches")
        XCTAssertEqual(catalog["pavement_sections"]?.array?.first?["courses"]?.array?.first?["thickness"]?.double, 4)
        XCTAssertEqual(catalog["formwork_templates"]?.array?.first?["stake_spacing"]?.double, 3)

        // From vertices and courses in one call: the breaklines are made, the pavement is 6 in on 4 in.
        let made = json(call("create_hardscape", ["name": "Patio", "vertices": [[10, 10, 101], [50, 10, 101], [50, 30, 101.4], [10, 30, 101.4]],
                                                  "grade_break_vertices": [[[30, 10, 101.3], [30, 30, 101.7]]],
                                                  "courses": [["material": "concrete", "spec": "4000 psi", "thickness": 6], ["course": "Base", "material": "gravel", "thickness": 4]],
                                                  "subgrade_surface": true, "save_section": true, "section_name": "Patio section"]))
        XCTAssertEqual(made["result"]?.string, "created"); XCTAssertEqual(made["plan_area"]?.double, 800)
        XCTAssertEqual(made["breaklines_added"]?.array?.compactMap(\.string), ["Patio edge", "Patio break"])
        XCTAssertEqual(made["thickness"]?.double, 10); XCTAssertEqual(made["courses"]?.array?.count, 2)
        XCTAssertEqual(made["courses"]?.array?[0]["volume"]?.double ?? 0, 800 * 0.5 / 27, accuracy: 1e-3)
        XCTAssertEqual(made["courses"]?.array?[1]["material"]?.string, "aggregate")
        XCTAssertEqual(made["grade_break_segments_held"]?.string, "1 of 1")
        XCTAssertEqual(made["surfaces"]?.array?.compactMap(\.string), ["Patio Finish Surface", "Patio Subgrade"])
        XCTAssertEqual(host.project.hardscapes.count, 1); XCTAssertTrue(host.project.pavementSections.contains { $0.name == "Patio section" })
        // It is in the drawing's summary, and its surfaces read like any other.
        let drawing = json(call("get_drawing", [:]))
        XCTAssertEqual(drawing["hardscapes"]?.array?.first?["name"]?.string, "Patio")
        XCTAssertEqual(drawing["derived_surfaces"]?.array?.compactMap { $0["name"]?.string }, ["Patio Finish Surface", "Patio Subgrade"])
        XCTAssertEqual(drawing["breaklines"]?.array?.first?["closed"]?.bool, true)
        let heights = json(call("sample_surface", ["surface": "Patio Subgrade", "points": [[30, 20], [20, 10]]]))
        XCTAssertEqual(heights["elevations"]?.array?[0].double ?? 0, 101.5 - 10.0 / 12, accuracy: 1e-3)
        XCTAssertEqual(heights["elevations"]?.array?[1].double ?? 0, 101.15 - 10.0 / 12, accuracy: 1e-3)
        XCTAssertTrue(call("create_report", ["report": "volumes", "base": "EG", "comparison": "Patio Finish Surface"]).text.contains("Fill"))

        // By name, from a section; an update in place; and what goes wrong said plainly.
        _ = json(call("add_breaklines", ["lines": [["name": "Walk", "closed": true, "vertices": [[60, 10, 100.5], [90, 10, 100.5], [90, 15, 100.5], [60, 15, 100.5]]]]]))
        let walk = json(call("create_hardscape", ["perimeter": "walk", "section": "concrete walk"]))
        XCTAssertEqual(walk["name"]?.string, "Hardscape"); XCTAssertEqual(walk["section"]?.string, "Concrete walk, 4 in on 4 in base"); XCTAssertEqual(walk["plan_area"]?.double, 150)
        let again = json(call("create_hardscape", ["name": "hardscape", "perimeter": "Walk", "material": "asphalt", "thickness": 3, "replace": true]))
        XCTAssertEqual(again["result"]?.string, "updated"); XCTAssertEqual(host.project.hardscapes.count, 2); XCTAssertEqual(again["courses"]?.array?.count, 1)
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Walk", "material": "concrete", "thickness": 600]).text.contains("Thicknesses are in inches"))
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Curb", "material": "concrete", "thickness": 4]).text.contains("There are: Patio edge, Patio break, Walk"))
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Walk"]).text.contains("Say what the hardscape is made of"))
        XCTAssertTrue(call("create_hardscape", ["vertices": [[0, 0, 1], [5, 0, 1], [10, 0, 1]], "material": "concrete", "thickness": 4]).isError)
        XCTAssertEqual(host.project.hardscapes.count, 2)
        XCTAssertEqual(json(call("get_hardscape", [:]))["hardscapes"]?.array?.count, 2)
        XCTAssertEqual(json(call("get_hardscape", ["hardscape": "patio"]))["perimeter"]?.string, "Patio edge")

        // A template of the agent's own, the formwork from it, and the IFC file.
        let template = json(call("save_formwork_template", ["name": "Steel at 4", "based_on": "Lumber and wood stakes", "stake": "steel", "stake_spacing": 4, "stock_lengths": [16, 12, 8], "board": "2x6", "stake_embedment": 18]))
        XCTAssertEqual(template["result"]?.string, "added"); XCTAssertEqual(template["stake"]?.string, "Steel nail stake 3/4 in"); XCTAssertEqual(template["stake_embedment"]?.double, 18)
        XCTAssertEqual(host.project.formworkTemplates.count, 3)
        XCTAssertTrue(call("save_formwork_template", ["name": "X", "board": "2x5"]).text.contains("The boards are"))
        let forms = call("create_report", ["report": "formwork", "template": "steel at 4"])
        XCTAssertFalse(forms.isError, forms.text); XCTAssertTrue(forms.text.contains("Steel nail stake")); XCTAssertTrue(forms.text.contains("at up to 4.00 ft"))
        let ifc = call("export_ifc", ["path": "out", "hardscapes": ["Patio"]])
        XCTAssertFalse(ifc.isError, ifc.text); XCTAssertTrue(ifc.text.contains("1 hardscape (2 courses"))
        let text = try String(contentsOf: folder.appendingPathComponent("out.ifc"), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "=IFCSLAB(").count - 1, 2)
        XCTAssertTrue(call("render_3d", [:]).text.contains("needs the drawing open"))
        // And taken away again: the hardscape goes, its breaklines stay.
        XCTAssertTrue(call("delete_objects", ["hardscapes": ["Patio"]]).text.contains("1 hardscapes"))
        XCTAssertEqual(host.project.hardscapes.map(\.name), ["Hardscape"]); XCTAssertEqual(host.project.sites[0].featureLines.count, 3)
        let names = Set((JSONValue(data: server.handle((["jsonrpc": "2.0", "id": 2, "method": "tools/list"] as JSONValue).data)!)?["result"]?["tools"]?.array ?? []).compactMap { $0["name"]?.string })
        XCTAssertTrue(names.isSuperset(of: ["create_hardscape", "get_hardscape", "save_formwork_template", "export_ifc", "render_3d"]))

        // Everything that goes with concrete, in one call: an island, joints, bars and a curb round it.
        XCTAssertEqual(json(call("list_catalog", [:]))["curb_sections"]?.array?.count, 4)
        let court = json(call("create_hardscape", ["name": "Court", "vertices": [[0, 40, 100], [40, 40, 100], [40, 60, 100], [0, 60, 100]],
                                                   "island_vertices": [[[15, 47, 100], [25, 47, 100], [25, 53, 100], [15, 53, 100]]],
                                                   "material": "concrete", "thickness": 6, "joints": ["spacing": 10, "isolation": true],
                                                   "reinforcement": ["kind": "rebar", "bar": "4", "spacing": 18], "curbs": [["section": "vertical curb"]]]))
        XCTAssertEqual(court["plan_area"]?.double, 740); XCTAssertEqual(court["islands_cut_out"]?.double, 1)
        XCTAssertEqual(court["breaklines_added"]?.array?.compactMap(\.string), ["Court edge", "Court island"])
        XCTAssertEqual(court["joints"]?["control_joint_length"]?.double, 84); XCTAssertEqual(court["joints"]?["isolation_joint_length"]?.double, 152)
        XCTAssertEqual(court["reinforcement"]?["what"]?.string, "#4 at 18 in each way"); XCTAssertGreaterThan(court["reinforcement"]?["stock_bars"]?.double ?? 0, 20)
        XCTAssertEqual(court["curbs"]?.array?.first?["length"]?.double, 120); XCTAssertEqual(court["curbs"]?.array?.first?["kind"]?.string, "vertical")
        let report = call("create_report", ["report": "hardscape", "hardscape": "Court"]).text
        for heading in ["Curbs and edges", "Joints", "Reinforcement", "Concrete in curbs and edges", "Court (1 island)"] { XCTAssertTrue(report.contains(heading), heading) }
        // An update that says nothing about them keeps them; false takes one away.
        let kept = json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 8, "replace": true, "reinforcement": false]))
        XCTAssertEqual(kept["islands_cut_out"]?.double, 1); XCTAssertNotNil(kept["joints"]); XCTAssertNil(kept["reinforcement"]); XCTAssertEqual(kept["curbs"]?.array?.count, 1)
        // Forms: reused between pours and priced.
        _ = json(call("save_formwork_template", ["name": "Reused", "reuse_forms": true, "board_costs": ["2x8": 1.5], "stake_cost": 0.6]))
        let reused = call("create_report", ["report": "formwork", "template": "Reused"]).text
        XCTAssertTrue(reused.contains("island 1")); XCTAssertTrue(reused.contains("Cost:")); XCTAssertTrue(reused.contains("curb"))
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Court edge", "material": "concrete", "thickness": 6, "curbs": [["section": "granite"]]]).text.contains("There are: Vertical curb"))
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Court edge", "material": "concrete", "thickness": 6, "island_vertices": [[[35, 47, 100], [55, 47, 100], [55, 53, 100]]]]).text.contains("island"))
        // A curb of the agent's own size, kept in the drawing's list; joint depth and bar details as given.
        let custom = json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 8, "replace": true,
                                                    "curbs": [["kind": "curb and gutter", "width": 8, "height": 7, "depth": 8, "gutter_width": 16, "save_as": "City C&G"], ["section": "thickened", "depth": 16]],
                                                    "joints": ["spacing": 12, "depth": 2, "kind": "tooled"],
                                                    "reinforcement": ["kind": "rebar", "bar": "#5", "spacing": 12, "stock_length": 40, "cover": 2, "layers": 2]]))
        XCTAssertEqual(custom["curbs"]?.array?.map { $0["section"]?.string ?? "" }, ["City C&G", "Thickened edge 12 x 12 (resized)"])
        XCTAssertEqual(custom["curbs"]?.array?[0]["width"]?.double, 8); XCTAssertEqual(custom["curbs"]?.array?[1]["depth"]?.double, 16)
        XCTAssertEqual(custom["joints"]?["depth"]?.double, 2); XCTAssertEqual(custom["joints"]?["kind"]?.string, "Tooled"); XCTAssertEqual(custom["joints"]?["spacing"]?.double, 12)
        XCTAssertEqual(custom["reinforcement"]?["what"]?.string, "#5 at 12 in each way, 2 mats"); XCTAssertEqual(custom["reinforcement"]?["stock_length"]?.double, 40)
        XCTAssertTrue(host.project.curbSections.contains { $0.name == "City C&G" && abs($0.gutterWidth - 16.0 / 12) < 1e-9 })
        XCTAssertEqual(json(call("list_catalog", [:]))["curb_sections"]?.array?.count, 5)
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Court edge", "material": "concrete", "thickness": 6, "curbs": [["kind": "vertical", "width": 600]]]).text.contains("Curb sizes are in inches"))
        XCTAssertTrue(call("create_hardscape", ["perimeter": "Court edge", "material": "concrete", "thickness": 6, "joints": ["depth": 9]]).text.contains("less than the concrete thickness"))
        let slabs = try String(contentsOf: { _ = call("export_ifc", ["path": "court", "hardscapes": ["Court"]]); return folder.appendingPathComponent("court.ifc") }(), encoding: .utf8)
        XCTAssertTrue(slabs.contains("IFCBUILDINGELEMENTPROXY")); XCTAssertTrue(slabs.contains("'KERB'"))
        // Surfaces from hardscapes: finish grade and subgrade of the court, on top of its finish surface.
        let levels = json(call("hardscape_surfaces", ["hardscapes": ["Court"], "finish_grade": true, "subgrade": true]))["hardscapes"]?.array?.first
        XCTAssertEqual(levels?["surfaces"]?.array?.compactMap { $0["surface"]?.string }, ["Court Finish Surface", "Court Finish Grade", "Court Subgrade"])
        XCTAssertEqual(levels?["surfaces"]?.array?.compactMap { $0["depth_below_finish_surface"]?.double }, [0, 8, 8]); XCTAssertNotNil(levels?["note"]?.string)   // 8 in of concrete, no base
        XCTAssertTrue(json(call("get_surface", ["surface": "Court Finish Grade"]))["triangles"]?.double ?? 0 > 0)
        XCTAssertEqual(json(call("get_hardscape", ["hardscape": "Court"]))["levels"]?.array?.count, 3)
        let fewer = json(call("hardscape_surfaces", ["finish_grade": false]))["hardscapes"]?.array ?? []
        XCTAssertFalse(fewer.contains { ($0["surfaces"]?.array ?? []).contains { $0["level"]?.string == "finishGrade" } })
        XCTAssertTrue(call("hardscape_surfaces", ["hardscapes": ["Court"]]).text.contains("Say which levels"))
        XCTAssertTrue(call("hardscape_surfaces", ["hardscapes": ["Nowhere"], "subgrade": true]).isError)
        // Expansion joints, with a void cap and Sikaflex by the tube; the tube's length of joint is the drawing's to set.
        XCTAssertEqual(catalog["sealant_tubes"]?.array?.count, 3); XCTAssertTrue(catalog["expansion_joint_sizes"]?.array?.contains(.string("3/4 in x 6 in")) ?? false)
        let jointed = json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true,
                                                     "expansion_joints": ["spacing": 30, "direction": "both", "size": "3/4 in x 6 in", "void_cap": true, "tube": "20 oz", "length_per_tube": 18]]))["expansion_joints"]
        XCTAssertEqual(jointed?["size"]?.string, "3/4 in x 6 in"); XCTAssertEqual(jointed?["direction"]?.string, "both"); XCTAssertEqual(jointed?["void_cap"]?.bool, true)
        XCTAssertEqual(jointed?["tube"]?.string, "20 oz sausage"); XCTAssertEqual(jointed?["length_per_tube"]?.double, 18); XCTAssertEqual(jointed?["sealant_product"]?.string, "Sikaflex")
        let run = jointed?["length"]?.double ?? 0
        XCTAssertGreaterThan(run, 0); XCTAssertEqual(jointed?["tubes"]?.double, (run / 18).rounded(.up)); XCTAssertEqual(jointed?["filler_lengths"]?.double, (run / 10).rounded(.up))
        XCTAssertEqual(jointed?["void_cap_lengths"]?.double, (run / 10).rounded(.up))
        XCTAssertEqual(host.project.sealantTubes.first { $0.name == "20 oz sausage" }?.coverage, 18)
        let tubes = json(call("save_sealant_tube", ["name": "20 oz sausage", "length_per_tube": 9]))["sealant_tubes"]?.array
        XCTAssertEqual(tubes?.first { $0["name"]?.string == "20 oz sausage" }?["length_per_tube"]?.double, 9)
        XCTAssertEqual(json(call("get_hardscape", ["hardscape": "Court"]))["expansion_joints"]?["tubes"]?.double, (run / 9).rounded(.up))
        XCTAssertEqual(json(call("save_sealant_tube", ["name": "Pail", "length_per_tube": 500]))["sealant_tubes"]?.array?.count, 4)
        XCTAssertEqual(json(call("save_sealant_tube", ["name": "Pail", "remove": true]))["sealant_tubes"]?.array?.count, 3)
        XCTAssertTrue(call("create_report", ["report": "hardscape"]).text.contains("Expansion joint materials"))
        XCTAssertTrue(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true, "expansion_joints": ["size": "2 in"]]).text.contains("There are: 3/8 in x 4 in"))
        XCTAssertTrue(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true, "expansion_joints": ["tube": "bucket"]]).text.contains("save_sealant_tube"))
        XCTAssertNotNil(json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true]))["expansion_joints"])     // kept when not mentioned
        XCTAssertNil(json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true, "expansion_joints": false]))["expansion_joints"])
        // A thickened edge is as wide as asked (18 in), and wider at the slab's underside only when it is given a taper.
        func footing(_ taper: Double?) -> JSONValue? {
            var curb: [String: JSONValue] = ["kind": "thickened edge", "width": 18, "depth": 24]
            if let taper { curb["taper"] = .number(taper) }
            return json(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true, "curbs": [.object(curb)]]))["curbs"]?.array?.first
        }
        XCTAssertEqual(footing(nil)?["reach_under_slab"]?.double, 18); XCTAssertEqual(footing(nil)?["taper"]?.double, 0)
        XCTAssertEqual(footing(1)?["reach_under_slab"]?.double, 36); XCTAssertEqual(footing(1)?["taper"]?.double, 1)
        XCTAssertTrue(call("create_hardscape", ["name": "Court", "perimeter": "Court edge", "material": "concrete", "thickness": 6, "replace": true, "curbs": [["kind": "thickened edge", "taper": 40]]]).text.contains("taper"))
    }
    // MARK: Islands, joints, reinforcement, curbs

    func testAnIslandIsCutOut() {
        let island = rect(10, 6, z: { _, _ in 100.2 }, x0: 15, y0: 7)
        let m = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [], islands: [island])
        XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        XCTAssertEqual(m.rings.count, 2); XCTAssertEqual(m.planArea, 800 - 60, accuracy: 1e-9)
        XCTAssertLessThan(PolygonGeometry.signedArea(m.rings[1].map(\.plan)), 0)       // the island runs clockwise
        XCTAssertEqual(m.perimeter, 120, accuracy: 1e-9); XCTAssertEqual(m.islandPerimeter, 32, accuracy: 1e-9)
        XCTAssertEqual(m.layers[0].volume, 370, accuracy: 1e-9)
        // The solid has a wall round the hole and is still closed.
        let mesh = m.solid(of: m.layers[0])
        XCTAssertEqual(mesh.volume, 370, accuracy: 1e-9)
        var edges: [String: Int] = [:]
        for t in mesh.triangles { for (a, b) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] { edges["\(a)>\(b)", default: 0] += 1 } }
        XCTAssertTrue(edges.allSatisfy { key, n in let p = key.split(separator: ">"); return n == 1 && edges["\(p[1])>\(p[0])"] == 1 }, "the solid is not closed")
        // The island's elevations are the finish grade at its edge; nothing is paved inside it.
        let q = SurfaceQuery(surface: m.finishSurface(unit: .foot))
        XCTAssertNil(q.elevation(at: Point2D(x: 20, y: 10)))
        XCTAssertEqual(q.elevation(at: Point2D(x: 15, y: 10))!, 100.2, accuracy: 1e-9)
        XCTAssertEqual(q.elevation(at: Point2D(x: 7.5, y: 10))!, 100.1, accuracy: 1e-9)
        // A grade break stops at the island; an island across the edge is refused.
        let ridge = [Point3D(x: 0, y: 10, z: 100), Point3D(x: 40, y: 10, z: 100)]
        let cut = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [ridge], islands: [island])
        XCTAssertEqual(cut.breakSegments, 2); XCTAssertEqual(cut.enforcedSegments, 2); XCTAssertEqual(cut.planArea, 740, accuracy: 1e-9)
        let outside = HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [], islands: [rect(10, 6, x0: 35, y0: 7)])
        XCTAssertEqual(outside.rings.count, 1); XCTAssertEqual(outside.planArea, 800, accuracy: 1e-9)
        XCTAssertTrue(outside.warnings.contains { $0.contains("island") })
    }

    func testJointsKeepPanelsWithinTheSpacing() {
        var h = hardscape()
        h.joints = JointSpec(spacing: 10, isolation: true, isolationMaterial: "1/2 in fibre")
        let m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        // 40 ft is four panels (three joints of 20 ft), 20 ft is two (one joint of 40 ft).
        XCTAssertEqual(m.jointLines.count, 4); XCTAssertEqual(m.jointLength, 100, accuracy: 1e-9)
        XCTAssertEqual(m.isolationLength, 120, accuracy: 1e-9)
        h.joints = JointSpec(spacing: 12)
        let wider = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(wider.jointLength, 3 * 20 + 40, accuracy: 1e-9)          // 40 / 12 still needs four panels; 20 / 12 two
        XCTAssertEqual(wider.isolationLength, 0)
        // Joints stop at an island, and the isolation joint goes round it too.
        h.joints = JointSpec(spacing: 10, isolation: true)
        let holed = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [], islands: [rect(10, 6, x0: 15, y0: 7)])
        XCTAssertEqual(holed.jointLength, 100 - 6 - 10, accuracy: 1e-9)           // the joint at x 20 loses 6, the one at y 10 loses 10
        XCTAssertEqual(holed.isolationLength, 152, accuracy: 1e-9)
        let s = JointSpec.suggested(thickness: 0.5, metric: false)
        XCTAssertEqual(s.spacing, 15, accuracy: 1e-9); XCTAssertEqual(JointSpec.suggested(thickness: 4.0 / 12, metric: false).spacing, 10, accuracy: 1e-9)
        XCTAssertEqual(JointSpec.suggested(thickness: 0.1, metric: true).spacing, 3, accuracy: 1e-9)
    }

    func testExpansionJointsVoidCapAndSealant() throws {
        // Filler sizes, and the one a slab starts from: the usual width, as deep as the slab or the next size down.
        XCTAssertEqual(ExpansionJointSize.suggested(thickness: 4.0 / 12, metric: false).name, "1/2 in x 4 in")
        XCTAssertEqual(ExpansionJointSize.suggested(thickness: 0.5, metric: false).name, "1/2 in x 6 in")
        XCTAssertEqual(ExpansionJointSize.suggested(thickness: 5.0 / 12, metric: false).name, "1/2 in x 4 in")
        XCTAssertEqual(ExpansionJointSize.suggested(thickness: 0.15, metric: true).name, "12 x 150 mm")
        XCTAssertTrue(ExpansionJointSize.stock(metric: false).map(\.name).contains("1/2 in x 3-1/2 in"))
        XCTAssertEqual(SealantTube.stock(metric: false).map(\.name), ["10.1 oz cartridge", "20 oz sausage", "29 oz cartridge"])
        XCTAssertEqual(SealantTube.stock(metric: false).map(\.coverage), [12, 24, 35])

        // An 80 by 40 slab, joints across its length every 40 ft: one joint across the middle, 40 ft long.
        var h = hardscape()
        var e = ExpansionJointSpec.suggested(thickness: 0.5, metric: false)
        XCTAssertEqual(e.spacing, 40); XCTAssertEqual(e.direction, .across); XCTAssertFalse(e.voidCap); XCTAssertFalse(e.sealant)
        h.expansionJoints = e
        var m = HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: [])
        var t = try XCTUnwrap(m.expansion)
        XCTAssertEqual(t.joints, 1); XCTAssertEqual(t.length, 40, accuracy: 1e-9); XCTAssertEqual(m.expansionLines.count, 1)
        XCTAssertEqual(m.expansionLines[0].0.x, 40, accuracy: 1e-9); XCTAssertEqual(m.expansionLines[0].0.z, 100, accuracy: 1e-9)
        XCTAssertEqual(t.fillerPieces, 4); XCTAssertEqual(t.stockLength, 10)                       // 10 ft lengths
        XCTAssertEqual(t.voidCapPieces, 0); XCTAssertEqual(t.tubes, 0); XCTAssertTrue(m.warnings.isEmpty, "\(m.warnings)")
        // With a void cap and Sikaflex: the same length of each, and tubes at the tube's feet per tube.
        e.voidCap = true; e.sealant = true
        h.expansionJoints = e
        t = try XCTUnwrap(HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: []).expansion)
        XCTAssertEqual(t.voidCapLength, 40, accuracy: 1e-9); XCTAssertEqual(t.voidCapPieces, 4)
        XCTAssertEqual(t.sealantLength, 40, accuracy: 1e-9); XCTAssertEqual(t.tubes, 4)             // 40 ft at 12 ft a tube
        e.tube.coverage = 6.1
        h.expansionJoints = e
        XCTAssertEqual(HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: []).expansion?.tubes, 7)
        e.tube = SealantTube.stock(metric: false)[2]
        // The other way, and both ways: every 30 ft is two joints across (80 ft in three) and one along (40 ft in two).
        e.spacing = 30; e.direction = .along
        h.expansionJoints = e
        t = try XCTUnwrap(HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: []).expansion)
        XCTAssertEqual(t.joints, 1); XCTAssertEqual(t.length, 80, accuracy: 1e-9)
        e.direction = .both
        h.expansionJoints = e
        m = HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: [])
        t = try XCTUnwrap(m.expansion)
        XCTAssertEqual(t.joints, 3); XCTAssertEqual(t.length, 160, accuracy: 1e-9); XCTAssertEqual(t.fillerPieces, 16); XCTAssertEqual(t.tubes, 5)   // 160 ft at 35 ft a tube
        XCTAssertEqual(Set(m.expansionLines.filter { abs($0.0.x - $0.1.x) < 1e-9 }.map { ($0.0.x * 1000).rounded() / 1000 }), [26.667, 53.333])
        // Control joints divide what lies between the expansion joints, and never fall on one.
        e.spacing = 40; e.direction = .across
        h.expansionJoints = e; h.joints = JointSpec(spacing: 15)
        m = HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: [])
        let across = m.jointLines.filter { abs($0.0.x - $0.1.x) < 1e-9 }.map { ($0.0.x * 1000).rounded() / 1000 }.sorted()
        XCTAssertEqual(across, [13.333, 26.667, 53.333, 66.667])
        XCTAssertEqual(m.jointLength, 4 * 40 + 2 * 80, accuracy: 1e-9); XCTAssertEqual(m.expansion?.length ?? 0, 40, accuracy: 1e-9)
        h.expansionJoints = nil
        XCTAssertEqual(HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: []).jointLines.filter { abs($0.0.x - $0.1.x) < 1e-9 }.count, 5)   // one of them at 40
        h.joints = nil; h.expansionJoints = e
        // An island cuts a joint; a spacing wider than the slab, a filler deeper than it and asphalt each say so.
        m = HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: [], islands: [rect(10, 10, x0: 35, y0: 15)])
        XCTAssertEqual(m.expansion?.length ?? 0, 30, accuracy: 1e-9); XCTAssertEqual(m.expansionLines.count, 2); XCTAssertEqual(m.expansion?.joints, 1)
        e.spacing = 100; e.size = ExpansionJointSize.stock(metric: false).last!
        h.expansionJoints = e
        m = HardscapeBuilder.build(h, perimeter: rect(80, 40), gradeBreaks: [])
        XCTAssertEqual(m.expansion?.joints, 0); XCTAssertTrue(m.warnings.contains { $0.contains("wider than the slab") }); XCTAssertTrue(m.warnings.contains { $0.contains("deeper than the concrete") })
        var tar = hardscape(PavementSection.stock(metric: false)[3]); tar.expansionJoints = e
        XCTAssertTrue(HardscapeBuilder.build(tar, perimeter: rect(80, 40), gradeBreaks: []).warnings.contains { $0.contains("not concrete") })

        // Saved with the drawing; a hardscape saved before expansion joints has none.
        var (p, pad) = drawing()
        e = ExpansionJointSpec.suggested(thickness: 0.5, metric: false, tubes: p.sealantTubes)
        e.spacing = 20; e.voidCap = true; e.sealant = true
        pad.expansionJoints = e
        p.hardscapes = [pad]
        XCTAssertNil(p.sealantTubeLibrary); XCTAssertEqual(p.sealantTubes.count, 3)
        XCTAssertEqual(try ProjectCodec.decode(try ProjectCodec.encode(p)).hardscapes[0].expansionJoints, e)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(pad)) as? [String: Any])
        old["expansionJoints"] = nil
        XCTAssertNil(try JSONDecoder().decode(Hardscape.self, from: JSONSerialization.data(withJSONObject: old)).expansionJoints)
        // The drawing's tube sizes: a new length of joint per tube reaches the hardscapes that use the size.
        var tube = p.sealantTubes[0]; tube.coverage = 8
        p.saveSealantTube(tube)
        XCTAssertEqual(p.sealantTubeLibrary?.count, 3); XCTAssertEqual(p.hardscapes[0].expansionJoints?.tube.coverage, 8)
        p.saveSealantTube(SealantTube(name: "5 gal pail", coverage: 700))
        XCTAssertEqual(p.sealantTubes.map(\.name).last, "5 gal pail")
        XCTAssertEqual(try ProjectCodec.decode(try ProjectCodec.encode(p)).sealantTubes, p.sealantTubes)
        // On the report: the joints of each hardscape, and what to buy over all of them.
        let pm = HardscapeBuilder.build(p.hardscapes[0], project: p)                 // 40 by 20: one joint across, 20 ft
        let r = ReportDocument.hardscapes([pm, pm], project: p)
        let joints = try XCTUnwrap(r.tables.first { $0.heading == "Expansion joints" })
        XCTAssertEqual(joints.columns.count, 12); XCTAssertEqual(joints.rows.count, 2)
        XCTAssertEqual(joints.rows[0], ["Pad", "1/2 in x 6 in", "20.00", "Across", "1", "20.00", "2", "20.00", "2", "10.1 oz cartridge", "8.00", "3"])
        let buy = try XCTUnwrap(r.tables.first { $0.heading == "Expansion joint materials" })
        XCTAssertEqual(buy.rows.map { $0[0] }, ["Expansion joint filler 1/2 in x 6 in", "Void cap, 1/2 in", "Sikaflex, 10.1 oz cartridge"])
        XCTAssertEqual(buy.rows.map { $0[2] }, ["4", "4", "5"])                      // 40 ft in all: four 10 ft lengths, five tubes at 8 ft
        XCTAssertNil(ReportDocument.hardscapes([HardscapeBuilder.build(hardscape(), perimeter: rect(40, 20), gradeBreaks: [])], project: p).tables.first { $0.heading == "Expansion joints" })
    }

    func testReinforcementTakeoff() {
        var h = hardscape()
        // Mesh: 800 ft² in 8 x 20 sheets lapped 6 in (7.5 x 19.5 net) is six sheets.
        h.reinforcement = .stock(.mesh, metric: false)
        var m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.reinforcement!.meshArea, 800, accuracy: 1e-9); XCTAssertEqual(m.reinforcement!.sheets, 6)
        // Bars at 18 in with 3 in clear: 27 bars the short way (19.5 ft each) and 14 the long way (39.5 ft, lapped).
        h.reinforcement = .stock(.rebar, metric: false)
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        let r = m.reinforcement!
        XCTAssertEqual(r.bars, 27 + 14); XCTAssertEqual(r.summary, "#4 at 18 in each way")
        let lap = 40 * 0.5 / 12
        XCTAssertEqual(r.barLength, 27 * 19.5 + 14 * (39.5 + 2 * lap), accuracy: 1e-6)      // a 39.5 ft bar is three pieces with two laps
        XCTAssertEqual(r.weight, r.barLength * 0.668, accuracy: 1e-6)
        XCTAssertEqual(r.lines.count, 41)
        XCTAssertGreaterThanOrEqual(Double(r.stockBars) * 20, r.barLength - 1e-6); XCTAssertLessThanOrEqual(r.stockBars, 27 + 14 * 3)
        XCTAssertEqual(r.lines[0].0.z, 100 - 0.25, accuracy: 1e-9)                          // at mid-depth of the concrete
        // Fibre by the concrete's volume only.
        h.reinforcement = .stock(.fibre, metric: false)
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.reinforcement!.weight, 400.0 / 27 * 1.5, accuracy: 1e-9)
        XCTAssertTrue(m.warnings.isEmpty)
        var asphalt = hardscape(PavementSection.single(.asphalt, thickness: 0.25, metric: false))
        asphalt.reinforcement = .stock(.mesh, metric: false)
        XCTAssertTrue(HardscapeBuilder.build(asphalt, perimeter: rect(40, 20), gradeBreaks: []).warnings.contains { $0.contains("not concrete") })
    }

    func testCurbsAndThickenedEdges() {
        let stock = CurbSection.stock(metric: false)
        let vertical = stock[0], gutter = stock[1], thick = stock[3]
        XCTAssertEqual(vertical.area(), 0.5 * 1.5, accuracy: 1e-12)
        // Curb and gutter: 24 in by 6 in under the pan and curb, the curb 6 x 6 above, less the 1 in fall of the pan.
        XCTAssertEqual(gutter.area(), 2 * 0.5 + 0.5 * 0.5 - 1.5 * (1.0 / 12) / 2, accuracy: 1e-9)
        XCTAssertEqual(gutter.outsideWidth, 2, accuracy: 1e-12)
        // A thickened edge 12 in deep under a 6 in slab: 6 in more for the 12 in of its width, its inside face plumb.
        XCTAssertEqual(thick.area(slab: 0.5), 0.5 * 1, accuracy: 1e-12); XCTAssertEqual(thick.area(slab: 1), 0)
        XCTAssertEqual(thick.insideWidth(slab: 0.5), 1, accuracy: 1e-12)
        // With a haunch at one to one the inside face leans back 6 in more at the slab's underside.
        var haunched = thick; haunched.taper = 1
        XCTAssertEqual(haunched.area(slab: 0.5), 0.5 * 1 + 0.5 * 0.5 / 2, accuracy: 1e-12); XCTAssertEqual(haunched.insideWidth(slab: 0.5), 1.5, accuracy: 1e-12)
        // A section saved before the taper was a setting reads as plumb.
        var saved = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(haunched)) as! [String: Any]
        XCTAssertEqual(saved["taper"] as? Double, 1)
        saved["taper"] = nil
        XCTAssertNil(try! JSONDecoder().decode(CurbSection.self, from: JSONSerialization.data(withJSONObject: saved)).taper)
        // Round the whole perimeter.
        var h = hardscape()
        h.edges = [HardscapeEdge(section: vertical)]
        var m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.curbs.count, 1)
        let c = m.curbs[0]
        XCTAssertTrue(c.closed && c.onPerimeter); XCTAssertEqual(c.length, 120, accuracy: 1e-9); XCTAssertEqual(c.volume, 90, accuracy: 1e-9)
        // The perimeter is the border of the work: the solid stands inside it, its back on the perimeter and
        // its face 6 in in, mitred at the corners.
        let mesh = c.mesh!
        XCTAssertTrue(c.inside)
        XCTAssertEqual(mesh.vertices.map(\.x).min()!, 0, accuracy: 1e-9); XCTAssertEqual(mesh.vertices.map(\.x).max()!, 40, accuracy: 1e-9)
        XCTAssertEqual(mesh.vertices.map(\.y).min()!, 0, accuracy: 1e-9); XCTAssertEqual(mesh.vertices.map(\.y).max()!, 20, accuracy: 1e-9)
        func inward(_ p: Point3D) -> Double { min(p.x, 40 - p.x, p.y, 20 - p.y) }
        XCTAssertEqual(mesh.vertices.map(inward).max()!, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mesh.vertices.map(\.z).max()!, 100.5, accuracy: 1e-9); XCTAssertEqual(mesh.vertices.map(\.z).min()!, 99, accuracy: 1e-9)
        XCTAssertEqual(mesh.volume, 0.75 * (120 - 4 * 0.5), accuracy: 1e-9)          // the mitred corners take half the width each
        XCTAssertEqual(c.backPath.map(\.x).max()!, 40, accuracy: 1e-9); XCTAssertEqual(c.facePath.map(\.x).max()!, 39.5, accuracy: 1e-9)
        // The slab and the base stop at the curb: each gives up the 6 in by 6 in the curb stands in.
        XCTAssertEqual(m.layers.map(\.displaced), [0.25 * 118, 0.25 * 118]); XCTAssertEqual(m.layers.map(\.volume), [400 - 29.5, 400 - 29.5])
        XCTAssertEqual(m.planArea, 800, accuracy: 1e-9)
        // Drawn a hair larger, so its faces show where they lie in the slab's.
        let shown = c.solid(inflatedBy: 0.004)!.vertices
        XCTAssertEqual(shown.map(\.x).min()!, -0.004, accuracy: 1e-9); XCTAssertEqual(shown.map(\.z).max()!, 100.504, accuracy: 1e-9)
        // Flipped, it stands beyond the perimeter, 6 in out all round, and takes nothing from the slab.
        h.edges = [HardscapeEdge(section: vertical, flip: true)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertFalse(m.curbs[0].inside)
        XCTAssertEqual(m.curbs[0].mesh!.vertices.map(\.x).min()!, -0.5, accuracy: 1e-9); XCTAssertEqual(m.curbs[0].mesh!.vertices.map(\.y).max()!, 20.5, accuracy: 1e-9)
        XCTAssertEqual(m.curbs[0].mesh!.volume, 0.75 * (120 + 4 * 0.5), accuracy: 1e-9)
        XCTAssertEqual(m.curbs[0].backPath.map(\.x).max()!, 40.5, accuracy: 1e-9); XCTAssertEqual(m.layers.map(\.volume), [400, 400])
        // Curb and gutter inside the perimeter: the back of the curb on it, the lip of the pan 24 in in.
        h.edges = [HardscapeEdge(section: gutter)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.curbs[0].mesh!.vertices.map(inward).max()!, 2, accuracy: 1e-9); XCTAssertEqual(m.curbs[0].mesh!.vertices.map(inward).min()!, 0, accuracy: 1e-9)
        XCTAssertEqual(m.curbs[0].gutterPath.map(\.x).max()!, 39.5, accuracy: 1e-9)   // the curb's face, 6 in in from its back
        // Along another line, to its right, or flipped to its left; an open one has ends.
        let line = [Point3D(x: 0, y: 30, z: 100), Point3D(x: 40, y: 30, z: 101)]
        let edge = HardscapeEdge(line: SuperlineRef(site: UUID(), line: UUID()), section: gutter)
        h.edges = [edge]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [], edgePaths: [edge.id: (line, false)])
        let run = m.curbs[0]
        XCTAssertFalse(run.closed); XCTAssertEqual(run.length, (1600.0 + 1).squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(run.mesh!.volume, gutter.area() * 40, accuracy: 1e-9)
        XCTAssertEqual(run.mesh!.vertices.map(\.y).min()!, 28, accuracy: 1e-9)       // to the right of a line running east
        var flipped = edge; flipped.flip = true
        h.edges = [flipped]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [], edgePaths: [edge.id: (line, false)])
        XCTAssertEqual(m.curbs[0].mesh!.vertices.map(\.y).max()!, 32, accuracy: 1e-9)
        // A thickened edge hangs inside, under the slab, and deepens the edge form.
        h.edges = [HardscapeEdge(section: thick)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.curbs[0].volume, 0.5 * 120, accuracy: 1e-9)
        XCTAssertEqual(m.curbs[0].mesh!.vertices.map(\.x).min()!, 0, accuracy: 1e-9); XCTAssertEqual(m.curbs[0].mesh!.vertices.map(\.z).min()!, 99, accuracy: 1e-9)
        // The solid reaches in under the slab by the width asked for and no further: 12 in from each edge of a
        // 40 by 20 slab, from the slab's underside (6 in down) to the full depth (12 in down).
        let under = m.curbs[0].mesh!.vertices
        func reach(_ p: Point3D) -> Double { min(p.x, 40 - p.x, p.y, 20 - p.y) }
        XCTAssertEqual(under.map(reach).max()!, 1, accuracy: 1e-9); XCTAssertEqual(under.map(reach).min()!, 0, accuracy: 1e-9)
        XCTAssertEqual(under.map(\.z).max()!, 99.5, accuracy: 1e-9)
        XCTAssertTrue(m.warnings.isEmpty)
        // A wider one is still only as wide as asked; one that reaches the middle of the slab says so.
        var wide = thick; wide.width = 3
        h.edges = [HardscapeEdge(section: wide)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertEqual(m.curbs[0].mesh!.vertices.map(reach).max()!, 3, accuracy: 1e-9); XCTAssertTrue(m.warnings.isEmpty)
        wide.width = 10
        h.edges = [HardscapeEdge(section: wide)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        XCTAssertTrue(m.warnings.contains { $0.contains("middle of the slab") })
        // Along a superline it hangs to the left of the line's direction, as wide as asked.
        let footing = HardscapeEdge(line: SuperlineRef(site: UUID(), line: UUID()), section: thick)
        h.edges = [footing]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [], edgePaths: [footing.id: ([Point3D(x: 5, y: 10, z: 100), Point3D(x: 35, y: 10, z: 100)], false)])
        let strip = m.curbs[0].mesh!.vertices
        XCTAssertEqual(strip.map(\.y).min()!, 10, accuracy: 1e-9); XCTAssertEqual(strip.map(\.y).max()!, 11, accuracy: 1e-9)
        XCTAssertEqual(m.curbs[0].mesh!.volume, 0.5 * 30, accuracy: 1e-9)
        h.edges = [HardscapeEdge(section: thick)]
        m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [])
        let forms = FormworkBuilder.edges(for: [m])
        XCTAssertEqual(forms.count, 1); XCTAssertEqual(forms[0].thickness, 1, accuracy: 1e-12)
        XCTAssertEqual(FormworkBuilder.takeoff(edges: forms, template: FormworkTemplate.stock(metric: false)[0], metric: false).runs.first!.boards, ["2x12"])
    }

    func testFormsForCurbsIslandsAndEdgesThatOnlyPartlyMeet() {
        let t = FormworkTemplate.stock(metric: false)[0]
        // A walk against the middle of a slab's side: only the 10 ft they share goes unformed.
        let slab = FormworkBuilder.Edge(owner: "Slab", ring: rect(40, 20), thickness: 0.5)
        let walk = FormworkBuilder.Edge(owner: "Walk", ring: rect(10, 30, x0: 15, y0: 20), thickness: 4.0 / 12)
        let f = FormworkBuilder.takeoff(edges: [slab, walk], template: t, metric: false)
        XCTAssertEqual(f.sharedLength, 10, accuracy: 1e-9); XCTAssertEqual(f.formLength, 120 + 80 - 10, accuracy: 1e-9)
        XCTAssertEqual(f.runs.filter { $0.owner == "Walk" }.map(\.length).sorted(), [10, 30, 30])
        // The other way round, the slab is second: its top side is formed either side of the walk.
        let g = FormworkBuilder.takeoff(edges: [walk, slab], template: t, metric: false)
        XCTAssertEqual(g.sharedLength, 10, accuracy: 1e-9)
        XCTAssertEqual(g.runs.filter { $0.owner == "Slab" }.map(\.length).sorted(), [15, 15, 20, 20, 40])
        // The shared stretch is formed at the taller of the two.
        let thin = FormworkBuilder.Edge(owner: "Thin", ring: rect(40, 20), thickness: 4.0 / 12)
        let deep = FormworkBuilder.Edge(owner: "Deep", ring: rect(40, 20, x0: 40), thickness: 0.75)
        let u = FormworkBuilder.takeoff(edges: [thin, deep], template: t, metric: false)
        XCTAssertEqual(u.runs.filter { $0.owner == "Thin" && $0.boards == ["2x10"] }.map(\.length), [20])        // 9 in: a 2x10
        // A slab with an island and a curb round it: the island is formed, the slab's rim is the curb's face.
        var h = hardscape()
        h.edges = [HardscapeEdge(section: CurbSection.stock(metric: false)[0])]
        let m = HardscapeBuilder.build(h, perimeter: rect(40, 20), gradeBreaks: [], islands: [rect(10, 6, x0: 15, y0: 7)])
        let edges = FormworkBuilder.edges(for: [m])
        XCTAssertEqual(edges.map(\.owner), ["Slab, Vertical curb 6 x 18 face", "Slab, Vertical curb 6 x 18 back", "Slab", "Slab, island 1"])
        let k = FormworkBuilder.takeoff(edges: edges, template: t, metric: false)
        XCTAssertEqual(k.sharedLength, 120, accuracy: 1e-9)
        XCTAssertEqual(k.formLength, 116 + 120 + 32, accuracy: 1e-9)                 // face (6 in in all round), back on the perimeter, island
        XCTAssertTrue(k.runs.filter { $0.owner == "Slab" }.isEmpty)
        XCTAssertTrue(k.runs.filter { $0.owner.hasSuffix("face") }.allSatisfy { $0.boards.count == 2 })       // an 18 in curb: two boards stacked
        XCTAssertEqual(k.runs.filter { $0.owner == "Slab, island 1" }.map(\.length).sorted(), [6, 6, 10, 10])
    }

    func testFormsReusedFromPourToPourAndPriced() {
        var t = FormworkTemplate.stock(metric: false)[0]
        let a = FormworkBuilder.Edge(owner: "A", ring: rect(40, 20), thickness: 0.5, pour: 0)
        let b = FormworkBuilder.Edge(owner: "B", ring: rect(40, 20, x0: 100), thickness: 0.5, pour: 1)
        let c = FormworkBuilder.Edge(owner: "C", ring: rect(48, 20, x0: 200), thickness: 0.5, pour: 2)
        let once = FormworkBuilder.takeoff(edges: [a, b, c], template: t, metric: false)
        XCTAssertEqual(once.pours, 3); XCTAssertEqual(once.lumberPurchased, 120 + 120 + 136, accuracy: 1e-9); XCTAssertEqual(once.lumberReused, 0)
        // Reused: the second pour is all from the first; the third's longer sides need two more 16 ft boards.
        t.reuseForms = true
        let again = FormworkBuilder.takeoff(edges: [a, b, c], template: t, metric: false)
        XCTAssertEqual(again.lumberSet, 376, accuracy: 1e-9)
        XCTAssertEqual(again.lumberPurchased, 120 + 32, accuracy: 1e-9); XCTAssertEqual(again.lumberReused, 376 - 152, accuracy: 1e-9)
        XCTAssertEqual(again.stakesSet, once.stakeCount); XCTAssertLessThan(again.stakeCount, once.stakeCount)
        XCTAssertEqual(again.stakeCount, FormworkBuilder.takeoff(edges: [c], template: t, metric: false).stakeCount)
        XCTAssertEqual(again.fasteners, once.fasteners)
        // Priced: boards by the foot, stakes and fasteners each.
        XCTAssertNil(again.cost)
        t.boardCosts = ["2x6": 1.25]; t.stakeCost = 0.5; t.fastenerCost = 0.02
        let priced = FormworkBuilder.takeoff(edges: [a, b, c], template: t, metric: false)
        XCTAssertEqual(priced.cost!, 152 * 1.25 + Double(priced.stakeCount) * 0.5 + Double(priced.fasteners) * 0.02, accuracy: 1e-9)
        XCTAssertEqual(priced.lumber[0].cost!, 190, accuracy: 1e-9)
        let back = try! JSONDecoder().decode(FormworkTemplate.self, from: try! JSONEncoder().encode(t))
        XCTAssertEqual(back, t)
    }
}
