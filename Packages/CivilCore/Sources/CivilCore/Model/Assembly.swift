import Foundation

/// Which side of the baseline a subassembly builds toward.
public enum AssemblySide: String, Codable, CaseIterable, Sendable {
    case left = "Left"
    case right = "Right"

    /// Sign applied to offsets: left is negative, as in Civil 3D station/offset.
    public var sign: Double { self == .left ? -1 : 1 }
}

/// A simplified subassembly. Civil 3D ships hundreds of parametric .NET
/// subassemblies (`C3DStockSubassemblies.dll`); these six cover the stock
/// "Basic" and "Rural" assembly templates: LaneSuperelevationAOR,
/// ShoulderExtendAll, UrbanCurbGutterGeneral, UrbanSidewalk, Ditch and
/// DaylightGeneral. Field meaning depends on `kind`, see `parameterLabels`.
public struct Subassembly: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case lane = "Lane"
        case shoulder = "Shoulder"
        case curbAndGutter = "Curb and Gutter"
        case sidewalk = "Sidewalk"
        case ditch = "Ditch"
        case daylight = "Daylight"
    }

    public var id: UUID
    public var kind: Kind
    public var side: AssemblySide
    /// Lane/shoulder/sidewalk: width. Curb: curb (top) width. Ditch: bottom width. Daylight: maximum width searched.
    public var width: Double
    /// Lane/shoulder/sidewalk: cross slope in percent (negative = falling away from the baseline). Curb: gutter slope. Ditch/daylight: unused.
    public var slope: Double
    /// Lane/shoulder: pavement depth. Sidewalk: slab depth. Curb: curb height. Ditch: ditch depth.
    public var depth: Double
    /// Daylight/ditch: cut slope as H:V ratio (3 = 3:1).
    public var cutSlope: Double
    /// Daylight: fill slope as H:V ratio.
    public var fillSlope: Double
    /// Curb: gutter width. Sidewalk: buffer width on each side.
    public var buffer: Double

    public init(id: UUID = UUID(), kind: Kind, side: AssemblySide, width: Double = 3.5, slope: Double = -2, depth: Double = 0.3, cutSlope: Double = 3, fillSlope: Double = 3, buffer: Double = 0.5) {
        self.id = id
        self.kind = kind
        self.side = side
        self.width = width
        self.slope = slope
        self.depth = depth
        self.cutSlope = cutSlope
        self.fillSlope = fillSlope
        self.buffer = buffer
    }

    /// Stock defaults per kind; `metric` scales the dimensions.
    public static func stock(_ kind: Kind, side: AssemblySide, metric: Bool) -> Subassembly {
        let m = metric ? 1.0 : 3.28084
        switch kind {
        case .lane: return Subassembly(kind: kind, side: side, width: 3.5 * m, slope: -2, depth: 0.3 * m, buffer: 0)
        case .shoulder: return Subassembly(kind: kind, side: side, width: 2.0 * m, slope: -4, depth: 0.3 * m, buffer: 0)
        case .curbAndGutter: return Subassembly(kind: kind, side: side, width: 0.15 * m, slope: -8, depth: 0.15 * m, buffer: 0.45 * m)
        case .sidewalk: return Subassembly(kind: kind, side: side, width: 1.5 * m, slope: 2, depth: 0.1 * m, buffer: 0.5 * m)
        case .ditch: return Subassembly(kind: kind, side: side, width: 0.6 * m, slope: 0, depth: 0.5 * m, cutSlope: 3, buffer: 0)
        case .daylight: return Subassembly(kind: kind, side: side, width: 50 * m, slope: 0, depth: 0, cutSlope: 3, fillSlope: 3, buffer: 0)
        }
    }

    /// Editable parameters for this kind, in Civil 3D's property-palette wording.
    public var parameterLabels: [(label: String, keyPath: WritableKeyPath<Subassembly, Double>)] {
        switch kind {
        case .lane: return [("Width", \.width), ("Slope (%)", \.slope), ("Pave depth", \.depth)]
        case .shoulder: return [("Width", \.width), ("Slope (%)", \.slope), ("Depth", \.depth)]
        case .curbAndGutter: return [("Gutter width", \.buffer), ("Gutter slope (%)", \.slope), ("Curb height", \.depth), ("Curb width", \.width)]
        case .sidewalk: return [("Buffer width", \.buffer), ("Sidewalk width", \.width), ("Slope (%)", \.slope), ("Depth", \.depth)]
        case .ditch: return [("Foreslope (H:V)", \.cutSlope), ("Depth", \.depth), ("Bottom width", \.width)]
        case .daylight: return [("Cut slope (H:V)", \.cutSlope), ("Fill slope (H:V)", \.fillSlope), ("Max width", \.width)]
        }
    }
}

/// Mirrors `Assembly`: a baseline point with subassemblies attached outward on
/// each side. The section it produces at a station is computed by
/// `AssemblyEvaluator`.
public struct Assembly: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var left: [Subassembly]
    public var right: [Subassembly]

    public init(id: UUID = UUID(), name: String, description: String = "", left: [Subassembly] = [], right: [Subassembly] = []) {
        self.id = id
        self.name = name
        self.description = description
        self.left = left
        self.right = right
    }

    public enum Template: String, CaseIterable, Sendable {
        case basicRoad = "Basic Road (lanes, curb, sidewalk, daylight)"
        case ruralRoad = "Rural Road (lanes, shoulders, ditch, daylight)"
        case laneOnly = "Lanes with daylight"
        case empty = "Empty"
    }

    public static func fromTemplate(_ t: Template, name: String, metric: Bool) -> Assembly {
        func side(_ s: AssemblySide) -> [Subassembly] {
            switch t {
            case .basicRoad:
                return [.stock(.lane, side: s, metric: metric), .stock(.curbAndGutter, side: s, metric: metric), .stock(.sidewalk, side: s, metric: metric), .stock(.daylight, side: s, metric: metric)]
            case .ruralRoad:
                return [.stock(.lane, side: s, metric: metric), .stock(.shoulder, side: s, metric: metric), .stock(.ditch, side: s, metric: metric), .stock(.daylight, side: s, metric: metric)]
            case .laneOnly:
                return [.stock(.lane, side: s, metric: metric), .stock(.daylight, side: s, metric: metric)]
            case .empty:
                return []
            }
        }
        return Assembly(name: name, description: t.rawValue, left: side(.left), right: side(.right))
    }

    public var subassemblies: [Subassembly] { left + right }

    public mutating func update(_ sub: Subassembly) {
        if let i = left.firstIndex(where: { $0.id == sub.id }) { left[i] = sub }
        if let i = right.firstIndex(where: { $0.id == sub.id }) { right[i] = sub }
    }

    public mutating func remove(_ id: UUID) {
        left.removeAll { $0.id == id }
        right.removeAll { $0.id == id }
    }
}

// MARK: - Section geometry

/// A point of an evaluated assembly section. Offsets are signed (left
/// negative); elevations are absolute.
public struct AssemblyPoint: Hashable, Sendable {
    public var offset: Double
    public var elevation: Double
    /// Point codes, e.g. "Crown", "ETW", "Flange", "Back_Curb", "Daylight".
    public var codes: [String]

    public init(offset: Double, elevation: Double, codes: [String]) {
        self.offset = offset; self.elevation = elevation; self.codes = codes
    }
}

/// A link between two points of a section, with link codes ("Top", "Datum", "Pave", ...).
public struct AssemblyLink: Hashable, Sendable {
    public var from: Int
    public var to: Int
    public var codes: [String]

    public init(from: Int, to: Int, codes: [String]) { self.from = from; self.to = to; self.codes = codes }
}

/// A closed shape (material area) of a section.
public struct AssemblyShape: Hashable, Sendable {
    public var pointIndices: [Int]
    public var code: String

    public init(pointIndices: [Int], code: String) { self.pointIndices = pointIndices; self.code = code }
}

public struct AssemblySection: Sendable {
    public var points: [AssemblyPoint] = []
    public var links: [AssemblyLink] = []
    public var shapes: [AssemblyShape] = []
    public var warnings: [String] = []

    public init() {}

    /// Points carrying `code`, left to right.
    public func points(withCode code: String) -> [AssemblyPoint] {
        points.filter { $0.codes.contains(code) }.sorted { $0.offset < $1.offset }
    }

    /// The polyline formed by links carrying `code`, left to right, merged by offset.
    public func polyline(linkCode code: String) -> [AssemblyPoint] {
        var pts: [AssemblyPoint] = []
        for l in links where l.codes.contains(code) {
            pts.append(points[l.from]); pts.append(points[l.to])
        }
        pts.sort { $0.offset < $1.offset }
        var out: [AssemblyPoint] = []
        for p in pts {
            if let last = out.last, abs(last.offset - p.offset) < 1e-9 && abs(last.elevation - p.elevation) < 1e-9 { continue }
            out.append(p)
        }
        return out
    }

    public var offsetRange: ClosedRange<Double>? {
        guard let lo = points.map(\.offset).min(), let hi = points.map(\.offset).max() else { return nil }
        return lo...hi
    }

    public var elevationRange: ClosedRange<Double>? {
        guard let lo = points.map(\.elevation).min(), let hi = points.map(\.elevation).max() else { return nil }
        return lo...hi
    }
}

/// Builds the section for an assembly at a baseline elevation, daylighting to a
/// target surface given as an offset → elevation function.
public enum AssemblyEvaluator {
    public static func evaluate(_ assembly: Assembly, baselineElevation z0: Double, target: ((Double) -> Double?)?) -> AssemblySection {
        var sec = AssemblySection()
        sec.points.append(AssemblyPoint(offset: 0, elevation: z0, codes: ["Crown"]))
        for side in [AssemblySide.left, .right] {
            let subs = side == .left ? assembly.left : assembly.right
            var attach = 0  // index of the current attachment point
            var attachDatum: Int? = nil
            for sub in subs {
                let r = build(sub, attach: attach, attachDatum: attachDatum, into: &sec, target: target)
                attach = r.attach
                attachDatum = r.datum
            }
        }
        return sec
    }

    private static func add(_ sec: inout AssemblySection, _ offset: Double, _ z: Double, _ codes: [String]) -> Int {
        sec.points.append(AssemblyPoint(offset: offset, elevation: z, codes: codes))
        return sec.points.count - 1
    }

    private static func link(_ sec: inout AssemblySection, _ a: Int, _ b: Int, _ codes: [String]) {
        sec.links.append(AssemblyLink(from: a, to: b, codes: codes))
    }

    /// Returns the next attachment indices (top point, datum point beneath it).
    private static func build(_ sub: Subassembly, attach: Int, attachDatum: Int?, into sec: inout AssemblySection, target: ((Double) -> Double?)?) -> (attach: Int, datum: Int?) {
        let s = sub.side.sign
        let a = sec.points[attach]
        switch sub.kind {
        case .lane, .shoulder:
            let isLane = sub.kind == .lane
            let w = max(sub.width, 0)
            let z1 = a.elevation + w * sub.slope / 100
            let p1 = add(&sec, a.offset + s * w, z1, [isLane ? "ETW" : "EPS"])
            let shapeCode = isLane ? "Pave" : "Shoulder"
            link(&sec, attach, p1, ["Top", shapeCode])
            let d0 = attachDatum ?? add(&sec, a.offset, a.elevation - sub.depth, [isLane ? "Crown_Datum" : "ETW_Datum"])
            let d1 = add(&sec, a.offset + s * w, z1 - sub.depth, [isLane ? "ETW_Datum" : "EPS_Datum"])
            link(&sec, d0, d1, ["Datum", shapeCode])
            if attachDatum == nil { link(&sec, attach, d0, [shapeCode]) }
            link(&sec, p1, d1, [shapeCode])
            sec.shapes.append(AssemblyShape(pointIndices: [attach, p1, d1, d0], code: shapeCode))
            return (p1, d1)

        case .curbAndGutter:
            let gw = max(sub.buffer, 0), cw = max(sub.width, 0), h = max(sub.depth, 0)
            let flowZ = a.elevation + gw * sub.slope / 100
            let flow = add(&sec, a.offset + s * gw, flowZ, ["Flowline_Gutter"])
            let top = add(&sec, a.offset + s * gw, flowZ + h, ["Top_Curb"])
            let back = add(&sec, a.offset + s * (gw + cw), flowZ + h, ["Back_Curb"])
            link(&sec, attach, flow, ["Top", "Curb"])
            link(&sec, flow, top, ["Top", "Curb"])
            link(&sec, top, back, ["Top", "Curb"])
            let sub0 = max(h, sub.depth) + gw * 0.3  // subbase thickness under the gutter/curb
            let d0 = attachDatum ?? add(&sec, a.offset, a.elevation - sub0, ["Flange_Datum"])
            let d1 = add(&sec, a.offset + s * (gw + cw), flowZ - sub0 * 0.5, ["Back_Curb_Datum"])
            link(&sec, d0, d1, ["Datum", "Curb"])
            link(&sec, back, d1, ["Curb"])
            if attachDatum == nil { link(&sec, attach, d0, ["Curb"]) }
            sec.shapes.append(AssemblyShape(pointIndices: [attach, flow, top, back, d1, d0], code: "Curb"))
            // Attach for the next subassembly: back of curb, its datum directly under it.
            return (back, d1)

        case .sidewalk:
            let b = max(sub.buffer, 0), w = max(sub.width, 0)
            var cur = attach
            var curZ = a.elevation, curOff = a.offset
            var tops: [Int] = [attach]
            for (len, code) in [(b, "Sidewalk_In"), (w, "Sidewalk_Out"), (b, "Daylight_Attach")] {
                curZ += len * sub.slope / 100; curOff += s * len
                let p = add(&sec, curOff, curZ, [code])
                link(&sec, cur, p, ["Top", "Sidewalk"])
                tops.append(p); cur = p
            }
            // Slab under the sidewalk only (buffers are grass).
            let d0 = add(&sec, sec.points[tops[1]].offset, sec.points[tops[1]].elevation - sub.depth, ["Sidewalk_In_Datum"])
            let d1 = add(&sec, sec.points[tops[2]].offset, sec.points[tops[2]].elevation - sub.depth, ["Sidewalk_Out_Datum"])
            // Datum follows the top through the buffers and under the slab.
            let dStart = attachDatum ?? attach
            link(&sec, dStart, d0, ["Datum", "Sidewalk"])
            link(&sec, d0, d1, ["Datum", "Sidewalk"])
            link(&sec, d1, cur, ["Datum", "Sidewalk"])
            sec.shapes.append(AssemblyShape(pointIndices: [tops[1], tops[2], d1, d0], code: "Sidewalk"))
            return (cur, nil)

        case .ditch:
            let d = max(sub.depth, 0), ratio = max(sub.cutSlope, 0.1), bw = max(sub.width, 0)
            let inOff = a.offset + s * d * ratio
            let pIn = add(&sec, inOff, a.elevation - d, ["Ditch_In"])
            let pOut = add(&sec, inOff + s * bw, a.elevation - d, ["Ditch_Out"])
            let dStart = attachDatum ?? attach
            link(&sec, attach, pIn, ["Top", "Ditch"])
            link(&sec, pIn, pOut, ["Top", "Datum", "Ditch"])
            link(&sec, dStart, pIn, ["Datum", "Ditch"])
            return (pOut, nil)

        case .daylight:
            let maxW = max(sub.width, 1)
            let cutR = max(sub.cutSlope, 0.05), fillR = max(sub.fillSlope, 0.05)
            let dStart = attachDatum ?? attach
            guard let target, let zt0 = target(a.offset) else {
                // No target surface: daylight horizontally for a token width so the section closes.
                let p = add(&sec, a.offset + s * min(maxW, 2), a.elevation, ["Daylight", "Daylight_Fail"])
                link(&sec, attach, p, ["Top", "Daylight"])
                link(&sec, dStart, p, ["Datum", "Daylight"])
                sec.warnings.append("Daylight: no target surface at offset \(String(format: "%.2f", a.offset)).")
                return (p, nil)
            }
            let fill = a.elevation > zt0
            let ratio = fill ? fillR : cutR
            // f(d) = slope line elevation - target elevation; find the first zero.
            func f(_ d: Double) -> Double? {
                guard let zt = target(a.offset + s * d) else { return nil }
                let zl = a.elevation + (fill ? -d / ratio : d / ratio)
                return zl - zt
            }
            var found: Double? = nil
            var prev = 0.0, prevF = a.elevation - zt0
            let step = max(maxW / 200, 0.1)
            var d = step
            var lastValid = 0.0
            while d <= maxW + 1e-9 {
                guard let fd = f(d) else { break }
                lastValid = d
                if (fill && fd <= 0) || (!fill && fd >= 0) {
                    // Bisection refine.
                    var lo = prev, hi = d, flo = prevF
                    for _ in 0..<30 {
                        let mid = (lo + hi) / 2
                        guard let fm = f(mid) else { break }
                        if (fm <= 0) == (flo <= 0) { lo = mid; flo = fm } else { hi = mid }
                    }
                    found = (lo + hi) / 2
                    break
                }
                prev = d; prevF = fd; d += step
            }
            if let dd = found, let zt = target(a.offset + s * dd) {
                let p = add(&sec, a.offset + s * dd, zt, ["Daylight", fill ? "Daylight_Fill" : "Daylight_Cut"])
                link(&sec, attach, p, ["Top", "Daylight"])
                link(&sec, dStart, p, ["Datum", "Daylight"])
                return (p, nil)
            } else {
                let dd = lastValid > 0 ? lastValid : min(maxW, 2)
                let z = a.elevation + (fill ? -dd / ratio : dd / ratio)
                let p = add(&sec, a.offset + s * dd, z, ["Daylight", "Daylight_Fail"])
                link(&sec, attach, p, ["Top", "Daylight"])
                link(&sec, dStart, p, ["Datum", "Daylight"])
                sec.warnings.append("Daylight did not intersect the target within \(String(format: "%.1f", maxW)) at offset \(String(format: "%.2f", a.offset)).")
                return (p, nil)
            }
        }
    }
}
