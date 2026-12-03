import SwiftUI
import SceneKit
import Combine
import CivilCore

/// 3D model view (Civil 3D's "Object Viewer" / 3D orbit of model space):
/// shaded TIN surfaces coloured by elevation, corridor and grading surfaces,
/// alignments draped on their profile, corridor superlines, parcels and
/// superlines on the ground, and pipe networks as solids. SceneKit with
/// turntable orbit; vertical exaggeration from the View tab.
///
/// Every object is selectable with a click, as in the plan view: solids
/// (pipes, structures), surfaces and point clouds through SceneKit's hit
/// test, lines (entities, alignments, superlines, parcels, corridor and
/// grading lines) and COGO points through a screen-space pick within the
/// pick aperture. The click feeds the running command's prompt (object
/// selection, picks and points) or sets the selection; ⇧ adds and removes.
/// Selected objects turn blue without rebuilding the scene.
struct ModelView3D: NSViewRepresentable {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState

    func makeNSView(context: Context) -> ModelSCNView {
        let v = ModelSCNView(frame: .zero, options: nil)
        v.document = document
        v.rebuildIfNeeded()
        v.setParallel(viewState.orthographic3D)
        return v
    }

    func updateNSView(_ nsView: ModelSCNView, context: Context) {
        nsView.document = document
        nsView.rebuildIfNeeded()
        nsView.refreshCloudSelectionIfNeeded()
        nsView.refreshCropBoxIfNeeded()
        nsView.setParallel(viewState.orthographic3D)
        nsView.regionOverlay.needsDisplay = true
        if nsView.lastZoomRequest != viewState.zoomExtentsRequested {
            nsView.lastZoomRequest = viewState.zoomExtentsRequested
            nsView.frameAll()
        }
    }
}

final class ModelSCNView: SCNView {
    weak var document: ProjectDocument? {
        didSet {
            cloudCancellable = document?.pointClouds.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }
        }
    }
    // Point cloud state shared with the SceneKit render thread (see ModelView3D+PointClouds).
    let cloudLock = NSLock()
    var cloudSpecs: [PointCloudDrawSpec] = []
    var cloudOrigin = Point3D(x: 0, y: 0, z: 0)
    var cloudExaggeration = 1.0
    var cloudViewportPixels = SIMD2<Int>(0, 0)
    var pendingCloudOutput: PointCloudRenderer.Output?
    var lastCloudStats = PointCloudRenderStats()
    var cloudDiagnosticsCount = 0
    var cloudDumped = false
    private var cloudCancellable: AnyCancellable?
    var lastZoomRequest = 0
    private var fingerprint = 0
    var origin = Point3D(x: 0, y: 0, z: 0)
    var extent: Double = 100
    /// The model's middle and reach in scene coordinates: what the clip planes hold and how far out the view goes.
    var sceneCentre = SIMD3<Double>(0, 0, 0)
    var sceneRadius: Double = 100
    let root = SCNNode()
    var cameraNode = SCNNode()

    // The camera is an eye and the way it looks (OrbitCamera). Zoom, pan and orbit all work about the point
    // of the model under the cursor, found fresh each time, so the view never turns or dollies about a
    // target left somewhere out of sight.
    var cam = OrbitCamera(target: SIMD3<Double>(0, 0, 0), distance: 200, yaw: .pi / 4, pitch: 0.55)
    /// How far in front of the eye the thing last looked at is: what a pan, a zoom over empty space and the
    /// sheet windows go by.
    var focusDepth: Double = 200
    var distance: Double { focusDepth }
    /// A parallel (orthographic) view instead of perspective: no vanishing point, so things are the size
    /// they are wherever they stand and parallel lines stay parallel. The view is then the eye's plane and
    /// how much it shows (`orthoHalfHeight`, scene units from the middle of the view to its top).
    var isOrthographic = false
    var orthoHalfHeight: Double = 100
    private var dragLast: CGPoint?
    private var downPoint: CGPoint?
    private var dragMoved = false
    /// What a drag holds on to: the point an orbit turns about, and the depth a pan moves at.
    var dragAnchor: Anchor?
    var dragDepth = 0.0
    /// What the last drag held on to, for the headless log.
    var lastDragAnchor: Anchor?
    /// The point a run of wheel or pinch steps is zooming on, kept while the cursor stays put.
    var zoomMemo: (at: CGPoint, time: TimeInterval, anchor: Anchor)?
    var scrollPan: (time: TimeInterval, depth: Double)?
    /// A point cloud region being drawn for a region prompt (window drag or polygon corners), and the snap
    /// marker, rubber band, measurements and orbit pivot, all drawn by the overlay.
    let regionOverlay = ModelOverlayView()
    /// The objects that lay under the last click, when there was more than one (ModelView3D+PickList).
    var offeredPickList: PickList3D?
    private var regionPoints: [CGPoint] = []
    private var regionDragStart: CGPoint?
    private var cloudSelectionHash = 0
    /// Where object snaps can land, built with the scene.
    var snapCandidates: [SnapCandidate3D] = []
    /// The edges of solids and the circles of round parts, for the Nearest snap.
    var snapEdges: [SnapEdge3D] = []
    var snapCircles: [SnapCircle3D] = []
    /// The point the next click gives a command (a snap, or the spot of the object under the cursor).
    var hoverSnap: Snap3D?
    var orbitPivot: SIMD3<Double>?
    /// The grip of the crop box being dragged in this view, and what the clouds were last drawn with.
    var cropGrip: CropBox.Handle?
    var cropBoxHash = 0
    /// The ground is drawn see-through (there are pipes under it), so it hides nothing from a snap.
    var groundIsTranslucent = false

    // MARK: Picking
    // What each scene node stands for, so a click selects the object. Solids,
    // surfaces and cloud boxes are found with SceneKit's hit test through the
    // node name "pick:N"; lines and points keep their scene vertices and are
    // picked in screen space.
    struct PickItem {
        enum Kind { case solid, surface, line, point, cloud }
        var target: Selection
        var kind: Kind
        var node: SCNNode
        var vertices: [SCNVector3]
        var closed: Bool
        /// A surface drawn see-through.
        var translucent = false
    }
    var picks: [PickItem] = []
    /// Original diffuse colours of restyled materials, to restore on deselect.
    private var baseColors: [ObjectIdentifier: Any] = [:]
    private var selectionFingerprint = 0
    private var pointHighlight: SCNNode?
    /// Pick aperture in points (AutoCAD's PICKBOX, roughly).
    static let pickTolerance: CGFloat = 8

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        let s = SCNScene()
        s.rootNode.addChildNode(root)
        s.background.contents = ThemeStore.shared.canvas.profileBackground
        let camera = SCNCamera()
        camera.fieldOfView = 50
        cameraNode.camera = camera
        s.rootNode.addChildNode(cameraNode)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light!.type = .ambient; ambient.light!.intensity = 450
        s.rootNode.addChildNode(ambient)
        let sun = SCNNode(); sun.light = SCNLight(); sun.light!.type = .directional; sun.light!.intensity = 900
        sun.eulerAngles = SCNVector3(-Double.pi / 3, Double.pi / 5, 0)
        s.rootNode.addChildNode(sun)
        // A weaker light from underneath, from the other side: what faces down or away from the sun is still
        // shaded by which way it faces, so the underside of a slab, a thickened edge or a structure reads as
        // a shape and not as one flat tone.
        let fill = SCNNode(); fill.light = SCNLight(); fill.light!.type = .directional; fill.light!.intensity = 380
        fill.eulerAngles = SCNVector3(Double.pi / 3.4, Double.pi / 5 + 2.4, 0)
        s.rootNode.addChildNode(fill)
        scene = s
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        antialiasingMode = .multisampling4X
        pointOfView = cameraNode
        // A reversed depth buffer keeps its precision from a hand's breadth to the far side of the site, so
        // a close-up neither clips what is near nor makes lines on the ground flicker far away.
        usesReverseZ = true
        delegate = self
        regionOverlay.model = self
        regionOverlay.frame = bounds
        regionOverlay.autoresizingMask = [.width, .height]
        addSubview(regionOverlay)
        applyCamera()
    }

    // MARK: Point cloud regions (POINTCLOUDSELECT in the 3D view)

    /// The pyramid from the eye through a screen polygon (view points, origin
    /// bottom-left), in drawing space: what the window or lasso sees.
    func regionVolume(screen pts: [CGPoint], subtract: Bool) -> PointCloudVolume {
        let far = sightReach
        let base = pts.map { unmap(ray(at: $0).point(at: far)) }
        // A parallel view sees a prism, not a pyramid: the same shape with its point so far behind the eye
        // that the sides are parallel to within a hair.
        let apex = isOrthographic ? unmap(ray(at: CGPoint(x: bounds.midX, y: bounds.midY)).point(at: -far * 1e6)) : unmap(cam.eye)
        return PointCloudVolume.pyramid(apex: apex, base: base, near: 0, subtract: subtract)
    }

    private func submitRegion(_ pts: [CGPoint], subtract: Bool) {
        document?.engine.submitRegion(regionVolume(screen: pts, subtract: subtract))
    }

    private func finishRegionPolygon(shift: Bool) {
        var pts: [CGPoint] = []
        for p in regionPoints where pts.last.map({ hypot($0.x - p.x, $0.y - p.y) > 0.5 }) ?? true { pts.append(p) }
        regionPoints = []; regionOverlay.points = []
        guard pts.count >= 3 else { document?.engine.log("A polygon needs at least three corners."); return }
        submitRegion(pts, subtract: shift)
    }

    /// Re-tints the clouds when the point selection changes, without rebuilding the scene.
    func refreshCloudSelectionIfNeeded() {
        guard let doc = document else { return }
        let sel = doc.viewState.cloudSelection
        let h = sel.hashValue
        guard h != cloudSelectionHash else { return }
        cloudSelectionHash = h
        cloudLock.lock(); for i in cloudSpecs.indices { cloudSpecs[i].highlight = sel.isEmpty ? nil : sel }; cloudLock.unlock()
        needsDisplay = true
    }

    /// The closest the eye gets to what it is looking at: a thousandth of a drawing unit. Scene coordinates
    /// are single-precision floats measured from `origin`, coarser the farther from it, so the limit grows
    /// with that distance; but the origin follows the view (`rebaseIfNeeded`), so in practice a drawing of
    /// any size, with strays miles from the site, zooms as tight as a small one.
    var minimumDistance: Double {
        let focus = cam.eye + cam.forward * focusDepth
        // A parallel view's eye plane stands well back from the model whatever is being looked at, and how
        // far back changes nothing it shows: only where the thing looked at is counts.
        return max(1e-3, (isOrthographic ? simd_length(focus) : max(simd_length(cam.eye), simd_length(focus))) * 1.2e-5)
    }

    /// Where the scene's origin has been moved to, to keep its numbers fine where the view is close (nil:
    /// the middle of the drawing).
    var originOverride: Point3D?
    private var forceRebuild = false
    /// The exaggeration the scene was last built with.
    var builtExaggeration = 1.0
    /// How many times the origin has followed the view, for the headless log.
    var rebaseCount = 0

    /// Single-precision coordinates a mile from the origin are good to a few thousandths of a unit; a
    /// drawing in state plane coordinates with one stray object at 0,0 puts the site a million units from
    /// the middle, where they are good to an eighth. When the view is close enough to something for that
    /// to show (a quarter of a view point), the origin moves to what is being looked at and the scene is
    /// built again around it. The camera does not move: it is kept in drawing coordinates across the build.
    func rebaseIfNeeded() {
        guard !isPlotting, fingerprint != 0, document != nil, bounds.height > 0 else { return }
        let focus = cam.eye + cam.forward * focusDepth
        let coarse = (isOrthographic ? simd_length(focus) : max(simd_length(cam.eye), simd_length(focus))) * 1.2e-7
        guard coarse > unitsPerPoint(atDepth: focusDepth) * 0.25 else { return }
        let at = unmap(focus)
        let memo = zoomMemo.map { ($0, unmap($0.anchor.point)) }
        originOverride = Point3D(x: at.x.rounded(), y: at.y.rounded(), z: at.z.rounded())
        forceRebuild = true
        rebuildIfNeeded()
        if let (m, w) = memo { zoomMemo = (m.at, m.time, Anchor(point: vec(map(w, exaggeration: builtExaggeration)), what: m.anchor.what)) }
        rebaseCount += 1
    }

    /// Sets the view up for a sheet's 3D view: the scene built, everything
    /// framed, the camera turned to the view's angles, on white paper.
    func configureForPlot(yaw y: Double, pitch p: Double, camera window: SheetCamera? = nil, parallel: Bool = false) {
        isPlotting = true
        isOrthographic = window.map { $0.parallelHeight != nil } ?? parallel
        // A window of the model is drawn with the scene's origin at what it looks at, so a close-up far from
        // the middle of the drawing is as sharp on the sheet as on screen.
        if let w = window { originOverride = w.target }
        rebuildIfNeeded()
        frameAll()
        scene?.background.contents = NSColor.white
        if let w = window {
            // A window picked in the 3D view: the eye where it was, looking through the middle of the window,
            // with the angle opened just enough for this frame's shape to show all of it.
            let ex = document?.viewState.exaggeration3D ?? 1
            let e = map(w.eye, exaggeration: ex), t = map(w.target, exaggeration: ex)
            let d = SCNVector3(e.x - t.x, e.y - t.y, e.z - t.z)
            let len = Double(sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
            if len > 1e-9 {
                cam = OrbitCamera(target: vec(t), distance: len, yaw: atan2(Double(d.x), Double(d.z)), pitch: asin(max(-1, min(1, Double(d.y) / len))))
                focusDepth = len
                let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
                if let h = w.parallelHeight(fittingAspect: aspect) { orthoHalfHeight = max(h / 2, 1e-6) }
                else { cameraNode.camera?.fieldOfView = CGFloat(max(0.5, w.fieldOfView(fittingAspect: aspect))) }
                applyCamera()
                return
            }
        }
        // Fit the model's bounding sphere to the narrower field of view, so a tall or narrow frame crops nothing.
        let vfov = Double(cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
        let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
        let hfov = 2 * atan(tan(vfov / 2) * aspect)
        focusDepth = max(extent, 10) * 0.78 / sin(min(vfov, hfov) / 2)
        orthoHalfHeight = max(extent, 10) * 0.78 / min(1, aspect)
        cam = OrbitCamera(target: sceneCentre, distance: focusDepth, yaw: y, pitch: p)
        applyCamera()
    }

    /// The camera that sees a window of this view (view points, origin bottom-left): the eye where it is,
    /// aimed through the middle of the window, as far from its aim point as the view is from its own.
    func windowCamera(_ r: CGRect) -> SheetCamera? {
        guard r.width >= 3, r.height >= 3 else { return nil }
        if isOrthographic {
            // A parallel view's window: seen from the eye's plane straight ahead, as high as the window is.
            let per = parallelUnitsPerPoint
            let middle = self.ray(at: CGPoint(x: r.midX, y: r.midY))
            let depth = max(focusDepth, 1e-6), high = Double(r.height) * per
            return SheetCamera(eye: unmap(middle.origin), target: unmap(middle.point(at: depth)), fieldOfView: 2 * atan(high / 2 / depth) * 180 / .pi, aspect: Double(r.width / r.height), parallelHeight: high)
        }
        let eye = cam.eye
        func ray(_ x: CGFloat, _ y: CGFloat) -> SIMD3<Double> { rayDirection(at: CGPoint(x: x, y: y)) }
        func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { acos(max(-1, min(1, simd_dot(a, b)))) }
        let c = ray(r.midX, r.midY)
        let vertical = angle(ray(r.midX, r.minY), ray(r.midX, r.maxY))
        let horizontal = angle(ray(r.minX, r.midY), ray(r.maxX, r.midY))
        guard vertical > 1e-6, horizontal > 1e-6 else { return nil }
        return SheetCamera(eye: unmap(eye), target: unmap(eye + c * focusDepth), fieldOfView: vertical * 180 / .pi, aspect: tan(horizontal / 2) / tan(vertical / 2))
    }

    /// Answers a 3D window prompt with a window of the view (also what a drag does).
    func submitWindow(_ r: CGRect) {
        guard let camera = windowCamera(r) else { document?.engine.log("The window is too small."); return }
        document?.engine.submitScreenPick(.modelWindow(camera))
    }

    private var wantsWindow: Bool {
        if let pr = document?.engine.currentPrompt, case .screen(.modelWindow) = pr.kind { return true }
        return false
    }

    /// True for the offscreen view that draws a sheet's 3D view.
    var isPlotting = false

    // MARK: Navigation
    // Wheel and pinch zoom on the point under the cursor (forward = in, 25 % of the way per notch),
    // middle-drag pans, Shift+middle-drag orbits; left-drag orbits and ⌥-drag pans for trackpads; a
    // two-finger scroll pans (or zooms per the Trackpad Scroll preference, ⌘ flips it for one gesture).
    // A pan keeps what was grabbed under the cursor; an orbit turns about the object that was grabbed, or
    // about the middle of the view when the drag starts over empty space. The maths is in
    // ModelView3D+Navigation.

    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
        var zooms = !precise || ThemeStore.shared.scrollWheel == .zoom
        if event.modifierFlags.contains(.command), precise { zooms.toggle() }
        let at = convert(event.locationInWindow, from: nil)
        if !zooms {
            // The depth of what is under the cursor when the gesture starts, so it moves with the fingers.
            let now = event.timestamp
            if event.phase == .began || scrollPan == nil || now - scrollPan!.time > 0.3 {
                scrollPan = (now, max(cam.depth(of: anchor(at: at).point), minimumDistance))
                focusDepth = scrollPan!.depth
            }
            scrollPan!.time = now
            pan(dx: event.scrollingDeltaX, dy: -event.scrollingDeltaY, depth: scrollPan!.depth); return
        }
        let factor: Double
        if precise {
            factor = pow(1.004, Double(event.scrollingDeltaY * flip))
        } else {
            var notches = Double(event.deltaY * flip)
            if notches == 0 { notches = event.scrollingDeltaY * flip > 0 ? 1 : (event.scrollingDeltaY * flip < 0 ? -1 : 0) }
            factor = pow(1.25, max(-4, min(4, notches)))
        }
        guard factor != 1 else { return }
        zoom(by: factor, at: at, time: event.timestamp)
    }

    override func magnify(with event: NSEvent) {
        zoom(by: Double(1 + event.magnification), at: convert(event.locationInWindow, from: nil), time: event.timestamp)
    }

    /// What the last zoom dollied toward, for the headless log: "object", "cloud point", "nearby" (nothing
    /// under the cursor, so the view heads for the nearest thing on screen), "open" (nothing in sight) or
    /// "through" (up against something with nothing behind it: a small step through).
    var lastZoomAnchor = "none"

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        // A click on a row of the list takes that object; anywhere else puts the list away and is a click like any other.
        if pickListClick(at: p) { downPoint = nil; return }
        if let pr = document?.engine.currentPrompt, case .region(let polygon) = pr.kind {
            if polygon {
                if event.clickCount == 2 { finishRegionPolygon(shift: event.modifierFlags.contains(.shift)) }
                else { regionPoints.append(p); regionOverlay.points = regionPoints }
            } else { regionDragStart = p; regionOverlay.rect = CGRect(origin: p, size: .zero) }
            return
        }
        if wantsWindow { regionDragStart = p; regionOverlay.rect = CGRect(origin: p, size: .zero); return }
        // A grip of the crop box, before anything else a drag could mean.
        if !wantsPoint, let h = cropHandle(at: p) { cropGrip = h; regionOverlay.needsDisplay = true; return }
        dragLast = p; downPoint = p; dragMoved = false
    }
    override func otherMouseDown(with event: NSEvent) {
        // A double-click of the wheel shows everything, the view kept as it is turned (AutoCAD's zoom extents).
        if event.clickCount == 2 { frameAll(resetAngles: false, selection: false); return }
        let p = convert(event.locationInWindow, from: nil)
        dragLast = p; downPoint = p; dragMoved = false
    }
    override func mouseUp(with event: NSEvent) {
        if cropGrip != nil {
            cropGrip = nil
            if let box = document?.viewState.cropBoxDraft { document?.commands.commitCropBox(box) }
            regionOverlay.needsDisplay = true
            return
        }
        dragLast = nil
        endDrag()
        let p = convert(event.locationInWindow, from: nil)
        if let s = regionDragStart {
            regionDragStart = nil; regionOverlay.rect = nil
            if wantsWindow {
                // A window for a sheet's 3D view.
                submitWindow(CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y)))
                return
            }
            if abs(p.x - s.x) >= 3, abs(p.y - s.y) >= 3 {
                submitRegion([s, CGPoint(x: p.x, y: s.y), p, CGPoint(x: s.x, y: p.y)], subtract: event.modifierFlags.contains(.shift))
            }
            return
        }
        if let d = downPoint, !dragMoved, hypot(p.x - d.x, p.y - d.y) < 3 {
            _ = click(at: p, shift: event.modifierFlags.contains(.shift))
        }
        downPoint = nil
    }
    override func otherMouseUp(with event: NSEvent) { dragLast = nil; downPoint = nil; endDrag() }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let s = regionDragStart {
            regionOverlay.rect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
            return
        }
        if let h = cropGrip { dragCropBox(h, at: p); return }
        drag(to: p, orbits: !event.modifierFlags.contains(.option))
    }

    /// One step of a drag: an orbit about, or a pan holding, what was under the cursor where the drag began.
    /// Nothing moves until the cursor has gone three points, so a click stays a click.
    func drag(to p: CGPoint, orbits: Bool) {
        guard let last = dragLast, let down = downPoint else { return }
        if !dragMoved {
            guard hypot(p.x - down.x, p.y - down.y) >= 3 else { return }
            dragMoved = true
            beginDrag(at: down, orbit: orbits)
        }
        dragLast = p
        if orbits, let a = dragAnchor {
            if orbitPivot == nil { orbitPivot = a.point }
            orbit(dx: p.x - last.x, dy: p.y - last.y, about: a.point)
        } else {
            pan(dx: p.x - last.x, dy: p.y - last.y, depth: dragDepth)
        }
    }

    /// Right-click: Return for a running command, else the object context menu.
    override func rightMouseDown(with event: NSEvent) {
        guard let doc = document else { return }
        let eng = doc.engine
        if let pr = eng.currentPrompt, case .region = pr.kind, regionPoints.count >= 3 { finishRegionPolygon(shift: false); return }
        if eng.isActive || !eng.inputText.isEmpty { eng.enter(); return }
        let p = convert(event.locationInWindow, from: nil)
        // Right-clicking an unselected object selects it first, like AutoCAD.
        if doc.viewState.selectedRefs.isEmpty, doc.viewState.selection == nil { _ = click(at: p, shift: false) }
        closePickList()   // the menu is about what is selected now
        let menu = NSMenu()
        func add(_ title: String, _ command: String, to m: NSMenu = menu) {
            let it = m.addItem(withTitle: title, action: #selector(menuRun(_:)), keyEquivalent: ""); it.representedObject = command; it.target = self
        }
        if let last = eng.recent.first { add("Repeat \(last)", last) }
        let sel = doc.viewState.selectedRefs
        menu.addItem(.separator())
        let isolate = NSMenu()
        if !sel.isEmpty { add("Isolate Objects", "ISOLATEOBJECTS", to: isolate); add("Hide Objects", "HIDEOBJECTS", to: isolate) }
        let unhide = isolate.addItem(withTitle: doc.viewState.hiddenRefs.isEmpty ? "End Object Isolation" : "End Object Isolation (\(doc.viewState.hiddenRefs.count) hidden)", action: #selector(menuRun(_:)), keyEquivalent: "")
        unhide.representedObject = "UNISOLATEOBJECTS"; unhide.target = self; unhide.isEnabled = !doc.viewState.hiddenRefs.isEmpty
        let isoItem = NSMenuItem(title: "Isolate", action: nil, keyEquivalent: "")
        menu.addItem(isoItem); menu.setSubmenu(isolate, for: isoItem)
        menu.addItem(.separator())
        if !sel.isEmpty {
            for n in ["ERASE", "MOVE", "COPY", "ROTATE", "LIST"] { add(n.capitalized, n) }
            if sel.contains(where: { r in if case .drawing = r { return true }; if case .featureLine = r { return true }; if case .alignment = r { return true }; return false }) { add("Quick Profile Along Object", "CREATEQUICKPROFILE") }
            add("Stakeout…", "STAKEOUT")
            menu.addItem(.separator())
        }
        if doc.viewState.selection?.networkID != nil { add("Trench Template…", "TRENCHTEMPLATE"); add("Trench Materials…", "TRENCHMATERIALS"); menu.addItem(.separator()) }
        if !doc.project.pointClouds.isEmpty {
            add("Select Points…", "POINTCLOUDSELECT")
            if !doc.viewState.cloudSelection.isEmpty {
                let pts = NSMenu()
                for (t, n) in [("Delete Points", "POINTCLOUDDELETEPOINTS"), ("Keep Only These Points", "POINTCLOUDKEEPPOINTS"), ("Points to Layer…", "POINTCLOUDPOINTSTOLAYER"), ("Split to New Cloud…", "POINTCLOUDSPLITPOINTS"), ("Classify Points…", "POINTCLOUDCLASSIFYSELECTION"), ("Deselect Points", "POINTCLOUDDESELECT")] { add(t, n, to: pts) }
                let it = NSMenuItem(title: "Selected Points", action: nil, keyEquivalent: ""); menu.addItem(it); menu.setSubmenu(pts, for: it)
            }
        }
        add("Add This View to a Sheet", "MODELTOSHEET")
        add("Add a Window to a Sheet…", "MODELWINDOWTOSHEET")
        menu.addItem(.separator())
        for (title, parallel) in [("Perspective", false), ("Orthographic", true)] {
            let it = menu.addItem(withTitle: title, action: #selector(menuProjection(_:)), keyEquivalent: "")
            it.target = self; it.tag = parallel ? 1 : 0; it.state = doc.viewState.orthographic3D == parallel ? .on : .off
        }
        menu.addItem(.separator())
        let zoomSel = menu.addItem(withTitle: "Zoom to Selection", action: #selector(menuZoomSelection), keyEquivalent: ""); zoomSel.target = self; zoomSel.isEnabled = doc.viewState.selection != nil
        let zoomAll = menu.addItem(withTitle: "Zoom Extents", action: #selector(menuZoomExtents), keyEquivalent: ""); zoomAll.target = self
        let deselect = menu.addItem(withTitle: "Deselect All", action: #selector(menuDeselect), keyEquivalent: ""); deselect.target = self; deselect.isEnabled = !sel.isEmpty || doc.viewState.selection != nil
        let props = menu.addItem(withTitle: "Properties", action: #selector(menuProperties), keyEquivalent: ""); props.target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuRun(_ sender: NSMenuItem) { if let n = sender.representedObject as? String { document?.engine.run(n) } }
    @objc private func menuProjection(_ sender: NSMenuItem) { document?.viewState.orthographic3D = sender.tag == 1 }
    @objc private func menuZoomSelection() { frameAll(resetAngles: false, selection: true) }
    @objc private func menuZoomExtents() { frameAll(selection: false) }
    @objc private func menuDeselect() { document?.viewState.selectedRefs = []; document?.viewState.selection = nil }
    @objc private func menuProperties() { document?.viewState.showInspector = true }

    /// Keys as in the plan view: Return/Space enter, Escape cancels or clears
    /// the selection, Delete erases the selection, other characters type on
    /// the command line.
    override func keyDown(with event: NSEvent) {
        guard let doc = document else { super.keyDown(with: event); return }
        let eng = doc.engine
        if let pr = eng.currentPrompt, case .region = pr.kind {
            if !regionPoints.isEmpty {
                switch event.keyCode {
                case 36, 76: finishRegionPolygon(shift: event.modifierFlags.contains(.shift)); return
                case 53: regionPoints = []; regionOverlay.points = []; return
                case 51: regionPoints.removeLast(); regionOverlay.points = regionPoints; return
                default: break
                }
            } else if event.keyCode == 117 || (event.keyCode == 51 && eng.inputText.isEmpty), !doc.viewState.cloudSelection.isEmpty {
                eng.inputText = "X"; eng.submit(); return
            }
        }
        if pickListKey(event) { return }
        switch event.keyCode {
        case 36, 76: eng.enter()
        case 53:
            if cropGrip != nil { cropGrip = nil; doc.viewState.cropBoxDraft = nil; refreshCropBoxIfNeeded() }   // the drag is dropped
            else if eng.isActive || !eng.inputText.isEmpty { eng.cancel() } else { doc.commands.endCropBox(); doc.viewState.selectedRefs = []; doc.viewState.selection = nil; doc.viewState.cloudSelection = PointCloudVolume(); if !doc.viewState.measure3D.isEmpty { doc.viewState.measure3D = [] } }
            clearHover()
        case 51:
            if !eng.inputText.isEmpty { eng.inputText.removeLast() } else if !eng.isActive, doc.viewState.activeCropBox != nil { doc.commands.deleteCropBox(); regionOverlay.needsDisplay = true } else if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") } else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 117:
            if !eng.isActive, doc.viewState.activeCropBox != nil { doc.commands.deleteCropBox(); regionOverlay.needsDisplay = true } else if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") } else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 49:
            if case .text = eng.currentPrompt?.kind { eng.inputText += " " } else if eng.inputText.isEmpty { eng.enter() } else { eng.submit() }
        default:
            if let chars = event.characters, !chars.isEmpty, !event.modifierFlags.contains(.command), chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) { eng.inputText += chars }
            else { super.keyDown(with: event) }
        }
    }

    override func otherMouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        drag(to: p, orbits: event.modifierFlags.contains(.shift))
    }

    override var acceptsFirstResponder: Bool { true }

    // The cursor is followed only to show the object snap while a command asks for a point.
    private var moveTracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = moveTracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t); moveTracking = t
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pickListHover(at: p)
        hover(at: p)
    }
    override func mouseExited(with event: NSEvent) { clearHover() }

    // MARK: Coordinate mapping (drawing E,N,Z → SceneKit x, y(up), z)

    func map(_ p: Point3D, exaggeration: Double) -> SCNVector3 {
        SCNVector3(CGFloat(p.x - origin.x), CGFloat((p.z - origin.z) * exaggeration), CGFloat(-(p.y - origin.y)))
    }

    /// Where a drawing point lands in the view (points, origin bottom-left);
    /// nil when it is behind the camera.
    func screenPoint(of p: Point3D) -> CGPoint? {
        guard let q = projector.project(vec(map(p, exaggeration: document?.viewState.exaggeration3D ?? 1)), near: Double(cameraNode.camera?.zNear ?? 1e-3)) else { return nil }
        return CGPoint(x: q.x, y: q.y)
    }

    /// Scene coordinates back to drawing E, N, Z.
    func unmap(_ v: SCNVector3) -> Point3D { unmap(vec(v)) }
    func unmap(_ v: SIMD3<Double>) -> Point3D {
        let ex = max(builtExaggeration, 1e-9)
        return Point3D(x: v.x + origin.x, y: -v.z + origin.y, z: v.y / ex + origin.z)
    }

    /// Frames the whole model, or what is selected. Left to itself (the Zoom Extents button) it frames the
    /// pipe network, run or structure picked in the Prospector when one is (they sit under the ground, so
    /// this is how to get to them), else everything. Zoom Extents turns the view back to its starting
    /// angles; Zoom to Selection and a double-click of the wheel keep the view as it is turned.
    func frameAll(resetAngles: Bool = true, selection: Bool? = nil) {
        let yaw = resetAngles ? Double.pi / 4 : cam.yaw, pitch = resetAngles ? 0.55 : cam.pitch
        let sphere = selection == false ? nil : selectionSphere(networkOnly: selection == nil)
        // Showing everything again puts the origin back in the middle of the drawing.
        if sphere == nil, originOverride != nil, !isPlotting { originOverride = nil; forceRebuild = true; rebuildIfNeeded() }
        if let (c, r) = sphere {
            // The sphere around what is selected, with a little room.
            cam = OrbitCamera(eye: c, yaw: yaw, pitch: pitch)
            cam.frame(centre: c, radius: r * 1.08, tanHalfFov: tanHalfFov, aspect: viewAspect)
            focusDepth = cam.depth(of: c)
            orthoHalfHeight = r * 1.08 / min(1, viewAspect)
        } else {
            // Back off until the full extent fits the narrower field of view.
            let vfov = (cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
            let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
            let hfov = 2 * atan(tan(Double(vfov) / 2) * aspect)
            focusDepth = max(extent, 10) * 0.6 / tan(min(Double(vfov), hfov) / 2)
            orthoHalfHeight = max(extent, 10) * 0.6 / min(1, aspect)
            cam = OrbitCamera(target: sceneCentre, distance: focusDepth, yaw: yaw, pitch: pitch)
        }
        zoomMemo = nil
        applyCamera()
        rebaseIfNeeded()
    }

    /// Switches between perspective and a parallel (orthographic) view. Whatever is in the middle of the
    /// view stays there, turned the same way and the size it was.
    func setParallel(_ on: Bool) {
        guard on != isOrthographic else { return }
        if bounds.width > 0, bounds.height > 0, fingerprint != 0 {
            let a = anchor(at: CGPoint(x: bounds.midX, y: bounds.midY))
            let d = cam.depth(of: a.point)
            if a.what != "open", d > minimumDistance { focusDepth = d }
        }
        if on {
            orthoHalfHeight = max(OrbitCamera.parallelHalfHeight(depth: focusDepth, tanHalfFov: tanHalfFov), 1e-4)
            isOrthographic = true
        } else {
            // The eye comes in (or backs off) along the view to where perspective shows the middle as large.
            let d = OrbitCamera.perspectiveDepth(halfHeight: orthoHalfHeight, tanHalfFov: tanHalfFov)
            cam.eye += cam.forward * (focusDepth - d)
            focusDepth = d
            isOrthographic = false
        }
        zoomMemo = nil
        clearHover()
        applyCamera()
        rebaseIfNeeded()
    }

    override func layout() {
        super.layout()
        let px = convertToBacking(bounds).size
        cloudLock.lock(); cloudViewportPixels = SIMD2(Int(px.width.rounded()), Int(px.height.rounded())); cloudLock.unlock()
        if !framedForSize, bounds.width > 0, fingerprint != 0 { framedForSize = true; frameAll() }
    }
    private var framedForSize = false

    // MARK: Build

    func rebuildIfNeeded() {
        guard let doc = document else { return }
        let vs = doc.viewState
        var h = Hasher()
        // The drawing by its generation, not its contents: hashing every point and triangle here, on every
        // refresh of the window, cost more than drawing them.
        h.combine(doc.projectGeneration)
        h.combine(vs.exaggeration3D); h.combine(vs.shadeSurfaces3D); h.combine(vs.wireframe3D)
        h.combine(vs.hiddenRefs)
        h.combine(vs.showCorridors); h.combine(vs.showParcels); h.combine(vs.showFeatureLines); h.combine(vs.showPipeNetworks); h.combine(vs.showPoints)
        h.combine(doc.derivedSurfaces.count)
        h.combine(doc.xrefs.generation); h.combine(doc.project.xrefs); h.combine(ThemeStore.shared.xrefFade)
        h.combine(ThemeStore.shared.isModelDark)
        let fp = h.finalize()
        var sh = Hasher(); sh.combine(vs.selectedRefs); sh.combine(vs.selection)
        let sfp = sh.finalize()
        guard fp != fingerprint || forceRebuild else {
            if sfp != selectionFingerprint { selectionFingerprint = sfp; applyHighlights() }
            return
        }
        forceRebuild = false
        let firstBuild = fingerprint == 0
        // The eye in drawing coordinates, to put back once the scene has its (possibly new) origin and
        // exaggeration: an edit that moves the drawing's middle must not move the view.
        let keepEye = firstBuild ? nil : unmap(cam.eye)
        fingerprint = fp
        selectionFingerprint = sfp
        picks.removeAll(); baseColors.removeAll(); pointHighlight = nil
        snapCandidates.removeAll(); snapEdges.removeAll(); snapCircles.removeAll(); clearHover(); zoomMemo = nil
        root.childNodes.forEach { $0.removeFromParentNode() }
        scene?.background.contents = ThemeStore.shared.canvas.profileBackground
        let project = doc.project
        guard let b = doc.xrefs.bounds else { return }
        var zs: [Double] = []
        for s in project.surfaces { if let r = s.elevationRange { zs.append(r.lowerBound); zs.append(r.upperBound) } }
        for c in project.pointClouds where !c.isUnloaded && project.isLayerVisible(c.layer) { let r = c.elevationRange(drawingUnit: project.linearUnit); zs.append(r.lowerBound); zs.append(r.upperBound) }
        if zs.isEmpty { zs = project.points.map(\.location.z) }
        let zmid = zs.isEmpty ? 0 : (zs.min()! + zs.max()!) / 2
        origin = originOverride ?? Point3D(x: b.center.x, y: b.center.y, z: zmid)
        extent = max(b.width, b.height)
        let ex = vs.exaggeration3D
        builtExaggeration = ex
        sceneCentre = vec(map(Point3D(x: b.center.x, y: b.center.y, z: zmid), exaggeration: ex))
        let zlo = zs.min() ?? 0, zhi = zs.max() ?? 1
        // Everything drawn sits inside this sphere about the origin: pipes and sumps reach below the lowest
        // surface, so the height gets room to spare.
        let tall = ((zhi - zlo) * ex + 100) / 2
        sceneRadius = (b.width * b.width / 4 + b.height * b.height / 4 + tall * tall).squareRoot() * 1.1 + 10
        groundIsTranslucent = vs.showPipeNetworks && project.pipeNetworks.contains { !project.isHidden($0.id) && (!$0.runs.isEmpty || !$0.structures.isEmpty) }
        let hiddenRefs = doc.hiddenRefs
        let clouds = doc.pointClouds.visible().filter { !hiddenRefs.contains(.pointCloud($0.0.id)) }
        let share = PointCloudSettings.budget / max(clouds.count, 1)
        cloudLock.lock()
        cropBoxHash = Self.cropBoxState(vs)
        cloudSpecs = clouds.map { PointCloudDrawSpec(cloud: doc.commands.shown(project.displayed($0.0)), loaded: $0.1, drawingUnit: project.linearUnit, budget: Int(Double(share) * max(0.01, $0.0.style.density)), highlight: vs.cloudSelection.isEmpty ? nil : vs.cloudSelection) }
        cloudSelectionHash = vs.cloudSelection.hashValue
        cloudOrigin = origin; cloudExaggeration = ex
        cloudLock.unlock()

        addContent(project, into: root, doc: doc, vs: vs, ex: ex, zlo: zlo, zhi: zhi, zmid: zmid, reference: nil)
        for r in doc.xrefs.visible() where !hiddenRefs.contains(.xref(r.xref.id)) {
            let group = SCNNode()
            group.opacity = CGFloat(1 - ThemeStore.shared.xrefFade)
            for p in r.allProjects { addContent(p, into: group, doc: doc, vs: vs, ex: ex, zlo: zlo, zhi: zhi, zmid: zmid, reference: .xref(r.xref.id)) }
            root.addChildNode(group)
        }
        // Point clouds draw in their own Metal pass; an unseen box over each
        // cloud's extent makes it clickable (and outlines it when selected).
        for (c, _) in clouds {
            guard let cb = c.bounds(drawingUnit: project.linearUnit) else { continue }
            let zr = c.elevationRange(drawingUnit: project.linearUnit)
            root.addChildNode(cloudBox(cb, z: zr, exaggeration: ex, target: .pointCloud(c.id)))
        }
        // Ground reference grid at the lowest elevation.
        root.addChildNode(gridNode(bounds: b, z: zlo, exaggeration: ex))
        applyHighlights()
        if firstBuild { frameAll() } else if let keepEye { cam.eye = vec(map(keepEye, exaggeration: ex)); applyCamera() }
    }

    // MARK: Picking and selection

    /// Registers a node as a selectable object; `vertices` (scene coordinates)
    /// are what lines and points are picked by.
    private func register(_ node: SCNNode, _ target: Selection, _ kind: PickItem.Kind, vertices: [SCNVector3] = [], closed: Bool = false, translucent: Bool = false) {
        node.name = "pick:\(picks.count)"
        picks.append(PickItem(target: target, kind: kind, node: node, vertices: vertices, closed: closed, translucent: translucent))
    }

    func pickItem(for node: SCNNode) -> PickItem? {
        var n: SCNNode? = node
        while let cur = n {
            if let name = cur.name, name.hasPrefix("pick:"), let i = Int(name.dropFirst(5)), i < picks.count { return picks[i] }
            n = cur.parent
        }
        return nil
    }

    /// What a pick found: the object, the scene point on it, and how far from the eye that is.
    struct PickHit {
        var target: Selection
        var point: SIMD3<Double>
        var kind: PickItem.Kind
        var translucent: Bool
        var distance: Double
    }

    /// The object under a view point and the scene point hit: solids
    /// (pipes, structures) first, then lines and points within the aperture,
    /// then surfaces, then point clouds — lines draped on the ground win over
    /// the ground, as a CAD pick would.
    func pick(at p: CGPoint) -> (Selection, SCNVector3)? { pickDetail(at: p).map { ($0.target, scn($0.point)) } }

    /// The same with the detail a zoom or a snap needs. `beyond` leaves out whatever is nearer the eye than
    /// that, which is how a zoom gets past something the eye is already up against. The ray is cast from
    /// the eye itself, not from the near clip plane, and lines are projected here rather than by SceneKit,
    /// so nothing is missed for being close.
    func pickDetail(at p: CGPoint, beyond: Double = 0) -> PickHit? {
        let c = pickCandidates(at: p, beyond: beyond)
        let best = c.fine.min { $0.off < $1.off }
        // A solid exactly under the cursor wins unless a line or point is right there too.
        if let s = c.solids.first, best == nil || best!.off > 1.5 { return s }
        if let l = best { return l.hit }
        return c.surfaces.first ?? c.clouds.first
    }

    /// Everything under a view point, the one a click means first: as `pickDetail` orders them, except
    /// that a survey point within reach of the click comes before a line passing nearer (in the plan a
    /// click does the same), and each object is there once.
    func pickAll(at p: CGPoint) -> [PickHit] {
        let c = pickCandidates(at: p, beyond: 0)
        let ranked = PickRanking.ranked(c.fine.map { PickRanking.Candidate($0.hit, distance: $0.off, kind: $0.hit.kind == .point ? .spot : .line) }, tolerance: Double(Self.pickTolerance) + 1e-9)
        let solidFirst = !c.solids.isEmpty && (c.fine.map(\.off).min() ?? .infinity) > 1.5
        var out: [PickHit] = []
        for h in (solidFirst ? c.solids + ranked : ranked + c.solids) + c.surfaces + c.clouds where !out.contains(where: { $0.target == h.target }) { out.append(h) }
        return out
    }

    /// What lies under a view point, by kind: solids, surfaces and clouds in the order the ray meets them,
    /// and lines and points within the aperture with how far off the click each is (each object once, at
    /// its nearest). `beyond` leaves out whatever is nearer the eye than that.
    private func pickCandidates(at p: CGPoint, beyond: Double) -> (solids: [PickHit], surfaces: [PickHit], clouds: [PickHit], fine: [(hit: PickHit, off: Double)]) {
        let hidden = document?.hiddenRefs ?? []
        func isHidden(_ s: Selection) -> Bool { EntityRef(s).map { hidden.contains($0) } ?? false }
        var solids: [PickHit] = [], surfaces: [PickHit] = [], clouds: [PickHit] = []
        let eye = cam.eye
        for h in rayHits(ray(at: p)) {
            guard let item = pickItem(for: h.node), !isHidden(item.target) else { continue }
            let w = vec(h.worldCoordinates), dist = range(of: w)
            guard dist > beyond else { continue }
            let hit = PickHit(target: item.target, point: w, kind: item.kind, translucent: item.translucent, distance: dist)
            switch item.kind {
            case .solid: if !solids.contains(where: { $0.target == hit.target }) { solids.append(hit) }
            case .surface: if !surfaces.contains(where: { $0.target == hit.target }) { surfaces.append(hit) }
            case .cloud: if !clouds.contains(where: { $0.target == hit.target }) { clouds.append(hit) }
            default: break
            }
        }
        // Lines and points in screen space.
        let proj = projector
        let tol = Double(Self.pickTolerance), px = Double(p.x), py = Double(p.y)
        let near = max(Double(cameraNode.camera?.zNear ?? 1e-3), 1e-9)
        let forward = cam.forward
        var fine: [(hit: PickHit, off: Double)] = []
        var slot: [Selection: Int] = [:]
        func offer(_ hit: PickHit, _ d: Double) {
            if let i = slot[hit.target] { if d < fine[i].off { fine[i] = (hit, d) } } else { slot[hit.target] = fine.count; fine.append((hit, d)) }
        }
        for item in picks where (item.kind == .line || item.kind == .point) && !isHidden(item.target) {
            let have = slot[item.target].map { fine[$0].off }
            if item.kind == .point {
                guard let v = item.vertices.first.map(vec), let q = proj.project(v, near: near) else { continue }
                let d = hypot(q.x - px, q.y - py)
                guard d <= tol, have == nil || d < have! else { continue }
                let dist = range(of: v)
                if dist > beyond { offer(PickHit(target: item.target, point: v, kind: .point, translucent: false, distance: dist), d) }
                continue
            }
            let n = item.vertices.count
            guard n >= 2 else { continue }
            var a3 = vec(item.vertices[0]), da = simd_dot(a3 - eye, forward)
            var mine = have
            for i in 1...(item.closed ? n : n - 1) {
                let b3 = vec(item.vertices[i % n]), db = simd_dot(b3 - eye, forward)
                defer { a3 = b3; da = db }
                guard da > near || db > near else { continue }
                // A segment that runs behind the eye is cut at the near plane first.
                var u = a3, w = b3
                if da <= near { u = a3 + (b3 - a3) * ((near * 1.0001 - da) / (db - da)) } else if db <= near { w = a3 + (b3 - a3) * ((near * 1.0001 - da) / (db - da)) }
                guard let qa = proj.project(u, near: near * 0.5), let qb = proj.project(w, near: near * 0.5) else { continue }
                guard min(qa.x, qb.x) - tol <= px, max(qa.x, qb.x) + tol >= px, min(qa.y, qb.y) - tol <= py, max(qa.y, qb.y) + tol >= py else { continue }
                let dx = qb.x - qa.x, dy = qb.y - qa.y
                let len2 = dx * dx + dy * dy
                let t = len2 > 1e-9 ? max(0, min(1, ((px - qa.x) * dx + (py - qa.y) * dy) / len2)) : 0
                let d = hypot(qa.x + dx * t - px, qa.y + dy * t - py)
                guard d <= tol, mine == nil || d < mine! else { continue }
                // Halfway along the line on screen is not halfway along it in space: the far half looks shorter.
                let s = proj.along(t, qa.depth, qb.depth)
                let at = u + (w - u) * s, dist = range(of: at)
                if dist > beyond { offer(PickHit(target: item.target, point: at, kind: .line, translucent: false, distance: dist), d); mine = d }
            }
        }
        return (solids, surfaces, clouds, fine)
    }

    /// Where a view ray meets the level plane through what is being looked at (for point prompts over
    /// empty space).
    func groundPoint(at p: CGPoint) -> SIMD3<Double>? {
        let r = ray(at: p)
        let y = (cam.eye + cam.forward * focusDepth).y
        guard abs(r.direction.y) > 1e-9 else { return nil }
        let t = (y - r.origin.y) / r.direction.y
        guard t > 0, t < maximumRange * 4 else { return nil }
        return r.point(at: t)
    }

    /// A click: feeds the running command's prompt (object selection, pick or
    /// point) or sets the selection (⇧ toggles membership). Returns what
    /// happened, for the log.
    @discardableResult
    func click(at p: CGPoint, shift: Bool) -> String {
        guard let doc = document else { return "" }
        let vs = doc.viewState
        let eng = doc.engine
        if let pr = eng.currentPrompt {
            switch pr.kind {
            case .point, .distance, .angle:
                // The object snap under the cursor, else the spot of the object there, with its elevation.
                guard let s = pointForPrompt(at: p) else { return "no point" }
                let w = s.world
                eng.clickPoint(w.plan, elevation: w.z, onObject: !s.inSpace)
                clearHover()
                return String(format: "point %.3f,%.3f,%.3f (%@)", w.x, w.y, w.z, s.label)
            default: break
            }
        }
        // Everything under the click, the one it means first: where there is more than one, the others are
        // offered beside the pointer, as in the plan.
        let all = pickAll(at: p)
        if let pr = eng.currentPrompt {
            switch pr.kind {
            case .pick:
                // A command that asks for one object of a kind it names itself is given the nearest.
                let hit = pick(at: p)
                let ref = hit.flatMap { EntityRef($0.0) }
                let w = hit.map { unmap($0.1) }.map { Point2D(x: $0.x, y: $0.y) } ?? .zero
                eng.clickObject(ref, at: w, shift: shift)
                return ref.map { CommandSupport.describe($0, doc) } ?? "nothing"
            case .selection:
                let objects = all.filter { EntityRef($0.target) != nil }
                guard let first = objects.first, let ref = EntityRef(first.target) else { return "nothing" }
                let before = eng.pendingSelection
                let w = unmap(scn(first.point))
                eng.clickObject(ref, at: Point2D(x: w.x, y: w.y), shift: shift)
                offerPickList(objects, at: p, mode: .command(remove: shift, world: Point2D(x: w.x, y: w.y)), before: before, selectionBefore: nil)
                return CommandSupport.describe(ref, doc)
            default:
                return ""
            }
        }
        let hit = all.first.map { ($0.target, scn($0.point)) }
        let before = vs.selectedRefs, selectionBefore = vs.selection
        // The edge of a crop box that is not being edited: its grips come out.
        if eng.currentPrompt == nil, !shift, let box = cropBoxEdge(at: p) {
            doc.commands.pickCropBox(box)
            regionOverlay.needsDisplay = true
            return "crop box"
        }
        guard let (sel, _) = hit else {
            if !shift { doc.commands.endCropBox(); vs.selectedRefs = []; vs.selection = nil }
            return "nothing"
        }
        let text: String
        if let r = EntityRef(sel) {
            if shift {
                if vs.selectedRefs.contains(r) { vs.selectedRefs.removeAll { $0 == r } } else { vs.selectedRefs.append(r) }
            } else {
                vs.selectedRefs = [r]
            }
            text = CommandSupport.describe(r, doc)
        } else {
            vs.selectedRefs = []
            vs.selection = sel
            text = describe(sel, in: doc)
        }
        vs.log(text)
        offerPickList(all, at: p, mode: shift ? .toggle : .replace, before: before, selectionBefore: selectionBefore)
        return text
    }

    func describe(_ sel: Selection, in doc: ProjectDocument) -> String {
        switch sel {
        case .surface(let id): return "Surface \(doc.allSurfaces.first { $0.id == id }?.name ?? "")"
        case .corridor(let id): return "Corridor \(doc.corridor(id)?.name ?? "")"
        case .gradingGroup(let sid, let gid): return "Grading group \(doc.site(sid)?.gradingGroups.first { $0.id == gid }?.name ?? "")"
        case .pipeNetwork(let id): return "Pipe network \(doc.pipeNetwork(id)?.name ?? "")"
        case .hardscape(let id): return "Hardscape \(doc.project.hardscape(id: id)?.name ?? "")"
        default: return ""
        }
    }

    /// Colours the selected objects blue (and restores the rest) in place.
    func applyHighlights() {
        // A view drawn for a sheet or for an agent's picture shows objects in their own colours, not the selection's.
        guard !isPlotting, let vs = document?.viewState else { return }
        var targets = Set(vs.selectedRefs.map(\.selection))
        if let s = vs.selection { targets.insert(s) }
        if let lit = pickListLit { targets.insert(lit) }   // the row of the list the mouse is on
        pointHighlight?.removeFromParentNode(); pointHighlight = nil
        var selectedPoints: [SCNVector3] = []
        for item in picks {
            var on = targets.contains(item.target)
            if !on, let n = item.target.networkID, targets.contains(.pipeNetwork(n)) { on = true }
            switch item.kind {
            case .solid, .line: restyle(item.node, selected: on)
            case .surface: tint(item.node, selected: on)
            case .point: if on { selectedPoints.append(item.vertices[0]) }
            case .cloud: item.node.childNodes.forEach { $0.isHidden = !on }
            }
        }
        if !selectedPoints.isEmpty {
            let n = pointsNode(selectedPoints, exaggeration: 1, mapped: true, color: .systemBlue, size: 7)
            root.addChildNode(n); pointHighlight = n
        }
    }

    private func restyle(_ node: SCNNode, selected: Bool) {
        node.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            for m in g.materials {
                let key = ObjectIdentifier(m)
                if selected {
                    if baseColors[key] == nil { baseColors[key] = m.diffuse.contents ?? NSColor.white }
                    m.diffuse.contents = NSColor.systemBlue
                } else if let c = baseColors[key] {
                    m.diffuse.contents = c
                }
            }
        }
    }

    private func tint(_ node: SCNNode, selected: Bool) {
        node.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            for m in g.materials { m.emission.contents = selected ? NSColor.systemBlue.withAlphaComponent(0.5) : NSColor.black }
        }
    }

    /// An invisible, hit-testable box over a point cloud with a blue outline
    /// child shown while the cloud is selected.
    private func cloudBox(_ b: Bounds2D, z: ClosedRange<Double>, exaggeration ex: Double, target: Selection) -> SCNNode {
        let h = max((z.upperBound - z.lowerBound) * ex, 0.01)
        let box = SCNBox(width: CGFloat(max(b.width, 0.01)), height: CGFloat(h), length: CGFloat(max(b.height, 0.01)), chamferRadius: 0)
        let mat = SCNMaterial(); mat.colorBufferWriteMask = []; mat.writesToDepthBuffer = false; mat.isDoubleSided = true
        box.materials = [mat]
        let node = SCNNode(geometry: box)
        node.position = map(Point3D(x: b.center.x, y: b.center.y, z: (z.lowerBound + z.upperBound) / 2), exaggeration: ex)
        let hx = CGFloat(b.width / 2), hy = CGFloat(h / 2), hz = CGFloat(b.height / 2)
        let c: [SCNVector3] = [SCNVector3(-hx, -hy, -hz), SCNVector3(hx, -hy, -hz), SCNVector3(hx, -hy, hz), SCNVector3(-hx, -hy, hz), SCNVector3(-hx, hy, -hz), SCNVector3(hx, hy, -hz), SCNVector3(hx, hy, hz), SCNVector3(-hx, hy, hz)]
        let idx: [Int32] = [0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7]
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: c)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let wm = SCNMaterial(); wm.lightingModel = .constant; wm.diffuse.contents = NSColor.systemBlue
        geo.materials = [wm]
        let wire = SCNNode(geometry: geo); wire.isHidden = true
        node.addChildNode(wire)
        register(node, target, .cloud)
        return node
    }


    /// Adds a drawing's content under `parent` (the host, or a faded external
    /// reference, whose every object picks as the reference itself).
    private func addContent(_ project: Project, into parent: SCNNode, doc: ProjectDocument, vs: ViewState, ex: Double, zlo: Double, zhi: Double, zmid: Double, reference: Selection?) {
        let isReference = reference != nil
        func pick(_ node: SCNNode, _ target: Selection, _ kind: PickItem.Kind, vertices: [SCNVector3] = [], closed: Bool = false) {
            register(node, reference ?? target, kind, vertices: vertices, closed: closed)
        }
        func line(_ pts: [Point3D], color: NSColor, closed: Bool, target: Selection) -> SCNNode {
            let n = lineNode(pts, color: color, exaggeration: ex, closed: closed)
            pick(n, target, .line, vertices: pts.map { map($0, exaggeration: ex) }, closed: closed)
            return n
        }
        // Where object snaps land: each at the true place of the thing (lines are drawn a touch above the
        // ground so they show; a snap gives the ground's own elevation).
        func snap(_ w: Point3D, _ mode: SnapCandidate3D.Mode, _ label: String, weight: Float = 0) {
            let v = map(w, exaggeration: ex)
            snapCandidates.append(SnapCandidate3D(scene: SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)), world: w, mode: mode, label: label, weight: weight))
        }
        func snapPath(_ pts: [Point3D], closed: Bool, label: String, midpoints: Bool = true) {
            for q in pts { snap(q, .endpoint, label) }
            guard midpoints, pts.count >= 2 else { return }
            for i in 1..<(closed ? pts.count + 1 : pts.count) {
                let a = pts[i - 1], b = pts[i % pts.count]
                snap(Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2), .midpoint, label, weight: 0.3)
            }
        }
        /// The corners and edges of a solid: every corner an Endpoint, the middle of every edge a Midpoint,
        /// and the edges themselves for Nearest. `name` says what a corner or an edge is, by the indices of
        /// the mesh's vertices (nil: leave it out).
        func snapSolid(_ mesh: HardscapeBuilder.Mesh, weight: Float = 0, corner: (Int) -> String?, edge: (Int, Int) -> String?) {
            let creases = mesh.creases()
            for i in creases.corners { if let label = corner(i) { snap(mesh.vertices[i], .endpoint, label, weight: weight) } }
            for (i, j) in creases.edges {
                guard let label = edge(i, j) else { continue }
                let a = mesh.vertices[i], b = mesh.vertices[j]
                snap(Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2), .midpoint, label + ", middle", weight: weight + 0.3)
                snapEdges.append(SnapEdge3D(a: vec(map(a, exaggeration: ex)), b: vec(map(b, exaggeration: ex)), label: label))
            }
        }
        let seeThrough = vs.showPipeNetworks && project.pipeNetworks.contains { !project.isHidden($0.id) && (!$0.runs.isEmpty || !$0.structures.isEmpty) }
        for s in project.surfaces where !project.isHidden(s.id) {
            // Ground goes see-through when there are pipes to look at underneath.
            let n = surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: nil, translucent: seeThrough)
            register(n, reference ?? .surface(s.id), .surface, translucent: seeThrough)
            parent.addChildNode(n)
            // The corners of the triangles, after everything else: a vertex of a line on the ground wins.
            if s.vertices.count <= 250_000 { for v in s.vertices { snap(v, .endpoint, "Surface vertex", weight: 0.45) } }
        }
        if !isReference {
            // Corridor and grading surfaces pick as their corridor / grading group.
            var derived: [(TinSurface, Selection)] = []
            for c in project.corridors where !project.isHidden(c.id) {
                let m = doc.cache.corridorModel(for: c, project: project)
                if let t = m.topSurface { derived.append((t, .corridor(c.id))) }
                if let d = m.datumSurface { derived.append((d, .corridor(c.id))) }
            }
            for site in project.sites {
                for g in site.gradingGroups { if let s = doc.cache.gradingModel(for: g, site: site, project: project).surface { derived.append((s, .gradingGroup(site: site.id, group: g.id))) } }
            }
            for (s, target) in derived {
                // What the design made snaps like the ground does: at the corners of its triangles.
                if s.vertices.count <= 250_000 {
                    let label: String
                    if case .corridor = target { label = s.name.hasSuffix("Datum") ? "Corridor datum" : "Corridor surface" } else { label = "Grading surface" }
                    for v in s.vertices { snap(v, .endpoint, label, weight: 0.4) }
                }
                let color: NSColor = s.name.hasSuffix("Datum") ? NSColor(calibratedRed: 0.55, green: 0.4, blue: 0.25, alpha: 1) : (s.description.hasPrefix("Grading") ? NSColor(calibratedRed: 0.75, green: 0.65, blue: 0.4, alpha: 1) : NSColor(calibratedWhite: 0.45, alpha: 1))
                if s.name.hasSuffix("Datum") && vs.shadeSurfaces3D { continue }  // hidden under the top surface
                let n = surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: color)
                pick(n, target, .surface)
                parent.addChildNode(n)
            }
        }
        // Plain AutoCAD entities at their elevation.
        let hidden = isReference ? [] : doc.hiddenRefs
        for top in project.entities where project.isLayerVisible(top.layer) && !hidden.contains(.drawing(top.id)) {
            for e in doc.cache.resolved(top, project: project) where project.isLayerVisible(e.layer) {
                let (r, g, b) = ACIPalette.rgb(project.effectiveColor(of: e))
                let color = NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
                let pts = e.polylinePoints(chordTolerance: 0.1)
                func at(_ q: Point2D) -> Point3D { Point3D(x: q.x, y: q.y, z: e.elevation) }
                if case .point(let q) = e.geometry { snap(at(q), .node, "Node") }
                for q in e.endpoints { snap(at(q), .endpoint, "Endpoint") }
                for q in e.midpoints { snap(at(q), .midpoint, "Midpoint", weight: 0.3) }
                for q in e.centers { snap(at(q), .center, "Center", weight: 0.3) }
                guard pts.count >= 2 else { continue }
                parent.addChildNode(line(pts.map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }, color: color, closed: e.isClosed && pts.count > 2, target: .entity(top.id)))
            }
        }
        // Alignments draped on their layout profile (else EG profile, else surface).
        for a in project.alignments {
            let g = doc.cache.geometry(for: a)
            let prof = a.profiles.first { $0.kind == .layout } ?? a.profiles.first
            var pts: [Point3D] = []
            var s = g.startingStation
            let step = max(g.length / 400, 0.5)
            while s <= g.endStation + 1e-9 {
                if let (p, _) = g.point(at: s) {
                    let z = prof.flatMap { ProfileGeometry.elevation(of: $0, at: s) } ?? doc.elevation(at: p)?.0 ?? zmid
                    pts.append(Point3D(x: p.x, y: p.y, z: z + 0.1))
                }
                s += step
            }
            for q in [pts.first, pts.last].compactMap({ $0 }) { snap(Point3D(x: q.x, y: q.y, z: q.z - 0.1), .endpoint, "Alignment end") }
            parent.addChildNode(line(pts, color: NSColor(calibratedRed: 0.95, green: 0.3, blue: 0.25, alpha: 1), closed: false, target: .alignment(a.id)))
        }
        if vs.showCorridors, !isReference {
            for c in project.corridors where !project.isHidden(c.id) {
                let m = doc.cache.corridorModel(for: c, project: project)
                for fl in m.featureLines {
                    parent.addChildNode(line(fl.points.map { Point3D(x: $0.x, y: $0.y, z: $0.z + 0.05) }, color: CodeColors.color(for: fl.code), closed: false, target: .corridor(c.id)))
                    snapPath(fl.points, closed: false, label: "Corridor \(fl.code)", midpoints: false)
                }
            }
        }
        if vs.showParcels {
            for site in project.sites {
                for p in site.parcels where p.vertices.count >= 2 {
                    let pts = p.vertices.map { v in Point3D(x: v.x, y: v.y, z: (doc.elevation(at: v)?.0 ?? zmid) + 0.3) }
                    parent.addChildNode(line(pts, color: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1), closed: p.vertices.count >= 3, target: .parcel(site: site.id, parcel: p.id)))
                    snapPath(pts.map { Point3D(x: $0.x, y: $0.y, z: $0.z - 0.3) }, closed: p.vertices.count >= 3, label: "Parcel corner")
                }
            }
        }
        if vs.showFeatureLines {
            for site in project.sites {
                for fl in site.featureLines where fl.points.count >= 2 && !hidden.contains(.featureLine(site: site.id, line: fl.id)) {
                    parent.addChildNode(line(fl.points, color: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1), closed: fl.closed, target: .featureLine(site: site.id, line: fl.id)))
                    snapPath(fl.points, closed: fl.closed, label: "Feature line")
                }
                for g in (isReference ? [] : site.gradingGroups) {
                    let m = doc.cache.gradingModel(for: g, site: site, project: project)
                    for gm in m.gradings where gm.daylight.count >= 2 {
                        parent.addChildNode(line(gm.daylight, color: .systemCyan, closed: gm.closed, target: .gradingGroup(site: site.id, group: g.id)))
                        snapPath(gm.daylight, closed: gm.closed, label: "Daylight", midpoints: false)
                    }
                }
            }
        }
        // A hardscape that is switched off still shows the surfaces it lists that are on: its finish surface,
        // finish grade and subgrade, each in its own tone. (With the hardscape on they are inside its solids.)
        if !isReference {
            for h in project.hardscapes where project.isHidden(h.id) && !h.listedLevels.isEmpty {
                let m = doc.cache.hardscapeModel(for: h, project: project)
                guard m.isValid else { continue }
                for level in h.listedLevels where !project.isHidden(h.surfaceID(level)) {
                    let s = m.surface(level, unit: project.linearUnit)
                    let tone = AppCommands.pavingColor(level == .finishSurface ? (h.section.surface?.material ?? .concrete) : (level == .finishGrade ? .aggregate : .soil))
                    let n = surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: tone)
                    pick(n, .surface(s.id), .surface)
                    parent.addChildNode(n)
                    for v in s.vertices { snap(v, .endpoint, level.label, weight: 0.2) }
                }
            }
        }
        // Hardscapes: each course of the pavement a solid in its material's colour, as it goes to IFC.
        for h in project.hardscapes where !project.isHidden(h.id) {
            let m = isReference ? HardscapeBuilder.build(h, project: project) : doc.cache.hardscapeModel(for: h, project: project)
            guard m.isValid else { continue }
            let node = SCNNode()
            for q in m.layers where q.layer.thickness > 0 {
                node.addChildNode(solidNode(m.solid(of: q), color: AppCommands.pavingColor(q.layer.material), exaggeration: ex))
            }
            // Curbs and thickened edges, a shade off the slab so they read against it.
            // A thickened edge is under the slab, so it is darker again: from below it must not pass for the slab.
            let curbColor = AppCommands.pavingColor(.concrete).blended(withFraction: 0.12, of: .black) ?? AppCommands.pavingColor(.concrete)
            let edgeColor = AppCommands.pavingColor(.concrete).blended(withFraction: 0.34, of: .black) ?? curbColor
            // A hair larger than it is, so that where a curb's face lies in the plane of the slab's edge or top
            // (a curb inside the perimeter, a flush band) the curb is what shows, without flicker.
            let hair = project.linearUnit.isMetric ? 0.0012 : 0.004
            for c in m.curbs { if let mesh = c.solid(inflatedBy: hair) { node.addChildNode(solidNode(mesh, color: c.section.kind == .thickenedEdge ? edgeColor : curbColor, exaggeration: ex)) } }
            register(node, reference ?? .hardscape(h.id), .solid)
            parent.addChildNode(node)
            // The pavement snaps at every corner of every course, top and bottom, each named for the level
            // it is on (Finish Surface, Finish Grade, Subgrade, or the top of a course between), at the
            // middle of every edge, and along the edges; so do the curbs and thickened edges. The top is
            // first in line, then each level down.
            func level(_ depth: Double) -> String {
                let tol = project.linearUnit.isMetric ? 1e-5 : 3e-5
                if depth < tol { return HardscapeLevel.finishSurface.label }
                if abs(depth - h.section.totalThickness) < tol { return HardscapeLevel.subgrade.label }
                if h.section.hasBase, abs(depth - h.section.pavingThickness) < tol { return HardscapeLevel.finishGrade.label }
                return m.layers.first { abs($0.top - depth) < tol }.map { "Top of " + $0.layer.material.label.lowercased() } ?? "Hardscape"
            }
            let courses = m.layers.filter { $0.layer.thickness > 0 }
            for (k, q) in courses.enumerated() {
                let mesh = m.solid(of: q), n = mesh.vertices.count / 2
                let top = level(q.top), bottom = level(q.bottom)
                // A course's top is the bottom of the one above it: counted once.
                snapSolid(mesh, weight: Float(k) * 0.04 + 0.02,
                          corner: { $0 < n ? (k == 0 ? top : nil) : bottom },
                          edge: { i, j in
                              if i < n, j < n { return k == 0 ? top + " edge" : nil }
                              if i >= n, j >= n { return bottom + " edge" }
                              return "Hardscape side"
                          })
            }
            for c in m.curbs {
                guard let mesh = c.mesh, !c.profile.isEmpty else { continue }
                let name = c.section.kind.label
                // The highest corners of a curb's section are the top of the curb; the rest say what they belong to.
                let stands = c.section.kind == .vertical || c.section.kind == .curbAndGutter
                let high = c.profile.map(\.z).max() ?? 0, count = c.profile.count
                func isTop(_ i: Int) -> Bool { stands && c.profile[i % count].z >= high - 1e-9 }
                // Where a curb's corner is also a corner of the pavement, the pavement's level is what is named.
                snapSolid(mesh, weight: 0.12,
                          corner: { isTop($0) ? "Top of curb" : name },
                          edge: { i, j in isTop(i) && isTop(j) ? "Top of curb" : name + " edge" })
            }
        }
        if vs.showPipeNetworks {
            for n in project.pipeNetworks where !project.isHidden(n.id) {
                parent.addChildNode(networkNode(n, exaggeration: ex, project: project, reference: reference, hidden: hidden))
                // Pipes snap at each vertex to the invert, the middle and the outside top and bottom (cover and
                // clearance are measured from those); structures at the rim and the sump.
                for r in n.runs where r.points.count >= 2 && !hidden.contains(.pipeRun(network: n.id, run: r.id)) {
                    guard let t = project.pipeCatalog.type(id: r.pipeTypeID) else { continue }
                    let centre = t.insideRise / 2, half = t.outerHeight / 2
                    for v in r.points {
                        snap(v, .endpoint, "Pipe invert")
                        snap(Point3D(x: v.x, y: v.y, z: v.z + centre + half), .endpoint, "Top of pipe", weight: 0.05)
                        snap(Point3D(x: v.x, y: v.y, z: v.z + centre), .endpoint, "Pipe centre", weight: 0.1)
                        snap(Point3D(x: v.x, y: v.y, z: v.z + centre - half), .endpoint, "Bottom of pipe", weight: 0.15)
                    }
                    for i in 1..<r.points.count {
                        let a = r.points[i - 1], b = r.points[i]
                        let m = Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2)
                        snap(Point3D(x: m.x, y: m.y, z: m.z + centre + half), .midpoint, "Top of pipe, middle", weight: 0.3)
                        snap(m, .midpoint, "Pipe invert, middle", weight: 0.35)
                    }
                }
                for st in n.structures where !hidden.contains(.structure(network: n.id, structure: st.id)) {
                    snap(Point3D(x: st.location.x, y: st.location.y, z: st.rimElevation), .node, "Rim")
                    snap(Point3D(x: st.location.x, y: st.location.y, z: n.sumpElevation(of: st, catalog: project.structureCatalog)), .node, "Sump")
                }
            }
        }
        if vs.showPoints, !project.points.isEmpty, project.points.count <= 50_000 {
            let shown = project.points.filter { !hidden.contains(.cogoPoint($0.id)) }
            parent.addChildNode(pointsNode(shown.map(\.location), exaggeration: ex))
            // One pick item per point, so a click selects the point itself.
            for pt in shown {
                picks.append(PickItem(target: reference ?? .point(pt.id), kind: .point, node: parent, vertices: [map(pt.location, exaggeration: ex)], closed: false))
                snap(pt.location, .node, "Point")
            }
        }
    }

    private func surfaceNode(_ s: TinSurface, exaggeration: Double, ramp: (Double, Double), shaded: Bool, wireframe: Bool, solid: NSColor?, translucent: Bool = false) -> SCNNode {
        let node = SCNNode()
        guard !s.triangles.isEmpty else { return node }
        var verts: [SCNVector3] = []
        var colors: [SCNVector3] = []
        verts.reserveCapacity(s.vertices.count)
        let span = max(ramp.1 - ramp.0, 1e-9)
        let solidRGB: (CGFloat, CGFloat, CGFloat)? = solid.flatMap { $0.usingColorSpace(.sRGB) }.map { ($0.redComponent, $0.greenComponent, $0.blueComponent) }
        for v in s.vertices {
            verts.append(map(v, exaggeration: exaggeration))
            let c = solidRGB ?? Self.rampColor((v.z - ramp.0) / span)
            colors.append(SCNVector3(c.0, c.1, c.2))
        }
        // Flat-ish lighting via per-vertex normals accumulated from faces.
        var normals = [SIMD3<Float>](repeating: .zero, count: s.vertices.count)
        var indices: [Int32] = []
        indices.reserveCapacity(s.triangles.count * 3)
        for t in s.triangles {
            let a = verts[t.a], b = verts[t.b], c = verts[t.c]
            let u = SIMD3<Float>(Float(b.x - a.x), Float(b.y - a.y), Float(b.z - a.z))
            let w = SIMD3<Float>(Float(c.x - a.x), Float(c.y - a.y), Float(c.z - a.z))
            var n = simd_cross(u, w)
            if n.y < 0 { n = -n }  // all faces face up
            normals[t.a] += n; normals[t.b] += n; normals[t.c] += n
            // Winding so the up-facing side is the front.
            if simd_cross(u, w).y >= 0 { indices += [Int32(t.a), Int32(t.b), Int32(t.c)] } else { indices += [Int32(t.a), Int32(t.c), Int32(t.b)] }
        }
        let normalVectors = normals.map { n -> SCNVector3 in let l = simd_length(n); return l > 0 ? SCNVector3(CGFloat(n.x / l), CGFloat(n.y / l), CGFloat(n.z / l)) : SCNVector3(0, 1, 0) }
        let vSource = SCNGeometrySource(vertices: verts)
        let nSource = SCNGeometrySource(normals: normalVectors)
        let cSource: SCNGeometrySource
        if translucent {
            // Vertex alpha, so the pipes below show through the ground.
            let c4 = colors.map { SIMD4<Float>(Float($0.x), Float($0.y), Float($0.z), 0.4) }
            let cData = Data(bytes: c4, count: c4.count * MemoryLayout<SIMD4<Float>>.stride)
            cSource = SCNGeometrySource(data: cData, semantic: .color, vectorCount: c4.count, usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride)
        } else {
            let cData = Data(bytes: colors, count: colors.count * MemoryLayout<SCNVector3>.stride)
            cSource = SCNGeometrySource(data: cData, semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: MemoryLayout<CGFloat>.size, dataOffset: 0, dataStride: MemoryLayout<SCNVector3>.stride)
        }
        if shaded {
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geo = SCNGeometry(sources: [vSource, nSource, cSource], elements: [element])
            let mat = SCNMaterial()
            mat.lightingModel = .lambert
            mat.isDoubleSided = true
            if translucent { mat.blendMode = .alpha; mat.transparencyMode = .aOne; mat.writesToDepthBuffer = false; node.renderingOrder = 10 }
            mat.diffuse.contents = NSColor.white
            geo.materials = [mat]
            node.addChildNode(SCNNode(geometry: geo))
        }
        if wireframe || !shaded {
            var lines: [Int32] = []
            var seen = Set<UInt64>()
            for t in s.triangles {
                for (i, j) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                    let key = UInt64(min(i, j)) << 32 | UInt64(max(i, j))
                    if seen.insert(key).inserted { lines += [Int32(i), Int32(j)] }
                }
            }
            let element = SCNGeometryElement(indices: lines, primitiveType: .line)
            let geo = SCNGeometry(sources: [vSource], elements: [element])
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = shaded ? NSColor(calibratedWhite: 0, alpha: 0.35) : (solid ?? NSColor(calibratedRed: 0.3, green: 0.7, blue: 0.4, alpha: 1))
            geo.materials = [mat]
            node.addChildNode(SCNNode(geometry: geo))
        }
        return node
    }

    /// Blue → green → yellow → red elevation ramp (Civil 3D "Elevations" analysis).
    static func rampColor(_ t: Double) -> (CGFloat, CGFloat, CGFloat) {
        let x = max(0, min(1, t))
        let stops: [(Double, (CGFloat, CGFloat, CGFloat))] = [(0, (0.15, 0.35, 0.85)), (0.33, (0.2, 0.75, 0.35)), (0.66, (0.95, 0.85, 0.2)), (1, (0.85, 0.2, 0.15))]
        for i in 0..<(stops.count - 1) where x <= stops[i + 1].0 {
            let (t0, c0) = stops[i], (t1, c1) = stops[i + 1]
            let f = CGFloat((x - t0) / (t1 - t0))
            return (c0.0 + (c1.0 - c0.0) * f, c0.1 + (c1.1 - c0.1) * f, c0.2 + (c1.2 - c0.2) * f)
        }
        return stops.last!.1
    }

    /// A closed triangle mesh as a flat-shaded solid: every face has its own corners and its own normal,
    /// so the edges between top, sides and bottom stay crisp.
    private func solidNode(_ mesh: HardscapeBuilder.Mesh, color: NSColor, exaggeration: Double) -> SCNNode {
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], indices: [Int32] = []
        verts.reserveCapacity(mesh.triangles.count * 3)
        for t in mesh.triangles {
            let a = map(mesh.vertices[t.a], exaggeration: exaggeration), b = map(mesh.vertices[t.b], exaggeration: exaggeration), c = map(mesh.vertices[t.c], exaggeration: exaggeration)
            let u = SIMD3<Double>(Double(b.x - a.x), Double(b.y - a.y), Double(b.z - a.z)), w = SIMD3<Double>(Double(c.x - a.x), Double(c.y - a.y), Double(c.z - a.z))
            var n = simd_cross(u, w)
            let len = simd_length(n)
            guard len > 1e-12 else { continue }
            n /= len
            let base = Int32(verts.count)
            verts += [a, b, c]
            normals += [SCNVector3(n.x, n.y, n.z), SCNVector3(n.x, n.y, n.z), SCNVector3(n.x, n.y, n.z)]
            indices += [base, base + 1, base + 2]
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals)], elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let mat = SCNMaterial()
        mat.lightingModel = .lambert
        mat.diffuse.contents = color
        mat.isDoubleSided = true
        geo.materials = [mat]
        return SCNNode(geometry: geo)
    }

    private func lineNode(_ pts: [Point3D], color: NSColor, exaggeration: Double, closed: Bool) -> SCNNode {
        guard pts.count >= 2 else { return SCNNode() }
        let verts = pts.map { map($0, exaggeration: exaggeration) }
        var idx: [Int32] = []
        for i in 0..<(verts.count - 1) { idx += [Int32(i), Int32(i + 1)] }
        if closed { idx += [Int32(verts.count - 1), 0] }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let mat = SCNMaterial(); mat.lightingModel = .constant; mat.diffuse.contents = color
        geo.materials = [mat]
        return SCNNode(geometry: geo)
    }

    private func pointsNode(_ pts: [Point3D], exaggeration: Double) -> SCNNode {
        pointsNode(pts.map { map($0, exaggeration: exaggeration) }, exaggeration: exaggeration, mapped: true, color: NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1), size: 3)
    }

    private func pointsNode(_ verts: [SCNVector3], exaggeration: Double, mapped: Bool, color: NSColor, size: CGFloat) -> SCNNode {
        let element = SCNGeometryElement(indices: (0..<Int32(verts.count)).map { $0 }, primitiveType: .point)
        element.pointSize = size
        element.minimumPointScreenSpaceRadius = size / 2
        element.maximumPointScreenSpaceRadius = size
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)], elements: [element])
        let mat = SCNMaterial(); mat.lightingModel = .constant; mat.diffuse.contents = color
        if size > 3 { mat.readsFromDepthBuffer = false }
        geo.materials = [mat]
        let n = SCNNode(geometry: geo)
        if size > 3 { n.renderingOrder = 20 }
        return n
    }

    private func gridNode(bounds b: Bounds2D, z: Double, exaggeration: Double) -> SCNNode {
        let span = max(b.width, b.height)
        let p = pow(10, floor(log10(max(span / 8, 1))))
        let step = [1.0, 2.0, 5.0].map { $0 * p }.first { span / $0 <= 12 } ?? p * 10
        var verts: [SCNVector3] = []
        var x = floor(b.minX / step) * step
        while x <= b.maxX { verts.append(map(Point3D(x: x, y: b.minY, z: z - 0.5), exaggeration: exaggeration)); verts.append(map(Point3D(x: x, y: b.maxY, z: z - 0.5), exaggeration: exaggeration)); x += step }
        var y = floor(b.minY / step) * step
        while y <= b.maxY { verts.append(map(Point3D(x: b.minX, y: y, z: z - 0.5), exaggeration: exaggeration)); verts.append(map(Point3D(x: b.maxX, y: y, z: z - 0.5), exaggeration: exaggeration)); y += step }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)], elements: [SCNGeometryElement(indices: (0..<Int32(verts.count)).map { $0 }, primitiveType: .line)])
        let mat = SCNMaterial(); mat.lightingModel = .constant; mat.diffuse.contents = NSColor(calibratedWhite: 1, alpha: 0.12)
        geo.materials = [mat]
        return SCNNode(geometry: geo)
    }

    /// Puts a part's snap features (drawing coordinates) on the snap lists. Centres come before the corners
    /// and quadrants round them, and all of them after the rim, sump and inverts that sit at the same places.
    private func addSnaps(_ f: SolidSnaps, exaggeration ex: Double, weight: Float = 0.2) {
        for s in f.spots {
            let mode: SnapCandidate3D.Mode, extra: Float
            switch s.mode {
            case .endpoint: mode = .endpoint; extra = 0
            case .midpoint: mode = .midpoint; extra = 0.25
            case .center: mode = .center; extra = -0.1
            case .quadrant: mode = .quadrant; extra = 0.1
            case .intersection: mode = .intersection; extra = 0
            }
            let v = map(s.point, exaggeration: ex)
            snapCandidates.append(SnapCandidate3D(scene: SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)), world: s.point, mode: mode, label: s.label, weight: weight + extra))
        }
        for e in f.edges { snapEdges.append(SnapEdge3D(a: vec(map(e.a, exaggeration: ex)), b: vec(map(e.b, exaggeration: ex)), label: e.label)) }
        for c in f.circles {
            // The mapping to the scene is linear, so a radius maps as the difference of two points.
            let o = vec(map(c.centre, exaggeration: ex))
            func arm(_ d: Point3D) -> SIMD3<Double> { vec(map(Point3D(x: c.centre.x + d.x, y: c.centre.y + d.y, z: c.centre.z + d.z), exaggeration: ex)) - o }
            snapCircles.append(SnapCircle3D(centre: o, u: arm(c.u), v: arm(c.v), label: c.label))
        }
    }

    private func partColor(_ p: StructurePart) -> NSColor {
        let m = p.material.lowercased()
        if m.contains("iron") || m.contains("steel") { return NSColor(calibratedWhite: 0.3, alpha: 1) }
        if m.contains("pvc") || m.contains("hdpe") || m.contains("plastic") { return NSColor(calibratedWhite: 0.92, alpha: 1) }
        return NSColor(calibratedWhite: 0.7, alpha: 1)
    }

    /// Pipe runs as true-size cylinders (boxes for box sections) along each
    /// segment and structures as their catalog parts stacked from the rim.
    private func networkNode(_ n: PipeNetwork, exaggeration: Double, project: Project, reference: Selection?, hidden: Set<EntityRef>) -> SCNNode {
        let node = SCNNode()
        for s in n.structures where !hidden.contains(.structure(network: n.id, structure: s.id)) {
            guard let t = project.structureCatalog.type(id: s.structureTypeID) else { continue }
            let sump = n.sumpElevation(of: s, catalog: project.structureCatalog)
            let sNode = SCNNode()
            for placed in project.structureCatalog.stack(t, rim: s.rimElevation, sump: sump) {
                let p = placed.part
                let h = CGFloat(max(placed.height, 0.01) * exaggeration)
                let geo: SCNGeometry
                switch p.shape {
                case .box, .slab, .grate: geo = SCNBox(width: CGFloat(p.length), height: h, length: CGFloat(p.width), chamferRadius: 0)
                case .cylinder, .frameAndCover: geo = SCNCylinder(radius: CGFloat(p.length / 2), height: h)
                case .cone: geo = SCNCone(topRadius: CGFloat(p.topDiameter / 2), bottomRadius: CGFloat(p.length / 2), height: h)
                }
                let mat = SCNMaterial()
                mat.diffuse.contents = partColor(p)
                geo.materials = [mat]
                let pn = SCNNode(geometry: geo)
                let mid = (placed.top + placed.bottom) / 2
                pn.position = SCNVector3(CGFloat(placed.placement.offsetX), CGFloat((mid - origin.z) * exaggeration), CGFloat(-placed.placement.offsetY))
                pn.eulerAngles.y = CGFloat(placed.placement.rotation * .pi / 180)
                sNode.addChildNode(pn)
            }
            if !t.solids.isEmpty {
                // The part's own shape (a bend, a valve, a hydrant) from where it sits: on the pipe or at the rim.
                for atRim in [false, true] {
                    let solids = t.solids.filter { $0.atRim == atRim }
                    guard !solids.isEmpty else { continue }
                    let own = CatalogSolidDrawing.node(solids, exaggeration: exaggeration) { CatalogSolidDrawing.color(for: $0.material) }
                    let z = atRim ? s.rimElevation : project.structureCatalog.originElevation(of: t, rim: s.rimElevation, sump: sump)
                    own.position.y = CGFloat((z - origin.z) * exaggeration)
                    sNode.addChildNode(own)
                }
            }
            sNode.position = SCNVector3(CGFloat(s.location.x - origin.x), 0, CGFloat(-(s.location.y - origin.y)))
            sNode.eulerAngles.y = CGFloat(s.rotation * .pi / 180)
            register(sNode, reference ?? .structure(network: n.id, structure: s.id), .solid)
            node.addChildNode(sNode)
            // What the structure offers the cursor, worked out from its parts and not from the facets they are
            // drawn with: the corners and edges of its boxes; for round parts the centre of every joint, the
            // circle there and, at the top and bottom of the stack and the open ends of a fitting, the four
            // points round it; where a bend's centre lines meet.
            addSnaps(project.structureCatalog.snaps(of: t, rim: s.rimElevation, sump: sump).placed(at: s.location, rotation: s.rotation), exaggeration: exaggeration)
            // And where each pipe passes through its outside face.
            for x in n.wallCrossings(of: s, catalog: project.structureCatalog) {
                guard let run = n.runs.first(where: { $0.id == x.runID }), !hidden.contains(.pipeRun(network: n.id, run: run.id)), let pt = project.pipeCatalog.type(id: run.pipeTypeID) else { continue }
                let centre = pt.insideRise / 2, half = pt.outerHeight / 2
                var spots = SolidSnaps()
                spots.spots = [SolidSnaps.Spot(point: x.invert, mode: .endpoint, label: "Pipe invert at wall"),
                               SolidSnaps.Spot(point: Point3D(x: x.invert.x, y: x.invert.y, z: x.invert.z + centre + half), mode: .endpoint, label: "Top of pipe at wall"),
                               SolidSnaps.Spot(point: Point3D(x: x.invert.x, y: x.invert.y, z: x.invert.z + centre), mode: .endpoint, label: "Pipe centre at wall")]
                addSnaps(spots, exaggeration: exaggeration, weight: 0.08)
            }
        }
        for r in n.runs where r.points.count >= 2 && !hidden.contains(.pipeRun(network: n.id, run: r.id)) {
            guard let t = project.pipeCatalog.type(id: r.pipeTypeID) else { continue }
            let color = CodeColors.aci(t.color)
            let centre = t.insideRise / 2
            let rNode = SCNNode()
            register(rNode, reference ?? .pipe(network: n.id, pipe: r.id), .solid)
            node.addChildNode(rNode)
            for i in 1..<r.points.count {
                let a = r.points[i - 1], b = r.points[i]
                let pa = map(Point3D(x: a.x, y: a.y, z: a.z + centre), exaggeration: exaggeration)
                let pb = map(Point3D(x: b.x, y: b.y, z: b.z + centre), exaggeration: exaggeration)
                let dx = pb.x - pa.x, dy = pb.y - pa.y, dz = pb.z - pa.z
                let len = (dx * dx + dy * dy + dz * dz).squareRoot()
                guard len > 0 else { continue }
                let geo: SCNGeometry = t.shape == .rectangular
                    ? SCNBox(width: CGFloat(t.outerDiameter), height: len, length: CGFloat(t.outerHeight), chamferRadius: 0)
                    : SCNCylinder(radius: CGFloat(max(t.outerDiameter / 2, 0.01)), height: len)
                geo.firstMaterial?.diffuse.contents = color
                let pn = SCNNode(geometry: geo)
                pn.position = SCNVector3((pa.x + pb.x) / 2, (pa.y + pb.y) / 2, (pa.z + pb.z) / 2)
                let dir = simd_normalize(SIMD3<Float>(Float(dx), Float(dy), Float(dz)))
                let up = SIMD3<Float>(0, 1, 0)
                let axis = simd_cross(up, dir)
                let dot = simd_dot(up, dir)
                if simd_length(axis) > 1e-6 {
                    pn.simdOrientation = simd_quatf(angle: acos(max(-1, min(1, dot))), axis: simd_normalize(axis))
                } else if dot < 0 {
                    pn.eulerAngles = SCNVector3(Double.pi, 0, 0)
                }
                rNode.addChildNode(pn)
            }
            if t.shape == .circular, r.points.count > 2 {
                for v in r.points.dropFirst().dropLast() {
                    let sph = SCNSphere(radius: CGFloat(max(t.outerDiameter / 2, 0.01)))
                    sph.firstMaterial?.diffuse.contents = color
                    let jn = SCNNode(geometry: sph)
                    jn.position = map(Point3D(x: v.x, y: v.y, z: v.z + centre), exaggeration: exaggeration)
                    rNode.addChildNode(jn)
                }
            }
        }
        return node
    }
}
