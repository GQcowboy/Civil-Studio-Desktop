import AppKit
import Metal
import CoreText

let W = 2196, H = 1142
func makeCtx() -> CGContext {
    CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}
func time(_ name: String, reps: Int = 5, _ f: () -> Void) {
    f()
    let t0 = CFAbsoluteTimeGetCurrent()
    for _ in 0..<reps { f() }
    print(String(format: "%-46@ %8.2f ms", name as NSString, (CFAbsoluteTimeGetCurrent() - t0) / Double(reps) * 1000))
}
var rng = SystemRandomNumberGenerator()
func places(_ n: Int) -> [CGPoint] { (0..<n).map { _ in CGPoint(x: CGFloat.random(in: 0..<CGFloat(W), using: &rng), y: CGFloat.random(in: 0..<CGFloat(H), using: &rng)) } }

// The marker: a cross in a circle, 12 px across.
let size: CGFloat = 12
func markerPath() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: -size / 2, y: 0)); p.addLine(to: CGPoint(x: size / 2, y: 0))
    p.move(to: CGPoint(x: 0, y: -size / 2)); p.addLine(to: CGPoint(x: 0, y: size / 2))
    p.addEllipse(in: CGRect(x: -size / 4, y: -size / 4, width: size / 2, height: size / 2))
    return p
}
let marker = markerPath()
func setup(_ ctx: CGContext) { ctx.clear(CGRect(x: 0, y: 0, width: W, height: H)); ctx.setStrokeColor(NSColor.red.cgColor); ctx.setLineWidth(1.2); ctx.setLineJoin(.round); ctx.setLineCap(.round) }

// The sprite: the marker drawn once.
let pad = 2, S = Int(size) + 2 * pad
let spriteCtx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
spriteCtx.translateBy(x: CGFloat(S) / 2, y: CGFloat(S) / 2)
spriteCtx.setStrokeColor(NSColor.red.cgColor); spriteCtx.setLineWidth(1.2); spriteCtx.setLineJoin(.round); spriteCtx.setLineCap(.round)
spriteCtx.addPath(marker); spriteCtx.strokePath()
let sprite = spriteCtx.makeImage()!

for n in [2000, 5000, 20000, 100000] {
    print("--- \(n) markers")
    let pts = places(n)
    let ctx = makeCtx()
    if n <= 5000 {
        time("one path, one stroke (today)", reps: 2) {
            setup(ctx)
            let all = CGMutablePath()
            for p in pts { all.addPath(marker, transform: CGAffineTransform(translationX: p.x, y: p.y)) }
            ctx.addPath(all); ctx.strokePath()
        }
    }
    time("a stroke per marker") {
        setup(ctx)
        for p in pts { ctx.saveGState(); ctx.translateBy(x: p.x, y: p.y); ctx.addPath(marker); ctx.strokePath(); ctx.restoreGState() }
    }
    for chunk in [16, 64] {
        time("paths of \(chunk) markers") {
            setup(ctx)
            var i = 0
            while i < n {
                let all = CGMutablePath()
                for p in pts[i..<min(n, i + chunk)] { all.addPath(marker, transform: CGAffineTransform(translationX: p.x, y: p.y)) }
                ctx.addPath(all); ctx.strokePath(); i += chunk
            }
        }
    }
    time("CGImage stamp") {
        setup(ctx); ctx.interpolationQuality = .none
        for p in pts { ctx.draw(sprite, in: CGRect(x: (p.x - CGFloat(S) / 2).rounded(), y: (p.y - CGFloat(S) / 2).rounded(), width: CGFloat(S), height: CGFloat(S))) }
    }
    let layer = CGLayer(ctx, size: CGSize(width: S, height: S), auxiliaryInfo: nil)!
    layer.context!.draw(sprite, in: CGRect(x: 0, y: 0, width: S, height: S))
    time("CGLayer stamp") {
        setup(ctx)
        for p in pts { ctx.draw(layer, at: CGPoint(x: (p.x - CGFloat(S) / 2).rounded(), y: (p.y - CGFloat(S) / 2).rounded())) }
    }
    // Own blit: premultiplied source-over of the sprite's pixels straight into the bitmap.
    let sp = spriteCtx.data!.assumingMemoryBound(to: UInt32.self)
    time("own blit into the bitmap") {
        setup(ctx)
        let dst = ctx.data!.assumingMemoryBound(to: UInt32.self)
        for p in pts {
            let x0 = Int(p.x.rounded()) - S / 2, y0 = (H - 1 - Int(p.y.rounded())) - S / 2
            for sy in 0..<S {
                let dy = y0 + sy; if dy < 0 || dy >= H { continue }
                for sx in 0..<S {
                    let dx = x0 + sx; if dx < 0 || dx >= W { continue }
                    let s = sp[sy * S + sx]; let a = s >> 24
                    if a == 0 { continue }
                    if a == 255 { dst[dy * W + dx] = s; continue }
                    let d = dst[dy * W + dx], ia = 255 - a
                    let rb = ((d & 0x00FF00FF) * ia + 0x00800080) >> 8 & 0x00FF00FF
                    let ag = (((d >> 8) & 0x00FF00FF) * ia + 0x00800080) & 0xFF00FF00
                    dst[dy * W + dx] = s &+ (rb | ag)
                }
            }
        }
    }
}

// Metal: instanced sprites into an offscreen texture, then read back into a CGImage and drawn into the bitmap.
let device = MTLCreateSystemDefaultDevice()!
print("--- Metal on \(device.name)")
let src = """
#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; };
vertex VOut vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device float2 *places [[buffer(0)]], constant float4 &u [[buffer(1)]]) {
    float2 c = float2(vid & 1, vid >> 1);
    float2 p = floor(places[iid] + 0.5) + (c - 0.5) * u.z;
    VOut o; o.pos = float4(p.x / u.x * 2 - 1, p.y / u.y * 2 - 1, 0, 1); o.uv = float2(c.x, 1 - c.y); return o;
}
fragment float4 fs(VOut i [[stage_in]], texture2d<float> t [[texture(0)]]) {
    constexpr sampler s(filter::nearest);
    return t.sample(s, i.uv);
}
"""
let lib = try! device.makeLibrary(source: src, options: nil)
let pd = MTLRenderPipelineDescriptor()
pd.vertexFunction = lib.makeFunction(name: "vs"); pd.fragmentFunction = lib.makeFunction(name: "fs")
pd.colorAttachments[0].pixelFormat = .bgra8Unorm
pd.colorAttachments[0].isBlendingEnabled = true
pd.colorAttachments[0].sourceRGBBlendFactor = .one; pd.colorAttachments[0].sourceAlphaBlendFactor = .one
pd.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha; pd.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
let pipe = try! device.makeRenderPipelineState(descriptor: pd)
let queue = device.makeCommandQueue()!
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
let target = device.makeTexture(descriptor: td)!
let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: S, height: S, mipmapped: false)
let spriteTex = device.makeTexture(descriptor: sd)!
spriteTex.replace(region: MTLRegionMake2D(0, 0, S, S), mipmapLevel: 0, withBytes: spriteCtx.data!, bytesPerRow: S * 4)
var bytes = [UInt8](repeating: 0, count: W * H * 4)
for n in [2000, 20000, 100000, 1000000] {
    let pts = places(n).map { SIMD2<Float>(Float($0.x), Float($0.y)) }
    let ctx = makeCtx()
    var gpu = 0.0, read = 0.0, comp = 0.0
    let reps = 5
    for r in 0...reps {
        let t0 = CFAbsoluteTimeGetCurrent()
        let buf = device.makeBuffer(bytes: pts, length: n * 8, options: .storageModeShared)!
        var u = SIMD4<Float>(Float(W), Float(H), Float(S), 0)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0); rp.colorAttachments[0].storeAction = .store
        let cb = queue.makeCommandBuffer()!
        let enc = cb.makeRenderCommandEncoder(descriptor: rp)!
        enc.setRenderPipelineState(pipe); enc.setVertexBuffer(buf, offset: 0, index: 0); enc.setVertexBytes(&u, length: 16, index: 1); enc.setFragmentTexture(spriteTex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
        enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        let t1 = CFAbsoluteTimeGetCurrent()
        target.getBytes(&bytes, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        let t2 = CFAbsoluteTimeGetCurrent()
        let img = bytes.withUnsafeMutableBytes { raw -> CGImage in
            let c = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            return c.makeImage()!
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
        let t3 = CFAbsoluteTimeGetCurrent()
        if r > 0 { gpu += t1 - t0; read += t2 - t1; comp += t3 - t2 }
    }
    print(String(format: "Metal %7d markers: render %.2f ms, read back %.2f ms, draw into the view %.2f ms", n, gpu / Double(reps) * 1000, read / Double(reps) * 1000, comp / Double(reps) * 1000))
}

// Labels.
print("--- 1000 labels, three lines each")
let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
let texts = (0..<1000).map { "\($0 + 1)\n\(String(format: "%.2f", 100 + Double($0) * 0.013))\nGND" }
let lp = places(1000)
let lctx = makeCtx()
let g = NSGraphicsContext(cgContext: lctx, flipped: false)
NSGraphicsContext.current = g
time("NSAttributedString size + draw (today)") {
    for (i, t) in texts.enumerated() { let a = NSAttributedString(string: t, attributes: attrs); _ = a.size(); a.draw(at: lp[i]) }
}
time("CTLine made each time") {
    for (i, t) in texts.enumerated() {
        var y = lp[i].y
        for part in t.split(separator: "\n").reversed() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(part), attributes: attrs))
            lctx.textPosition = CGPoint(x: lp[i].x, y: y); CTLineDraw(line, lctx); y += 11
        }
    }
}
let cached: [[CTLine]] = texts.map { $0.split(separator: "\n").reversed().map { CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attrs)) } }
time("CTLine kept from the last redraw") {
    for (i, lines) in cached.enumerated() {
        var y = lp[i].y
        for line in lines { lctx.textPosition = CGPoint(x: lp[i].x, y: y); CTLineDraw(line, lctx); y += 11 }
    }
}
