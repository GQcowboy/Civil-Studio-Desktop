import Foundation

/// Mirrors `Autodesk.Civil.DatabaseServices.CogoPoint`: a numbered survey
/// point with a raw description and an optional name.
public struct CogoPoint: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String?
    public var location: Point3D
    public var rawDescription: String
    /// Full description after description keys ("$*" format), shown in labels.
    public var fullDescription: String
    /// Layer the point is drawn on (empty = the default point marker).
    public var layer: String
    /// This point's own marker and label style (nil = its point group's, else the drawing's default).
    public var pointStyleID: UUID?
    public var labelStyleID: UUID?

    public init(id: UUID = UUID(), number: Int, name: String? = nil, location: Point3D, rawDescription: String = "", fullDescription: String = "", layer: String = "") {
        self.id = id
        self.number = number
        self.name = name
        self.location = location
        self.rawDescription = rawDescription
        self.fullDescription = fullDescription
        self.layer = layer
    }

    private enum CodingKeys: String, CodingKey { case id, number, name, location, rawDescription, fullDescription, layer, pointStyleID, labelStyleID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        number = try c.decode(Int.self, forKey: .number)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        location = try c.decode(Point3D.self, forKey: .location)
        rawDescription = try c.decodeIfPresent(String.self, forKey: .rawDescription) ?? ""
        fullDescription = try c.decodeIfPresent(String.self, forKey: .fullDescription) ?? ""
        layer = try c.decodeIfPresent(String.self, forKey: .layer) ?? ""
        pointStyleID = try c.decodeIfPresent(UUID.self, forKey: .pointStyleID)
        labelStyleID = try c.decodeIfPresent(UUID.self, forKey: .labelStyleID)
    }

    /// The description to show: the full description when keys set one, else the raw one.
    public var displayDescription: String { fullDescription.isEmpty ? rawDescription : fullDescription }
    /// The feature code: the first word of the raw description ("EP 12" → "EP").
    public var code: String { String(rawDescription.split(separator: " ").first ?? "") }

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
    /// The marker and label style the group's points take unless a point has its own.
    public var pointStyleID: UUID?
    public var labelStyleID: UUID?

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
        if includeAll { return points }
        let m = PointGroupMatcher(self)
        return points.filter { m.contains($0, description: m.matchesText ? $0.rawDescription.uppercased() : "") }
    }

    /// Takes the points with these numbers out of the group. A number only undoes a number: a point the
    /// group finds by its description stays in it. Returns how many of `points` left the group, and how
    /// many of those asked for are still in it.
    @discardableResult
    public mutating func remove(numbers: Set<Int>, from points: [CogoPoint]) -> (removed: Int, stay: Int) {
        let asked = points.filter { numbers.contains($0.number) }
        let before = members(in: asked).count
        explicitPointNumbers.subtract(numbers)
        let stay = members(in: asked).count
        return (before - stay, stay)
    }

    /// Civil 3D style wildcard: `*` matches any run, `?` a single character.
    public static func wildcardMatch(pattern: String, text: String) -> Bool {
        wildcardMatch(pattern: Array(pattern), text: Array(text))
    }

    static func wildcardMatch(pattern p: [Character], text t: [Character]) -> Bool {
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

/// A point group ready to test many points: its pattern is upper-cased once, and the caller upper-cases
/// each point's description once for all the groups it asks.
public struct PointGroupMatcher: Sendable {
    public let group: PointGroup
    let pattern: [Character]?

    public init(_ g: PointGroup) {
        group = g
        pattern = g.descriptionPattern.flatMap { $0.isEmpty ? nil : Array($0.uppercased()) }
    }

    /// Whether the group asks by description at all.
    public var matchesText: Bool { pattern != nil && !group.includeAll }

    /// `description` is the point's raw description in upper case.
    public func contains(_ p: CogoPoint, description: String) -> Bool {
        if group.includeAll || group.explicitPointNumbers.contains(p.number) { return true }
        guard let pattern else { return false }
        return PointGroup.wildcardMatch(pattern: pattern, text: Array(description))
    }
}

/// Mirrors Civil 3D's description key: a code pattern that assigns a layer,
/// a full-description format and a point group to survey points as they are
/// created or imported (Feature code management).
public struct DescriptionKey: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// Wildcard matched against the raw description's code (first word): "EP*", "TREE".
    public var code: String
    public var layer: String
    /// "$*" = the whole raw description, "$0" = the code, "$1"… = later words; other text is literal.
    public var format: String
    /// Point group the matching points join (created when missing); empty = none.
    public var pointGroup: String
    public var description: String
    /// The marker and label style matching points are given (nil = leave them as they are).
    public var pointStyleID: UUID?
    public var labelStyleID: UUID?

    public init(id: UUID = UUID(), code: String, layer: String = "", format: String = "$*", pointGroup: String = "", description: String = "") {
        self.id = id
        self.code = code
        self.layer = layer
        self.format = format
        self.pointGroup = pointGroup
        self.description = description
    }

    public func matches(_ p: CogoPoint) -> Bool { PointGroup.wildcardMatch(pattern: code.uppercased(), text: p.code.uppercased()) }

    /// Expands the format against a raw description.
    public func expand(_ raw: String) -> String {
        let words = raw.split(separator: " ").map(String.init)
        var out = format.replacingOccurrences(of: "$*", with: raw)
        for i in (0..<10).reversed() { out = out.replacingOccurrences(of: "$\(i)", with: i < words.count ? words[i] : "") }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// A starter set: edge of pavement, back of curb, trees, utilities, ground shots.
    public static func stock() -> [DescriptionKey] {
        [
            DescriptionKey(code: "GRND*", layer: "V-NODE", format: "$*", pointGroup: "Ground", description: "Ground shot"),
            DescriptionKey(code: "GS*", layer: "V-NODE", format: "$*", pointGroup: "Ground", description: "Ground shot"),
            DescriptionKey(code: "EP*", layer: "V-ROAD", format: "EDGE OF PAVEMENT $1", pointGroup: "Road", description: "Edge of pavement"),
            DescriptionKey(code: "BC*", layer: "V-ROAD", format: "BACK OF CURB $1", pointGroup: "Road", description: "Back of curb"),
            DescriptionKey(code: "TC*", layer: "V-ROAD", format: "TOP OF CURB $1", pointGroup: "Road", description: "Top of curb"),
            DescriptionKey(code: "CL*", layer: "V-ROAD", format: "CENTERLINE $1", pointGroup: "Road", description: "Centerline"),
            DescriptionKey(code: "TREE*", layer: "V-VEG", format: "TREE $1", pointGroup: "Trees", description: "Tree with size"),
            DescriptionKey(code: "MH*", layer: "V-UTIL", format: "MANHOLE $1", pointGroup: "Utilities", description: "Manhole"),
            DescriptionKey(code: "CB*", layer: "V-UTIL", format: "CATCH BASIN $1", pointGroup: "Utilities", description: "Catch basin"),
            DescriptionKey(code: "WV*", layer: "V-UTIL", format: "WATER VALVE $1", pointGroup: "Utilities", description: "Water valve"),
            DescriptionKey(code: "FH*", layer: "V-UTIL", format: "FIRE HYDRANT $1", pointGroup: "Utilities", description: "Fire hydrant"),
            DescriptionKey(code: "PP*", layer: "V-UTIL", format: "POWER POLE $1", pointGroup: "Utilities", description: "Power pole"),
            DescriptionKey(code: "BLDG*", layer: "V-BLDG", format: "BUILDING $1", pointGroup: "Buildings", description: "Building corner"),
            DescriptionKey(code: "FNC*", layer: "V-FENC", format: "FENCE $1", pointGroup: "Fences", description: "Fence"),
            DescriptionKey(code: "IP*", layer: "V-CTRL", format: "IRON PIN $1", pointGroup: "Control", description: "Iron pin"),
            DescriptionKey(code: "CP*", layer: "V-CTRL", format: "CONTROL POINT $1", pointGroup: "Control", description: "Control point"),
        ]
    }
}
