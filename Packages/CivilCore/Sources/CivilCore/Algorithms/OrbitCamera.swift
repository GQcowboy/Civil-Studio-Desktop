import Foundation
import simd

/// The 3D view's camera as plain numbers: where the eye is and which way it looks. Moving it is always
/// about a point of the model (the one under the cursor), never about a fixed target, so a zoom ends at
/// what was pointed at and an orbit turns about what was grabbed.
///
/// Scene axes: x east, y up, z south. `yaw` turns about the vertical and `pitch` is the height above the
/// horizon of the direction from the model to the eye, as the sheets store a 3D view's angles.
public struct OrbitCamera: Equatable, Sendable {
    public var eye: SIMD3<Double>
    public var yaw: Double
    public var pitch: Double

    /// The steepest the view looks up or down: just short of straight, so "up" stays defined.
    public static let pitchLimit = Double.pi / 2 - 0.02

    public init(eye: SIMD3<Double>, yaw: Double, pitch: Double) {
        self.eye = eye
        self.yaw = yaw
        self.pitch = max(-Self.pitchLimit, min(Self.pitchLimit, pitch))
    }

    /// The camera that looks at `target` from `distance` away.
    public init(target: SIMD3<Double>, distance: Double, yaw: Double, pitch: Double) {
        self.init(eye: target, yaw: yaw, pitch: pitch)
        eye = target - forward * distance
    }

    /// Unit vector from the eye into the scene.
    public var forward: SIMD3<Double> { SIMD3(-cos(pitch) * sin(yaw), -sin(pitch), -cos(pitch) * cos(yaw)) }
    /// Unit vector to the right of the view; always level.
    public var right: SIMD3<Double> { SIMD3(cos(yaw), 0, -sin(yaw)) }
    public var up: SIMD3<Double> { simd_cross(right, forward) }

    /// How far in front of the eye a point is, measured along the view direction (negative behind it).
    public func depth(of p: SIMD3<Double>) -> Double { simd_dot(p - eye, forward) }

    /// The direction through a spot of the view: x and y from -1 to 1 across it, y up.
    public func direction(x: Double, y: Double, tanHalfFov: Double, aspect: Double) -> SIMD3<Double> {
        simd_normalize(forward + right * (x * tanHalfFov * aspect) + up * (y * tanHalfFov))
    }

    /// Where a point shows in the view (x and y from -1 to 1, y up) and how deep; nil at or behind the eye.
    public func project(_ p: SIMD3<Double>, tanHalfFov: Double, aspect: Double) -> (x: Double, y: Double, depth: Double)? {
        let v = p - eye
        let d = simd_dot(v, forward)
        guard d > 1e-12 else { return nil }
        return (simd_dot(v, right) / (d * tanHalfFov * aspect), simd_dot(v, up) / (d * tanHalfFov), d)
    }

    /// Moves the eye toward `anchor` (factor above 1) or away from it, along the line between them, so the
    /// anchor stays where it is in the view. Moving in stops `closest` short of the anchor; false when the
    /// eye is already that near and did not move.
    @discardableResult
    public mutating func dolly(toward anchor: SIMD3<Double>, factor: Double, closest: Double) -> Bool {
        guard factor > 0, factor != 1, factor.isFinite else { return false }
        let v = eye - anchor
        let d = simd_length(v)
        guard d > 0 else { return false }
        var next = d / factor
        if factor > 1 {
            guard d > closest * (1 + 1e-9) else { return false }
            next = max(next, closest)
        }
        eye = anchor + v * (next / d)
        return true
    }

    /// Turns the view about `pivot`: the pivot stays where it is in the view and as far away, while the
    /// eye swings around it. The pitch stops at the limit; the turn about the vertical is unlimited.
    public mutating func orbit(about pivot: SIMD3<Double>, yawBy: Double, pitchBy: Double) {
        let v = pivot - eye
        let local = SIMD3(simd_dot(v, right), simd_dot(v, up), simd_dot(v, forward))
        yaw = atan2(sin(yaw + yawBy), cos(yaw + yawBy))
        pitch = max(-Self.pitchLimit, min(Self.pitchLimit, pitch + pitchBy))
        eye = pivot - (right * local.x + up * local.y + forward * local.z)
    }

    /// Slides the eye across the view, in scene units.
    public mutating func pan(right dx: Double, up dy: Double) { eye += right * dx + up * dy }

    /// Scene units covered by one view point at a depth in front of the eye.
    public static func unitsPerPoint(depth: Double, tanHalfFov: Double, viewHeight: Double) -> Double {
        2 * depth * tanHalfFov / max(viewHeight, 1)
    }

    /// Backs the eye off along the view direction until a sphere fits the view, the angles kept.
    public mutating func frame(centre: SIMD3<Double>, radius: Double, tanHalfFov: Double, aspect: Double) {
        let half = atan(tanHalfFov * min(1, aspect))
        eye = centre - forward * (max(radius, 1e-9) / sin(half))
    }

    /// Near and far clip distances that keep the whole model in view from wherever the eye is. The near
    /// plane sits well inside the closest the eye gets to anything, so a tight zoom never cuts into the
    /// object being looked at. The view draws with a reversed depth buffer, where depth is the near
    /// distance over the distance: it keeps one part in ten million at every distance however far apart the
    /// two planes are, so the near plane need not move out when the model is large.
    public func clipPlanes(sceneCentre: SIMD3<Double>, sceneRadius: Double, closest: Double) -> (near: Double, far: Double) {
        let far = max((simd_length(eye - sceneCentre) + sceneRadius) * 1.05, closest * 1000)
        return (max(closest * 0.25, far * 1e-12), far)
    }
}

/// What lies between two points in space: the straight distance, the plan distance, the rise and the slope.
public struct Measure3D: Equatable, Sendable {
    public var from: Point3D
    public var to: Point3D

    public init(from: Point3D, to: Point3D) { self.from = from; self.to = to }

    public var deltaX: Double { to.x - from.x }
    public var deltaY: Double { to.y - from.y }
    public var deltaZ: Double { to.z - from.z }
    /// Distance in plan.
    public var horizontal: Double { (deltaX * deltaX + deltaY * deltaY).squareRoot() }
    /// Straight (slope) distance.
    public var distance: Double { (deltaX * deltaX + deltaY * deltaY + deltaZ * deltaZ).squareRoot() }
    /// Rise over run; nil for a vertical line.
    public var grade: Double? { horizontal > 1e-9 ? deltaZ / horizontal : nil }
    /// Angle above (positive) or below the horizontal, in degrees.
    public var slopeAngle: Double { atan2(deltaZ, horizontal) * 180 / .pi }
    /// Run to one of rise ("3.25:1"); nil when level or vertical.
    public var ratio: String? {
        guard horizontal > 1e-9, abs(deltaZ) > 1e-9 else { return nil }
        return String(format: "%.2f:1", horizontal / abs(deltaZ))
    }

    /// One line for the command line.
    public func report(unit: String) -> String {
        var s = String(format: "3D distance = %.4f %@,  Horizontal = %.4f,  Delta Z = %+.4f", distance, unit, horizontal, deltaZ)
        if let g = grade {
            s += String(format: ",  Slope = %.2f%% (%.2f°", g * 100, slopeAngle)
            if let r = ratio { s += ", \(r)" }
            s += ")"
            s += String(format: ",  Bearing %@,  Delta X = %.4f,  Delta Y = %.4f", Bearing.quadrantBearing(from: from.plan, to: to.plan), deltaX, deltaY)
        } else if distance > 0 {
            s += ",  vertical"
        }
        return s
    }

    /// The short form drawn beside the line in the 3D view.
    public func label(unit: String) -> String {
        var s = String(format: "%.3f %@", distance, unit)
        if abs(deltaZ) > 5e-4 || horizontal > 5e-4 {
            s += String(format: "   H %.3f   ΔZ %+.3f", horizontal, deltaZ)
            if let g = grade, abs(deltaZ) > 5e-4 { s += String(format: "   %.2f%%", g * 100) }
        }
        return s
    }

    /// The length of a chain of points, leg by leg.
    public static func total(_ points: [Point3D]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + Measure3D(from: $1.0, to: $1.1).distance }
    }
}

// A parallel (orthographic) view: the eye is a plane, not a point. Everything the same distance to the side
// of the view direction shows at the same place whatever its depth, so sizes can be compared across the
// model and parallel lines stay parallel. The view is then the eye's plane and the half height it shows.
extension OrbitCamera {
    /// Where a point shows in a parallel view: scene units right and up of the middle, and how deep.
    public func parallel(_ p: SIMD3<Double>) -> (x: Double, y: Double, depth: Double) {
        let v = p - eye
        return (simd_dot(v, right), simd_dot(v, up), simd_dot(v, forward))
    }

    /// The point of the eye's plane that shows at a spot of a parallel view (scene units right and up of the
    /// middle): where the ray through that spot starts. Its direction is `forward`.
    public func parallelOrigin(x: Double, y: Double) -> SIMD3<Double> { eye + right * x + up * y }

    /// A parallel view's zoom: the half height shown goes from `from` to `to`, and the eye slides in its
    /// plane so that whatever shows at (x, y) (scene units from the middle, before the zoom) stays there.
    public mutating func scaleParallel(aboutX x: Double, y: Double, from: Double, to: Double) {
        guard from > 0, to > 0 else { return }
        let k = 1 - to / from
        eye += right * (x * k) + up * (y * k)
    }

    /// Moves the eye along the view direction, which changes nothing a parallel view shows, until a point
    /// is `depth` in front of it. Returns how far forward the eye went.
    @discardableResult
    public mutating func seatParallel(_ p: SIMD3<Double>, atDepth depth: Double) -> Double {
        let shift = self.depth(of: p) - depth
        eye += forward * shift
        return shift
    }

    /// The half height of the parallel view that shows a thing as large as this perspective view does at
    /// `depth`, and the other way about.
    public static func parallelHalfHeight(depth: Double, tanHalfFov: Double) -> Double { depth * tanHalfFov }
    public static func perspectiveDepth(halfHeight: Double, tanHalfFov: Double) -> Double { halfHeight / max(tanHalfFov, 1e-9) }
}
