import Foundation

/// Mirrors `Autodesk.Civil.DatabaseServices.CogoPoint`: a numbered survey
/// point with a raw description and an optional name.
public struct CogoPoint: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String?
    public var location: Point3D
    public var rawDescription: String

    public init(id: UUID = UUID(), number: Int, name: String? = nil, location: Point3D, rawDescription: String = "") {
        self.id = id
        self.number = number
        self.name = name
        self.location = location
        self.rawDescription = rawDescription
    }

    public var easting: Double { location.x }
    public var northing: Double { location.y }
    public var elevation: Double { location.z }
}

/// Mirrors `PointGroup` + `PointGroupQuery`. Civil 3D groups are query-driven
/// (number ranges, description matching); here the query is a simple
/// description wildcard plus optional explicit membership, which is what the
/// tutorial workflows use ("_All Points", "GRND*").
public struct PointGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var descriptionPattern: String?
    public var explicitPointNumbers: Set<Int>
    public var includeAll: Bool

    public init(id: UUID = UUID(), name: String, descriptionPattern: String? = nil, explicitPointNumbers: Set<Int> = [], includeAll: Bool = false) {
        self.id = id
        self.name = name
        self.descriptionPattern = descriptionPattern
        self.explicitPointNumbers = explicitPointNumbers
        self.includeAll = includeAll
    }

    public static func allPoints() -> PointGroup {
        PointGroup(name: "_All Points", includeAll: true)
    }

    public func contains(_ point: CogoPoint) -> Bool {
        if includeAll { return true }
        if explicitPointNumbers.contains(point.number) { return true }
        if let pattern = descriptionPattern, !pattern.isEmpty {
            return PointGroup.wildcardMatch(pattern: pattern.uppercased(), text: point.rawDescription.uppercased())
        }
        return false
    }

    public func members(in points: [CogoPoint]) -> [CogoPoint] {
        points.filter(contains)
    }

    /// Civil 3D style wildcard: `*` matches any run, `?` a single character.
    public static func wildcardMatch(pattern: String, text: String) -> Bool {
        let p = Array(pattern), t = Array(text)
        var pi = 0, ti = 0, star = -1, match = 0
        while ti < t.count {
            if pi < p.count, p[pi] == "?" || p[pi] == t[ti] {
                pi += 1; ti += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi; match = ti; pi += 1
            } else if star >= 0 {
                pi = star + 1; match += 1; ti = match
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
