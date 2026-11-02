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
    weak var document: ProjectDocument?
    var lastZoomRequest = 0
    private var fingerprint = 0
    private var origin = Point3D(x: 0, y: 0, z: 0)
    private var extent: Double = 100
    private let root = SCNNode()
    private var cameraNode = SCNNode()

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
        allowsCameraControl = true
        defaultCameraController.interactionMode = .orbitTurntable
        defaultCameraController.inertiaEnabled = true
        autoenablesDefaultLighting = false
        antialiasingMode = .multisampling4X
        pointOfView = cameraNode
    }

    // MARK: Coordinate mapping (drawing E,N,Z → SceneKit x, y(up), z)

    private func map(_ p: Point3D, exaggeration: Double) -> SCNVector3 {
        SCNVector3(CGFloat(p.x - origin.x), CGFloat((p.z - origin.z) * exaggeration), CGFloat(-(p.y - origin.y)))
    }

    func frameAll() {
        let d = max(extent, 10)
        cameraNode.position = SCNVector3(d * 0.9, d * 0.75, d * 0.9)
        cameraNode.look(at: SCNVector3(0, 0, 0))
        defaultCameraController.target = SCNVector3(0, 0, 0)
    }

    // MARK: Build

    func rebuildIfNeeded() {
        guard let doc = document else { return }
        let vs = doc.viewState
        var h = Hasher()
        h.combine(doc.project)
        h.combine(vs.exaggeration3D); h.combine(vs.shadeSurfaces3D); h.combine(vs.wireframe3D)
        h.combine(vs.showCorridors); h.combine(vs.showParcels); h.combine(vs.showFeatureLines); h.combine(vs.showPipeNetworks); h.combine(vs.showPoints)
        h.combine(doc.derivedSurfaces.count)
        h.combine(ThemeStore.shared.isModelDark)
        let fp = h.finalize()
        guard fp != fingerprint else { return }
        let firstBuild = fingerprint == 0
        fingerprint = fp
        root.childNodes.forEach { $0.removeFromParentNode() }
        scene?.background.contents = ThemeStore.shared.canvas.profileBackground
        let project = doc.project
        guard let b = project.bounds else { return }
        var zs: [Double] = []
        for s in project.surfaces { if let r = s.elevationRange { zs.append(r.lowerBound); zs.append(r.upperBound) } }
        if zs.isEmpty { zs = project.points.map(\.location.z) }
        let zmid = zs.isEmpty ? 0 : (zs.min()! + zs.max()!) / 2
        origin = Point3D(x: b.center.x, y: b.center.y, z: zmid)
        extent = max(b.width, b.height)
        let ex = vs.exaggeration3D
        let zlo = zs.min() ?? 0, zhi = zs.max() ?? 1

        for s in project.surfaces {
            root.addChildNode(surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: nil))
        }
        for s in doc.derivedSurfaces {
            let color: NSColor = s.name.hasSuffix("Datum") ? NSColor(calibratedRed: 0.55, green: 0.4, blue: 0.25, alpha: 1) : (s.description.hasPrefix("Grading") ? NSColor(calibratedRed: 0.75, green: 0.65, blue: 0.4, alpha: 1) : NSColor(calibratedWhite: 0.45, alpha: 1))
            if s.name.hasSuffix("Datum") && vs.shadeSurfaces3D { continue }  // hidden under the top surface
            root.addChildNode(surfaceNode(s, exaggeration: ex, ramp: (zlo, zhi), shaded: vs.shadeSurfaces3D, wireframe: vs.wireframe3D, solid: color))
        }
        // Plain AutoCAD entities at their elevation.
        for e in project.entities where project.isLayerVisible(e.layer) {
            let (r, g, b) = ACIPalette.rgb(project.effectiveColor(of: e))
            let color = NSColor(calibratedRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
            let pts = e.polylinePoints(chordTolerance: 0.1)
            guard pts.count >= 2 else { continue }
            root.addChildNode(lineNode(pts.map { Point3D(x: $0.x, y: $0.y, z: e.elevation) }, color: color, exaggeration: ex, closed: e.isClosed && pts.count > 2))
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
            root.addChildNode(lineNode(pts, color: vs.selection?.alignmentID == a.id ? .systemBlue : NSColor(calibratedRed: 0.95, green: 0.3, blue: 0.25, alpha: 1), exaggeration: ex, closed: false))
        }
        if vs.showCorridors {
            for c in project.corridors {
                let m = doc.cache.corridorModel(for: c, project: project)
                for fl in m.featureLines { root.addChildNode(lineNode(fl.points.map { Point3D(x: $0.x, y: $0.y, z: $0.z + 0.05) }, color: CodeColors.color(for: fl.code), exaggeration: ex, closed: false)) }
            }
        }
        if vs.showParcels {
            for site in project.sites {
                for p in site.parcels where p.vertices.count >= 2 {
                    let pts = p.vertices.map { v in Point3D(x: v.x, y: v.y, z: (doc.elevation(at: v)?.0 ?? zmid) + 0.3) }
                    root.addChildNode(lineNode(pts, color: NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.5, alpha: 1), exaggeration: ex, closed: p.vertices.count >= 3))
                }
            }
        }
        if vs.showFeatureLines {
            for site in project.sites {
                for fl in site.featureLines where fl.points.count >= 2 {
                    root.addChildNode(lineNode(fl.points, color: NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1), exaggeration: ex, closed: fl.closed))
                }
                for g in site.gradingGroups {
                    let m = doc.cache.gradingModel(for: g, site: site, project: project)
                    for gm in m.gradings where gm.daylight.count >= 2 {
                        root.addChildNode(lineNode(gm.daylight, color: .systemCyan, exaggeration: ex, closed: gm.closed))
                    }
                }
            }
        }
        if vs.showPipeNetworks {
            for n in project.pipeNetworks { root.addChildNode(networkNode(n, exaggeration: ex, selection: vs.selection)) }
        }
        if vs.showPoints, !project.points.isEmpty, project.points.count <= 50_000 {
            root.addChildNode(pointsNode(project.points.map(\.location), exaggeration: ex))
        }
        // Ground reference grid at the lowest elevation.
        root.addChildNode(gridNode(bounds: b, z: zlo, exaggeration: ex))
        if firstBuild { frameAll() }
    }

    private func surfaceNode(_ s: TinSurface, exaggeration: Double, ramp: (Double, Double), shaded: Bool, wireframe: Bool, solid: NSColor?) -> SCNNode {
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
        let cData = Data(bytes: colors, count: colors.count * MemoryLayout<SCNVector3>.stride)
        let cSource = SCNGeometrySource(data: cData, semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: MemoryLayout<CGFloat>.size, dataOffset: 0, dataStride: MemoryLayout<SCNVector3>.stride)
        if shaded {
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geo = SCNGeometry(sources: [vSource, nSource, cSource], elements: [element])
            let mat = SCNMaterial()
            mat.lightingModel = .lambert
            mat.isDoubleSided = true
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

    private func networkNode(_ n: PipeNetwork, exaggeration: Double, selection: Selection?) -> SCNNode {
        let node = SCNNode()
        let base = NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1)
        for s in n.structures {
            let sel: Bool = { if case .structure(_, let sid) = selection { return sid == s.id } else { return false } }()
            let h = max(s.depth, 0.1) * exaggeration
            let cyl = SCNCylinder(radius: CGFloat(max(s.diameter / 2, 0.05)), height: CGFloat(h))
            cyl.firstMaterial?.diffuse.contents = sel ? NSColor.systemBlue : NSColor(calibratedWhite: 0.7, alpha: 1)
            let sn = SCNNode(geometry: cyl)
            sn.position = map(Point3D(x: s.location.x, y: s.location.y, z: (s.rimElevation + s.sumpElevation) / 2), exaggeration: exaggeration)
            node.addChildNode(sn)
        }
        for p in n.pipes {
            guard let a = n.structure(id: p.startStructureID), let b = n.structure(id: p.endStructureID) else { continue }
            let sel: Bool = { if case .pipe(_, let pid) = selection { return pid == p.id } else { return false } }()
            let pa = map(Point3D(x: a.location.x, y: a.location.y, z: p.startInvert + p.innerDiameter / 2), exaggeration: exaggeration)
            let pb = map(Point3D(x: b.location.x, y: b.location.y, z: p.endInvert + p.innerDiameter / 2), exaggeration: exaggeration)
            let dx = pb.x - pa.x, dy = pb.y - pa.y, dz = pb.z - pa.z
            let len = (dx * dx + dy * dy + dz * dz).squareRoot()
            guard len > 0 else { continue }
            let cyl = SCNCylinder(radius: CGFloat(max(p.outerDiameter / 2, 0.03)), height: len)
            cyl.firstMaterial?.diffuse.contents = sel ? NSColor.systemBlue : base
            let pn = SCNNode(geometry: cyl)
            pn.position = SCNVector3((pa.x + pb.x) / 2, (pa.y + pb.y) / 2, (pa.z + pb.z) / 2)
            // Cylinder axis is Y; rotate it onto the pipe direction.
            let dir = simd_normalize(SIMD3<Float>(Float(dx), Float(dy), Float(dz)))
            let up = SIMD3<Float>(0, 1, 0)
            let axis = simd_cross(up, dir)
            let dot = simd_dot(up, dir)
            if simd_length(axis) > 1e-6 {
                let q = simd_quatf(angle: acos(max(-1, min(1, dot))), axis: simd_normalize(axis))
                pn.simdOrientation = q
            } else if dot < 0 {
                pn.eulerAngles = SCNVector3(Double.pi, 0, 0)
            }
            node.addChildNode(pn)
        }
        return node
    }
}
