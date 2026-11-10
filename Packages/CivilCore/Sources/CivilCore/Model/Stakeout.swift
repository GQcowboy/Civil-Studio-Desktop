import Foundation

// MARK: - Stakeout

/// How stakeout points are laid out along an object: at its vertices and at
/// a station interval, on the centreline and/or offset to either side, with
/// the elevation taken from the object (vertex elevation or pipe invert), a
/// surface or a fixed value, plus a vertical offset. Mirrors the stakeout
/// modal of the web version of Civil Studio.
public struct StakeoutOptions: Hashable, Codable, Sendable {
    public enum Side: String, Codable, CaseIterable, Sendable {
        case left = "Left", right = "Right", both = "Both"
    }

    public enum ElevationSource: Hashable, Codable, Sendable {
        /// The object's own elevation: the vertex elevation of a superline or
        /// polyline, the invert of a pipe run; alignments fall back to the surface.
        case object
        /// Sampled from the surface the caller passes.
        case surface
        case fixed(Double)
    }

    public enum StructureElevation: String, Codable, CaseIterable, Sendable {
        case rim = "Rim", sump = "Sump", both = "Rim and sump"
    }

    /// Grid directions for offset points around a structure.
    public enum Direction: String, Codable, CaseIterable, Sendable {
        case north = "N", south = "S", east = "E", west = "W"

        /// Unit vector in drawing coordinates (x east, y north).
        public var vector: Vector2D {
            switch self {
            case .north: return Vector2D(dx: 0, dy: 1)
            case .south: return Vector2D(dx: 0, dy: -1)
            case .east: return Vector2D(dx: 1, dy: 0)
            case .west: return Vector2D(dx: -1, dy: 0)
            }
        }
        public var opposite: Direction {
            switch self { case .north: return .south; case .south: return .north; case .east: return .west; case .west: return .east }
        }
        public var kind: StakeoutPoint.Kind {
            switch self { case .north: return .north; case .south: return .south; case .east: return .east; case .west: return .west }
        }
        public static let all: Set<Direction> = Set(allCases)
        public static let northSouth: Set<Direction> = [.north, .south]
        public static let eastWest: Set<Direction> = [.east, .west]
    }

    /// Station interval along the object; nil = vertices only.
    public var interval: Double?
    public var includeVertices: Bool
    /// Keep the centreline points when offset points are made.
    public var includeCentreline: Bool
    /// Perpendicular distance of the offset points; 0 = none.
    public var horizontalOffset: Double
    public var side: Side
    /// Added to every point's elevation.
    public var verticalOffset: Double
    public var elevation: ElevationSource
    public var structureElevation: StructureElevation
    /// Grid directions in which a structure gets offset points at
    /// `horizontalOffset` from its centre (N/S, E/W, all four or any mix);
    /// empty = the centre only.
    public var structureDirections: Set<Direction>
    /// Raw description prefix; the station and side are appended ("STK 1+25.00 L5.00").
    public var description: String
    /// Point group the points join (created when missing); empty = none.
    public var pointGroup: String

    public init(interval: Double? = nil, includeVertices: Bool = true, includeCentreline: Bool = true, horizontalOffset: Double = 0, side: Side = .both, verticalOffset: Double = 0, elevation: ElevationSource = .object, structureElevation: StructureElevation = .rim, structureDirections: Set<Direction> = [], description: String = "STK", pointGroup: String = "Stakeout") {
        self.interval = interval
        self.includeVertices = includeVertices
        self.includeCentreline = includeCentreline
        self.horizontalOffset = horizontalOffset
        self.side = side
        self.verticalOffset = verticalOffset
        self.elevation = elevation
        self.structureElevation = structureElevation
        self.structureDirections = structureDirections
        self.description = description
        self.pointGroup = pointGroup
    }

    private enum CodingKeys: String, CodingKey { case interval, includeVertices, includeCentreline, horizontalOffset, side, verticalOffset, elevation, structureElevation, structureDirections, description, pointGroup }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        interval = try c.decodeIfPresent(Double.self, forKey: .interval)
        includeVertices = try c.decodeIfPresent(Bool.self, forKey: .includeVertices) ?? true
        includeCentreline = try c.decodeIfPresent(Bool.self, forKey: .includeCentreline) ?? true
        horizontalOffset = try c.decodeIfPresent(Double.self, forKey: .horizontalOffset) ?? 0
        side = try c.decodeIfPresent(Side.self, forKey: .side) ?? .both
        verticalOffset = try c.decodeIfPresent(Double.self, forKey: .verticalOffset) ?? 0
        elevation = try c.decodeIfPresent(ElevationSource.self, forKey: .elevation) ?? .object
        structureElevation = try c.decodeIfPresent(StructureElevation.self, forKey: .structureElevation) ?? .rim
        structureDirections = Set(try c.decodeIfPresent([Direction].self, forKey: .structureDirections) ?? [])
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? "STK"
        pointGroup = try c.decodeIfPresent(String.self, forKey: .pointGroup) ?? "Stakeout"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(interval, forKey: .interval)
        try c.encode(includeVertices, forKey: .includeVertices)
        try c.encode(includeCentreline, forKey: .includeCentreline)
        try c.encode(horizontalOffset, forKey: .horizontalOffset)
        try c.encode(side, forKey: .side)
        try c.encode(verticalOffset, forKey: .verticalOffset)
        try c.encode(elevation, forKey: .elevation)
        try c.encode(structureElevation, forKey: .structureElevation)
        try c.encode(structureDirections.sorted { $0.rawValue < $1.rawValue }, forKey: .structureDirections)
        try c.encode(description, forKey: .description)
        try c.encode(pointGroup, forKey: .pointGroup)
    }

    /// Whether offset points are produced at all.
    public var makesOffsets: Bool { horizontalOffset > 1e-9 }
    /// Whether structures get directional offset points.
    public var makesStructureOffsets: Bool { makesOffsets && !structureDirections.isEmpty }
}

/// One computed stakeout location before it becomes a COGO point.
public struct StakeoutPoint: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case vertex = "Vertex", interval = "Interval", offsetLeft = "Left", offsetRight = "Right", rim = "Rim", sump = "Sump"
        /// Offset points around a structure, in grid directions.
        case north = "N", south = "S", east = "E", west = "W"

        /// Whether this is a structure point (no station).
        public var isStructure: Bool { self == .rim || self == .sump || direction != nil }
        public var direction: StakeoutOptions.Direction? {
            switch self { case .north: return .north; case .south: return .south; case .east: return .east; case .west: return .west; default: return nil }
        }
    }

    public var location: Point3D
    /// Distance along the object (alignment station for alignments).
    public var station: Double
    /// Signed offset from the object: negative left, positive right.
    public var offset: Double
    public var kind: Kind
    public var description: String

    public init(location: Point3D, station: Double, offset: Double, kind: Kind, description: String) {
        self.location = location
        self.station = station
        self.offset = offset
        self.kind = kind
        self.description = description
    }
}

/// A stakeout that was run: what it staked, with what options, and the
/// point numbers it created, so the Stakeout Report can list them with
/// their station and offset.
public struct StakeoutSet: Identifiable, Hashable, Codable, Sendable {
    public struct Entry: Hashable, Codable, Sendable {
        public var number: Int
        public var station: Double
        public var offset: Double
        public var kind: StakeoutPoint.Kind

        public init(number: Int, station: Double, offset: Double, kind: StakeoutPoint.Kind) {
            self.number = number
            self.station = station
            self.offset = offset
            self.kind = kind
        }
    }

    public var id: UUID
    public var name: String
    /// What was staked ("Pipe - (1), MH - (2)").
    public var source: String
    public var options: StakeoutOptions
    public var created: Date
    public var entries: [Entry]

    public init(id: UUID = UUID(), name: String, source: String, options: StakeoutOptions, created: Date = Date(), entries: [Entry] = []) {
        self.id = id
        self.name = name
        self.source = source
        self.options = options
        self.created = created
        self.entries = entries
    }

    public var pointNumbers: [Int] { entries.map(\.number) }
}
