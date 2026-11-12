import AppKit
import CivilCore

/// Draws plan sheets as PDF pages: a white page, the viewport (the plan
/// view's own drawing code at the sheet's scale, as vectors, with point
/// clouds, map tiles and PDF underlays as rasters), the border, a title block,
/// a north arrow and a graphic scale.
enum PlanSheetRenderer {
    struct Options {
        /// Raster pixels per point for point clouds, tiles and underlays (4 ≈ 288 dpi).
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

    private static func inGraphicsContext(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func draw(_ sheet: PlanSheet, in ctx: CGContext, document: ProjectDocument, plan: PlanNSView, options: Options) {
        let unit = document.project.linearUnit
        let page = CGRect(x: 0, y: 0, width: sheet.pageWidth * 72, height: sheet.pageHeight * 72)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(page)
        let f = sheet.viewportFrame
        let vp = CGRect(x: f.x * 72, y: f.y * 72, width: f.width * 72, height: f.height * 72)

        // The viewport: the plan view drawn at the sheet scale. A turned sheet
        // draws a square that covers the frame's diagonal, then clips.
        let ppu = CGFloat(72 / sheet.unitsPerInch)
        let side = (vp.width * vp.width + vp.height * vp.height).squareRoot()
        let size = abs(sheet.twist) < 1e-9 ? vp.size : CGSize(width: side, height: side)
        let raster = min(options.rasterScale, 6000 / max(size.width, size.height, 1))
        plan.configureForPlot(center: sheet.center, pointsPerUnit: ppu, size: size, settings: PlanNSView.PlotSettings(rasterScale: max(1, raster), showMap: sheet.showMap))
        if options.settle { settle(plan, document: document) }
        ctx.saveGState()
        ctx.clip(to: vp)
        ctx.translateBy(x: vp.midX, y: vp.midY)
        ctx.rotate(by: CGFloat(sheet.twist))
        ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
        inGraphicsContext(ctx) { plan.draw(plan.bounds) }
        ctx.restoreGState()

        inGraphicsContext(ctx) {
            let black = CGColor(gray: 0, alpha: 1)
            ctx.setStrokeColor(black)
            // Viewport frame, sheet border.
            ctx.setLineWidth(0.75); ctx.stroke(vp)
            let border = page.insetBy(dx: sheet.margin * 72, dy: sheet.margin * 72)
            ctx.setLineWidth(2); ctx.stroke(border)
            if sheet.showScaleBar { drawScaleBar(sheet, in: ctx, viewport: vp, unit: unit) }
            if sheet.showNorthArrow { drawNorthArrow(sheet, in: ctx, viewport: vp) }
            drawTitleBlock(sheet, in: ctx, rect: CGRect(x: border.minX, y: border.minY, width: border.width, height: sheet.titleBlockHeight * 72), unit: unit)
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

    // MARK: Sheet furniture

    private static func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }

    /// Draws text in a box, shrinking it to fit the width; `align` 0 left, 0.5 centre, 1 right.
    private static func put(_ s: String, in r: CGRect, size: CGFloat, weight: NSFont.Weight = .regular, align: CGFloat = 0, color: NSColor = .black) {
        guard !s.isEmpty else { return }
        var a = text(s, size: size, weight: weight, color: color)
        var sz = size
        while a.size().width > r.width, sz > 4 { sz -= 0.5; a = text(s, size: sz, weight: weight, color: color) }
        let w = a.size().width, h = a.size().height
        a.draw(at: CGPoint(x: r.minX + (r.width - w) * align, y: r.midY - h / 2))
    }

    private static func drawTitleBlock(_ sheet: PlanSheet, in ctx: CGContext, rect: CGRect, unit: LinearUnit) {
        let tb = sheet.titleBlock
        let h = rect.height
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(1.25); ctx.stroke(rect)
        // Columns: company / project, sheet title, the data grid, the sheet number.
        let x1 = rect.minX + rect.width * 0.34, x2 = rect.minX + rect.width * 0.64, x3 = rect.minX + rect.width * 0.86
        ctx.setLineWidth(0.75)
        for x in [x1, x2, x3] { ctx.move(to: CGPoint(x: x, y: rect.minY)); ctx.addLine(to: CGPoint(x: x, y: rect.maxY)) }
        ctx.strokePath()
        let pad: CGFloat = 6
        let label = max(5, h * 0.085), value = max(7, h * 0.15)
        func cell(_ caption: String, _ v: String, _ r: CGRect, valueSize: CGFloat? = nil, weight: NSFont.Weight = .regular) {
            put(caption.uppercased(), in: CGRect(x: r.minX + pad, y: r.maxY - label - 5, width: r.width - 2 * pad, height: label + 2), size: label, color: NSColor(white: 0.35, alpha: 1))
            put(v, in: CGRect(x: r.minX + pad, y: r.minY + 2, width: r.width - 2 * pad, height: r.height - label - 6), size: valueSize ?? value, weight: weight)
        }
        // Company over project and client.
        let c0 = CGRect(x: rect.minX, y: rect.minY, width: x1 - rect.minX, height: h)
        if tb.company.isEmpty {
            cell("Project", tb.project, CGRect(x: c0.minX, y: c0.midY, width: c0.width, height: h / 2), valueSize: h * 0.2, weight: .semibold)
        } else {
            cell("", tb.company, CGRect(x: c0.minX, y: c0.midY, width: c0.width, height: h / 2), valueSize: h * 0.22, weight: .bold)
        }
        ctx.move(to: CGPoint(x: c0.minX, y: c0.midY)); ctx.addLine(to: CGPoint(x: c0.maxX, y: c0.midY)); ctx.strokePath()
        if tb.company.isEmpty {
            cell("Client", tb.client, CGRect(x: c0.minX, y: c0.minY, width: c0.width, height: h / 2))
        } else {
            cell("Project", tb.client.isEmpty ? tb.project : "\(tb.project) — \(tb.client)", CGRect(x: c0.minX, y: c0.minY, width: c0.width, height: h / 2))
        }
        // Sheet title.
        cell("Sheet title", sheet.title, CGRect(x: x1, y: rect.minY, width: x2 - x1, height: h), valueSize: h * 0.24, weight: .semibold)
        // Data grid: scale, date / drawn, checked, revision.
        let gw = (x3 - x2) / 2, gh = h / 2
        ctx.move(to: CGPoint(x: x2 + gw, y: rect.minY)); ctx.addLine(to: CGPoint(x: x2 + gw, y: rect.maxY))
        ctx.move(to: CGPoint(x: x2, y: rect.midY)); ctx.addLine(to: CGPoint(x: x3, y: rect.midY)); ctx.strokePath()
        cell("Scale", SheetScale.label(sheet.unitsPerInch, unit: unit), CGRect(x: x2, y: rect.midY, width: gw, height: gh))
        cell("Date", tb.date, CGRect(x: x2 + gw, y: rect.midY, width: gw, height: gh))
        cell("Drawn / checked", [tb.drawnBy, tb.checkedBy].filter { !$0.isEmpty }.joined(separator: " / "), CGRect(x: x2, y: rect.minY, width: gw, height: gh))
        cell("Revision", tb.revision, CGRect(x: x2 + gw, y: rect.minY, width: gw, height: gh))
        // Sheet number.
        let c3 = CGRect(x: x3, y: rect.minY, width: rect.maxX - x3, height: h)
        put("SHEET", in: CGRect(x: c3.minX + pad, y: c3.maxY - label - 5, width: c3.width - 2 * pad, height: label + 2), size: label, color: NSColor(white: 0.35, alpha: 1))
        put(sheet.number, in: CGRect(x: c3.minX + pad, y: c3.minY + 2, width: c3.width - 2 * pad, height: h - label - 6), size: h * 0.42, weight: .bold, align: 0.5)
    }

    private static func drawNorthArrow(_ sheet: PlanSheet, in ctx: CGContext, viewport vp: CGRect) {
        let r: CGFloat = max(16, min(30, vp.height * 0.035))
        let c = CGPoint(x: vp.maxX - r - 22, y: vp.maxY - r - 26)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: c.x - r - 6, y: c.y - r - 6, width: 2 * r + 12, height: 2 * r + 20))
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: CGFloat(sheet.twist))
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

    private static func drawScaleBar(_ sheet: PlanSheet, in ctx: CGContext, viewport vp: CGRect, unit: LinearUnit) {
        let division = SheetScale.barDivision(sheet.unitsPerInch, unit: unit)
        let w = CGFloat(division / sheet.unitsPerInch * 72)
        let count = 3
        // Lettering grows with the paper: 7 pt on letter and tabloid, 10 pt on D size.
        let k = CGFloat(max(1, (sheet.pageHeight / 11).squareRoot()))
        let barH: CGFloat = 5 * k
        let origin = CGPoint(x: vp.minX + 26, y: vp.minY + 14 + 11 * k)
        let total = w * CGFloat(count)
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
        text("SCALE " + SheetScale.label(sheet.unitsPerInch, unit: unit), size: 7.5 * k, weight: .semibold).draw(at: CGPoint(x: origin.x, y: origin.y + barH + 3))
    }
}
