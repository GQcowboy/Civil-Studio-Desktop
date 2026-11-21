import Foundation
import AppKit
import ImageIO
import Metal
import simd
import CivilCore

// Metal point cloud renderer shared by the 3D view (composited into SceneKit's
// pass) and the plan view (rendered to an image). Positions reach the GPU as
// the file's int32 coordinates; each node's origin is subtracted in integer
// arithmetic and the node is placed relative to the camera in double on the
// CPU, so state-plane coordinates render without jitter.

/// Camera for one render, in "render space" (the 3D view's SceneKit space or
/// the plan view's drawing space), everything relative to the eye.
struct PointCloudCamera {
    var eye: SIMD3<Double>
    /// Rotation-only view matrix (the eye is the origin).
    var view: simd_double4x4
    var projection: simd_double4x4
    var viewportPixels: SIMD2<Int>
    /// Pixels per render unit at distance 1 (perspective) or pixels per unit (orthographic).
    var projFactor: Double
    var isOrthographic: Bool
    /// The depth buffer runs from 1 at the near plane to 0 at the far one (the 3D view, to match SceneKit's).
    var reversedDepth = false
    /// A parallel view turned any way (the 3D view): the direction it looks, in render space, and how far
    /// in front of `eye` what it looks at is. Nil for a view straight down the render z axis (the plan image).
    var sight: (forward: SIMD3<Double>, focus: Double)? = nil
    /// Drawing space → render space.
    var toRender: (Point3D) -> SIMD3<Double>
    /// Linear part of `toRender` (drawing offsets → render offsets).
    var basis: simd_double3x3

    var viewProjection: simd_double4x4 { projection * view }

    /// Frustum planes (a, b, c, d) with the inside on the positive side, in render space relative to the eye.
    var planes: [SIMD4<Double>] {
        let m = viewProjection
        // Rows of the matrix (simd is column-major).
        func row(_ i: Int) -> SIMD4<Double> { SIMD4(m[0][i], m[1][i], m[2][i], m[3][i]) }
        let r0 = row(0), r1 = row(1), r2 = row(2), r3 = row(3)
        return [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2].map { p in
            let n = (p.x * p.x + p.y * p.y + p.z * p.z).squareRoot()
            return n > 0 ? p / n : p
        }
    }
}

/// Per-frame description of one cloud.
struct PointCloudDrawSpec {
    var cloud: PointCloud
    var loaded: PointCloudCache.Loaded
    var drawingUnit: LinearUnit
    var budget: Int
    /// The live point selection, drawn tinted.
    var highlight: PointCloudVolume? = nil
}

struct PointCloudRenderStats {
    var nodesSelected = 0
    var nodesDrawn = 0
    var pointsDrawn = 0
    var nodesPending = 0
}

final class PointCloudRenderer {
    // Mirrors CloudUniforms in PointCloud.metal.
    struct CloudUniforms {
        var viewProj = matrix_identity_float4x4
        var toRender = matrix_identity_float3x3
        var toDrawing2D = matrix_identity_float2x2
        var fileScale = SIMD3<Float>(1, 1, 1)
        var unitScale: Float = 1
        var projFactor: Float = 1
        var colorMode: Int32 = 0
        var isOrtho: Int32 = 0
        var singleColor = SIMD4<Float>(1, 1, 1, 1)
        var intensityRange = SIMD2<Float>(0, 65535)
        var elevationRange = SIMD2<Float>(0, 1)
        var pointSize: Float = 2
        var maxPointSize: Float = 6
        var hasCrop: Int32 = 0
        var cropInverted: Int32 = 0
        var cropOrigin = SIMD2<Float>(0, 0)
        var cropSize = SIMD2<Float>(1, 1)
        var cropZ = SIMD2<Float>(0, 0)
        var cropZEnabled: Int32 = 0
        /// Classification regions in the region table (0 = none).
        var regionCount: Int32 = 0
        /// Volume operations (volume crops, volume classification regions, the selection highlight).
        var volumeOpCount: Int32 = 0
        /// File-space offset (scaled) → drawing-space offset, all three ways: a cloud that registration has
        /// tilted has elevations that depend on plan position and the other way about. Last, so the fields
        /// before it sit where they always have.
        var toDrawing3 = matrix_identity_float3x3
        /// A parallel 3D view: xyz · (render position from the eye) + w is the depth along the line of
        /// sight, in view heights from what is looked at. Zero for the plan image, which looks straight down.
        var sightDepth = SIMD4<Float>(0, 0, 0, 0)
    }

    /// One volume operation on the GPU: a range of pieces, and what being
    /// inside means (kind 0 crop with `inverted`, 1 classify from→to, 2 highlight).
    struct VolumeOpGPU {
        var pieceStart: Int32 = 0, pieceCount: Int32 = 0, kind: Int32 = 0, inverted: Int32 = 0
        var fromClass: Int32 = -1, toClass: Int32 = 0, pad0: Int32 = 0, pad1: Int32 = 0
    }
    /// A convex piece: a range of half-space planes (xyz normal, w offset, relative to the crop origin).
    struct VolumePieceGPU {
        var planeStart: Int32 = 0, planeCount: Int32 = 0, subtract: Int32 = 0, pad: Int32 = 0
    }

    /// One manual classification region on the GPU (see `PointCloudClassRegion`).
    struct ClassRegionGPU {
        var z = SIMD2<Float>(-1e30, 1e30)
        var fromClass: Int32 = -1
        var toClass: Int32 = 0
    }
    static let maxRegions = 255

    struct NodeUniforms {
        var originInt = SIMD3<Int32>(0, 0, 0)
        var originRel = SIMD3<Float>(0, 0, 0)
        var originDrawing = SIMD2<Float>(0, 0)
        var originZ: Float = 0
        var spacing: Float = 1
    }

    struct EdlUniforms {
        var texelSize = SIMD2<Float>(0, 0)
        var radius: Float = 1.4
        var strength: Float = 0.4
        var enabled: Int32 = 1
        var pad0: Int32 = 0, pad1: Int32 = 0, pad2: Int32 = 0
    }

    struct Output {
        var color: MTLTexture
        var depth: MTLTexture
        var reversedDepth = false
        var stats: PointCloudRenderStats
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let pointPipeline: MTLRenderPipelineState
    private let edlPipeline: MTLRenderPipelineState
    private let pointDepth: MTLDepthStencilState
    private let pointDepthReversed: MTLDepthStencilState
    private var compositeDepthReversed: MTLDepthStencilState?
    private var compositePipelines: [String: MTLRenderPipelineState] = [:]
    private var compositeDepthState: MTLDepthStencilState?
    private var colorTex: MTLTexture?, linearDepthTex: MTLTexture?, depthTex: MTLTexture?, outTex: MTLTexture?
    private var cropMasks: [UUID: (hash: Int, texture: MTLTexture, origin: SIMD2<Float>, size: SIMD2<Float>)] = [:]
    private var regionMasks: [UUID: (hash: Int, texture: MTLTexture)] = [:]
    private lazy var emptyRegionMask: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        let t = device.makeTexture(descriptor: d)
        var zero: UInt8 = 0
        t?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 1)
        return t
    }()
    private let lock = NSLock()

    private static var shared: [ObjectIdentifier: PointCloudRenderer] = [:]
    private static let sharedLock = NSLock()

    /// One renderer per Metal device (SceneKit's view and the plan view share it).
    static func renderer(for device: MTLDevice) -> PointCloudRenderer? {
        sharedLock.lock(); defer { sharedLock.unlock() }
        if let r = shared[ObjectIdentifier(device)] { return r }
        guard let r = try? PointCloudRenderer(device: device) else { return nil }
        shared[ObjectIdentifier(device)] = r
        return r
    }

    static var `default`: PointCloudRenderer? { MTLCreateSystemDefaultDevice().flatMap { renderer(for: $0) } }

    enum RendererError: Error { case noLibrary, noQueue }

    init(device: MTLDevice) throws {
        self.device = device
        guard let q = device.makeCommandQueue() else { throw RendererError.noQueue }
        queue = q
        let opts = MTLCompileOptions()
        opts.fastMathEnabled = true
        let lib = try device.makeLibrary(source: PointCloudShaderSource.text, options: opts)
        library = lib

        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .int3; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .uchar4; vd.attributes[1].offset = 0; vd.attributes[1].bufferIndex = 1
        vd.attributes[2].format = .ushort; vd.attributes[2].offset = 4; vd.attributes[2].bufferIndex = 1
        vd.attributes[3].format = .uchar; vd.attributes[3].offset = 6; vd.attributes[3].bufferIndex = 1
        vd.attributes[4].format = .uchar; vd.attributes[4].offset = 7; vd.attributes[4].bufferIndex = 1
        vd.layouts[0].stride = 12; vd.layouts[1].stride = 8

        let pd = MTLRenderPipelineDescriptor()
        pd.label = "point cloud points"
        pd.vertexFunction = lib.makeFunction(name: "pointVertex")
        pd.fragmentFunction = lib.makeFunction(name: "pointFragment")
        pd.vertexDescriptor = vd
        pd.colorAttachments[0].pixelFormat = .bgra8Unorm
        pd.colorAttachments[1].pixelFormat = .r32Float
        pd.depthAttachmentPixelFormat = .depth32Float
        pointPipeline = try device.makeRenderPipelineState(descriptor: pd)

        let ed = MTLRenderPipelineDescriptor()
        ed.label = "point cloud EDL"
        ed.vertexFunction = lib.makeFunction(name: "fullscreenVertex")
        ed.fragmentFunction = lib.makeFunction(name: "edlFragment")
        ed.colorAttachments[0].pixelFormat = .bgra8Unorm
        edlPipeline = try device.makeRenderPipelineState(descriptor: ed)

        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less; ds.isDepthWriteEnabled = true
        pointDepth = device.makeDepthStencilState(descriptor: ds)!
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .greater; dr.isDepthWriteEnabled = true
        pointDepthReversed = device.makeDepthStencilState(descriptor: dr)!
    }

    // MARK: Textures

    private func ensureTextures(_ size: SIMD2<Int>) {
        let w = max(1, size.x), h = max(1, size.y)
        if let t = colorTex, t.width == w, t.height == h { return }
        func make(_ format: MTLPixelFormat, shared: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = shared ? .shared : .private
            return device.makeTexture(descriptor: d)
        }
        colorTex = make(.bgra8Unorm, shared: false)
        linearDepthTex = make(.r32Float, shared: false)
        depthTex = make(.depth32Float, shared: false)
        outTex = make(.bgra8Unorm, shared: true)
    }

    /// Binds a small array inline, or through a buffer past Metal's 4 KB inline limit.
    private func bindVertexArray<T>(_ enc: MTLRenderCommandEncoder, _ a: [T], index: Int) {
        let length = MemoryLayout<T>.stride * a.count
        if length <= 4000 { a.withUnsafeBytes { enc.setVertexBytes($0.baseAddress!, length: length, index: index) } }
        else if let buf = a.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: length, options: .storageModeShared) }) { enc.setVertexBuffer(buf, offset: 0, index: index) }
    }

    // MARK: Crop masks

    /// Rasterises the cloud's enabled crops into a mask over its plan bounds (1 = shown).
    /// The drawing-space frame the crop and region masks cover.
    private func maskFrame(for c: PointCloud, unit: LinearUnit) -> Bounds2D? { c.bounds(drawingUnit: unit)?.expanded(by: 1) }

    /// Classification regions rasterised into an index mask (0 = no region,
    /// k = the k-th enabled region, later regions painted over earlier ones).
    private func regionMask(for c: PointCloud, unit: LinearUnit) -> (MTLTexture, [ClassRegionGPU])? {
        let regions = Array(c.classRegions.filter { $0.isEnabled && $0.vertices.count >= 3 }.suffix(PointCloudRenderer.maxRegions))
        guard !regions.isEmpty, let b = maskFrame(for: c, unit: unit) else { regionMasks[c.id] = nil; return nil }
        let table = regions.map { r in ClassRegionGPU(z: SIMD2(Float(r.minZ ?? -1e30), Float(r.maxZ ?? 1e30)), fromClass: Int32(r.fromClass ?? -1), toClass: Int32(r.toClass)) }
        var h = Hasher(); h.combine(regions); h.combine(b)
        let hash = h.finalize()
        if let m = regionMasks[c.id], m.hash == hash { return (m.texture, table) }
        let n = 1024
        var mask = [UInt8](repeating: 0, count: n * n)
        let cs = CGColorSpaceCreateDeviceGray()
        mask.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setShouldAntialias(false)
            for (i, r) in regions.enumerated() {
                ctx.setFillColor(gray: CGFloat(i + 1) / 255, alpha: 1)
                let path = CGMutablePath()
                path.addLines(between: r.vertices.map { CGPoint(x: ($0.x - b.minX) / b.width * Double(n), y: ($0.y - b.minY) / b.height * Double(n)) }); path.closeSubpath()
                ctx.addPath(path); ctx.fillPath()
            }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: n, height: n, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: mask, bytesPerRow: n)
        regionMasks[c.id] = (hash, tex)
        return (tex, table)
    }

    private func cropMask(for c: PointCloud, unit: LinearUnit) -> (MTLTexture, SIMD2<Float>, SIMD2<Float>)? {
        let crops = c.crops.filter { $0.isEnabled && $0.vertices.count >= 3 }
        guard !crops.isEmpty, let b = maskFrame(for: c, unit: unit) else { cropMasks[c.id] = nil; return nil }
        var h = Hasher(); h.combine(crops); h.combine(b)
        let hash = h.finalize()
        if let m = cropMasks[c.id], m.hash == hash { return (m.texture, m.origin, m.size) }
        let n = 1024
        var mask = [UInt8](repeating: 255, count: n * n)
        let cs = CGColorSpaceCreateDeviceGray()
        for crop in crops {
            var layer = [UInt8](repeating: 0, count: n * n)
            layer.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.setFillColor(gray: 1, alpha: 1)
                if crop.inverted { ctx.fill(CGRect(x: 0, y: 0, width: n, height: n)) }
                let path = CGMutablePath()
                let pts = crop.vertices.map { CGPoint(x: ($0.x - b.minX) / b.width * Double(n), y: ($0.y - b.minY) / b.height * Double(n)) }
                path.addLines(between: pts); path.closeSubpath()
                ctx.addPath(path)
                if crop.inverted { ctx.setFillColor(gray: 0, alpha: 1) }
                ctx.fillPath()
            }
            for i in 0..<(n * n) where layer[i] == 0 { mask[i] = 0 }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        // CGContext rows start at the bottom; the shader flips v, so upload as is.
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: mask, bytesPerRow: n)
        let origin = SIMD2<Float>(Float(b.minX), Float(b.minY)), size = SIMD2<Float>(Float(b.width), Float(b.height))
        cropMasks[c.id] = (hash, tex, origin, size)
        return (tex, origin, size)
    }

    // MARK: Rendering

    /// Renders the clouds into the colour (after EDL) and depth textures.
    /// Nodes that are not loaded yet are requested from the cache.
    func render(_ specs: [PointCloudDrawSpec], camera: PointCloudCamera, cache: PointCloudCache, commandBuffer: MTLCommandBuffer, classColor: (Int) -> SIMD4<Float>) -> Output? {
        lock.lock(); defer { lock.unlock() }
        ensureTextures(camera.viewportPixels)
        guard let colorTex, let linearDepthTex, let depthTex, let outTex else { return nil }
        cache.nextTick()
        let tick = cache.tick
        var stats = PointCloudRenderStats()

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = colorTex; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[1].texture = linearDepthTex; rp.colorAttachments[1].loadAction = .clear; rp.colorAttachments[1].storeAction = .store
        rp.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.depthAttachment.texture = depthTex; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.storeAction = .store; rp.depthAttachment.clearDepth = camera.reversedDepth ? 0 : 1
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        enc.label = "point clouds"
        enc.setRenderPipelineState(pointPipeline)
        enc.setDepthStencilState(camera.reversedDepth ? pointDepthReversed : pointDepth)
        let planes = camera.planes
        let vp = simd_float4x4(camera.viewProjection)
        var anyEDL = false

        for spec in specs {
            let c = spec.cloud, l = spec.loaded, unit = spec.drawingUnit
            let h = l.file.header
            let unitScale = c.unitScale(drawingUnit: unit)
            // File offsets (× fileScale) → drawing offsets → render offsets. The file's axes as they stand in
            // the drawing: its unit, the way registration has set it in space, and its plan placement.
            let axes = c.axes(drawingUnit: unit)
            let toDrawing = simd_double3x3(columns: (SIMD3(axes.x.x, axes.x.y, axes.x.z), SIMD3(axes.y.x, axes.y.y, axes.y.z), SIMD3(axes.z.x, axes.z.y, axes.z.z)))
            let toRender = camera.basis * toDrawing
            let placement = c.placement.transform(basePoint: .zero)
            var u = CloudUniforms()
            u.viewProj = vp
            u.toRender = simd_float3x3(toRender)
            u.toDrawing2D = simd_float2x2(columns: (SIMD2(Float(axes.x.x), Float(axes.x.y)), SIMD2(Float(axes.y.x), Float(axes.y.y))))
            u.toDrawing3 = simd_float3x3(toDrawing)
            u.fileScale = SIMD3(Float(h.scale.x), Float(h.scale.y), Float(h.scale.z))
            u.unitScale = Float(unitScale)
            u.projFactor = Float(camera.projFactor)
            u.isOrtho = camera.isOrthographic ? 1 : 0
            if camera.isOrthographic, let s = camera.sight, camera.projFactor > 0 {
                // Depth for the eye-dome shading, in units of 0.8 of the view's height: what a perspective
                // view framing the same thing compares, so the shading is as strong in either projection.
                let unit = 0.8 * Double(camera.viewportPixels.y) / camera.projFactor
                u.sightDepth = SIMD4(Float(s.forward.x / unit), Float(s.forward.y / unit), Float(s.forward.z / unit), Float(-s.focus / unit))
            }
            let style = c.style
            u.colorMode = Int32(PointCloudStyle.ColorMode.allCases.firstIndex(of: style.colorMode) ?? 0)
            if style.colorMode == .scan && !l.hasColor { u.colorMode = 1 }
            u.singleColor = classColor(style.singleColor)
            u.intensityRange = SIMD2(Float(style.intensityMin ?? l.intensityRange.0), Float(style.intensityMax ?? l.intensityRange.1))
            let zr = c.elevationRange(drawingUnit: unit)
            u.elevationRange = SIMD2(Float(style.elevationMin ?? zr.lowerBound), Float(style.elevationMax ?? zr.upperBound))
            u.pointSize = Float(max(1, style.pointSize))
            u.maxPointSize = Float(max(1, style.pointSize) * 3)
            let zLimits = c.crops.filter(\.isEnabled).compactMap { crop -> (Double, Double)? in crop.minZ == nil && crop.maxZ == nil ? nil : (crop.minZ ?? -1e30, crop.maxZ ?? 1e30) }
            if !zLimits.isEmpty {
                u.cropZEnabled = 1
                u.cropZ = SIMD2(Float(zLimits.map(\.0).max()!), Float(zLimits.map(\.1).min()!))
            }
            var maskTex: MTLTexture? = nil
            if let (tex, origin, size) = cropMask(for: c, unit: unit) { maskTex = tex; u.hasCrop = 1; u.cropOrigin = origin; u.cropSize = size }
            var regionTex: MTLTexture? = emptyRegionMask
            var regionTable = [ClassRegionGPU()]
            // Classification regions apply in the order they were made, each to the class the one before left
            // (as `PointCloud.classification(of:)` does). A handful are evaluated one after another as volumes,
            // which keeps that order exactly. Many polygon regions go through the index mask instead, where a
            // texel holds only the last region over it.
            let usableRegions = c.classRegions.filter(\.isUsable)
            let regionVolumes: [(PointCloudVolume, PointCloudClassRegion)] = usableRegions.map { r in (r.volume ?? PointCloudVolume.prism(r.vertices, minZ: r.minZ, maxZ: r.maxZ), r) }
            let regionsInOrder = usableRegions.count <= 32 && regionVolumes.reduce(0) { $0 + $1.0.pieces.count } <= 256
            if !regionsInOrder, let (tex, table) = regionMask(for: c, unit: unit), let b = maskFrame(for: c, unit: unit) {
                regionTex = tex; regionTable = table; u.regionCount = Int32(table.count)
                u.cropOrigin = SIMD2(Float(b.minX), Float(b.minY)); u.cropSize = SIMD2(Float(b.width), Float(b.height))
            }
            // Volume operations: crops and classification regions made from a
            // selected piece, plus the live selection tint. Planes are moved to
            // the crop origin so single precision holds on state-plane coordinates.
            let volumeCrops = c.crops.filter { $0.isEnabled && $0.volume != nil }
            let volumeRegions = regionsInOrder ? [] : c.classRegions.filter { $0.isEnabled && $0.volume != nil }
            var ops: [VolumeOpGPU] = [], opPieces: [VolumePieceGPU] = [], opPlanes: [SIMD4<Float>] = []
            if !volumeCrops.isEmpty || !volumeRegions.isEmpty || (regionsInOrder && !regionVolumes.isEmpty) || spec.highlight != nil, let b = maskFrame(for: c, unit: unit) {
                u.cropOrigin = SIMD2(Float(b.minX), Float(b.minY)); u.cropSize = SIMD2(Float(b.width), Float(b.height))
                func addOp(_ v: PointCloudVolume, kind: Int32, inverted: Bool = false, fromClass: Int32 = -1, toClass: Int32 = 0) {
                    guard !v.isEmpty else { return }
                    var op = VolumeOpGPU(); op.pieceStart = Int32(opPieces.count); op.pieceCount = Int32(v.pieces.count)
                    op.kind = kind; op.inverted = inverted ? 1 : 0; op.fromClass = fromClass; op.toClass = toClass
                    for piece in v.pieces {
                        opPieces.append(VolumePieceGPU(planeStart: Int32(opPlanes.count), planeCount: Int32(piece.planes.count), subtract: piece.subtract ? 1 : 0, pad: 0))
                        for pl in piece.planes {
                            opPlanes.append(SIMD4(Float(pl.normal.x), Float(pl.normal.y), Float(pl.normal.z), Float(pl.offset - pl.normal.x * b.minX - pl.normal.y * b.minY)))
                        }
                    }
                    ops.append(op)
                }
                for crop in volumeCrops { addOp(crop.volume!, kind: 0, inverted: crop.inverted) }
                for r in volumeRegions { addOp(r.volume!, kind: 1, fromClass: Int32(r.fromClass ?? -1), toClass: Int32(r.toClass)) }
                if regionsInOrder { for (v, r) in regionVolumes { addOp(v, kind: 1, fromClass: Int32(r.fromClass ?? -1), toClass: Int32(r.toClass)) } }
                if let hl = spec.highlight { addOp(hl, kind: 2) }
            }
            u.volumeOpCount = Int32(ops.count)
            if ops.isEmpty { ops = [VolumeOpGPU()] }
            if opPieces.isEmpty { opPieces = [VolumePieceGPU()] }
            if opPlanes.isEmpty { opPlanes = [SIMD4<Float>(0, 0, 0, 0)] }
            bindVertexArray(enc, ops, index: 6); bindVertexArray(enc, opPieces, index: 7); bindVertexArray(enc, opPlanes, index: 8)
            let cropOrigin = Point2D(x: Double(u.cropOrigin.x), y: Double(u.cropOrigin.y))
            var colors = (0..<256).map { k -> SIMD4<Float> in style.hiddenClasses.contains(k) ? SIMD4(0, 0, 0, 0) : classColor(style.color(forClass: k)) }
            if style.colorMode != .classification { for k in 0..<256 where !style.hiddenClasses.contains(k) { colors[k].w = 1 } }
            enc.setVertexBytes(&u, length: MemoryLayout<CloudUniforms>.stride, index: 2)
            enc.setFragmentBytes(&u, length: MemoryLayout<CloudUniforms>.stride, index: 2)
            enc.setVertexBytes(&colors, length: MemoryLayout<SIMD4<Float>>.stride * 256, index: 4)
            enc.setVertexBytes(&regionTable, length: MemoryLayout<ClassRegionGPU>.stride * regionTable.count, index: 5)
            enc.setVertexTexture(regionTex, index: 0)
            enc.setFragmentTexture(maskTex, index: 0)
            if style.eyeDomeLighting { anyEDL = true }

            // Node selection: sphere-frustum test, priority by projected size,
            // children skipped once their spacing would be under a pixel.
            let hier = l.hierarchy
            let basisScale = max(abs(camera.basis[0][0]), abs(camera.basis[1][1]), abs(camera.basis[2][2]), abs(camera.basis[1][2]), abs(camera.basis[2][1]))
            let selected = hier.select(budget: spec.budget) { key -> Double? in
                let b = hier.bounds(of: key)
                let centerFile = Point3D(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2, z: (b.min.z + b.max.z) / 2)
                let centerR = camera.toRender(c.toDrawing(centerFile, drawingUnit: unit)) - camera.eye
                let radius = PointCloudCulling.radius(cubeSize: b.max.x - b.min.x) * unitScale * max(abs(c.placement.scale.dx), abs(c.placement.scale.dy), 1) * basisScale
                for p in planes where p.x * centerR.x + p.y * centerR.y + p.z * centerR.z + p.w < -radius { return nil }
                let spacingR = hier.spacing(of: key) * unitScale * basisScale
                if camera.isOrthographic {
                    let spacingPx = spacingR * camera.projFactor
                    if key.level > 0, spacingPx < 0.8 { return nil }
                    return radius * camera.projFactor
                }
                let dist = max(simd_length(centerR) - radius, 1e-3)
                let spacingPx = spacingR * camera.projFactor / dist
                if key.level > 0, spacingPx < 0.8 { return nil }
                return PointCloudCulling.projectedSize(radius: radius, distance: dist, projFactor: camera.projFactor)
            }
            stats.nodesSelected += selected.count
            var missing: [VoxelKey] = []
            for e in selected {
                guard let data = l.node(e.key, tick: tick) else { missing.append(e.key); continue }
                guard let bufs = data.buffers(on: device) else { continue }
                let b = hier.bounds(of: e.key)
                let originInt = h.integer(b.min)
                let originFile = h.coordinate(x: originInt.0, y: originInt.1, z: originInt.2)
                let originDrawing = c.toDrawing(originFile, drawingUnit: unit)
                let rel = camera.toRender(originDrawing) - camera.eye
                var nu = NodeUniforms()
                nu.originInt = SIMD3(originInt.0, originInt.1, originInt.2)
                nu.originRel = SIMD3(Float(rel.x), Float(rel.y), Float(rel.z))
                nu.originDrawing = SIMD2(Float(originDrawing.x - cropOrigin.x), Float(originDrawing.y - cropOrigin.y))
                nu.originZ = Float(originDrawing.z)
                nu.spacing = Float(hier.spacing(of: e.key) * unitScale * basisScale)
                _ = placement
                enc.setVertexBuffer(bufs.positions, offset: 0, index: 0)
                enc.setVertexBuffer(bufs.attributes, offset: 0, index: 1)
                enc.setVertexBytes(&nu, length: MemoryLayout<NodeUniforms>.stride, index: 3)
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: data.count)
                stats.nodesDrawn += 1
                stats.pointsDrawn += data.count
            }
            stats.nodesPending += missing.count
            if !missing.isEmpty { cache.request(l, keys: Array(missing.prefix(48))) }
        }
        enc.endEncoding()

        // Eye-Dome Lighting into the output texture.
        let ep = MTLRenderPassDescriptor()
        ep.colorAttachments[0].texture = outTex; ep.colorAttachments[0].loadAction = .clear; ep.colorAttachments[0].storeAction = .store
        ep.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let e2 = commandBuffer.makeRenderCommandEncoder(descriptor: ep) else { return nil }
        e2.label = "point cloud EDL"
        e2.setRenderPipelineState(edlPipeline)
        var eu = EdlUniforms()
        eu.texelSize = SIMD2(1 / Float(outTex.width), 1 / Float(outTex.height))
        eu.radius = Float(max(1.0, Double(outTex.height) / 900.0))
        eu.enabled = anyEDL ? 1 : 0
        e2.setFragmentTexture(colorTex, index: 0)
        e2.setFragmentTexture(linearDepthTex, index: 1)
        e2.setFragmentBytes(&eu, length: MemoryLayout<EdlUniforms>.stride, index: 0)
        e2.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e2.endEncoding()
        return Output(color: outTex, depth: depthTex, reversedDepth: camera.reversedDepth, stats: stats)
    }

    // MARK: Compositing into another pass (SceneKit)

    /// Draws `output` into an active encoder, writing depth.
    func composite(_ output: Output, into enc: MTLRenderCommandEncoder, colorFormat: MTLPixelFormat, depthFormat: MTLPixelFormat, stencilFormat: MTLPixelFormat, sampleCount: Int) {
        let key = "\(colorFormat.rawValue)|\(depthFormat.rawValue)|\(stencilFormat.rawValue)|\(sampleCount)"
        let pipeline: MTLRenderPipelineState
        if let p = compositePipelines[key] { pipeline = p } else {
            let d = MTLRenderPipelineDescriptor()
            d.label = "point cloud composite"
            d.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            d.fragmentFunction = library.makeFunction(name: "compositeFragment")
            d.colorAttachments[0].pixelFormat = colorFormat
            d.depthAttachmentPixelFormat = depthFormat
            if stencilFormat != .invalid { d.stencilAttachmentPixelFormat = stencilFormat }
            d.rasterSampleCount = max(1, sampleCount)
            do { let p = try device.makeRenderPipelineState(descriptor: d); compositePipelines[key] = p } catch { FileHandle.standardError.write("pc composite pipeline failed (\(key)): \(error)\n".data(using: .utf8)!); return }
            guard let p = compositePipelines[key] else { return }
            pipeline = p
        }
        if compositeDepthState == nil {
            let ds = MTLDepthStencilDescriptor(); ds.depthCompareFunction = .less; ds.isDepthWriteEnabled = true
            compositeDepthState = device.makeDepthStencilState(descriptor: ds)
        }
        enc.pushDebugGroup("point clouds")
        enc.setRenderPipelineState(pipeline)
        if compositeDepthReversed == nil {
            let ds = MTLDepthStencilDescriptor(); ds.depthCompareFunction = .greater; ds.isDepthWriteEnabled = true
            compositeDepthReversed = device.makeDepthStencilState(descriptor: ds)
        }
        if let s = output.reversedDepth ? compositeDepthReversed : compositeDepthState { enc.setDepthStencilState(s) }
        enc.setCullMode(.none)
        enc.setFragmentTexture(output.color, index: 0)
        enc.setFragmentTexture(output.depth, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.popDebugGroup()
    }

    /// CPU copy of a shared BGRA texture (debugging and the plan view).
    static func cgImage(of tex: MTLTexture) -> CGImage? {
        let bytesPerRow = tex.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * tex.height)
        tex.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, tex.width, tex.height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: tex.width, height: tex.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes a texture to a PNG (debugging: CIVILSTUDIO_PC_DUMP).
    static func dump(_ tex: MTLTexture, to url: URL) {
        guard let img = cgImage(of: tex), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    // MARK: Plan view image

    /// Renders the clouds top-down over `window` (drawing space) into an image of `pixels`.
    func planImage(_ specs: [PointCloudDrawSpec], window: Bounds2D, pixels: SIMD2<Int>, zRange: ClosedRange<Double>, cache: PointCloudCache, classColor: (Int) -> SIMD4<Float>) -> (CGImage, PointCloudRenderStats)? {
        guard pixels.x > 0, pixels.y > 0, window.width > 0, window.height > 0 else { return nil }
        let eyeZ = zRange.upperBound + 10
        let eye = SIMD3<Double>(window.center.x, window.center.y, eyeZ)
        let near = 1.0, far = eyeZ - zRange.lowerBound + 10
        let w = window.width, h = window.height
        // Orthographic projection (Metal clip z in 0...1), looking down -Z with +Y up.
        var proj = simd_double4x4(diagonal: SIMD4(2 / w, 2 / h, -1 / (far - near), 1))
        proj[3][2] = -near / (far - near)
        let camera = PointCloudCamera(eye: eye, view: matrix_identity_double4x4, projection: proj, viewportPixels: pixels, projFactor: Double(pixels.y) / h, isOrthographic: true, toRender: { SIMD3($0.x, $0.y, $0.z) }, basis: matrix_identity_double3x3)
        guard let cb = queue.makeCommandBuffer() else { return nil }
        guard let out = render(specs, camera: camera, cache: cache, commandBuffer: cb, classColor: classColor) else { return nil }
        cb.commit()
        cb.waitUntilCompleted()
        let tex = out.color
        let bytesPerRow = tex.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * tex.height)
        tex.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, tex.width, tex.height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let img = CGImage(width: tex.width, height: tex.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return (img, out.stats)
    }
}

extension simd_float4x4 {
    init(_ m: simd_double4x4) { self.init(columns: (SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3))) }
}
extension simd_float3x3 {
    init(_ m: simd_double3x3) { self.init(columns: (SIMD3<Float>(m.columns.0), SIMD3<Float>(m.columns.1), SIMD3<Float>(m.columns.2))) }
}
