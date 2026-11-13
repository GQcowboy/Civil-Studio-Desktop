#if canImport(PDFKit)
import Foundation
import PDFKit
import CoreGraphics
import ImageIO

// What a plan sheet says and where: the text of a PDF page with each piece's
// position, and its vector linework (the lines a CAD plot is made of) as
// polylines with their colour and width. Positions are in PDF points (72 to
// the inch) from the bottom-left corner of the page as it is shown, the same
// page coordinates a placed PDF sheet uses, so the placement's transform turns
// them into drawing coordinates.

public struct PDFTextItem: Sendable {
    public var text: String
    /// Middle of the text.
    public var center: Point2D
    public var bounds: Bounds2D
    /// Letter height, about the font size.
    public var height: Double
    /// Reading direction, radians counter-clockwise from the page's x axis.
    public var angle: Double
}

public struct PDFPath: Sendable {
    /// Its place among the page's paths: the same every time the page is read.
    public var id: Int
    public var points: [Point2D]
    public var closed: Bool
    /// Stroke colour as #rrggbb, nil when the path is not stroked.
    public var stroke: String?
    /// Fill colour as #rrggbb, nil when the path is not filled.
    public var fill: String?
    public var lineWidth: Double
    public var dashed: Bool

    public var length: Double {
        var total = 0.0
        for (a, b) in zip(points, points.dropFirst()) { total += a.distance(to: b) }
        if closed, let f = points.first, let l = points.last { total += l.distance(to: f) }
        return total
    }
    public var bounds: Bounds2D? { Bounds2D(points: points) }

    /// Distance from a point to the path.
    public func distance(to p: Point2D) -> Double {
        guard points.count > 1 else { return points.first.map { $0.distance(to: p) } ?? .infinity }
        var best = Double.infinity
        var ring = points
        if closed, let f = points.first { ring.append(f) }
        for (a, b) in zip(ring, ring.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            best = min(best, Point2D(x: a.x + t * dx, y: a.y + t * dy).distance(to: p))
        }
        return best
    }
}

public final class PDFExtractor {
    public let url: URL
    private let document: PDFDocument
    private var textCache: [Int: [PDFTextItem]] = [:]
    private var pathCache: [Int: [PDFPath]] = [:]

    public init?(url: URL) {
        guard let d = PDFDocument(url: url) else { return nil }
        self.url = url
        document = d
    }

    public var pageCount: Int { document.pageCount }

    /// Page size in points as the page is shown (after its own rotation).
    public func pageSize(_ index: Int) -> (width: Double, height: Double)? {
        guard let page = document.page(at: index) else { return nil }
        let b = page.bounds(for: .mediaBox)
        return (page.rotation / 90) % 2 != 0 ? (Double(b.height), Double(b.width)) : (Double(b.width), Double(b.height))
    }

    /// The page's own coordinates → the page as shown, origin at its bottom-left corner.
    private func shown(_ page: PDFPage) -> CGAffineTransform {
        guard let size = pageSize(document.index(for: page)), let cg = page.pageRef else { return .identity }
        return cg.getDrawingTransform(.mediaBox, rect: CGRect(x: 0, y: 0, width: size.width, height: size.height), rotate: 0, preserveAspectRatio: true)
    }

    // MARK: Text

    /// Every piece of text on the page: letters that follow one another closely are one piece, so a table
    /// cell, a label or a note line comes out whole and two labels on the same line stay apart.
    public func text(page index: Int) -> [PDFTextItem] {
        if let cached = textCache[index] { return cached }
        guard let page = document.page(at: index), let string = page.string as NSString? else { return [] }
        let toShown = shown(page)
        struct Glyph { var character: String; var box: CGRect }
        var items: [PDFTextItem] = []
        var run: [Glyph] = []
        var pendingSpace = false

        func flush() {
            defer { run = []; pendingSpace = false }
            let visible = run.filter { !$0.character.trimmingCharacters(in: .whitespaces).isEmpty }
            let text = run.map(\.character).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = visible.first, let last = visible.last, !text.isEmpty else { return }
            var box = first.box
            for g in visible { box = box.union(g.box) }
            let a = CGPoint(x: first.box.midX, y: first.box.midY), b = CGPoint(x: last.box.midX, y: last.box.midY)
            let sizes = visible.map { min($0.box.width, $0.box.height) > 0.01 ? Double(max($0.box.width, $0.box.height)) : 0 }.sorted()
            let heights = visible.map { Double($0.box.height) }.sorted()
            var angle = 0.0
            let span = hypot(b.x - a.x, b.y - a.y)
            if visible.count > 1, span > Double(heights[heights.count / 2]) * 0.4 { angle = Double(atan2(b.y - a.y, b.x - a.x)) }
            // Upright text: the letter boxes' height. Turned text: boxes are bigger than the letters, so take the smaller side.
            let level = abs(sin(angle)) < 0.2
            let height = level ? heights[heights.count / 2] : (visible.map { Double(min($0.box.width, $0.box.height)) }.sorted()[visible.count / 2])
            _ = sizes
            items.append(PDFTextItem(text: text, center: Point2D(x: Double(box.midX), y: Double(box.midY)),
                                     bounds: Bounds2D(minX: Double(box.minX), minY: Double(box.minY), maxX: Double(box.maxX), maxY: Double(box.maxY)), height: height, angle: angle))
        }

        for i in 0..<page.numberOfCharacters {
            let character = string.substring(with: NSRange(location: i, length: 1))
            if character == "\n" || character == "\r" { flush(); continue }
            // The letter's place comes from a selection of just that letter: `characterBounds(at:)` counts
            // drawn letters only, so it drifts from the string by one at every line break PDFKit adds.
            guard let selection = page.selection(for: NSRange(location: i, length: 1)) else { continue }
            let box = selection.bounds(for: page).applying(toShown)
            if character.trimmingCharacters(in: .whitespaces).isEmpty {
                if !run.isEmpty { pendingSpace = true }
                continue
            }
            if let previous = run.last(where: { !$0.character.trimmingCharacters(in: .whitespaces).isEmpty }) {
                let size = max(previous.box.height, box.height, previous.box.width, 1)
                let gap = hypot(box.midX - previous.box.midX, box.midY - previous.box.midY) - (previous.box.width + box.width) / 2
                // The next letter, or the next word after one space; anything farther starts a new piece.
                if gap > size * (pendingSpace ? 1.1 : 0.6) { flush() }
            }
            if pendingSpace, !run.isEmpty { run.append(Glyph(character: " ", box: .zero)) }
            pendingSpace = false
            run.append(Glyph(character: character, box: box))
        }
        flush()
        textCache[index] = items
        return items
    }

    // MARK: Linework

    /// The page's vector paths, curves turned into short straight pieces.
    public func paths(page index: Int) -> [PDFPath] {
        if let cached = pathCache[index] { return cached }
        guard let page = document.page(at: index), let cg = page.pageRef else { return [] }
        let reader = PathReader(base: shown(page))
        reader.scan(CGPDFContentStreamCreateWithPage(cg))
        pathCache[index] = reader.paths
        return reader.paths
    }

    // MARK: Pictures

    /// A page, or part of it, as a PNG no more than `maxPixels` on its longer side.
    public func render(page index: Int, region: Bounds2D?, maxPixels: Int) -> Data? {
        guard let page = document.page(at: index), let cg = page.pageRef, let size = pageSize(index) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        var area = region.map { CGRect(x: $0.minX, y: $0.minY, width: $0.maxX - $0.minX, height: $0.maxY - $0.minY) }?.intersection(whole) ?? whole
        if area.isNull || area.width < 1 || area.height < 1 { area = whole }
        let scale = CGFloat(maxPixels) / max(area.width, area.height)
        let w = max(1, Int((area.width * scale).rounded())), h = max(1, Int((area.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        ctx.concatenate(shown(page))
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(cg)
        guard let image = ctx.makeImage() else { return nil }
        return PDFExtractor.png(image)
    }

    public static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: Cache

    private static var open: [String: (modified: Date?, extractor: PDFExtractor)] = [:]

    /// One reader a file, kept while the file does not change (reading a large sheet's linework takes a moment).
    public static func shared(for url: URL) -> PDFExtractor? {
        let key = url.standardizedFileURL.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
        if let e = open[key], e.modified == modified { return e.extractor }
        guard let extractor = PDFExtractor(url: url) else { return nil }
        if open.count > 6 { open.removeAll() }
        open[key] = (modified, extractor)
        return extractor
    }
}

/// Walks a page's drawing instructions and collects what they draw.
private final class PathReader {
    struct State {
        var matrix: CGAffineTransform
        var stroke: (Double, Double, Double) = (0, 0, 0)
        var fill: (Double, Double, Double) = (0, 0, 0)
        var lineWidth = 1.0
        var dashed = false
        /// How many numbers a colour takes in the colour space in use (0 = a pattern or a space this reader does not turn into RGB).
        var strokeParts = 1
        var fillParts = 1
    }

    var paths: [PDFPath] = []
    private var stack: [State] = []
    private var state: State
    /// The path being built: sub-paths in the page's own coordinates, already through the current matrix.
    private var subpaths: [(points: [CGPoint], closed: Bool)] = []
    private var current: CGPoint = .zero
    private var streams: [CGPDFContentStreamRef] = []
    private var depth = 0

    init(base: CGAffineTransform) { state = State(matrix: base) }

    private static let table: CGPDFOperatorTableRef = {
        let t = CGPDFOperatorTableCreate()!
        func on(_ name: String, _ body: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(t, name, body) }
        func reader(_ info: UnsafeMutableRawPointer?) -> PathReader { Unmanaged<PathReader>.fromOpaque(info!).takeUnretainedValue() }
        on("q") { _, i in reader(i).push() }
        on("Q") { _, i in reader(i).pop() }
        on("cm") { s, i in let n = PathReader.numbers(s, 6); if n.count == 6 { reader(i).concat(CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])) } }
        on("w") { s, i in let n = PathReader.numbers(s, 1); if let w = n.first { reader(i).state.lineWidth = Double(w) } }
        on("d") { s, i in
            var phase: CGPDFReal = 0
            var array: CGPDFArrayRef?
            CGPDFScannerPopNumber(s, &phase)
            if CGPDFScannerPopArray(s, &array), let array { reader(i).state.dashed = CGPDFArrayGetCount(array) > 0 }
        }
        on("gs") { s, i in reader(i).graphicsState(s) }
        on("m") { s, i in let n = PathReader.numbers(s, 2); if n.count == 2 { reader(i).move(CGPoint(x: n[0], y: n[1])) } }
        on("l") { s, i in let n = PathReader.numbers(s, 2); if n.count == 2 { reader(i).line(CGPoint(x: n[0], y: n[1])) } }
        on("c") { s, i in let n = PathReader.numbers(s, 6); if n.count == 6 { reader(i).curve(CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]), CGPoint(x: n[4], y: n[5])) } }
        on("v") { s, i in let n = PathReader.numbers(s, 4); if n.count == 4 { let r = reader(i); r.curve(r.current, CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3])) } }
        on("y") { s, i in let n = PathReader.numbers(s, 4); if n.count == 4 { let end = CGPoint(x: n[2], y: n[3]); reader(i).curve(CGPoint(x: n[0], y: n[1]), end, end) } }
        on("h") { _, i in reader(i).close() }
        on("re") { s, i in
            let n = PathReader.numbers(s, 4)
            guard n.count == 4 else { return }
            let r = reader(i)
            r.move(CGPoint(x: n[0], y: n[1])); r.line(CGPoint(x: n[0] + n[2], y: n[1])); r.line(CGPoint(x: n[0] + n[2], y: n[1] + n[3])); r.line(CGPoint(x: n[0], y: n[1] + n[3])); r.close()
        }
        on("S") { _, i in reader(i).paint(stroke: true, fill: false) }
        on("s") { _, i in let r = reader(i); r.close(); r.paint(stroke: true, fill: false) }
        for name in ["f", "F", "f*"] { on(name) { _, i in reader(i).paint(stroke: false, fill: true) } }
        for name in ["B", "B*"] { on(name) { _, i in reader(i).paint(stroke: true, fill: true) } }
        for name in ["b", "b*"] { on(name) { _, i in let r = reader(i); r.close(); r.paint(stroke: true, fill: true) } }
        on("n") { _, i in reader(i).subpaths = [] }
        on("G") { s, i in if let c = PathReader.color(PathReader.numbers(s, 1)) { reader(i).state.stroke = c; reader(i).state.strokeParts = 1 } }
        on("g") { s, i in if let c = PathReader.color(PathReader.numbers(s, 1)) { reader(i).state.fill = c; reader(i).state.fillParts = 1 } }
        on("RG") { s, i in if let c = PathReader.color(PathReader.numbers(s, 3)) { reader(i).state.stroke = c; reader(i).state.strokeParts = 3 } }
        on("rg") { s, i in if let c = PathReader.color(PathReader.numbers(s, 3)) { reader(i).state.fill = c; reader(i).state.fillParts = 3 } }
        on("K") { s, i in if let c = PathReader.color(PathReader.numbers(s, 4)) { reader(i).state.stroke = c; reader(i).state.strokeParts = 4 } }
        on("k") { s, i in if let c = PathReader.color(PathReader.numbers(s, 4)) { reader(i).state.fill = c; reader(i).state.fillParts = 4 } }
        on("CS") { s, i in reader(i).state.strokeParts = reader(i).colorSpace(s) }
        on("cs") { s, i in reader(i).state.fillParts = reader(i).colorSpace(s) }
        for name in ["SC", "SCN"] { on(name) { s, i in let r = reader(i); if r.state.strokeParts > 0, let c = PathReader.color(PathReader.numbers(s, r.state.strokeParts)) { r.state.stroke = c } } }
        for name in ["sc", "scn"] { on(name) { s, i in let r = reader(i); if r.state.fillParts > 0, let c = PathReader.color(PathReader.numbers(s, r.state.fillParts)) { r.state.fill = c } } }
        on("Do") { s, i in reader(i).form(s) }
        return t
    }()

    func scan(_ stream: CGPDFContentStreamRef) {
        streams.append(stream)
        let scanner = CGPDFScannerCreate(stream, PathReader.table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        streams.removeLast()
    }

    // MARK: Operands

    /// The last `count` numbers on the stack, in the order they were written.
    static func numbers(_ s: CGPDFScannerRef, _ count: Int) -> [CGFloat] {
        var out: [CGFloat] = []
        for _ in 0..<count {
            var v: CGPDFReal = 0
            guard CGPDFScannerPopNumber(s, &v) else { break }
            out.insert(v, at: 0)
        }
        return out
    }

    /// How many numbers a colour takes in the colour space an operator names: 1 grey, 3 RGB, 4 CMYK; 0 for a
    /// pattern or a space (indexed, spot colour) whose numbers are not a colour this reader can show.
    func colorSpace(_ s: CGPDFScannerRef) -> Int {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(s, &name), let name else { return 0 }
        func parts(_ family: String) -> Int? {
            switch family {
            case "DeviceGray", "G", "CalGray": return 1
            case "DeviceRGB", "RGB", "CalRGB", "Lab": return 3
            case "DeviceCMYK", "CMYK": return 4
            default: return nil
            }
        }
        if let direct = parts(String(cString: name)) { return direct }
        guard let stream = streams.last, let object = CGPDFContentStreamGetResource(stream, "ColorSpace", name) else { return 0 }
        var array: CGPDFArrayRef?
        guard CGPDFObjectGetValue(object, .array, &array), let array else { return 0 }
        var family: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(array, 0, &family), let family else { return 0 }
        if let known = parts(String(cString: family)) { return known }
        if String(cString: family) == "ICCBased" {
            var profile: CGPDFStreamRef?
            var count: CGPDFInteger = 0
            if CGPDFArrayGetStream(array, 1, &profile), let profile, let dict = CGPDFStreamGetDictionary(profile), CGPDFDictionaryGetInteger(dict, "N", &count) { return [1, 3, 4].contains(count) ? count : 0 }
        }
        return 0
    }

    /// Grey, RGB or CMYK components as RGB.
    static func color(_ n: [CGFloat]) -> (Double, Double, Double)? {
        switch n.count {
        case 1: return (Double(n[0]), Double(n[0]), Double(n[0]))
        case 3: return (Double(n[0]), Double(n[1]), Double(n[2]))
        case 4: let k = 1 - Double(n[3]); return ((1 - Double(n[0])) * k, (1 - Double(n[1])) * k, (1 - Double(n[2])) * k)
        default: return nil
        }
    }

    static func hex(_ c: (Double, Double, Double)) -> String {
        func byte(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(c.0), byte(c.1), byte(c.2))
    }

    // MARK: State

    func push() { stack.append(state) }
    func pop() { if let s = stack.popLast() { state = s } }
    func concat(_ m: CGAffineTransform) { state.matrix = m.concatenating(state.matrix) }

    func graphicsState(_ s: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(s, &name), let name, let stream = streams.last, let object = CGPDFContentStreamGetResource(stream, "ExtGState", name) else { return }
        var dict: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(object, .dictionary, &dict), let dict else { return }
        var width: CGPDFReal = 0
        if CGPDFDictionaryGetNumber(dict, "LW", &width) { state.lineWidth = Double(width) }
        var dash: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dict, "D", &dash), let dash {
            var pattern: CGPDFArrayRef?
            if CGPDFArrayGetArray(dash, 0, &pattern), let pattern { state.dashed = CGPDFArrayGetCount(pattern) > 0 }
        }
    }

    /// A form: a drawing kept once and placed on the page (blocks and whole viewports are plotted this way).
    func form(_ s: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        guard depth < 12, CGPDFScannerPopName(s, &name), let name, let parent = streams.last, let object = CGPDFContentStreamGetResource(parent, "XObject", name) else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype, String(cString: subtype) == "Form" else { return }
        push()
        var matrix: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dict, "Matrix", &matrix), let matrix, CGPDFArrayGetCount(matrix) == 6 {
            var n = [CGPDFReal](repeating: 0, count: 6)
            for k in 0..<6 { CGPDFArrayGetNumber(matrix, k, &n[k]) }
            concat(CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]))
        }
        depth += 1
        scan(CGPDFContentStreamCreateWithStream(stream, dict, parent))
        depth -= 1
        pop()
    }

    // MARK: Paths

    func move(_ p: CGPoint) { subpaths.append(([p.applying(state.matrix)], false)); current = p }
    func line(_ p: CGPoint) {
        if subpaths.isEmpty { move(current) }
        subpaths[subpaths.count - 1].points.append(p.applying(state.matrix))
        current = p
    }
    func close() { if !subpaths.isEmpty { subpaths[subpaths.count - 1].closed = true } }

    func curve(_ c1: CGPoint, _ c2: CGPoint, _ end: CGPoint) {
        if subpaths.isEmpty { move(current) }
        let m = state.matrix
        let p0 = current.applying(m), p1 = c1.applying(m), p2 = c2.applying(m), p3 = end.applying(m)
        // Pieces about three points long, so a curve stays a curve at plan scales.
        let length = hypot(p1.x - p0.x, p1.y - p0.y) + hypot(p2.x - p1.x, p2.y - p1.y) + hypot(p3.x - p2.x, p3.y - p2.y)
        let pieces = max(2, min(48, Int((length / 3).rounded(.up))))
        for k in 1...pieces {
            let t = CGFloat(k) / CGFloat(pieces), u = 1 - t
            let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
            let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
            subpaths[subpaths.count - 1].points.append(CGPoint(x: x, y: y))
        }
        current = end
    }

    func paint(stroke: Bool, fill: Bool) {
        defer { subpaths = [] }
        let scale = Double(sqrt(abs(state.matrix.a * state.matrix.d - state.matrix.b * state.matrix.c)))
        for sub in subpaths where sub.points.count >= 2 {
            paths.append(PDFPath(id: paths.count, points: sub.points.map { Point2D(x: Double($0.x), y: Double($0.y)) }, closed: sub.closed,
                                 stroke: stroke ? PathReader.hex(state.stroke) : nil, fill: fill ? PathReader.hex(state.fill) : nil,
                                 lineWidth: state.lineWidth * scale, dashed: stroke && state.dashed))
        }
    }
}

extension PDFPath {
    /// The path with points nearer than `tolerance` to the line through their neighbours left out.
    public func simplified(tolerance: Double) -> [Point2D] {
        guard points.count > 2, tolerance > 0 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true; keep[points.count - 1] = true
        var spans = [(0, points.count - 1)]
        while let (a, b) = spans.popLast() {
            guard b > a + 1 else { continue }
            let p = points[a], q = points[b]
            let dx = q.x - p.x, dy = q.y - p.y
            let len = (dx * dx + dy * dy).squareRoot()
            var worst = 0.0, at = a
            for i in (a + 1)..<b {
                let d = len > 1e-12 ? abs((points[i].x - p.x) * dy - (points[i].y - p.y) * dx) / len : points[i].distance(to: p)
                if d > worst { worst = d; at = i }
            }
            if worst > tolerance { keep[at] = true; spans.append((a, at)); spans.append((at, b)) }
        }
        return zip(points, keep).filter(\.1).map(\.0)
    }
}
#endif
