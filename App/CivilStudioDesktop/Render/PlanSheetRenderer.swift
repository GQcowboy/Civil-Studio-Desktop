import AppKit
import SceneKit
import CivilCore

/// Draws plan sheets as PDF pages: a white page, every view of the sheet (a
/// plan drawn by the plan view's own code at the view's scale, a profile, a
/// cross-section, the 3D model, an image, notes, the sheet index), the view
/// labels, match lines, the border and the title block from its template.
/// Drawing content is vector; point clouds, map tiles, PDF underlays and the
/// 3D view are images.
enum PlanSheetRenderer {
    struct Options {
        /// Raster pixels per point for point clouds, tiles, underlays and 3D views (4 ≈ 288 dpi).
        var rasterScale: CGFloat = 4
        /// Wait for point cloud nodes and map tiles to load before drawing.
        var settle = true
    }

    static func pdfData(_ sheets: [PlanSheet], document: ProjectDocument, options: Options = Options()) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let plan = PlanNSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        plan.document = document
        let theme = ThemeStore.shared
        theme.plotCanvas = .light
        defer { theme.plotCanvas = nil }
        for sheet in sheets {
            var page = CGRect(x: 0, y: 0, width: sheet.pageWidth * 72, height: sheet.pageHeight * 72)
            ctx.beginPage(mediaBox: &page)
            draw(sheet, in: ctx, document: document, plan: plan, options: options)
            ctx.endPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// A title block alone, on a page just its size (the builder's preview).
    static func titleBlockPDF(_ template: TitleBlockTemplate, sheet: PlanSheet, document: ProjectDocument) -> Data {
        let frame = sheet.titleBlockFrame(template)
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: frame.width * 72, height: frame.height * 72)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        ctx.beginPage(mediaBox: &box)
        inGraphicsContext(ctx) { drawTitleBlock(template, sheet: sheet, in: ctx, rect: box, document: document, placeholders: true) }
        ctx.endPage()
        ctx.closePDF()
        return data as Data
    }

    private static func inGraphicsContext(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func rect(_ r: SheetRect) -> CGRect { CGRect(x: r.x * 72, y: r.y * 72, width: r.width * 72, height: r.height * 72) }

    /// Lettering grows with the paper: 1 on letter and tabloid, 1.4 on D size.
    private static func lettering(_ sheet: PlanSheet) -> CGFloat { CGFloat(max(1, (sheet.pageHeight / 11).squareRoot())) }

    private static func draw(_ sheet: PlanSheet, in ctx: CGContext, document: ProjectDocument, plan: PlanNSView, options: Options) {
        let page = CGRect(x: 0, y: 0, width: sheet.pageWidth * 72, height: sheet.pageHeight * 72)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(page)
        let template = document.project.titleBlock(for: sheet)
        for view in sheet.views { drawView(view, sheet: sheet, in: ctx, document: document, plan: plan, options: options) }
        inGraphicsContext(ctx) {
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.setLineWidth(2); ctx.stroke(rect(sheet.borderFrame))
            drawTitleBlock(template, sheet: sheet, in: ctx, rect: rect(sheet.titleBlockFrame(template)), document: document, placeholders: false)
        }
    }

    // MARK: Views

    private static func drawView(_ view: SheetView, sheet: PlanSheet, in ctx: CGContext, document: ProjectDocument, plan: PlanNSView, options: Options) {
        let content = rect(view.contentFrame)
        guard content.width > 4, content.height > 4 else { return }
        let k = lettering(sheet)
        switch view.kind {
        case .plan: drawPlan(view, sheet: sheet, in: ctx, rect: content, document: document, plan: plan, options: options)
        case .profile: inGraphicsContext(ctx) { drawProfile(view, in: ctx, rect: content, document: document, k: k) }
        case .quickProfile: inGraphicsContext(ctx) { drawQuickProfile(view, in: ctx, rect: content, document: document, k: k) }
        case .section: inGraphicsContext(ctx) { drawSection(view, in: ctx, rect: content, document: document, k: k) }
        case .model3D: draw3D(view, in: ctx, rect: content, document: document, options: options)
        case .image: inGraphicsContext(ctx) { drawImage(view, in: ctx, rect: content, document: document, k: k) }
        case .notes: inGraphicsContext(ctx) { drawNotes(view, in: ctx, rect: content, k: k) }
        case .sheetIndex: inGraphicsContext(ctx) { drawSheetIndex(view, sheet: sheet, in: ctx, rect: content, document: document) }
        case .blank: break
        }
        inGraphicsContext(ctx) {
            if view.showBorder {
                ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(0.75); ctx.stroke(content)
            }
            if view.showLabel { drawLabel(view, sheet: sheet, in: ctx, document: document, k: k) }
        }
    }

    /// The label under a view: a detail bubble when it has a number, the title, and the scale.
    private static func drawLabel(_ view: SheetView, sheet: PlanSheet, in ctx: CGContext, document: ProjectDocument, k: CGFloat) {
        let f = rect(view.frame)
        let h = CGFloat(view.labelHeight * 72)
        guard h > 6 else { return }
        var x = f.minX + 2
        let midY = f.minY + h / 2
        let black = CGColor(gray: 0, alpha: 1)
        ctx.setStrokeColor(black); ctx.setLineWidth(0.75)
        if !view.detailNumber.isEmpty {
            let d = h - 3
            let circle = CGRect(x: x, y: midY - d / 2, width: d, height: d)
            ctx.strokeEllipse(in: circle)
            ctx.move(to: CGPoint(x: circle.minX, y: circle.midY)); ctx.addLine(to: CGPoint(x: circle.maxX, y: circle.midY)); ctx.strokePath()
            put(view.detailNumber, in: CGRect(x: circle.minX + 2, y: circle.midY, width: d - 4, height: d / 2 - 1), size: d * 0.36, weight: .bold, align: 0.5)
            put(sheet.number, in: CGRect(x: circle.minX + 3, y: circle.minY + 1, width: d - 6, height: d / 2 - 2), size: d * 0.22, align: 0.5)
            x = circle.maxX + 6
        }
        var title = view.title
        if view.kind == .section, let a = alignment(for: view, document: document) {
            let g = document.cache.geometry(for: a)
            title += " " + StationFormatter(unit: document.project.linearUnit).string(for: max(g.startingStation, min(g.endStation, view.station)))
        }
        let scale = view.scaleLabel(unit: document.project.linearUnit)
        let t = text(title.isEmpty ? " " : title, size: min(h * 0.4, 11 * k), weight: .bold)
        t.draw(at: CGPoint(x: x, y: midY - 1))
        if !scale.isEmpty { text("SCALE: " + scale, size: min(h * 0.26, 7.5 * k)).draw(at: CGPoint(x: x, y: f.minY + 1)) }
        let lineEnd = min(f.maxX, x + max(t.size().width + 30, 120))
        ctx.move(to: CGPoint(x: x, y: midY - 1.5)); ctx.addLine(to: CGPoint(x: lineEnd, y: midY - 1.5)); ctx.strokePath()
    }

    private static func placeholder(_ s: String, in r: CGRect, k: CGFloat) {
        put(s, in: r.insetBy(dx: 10, dy: r.height / 2 - 10 * k), size: 9 * k, align: 0.5, color: NSColor(white: 0.45, alpha: 1))
    }

    private static func alignment(for view: SheetView, document: ProjectDocument) -> Alignment? {
        document.alignment(view.alignmentID) ?? document.alignment(document.contextAlignmentID) ?? document.project.alignments.first
    }

    // MARK: Plan

    private static func drawPlan(_ view: SheetView, sheet: PlanSheet, in ctx: CGContext, rect vp: CGRect, document: ProjectDocument, plan: PlanNSView, options: Options) {
        let unit = document.project.linearUnit
        // The plan view drawn at the view's scale. A turned view draws a square
        // that covers the frame's diagonal, then clips.
        let ppu = CGFloat(72 / max(view.unitsPerInch, 1e-9))
        let side = (vp.width * vp.width + vp.height * vp.height).squareRoot()
        let size = abs(view.twist) < 1e-9 ? vp.size : CGSize(width: side, height: side)
        let raster = min(options.rasterScale, 6000 / max(size.width, size.height, 1))
        plan.configureForPlot(center: view.center, pointsPerUnit: ppu, size: size, settings: PlanNSView.PlotSettings(rasterScale: max(1, raster), showMap: view.showMap))
        if options.settle { settle(plan, document: document) }
        ctx.saveGState()
        ctx.clip(to: vp)
        ctx.translateBy(x: vp.midX, y: vp.midY)
        ctx.rotate(by: CGFloat(view.twist))
        ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
        inGraphicsContext(ctx) { plan.draw(plan.bounds) }
        ctx.restoreGState()
        inGraphicsContext(ctx) {
            ctx.saveGState()
            ctx.clip(to: vp)
            if view.showMatchLines { drawMatchLines(view, sheet: sheet, in: ctx, rect: vp, document: document) }
            if view.showScaleBar { drawScaleBar(view.unitsPerInch, in: ctx, viewport: vp, unit: unit, k: lettering(sheet)) }
            if view.showNorthArrow { drawNorthArrow(view.twist, in: ctx, viewport: vp) }
            ctx.restoreGState()
        }
    }

    /// Point clouds and map tiles load in the background: draw into a scratch
    /// bitmap until nothing is pending (or twelve seconds pass).
    private static func settle(_ plan: PlanNSView, document: ProjectDocument) {
        let project = document.project
        let hasMap = project.geoLocation != nil && (MapSource(rawValue: project.backgroundMap) ?? .none) != .none
        guard !project.pointClouds.isEmpty || hasMap else { return }
        let w = max(1, Int(plan.bounds.width)), h = max(1, Int(plan.bounds.height))
        guard let scratch = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let deadline = Date().addingTimeInterval(12)
        var quiet = 0
        repeat {
            inGraphicsContext(scratch) { plan.draw(plan.bounds) }
            let pending = plan.lastPointCloudStats.nodesPending + TileCache.shared.pendingCount
            quiet = pending == 0 ? quiet + 1 : 0
            if quiet >= 2 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline
    }

    /// Match lines where this view's stretch of an alignment meets the next
    /// sheet's: a heavy dash-dot line across the alignment with the station
    /// and the sheet to turn to.
    private static func drawMatchLines(_ view: SheetView, sheet: PlanSheet, in ctx: CGContext, rect vp: CGRect, document: ProjectDocument) {
        guard let a = document.alignment(view.alignmentID) else { return }
        let g = document.cache.geometry(for: a)
        let fmt = StationFormatter(unit: document.project.linearUnit)
        let k = lettering(sheet)
        for atStart in [true, false] {
            guard let s = atStart ? view.stationStart : view.stationEnd, s > g.startingStation + 1e-6, s < g.endStation - 1e-6, let (p, d) = g.point(at: s) else { continue }
            let q = view.pagePoint(of: p)
            let c = cos(view.twist), sn = sin(view.twist)
            // Across the alignment, on the page.
            let n = CGPoint(x: -(d.dx * sn + d.dy * c), y: d.dx * c - d.dy * sn)
            let len = hypot(n.x, n.y)
            guard len > 1e-9 else { continue }
            let u = CGPoint(x: n.x / len, y: n.y / len)
            let o = CGPoint(x: q.x * 72, y: q.y * 72)
            let reach = vp.width + vp.height
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(1.6 * k)
            ctx.setLineDash(phase: 0, lengths: [18 * k, 5 * k, 3 * k, 5 * k])
            ctx.move(to: CGPoint(x: o.x - u.x * reach, y: o.y - u.y * reach)); ctx.addLine(to: CGPoint(x: o.x + u.x * reach, y: o.y + u.y * reach)); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            var label = "MATCH LINE  STA \(fmt.string(for: s))"
            if let other = document.project.matchNeighbor(of: view, atStart: atStart) { label += "  —  SEE SHEET \(other.number)" }
            let t = text(label, size: 8 * k, weight: .semibold)
            // Along the line, reading upward, set off toward this sheet's side of it.
            var angle = atan2(u.y, u.x)
            if angle > .pi / 2 || angle <= -.pi / 2 { angle += .pi }
            let along = CGPoint(x: cos(angle), y: sin(angle))
            let inward: CGFloat = atStart ? 1 : -1               // toward the alignment's direction of travel for the start line
            let dirPage = CGPoint(x: d.dx * c - d.dy * sn, y: d.dx * sn + d.dy * c)
            let off = CGPoint(x: dirPage.x * inward * (t.size().height * 0.5 + 5), y: dirPage.y * inward * (t.size().height * 0.5 + 5))
            ctx.saveGState()
            ctx.translateBy(x: o.x + off.x + along.x * vp.height * 0.2, y: o.y + off.y + along.y * vp.height * 0.2)
            ctx.rotate(by: angle)
            let box = CGRect(x: -t.size().width / 2 - 3, y: -t.size().height / 2 - 1, width: t.size().width + 6, height: t.size().height + 2)
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.9)); ctx.fill(box)
            t.draw(at: CGPoint(x: -t.size().width / 2, y: -t.size().height / 2))
            ctx.restoreGState()
        }
    }

    // MARK: Profile and section

    /// The elevations a profile or section view has to show: the profiles (and
    /// the pipe network parts) over its stretch, or the surfaces across its swath.
    static func elevationRange(for view: SheetView, document: ProjectDocument) -> ClosedRange<Double>? {
        if view.kind == .quickProfile {
            let path = PolylinePath(view.path)
            guard path.isValid else { return nil }
            let qp = QuickProfileBuilder.make(path: path, thickness: view.slabThickness, document: document)
            // Only the stretch the view shows sets its elevations, with the pipes and structures crossing it.
            let r = view.stretch(ofLength: qp.length)
            var zmin = Double.infinity, zmax = -Double.infinity
            for line in qp.surfaces { for run in line.runs { for s in run where r.contains(s.offset) { zmin = min(zmin, s.elevation); zmax = max(zmax, s.elevation) } } }
            for pt in qp.cloud where r.contains(pt.offset) { zmin = min(zmin, pt.z); zmax = max(zmax, pt.z) }
            ProfileCrossingDrawing.widen(&zmin, &zmax, for: document.profileCrossings(path: path), stations: r, unit: document.project.linearUnit)
            return zmin.isFinite ? zmin...zmax : qp.elevationRange
        }
        guard let a = alignment(for: view, document: document) else { return nil }
        let g = document.cache.geometry(for: a)
        guard g.length > 0 else { return nil }
        let project = document.project
        var zmin = Double.infinity, zmax = -Double.infinity
        if view.kind == .profile {
            let s0 = max(g.startingStation, view.stationStart ?? g.startingStation), s1 = min(g.endStation, view.stationEnd ?? g.endStation)
            for p in a.profiles {
                for s in ProfileGeometry.samples(of: p, interval: max((s1 - s0) / 400, 0.25)) where s.station >= s0 - 1e-6 && s.station <= s1 + 1e-6 { zmin = min(zmin, s.elevation); zmax = max(zmax, s.elevation) }
            }
            for n in project.pipeNetworks where n.referenceAlignmentID == a.id {
                for st in n.structures { if let so = g.stationOffset(of: st.location), so.station >= s0, so.station <= s1 { zmin = min(zmin, n.sumpElevation(of: st, catalog: project.structureCatalog)); zmax = max(zmax, st.rimElevation) } }
            }
            if s1 > s0 { ProfileCrossingDrawing.widen(&zmin, &zmax, for: crossings(of: a, document: document), stations: s0...s1, unit: project.linearUnit) }
        } else {
            let station = max(g.startingStation, min(g.endStation, view.station))
            for surface in document.allSurfaces {
                for s in ProfileGeometry.section(alignment: g, surface: document.cache.query(for: surface), station: station, leftSwath: max(view.leftSwath, 0), rightSwath: max(view.rightSwath, 0), interval: max(0.25, (view.leftSwath + view.rightSwath) / 100)) { zmin = min(zmin, s.elevation); zmax = max(zmax, s.elevation) }
            }
        }
        return zmin.isFinite ? zmin...zmax : nil
    }

    /// The largest usual vertical exaggeration at which a profile or section
    /// view shows all of its elevations with a little room.
    static func fittedExaggeration(for view: SheetView, sheet: PlanSheet, document: ProjectDocument) -> Double? {
        guard let range = elevationRange(for: view, document: document) else { return nil }
        let k = Double(lettering(sheet))
        let plotHeight = max(view.contentFrame.height - 32 * k / 72, 0.25)
        let span = max(range.upperBound - range.lowerBound, 0.5) * 1.3
        for e in [10.0, 5, 4, 2, 1] where plotHeight * view.unitsPerInch / e >= span { return e }
        return 1
    }

    private static func niceStep(_ target: Double) -> Double {
        let p = pow(10, floor(log10(max(target, 1e-9))))
        for m in [1.0, 2.0, 2.5, 5.0, 10.0] where p * m >= target - 1e-9 { return p * m }
        return p * 10
    }

    /// A grid for a profile or section: `x0` and `z0` are the model values at
    /// the plot's lower left, `upp` and `vupp` model units per point.
    private struct Graph {
        var plot: CGRect
        var x0: Double, upp: Double
        var z0: Double, vupp: Double
        func x(_ v: Double) -> CGFloat { plot.minX + CGFloat((v - x0) / upp) }
        func y(_ z: Double) -> CGFloat { plot.minY + CGFloat((z - z0) / vupp) }
        var x1: Double { x0 + Double(plot.width) * upp }
        var z1: Double { z0 + Double(plot.height) * vupp }
    }

    private static func graph(in r: CGRect, k: CGFloat, centreX: Double, zRange: ClosedRange<Double>?, unitsPerInch: Double, exaggeration: Double) -> Graph {
        let plot = CGRect(x: r.minX + 40 * k, y: r.minY + 22 * k, width: max(r.width - 52 * k, 10), height: max(r.height - 32 * k, 10))
        let upp = max(unitsPerInch, 1e-9) / 72
        let vupp = upp / max(exaggeration, 1e-9)
        let shownZ = Double(plot.height) * vupp
        let zc = zRange.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0
        // The elevation axis starts on a grid line.
        let zStep = niceStep(vupp * 36 * Double(k))
        let z0 = floor((zc - shownZ / 2) / zStep) * zStep
        return Graph(plot: plot, x0: centreX - Double(plot.width) * upp / 2, upp: upp, z0: z0, vupp: vupp)
    }

    private static func drawGrid(_ gr: Graph, in ctx: CGContext, k: CGFloat, xLabel: (Double) -> String) {
        let axis = 6.5 * k
        ctx.setStrokeColor(CGColor(gray: 0.72, alpha: 1)); ctx.setLineWidth(0.35)
        let xStep = niceStep(gr.upp * 72 * Double(k))
        var x = ceil(gr.x0 / xStep - 1e-9) * xStep
        while x <= gr.x1 + 1e-9 {
            let px = gr.x(x)
            ctx.move(to: CGPoint(x: px, y: gr.plot.minY)); ctx.addLine(to: CGPoint(x: px, y: gr.plot.maxY))
            let l = text(xLabel(x), size: axis)
            l.draw(at: CGPoint(x: px - l.size().width / 2, y: gr.plot.minY - l.size().height - 2))
            x += xStep
        }
        let zStep = niceStep(gr.vupp * 36 * Double(k))
        var z = ceil(gr.z0 / zStep - 1e-9) * zStep
        while z <= gr.z1 + 1e-9 {
            let py = gr.y(z)
            ctx.move(to: CGPoint(x: gr.plot.minX, y: py)); ctx.addLine(to: CGPoint(x: gr.plot.maxX, y: py))
            let l = text(zStep >= 1 ? String(format: "%.0f", z) : String(format: "%.1f", z), size: axis)
            l.draw(at: CGPoint(x: gr.plot.minX - l.size().width - 4, y: py - l.size().height / 2))
            z += zStep
        }
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(0.75); ctx.stroke(gr.plot)
    }

    private static let groundColor = NSColor(calibratedRed: 0.1, green: 0.45, blue: 0.15, alpha: 1)
    private static let designColor = NSColor(calibratedRed: 0.1, green: 0.25, blue: 0.75, alpha: 1)
    private static let pipeColor = NSColor(calibratedRed: 0.05, green: 0.45, blue: 0.65, alpha: 1)

    /// What crosses an alignment's profile on a sheet: everything but the networks drawn along it.
    private static func crossings(of a: Alignment, document: ProjectDocument) -> [ProfileCrossing] {
        document.profileCrossings(alignment: a, lengthwise: Set(document.project.pipeNetworks.filter { $0.referenceAlignmentID == a.id }.map(\.id)))
    }

    private static func drawProfile(_ view: SheetView, in ctx: CGContext, rect r: CGRect, document: ProjectDocument, k: CGFloat) {
        guard let a = alignment(for: view, document: document) else { placeholder("No alignment in the drawing for this profile view.", in: r, k: k); return }
        let g = document.cache.geometry(for: a)
        guard g.length > 0 else { return }
        let project = document.project
        let s0 = max(g.startingStation, view.stationStart ?? g.startingStation), s1 = min(g.endStation, view.stationEnd ?? g.endStation)
        let networks = project.pipeNetworks.filter { $0.referenceAlignmentID == a.id }
        // Elevations within the stretch set the vertical position.
        var zmin = Double.infinity, zmax = -Double.infinity
        let interval = max((s1 - s0) / 400, 0.25)
        let sampled: [(Profile, [ProfileSample])] = a.profiles.map { ($0, ProfileGeometry.samples(of: $0, interval: interval)) }
        for (_, samples) in sampled { for s in samples where s.station >= s0 - 1e-6 && s.station <= s1 + 1e-6 { zmin = min(zmin, s.elevation); zmax = max(zmax, s.elevation) } }
        for n in networks {
            for st in n.structures { if let so = g.stationOffset(of: st.location), so.station >= s0, so.station <= s1 { zmin = min(zmin, n.sumpElevation(of: st, catalog: project.structureCatalog)); zmax = max(zmax, st.rimElevation) } }
        }
        let crossing = crossings(of: a, document: document)
        if s1 > s0 { ProfileCrossingDrawing.widen(&zmin, &zmax, for: crossing, stations: s0...s1, unit: project.linearUnit) }
        let gr = graph(in: r, k: k, centreX: (s0 + s1) / 2, zRange: zmin.isFinite ? zmin...zmax : nil, unitsPerInch: view.unitsPerInch, exaggeration: view.verticalExaggeration)
        let fmt = StationFormatter(unit: project.linearUnit, decimals: 0)
        drawGrid(gr, in: ctx, k: k) { fmt.string(for: $0) }
        if a.profiles.isEmpty { placeholder("\(a.name) has no profiles yet (Create Surface Profile, Profile Creation Tools).", in: gr.plot, k: k) }
        ctx.saveGState()
        ctx.clip(to: gr.plot)
        for (p, samples) in sampled {
            guard let first = samples.first else { continue }
            let color = p.kind == .surface ? groundColor : designColor
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(p.kind == .surface ? 0.8 : 1.4)
            if p.kind == .surface { ctx.setLineDash(phase: 0, lengths: [6, 3]) }
            ctx.move(to: CGPoint(x: gr.x(first.station), y: gr.y(first.elevation)))
            for s in samples.dropFirst() { ctx.addLine(to: CGPoint(x: gr.x(s.station), y: gr.y(s.elevation))) }
            ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            if p.kind == .layout, p.pvis.count <= 60 {
                let pvis = p.pvis.sorted { $0.station < $1.station }
                for i in 0..<max(pvis.count - 1, 0) {
                    let a0 = pvis[i], b0 = pvis[i + 1]
                    let grade = (b0.elevation - a0.elevation) / max(b0.station - a0.station, 1e-9) * 100
                    let l = text(String(format: "%.2f%%", grade), size: 6.5 * k, color: color)
                    l.draw(at: CGPoint(x: gr.x((a0.station + b0.station) / 2) - l.size().width / 2, y: gr.y((a0.elevation + b0.elevation) / 2) + 4))
                }
                for pvi in pvis {
                    let v = CGPoint(x: gr.x(pvi.station), y: gr.y(pvi.elevation))
                    ctx.setLineWidth(0.6)
                    ctx.move(to: CGPoint(x: v.x - 3, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 4)); ctx.addLine(to: CGPoint(x: v.x + 3, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - 4)); ctx.closePath(); ctx.strokePath()
                }
            }
        }
        // Pipe runs as invert-to-crown bands and structures as rim-to-sump boxes.
        for n in networks {
            for run in n.runs where run.points.count >= 2 {
                let rise = project.pipeCatalog.type(id: run.pipeTypeID)?.insideRise ?? 0.3
                let so = PipeGeometry.stationOffsets(run, alignment: g)
                for i in 1..<run.points.count {
                    guard let p0 = so[i - 1], let p1 = so[i] else { continue }
                    let z0 = run.points[i - 1].z, z1 = run.points[i].z
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: gr.x(p0.station), y: gr.y(z0))); path.addLine(to: CGPoint(x: gr.x(p1.station), y: gr.y(z1)))
                    path.addLine(to: CGPoint(x: gr.x(p1.station), y: gr.y(z1 + rise))); path.addLine(to: CGPoint(x: gr.x(p0.station), y: gr.y(z0 + rise))); path.closeSubpath()
                    ctx.addPath(path); ctx.setFillColor(pipeColor.withAlphaComponent(0.2).cgColor); ctx.setStrokeColor(pipeColor.cgColor); ctx.setLineWidth(0.7)
                    ctx.drawPath(using: .fillStroke)
                }
            }
            for st in n.structures {
                guard let so = g.stationOffset(of: st.location) else { continue }
                let width = project.structureCatalog.type(id: st.structureTypeID).map { project.structureCatalog.footprint(of: $0).length } ?? 0.6
                let half = max(CGFloat(width / 2 / gr.upp), 1.5)
                let sump = n.sumpElevation(of: st, catalog: project.structureCatalog)
                let reach = project.structureCatalog.type(id: st.structureTypeID).map { project.structureCatalog.extent(of: $0, rim: st.rimElevation, sump: sump) } ?? (top: st.rimElevation, bottom: sump)
                let box = CGRect(x: gr.x(so.station) - half, y: gr.y(reach.bottom), width: 2 * half, height: gr.y(reach.top) - gr.y(reach.bottom))
                ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
                ctx.setStrokeColor(pipeColor.cgColor); ctx.setLineWidth(0.8); ctx.stroke(box)
                text(st.name, size: 6 * k, color: pipeColor).draw(at: CGPoint(x: box.minX - 2, y: box.maxY + 2))
            }
        }
        ProfileCrossingDrawing.draw(crossing, in: ctx, plot: gr.plot, x: gr.x, y: gr.y, style: .sheet(k: k))
        ctx.restoreGState()
        // Legend.
        var ly = gr.plot.maxY - 10 * k
        for (p, _) in sampled {
            let color = p.kind == .surface ? groundColor : designColor
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(p.kind == .surface ? 0.8 : 1.4)
            if p.kind == .surface { ctx.setLineDash(phase: 0, lengths: [6, 3]) }
            ctx.move(to: CGPoint(x: gr.plot.minX + 6, y: ly + 3)); ctx.addLine(to: CGPoint(x: gr.plot.minX + 26, y: ly + 3)); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            text(p.name, size: 6.5 * k, color: color).draw(at: CGPoint(x: gr.plot.minX + 30, y: ly - 1))
            ly -= 9 * k
        }
        text(a.name, size: 7 * k, weight: .semibold).draw(at: CGPoint(x: gr.plot.maxX - text(a.name, size: 7 * k, weight: .semibold).size().width - 4, y: gr.plot.maxY - 10 * k))
    }

    /// A quick profile: every surface along a line drawn in the plan, with
    /// the point cloud points in a slab either side of it, against distance.
    private static func drawQuickProfile(_ view: SheetView, in ctx: CGContext, rect r: CGRect, document: ProjectDocument, k: CGFloat) {
        let path = PolylinePath(view.path)
        guard path.isValid else { placeholder("No line for this quick profile: grab one from the profile view.", in: r, k: k); return }
        let qp = QuickProfileBuilder.make(path: path, thickness: view.slabThickness, document: document)
        let stretch = view.stretch(ofLength: qp.length)
        let gr = graph(in: r, k: k, centreX: (stretch.lowerBound + stretch.upperBound) / 2, zRange: elevationRange(for: view, document: document) ?? qp.elevationRange, unitsPerInch: view.unitsPerInch, exaggeration: view.verticalExaggeration)
        let fmt = StationFormatter(unit: document.project.linearUnit, decimals: 0)
        drawGrid(gr, in: ctx, k: k) { fmt.string(for: $0) }
        if qp.surfaces.isEmpty && qp.cloud.isEmpty { placeholder("Nothing along the line: no surface covers it and no cloud points fall in the slab.", in: gr.plot, k: k) }
        ctx.saveGState()
        ctx.clip(to: gr.plot)
        if !qp.cloud.isEmpty {
            let style = document.project.pointClouds.first.map { document.project.displayed($0).style }
            let dot = max(0.6, 0.5 * k)
            for pt in qp.cloud {
                let color: NSColor = qp.cloudByClass ? CanvasTheme.light.aci(style?.color(forClass: pt.cls) ?? 7) : NSColor(calibratedRed: CGFloat(pt.rgb.0) / 255, green: CGFloat(pt.rgb.1) / 255, blue: CGFloat(pt.rgb.2) / 255, alpha: 1)
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: gr.x(pt.offset) - dot / 2, y: gr.y(pt.z) - dot / 2, width: dot, height: dot))
            }
        }
        let colors: [NSColor] = [groundColor, designColor, NSColor(calibratedRed: 0.8, green: 0.4, blue: 0, alpha: 1), NSColor(calibratedRed: 0.5, green: 0.1, blue: 0.6, alpha: 1)]
        for (i, line) in qp.surfaces.enumerated() {
            ctx.setStrokeColor(colors[i % colors.count].cgColor); ctx.setLineWidth(1.2)
            for run in line.runs {
                guard let f = run.first else { continue }
                ctx.move(to: CGPoint(x: gr.x(f.offset), y: gr.y(f.elevation)))
                for smp in run.dropFirst() { ctx.addLine(to: CGPoint(x: gr.x(smp.offset), y: gr.y(smp.elevation))) }
                ctx.strokePath()
            }
        }
        ProfileCrossingDrawing.draw(document.profileCrossings(path: path), in: ctx, plot: gr.plot, x: gr.x, y: gr.y, style: .sheet(k: k))
        ctx.restoreGState()
        var ly = gr.plot.maxY - 10 * k
        for (i, line) in qp.surfaces.enumerated() {
            ctx.setStrokeColor(colors[i % colors.count].cgColor); ctx.setLineWidth(1.2)
            ctx.move(to: CGPoint(x: gr.plot.minX + 6, y: ly + 3)); ctx.addLine(to: CGPoint(x: gr.plot.minX + 26, y: ly + 3)); ctx.strokePath()
            text(line.name, size: 6.5 * k, color: colors[i % colors.count]).draw(at: CGPoint(x: gr.plot.minX + 30, y: ly - 1))
            ly -= 9 * k
        }
        if !qp.cloud.isEmpty { text(String(format: "%d point cloud points within a %@ slab", qp.cloud.count, SheetScale.trimmed(view.slabThickness)), size: 6 * k, color: NSColor(white: 0.35, alpha: 1)).draw(at: CGPoint(x: gr.plot.minX + 6, y: ly - 1)) }
    }

    private static func drawSection(_ view: SheetView, in ctx: CGContext, rect r: CGRect, document: ProjectDocument, k: CGFloat) {
        guard let a = alignment(for: view, document: document) else { placeholder("No alignment in the drawing for this section view.", in: r, k: k); return }
        let g = document.cache.geometry(for: a)
        guard g.length > 0 else { return }
        let station = max(g.startingStation, min(g.endStation, view.station))
        let left = max(view.leftSwath, 0), right = max(view.rightSwath, 0)
        let colors: [NSColor] = [groundColor, designColor, NSColor(calibratedRed: 0.8, green: 0.4, blue: 0, alpha: 1), NSColor(calibratedRed: 0.5, green: 0.1, blue: 0.6, alpha: 1)]
        let sections: [(TinSurface, [SectionSample])] = document.allSurfaces.compactMap { s in
            let samples = ProfileGeometry.section(alignment: g, surface: document.cache.query(for: s), station: station, leftSwath: left, rightSwath: right, interval: max(0.25, (left + right) / 200))
            return samples.isEmpty ? nil : (s, samples)
        }
        let zs = sections.flatMap { $0.1.map(\.elevation) }
        let gr = graph(in: r, k: k, centreX: (right - left) / 2, zRange: zs.isEmpty ? nil : zs.min()!...zs.max()!, unitsPerInch: view.unitsPerInch, exaggeration: view.verticalExaggeration)
        drawGrid(gr, in: ctx, k: k) { SheetScale.trimmed($0) }
        if sections.isEmpty { placeholder("No surface crosses this station.", in: gr.plot, k: k) }
        ctx.saveGState()
        ctx.clip(to: gr.plot)
        // Centreline.
        ctx.setStrokeColor(CGColor(gray: 0.3, alpha: 1)); ctx.setLineWidth(0.6); ctx.setLineDash(phase: 0, lengths: [10, 3, 2, 3])
        ctx.move(to: CGPoint(x: gr.x(0), y: gr.plot.minY)); ctx.addLine(to: CGPoint(x: gr.x(0), y: gr.plot.maxY)); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        for (i, (_, samples)) in sections.enumerated() {
            guard let f = samples.first else { continue }
            ctx.setStrokeColor(colors[i % colors.count].cgColor); ctx.setLineWidth(i == 0 ? 0.9 : 1.3)
            if i == 0 { ctx.setLineDash(phase: 0, lengths: [6, 3]) }
            ctx.move(to: CGPoint(x: gr.x(f.offset), y: gr.y(f.elevation)))
            for s in samples.dropFirst() { ctx.addLine(to: CGPoint(x: gr.x(s.offset), y: gr.y(s.elevation))) }
            ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        }
        ctx.restoreGState()
        var ly = gr.plot.maxY - 10 * k
        for (i, (s, _)) in sections.enumerated() {
            text(s.name, size: 6.5 * k, color: colors[i % colors.count]).draw(at: CGPoint(x: gr.plot.minX + 6, y: ly - 1))
            ly -= 9 * k
        }
        let cl = text("℄", size: 8 * k, weight: .semibold)
        cl.draw(at: CGPoint(x: gr.x(0) - cl.size().width / 2, y: gr.plot.maxY + 1))
    }

    // MARK: 3D, image, notes, index

    /// The 3D model as an image from an offscreen 3D view (the screen's own
    /// scene: surfaces, pipes, structures, point clouds), fitted to the frame.
    private static func draw3D(_ view: SheetView, in ctx: CGContext, rect r: CGRect, document: ProjectDocument, options: Options) {
        let raster = max(1, min(options.rasterScale, 4000 / max(r.width, r.height, 1)))
        let model = ModelSCNView(frame: NSRect(x: 0, y: 0, width: (r.width * raster).rounded(), height: (r.height * raster).rounded()))
        model.document = document
        model.configureForPlot(yaw: view.yaw, pitch: view.pitch, camera: view.camera, parallel: view.parallel)
        var image = model.offscreenSnapshot()
        if options.settle, !document.project.pointClouds.isEmpty {
            // Point cloud nodes stream in: redraw until none are pending.
            let deadline = Date().addingTimeInterval(10)
            var quiet = 0
            repeat {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                image = model.offscreenSnapshot()
                quiet = model.lastCloudStats.nodesPending == 0 ? quiet + 1 : 0
            } while quiet < 2 && Date() < deadline
        }
        guard let image else { return }
        inGraphicsContext(ctx) { image.draw(in: r) }
    }

    private static func drawImage(_ view: SheetView, in ctx: CGContext, rect r: CGRect, document: ProjectDocument, k: CGFloat) {
        guard let stored = document.project.sheetImage(id: view.imageID), let image = NSImage(data: stored.data), image.size.width > 0, image.size.height > 0 else {
            placeholder("Choose or import an image for this view.", in: r, k: k); return
        }
        image.draw(in: fitted(image.size, in: r.insetBy(dx: 4, dy: 4)))
    }

    private static func fitted(_ size: CGSize, in r: CGRect) -> CGRect {
        let s = min(r.width / size.width, r.height / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    private static func drawNotes(_ view: SheetView, in ctx: CGContext, rect r: CGRect, k: CGFloat) {
        guard !view.text.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = CGFloat(view.textSize) * 0.25
        // Large notes (a cover title) are centred; body text reads from the left.
        style.alignment = view.textSize >= 20 ? .center : .left
        let a = NSAttributedString(string: view.text, attributes: [.font: NSFont.systemFont(ofSize: CGFloat(view.textSize), weight: view.textSize >= 20 ? .bold : .regular), .foregroundColor: NSColor.black, .paragraphStyle: style])
        let box = r.insetBy(dx: 8, dy: 8)
        ctx.saveGState(); ctx.clip(to: r)
        a.draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading])
        ctx.restoreGState()
    }

    private static func drawSheetIndex(_ view: SheetView, sheet: PlanSheet, in ctx: CGContext, rect r: CGRect, document: ProjectDocument) {
        let size = CGFloat(view.textSize)
        let row = size * 1.9
        let numberWidth = min(r.width * 0.3, size * 9)
        ctx.saveGState(); ctx.clip(to: r)
        var y = r.maxY - row
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(0.5)
        put("SHEET", in: CGRect(x: r.minX + 6, y: y, width: numberWidth - 8, height: row), size: size * 0.8, weight: .bold)
        put("TITLE", in: CGRect(x: r.minX + numberWidth + 6, y: y, width: r.width - numberWidth - 12, height: row), size: size * 0.8, weight: .bold)
        ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y)); ctx.strokePath()
        for s in document.project.sheets {
            y -= row
            guard y >= r.minY else { break }
            put(s.number, in: CGRect(x: r.minX + 6, y: y, width: numberWidth - 8, height: row), size: size, weight: s.id == sheet.id ? .bold : .regular)
            put(s.title, in: CGRect(x: r.minX + numberWidth + 6, y: y, width: r.width - numberWidth - 12, height: row), size: size, weight: s.id == sheet.id ? .bold : .regular)
            ctx.setStrokeColor(CGColor(gray: 0.75, alpha: 1))
            ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y)); ctx.strokePath()
        }
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.move(to: CGPoint(x: r.minX + numberWidth, y: r.maxY)); ctx.addLine(to: CGPoint(x: r.minX + numberWidth, y: max(y, r.minY))); ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: Sheet furniture

    private static func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: max(size, 1), weight: weight), .foregroundColor: color])
    }

    /// Draws text in a box, shrinking it to fit the width; `align` 0 left, 0.5 centre, 1 right.
    private static func put(_ s: String, in r: CGRect, size: CGFloat, weight: NSFont.Weight = .regular, align: CGFloat = 0, color: NSColor = .black) {
        guard !s.isEmpty, r.width > 1 else { return }
        var a = text(s, size: size, weight: weight, color: color)
        var sz = size
        while a.size().width > r.width, sz > 3.5 { sz -= 0.5; a = text(s, size: sz, weight: weight, color: color) }
        let w = a.size().width, h = a.size().height
        a.draw(at: CGPoint(x: r.minX + (r.width - w) * align, y: r.midY - h / 2))
    }

    /// The title block drawn from its template: every cell outlined, with its
    /// caption, and its field, text or image. `placeholders` names empty
    /// fields and image cells (the builder's preview).
    private static func drawTitleBlock(_ template: TitleBlockTemplate, sheet: PlanSheet, in ctx: CGContext, rect: CGRect, document: ProjectDocument, placeholders: Bool) {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        let gray = NSColor(white: 0.35, alpha: 1)
        for cell in template.cells {
            let r = CGRect(x: rect.minX + CGFloat(cell.x) * rect.width, y: rect.minY + CGFloat(cell.y) * rect.height, width: CGFloat(cell.width) * rect.width, height: CGFloat(cell.height) * rect.height)
            guard r.width > 2, r.height > 2 else { continue }
            ctx.setLineWidth(0.75); ctx.stroke(r)
            let pad = min(6, r.width * 0.06)
            var body = r.insetBy(dx: pad, dy: min(3, r.height * 0.08))
            if !cell.caption.isEmpty {
                let cap = max(4.5, min(7, r.height * 0.17))
                put(cell.caption, in: CGRect(x: r.minX + pad, y: r.maxY - cap - 4, width: r.width - 2 * pad, height: cap + 2), size: cap, color: gray)
                body = CGRect(x: body.minX, y: body.minY, width: body.width, height: max(r.height - cap - 7, 4))
            }
            let size = max(4.5, CGFloat(cell.fontScale) * r.height)
            switch cell.content {
            case .field(let f):
                let value = document.project.titleBlockText(f, sheet: sheet)
                if value.isEmpty, placeholders { put("‹\(f.rawValue)›", in: body, size: min(size, 9), align: CGFloat(cell.align), color: NSColor(white: 0.6, alpha: 1)) }
                else { put(value, in: body, size: size, weight: cell.bold ? .bold : .regular, align: CGFloat(cell.align)) }
            case .text(let t):
                put(t, in: body, size: size, weight: cell.bold ? .bold : .regular, align: CGFloat(cell.align))
            case .image(let id):
                if let stored = document.project.sheetImage(id: id), let image = NSImage(data: stored.data), image.size.width > 0, image.size.height > 0 {
                    image.draw(in: fitted(image.size, in: r.insetBy(dx: min(6, r.width * 0.08), dy: min(6, r.height * 0.08))))
                } else if placeholders {
                    put("LOGO", in: body, size: min(size, 10), align: 0.5, color: NSColor(white: 0.6, alpha: 1))
                }
            case .empty: break
            }
        }
        ctx.setLineWidth(1.25); ctx.stroke(rect)
    }

    private static func drawNorthArrow(_ twist: Double, in ctx: CGContext, viewport vp: CGRect) {
        let r: CGFloat = max(12, min(30, vp.height * 0.035))
        let c = CGPoint(x: vp.maxX - r - 22, y: vp.maxY - r - 26)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: c.x - r - 6, y: c.y - r - 6, width: 2 * r + 12, height: 2 * r + 20))
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: CGFloat(twist))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        // A half-filled arrowhead pointing north.
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.move(to: CGPoint(x: 0, y: r * 0.95)); ctx.addLine(to: CGPoint(x: -r * 0.38, y: -r * 0.6)); ctx.addLine(to: CGPoint(x: 0, y: -r * 0.25)); ctx.closePath(); ctx.fillPath()
        ctx.move(to: CGPoint(x: 0, y: r * 0.95)); ctx.addLine(to: CGPoint(x: r * 0.38, y: -r * 0.6)); ctx.addLine(to: CGPoint(x: 0, y: -r * 0.25)); ctx.closePath(); ctx.strokePath()
        let n = text("N", size: r * 0.62, weight: .bold)
        n.draw(at: CGPoint(x: -n.size().width / 2, y: r + 1))
        ctx.restoreGState()
    }

    private static func drawScaleBar(_ unitsPerInch: Double, in ctx: CGContext, viewport vp: CGRect, unit: LinearUnit, k: CGFloat) {
        let division = SheetScale.barDivision(unitsPerInch, unit: unit)
        let w = CGFloat(division / unitsPerInch * 72)
        let count = 3
        let total = w * CGFloat(count)
        guard total + 60 < vp.width else { return }
        let barH: CGFloat = 5 * k
        let origin = CGPoint(x: vp.minX + 26, y: vp.minY + 14 + 11 * k)
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fill(CGRect(x: origin.x - 12, y: origin.y - 6 - 10 * k, width: total + 46, height: 12 + 30 * k))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(0.75)
        for i in 0..<count {
            let r = CGRect(x: origin.x + CGFloat(i) * w, y: origin.y, width: w, height: barH)
            if i % 2 == 0 { ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(r) }
            ctx.stroke(r)
        }
        let suffix = unit.isMetric ? " m" : "'"
        for i in 0...count {
            let v = division * Double(i)
            let s = text(SheetScale.trimmed(v) + (i == count ? suffix : ""), size: 7 * k)
            s.draw(at: CGPoint(x: origin.x + CGFloat(i) * w - (i == count ? s.size().width / 3 : s.size().width / 2), y: origin.y - 3 - 8 * k))
        }
        text("SCALE " + SheetScale.label(unitsPerInch, unit: unit), size: 7.5 * k, weight: .semibold).draw(at: CGPoint(x: origin.x, y: origin.y + barH + 3))
    }
}
