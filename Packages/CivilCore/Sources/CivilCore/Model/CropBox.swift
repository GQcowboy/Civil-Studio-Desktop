import Foundation

/// A crop box: an upright box, turned about the vertical, that keeps the part of a point cloud inside it
/// (or, inverted, takes that part away). It is edited by its grips: one on each side and each corner to
/// resize it against the opposite side, one on its top and one on its bottom, one in the middle to move
/// it and one off a side to turn it.
public struct CropBox: Codable, Hashable, Sendable {
    /// The middle of the box.
    public var center: Point3D
    /// Its size along its own x (before turning: east), its own y, and up.
    public var length: Double
    public var width: Double
    public var height: Double
    /// Radians counter-clockwise from east.
    public var rotation: Double

    public init(center: Point3D, length: Double, width: Double, height: Double, rotation: Double = 0) {
        self.center = center; self.length = abs(length); self.width = abs(width); self.height = abs(height); self.rotation = rotation
    }

    /// The box that just holds a plan rectangle between two elevations.
    public init(around b: Bounds2D, z: ClosedRange<Double>) {
        self.init(center: Point3D(x: b.center.x, y: b.center.y, z: (z.lowerBound + z.upperBound) / 2), length: b.width, width: b.height, height: z.upperBound - z.lowerBound)
    }

    public enum Handle: Hashable, Sendable {
        case move
        case rotate
        /// 0: the side its own x points at, then counter-clockwise: +y, −x, −y.
        case side(Int)
        /// 0: the corner between sides 0 and 1, then counter-clockwise.
        case corner(Int)
        case top
        case bottom
    }

    public static let handles: [Handle] = [.move, .rotate, .side(0), .side(1), .side(2), .side(3), .corner(0), .corner(1), .corner(2), .corner(3), .top, .bottom]

    public var axisX: Vector2D { Vector2D(dx: cos(rotation), dy: sin(rotation)) }
    public var axisY: Vector2D { Vector2D(dx: -sin(rotation), dy: cos(rotation)) }
    public var top: Double { center.z + height / 2 }
    public var bottom: Double { center.z - height / 2 }

    /// A point of the box's own plan (x along its length, y along its width, from its middle) in the drawing.
    public func plan(_ x: Double, _ y: Double) -> Point2D {
        Point2D(x: center.x + axisX.dx * x + axisY.dx * y, y: center.y + axisX.dy * x + axisY.dy * y)
    }

    /// A drawing point in the box's own plan.
    public func local(_ p: Point2D) -> (x: Double, y: Double) {
        let dx = p.x - center.x, dy = p.y - center.y
        return (dx * axisX.dx + dy * axisX.dy, dx * axisY.dx + dy * axisY.dy)
    }

    /// The four plan corners, counter-clockwise from the one between sides 0 and 1.
    public var corners: [Point2D] {
        let l = length / 2, w = width / 2
        return [plan(l, w), plan(-l, w), plan(-l, -w), plan(l, -w)]
    }

    public func contains(_ p: Point3D) -> Bool {
        let q = local(p.plan)
        return abs(q.x) <= length / 2 + 1e-9 && abs(q.y) <= width / 2 + 1e-9 && p.z >= bottom - 1e-9 && p.z <= top + 1e-9
    }

    /// The box as a volume the cloud's crops, its export and the renderer all understand.
    public var volume: PointCloudVolume { .box(self) }

    /// Where a grip is. Side and corner grips are at mid height; the turn grip stands off side 0 by `arm`.
    public func position(of h: Handle, arm: Double = 0) -> Point3D {
        let l = length / 2, w = width / 2
        func at(_ p: Point2D, _ z: Double) -> Point3D { Point3D(x: p.x, y: p.y, z: z) }
        switch h {
        case .move: return center
        case .rotate: return at(plan(l + arm, 0), center.z)
        case .side(let i): return at([plan(l, 0), plan(0, w), plan(-l, 0), plan(0, -w)][((i % 4) + 4) % 4], center.z)
        case .corner(let i): return at(corners[((i % 4) + 4) % 4], center.z)
        case .top: return at(center.plan, top)
        case .bottom: return at(center.plan, bottom)
        }
    }

    /// The box with a grip dragged to a point. A side or a corner moves against the opposite side or
    /// corner, which stays where it is; top and bottom likewise; nothing is dragged thinner than `minimum`.
    public func dragging(_ h: Handle, to p: Point3D, minimum: Double = 1e-3) -> CropBox {
        var b = self
        let q = local(p.plan)
        /// One of the box's own axes resized: the `positive` side goes to `value`, the other side is held.
        /// Gives the new size and how far the middle moves along that axis.
        func resized(_ size: Double, positive: Bool, to value: Double) -> (size: Double, shift: Double) {
            let held = positive ? -size / 2 : size / 2
            let moved = positive ? max(value, held + minimum) : min(value, held - minimum)
            return (abs(moved - held), (held + moved) / 2)
        }
        func alongX(positive: Bool) { let r = resized(length, positive: positive, to: q.x); b.length = r.size; b.center.x += axisX.dx * r.shift; b.center.y += axisX.dy * r.shift }
        func alongY(positive: Bool) { let r = resized(width, positive: positive, to: q.y); b.width = r.size; b.center.x += axisY.dx * r.shift; b.center.y += axisY.dy * r.shift }
        switch h {
        case .move:
            b.center.x = p.x; b.center.y = p.y
        case .rotate:
            let d = p.plan - center.plan
            if d.length > 1e-12 { b.rotation = d.angle }
        case .side(let i):
            switch ((i % 4) + 4) % 4 {
            case 0: alongX(positive: true)
            case 1: alongY(positive: true)
            case 2: alongX(positive: false)
            default: alongY(positive: false)
            }
        case .corner(let i):
            let k = ((i % 4) + 4) % 4
            alongX(positive: k == 0 || k == 3)
            alongY(positive: k == 0 || k == 1)
        case .top:
            let z = max(p.z, bottom + minimum)
            b.height = z - bottom; b.center.z = (z + bottom) / 2
        case .bottom:
            let z = min(p.z, top - minimum)
            b.height = top - z; b.center.z = (top + z) / 2
        }
        return b
    }

    /// The box carried along by a level move of its cloud; nil for a move that tilts (an upright box cannot follow).
    public func moved(by t: Transform3D) -> CropBox? {
        guard t.isLevel else { return nil }
        var b = self
        b.center = t.apply(center)
        b.rotation = rotation + t.heading * .pi / 180
        return b
    }
}

extension PointCloudVolume {
    /// An upright box turned about the vertical: six planes.
    public static func box(_ b: CropBox) -> PointCloudVolume {
        let ax = b.axisX, ay = b.axisY
        let sides: [(Vector2D, Double)] = [(ax, b.length / 2), (ay, b.width / 2), (Vector2D(dx: -ax.dx, dy: -ax.dy), b.length / 2), (Vector2D(dx: -ay.dx, dy: -ay.dy), b.width / 2)]
        var planes: [HalfSpace] = sides.map { n, reach in
            HalfSpace(normal: Point3D(x: n.dx, y: n.dy, z: 0), offset: n.dx * b.center.x + n.dy * b.center.y + reach)
        }
        planes.append(HalfSpace(normal: Point3D(x: 0, y: 0, z: 1), offset: b.top))
        planes.append(HalfSpace(normal: Point3D(x: 0, y: 0, z: -1), offset: -b.bottom))
        return PointCloudVolume(pieces: [Piece(planes: planes, footprint: b.corners)])
    }
}
