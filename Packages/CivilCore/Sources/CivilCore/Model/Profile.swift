import Foundation

/// A point of vertical intersection with an optional symmetric parabolic
/// curve length (`ProfilePVI` + `ProfileParabolaSymmetric`).
public struct ProfilePVI: Hashable, Codable, Sendable {
    public var station: Double
    public var elevation: Double
    public var curveLength: Double

    public init(station: Double, elevation: Double, curveLength: Double = 0) {
        self.station = station
        self.elevation = elevation
        self.curveLength = curveLength
    }
}

/// Mirrors `Profile`. Two kinds, as in Civil 3D: a surface profile sampled
/// from a TIN along the alignment (`ProfileType.EG`), or a layout profile
/// defined by PVIs (`ProfileType.FG`).
public struct Profile: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case surface = "EG"
        case layout = "FG"
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var sourceSurfaceID: UUID?
    /// Sampled (station, elevation) pairs for a surface profile.
    public var samples: [ProfileSample]
    /// PVIs for a layout profile.
    public var pvis: [ProfilePVI]

    public init(id: UUID = UUID(), name: String, kind: Kind, sourceSurfaceID: UUID? = nil, samples: [ProfileSample] = [], pvis: [ProfilePVI] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sourceSurfaceID = sourceSurfaceID
        self.samples = samples
        self.pvis = pvis
    }
}

public struct ProfileSample: Hashable, Codable, Sendable {
    public var station: Double
    public var elevation: Double

    public init(station: Double, elevation: Double) {
        self.station = station
        self.elevation = elevation
    }
}

/// Mirrors `SampleLineGroup`: sample lines at a station interval with left
/// and right swath widths; sections are cut from surfaces on demand.
public struct SampleLineGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var stationInterval: Double
    public var leftSwath: Double
    public var rightSwath: Double
    public var surfaceIDs: [UUID]
    public var explicitStations: [Double]

    public init(id: UUID = UUID(), name: String, stationInterval: Double = 20, leftSwath: Double = 20, rightSwath: Double = 20, surfaceIDs: [UUID] = [], explicitStations: [Double] = []) {
        self.id = id
        self.name = name
        self.stationInterval = stationInterval
        self.leftSwath = leftSwath
        self.rightSwath = rightSwath
        self.surfaceIDs = surfaceIDs
        self.explicitStations = explicitStations
    }
}

/// One cut section: offsets (negative left) and elevations along a sample line.
public struct SectionSample: Hashable, Codable, Sendable {
    public var offset: Double
    public var elevation: Double

    public init(offset: Double, elevation: Double) {
        self.offset = offset
        self.elevation = elevation
    }
}
