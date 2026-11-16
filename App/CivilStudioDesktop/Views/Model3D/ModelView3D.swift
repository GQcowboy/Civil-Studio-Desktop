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
        return v
    }

    func updateNSView(_ nsView: ModelSCNView, context: Context) {
        nsView.document = document
        nsView.rebuildIfNeeded()
        nsView.refreshCloudSelectionIfNeeded()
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
    private var origin = Point3D(x: 0, y: 0, z: 0)
    private var extent: Double = 100
    private let root = SCNNode()
    private var cameraNode = SCNNode()

    // Orbit camera (AutoCAD 3DORBIT / wheel conventions): the camera looks at
    // `target` from `distance` away, turned by yaw (about the vertical) and
    // pitch (above the horizon).
    private var target = SCNVector3(0, 0, 0)
    private(set) var distance: Double = 200
    private var yaw = Double.pi / 4
    private var pitch = 0.55
    private var dragLast: CGPoint?
    private var downPoint: CGPoint?
    private var dragMoved = false
    /// A point cloud region being drawn for a region prompt (window drag or polygon corners), shown by the overlay.
    private let regionOverlay = RegionOverlayView()
    private var regionPoints: [CGPoint] = []
    private var regionDragStart: CGPoint?
    private var cloudSelectionHash = 0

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
    }
    private var picks: [PickItem] = []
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
        camera.zNear = 0.5
        camera.zFar = 100_000
        camera.fieldOfView = 50
        cameraNode.camera = camera
        s.rootNode.addChildNode(cameraNode)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light!.type = .ambient; ambient.light!.intensity = 450
        s.rootNode.addChildNode(ambient)
        let sun = SCNNode(); sun.light = SCNLight(); sun.light!.type = .directional; sun.light!.intensity = 900
        sun.eulerAngles = SCNVector3(-Double.pi / 3, Double.pi / 5, 0)
        s.rootNode.addChildNode(sun)
        scene = s
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        antialiasingMode = .multisampling4X
        pointOfView = cameraNode
        usesReverseZ = false
        delegate = self
        regionOverlay.frame = bounds
        regionOverlay.autoresizingMask = [.width, .height]
        addSubview(regionOverlay)
        updateCamera()
    }

    // MARK: Point cloud regions (POINTCLOUDSELECT in the 3D view)

    /// The pyramid from the eye through a screen polygon (view points, origin
    /// bottom-left), in drawing space: what the window or lasso sees.
    func regionVolume(screen pts: [CGPoint], subtract: Bool) -> PointCloudVolume {
        let apex = unmap(cameraNode.position)
        let base = pts.map { unmap(unprojectPoint(SCNVector3($0.x, $0.y, 1))) }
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

    /// The closest the camera gets to its target. Scene coordinates are
    /// single-precision floats measured from the drawing's centre, so the
    /// floor grows with the site (a thousandth of a unit on a small site,
    /// a few hundredths on a 5 000-unit one) to keep the view from jittering.
    var minimumDistance: Double { max(1e-3, extent * 1e-5) }

    /// Sets the view up for a sheet's 3D view: the scene built, everything
    /// framed, the camera turned to the view's angles, on white paper.
    func configureForPlot(yaw y: Double, pitch p: Double, camera window: SheetCamera? = nil) {
        isPlotting = true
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
                target = t
                distance = len
                yaw = atan2(Double(d.x), Double(d.z))
                pitch = asin(max(-1, min(1, Double(d.y) / len)))
                let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
                cameraNode.camera?.fieldOfView = CGFloat(max(0.5, w.fieldOfView(fittingAspect: aspect)))
                updateCamera()
                return
            }
        }
        yaw = y
        pitch = p
        // Fit the model's bounding sphere to the narrower field of view, so a tall or narrow frame crops nothing.
        let vfov = Double(cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
        let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
        let hfov = 2 * atan(tan(vfov / 2) * aspect)
        distance = max(extent, 10) * 0.78 / sin(min(vfov, hfov) / 2)
        updateCamera()
    }

    /// The camera that sees a window of this view (view points, origin bottom-left): the eye where it is,
    /// aimed through the middle of the window, as far from its aim point as the view is from its own.
    func windowCamera(_ r: CGRect) -> SheetCamera? {
        guard r.width >= 3, r.height >= 3 else { return nil }
        let eye = cameraNode.position
        func ray(_ x: CGFloat, _ y: CGFloat) -> SCNVector3 {
            let f = unprojectPoint(SCNVector3(x, y, 1))
            let v = SCNVector3(f.x - eye.x, f.y - eye.y, f.z - eye.z)
            let l = max(sqrt(v.x * v.x + v.y * v.y + v.z * v.z), 1e-9)
            return SCNVector3(v.x / l, v.y / l, v.z / l)
        }
        func angle(_ a: SCNVector3, _ b: SCNVector3) -> Double { acos(max(-1, min(1, Double(a.x * b.x + a.y * b.y + a.z * b.z)))) }
        let c = ray(r.midX, r.midY)
        let vertical = angle(ray(r.midX, r.minY), ray(r.midX, r.maxY))
        let horizontal = angle(ray(r.minX, r.midY), ray(r.maxX, r.midY))
        guard vertical > 1e-6, horizontal > 1e-6 else { return nil }
        let aim = SCNVector3(eye.x + c.x * CGFloat(distance), eye.y + c.y * CGFloat(distance), eye.z + c.z * CGFloat(distance))
        return SheetCamera(eye: unmap(eye), target: unmap(aim), fieldOfView: vertical * 180 / .pi, aspect: tan(horizontal / 2) / tan(vertical / 2))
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

    private func updateCamera() {
        pitch = max(-Double.pi / 2 + 0.02, min(Double.pi / 2 - 0.02, pitch))
        distance = max(minimumDistance, min(1e6, distance))
        let dir = SCNVector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
        cameraNode.position = SCNVector3(target.x + dir.x * CGFloat(distance), target.y + dir.y * CGFloat(distance), target.z + dir.z * CGFloat(distance))
        cameraNode.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        // Clip planes follow the dolly so a close-up never clips the object
        // under the cursor and the rest of the site stays in view.
        cameraNode.camera?.zNear = max(1e-6, distance / 1000)
        cameraNode.camera?.zFar = max(1000, extent * 4, distance * 50)
        // The on-screen view tells the sheets how it is turned, so "3D View to Sheet" matches what is shown.
        if !isPlotting { document?.viewState.modelCamera = (yaw, pitch) }
    }

    /// True for the offscreen view that draws a sheet's 3D view.
    private var isPlotting = false

    // MARK: Navigation
    // Wheel zooms toward the point under the cursor (forward = in, 25 % per
    // notch), middle-drag pans, Shift+middle-drag orbits; left-drag orbits and
    // ⌥-drag pans for trackpads; a two-finger scroll pans (or zooms per the
    // Trackpad Scroll preference, ⌘ flips it for one gesture); pinch zooms.

    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
        var zooms = !precise || ThemeStore.shared.scrollWheel == .zoom
        if event.modifierFlags.contains(.command), precise { zooms.toggle() }
        if !zooms {
            pan(dx: event.scrollingDeltaX, dy: -event.scrollingDeltaY); return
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
        zoom(by: factor, at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoom(by: Double(1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    /// Dolly toward (factor > 1) or away from whatever is under the cursor, so
    /// the point under the cursor stays put as in AutoCAD. Points and lines
    /// count as much as surfaces and solids (the pick registry finds them;
    /// SceneKit's own hit test only sees triangles), and empty sky falls back
    /// to the ground plane through the target, so a zoom always converges on
    /// what the cursor is over, down to `minimumDistance`.
    func zoom(by factor: Double, at p: CGPoint) {
        let h = zoomAnchor(at: p)
        if let h, factor != 1 {
            let k = CGFloat(1 - 1 / factor)
            target = SCNVector3(target.x + (h.x - target.x) * k, target.y + (h.y - target.y) * k, target.z + (h.z - target.z) * k)
        }
        distance /= factor
        updateCamera()
    }

    /// What the last zoom dollied toward, for the headless log: "cloud point",
    /// "object", "ground" or "none".
    private(set) var lastZoomAnchor = "none"

    /// Where the wheel dollies to: whichever is nearest the eye of the picked
    /// CAD object under the cursor and an actual point of each visible point
    /// cloud under it. A cloud's invisible extent box never counts (zooming
    /// onto its face used to stall at the near side, then leap through the
    /// cloud to the far face once the camera was inside). Empty sky falls back
    /// to the ground plane through the target.
    private func zoomAnchor(at p: CGPoint) -> SCNVector3? {
        let eye = cameraNode.simdPosition
        func depth(_ v: SCNVector3) -> Float { simd_length(SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) - eye) }
        var best: (SCNVector3, Float, String)?
        func offer(_ v: SCNVector3, _ what: String) { let d = depth(v); if best == nil || d < best!.1 { best = (v, d, what) } }
        if let (sel, w) = pick(at: p) {
            if case .pointCloud = sel {} else { offer(w, "object") }
        } else {
            let hits = hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true, .rootNode: root])
            if let h = hits.first(where: { pickItem(for: $0.node)?.kind != .cloud }) { offer(h.worldCoordinates, "object") }
        }
        if let doc = document {
            let hidden = doc.hiddenRefs
            for (c, _) in doc.pointClouds.visible() where !hidden.contains(.pointCloud(c.id)) {
                if let q = cloudPoint(under: p, cloud: c) { offer(q, "cloud point") }
            }
        }
        if best == nil, let g = groundPoint(at: p) { best = (g, depth(g), "ground") }
        lastZoomAnchor = best?.2 ?? "none"
        return best?.0
    }

    /// The nearest visible point of a cloud within the pick aperture around
    /// the cursor, in scene coordinates.
    private func cloudPoint(under p: CGPoint, cloud c: PointCloud) -> SCNVector3? {
        guard let doc = document else { return nil }
        let near = unprojectPoint(SCNVector3(p.x, p.y, 0)), far = unprojectPoint(SCNVector3(p.x, p.y, 1))
        var dir = SIMD3<Double>(Double(far.x - near.x), Double(far.y - near.y), Double(far.z - near.z))
        guard simd_length(dir) > 0 else { return nil }
        dir = simd_normalize(dir)
        let eye = SIMD3<Double>(Double(cameraNode.position.x), Double(cameraNode.position.y), Double(cameraNode.position.z))
        let fov = Double(cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
        let tanPerPixel = 2 * tan(fov / 2) / Double(max(bounds.height, 1))
        let ex = doc.viewState.exaggeration3D, o = origin
        guard let d = doc.pointClouds.nearestLoadedPoint(in: c, eye: eye, direction: dir, tanTolerance: Double(Self.pickTolerance) * tanPerPixel,
                                                         toScene: { SIMD3($0.x - o.x, ($0.z - o.z) * ex, -($0.y - o.y)) }) else { return nil }
        return map(d, exaggeration: ex)
    }

    private func pan(dx: CGFloat, dy: CGFloat) {
        // Drawing units per pixel at the target's depth.
        let fov = (cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
        let unitsPerPixel = 2 * distance * tan(Double(fov) / 2) / Double(max(bounds.height, 1))
        let right = cameraNode.simdWorldRight, up = cameraNode.simdWorldUp
        let move = right * Float(-Double(dx) * unitsPerPixel) + up * Float(-Double(dy) * unitsPerPixel)
        target = SCNVector3(target.x + CGFloat(move.x), target.y + CGFloat(move.y), target.z + CGFloat(move.z))
        updateCamera()
    }

    private func orbit(dx: CGFloat, dy: CGFloat) {
        yaw -= Double(dx) * 0.008
        pitch -= Double(dy) * 0.008   // drag down = look from higher up, as in Civil 3D / most CAD orbits
        updateCamera()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if let pr = document?.engine.currentPrompt, case .region(let polygon) = pr.kind {
            if polygon {
                if event.clickCount == 2 { finishRegionPolygon(shift: event.modifierFlags.contains(.shift)) }
                else { regionPoints.append(p); regionOverlay.points = regionPoints }
            } else { regionDragStart = p; regionOverlay.rect = CGRect(origin: p, size: .zero) }
            return
        }
        if wantsWindow { regionDragStart = p; regionOverlay.rect = CGRect(origin: p, size: .zero); return }
        dragLast = p; downPoint = p; dragMoved = false
    }
    override func otherMouseDown(with event: NSEvent) { dragLast = convert(event.locationInWindow, from: nil) }
    override func mouseUp(with event: NSEvent) {
        dragLast = nil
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
    override func otherMouseUp(with event: NSEvent) { dragLast = nil }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let s = regionDragStart {
            regionOverlay.rect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
            return
        }
        defer { dragLast = p }
        guard let last = dragLast else { return }
        if let d = downPoint, hypot(p.x - d.x, p.y - d.y) >= 3 { dragMoved = true }
        if event.modifierFlags.contains(.option) { pan(dx: p.x - last.x, dy: p.y - last.y) } else { orbit(dx: p.x - last.x, dy: p.y - last.y) }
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
        let zoomSel = menu.addItem(withTitle: "Zoom to Selection", action: #selector(menuZoomSelection), keyEquivalent: ""); zoomSel.target = self; zoomSel.isEnabled = doc.viewState.selection != nil
        let zoomAll = menu.addItem(withTitle: "Zoom Extents", action: #selector(menuZoomExtents), keyEquivalent: ""); zoomAll.target = self
        let deselect = menu.addItem(withTitle: "Deselect All", action: #selector(menuDeselect), keyEquivalent: ""); deselect.target = self; deselect.isEnabled = !sel.isEmpty || doc.viewState.selection != nil
        let props = menu.addItem(withTitle: "Properties", action: #selector(menuProperties), keyEquivalent: ""); props.target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuRun(_ sender: NSMenuItem) { if let n = sender.representedObject as? String { document?.engine.run(n) } }
    @objc private func menuZoomSelection() { frameAll() }
    @objc private func menuZoomExtents() { document?.viewState.selectedRefs = []; document?.viewState.selection = nil; frameAll() }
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
        switch event.keyCode {
        case 36, 76: eng.enter()
        case 53:
            if eng.isActive || !eng.inputText.isEmpty { eng.cancel() } else { doc.viewState.selectedRefs = []; doc.viewState.selection = nil; doc.viewState.cloudSelection = PointCloudVolume() }
        case 51:
            if !eng.inputText.isEmpty { eng.inputText.removeLast() } else if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") } else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 117:
            if !eng.isActive, !doc.viewState.selectedRefs.isEmpty { eng.run("ERASE") } else if !eng.isActive, !doc.viewState.cloudSelection.isEmpty { eng.run("POINTCLOUDDELETEPOINTS") }
        case 49:
            if case .text = eng.currentPrompt?.kind { eng.inputText += " " } else if eng.inputText.isEmpty { eng.enter() } else { eng.submit() }
        default:
            if let chars = event.characters, !chars.isEmpty, !event.modifierFlags.contains(.command), chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) { eng.inputText += chars }
            else { super.keyDown(with: event) }
        }
    }

    override func otherMouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer { dragLast = p }
        guard let last = dragLast else { return }
        if event.modifierFlags.contains(.shift) { orbit(dx: p.x - last.x, dy: p.y - last.y) } else { pan(dx: p.x - last.x, dy: p.y - last.y) }
    }

    override var acceptsFirstResponder: Bool { true }

    // MARK: Coordinate mapping (drawing E,N,Z → SceneKit x, y(up), z)

    private func map(_ p: Point3D, exaggeration: Double) -> SCNVector3 {
        SCNVector3(CGFloat(p.x - origin.x), CGFloat((p.z - origin.z) * exaggeration), CGFloat(-(p.y - origin.y)))
    }

    /// Where a drawing point lands in the view (points, origin bottom-left);
    /// nil when it is behind the camera.
    func screenPoint(of p: Point3D) -> CGPoint? {
        let v = projectPoint(map(p, exaggeration: document?.viewState.exaggeration3D ?? 1))
        guard v.z > 0, v.z < 1 else { return nil }
        return CGPoint(x: v.x, y: v.y)
    }

    /// Scene coordinates back to drawing E, N, Z.
    private func unmap(_ v: SCNVector3) -> Point3D {
        let ex = max(document?.viewState.exaggeration3D ?? 1, 1e-9)
        return Point3D(x: Double(v.x) + origin.x, y: -Double(v.z) + origin.y, z: Double(v.y) / ex + origin.z)
    }

    /// Frames the selected pipe network, run or structure when one is selected
    /// (they sit under the ground), else the whole model.
    func frameAll() {
        var d = max(extent, 10)
        target = SCNVector3(0, 0, 0)
        if let doc = document, let sel = doc.viewState.selection {
            let p = doc.project
            var b: Bounds2D? = nil
            var zs: [Double] = []
            switch sel {
            case .pipeNetwork(let id):
                if let n = p.pipeNetwork(id: id) { b = n.bounds; zs = n.runs.flatMap { $0.points.map(\.z) } + n.structures.map(\.rimElevation) }
            case .pipe(let nid, let rid):
                if let r = p.pipeNetwork(id: nid)?.run(id: rid) { b = r.bounds; zs = r.points.map(\.z) }
            case .structure(let nid, let sid):
                if let n = p.pipeNetwork(id: nid), let st = n.structure(id: sid) { b = Bounds2D(points: [st.location])?.expanded(by: 8); zs = [st.rimElevation, n.sumpElevation(of: st, catalog: p.structureCatalog)] }
            default: break
            }
            if let b, !zs.isEmpty {
                let ex = doc.viewState.exaggeration3D
                let zmid = (zs.min()! + zs.max()!) / 2
                let c = map(Point3D(x: b.center.x, y: b.center.y, z: zmid), exaggeration: ex)
                target = c
                d = max(b.width, b.height, (zs.max()! - zs.min()!) * ex, 10)
            }
        }
        // Back off until the full extent fits the narrower field of view.
        let vfov = (cameraNode.camera?.fieldOfView ?? 50) * .pi / 180
        let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
        let hfov = 2 * atan(tan(Double(vfov) / 2) * aspect)
        distance = d * 0.6 / tan(min(Double(vfov), hfov) / 2)
        yaw = Double.pi / 4
        pitch = 0.55
        updateCamera()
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
        guard fp != fingerprint else {
            if sfp != selectionFingerprint { selectionFingerprint = sfp; applyHighlights() }
            return
        }
        let firstBuild = fingerprint == 0
        fingerprint = fp
        selectionFingerprint = sfp
        picks.removeAll(); baseColors.removeAll(); pointHighlight = nil
        root.childNodes.forEach { $0.removeFromParentNode() }
        scene?.background.contents = ThemeStore.shared.canvas.profileBackground
        let project = doc.project
        guard let b = doc.xrefs.bounds else { return }
        var zs: [Double] = []
        for s in project.surfaces { if let r = s.elevationRange { zs.append(r.lowerBound); zs.append(r.upperBound) } }
        for c in project.pointClouds where !c.isUnloaded && project.isLayerVisible(c.layer) { let r = c.elevationRange(drawingUnit: project.linearUnit); zs.append(r.lowerBound); zs.append(r.upperBound) }
        if zs.isEmpty { zs = project.points.map(\.location.z) }
        let zmid = zs.isEmpty ? 0 : (zs.min()! + zs.max()!) / 2
        origin = Point3D(x: b.center.x, y: b.center.y, z: zmid)
        extent = max(b.width, b.height)
        let ex = vs.exaggeration3D
        let zlo = zs.min() ?? 0, zhi = zs.max() ?? 1
        let hiddenRefs = doc.hiddenRefs
        let clouds = doc.pointClouds.visible().filter { !hiddenRefs.contains(.pointCloud($0.0.id)) }
        let share = PointCloudSettings.budget / max(clouds.count, 1)
        cloudLock.lock()
        cloudSpecs = clouds.map { PointCloudDrawSpec(cloud: project.displayed($0.0), loaded: $0.1, drawingUnit: project.linearUnit, budget: Int(Double(share) * max(0.01, $0.0.style.density)), highlight: vs.cloudSelection.isEmpty ? nil : vs.cloudSelection) }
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
        if firstBuild { frameAll() }
    }

    // MARK: Picking and selection

    /// Registers a node as a selectable object; `vertices` (scene coordinates)
    /// are what lines and points are picked by.
    private func register(_ node: SCNNode, _ target: Selection, _ kind: PickItem.Kind, vertices: [SCNVector3] = [], closed: Bool = false) {
        node.name = "pick:\(picks.count)"
        picks.append(PickItem(target: target, kind: kind, node: node, vertices: vertices, closed: closed))
    }

    private func pickItem(for node: SCNNode) -> PickItem? {
        var n: SCNNode? = node
        while let cur = n {
            if let name = cur.name, name.hasPrefix("pick:"), let i = Int(name.dropFirst(5)), i < picks.count { return picks[i] }
            n = cur.parent
        }
        return nil
    }

    /// The object under a view point and the scene point hit: solids
    /// (pipes, structures) first, then lines and points within the aperture,
    /// then surfaces, then point clouds — lines draped on the ground win over
    /// the ground, as a CAD pick would.
    func pick(at p: CGPoint) -> (Selection, SCNVector3)? {
        let hidden = document?.hiddenRefs ?? []
        func isHidden(_ s: Selection) -> Bool { EntityRef(s).map { hidden.contains($0) } ?? false }
        var solid: (Selection, SCNVector3)?, surface: (Selection, SCNVector3)?, cloud: (Selection, SCNVector3)?
        let hits = hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true, .rootNode: root, .boundingBoxOnly: false])
        for h in hits {
            guard let item = pickItem(for: h.node), !isHidden(item.target) else { continue }
            switch item.kind {
            case .solid: if solid == nil { solid = (item.target, h.worldCoordinates) }
            case .surface: if surface == nil { surface = (item.target, h.worldCoordinates) }
            case .cloud: if cloud == nil { cloud = (item.target, h.worldCoordinates) }
            default: break
            }
        }
        // Lines and points in screen space.
        let tol = Self.pickTolerance
        var bestLine: (Selection, SCNVector3, CGFloat)?
        for item in picks where (item.kind == .line || item.kind == .point) && !isHidden(item.target) {
            let proj = item.vertices.map { projectPoint($0) }
            if item.kind == .point {
                guard let q = proj.first, q.z > 0, q.z < 1 else { continue }
                let d = hypot(q.x - p.x, q.y - p.y)
                if d <= tol, bestLine == nil || d < bestLine!.2 { bestLine = (item.target, item.vertices[0], d) }
                continue
            }
            guard proj.count >= 2 else { continue }
            let n = proj.count
            for i in 0..<(item.closed ? n : n - 1) {
                let a = proj[i], b = proj[(i + 1) % n]
                guard a.z > 0, a.z < 1, b.z > 0, b.z < 1 else { continue }
                let dx = b.x - a.x, dy = b.y - a.y
                let len2 = dx * dx + dy * dy
                let t = len2 > 1e-9 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
                let d = hypot(a.x + dx * t - p.x, a.y + dy * t - p.y)
                if d <= tol, bestLine == nil || d < bestLine!.2 {
                    let va = item.vertices[i], vb = item.vertices[(i + 1) % n]
                    bestLine = (item.target, SCNVector3(va.x + (vb.x - va.x) * t, va.y + (vb.y - va.y) * t, va.z + (vb.z - va.z) * t), d)
                }
            }
        }
        // A solid exactly under the cursor wins unless a line or point is right there too.
        if let s = solid, bestLine == nil || bestLine!.2 > 1.5 { return s }
        if let l = bestLine { return (l.0, l.1) }
        if let s = surface { return s }
        if let c = cloud { return c }
        return nil
    }

    /// Where a click lands on the horizontal plane through the orbit target
    /// (for point prompts over empty space).
    private func groundPoint(at p: CGPoint) -> SCNVector3? {
        let near = unprojectPoint(SCNVector3(p.x, p.y, 0)), far = unprojectPoint(SCNVector3(p.x, p.y, 1))
        let dy = far.y - near.y
        guard abs(dy) > 1e-9 else { return nil }
        let t = (target.y - near.y) / dy
        guard t >= 0 else { return nil }
        return SCNVector3(near.x + (far.x - near.x) * t, target.y, near.z + (far.z - near.z) * t)
    }

    /// A click: feeds the running command's prompt (object selection, pick or
    /// point) or sets the selection (⇧ toggles membership). Returns what
    /// happened, for the log.
    @discardableResult
    func click(at p: CGPoint, shift: Bool) -> String {
        guard let doc = document else { return "" }
        let vs = doc.viewState
        let eng = doc.engine
        let hit = pick(at: p)
        if let pr = eng.currentPrompt {
            switch pr.kind {
            case .point, .distance, .angle:
                guard let v = hit?.1 ?? groundPoint(at: p) else { return "no point" }
                let w = unmap(v)
                eng.clickPoint(Point2D(x: w.x, y: w.y))
                return String(format: "point %.3f,%.3f", w.x, w.y)
            case .pick, .selection:
                let ref = hit.flatMap { EntityRef($0.0) }
                let w = hit.map { unmap($0.1) }.map { Point2D(x: $0.x, y: $0.y) } ?? .zero
                if case .selection = pr.kind, ref == nil { return "nothing" }
                eng.clickObject(ref, at: w, shift: shift)
                return ref.map { CommandSupport.describe($0, doc) } ?? "nothing"
            default:
                return ""
            }
        }
        guard let (sel, _) = hit else {
            if !shift { vs.selectedRefs = []; vs.selection = nil }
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
        return text
    }

    private func describe(_ sel: Selection, in doc: ProjectDocument) -> String {
        switch sel {
        case .surface(let id): return "Surface \(doc.allSurfaces.first { $0.id == id }?.name ?? "")"
        case .corridor(let id): return "Corridor \(doc.corridor(id)?.name ?? "")"
        case .gradingGroup(let sid, let gid): return "Grading group \(doc.site(sid)?.gradingGroups.first { $0.id == gid }?.name ?? "")"
        case .pipeNetwork(let id): return "Pipe network \(doc.pipeNetwork(id)?.name ?? "")"
        default: return ""
        }
    }

    /// Colours the selected objects blue (and restores the rest) in place.
    private func applyHighlights() {
        guard let vs = document?.viewState else { return }
        var targets = Set(vs.selectedRefs.map(\.selection))
        if let s = vs.selection { targets.insert(s) }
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
        for s in project.surfaces where !project.isHidden(s.id) {
            // Ground goes see-through when there are pipes to look at underneath.
            let n = surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: nil, translucent: vs.showPipeNetworks && project.pipeNetworks.contains { !project.isHidden($0.id) && (!$0.runs.isEmpty || !$0.structures.isEmpty) })
            pick(n, .surface(s.id), .surface)
            parent.addChildNode(n)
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
            parent.addChildNode(line(pts, color: NSColor(calibratedRed: 0.95, green: 0.3, blue: 0.25, alpha: 1), closed: false, target: .alignment(a.id)))
        }
        if vs.showCorridors, !isReference {
            for c in project.corridors where !project.isHidden(c.id) {
                let m = doc.cache.corridorModel(for: c, project: project)
                for fl in m.featureLines { parent.addChildNode(line(fl.points.map { Point3D(x: $0.x, y: $0.y, z: $0.z + 0.05) }, color: CodeColors.color(for: fl.code), closed: false, target: .corridor(c.id))) }
            }
        }
        if vs.showParcels {
            for site in project.sites {
                for p in site.parcels where p.vertices.count >= 2 {
                    let pts = p.vertices.map { v in Point3D(x: v.x, y: v.y, z: (doc.elevation(at: v)?.0 ?? zmid) + 0.3) }
                    parent.addChildNode(line(pts, color: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1), closed: p.vertices.count >= 3, target: .parcel(site: site.id, parcel: p.id)))
                }
            }
        }
        if vs.showFeatureLines {
            for site in project.sites {
                for fl in site.featureLines where fl.points.count >= 2 && !hidden.contains(.featureLine(site: site.id, line: fl.id)) {
                    parent.addChildNode(line(fl.points, color: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1), closed: fl.closed, target: .featureLine(site: site.id, line: fl.id)))
                }
                for g in (isReference ? [] : site.gradingGroups) {
                    let m = doc.cache.gradingModel(for: g, site: site, project: project)
                    for gm in m.gradings where gm.daylight.count >= 2 {
                        parent.addChildNode(line(gm.daylight, color: .systemCyan, closed: gm.closed, target: .gradingGroup(site: site.id, group: g.id)))
                    }
                }
            }
        }
        if vs.showPipeNetworks {
            for n in project.pipeNetworks where !project.isHidden(n.id) { parent.addChildNode(networkNode(n, exaggeration: ex, project: project, reference: reference, hidden: hidden)) }
        }
        if vs.showPoints, !project.points.isEmpty, project.points.count <= 50_000 {
            let shown = project.points.filter { !hidden.contains(.cogoPoint($0.id)) }
            parent.addChildNode(pointsNode(shown.map(\.location), exaggeration: ex))
            // One pick item per point, so a click selects the point itself.
            for pt in shown { picks.append(PickItem(target: reference ?? .point(pt.id), kind: .point, node: parent, vertices: [map(pt.location, exaggeration: ex)], closed: false)) }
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

/// The window or polygon being drawn for a region prompt over the 3D view
/// (orange, like the plan view's); clicks pass through to the view.
final class RegionOverlayView: NSView {
    var rect: CGRect? { didSet { needsDisplay = true } }
    var points: [CGPoint] = [] { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setFillColor(NSColor.systemOrange.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        if let r = rect { ctx.fill(r); ctx.stroke(r) }
        if points.count >= 2 {
            ctx.move(to: points[0]); for q in points.dropFirst() { ctx.addLine(to: q) }
            if points.count > 2 { ctx.closePath() }
            ctx.strokePath()
        } else if let p = points.first { ctx.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)) }
    }
}
