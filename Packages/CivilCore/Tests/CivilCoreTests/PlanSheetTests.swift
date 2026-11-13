import XCTest
@testable import CivilCore

final class PlanSheetTests: XCTestCase {
    func testPageAndPlanViewGeometry() {
        var s = PlanSheet(paper: .ansiD, center: Point2D(x: 1000, y: 2000), unitsPerInch: 40)
        XCTAssertEqual(s.pageWidth, 34); XCTAssertEqual(s.pageHeight, 22)
        let content = s.contentFrame(.standard)
        XCTAssertEqual(content.x, 0.5); XCTAssertEqual(content.width, 33)
        XCTAssertEqual(content.y, 0.5 + 1.6, accuracy: 1e-9)
        XCTAssertEqual(content.height, 22 - 1 - 1.6, accuracy: 1e-9)
        let v = s.plan!
        XCTAssertEqual(v.frame, content)
        XCTAssertEqual(v.modelWidth, 33 * 40, accuracy: 1e-9)
        // North up: the corners are an axis-aligned box about the centre.
        let c = v.modelCorners
        XCTAssertEqual(c[0].x, 1000 - 660, accuracy: 1e-6); XCTAssertEqual(c[2].x, 1000 + 660, accuracy: 1e-6)
        XCTAssertEqual(c[0].y, 2000 - v.modelHeight / 2, accuracy: 1e-6)
        let p = v.pagePoint(of: v.center)
        XCTAssertEqual(p.x, content.midX, accuracy: 1e-9); XCTAssertEqual(p.y, content.midY, accuracy: 1e-9)
        XCTAssertTrue(v.shows(Point2D(x: 1500, y: 2100))); XCTAssertFalse(v.shows(Point2D(x: 1700, y: 2000)))
        s.portrait = true
        XCTAssertEqual(s.pageWidth, 22); XCTAssertEqual(s.pageHeight, 34)
        // A side title block takes width instead of height.
        s.portrait = false
        let side = s.contentFrame(.side)
        XCTAssertEqual(side.width, 33 - 3.6, accuracy: 1e-9); XCTAssertEqual(side.height, 21, accuracy: 1e-9)
        XCTAssertEqual(s.titleBlockFrame(.side).x, 34 - 0.5 - 3.6, accuracy: 1e-9)
    }

    func testALabelTakesAStripUnderTheView() {
        var v = SheetView(kind: .plan, frame: SheetRect(x: 1, y: 1, width: 10, height: 6), unitsPerInch: 20)
        XCTAssertEqual(v.labelHeight, 0.34, accuracy: 1e-9)
        XCTAssertEqual(v.contentFrame.y, 1.34, accuracy: 1e-9)
        XCTAssertEqual(v.modelHeight, (6 - 0.34) * 20, accuracy: 1e-9)
        v.showLabel = false
        XCTAssertEqual(v.contentFrame, v.frame)
        XCTAssertEqual(v.scaleLabel(unit: .foot), "1\" = 20'")
        var pr = SheetView(kind: .profile, frame: v.frame, unitsPerInch: 40, verticalExaggeration: 10)
        XCTAssertEqual(pr.scaleLabel(unit: .foot), "H: 1\" = 40'  V: 1\" = 4'")
        pr.verticalExaggeration = 1
        XCTAssertEqual(pr.scaleLabel(unit: .foot), "1\" = 40'")
        XCTAssertEqual(SheetView(kind: .blank, frame: v.frame).scaleLabel(unit: .foot), "NTS")
    }

    func testTwistTurnsTheModelOnThePage() {
        // Twist −90°: model north (+y) points right on the page, as when a north-running alignment is laid left to right.
        let v = SheetView(kind: .plan, frame: SheetRect(x: 0.5, y: 2, width: 16, height: 8), showLabel: false, center: .zero, unitsPerInch: 20, twist: -.pi / 2)
        let f = v.contentFrame
        let p = v.pagePoint(of: Point2D(x: 0, y: 100))
        XCTAssertEqual(p.x, f.midX + 5, accuracy: 1e-9)
        XCTAssertEqual(p.y, f.midY, accuracy: 1e-9)
        for (corner, expect) in zip(v.modelCorners, [(f.x, f.y), (f.maxX, f.y), (f.maxX, f.maxY), (f.x, f.maxY)]) {
            let q = v.pagePoint(of: corner)
            XCTAssertEqual(q.x, expect.0, accuracy: 1e-9); XCTAssertEqual(q.y, expect.1, accuracy: 1e-9)
        }
        XCTAssertEqual(v.modelBounds.width, v.modelHeight, accuracy: 1e-6, "turned a quarter, the frame's height runs east–west")
    }

    func testScalesLabelsAndFitting() {
        XCTAssertEqual(SheetScale.label(40, unit: .foot), "1\" = 40'")
        XCTAssertEqual(SheetScale.label(500 * 0.0254, unit: .meter), "1:500")
        XCTAssertEqual(SheetScale.unitsPerInch(number: 500, unit: .meter), 12.7, accuracy: 1e-12)
        XCTAssertEqual(SheetScale.fitting(width: 1200, height: 300, frameWidth: 33, frameHeight: 20, unit: .foot), 40)
        XCTAssertEqual(SheetScale.fitting(width: 100, height: 900, frameWidth: 33, frameHeight: 20, unit: .foot), 50)
        XCTAssertEqual(SheetScale.fitting(width: 33 * 1234, height: 10, frameWidth: 33, frameHeight: 20, unit: .foot), 1300)
        XCTAssertEqual(SheetScale.barDivision(40, unit: .foot), 40)
        XCTAssertEqual(SheetScale.barDivision(30, unit: .foot), 25)
        var v = SheetView(kind: .plan, frame: SheetRect(x: 0.5, y: 2.1, width: 33, height: 19.4), showLabel: false)
        v.twist = 1
        v.fit(Bounds2D(minX: 0, minY: 0, maxX: 600, maxY: 500), unit: .foot)
        XCTAssertEqual(v.center, Point2D(x: 300, y: 250)); XCTAssertEqual(v.twist, 0)
        XCTAssertEqual(v.unitsPerInch, 30, "500 ft over a 19.4-inch-high frame needs 25.8 ft/in")
        XCTAssertTrue(v.shows(Point2D(x: 0, y: 0)) && v.shows(Point2D(x: 600, y: 500)))
    }

    func testLayoutsFillTheContentAreaWithoutOverlap() {
        let sheet = PlanSheet(paper: .ansiD)
        let content = sheet.contentFrame(.standard)
        for layout in SheetLayout.allCases {
            let views = layout.views(in: content)
            XCTAssertFalse(views.isEmpty, layout.rawValue)
            for v in views {
                XCTAssertTrue(v.frame.x >= content.x - 1e-9 && v.frame.maxX <= content.maxX + 1e-9 && v.frame.y >= content.y - 1e-9 && v.frame.maxY <= content.maxY + 1e-9, "\(layout.rawValue): \(v.frame)")
            }
            for i in views.indices { for j in views.indices where j > i { XCTAssertFalse(views[i].frame.intersects(views[j].frame), "\(layout.rawValue): views \(i) and \(j) overlap") } }
            XCTAssertEqual(Set(views.map(\.id)).count, views.count)
        }
        XCTAssertEqual(SheetLayout.planProfile.views(in: content).map(\.kind), [.plan, .profile])
        let details = SheetLayout.details6.views(in: content)
        XCTAssertEqual(details.count, 6)
        XCTAssertEqual(details.map(\.detailNumber), ["1", "2", "3", "4", "5", "6"])
        XCTAssertTrue(details[0].frame.y > details[3].frame.y, "numbered row by row from the top")
        XCTAssertTrue(details.allSatisfy { $0.kind == .blank })
        XCTAssertEqual(SheetLayout.sections.views(in: content).count, 6)
        XCTAssertTrue(SheetLayout.cover.views(in: content).contains { $0.kind == .sheetIndex })
        // Changing the page keeps the views in their relative places.
        var s = PlanSheet(paper: .ansiD)
        s.apply(.planProfile, titleBlock: .standard)
        let before = s.contentFrame(.standard)
        s.paper = .ansiB
        s.refit(from: before, to: s.contentFrame(.standard))
        let after = s.contentFrame(.standard)
        XCTAssertEqual(s.views[0].frame.maxY, after.maxY, accuracy: 1e-9)
        XCTAssertEqual(s.views[1].frame.y, after.y, accuracy: 1e-9)
        XCTAssertEqual(s.views[0].frame.width, after.width, accuracy: 1e-9)
    }

    func testSheetsAlongAnAlignmentCarryMatchLinesAndProfiles() {
        var a = Alignment(name: "Main St")
        a.pis = [AlignmentPI(location: Point2D(x: 0, y: 0)), AlignmentPI(location: Point2D(x: 0, y: 3000))]
        let g = AlignmentGeometry(alignment: a)
        var template = PlanSheet(paper: .ansiD)
        template.apply(.planProfile, titleBlock: .standard)
        template.views[0].unitsPerInch = 40                              // 33 in × 40 = 1 320 ft across
        var p = Project(name: "t", linearUnit: .foot)
        p.sheets = PlanSheetSeries.along(g, alignmentID: a.id, template: template, overlap: 0.1, unit: .foot)
        let sheets = p.sheets
        XCTAssertEqual(sheets.count, 3, "3 000 ft at 1 188 ft a sheet")
        XCTAssertEqual(sheets.map(\.number), ["C-101", "C-102", "C-103"])
        let plan = sheets[0].plan!
        XCTAssertEqual(plan.center.y, 594, accuracy: 1e-6); XCTAssertEqual(plan.center.x, 0, accuracy: 1e-6)
        XCTAssertEqual(plan.twist, -.pi / 2, accuracy: 1e-9, "a north-running alignment is turned to run left to right")
        XCTAssertEqual(plan.alignmentID, a.id)
        XCTAssertEqual(plan.stationStart, 0); XCTAssertEqual(plan.stationEnd!, 1188, accuracy: 1e-6)
        XCTAssertTrue(sheets[0].title.contains("0+00") && sheets[0].title.contains("11+88"), sheets[0].title)
        // The profile under it follows the same stretch at the same scale.
        let profile = sheets[1].views[1]
        XCTAssertEqual(profile.kind, .profile); XCTAssertEqual(profile.alignmentID, a.id)
        XCTAssertEqual(profile.stationStart!, 1188, accuracy: 1e-6); XCTAssertEqual(profile.stationEnd!, 2376, accuracy: 1e-6)
        XCTAssertEqual(profile.unitsPerInch, 40)
        // Every point of the alignment is on some sheet, and neighbours overlap.
        for sta in stride(from: 0.0, through: 3000, by: 50) {
            let q = g.point(at: sta)!.point
            XCTAssertTrue(sheets.contains { $0.plan!.shows(q) }, "station \(sta)")
        }
        // Match lines point at the neighbouring sheets; the ends of the alignment have none.
        XCTAssertNil(p.matchNeighbor(of: sheets[0].plan!, atStart: true))
        XCTAssertEqual(p.matchNeighbor(of: sheets[0].plan!, atStart: false)?.number, "C-102")
        XCTAssertEqual(p.matchNeighbor(of: sheets[1].plan!, atStart: true)?.number, "C-101")
        XCTAssertEqual(p.matchNeighbor(of: sheets[1].plan!, atStart: false)?.number, "C-103")
        XCTAssertNil(p.matchNeighbor(of: sheets[2].plan!, atStart: false))
        XCTAssertEqual(Set(sheets.flatMap { $0.views.map(\.id) }).count, 6)
    }

    func testTitleBlockCellsSplitAndMerge() {
        var t = TitleBlockTemplate(name: "Mine", edge: .bottom, size: 1.5, cells: [TitleBlockCell(x: 0, y: 0, width: 1, height: 1, content: .field(.project))])
        let first = t.cells[0].id
        let right = t.split(first, sideBySide: true, at: 0.7)!
        XCTAssertEqual(t.cells.count, 2)
        XCTAssertEqual(t.cells[0].width, 0.7, accuracy: 1e-12)
        XCTAssertEqual(t.cells[1].x, 0.7, accuracy: 1e-12); XCTAssertEqual(t.cells[1].width, 0.3, accuracy: 1e-12)
        let below = t.split(right, sideBySide: false, at: 0.4)!
        XCTAssertEqual(t.cells.count, 3)
        let top = t.cells[t.cellIndex(right)!], bottom = t.cells[t.cellIndex(below)!]
        XCTAssertEqual(top.y, 0.6, accuracy: 1e-12); XCTAssertEqual(top.height, 0.4, accuracy: 1e-12)
        XCTAssertEqual(bottom.y, 0, accuracy: 1e-12); XCTAssertEqual(bottom.height, 0.6, accuracy: 1e-12)
        XCTAssertEqual(t.cell(atX: 0.8, y: 0.9)?.id, right); XCTAssertEqual(t.cell(atX: 0.2, y: 0.5)?.id, first)
        // The cells still tile the block.
        XCTAssertEqual(t.cells.reduce(0) { $0 + $1.width * $1.height }, 1, accuracy: 1e-12)
        // Removing a cell gives its space to the neighbour that shares the edge.
        t.remove(below)
        XCTAssertEqual(t.cells.count, 2)
        XCTAssertEqual(t.cells[t.cellIndex(right)!].height, 1, accuracy: 1e-12)
        XCTAssertEqual(t.cells.reduce(0) { $0 + $1.width * $1.height }, 1, accuracy: 1e-12)
        // The built-in blocks tile their area too.
        for b in TitleBlockTemplate.builtIn {
            XCTAssertTrue(b.isBuiltIn)
            XCTAssertEqual(b.cells.reduce(0) { $0 + $1.width * $1.height }, 1, accuracy: 1e-9, b.name)
            XCTAssertEqual(Set(b.cells.map(\.id)).count, b.cells.count)
        }
        XCTAssertEqual(TitleBlockTemplate.standard, TitleBlockTemplate.standard)
    }

    func testTitleBlockTextAndTemplates() {
        var p = Project(name: "Elm Street", linearUnit: .foot)
        var s1 = PlanSheet(number: "C-101", title: "Site Plan", unitsPerInch: 30)
        s1.titleBlock = SheetTitleBlock(project: "Elm Street Reconstruction", client: "City", company: "Edwards Civil", drawnBy: "RE", date: "2026-11-12")
        var s2 = PlanSheet(number: "C-501", title: "Details")
        s2.apply(.details4, titleBlock: .standard)
        p.sheets = [s1, s2]
        XCTAssertEqual(p.titleBlockText(.project, sheet: s1), "Elm Street Reconstruction")
        XCTAssertEqual(p.titleBlockText(.sheetCount, sheet: s2), "2 OF 2")
        XCTAssertEqual(p.titleBlockText(.scale, sheet: s1), "1\" = 30'")
        XCTAssertEqual(p.titleBlockText(.scale, sheet: s2), "NTS", "a detail sheet of empty boxes has nothing to scale")
        XCTAssertEqual(p.titleBlockText(.drawing, sheet: s1), "Elm Street")
        var mixed = s1
        mixed.views.append(SheetView(kind: .plan, frame: SheetRect(x: 1, y: 3, width: 4, height: 4), unitsPerInch: 10))
        XCTAssertEqual(mixed.scaleText(unit: .foot), "AS NOTED")
        // A sheet falls back to the standard block when its template is gone.
        s1.titleBlockTemplateID = UUID()
        XCTAssertEqual(p.titleBlock(for: s1).id, TitleBlockTemplate.standardID)
        let mine = TitleBlockTemplate(name: "Mine", cells: [])
        p.titleBlocks = [mine]
        s1.titleBlockTemplateID = mine.id
        XCTAssertEqual(p.titleBlock(for: s1).name, "Mine")
        XCTAssertEqual(p.allTitleBlocks.count, 4)
        // A sheet saved as a template gives new sheets views of their own.
        let t = SheetTemplate(name: "Details 2×2", from: s2)
        XCTAssertEqual(t.freshViews.count, 4)
        XCTAssertTrue(Set(t.freshViews.map(\.id)).isDisjoint(with: Set(s2.views.map(\.id))))
        XCTAssertEqual(t.freshViews.map(\.frame), s2.views.map(\.frame))
    }

    func testPlacingAViewDocksItOrFillsAnEmptyBox() {
        var s = PlanSheet(paper: .ansiD, center: .zero, unitsPerInch: 40)
        let content = s.contentFrame(.standard)
        // A profile grabbed onto a full-page plan: the plan moves up, the profile takes the bottom.
        let profile = SheetView(kind: .profile, frame: SheetRect(x: 0, y: 0, width: 1, height: 1))
        let pid = s.place(profile, .bottom, in: content)
        XCTAssertEqual(s.views.count, 2)
        let placed = s.views[s.viewIndex(pid)!]
        XCTAssertEqual(placed.frame.y, content.y, accuracy: 1e-9); XCTAssertEqual(placed.frame.width, content.width, accuracy: 1e-9)
        XCTAssertEqual(placed.frame.height, (content.height - 0.25) * 0.38, accuracy: 1e-9)
        XCTAssertEqual(s.views[0].frame.maxY, content.maxY, accuracy: 1e-9)
        XCTAssertEqual(s.views[0].frame.y, placed.frame.maxY + 0.25, accuracy: 1e-9)
        XCTAssertFalse(s.views[0].frame.intersects(placed.frame))
        // A 3D view goes down the right side; nothing overlaps and everything stays in the content area.
        let mid = s.place(SheetView(kind: .model3D, frame: SheetRect(x: 0, y: 0, width: 1, height: 1)), .right, in: content)
        XCTAssertEqual(s.views[s.viewIndex(mid)!].frame.maxX, content.maxX, accuracy: 1e-9)
        for i in s.views.indices { for j in s.views.indices where j > i { XCTAssertFalse(s.views[i].frame.intersects(s.views[j].frame)) } }
        XCTAssertTrue(s.views.allSatisfy { $0.frame.x >= content.x - 1e-9 && $0.frame.maxX <= content.maxX + 1e-9 && $0.frame.y >= content.y - 1e-9 && $0.frame.maxY <= content.maxY + 1e-9 })
        // On a detail sheet the first empty box takes the view and keeps its place and number.
        var d = PlanSheet(paper: .ansiD)
        d.apply(.details4, titleBlock: .standard)
        let box = d.views[0]
        let did = d.place(SheetView(kind: .quickProfile, frame: SheetRect(x: 0, y: 0, width: 1, height: 1), path: [Point2D(x: 0, y: 0), Point2D(x: 100, y: 0)]), .bottom, in: d.contentFrame(.standard))
        XCTAssertEqual(d.views.count, 4)
        XCTAssertEqual(d.views[0].id, did); XCTAssertEqual(d.views[0].kind, .quickProfile)
        XCTAssertEqual(d.views[0].frame, box.frame); XCTAssertEqual(d.views[0].detailNumber, "1")
        XCTAssertEqual(d.views[0].title, "QUICK PROFILE")
        XCTAssertEqual(d.views.filter { $0.kind == .blank }.count, 3)
        // An empty sheet gives the view the whole content area; an inset sits in the corner.
        var e = PlanSheet(paper: .ansiB, views: [])
        e.place(SheetView(kind: .plan, frame: SheetRect(x: 0, y: 0, width: 1, height: 1)), .right, in: e.contentFrame(.standard))
        XCTAssertEqual(e.views[0].frame, e.contentFrame(.standard))
        let iid = e.place(SheetView(kind: .plan, frame: SheetRect(x: 0, y: 0, width: 1, height: 1)), .inset, in: e.contentFrame(.standard))
        XCTAssertEqual(e.views[0].frame, e.contentFrame(.standard), "an inset leaves the other views alone")
        XCTAssertTrue(e.views[e.viewIndex(iid)!].frame.maxX < e.contentFrame(.standard).maxX)
        // A quick profile view keeps its path and reads its scale like a profile.
        var q = SheetView(kind: .quickProfile, frame: box.frame, unitsPerInch: 20, verticalExaggeration: 5, path: [Point2D(x: 0, y: 0), Point2D(x: 50, y: 50)], slabThickness: 2)
        XCTAssertEqual(q.scaleLabel(unit: .foot), "H: 1\" = 20'  V: 1\" = 4'")
        q = try! JSONDecoder().decode(SheetView.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(q.path.count, 2); XCTAssertEqual(q.slabThickness, 2); XCTAssertEqual(q.kind, .quickProfile)
    }

    func testSheetsRoundTripAndOlderDrawingsDecode() throws {
        var p = Project(name: "t", linearUnit: .foot)
        XCTAssertEqual(p.nextSheetNumber(), "C-101")
        var s = PlanSheet(number: "C-101", title: "Site Plan")
        s.apply(.plan3D, titleBlock: .side)
        s.titleBlockTemplateID = TitleBlockTemplate.sideID
        p.sheets = [s, PlanSheet(number: "C-104"), PlanSheet(number: "G-001")]
        p.sheetImages = [SheetImage(name: "logo.png", data: Data([1, 2, 3, 4]))]
        var mine = TitleBlockTemplate.logoStrip; mine.id = UUID(); mine.name = "Ours"
        mine.cells[0].content = .image(p.sheetImages[0].id)
        p.titleBlocks = [mine]
        p.sheetTemplates = [SheetTemplate(name: "Plan + 3D", from: s)]
        XCTAssertEqual(p.nextSheetNumber(), "C-105")
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.sheets, p.sheets); XCTAssertEqual(back.titleBlocks, p.titleBlocks)
        XCTAssertEqual(back.sheetImages, p.sheetImages); XCTAssertEqual(back.sheetTemplates, p.sheetTemplates)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["sheets", "titleBlocks", "sheetImages", "sheetTemplates"] { json.removeValue(forKey: key) }
        let old = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(old.sheets.isEmpty && old.titleBlocks.isEmpty && old.sheetImages.isEmpty && old.sheetTemplates.isEmpty)
        // A sheet saved before views existed: one plan viewport described on the sheet itself.
        let legacy = #"{"id":"0F0E0D0C-0B0A-0908-0706-050403020100","number":"C-101","title":"Site Plan","paper":{"name":"ANSI D (22 × 34)","width":34,"height":22},"portrait":false,"margin":0.5,"center":{"x":300,"y":250},"unitsPerInch":30,"twist":0.25,"titleBlock":{"project":"base","client":"","company":"","drawnBy":"","checkedBy":"","date":"2026-11-12","revision":""},"showNorthArrow":true,"showScaleBar":false,"showMap":true}"#
        let sheet = try JSONDecoder().decode(PlanSheet.self, from: legacy.data(using: .utf8)!)
        XCTAssertEqual(sheet.views.count, 1)
        XCTAssertEqual(sheet.plan?.center, Point2D(x: 300, y: 250)); XCTAssertEqual(sheet.plan?.unitsPerInch, 30); XCTAssertEqual(sheet.plan?.twist, 0.25)
        XCTAssertEqual(sheet.plan?.showScaleBar, false); XCTAssertEqual(sheet.plan?.showLabel, false)
        XCTAssertEqual(sheet.plan?.frame, sheet.contentFrame(.standard))
        XCTAssertEqual(PaperSize.all.count, 13)
        XCTAssertTrue(PaperSize.all.allSatisfy { $0.width >= $0.height })
    }

    func testAPickedWindowOfThe3DViewAndAStretchOfAQuickProfileAreKept() throws {
        let cam = SheetCamera(eye: Point3D(x: 0, y: -100, z: 80), target: Point3D(x: 50, y: 50, z: 10), fieldOfView: 20, aspect: 2)
        // A frame at least as wide shows the window at its own angle; a narrower one opens up so the sides fit.
        XCTAssertEqual(cam.fieldOfView(fittingAspect: 2), 20, accuracy: 1e-9)
        XCTAssertEqual(cam.fieldOfView(fittingAspect: 3), 20, accuracy: 1e-9)
        let narrow = cam.fieldOfView(fittingAspect: 1)
        XCTAssertEqual(tan(narrow * .pi / 360), tan(10 * .pi / 180) * 2, accuracy: 1e-9)
        var v = SheetView(kind: .model3D, frame: SheetRect(x: 1, y: 1, width: 8, height: 6), camera: cam)
        v = try JSONDecoder().decode(SheetView.self, from: JSONEncoder().encode(v))
        XCTAssertEqual(v.camera, cam)
        // Views saved before windows could be picked have no camera.
        let old = try JSONDecoder().decode(SheetView.self, from: Data(#"{"kind":"3D View","yaw":1,"pitch":0.3}"#.utf8))
        XCTAssertNil(old.camera); XCTAssertEqual(old.yaw, 1)

        // A picked window's viewport is cut down to the window's size, from its top-left corner, label included.
        var w = SheetView(kind: .plan, frame: SheetRect(x: 2, y: 3, width: 10, height: 12))
        w.shrinkContent(toWidth: 6, height: 4)
        XCTAssertEqual(w.frame.x, 2); XCTAssertEqual(w.frame.maxY, 15, accuracy: 1e-9)
        XCTAssertEqual(w.contentFrame.width, 6, accuracy: 1e-9); XCTAssertEqual(w.contentFrame.height, 4, accuracy: 1e-9)
        w.shrinkContent(toWidth: 3, height: 0.6)
        XCTAssertEqual(w.contentFrame.height, 0.6, accuracy: 1e-9); XCTAssertEqual(w.frame.maxY, 15, accuracy: 1e-9)
        w.shrinkContent(toWidth: 50, height: 50)
        XCTAssertEqual(w.frame.width, 3, accuracy: 1e-9)

        // A view added to a page with room to spare goes into the room and squeezes nothing.
        var page = PlanSheet(paper: .ansiD, portrait: false, views: [])
        let area = page.contentFrame(.standard)
        let left = SheetView(kind: .plan, frame: SheetRect(x: area.x, y: area.y, width: area.width * 0.5, height: area.height))
        page.views = [left]
        let added = page.place(SheetView(kind: .model3D, frame: area), .bottom, in: area)
        XCTAssertEqual(page.views[0].frame, left.frame)
        let placed = page.views[page.viewIndex(added)!].frame
        XCTAssertEqual(placed.x, left.frame.maxX + 0.25, accuracy: 1e-6); XCTAssertEqual(placed.maxX, area.maxX, accuracy: 1e-6)
        XCTAssertEqual(placed.height, area.height, accuracy: 1e-6)
        // With the page full there is no such room, and the next view makes its own.
        XCTAssertNil(page.largestEmptyRect(in: area))
        page.place(SheetView(kind: .profile, frame: area), .bottom, in: area)
        XCTAssertLessThan(page.views[0].frame.height, left.frame.height)

        var q = SheetView(kind: .quickProfile, frame: v.frame, path: [Point2D(x: 0, y: 0), Point2D(x: 300, y: 0)])
        XCTAssertEqual(q.stretch(ofLength: 300), 0...300)
        q.stationStart = 50; q.stationEnd = 180
        XCTAssertEqual(q.stretch(ofLength: 300), 50...180)
        q.stationEnd = 900
        XCTAssertEqual(q.stretch(ofLength: 300), 50...300)
        q.stationStart = 400
        XCTAssertEqual(q.stretch(ofLength: 300), 0...300)
    }
}
