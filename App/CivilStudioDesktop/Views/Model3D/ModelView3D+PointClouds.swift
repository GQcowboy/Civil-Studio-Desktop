import SceneKit
import Metal
import simd
import CivilCore

// Point clouds in the 3D view: rendered by PointCloudRenderer into its own
// colour/depth textures before SceneKit draws the frame, then composited into
// SceneKit's pass with depth so CAD geometry and points occlude each other.

extension ModelSCNView: SCNSceneRendererDelegate {
    var cloudSampleCount: Int {
        switch antialiasingMode {
        case .multisampling2X: return 2
        case .multisampling4X: return 4
        case .multisampling8X: return 8
        case .multisampling16X: return 16
        default: return 1
        }
    }

    func renderer(_ r: SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        cloudLock.lock()
        let specs = cloudSpecs, origin = cloudOrigin, ex = cloudExaggeration, px = cloudViewportPixels
        cloudLock.unlock()
        pendingCloudOutput = nil
        guard ProcessInfo.processInfo.environment["CIVILSTUDIO_PC_NO3D"] == nil else { return }
        guard !specs.isEmpty, px.x > 0, px.y > 0, let pov = r.pointOfView, let cam = pov.camera,
              let device = r.device ?? MTLCreateSystemDefaultDevice(), let renderer = PointCloudRenderer.renderer(for: device), let doc = document else { return }
        let world = simd_double4x4(pov.simdWorldTransform)
        var eye = SIMD3<Double>(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let cx = simd_normalize(SIMD3<Double>(world.columns.0.x, world.columns.0.y, world.columns.0.z))
        let cy = simd_normalize(SIMD3<Double>(world.columns.1.x, world.columns.1.y, world.columns.1.z))
        let cz = simd_normalize(SIMD3<Double>(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        // View = inverse of the camera's rotation (rows are the camera axes); translation is handled camera-relative.
        let view = simd_double4x4(columns: (SIMD4(cx.x, cy.x, cz.x, 0), SIMD4(cx.y, cy.y, cz.y, 0), SIMD4(cx.z, cy.z, cz.z, 0), SIMD4(0, 0, 0, 1)))
        // SceneKit's own field of view, with the depth row written here: the view draws with a reversed depth
        // buffer (1 at the near plane, 0 at the far one), and the points must land in it at the same depths
        // as the CAD geometry they sit among.
        var proj = simd_double4x4(simd_float4x4(cam.projectionTransform(withViewportSize: CGSize(width: px.x, height: px.y))))
        var n = cam.zNear, f = max(cam.zFar, cam.zNear * 2)
        let parallel = cam.usesOrthographicProjection
        var focus = 0.0
        if parallel {
            // SceneKit's camera sits in among the model in a parallel view, with a near plane behind it.
            // The points are drawn from that near plane instead (the same picture, the same depths), so
            // that every point is in front of the eye they are measured from.
            let back = 0.5 - n
            eye += cz * back
            n += back; f += back
            focus = back
        }
        if parallel {
            // A parallel view: depth runs evenly from 1 at the near plane to 0 at the far one.
            proj[2][2] = 1 / (f - n); proj[3][2] = f / (f - n)
            proj[2][3] = 0; proj[3][3] = 1
        } else {
            proj[2][2] = n / (f - n); proj[3][2] = n * f / (f - n)
            proj[2][3] = -1; proj[3][3] = 0
        }
        // Pixels to a unit at distance 1 in perspective; pixels to a unit, at any distance, in a parallel view.
        let projFactor = Double(px.y) / 2 * proj[1][1]
        let camera = PointCloudCamera(eye: eye, view: view, projection: proj, viewportPixels: px, projFactor: projFactor, isOrthographic: parallel, reversedDepth: true,
                                      sight: parallel ? (forward: -cz, focus: focus) : nil,
                                      toRender: { p in SIMD3(p.x - origin.x, (p.z - origin.z) * ex, -(p.y - origin.y)) },
                                      basis: simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, ex, 0))))
        guard let cb = (r.commandQueue ?? renderer.queue).makeCommandBuffer() else { return }
        cb.label = "point clouds (3D)"
        let t0 = CFAbsoluteTimeGetCurrent()
        guard let out = renderer.render(specs, camera: camera, cache: doc.pointClouds, commandBuffer: cb, classColor: PointCloudColors.aci) else { return }
        if let dumpPath = ProcessInfo.processInfo.environment["CIVILSTUDIO_PC_DUMP"], !cloudDumped, out.stats.nodesPending == 0 {
            cloudDumped = true
            let tex = out.color
            cb.addCompletedHandler { _ in PointCloudRenderer.dump(tex, to: URL(fileURLWithPath: dumpPath)); FileHandle.standardError.write("pc 3d: dumped \(dumpPath)\n".data(using: .utf8)!) }
        }
        cb.commit()
        pendingCloudOutput = out
        if ProcessInfo.processInfo.environment["CIVILSTUDIO_PC_TIMING"] != nil { FileHandle.standardError.write(String(format: "pc 3d: encode %.1f ms, %d nodes (%d pending), %d points, %dx%d\n", (CFAbsoluteTimeGetCurrent() - t0) * 1000, out.stats.nodesDrawn, out.stats.nodesPending, out.stats.pointsDrawn, px.x, px.y).data(using: .utf8)!) }
        let stats = out.stats
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rendersContinuously = stats.nodesPending > 0
            self.lastCloudStats = stats
        }
    }

    func renderer(_ r: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        if ProcessInfo.processInfo.environment["CIVILSTUDIO_PC_TIMING"] != nil, cloudDiagnosticsCount < 6, pendingCloudOutput != nil {
            cloudDiagnosticsCount += 1
            let rpd = r.currentRenderPassDescriptor
            FileHandle.standardError.write("pc 3d composite: encoder \(r.currentRenderCommandEncoder == nil ? "nil" : "ok"), pass color \(rpd.colorAttachments[0].texture?.pixelFormat.rawValue ?? 0) x\(rpd.colorAttachments[0].texture?.sampleCount ?? 0), depth \(rpd.depthAttachment.texture?.pixelFormat.rawValue ?? 0), stencil \(rpd.stencilAttachment.texture?.pixelFormat.rawValue ?? 0), view \(r is SCNView), reverseZ \(usesReverseZ)\n".data(using: .utf8)!)
        }
        guard let out = pendingCloudOutput, let enc = r.currentRenderCommandEncoder,
              let device = r.device ?? MTLCreateSystemDefaultDevice(), let renderer = PointCloudRenderer.renderer(for: device) else { return }
        // Formats and sample count of the pass actually being encoded (the
        // snapshot renderer differs from the on-screen view).
        let rpd = r.currentRenderPassDescriptor
        let colorTex = rpd.colorAttachments[0].texture, depthTex = rpd.depthAttachment.texture, stencilTex = rpd.stencilAttachment.texture
        let colorFormat = colorTex?.pixelFormat ?? r.colorPixelFormat
        let depthFormat = depthTex?.pixelFormat ?? r.depthPixelFormat
        let stencilFormat = stencilTex?.pixelFormat ?? .invalid
        let samples = colorTex?.sampleCount ?? cloudSampleCount
        renderer.composite(out, into: enc, colorFormat: colorFormat, depthFormat: depthFormat, stencilFormat: stencilFormat, sampleCount: samples)
    }
}

extension ModelSCNView {
    /// Renders the scene offscreen through an SCNRenderer that drives this
    /// view's delegate, so point clouds composite exactly as on screen
    /// (SCNView.snapshot() bypasses the delegate). Used by headless capture.
    func offscreenSnapshot() -> NSImage? {
        guard let device = device ?? MTLCreateSystemDefaultDevice(), let scene, let pcr = PointCloudRenderer.renderer(for: device) else { return nil }
        let px = convertToBacking(bounds).size
        let w = max(1, Int(px.width.rounded())), h = max(1, Int(px.height.rounded()))
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        cd.usage = [.renderTarget, .shaderRead]; cd.storageMode = .shared
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        dd.usage = .renderTarget; dd.storageMode = .private
        guard let color = device.makeTexture(descriptor: cd), let depth = device.makeTexture(descriptor: dd) else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = pointOfView
        renderer.delegate = self
        renderer.usesReverseZ = true
        cloudLock.lock(); cloudViewportPixels = SIMD2(w, h); cloudLock.unlock()
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = color; rpd.colorAttachments[0].loadAction = .clear; rpd.colorAttachments[0].storeAction = .store
        let bg = (scene.background.contents as? NSColor)?.usingColorSpace(.deviceRGB) ?? NSColor.white
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: Double(bg.redComponent), green: Double(bg.greenComponent), blue: Double(bg.blueComponent), alpha: 1)
        rpd.depthAttachment.texture = depth; rpd.depthAttachment.loadAction = .clear; rpd.depthAttachment.storeAction = .dontCare; rpd.depthAttachment.clearDepth = 0
        guard let cb = pcr.queue.makeCommandBuffer() else { return nil }
        renderer.render(atTime: 0, viewport: CGRect(x: 0, y: 0, width: w, height: h), commandBuffer: cb, passDescriptor: rpd)
        cb.commit()
        cb.waitUntilCompleted()
        guard let img = PointCloudRenderer.cgImage(of: color) else { return nil }
        return NSImage(cgImage: img, size: bounds.size)
    }
}

extension simd_float4x4 {
    init(_ m: SCNMatrix4) { self.init(columns: (SIMD4(Float(m.m11), Float(m.m12), Float(m.m13), Float(m.m14)), SIMD4(Float(m.m21), Float(m.m22), Float(m.m23), Float(m.m24)), SIMD4(Float(m.m31), Float(m.m32), Float(m.m33), Float(m.m34)), SIMD4(Float(m.m41), Float(m.m42), Float(m.m43), Float(m.m44)))) }
}
