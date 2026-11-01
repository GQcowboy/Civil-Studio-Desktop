import SwiftUI
import AppKit
import Combine
import CoreText
import CivilCore

/// Model-space plan view. An AppKit view so we get scroll-wheel zoom, precise
/// mouse tracking for the coordinate tracker, and CoreGraphics drawing for
/// thousands of points, TIN edges and contours.
struct PlanCanvas: NSViewRepresentable {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    func makeNSView(context: Context) -> PlanNSView {
        let v = PlanNSView()
        v.document = document
        v.commands = commands
        return v
    }

    func updateNSView(_ nsView: PlanNSView, context: Context) {
        nsView.document = document
        nsView.commands = commands
        nsView.needsDisplay = true
        if nsView.lastZoomRequest != viewState.zoomExtentsRequested {
            nsView.lastZoomRequest = viewState.zoomExtentsRequested
            nsView.zoomExtents()
        }
    }
}

final class PlanNSView: NSView {
    weak var document: ProjectDocument? { didSet { subscribe() } }
    weak var commands: AppCommands?
    var lastZoomRequest = 0

    private var cancellables: Set<AnyCancellable> = []
    private var scale: CGFloat = 1        // view pixels per drawing unit
    private var center = Point2D.zero     // drawing point at the view centre
    private var didInitialZoom = false
    private var dragStart: NSPoint?
    private var dragStartCenter = Point2D.zero
    private var trackingArea: NSTrackingArea?
    private var mouseWorld: Point2D?

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    private func subscribe() {
        cancellables.removeAll()
        guard let doc = document else { return }
        doc.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
        doc.viewState.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(t); trackingArea = t
    }

    // MARK: Transform

    private func toView(_ p: Point2D) -> CGPoint {
        CGPoint(x: (p.x - center.x) * scale + bounds.midX, y: (p.y - center.y) * scale + bounds.midY)
    }

    private func toWorld(_ v: CGPoint) -> Point2D {
        Point2D(x: (v.x - bounds.midX) / scale + center.x, y: (v.y - bounds.midY) / scale + center.y)
    }

    func zoomExtents() {
        guard let doc = document else { return }
        var b: Bounds2D? = nil
        if let sel = doc.viewState.selection {
            switch sel {
            case .surface(let id): b = doc.surface(id)?.bounds
            case .alignment(let id), .profile(let id, _), .sampleLineGroup(let id, _):
                if let a = doc.alignment(id) { b = Bounds2D(points: doc.cache.geometry(for: a).polyline()) }
            case .point(let id):
                if let p = doc.project.points.first(where: { $0.id == id }) { b = Bounds2D(points: [p.location.plan])?.expanded(by: 20) }
            case .pointGroup(let id):
                if let g = doc.project.pointGroup(id: id) { b = Bounds2D(points: g.members(in: doc.project.points).map { $0.location.plan }) }
            }
        }
        if b == nil || (b!.width < 1e-6 && b!.height < 1e-6) { b = doc.project.bounds }
        guard var bb = b, bounds.width > 0 else { return }
        if bb.width < 1e-9 && bb.height < 1e-9 { bb = bb.expanded(by: 50) }
        bb = bb.expanded(by: max(bb.width, bb.height) * 0.05 + 1)
        scale = min(bounds.width / CGFloat(max(bb.width, 1e-9)), bounds.height / CGFloat(max(bb.height, 1e-9)))
        center = bb.center
        didInitialZoom = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if !didInitialZoom, document?.project.bounds != nil { zoomExtents() }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let doc = document else { return }
        let vs = doc.viewState
        let project = doc.project
        ctx.setFillColor(NSColor(calibratedWhite: 0.13, alpha: 1).cgColor)
        ctx.fill(bounds)
        if !didInitialZoom, project.bounds != nil { zoomExtents() }

        drawGrid(ctx)

        for s in project.surfaces {
            let selected = vs.selection?.surfaceID == s.id
            if vs.showTinEdges || selected && project.surfaces.count > 0 && vs.showTinEdges { drawTin(ctx, s, selected: selected) }
            if vs.showContours { drawContours(ctx, doc.cache.contours(for: s), selected: selected) }
            if selected { drawSurfaceBoundary(ctx, s) }
        }
        if vs.showPoints { drawPoints(ctx, project.points, selection: vs.selection, labels: vs.showPointLabels) }
        for a in project.alignments {
            drawAlignment(ctx, a, geometry: doc.cache.geometry(for: a), selected: vs.selection?.alignmentID == a.id, unit: project.linearUnit, showStations: vs.showAlignmentStations)
            if case .sampleLineGroup(let aid, let gid) = vs.selection, aid == a.id, let g = a.sampleLineGroups.first(where: { $0.id == gid }) {
                drawSampleLines(ctx, group: g, geometry: doc.cache.geometry(for: a), highlight: vs.sectionStation)
            }
        }
        if case .alignmentLayout(let id) = vs.tool, let a = doc.alignment(id) {
            drawLayoutRubberBand(ctx, a)
        }
        if let sta = vs.hoveredStation, let aid = vs.selection?.alignmentID, let g = doc.geometry(for: aid), let (p, d) = g.point(at: sta) {
            // Station marker driven by the profile view hover.
            let n = Vector2D(dx: d.dy, dy: -d.dx)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor); ctx.setLineWidth(1.5)
            ctx.move(to: toView(p + n * (-8 / Double(scale) * 1)))
            ctx.addLine(to: toView(p + n * (8 / Double(scale))))
            ctx.strokePath()
        }
        drawScaleBar(ctx, unit: project.linearUnit)
        if project.bounds == nil { drawEmptyHint(ctx) }
    }

    private func drawEmptyHint(_ ctx: CGContext) {
        let text = "Import points (PENZD/PNEZD) or LandXML from the Home or Insert tab to start."
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        s.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    private func drawGrid(_ ctx: CGContext) {
        // Faint drawing grid at a "nice" interval.
        let target = 120.0 / Double(scale)
        let step = niceStep(target)
        let minW = toWorld(CGPoint(x: 0, y: 0)), maxW = toWorld(CGPoint(x: bounds.maxX, y: bounds.maxY))
        ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.06).cgColor)
        ctx.setLineWidth(1)
        var x = floor(minW.x / step) * step
        var n = 0
        while x <= maxW.x, n < 500 { let v = toView(Point2D(x: x, y: 0)).x; ctx.move(to: CGPoint(x: v, y: 0)); ctx.addLine(to: CGPoint(x: v, y: bounds.maxY)); x += step; n += 1 }
        var y = floor(minW.y / step) * step
        n = 0
        while y <= maxW.y, n < 500 { let v = toView(Point2D(x: 0, y: y)).y; ctx.move(to: CGPoint(x: 0, y: v)); ctx.addLine(to: CGPoint(x: bounds.maxX, y: v)); y += step; n += 1 }
        ctx.strokePath()
    }

    private func niceStep(_ target: Double) -> Double {
        let p = pow(10, floor(log10(max(target, 1e-9))))
        for m in [1.0, 2.0, 5.0, 10.0] where p * m >= target { return p * m }
        return p * 10
    }

    private func drawTin(_ ctx: CGContext, _ s: TinSurface, selected: Bool) {
        ctx.setStrokeColor((selected ? NSColor.systemTeal : NSColor(calibratedRed: 0.3, green: 0.6, blue: 0.3, alpha: 0.6)).cgColor)
        ctx.setLineWidth(0.5)
        for t in s.triangles {
            let a = toView(s.vertices[t.a].plan), b = toView(s.vertices[t.b].plan), c = toView(s.vertices[t.c].plan)
            ctx.move(to: a); ctx.addLine(to: b); ctx.addLine(to: c); ctx.closePath()
        }
        ctx.strokePath()
    }

    private func drawSurfaceBoundary(_ ctx: CGContext, _ s: TinSurface) {
        ctx.setStrokeColor(NSColor.systemTeal.cgColor); ctx.setLineWidth(1.5)
        for (i, j) in s.boundaryEdges() { ctx.move(to: toView(s.vertices[i].plan)); ctx.addLine(to: toView(s.vertices[j].plan)) }
        ctx.strokePath()
    }

    private func drawContours(_ ctx: CGContext, _ contours: [Contour], selected: Bool) {
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.7, blue: 0.3, alpha: 1)]
        for major in [false, true] {
            ctx.setStrokeColor((major ? NSColor(calibratedRed: 0.85, green: 0.55, blue: 0.2, alpha: 1) : NSColor(calibratedRed: 0.6, green: 0.45, blue: 0.2, alpha: 0.8)).cgColor)
            ctx.setLineWidth(major ? 1.2 : 0.5)
            for c in contours where c.isMajor == major {
                guard let f = c.points.first else { continue }
                ctx.move(to: toView(f))
                for p in c.points.dropFirst() { ctx.addLine(to: toView(p)) }
            }
            ctx.strokePath()
        }
        if scale > 0.6 {
            for c in contours where c.isMajor && c.points.count > 4 {
                let mid = c.points[c.points.count / 2]
                NSAttributedString(string: String(format: "%.1f", c.elevation), attributes: labelAttrs).draw(at: toView(mid))
            }
        }
    }

    private func drawPoints(_ ctx: CGContext, _ points: [CogoPoint], selection: Selection?, labels: Bool) {
        let visible = CGRect(origin: .zero, size: bounds.size).insetBy(dx: -20, dy: -20)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor(calibratedWhite: 0.85, alpha: 1)]
        let showLabels = labels && scale > 1.5
        ctx.setStrokeColor(NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1).cgColor)
        ctx.setLineWidth(1)
        var drawn = 0
        for p in points {
            let v = toView(p.location.plan)
            guard visible.contains(v) else { continue }
            drawn += 1
            if drawn > 20000 { break }
            ctx.move(to: CGPoint(x: v.x - 3, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 3, y: v.y))
            ctx.move(to: CGPoint(x: v.x, y: v.y - 3)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 3))
        }
        ctx.strokePath()
        if showLabels {
            for p in points.prefix(5000) {
                let v = toView(p.location.plan)
                guard visible.contains(v) else { continue }
                NSAttributedString(string: "\(p.number)\n\(String(format: "%.2f", p.elevation))\n\(p.rawDescription)", attributes: attrs).draw(at: CGPoint(x: v.x + 4, y: v.y - 24))
            }
        }
        if case .point(let id) = selection, let p = points.first(where: { $0.id == id }) {
            let v = toView(p.location.plan)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor); ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: v.x - 7, y: v.y - 7, width: 14, height: 14))
        }
    }

    private func drawAlignment(_ ctx: CGContext, _ a: Alignment, geometry g: AlignmentGeometry, selected: Bool, unit: LinearUnit, showStations: Bool) {
        let poly = g.polyline(chordTolerance: 0.5 / Double(scale))
        guard let first = poly.first else {
            if a.pis.count == 1 { drawPI(ctx, a.pis[0].location, selected: true) }
            return
        }
        let color = selected ? NSColor.systemBlue : NSColor(calibratedRed: 0.9, green: 0.3, blue: 0.25, alpha: 1)
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(selected ? 2.2 : 1.6)
        ctx.move(to: toView(first))
        for p in poly.dropFirst() { ctx.addLine(to: toView(p)) }
        ctx.strokePath()

        // Station ticks and labels.
        let majorAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: color]
        if showStations {
            let f = StationFormatter(unit: unit, decimals: 0)
            let minor = g.stations(interval: a.minorStationInterval)
            ctx.setLineWidth(1)
            if scale * CGFloat(a.minorStationInterval) > 6 {
                for s in minor { if let (p, d) = g.point(at: s) { tick(ctx, p, d, 4) } }
            }
            ctx.strokePath()
            let major = g.stations(interval: a.majorStationInterval)
            ctx.setLineWidth(1.5)
            var labels: [(CGPoint, Double, String)] = []
            for s in major {
                guard let (p, d) = g.point(at: s) else { continue }
                tick(ctx, p, d, 8)
                if scale * CGFloat(a.majorStationInterval) > 22 {
                    let n = d.leftNormal
                    labels.append((toView(p + n * (14 / Double(scale))), d.angle, f.string(for: s)))
                }
            }
            ctx.strokePath()
            for (lp, ang, text) in labels {
                drawRotated(NSAttributedString(string: text, attributes: majorAttrs), at: lp, angle: ang, color: color)
            }
        }
        if selected {
            if a.importedEntities == nil { for pi in a.pis { drawPI(ctx, pi.location, selected: true) } }
            // Tangent lines between PIs.
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.4).cgColor); ctx.setLineWidth(0.8)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            if a.importedEntities == nil, let f = a.pis.first { ctx.move(to: toView(f.location)); for p in a.pis.dropFirst() { ctx.addLine(to: toView(p.location)) } }
            ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            let gpAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.systemBlue]
            for gp in g.geometryPoints() where gp.label != "PI" {
                let v = toView(gp.location)
                NSAttributedString(string: gp.label, attributes: gpAttrs).draw(at: CGPoint(x: v.x + 5, y: v.y + 3))
            }
        }
        // Name label at the start.
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: color]
        let v0 = toView(first)
        NSAttributedString(string: a.name, attributes: nameAttrs).draw(at: CGPoint(x: v0.x + 6, y: v0.y + 6))
    }

    private func tick(_ ctx: CGContext, _ p: Point2D, _ d: Vector2D, _ px: CGFloat) {
        let n = d.leftNormal
        let v = toView(p)
        ctx.move(to: CGPoint(x: v.x - CGFloat(n.dx) * px, y: v.y - CGFloat(n.dy) * px))
        ctx.addLine(to: CGPoint(x: v.x + CGFloat(n.dx) * px, y: v.y + CGFloat(n.dy) * px))
    }

    private func drawRotated(_ s: NSAttributedString, at p: CGPoint, angle: Double, color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        var a = angle
        // Keep labels readable (never upside down).
        if a > .pi / 2 { a -= .pi } else if a < -.pi / 2 { a += .pi }
        let colored = NSMutableAttributedString(attributedString: s)
        colored.addAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), value: true, range: NSRange(location: 0, length: colored.length))
        let line = CTLineCreateWithAttributedString(colored)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: a)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: -width / 2, y: 0)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawPI(_ ctx: CGContext, _ p: Point2D, selected: Bool) {
        let v = toView(p)
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: v.x - 3, y: v.y - 3, width: 6, height: 6))
    }

    private func drawLayoutRubberBand(_ ctx: CGContext, _ a: Alignment) {
        guard let last = a.pis.last?.location, let m = mouseWorld else { return }
        ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.move(to: toView(last)); ctx.addLine(to: toView(m)); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let d = last.distance(to: m)
        let bearing = (m - last).angle
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.white]
        let v = toView(m)
        NSAttributedString(string: String(format: "L %.2f  Az %.2f°", d, azimuth(bearing)), attributes: attrs).draw(at: CGPoint(x: v.x + 10, y: v.y + 10))
    }

    /// Mathematical angle (CCW from east) to surveying azimuth (CW from north).
    private func azimuth(_ angle: Double) -> Double {
        var az = 90 - angle * 180 / .pi
        while az < 0 { az += 360 }
        while az >= 360 { az -= 360 }
        return az
    }

    private func drawSampleLines(_ ctx: CGContext, group: SampleLineGroup, geometry g: AlignmentGeometry, highlight: Double?) {
        ctx.setStrokeColor(NSColor.systemPurple.cgColor); ctx.setLineWidth(1)
        for s in ProfileGeometry.sampleStations(group: group, alignment: g) {
            guard let (p, d) = g.point(at: s) else { continue }
            let right = Vector2D(dx: d.dy, dy: -d.dx)
            ctx.move(to: toView(p + right * (-group.leftSwath))); ctx.addLine(to: toView(p + right * group.rightSwath))
        }
        ctx.strokePath()
        if let h = highlight, let (p, d) = g.point(at: h) {
            let right = Vector2D(dx: d.dy, dy: -d.dx)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor); ctx.setLineWidth(2)
            ctx.move(to: toView(p + right * (-group.leftSwath))); ctx.addLine(to: toView(p + right * group.rightSwath)); ctx.strokePath()
        }
    }

    private func drawScaleBar(_ ctx: CGContext, unit: LinearUnit) {
        let target = 120.0 / Double(scale)
        let len = niceStep(target)
        let px = CGFloat(len) * scale
        let origin = CGPoint(x: bounds.maxX - px - 20, y: 16)
        ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(2)
        ctx.move(to: origin); ctx.addLine(to: CGPoint(x: origin.x + px, y: origin.y)); ctx.strokePath()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.white]
        let label = len >= 1 ? String(format: "%.0f %@", len, unit.abbreviation) : String(format: "%.2f %@", len, unit.abbreviation)
        NSAttributedString(string: label, attributes: attrs).draw(at: CGPoint(x: origin.x, y: origin.y + 4))
    }

    // MARK: Interaction

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.subtype == .mouseEvent || abs(event.scrollingDeltaY) > 0 && !event.hasPreciseScrollingDeltas {
            let factor = pow(1.0015, -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10))
            zoom(by: CGFloat(factor), at: convert(event.locationInWindow, from: nil))
        } else {
            center = Point2D(x: center.x - event.scrollingDeltaX / scale, y: center.y + event.scrollingDeltaY / scale)
            needsDisplay = true
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    private func zoom(by factor: CGFloat, at anchor: CGPoint) {
        let before = toWorld(anchor)
        scale = min(max(scale * factor, 1e-4), 1e5)
        let after = toWorld(anchor)
        center = Point2D(x: center.x + (before.x - after.x), y: center.y + (before.y - after.y))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(event.locationInWindow, from: nil)
        guard let doc = document, let cmd = commands else { return }
        switch doc.viewState.tool {
        case .alignmentLayout(let id):
            if event.clickCount == 2 { cmd.finishAlignmentLayout(); return }
            cmd.addPI(to: id, at: toWorld(v))
        case .inquiry:
            let w = toWorld(v)
            var msg = String(format: "Inquiry: E %.3f N %.3f", w.easting, w.northing)
            if let (z, s) = doc.elevation(at: w) { msg += String(format: "  Z %.3f (%@)", z, s.name) }
            if let aid = doc.viewState.selection?.alignmentID, let g = doc.geometry(for: aid), let so = g.stationOffset(of: w) {
                msg += "  " + StationFormatter(unit: doc.project.linearUnit).string(for: so.station) + String(format: " off %+.3f", so.offset)
            }
            doc.viewState.log(msg)
        case .select:
            dragStart = v; dragStartCenter = center
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let v = convert(event.locationInWindow, from: nil)
        center = Point2D(x: dragStartCenter.x - (v.x - start.x) / scale, y: dragStartCenter.y - (v.y - start.y) / scale)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart else { return }
        dragStart = nil
        let v = convert(event.locationInWindow, from: nil)
        if hypot(v.x - start.x, v.y - start.y) < 3 { select(at: v) }
    }

    override func mouseMoved(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        let w = toWorld(v)
        mouseWorld = w
        document?.viewState.cursorWorld = w
        if case .alignmentLayout = document?.viewState.tool { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        document?.viewState.cursorWorld = nil
        mouseWorld = nil
    }

    override func keyDown(with event: NSEvent) {
        guard let doc = document, let cmd = commands else { return }
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            if case .alignmentLayout = doc.viewState.tool { cmd.finishAlignmentLayout() } else { super.keyDown(with: event) }
        case 53:  // Escape
            if case .alignmentLayout(let id) = doc.viewState.tool {
                doc.mutate("Cancel Alignment") { $0.alignments.removeAll { $0.id == id } }
                doc.viewState.tool = .select; doc.viewState.selection = nil
                doc.viewState.log("Alignment layout cancelled.")
            } else { doc.viewState.tool = .select; doc.viewState.selection = nil }
        case 51, 117:  // Delete
            if let sel = doc.viewState.selection { cmd.delete(sel) }
        default:
            super.keyDown(with: event)
        }
    }

    private func select(at v: CGPoint) {
        guard let doc = document else { return }
        let w = toWorld(v)
        let tol = 8 / Double(scale)
        // Points first.
        var best: (Double, Selection)? = nil
        for p in doc.project.points {
            let d = p.location.plan.distance(to: w)
            if d < tol, best == nil || d < best!.0 { best = (d, .point(p.id)) }
        }
        if best == nil {
            for a in doc.project.alignments {
                let g = doc.cache.geometry(for: a)
                if let so = g.stationOffset(of: w), abs(so.offset) < tol, so.station >= g.startingStation - tol, so.station <= g.endStation + tol {
                    if best == nil || abs(so.offset) < best!.0 { best = (abs(so.offset), .alignment(a.id)) }
                }
                for pi in a.pis where pi.location.distance(to: w) < tol { best = (0, .alignment(a.id)) }
            }
        }
        if best == nil {
            for s in doc.project.surfaces where doc.cache.query(for: s).triangleIndex(containing: w) != nil {
                best = (0, .surface(s.id)); break
            }
        }
        doc.viewState.selection = best?.1
        if let b = best { doc.viewState.log(describe(b.1, in: doc)) }
    }

    private func describe(_ sel: Selection, in doc: ProjectDocument) -> String {
        switch sel {
        case .point(let id):
            guard let p = doc.project.points.first(where: { $0.id == id }) else { return "" }
            return String(format: "COGO Point %d  E %.3f N %.3f Z %.3f  %@", p.number, p.easting, p.northing, p.elevation, p.rawDescription)
        case .surface(let id): return "Surface \(doc.surface(id)?.name ?? "")"
        case .alignment(let id):
            guard let a = doc.alignment(id) else { return "" }
            return String(format: "Alignment %@  length %.3f", a.name, doc.cache.geometry(for: a).length)
        default: return ""
        }
    }
}
