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

/// Colours for corridor point codes, after the Civil 3D code set style.
enum CodeColors {
    static func color(for code: String) -> NSColor {
        switch code {
        case "Crown": return .systemRed
        case "ETW": return .systemYellow
        case "EPS": return NSColor(calibratedRed: 1, green: 0.7, blue: 0.3, alpha: 1)
        case "Flowline_Gutter", "Top_Curb", "Back_Curb": return NSColor(calibratedWhite: 0.8, alpha: 1)
        case "Sidewalk_In", "Sidewalk_Out", "Daylight_Attach": return NSColor(calibratedRed: 0.85, green: 0.8, blue: 0.6, alpha: 1)
        case "Ditch_In", "Ditch_Out": return .systemBlue
        case "Daylight": return .systemGreen
        default: return .systemGray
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

    private func selectionBounds(_ sel: Selection, in doc: ProjectDocument) -> Bounds2D? {
        switch sel {
        case .surface(let id): return doc.surface(id)?.bounds
        case .alignment(let id), .profile(let id, _), .sampleLineGroup(let id, _):
            return doc.alignment(id).map { Bounds2D(points: doc.cache.geometry(for: $0).polyline()) } ?? nil
        case .point(let id):
            return doc.project.points.first(where: { $0.id == id }).flatMap { Bounds2D(points: [$0.location.plan])?.expanded(by: 20) }
        case .pointGroup(let id):
            return doc.project.pointGroup(id: id).flatMap { Bounds2D(points: $0.members(in: doc.project.points).map { $0.location.plan }) }
        case .site(let id): return doc.site(id)?.bounds
        case .parcel(let sid, let pid): return doc.site(sid)?.parcels.first { $0.id == pid }?.bounds
        case .featureLine(let sid, let lid): return doc.site(sid)?.featureLine(id: lid)?.bounds
        case .gradingGroup(let sid, let gid):
            guard let m = doc.gradingModel(site: sid, group: gid) else { return nil }
            return Bounds2D(points: m.gradings.flatMap { $0.daylight.map(\.plan) + $0.projections.map { $0.0.plan } })
        case .assembly: return nil
        case .corridor(let id): return doc.corridorModel(id)?.bounds
        case .pipeNetwork(let id): return doc.pipeNetwork(id)?.bounds?.expanded(by: 10)
        case .structure(let nid, let sid):
            return doc.pipeNetwork(nid)?.structure(id: sid).flatMap { Bounds2D(points: [$0.location])?.expanded(by: 15) }
        case .pipe(let nid, let pid):
            guard let n = doc.pipeNetwork(nid), let p = n.pipe(id: pid), let a = n.structure(id: p.startStructureID), let b = n.structure(id: p.endStructureID) else { return nil }
            return Bounds2D(points: [a.location, b.location])?.expanded(by: 10)
        }
    }

    func zoomExtents() {
        guard let doc = document else { return }
        var b: Bounds2D? = doc.viewState.selection.flatMap { selectionBounds($0, in: doc) }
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
            if vs.showTinEdges { drawTin(ctx, s, selected: selected) }
            if vs.showContours { drawContours(ctx, doc.cache.contours(for: s), selected: selected) }
            if selected { drawSurfaceBoundary(ctx, s) }
        }
        // Derived (corridor / grading) surfaces draw only when selected.
        if let sid = vs.selection?.surfaceID, let s = doc.derivedSurfaces.first(where: { $0.id == sid }) {
            drawTin(ctx, s, selected: true)
            drawContours(ctx, doc.cache.contours(for: s), selected: true)
            drawSurfaceBoundary(ctx, s)
        }
        if vs.showParcels { for site in project.sites { drawParcels(ctx, site, selection: vs.selection) } }
        if vs.showFeatureLines { for site in project.sites { drawFeatureLinesAndGrading(ctx, site, doc: doc, selection: vs.selection) } }
        if vs.showPoints { drawPoints(ctx, project.points, selection: vs.selection, labels: vs.showPointLabels) }
        if vs.showCorridors {
            for c in project.corridors { drawCorridor(ctx, c, model: doc.cache.corridorModel(for: c, project: project), selected: vs.selection?.corridorID == c.id, sections: vs.showCorridorSections) }
        }
        for a in project.alignments {
            drawAlignment(ctx, a, geometry: doc.cache.geometry(for: a), selected: vs.selection?.alignmentID == a.id, unit: project.linearUnit, showStations: vs.showAlignmentStations)
            if case .sampleLineGroup(let aid, let gid) = vs.selection, aid == a.id, let g = a.sampleLineGroups.first(where: { $0.id == gid }) {
                drawSampleLines(ctx, group: g, geometry: doc.cache.geometry(for: a), highlight: vs.sectionStation)
            }
        }
        if vs.showPipeNetworks { for n in project.pipeNetworks { drawPipeNetwork(ctx, n, selection: vs.selection) } }
        drawRubberBand(ctx, doc)
        if let sta = vs.hoveredStation, let aid = doc.contextAlignmentID, let g = doc.geometry(for: aid), let (p, d) = g.point(at: sta) {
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

    /// Dashed line from the last placed vertex to the cursor for every layout tool.
    private func drawRubberBand(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let m = mouseWorld else { return }
        var last: Point2D? = nil
        var closeTo: Point2D? = nil
        switch doc.viewState.tool {
        case .alignmentLayout(let id): last = doc.alignment(id)?.pis.last?.location
        case .parcelLayout(let sid, let pid):
            let v = doc.site(sid)?.parcels.first { $0.id == pid }?.vertices ?? []
            last = v.last; closeTo = v.count >= 2 ? v.first : nil
        case .featureLineLayout(let sid, let lid, _): last = doc.site(sid)?.featureLine(id: lid)?.points.last?.plan
        case .pipeLayout(let nid): last = doc.pipeNetwork(nid)?.structures.last?.location
        default: return
        }
        guard let last else { return }
        ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.move(to: toView(last)); ctx.addLine(to: toView(m)); ctx.strokePath()
        if let c = closeTo { ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.35).cgColor); ctx.move(to: toView(m)); ctx.addLine(to: toView(c)); ctx.strokePath() }
        ctx.setLineDash(phase: 0, lengths: [])
        let d = last.distance(to: m)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.white]
        let v = toView(m)
        var text = String(format: "L %.2f  %@", d, Bearing.quadrantBearing(from: last, to: m))
        if case .pipeLayout(let nid) = doc.viewState.tool, let n = doc.pipeNetwork(nid), let z = n.referenceSurfaceID.flatMap({ doc.surface($0) }).flatMap({ doc.cache.query(for: $0).elevation(at: m) }) {
            text += String(format: "  rim %.2f", z)
        }
        NSAttributedString(string: text, attributes: attrs).draw(at: CGPoint(x: v.x + 10, y: v.y + 10))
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

    // MARK: Corridors

    private func drawCorridor(_ ctx: CGContext, _ c: Corridor, model m: CorridorModel, selected: Bool, sections: Bool) {
        guard !m.sections.isEmpty else { return }
        if sections || selected {
            ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: sections ? 0.35 : 0.12).cgColor); ctx.setLineWidth(0.6)
            for s in m.sections {
                let top = s.polyline(linkCode: "Top")
                guard let f = top.first else { continue }
                ctx.move(to: toView(f.location.plan))
                for p in top.dropFirst() { ctx.addLine(to: toView(p.location.plan)) }
            }
            ctx.strokePath()
        }
        for fl in m.featureLines {
            guard let f = fl.points.first else { continue }
            let color = CodeColors.color(for: fl.code)
            ctx.setStrokeColor((selected ? color : color.withAlphaComponent(0.75)).cgColor)
            ctx.setLineWidth(fl.code == "Daylight" ? 1.4 : (selected ? 1.2 : 0.9))
            ctx.move(to: toView(f.plan))
            for p in fl.points.dropFirst() { ctx.addLine(to: toView(p.plan)) }
            ctx.strokePath()
        }
        // Label at the first section.
        if let s = m.sections.first {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: selected ? NSColor.systemBlue : NSColor.systemGreen]
            let v = toView(s.origin)
            NSAttributedString(string: c.name, attributes: attrs).draw(at: CGPoint(x: v.x + 6, y: v.y - 16))
        }
    }

    // MARK: Sites

    private func drawParcels(_ ctx: CGContext, _ site: Site, selection: Selection?) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1)]
        for p in site.parcels {
            guard let f = p.vertices.first else { continue }
            let selected: Bool = { if case .parcel(_, let pid) = selection { return pid == p.id } else { return false } }()
            let fill: NSColor = {
                switch p.style {
                case "Right of Way": return NSColor(calibratedRed: 0.5, green: 0.5, blue: 0.55, alpha: 0.18)
                case "Single-Family": return NSColor(calibratedRed: 0.9, green: 0.8, blue: 0.3, alpha: 0.14)
                case "Multi-Family": return NSColor(calibratedRed: 0.9, green: 0.6, blue: 0.3, alpha: 0.14)
                case "Open Space": return NSColor(calibratedRed: 0.3, green: 0.8, blue: 0.3, alpha: 0.14)
                case "Easement": return NSColor(calibratedRed: 0.5, green: 0.6, blue: 1, alpha: 0.12)
                default: return NSColor(calibratedRed: 0.8, green: 0.8, blue: 0.8, alpha: 0.1)
                }
            }()
            ctx.move(to: toView(f))
            for v in p.vertices.dropFirst() { ctx.addLine(to: toView(v)) }
            if p.vertices.count >= 3 { ctx.closePath() }
            ctx.setFillColor((selected ? NSColor.systemBlue.withAlphaComponent(0.2) : fill).cgColor)
            ctx.setStrokeColor((selected ? NSColor.systemBlue : NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1)).cgColor)
            ctx.setLineWidth(selected ? 2 : 1.2)
            ctx.drawPath(using: p.vertices.count >= 3 ? .fillStroke : .stroke)
            if selected || scale * CGFloat(max(p.bounds?.width ?? 0, 1)) > 60, let c = p.centroid {
                let label = NSAttributedString(string: "\(p.name)\n\(String(format: "%.1f", p.area))", attributes: attrs)
                let size = label.size()
                let v = toView(c)
                label.draw(at: CGPoint(x: v.x - size.width / 2, y: v.y - size.height / 2))
            }
            if selected {
                let segAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.systemBlue]
                for s in p.segments where scale * CGFloat(s.length) > 60 {
                    let mid = s.start.interpolated(to: s.end, t: 0.5)
                    drawRotated(NSAttributedString(string: "\(s.bearing)  \(String(format: "%.2f", s.length))", attributes: segAttrs), at: toView(mid + (s.end - s.start).normalized.leftNormal * (10 / Double(scale))), angle: (s.end - s.start).angle, color: .systemBlue)
                }
                for v in p.vertices { let q = toView(v); ctx.setFillColor(NSColor.systemBlue.cgColor); ctx.fill(CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)) }
            }
        }
    }

    private func drawFeatureLinesAndGrading(_ ctx: CGContext, _ site: Site, doc: ProjectDocument, selection: Selection?) {
        for fl in site.featureLines {
            guard let f = fl.points.first else { continue }
            let selected: Bool = { if case .featureLine(_, let lid) = selection { return lid == fl.id } else { return false } }()
            ctx.setStrokeColor((selected ? NSColor.systemBlue : NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1)).cgColor)
            ctx.setLineWidth(selected ? 2.2 : 1.5)
            ctx.move(to: toView(f.plan))
            for p in fl.points.dropFirst() { ctx.addLine(to: toView(p.plan)) }
            if fl.closed { ctx.closePath() }
            ctx.strokePath()
            if selected || scale > 2 {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1)]
                for p in fl.points {
                    let v = toView(p.plan)
                    ctx.setFillColor(NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1).cgColor)
                    ctx.fillEllipse(in: CGRect(x: v.x - 2.5, y: v.y - 2.5, width: 5, height: 5))
                    if selected { NSAttributedString(string: String(format: "%.2f", p.z), attributes: attrs).draw(at: CGPoint(x: v.x + 4, y: v.y + 2)) }
                }
            }
            let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1)]
            let v0 = toView(f.plan)
            NSAttributedString(string: fl.name, attributes: nameAttrs).draw(at: CGPoint(x: v0.x + 6, y: v0.y - 14))
        }
        for g in site.gradingGroups {
            let m = doc.cache.gradingModel(for: g, site: site, project: doc.project)
            let selected: Bool = { if case .gradingGroup(_, let gid) = selection { return gid == g.id } else { return false } }()
            for gm in m.gradings {
                ctx.setStrokeColor((selected ? NSColor.systemBlue : NSColor.systemCyan).withAlphaComponent(0.6).cgColor); ctx.setLineWidth(0.7)
                for (a, b) in gm.projections { ctx.move(to: toView(a.plan)); ctx.addLine(to: toView(b.plan)) }
                ctx.strokePath()
                guard let f = gm.daylight.first else { continue }
                ctx.setStrokeColor((selected ? NSColor.systemBlue : NSColor.systemCyan).cgColor); ctx.setLineWidth(selected ? 2 : 1.3)
                ctx.move(to: toView(f.plan))
                for p in gm.daylight.dropFirst() { ctx.addLine(to: toView(p.plan)) }
                if gm.closed { ctx.closePath() }
                ctx.strokePath()
            }
        }
    }

    // MARK: Pipe networks

    private func drawPipeNetwork(_ ctx: CGContext, _ n: PipeNetwork, selection: Selection?) {
        let netSelected = selection?.networkID == n.id
        let base = NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: base]
        for p in n.pipes {
            guard let a = n.structure(id: p.startStructureID), let b = n.structure(id: p.endStructureID) else { continue }
            let sel: Bool = { if case .pipe(_, let pid) = selection { return pid == p.id } else { return false } }()
            let d = (b.location - a.location).normalized
            let nrm = d.leftNormal * (p.outerDiameter / 2)
            let half = max(CGFloat(p.outerDiameter / 2) * scale, 1.5)
            ctx.setStrokeColor((sel ? NSColor.systemBlue : (netSelected ? base : base.withAlphaComponent(0.8))).cgColor)
            ctx.setLineWidth(sel ? 2 : 1)
            if half > 2 {
                ctx.move(to: toView(a.location + nrm)); ctx.addLine(to: toView(b.location + nrm))
                ctx.move(to: toView(a.location + nrm * -1)); ctx.addLine(to: toView(b.location + nrm * -1))
            } else {
                ctx.move(to: toView(a.location)); ctx.addLine(to: toView(b.location))
            }
            ctx.strokePath()
            // Flow arrow at the midpoint.
            let mid = a.location.interpolated(to: b.location, t: 0.5)
            let v = toView(mid)
            let ax = CGFloat(d.dx), ay = CGFloat(d.dy)
            ctx.move(to: CGPoint(x: v.x - ax * 6 - ay * 4, y: v.y - ay * 6 + ax * 4)); ctx.addLine(to: CGPoint(x: v.x + ax * 6, y: v.y + ay * 6)); ctx.addLine(to: CGPoint(x: v.x - ax * 6 + ay * 4, y: v.y - ay * 6 - ax * 4))
            ctx.strokePath()
            if netSelected || scale * CGFloat(a.location.distance(to: b.location)) > 120 {
                drawRotated(NSAttributedString(string: String(format: "%@ Ø%.2f %.2f%%", p.name, p.innerDiameter, PipeGeometry.slopePercent(p, in: n) ?? 0), attributes: attrs), at: toView(mid + d.leftNormal * ((p.outerDiameter / 2) + 8 / Double(scale))), angle: d.angle, color: sel ? .systemBlue : base)
            }
        }
        for s in n.structures {
            let sel: Bool = { if case .structure(_, let sid) = selection { return sid == s.id } else { return false } }()
            let v = toView(s.location)
            let r = max(CGFloat(s.diameter / 2) * scale, 3)
            ctx.setStrokeColor((sel ? NSColor.systemBlue : base).cgColor); ctx.setLineWidth(sel ? 2 : 1.2)
            ctx.setFillColor(NSColor(calibratedWhite: 0.13, alpha: 1).cgColor)
            let rect = CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r)
            if s.kind == .catchBasin { ctx.fill(rect); ctx.stroke(rect) } else { ctx.fillEllipse(in: rect); ctx.strokeEllipse(in: rect) }
            if s.kind == .manhole && r > 5 { ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.35, dy: r * 0.35)) }
            if netSelected || scale > 1 {
                NSAttributedString(string: "\(s.name)\nrim \(String(format: "%.2f", s.rimElevation))", attributes: attrs).draw(at: CGPoint(x: v.x + r + 3, y: v.y + 2))
            }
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
        let w = toWorld(v)
        switch doc.viewState.tool {
        case .alignmentLayout(let id):
            if event.clickCount == 2 { cmd.finishLayout(); return }
            cmd.addPI(to: id, at: w)
        case .parcelLayout(let sid, let pid):
            if event.clickCount == 2 { cmd.finishLayout(); return }
            cmd.addParcelVertex(siteID: sid, parcelID: pid, at: w)
        case .featureLineLayout(let sid, let lid, let surf):
            if event.clickCount == 2 { cmd.finishLayout(close: event.modifierFlags.contains(.shift)); return }
            cmd.addFeatureLineVertex(siteID: sid, lineID: lid, surfaceID: surf, at: w)
        case .pipeLayout(let nid):
            if event.clickCount == 2 { cmd.finishLayout(); return }
            cmd.addStructure(networkID: nid, at: w)
        case .inquiry:
            var msg = String(format: "Inquiry: E %.3f N %.3f", w.easting, w.northing)
            if let (z, s) = doc.elevation(at: w) { msg += String(format: "  Z %.3f (%@)", z, s.name) }
            if let aid = doc.contextAlignmentID, let g = doc.geometry(for: aid), let so = g.stationOffset(of: w) {
                msg += "  " + StationFormatter(unit: doc.project.linearUnit).string(for: so.station) + String(format: " off %+.3f", so.offset)
            }
            for site in doc.project.sites { for p in site.parcels where p.contains(w) { msg += "  in \(p.name)" } }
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
        if document?.viewState.tool.isLayout == true { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        document?.viewState.cursorWorld = nil
        mouseWorld = nil
    }

    override func keyDown(with event: NSEvent) {
        guard let doc = document, let cmd = commands else { return }
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            if doc.viewState.tool.isLayout { cmd.finishLayout(close: event.modifierFlags.contains(.shift)) } else { super.keyDown(with: event) }
        case 53:  // Escape
            if doc.viewState.tool.isLayout { cmd.cancelLayout() } else { doc.viewState.tool = .select; doc.viewState.selection = nil }
        case 51, 117:  // Delete
            if doc.viewState.tool.isLayout { cmd.undoLastLayoutStep() } else if let sel = doc.viewState.selection { cmd.delete(sel) }
        default:
            super.keyDown(with: event)
        }
    }

    private func select(at v: CGPoint) {
        guard let doc = document else { return }
        let w = toWorld(v)
        let tol = 8 / Double(scale)
        let vs = doc.viewState
        var best: (Double, Selection)? = nil
        func consider(_ d: Double, _ s: Selection) { if d < tol, best == nil || d < best!.0 { best = (d, s) } }
        // Points and structures first.
        for p in doc.project.points { consider(p.location.plan.distance(to: w), .point(p.id)) }
        if vs.showPipeNetworks {
            for n in doc.project.pipeNetworks {
                for s in n.structures { consider(max(0, s.location.distance(to: w) - s.diameter / 2), .structure(network: n.id, structure: s.id)) }
            }
        }
        if best == nil {
            for a in doc.project.alignments {
                let g = doc.cache.geometry(for: a)
                if let so = g.stationOffset(of: w), abs(so.offset) < tol, so.station >= g.startingStation - tol, so.station <= g.endStation + tol {
                    consider(abs(so.offset), .alignment(a.id))
                }
                for pi in a.pis where pi.location.distance(to: w) < tol { best = (0, .alignment(a.id)) }
            }
            if vs.showPipeNetworks {
                for n in doc.project.pipeNetworks {
                    for p in n.pipes {
                        guard let a = n.structure(id: p.startStructureID), let b = n.structure(id: p.endStructureID) else { continue }
                        consider(max(0, PolygonGeometry.distance(from: w, toSegment: a.location, b.location) - p.outerDiameter / 2), .pipe(network: n.id, pipe: p.id))
                    }
                }
            }
            if vs.showFeatureLines {
                for site in doc.project.sites {
                    for fl in site.featureLines { consider(PolygonGeometry.distance(from: w, toPolyline: fl.points.map(\.plan), closed: fl.closed), .featureLine(site: site.id, line: fl.id)) }
                    for g in site.gradingGroups {
                        let m = doc.cache.gradingModel(for: g, site: site, project: doc.project)
                        for gm in m.gradings { consider(PolygonGeometry.distance(from: w, toPolyline: gm.daylight.map(\.plan), closed: gm.closed), .gradingGroup(site: site.id, group: g.id)) }
                    }
                }
            }
            if vs.showCorridors {
                for c in doc.project.corridors {
                    let m = doc.cache.corridorModel(for: c, project: doc.project)
                    for fl in m.featureLines where fl.code != "Crown" { consider(PolygonGeometry.distance(from: w, toPolyline: fl.points.map(\.plan), closed: false), .corridor(c.id)) }
                }
            }
        }
        if best == nil, vs.showParcels {
            // Smallest parcel containing the point.
            var smallest: (Double, Selection)? = nil
            for site in doc.project.sites {
                for p in site.parcels where p.contains(w) {
                    if smallest == nil || p.area < smallest!.0 { smallest = (p.area, .parcel(site: site.id, parcel: p.id)) }
                }
            }
            best = smallest.map { (0, $0.1) }
        }
        if best == nil {
            for s in doc.project.surfaces where doc.cache.query(for: s).triangleIndex(containing: w) != nil {
                best = (0, .surface(s.id)); break
            }
        }
        vs.selection = best?.1
        if let b = best { vs.log(describe(b.1, in: doc)) }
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
        case .parcel(let sid, let pid):
            guard let p = doc.site(sid)?.parcels.first(where: { $0.id == pid }) else { return "" }
            return String(format: "Parcel %@  area %.2f  perimeter %.2f", p.name, p.area, p.perimeter)
        case .featureLine(let sid, let lid):
            guard let f = doc.site(sid)?.featureLine(id: lid) else { return "" }
            return String(format: "Feature line %@  %d points  length %.2f", f.name, f.points.count, f.length)
        case .corridor(let id): return "Corridor \(doc.corridor(id)?.name ?? "")"
        case .structure(let nid, let sid):
            guard let s = doc.pipeNetwork(nid)?.structure(id: sid) else { return "" }
            return String(format: "Structure %@  rim %.3f  sump %.3f", s.name, s.rimElevation, s.sumpElevation)
        case .pipe(let nid, let pid):
            guard let n = doc.pipeNetwork(nid), let p = n.pipe(id: pid) else { return "" }
            return String(format: "Pipe %@  Ø%.3f  L %.2f  slope %.2f%%", p.name, p.innerDiameter, PipeGeometry.length(p, in: n) ?? 0, PipeGeometry.slopePercent(p, in: n) ?? 0)
        case .gradingGroup(let sid, let gid):
            return "Grading group \(doc.site(sid)?.gradingGroups.first { $0.id == gid }?.name ?? "")"
        default: return ""
        }
    }
}
