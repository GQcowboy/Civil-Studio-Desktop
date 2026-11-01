import Foundation

/// Vertical geometry: elevations along layout profiles (tangents + symmetric
/// parabolic curves) and sampling of surface profiles along an alignment.
public enum ProfileGeometry {
    /// Elevation of a layout profile at `station`. Returns nil outside the PVI range.
    public static func elevation(of profile: Profile, at station: Double) -> Double? {
        switch profile.kind {
        case .surface:
            return interpolate(profile.samples, at: station)
        case .layout:
            return layoutElevation(pvis: profile.pvis, at: station)
        }
    }

    public static func interpolate(_ samples: [ProfileSample], at station: Double) -> Double? {
        guard let first = samples.first, let last = samples.last, station >= first.station - 1e-9, station <= last.station + 1e-9 else { return nil }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].station <= station { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        if b.station - a.station < 1e-12 { return a.elevation }
        let t = (station - a.station) / (b.station - a.station)
        return a.elevation + (b.elevation - a.elevation) * t
    }

    public static func layoutElevation(pvis input: [ProfilePVI], at station: Double) -> Double? {
        let pvis = input.sorted { $0.station < $1.station }
        guard let first = pvis.first, let last = pvis.last, station >= first.station - 1e-9, station <= last.station + 1e-9 else { return nil }
        if pvis.count == 1 { return first.elevation }
        // Check whether the station falls within a vertical curve.
        for i in 1..<(pvis.count - 1) {
            let p = pvis[i]
            guard p.curveLength > 0 else { continue }
            let bvc = p.station - p.curveLength / 2, evc = p.station + p.curveLength / 2
            if station >= bvc, station <= evc {
                let g1 = grade(pvis[i - 1], p), g2 = grade(p, pvis[i + 1])
                let elevBVC = p.elevation - g1 * p.curveLength / 2
                let x = station - bvc
                return elevBVC + g1 * x + (g2 - g1) / (2 * p.curveLength) * x * x
            }
        }
        // Tangent.
        for i in 0..<(pvis.count - 1) {
            let a = pvis[i], b = pvis[i + 1]
            if station >= a.station - 1e-9, station <= b.station + 1e-9 {
                let g = grade(a, b)
                return a.elevation + g * (station - a.station)
            }
        }
        return nil
    }

    static func grade(_ a: ProfilePVI, _ b: ProfilePVI) -> Double {
        let ds = b.station - a.station
        return ds == 0 ? 0 : (b.elevation - a.elevation) / ds
    }

    /// Samples a layout profile densely (for drawing) at `interval`.
    public static func samples(of profile: Profile, interval: Double) -> [ProfileSample] {
        switch profile.kind {
        case .surface: return profile.samples
        case .layout:
            let pvis = profile.pvis.sorted { $0.station < $1.station }
            guard let first = pvis.first, let last = pvis.last else { return [] }
            var stations: [Double] = []
            var s = first.station
            while s < last.station { stations.append(s); s += interval }
            stations.append(last.station)
            for p in pvis where p.curveLength > 0 {
                stations.append(p.station - p.curveLength / 2); stations.append(p.station + p.curveLength / 2)
            }
            for p in pvis { stations.append(p.station) }
            stations = Array(Set(stations.map { ($0 * 1e6).rounded() / 1e6 })).sorted()
            return stations.compactMap { st in layoutElevation(pvis: pvis, at: st).map { ProfileSample(station: st, elevation: $0) } }
        }
    }

    /// Civil 3D "Create Surface Profile": sample the TIN along the alignment.
    public static func surfaceProfile(alignment: Alignment, surface: TinSurface, interval: Double = 1.0, name: String? = nil) -> Profile {
        let geom = AlignmentGeometry(alignment: alignment)
        let query = SurfaceQuery(surface: surface)
        let path = geom.polyline(chordTolerance: 0.01)
        let samples = query.sample(along: path, interval: interval, startStation: alignment.startingStation)
        return Profile(name: name ?? "\(surface.name) - Surface (\(alignment.name))", kind: .surface, sourceSurfaceID: surface.id, samples: samples)
    }

    /// Cuts a cross section from a surface at a station.
    public static func section(alignment: AlignmentGeometry, surface: SurfaceQuery, station: Double, leftSwath: Double, rightSwath: Double, interval: Double = 0.5) -> [SectionSample] {
        guard let (p, dir) = alignment.point(at: station) else { return [] }
        let right = Vector2D(dx: dir.dy, dy: -dir.dx)
        var out: [SectionSample] = []
        var off = -leftSwath
        while off <= rightSwath + 1e-9 {
            let q = p + right * off
            if let z = surface.elevation(at: q) { out.append(SectionSample(offset: off, elevation: z)) }
            off += interval
        }
        return out
    }

    /// Stations of a sample line group along an alignment.
    public static func sampleStations(group: SampleLineGroup, alignment: AlignmentGeometry) -> [Double] {
        var set = Set(group.explicitStations.map { ($0 * 1000).rounded() / 1000 })
        for s in alignment.stations(interval: group.stationInterval) { set.insert((s * 1000).rounded() / 1000) }
        set.insert((alignment.endStation * 1000).rounded() / 1000)
        return set.sorted()
    }

}
