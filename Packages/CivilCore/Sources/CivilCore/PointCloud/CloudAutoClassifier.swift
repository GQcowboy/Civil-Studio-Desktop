import Foundation

// Auto Classify: every point of a cloud given a class, with nothing to set up first.
//
// The whole cloud is read twice. The first reading bins it into a grid in drawing space (so a cloud in
// metres in a foot drawing, or one that has been turned or tilted, is measured the way it stands) and
// works out, per cell, where the ground is and what stands on it. The second reading gives each point
// its class by how high it is above that ground, and writes a new file.
//
//   Ground       the progressive morphological filter on the lowest point of each cell, with pits (single
//                low outliers) taken out first, then the cells it dropped on slopes and crests put back
//                where they sit on the ground it found.
//   Buildings    cells well above the ground whose points lie in a thin layer (a roof is a surface;
//                a tree is a volume) and whose tops fit a plane with their neighbours', joined into
//                patches of at least a room's size. Everything under a roof patch is building too.
//   Noise        points well below the ground, lone points far above it, and cells with nothing near them.
//   Vegetation   whatever is left, by height: low, medium, high.
//
// It is a set of rules, not a trained model: ground and tall vegetation are dependable, buildings are
// found by their roofs, and what the rules have no word for (vehicles, walls on their own, wires, water)
// comes out as vegetation of its height.

public enum CloudAutoClassifier {
    public struct Options: Sendable, Equatable {
        /// Cell size in metres; nil = from the cloud's density.
        public var cellSize: Double?
        /// A point within this of the ground is ground (metres).
        public var groundTolerance = 0.15
        /// A point more than this below the ground is low noise (metres).
        public var lowNoiseDepth = 0.5
        /// Vegetation up to this height is low, up to the next medium, above it high (metres).
        public var lowVegetation = 0.5
        public var mediumVegetation = 2.0
        /// A roof is at least this high above the ground (metres) and a building at least this large (m²).
        public var buildingHeight = 2.5
        public var buildingArea = 10.0
        /// How thick the layer of points in a roof cell may be, and how far a cell's top may sit from the
        /// plane through its neighbours' (metres), beyond what the roof's own slope accounts for.
        public var roofThickness = 0.35
        /// A lone point higher than this above the ground is high noise (metres).
        public var highNoiseHeight = 75.0
        /// The largest thing the ground filter takes off the ground (metres across) and the steepest ground.
        public var largestObject = 30.0
        public var steepestGround = 0.35
        /// Classes already in the file that are left as they are.
        public var keepClasses: Set<Int> = []
        /// The drawing's own classes (codes 64 and up) are left as they are.
        public var keepUserClasses = true
        public var findBuildings = true
        public var findNoise = true

        public init() {}

        func keeps(_ c: Int) -> Bool { keepClasses.contains(c) || (keepUserClasses && c >= 64) }
    }

    /// What the first reading learns: the ground and what stands on it, cell by cell, in drawing space.
    public struct Model: Sendable {
        public var origin: Point2D
        /// Cell size in drawing units.
        public var cell: Double
        public var nx: Int
        public var ny: Int
        /// Drawing units to a metre.
        public var metersPerUnit: Double
        /// Ground elevation at each cell centre; every cell has one (interpolated where nothing was seen).
        public var ground: [Float]
        /// Cells where ground was actually seen.
        public var seen: [Bool]
        /// Cells under a roof, and the roof's elevation there.
        public var building: [Bool]
        public var roof: [Float]
        /// Cells with nothing near them: what is in them is noise.
        public var lonely: [Bool]
        public var count: [Int32]
        public var options: Options

        public var cells: Int { nx * ny }
        public var occupied: Int { count.reduce(0) { $0 + ($1 > 0 ? 1 : 0) } }
        /// The share of the cells with points in them where ground was found.
        public var groundCover: Double {
            let n = occupied
            guard n > 0 else { return 0 }
            return Double(zip(seen, count).reduce(0) { $0 + ($1.0 && $1.1 > 0 ? 1 : 0) }) / Double(n)
        }
        public var buildingCells: Int { building.reduce(0) { $0 + ($1 ? 1 : 0) } }

        /// The ground under a drawing-space position, between the cell centres round it.
        public func groundElevation(at p: Point2D) -> Double {
            let fx = (p.x - origin.x) / cell - 0.5, fy = (p.y - origin.y) / cell - 0.5
            let x0 = max(0, min(nx - 1, Int(fx.rounded(.down)))), y0 = max(0, min(ny - 1, Int(fy.rounded(.down))))
            let x1 = min(nx - 1, x0 + 1), y1 = min(ny - 1, y0 + 1)
            let tx = max(0, min(1, fx - Double(x0))), ty = max(0, min(1, fy - Double(y0)))
            let a = Double(ground[y0 * nx + x0]), b = Double(ground[y0 * nx + x1]), c = Double(ground[y1 * nx + x0]), d = Double(ground[y1 * nx + x1])
            return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
        }

        func index(of p: Point2D) -> Int {
            let ix = max(0, min(nx - 1, Int((p.x - origin.x) / cell))), iy = max(0, min(ny - 1, Int((p.y - origin.y) / cell)))
            return iy * nx + ix
        }

        /// The class of a drawing-space point whose class in the file is `original`.
        public func classify(_ p: Point3D, original: Int) -> Int {
            let o = options
            if o.keeps(original) { return original }
            let m = metersPerUnit
            let h = (p.z - groundElevation(at: p.plan)) * m
            let k = index(of: p.plan)
            if o.findNoise {
                if h < -o.lowNoiseDepth { return 7 }
                if lonely[k] { return h > o.mediumVegetation ? 18 : 7 }
                if h > o.highNoiseHeight { return 18 }
            }
            if h <= o.groundTolerance { return 2 }
            if building[k] {
                // Under the roof and up to a little over it; what stands higher overhangs it (a tree).
                if (p.z - Double(roof[k])) * m <= 1.0 { return 6 }
            }
            if h <= o.lowVegetation { return 3 }
            if h <= o.mediumVegetation { return 4 }
            return 5
        }
    }

    /// What a run did.
    public struct Result: Sendable {
        public var points: UInt64 = 0
        /// Points by the class they were given.
        public var counts: [Int: Int] = [:]
        public var cellSize: Double = 0
        public var nx = 0
        public var ny = 0
        /// Share of the occupied cells with ground found in them, 0 to 1.
        public var groundCover = 0.0
        public var buildingCells = 0

        public func count(_ c: Int) -> Int { counts[c] ?? 0 }
    }

    /// Per-cell tallies of the first reading.
    struct Cells {
        var nx: Int, ny: Int
        /// The three lowest elevations seen, lowest first (infinity when fewer).
        var low1: [Float], low2: [Float], low3: [Float]
        /// Where in its cell the lowest point is, from the cell's centre, in cells (-0.5 to 0.5). On a slope
        /// the lowest point of a cell is at its downhill edge, not its middle.
        var lowX: [Float], lowY: [Float]
        var high: [Float]
        var count: [Int32]

        init(nx: Int, ny: Int) {
            self.nx = nx; self.ny = ny
            let n = nx * ny
            low1 = [Float](repeating: .infinity, count: n); low2 = low1; low3 = low1
            lowX = [Float](repeating: 0, count: n); lowY = lowX
            high = [Float](repeating: -.infinity, count: n)
            count = [Int32](repeating: 0, count: n)
        }

        mutating func add(_ k: Int, _ z: Float, _ fx: Float = 0, _ fy: Float = 0) {
            count[k] += 1
            if z > high[k] { high[k] = z }
            if z < low1[k] { low3[k] = low2[k]; low2[k] = low1[k]; low1[k] = z; lowX[k] = fx; lowY[k] = fy }
            else if z < low2[k] { low3[k] = low2[k]; low2[k] = z }
            else if z < low3[k] { low3[k] = z }
        }
    }

    /// The cell size, in drawing units, for a cloud of `points` over `bounds`: a few points' spacing, no
    /// finer than a third of a metre and no coarser than two, and coarser still when that would be too many cells.
    public static func cellSize(bounds: Bounds2D, points: UInt64, metersPerUnit m: Double, options: Options, maximumCells: Int = 6_000_000) -> Double {
        var cell: Double
        if let c = options.cellSize, c > 0 { cell = c / m } else {
            let spacing = (max(bounds.width * bounds.height, 1e-9) / Double(max(points, 1))).squareRoot()
            cell = max(0.33 / m, min(2.0 / m, spacing * 3))
        }
        while (bounds.width / cell).rounded(.up) * (bounds.height / cell).rounded(.up) > Double(maximumCells) { cell *= 1.25 }
        return cell
    }

    /// Builds the model from the first reading's tallies.
    static func model(_ c: Cells, origin: Point2D, cell: Double, metersPerUnit m: Double, options o: Options, isCancelled: (() -> Bool)? = nil) throws -> Model {
        let nx = c.nx, ny = c.ny, n = nx * ny
        func stop() throws { if isCancelled?() == true { throw PointCloudIndexer.Cancelled() } }

        // 1. The lowest elevation of each cell, without the pits. A single return far below the next one in
        //    its cell is a stray; so is a cell's low far below every neighbour's.
        let gap = Float(0.3 / m)
        var low = [Double](repeating: .nan, count: n)
        /// Whether a cell's low is still its lowest point, whose place in the cell is known.
        var placed = [Bool](repeating: false, count: n)
        for k in 0..<n where c.count[k] > 0 {
            var z = c.low1[k]
            placed[k] = true
            if o.findNoise, c.count[k] >= 3 {
                if c.low2[k] - z > gap { z = c.low2[k]; placed[k] = false; if c.low3[k].isFinite, c.low3[k] - z > gap { z = c.low3[k] } }
            }
            low[k] = Double(z)
        }
        if o.findNoise {
            let drop = 1.0 / m + o.steepestGround * cell * 2
            var fixed = low
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard !low[k].isNaN else { continue }
                var least = Double.infinity, seen = 0
                for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny, !low[y * nx + x].isNaN else { continue }
                    least = min(least, low[y * nx + x]); seen += 1
                } }
                if seen >= 3, low[k] < least - drop { fixed[k] = least; placed[k] = false }
            } }
            low = fixed
        }
        try stop()

        // 2. Ground cells by the progressive morphological filter.
        let filter = GroundFilter.Options(maxWindow: o.largestObject / m, slope: o.steepestGround, initialThreshold: 0.25 / m, maxThreshold: 3.0 / m)
        var isGround = GroundFilter.classify(lowest: low, nx: nx, ny: ny, cellSize: cell, options: filter, fillPasses: nil)
        try stop()

        // 3. The filter is hard on slopes and crests, which stand above the smoothed ground as objects do. What
        //    tells them apart is how they are reached: ground can be walked onto from ground, a cell at a
        //    time, without a step; a wall, a car or a hedge is a step up. So the ground grows outward from
        //    what the filter kept, into every cell whose low is within a steep slope's rise of a ground
        //    neighbour's.
        do {
            let step = o.steepestGround * cell + 0.1 / m
            var frontier: [Int] = []
            for k in 0..<n where isGround[k] { frontier.append(k) }
            while let k = frontier.popLast() {
                let ix = k % nx, iy = k / nx
                for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                    let j = y * nx + x
                    guard !isGround[j], !low[j].isNaN else { continue }
                    if abs(low[j] - low[k]) <= step * (dx != 0 && dy != 0 ? 1.4142 : 1) { isGround[j] = true; frontier.append(j) }
                } }
            }
        }
        try stop()

        // 4. The ground everywhere: seen cells keep their low, the rest take the mean of the neighbours that
        //    have one, pass after pass, until the largest gap (under a building, a lake) has closed.
        //    A seen cell's value is the ground at its centre: the plane through the lowest points of the
        //    ground cells round it, each where it actually is. (The lowest point of a cell on a slope is at
        //    the cell's downhill edge; taking its elevation for the centre's would put the ground half a
        //    cell's fall too low, and call the uphill half of every cell vegetation.)
        func surface(_ ground: [Bool]) -> [Double] {
            var z = [Double](repeating: .nan, count: n)
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard ground[k] else { continue }
                var s = (n: 0.0, x: 0.0, y: 0.0, z: 0.0, xx: 0.0, xy: 0.0, yy: 0.0, xz: 0.0, yz: 0.0)
                var least = Double.infinity, most = -Double.infinity
                for dy in -1...1 { for dx in -1...1 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                    let j = y * nx + x
                    guard ground[j] else { continue }
                    let px = (Double(dx) + (placed[j] ? Double(c.lowX[j]) : 0)) * cell, py = (Double(dy) + (placed[j] ? Double(c.lowY[j]) : 0)) * cell, pz = low[j]
                    s.n += 1; s.x += px; s.y += py; s.z += pz; s.xx += px * px; s.xy += px * py; s.yy += py * py; s.xz += px * pz; s.yz += py * pz
                    least = min(least, pz); most = max(most, pz)
                } }
                z[k] = low[k]
                if s.n >= 4, let plane = PointCloudExtraction.solve3([[s.xx, s.xy, s.x], [s.xy, s.yy, s.y], [s.x, s.y, s.n]], [s.xz, s.yz, s.z]), plane[2].isFinite {
                    // Never outside what the points round it span: a plane through a few points in a line can swing.
                    z[k] = max(least, min(most, plane[2]))
                }
            } }
            var left = z.reduce(0) { $0 + ($1.isNaN ? 1 : 0) }
            while left > 0 {
                var next = z, filled = 0
                for iy in 0..<ny { for ix in 0..<nx {
                    let k = iy * nx + ix
                    guard z[k].isNaN else { continue }
                    var sum = 0.0, w = 0.0
                    for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                        let x = ix + dx, y = iy + dy
                        guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                        let v = z[y * nx + x]
                        if !v.isNaN { let wt = dx != 0 && dy != 0 ? 0.7 : 1.0; sum += v * wt; w += wt }
                    } }
                    if w > 0 { next[k] = sum / w; filled += 1 }
                } }
                z = next
                if filled == 0 { break }
                left -= filled
            }
            let floor = z.filter { !$0.isNaN }.min() ?? 0
            for k in 0..<n where z[k].isNaN { z[k] = floor }
            return z
        }
        let ground = surface(isGround)
        try stop()

        // 5. Roofs. A roof cell stands well above the ground, holds its points in a thin layer, and has a top
        //    that lies on a plane with its neighbours' tops.
        var building = [Bool](repeating: false, count: n)
        var roof = [Float](repeating: 0, count: n)
        if o.findBuildings {
            let minHeight = o.buildingHeight / m, thin = o.roofThickness / m
            var candidate = [Bool](repeating: false, count: n)
            for k in 0..<n where c.count[k] >= 2 && !isGround[k] {
                let lowK = Double(c.low1[k]), top = Double(c.high[k])
                // A roof pitched at up to 45° rises by a cell's width across the cell.
                if lowK - ground[k] >= minHeight, top - lowK <= thin + cell { candidate[k] = true }
            }
            // Flat with its neighbours: the cell's top against the plane fitted through the candidate tops round it.
            var flat = [Bool](repeating: false, count: n)
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard candidate[k] else { continue }
                var s = (n: 0.0, x: 0.0, y: 0.0, z: 0.0, xx: 0.0, xy: 0.0, yy: 0.0, xz: 0.0, yz: 0.0)
                for dy in -1...1 { for dx in -1...1 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny, candidate[y * nx + x] else { continue }
                    let px = Double(dx) * cell, py = Double(dy) * cell, pz = Double(c.high[y * nx + x])
                    s.n += 1; s.x += px; s.y += py; s.z += pz; s.xx += px * px; s.xy += px * py; s.yy += py * py; s.xz += px * pz; s.yz += py * pz
                } }
                guard s.n >= 5 else { continue }
                // z = a·x + b·y + c by least squares.
                guard let plane = PointCloudExtraction.solve3([[s.xx, s.xy, s.x], [s.xy, s.yy, s.y], [s.x, s.y, s.n]], [s.xz, s.yz, s.z]) else { continue }
                var worst = 0.0
                for dy in -1...1 { for dx in -1...1 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny, candidate[y * nx + x] else { continue }
                    worst = max(worst, abs(Double(c.high[y * nx + x]) - (plane[0] * Double(dx) * cell + plane[1] * Double(dy) * cell + plane[2])))
                } }
                if worst <= thin { flat[k] = true }
            } }
            try stop()
            // Patches of flat cells (grown out over the candidate cells at their edges), large enough to be a building.
            var label = [Int32](repeating: 0, count: n)
            var next: Int32 = 0
            var stack: [Int] = []
            let minCells = max(4, Int((o.buildingArea / (m * m)) / (cell * cell)))
            for start in 0..<n where flat[start] && label[start] == 0 {
                next += 1
                label[start] = next
                stack = [start]
                var members: [Int] = []
                while let k = stack.popLast() {
                    members.append(k)
                    let ix = k % nx, iy = k / nx
                    for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                        let x = ix + dx, y = iy + dy
                        guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                        let j = y * nx + x
                        // A patch spreads through flat cells, and takes in the candidates at its rim (eaves, ridges).
                        if label[j] == 0, candidate[j], flat[j] || flat[k] { label[j] = next; if flat[j] { stack.append(j) } else { members.append(j) } }
                    } }
                }
                if members.count >= minCells { for k in members { building[k] = true; roof[k] = c.high[k] } }
            }
            // One more ring: the walls stand in the cells round the roof, and take the roof's height from it.
            var ring = building
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard !building[k] else { continue }
                var top = -Float.infinity
                for dy in -1...1 { for dx in -1...1 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny, building[y * nx + x] else { continue }
                    top = max(top, roof[y * nx + x])
                } }
                if top.isFinite { ring[k] = true; roof[k] = top }
            } }
            building = ring
        }
        try stop()

        // 6. Cells on their own: a point or two with nothing in any cell round them.
        var lonely = [Bool](repeating: false, count: n)
        if o.findNoise {
            for iy in 0..<ny { for ix in 0..<nx {
                let k = iy * nx + ix
                guard c.count[k] > 0, c.count[k] <= 2 else { continue }
                var others = 0
                for dy in -2...2 { for dx in -2...2 where dx != 0 || dy != 0 {
                    let x = ix + dx, y = iy + dy
                    guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                    others += Int(c.count[y * nx + x])
                } }
                if others == 0 { lonely[k] = true }
            } }
        }

        return Model(origin: origin, cell: cell, nx: nx, ny: ny, metersPerUnit: m, ground: ground.map { Float($0) }, seen: isGround, building: building, roof: roof, lonely: lonely, count: c.count, options: o)
    }

    /// The first reading: every point of the file, binned in drawing space.
    public static func model(file: LasFile, hierarchy: PointCloudHierarchy, toDrawing: @escaping (Point3D) -> Point3D, bounds: Bounds2D, metersPerUnit: Double, options: Options = Options(),
                             progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> Model {
        let h = file.header
        let cell = cellSize(bounds: bounds, points: h.pointCount, metersPerUnit: metersPerUnit, options: options)
        let nx = max(1, Int((bounds.width / cell).rounded(.up))), ny = max(1, Int((bounds.height / cell).rounded(.up)))
        var cells = Cells(nx: nx, ny: ny)
        let keys = hierarchy.entries.values.filter { $0.pointCount > 0 }.map(\.key).sorted()
        var done = 0
        let batch = 64
        while done < keys.count {
            if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
            let range = done..<min(done + batch, keys.count)
            // Decoded and placed side by side; tallied one node after another.
            var placed = [[(Int32, Float, Float, Float)]?](repeating: nil, count: range.count)
            var failure: Error?
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: range.count) { i in
                do {
                    guard let e = hierarchy.entry(keys[range.lowerBound + i]) else { return }
                    let b = file.decode(try file.records(of: e))
                    var out: [(Int32, Float, Float, Float)] = []
                    out.reserveCapacity(b.count)
                    for j in 0..<b.count {
                        let d = toDrawing(b.point(j, header: h))
                        let gx = (d.x - bounds.minX) / cell, gy = (d.y - bounds.minY) / cell
                        let ix = Int(gx), iy = Int(gy)
                        guard gx >= 0, gy >= 0, ix < nx, iy < ny else { continue }
                        out.append((Int32(iy * nx + ix), Float(d.z), Float(gx - Double(ix) - 0.5), Float(gy - Double(iy) - 0.5)))
                    }
                    lock.lock(); placed[i] = out; lock.unlock()
                } catch { lock.lock(); failure = error; lock.unlock() }
            }
            if let f = failure { throw f }
            for case let list? in placed { for (k, z, fx, fy) in list { cells.add(Int(k), z, fx, fy) } }
            done = range.upperBound
            progress?(Double(done) / Double(max(keys.count, 1)))
        }
        return try model(cells, origin: Point2D(x: bounds.minX, y: bounds.minY), cell: cell, metersPerUnit: metersPerUnit, options: options, isCancelled: isCancelled)
    }

    /// Both readings: classifies the whole cloud into a new COPC file. `after` is applied to each point's
    /// new class last (the drawing's manual regions, so hand work is kept).
    public static func classify(file: LasFile, hierarchy: PointCloudHierarchy, toDrawing: @escaping (Point3D) -> Point3D, bounds: Bounds2D, metersPerUnit: Double, options: Options = Options(), to output: URL,
                                after: ((Point3D, Int) -> Int)? = nil, progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        progress?("Finding the ground", 0)
        let m = try model(file: file, hierarchy: hierarchy, toDrawing: toDrawing, bounds: bounds, metersPerUnit: metersPerUnit, options: options, progress: { progress?("Finding the ground", $0 * 0.3) }, isCancelled: isCancelled)
        var counts = [Int](repeating: 0, count: 256)
        let n = try PointCloudExport.export(file: file, hierarchy: hierarchy, format: .copc, to: output, accept: nil, toDrawing: toDrawing, classification: { p, original in
            let d = toDrawing(p)
            var c = m.classify(d, original: Int(original))
            if let after { c = after(d, c) }
            let code = UInt8(max(0, min(255, c)))
            counts[Int(code)] += 1
            return code
        }, progress: { progress?($0 < 0.5 ? "Classifying points" : "Writing the classified cloud", 0.3 + $0 * 0.7) }, isCancelled: isCancelled)
        var r = Result()
        r.points = n
        for (c, k) in counts.enumerated() where k > 0 { r.counts[c] = k }
        r.cellSize = m.cell; r.nx = m.nx; r.ny = m.ny
        r.groundCover = m.groundCover
        r.buildingCells = m.buildingCells
        return r
    }
}
