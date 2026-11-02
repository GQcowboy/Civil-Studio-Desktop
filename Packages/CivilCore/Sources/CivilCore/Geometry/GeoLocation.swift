import Foundation

/// How the drawing's coordinates relate to the Earth (Civil 3D's drawing
/// settings coordinate system / Set Location), so background map tiles can
/// be placed under the plan view. WGS84 and NAD83 are treated as the same
/// datum, which is well under a tile pixel at site scale.
public struct GeoLocation: Hashable, Codable, Sendable {
    public enum Projection: Hashable, Codable, Sendable {
        /// A local tangent plane: the drawing point `anchor` is at `latitude`/`longitude`
        /// and the drawing's +Y axis points `rotation` degrees clockwise of true north.
        case local(anchorX: Double, anchorY: Double, latitude: Double, longitude: Double, rotation: Double)
        /// Universal Transverse Mercator (WGS84).
        case utm(zone: Int, south: Bool)
        /// Transverse Mercator with explicit parameters (state plane TM zones);
        /// false easting/northing in the drawing's unit.
        case transverseMercator(lat0: Double, lon0: Double, k0: Double, falseEasting: Double, falseNorthing: Double)
        /// Lambert conformal conic, two standard parallels (state plane LCC zones);
        /// false easting/northing in the drawing's unit.
        case lambertConformalConic(lat0: Double, lon0: Double, lat1: Double, lat2: Double, falseEasting: Double, falseNorthing: Double)
    }

    public var projection: Projection
    public var name: String
    /// The catalog system this was made from (nil when set manually).
    public var systemCode: String?

    public init(projection: Projection, name: String = "", systemCode: String? = nil) {
        self.projection = projection
        self.name = name
        self.systemCode = systemCode
    }

    // WGS84 ellipsoid.
    static let a = 6378137.0
    static let f = 1 / 298.257223563
    static var e2: Double { f * (2 - f) }
    static var ep2: Double { e2 / (1 - e2) }

    public var summary: String {
        if !name.isEmpty, systemCode != nil { return name }
        switch projection {
        case .local(_, _, let lat, let lon, let rot): return String(format: "Local: %.6f, %.6f%@", lat, lon, rot == 0 ? "" : String(format: ", rotation %.2f°", rot))
        case .utm(let z, let s): return "UTM zone \(z)\(s ? "S" : "N") (WGS84)"
        case .transverseMercator(let lat0, let lon0, let k0, _, _): return String(format: "Transverse Mercator CM %.4f°, origin %.4f°, k0 %.4f", lon0, lat0, k0)
        case .lambertConformalConic(_, let lon0, let lat1, let lat2, _, _): return String(format: "Lambert CM %.4f°, parallels %.4f° / %.4f°", lon0, lat1, lat2)
        }
    }

    /// The UTM zone containing a longitude.
    public static func utmZone(longitude: Double) -> Int { max(1, min(60, Int(floor((longitude + 180) / 6)) + 1)) }

    // MARK: Conversions

    /// Drawing point → latitude/longitude (degrees).
    public func toLatLon(_ p: Point2D, unit: LinearUnit) -> (lat: Double, lon: Double) {
        let k = unit.metersPerUnit
        switch projection {
        case .local(let ax, let ay, let lat, let lon, let rot):
            let r = -rot * .pi / 180  // drawing +Y is `rot` clockwise of north → rotate drawing vector CCW by rot to get N/E
            let dx = (p.x - ax) * k, dy = (p.y - ay) * k
            let east = dx * cos(r) - dy * sin(r), north = dx * sin(r) + dy * cos(r)
            let (mlat, mlon) = GeoLocation.metersPerDegree(lat)
            return (lat + north / mlat, lon + east / mlon)
        case .utm(let zone, let south):
            return GeoLocation.tmInverse(x: p.x * k, y: p.y * k, lat0: 0, lon0: Double(zone * 6 - 183), k0: 0.9996, fe: 500000, fn: south ? 10_000_000 : 0)
        case .transverseMercator(let lat0, let lon0, let k0, let fe, let fn):
            return GeoLocation.tmInverse(x: p.x * k, y: p.y * k, lat0: lat0, lon0: lon0, k0: k0, fe: fe * k, fn: fn * k)
        case .lambertConformalConic(let lat0, let lon0, let lat1, let lat2, let fe, let fn):
            return GeoLocation.lccInverse(x: p.x * k, y: p.y * k, lat0: lat0, lon0: lon0, lat1: lat1, lat2: lat2, fe: fe * k, fn: fn * k)
        }
    }

    /// Latitude/longitude (degrees) → drawing point.
    public func fromLatLon(lat: Double, lon: Double, unit: LinearUnit) -> Point2D {
        let k = unit.metersPerUnit
        switch projection {
        case .local(let ax, let ay, let lat0, let lon0, let rot):
            let (mlat, mlon) = GeoLocation.metersPerDegree(lat0)
            let north = (lat - lat0) * mlat, east = (lon - lon0) * mlon
            let r = rot * .pi / 180
            let dx = east * cos(r) - north * sin(r), dy = east * sin(r) + north * cos(r)
            return Point2D(x: ax + dx / k, y: ay + dy / k)
        case .utm(let zone, let south):
            let (x, y) = GeoLocation.tmForward(lat: lat, lon: lon, lat0: 0, lon0: Double(zone * 6 - 183), k0: 0.9996, fe: 500000, fn: south ? 10_000_000 : 0)
            return Point2D(x: x / k, y: y / k)
        case .transverseMercator(let lat0, let lon0, let k0, let fe, let fn):
            let (x, y) = GeoLocation.tmForward(lat: lat, lon: lon, lat0: lat0, lon0: lon0, k0: k0, fe: fe * k, fn: fn * k)
            return Point2D(x: x / k, y: y / k)
        case .lambertConformalConic(let lat0, let lon0, let lat1, let lat2, let fe, let fn):
            let (x, y) = GeoLocation.lccForward(lat: lat, lon: lon, lat0: lat0, lon0: lon0, lat1: lat1, lat2: lat2, fe: fe * k, fn: fn * k)
            return Point2D(x: x / k, y: y / k)
        }
    }

    /// Metres per degree of latitude and longitude at a latitude (WGS84 series).
    static func metersPerDegree(_ latDeg: Double) -> (lat: Double, lon: Double) {
        let φ = latDeg * .pi / 180
        let mlat = 111132.954 - 559.822 * cos(2 * φ) + 1.175 * cos(4 * φ)
        let mlon = 111412.84 * cos(φ) - 93.5 * cos(3 * φ) + 0.118 * cos(5 * φ)
        return (mlat, mlon)
    }

    // MARK: Transverse Mercator (Snyder, USGS PP 1395)

    static func meridianArc(_ φ: Double) -> Double {
        let e2 = GeoLocation.e2
        return a * ((1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256) * φ
            - (3 * e2 / 8 + 3 * e2 * e2 / 32 + 45 * e2 * e2 * e2 / 1024) * sin(2 * φ)
            + (15 * e2 * e2 / 256 + 45 * e2 * e2 * e2 / 1024) * sin(4 * φ)
            - (35 * e2 * e2 * e2 / 3072) * sin(6 * φ))
    }

    static func tmForward(lat: Double, lon: Double, lat0: Double, lon0: Double, k0: Double, fe: Double, fn: Double) -> (x: Double, y: Double) {
        let φ = lat * .pi / 180, λ = lon * .pi / 180, φ0 = lat0 * .pi / 180, λ0 = lon0 * .pi / 180
        let e2 = GeoLocation.e2, ep2 = GeoLocation.ep2
        let N = a / (1 - e2 * sin(φ) * sin(φ)).squareRoot()
        let T = tan(φ) * tan(φ)
        let C = ep2 * cos(φ) * cos(φ)
        let A = (λ - λ0) * cos(φ)
        let M = meridianArc(φ), M0 = meridianArc(φ0)
        let x = k0 * N * (A + (1 - T + C) * pow(A, 3) / 6 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * pow(A, 5) / 120)
        let y = k0 * (M - M0 + N * tan(φ) * (A * A / 2 + (5 - T + 9 * C + 4 * C * C) * pow(A, 4) / 24 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * pow(A, 6) / 720))
        return (x + fe, y + fn)
    }

    static func tmInverse(x: Double, y: Double, lat0: Double, lon0: Double, k0: Double, fe: Double, fn: Double) -> (lat: Double, lon: Double) {
        let e2 = GeoLocation.e2, ep2 = GeoLocation.ep2
        let φ0 = lat0 * .pi / 180, λ0 = lon0 * .pi / 180
        let M = meridianArc(φ0) + (y - fn) / k0
        let μ = M / (a * (1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256))
        let e1 = (1 - (1 - e2).squareRoot()) / (1 + (1 - e2).squareRoot())
        let φ1 = μ + (3 * e1 / 2 - 27 * pow(e1, 3) / 32) * sin(2 * μ) + (21 * e1 * e1 / 16 - 55 * pow(e1, 4) / 32) * sin(4 * μ) + (151 * pow(e1, 3) / 96) * sin(6 * μ) + (1097 * pow(e1, 4) / 512) * sin(8 * μ)
        let N1 = a / (1 - e2 * sin(φ1) * sin(φ1)).squareRoot()
        let T1 = tan(φ1) * tan(φ1)
        let C1 = ep2 * cos(φ1) * cos(φ1)
        let R1 = a * (1 - e2) / pow(1 - e2 * sin(φ1) * sin(φ1), 1.5)
        let D = (x - fe) / (N1 * k0)
        let φ = φ1 - (N1 * tan(φ1) / R1) * (D * D / 2 - (5 + 3 * T1 + 10 * C1 - 4 * C1 * C1 - 9 * ep2) * pow(D, 4) / 24 + (61 + 90 * T1 + 298 * C1 + 45 * T1 * T1 - 252 * ep2 - 3 * C1 * C1) * pow(D, 6) / 720)
        let λ = λ0 + (D - (1 + 2 * T1 + C1) * pow(D, 3) / 6 + (5 - 2 * C1 + 28 * T1 - 3 * C1 * C1 + 8 * ep2 + 24 * T1 * T1) * pow(D, 5) / 120) / cos(φ1)
        return (φ * 180 / .pi, λ * 180 / .pi)
    }

    // MARK: Lambert conformal conic, two standard parallels (Snyder)

    static func lccConstants(lat0: Double, lat1: Double, lat2: Double) -> (n: Double, F: Double, ρ0: Double) {
        let e = GeoLocation.e2.squareRoot()
        let φ0 = lat0 * .pi / 180, φ1 = lat1 * .pi / 180, φ2 = lat2 * .pi / 180
        func m(_ φ: Double) -> Double { cos(φ) / (1 - e * e * sin(φ) * sin(φ)).squareRoot() }
        func t(_ φ: Double) -> Double { tan(.pi / 4 - φ / 2) / pow((1 - e * sin(φ)) / (1 + e * sin(φ)), e / 2) }
        let n = abs(φ1 - φ2) < 1e-12 ? sin(φ1) : (log(m(φ1)) - log(m(φ2))) / (log(t(φ1)) - log(t(φ2)))
        let F = m(φ1) / (n * pow(t(φ1), n))
        let ρ0 = a * F * pow(t(φ0), n)
        return (n, F, ρ0)
    }

    static func lccForward(lat: Double, lon: Double, lat0: Double, lon0: Double, lat1: Double, lat2: Double, fe: Double, fn: Double) -> (x: Double, y: Double) {
        let e = GeoLocation.e2.squareRoot()
        let (n, F, ρ0) = lccConstants(lat0: lat0, lat1: lat1, lat2: lat2)
        let φ = lat * .pi / 180, λ = lon * .pi / 180, λ0 = lon0 * .pi / 180
        let t = tan(.pi / 4 - φ / 2) / pow((1 - e * sin(φ)) / (1 + e * sin(φ)), e / 2)
        let ρ = a * F * pow(t, n)
        let θ = n * (λ - λ0)
        return (fe + ρ * sin(θ), fn + ρ0 - ρ * cos(θ))
    }

    static func lccInverse(x: Double, y: Double, lat0: Double, lon0: Double, lat1: Double, lat2: Double, fe: Double, fn: Double) -> (lat: Double, lon: Double) {
        let e = GeoLocation.e2.squareRoot()
        let (n, F, ρ0) = lccConstants(lat0: lat0, lat1: lat1, lat2: lat2)
        let dx = x - fe, dy = ρ0 - (y - fn)
        var ρ = (dx * dx + dy * dy).squareRoot()
        if n < 0 { ρ = -ρ }
        let θ = atan2(n < 0 ? -dx : dx, n < 0 ? -dy : dy)
        let t = pow(ρ / (a * F), 1 / n)
        var φ = .pi / 2 - 2 * atan(t)
        for _ in 0..<8 { φ = .pi / 2 - 2 * atan(t * pow((1 - e * sin(φ)) / (1 + e * sin(φ)), e / 2)) }
        let λ = θ / n + lon0 * .pi / 180
        return (φ * 180 / .pi, λ * 180 / .pi)
    }
}

/// Web Mercator tile arithmetic (the XYZ scheme every map tile server uses).
public enum WebMercator {
    public static let earthCircumference = 40_075_016.686

    /// Fractional tile coordinates at a zoom level.
    public static func tile(lat: Double, lon: Double, zoom: Int) -> (x: Double, y: Double) {
        let n = pow(2.0, Double(zoom))
        let φ = max(-85.05112878, min(85.05112878, lat)) * .pi / 180
        let x = (lon + 180) / 360 * n
        let y = (1 - log(tan(φ) + 1 / cos(φ)) / .pi) / 2 * n
        return (x, y)
    }

    /// Latitude/longitude of a tile corner (the tile's north-west corner at integer x, y).
    public static func latLon(x: Double, y: Double, zoom: Int) -> (lat: Double, lon: Double) {
        let n = pow(2.0, Double(zoom))
        let lon = x / n * 360 - 180
        let lat = atan(sinh(.pi * (1 - 2 * y / n))) * 180 / .pi
        return (lat, lon)
    }

    /// Ground metres per tile pixel (256 px tiles) at a latitude and zoom.
    public static func metersPerPixel(lat: Double, zoom: Int) -> Double {
        earthCircumference * cos(lat * .pi / 180) / (256 * pow(2.0, Double(zoom)))
    }

    /// The zoom whose tile pixels are closest to (but not coarser than) the wanted ground resolution.
    public static func zoom(forMetersPerPixel wanted: Double, lat: Double, maxZoom: Int) -> Int {
        guard wanted > 0 else { return maxZoom }
        let z = log2(earthCircumference * cos(lat * .pi / 180) / (256 * wanted))
        return max(0, min(maxZoom, Int(ceil(z - 0.25))))
    }
}
