import Foundation

// Floor flatness (FF) and floor levelness (FL) numbers, computed the way
// ASTM E1155 (inch-pound) sets out: elevations read every 12 in. along
// straight sample lines; q = the change in slope between successive 12 in.
// steps (a 24 in. curvature), z = the elevation difference over 120 in.;
//
//     FF = 4.57 / (3·Sq + |mean q|)      FL = 12.5 / (3·Sz + |mean z|)
//
// with q and z in inches and S the sample standard deviation. The lines of a
// test section are combined two at a time, weighted by their reading counts:
//
//     F(a+b) = Fa·Fb·sqrt((ra + rb) / (rb·Fa² + ra·Fb²))
//
// Here the elevations come from a point cloud instead of a floor profiler.

public struct FloorFlatnessOptions: Codable, Hashable, Sendable {
    public enum Orientation: String, Codable, CaseIterable, Sendable {
        /// Lines parallel and perpendicular to the area's longest side.
        case alongSides = "Along and across the longest side"
        /// Lines at 45° to the longest side, both ways.
        case diagonal = "At 45° to the longest side"
    }
    /// Distance between neighbouring sample lines, drawing units.
    public var lineSpacing: Double
    /// Readings closer than this to the edge of the area are left out (E1155 keeps 2 ft clear of joints and edges).
    public var edgeClearance: Double
    public var orientation: Orientation
    /// Cloud points within this distance of a reading point give its elevation.
    public var readingRadius: Double
    /// Specified overall values the floor is checked against.
    public var specifiedFF: Double
    public var specifiedFL: Double

    public init(lineSpacing: Double, edgeClearance: Double, orientation: Orientation = .alongSides, readingRadius: Double, specifiedFF: Double = 35, specifiedFL: Double = 25) {
        self.lineSpacing = lineSpacing; self.edgeClearance = edgeClearance; self.orientation = orientation
        self.readingRadius = readingRadius; self.specifiedFF = specifiedFF; self.specifiedFL = specifiedFL
    }

    /// 4 ft between lines, 2 ft clear of the edges, readings from the points within about 1.2 in.
    public static func defaults(unit: LinearUnit) -> FloorFlatnessOptions {
        let ft = FloorFlatness.foot(in: unit)
        return FloorFlatnessOptions(lineSpacing: 4 * ft, edgeClearance: 2 * ft, readingRadius: 0.1 * ft)
    }

    /// The usual floor classes (ACI 117 / ACI 302.1R) by their specified overall FF and FL.
    public static let classes: [(name: String, ff: Double, fl: Double)] = [
        ("Conventional", 20, 15), ("Moderately flat", 25, 20), ("Flat", 35, 25), ("Very flat", 45, 35), ("Super flat", 60, 40),
    ]
    /// The minimum local value that goes with a specified overall value (three fifths of it).
    public static func minimumLocal(_ specified: Double) -> Double { specified * 0.6 }
}

/// One sample line: where it runs, the elevation read at each 12 in. step, and its F-numbers.
public struct FloorSampleLine: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Point2D
    public var end: Point2D
    /// How many readings the line has (one every foot from `start`).
    public var count: Int
    /// Elevation at each reading, drawing units; nil where the cloud has no points.
    public var elevations: [Double?]
    public var ff: Double?
    public var fl: Double?
    public var qCount: Int
    public var zCount: Int

    public init(id: UUID = UUID(), start: Point2D, end: Point2D, count: Int) {
        self.id = id; self.start = start; self.end = end; self.count = count
        elevations = Array(repeating: nil, count: count)
        qCount = 0; zCount = 0
    }

    /// Where reading `i` is.
    public func point(_ i: Int) -> Point2D {
        guard count > 1 else { return start }
        let t = Double(i) / Double(count - 1)
        return Point2D(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
    }

    public var length: Double { start.distance(to: end) }
    public var missing: Int { elevations.filter { $0 == nil }.count }
}

public struct FloorFlatnessReport: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var created: Date
    public var cloudName: String
    public var unit: LinearUnit
    public var polygon: [Point2D]
    /// Area of the test section, drawing units squared.
    public var area: Double
    public var options: FloorFlatnessOptions
    public var lines: [FloorSampleLine]
    /// The section's composite numbers.
    public var ff: Double?
    public var fl: Double?
    public var qCount: Int
    public var zCount: Int
    /// The fewest z readings E1155 asks of a section this size.
    public var minimumReadings: Int
    public var warnings: [String]

    public init(id: UUID = UUID(), name: String, created: Date = Date(), cloudName: String, unit: LinearUnit, polygon: [Point2D], options: FloorFlatnessOptions) {
        self.id = id; self.name = name; self.created = created; self.cloudName = cloudName; self.unit = unit
        self.polygon = polygon; self.options = options
        area = abs(FloorFlatness.signedArea(polygon))
        lines = []; qCount = 0; zCount = 0; minimumReadings = 0; warnings = []
    }

    public var areaSquareFeet: Double { let ft = FloorFlatness.foot(in: unit); return area / (ft * ft) }
    public var passesFF: Bool? { ff.map { $0 >= options.specifiedFF } }
    public var passesFL: Bool? { fl.map { $0 >= options.specifiedFL } }
    /// The lowest line values: where the floor is worst.
    public var lowestLineFF: Double? { lines.compactMap(\.ff).min() }
    public var lowestLineFL: Double? { lines.compactMap(\.fl).min() }
    /// The spread of the elevations read, drawing units.
    public var elevationRange: ClosedRange<Double>? {
        let z = lines.flatMap { $0.elevations.compactMap { $0 } }
        guard let lo = z.min(), let hi = z.max() else { return nil }
        return lo...hi
    }

    /// The report as CSV: a summary, the lines, then every reading.
    public func csv() -> String {
        func f(_ v: Double?, _ d: Int = 1) -> String { v.map { String(format: "%.\(d)f", $0) } ?? "" }
        var out = ["Floor flatness and levelness (ASTM E1155 computation from a point cloud)", "Name,\(name)", "Point cloud,\(cloudName)",
                   "Area (sq ft),\(f(areaSquareFeet, 0))", "FF,\(f(ff))", "FL,\(f(fl))", "Specified FF,\(f(options.specifiedFF, 0))", "Specified FL,\(f(options.specifiedFL, 0))",
                   "q readings,\(qCount)", "z readings,\(zCount)", "Minimum z readings,\(minimumReadings)"]
        for w in warnings { out.append("Note,\"\(w.replacingOccurrences(of: "\"", with: "'"))\"") }
        out.append("")
        out.append("Line,Start E,Start N,End E,End N,Length (\(unit.abbreviation)),Readings,Missing,FF,FL")
        for (i, l) in lines.enumerated() {
            out.append("\(i + 1),\(f(l.start.x, 3)),\(f(l.start.y, 3)),\(f(l.end.x, 3)),\(f(l.end.y, 3)),\(f(l.length, 2)),\(l.count),\(l.missing),\(f(l.ff)),\(f(l.fl))")
        }
        out.append("")
        out.append("Line,Reading,E,N,Elevation (\(unit.abbreviation))")
        for (i, l) in lines.enumerated() {
            for j in 0..<l.count { let p = l.point(j); out.append("\(i + 1),\(j),\(f(p.x, 3)),\(f(p.y, 3)),\(f(l.elevations[j], 4))") }
        }
        return out.joined(separator: "\n") + "\n"
    }
}

public enum FloorFlatness {
    /// One foot in a drawing unit.
    public static func foot(in unit: LinearUnit) -> Double { 0.3048 / unit.metersPerUnit }
    /// Inches in one drawing unit.
    public static func inches(per unit: LinearUnit) -> Double { unit.metersPerUnit / 0.0254 }

    static func signedArea(_ p: [Point2D]) -> Double {
        guard p.count >= 3 else { return 0 }
        var a = 0.0
        for i in p.indices { let q = p[(i + 1) % p.count]; a += p[i].x * q.y - q.x * p[i].y }
        return a / 2
    }

    static func contains(_ poly: [Point2D], _ p: Point2D) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    static func distanceToBoundary(_ poly: [Point2D], _ p: Point2D) -> Double {
        var best = Double.infinity
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let dx = b.x - a.x, dy = b.y - a.y
            let l2 = dx * dx + dy * dy
            let t = l2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0
            best = min(best, hypot(p.x - (a.x + dx * t), p.y - (a.y + dy * t)))
        }
        return best
    }

    // MARK: F-numbers

    /// q values (the 24 in. curvatures) and z values (the 120 in. elevation
    /// differences) of a run of readings 12 in. apart, in the unit of the
    /// elevations. Gaps (nil) break the run: no value spans one.
    public static func differences(_ h: [Double?]) -> (q: [Double], z: [Double]) {
        var q: [Double] = [], z: [Double] = []
        for i in h.indices {
            if i >= 2, let a = h[i], let b = h[i - 1], let c = h[i - 2] { q.append(a - 2 * b + c) }
            if i >= 10, let a = h[i], let b = h[i - 10], !h[(i - 10)...i].contains(where: { $0 == nil }) { z.append(a - b) }
        }
        return (q, z)
    }

    static func meanAndDeviation(_ v: [Double]) -> (mean: Double, s: Double)? {
        guard v.count >= 2 else { return nil }
        let m = v.reduce(0, +) / Double(v.count)
        let s = (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1)).squareRoot()
        return (m, s)
    }

    /// FF from q values in inches. A floor with no curvature at all has no finite number: it is capped at 999.
    public static func ff(q: [Double]) -> Double? {
        guard let (m, s) = meanAndDeviation(q) else { return nil }
        let d = 3 * s + abs(m)
        return d > 4.57 / 999 ? 4.57 / d : 999
    }

    /// FL from z values in inches.
    public static func fl(z: [Double]) -> Double? {
        guard let (m, s) = meanAndDeviation(z) else { return nil }
        let d = 3 * s + abs(m)
        return d > 12.5 / 999 ? 12.5 / d : 999
    }

    /// The composite of several lines' numbers, each weighted by how many readings it rests on.
    public static func combine(_ parts: [(f: Double, n: Int)]) -> Double? {
        var acc: (f: Double, n: Int)?
        for p in parts where p.n > 0 && p.f > 0 {
            guard let a = acc else { acc = p; continue }
            let ra = Double(a.n), rb = Double(p.n)
            acc = (a.f * p.f * ((ra + rb) / (rb * a.f * a.f + ra * p.f * p.f)).squareRoot(), a.n + p.n)
        }
        return acc?.f
    }

    /// The fewest z readings E1155 asks of a test section: 2·√A up to 1600 sq ft, A/30 beyond.
    public static func minimumReadings(areaSquareFeet a: Double) -> Int {
        Int((a <= 1600 ? 2 * a.squareRoot() : a / 30).rounded(.up))
    }

    /// A reading's elevation from the cloud points around it: the middle of
    /// those within `band` of the lowest (the 2nd percentile, so a stray low
    /// point does not set it), which leaves out furniture, walls and a
    /// ceiling over the same spot. Nil with fewer than three points.
    public static func reading(_ zs: [Double], band: Double) -> Double? {
        guard zs.count >= 3 else { return nil }
        let sorted = zs.sorted()
        let low = sorted[Int((Double(sorted.count - 1) * 0.02).rounded())]
        let kept = sorted.filter { $0 <= low + band }
        guard kept.count >= 3 else { return nil }
        return kept[kept.count / 2]
    }

    // MARK: Layout

    /// Sample lines over an area: two sets at right angles, a line spacing
    /// apart, each a run of readings 12 in. apart that stays inside the area
    /// and clear of its edge. Runs shorter than 11 ft (12 readings) are left
    /// out, since they give no z value.
    public static func layout(polygon: [Point2D], unit: LinearUnit, options o: FloorFlatnessOptions) -> [FloorSampleLine] {
        guard polygon.count >= 3 else { return [] }
        let step = foot(in: unit)
        // The longest side sets the direction.
        var base = 0.0, longest = -1.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let l = a.distance(to: b)
            if l > longest { longest = l; base = atan2(b.y - a.y, b.x - a.x) }
        }
        if o.orientation == .diagonal { base += .pi / 4 }
        let cx = polygon.map(\.x).reduce(0, +) / Double(polygon.count), cy = polygon.map(\.y).reduce(0, +) / Double(polygon.count)
        var lines: [FloorSampleLine] = []
        for turn in [0.0, .pi / 2] {
            let ux = cos(base + turn), uy = sin(base + turn)   // along the lines
            let vx = -uy, vy = ux                               // across them
            // The area in line coordinates (s along, t across), about its centroid.
            let st = polygon.map { p in ((p.x - cx) * ux + (p.y - cy) * uy, (p.x - cx) * vx + (p.y - cy) * vy) }
            guard let s0 = st.map(\.0).min(), let s1 = st.map(\.0).max(), let t0 = st.map(\.1).min(), let t1 = st.map(\.1).max() else { continue }
            let spacing = max(o.lineSpacing, step)
            // Lines are centred across the area so the margins are even.
            let span = t1 - t0 - 2 * o.edgeClearance
            guard span >= 0 else { continue }
            let n = Int((span / spacing).rounded(.down))
            let first = t0 + o.edgeClearance + (span - Double(n) * spacing) / 2
            for k in 0...n {
                let t = first + Double(k) * spacing
                var run: [Point2D] = []
                func close() {
                    if run.count >= 12, let a = run.first, let b = run.last { lines.append(FloorSampleLine(start: a, end: b, count: run.count)) }
                    run = []
                }
                var s = s0
                while s <= s1 + 1e-9 {
                    let p = Point2D(x: cx + ux * s + vx * t, y: cy + uy * s + vy * t)
                    if contains(polygon, p), distanceToBoundary(polygon, p) >= o.edgeClearance - 1e-9 { run.append(p) } else { close() }
                    s += step
                }
                close()
            }
        }
        return lines
    }

    // MARK: Report

    /// Works out the F-numbers of lines whose elevations have been read, and the section's composite.
    public static func report(name: String, cloudName: String, polygon: [Point2D], unit: LinearUnit, options: FloorFlatnessOptions, lines read: [FloorSampleLine]) -> FloorFlatnessReport {
        var r = FloorFlatnessReport(name: name, cloudName: cloudName, unit: unit, polygon: polygon, options: options)
        let toInches = inches(per: unit)
        var ffParts: [(f: Double, n: Int)] = [], flParts: [(f: Double, n: Int)] = []
        var missing = 0, total = 0
        for var l in read {
            let (q, z) = differences(l.elevations.map { $0.map { $0 * toInches } })
            l.qCount = q.count; l.zCount = z.count
            l.ff = ff(q: q); l.fl = fl(z: z)
            if let f = l.ff { ffParts.append((f, q.count)) }
            if let f = l.fl { flParts.append((f, z.count)) }
            missing += l.missing; total += l.count
            r.lines.append(l)
        }
        r.ff = combine(ffParts); r.fl = combine(flParts)
        r.qCount = ffParts.reduce(0) { $0 + $1.n }; r.zCount = flParts.reduce(0) { $0 + $1.n }
        r.minimumReadings = minimumReadings(areaSquareFeet: r.areaSquareFeet)
        if r.lines.isEmpty { r.warnings.append("No sample line of 11 ft or more fits in the area with these settings.") }
        if r.areaSquareFeet < 320 { r.warnings.append(String(format: "The area is %.0f sq ft; E1155 asks for a test section of at least 320 sq ft.", r.areaSquareFeet)) }
        if !r.lines.isEmpty, r.zCount < r.minimumReadings { r.warnings.append("\(r.zCount) z readings; E1155 asks for at least \(r.minimumReadings) in a section this size. Put the lines closer together.") }
        if total > 0, missing > 0 { r.warnings.append("\(missing) of \(total) readings found no cloud points (\(Int((Double(missing) / Double(total) * 100).rounded())) %); values that would span a gap are left out.") }
        return r
    }
}
