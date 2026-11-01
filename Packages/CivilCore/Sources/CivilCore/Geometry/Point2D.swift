import Foundation

/// A plan-view coordinate. Civil 3D stores drawing coordinates as X = easting,
/// Y = northing; LandXML writes them as "northing easting". We keep the
/// drawing convention internally and convert at the I/O boundary.
public struct Point2D: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(easting: Double, northing: Double) {
        self.x = easting
        self.y = northing
    }

    public var easting: Double { x }
    public var northing: Double { y }

    public static let zero = Point2D(x: 0, y: 0)

    public func distance(to other: Point2D) -> Double {
        ((other.x - x) * (other.x - x) + (other.y - y) * (other.y - y)).squareRoot()
    }

    public static func + (lhs: Point2D, rhs: Vector2D) -> Point2D {
        Point2D(x: lhs.x + rhs.dx, y: lhs.y + rhs.dy)
    }

    public static func - (lhs: Point2D, rhs: Point2D) -> Vector2D {
        Vector2D(dx: lhs.x - rhs.x, dy: lhs.y - rhs.y)
    }

    public func interpolated(to other: Point2D, t: Double) -> Point2D {
        Point2D(x: x + (other.x - x) * t, y: y + (other.y - y) * t)
    }
}

public struct Vector2D: Hashable, Codable, Sendable {
    public var dx: Double
    public var dy: Double

    public init(dx: Double, dy: Double) {
        self.dx = dx
        self.dy = dy
    }

    public var length: Double { (dx * dx + dy * dy).squareRoot() }

    public var normalized: Vector2D {
        let l = length
        return l > 0 ? Vector2D(dx: dx / l, dy: dy / l) : self
    }

    /// Direction measured counter-clockwise from +X (east), in radians.
    public var angle: Double { atan2(dy, dx) }

    /// Perpendicular to the left of the direction of travel.
    public var leftNormal: Vector2D { Vector2D(dx: -dy, dy: dx) }

    public static func * (lhs: Vector2D, rhs: Double) -> Vector2D {
        Vector2D(dx: lhs.dx * rhs, dy: lhs.dy * rhs)
    }

    public static func + (lhs: Vector2D, rhs: Vector2D) -> Vector2D {
        Vector2D(dx: lhs.dx + rhs.dx, dy: lhs.dy + rhs.dy)
    }

    public func dot(_ other: Vector2D) -> Double { dx * other.dx + dy * other.dy }
    public func cross(_ other: Vector2D) -> Double { dx * other.dy - dy * other.dx }
}

public struct Point3D: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(easting: Double, northing: Double, elevation: Double) {
        self.x = easting
        self.y = northing
        self.z = elevation
    }

    public var easting: Double { x }
    public var northing: Double { y }
    public var elevation: Double { z }
    public var plan: Point2D { Point2D(x: x, y: y) }
}

/// Axis-aligned bounds in plan.
public struct Bounds2D: Codable, Hashable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public init?(points: [Point2D]) {
        guard let first = points.first else { return nil }
        var b = Bounds2D(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
        for p in points.dropFirst() { b.include(p) }
        self = b
    }

    public mutating func include(_ p: Point2D) {
        minX = min(minX, p.x); maxX = max(maxX, p.x)
        minY = min(minY, p.y); maxY = max(maxY, p.y)
    }

    public mutating func include(_ other: Bounds2D) {
        minX = min(minX, other.minX); maxX = max(maxX, other.maxX)
        minY = min(minY, other.minY); maxY = max(maxY, other.maxY)
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var center: Point2D { Point2D(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }
    public var isEmpty: Bool { width <= 0 && height <= 0 }

    public func expanded(by margin: Double) -> Bounds2D {
        Bounds2D(minX: minX - margin, minY: minY - margin, maxX: maxX + margin, maxY: maxY + margin)
    }

    public static func union(_ a: Bounds2D?, _ b: Bounds2D?) -> Bounds2D? {
        switch (a, b) {
        case (nil, nil): return nil
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (var a?, let b?): a.include(b); return a
        }
    }
}
