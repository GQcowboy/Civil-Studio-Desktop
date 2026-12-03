import SwiftUI
import AppKit
import Combine
import CoreText
import CivilCore

/// Model-space plan view. An AppKit view so we get scroll-wheel zoom, precise
/// mouse tracking for the coordinate tracker, and CoreGraphics drawing for
/// thousands of points, TIN edges and contours. It is also the pointing
/// device of the CAD command engine: clicks become snapped points, object
/// picks or window/crossing selections depending on the running prompt, and
/// idle clicks build the selection set with grips.
struct PlanCanvas: NSViewRepresentable {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @ObservedObject var engine: CommandEngine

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
        if nsView.lastZoomSerial != viewState.zoomRequestSerial, let r = viewState.zoomRequest {
            nsView.lastZoomSerial = viewState.zoomRequestSerial
            nsView.handle(r)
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

    static func aci(_ index: Int) -> NSColor {
        let (r, g, b) = ACIPalette.rgb(index)
        return NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }
}

/// A grip on a selected object.
struct Grip: Equatable {
    /// `vertex`, `move`, `radius`, `arcEnd`, `arcMid` and `segmentMid` are the
    /// grips drawn; the others are the multifunctional modes a grip can be in
    /// (AutoCAD's hover menu: Stretch, Lengthen, Add Vertex, Remove Vertex,
    /// Convert to Arc/Line).
    enum Kind: Equatable { case vertex(Int), move, radius, arcEnd(Int), arcMid, segmentMid(Int), lengthen(Int), addVertex(Int), removeVertex(Int), toArc(Int), toLine(Int) }
    var ref: EntityRef
    var kind: Kind
    var point: Point2D

    /// Whether the mode completes without a drag.
    var isImmediate: Bool { if case .removeVertex = kind { return true }; if case .toLine = kind { return true }; return false }

    static func label(_ k: Kind) -> String {
        switch k {
        case .vertex: return "Stretch Vertex"
        case .move: return "Move"
        case .radius: return "Radius"
        case .arcEnd: return "Stretch"
        case .arcMid: return "Stretch"
        case .segmentMid: return "Stretch Segment"
        case .lengthen: return "Lengthen"
        case .addVertex: return "Add Vertex"
        case .removeVertex: return "Remove Vertex"
        case .toArc: return "Convert to Arc"
        case .toLine: return "Convert to Line"
        }
    }
}

final class PlanNSView: NSView {
    weak var document: ProjectDocument? { didSet { subscribe() } }
    private var theme: CanvasTheme { ThemeStore.shared.canvas }
    weak var commands: AppCommands?

    /// Set while the view draws a plan sheet viewport for PDF: no background
    /// fill, grid, selection, grips or screen furniture, and rasters (point
    /// clouds, PDF underlays, map tiles) at `rasterScale` pixels per point.
    struct PlotSettings {
        var rasterScale: CGFloat = 4
        var showMap = true
    }
    private(set) var plot: PlotSettings?

    /// Places the view for a sheet viewport: `size` in points, `pointsPerUnit`
    /// of the plan scale, centred on a model point.
    func configureForPlot(center c: Point2D, pointsPerUnit: CGFloat, size: NSSize, settings: PlotSettings) {
        setFrameSize(size)
        center = c
        scale = pointsPerUnit
        didInitialZoom = true
        plot = settings
    }
    var lastZoomRequest = 0
    var lastZoomSerial = 0

    private var cancellables: Set<AnyCancellable> = []
    private(set) var scale: CGFloat = 1   // view pixels per drawing unit
    private var center = Point2D.zero     // drawing point at the view centre
    private var didInitialZoom = false
    private var previousViews: [(CGFloat, Point2D)] = []
    private var panStart: NSPoint?
    private var panStartCenter = Point2D.zero
    private var selectionDragStart: NSPoint?
    private var selectionDragCurrent: NSPoint?
    /// A point cloud region being drawn for a region prompt: the window drag, or the polygon's corners so far.
    private var regionDrag = false
    private var regionPoints: [Point2D] = []
    private var hotGrip: Grip?
    /// Grips gathered with shift-clicks, to be stretched together by dragging one of them (AutoCAD's hot grips).
    private var gatheredGrips: [Grip] = []
    /// The drag under way moves every gathered grip, not only the one under the pointer.
    private var stretchingGathered = false
    /// The grip of the crop box being dragged.
    private var cropGrip: CropBox.Handle?
    /// The multifunctional mode of the hot grip (defaults to the grip's own kind).
    private var hotKind: Grip.Kind = .move
    /// A grip armed from the right-click menu: it follows the cursor until a click.
    private var gripSticky = false
    private var hoverGrip: Grip?
    private var gripCurrent: Point2D?
    private var trackingArea: NSTrackingArea?
    private var mouseWorld: Point2D?
    private var currentSnap: SnapResult?
    private var engine: CommandEngine? { document?.engine }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    /// Times the passes of a redraw while a benchmark runs (`benchmark(frames:)`); nil otherwise.
    final class PassClock {
        private(set) var totals: [(String, Double)] = []
        private var last = CFAbsoluteTimeGetCurrent()
        var counts: [String: Int] = [:]
        func start() { last = CFAbsoluteTimeGetCurrent() }
        func lap(_ name: String) {
            let now = CFAbsoluteTimeGetCurrent()
            if let i = totals.firstIndex(where: { $0.0 == name }) { totals[i].1 += now - last } else { totals.append((name, now - last)) }
            last = now
        }
    }
    private var passClock: PassClock?

    /// Redraws the whole view `frames` times into a bitmap at the screen's resolution and says how long a
    /// redraw takes and where the time goes. For `@bench` in headless scripts.
    func benchmark(frames: Int) -> String {
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return "no bitmap" }
        let n = max(1, frames)
        contentDirty = true
        cacheDisplay(in: bounds, to: rep)                       // warm the caches
        let clock = PassClock(); passClock = clock
        let t0 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { contentDirty = true; cacheDisplay(in: bounds, to: rep) }
        let full = (CFAbsoluteTimeGetCurrent() - t0) / Double(n) * 1000
        passClock = nil
        // With the drawing unchanged: what a mouse move costs.
        let t1 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { cacheDisplay(in: bounds, to: rep) }
        let over = (CFAbsoluteTimeGetCurrent() - t1) / Double(n) * 1000
        // A pan and a zoom, a step at a time as a gesture gives them: what each frame of it costs.
        movedFrames = 0; freshFrames = 0
        let home = (center, scale)
        let t2 = CFAbsoluteTimeGetCurrent()
        for i in 0..<(n * 2) {
            if i < n { center = Point2D(x: center.x + 6 / Double(scale), y: center.y + 3 / Double(scale)) } else { zoom(by: 1.04, at: CGPoint(x: bounds.midX * 0.8, y: bounds.midY)) }
            viewMoved()
            cacheDisplay(in: bounds, to: rep)
        }
        let gesture = (CFAbsoluteTimeGetCurrent() - t2) / Double(n * 2) * 1000
        let how = "\(movedFrames) from the kept picture, \(freshFrames) drawn afresh"
        (center, scale) = home
        contentDirty = true
        let parts = clock.totals.map { String(format: "%@ %.2f", $0.0, $0.1 / Double(n) * 1000) }.joined(separator: ", ") + String(format: "; a pan or zoom step %.2f ms (%@)", gesture, how)
        let counts = clock.counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
        return String(format: "%.2f ms a full redraw, %.2f ms with the drawing unchanged, at %d x %d pixels (%@)%@", full, over, rep.pixelsWide, rep.pixelsHigh, parts, counts.isEmpty ? "" : "; " + counts)
    }

    private func subscribe() {
        cancellables.removeAll()
        guard let doc = document else { return }
        // Any change to the drawing, to what is shown, to a command or to the theme may change the drawing as
        // drawn. The crosshair's position is not one of these (`ViewState.cursor` is its own object).
        doc.objectWillChange.sink { [weak self] _ in self?.contentChanged() }.store(in: &cancellables)
        doc.viewState.objectWillChange.sink { [weak self] _ in self?.contentChanged() }.store(in: &cancellables)
        doc.engine.objectWillChange.sink { [weak self] _ in self?.contentChanged() }.store(in: &cancellables)
        doc.pointClouds.objectWillChange.sink { [weak self] _ in self?.contentChanged() }.store(in: &cancellables)
        ThemeStore.shared.objectWillChange.sink { [weak self] _ in self?.contentChanged() }.store(in: &cancellables)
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

    private var visibleWorld: Bounds2D {
        let a = toWorld(CGPoint(x: 0, y: 0)), b = toWorld(CGPoint(x: bounds.maxX, y: bounds.maxY))
        return Bounds2D(points: [a, b])!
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
        case .hardscape(let id): return doc.commands.hardscapeModel(id)?.bounds?.expanded(by: 5)
        case .pipeNetwork(let id): return doc.pipeNetwork(id)?.bounds?.expanded(by: 10)
        case .structure(let nid, let sid):
            return doc.pipeNetwork(nid)?.structure(id: sid).flatMap { Bounds2D(points: [$0.location])?.expanded(by: 15) }
        case .pipe(let nid, let pid): return doc.pipeNetwork(nid)?.run(id: pid)?.bounds?.expanded(by: 10)
        case .entity(let id): return doc.entity(id).flatMap { doc.cache.bounds(of: $0, project: doc.project) }?.expanded(by: 5)
        case .block(let id): return doc.project.block(id: id)?.bounds?.expanded(by: 5)
        case .xref(let id): return doc.project.xref(id: id).flatMap { doc.xrefs.resolved($0).bounds }?.expanded(by: 5)
        case .pdfUnderlay(let id): return doc.project.pdfUnderlay(id: id)?.bounds?.expanded(by: 5)
        case .pointCloud(let id): return doc.project.pointCloud(id: id)?.bounds(drawingUnit: doc.project.linearUnit)?.expanded(by: 5)
        }
    }

    private func pushPrevious() {
        previousViews.append((scale, center))
        if previousViews.count > 20 { previousViews.removeFirst() }
    }

    func zoomExtents() {
        guard let doc = document else { return }
        var b: Bounds2D? = doc.viewState.selection.flatMap { selectionBounds($0, in: doc) }
        // Several selected: round all of them.
        if b == nil, doc.viewState.selectedRefs.count > 1 {
            for r in doc.viewState.selectedRefs { b = Bounds2D.union(b, selectionBounds(r.selection, in: doc)) }
        }
        if b == nil || (b!.width < 1e-6 && b!.height < 1e-6) { b = doc.xrefs.bounds }
        guard let bb = b else { return }
        pushPrevious()
        zoom(to: bb)
    }

    private func zoom(to b: Bounds2D) {
        guard bounds.width > 0 else { return }
        var bb = b
        if bb.width < 1e-9 && bb.height < 1e-9 { bb = bb.expanded(by: 50) }
        bb = bb.expanded(by: max(bb.width, bb.height) * 0.05 + 1)
        scale = min(bounds.width / CGFloat(max(bb.width, 1e-9)), bounds.height / CGFloat(max(bb.height, 1e-9)))
        center = bb.center
        didInitialZoom = true
        needsDisplay = true
    }

    /// ZOOM / PAN command requests.
    func handle(_ r: ZoomRequest) {
        guard let doc = document else { return }
        switch r {
        case .extents, .all:
            if let b = doc.xrefs.bounds { pushPrevious(); zoom(to: b) }
        case .window(let b): pushPrevious(); zoom(to: b)
        case .previous:
            if let (s, c) = previousViews.popLast() { scale = s; center = c; needsDisplay = true }
        case .scale(let k):
            pushPrevious(); scale = min(max(scale * CGFloat(k), 1e-4), 1e5); needsDisplay = true
        case .center(let c, let height):
            pushPrevious(); center = c
            if let h = height, h > 0 { scale = bounds.height / CGFloat(h) }
            needsDisplay = true
        case .pan(let v):
            pushPrevious(); center = Point2D(x: center.x - v.dx, y: center.y - v.dy); needsDisplay = true
        }
    }

    override func layout() {
        super.layout()
        if !didInitialZoom, document?.xrefs.bounds != nil { zoomExtents() }
    }

    // MARK: Drawing

    /// The drawing as it was last drawn, kept as a bitmap. Moving the mouse (the crosshair, snaps, a rubber
    /// band, a selection window) repaints only what lies over the drawing; the drawing itself is drawn again
    /// when it, the view or what is shown changes.
    private struct ContentKey: Equatable { var scale: CGFloat; var center: Point2D; var width: Int; var height: Int; var raster: CGFloat }
    private var contentBitmap: CGContext?
    private var contentImage: CGImage?
    private var contentKey: ContentKey?
    private var contentDirty = true
    /// How long the last full drawing of the bitmap took, and when it ended.
    private var renderCost: CFTimeInterval = 0
    private var renderedAt: CFTimeInterval = 0
    /// Set when a pan or zoom has stopped for a moment: the next frame draws the drawing afresh.
    private var settleNow = false
    private var settleItem: DispatchWorkItem?
    /// Frames drawn from the kept bitmap moved or scaled, and frames drawn afresh, since the last benchmark began.
    private(set) var movedFrames = 0, freshFrames = 0
    /// Above zero while the mouse is only moving over the drawing: redraws asked for then keep the drawing's bitmap.
    private var cursorOnlyDepth = 0

    /// Every other request to redraw means the drawing may have changed.
    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set { if newValue, cursorOnlyDepth == 0 { contentDirty = true }; super.needsDisplay = newValue }
    }

    /// Another screen (its resolution or its colours): the bitmap is made again to match.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        contentBitmap = nil; contentImage = nil
        needsDisplay = true
    }

    /// Runs changes that only move what is drawn over the drawing (the cursor, a snap marker, a drag).
    private func cursorOnly(_ body: () -> Void) { cursorOnlyDepth += 1; body(); cursorOnlyDepth -= 1 }

    /// The drawing, what is shown or the theme changed: the drawing is drawn again, whatever the mouse is doing.
    /// The view was panned or zoomed: what is drawn has not changed, only where it shows.
    private func viewMoved() { pickChoices = nil; super.needsDisplay = true }

    private func contentChanged() {
        if Thread.isMainThread { contentDirty = true; super.needsDisplay = true }
        else { DispatchQueue.main.async { [weak self] in self?.contentDirty = true; self?.needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let doc = document else { return }
        if !didInitialZoom, doc.xrefs.bounds != nil { zoomExtents() }
        // A sheet viewport draws straight onto the page, as vectors.
        guard plot == nil else { drawContent(ctx, doc, target: nil); return }
        let raster = window?.backingScaleFactor ?? 2
        let key = ContentKey(scale: scale, center: center, width: Int((bounds.width * raster).rounded()), height: Int((bounds.height * raster).rounded()), raster: raster)
        var moved: CGRect?
        if contentDirty || contentImage == nil { renderContent(doc, key) }
        else if let kept = contentKey, kept != key {
            // The view was panned or zoomed and the drawing is as it was. A drawing that takes a while to draw
            // is not drawn again for every step of the gesture: the picture there is is moved and scaled to
            // where it now belongs, at once, and the drawing is drawn afresh when the gesture pauses (or, when
            // that takes only a few frames, every so often on the way). A light drawing is drawn afresh every time.
            let now = CACurrentMediaTime()
            let sameFrame = kept.width == key.width && kept.height == key.height && kept.raster == key.raster
            let onTheWay = renderCost < 0.06 && now - renderedAt > max(0.2, renderCost * 6)
            if sameFrame, renderCost > 0.012, !settleNow, !onTheWay {
                let ratio = key.scale / kept.scale
                let corner = toView(Point2D(x: kept.center.x - Double(bounds.midX / kept.scale), y: kept.center.y - Double(bounds.midY / kept.scale)))
                moved = CGRect(x: corner.x, y: corner.y, width: bounds.width * ratio, height: bounds.height * ratio)
                settleItem?.cancel()
                let item = DispatchWorkItem { [weak self] in self?.settleNow = true; self?.viewMoved() }
                settleItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: item)
            } else { renderContent(doc, key) }
        }
        if let image = contentImage {
            ctx.saveGState()
            if let rect = moved {
                movedFrames += 1
                // Copied, not blended or smoothed: this frame is on screen for a sixtieth of a second, and the
                // sharp one follows when the gesture pauses.
                if !rect.contains(bounds) { ctx.setFillColor(theme.background.cgColor); ctx.fill(bounds) }
                ctx.setBlendMode(.copy); ctx.interpolationQuality = .none
                ctx.draw(image, in: rect)
            } else {
                ctx.setBlendMode(.copy); ctx.interpolationQuality = .none
                ctx.draw(image, in: bounds)
            }
            ctx.restoreGState()
            passClock?.start()
        } else {
            drawContent(ctx, doc, target: nil)
        }
        drawOverlay(ctx, doc)
    }

    /// Draws the drawing into the kept bitmap, at the screen's resolution and in its colour space.
    private func renderContent(_ doc: ProjectDocument, _ key: ContentKey) {
        let began = CACurrentMediaTime()
        defer { renderedAt = CACurrentMediaTime(); renderCost = renderedAt - began; settleNow = false; settleItem?.cancel(); settleItem = nil; freshFrames += 1 }
        contentImage = nil                       // nothing else holds the pixels while they are redrawn
        contentKey = nil
        guard key.width > 0, key.height > 0, key.width * key.height <= 80_000_000 else { contentBitmap = nil; return }
        if contentBitmap == nil || contentBitmap?.width != key.width || contentBitmap?.height != key.height {
            let space = window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            contentBitmap = CGContext(data: nil, width: key.width, height: key.height, bitsPerComponent: 8, bytesPerRow: key.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                ?? CGContext(data: nil, width: key.width, height: key.height, bitsPerComponent: 8, bytesPerRow: key.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        guard let c = contentBitmap, let data = c.data else { return }
        let target = PixelTarget(pixels: data.assumingMemoryBound(to: UInt32.self), width: key.width, height: key.height, scale: key.raster, space: c.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        c.saveGState()
        c.scaleBy(x: key.raster, y: key.raster)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        drawContent(c, doc, target: target)
        NSGraphicsContext.restoreGraphicsState()
        c.restoreGState()
        contentImage = c.makeImage()
        contentKey = key
        contentDirty = false
    }

    /// The drawing itself: map, underlays, surfaces, linework, points and the civil objects.
    private func drawContent(_ ctx: CGContext, _ doc: ProjectDocument, target: PixelTarget?) {
        let vs = doc.viewState
        let project = doc.project
        // On paper nothing is selected and the page shows through.
        let selection: Selection? = plot == nil ? vs.selection : nil
        if plot == nil {
            ctx.setFillColor(theme.background.cgColor)
            ctx.fill(bounds)
        }
        let clock = passClock; clock?.start()

        if plot?.showMap ?? true { drawBackgroundMap(ctx, project) }
        clock?.lap("map")
        if plot == nil { drawGrid(ctx) }
        clock?.lap("grid")
        // Underlays (PDF sheets, point clouds, references) in draw order: lower
        // values first, so DRAWORDER Front/Back works across the three kinds.
        let hidden = doc.hiddenRefs       // hidden for now (Hide, Isolate) and switched off in the Prospector
        let orders = Set(project.pdfUnderlays.map(\.drawOrder) + project.pointClouds.map(\.drawOrder) + project.xrefs.map(\.drawOrder)).sorted()
        for o in orders {
            drawPdfUnderlays(ctx, doc, order: o, hidden: hidden)
            drawPointClouds(ctx, doc, order: o, hidden: hidden)
            drawXrefs(ctx, doc, order: o, hidden: hidden, target: target)
        }
        clock?.lap("underlays")

        for s in project.surfaces where !project.isHidden(s.id) {
            let selected = selection?.surfaceID == s.id
            if vs.showTinEdges { drawTin(ctx, s, selected: selected) }
            if vs.showContours { drawContours(ctx, doc.cache.contours(for: s), selected: selected) }
            if selected { drawSurfaceBoundary(ctx, s) }
        }
        // The surfaces hardscapes list (finish surface, finish grade, subgrade) draw as surfaces do, and are
        // switched off by their eye in the Prospector.
        let paving = Set(project.hardscapes.flatMap { h in h.listedLevels.map { h.surfaceID($0) } })
        if !paving.isEmpty {
            for s in doc.derivedSurfaces where paving.contains(s.id) && !project.isHidden(s.id) {
                let selected = selection?.surfaceID == s.id
                if vs.showTinEdges { drawTin(ctx, s, selected: selected) }
                if vs.showContours { drawContours(ctx, doc.cache.contours(for: s), selected: selected) }
                if selected { drawSurfaceBoundary(ctx, s) }
            }
        }
        // Derived (corridor / grading) surfaces draw only when selected.
        if let sid = selection?.surfaceID, !paving.contains(sid), let s = doc.derivedSurfaces.first(where: { $0.id == sid }) {
            drawTin(ctx, s, selected: true)
            drawContours(ctx, doc.cache.contours(for: s), selected: true)
            drawSurfaceBoundary(ctx, s)
        }
        clock?.lap("surfaces")
        drawEntities(ctx, project, hidden: Set(hidden.compactMap(\.drawingID)), target: target)
        clock?.lap("text and marks")
        // Hidden civil objects (HIDEOBJECTS) are dropped from what the passes see.
        let sites: [Site] = project.sites.map { site in
            guard !hidden.isEmpty else { return site }
            var s = site
            s.parcels.removeAll { hidden.contains(.parcel(site: site.id, parcel: $0.id)) }
            s.featureLines.removeAll { hidden.contains(.featureLine(site: site.id, line: $0.id)) }
            return s
        }
        drawHardscapes(ctx, doc, selection: selection)
        if vs.showParcels { for site in sites { drawParcels(ctx, site, selection: selection) } }
        if vs.showFeatureLines { for site in sites { drawFeatureLinesAndGrading(ctx, site, doc: doc, selection: selection) } }
        clock?.lap("sites")
        if vs.showPoints, !project.points.isEmpty {
            // The eye on a point group is worked into the list; what is hidden for now (Hide, Isolate) is asked point by point.
            drawPoints(ctx, pointList(for: project, key: "drawing", stamp: doc.projectGeneration), project: project, hidden: vs.hiddenRefs, selection: selection, labels: vs.showPointLabels, target: target)
        }
        clock?.lap("points")
        if plot == nil, let r = project.floorReports.first(where: { $0.id == vs.shownFloorReportID }) { drawFloorReport(ctx, r) }
        if vs.showCorridors {
            for c in project.corridors where !project.isHidden(c.id) { drawCorridor(ctx, c, model: doc.cache.corridorModel(for: c, project: project), selected: selection?.corridorID == c.id, sections: vs.showCorridorSections) }
        }
        for a in project.alignments where !hidden.contains(.alignment(a.id)) {
            drawAlignment(ctx, a, geometry: doc.cache.geometry(for: a), selected: selection?.alignmentID == a.id, unit: project.linearUnit, showStations: vs.showAlignmentStations)
            if case .sampleLineGroup(let aid, let gid) = selection, aid == a.id, let g = a.sampleLineGroups.first(where: { $0.id == gid }) {
                drawSampleLines(ctx, group: g, geometry: doc.cache.geometry(for: a), highlight: vs.sectionStation)
            }
        }
        if vs.showPipeNetworks {
            for n in project.pipeNetworks where !project.isHidden(n.id) {
                guard !hidden.isEmpty else { drawPipeNetwork(ctx, n, selection: selection); continue }
                var m = n
                m.runs.removeAll { hidden.contains(.pipeRun(network: n.id, run: $0.id)) }
                m.structures.removeAll { hidden.contains(.structure(network: n.id, structure: $0.id)) }
                drawPipeNetwork(ctx, m, selection: selection)
            }
        }
        clock?.lap("civil objects")
        // A plan sheet stops here: no selection, grips, previews or screen furniture on paper.
    }

    /// What lies over the drawing on screen: sheet frames, highlights, grips, previews, the snap marker and
    /// the scale bar. Drawn on every redraw.
    private func drawOverlay(_ ctx: CGContext, _ doc: ProjectDocument) {
        let vs = doc.viewState
        let project = doc.project
        let clock = passClock
        vs.planVisibleBounds = visibleWorld
        if vs.showSheetFrames { drawSheetFrames(ctx, doc) }
        drawQuickProfile(ctx, doc)
        drawSelectionHighlights(ctx, doc)
        drawRubberBand(ctx, doc)
        drawCommandPreview(ctx, doc)
        drawGrips(ctx, doc)
        drawCropBox(ctx, doc)
        drawSelectionWindow(ctx)
        drawRegionPolygon(ctx)
        drawSnapMarker(ctx)
        drawPickChoices(ctx, doc)
        drawBlockEditorBanner(ctx, doc)
        drawDynamicInput(ctx, doc)
        if let sta = vs.hoveredStation, let qp = vs.quickProfile, let (p, d) = qp.path.point(at: sta) {
            // Station marker driven by the quick profile hover.
            let n = Vector2D(dx: d.dy, dy: -d.dx)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor); ctx.setLineWidth(1.5)
            ctx.move(to: toView(p + n * (-10 / Double(scale))))
            ctx.addLine(to: toView(p + n * (10 / Double(scale))))
            ctx.strokePath()
        } else if let sta = vs.hoveredStation, let aid = doc.contextAlignmentID, let g = doc.geometry(for: aid), let (p, d) = g.point(at: sta) {
            // Station marker driven by the profile view hover.
            let n = Vector2D(dx: d.dy, dy: -d.dx)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor); ctx.setLineWidth(1.5)
            ctx.move(to: toView(p + n * (-8 / Double(scale) * 1)))
            ctx.addLine(to: toView(p + n * (8 / Double(scale))))
            ctx.strokePath()
        }
        drawScaleBar(ctx, unit: project.linearUnit)
        if doc.xrefs.bounds == nil { drawEmptyHint(ctx) }
        clock?.lap("overlay")
    }

    private func drawEmptyHint(_ ctx: CGContext) {
        let text = "Import points (PENZD/PNEZD), LandXML or DXF from the Insert tab, or type a command (LINE, PLINE, CIRCLE…) to start drawing."
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        s.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    /// Streams Web Mercator tiles under the drawing: the visible area is
    /// taken to latitude/longitude through the drawing's location, the zoom
    /// matching the view scale is chosen, and each tile is drawn through an
    /// affine fit of its corners (exact for a local/rotated system, within a
    /// pixel for projected ones at site scale).
    private func drawBackgroundMap(_ ctx: CGContext, _ project: Project) {
        guard let geo = project.geoLocation, let source = MapSource(rawValue: project.backgroundMap), source != .none, bounds.width > 0 else { return }
        let unit = project.linearUnit
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0), CGPoint(x: bounds.width, y: bounds.height), CGPoint(x: 0, y: bounds.height)].map { geo.toLatLon(toWorld($0), unit: unit) }
        let midLat = corners.map(\.lat).reduce(0, +) / 4
        let metersPerPixel = unit.metersPerUnit / Double(scale) * Double(window?.backingScaleFactor ?? 1) / Double(plot?.rasterScale ?? 1)
        var zoom = WebMercator.zoom(forMetersPerPixel: metersPerPixel, lat: midLat, maxZoom: source.maxZoom)
        var tiles = corners.map { WebMercator.tile(lat: $0.lat, lon: $0.lon, zoom: zoom) }
        var x0 = Int(floor(tiles.map(\.x).min()!)), x1 = Int(floor(tiles.map(\.x).max()!))
        var y0 = Int(floor(tiles.map(\.y).min()!)), y1 = Int(floor(tiles.map(\.y).max()!))
        while (x1 - x0 + 1) * (y1 - y0 + 1) > 300, zoom > 1 {
            zoom -= 1
            tiles = corners.map { WebMercator.tile(lat: $0.lat, lon: $0.lon, zoom: zoom) }
            x0 = Int(floor(tiles.map(\.x).min()!)); x1 = Int(floor(tiles.map(\.x).max()!))
            y0 = Int(floor(tiles.map(\.y).min()!)); y1 = Int(floor(tiles.map(\.y).max()!))
        }
        let n = Int(pow(2.0, Double(zoom)))
        if plot == nil { TileCache.shared.onTileLoaded = { [weak self] in self?.needsDisplay = true } }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(project.mapOpacity))
        ctx.interpolationQuality = .high
        for ty in max(0, y0)...min(n - 1, y1) {
            for tx in x0...x1 {
                let wrapped = ((tx % n) + n) % n
                guard let img = TileCache.shared.image(for: TileCache.Key(source: source, z: zoom, x: wrapped, y: ty)) else { continue }
                // Tile corners NW, NE, SW in view space.
                let nw = WebMercator.latLon(x: Double(tx), y: Double(ty), zoom: zoom)
                let ne = WebMercator.latLon(x: Double(tx + 1), y: Double(ty), zoom: zoom)
                let sw = WebMercator.latLon(x: Double(tx), y: Double(ty + 1), zoom: zoom)
                let vNW = toView(geo.fromLatLon(lat: nw.lat, lon: nw.lon, unit: unit))
                let vNE = toView(geo.fromLatLon(lat: ne.lat, lon: ne.lon, unit: unit))
                let vSW = toView(geo.fromLatLon(lat: sw.lat, lon: sw.lon, unit: unit))
                // Image space: (0,0) bottom-left = SW, (256,0) = SE, (0,256) = NW.
                let ex = CGPoint(x: (vNE.x - vNW.x) / 256, y: (vNE.y - vNW.y) / 256)      // image +x
                let ey = CGPoint(x: (vNW.x - vSW.x) / 256, y: (vNW.y - vSW.y) / 256)      // image +y (south→north)
                let t = CGAffineTransform(a: ex.x, b: ex.y, c: ey.x, d: ey.y, tx: vSW.x, ty: vSW.y)
                ctx.saveGState()
                ctx.concatenate(t)
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: 256, height: 256))
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: theme.foreground.withAlphaComponent(0.8), .backgroundColor: theme.background.withAlphaComponent(0.6)]
        NSAttributedString(string: " \(source.attribution)  z\(zoom) ", attributes: attrs).draw(at: CGPoint(x: 6, y: 4))
    }

    private func drawGrid(_ ctx: CGContext) {
        // Faint drawing grid at a "nice" interval.
        let target = 120.0 / Double(scale)
        let step = niceStep(target)
        let minW = toWorld(CGPoint(x: 0, y: 0)), maxW = toWorld(CGPoint(x: bounds.maxX, y: bounds.maxY))
        ctx.setStrokeColor(theme.grid.cgColor)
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

    // MARK: AutoCAD entities

    /// Path of an entity in view coordinates (text and points are drawn separately).
    private func addEntityPath(_ ctx: CGContext, _ e: DrawingEntity) {
        switch e.geometry {
        case .xline(let p, let d), .ray(let p, let d):
            let diag = Double(hypot(bounds.width, bounds.height)) / Double(scale)
            let dir = d.normalized
            // Start from the projection of the view centre so the line spans the viewport.
            let t = (center - p).dot(dir)
            let base = p + dir * t
            var a = base + dir * -diag, b = base + dir * diag
            if case .ray = e.geometry {
                a = p
                if t < 0 { b = p + dir * diag }
            }
            ctx.move(to: toView(a)); ctx.addLine(to: toView(b))
        default:
            let tol = 0.5 / Double(scale)
            for s in e.segments {
                let pts = s.polyline(chordTolerance: tol)
                guard let f = pts.first else { continue }
                ctx.move(to: toView(f))
                for p in pts.dropFirst() { ctx.addLine(to: toView(p)) }
            }
        }
    }

    private func applyLinetype(_ ctx: CGContext, _ name: String) {
        if let pat = Layer.dashPattern(name) {
            let px = pat.map { CGFloat($0) * scale }
            if px.reduce(0, +) >= 4 { ctx.setLineDash(phase: 0, lengths: px.map { max($0, 0.5) }); return }
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// PDF plan sheets under everything (above the map): each page is drawn
    /// through the affine that maps its points onto the drawing.
    private func drawPdfUnderlays(_ ctx: CGContext, _ doc: ProjectDocument, order: Int, hidden: Set<EntityRef>) {
        let project = doc.project
        guard project.pdfUnderlays.contains(where: { $0.drawOrder == order }) else { return }
        let visible = project.visibleLayerNames, vis = visibleWorld
        let selected = plot != nil ? Set<UUID>() : Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .pdf(let id) = r { return id } else { return nil } })
        let backing = plot?.rasterScale ?? window?.backingScaleFactor ?? 2
        for u in project.pdfUnderlays where u.drawOrder == order && u.isOn && visible.contains(u.layer.lowercased()) && !hidden.contains(.pdf(u.id)) {
            guard let b = u.bounds, b.maxX >= vis.minX, b.minX <= vis.maxX, b.maxY >= vis.minY, b.minY <= vis.maxY else { continue }
            let corners = u.worldCorners
            if let url = u.fileURL(hostURL: doc.fileURL), let img = PdfRenderCache.shared.image(at: url, page: u.pageIndex, pixelWidth: CGFloat(u.pageWidth * u.scale) * scale * backing, monochrome: u.isMonochrome) {
                let v0 = toView(corners[0]), v1 = toView(corners[1]), v3 = toView(corners[3])
                let w = CGFloat(img.width), h = CGFloat(img.height)
                let t = CGAffineTransform(a: (v1.x - v0.x) / w, b: (v1.y - v0.y) / w, c: (v3.x - v0.x) / h, d: (v3.y - v0.y) / h, tx: v0.x, ty: v0.y)
                ctx.saveGState()
                ctx.setAlpha(CGFloat(u.opacity))
                ctx.interpolationQuality = .high
                ctx.concatenate(t)
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                ctx.restoreGState()
            } else {
                // Missing file: hatch the frame.
                ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(1)
                ctx.move(to: toView(corners[0])); ctx.addLine(to: toView(corners[2])); ctx.move(to: toView(corners[1])); ctx.addLine(to: toView(corners[3])); ctx.strokePath()
                NSAttributedString(string: "\(u.name): PDF not found", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.systemRed]).draw(at: toView(corners[3]))
            }
            if u.showFrame || selected.contains(u.id) {
                let isSel = selected.contains(u.id)
                ctx.setStrokeColor((isSel ? NSColor.systemBlue : theme.foreground.withAlphaComponent(0.5)).cgColor)
                ctx.setLineWidth(isSel ? 1.5 : 0.8)
                if isSel { ctx.setLineDash(phase: 0, lengths: [6, 4]) }
                ctx.move(to: toView(corners[0])); for c in corners.dropFirst() { ctx.addLine(to: toView(c)) }; ctx.closePath(); ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
    }

    /// Point clouds under the host content: the Metal renderer draws the
    /// visible window top-down into an image (budgeted octree nodes, EDL).
    var lastPointCloudStats = PointCloudRenderStats()
    private func drawPointClouds(_ ctx: CGContext, _ doc: ProjectDocument, order: Int, hidden: Set<EntityRef>) {
        let project = doc.project
        guard project.pointClouds.contains(where: { $0.drawOrder == order }) else { return }
        let unit = project.linearUnit
        let vis = visibleWorld
        let selected = plot != nil ? Set<UUID>() : Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } })
        let onScreen = doc.pointClouds.visible().filter { c, _ in
            guard c.drawOrder == order, !hidden.contains(.pointCloud(c.id)), let b = c.bounds(drawingUnit: unit) else { return false }
            return b.maxX >= vis.minX && b.minX <= vis.maxX && b.maxY >= vis.minY && b.minY <= vis.maxY
        }
        if !onScreen.isEmpty, let renderer = PointCloudRenderer.default {
            let share = PointCloudSettings.budget / 2 / max(onScreen.count, 1)
            let highlight = plot != nil || doc.viewState.cloudSelection.isEmpty ? nil : doc.viewState.cloudSelection
            let specs = onScreen.map { PointCloudDrawSpec(cloud: doc.commands.shown(project.displayed($0.0)), loaded: $0.1, drawingUnit: unit, budget: Int(Double(share) * max(0.01, $0.0.style.density)), highlight: highlight) }
            var zlo = Double.infinity, zhi = -Double.infinity
            for (c, _) in onScreen { let r = c.elevationRange(drawingUnit: unit); zlo = min(zlo, r.lowerBound); zhi = max(zhi, r.upperBound) }
            let backing = plot?.rasterScale ?? window?.backingScaleFactor ?? 2
            let px = SIMD2(Int(bounds.width * backing), Int(bounds.height * backing))
            let t0 = CFAbsoluteTimeGetCurrent()
            if let (img, stats) = renderer.planImage(specs, window: vis, pixels: px, zRange: zlo...max(zhi, zlo + 1), cache: doc.pointClouds, classColor: PointCloudColors.aci) {
                if ProcessInfo.processInfo.environment["CIVILSTUDIO_PC_TIMING"] != nil { FileHandle.standardError.write(String(format: "pc plan: %.1f ms, %d nodes (%d pending), %d points, %dx%d\n", (CFAbsoluteTimeGetCurrent() - t0) * 1000, stats.nodesDrawn, stats.nodesPending, stats.pointsDrawn, px.x, px.y).data(using: .utf8)!) }
                ctx.saveGState()
                ctx.interpolationQuality = .none
                ctx.draw(img, in: bounds)
                ctx.restoreGState()
                lastPointCloudStats = stats
            }
        }
        if plot != nil { return }
        // Frames: missing/unloaded clouds in red, the selection dashed blue.
        let visible = project.visibleLayerNames
        for c in project.pointClouds where c.drawOrder == order && visible.contains(c.layer.lowercased()) && !hidden.contains(.pointCloud(c.id)) {
            guard let b = c.bounds(drawingUnit: unit) else { continue }
            let corners = [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)]
            let st = doc.pointClouds.status(of: c)
            let isSel = selected.contains(c.id)
            guard isSel || st.loaded == nil else { continue }
            ctx.setStrokeColor((isSel ? NSColor.systemBlue : NSColor.systemRed.withAlphaComponent(0.8)).cgColor)
            ctx.setLineWidth(isSel ? 1.5 : 1)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: toView(corners[0])); for q in corners.dropFirst() { ctx.addLine(to: toView(q)) }; ctx.closePath(); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            if st.loaded == nil {
                NSAttributedString(string: "\(c.name): \(st.text)", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.systemRed]).draw(at: toView(corners[3]))
            }
        }
        drawCloudSelection(ctx, doc)
    }

    /// External references under the host content: faded, clipped, read-only.
    private func drawXrefs(_ ctx: CGContext, _ doc: ProjectDocument, order: Int, hidden: Set<EntityRef>, target: PixelTarget? = nil) {
        let host = doc.project
        guard host.xrefs.contains(where: { $0.drawOrder == order }) else { return }
        let vs = doc.viewState
        let fade = CGFloat(ThemeStore.shared.xrefFade)
        let selected = plot != nil ? Set<UUID>() : Set(vs.selectedRefs.compactMap { r -> UUID? in if case .xref(let id) = r { return id } else { return nil } })
        let visible = host.visibleLayerNames
        for x in host.xrefs where x.drawOrder == order && visible.contains(x.layer.lowercased()) && !hidden.contains(.xref(x.id)) {
            let r = doc.xrefs.resolved(x)
            guard r.status.isLoaded else {
                // Unloaded or missing: a dashed marker with the status.
                let v = toView(x.placement.position)
                ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(CGRect(x: v.x - 10, y: v.y - 10, width: 20, height: 20)); ctx.setLineDash(phase: 0, lengths: [])
                NSAttributedString(string: "\(x.name): \(r.status.text)", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.systemRed]).draw(at: CGPoint(x: v.x + 13, y: v.y - 6))
                continue
            }
            ctx.saveGState()
            ctx.setAlpha(1 - fade)
            var clipped: (path: CGPath, evenOdd: Bool)?
            if let clip = r.hostClip {
                let path = CGMutablePath()
                path.addLines(between: clip.map(toView)); path.closeSubpath()
                if x.clip?.inverted == true { path.addRect(bounds.insetBy(dx: -2, dy: -2)); ctx.addPath(path); ctx.clip(using: .evenOdd) } else { ctx.addPath(path); ctx.clip() }
                clipped = (path, x.clip?.inverted == true)
            }
            for (pi, p) in r.allProjects.enumerated() {
                for s in p.surfaces where !p.isHidden(s.id) {
                    if vs.showTinEdges { drawTin(ctx, s, selected: false) }
                    if vs.showContours { drawContours(ctx, doc.cache.contours(for: s), selected: false) }
                }
                drawEntities(ctx, p, target: target, alpha: 1 - fade, clip: clipped)
                if vs.showParcels { for site in p.sites { drawParcels(ctx, site, selection: nil) } }
                if vs.showFeatureLines { for var site in p.sites { site.gradingGroups = []; drawFeatureLinesAndGrading(ctx, site, doc: doc, selection: nil) } }
                if vs.showPoints, !p.points.isEmpty {
                    // No pixel target: a reference is faded and may be clipped, which only the context knows.
                    drawPoints(ctx, pointList(for: p, key: "\(x.id.uuidString)/\(pi)", stamp: referenceStamp(p)), project: p, hidden: [], selection: nil, labels: vs.showPointLabels, target: nil)
                }
                for a in p.alignments { drawAlignment(ctx, a, geometry: doc.cache.geometry(for: a), selected: false, unit: p.linearUnit, showStations: false) }
                if vs.showPipeNetworks { for n in p.pipeNetworks { drawPipeNetwork(ctx, n, selection: nil, project: p) } }
            }
            ctx.restoreGState()
            if selected.contains(x.id) {
                // Selection frame: the clip boundary when clipped, else the extents.
                ctx.setStrokeColor(NSColor.systemBlue.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [6, 4])
                if let clip = r.hostClip {
                    ctx.move(to: toView(clip[0])); for q in clip.dropFirst() { ctx.addLine(to: toView(q)) }; ctx.closePath(); ctx.strokePath()
                } else if let b = r.bounds {
                    let a = toView(Point2D(x: b.minX, y: b.minY)), c = toView(Point2D(x: b.maxX, y: b.maxY))
                    ctx.stroke(CGRect(x: min(a.x, c.x), y: min(a.y, c.y), width: abs(c.x - a.x), height: abs(c.y - a.y)))
                }
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
    }

    /// A run of linework ready to stroke: everything a band needs, so bands can work side by side.
    private struct StrokeJob { let path: CGPath; let bounds: Bounds2D; let color: CGColor; let dash: [CGFloat] }

    /// Strokes the runs that reach into `window` (drawing coordinates) through `transform`, in order.
    private static func stroke(_ jobs: [StrokeJob], in g: CGContext, window: Bounds2D, transform: CGAffineTransform, pixel: Double) {
        g.setLineWidth(1.1)
        var dash: [CGFloat]?
        var last: CGColor?
        for j in jobs {
            let b = j.bounds
            if b.maxX < window.minX || b.minX > window.maxX || b.maxY < window.minY || b.minY > window.maxY { continue }
            if last !== j.color { g.setStrokeColor(j.color); last = j.color }
            // A whole run smaller than a pixel is a dot.
            if b.width < pixel * 0.75, b.height < pixel * 0.75 {
                if dash != [] { g.setLineDash(phase: 0, lengths: []); dash = [] }
                let v = CGPoint(x: b.center.x, y: b.center.y).applying(transform)
                g.move(to: CGPoint(x: v.x - 0.5, y: v.y)); g.addLine(to: CGPoint(x: v.x + 0.5, y: v.y)); g.strokePath()
                continue
            }
            if dash != j.dash { g.setLineDash(phase: 0, lengths: j.dash); dash = j.dash }
            g.saveGState()
            g.concatenate(transform)
            g.addPath(j.path)
            g.restoreGState()            // the path stays; the line width is the view's again
            g.strokePath()
        }
        g.setLineDash(phase: 0, lengths: [])
    }

    /// `target`: the bitmap the drawing is being drawn into, when it is (not on paper). Heavy linework is then
    /// stroked in bands, one a processor core, each band a context of its own: `alpha` and `clip` (in view
    /// coordinates) are what `ctx` has been given that the bands must be given too, as for a reference, which
    /// is faded and may be clipped.
    private func drawEntities(_ ctx: CGContext, _ project: Project, hidden: Set<UUID> = [], target: PixelTarget? = nil, alpha: CGFloat = 1, clip: (path: CGPath, evenOdd: Bool)? = nil) {
        let visible = visibleWorld.expanded(by: 10 / Double(scale))
        let selected = Set(document?.viewState.selectedRefs.compactMap(\.drawingID) ?? [])
        let cache = document?.cache
        let table = cache?.layers(of: project).table ?? project.layerTable
        func outside(_ b: Bounds2D) -> Bool { b.maxX < visible.minX || b.minX > visible.maxX || b.maxY < visible.minY || b.minY > visible.maxY }

        // Colours by index, made once a frame (a drawing has a handful; its linework has hundreds of thousands of pieces).
        var colors: [Int: (plain: CGColor, faded: CGColor)] = [:]
        func color(_ aci: Int, locked: Bool) -> CGColor {
            if let hit = colors[aci] { return locked ? hit.faded : hit.plain }
            let c = theme.aci(aci)
            let made = (c.cgColor, c.withAlphaComponent(0.5).cgColor)
            colors[aci] = made
            return locked ? made.1 : made.0
        }

        /// One entity the long way: text, points, construction lines, and whatever is selected (drawn heavier).
        func drawOne(_ e: DrawingEntity, aci: Int, linetype: String, locked: Bool, isSelected: Bool) {
            let c = color(aci, locked: locked)
            ctx.setStrokeColor(c)
            ctx.setFillColor(c)
            ctx.setLineWidth(isSelected ? 2 : 1.1)
            applyLinetype(ctx, linetype)
            switch e.geometry {
            case .point(let p):
                let v = toView(p)
                ctx.move(to: CGPoint(x: v.x - 4, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 4, y: v.y))
                ctx.move(to: CGPoint(x: v.x, y: v.y - 4)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 4))
                ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: v.x - 1.5, y: v.y - 1.5, width: 3, height: 3))
            case .text(let p, let h, let rot, let value):
                drawTextEntity(ctx, p, h, rot, value, NSColor(cgColor: c) ?? theme.foreground)
            case .attributeDefinition(let a):
                // Definitions show their tag, dimmed, until BLOCK collects them.
                drawTextEntity(ctx, a.insertion, a.height, a.rotation, a.tag, (NSColor(cgColor: c) ?? theme.foreground).withAlphaComponent(0.7))
            case .insert(_, let pl, _):
                guard let cache else { return }
                let pieces = cache.resolved(e, project: project)
                if pieces.isEmpty {
                    // Missing block: a small box at the insertion point.
                    let v = toView(pl.position)
                    ctx.stroke(CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8))
                    return
                }
                for piece in pieces {
                    guard let l = table[piece.layer.lowercased()], l.isVisible else { continue }
                    drawOne(piece, aci: project.effectiveColor(of: piece), linetype: project.effectiveLinetype(of: piece), locked: l.isLocked, isSelected: isSelected)
                }
            default:
                addEntityPath(ctx, e)
                ctx.strokePath()
            }
        }

        guard let cache else {
            // No cache (never the case on screen): every entity the long way.
            for e in project.entities {
                guard let layer = table[e.layer.lowercased()], layer.isVisible, !hidden.contains(e.id) else { continue }
                drawOne(e, aci: project.effectiveColor(of: e), linetype: project.effectiveLinetype(of: e), locked: layer.isLocked, isSelected: selected.contains(e.id))
            }
            ctx.setLineDash(phase: 0, lengths: [])
            return
        }

        // Linework is kept as paths in the drawing's own coordinates, a run of one colour and linetype each,
        // made once (`DerivedCache.display`). A frame strokes the runs that are in view through the view's
        // transform: nothing is rebuilt for a pan or a zoom.
        let toViewTransform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: bounds.midX - CGFloat(center.x) * scale, ty: bounds.midY - CGFloat(center.y) * scale)
        let pixel = 1 / Double(scale)
        var jobs: [StrokeJob] = []
        var segments = 0
        var dashes: [String: [CGFloat]] = [:]
        func dash(_ linetype: String) -> [CGFloat] {
            if let d = dashes[linetype] { return d }
            var d: [CGFloat] = []
            if let pat = Layer.dashPattern(linetype) {
                let px = pat.map { CGFloat($0) * scale }
                if px.reduce(0, +) >= 4 { d = px.map { max($0, 0.5) } }
            }
            dashes[linetype] = d
            return d
        }
        func stroke(_ c: StrokeChunk) {
            guard !outside(c.bounds) else { return }
            // On paper every vertex is drawn; on screen, no more of them than the pixels can show.
            jobs.append(StrokeJob(path: plot == nil ? c.path(pixel: pixel) : c.path, bounds: c.bounds, color: color(c.aci, locked: c.locked), dash: dash(c.linetype)))
            segments += c.segments
        }
        // Text, points and construction lines go over the linework, one at a time.
        var later: [StyledEntity] = []
        var boxes: [(at: Point2D, color: CGColor)] = []
        let model = cache.display(ofModel: project, hidden: hidden)
        for item in model.items {
            switch item {
            case .chunk(let c):
                stroke(c)
            case .insert(let e):
                if let b = cache.bounds(of: e, project: project), outside(b) { continue }
                let d = cache.display(ofInsert: e, project: project)
                // Missing block: a small box at the insertion point.
                if let at = d.missingAt, let l = table[e.layer.lowercased()] { boxes.append((at, color(project.effectiveColor(of: e), locked: l.isLocked))) }
                for c in d.chunks { stroke(c) }
                later.append(contentsOf: d.others)
            }
        }
        if target != nil { passClock?.lap("linework list") }
        var banded = false
        if let t = target, plot == nil, segments > 20_000, t.height >= 256 {
            // Each band is its own context onto its own rows of the bitmap, so the bands never touch the same
            // memory; a run that crosses bands is stroked in each, clipped to it, and the pixels come out the same.
            let count = max(2, min(ProcessInfo.processInfo.activeProcessorCount - 2, 16, t.height / 64))
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            var bands: [(g: CGContext, window: Bounds2D)] = []
            for k in 0..<count {
                let a = t.height * k / count, b = t.height * (k + 1) / count          // rows, from the top
                guard let g = CGContext(data: t.pixels + a * t.width, width: t.width, height: b - a, bitsPerComponent: 8, bytesPerRow: t.width * 4, space: t.space, bitmapInfo: info) else { break }
                g.translateBy(x: 0, y: -CGFloat(t.height - b))
                g.scaleBy(x: t.scale, y: t.scale)
                g.setAlpha(alpha)
                if let clip { g.addPath(clip.path); g.clip(using: clip.evenOdd ? .evenOdd : .winding) }
                let low = (Double(t.height - b) / Double(t.scale) - 3 - Double(toViewTransform.ty)) / Double(scale)
                let high = (Double(t.height - a) / Double(t.scale) + 3 - Double(toViewTransform.ty)) / Double(scale)
                bands.append((g, Bounds2D(minX: visible.minX, minY: low, maxX: visible.maxX, maxY: high)))
            }
            if bands.count == count {
                let all = jobs
                DispatchQueue.concurrentPerform(iterations: count) { k in
                    Self.stroke(all, in: bands[k].g, window: bands[k].window, transform: toViewTransform, pixel: pixel)
                }
                banded = true
                passClock?.counts["linework bands"] = count
            }
        }
        if !banded { Self.stroke(jobs, in: ctx, window: visible, transform: toViewTransform, pixel: pixel) }
        if target != nil { passClock?.lap("linework stroke") }
        if let c = passClock { c.counts["linework segments"] = max(c.counts["linework segments"] ?? 0, segments) }
        if let c = passClock { c.counts["linework runs"] = max(c.counts["linework runs"] ?? 0, jobs.count) }
        for box in boxes {
            ctx.setStrokeColor(box.color); ctx.setLineWidth(1.1)
            let v = toView(box.at)
            ctx.stroke(CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8))
        }
        func other(_ o: StyledEntity) {
            if case .xline = o.entity.geometry {} else if case .ray = o.entity.geometry {} else if let b = o.bounds, outside(b) { return }
            drawOne(o.entity, aci: o.aci, linetype: o.linetype, locked: o.locked, isSelected: false)
        }
        for o in later { other(o) }
        for o in model.others { other(o) }
        // What is selected, again and heavier, over the rest.
        if !selected.isEmpty {
            for e in project.entities where selected.contains(e.id) && !hidden.contains(e.id) {
                guard let layer = table[e.layer.lowercased()], layer.isVisible else { continue }
                if let b = cache.bounds(of: e, project: project), outside(b) { if case .xline = e.geometry {} else if case .ray = e.geometry {} else { continue } }
                drawOne(e, aci: project.effectiveColor(of: e), linetype: project.effectiveLinetype(of: e), locked: layer.isLocked, isSelected: true)
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func drawTextEntity(_ ctx: CGContext, _ p: Point2D, _ h: Double, _ rot: Double, _ value: String, _ color: NSColor) {
        let px = CGFloat(h) * scale
        if px >= 2.5 {
            let font = NSFont.systemFont(ofSize: px * 1.25)
            drawText(ctx, NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]), at: toView(p), angle: rot, color: color, centered: false)
        } else {
            // Too small to read: draw the text box outline.
            ctx.setLineWidth(0.5)
            let v = toView(p); let w = CGFloat(Double(value.count) * h * 0.7) * scale
            ctx.saveGState(); ctx.translateBy(x: v.x, y: v.y); ctx.rotate(by: rot)
            ctx.stroke(CGRect(x: 0, y: 0, width: w, height: px)); ctx.restoreGState()
        }
    }

    /// Block Editor banner and the block's base point marker.
    /// The quick profile's path: a dashed line with station ticks and the
    /// slab width, so the profile view's stations can be read in plan.
    private func drawQuickProfile(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let qp = doc.viewState.quickProfile, qp.path.points.count >= 2 else { return }
        let color = NSColor(calibratedRed: 0.2, green: 0.85, blue: 0.95, alpha: 1)
        ctx.saveGState()
        // Slab outline when it is wider than a few pixels.
        if qp.thickness * Double(scale) > 4 {
            ctx.setStrokeColor(color.withAlphaComponent(0.35).cgColor); ctx.setLineWidth(CGFloat(qp.thickness) * scale); ctx.setLineCap(.butt)
            ctx.move(to: toView(qp.path.points[0])); for q in qp.path.points.dropFirst() { ctx.addLine(to: toView(q)) }; ctx.strokePath()
        }
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [8, 4])
        ctx.move(to: toView(qp.path.points[0])); for q in qp.path.points.dropFirst() { ctx.addLine(to: toView(q)) }; ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // Ticks every nice step; labels at the ends.
        let stepTarget = qp.length / max(Double(bounds.width) / 90, 1)
        let pw = pow(10, floor(log10(max(stepTarget, 1e-9))))
        let step = [1.0, 2.0, 2.5, 5.0, 10.0].map { pw * $0 }.first { $0 >= stepTarget } ?? pw * 10
        var st = 0.0
        ctx.setLineWidth(1)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium), .foregroundColor: color]
        let f = StationFormatter(unit: doc.project.linearUnit, decimals: 0)
        while st <= qp.length + 1e-9 {
            if let (p, d) = qp.path.point(at: st) {
                let n = Vector2D(dx: d.dy, dy: -d.dx)
                ctx.move(to: toView(p + n * (-4 / Double(scale)))); ctx.addLine(to: toView(p + n * (4 / Double(scale)))); ctx.strokePath()
                if st == 0 || st + step > qp.length + 1e-9 || Int((st / step).rounded()) % 2 == 0 {
                    NSAttributedString(string: f.string(for: st), attributes: attrs).draw(at: toView(p + n * (6 / Double(scale))))
                }
            }
            st += step
        }
        if let (p, _) = qp.path.point(at: qp.length), st - step < qp.length - 1e-9 {
            NSAttributedString(string: f.string(for: qp.length), attributes: attrs).draw(at: toView(p))
        }
        NSAttributedString(string: "Quick Profile", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: color]).draw(at: { let v = toView(qp.path.points[0]); return CGPoint(x: v.x + 6, y: v.y - 16) }())
        ctx.restoreGState()
    }

    private func drawBlockEditorBanner(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let s = doc.viewState.blockEdit else { return }
        let o = toView(.zero)
        ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: o.x - 14, y: o.y)); ctx.addLine(to: CGPoint(x: o.x + 14, y: o.y))
        ctx.move(to: CGPoint(x: o.x, y: o.y - 14)); ctx.addLine(to: CGPoint(x: o.x, y: o.y + 14)); ctx.strokePath()
        ctx.strokeEllipse(in: CGRect(x: o.x - 5, y: o.y - 5, width: 10, height: 10))
        let text = NSAttributedString(string: "  Block Editor: \(s.name)   —   base point at the orange marker · BSAVE saves · BCLOSE closes  ", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.black])
        let size = text.size()
        let rect = CGRect(x: 0, y: bounds.height - size.height - 8, width: bounds.width, height: size.height + 8)
        ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 0.92).cgColor)
        ctx.fill(rect)
        text.draw(at: CGPoint(x: 8, y: rect.minY + 4))
    }

    /// Dashed blue highlight on everything in the selection set / pending set.
    private func drawSelectionHighlights(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let eng = engine else { return }
        var refs = doc.viewState.selectedRefs
        refs += eng.pendingSelection.filter { !refs.contains($0) }
        guard !refs.isEmpty else { return }
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        ctx.setLineWidth(2.2)
        ctx.setLineDash(phase: 0, lengths: [6, 3])
        for r in refs {
            guard let g = CommandSupport.ghost(r, doc) else { continue }
            switch g.geometry {
            case .point(let p):
                let v = toView(p); ctx.strokeEllipse(in: CGRect(x: v.x - 6, y: v.y - 6, width: 12, height: 12))
            case .text:
                if let b = g.bounds { ctx.stroke(CGRect(x: toView(Point2D(x: b.minX, y: b.minY)).x, y: toView(Point2D(x: b.minX, y: b.minY)).y, width: CGFloat(b.width) * scale, height: CGFloat(b.height) * scale)) }
            default:
                addEntityPath(ctx, g); ctx.strokePath()
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func drawCommandPreview(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let eng = engine, eng.isActive else { return }
        let shapes = eng.previewShapes()
        let ghost = theme.foreground.withAlphaComponent(0.75)
        for s in shapes {
            switch s {
            case .entity(let e):
                ctx.setStrokeColor(ghost.cgColor); ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [])
                if case .point(let p) = e.geometry { let v = toView(p); ctx.strokeEllipse(in: CGRect(x: v.x - 3, y: v.y - 3, width: 6, height: 6)); continue }
                if case .text(let p, let h, let rot, let value) = e.geometry {
                    drawText(ctx, NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: max(CGFloat(h) * scale * 1.25, 4)), .foregroundColor: ghost]), at: toView(p), angle: rot, color: ghost, centered: false); continue
                }
                addEntityPath(ctx, e); ctx.strokePath()
            case .rubber(let a, let b):
                ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.85).cgColor); ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.move(to: toView(a)); ctx.addLine(to: toView(b)); ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            case .label(let text, let p):
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: theme.foreground]
                let v = toView(p)
                NSAttributedString(string: text, attributes: attrs).draw(at: CGPoint(x: v.x + 12, y: v.y - 22))
            case .marker(let p):
                let v = toView(p)
                ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: v.x - 5, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 5, y: v.y))
                ctx.move(to: CGPoint(x: v.x, y: v.y - 5)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 5)); ctx.strokePath()
            case .snap(let p, let mode, let word):
                ctx.setLineDash(phase: 0, lengths: [])
                drawSnapGlyph(ctx, at: toView(p), mode: mode, label: word)
            case .tooltip(let lines, let p):
                // One box, below and to the right of the point, kept inside the view.
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: theme.foreground]
                let texts = lines.map { NSAttributedString(string: $0, attributes: attrs) }
                let sizes = texts.map { $0.size() }
                let width = (sizes.map(\.width).max() ?? 0) + 12, rowHeight = (sizes.map(\.height).max() ?? 12) + 2
                let height = rowHeight * CGFloat(texts.count) + 6
                let v = toView(p)
                var box = CGRect(x: v.x + 16, y: v.y - 14 - height, width: width, height: height)
                if box.maxX > bounds.maxX - 4 { box.origin.x = v.x - 16 - width }
                if box.minY < bounds.minY + 4 { box.origin.y = v.y + 14 }
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setFillColor((theme.isDark ? NSColor(calibratedWhite: 0.1, alpha: 0.88) : NSColor(calibratedWhite: 1, alpha: 0.94)).cgColor)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
                ctx.setStrokeColor(NSColor(calibratedRed: 0.95, green: 0.75, blue: 0.2, alpha: 0.9).cgColor); ctx.setLineWidth(1)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.strokePath()
                for (k, t) in texts.enumerated() { t.draw(at: CGPoint(x: box.minX + 6, y: box.maxY - 3 - rowHeight * CGFloat(k + 1) + 1)) }
            }
        }
        // Live grip stretch preview.
        if stretchingGathered, let g = hotGrip, let cur = gripCurrent {
            // Every gathered grip goes the way the dragged one does.
            let d = cur - g.point
            let edits = stretchEdits(liveGathered(doc), all: grips(doc))
            ctx.setStrokeColor(ghost.cgColor); ctx.setLineWidth(1)
            var seen: [EntityRef] = []
            for e in edits where !seen.contains(e.ref) {
                seen.append(e.ref)
                let mine = edits.filter { $0.ref == e.ref }
                var shape = CommandSupport.ghost(e.ref, doc)
                for m in mine { shape = shape.flatMap { PlanNSView.applyGrip(m, to: m.point + d, entity: $0) } }
                if let shape { addEntityPath(ctx, shape); ctx.strokePath() }
                else {
                    ctx.setLineDash(phase: 0, lengths: [4, 3])
                    for m in mine { ctx.move(to: toView(m.point)); ctx.addLine(to: toView(m.point + d)) }
                    ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
                }
            }
            let v = toView(cur)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: theme.foreground]
            NSAttributedString(string: String(format: "Stretch %d grips  Δ %.3f, %.3f", liveGathered(doc).count, d.dx, d.dy), attributes: attrs).draw(at: CGPoint(x: v.x + 14, y: v.y + 14))
        } else if let g = hotGrip, let cur = gripCurrent {
            var mode = g; mode.kind = hotKind
            ctx.setStrokeColor(ghost.cgColor); ctx.setLineWidth(1)
            if let e = CommandSupport.ghost(g.ref, doc), let moved = PlanNSView.applyGrip(mode, to: cur, entity: e) {
                addEntityPath(ctx, moved); ctx.strokePath()
            } else {
                ctx.setLineDash(phase: 0, lengths: [4, 3]); ctx.move(to: toView(g.point)); ctx.addLine(to: toView(cur)); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            }
            let v = toView(cur)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: theme.foreground]
            var info = ""
            if case .lengthen = hotKind, let e = CommandSupport.ghost(g.ref, doc), let moved = PlanNSView.applyGrip(mode, to: cur, entity: e) {
                info = String(format: "L %.3f  ΔL %+.3f", moved.length, moved.length - e.length)
            }
            if let label = gripModeLabel {
                NSAttributedString(string: label + (info.isEmpty ? "" : "\n" + info), attributes: attrs).draw(at: CGPoint(x: v.x + 14, y: v.y + 14))
            } else if !info.isEmpty { NSAttributedString(string: info, attributes: attrs).draw(at: CGPoint(x: v.x + 14, y: v.y + 14)) }
        } else if let h = hoverGrip, engine?.isActive != true {
            let opts = gripOptions(h, doc)
            if opts.count > 1 {
                let v = toView(h.point)
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: theme.foreground]
                NSAttributedString(string: opts.map { Grip.label($0) }.joined(separator: " · ") + "  (drag, ⌃ switches, right-click)", attributes: attrs).draw(at: CGPoint(x: v.x + 12, y: v.y + 10))
            }
        }
    }

    // MARK: Grips

    private func grips(_ doc: ProjectDocument) -> [Grip] {
        var out: [Grip] = []
        guard doc.viewState.selectedRefs.count <= 50 else { return out }
        let p = doc.project
        for r in doc.viewState.selectedRefs {
            switch r {
            case .drawing(let id):
                guard let e = p.entity(id: id), !p.isLayerLocked(e.layer) else { continue }
                switch e.geometry {
                case .line(let a, let b):
                    out += [Grip(ref: r, kind: .vertex(0), point: a), Grip(ref: r, kind: .vertex(1), point: b), Grip(ref: r, kind: .move, point: a.interpolated(to: b, t: 0.5))]
                case .polyline(let v, _):
                    for (i, vx) in v.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: vx.point)) }
                    for (i, m) in e.midpoints.enumerated() { out.append(Grip(ref: r, kind: .segmentMid(i), point: m)) }
                case .circle(let c, _):
                    out.append(Grip(ref: r, kind: .move, point: c))
                    for q in e.quadrants { out.append(Grip(ref: r, kind: .radius, point: q)) }
                case .arc(let c, _, _, _):
                    let ends = e.endpoints
                    out += [Grip(ref: r, kind: .arcEnd(0), point: ends[0]), Grip(ref: r, kind: .arcEnd(1), point: ends[1]), Grip(ref: r, kind: .arcMid, point: e.midpoints[0]), Grip(ref: r, kind: .move, point: c)]
                case .point(let q), .text(let q, _, _, _), .xline(let q, _), .ray(let q, _):
                    out.append(Grip(ref: r, kind: .move, point: q))
                case .insert(_, let pl, _):
                    out.append(Grip(ref: r, kind: .move, point: pl.position))
                case .attributeDefinition(let a):
                    out.append(Grip(ref: r, kind: .move, point: a.insertion))
                }
            case .cogoPoint(let id):
                if let pt = p.points.first(where: { $0.id == id }) { out.append(Grip(ref: r, kind: .move, point: pt.location.plan)) }
            case .parcel(let sid, let pid):
                if let pc = p.site(id: sid)?.parcels.first(where: { $0.id == pid }) { for (i, v) in pc.vertices.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: v)) } }
            case .featureLine(let sid, let lid):
                if let fl = p.site(id: sid)?.featureLine(id: lid) {
                    for (i, v) in fl.points.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: v.plan)) }
                    let n = fl.closed ? fl.points.count : fl.points.count - 1
                    if n > 0 { for i in 0..<n { out.append(Grip(ref: r, kind: .segmentMid(i), point: fl.points[i].plan.interpolated(to: fl.points[(i + 1) % fl.points.count].plan, t: 0.5))) } }
                }
            case .alignment(let id):
                if let a = p.alignment(id: id), a.importedEntities == nil { for (i, pi) in a.pis.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: pi.location)) } }
            case .structure(let nid, let sid):
                if let s = p.pipeNetwork(id: nid)?.structure(id: sid) { out.append(Grip(ref: r, kind: .move, point: s.location)) }
            case .pipeRun(let nid, let rid):
                if let run = p.pipeNetwork(id: nid)?.run(id: rid) {
                    for (i, v) in run.points.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: v.plan)) }
                    if run.points.count > 1 { for i in 0..<(run.points.count - 1) { out.append(Grip(ref: r, kind: .segmentMid(i), point: run.points[i].plan.interpolated(to: run.points[i + 1].plan, t: 0.5))) } }
                }
            case .xref(let id):
                if let x = p.xref(id: id) { out.append(Grip(ref: r, kind: .move, point: x.placement.position)) }
            case .pdf(let id):
                // Control points refit the sheet; the centre grip moves it.
                if let u = p.pdfUnderlay(id: id) {
                    for (i, q) in u.worldPoints.enumerated() { out.append(Grip(ref: r, kind: .vertex(i), point: q)) }
                    if let b = u.bounds { out.append(Grip(ref: r, kind: .move, point: b.center)) }
                }
            case .pointCloud(let id):
                if let c = p.pointCloud(id: id), let b = c.bounds(drawingUnit: p.linearUnit) { out.append(Grip(ref: r, kind: .move, point: b.center)) }
            }
        }
        return out
    }

    /// Headless check of a grip mode: finds the selection's grip nearest `at`,
    /// picks the mode by label and commits the drop point.
    func scriptGrip(at p: Point2D, mode: String, to target: Point2D) -> String {
        guard let doc = document else { return "no document" }
        let all = grips(doc)
        guard let g = all.min(by: { $0.point.distance(to: p) < $1.point.distance(to: p) }), g.point.distance(to: p) < 1 else { return "no grip near \(p.x),\(p.y) (\(all.count) grips)" }
        let opts = gripOptions(g, doc)
        guard let k = opts.first(where: { Grip.label($0).caseInsensitiveCompare(mode) == .orderedSame }) else { return "mode \(mode) not offered; options: \(opts.map { Grip.label($0) })" }
        var m = g; m.kind = k
        // Dropped as a drag would be: onto the object snap under the target, with its height.
        let snap = engine.flatMap { $0.osnapEnabled ? CommandSupport.snap(near: target, tolerance: 10 / Double(scale), modes: $0.osnapModes, base: g.point, doc) : nil }
        commitGrip(m, to: snap?.point ?? target, elevation: engine?.snapFlat == true ? nil : snap?.elevation)
        needsDisplay = true
        return "ok (\(opts.map { Grip.label($0) }.joined(separator: "/")))"
    }

    /// The modes a grip offers (first = default stretch).
    private func gripOptions(_ g: Grip, _ doc: ProjectDocument) -> [Grip.Kind] {
        switch g.ref {
        case .drawing(let id):
            guard let e = doc.project.entity(id: id) else { return [g.kind] }
            switch (e.geometry, g.kind) {
            case (.line, .vertex(let i)): return [.vertex(i), .lengthen(i)]
            case (.arc, .arcEnd(let i)): return [.arcEnd(i), .lengthen(i)]
            case (.polyline(let v, _), .vertex(let i)): return v.count > 2 ? [.vertex(i), .addVertex(i), .removeVertex(i)] : [.vertex(i), .addVertex(i)]
            case (.polyline(let v, _), .segmentMid(let i)):
                let bulge = i < v.count ? v[i].bulge : 0
                return [.segmentMid(i), .addVertex(i), abs(bulge) > 1e-12 ? .toLine(i) : .toArc(i)]
            default: return [g.kind]
            }
        case .featureLine, .pipeRun:
            switch g.kind {
            case .vertex(let i): return [.vertex(i), .addVertex(i), .removeVertex(i)]
            case .segmentMid(let i): return [.segmentMid(i), .addVertex(i)]
            default: return [g.kind]
            }
        default: return [g.kind]
        }
    }

    private var gripModeLabel: String? {
        guard let g = hotGrip, let doc = document else { return nil }
        let opts = gripOptions(g, doc)
        guard opts.count > 1 else { return nil }
        return opts.map { $0 == hotKind ? "[\(Grip.label($0))]" : Grip.label($0) }.joined(separator: "  ") + "   ⌃ switches · right-click for menu"
    }

    private func drawGrips(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard engine?.isActive != true else { return }
        let all = grips(doc)
        // Gathered grips that are no longer grips where they were (the object moved, or is not selected) are let go.
        if !gatheredGrips.isEmpty { gatheredGrips.removeAll { !all.contains($0) } }
        for g in all {
            let v = toView(g.point)
            let hot = hotGrip == g || gatheredGrips.contains(g)
            ctx.setFillColor((hot ? NSColor.systemRed : NSColor.systemBlue).cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor); ctx.setLineWidth(0.8)
            let rect = CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8)
            switch g.kind {
            case .move, .arcMid: ctx.fillEllipse(in: rect); ctx.strokeEllipse(in: rect)
            case .segmentMid:
                ctx.move(to: CGPoint(x: v.x, y: v.y + 5)); ctx.addLine(to: CGPoint(x: v.x + 5, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - 5)); ctx.addLine(to: CGPoint(x: v.x - 5, y: v.y)); ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            default: ctx.fill(rect); ctx.stroke(rect)
            }
        }
    }

    private func grip(at v: CGPoint, _ doc: ProjectDocument) -> Grip? {
        grips(doc).first { hypot(toView($0.point).x - v.x, toView($0.point).y - v.y) <= 6 }
    }

    /// The entity after dragging a grip to `p`.
    static func applyGrip(_ g: Grip, to p: Point2D, entity e: DrawingEntity) -> DrawingEntity? {
        var out = e
        switch (e.geometry, g.kind) {
        case (.line(let a, let b), .vertex(let i)): out.geometry = .line(start: i == 0 ? p : a, end: i == 1 ? p : b)
        case (.polyline(var v, let closed), .vertex(let i)) where i < v.count: v[i].point = p; out.geometry = .polyline(vertices: v, closed: closed)
        case (.circle(let c, _), .radius): out.geometry = .circle(center: c, radius: max(c.distance(to: p), 1e-6))
        case (.arc(let c, let r, let a0, let a1), .arcEnd(let i)):
            let a = (p - c).angle
            out.geometry = .arc(center: c, radius: r, startAngle: i == 0 ? a : a0, endAngle: i == 1 ? a : a1)
        case (.arc, .arcMid):
            let ends = e.endpoints
            if let ng = CadGeometry.arcThroughPoints(ends[0], p, ends[1]) { out.geometry = .arc(center: ng.center, radius: ng.radius, startAngle: ng.startAngle, endAngle: ng.endAngle) }
        case (.line(let a, let b), .lengthen(let i)):
            // Keep the direction: project the cursor onto the line from the other end.
            let anchor = i == 0 ? b : a, moving = i == 0 ? a : b
            let d = (moving - anchor).normalized
            guard d.length > 0 else { return nil }
            let t = (p - anchor).dot(d)
            let q = anchor + d * t
            out.geometry = .line(start: i == 0 ? q : a, end: i == 1 ? q : b)
        case (.arc(let c, let r, let a0, let a1), .lengthen(let i)):
            let a = (p - c).angle
            out.geometry = .arc(center: c, radius: r, startAngle: i == 0 ? a : a0, endAngle: i == 1 ? a : a1)
        case (.polyline(var v, let closed), .segmentMid(let i)) where i < v.count:
            let j = (i + 1) % v.count
            let delta = p - g.point
            v[i].point = v[i].point + delta; v[j].point = v[j].point + delta
            out.geometry = .polyline(vertices: v, closed: closed)
        case (.polyline(var v, let closed), .addVertex(let i)) where i < v.count:
            let bulge = v[i].bulge
            v[i].bulge = 0
            v.insert(PolylineVertex(p, bulge: bulge), at: min(i + 1, v.count))
            out.geometry = .polyline(vertices: v, closed: closed)
        case (.polyline(var v, let closed), .toArc(let i)) where i < v.count:
            let j = (i + 1) % v.count
            let a = v[i].point, b = v[j].point
            if let ng = CadGeometry.arcThroughPoints(a, p, b) {
                let chord = a.distance(to: b)
                guard chord > 1e-9, ng.radius > 1e-9 else { return nil }
                var sweep = 2 * asin(max(-1, min(1, chord / (2 * ng.radius))))
                // Centre on the cursor's side of the chord means the long way round.
                let side = (b - a).cross(p - a)
                if (b - a).cross(ng.center - a) * side > 0 { sweep = 2 * .pi - sweep }
                v[i].bulge = tan(sweep / 4) * (side >= 0 ? 1 : -1)
                out.geometry = .polyline(vertices: v, closed: closed)
            }
        case (.polyline(var v, let closed), .toLine(let i)) where i < v.count:
            v[i].bulge = 0; out.geometry = .polyline(vertices: v, closed: closed)
        case (.polyline(var v, let closed), .removeVertex(let i)) where i < v.count && v.count > 2:
            v.remove(at: i); out.geometry = .polyline(vertices: v, closed: closed)
        case (_, .move):
            out = Transform2D.translation(p - g.point).apply(e)
        default: return nil
        }
        return out
    }

    // MARK: Gathered grips (shift-click several, drag one)

    /// A grip that reshapes its object, which is what is gathered: an end, a vertex, a segment, a radius.
    /// A grip that moves the whole object is not (a survey point is one: shift on it is for the selection).
    private static func stretches(_ k: Grip.Kind) -> Bool {
        switch k {
        case .vertex, .arcEnd, .arcMid, .segmentMid, .radius: return true
        default: return false
        }
    }

    /// The gathered grips that are still grips of the selection where they were.
    private func liveGathered(_ doc: ProjectDocument) -> [Grip] {
        guard !gatheredGrips.isEmpty else { return [] }
        let all = grips(doc)
        return gatheredGrips.filter { all.contains($0) }
    }

    /// Shift on a grip: every reshaping grip at that place (the ends of two lines that meet are two grips)
    /// goes in the gathered set, or out of it when it is in it.
    private func toggleGathered(at v: CGPoint, _ doc: ProjectDocument) -> Bool {
        let here = grips(doc).filter { PlanNSView.stretches($0.kind) && hypot(toView($0.point).x - v.x, toView($0.point).y - v.y) <= 6 }
        guard !here.isEmpty else { return false }
        gatheredGrips = liveGathered(doc)
        if here.allSatisfy({ gatheredGrips.contains($0) }) { gatheredGrips.removeAll { here.contains($0) } }
        else { for g in here where !gatheredGrips.contains(g) { gatheredGrips.append(g) } }
        let n = gatheredGrips.count
        engine?.log(n == 0 ? "<No grips gathered>" : "<\(n) grip\(n == 1 ? "" : "s") gathered: drag one of them to stretch \(n == 1 ? "it" : "them together"); shift-click takes one out, Esc lets them go>")
        return true
    }

    /// The gathered grips as edits that do not overlap: each vertex once (a segment grip is its two ends),
    /// and an object with a grip that moves it whole only moved.
    private func stretchEdits(_ gathered: [Grip], all: [Grip]) -> [Grip] {
        var out: [Grip] = []
        var done: [EntityRef] = []
        for g in gathered where !done.contains(g.ref) {
            done.append(g.ref)
            let mine = gathered.filter { $0.ref == g.ref }
            if let whole = mine.first(where: { $0.kind == .move }) { out.append(whole); continue }
            let corners = all.filter { if $0.ref == g.ref, case .vertex = $0.kind { return true } else { return false } }
            var indices: [Int] = []
            for m in mine {
                switch m.kind {
                case .vertex(let i): if !indices.contains(i) { indices.append(i) }
                case .segmentMid(let i) where !corners.isEmpty:
                    for k in [i, (i + 1) % corners.count] where !indices.contains(k) { indices.append(k) }
                default: out.append(m)
                }
            }
            out += indices.compactMap { i in corners.first { $0.kind == .vertex(i) } }
        }
        return out
    }

    /// Moves every gathered grip by the same amount, as one undo step. The grip that was dragged takes the
    /// height of what it was dropped on, as a single grip does.
    private func commitGrips(_ gathered: [Grip], by d: Vector2D, base: Grip, elevation: Double?) {
        guard let doc = document else { return }
        let edits = stretchEdits(gathered, all: grips(doc))
        guard !edits.isEmpty else { return }
        var took: Double?
        doc.mutate(edits.count == 1 ? "Grip Edit" : "Stretch \(gathered.count) Grips") { proj in
            for e in edits {
                let z = e.ref == base.ref && e.kind == base.kind ? elevation : nil
                if let t = PlanNSView.applyGripEdit(e, to: e.point + d, elevation: z, in: &proj) { took = t }
            }
        }
        let objects = Set(edits.map(\.ref)).count
        engine?.log(String(format: "%d grip%@ of %d object%@ stretched by %.3f, %.3f.", gathered.count, gathered.count == 1 ? "" : "s", objects, objects == 1 ? "" : "s", d.dx, d.dy))
        if let z = took { doc.viewState.log(String(format: "Elevation %.4f from the snap.", z)) }
    }

    /// For scripts: the gathered grips, as "n gathered (x,y x,y …)".
    var gatheredSummary: String {
        guard let doc = document else { return "" }
        let live = liveGathered(doc)
        return "\(live.count) grip(s) gathered" + (live.isEmpty ? "" : " (" + live.map { String(format: "%.2f,%.2f", $0.point.x, $0.point.y) }.joined(separator: " ") + ")")
    }

    /// `elevation` is the height of what the grip was snapped onto, when that has one: a COGO point, a
    /// superline vertex and an entity moved whole take it, as MOVE does between two such points.
    private func commitGrip(_ g: Grip, to p: Point2D, elevation: Double? = nil) {
        guard let doc = document else { return }
        var took: Double?
        doc.mutate("Grip Edit") { proj in took = PlanNSView.applyGripEdit(g, to: p, elevation: elevation, in: &proj) }
        if let z = took { doc.viewState.log(String(format: "Elevation %.4f from the snap.", z)) }
    }

    /// One grip's edit, in the drawing. Returns the elevation the object took from the snap, when it took one.
    private static func applyGripEdit(_ g: Grip, to p: Point2D, elevation: Double?, in proj: inout Project) -> Double? {
        var took: Double?
        do {
            switch g.ref {
            case .drawing(let id):
                if let i = proj.entityIndex(id), let e = PlanNSView.applyGrip(g, to: p, entity: proj.entities[i]) {
                    proj.entities[i] = e
                    if case .move = g.kind, let z = elevation, proj.entities[i].elevation != z { proj.entities[i].elevation = z; took = z }
                }
            case .cogoPoint(let id):
                if let i = proj.points.firstIndex(where: { $0.id == id }) {
                    proj.points[i].location.x = p.x; proj.points[i].location.y = p.y
                    if let z = elevation, proj.points[i].location.z != z { proj.points[i].location.z = z; took = z }
                }
            case .parcel(let sid, let pid):
                if case .vertex(let k) = g.kind, let si = proj.sites.firstIndex(where: { $0.id == sid }), let pi = proj.sites[si].parcels.firstIndex(where: { $0.id == pid }), k < proj.sites[si].parcels[pi].vertices.count { proj.sites[si].parcels[pi].vertices[k] = p }
            case .featureLine(let sid, let lid):
                guard let si = proj.sites.firstIndex(where: { $0.id == sid }), let li = proj.sites[si].featureLines.firstIndex(where: { $0.id == lid }) else { return took }
                var pts = proj.sites[si].featureLines[li].points
                PlanNSView.applyVertexGrip(g, to: p, points: &pts)
                if case .vertex(let k) = g.kind, k < pts.count, let z = elevation, pts[k].z != z { pts[k].z = z; took = z }
                proj.sites[si].featureLines[li].points = pts
            case .alignment(let id):
                if case .vertex(let k) = g.kind, let i = proj.alignments.firstIndex(where: { $0.id == id }), k < proj.alignments[i].pis.count { proj.alignments[i].editPIs { $0[k].location = p } }
            case .structure(let nid, let sid):
                if let ni = proj.pipeNetworks.firstIndex(where: { $0.id == nid }) { proj.pipeNetworks[ni].moveStructure(sid, to: p) }
            case .pipeRun(let nid, let rid):
                guard let ni = proj.pipeNetworks.firstIndex(where: { $0.id == nid }), let ri = proj.pipeNetworks[ni].runs.firstIndex(where: { $0.id == rid }) else { return took }
                if case .vertex(let k) = g.kind { proj.pipeNetworks[ni].moveVertex(run: rid, index: k, to: p); return took }
                var pts = proj.pipeNetworks[ni].runs[ri].points
                PlanNSView.applyVertexGrip(g, to: p, points: &pts)
                proj.pipeNetworks[ni].runs[ri].points = pts
            case .xref(let id):
                proj.transformXrefs([id], by: .translation(p - g.point))
            case .pdf(let id):
                guard let i = proj.pdfUnderlayIndex(id) else { return took }
                if case .vertex(let k) = g.kind, k < proj.pdfUnderlays[i].worldPoints.count { proj.pdfUnderlays[i].worldPoints[k] = p }
                else { proj.pdfUnderlays[i] = proj.pdfUnderlays[i].applying(.translation(p - g.point)) }
            case .pointCloud(let id):
                proj.transformPointClouds([id], by: .translation(p - g.point))
            }
        }
        return took
    }

    /// Vertex-list edits shared by superlines and pipe runs (elevations interpolate).
    static func applyVertexGrip(_ g: Grip, to p: Point2D, points: inout [Point3D]) {
        switch g.kind {
        case .vertex(let k) where k < points.count: points[k].x = p.x; points[k].y = p.y
        case .segmentMid(let i) where i < points.count:
            let j = (i + 1) % points.count
            let d = p - g.point
            points[i].x += d.dx; points[i].y += d.dy; points[j].x += d.dx; points[j].y += d.dy
        case .addVertex(let i) where i < points.count:
            let j = min(i + 1, points.count - 1)
            let z = (points[i].z + points[j].z) / 2
            points.insert(Point3D(x: p.x, y: p.y, z: z), at: min(i + 1, points.count))
        case .removeVertex(let i) where i < points.count && points.count > 2: points.remove(at: i)
        default: break
        }
    }

    // MARK: Selection window, snaps and dynamic input

    private func drawSelectionWindow(_ ctx: CGContext) {
        guard let a = selectionDragStart, let b = selectionDragCurrent else { return }
        let crossing = b.x < a.x && !regionDrag
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let color: NSColor = regionDrag ? .systemOrange : (crossing ? .systemGreen : .systemBlue)
        ctx.setFillColor(color.withAlphaComponent(0.15).cgColor)
        ctx.fill(rect)
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1)
        if crossing || regionDrag { ctx.setLineDash(phase: 0, lengths: [4, 3]) }
        ctx.stroke(rect)
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// The polygon of a region prompt so far, rubber-banded to the cursor.
    private func drawRegionPolygon(_ ctx: CGContext) {
        guard !regionPoints.isEmpty else { return }
        var pts = regionPoints.map(toView)
        if let m = mouseWorld { pts.append(toView(m)) }
        ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [5, 3])
        ctx.move(to: pts[0]); for q in pts.dropFirst() { ctx.addLine(to: q) }
        if pts.count > 2 { ctx.closePath() }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        if pts.count > 2 {
            ctx.setFillColor(NSColor.systemOrange.withAlphaComponent(0.12).cgColor)
            ctx.move(to: pts[0]); for q in pts.dropFirst() { ctx.addLine(to: q) }; ctx.closePath(); ctx.fillPath()
        }
    }

    /// Return / double-click / right-click while a region polygon is being drawn: a prism over it (⇧ subtracts).
    private func finishRegionPolygon(shift: Bool) {
        var pts: [Point2D] = []
        for p in regionPoints where pts.last.map({ $0.distance(to: p) > 1e-9 }) ?? true { pts.append(p) }
        regionPoints = []
        needsDisplay = true
        guard pts.count >= 3 else { engine?.log("A polygon needs at least three corners."); return }
        engine?.submitRegion(PointCloudVolume.prism(pts, subtract: shift))
    }

    /// The plan views of the sheets as dashed frames with their sheet numbers (Civil 3D's view frames).
    private func drawSheetFrames(_ ctx: CGContext, _ doc: ProjectDocument) {
        let frames: [(String, [CGPoint])] = doc.project.sheets.flatMap { s in s.views.filter { $0.kind == .plan }.map { (s.number, $0.modelCorners.map(toView)) } }
        guard !frames.isEmpty else { return }
        let color = NSColor.systemPurple
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.2); ctx.setLineDash(phase: 0, lengths: [8, 4])
        for (_, c) in frames {
            ctx.move(to: c[0]); for q in c.dropFirst() { ctx.addLine(to: q) }; ctx.closePath(); ctx.strokePath()
        }
        ctx.setLineDash(phase: 0, lengths: [])
        for (number, c) in frames {
            let top = c.max { $0.y < $1.y } ?? c[3]
            NSAttributedString(string: " \(number) ", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: color.withAlphaComponent(0.85)]).draw(at: CGPoint(x: top.x + 2, y: top.y + 2))
        }
    }

    /// The point cloud selection's plan outlines (3D pyramids have none; the tint shows them).
    private func drawCloudSelection(_ ctx: CGContext, _ doc: ProjectDocument) {
        let fps = doc.viewState.cloudSelection.footprints
        guard !fps.isEmpty else { return }
        ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [6, 3])
        for f in fps where f.count >= 3 {
            ctx.move(to: toView(f[0])); for q in f.dropFirst() { ctx.addLine(to: toView(q)) }; ctx.closePath(); ctx.strokePath()
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func drawSnapMarker(_ ctx: CGContext) {
        guard let s = currentSnap else { return }
        drawSnapGlyph(ctx, at: toView(s.point), mode: s.mode, label: s.mode.rawValue)
    }

    /// An object snap's glyph at a view point, with a word beside it.
    private func drawSnapGlyph(_ ctx: CGContext, at v: CGPoint, mode: OsnapMode, label: String) {
        let r: CGFloat = 6
        ctx.setStrokeColor(NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.2, alpha: 1).cgColor); ctx.setLineWidth(1.5)
        switch mode {
        case .endpoint: ctx.stroke(CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
        case .midpoint: ctx.move(to: CGPoint(x: v.x, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.closePath(); ctx.strokePath()
        case .center: ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
        case .node: ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.strokePath()
        case .quadrant: ctx.move(to: CGPoint(x: v.x, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y)); ctx.closePath(); ctx.strokePath()
        case .intersection: ctx.move(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.strokePath()
        case .perpendicular: ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - r)); ctx.strokePath()
        case .tangent: ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.strokePath()
        case .nearest: ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.closePath(); ctx.strokePath()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.2, alpha: 1)]
        NSAttributedString(string: label, attributes: attrs).draw(at: CGPoint(x: v.x + 9, y: v.y + 6))
    }

    private func drawDynamicInput(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let eng = engine, eng.dynamicInput, let m = mouseWorld, let w = eng.cursor ?? Optional(m) else { return }
        guard eng.isActive, let pr = eng.currentPrompt else { return }
        var lines: [String] = []
        switch pr.kind {
        case .point(let base), .distance(let base), .angle(let base):
            if let b = base ?? eng.currentBase {
                let v = w - b
                lines.append(String(format: "%.3f", v.length))
                lines.append(String(format: "%.2f°  %@", CadGeometry.normalizeAngle(v.angle) * 180 / .pi, Bearing.quadrantBearing(from: b, to: w)))
            } else {
                lines.append(String(format: "%.3f, %.3f", w.x, w.y))
            }
        default: return
        }
        if !eng.inputText.isEmpty { lines.insert(eng.inputText + "▏", at: 0) }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: theme.foreground]
        let v = toView(w)
        var y = v.y - 16
        for l in lines {
            let s = NSAttributedString(string: l, attributes: attrs)
            let size = s.size()
            let rect = CGRect(x: v.x + 14, y: y - size.height, width: size.width + 6, height: size.height + 2)
            ctx.setFillColor((theme.isDark ? NSColor(calibratedWhite: 0.1, alpha: 0.8) : NSColor(calibratedWhite: 1, alpha: 0.9)).cgColor); ctx.fill(rect)
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(0.8); ctx.stroke(rect)
            s.draw(at: CGPoint(x: rect.minX + 3, y: rect.minY + 1))
            y -= size.height + 4
        }
    }

    // MARK: Civil objects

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

    /// The FF/FL report shown in the plan view: its area, its sample lines coloured by how each does against
    /// the specified flatness, and the section's numbers.
    private func drawFloorReport(_ ctx: CGContext, _ r: FloorFlatnessReport) {
        guard r.polygon.count >= 3 else { return }
        let outline = NSColor.systemTeal
        ctx.setStrokeColor(outline.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [8, 4])
        ctx.move(to: toView(r.polygon[0]))
        for q in r.polygon.dropFirst() { ctx.addLine(to: toView(q)) }
        ctx.closePath(); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        let minimum = FloorFlatnessOptions.minimumLocal(r.options.specifiedFF)
        ctx.setLineWidth(1.2)
        for l in r.lines {
            let color: NSColor = l.ff.map { $0 >= r.options.specifiedFF ? .systemGreen : ($0 >= minimum ? .systemOrange : .systemRed) } ?? .systemGray
            ctx.setStrokeColor(color.cgColor)
            ctx.move(to: toView(l.start)); ctx.addLine(to: toView(l.end)); ctx.strokePath()
        }
        func f(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "n/a" }
        let c = toView(Point2D(x: r.polygon.map(\.x).reduce(0, +) / Double(r.polygon.count), y: r.polygon.map(\.y).reduce(0, +) / Double(r.polygon.count)))
        let text = NSAttributedString(string: "\(r.name)  FF \(f(r.ff))  FL \(f(r.fl))", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: theme.foreground, .backgroundColor: theme.background.withAlphaComponent(0.85)])
        let size = text.size()
        text.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))
    }

    /// The points of a drawing ready to draw, kept until the drawing changes: this drawing's by its
    /// generation, a reference's by a fingerprint of its points.
    private var pointLists: [String: (stamp: Int, list: PointDrawList)] = [:]

    private func pointList(for project: Project, key: String, stamp: Int) -> PointDrawList {
        if let e = pointLists[key], e.stamp == stamp { return e.list }
        if pointLists.count > 24 { pointLists.removeAll() }
        let list = PointDrawList(project: project)
        pointLists[key] = (stamp, list)
        return list
    }

    private func referenceStamp(_ p: Project) -> Int {
        var h = Hasher()
        var sum = 0.0, letters = 0
        for pt in p.points { sum += pt.location.x + pt.location.y + pt.location.z; letters &+= pt.rawDescription.utf8.count }
        h.combine(p.points.count); h.combine(p.points.first?.id); h.combine(p.points.last?.id); h.combine(sum); h.combine(letters)
        h.combine(p.pointGroups); h.combine(p.pointDisplay); h.combine(p.hidden)
        return h.finalize()
    }

    /// Points with the markers and labels of their styles (the point's own, its point group's, or the
    /// drawing's default). `project` is the drawing the points belong to: this one, or a reference's.
    /// On screen each marker style is drawn once and stamped at its points; on paper markers stay vectors.
    private func drawPoints(_ ctx: CGContext, _ list: PointDrawList, project: Project, hidden: Set<EntityRef>, selection: Selection?, labels: Bool, target: PixelTarget?) {
        let visible = CGRect(origin: .zero, size: bounds.size).insetBy(dx: -40, dy: -40)
        let display = project.pointDisplay
        let raster = plot?.rasterScale ?? window?.backingScaleFactor ?? 2
        let s = Double(scale)
        let cx = center.x, cy = center.y, mx = Double(bounds.midX), my = Double(bounds.midY)
        let minX = Double(visible.minX), maxX = Double(visible.maxX), minY = Double(visible.minY), maxY = Double(visible.maxY)

        // Where each point lands, by marker style and colour.
        var places = [[CGPoint]](repeating: [], count: list.batches.count)
        var shown: [(Int, CGPoint)] = []
        for (i, item) in list.items.enumerated() {
            let vx = (item.x - cx) * s + mx, vy = (item.y - cy) * s + my
            guard vx >= minX, vx <= maxX, vy >= minY, vy <= maxY else { continue }
            if !hidden.isEmpty, hidden.contains(.cogoPoint(list.ids[i])) { continue }
            if shown.count >= 250_000 { break }
            let v = CGPoint(x: vx, y: vy)
            places[Int(item.batch)].append(v)
            shown.append((i, v))
        }
        let sizes = list.batches.map { CGFloat($0.style.screenSize(scale: s)) }
        passClock?.lap("point setup")
        let space = target?.space ?? CGColorSpace(name: CGColorSpace.sRGB)!
        for (b, batch) in list.batches.enumerated() where !places[b].isEmpty {
            let color = batch.color < 0 ? theme.pointMarker : theme.aci(batch.color)
            if plot == nil, let stamp = PointMarkerRenderer.stamp(batch.style, display: display, size: sizes[b], color: color, raster: raster, space: space) {
                PointMarkerRenderer.stamp(stamp, at: places[b], raster: raster, target: target, in: ctx)
            } else {
                PointMarkerRenderer.draw(batch.style, display: display, at: places[b], size: sizes[b], color: color, raster: raster, in: ctx)
            }
        }
        passClock?.lap("point markers")
        passClock?.counts["points shown"] = shown.count

        if labels {
            let defaultColor = theme.isDark ? NSColor(calibratedWhite: 0.85, alpha: 1) : theme.dim
            var heights = [CGFloat?](repeating: nil, count: list.labelStyles.count)
            var drawn = 0, inked = -1
            ctx.textMatrix = .identity
            for (i, v) in shown {
                if drawn >= 5000 { break }
                let item = list.items[i], li = Int(item.label)
                let style = list.labelStyles[li]
                guard style.isVisible, !style.components.isEmpty else { continue }
                let h: CGFloat
                if let known = heights[li] { h = known } else {
                    // Labels are left out when they would pile up (zoomed far out) or be too small to read.
                    var size = CGFloat(style.screenHeight(scale: s))
                    if style.hideWhenZoomedOut, scale <= 1.5 { size = 0 }
                    if size < 2.5 { size = 0 }
                    heights[li] = size; h = size
                }
                guard h > 0, let label = list.label(i, in: project.points) else { continue }
                if inked != li { ctx.setFillColor((style.color.map { theme.aci($0) } ?? defaultColor).cgColor); inked = li }
                PointLabelLayout.draw(label, style: style, at: v, markerSize: sizes[Int(item.batch)], height: h, in: ctx)
                drawn += 1
            }
            passClock?.counts["labels"] = drawn
        }
        passClock?.lap("point labels")
        if case .point(let id) = selection, let hit = shown.first(where: { list.ids[$0.0] == id }) {
            let r = max(7, sizes[Int(list.items[hit.0].batch)] / 2 + 3)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor); ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: hit.1.x - r, y: hit.1.y - r, width: 2 * r, height: 2 * r))
        }
    }

    private func drawAlignment(_ ctx: CGContext, _ a: Alignment, geometry g: AlignmentGeometry, selected: Bool, unit: LinearUnit, showStations: Bool) {
        let poly = g.polyline(chordTolerance: 0.5 / Double(scale))
        guard let first = poly.first else {
            if a.pis.count == 1 { drawPI(ctx, a.pis[0].location, selected: true) }
            return
        }
        let color = selected ? NSColor.systemBlue : (a.kind == .offset ? NSColor(calibratedRed: 0.9, green: 0.55, blue: 0.3, alpha: 1) : NSColor(calibratedRed: 0.9, green: 0.3, blue: 0.25, alpha: 1))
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
                drawText(ctx, NSAttributedString(string: text, attributes: majorAttrs), at: lp, angle: ang, color: color, centered: true, upright: true)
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

    /// Draws text rotated about its baseline start (or centre).
    private func drawText(_ ctx: CGContext, _ s: NSAttributedString, at p: CGPoint, angle: Double, color: NSColor, centered: Bool, upright: Bool = false) {
        var a = angle
        if upright { if a > .pi / 2 { a -= .pi } else if a < -.pi / 2 { a += .pi } }
        let colored = NSMutableAttributedString(attributedString: s)
        colored.addAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), value: true, range: NSRange(location: 0, length: colored.length))
        let line = CTLineCreateWithAttributedString(colored)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: a)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: centered ? -width / 2 : 0, y: 0)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawRotated(_ s: NSAttributedString, at p: CGPoint, angle: Double, color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawText(ctx, s, at: p, angle: angle, color: color, centered: true, upright: true)
    }

    private func drawPI(_ ctx: CGContext, _ p: Point2D, selected: Bool) {
        let v = toView(p)
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: v.x - 3, y: v.y - 3, width: 6, height: 6))
    }

    /// Dashed line from the last placed vertex to the cursor for every legacy layout tool.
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
        default: return
        }
        guard let last else { return }
        ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.move(to: toView(last)); ctx.addLine(to: toView(m)); ctx.strokePath()
        if let c = closeTo { ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.35).cgColor); ctx.move(to: toView(m)); ctx.addLine(to: toView(c)); ctx.strokePath() }
        ctx.setLineDash(phase: 0, lengths: [])
        let d = last.distance(to: m)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: theme.foreground]
        let v = toView(m)
        var text = String(format: "L %.2f  %@", d, Bearing.quadrantBearing(from: last, to: m))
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

    private func drawCorridor(_ ctx: CGContext, _ c: Corridor, model m: CorridorModel, selected: Bool, sections: Bool) {
        guard !m.sections.isEmpty else { return }
        if sections || selected {
            ctx.setStrokeColor(theme.foreground.withAlphaComponent(sections ? 0.35 : 0.12).cgColor); ctx.setLineWidth(0.6)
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
        if let s = m.sections.first {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: selected ? NSColor.systemBlue : theme.label(.systemGreen)]
            let v = toView(s.origin)
            NSAttributedString(string: c.name, attributes: attrs).draw(at: CGPoint(x: v.x + 6, y: v.y - 16))
        }
    }

    /// Hardscapes: the paved area filled in its surface material's colour under its superlines, with its
    /// name, material and thickness when there is room.
    private func drawHardscapes(_ ctx: CGContext, _ doc: ProjectDocument, selection: Selection?) {
        let project = doc.project
        for h in project.hardscapes where !project.isHidden(h.id) {
            let m = doc.cache.hardscapeModel(for: h, project: project)
            guard m.ring.count >= 3, let first = m.ring.first else { continue }
            let selected: Bool = { if case .hardscape(h.id) = selection { return true } else { return false } }()
            let material = h.section.surface?.material ?? .other
            let color = AppCommands.pavingColor(material)
            let ink = plot != nil ? NSColor.black : (ThemeStore.shared.isModelDark ? NSColor.white : NSColor.black)
            let edgeColor = selected ? NSColor.systemBlue : color.blended(withFraction: 0.35, of: .black) ?? color
            _ = first
            // The paved area, islands left out.
            func outline() {
                for ring in m.rings where ring.count >= 3 {
                    ctx.move(to: toView(ring[0].plan))
                    for v in ring.dropFirst() { ctx.addLine(to: toView(v.plan)) }
                    ctx.closePath()
                }
            }
            outline()
            ctx.setFillColor((selected ? NSColor.systemBlue.withAlphaComponent(0.3) : color.withAlphaComponent(0.5)).cgColor)
            ctx.fillPath(using: .evenOdd)
            // Curbs: the band they stand on, from the face against the pavement to the back (round the
            // perimeter the back is the perimeter itself, and the band is inside it).
            for c in m.curbs where c.section.outsideWidth > 0 && c.path.count >= 2 {
                let outer = c.backPath, face = c.facePath
                ctx.move(to: toView(face[0].plan))
                for v in face.dropFirst() { ctx.addLine(to: toView(v.plan)) }
                if c.closed {
                    ctx.closePath()
                    ctx.move(to: toView(outer[0].plan))
                    for v in outer.dropFirst() { ctx.addLine(to: toView(v.plan)) }
                    ctx.closePath()
                } else {
                    for v in outer.reversed() { ctx.addLine(to: toView(v.plan)) }
                    ctx.closePath()
                }
                ctx.setFillColor(AppCommands.pavingColor(.concrete).withAlphaComponent(0.75).cgColor)
                ctx.fillPath(using: .evenOdd)
                ctx.setStrokeColor(edgeColor.cgColor); ctx.setLineWidth(0.8)
                for (line, closes) in [(c.inside ? face : outer, c.closed)] + (c.section.kind == .curbAndGutter ? [(c.gutterPath, c.closed)] : []) {
                    ctx.move(to: toView(line[0].plan))
                    for v in line.dropFirst() { ctx.addLine(to: toView(v.plan)) }
                    if closes { ctx.closePath() }
                    ctx.strokePath()
                }
            }
            // The material's hatch, and the joints, inside the pavement only.
            if let b = m.bounds {
                let a = toView(Point2D(x: b.minX, y: b.minY)), d = toView(Point2D(x: b.maxX, y: b.maxY))
                let box = CGRect(x: min(a.x, d.x), y: min(a.y, d.y), width: abs(d.x - a.x), height: abs(d.y - a.y)).intersection(plot == nil ? bounds : CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6))
                if !box.isNull, box.width > 8, box.height > 8 {
                    ctx.saveGState()
                    outline()
                    ctx.clip(using: .evenOdd)
                    if !selected { drawPavingHatch(ctx, material, in: box, ink: ink) }
                    if !m.jointLines.isEmpty, scale * CGFloat(h.joints?.spacing ?? 0) > 6 {
                        ctx.setStrokeColor(ink.withAlphaComponent(0.55).cgColor); ctx.setLineWidth(0.7); ctx.setLineDash(phase: 0, lengths: [5, 3])
                        for (p, q) in m.jointLines { ctx.move(to: toView(p.plan)); ctx.addLine(to: toView(q.plan)) }
                        ctx.strokePath()
                    }
                    // Expansion joints: a heavier unbroken line, so they read apart from the control joints.
                    if !m.expansionLines.isEmpty, scale * CGFloat(h.expansionJoints?.spacing ?? 0) > 6 {
                        ctx.setStrokeColor(ink.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1.8); ctx.setLineDash(phase: 0, lengths: [])
                        for (p, q) in m.expansionLines { ctx.move(to: toView(p.plan)); ctx.addLine(to: toView(q.plan)) }
                        ctx.strokePath()
                    }
                    ctx.restoreGState()
                }
            }
            outline()
            ctx.setStrokeColor(edgeColor.cgColor)
            ctx.setLineWidth(selected ? 2 : 1)
            ctx.strokePath()
            guard let b = m.bounds, scale * CGFloat(max(b.width, 1)) > 90, scale * CGFloat(max(b.height, 1)) > 26 else { continue }
            // The label sits in the pavement: the middle of the ring unless an island is there.
            var c = PolygonGeometry.centroid(m.ring.map(\.plan)) ?? b.center
            if m.rings.dropFirst().contains(where: { PolygonGeometry.contains($0.map(\.plan), c) }), let t = m.triangles.max(by: { area(of: $0, in: m.vertices) < area(of: $1, in: m.vertices) }) {
                c = Point2D(x: (m.vertices[t.a].x + m.vertices[t.b].x + m.vertices[t.c].x) / 3, y: (m.vertices[t.a].y + m.vertices[t.b].y + m.vertices[t.c].y) / 3)
            }
            let title = NSAttributedString(string: h.name, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: ink.withAlphaComponent(0.85)])
            let detail = NSAttributedString(string: (h.section.surface?.label ?? "") + ", " + ReportDocument.thickness(h.section.totalThickness, project.linearUnit),
                                            attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: ink.withAlphaComponent(0.7)])
            let v = toView(c)
            title.draw(at: CGPoint(x: v.x - title.size().width / 2, y: v.y + 1))
            detail.draw(at: CGPoint(x: v.x - detail.size().width / 2, y: v.y - detail.size().height))
        }
    }

    private func area(of t: TinTriangle, in v: [Point3D]) -> Double {
        abs((v[t.b].x - v[t.a].x) * (v[t.c].y - v[t.a].y) - (v[t.b].y - v[t.a].y) * (v[t.c].x - v[t.a].x)) / 2
    }

    /// A paving material's hatch over a rectangle of the view (the caller clips it to the pavement): a
    /// pattern of the same density at every zoom, tied to the drawing so it does not swim when panning.
    /// Concrete is stipple with a few triangles, asphalt a dense stipple, pavers a herringbone, aggregate
    /// small stones, sand a light stipple, soil short strokes.
    private func drawPavingHatch(_ ctx: CGContext, _ material: PavingMaterial, in box: CGRect, ink: NSColor) {
        let tile: CGFloat = material == .asphalt ? 7 : (material == .pavers ? 9 : 12)
        guard box.width / tile * box.height / tile < 60_000 else { return }
        let origin = toView(.zero)
        let i0 = Int(((box.minX - origin.x) / tile).rounded(.down)), i1 = Int(((box.maxX - origin.x) / tile).rounded(.up))
        let j0 = Int(((box.minY - origin.y) / tile).rounded(.down)), j1 = Int(((box.maxY - origin.y) / tile).rounded(.up))
        // Two numbers from 0 to 1 for a cell, the same every time.
        func jitter(_ i: Int, _ j: Int, _ salt: UInt64) -> (CGFloat, CGFloat) {
            var x = UInt64(bitPattern: Int64(i)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(j)) &* 0xC2B2AE3D27D4EB4F ^ salt &* 0x165667B19E3779F9
            x ^= x >> 31; x = x &* 0x7FB5D329728EA185; x ^= x >> 27
            return (CGFloat(x & 0xFFFF) / 65535, CGFloat((x >> 16) & 0xFFFF) / 65535)
        }
        ctx.setFillColor(ink.withAlphaComponent(material == .asphalt ? 0.5 : 0.38).cgColor)
        ctx.setStrokeColor(ink.withAlphaComponent(0.4).cgColor)
        ctx.setLineWidth(0.6); ctx.setLineDash(phase: 0, lengths: [])
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        if material == .pavers {
            // Herringbone: pairs of bricks turned a quarter turn, cell by cell.
            for j in j0...j1 {
                for i in i0...i1 {
                    let x = origin.x + CGFloat(i) * tile, y = origin.y + CGFloat(j) * tile
                    if (i + j) & 1 == 0 { ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x + tile, y: y)); ctx.move(to: CGPoint(x: x, y: y + tile / 2)); ctx.addLine(to: CGPoint(x: x + tile, y: y + tile / 2)) }
                    else { ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x, y: y + tile)); ctx.move(to: CGPoint(x: x + tile / 2, y: y)); ctx.addLine(to: CGPoint(x: x + tile / 2, y: y + tile)) }
                }
            }
            ctx.strokePath()
            return
        }
        for j in j0...j1 {
            for i in i0...i1 {
                let x = origin.x + CGFloat(i) * tile, y = origin.y + CGFloat(j) * tile
                let (a, b) = jitter(i, j, 1), (c, d) = jitter(i, j, 2)
                switch material {
                case .concrete:
                    dot(x + a * tile, y + b * tile, 0.6); dot(x + c * tile, y + d * tile, 0.5)
                    if (i &* 7 &+ j &* 13) & 3 == 0 {
                        let px = x + d * tile, py = y + a * tile, s: CGFloat = 2.6
                        ctx.move(to: CGPoint(x: px, y: py + s)); ctx.addLine(to: CGPoint(x: px - s, y: py - s * 0.7)); ctx.addLine(to: CGPoint(x: px + s, y: py - s * 0.7)); ctx.closePath(); ctx.strokePath()
                    }
                case .asphalt:
                    dot(x + a * tile, y + b * tile, 0.55); dot(x + c * tile, y + d * tile, 0.55)
                case .aggregate:
                    let r = 1.3 + c * 1.4
                    ctx.strokeEllipse(in: CGRect(x: x + a * tile - r, y: y + b * tile - r, width: 2 * r, height: 2 * r * (0.7 + d * 0.3)))
                    dot(x + d * tile, y + c * tile, 0.5)
                case .sand:
                    dot(x + a * tile, y + b * tile, 0.5)
                case .soil:
                    let px = x + a * tile, py = y + b * tile
                    ctx.move(to: CGPoint(x: px, y: py)); ctx.addLine(to: CGPoint(x: px + 3.5, y: py + 3.5)); ctx.strokePath()
                default: break
                }
            }
        }
    }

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

    private func drawPipeNetwork(_ ctx: CGContext, _ n: PipeNetwork, selection: Selection?, project: Project? = nil) {
        guard let doc = document else { return }
        let proj = project ?? doc.project
        let netSelected = selection?.networkID == n.id
        let selectedRuns = Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .pipeRun(_, let id) = r { return id } else { return nil } })
        let selectedStructs = Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .structure(_, let id) = r { return id } else { return nil } })
        let base = NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1)
        for r in n.runs where r.points.count >= 2 {
            let t = proj.pipeCatalog.type(id: r.pipeTypeID)
            let color = t.map { theme.aci($0.color) } ?? base
            let sel = selectedRuns.contains(r.id) || { if case .pipe(_, let pid) = selection { return pid == r.id } else { return false } }()
            let outer = t?.outerDiameter ?? 0.3
            let half = CGFloat(outer / 2) * scale
            let stroke = sel ? NSColor.systemBlue : color
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(sel ? 2 : 1)
            let pts = r.points.map(\.plan)
            if half > 2 {
                // Drawn at its true outside width: two edges per segment plus a dashed centreline.
                for i in 1..<pts.count {
                    let d = (pts[i] - pts[i - 1]).normalized
                    let nrm = d.leftNormal * (outer / 2)
                    ctx.move(to: toView(pts[i - 1] + nrm)); ctx.addLine(to: toView(pts[i] + nrm))
                    ctx.move(to: toView(pts[i - 1] + nrm * -1)); ctx.addLine(to: toView(pts[i] + nrm * -1))
                }
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [6, 4]); ctx.setLineWidth(0.6)
                ctx.move(to: toView(pts[0])); for q in pts.dropFirst() { ctx.addLine(to: toView(q)) }
                ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            } else {
                ctx.move(to: toView(pts[0])); for q in pts.dropFirst() { ctx.addLine(to: toView(q)) }
                ctx.strokePath()
            }
            let slopes = r.slopes()
            for i in 1..<pts.count {
                let a = pts[i - 1], b = pts[i]
                let segPx = CGFloat(a.distance(to: b)) * scale
                guard segPx > 30 else { continue }
                let d = (b - a).normalized
                let mid = a.interpolated(to: b, t: 0.5)
                let v = toView(mid)
                let ax = CGFloat(d.dx), ay = CGFloat(d.dy)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: v.x - ax * 6 - ay * 4, y: v.y - ay * 6 + ax * 4)); ctx.addLine(to: CGPoint(x: v.x + ax * 6, y: v.y + ay * 6)); ctx.addLine(to: CGPoint(x: v.x - ax * 6 + ay * 4, y: v.y - ay * 6 - ax * 4))
                ctx.strokePath()
                if netSelected || sel || segPx > 120 {
                    let label = String(format: "%@ %@ %.2f%%", r.name, t?.sizeLabel ?? "", slopes[i - 1])
                    drawRotated(NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: stroke]), at: toView(mid + d.leftNormal * (outer / 2 + 8 / Double(scale))), angle: d.angle, color: stroke)
                }
            }
            if scale > 0.5 { for q in pts { let v = toView(q); ctx.strokeEllipse(in: CGRect(x: v.x - 2, y: v.y - 2, width: 4, height: 4)) } }
        }
        for s in n.structures {
            let t = proj.structureCatalog.type(id: s.structureTypeID)
            let sel = selectedStructs.contains(s.id) || { if case .structure(_, let sid) = selection { return sid == s.id } else { return false } }()
            let v = toView(s.location)
            let fp = t.map { proj.structureCatalog.footprint(of: $0) } ?? (length: 0.6, width: 0.6, round: true)
            let l = max(CGFloat(fp.length / 2) * scale, 3), w = max(CGFloat(fp.width / 2) * scale, 3)
            let stroke = sel ? NSColor.systemBlue : base
            ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(sel ? 2 : 1.2)
            ctx.setFillColor(theme.background.cgColor)
            ctx.saveGState()
            ctx.translateBy(x: v.x, y: v.y); ctx.rotate(by: CGFloat(s.rotation * .pi / 180))
            let rect = CGRect(x: -l, y: -w, width: 2 * l, height: 2 * w)
            if let t, !t.solids.isEmpty, t.parts.isEmpty, max(CGFloat(fp.length), CGFloat(fp.width)) * scale > 8 {
                // A catalog part with a shape of its own is drawn as that shape once it is big enough to make out.
                CatalogSolidDrawing.draw(t.solids, .fromAbove, in: ctx, scale: scale, fill: theme.background.cgColor, stroke: stroke.cgColor, lineWidth: sel ? 1.6 : 1)
            } else if fp.round || t?.category == .null { ctx.fillEllipse(in: rect); ctx.strokeEllipse(in: rect) } else {
                // The body is its largest part, where the catalog puts it and turned as the catalog turns it
                // (a headwall set square to its pipe), not the box around every part.
                let placed = (t?.parts ?? []).compactMap { pl in proj.structureCatalog.part(id: pl.partID).map { ($0, pl) } }
                if let (body, pl) = placed.max(by: { $0.0.footprint.length * $0.0.footprint.width < $1.0.footprint.length * $1.0.footprint.width }), pl.rotation != 0 || pl.offsetX != 0 || pl.offsetY != 0 {
                    let bl = max(CGFloat(body.footprint.length / 2) * scale, 3), bw = max(CGFloat(body.footprint.width / 2) * scale, 3)
                    ctx.saveGState()
                    ctx.translateBy(x: CGFloat(pl.offsetX) * scale, y: CGFloat(pl.offsetY) * scale); ctx.rotate(by: CGFloat(pl.rotation * .pi / 180))
                    let r = CGRect(x: -bl, y: -bw, width: 2 * bl, height: 2 * bw)
                    ctx.fill(r); ctx.stroke(r)
                    ctx.restoreGState()
                } else { ctx.fill(rect); ctx.stroke(rect) }
            }
            if let pl = t?.parts.first, let top = proj.structureCatalog.part(id: pl.partID), max(l, w) > 6 {
                let tl = CGFloat(top.footprint.length / 2) * scale, tw = CGFloat(top.footprint.width / 2) * scale
                let inner = CGRect(x: -tl, y: -tw, width: 2 * tl, height: 2 * tw)
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(pl.offsetX) * scale, y: CGFloat(pl.offsetY) * scale); ctx.rotate(by: CGFloat(pl.rotation * .pi / 180))
                ctx.setLineWidth(0.6)
                if top.shape.isRound { ctx.strokeEllipse(in: inner) }
                else {
                    ctx.stroke(inner)
                    if top.shape == .grate { for k in 1..<4 { let x = -tl + inner.width * CGFloat(k) / 4; ctx.move(to: CGPoint(x: x, y: -tw)); ctx.addLine(to: CGPoint(x: x, y: tw)) }; ctx.strokePath() }
                }
                ctx.restoreGState()
            }
            if max(l, w) > 6 {
                ctx.setLineWidth(1); ctx.move(to: CGPoint(x: l, y: 0)); ctx.addLine(to: CGPoint(x: l + 6, y: 0)); ctx.strokePath()
                // Inverts: green ticks for inlets, orange for outlets, at their angles.
                for port in t?.ports ?? [] {
                    let a = CGFloat(port.angle * .pi / 180)
                    let rr = max(l, w)
                    ctx.setStrokeColor((port.role == .inlet ? NSColor.systemGreen : NSColor.systemOrange).cgColor); ctx.setLineWidth(2)
                    ctx.move(to: CGPoint(x: cos(a) * rr, y: sin(a) * rr)); ctx.addLine(to: CGPoint(x: cos(a) * (rr + 5), y: sin(a) * (rr + 5))); ctx.strokePath()
                }
            }
            ctx.restoreGState()
            if netSelected || sel || scale > 1 {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: stroke]
                NSAttributedString(string: "\(s.name)\nrim \(String(format: "%.2f", s.rimElevation))", attributes: attrs).draw(at: CGPoint(x: v.x + max(l, w) + 3, y: v.y + 2))
            }
        }
    }

    private func drawScaleBar(_ ctx: CGContext, unit: LinearUnit) {
        let target = 120.0 / Double(scale)
        let len = niceStep(target)
        let px = CGFloat(len) * scale
        let origin = CGPoint(x: bounds.maxX - px - 20, y: 16)
        ctx.setStrokeColor(theme.foreground.cgColor); ctx.setLineWidth(2)
        ctx.move(to: origin); ctx.addLine(to: CGPoint(x: origin.x + px, y: origin.y)); ctx.strokePath()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: theme.foreground]
        let label = len >= 1 ? String(format: "%.0f %@", len, unit.abbreviation) : String(format: "%.2f %@", len, unit.abbreviation)
        NSAttributedString(string: label, attributes: attrs).draw(at: CGPoint(x: origin.x, y: origin.y + 4))
    }

    // MARK: Interaction

    /// Wheel zoom after AutoCAD: a mouse wheel always zooms, one fixed step per
    /// notch, and rolling it forward zooms in whatever the system's "natural"
    /// scrolling setting. Trackpads and the Magic Mouse send precise deltas;
    /// a two-finger scroll pans (or zooms, per the Trackpad Scroll preference
    /// in View ▸ Navigation), ⌘ flips that choice for one gesture, and pinch
    /// always zooms.
    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        var zooms = !precise || ThemeStore.shared.scrollWheel == .zoom
        if event.modifierFlags.contains(.command) { zooms.toggle() }
        if zooms {
            // Delta in device direction: positive when the wheel or fingers push away.
            let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            let factor: CGFloat
            if precise {
                factor = pow(1.004, event.scrollingDeltaY * flip)       // ≈1.5× over a 100 pt swipe
            } else {
                var notches = event.deltaY * flip
                if notches == 0 { notches = event.scrollingDeltaY * flip > 0 ? 1 : (event.scrollingDeltaY * flip < 0 ? -1 : 0) }
                factor = pow(1.25, max(-4, min(4, notches)))             // 25 % per notch, like ZOOMFACTOR 60
            }
            if factor != 1 { zoom(by: factor, at: convert(event.locationInWindow, from: nil)) }
        } else {
            let k: CGFloat = precise ? 1 : 10
            center = Point2D(x: center.x - event.scrollingDeltaX * k / scale, y: center.y + event.scrollingDeltaY * k / scale)
            viewMoved()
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
        viewMoved()
    }

    private var pickTolerance: Double { 8 / Double(scale) }

    /// The snapped and constrained point for a click or the cursor.
    private func inputPoint(for w: Point2D) -> Point2D {
        guard let eng = engine else { return w }
        if let s = currentSnap { return s.point }
        return eng.constrain(w)
    }

    // MARK: Choosing among the objects under a click

    /// The objects that lay under the last click, when there was more than one: listed beside the pointer,
    /// the one the click took first. Picking a row, or Tab, has the click take that one instead. It asks
    /// for nothing: the click has already selected, and the list goes when the mouse leaves it.
    struct PickChoices {
        enum Mode { case replace, toggle, command(remove: Bool) }
        var refs: [EntityRef]
        var labels: [String]
        var more: Int
        var current = 0
        var hover: Int?
        var anchor: CGPoint
        var world: Point2D
        var mode: Mode
        /// What was selected before the click, so another choice starts from there.
        var before: [EntityRef]
        /// The drawing as it was at the click: once it has changed (an undo, an erase) the list is stale.
        var generation = 0
    }
    private var offeredChoices: PickChoices?
    private(set) var pickChoices: PickChoices? {
        get { offeredChoices.flatMap { $0.generation == document?.projectGeneration ? $0 : nil } }
        set { offeredChoices = newValue }
    }
    private func offerChoices(_ found: [EntityRef], taken: Int = 0, at v: CGPoint, world w: Point2D, mode: PickChoices.Mode, before: [EntityRef]) {
        guard let doc = document, engine?.selectionCycling == true, found.count > 1 else { pickChoices = nil; return }
        let shown = Array(found.prefix(max(8, taken + 1)))
        pickChoices = PickChoices(refs: shown, labels: shown.map { CommandSupport.shortLabel($0, doc) }, more: found.count - shown.count, current: taken, anchor: v, world: w, mode: mode, before: before, generation: doc.projectGeneration)
        needsDisplay = true
    }

    /// A plain click with no command running takes `found[taken]`: alone, or with shift added to the
    /// selection or taken out of it. Where more lay under the click, they are offered beside the pointer.
    private func clickObjects(_ found: [EntityRef], taken: Int = 0, at v: CGPoint, world w: Point2D, shift: Bool) {
        guard let doc = document, found.indices.contains(taken) else { return }
        let hit = found[taken], before = doc.viewState.selectedRefs
        if shift {
            if doc.viewState.selectedRefs.contains(hit) { doc.viewState.selectedRefs.removeAll { $0 == hit } } else { doc.viewState.selectedRefs.append(hit) }
        } else {
            doc.viewState.selectedRefs = [hit]
        }
        doc.viewState.log(CommandSupport.describe(hit, doc))
        offerChoices(found, taken: taken, at: v, world: w, mode: shift ? .toggle : .replace, before: before)
    }

    private func pickBox(_ c: PickChoices) -> PickChoiceBox { PickChoiceBox(labels: c.labels, more: c.more, current: c.current, hover: c.hover, anchor: c.anchor) }
    private func pickChoiceLayout(_ c: PickChoices) -> (box: CGRect, rows: [CGRect]) { pickBox(c).layout(in: bounds) }

    /// Has the click that offered the list take row `i` instead.
    private func takeChoice(_ i: Int, close: Bool) {
        guard var c = pickChoices, c.refs.indices.contains(i), let doc = document, let eng = engine else { return }
        let ref = c.refs[i]
        switch c.mode {
        case .replace:
            doc.viewState.selectedRefs = [ref]
        case .toggle:
            var refs = c.before
            if refs.contains(ref) { refs.removeAll { $0 == ref } } else { refs.append(ref) }
            doc.viewState.selectedRefs = refs
        case .command(let remove):
            eng.pendingSelection = c.before
            eng.clickObject(ref, at: c.world, shift: remove)
        }
        if case .command = c.mode {} else { doc.viewState.log(CommandSupport.describe(ref, doc)) }
        c.current = i
        pickChoices = close ? nil : c
        needsDisplay = true
    }

    private func drawPickChoices(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard let c = pickChoices else { return }
        // The row under the mouse shows which object it is.
        if let h = c.hover, c.refs.indices.contains(h), let g = CommandSupport.ghost(c.refs[h], doc) {
            ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setLineWidth(3); ctx.setLineDash(phase: 0, lengths: [])
            switch g.geometry {
            case .point(let p):
                let v = toView(p); ctx.strokeEllipse(in: CGRect(x: v.x - 8, y: v.y - 8, width: 16, height: 16))
            case .text:
                if let b = g.bounds { let o = toView(Point2D(x: b.minX, y: b.minY)); ctx.stroke(CGRect(x: o.x, y: o.y, width: CGFloat(b.width) * scale, height: CGFloat(b.height) * scale)) }
            default:
                addEntityPath(ctx, g); ctx.strokePath()
            }
        }
        pickBox(c).draw(ctx, in: bounds)
    }

    /// For scripts: the list as it stands, row `i` taken as a click on it would, or only pointed at.
    var pickChoiceSummary: String {
        guard let c = pickChoices else { return "no list" }
        return pickBox(c).summary(in: bounds)
    }
    func scriptedChoose(_ i: Int, hoverOnly: Bool) {
        guard pickChoices != nil else { return }
        if hoverOnly { pickChoices?.hover = i; needsDisplay = true } else { takeChoice(i, close: true) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(event.locationInWindow, from: nil)
        guard let doc = document, let cmd = commands, let eng = engine else { return }
        let w = toWorld(v)
        let shift = event.modifierFlags.contains(.shift)
        eng.shiftDown = shift
        if let c = pickChoices {
            // A click on a row takes that object; anywhere else puts the list away and is a click like any other.
            let (box, rows) = pickChoiceLayout(c)
            if let i = rows.firstIndex(where: { $0.contains(v) }) { takeChoice(i, close: true); return }
            pickChoices = nil; needsDisplay = true
            if box.contains(v) { return }
        }
        if event.modifierFlags.contains(.option) { panStart = v; panStartCenter = center; return }
        switch doc.viewState.tool {
        case .alignmentLayout(let id):
            if event.clickCount == 2 { cmd.finishLayout(); return }
            cmd.addPI(to: id, at: inputPoint(for: w))
        case .parcelLayout(let sid, let pid):
            if event.clickCount == 2 { cmd.finishLayout(); return }
            cmd.addParcelVertex(siteID: sid, parcelID: pid, at: inputPoint(for: w))
        case .featureLineLayout(let sid, let lid, let surf):
            if event.clickCount == 2 { cmd.finishLayout(close: shift); return }
            cmd.addFeatureLineVertex(siteID: sid, lineID: lid, surfaceID: surf, at: inputPoint(for: w))
        case .inquiry:
            var msg = String(format: "Inquiry: E %.3f N %.3f", w.easting, w.northing)
            if let (z, s) = doc.elevation(at: w) { msg += String(format: "  Z %.3f (%@)", z, s.name) }
            if let aid = doc.contextAlignmentID, let g = doc.geometry(for: aid), let so = g.stationOffset(of: w) {
                msg += "  " + StationFormatter(unit: doc.project.linearUnit).string(for: so.station) + String(format: " off %+.3f", so.offset)
            }
            for site in doc.project.sites { for p in site.parcels where p.contains(w) { msg += "  in \(p.name)" } }
            doc.viewState.log(msg)
        case .select:
            if let pr = eng.currentPrompt {
                switch pr.kind {
                case .point, .distance, .angle:
                    // A snap onto something with a height gives the point that height.
                    eng.clickPoint(inputPoint(for: w), elevation: eng.snapFlat ? nil : currentSnap?.elevation, otherElevations: currentSnap?.otherElevations ?? [])
                case .pick:
                    eng.clickObject(CommandSupport.hit(at: w, tolerance: pickTolerance, doc), at: w, shift: shift)
                case .selection:
                    let found = CommandSupport.hits(at: w, tolerance: pickTolerance, doc)
                    if let hit = found.first {
                        let before = eng.pendingSelection
                        eng.clickObject(hit, at: w, shift: shift)
                        offerChoices(found, at: v, world: w, mode: .command(remove: shift), before: before)
                    } else { selectionDragStart = v; selectionDragCurrent = v }
                case .region(let polygon):
                    if polygon {
                        if event.clickCount == 2 { finishRegionPolygon(shift: shift) } else { regionPoints.append(inputPoint(for: w)) }
                    } else { selectionDragStart = v; selectionDragCurrent = v; regionDrag = true }
                    needsDisplay = true
                default:
                    break
                }
                return
            }
            // A grip armed from its menu completes on this click.
            if gripSticky, let g = hotGrip {
                var mode = g; mode.kind = hotKind
                let target = gripCurrent ?? w
                let z = gripCurrent != nil && !eng.snapFlat ? currentSnap?.elevation : nil
                gripSticky = false; hotGrip = nil; gripCurrent = nil; currentSnap = nil
                commitGrip(mode, to: target, elevation: z)
                needsDisplay = true
                return
            }
            // Double-click a block reference: edit its attributes (or the block itself).
            if event.clickCount == 2, let hit = CommandSupport.hit(at: w, tolerance: pickTolerance, doc), let id = hit.drawingID, let e = doc.entity(id), let bid = e.geometry.blockID {
                doc.viewState.selectedRefs = [hit]
                if doc.project.block(id: bid)?.attributes.isEmpty == false { cmd.present(.editAttributes(id)) } else { cmd.beginBlockEdit(bid) }
                return
            }
            // Double-click the paving of a hardscape (not a line on it): its dialog.
            if event.clickCount == 2, CommandSupport.hit(at: w, tolerance: pickTolerance, doc) == nil, grip(at: v, doc) == nil, let id = hardscape(at: w) {
                doc.viewState.selectedRefs = []
                doc.viewState.selection = .hardscape(id)
                cmd.present(.hardscape(HardscapeDraft(id: id)))
                return
            }
            // Idle: the crop box's grips, object grips, object selection, window selection.
            if let h = cropHandle(at: v, doc) { cropGrip = h; return }
            if let g = grip(at: v, doc) {
                // One of several gathered grips, pressed without shift: the drag stretches them all. Any
                // other grip is on its own, and lets the gathered ones go.
                let live = liveGathered(doc)
                let mine = live.first { $0.point == g.point }
                if !shift, let mine, live.count > 1 { hotGrip = mine; hotKind = mine.kind; gripCurrent = mine.point; stretchingGathered = true; return }
                if !shift, !event.modifierFlags.contains(.command) { gatheredGrips = [] }
                hotGrip = g; hotKind = g.kind; gripCurrent = g.point; return
            }
            // The outline of a crop box that is not being edited: its grips come out.
            if !shift, let box = cropOutline(at: v, doc) { doc.commands.pickCropBox(box); needsDisplay = true; return }
            // The object the click means: a point or a structure before a line passing over it. Where there
            // is more than one, the others are offered beside the pointer.
            // Shift or ⌘ adds the object to the selection, or takes it out when it is in it already.
            let found = CommandSupport.hits(at: w, tolerance: pickTolerance, doc)
            if !found.isEmpty { clickObjects(found, at: v, world: w, shift: shift || event.modifierFlags.contains(.command)); return }
            selectionDragStart = v; selectionDragCurrent = v
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let eng = engine, let doc = document else { return }
        if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.control) {
            // AutoCAD's object snap override menu: one-shot snap for the next point.
            let menu = NSMenu(title: "Object Snap Override")
            for m in OsnapMode.allCases {
                let item = menu.addItem(withTitle: m.rawValue, action: #selector(menuSnapOverride(_:)), keyEquivalent: "")
                item.representedObject = m.rawValue
                item.state = eng.snapOverride == m ? .on : .off
                item.target = self
            }
            menu.addItem(.separator())
            let none = menu.addItem(withTitle: "None (no snap for the next point)", action: #selector(menuSnapOverride(_:)), keyEquivalent: ""); none.representedObject = "NONE"; none.target = self
            let on = menu.addItem(withTitle: eng.osnapEnabled ? "Object Snap Off (F3)" : "Object Snap On (F3)", action: #selector(menuToggleOsnap), keyEquivalent: ""); on.target = self
            let settings = menu.addItem(withTitle: "Object Snap Settings…", action: #selector(menuSnapSettings), keyEquivalent: ""); settings.target = self
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        if let pr = eng.currentPrompt, case .region = pr.kind, regionPoints.count >= 3 { finishRegionPolygon(shift: false); return }
        if eng.isActive || !eng.inputText.isEmpty { eng.enter(); return }
        let v = convert(event.locationInWindow, from: nil)
        if let g = grip(at: v, doc) {
            let menu = NSMenu(title: "Grip")
            for (i, k) in gripOptions(g, doc).enumerated() {
                let item = menu.addItem(withTitle: Grip.label(k), action: #selector(menuGripMode(_:)), keyEquivalent: "")
                item.representedObject = i; item.target = self
            }
            pendingMenuGrip = g
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        let menu = NSMenu()
        if let last = eng.recent.first { menu.addItem(withTitle: "Repeat \(last)", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = last }
        if !eng.recent.isEmpty {
            let recent = NSMenu()
            for n in eng.recent { recent.addItem(withTitle: n, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n }
            let item = NSMenuItem(title: "Recent Input", action: nil, keyEquivalent: "")
            menu.addItem(item); menu.setSubmenu(recent, for: item)
        }
        menu.addItem(.separator())
        let sel = doc.viewState.selectedRefs
        // Isolate (AutoCAD's context menu): hide / isolate the selection, end isolation.
        let isolate = NSMenu()
        if !sel.isEmpty {
            isolate.addItem(withTitle: "Isolate Objects", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "ISOLATEOBJECTS"
            isolate.addItem(withTitle: "Hide Objects", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "HIDEOBJECTS"
        }
        let unhide = isolate.addItem(withTitle: doc.viewState.hiddenRefs.isEmpty ? "End Object Isolation" : "End Object Isolation (\(doc.viewState.hiddenRefs.count) hidden)", action: #selector(menuRun(_:)), keyEquivalent: "")
        unhide.representedObject = "UNISOLATEOBJECTS"; unhide.isEnabled = !doc.viewState.hiddenRefs.isEmpty
        let isoItem = NSMenuItem(title: "Isolate", action: nil, keyEquivalent: "")
        menu.addItem(isoItem); menu.setSubmenu(isolate, for: isoItem)
        if !sel.isEmpty {
            let order = NSMenu()
            for (t, n) in [("Bring to Front", "BRINGTOFRONT"), ("Send to Back", "SENDTOBACK"), ("Bring Above Objects…", "DRAWORDER A"), ("Send Under Objects…", "DRAWORDER U")] {
                order.addItem(withTitle: t, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n
            }
            let orderItem = NSMenuItem(title: "Draw Order", action: nil, keyEquivalent: "")
            menu.addItem(orderItem); menu.setSubmenu(order, for: orderItem)
        }
        if let cid = sel.compactMap({ r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }).first, let c = doc.project.pointCloud(id: cid) {
            let pc = NSMenu()
            for f in PointCloudStyle.ClassFilter.allCases where f != .custom {
                let it = pc.addItem(withTitle: f.rawValue, action: #selector(menuCloudFilter(_:)), keyEquivalent: "")
                it.representedObject = f.rawValue; it.state = c.style.classFilter == f ? .on : .off
            }
            if c.style.classFilter == .custom { let it = pc.addItem(withTitle: "Custom (style sheet)", action: nil, keyEquivalent: ""); it.state = .on }
            pc.addItem(.separator())
            for (t, n) in [("Classify Region…", "POINTCLOUDCLASSIFY"), ("Crop…", "POINTCLOUDCROP"), ("Style…", "POINTCLOUDSTYLE"), ("Quick Profile", "CREATEQUICKPROFILE")] {
                pc.addItem(withTitle: t, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n
            }
            let pcItem = NSMenuItem(title: "Point Cloud", action: nil, keyEquivalent: "")
            menu.addItem(pcItem); menu.setSubmenu(pc, for: pcItem)
        }
        if !doc.project.pointClouds.isEmpty {
            let it = menu.addItem(withTitle: "Select Points…", action: #selector(menuRun(_:)), keyEquivalent: ""); it.representedObject = "POINTCLOUDSELECT"; it.target = self
            if !doc.viewState.cloudSelection.isEmpty {
                let pts = NSMenu()
                for (t, n) in [("Delete Points", "POINTCLOUDDELETEPOINTS"), ("Keep Only These Points", "POINTCLOUDKEEPPOINTS"), ("Points to Layer…", "POINTCLOUDPOINTSTOLAYER"), ("Split to New Cloud…", "POINTCLOUDSPLITPOINTS"), ("Classify Points…", "POINTCLOUDCLASSIFYSELECTION"), ("Deselect Points", "POINTCLOUDDESELECT")] {
                    pts.addItem(withTitle: t, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n
                }
                let ptsItem = NSMenuItem(title: "Selected Points", action: nil, keyEquivalent: "")
                menu.addItem(ptsItem); menu.setSubmenu(pts, for: ptsItem)
            }
        }
        menu.addItem(.separator())
        if !doc.viewState.selectedRefs.isEmpty {
            for n in ["ERASE", "MOVE", "COPY", "ROTATE", "SCALE", "MIRROR", "LIST"] { menu.addItem(withTitle: n.capitalized, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n }
            if sel.contains(where: { r in if case .drawing = r { return true }; if case .featureLine = r { return true }; if case .alignment = r { return true }; return false }) {
                menu.addItem(withTitle: "Quick Profile Along Object", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "CREATEQUICKPROFILE"
            }
            menu.addItem(.separator())
            if let cmd = commands, !cmd.definitionFromSelection().isEmpty {
                menu.addItem(withTitle: "Create Surface from Selection…", action: #selector(menuCreateSurface), keyEquivalent: "")
                if !doc.project.surfaces.isEmpty {
                    let sub = NSMenu()
                    for surf in doc.project.surfaces { let it = sub.addItem(withTitle: surf.name, action: #selector(menuAddToSurface(_:)), keyEquivalent: ""); it.representedObject = surf.id.uuidString; it.target = self }
                    let item = NSMenuItem(title: "Add Selection to Surface", action: nil, keyEquivalent: "")
                    menu.addItem(item); menu.setSubmenu(sub, for: item)
                }
                menu.addItem(withTitle: "Create Points from Objects", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "POINTSFROMENTITIES"
                menu.addItem(withTitle: "Stakeout…", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "STAKEOUT"
                menu.addItem(.separator())
            }
            if let cmd = commands, case let n = cmd.selectedPointNumbers.count, n > 0 {
                // Survey points in the selection: a point group of them, or into one there is.
                menu.addItem(withTitle: n == 1 ? "Create Point Group from this Point…" : "Create Point Group from \(n) Points…", action: #selector(menuCreatePointGroup), keyEquivalent: "")
                let sub = NSMenu()
                for g in cmd.pointGroupsToAddTo { let it = sub.addItem(withTitle: g.name, action: #selector(menuAddToPointGroup(_:)), keyEquivalent: ""); it.representedObject = g.id.uuidString; it.target = self }
                if sub.items.isEmpty { sub.addItem(withTitle: "No point groups yet", action: nil, keyEquivalent: "") }
                let item = NSMenuItem(title: n == 1 ? "Add to Point Group" : "Add \(n) Points to Point Group", action: nil, keyEquivalent: "")
                menu.addItem(item); menu.setSubmenu(sub, for: item)
                let holding = cmd.pointGroupsToRemoveFrom
                if !holding.isEmpty {
                    let out = NSMenu()
                    for g in holding { let it = out.addItem(withTitle: g.name, action: #selector(menuRemoveFromPointGroup(_:)), keyEquivalent: ""); it.representedObject = g.id.uuidString; it.target = self }
                    let outItem = NSMenuItem(title: n == 1 ? "Remove from Point Group" : "Remove \(n) Points from Point Group", action: nil, keyEquivalent: "")
                    menu.addItem(outItem); menu.setSubmenu(out, for: outItem)
                }
                menu.addItem(.separator())
            }
            menu.addItem(withTitle: "Deselect All", action: #selector(menuDeselect), keyEquivalent: "")
        } else {
            for n in ["LINE", "PLINE", "CIRCLE", "ARC", "RECTANG", "TEXT"] { menu.addItem(withTitle: n.capitalized, action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = n }
            if !doc.project.surfaces.isEmpty || !doc.project.pointClouds.isEmpty {
                menu.addItem(withTitle: "Quick Profile…", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "CREATEQUICKPROFILE"
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Add This View to a Sheet", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "PLANTOSHEET"
        menu.addItem(withTitle: "Add a Window to a Sheet…", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "PLANWINDOWTOSHEET"
        menu.addItem(withTitle: "Zoom Extents", action: #selector(menuRun(_:)), keyEquivalent: "").representedObject = "ZOOM"
        for item in menu.items { item.target = self }
        for sub in [isolate] + menu.items.compactMap(\.submenu) { for item in sub.items where item.action == #selector(menuRun(_:)) || item.action == #selector(menuCloudFilter(_:)) { item.target = self } }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuRun(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let eng = engine else { return }
        if name == "ZOOM" { document?.viewState.requestZoom(.extents); return }
        // "DRAWORDER A": run the command, then feed the option keyword.
        let parts = name.split(separator: " ")
        eng.run(String(parts[0]))
        if parts.count > 1 { eng.inputText = String(parts[1]); eng.submit() }
    }

    @objc private func menuCloudFilter(_ sender: NSMenuItem) {
        guard let doc = document, let raw = sender.representedObject as? String, let f = PointCloudStyle.ClassFilter(rawValue: raw) else { return }
        for r in doc.viewState.selectedRefs { if case .pointCloud(let id) = r { doc.commands.setPointCloudClassFilter(id, f) } }
    }

    @objc private func menuDeselect() { document?.viewState.selectedRefs = [] }

    private var pendingMenuGrip: Grip?
    @objc private func menuGripMode(_ sender: NSMenuItem) {
        guard let g = pendingMenuGrip, let doc = document, let i = sender.representedObject as? Int else { return }
        let opts = gripOptions(g, doc)
        guard i < opts.count else { return }
        var mode = g; mode.kind = opts[i]
        if mode.isImmediate { commitGrip(mode, to: g.point); needsDisplay = true; return }
        hotGrip = g; hotKind = opts[i]; gripCurrent = g.point; gripSticky = true
        engine?.log("<Grip: \(Grip.label(opts[i])) — move the cursor and click, Esc cancels>")
        needsDisplay = true
    }
    @objc private func menuCreateSurface() { commands?.present(.createSurface) }
    @objc private func menuCreatePointGroup() { commands?.present(.createPointGroup) }
    @objc private func menuAddToPointGroup(_ sender: NSMenuItem) {
        guard let cmd = commands, let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        cmd.addSelectedPoints(toGroup: id)
    }
    @objc private func menuRemoveFromPointGroup(_ sender: NSMenuItem) {
        guard let cmd = commands, let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        cmd.removeSelectedPoints(fromGroup: id)
    }
    /// For scripts: the titles of the right-click menu's entries about point groups, as they would read now.
    var pointGroupMenuSummary: String {
        guard let cmd = commands else { return "" }
        let n = cmd.selectedPointNumbers.count
        return n == 0 ? "no point group entries" : "Create Point Group from \(n == 1 ? "this Point" : "\(n) Points")… | Add \(n == 1 ? "" : "\(n) Points ")to Point Group ▸ " + cmd.pointGroupsToAddTo.map(\.name).joined(separator: ", ")
            + (cmd.pointGroupsToRemoveFrom.isEmpty ? "" : " | Remove \(n == 1 ? "" : "\(n) Points ")from Point Group ▸ " + cmd.pointGroupsToRemoveFrom.map(\.name).joined(separator: ", "))
    }
    @objc private func menuAddToSurface(_ sender: NSMenuItem) {
        guard let cmd = commands, let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        cmd.addToSurface(id, items: cmd.definitionFromSelection())
    }

    @objc private func menuSnapOverride(_ sender: NSMenuItem) {
        guard let eng = engine, let raw = sender.representedObject as? String else { return }
        if raw == "NONE" { eng.snapOverride = nil; eng.osnapSuppressedOnce = true; eng.log("<Object snap off for the next point>") }
        else if let m = OsnapMode(rawValue: raw) { eng.snapOverride = m; eng.osnapSuppressedOnce = false; eng.log("<\(m.rawValue) snap override for the next point>") }
        if let w = mouseWorld { updateSnap(at: w, base: eng.currentBase ?? eng.lastPoint); eng.cursor = inputPoint(for: w) }
        needsDisplay = true
    }

    @objc private func menuToggleOsnap() { engine?.osnapEnabled.toggle(); needsDisplay = true }
    @objc private func menuSnapSettings() { commands?.present(.draftingSettings) }

    override func otherMouseDown(with event: NSEvent) { panStart = convert(event.locationInWindow, from: nil); panStartCenter = center }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { panStart = nil }

    /// A drag moves the view (drawn again at its new place), a selection window or a grip (drawn over it).
    override func mouseDragged(with event: NSEvent) { cursorOnly { trackDrag(event) } }

    private func trackDrag(_ event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        if let start = panStart {
            center = Point2D(x: panStartCenter.x - (v.x - start.x) / scale, y: panStartCenter.y - (v.y - start.y) / scale)
            viewMoved()
            return
        }
        if selectionDragStart != nil { selectionDragCurrent = v; needsDisplay = true; return }
        if let h = cropGrip { dragCropBox(h, to: toWorld(v)); return }
        if hotGrip != nil {
            let w = toWorld(v)
            updateSnap(at: w, base: hotGrip?.point)
            gripCurrent = currentSnap?.point ?? (engine?.orthoMode == true ? orthoConstrained(w, base: hotGrip!.point) : w)
            mouseWorld = w
            document?.viewState.cursorWorld = gripCurrent
            needsDisplay = true
        }
    }

    private func orthoConstrained(_ p: Point2D, base b: Point2D) -> Point2D {
        let v = p - b
        return abs(v.dx) >= abs(v.dy) ? Point2D(x: p.x, y: b.y) : Point2D(x: b.x, y: p.y)
    }

    override func mouseUp(with event: NSEvent) {
        guard let doc = document, let eng = engine else { return }
        let v = convert(event.locationInWindow, from: nil)
        if panStart != nil { panStart = nil; return }
        if cropGrip != nil { cropGrip = nil; if let box = doc.viewState.cropBoxDraft { doc.commands.commitCropBox(box) }; needsDisplay = true; return }
        if gripSticky { return }
        if let g = hotGrip, stretchingGathered {
            hotGrip = nil; stretchingGathered = false
            // Let go where it was pressed, the gathered grips stay gathered.
            if let cur = gripCurrent, cur.distance(to: g.point) > 1e-9 {
                let live = liveGathered(doc)
                gatheredGrips = []
                commitGrips(live, by: cur - g.point, base: g, elevation: eng.snapFlat ? nil : currentSnap?.elevation)
            }
            gripCurrent = nil; currentSnap = nil; needsDisplay = true
            return
        }
        if let g = hotGrip {
            hotGrip = nil
            var mode = g; mode.kind = hotKind
            if let cur = gripCurrent, cur.distance(to: g.point) > 1e-9 || mode.isImmediate { gatheredGrips = []; commitGrip(mode, to: cur, elevation: eng.snapFlat ? nil : currentSnap?.elevation) }
            else {
                // A grip clicked and let go where it was moves nothing: the click is for the object it would
                // have taken had the grip not been there, when that one is not selected yet (the survey point
                // a selected line ends on).
                let v = convert(event.locationInWindow, from: nil), w = toWorld(v)
                let found = CommandSupport.hits(at: w, tolerance: pickTolerance, doc)
                let toggles = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
                // Shift on a grip gathers it for a stretch of several, unless a survey point or a structure is
                // what the click means (they come first, as in picking: shift puts one in the selection or
                // takes it out).
                let spot: Bool = { if case .cogoPoint = found.first { return true }; if case .structure = found.first { return true }; return false }()
                if event.clickCount != 1 {
                } else if event.modifierFlags.contains(.shift), !spot, toggleGathered(at: v, doc) {
                } else if toggles {
                    // Shift or ⌘ on a selected object's grip (a survey point is all grip): out of the selection
                    // it goes, or in comes the unselected object lying there.
                    if !found.isEmpty { clickObjects(found, at: v, world: w, shift: true) }
                    else { doc.viewState.selectedRefs.removeAll { $0 == g.ref } }
                } else if let first = found.first, !doc.viewState.selectedRefs.contains(first) {
                    clickObjects(found, at: v, world: w, shift: false)
                } else if let i = found.firstIndex(where: { doc.viewState.selectedRefs.contains($0) }) {
                    // It is the selected one already: the others under it are offered again.
                    offerChoices(found, taken: i, at: v, world: w, mode: .replace, before: doc.viewState.selectedRefs)
                }
            }
            gripCurrent = nil
            currentSnap = nil
            needsDisplay = true
            return
        }
        if let start = selectionDragStart {
            selectionDragStart = nil; selectionDragCurrent = nil
            let shift = event.modifierFlags.contains(.shift)
            if regionDrag {
                // A window for a region prompt: a vertical prism over the rectangle (⇧ subtracts).
                regionDrag = false
                if hypot(v.x - start.x, v.y - start.y) >= 3 {
                    let a = toWorld(start), b = toWorld(v)
                    eng.submitRegion(PointCloudVolume.prism([a, Point2D(x: b.x, y: a.y), b, Point2D(x: a.x, y: b.y)], subtract: shift))
                }
                needsDisplay = true
                return
            }
            if hypot(v.x - start.x, v.y - start.y) < 3 {
                // Plain click on empty space.
                if eng.currentPrompt == nil {
                    if !shift {
                        doc.commands.endCropBox()   // a click off a selected crop box lets it go
                        doc.viewState.selectedRefs = []
                        select(at: v)  // surfaces, pipes, corridors, gradings
                    }
                }
                needsDisplay = true
                return
            }
            let a = toWorld(start), b = toWorld(v)
            let rect = Bounds2D(points: [a, b])!
            let crossing = v.x < start.x
            let refs = CommandSupport.refs(in: rect, crossing: crossing, doc)
            eng.lastSelectionWindow = rect
            if let pr = eng.currentPrompt, case .selection = pr.kind {
                eng.addToSelection(refs, remove: shift)
            } else {
                if shift { for r in refs where !doc.viewState.selectedRefs.contains(r) { doc.viewState.selectedRefs.append(r) } }
                else { doc.viewState.selectedRefs = refs }
                doc.viewState.log("\(refs.count) object(s) selected (\(crossing ? "crossing" : "window")).")
            }
            needsDisplay = true
        }
    }

    private func updateSnap(at w: Point2D, base: Point2D?) {
        guard let doc = document, let eng = engine else { currentSnap = nil; return }
        if let o = eng.snapOverride {
            // Override: only that mode, with a generous aperture, even when running snaps are off.
            currentSnap = CommandSupport.snap(near: w, tolerance: 18 / Double(scale), modes: [o], base: base, doc)
            return
        }
        guard eng.osnapEnabled, !eng.osnapSuppressedOnce else { currentSnap = nil; return }
        currentSnap = CommandSupport.snap(near: w, tolerance: 10 / Double(scale), modes: eng.osnapModes, base: base, doc)
    }

    /// Moving the mouse changes only what is drawn over the drawing: the crosshair, snaps, a rubber band.
    override func mouseMoved(with event: NSEvent) { cursorOnly { trackMouse(event) } }

    private func trackMouse(_ event: NSEvent) {
        if let c = pickChoices {
            // Over the list: the row under the mouse, and its object lit in the drawing. Well away from it
            // and from where the click was: the list goes.
            let at = convert(event.locationInWindow, from: nil)
            let (box, rows) = pickChoiceLayout(c)
            let row = rows.firstIndex { $0.contains(at) }
            if row != c.hover { pickChoices?.hover = row; needsDisplay = true }
            if !box.insetBy(dx: -70, dy: -70).contains(at), hypot(at.x - c.anchor.x, at.y - c.anchor.y) > 70 { pickChoices = nil; needsDisplay = true }
            if box.contains(at) { return }
        }
        if let doc = document {
            let v0 = convert(event.locationInWindow, from: nil)
            if gripSticky, hotGrip != nil {
                let w0 = toWorld(v0)
                updateSnap(at: w0, base: hotGrip?.point)
                gripCurrent = currentSnap?.point ?? (engine?.orthoMode == true ? orthoConstrained(w0, base: hotGrip!.point) : w0)
                mouseWorld = w0
                doc.viewState.cursorWorld = gripCurrent
                needsDisplay = true
                return
            }
            let h = engine?.isActive == true ? nil : grip(at: v0, doc)
            if h != hoverGrip { hoverGrip = h; needsDisplay = true }
        }
        let v = convert(event.locationInWindow, from: nil)
        let w = toWorld(v)
        mouseWorld = w
        guard let doc = document, let eng = engine else { return }
        eng.viewPickTolerance = pickTolerance
        var wantsSnap = doc.viewState.tool.isLayout
        if let pr = eng.currentPrompt { switch pr.kind { case .point, .distance, .angle: wantsSnap = true; default: wantsSnap = false } }
        if wantsSnap {
            updateSnap(at: w, base: eng.currentBase ?? eng.lastPoint)
            eng.cursor = inputPoint(for: w)
        } else {
            currentSnap = nil
            eng.cursor = w
        }
        doc.viewState.cursorWorld = eng.cursor
        if eng.isActive || wantsSnap || doc.viewState.tool.isLayout { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        cursorOnly {
            document?.viewState.cursorWorld = nil
            mouseWorld = nil
            currentSnap = nil
            needsDisplay = true
        }
    }

    private var controlWasDown = false
    override func flagsChanged(with event: NSEvent) {
        let down = event.modifierFlags.contains(.control)
        if down, !controlWasDown, !stretchingGathered, let g = hotGrip, let doc = document {
            let opts = gripOptions(g, doc)
            if opts.count > 1, let i = opts.firstIndex(of: hotKind) {
                hotKind = opts[(i + 1) % opts.count]
                engine?.log("<Grip: \(Grip.label(hotKind))>")
                needsDisplay = true
            }
        }
        controlWasDown = down
        super.flagsChanged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let doc = document, let cmd = commands, let eng = engine else { return }
        if doc.viewState.tool.isLayout {
            switch event.keyCode {
            case 36, 76: cmd.finishLayout(close: event.modifierFlags.contains(.shift))
            case 53: cmd.cancelLayout()
            case 51, 117: cmd.undoLastLayoutStep()
            default: super.keyDown(with: event)
            }
            return
        }
        if let pr = eng.currentPrompt, case .region = pr.kind {
            if !regionPoints.isEmpty {
                // A region polygon in progress: Return finishes it, Escape drops it, Backspace undoes a corner.
                switch event.keyCode {
                case 36, 76: finishRegionPolygon(shift: event.modifierFlags.contains(.shift)); return
                case 53: regionPoints = []; needsDisplay = true; return
                case 51: regionPoints.removeLast(); needsDisplay = true; return
                default: break
                }
            } else if event.keyCode == 117 || (event.keyCode == 51 && eng.inputText.isEmpty), !doc.viewState.cloudSelection.isEmpty {
                // Delete / Backspace: delete the selected points and keep selecting.
                eng.inputText = "X"; eng.submit(); return
            }
        }
        if let c = pickChoices {
            // Tab steps to the next object under the click; Escape puts the list away and nothing else;
            // any other key puts it away and does what it does.
            if event.keyCode == 48 { takeChoice((c.current + (event.modifierFlags.contains(.shift) ? c.refs.count - 1 : 1)) % c.refs.count, close: false); return }
            pickChoices = nil; needsDisplay = true
            if event.keyCode == 53 { return }
        }
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            eng.enter()
        case 53:  // Escape
            if cropGrip != nil { cropGrip = nil; doc.viewState.cropBoxDraft = nil }   // the drag is dropped: the box is as it was
            else if hotGrip != nil { hotGrip = nil; gripSticky = false; stretchingGathered = false; gripCurrent = nil; currentSnap = nil }
            else if !eng.isActive, eng.inputText.isEmpty, !liveGathered(doc).isEmpty { gatheredGrips = []; eng.log("<No grips gathered>") }   // the grips go first, the selection stays
            else if eng.isActive || !eng.inputText.isEmpty { eng.cancel() } else { doc.commands.endCropBox(); doc.viewState.selectedRefs = []; doc.viewState.selection = nil; doc.viewState.cloudSelection = PointCloudVolume(); doc.viewState.tool = .select; if !doc.viewState.measure3D.isEmpty { doc.viewState.measure3D = [] } }
        case 51:  // Backspace
            if !eng.inputText.isEmpty { eng.inputText.removeLast() }
            else if !eng.isActive, doc.viewState.activeCropBox != nil { doc.commands.deleteCropBox(); needsDisplay = true }
            else if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") }
            else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 117:  // Forward delete
            if !eng.isActive, doc.viewState.activeCropBox != nil { doc.commands.deleteCropBox(); needsDisplay = true }
            else if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") }
            else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 99:  // F3
            eng.osnapEnabled.toggle(); eng.log("<Osnap \(eng.osnapEnabled ? "on" : "off")>")
        case 100:  // F8
            eng.orthoMode.toggle(); eng.log("<Ortho \(eng.orthoMode ? "on" : "off")>")
        case 111:  // F12
            eng.dynamicInput.toggle(); eng.log("<Dynamic input \(eng.dynamicInput ? "on" : "off")>")
        case 49:  // Space: Enter, except while typing text.
            if case .text = eng.currentPrompt?.kind { eng.inputText += " " } else if eng.inputText.isEmpty { eng.enter() } else { eng.submit() }
        default:
            if let chars = event.characters, !chars.isEmpty, !event.modifierFlags.contains(.command), chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) {
                eng.inputText += chars
            } else {
                super.keyDown(with: event)
            }
        }
        needsDisplay = true
    }

    /// Legacy hit testing for objects that are not CAD-selectable (surfaces,
    /// pipes, corridors, grading groups).
    private func select(at v: CGPoint) {
        guard let doc = document else { return }
        let w = toWorld(v)
        let tol = 8 / Double(scale)
        let vs = doc.viewState
        var best: (Double, Selection)? = nil
        func consider(_ d: Double, _ s: Selection) { if d < tol, best == nil || d < best!.0 { best = (d, s) } }
        if best == nil, vs.showFeatureLines {
            for site in doc.project.sites {
                for g in site.gradingGroups {
                    let m = doc.cache.gradingModel(for: g, site: site, project: doc.project)
                    for gm in m.gradings { consider(PolygonGeometry.distance(from: w, toPolyline: gm.daylight.map(\.plan), closed: gm.closed), .gradingGroup(site: site.id, group: g.id)) }
                }
            }
        }
        if best == nil, vs.showCorridors {
            for c in doc.project.corridors where !doc.project.isHidden(c.id) {
                let m = doc.cache.corridorModel(for: c, project: doc.project)
                for fl in m.featureLines where fl.code != "Crown" { consider(PolygonGeometry.distance(from: w, toPolyline: fl.points.map(\.plan), closed: false), .corridor(c.id)) }
            }
        }
        // A click on the paving of a hardscape picks it, as the Prospector and the 3D view do; with the
        // hardscape switched off, the surface of it that is on. Clicking the same paving again goes on to the
        // next: the hardscape, then its finish surface, finish grade and subgrade, and round again.
        if best == nil {
            let stack = pavingStack(at: w)
            if let now = vs.selection, let i = stack.firstIndex(of: now), stack.count > 1 { best = (0, stack[(i + 1) % stack.count]) }
            else if let first = stack.first { best = (0, first) }
        }
        if best == nil, vs.showParcels {
            var smallest: (Double, Selection)? = nil
            for site in doc.project.sites {
                for p in site.parcels where p.contains(w) {
                    if smallest == nil || p.area < smallest!.0 { smallest = (p.area, .parcel(site: site.id, parcel: p.id)) }
                }
            }
            best = smallest.map { (0, $0.1) }
        }
        if best == nil {
            for s in doc.project.surfaces where !doc.project.isHidden(s.id) && doc.cache.query(for: s).triangleIndex(containing: w) != nil {
                best = (0, .surface(s.id)); break
            }
        }
        vs.selection = best?.1
        if let b = best, let r = EntityRef(b.1) { vs.log(CommandSupport.describe(r, doc)) }
        else if let b = best { vs.log(describe(b.1, in: doc)) }
    }

    /// A plain click at a point of the drawing, pressed and let go as the mouse does it (headless checks).
    // MARK: Crop box

    /// How far off its side the turn grip stands, in drawing units: a fixed distance on screen.
    private var cropTurnArm: Double { 26 / max(scale, 1e-12) }

    /// The crop box's grips in plan: its corners, the middles of its sides, its middle, and the turn grip.
    private static let cropPlanHandles: [CropBox.Handle] = [.corner(0), .corner(1), .corner(2), .corner(3), .side(0), .side(1), .side(2), .side(3), .move, .rotate]

    private func cropHandle(at v: CGPoint, _ doc: ProjectDocument) -> CropBox.Handle? {
        guard plot == nil, let (_, box) = doc.commands.editedCropBox else { return nil }
        var best: (CropBox.Handle, CGFloat)?
        for h in Self.cropPlanHandles {
            let q = toView(box.position(of: h, arm: cropTurnArm).plan)
            let d = hypot(q.x - v.x, q.y - v.y)
            if d <= 7, best == nil || d < best!.1 { best = (h, d) }
        }
        return best?.0
    }

    /// A grip of the crop box dragged to a place in the drawing: the cloud shows with the box as it would be.
    func dragCropBox(_ h: CropBox.Handle, to w: Point2D) {
        guard let doc = document, let stored = doc.project.cropBox(id: doc.viewState.activeCropBox)?.box else { return }
        // From the box as it is in the drawing, not from the last step of the drag: a side dragged out and back ends where it began.
        var target = Point3D(x: w.x, y: w.y, z: stored.center.z)
        if h == .rotate, engine?.orthoMode == true {
            // Ortho: the turn goes in quarter turns.
            let ang = ((target.plan - stored.center.plan).angle / (.pi / 2)).rounded() * (.pi / 2)
            target = Point3D(x: stored.center.x + cos(ang), y: stored.center.y + sin(ang), z: stored.center.z)
        }
        doc.viewState.cropBoxDraft = stored.dragging(h, to: target, minimum: 2 / max(scale, 1e-12))
        doc.viewState.cursorWorld = w
        needsDisplay = true
    }

    /// The same as a drag with the mouse, for the headless script: a grip taken to a point and let go.
    func scriptedCropDrag(_ h: CropBox.Handle, to w: Point2D) {
        guard let doc = document else { return }
        dragCropBox(h, to: w)
        if let box = doc.viewState.cropBoxDraft { doc.commands.commitCropBox(box) }
        needsDisplay = true
    }

    /// The idle crop box whose outline is under a view point.
    private func cropOutline(at v: CGPoint, _ doc: ProjectDocument) -> UUID? {
        guard plot == nil, let hit = doc.commands.cropBoxOutline(nearest: toWorld(v)), hit.distance * Double(scale) <= 5 else { return nil }
        return hit.crop
    }

    /// The same as a click on a crop box's outline, for the headless script: the n-th idle box, clicked on the middle of a side.
    func scriptedCropPick(_ n: Int) -> String {
        guard let doc = document else { return "no document" }
        let idle = doc.commands.idleCropBoxes
        guard n >= 0, n < idle.count else { return "no such crop box (\(idle.count) to pick)" }
        let q = idle[n].box.corners
        scriptedClick(at: q[0].interpolated(to: q[1], t: 0.5))
        return doc.commands.editedCropBox.map { "\($0.crop.name) selected" } ?? "nothing picked"
    }

    private func drawCropBox(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard plot == nil else { return }
        // The boxes that are not being edited: thin outlines, there to be clicked.
        let idle = doc.commands.idleCropBoxes
        if !idle.isEmpty {
            ctx.saveGState()
            ctx.setLineWidth(1.25)
            for (crop, box) in idle {
                let q = box.corners.map(toView)
                ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(crop.isEnabled ? 0.9 : 0.4).cgColor)
                ctx.setLineDash(phase: 0, lengths: crop.inverted ? [7, 4] : [])
                ctx.move(to: q[0]); for c in q.dropFirst() { ctx.addLine(to: c) }; ctx.closePath(); ctx.strokePath()
            }
            ctx.restoreGState()
        }
        guard let (crop, box) = doc.commands.editedCropBox else { return }
        let corners = box.corners.map(toView)
        let color = NSColor.systemOrange
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.5)
        if crop.inverted { ctx.setLineDash(phase: 0, lengths: [7, 4]) }
        ctx.move(to: corners[0]); for q in corners.dropFirst() { ctx.addLine(to: q) }; ctx.closePath(); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // The turn grip on its stalk.
        let side = toView(box.position(of: .side(0)).plan), turn = toView(box.position(of: .rotate, arm: cropTurnArm).plan)
        ctx.setLineWidth(1); ctx.move(to: side); ctx.addLine(to: turn); ctx.strokePath()
        for h in Self.cropPlanHandles {
            let q = toView(box.position(of: h, arm: cropTurnArm).plan)
            let hot = cropGrip == h
            ctx.setFillColor((hot ? NSColor.systemRed : (h == .move || h == .rotate ? NSColor.white : color)).cgColor)
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.5)
            let r = CGRect(x: q.x - 4.5, y: q.y - 4.5, width: 9, height: 9)
            switch h {
            case .rotate: ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r)
            case .move:
                ctx.fill(r); ctx.stroke(r)
                ctx.move(to: CGPoint(x: q.x - 8, y: q.y)); ctx.addLine(to: CGPoint(x: q.x + 8, y: q.y)); ctx.move(to: CGPoint(x: q.x, y: q.y - 8)); ctx.addLine(to: CGPoint(x: q.x, y: q.y + 8)); ctx.strokePath()
            default: ctx.fill(r); ctx.stroke(r)
            }
        }
        // While a grip is held: the box's size, where a person is looking.
        if cropGrip != nil {
            let u = doc.project.linearUnit.abbreviation
            let text = String(format: "%.2f × %.2f %@   %.1f°", box.length, box.width, u, box.rotation * 180 / .pi)
            let at = toView(box.center.plan)
            let s = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: NSColor.white])
            let size = s.size()
            let rect = CGRect(x: at.x - size.width / 2 - 6, y: at.y + 12, width: size.width + 12, height: size.height + 5)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)); ctx.fillPath()
            s.draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 2.5))
        }
        ctx.restoreGState()
    }

    /// For scripts: a press at one point of the drawing, a drag and a release at another, through the mouse handlers.
    func scriptedDrag(from a: Point2D, to b: Point2D, shift: Bool = false) {
        guard let window else { return }
        func send(_ type: NSEvent.EventType, _ w: Point2D) {
            guard let e = NSEvent.mouseEvent(with: type, location: convert(toView(w), to: nil), modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            switch type {
            case .leftMouseDown: mouseDown(with: e)
            case .leftMouseDragged: trackDrag(e)
            default: mouseUp(with: e)
            }
        }
        send(.leftMouseDown, a)
        send(.leftMouseDragged, a.interpolated(to: b, t: 0.5))
        send(.leftMouseDragged, b)
        send(.leftMouseUp, b)
    }

    func scriptedClick(at w: Point2D, count: Int = 1, shift: Bool = false, command: Bool = false) {
        guard let window else { return }
        let at = convert(toView(w), to: nil)
        // The mouse gets there before it clicks: a command waiting for a point finds the snap under it.
        if let eng = engine, let pr = eng.currentPrompt {
            switch pr.kind {
            case .point, .distance, .angle: updateSnap(at: w, base: eng.currentBase ?? eng.lastPoint)
            default: break
            }
        }
        for n in 1...max(count, 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: shift ? [.shift] : command ? [.command] : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
                if type == .leftMouseDown { mouseDown(with: e) } else { mouseUp(with: e) }
            }
        }
    }

    /// What a click on paving can pick, top first: the hardscape under the point when it is on, then the
    /// surfaces it lists that are on (finish surface, finish grade, subgrade). Where one hardscape lies inside
    /// another, the smaller one that has anything to pick.
    private func pavingStack(at w: Point2D) -> [Selection] {
        guard let doc = document else { return [] }
        var best: (area: Double, stack: [Selection])? = nil
        for h in doc.project.hardscapes {
            var stack: [Selection] = doc.project.isHidden(h.id) ? [] : [.hardscape(h.id)]
            stack += h.listedLevels.map { h.surfaceID($0) }.filter { !doc.project.isHidden($0) }.map { .surface($0) }
            guard !stack.isEmpty else { continue }
            let m = doc.cache.hardscapeModel(for: h, project: doc.project)
            guard m.isValid, let outer = m.rings.first, PolygonGeometry.contains(outer.map(\.plan), w) else { continue }
            if m.rings.dropFirst().contains(where: { PolygonGeometry.contains($0.map(\.plan), w) }) { continue }
            if best == nil || m.planArea < best!.area { best = (m.planArea, stack) }
        }
        return best?.stack ?? []
    }

    /// The hardscape whose paving is under a point: inside its perimeter and outside its islands. Where one
    /// lies inside another, the smaller.
    private func hardscape(at w: Point2D) -> UUID? {
        guard let doc = document else { return nil }
        var best: (area: Double, id: UUID)? = nil
        for h in doc.project.hardscapes where !doc.project.isHidden(h.id) {
            let m = doc.cache.hardscapeModel(for: h, project: doc.project)
            guard m.isValid, let outer = m.rings.first, PolygonGeometry.contains(outer.map(\.plan), w) else { continue }
            if m.rings.dropFirst().contains(where: { PolygonGeometry.contains($0.map(\.plan), w) }) { continue }
            if best == nil || m.planArea < best!.area { best = (m.planArea, h.id) }
        }
        return best?.id
    }

    private func describe(_ sel: Selection, in doc: ProjectDocument) -> String {
        switch sel {
        case .surface(let id): return "Surface \(doc.surface(id)?.name ?? "")"
        case .corridor(let id): return "Corridor \(doc.corridor(id)?.name ?? "")"
        case .hardscape(let id):
            guard let h = doc.project.hardscape(id: id) else { return "" }
            let more = h.listedLevels.contains { !doc.project.isHidden(h.surfaceID($0)) }
            return "Hardscape \(h.name): \(h.section.name). Double-click to edit it\(more ? "; click again for its surfaces" : "")."
        case .gradingGroup(let sid, let gid):
            return "Grading group \(doc.site(sid)?.gradingGroups.first { $0.id == gid }?.name ?? "")"
        default: return ""
        }
    }
}
