import Foundation

/// A move in space: a 3×3 matrix (a rotation, for anything that has only been moved and turned) and an
/// offset. `p' = matrix · p + offset`. What a point cloud is given when it is registered: a turn about the
/// vertical, a tilt, a shift east, north and up.
public struct Transform3D: Codable, Hashable, Sendable {
    /// Row by row: m[0…2] is the first row.
    public var matrix: [Double]
    public var offset: Point3D

    public init(matrix: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1], offset: Point3D = Point3D(x: 0, y: 0, z: 0)) {
        precondition(matrix.count == 9, "a 3×3 matrix has nine numbers")
        self.matrix = matrix; self.offset = offset
    }

    public static let identity = Transform3D()

    public static func translation(_ v: Point3D) -> Transform3D { Transform3D(offset: v) }

    /// A plan move carried into space: elevations are left as they are.
    public init(plan t: Transform2D) {
        self.init(matrix: [t.a, t.c, 0, t.b, t.d, 0, 0, 0, 1], offset: Point3D(x: t.tx, y: t.ty, z: 0))
    }

    /// A turn of `angle` radians about the line through `point` along `axis`, counter-clockwise looking
    /// back down the axis.
    public static func rotation(angle: Double, axis: Point3D, through point: Point3D = Point3D(x: 0, y: 0, z: 0)) -> Transform3D {
        let l = (axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        guard l > 1e-15 else { return .identity }
        let x = axis.x / l, y = axis.y / l, z = axis.z / l
        let c = cos(angle), s = sin(angle), k = 1 - c
        let m = [c + x * x * k, x * y * k - z * s, x * z * k + y * s,
                 y * x * k + z * s, c + y * y * k, y * z * k - x * s,
                 z * x * k - y * s, z * y * k + x * s, c + z * z * k]
        var t = Transform3D(matrix: m)
        let q = t.apply(point)
        t.offset = Point3D(x: point.x - q.x, y: point.y - q.y, z: point.z - q.z)
        return t
    }

    /// The matrix alone, on a direction or an offset between two points.
    public func turn(_ v: Point3D) -> Point3D {
        Point3D(x: matrix[0] * v.x + matrix[1] * v.y + matrix[2] * v.z,
                y: matrix[3] * v.x + matrix[4] * v.y + matrix[5] * v.z,
                z: matrix[6] * v.x + matrix[7] * v.y + matrix[8] * v.z)
    }

    public func apply(_ p: Point3D) -> Point3D {
        let q = turn(p)
        return Point3D(x: q.x + offset.x, y: q.y + offset.y, z: q.z + offset.z)
    }

    /// This move and then another: `(next ∘ self)(p) = next(self(p))`.
    public func then(_ next: Transform3D) -> Transform3D {
        var m = [Double](repeating: 0, count: 9)
        for r in 0..<3 { for c in 0..<3 { m[r * 3 + c] = next.matrix[r * 3] * matrix[c] + next.matrix[r * 3 + 1] * matrix[3 + c] + next.matrix[r * 3 + 2] * matrix[6 + c] } }
        return Transform3D(matrix: m, offset: next.apply(offset))
    }

    public var determinant: Double {
        let m = matrix
        return m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6])
    }

    /// The move that undoes this one; nil when it flattens space.
    public var inverse: Transform3D? {
        let m = matrix, det = determinant
        guard abs(det) > 1e-14 else { return nil }
        let i = [(m[4] * m[8] - m[5] * m[7]) / det, (m[2] * m[7] - m[1] * m[8]) / det, (m[1] * m[5] - m[2] * m[4]) / det,
                 (m[5] * m[6] - m[3] * m[8]) / det, (m[0] * m[8] - m[2] * m[6]) / det, (m[2] * m[3] - m[0] * m[5]) / det,
                 (m[3] * m[7] - m[4] * m[6]) / det, (m[1] * m[6] - m[0] * m[7]) / det, (m[0] * m[4] - m[1] * m[3]) / det]
        var t = Transform3D(matrix: i)
        let q = t.turn(offset)
        t.offset = Point3D(x: -q.x, y: -q.y, z: -q.z)
        return t
    }

    /// Up stays up: plan positions do not depend on elevation, nor elevation on plan position. A level
    /// move is a plan move with a rise.
    public var isLevel: Bool {
        abs(matrix[2]) < 1e-12 && abs(matrix[5]) < 1e-12 && abs(matrix[6]) < 1e-12 && abs(matrix[7]) < 1e-12
    }

    public var isIdentity: Bool {
        zip(matrix, Transform3D.identity.matrix).allSatisfy { abs($0 - $1) < 1e-14 } && abs(offset.x) < 1e-14 && abs(offset.y) < 1e-14 && abs(offset.z) < 1e-14
    }

    /// How far, in degrees, this leans what was upright.
    public var tilt: Double {
        let up = turn(Point3D(x: 0, y: 0, z: 1))
        let l = (up.x * up.x + up.y * up.y + up.z * up.z).squareRoot()
        guard l > 1e-15 else { return 0 }
        return acos(max(-1, min(1, up.z / l))) * 180 / .pi
    }

    /// The turn about the vertical, in degrees counter-clockwise: where east ends up, in plan.
    public var heading: Double {
        let e = turn(Point3D(x: 1, y: 0, z: 0))
        return atan2(e.y, e.x) * 180 / .pi
    }

    /// The plan part of a level move (or the nearest thing to one, for a move that tilts): a turn about the
    /// vertical by `heading` and the east and north shift of `about`.
    public func planPart(about p: Point3D) -> Transform2D {
        let q = apply(p)
        let a = heading * .pi / 180
        var t = Transform2D.rotation(angle: a, about: .zero)
        let r = t.apply(p.plan)
        t.tx = q.x - r.x; t.ty = q.y - r.y
        return t
    }
}
