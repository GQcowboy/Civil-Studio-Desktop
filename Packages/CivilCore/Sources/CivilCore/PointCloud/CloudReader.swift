import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
import ImageIO
#endif

// Reading a point cloud from its file for work that is not drawing it: draping lines, sampling elevations,
// sections, pictures from above, fitting one cloud to another. The app's screen cache holds what the views
// need at the moment; these read what the question needs, from every level of the file, on any thread.

/// A cloud's file, open: opened once and kept while the file on disk stays the same.
public final class CloudSource {
    public let file: LasFile
    public let hierarchy: PointCloudHierarchy
    /// 16-bit colour to 8-bit (files often hold 8-bit colour in their 16-bit fields), and whether there is colour.
    public let colorScale: Double
    public let hasColor: Bool
    /// The 2nd and 98th percentile of intensity in the coarsest node, for a stretch.
    public let intensityRange: (Double, Double)

    public init(url: URL) throws {
        file = try LasFile(url: url)
        guard let info = file.copc else { throw LasError.unsupported("a point cloud file that is not indexed (COPC)") }
        hierarchy = PointCloudHierarchy(info: info, entries: try file.hierarchy())
        var scale = 1.0, color = false, range = (0.0, 65535.0)
        if let root = hierarchy.root, root.pointCount > 0, let records = try? file.records(of: root) {
            let b = file.decode(records)
            if let rgb = b.rgb, let most = rgb.max(), most > 0 { color = true; scale = most > 255 ? 1.0 / 256 : 1 }
            let sorted = b.intensity.sorted()
            if let lo = sorted.first, let hi = sorted.last, hi > lo {
                range = (Double(sorted[sorted.count / 50]), Double(sorted[sorted.count - 1 - sorted.count / 50]))
                if range.1 <= range.0 { range = (Double(lo), Double(hi)) }
            }
        }
        colorScale = scale; hasColor = color; intensityRange = range
    }

    private static let lock = NSLock()
    private static var open: [String: (stamp: Date?, source: CloudSource)] = [:]

    public static func open(_ url: URL) throws -> CloudSource {
        let key = url.standardizedFileURL.path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
        lock.lock()
        if let held = open[key], held.stamp == stamp { lock.unlock(); return held.source }
        lock.unlock()
        let s = try CloudSource(url: url)
        lock.lock()
        if open.count >= 6 { open.removeAll() }
        open[key] = (stamp, s)
        lock.unlock()
        return s
    }

    /// The file of a cloud attached to a drawing.
    public static func open(_ c: PointCloud, hostURL: URL?) throws -> CloudSource {
        guard let url = c.fileURL(hostURL: hostURL), FileManager.default.fileExists(atPath: url.path) else { throw LasError.corrupt("the file of the point cloud \"\(c.name)\" was not found") }
        return try open(url)
    }
}

/// Reads the points of a cloud that fall in windows of the drawing, straight from its file, keeping decoded
/// nodes while neighbouring windows want them again. One thread at a time.
public final class CloudWindowReader {
    public let cloud: PointCloud
    public let source: CloudSource
    public let unit: LinearUnit
    public var isCancelled: (() -> Bool)?
    public private(set) var cancelled = false
    public private(set) var failed: Error?
    /// Points that passed the cloud's crops and class filter so far.
    public private(set) var pointsRead = 0
    private var blocks: [VoxelKey: PointBlock] = [:]
    private var order: [VoxelKey] = []
    private var held = 0
    private let budget: Int

    public init(cloud: PointCloud, source: CloudSource, unit: LinearUnit, budget: Int = 12_000_000) {
        self.cloud = cloud; self.source = source; self.unit = unit; self.budget = budget
    }

    private func block(_ k: VoxelKey, _ e: CopcEntry) -> PointBlock? {
        if let b = blocks[k] { return b }
        do {
            let b = source.file.decode(try source.file.records(of: e))
            blocks[k] = b; order.append(k); held += b.count
            while held > budget, order.count > 1 { let old = order.removeFirst(); held -= blocks[old]?.count ?? 0; blocks[old] = nil }
            return b
        } catch { failed = error; return nil }
    }

    private func stopped() -> Bool {
        if cancelled { return true }
        if isCancelled?() == true { cancelled = true }
        return cancelled
    }

    /// Every shown point of the cloud in a window, from every level of the file: where it is in the drawing,
    /// its class (classification regions applied), and the node and index it came from, for its colour.
    public func visit(_ window: Bounds2D, _ body: (Point3D, Int, PointBlock, Int) -> Void) {
        guard !stopped() else { return }
        let (lo, hi) = cloud.fileBox(over: window, drawingUnit: unit)
        var stack: [VoxelKey] = [.root]
        while let k = stack.popLast() {
            guard let e = source.hierarchy.entry(k) else { continue }
            let nb = source.hierarchy.bounds(of: k)
            guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y, nb.max.z >= lo.z, nb.min.z <= hi.z else { continue }
            stack.append(contentsOf: source.hierarchy.childKeys(of: k))
            guard e.pointCount > 0, let blk = block(k, e) else { continue }
            scan(blk, lo, hi, window, body)
        }
    }

    /// The same, a level of the file at a time from the coarsest, stopping once `enough` points have been
    /// seen: an even spread of the window's points. Returns the last level read and whether that was all of them.
    @discardableResult
    public func visitLevels(_ window: Bounds2D, enough: Int, _ body: (Point3D, Int, PointBlock, Int) -> Void) -> (level: Int, complete: Bool) {
        let (lo, hi) = cloud.fileBox(over: window, drawingUnit: unit)
        var level: [VoxelKey] = [.root]
        var depth = 0, seen = 0
        while !level.isEmpty {
            var next: [VoxelKey] = []
            for k in level {
                if stopped() { return (depth, false) }
                guard let e = source.hierarchy.entry(k) else { continue }
                let nb = source.hierarchy.bounds(of: k)
                guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y, nb.max.z >= lo.z, nb.min.z <= hi.z else { continue }
                next.append(contentsOf: source.hierarchy.childKeys(of: k))
                guard e.pointCount > 0, let blk = block(k, e) else { continue }
                let before = pointsRead
                scan(blk, lo, hi, window, body)
                seen += pointsRead - before
            }
            if next.isEmpty { return (depth, true) }
            if seen >= enough { return (depth, false) }
            level = next
            depth += 1
        }
        return (depth, true)
    }

    private func scan(_ blk: PointBlock, _ lo: Point3D, _ hi: Point3D, _ window: Bounds2D, _ body: (Point3D, Int, PointBlock, Int) -> Void) {
        let h = source.file.header
        for j in 0..<blk.count {
            let fp = blk.point(j, header: h)
            guard fp.x >= lo.x, fp.x <= hi.x, fp.y >= lo.y, fp.y <= hi.y else { continue }
            let d = cloud.toDrawing(fp, drawingUnit: unit)
            guard d.x >= window.minX, d.x <= window.maxX, d.y >= window.minY, d.y <= window.maxY else { continue }
            let cls = Int(blk.classification[j])
            guard cloud.shows(d, class: cls) else { continue }
            pointsRead += 1
            body(d, cloud.classification(of: d, original: cls), blk, j)
        }
    }

    /// The shown points within `radius` of a place, in plan.
    public func points(near p: Point2D, radius: Double) -> [(point: Point3D, cls: Int)] {
        var out: [(Point3D, Int)] = []
        visit(Bounds2D(minX: p.x - radius, minY: p.y - radius, maxX: p.x + radius, maxY: p.y + radius)) { d, cls, _, _ in
            if d.plan.distance(to: p) <= radius { out.append((d, cls)) }
        }
        return out
    }

    /// The colour of a point as its file has it, 0 to 255 a channel; nil when the file has no colour.
    public func color(_ blk: PointBlock, _ j: Int) -> (UInt8, UInt8, UInt8)? {
        guard source.hasColor, let rgb = blk.rgb else { return nil }
        func c(_ v: UInt16) -> UInt8 { UInt8(max(0, min(255, Double(v) * source.colorScale))) }
        return (c(rgb[3 * j]), c(rgb[3 * j + 1]), c(rgb[3 * j + 2]))
    }
}

/// Reads the points of a cloud beside stretches of a line.
public final class CloudStripReader {
    public let reader: CloudWindowReader
    public let halfWidth: Double

    public init(cloud: PointCloud, source: CloudSource, unit: LinearUnit, halfWidth: Double) {
        reader = CloudWindowReader(cloud: cloud, source: source, unit: unit)
        self.halfWidth = halfWidth
    }

    /// The cloud's shown points within the half width of the stretch a→b and of its two ends, each with its
    /// distance along it from `a` (negative before `a`, more than the length past `b`).
    public func samples(from a: Point2D, to b: Point2D) -> [CloudDrape.Sample] {
        var out: [CloudDrape.Sample] = []
        visit(from: a, to: b) { along, _, d, cls, _, _ in out.append(.init(along: along, z: d.z, cls: cls)) }
        return out
    }

    /// The same points one at a time, with how far to the left of the stretch each is (negative: to the right).
    public func visit(from a: Point2D, to b: Point2D, _ body: (_ along: Double, _ left: Double, Point3D, Int, PointBlock, Int) -> Void) {
        let len = a.distance(to: b)
        guard len > 1e-9 else { return }
        let dir = (b - a) * (1 / len)
        // The stretch, run on by the half width at both ends, is read in pieces, so that a long line running
        // corner to corner does not ask for every node in the rectangle it spans.
        let from = -halfWidth, to = len + halfWidth
        let pieces = max(1, Int(((to - from) / max(halfWidth * 40, len / 400)).rounded(.up)))
        for i in 0..<pieces {
            let s0 = from + (to - from) * Double(i) / Double(pieces), s1 = from + (to - from) * Double(i + 1) / Double(pieces)
            let p0 = Point2D(x: a.x + dir.dx * s0, y: a.y + dir.dy * s0), p1 = Point2D(x: a.x + dir.dx * s1, y: a.y + dir.dy * s1)
            reader.visit(Bounds2D(minX: min(p0.x, p1.x) - halfWidth, minY: min(p0.y, p1.y) - halfWidth, maxX: max(p0.x, p1.x) + halfWidth, maxY: max(p0.y, p1.y) + halfWidth)) { d, cls, blk, j in
                let v = d.plan - a
                let along = v.dx * dir.dx + v.dy * dir.dy, left = dir.dx * v.dy - dir.dy * v.dx
                // Each piece takes the points from its start up to (not at) its end; the last takes its end too.
                guard along >= s0, i == pieces - 1 ? along <= s1 : along < s1, abs(left) <= halfWidth else { return }
                body(along, left, d, cls, blk, j)
            }
            if reader.cancelled || reader.failed != nil { return }
        }
    }
}

public extension CloudDrape {
    /// Drapes several paths onto a cloud, reading its file. Any thread. A path with no cloud points near any
    /// of its vertices comes back nil.
    static func drape(_ paths: [(path: [Point2D], closed: Bool)], onto c: PointCloud, source: CloudSource, unit: LinearUnit, options: Options,
                      progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> [Result?] {
        let strips = CloudStripReader(cloud: c, source: source, unit: unit, halfWidth: max(options.searchWidth, 1e-6))
        strips.reader.isCancelled = isCancelled
        let total = max(paths.map { PolygonGeometry.perimeter($0.path, closed: $0.closed) }.reduce(0, +), 1e-9)
        var before = 0.0
        var out: [Result?] = []
        for p in paths {
            let len = PolygonGeometry.perimeter(p.path, closed: p.closed)
            let r = drape(p.path, closed: p.closed, options: options, strip: { strips.samples(from: $0, to: $1) }, progress: { progress?((before + $0 * len) / total) })
            if strips.reader.cancelled { throw PointCloudIndexer.Cancelled() }
            if let e = strips.reader.failed { throw e }
            out.append(r)
            before += len
        }
        return out
    }

    /// The usual settings for a drawing in this unit: read within half a foot (15 cm), a vertex every 5 ft
    /// (2 m), vertices that change the line by less than 0.03 ft (1 cm) dropped. For a sparse cloud the search
    /// distance is widened to one and a half times the distance between its points.
    static func usual(_ unit: LinearUnit, cloud: PointCloud? = nil) -> Options {
        var o: Options = unit.isMetric ? .init(rule: .lowest, searchWidth: 0.15, spacing: 2, weed: 0.01) : .init(rule: .lowest, searchWidth: 0.5, spacing: 5, weed: 0.03)
        if let between = cloud?.pointSpacing(drawingUnit: unit) {
            let step = unit.isMetric ? 0.05 : 0.1
            o.searchWidth = max(o.searchWidth, (between * 1.5 / step).rounded(.up) * step)
        }
        return o
    }
}

public extension PointCloud {
    /// The plan extent of what the cloud shows: its own, cut down to its crops (those that keep their inside).
    func shownBounds(drawingUnit: LinearUnit) -> Bounds2D? {
        guard var b = bounds(drawingUnit: drawingUnit) else { return nil }
        for crop in crops where crop.isEnabled && !crop.inverted {
            guard let cb = crop.bounds else { continue }
            let cut = Bounds2D(minX: max(b.minX, cb.minX), minY: max(b.minY, cb.minY), maxX: min(b.maxX, cb.maxX), maxY: min(b.maxY, cb.maxY))
            if cut.width > 0, cut.height > 0 { b = cut }
        }
        return b
    }

    /// About how far apart the cloud's points are in plan: its extent's area over its count.
    func pointSpacing(drawingUnit: LinearUnit) -> Double? {
        guard pointCount > 0, let b = bounds(drawingUnit: drawingUnit), b.width > 0, b.height > 0 else { return nil }
        return (b.width * b.height / Double(pointCount)).squareRoot()
    }
}

public extension CloudICP {
    /// A spread of a cloud's shown points in drawing space, about `target` of them, from the part of it over `window`.
    static func sample(_ c: PointCloud, source: CloudSource, unit: LinearUnit, target: Int, over window: Bounds2D?) throws -> [Point3D] {
        let box = window.map { c.fileBox(over: $0, drawingUnit: unit) }
        return try PointCloudSampler.points(file: source.file, hierarchy: source.hierarchy, target: target, within: box) { p, cls in
            let d = c.toDrawing(p, drawingUnit: unit)
            if let w = window, !(d.x >= w.minX && d.x <= w.maxX && d.y >= w.minY && d.y <= w.maxY) { return nil }
            return c.shows(d, class: Int(cls)) ? d : nil
        }
    }

    /// Cloud to cloud: the move that fits `moving` to `reference` where they overlap. Any thread.
    static func fit(_ moving: PointCloud, source movingSource: CloudSource, to reference: PointCloud, source referenceSource: CloudSource, unit: LinearUnit, options: Options,
                    progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        guard let mb = moving.bounds(drawingUnit: unit), let rb = reference.bounds(drawingUnit: unit) else { throw Failure.tooFewPoints }
        let reach = options.searchDistance * 2
        // Only where the two are over the same ground.
        let overlap = Bounds2D(minX: max(mb.minX, rb.minX) - reach, minY: max(mb.minY, rb.minY) - reach, maxX: min(mb.maxX, rb.maxX) + reach, maxY: min(mb.maxY, rb.maxY) + reach)
        guard overlap.width > 0, overlap.height > 0 else { throw Failure.noOverlap(matches: 0, sample: 0) }
        progress?("Reading the clouds", 0)
        let ref = try sample(reference, source: referenceSource, unit: unit, target: 250_000, over: overlap)
        if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
        let mov = try sample(moving, source: movingSource, unit: unit, target: 15_000, over: overlap)
        progress?("Fitting", 0.2)
        return try fit(moving: mov, reference: ref, options: options, progress: { progress?("Fitting", 0.2 + $0 * 0.8) }, isCancelled: isCancelled)
    }
}

public extension CloudAutoClassifier {
    /// Where the classified copy of a cloud's file goes: beside it, `<name>-classified.copc.laz`. A cloud
    /// that is already a classified copy is classified again from that copy into the next name, since a
    /// file cannot be read and rewritten at once; nothing of the user's is ever written over.
    static func classifiedURL(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        var base = source.deletingPathExtension().deletingPathExtension().lastPathComponent
        if let r = base.range(of: #"-classified(-\d+)?$"#, options: .regularExpression) { base.removeSubrange(r) }
        var n = 1
        while true {
            let name = n == 1 ? "\(base)-classified.copc.laz" : "\(base)-classified-\(n).copc.laz"
            let url = folder.appendingPathComponent(name)
            if url.standardizedFileURL.path != source.standardizedFileURL.path, !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// Classifies a cloud as it stands in a drawing into a new file. Any thread. Its classification regions
    /// go on top of the automatic result, so hand work survives.
    static func classify(_ c: PointCloud, file: LasFile, hierarchy: PointCloudHierarchy, unit: LinearUnit, options: Options, to out: URL,
                         progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        guard let bounds = c.bounds(drawingUnit: unit) else { throw LasError.corrupt("the cloud has no extent") }
        return try classify(file: file, hierarchy: hierarchy, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, bounds: bounds, metersPerUnit: unit.metersPerUnit, options: options, to: out,
                            after: c.hasClassRegions ? { d, k in c.classification(of: d, original: k) } : nil, progress: progress, isCancelled: isCancelled)
    }
}

// MARK: - Following an edge

public extension PointCloudExtraction {
    /// Every line where two of a neighbourhood's main planes meet, the squarest pair first.
    static func extractEdges(_ pts: [Point3D], tolerance: Double) -> [Edge] {
        let fits = planes(pts, count: 3, tolerance: tolerance, minimumInliers: max(10, pts.count / 40))
        guard fits.count >= 2 else { return [] }
        var found: [(Double, Edge)] = []
        for i in 0..<fits.count { for j in (i + 1)..<fits.count {
            let (p1, p2) = (fits[i].plane, fits[j].plane)
            let cross = p1.normal.cross(p2.normal)
            guard cross.length > 0.05 else { continue }
            let u = cross.normalized
            let all = fits[i].points + fits[j].points
            let n = Double(all.count)
            let c = Point3D(x: all.reduce(0) { $0 + $1.x } / n, y: all.reduce(0) { $0 + $1.y } / n, z: all.reduce(0) { $0 + $1.z } / n)
            guard let p0 = solve3([[p1.normal.dx, p1.normal.dy, p1.normal.dz], [p2.normal.dx, p2.normal.dy, p2.normal.dz], [u.dx, u.dy, u.dz]], [p1.d, p2.d, u.dot(c - Point3D(x: 0, y: 0, z: 0))]) else { continue }
            let origin = Point3D(x: p0[0], y: p0[1], z: p0[2])
            let ts = all.map { u.dot($0 - origin) }
            guard let tmin = ts.min(), let tmax = ts.max(), tmax - tmin > 1e-6 else { continue }
            found.append((cross.length, Edge(start: origin + u * tmin, end: origin + u * tmax, planes: (p1, p2))))
        } }
        return found.sorted { $0.0 > $1.0 }.map(\.1)
    }

    /// Follows an edge (a curb line, the foot of a wall, the top of a bank) both ways from a place on it: at
    /// each step the planes of the points round the next place are fitted afresh and the line goes to where
    /// two of them meet, as long as that carries on from where it was. `neighbours(p, r)` gives the cloud's
    /// points within `r` of `p` in plan. Nil when there is no edge at the start.
    static func followEdge(from seed: Point2D, near z: Double? = nil, radius: Double, tolerance: Double, step: Double, maximumLength: Double,
                           neighbours: (Point2D, Double) -> [Point3D], isCancelled: (() -> Bool)? = nil) -> [Point3D]? {
        /// The edges at a place, as a point on each nearest `near` and its direction in plan.
        func edges(at p: Point2D, height: Double?) -> [(foot: Point3D, direction: Vector2D)] {
            var pts = neighbours(p, radius)
            if let h = height { pts = pts.filter { abs($0.z - h) <= radius * 1.5 } }
            guard pts.count >= 20 else { return [] }
            return extractEdges(pts, tolerance: tolerance).compactMap { e in
                let d = e.direction
                let flat = (d.dx * d.dx + d.dy * d.dy).squareRoot()
                guard flat > 0.5 else { return nil }    // a line standing up (a wall corner) cannot be followed along the ground
                // The point of the edge's line nearest `p` in plan.
                let t = ((p.x - e.start.x) * d.dx + (p.y - e.start.y) * d.dy) / (flat * flat)
                return (e.start + d * t, Vector2D(dx: d.dx / flat, dy: d.dy / flat))
            }
        }
        let first = edges(at: seed, height: z).min { a, b in
            let da = a.foot.plan.distance(to: seed) + (z.map { abs(a.foot.z - $0) } ?? 0), db = b.foot.plan.distance(to: seed) + (z.map { abs(b.foot.z - $0) } ?? 0)
            return da < db
        }
        guard let start = first, start.foot.plan.distance(to: seed) <= radius else { return nil }
        let steps = max(1, Int(maximumLength / max(step, 1e-9)))
        func walk(_ sign: Double) -> [Point3D] {
            var out: [Point3D] = []
            var here = start.foot
            var heading = Vector2D(dx: start.direction.dx * sign, dy: start.direction.dy * sign)
            for _ in 0..<steps {
                if isCancelled?() == true { break }
                let ahead = Point2D(x: here.x + heading.dx * step, y: here.y + heading.dy * step)
                var best: (score: Double, foot: Point3D, direction: Vector2D)?
                for c in edges(at: ahead, height: here.z) {
                    var d = c.direction
                    var along = d.dx * heading.dx + d.dy * heading.dy
                    if along < 0 { d = Vector2D(dx: -d.dx, dy: -d.dy); along = -along }
                    // It must carry on: much the same way (within 40°), close to where the line was heading, at much the same height.
                    let off = c.foot.plan.distance(to: ahead), rise = abs(c.foot.z - here.z)
                    guard along >= 0.766, off <= radius * 0.6, rise <= max(tolerance * 4, step * 0.5) else { continue }
                    let score = off + rise * 2
                    if best == nil || score < best!.score { best = (score, c.foot, d) }
                }
                guard let next = best, next.foot.plan.distance(to: here.plan) > step * 0.25 else { break }
                out.append(next.foot)
                here = next.foot
                heading = next.direction
            }
            return out
        }
        let back = walk(-1), on = walk(1)
        let line = back.reversed() + [start.foot] + on
        return line.count >= 2 ? Array(line) : nil
    }
}

// MARK: - Pictures

/// A point cloud seen from straight above, as a picture: one pixel takes the highest (or lowest) point that
/// falls in it.
public enum CloudPicture {
    public enum Coloring: String, CaseIterable, Sendable {
        case color, intensity, elevation
        case classification = "class"
        case relief
    }

    public struct Options: Sendable {
        public var extents: Bounds2D
        public var pixelWidth = 1200
        public var coloring = Coloring.elevation
        /// Light and shade from the shape of the points (always on for relief).
        public var shade = true
        /// The lowest point in a pixel wins instead of the highest: the ground under a canopy.
        public var lowest = false
        public init(extents: Bounds2D) { self.extents = extents }
    }

    public struct Raster: Sendable {
        public var width: Int
        public var height: Int
        public var extents: Bounds2D
        public var unitsPerPixel: Double
        /// Four bytes a pixel from the top row down; a pixel no point fell in is clear.
        public var rgba: [UInt8]
        public var pointsRead: Int
        public var elevations: ClosedRange<Double>?
        /// For a picture coloured by elevation: the elevations at the two ends of the colours.
        public var colorRange: ClosedRange<Double>?
        /// The level of the file's octree reached, and whether that was every point in the window.
        public var level: Int
        public var complete: Bool
    }

    static func ramp(_ t: Double) -> (Double, Double, Double) {
        // Blue, cyan, green, yellow, red.
        let stops: [(Double, Double, Double)] = [(0.15, 0.25, 0.85), (0.1, 0.75, 0.9), (0.2, 0.75, 0.3), (0.95, 0.85, 0.2), (0.85, 0.2, 0.15)]
        let x = max(0, min(1, t)) * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(x)), f = x - Double(i)
        return (stops[i].0 + (stops[i + 1].0 - stops[i].0) * f, stops[i].1 + (stops[i + 1].1 - stops[i].1) * f, stops[i].2 + (stops[i + 1].2 - stops[i].2) * f)
    }

    /// The colour a class is drawn in, and its name.
    public static func classColor(_ c: Int) -> (UInt8, UInt8, UInt8) {
        switch c {
        case 2: return (150, 105, 55)
        case 3: return (150, 215, 120)
        case 4: return (60, 175, 70)
        case 5: return (15, 110, 35)
        case 6: return (220, 60, 50)
        case 7, 18: return (220, 60, 220)
        case 9: return (50, 110, 230)
        case 0, 1: return (165, 165, 165)
        default: return (240, 170, 40)
        }
    }

    public static func raster(_ c: PointCloud, source: CloudSource, unit: LinearUnit, options o: Options, isCancelled: (() -> Bool)? = nil) throws -> Raster {
        let spanX = max(o.extents.width, 1e-9), spanY = max(o.extents.height, 1e-9)
        var w = max(64, min(2000, o.pixelWidth))
        var upp = spanX / Double(w)
        var h = Int((spanY / upp).rounded(.up))
        if h > 2000 { upp = spanY / 2000; h = 2000; w = max(1, Int((spanX / upp).rounded(.up))) }
        h = max(h, 1)
        var z = [Float](repeating: .nan, count: w * h)
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        let reader = CloudWindowReader(cloud: c, source: source, unit: unit)
        reader.isCancelled = isCancelled
        let (ilo, ihi) = source.intensityRange
        var lo = Double.infinity, hi = -Double.infinity
        let reached = reader.visitLevels(o.extents, enough: w * h * 2) { d, cls, blk, j in
            let px = min(w - 1, max(0, Int((d.x - o.extents.minX) / upp))), py = min(h - 1, max(0, Int((o.extents.maxY - d.y) / upp)))
            let k = py * w + px
            let old = z[k]
            guard old.isNaN || (o.lowest ? Float(d.z) < old : Float(d.z) > old) else { return }
            z[k] = Float(d.z)
            lo = min(lo, d.z); hi = max(hi, d.z)
            switch o.coloring {
            case .color:
                if let (r, g, b) = reader.color(blk, j) { rgb[3 * k] = r; rgb[3 * k + 1] = g; rgb[3 * k + 2] = b }
                else { let v = UInt8(max(0, min(255, (Double(blk.intensity[j]) - ilo) / max(ihi - ilo, 1) * 255))); rgb[3 * k] = v; rgb[3 * k + 1] = v; rgb[3 * k + 2] = v }
            case .intensity:
                let v = UInt8(max(0, min(255, (Double(blk.intensity[j]) - ilo) / max(ihi - ilo, 1) * 255)))
                rgb[3 * k] = v; rgb[3 * k + 1] = v; rgb[3 * k + 2] = v
            case .classification:
                let (r, g, b) = classColor(cls)
                rgb[3 * k] = r; rgb[3 * k + 1] = g; rgb[3 * k + 2] = b
            case .elevation, .relief: break
            }
        }
        if reader.cancelled { throw PointCloudIndexer.Cancelled() }
        if let e = reader.failed { throw e }
        // Elevation colours need the range, known only now. The ends are the 1st and 99th percentile, so one
        // stray does not flatten the colours of everything else.
        var colorRange: ClosedRange<Double>?
        if o.coloring == .elevation || o.coloring == .relief {
            let seen = z.filter { !$0.isNaN }.sorted()
            let a = Double(seen.isEmpty ? 0 : seen[seen.count / 100]), b = Double(seen.isEmpty ? 1 : seen[seen.count - 1 - seen.count / 100])
            if o.coloring == .elevation, a <= b { colorRange = a...b }
            for k in 0..<(w * h) where !z[k].isNaN {
                let (r, g, bl) = o.coloring == .relief ? (0.82, 0.82, 0.82) : ramp((Double(z[k]) - a) / max(b - a, 1e-9))
                rgb[3 * k] = UInt8(r * 255); rgb[3 * k + 1] = UInt8(g * 255); rgb[3 * k + 2] = UInt8(bl * 255)
            }
        }
        // Pixels no point fell in take a neighbour's, so that a cloud whose points are farther apart than a
        // pixel still reads as a surface: as many rounds as the gaps between its points are wide, eight at most.
        let filled = z.reduce(0) { $0 + ($1.isNaN ? 0 : 1) }
        let between = filled > 0 ? (Double(w * h) / Double(filled)).squareRoot() : 1
        for _ in 0..<max(2, min(8, Int(between.rounded(.up)))) {
            let was = z
            for y in 0..<h { for x in 0..<w where was[y * w + x].isNaN {
                var best: Int?
                for (dx, dy) in [(0, -1), (-1, 0), (1, 0), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < w, ny >= 0, ny < h, !was[ny * w + nx].isNaN else { continue }
                    if best == nil || (o.lowest ? was[ny * w + nx] < was[best!] : was[ny * w + nx] > was[best!]) { best = ny * w + nx }
                }
                if let b = best { let k = y * w + x; z[k] = was[b]; rgb[3 * k] = rgb[3 * b]; rgb[3 * k + 1] = rgb[3 * b + 1]; rgb[3 * k + 2] = rgb[3 * b + 2] }
            } }
        }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let shade = o.shade || o.coloring == .relief
        // Light from the north-west, half way up the sky. Heights are stretched three times so a curb shows, and
        // the slope is taken from heights averaged over a pixel's neighbours, so the scan's noise does not show instead.
        let stretch = 3.0 / upp
        let light = (-0.5, 0.5, 0.7071)
        var smooth = z
        if shade {
            for y in 0..<h { for x in 0..<w where !z[y * w + x].isNaN {
                var sum: Float = 0, n: Float = 0
                for yy in max(0, y - 1)...min(h - 1, y + 1) { for xx in max(0, x - 1)...min(w - 1, x + 1) { let v = z[yy * w + xx]; if !v.isNaN { sum += v; n += 1 } } }
                smooth[y * w + x] = sum / n
            } }
        }
        for y in 0..<h { for x in 0..<w {
            let k = y * w + x
            guard !z[k].isNaN else { continue }
            var f = 1.0
            if shade {
                func at(_ xx: Int, _ yy: Int) -> Double { let v = smooth[min(h - 1, max(0, yy)) * w + min(w - 1, max(0, xx))]; return v.isNaN ? Double(smooth[k]) : Double(v) }
                let dzdx = (at(x + 1, y) - at(x - 1, y)) / 2 * stretch, dzdy = (at(x, y - 1) - at(x, y + 1)) / 2 * stretch
                let n = (dzdx * dzdx + dzdy * dzdy + 1).squareRoot()
                f = max(0.25, min(1.25, 0.35 + 0.9 * ((-dzdx * light.0 - dzdy * light.1 + light.2) / n)))
            }
            out[4 * k] = UInt8(max(0, min(255, Double(rgb[3 * k]) * f))); out[4 * k + 1] = UInt8(max(0, min(255, Double(rgb[3 * k + 1]) * f)))
            out[4 * k + 2] = UInt8(max(0, min(255, Double(rgb[3 * k + 2]) * f))); out[4 * k + 3] = 255
        } }
        return Raster(width: w, height: h, extents: Bounds2D(minX: o.extents.minX, minY: o.extents.maxY - Double(h) * upp, maxX: o.extents.minX + Double(w) * upp, maxY: o.extents.maxY),
                      unitsPerPixel: upp, rgba: out, pointsRead: reader.pointsRead, elevations: lo <= hi ? lo...hi : nil, colorRange: colorRange, level: reached.level, complete: reached.complete)
    }

    /// A line to draw over a picture, in drawing coordinates.
    public struct Overlay: Sendable {
        public var points: [Point2D]
        public var closed: Bool
        public var color: (Double, Double, Double)
        public var width: Double
        public init(points: [Point2D], closed: Bool = false, color: (Double, Double, Double), width: Double = 2) { self.points = points; self.closed = closed; self.color = color; self.width = width }
    }

    #if canImport(CoreGraphics)
    static func png(width w: Int, height h: Int, background: (Double, Double, Double), _ draw: (CGContext) -> Void) -> Data? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(red: background.0, green: background.1, blue: background.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        draw(ctx)
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// The raster as a PNG on a white ground, with lines drawn over it.
    public static func png(_ r: Raster, overlays: [Overlay] = []) -> Data? {
        png(width: r.width, height: r.height, background: (1, 1, 1)) { ctx in
            r.rgba.withUnsafeBytes { raw in
                if let provider = CGDataProvider(data: Data(raw) as CFData),
                   let image = CGImage(width: r.width, height: r.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: r.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) {
                    ctx.draw(image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
                }
            }
            ctx.setLineJoin(.round); ctx.setLineCap(.round)
            for o in overlays where o.points.count >= 2 {
                let pts = o.points.map { CGPoint(x: ($0.x - r.extents.minX) / r.unitsPerPixel, y: ($0.y - r.extents.minY) / r.unitsPerPixel) }
                // A dark edge round each line, so it shows on light ground and dark alike.
                for (width, color) in [(o.width + 2, (0.0, 0.0, 0.0)), (o.width, o.color)] {
                    ctx.setStrokeColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
                    ctx.setLineWidth(width)
                    ctx.addLines(between: pts)
                    if o.closed { ctx.closePath() }
                    ctx.strokePath()
                }
            }
        }
    }

    /// A section through a cloud as a picture: each point at its distance along the cut and its elevation,
    /// coloured by class, with a grid. Returns the picture and what its edges and grid lines are.
    public static func section(_ points: [(along: Double, z: Double, cls: Int)], length: Double, pixelWidth: Int = 1200) -> (png: Data, legend: String)? {
        guard !points.isEmpty, length > 0 else { return nil }
        let zs = points.map(\.z).sorted()
        var lo = zs[zs.count / 200], hi = zs[zs.count - 1 - zs.count / 200]
        if hi - lo < 1e-6 { lo -= 0.5; hi += 0.5 }
        let pad = (hi - lo) * 0.08
        lo -= pad; hi += pad
        let w = max(400, min(2000, pixelWidth)), sx = Double(w) / length
        // Heights are stretched so the section fills a picture about 0.45 as tall as it is wide, by a round number.
        let wanted = 0.45 * Double(w) / ((hi - lo) * sx)
        let stretch = [1.0, 2, 5, 10, 20, 50].last { $0 <= max(1, wanted) } ?? 1
        let sy = sx * stretch
        let h = max(120, min(1600, Int(((hi - lo) * sy).rounded(.up))))
        func nice(_ span: Double) -> Double {
            let raw = span / 8, mag = pow(10, floor(log10(raw)))
            return ([1.0, 2, 5, 10].first { $0 * mag >= raw } ?? 10) * mag
        }
        let gx = nice(length), gz = nice(Double(h) / sy)
        guard let data = png(width: w, height: h, background: (1, 1, 1), { ctx in
            ctx.setStrokeColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1); ctx.setLineWidth(1)
            var s = 0.0
            while s <= length { ctx.move(to: CGPoint(x: s * sx, y: 0)); ctx.addLine(to: CGPoint(x: s * sx, y: Double(h))); s += gx }
            var e = (lo / gz).rounded(.up) * gz
            while e <= lo + Double(h) / sy { ctx.move(to: CGPoint(x: 0, y: (e - lo) * sy)); ctx.addLine(to: CGPoint(x: Double(w), y: (e - lo) * sy)); e += gz }
            ctx.strokePath()
            for p in points {
                let (r, g, b) = classColor(p.cls)
                ctx.setFillColor(red: Double(r) / 255 * 0.8, green: Double(g) / 255 * 0.8, blue: Double(b) / 255 * 0.8, alpha: 1)
                ctx.fill(CGRect(x: p.along * sx - 1, y: (p.z - lo) * sy - 1, width: 2, height: 2))
            }
        }) else { return nil }
        let legend = String(format: "The picture is the section seen from the right of the cut: its left edge is the start (station 0), its right edge the end (station %.2f); its bottom edge is elevation %.3f and its top %.3f. Heights are stretched %.0f times. Grey lines are every %g along and every %g of elevation (the first at %.3f). Points are coloured by class: ground brown, vegetation greens, building red, unclassified grey.",
                            length, lo, lo + Double(h) / sy, stretch, gx, gz, (lo / gz).rounded(.up) * gz)
        return (data, legend)
    }
    #endif
}
