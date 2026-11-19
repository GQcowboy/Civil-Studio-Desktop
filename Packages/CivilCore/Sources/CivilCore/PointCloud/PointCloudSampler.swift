import Foundation

/// Reads a COPC cloud at the level of detail a grid needs and bins its points
/// into cells: the lowest point per cell (for ground), the point nearest the
/// cell centre (for a surface of everything), and the cell count. This is the
/// input to the ground filter and to Create Surface from Point Cloud.
public enum PointCloudSampler {
    public struct Options: Sendable {
        /// Cell size in file units.
        public var cellSize: Double
        /// Plan window in file coordinates (nil = whole cloud).
        public var window: (min: Point2D, max: Point2D)?
        /// Keep only these classification codes (nil = all).
        public var classes: Set<Int>?
        /// Read nodes down to the level whose spacing is at most `cellSize / detail`
        /// (4 ≈ 16 points per cell); 0 = full resolution.
        public var detail: Double
        public init(cellSize: Double, window: (min: Point2D, max: Point2D)? = nil, classes: Set<Int>? = nil, detail: Double = 4) {
            self.cellSize = cellSize; self.window = window; self.classes = classes; self.detail = detail
        }
    }

    public struct Grid: Sendable {
        public var origin: Point2D
        public var cellSize: Double
        public var nx: Int
        public var ny: Int
        /// Per cell: lowest point (NaN z when empty) and the point nearest the centre.
        public var lowest: [Point3D]
        public var nearest: [Point3D]
        public var count: [Int32]
        public var lowestClass: [UInt8]
        public var pointsRead: Int
        public var nodesRead: Int

        public init(origin: Point2D, cellSize: Double, nx: Int, ny: Int) {
            self.origin = origin; self.cellSize = cellSize; self.nx = nx; self.ny = ny
            let empty = Point3D(x: .nan, y: .nan, z: .nan)
            lowest = Array(repeating: empty, count: nx * ny)
            nearest = Array(repeating: empty, count: nx * ny)
            count = Array(repeating: 0, count: nx * ny)
            lowestClass = Array(repeating: 0, count: nx * ny)
            pointsRead = 0; nodesRead = 0
        }

        public var occupied: Int { count.reduce(0) { $0 + ($1 > 0 ? 1 : 0) } }
        public func index(_ ix: Int, _ iy: Int) -> Int { iy * nx + ix }
        public func center(_ ix: Int, _ iy: Int) -> Point2D { Point2D(x: origin.x + (Double(ix) + 0.5) * cellSize, y: origin.y + (Double(iy) + 0.5) * cellSize) }
    }

    public typealias Progress = (Double) -> Void

    /// Bins the cloud. `accept` can reject points (crops) in file coordinates.
    public static func grid(file: LasFile, hierarchy: PointCloudHierarchy, options o: Options, accept: ((Point3D) -> Bool)? = nil, classification: ((Point3D, UInt8) -> UInt8)? = nil, progress: Progress? = nil, isCancelled: (() -> Bool)? = nil) throws -> Grid {
        let h = file.header
        let lo = o.window?.min ?? h.min.plan, hi = o.window?.max ?? h.max.plan
        let cell = max(o.cellSize, 1e-6)
        let nx = max(1, Int(((hi.x - lo.x) / cell).rounded(.up))), ny = max(1, Int(((hi.y - lo.y) / cell).rounded(.up)))
        guard nx * ny <= 50_000_000 else { throw LasError.unsupported("grid of \(nx) × \(ny) cells; use a larger spacing") }
        var g = Grid(origin: lo, cellSize: cell, nx: nx, ny: ny)
        // Nodes: inside the window, down to the level the cell size needs.
        var maxLevel = hierarchy.maxLevel
        if o.detail > 0 {
            maxLevel = 0
            while maxLevel < hierarchy.maxLevel, hierarchy.spacing(of: VoxelKey(level: Int32(maxLevel), x: 0, y: 0, z: 0)) > cell / o.detail { maxLevel += 1 }
        }
        var keys: [VoxelKey] = []
        var stack: [VoxelKey] = [.root]
        while let k = stack.popLast() {
            guard let e = hierarchy.entry(k) else { continue }
            let b = hierarchy.bounds(of: k)
            guard b.max.x >= lo.x, b.min.x <= hi.x, b.max.y >= lo.y, b.min.y <= hi.y else { continue }
            if e.pointCount > 0 { keys.append(k) }
            if Int(k.level) < maxLevel { stack.append(contentsOf: hierarchy.childKeys(of: k)) }
        }
        g.nodesRead = keys.count
        let classes = o.classes
        var done = 0
        let batch = 64
        while done < keys.count {
            if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
            let range = done..<min(done + batch, keys.count)
            var blocks = [PointBlock?](repeating: nil, count: range.count)
            var failure: Error?
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: range.count) { i in
                do {
                    guard let e = hierarchy.entry(keys[range.lowerBound + i]) else { return }
                    let b = file.decode(try file.records(of: e))
                    lock.lock(); blocks[i] = b; lock.unlock()
                } catch { lock.lock(); failure = error; lock.unlock() }
            }
            if let f = failure { throw f }
            for case let b? in blocks {
                for i in 0..<b.count {
                    let p = b.point(i, header: h)
                    guard p.x >= lo.x, p.x <= hi.x, p.y >= lo.y, p.y <= hi.y else { continue }
                    let cls = Int(classification?(p, b.classification[i]) ?? b.classification[i])
                    if let classes, !classes.contains(cls) { continue }
                    if let accept, !accept(p) { continue }
                    let ix = min(nx - 1, Int((p.x - lo.x) / cell)), iy = min(ny - 1, Int((p.y - lo.y) / cell))
                    let k = iy * nx + ix
                    g.pointsRead += 1
                    g.count[k] += 1
                    if g.lowest[k].z.isNaN || p.z < g.lowest[k].z { g.lowest[k] = p; g.lowestClass[k] = UInt8(cls) }
                    let c = g.center(ix, iy)
                    if g.nearest[k].z.isNaN || p.plan.distance(to: c) < g.nearest[k].plan.distance(to: c) { g.nearest[k] = p }
                }
            }
            done = range.upperBound
            progress?(Double(done) / Double(max(keys.count, 1)))
        }
        return g
    }
}

/// Progressive morphological ground filter (Zhang et al. 2003) on a grid of
/// lowest elevations: opening with growing windows removes objects (trees,
/// buildings) whose height above the opened surface exceeds a threshold that
/// grows with the window and the terrain slope.
public enum GroundFilter {
    public struct Options: Sendable {
        /// Largest object to remove, in file units (window diameter).
        public var maxWindow: Double
        /// Terrain slope used to grow the threshold (rise per unit run).
        public var slope: Double
        /// Height threshold for the first (3-cell) window, file units.
        public var initialThreshold: Double
        /// Upper bound of the threshold, file units.
        public var maxThreshold: Double
        public init(maxWindow: Double, slope: Double = 0.15, initialThreshold: Double, maxThreshold: Double) {
            self.maxWindow = maxWindow; self.slope = slope; self.initialThreshold = initialThreshold; self.maxThreshold = maxThreshold
        }
        /// Defaults for a metre-based or foot-based cloud.
        public static func defaults(metersPerUnit m: Double) -> Options {
            Options(maxWindow: 20 / m, slope: 0.15, initialThreshold: 0.2 / m, maxThreshold: 2.5 / m)
        }
    }

    /// Ground mask per cell (false for empty cells and removed objects).
    public static func classify(_ g: PointCloudSampler.Grid, options o: Options) -> [Bool] {
        classify(lowest: g.lowest.map(\.z), nx: g.nx, ny: g.ny, cellSize: g.cellSize, options: o)
    }

    /// The same on a plain grid of lowest elevations (NaN where a cell is empty), row by row.
    /// The windows grow 3, 7, 15, … cells and end on the one that spans `maxWindow`, so anything up to that
    /// size is taken off. (They used to stop at the last doubling short of it, which could be half of it: a
    /// building 18 m across stayed on the ground with a 30 m limit.) Empty cells are filled from their
    /// neighbours first, right across (`fillPasses` nil), or for a number of passes with the rest set to the
    /// grid's lowest value as Create Surface has always done.
    public static func classify(lowest: [Double], nx: Int, ny: Int, cellSize: Double, options o: Options, fillPasses: Int? = 8) -> [Bool] {
        let n = nx * ny
        var z = lowest
        var ground = z.map { !$0.isNaN }
        // Fill empty cells from neighbours so the morphology sees a continuous surface.
        fillHoles(&z, nx: nx, ny: ny, passes: fillPasses ?? max(nx, ny))
        var w = 1, prevW = 1
        var scratch = [Double](repeating: 0, count: n)
        let last = max(3, Int((o.maxWindow / cellSize).rounded(.up)) | 1)
        while w < last {
            w = min(2 * w + 1, last)
            let hw = (w - 1) / 2
            var opened = z
            erode(&opened, &scratch, nx: nx, ny: ny, hw: hw)
            dilate(&opened, &scratch, nx: nx, ny: ny, hw: hw)
            let dh = min(o.maxThreshold, max(o.initialThreshold, o.slope * Double(w - prevW) * cellSize + o.initialThreshold))
            for k in 0..<n where ground[k] {
                if z[k] - opened[k] > dh { ground[k] = false; z[k] = opened[k] }
            }
            prevW = w
        }
        return ground
    }

    static func fillHoles(_ z: inout [Double], nx: Int, ny: Int, passes: Int) {
        for _ in 0..<passes {
            var any = false
            var next = z
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard z[k].isNaN else { continue }
                var m = Double.infinity
                for dy in -1...1 { for dx in -1...1 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                    let v = z[y * nx + x]
                    if !v.isNaN { m = min(m, v) }
                } }
                if m.isFinite { next[k] = m; any = true }
            } }
            z = next
            if !any { break }
        }
        // Whatever is still empty takes the grid minimum (never flagged as ground anyway).
        let m = z.filter { !$0.isNaN }.min() ?? 0
        for k in z.indices where z[k].isNaN { z[k] = m }
    }

    /// Separable min filter with a (2hw+1)-cell window.
    static func erode(_ z: inout [Double], _ tmp: inout [Double], nx: Int, ny: Int, hw: Int) {
        slide(z, into: &tmp, count: ny, length: nx, stride: 1, step: nx, hw: hw, least: true)
        slide(tmp, into: &z, count: nx, length: ny, stride: nx, step: 1, hw: hw, least: true)
    }

    static func dilate(_ z: inout [Double], _ tmp: inout [Double], nx: Int, ny: Int, hw: Int) {
        slide(z, into: &tmp, count: ny, length: nx, stride: 1, step: nx, hw: hw, least: false)
        slide(tmp, into: &z, count: nx, length: ny, stride: nx, step: 1, hw: hw, least: false)
    }

    /// The least (or greatest) value within `hw` cells either side, along each of `count` lines of `length`
    /// cells (`stride` apart along a line, lines `step` apart). A window that slides keeps its candidates in
    /// order, so each cell is looked at once however wide the window is.
    static func slide(_ src: [Double], into dst: inout [Double], count: Int, length: Int, stride: Int, step: Int, hw: Int, least: Bool) {
        guard length > 0, count > 0 else { return }
        // Each line reads and writes only its own cells, so the lines are done side by side.
        src.withUnsafeBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                let source = s, target = d
                DispatchQueue.concurrentPerform(iterations: count) { line in
                    let base = line * step
                    var queue = [Int](repeating: 0, count: length)   // positions along the line, best first
                    var head = 0, tail = 0, entering = 0
                    for i in 0..<length {
                        let last = min(length - 1, i + hw)
                        while entering <= last {
                            let v = source[base + entering * stride]
                            while tail > head, least ? source[base + queue[tail - 1] * stride] >= v : source[base + queue[tail - 1] * stride] <= v { tail -= 1 }
                            queue[tail] = entering; tail += 1
                            entering += 1
                        }
                        while queue[head] < i - hw { head += 1 }
                        target[base + i * stride] = source[base + queue[head] * stride]
                    }
                }
            }
        }
    }
}

/// Create Surface from Point Cloud: sample, filter, triangulate.
public enum CloudSurfaceBuilder {
    public enum Filter: String, CaseIterable, Sendable {
        case groundClassified = "Ground points (classification 2)"
        case groundFilter = "Ground (automatic filter)"
        case lowest = "Lowest point per cell"
        case nearest = "All points (one per cell)"
    }

    public struct Options: Sendable {
        public var cellSize: Double
        public var filter: Filter
        public var detail: Double
        public var ground: GroundFilter.Options
        public var maximumTriangleLength: Double?
        public init(cellSize: Double, filter: Filter, detail: Double = 4, ground: GroundFilter.Options, maximumTriangleLength: Double? = nil) {
            self.cellSize = cellSize; self.filter = filter; self.detail = detail; self.ground = ground; self.maximumTriangleLength = maximumTriangleLength
        }
    }

    public struct Result: Sendable {
        public var vertices: [Point3D]      // file coordinates
        public var triangles: [TinTriangle]
        public var grid: PointCloudSampler.Grid
        public var groundCells: Int
    }

    /// Picks the surface vertices (file coordinates) from the grid.
    public static func vertices(from g: PointCloudSampler.Grid, filter: Filter, ground: GroundFilter.Options) -> (vertices: [Point3D], groundCells: Int) {
        switch filter {
        case .nearest:
            let v = g.nearest.filter { !$0.z.isNaN }
            return (v, v.count)
        case .lowest, .groundClassified:
            let v = g.lowest.filter { !$0.z.isNaN }
            return (v, v.count)
        case .groundFilter:
            let mask = GroundFilter.classify(g, options: ground)
            var v: [Point3D] = []
            for k in g.lowest.indices where mask[k] && !g.lowest[k].z.isNaN { v.append(g.lowest[k]) }
            return (v, v.count)
        }
    }

    /// Full pipeline on a cloud file; `toDrawing` converts vertices before triangulation
    /// so the TIN is in drawing space.
    public static func build(file: LasFile, hierarchy: PointCloudHierarchy, options o: Options, window: (min: Point2D, max: Point2D)? = nil, accept: ((Point3D) -> Bool)? = nil, classification: ((Point3D, UInt8) -> UInt8)? = nil, toDrawing: (Point3D) -> Point3D, progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> (vertices: [Point3D], triangles: [TinTriangle], grid: PointCloudSampler.Grid, groundCells: Int) {
        var so = PointCloudSampler.Options(cellSize: o.cellSize, window: window, classes: o.filter == .groundClassified ? [2] : nil, detail: o.detail)
        if o.filter == .groundClassified { so.classes = [2] }
        let g = try PointCloudSampler.grid(file: file, hierarchy: hierarchy, options: so, accept: accept, classification: classification, progress: { progress?("Reading points", $0 * 0.6) }, isCancelled: isCancelled)
        progress?("Filtering", 0.65)
        let (fileVertices, groundCells) = vertices(from: g, filter: o.filter, ground: o.ground)
        if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
        progress?("Triangulating", 0.75)
        let drawing = fileVertices.map(toDrawing)
        let r = DelaunayTriangulator.triangulate(drawing, maximumTriangleLength: o.maximumTriangleLength)
        progress?("Done", 1)
        return (r.vertices, r.triangles, g, groundCells)
    }
}
