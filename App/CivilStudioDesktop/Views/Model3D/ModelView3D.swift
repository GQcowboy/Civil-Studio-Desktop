import SwiftUI
import SceneKit
import Combine
import CivilCore

/// 3D model view (Civil 3D's "Object Viewer" / 3D orbit of model space):
/// shaded TIN surfaces coloured by elevation, corridor and grading surfaces,
/// alignments draped on their profile, corridor superlines, parcels and
/// superlines on the ground, and pipe networks as solids. SceneKit with
/// turntable orbit; vertical exaggeration from the View tab.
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
        updateCamera()
    }

    private func updateCamera() {
        pitch = max(-Double.pi / 2 + 0.02, min(Double.pi / 2 - 0.02, pitch))
        distance = max(0.5, min(1e6, distance))
        let dir = SCNVector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
        cameraNode.position = SCNVector3(target.x + dir.x * CGFloat(distance), target.y + dir.y * CGFloat(distance), target.z + dir.z * CGFloat(distance))
        cameraNode.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        cameraNode.camera?.zNear = max(0.05, distance / 1000)
        cameraNode.camera?.zFar = max(1000, distance * 50)
    }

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
    /// the point under the cursor stays put as in AutoCAD.
    func zoom(by factor: Double, at p: CGPoint) {
        if factor > 1, let hit = hitTest(p, options: [.ignoreHiddenNodes: true]).first {
            let h = hit.worldCoordinates
            let k = CGFloat(1 - 1 / factor)
            target = SCNVector3(target.x + (h.x - target.x) * k, target.y + (h.y - target.y) * k, target.z + (h.z - target.z) * k)
        }
        distance /= factor
        updateCamera()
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

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); dragLast = convert(event.locationInWindow, from: nil) }
    override func otherMouseDown(with event: NSEvent) { dragLast = convert(event.locationInWindow, from: nil) }
    override func mouseUp(with event: NSEvent) { dragLast = nil }
    override func otherMouseUp(with event: NSEvent) { dragLast = nil }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer { dragLast = p }
        guard let last = dragLast else { return }
        if event.modifierFlags.contains(.option) { pan(dx: p.x - last.x, dy: p.y - last.y) } else { orbit(dx: p.x - last.x, dy: p.y - last.y) }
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
        h.combine(doc.project)
        h.combine(vs.exaggeration3D); h.combine(vs.shadeSurfaces3D); h.combine(vs.wireframe3D); h.combine(vs.selectedRefs)
        h.combine(vs.hiddenRefs)
        h.combine(vs.showCorridors); h.combine(vs.showParcels); h.combine(vs.showFeatureLines); h.combine(vs.showPipeNetworks); h.combine(vs.showPoints)
        h.combine(doc.derivedSurfaces.count)
        h.combine(doc.xrefs.generation); h.combine(doc.project.xrefs); h.combine(ThemeStore.shared.xrefFade)
        h.combine(ThemeStore.shared.isModelDark)
        let fp = h.finalize()
        guard fp != fingerprint else { return }
        let firstBuild = fingerprint == 0
        fingerprint = fp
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
        let hiddenRefs = vs.hiddenRefs
        let clouds = doc.pointClouds.visible().filter { !hiddenRefs.contains(.pointCloud($0.0.id)) }
        let share = PointCloudSettings.budget / max(clouds.count, 1)
        cloudLock.lock()
        cloudSpecs = clouds.map { PointCloudDrawSpec(cloud: $0.0, loaded: $0.1, drawingUnit: project.linearUnit, budget: Int(Double(share) * max(0.01, $0.0.style.density))) }
        cloudOrigin = origin; cloudExaggeration = ex
        cloudLock.unlock()

        addContent(project, into: root, doc: doc, vs: vs, ex: ex, zlo: zlo, zhi: zhi, zmid: zmid, isReference: false)
        for r in doc.xrefs.visible() where !hiddenRefs.contains(.xref(r.xref.id)) {
            let group = SCNNode()
            group.opacity = CGFloat(1 - ThemeStore.shared.xrefFade)
            for p in r.allProjects { addContent(p, into: group, doc: doc, vs: vs, ex: ex, zlo: zlo, zhi: zhi, zmid: zmid, isReference: true) }
            root.addChildNode(group)
        }
        // Ground reference grid at the lowest elevation.
        root.addChildNode(gridNode(bounds: b, z: zlo, exaggeration: ex))
        if firstBuild { frameAll() }
    }


    /// Adds a drawing's content under `parent` (the host, or a faded external reference).
    private func addContent(_ project: Project, into parent: SCNNode, doc: ProjectDocument, vs: ViewState, ex: Double, zlo: Double, zhi: Double, zmid: Double, isReference: Bool) {
        for s in project.surfaces {
            // Ground goes see-through when there are pipes to look at underneath.
            parent.addChildNode(surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: nil, translucent: vs.showPipeNetworks && project.pipeNetworks.contains { !$0.runs.isEmpty || !$0.structures.isEmpty }))
        }
        for s in (isReference ? [] : doc.derivedSurfaces) {
            let color: NSColor = s.name.hasSuffix("Datum") ? NSColor(calibratedRed: 0.55, green: 0.4, blue: 0.25, alpha: 1) : (s.description.hasPrefix("Grading") ? NSColor(calibratedRed: 0.75, green: 0.65, blue: 0.4, alpha: 1) : NSColor(calibratedWhite: 0.45, alpha: 1))
            if s.name.hasSuffix("Datum") && vs.shadeSurfaces3D { continue }  // hidden under the top surface
            parent.addChildNode(surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: color))
        }
        // Plain AutoCAD entities at their elevation.
        let hidden = isReference ? [] : vs.hiddenRefs
        for top in project.entities where project.isLayerVisible(top.layer) && !hidden.contains(.drawing(top.id)) {
            for e in doc.cache.resolved(top, project: project) where project.isLayerVisible(e.layer) {
                let (r, g, b) = ACIPalette.rgb(project.effectiveColor(of: e))
                let color = NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
                let pts = e.polylinePoints(chordTolerance: 0.1)
                guard pts.count >= 2 else { continue }
                parent.addChildNode(lineNode(pts.map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }, color: color, exaggeration: ex, closed: e.isClosed && pts.count > 2))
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
            parent.addChildNode(lineNode(pts, color: vs.selection?.alignmentID == a.id ? .systemBlue : NSColor(calibratedRed: 0.95, green: 0.3, blue: 0.25, alpha: 1), exaggeration: ex, closed: false))
        }
        if vs.showCorridors, !isReference {
            for c in project.corridors {
                let m = doc.cache.corridorModel(for: c, project: project)
                for fl in m.featureLines { parent.addChildNode(lineNode(fl.points.map { Point3D(x: $0.x, y: $0.y, z: $0.z + 0.05) }, color: CodeColors.color(for: fl.code), exaggeration: ex, closed: false)) }
            }
        }
        if vs.showParcels {
            for site in project.sites {
                for p in site.parcels where p.vertices.count >= 2 {
                    let pts = p.vertices.map { v in Point3D(x: v.x, y: v.y, z: (doc.elevation(at: v)?.0 ?? zmid) + 0.3) }
                    parent.addChildNode(lineNode(pts, color: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1), exaggeration: ex, closed: p.vertices.count >= 3))
                }
            }
        }
        if vs.showFeatureLines {
            for site in project.sites {
                for fl in site.featureLines where fl.points.count >= 2 {
                    parent.addChildNode(lineNode(fl.points, color: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1), exaggeration: ex, closed: fl.closed))
                }
                for g in (isReference ? [] : site.gradingGroups) {
                    let m = doc.cache.gradingModel(for: g, site: site, project: project)
                    for gm in m.gradings where gm.daylight.count >= 2 {
                        parent.addChildNode(lineNode(gm.daylight, color: .systemCyan, exaggeration: ex, closed: gm.closed))
                    }
                }
            }
        }
        if vs.showPipeNetworks {
            for n in project.pipeNetworks { parent.addChildNode(networkNode(n, exaggeration: ex, selection: vs.selection, project: project)) }
        }
        if vs.showPoints, !project.points.isEmpty, project.points.count <= 50_000 {
            parent.addChildNode(pointsNode(project.points.filter { !hidden.contains(.cogoPoint($0.id)) }.map(\.location), exaggeration: ex))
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
        let verts = pts.map { map($0, exaggeration: exaggeration) }
        let element = SCNGeometryElement(indices: (0..<Int32(verts.count)).map { $0 }, primitiveType: .point)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 1.5
        element.maximumPointScreenSpaceRadius = 3
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)], elements: [element])
        let mat = SCNMaterial(); mat.lightingModel = .constant; mat.diffuse.contents = NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1)
        geo.materials = [mat]
        return SCNNode(geometry: geo)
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
    private func networkNode(_ n: PipeNetwork, exaggeration: Double, selection: Selection?, project: Project) -> SCNNode {
        let node = SCNNode()
        let refs = document?.viewState.selectedRefs ?? []
        let selectedRuns = Set(refs.compactMap { r -> UUID? in if case .pipeRun(_, let id) = r { return id } else { return nil } })
        let selectedStructs = Set(refs.compactMap { r -> UUID? in if case .structure(_, let id) = r { return id } else { return nil } })
        for s in n.structures {
            guard let t = project.structureCatalog.type(id: s.structureTypeID) else { continue }
            let sel = selectedStructs.contains(s.id) || { if case .structure(_, let sid) = selection { return sid == s.id } else { return false } }()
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
                mat.diffuse.contents = sel ? NSColor.systemBlue : partColor(p)
                geo.materials = [mat]
                let pn = SCNNode(geometry: geo)
                let mid = (placed.top + placed.bottom) / 2
                pn.position = SCNVector3(CGFloat(placed.placement.offsetX), CGFloat((mid - origin.z) * exaggeration), CGFloat(-placed.placement.offsetY))
                pn.eulerAngles.y = CGFloat(placed.placement.rotation * .pi / 180)
                sNode.addChildNode(pn)
            }
            sNode.position = SCNVector3(CGFloat(s.location.x - origin.x), 0, CGFloat(-(s.location.y - origin.y)))
            sNode.eulerAngles.y = CGFloat(s.rotation * .pi / 180)
            node.addChildNode(sNode)
        }
        for r in n.runs where r.points.count >= 2 {
            guard let t = project.pipeCatalog.type(id: r.pipeTypeID) else { continue }
            let sel = selectedRuns.contains(r.id) || { if case .pipe(_, let pid) = selection { return pid == r.id } else { return false } }()
            let color = sel ? NSColor.systemBlue : CodeColors.aci(t.color)
            let centre = t.insideRise / 2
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
                node.addChildNode(pn)
            }
            if t.shape == .circular, r.points.count > 2 {
                for v in r.points.dropFirst().dropLast() {
                    let sph = SCNSphere(radius: CGFloat(max(t.outerDiameter / 2, 0.01)))
                    sph.firstMaterial?.diffuse.contents = color
                    let jn = SCNNode(geometry: sph)
                    jn.position = map(Point3D(x: v.x, y: v.y, z: v.z + centre), exaggeration: exaggeration)
                    node.addChildNode(jn)
                }
            }
        }
        return node
    }
}
