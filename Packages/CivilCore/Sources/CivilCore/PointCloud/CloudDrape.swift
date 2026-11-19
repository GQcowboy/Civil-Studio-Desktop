import Foundation

// Draping a line onto a point cloud: the line keeps its place in plan and takes its elevations from the
// points of the cloud beside it. A vertex is put at each of the line's own vertices and at a spacing between
// them, each with the elevation the chosen rule reads from the points within a search width of it.

public enum CloudDrape {
    /// How the points near a place are read as one elevation.
    public enum Rule: String, CaseIterable, Sendable, Identifiable {
        /// The middle of the points classed Ground: the ground under whatever stands on it.
        case ground = "Ground class"
        /// The low edge of the points (the fifth in a hundred from the bottom, so one stray does not decide it).
        case lowest = "Lowest"
        /// The middle of all the points.
        case median = "Median"
        /// The high edge of the points: the top of a wall, a kerb, a roof.
        case highest = "Highest"
        public var id: String { rawValue }
    }

    public struct Options: Sendable, Equatable {
        public var rule: Rule = .lowest
        /// Points within this of a place, along the line and across it, are read for its elevation.
        public var searchWidth: Double
        /// A vertex at least this often along the line; 0 for the line's own vertices only.
        public var spacing: Double
        /// Vertices that leave the line within this of where it would be without them are dropped; 0 keeps all.
        public var weed: Double = 0
        public init(rule: Rule = .lowest, searchWidth: Double, spacing: Double, weed: Double = 0) {
            self.rule = rule; self.searchWidth = searchWidth; self.spacing = spacing; self.weed = weed
        }
    }

    /// A point of the cloud beside one stretch of the line: how far along that stretch, its elevation, its class.
    public struct Sample: Sendable {
        public var along: Double
        public var z: Double
        public var cls: Int
        public init(along: Double, z: Double, cls: Int) { self.along = along; self.z = z; self.cls = cls }
    }

    public struct Result: Sendable {
        public var points: [Point3D]
        /// Vertices placed, before weeding; how many of them had no points near and were given an elevation
        /// from their neighbours; the longest stretch of the line with no points beside it.
        public var stations: Int
        public var interpolated: Int
        public var longestGap: Double
        public var pointsRead: Int
    }

    /// The elevation the rule reads from a set of points; nil when none of them count.
    public static func elevation(_ samples: [Sample], rule: Rule) -> Double? {
        var z = (rule == .ground ? samples.filter { $0.cls == 2 } : samples).map(\.z)
        guard !z.isEmpty else { return nil }
        z.sort()
        func at(_ share: Double) -> Double { z[min(z.count - 1, max(0, Int((Double(z.count - 1) * share).rounded())))] }
        switch rule {
        case .ground, .median: return z.count % 2 == 1 ? z[z.count / 2] : (z[z.count / 2 - 1] + z[z.count / 2]) / 2
        case .lowest: return at(0.05)
        case .highest: return at(0.95)
        }
    }

    /// Drapes a path. `strip(a, b)` gives the cloud's points within the search width of the stretch from
    /// `a` to `b`, each with its distance along it from `a`: from the search width before `a` (a negative
    /// distance) to the search width past `b`, so that a vertex at either end has points on both sides of it
    /// to read. Nil when no point of the cloud is anywhere near the line.
    public static func drape(_ path: [Point2D], closed: Bool = false, options o: Options, strip: (Point2D, Point2D) -> [Sample], progress: ((Double) -> Void)? = nil) -> Result? {
        var line: [Point2D] = []
        for p in path where line.last.map({ $0.distance(to: p) > 1e-9 }) ?? true { line.append(p) }
        if closed, let f = line.first, let l = line.last, f.distance(to: l) > 1e-9 { line.append(f) }
        guard line.count >= 2 else { return nil }
        let reach = max(o.searchWidth, 1e-9)
        // Every vertex to place: where it is, how far along the whole line, whether it is one of the line's own,
        // and what was read there.
        var plan: [Point2D] = [], station: [Double] = [], own: [Bool] = [], z: [Double?] = []
        var total = 0.0, read = 0
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i], len = a.distance(to: b)
            let samples = strip(a, b).sorted { $0.along < $1.along }
            read += samples.count
            // The line's own vertex at the start of the stretch, then every `spacing` along it.
            var along: [Double] = [0]
            if o.spacing > 1e-9 {
                let n = Int((len / o.spacing).rounded(.up))
                if n > 1 { for k in 1..<n { along.append(len * Double(k) / Double(n)) } }
            }
            if i == line.count - 1 { along.append(len) }
            var lo = 0
            for s in along {
                while lo < samples.count, samples[lo].along < s - reach { lo += 1 }
                var hi = lo
                while hi < samples.count, samples[hi].along <= s + reach { hi += 1 }
                plan.append(Point2D(x: a.x + (b.x - a.x) * (s / len), y: a.y + (b.y - a.y) * (s / len)))
                station.append(total + s)
                own.append(s == 0 || s == len)
                z.append(elevation(Array(samples[lo..<hi]), rule: o.rule))
            }
            total += len
            progress?(Double(i) / Double(line.count - 1))
        }
        guard z.contains(where: { $0 != nil }) else { return nil }
        // Where nothing was read, the elevation runs straight between the nearest places where something was
        // (and level beyond the last of them).
        var filled = [Double](repeating: 0, count: z.count)
        var interpolated = 0, longest = 0.0
        var i = 0
        while i < z.count {
            if let v = z[i] { filled[i] = v; i += 1; continue }
            var j = i
            while j < z.count, z[j] == nil { j += 1 }
            let before = i > 0 ? (station[i - 1], filled[i - 1]) : nil
            let after = j < z.count ? (station[j], z[j]!) : nil
            for k in i..<j {
                if let (s0, z0) = before, let (s1, z1) = after { filled[k] = z0 + (z1 - z0) * ((station[k] - s0) / max(s1 - s0, 1e-12)) }
                else { filled[k] = (before ?? after)!.1 }
            }
            interpolated += j - i
            longest = max(longest, (after?.0 ?? station[j - 1]) - (before?.0 ?? station[i]))
            i = j
        }
        var points = zip(plan, filled).map { Point3D(x: $0.x, y: $0.y, z: $1) }
        let placed = points.count
        // Weeding: between the line's own vertices, a vertex that the line passes within the tolerance of
        // without (in elevation) says nothing and goes. The line's own vertices always stay.
        if o.weed > 0 {
            var keep = own
            func split(_ a: Int, _ b: Int) {
                guard b > a + 1 else { return }
                var worst = 0.0, at = -1
                for k in (a + 1)..<b {
                    let t = (station[k] - station[a]) / max(station[b] - station[a], 1e-12)
                    let d = abs(filled[k] - (filled[a] + (filled[b] - filled[a]) * t))
                    if d > worst { worst = d; at = k }
                }
                if worst > o.weed, at >= 0 { keep[at] = true; split(a, at); split(at, b) }
            }
            var last = 0
            for k in 1..<points.count where own[k] { split(last, k); last = k }
            points = points.enumerated().filter { keep[$0.offset] }.map(\.element)
        }
        if closed, points.count > 2 { points.removeLast() }
        return Result(points: points, stations: placed, interpolated: interpolated, longestGap: longest, pointsRead: read)
    }
}
