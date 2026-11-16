import AppKit
import CivilCore

/// Draws point markers: the standard survey markers as paths, and the user's
/// own designs as images, at a size in screen points. Shared by the plan
/// view, plotted sheets and the previews in the Point Display dialog.
enum PointMarkerRenderer {
    /// A standard marker's outline and solid parts in a box `size` across, centred on the origin, turned
    /// `rotation` degrees counter-clockwise (y up).
    static func paths(_ marker: SurveyMarker, size: CGFloat, rotation: Double = 0) -> (stroke: CGPath, fill: CGPath) {
        let stroke = CGMutablePath(), fill = CGMutablePath()
        let t = CGAffineTransform(rotationAngle: CGFloat(rotation * .pi / 180)).scaledBy(x: size, y: size)
        func pt(_ p: Point2D) -> CGPoint { CGPoint(x: p.x, y: p.y) }
        for prim in marker.primitives {
            switch prim {
            case .line(let a, let b):
                stroke.move(to: pt(a), transform: t); stroke.addLine(to: pt(b), transform: t)
            case .polyline(let pts):
                guard let f = pts.first else { continue }
                stroke.move(to: pt(f), transform: t)
                for p in pts.dropFirst() { stroke.addLine(to: pt(p), transform: t) }
            case .polygon(let pts, let filled):
                guard let f = pts.first else { continue }
                for path in filled ? [stroke, fill] : [stroke] {
                    path.move(to: pt(f), transform: t)
                    for p in pts.dropFirst() { path.addLine(to: pt(p), transform: t) }
                    path.closeSubpath()
                }
            case .circle(let c, let r, let filled):
                let box = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                stroke.addEllipse(in: box, transform: t)
                if filled { fill.addEllipse(in: box, transform: t) }
            }
        }
        return (stroke, fill)
    }

    // MARK: The user's designs

    private static var images: [String: CGImage] = [:]
    private static var sources: [UUID: NSImage] = [:]

    /// A design as a bitmap `pixels` across, in its own colours or filled with a tint through its
    /// transparency (for one-colour artwork). Cached, since thousands of points share one.
    static func image(_ symbol: PointSymbolImage, pixels: CGFloat, tint: NSColor?) -> CGImage? {
        let px = max(8, min(1024, Int(pixels.rounded(.up))))
        // Sizes are bucketed so zooming does not fill the cache.
        let bucket = px <= 32 ? px : (px + 15) / 16 * 16
        let key = "\(symbol.id.uuidString)/\(symbol.data.count)/\(bucket)/\(tint.map { $0.description } ?? "")"
        if let c = images[key] { return c }
        let source: NSImage
        if let s = sources[symbol.id] { source = s } else {
            guard let s = NSImage(data: symbol.data), s.size.width > 0, s.size.height > 0 else { return nil }
            sources[symbol.id] = s; source = s
        }
        // The design keeps its shape inside the square.
        let aspect = source.size.width / source.size.height
        let w = aspect >= 1 ? CGFloat(bucket) : CGFloat(bucket) * aspect, h = aspect >= 1 ? CGFloat(bucket) / aspect : CGFloat(bucket)
        guard let ctx = CGContext(data: nil, width: bucket, height: bucket, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: (CGFloat(bucket) - w) / 2, y: (CGFloat(bucket) - h) / 2, width: w, height: h)
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        g.imageInterpolation = .high
        source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        if let tint {
            // Keep the design's transparency, replace its colour.
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor((tint.usingColorSpace(.deviceRGB) ?? tint).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: bucket, height: bucket))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let out = ctx.makeImage() else { return nil }
        if images.count > 400 { images.removeAll() }
        images[key] = out
        return out
    }

    /// Forgets a design's bitmaps (after it is replaced or removed).
    static func forget(_ id: UUID) {
        sources[id] = nil
        images = images.filter { !$0.key.hasPrefix(id.uuidString) }
    }

    // MARK: Drawing

    /// Draws one style's marker at each of the given places (view points).
    /// `size` is the marker's size on screen; `raster` the pixels per point to
    /// make images at (the screen's backing scale, or the plot's).
    static func draw(_ style: PointStyle, display: PointDisplay, at places: [CGPoint], size: CGFloat, color: NSColor, raster: CGFloat, in ctx: CGContext) {
        guard !places.isEmpty, size > 0.2 else { return }
        if let symbol = display.symbol(id: style.imageID), let image = image(symbol, pixels: size * raster, tint: style.tintImage ? color : nil) {
            let turn = CGFloat(style.rotation * .pi / 180)
            for p in places {
                if turn == 0 { ctx.draw(image, in: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)) }
                else {
                    ctx.saveGState()
                    ctx.translateBy(x: p.x, y: p.y); ctx.rotate(by: turn)
                    ctx.draw(image, in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
                    ctx.restoreGState()
                }
            }
            return
        }
        let marker = SurveyMarkerCatalog.marker(id: style.markerID) ?? SurveyMarkerCatalog.all[0]
        let (stroke, fill) = paths(marker, size: size, rotation: style.rotation)
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(max(0.25, CGFloat(style.lineWeight)))
        ctx.setLineJoin(.round); ctx.setLineCap(.round)
        // One marker at a time. All of them as a single path looks cheaper and is far slower: the time
        // Core Graphics takes to stroke a path grows with the square of its pieces (2,000 markers took
        // 100 ms as one path and 9 ms one by one).
        for p in places {
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            if !fill.isEmpty { ctx.addPath(fill); ctx.fillPath() }
            ctx.addPath(stroke); ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: Stamps

    /// A marker drawn once as a small bitmap, to be stamped at every point that uses it. Stroking thousands
    /// of markers as one path is what made the plan view slow: Core Graphics resolves every overlap in a
    /// path, so the time grew much faster than the number of points.
    final class Stamp {
        let image: CGImage
        /// Pixels across (the stamp is square), and the pixels themselves: premultiplied BGRA, top row first.
        let side: Int
        let pixels: [UInt32]
        init(image: CGImage, side: Int, pixels: [UInt32]) { self.image = image; self.side = side; self.pixels = pixels }
    }

    private struct StampKey: Hashable {
        var style: PointStyle
        var symbolBytes: Int
        var sizeQ: Int
        var color: UInt32
        var rasterQ: Int
        var space: String
    }
    private static var stamps: [StampKey: Stamp] = [:]
    /// Markers bigger than this on screen are drawn as paths: few fit in the view, and the bitmaps would be large.
    static let largestStamp = 192

    /// The stamp for a style at a size on screen (points), or nil when the marker is too big to stamp.
    static func stamp(_ style: PointStyle, display: PointDisplay, size: CGFloat, color: NSColor, raster: CGFloat, space: CGColorSpace) -> Stamp? {
        let margin = Int((CGFloat(max(0.25, style.lineWeight)) * raster).rounded(.up)) + 2
        let side = Int((size * raster).rounded(.up)) + 2 * margin
        guard size > 0.2, side <= largestStamp else { return nil }
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let packed = UInt32(max(0, min(255, rgb.redComponent * 255))) << 16 | UInt32(max(0, min(255, rgb.greenComponent * 255))) << 8 | UInt32(max(0, min(255, rgb.blueComponent * 255))) | UInt32(max(0, min(255, rgb.alphaComponent * 255))) << 24
        let key = StampKey(style: style, symbolBytes: display.symbol(id: style.imageID)?.data.count ?? 0, sizeQ: Int((size * 64).rounded()), color: packed, rasterQ: Int((raster * 64).rounded()), space: (space.name as String?) ?? "")
        if let s = stamps[key] { return s }
        var buffer = [UInt32](repeating: 0, count: side * side)
        let made: CGImage? = buffer.withUnsafeMutableBytes { raw -> CGImage? in
            guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            c.scaleBy(x: raster, y: raster)
            let mid = CGFloat(side) / 2 / raster
            draw(style, display: display, at: [CGPoint(x: mid, y: mid)], size: size, color: color, raster: raster, in: c)
            return c.makeImage()
        }
        guard let image = made else { return nil }
        if stamps.count > 300 { stamps.removeAll() }
        let s = Stamp(image: image, side: side, pixels: buffer)
        stamps[key] = s
        return s
    }

    /// Stamps a marker at each place (view points). Into a view's own bitmap the pixels are copied straight
    /// in (about a fifth of a microsecond a marker); anywhere else each stamp is drawn as an image, which
    /// honours the context's clip and transparency.
    static func stamp(_ s: Stamp, at places: [CGPoint], raster: CGFloat, target: PixelTarget?, in ctx: CGContext) {
        let side = s.side, half = side / 2
        guard let t = target else {
            let step = 1 / raster, w = CGFloat(side) / raster
            ctx.saveGState(); ctx.interpolationQuality = .none
            for p in places {
                let x = ((p.x * raster).rounded() - CGFloat(half)) * step, y = ((p.y * raster).rounded() - CGFloat(side - half)) * step
                ctx.draw(s.image, in: CGRect(x: x, y: y, width: w, height: w))
            }
            ctx.restoreGState()
            return
        }
        let W = t.width, H = t.height, dst = t.pixels
        s.pixels.withUnsafeBufferPointer { src in
            for p in places {
                let x0 = Int((p.x * t.scale).rounded()) - half, y0 = H - Int((p.y * t.scale).rounded()) - half
                if x0 >= W || y0 >= H || x0 + side <= 0 || y0 + side <= 0 { continue }
                for sy in max(0, -y0)..<min(side, H - y0) {
                    let row = (y0 + sy) * W + x0, srow = sy * side
                    for sx in max(0, -x0)..<min(side, W - x0) {
                        let c = src[srow + sx], a = c >> 24
                        if a == 0 { continue }
                        if a == 255 { dst[row + sx] = c; continue }
                        // Source over, both premultiplied: two channels at a time.
                        let d = dst[row + sx], ia = 255 - a
                        let rb = (((d & 0x00FF00FF) * ia + 0x00800080) >> 8) & 0x00FF00FF
                        let ag = (((d >> 8) & 0x00FF00FF) * ia + 0x00800080) & 0xFF00FF00
                        dst[row + sx] = c &+ (rb | ag)
                    }
                }
            }
        }
    }

    /// A marker as a small picture, for buttons and lists.
    static func icon(_ marker: SurveyMarker, side: CGFloat = 22, color: NSColor = .labelColor) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let (stroke, fill) = paths(marker, size: side * 0.82)
            ctx.translateBy(x: rect.midX, y: rect.midY)
            if !fill.isEmpty { ctx.setFillColor(color.cgColor); ctx.addPath(fill); ctx.fillPath() }
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.1); ctx.setLineJoin(.round); ctx.setLineCap(.round)
            ctx.addPath(stroke); ctx.strokePath()
            return true
        }
    }

    // MARK: Labels

    /// Where a label block of a size goes for a marker at `p`: beside it on the style's side, clear of the marker.
    static func labelOrigin(_ style: PointLabelStyle, at p: CGPoint, block: CGSize, markerSize: CGFloat, textHeight: CGFloat) -> CGPoint {
        let d = style.position.direction
        let off = markerSize / 2 + CGFloat(style.gap) * textHeight
        let x: CGFloat = d.x > 0 ? p.x + off : (d.x < 0 ? p.x - off - block.width : p.x - block.width / 2)
        let y: CGFloat = d.y > 0 ? p.y + off : (d.y < 0 ? p.y - off - block.height : p.y - block.height / 2)
        return CGPoint(x: x, y: y)
    }

    static func labelFont(_ style: PointLabelStyle, height: CGFloat) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: height, weight: style.bold ? .semibold : .regular)
    }
}
