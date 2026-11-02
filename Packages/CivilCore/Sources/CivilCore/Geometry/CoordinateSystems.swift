import Foundation

/// A named projected coordinate system the drawing can be tied to (Civil 3D's
/// drawing settings "Coordinate system"). Parameters are the published SPCS83
/// definitions in metres; the drawing unit converts them.
public struct CoordinateSystem: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case transverseMercator(lat0: Double, lon0: Double, k0: Double)
        case lambert(lat0: Double, lon0: Double, lat1: Double, lat2: Double)
        case utm(zone: Int, south: Bool)
    }

    /// Short code such as "CO83-N" or "UTM83-13N".
    public var code: String
    public var name: String
    /// Region used for grouping: a US state, "UTM", or "World".
    public var region: String
    public var datum: String
    public var kind: Kind
    /// False easting/northing in metres.
    public var falseEasting: Double
    public var falseNorthing: Double
    /// The unit the zone is normally used in.
    public var preferredUnit: LinearUnit

    public var id: String { code }

    public var kindName: String {
        switch kind {
        case .transverseMercator: return "Transverse Mercator"
        case .lambert: return "Lambert Conformal Conic"
        case .utm: return "UTM"
        }
    }

    /// The drawing location for this system in the drawing's unit.
    public func geoLocation(unit: LinearUnit) -> GeoLocation {
        let k = unit.metersPerUnit
        let projection: GeoLocation.Projection
        switch kind {
        case .transverseMercator(let lat0, let lon0, let k0): projection = .transverseMercator(lat0: lat0, lon0: lon0, k0: k0, falseEasting: falseEasting / k, falseNorthing: falseNorthing / k)
        case .lambert(let lat0, let lon0, let lat1, let lat2): projection = .lambertConformalConic(lat0: lat0, lon0: lon0, lat1: lat1, lat2: lat2, falseEasting: falseEasting / k, falseNorthing: falseNorthing / k)
        case .utm(let zone, let south): projection = .utm(zone: zone, south: south)
        }
        var g = GeoLocation(projection: projection, name: name)
        g.systemCode = code
        return g
    }
}

public enum CoordinateSystemCatalog {
    static func dms(_ d: Double, _ m: Double = 0, _ s: Double = 0) -> Double { (d < 0 ? -1 : 1) * (abs(d) + m / 60 + s / 3600) }

    /// Every system, state plane zones first (by state), then UTM.
    public static let all: [CoordinateSystem] = statePlane + utm

    public static func system(code: String?) -> CoordinateSystem? {
        guard let code else { return nil }
        return all.first { $0.code == code }
    }

    public static var regions: [String] { var seen: [String] = []; for s in all where !seen.contains(s.region) { seen.append(s.region) }; return seen }

    public static func systems(in region: String) -> [CoordinateSystem] { all.filter { $0.region == region } }

    static let ftUS = LinearUnit.usSurveyFoot, ftIntl = LinearUnit.foot

    static func tm(_ code: String, _ state: String, _ name: String, _ lat0: Double, _ lon0: Double, _ k0: Double, _ fe: Double, _ fn: Double, _ unit: LinearUnit = ftUS) -> CoordinateSystem {
        CoordinateSystem(code: code, name: "NAD83 \(name)", region: state, datum: "NAD83", kind: .transverseMercator(lat0: lat0, lon0: lon0, k0: k0), falseEasting: fe, falseNorthing: fn, preferredUnit: unit)
    }

    static func lcc(_ code: String, _ state: String, _ name: String, _ lat0: Double, _ lon0: Double, _ lat1: Double, _ lat2: Double, _ fe: Double, _ fn: Double, _ unit: LinearUnit = ftUS) -> CoordinateSystem {
        CoordinateSystem(code: code, name: "NAD83 \(name)", region: state, datum: "NAD83", kind: .lambert(lat0: lat0, lon0: lon0, lat1: lat1, lat2: lat2), falseEasting: fe, falseNorthing: fn, preferredUnit: unit)
    }

    /// SPCS83 zones (NOAA NOS NGS 13), metric definitions. Alaska zone 1
    /// (oblique Mercator) is not included.
    public static let statePlane: [CoordinateSystem] = [
        tm("AL83-E", "Alabama", "Alabama East", dms(30, 30), dms(-85, 50), 0.99996, 200000, 0),
        tm("AL83-W", "Alabama", "Alabama West", 30, dms(-87, 30), 0.999933333, 600000, 0),
        tm("AK83-2", "Alaska", "Alaska Zone 2", 54, -142, 0.9999, 500000, 0, ftIntl),
        tm("AK83-3", "Alaska", "Alaska Zone 3", 54, -146, 0.9999, 500000, 0, ftIntl),
        tm("AK83-4", "Alaska", "Alaska Zone 4", 54, -150, 0.9999, 500000, 0, ftIntl),
        tm("AK83-5", "Alaska", "Alaska Zone 5", 54, -154, 0.9999, 500000, 0, ftIntl),
        tm("AK83-6", "Alaska", "Alaska Zone 6", 54, -158, 0.9999, 500000, 0, ftIntl),
        tm("AK83-7", "Alaska", "Alaska Zone 7", 54, -162, 0.9999, 500000, 0, ftIntl),
        tm("AK83-8", "Alaska", "Alaska Zone 8", 54, -166, 0.9999, 500000, 0, ftIntl),
        tm("AK83-9", "Alaska", "Alaska Zone 9", 54, -170, 0.9999, 500000, 0, ftIntl),
        lcc("AK83-10", "Alaska", "Alaska Zone 10", 51, -176, dms(51, 50), dms(53, 50), 1000000, 0, ftIntl),
        tm("AZ83-E", "Arizona", "Arizona East", 31, dms(-110, 10), 0.9999, 213360, 0, ftIntl),
        tm("AZ83-C", "Arizona", "Arizona Central", 31, dms(-111, 55), 0.9999, 213360, 0, ftIntl),
        tm("AZ83-W", "Arizona", "Arizona West", 31, dms(-113, 45), 0.999933333, 213360, 0, ftIntl),
        lcc("AR83-N", "Arkansas", "Arkansas North", dms(34, 20), -92, dms(34, 56), dms(36, 14), 400000, 0),
        lcc("AR83-S", "Arkansas", "Arkansas South", dms(32, 40), -92, dms(33, 18), dms(34, 46), 400000, 400000),
        lcc("CA83-1", "California", "California Zone 1", dms(39, 20), -122, 40, dms(41, 40), 2000000, 500000),
        lcc("CA83-2", "California", "California Zone 2", dms(37, 40), -122, dms(38, 20), dms(39, 50), 2000000, 500000),
        lcc("CA83-3", "California", "California Zone 3", dms(36, 30), dms(-120, 30), dms(37, 4), dms(38, 26), 2000000, 500000),
        lcc("CA83-4", "California", "California Zone 4", dms(35, 20), -119, 36, dms(37, 15), 2000000, 500000),
        lcc("CA83-5", "California", "California Zone 5", dms(33, 30), -118, dms(34, 2), dms(35, 28), 2000000, 500000),
        lcc("CA83-6", "California", "California Zone 6", dms(32, 10), dms(-116, 15), dms(32, 47), dms(33, 53), 2000000, 500000),
        lcc("CO83-N", "Colorado", "Colorado North", dms(39, 20), dms(-105, 30), dms(39, 43), dms(40, 47), 914401.8289, 304800.6096),
        lcc("CO83-C", "Colorado", "Colorado Central", dms(37, 50), dms(-105, 30), dms(38, 27), dms(39, 45), 914401.8289, 304800.6096),
        lcc("CO83-S", "Colorado", "Colorado South", dms(36, 40), dms(-105, 30), dms(37, 14), dms(38, 26), 914401.8289, 304800.6096),
        lcc("CT83", "Connecticut", "Connecticut", dms(40, 50), dms(-72, 45), dms(41, 12), dms(41, 52), 304800.6096, 152400.3048),
        tm("DE83", "Delaware", "Delaware", 38, dms(-75, 25), 0.999995, 200000, 0),
        tm("FL83-E", "Florida", "Florida East", dms(24, 20), -81, 0.999941177, 200000, 0),
        tm("FL83-W", "Florida", "Florida West", dms(24, 20), -82, 0.999941177, 200000, 0),
        lcc("FL83-N", "Florida", "Florida North", 29, dms(-84, 30), dms(29, 35), dms(30, 45), 600000, 0),
        tm("GA83-E", "Georgia", "Georgia East", 30, dms(-82, 10), 0.9999, 200000, 0),
        tm("GA83-W", "Georgia", "Georgia West", 30, dms(-84, 10), 0.9999, 700000, 0),
        tm("HI83-1", "Hawaii", "Hawaii Zone 1", dms(18, 50), dms(-155, 30), 0.999966667, 500000, 0),
        tm("HI83-2", "Hawaii", "Hawaii Zone 2", dms(20, 20), dms(-156, 40), 0.999966667, 500000, 0),
        tm("HI83-3", "Hawaii", "Hawaii Zone 3", dms(21, 10), -158, 0.99999, 500000, 0),
        tm("HI83-4", "Hawaii", "Hawaii Zone 4", dms(21, 50), dms(-159, 30), 0.99999, 500000, 0),
        tm("HI83-5", "Hawaii", "Hawaii Zone 5", dms(21, 40), dms(-160, 10), 1.0, 500000, 0),
        tm("ID83-E", "Idaho", "Idaho East", dms(41, 40), dms(-112, 10), 0.9999473684, 200000, 0),
        tm("ID83-C", "Idaho", "Idaho Central", dms(41, 40), -114, 0.9999473684, 500000, 0),
        tm("ID83-W", "Idaho", "Idaho West", dms(41, 40), dms(-115, 45), 0.999933333, 800000, 0),
        tm("IL83-E", "Illinois", "Illinois East", dms(36, 40), dms(-88, 20), 0.999975, 300000, 0),
        tm("IL83-W", "Illinois", "Illinois West", dms(36, 40), dms(-90, 10), 0.999941177, 700000, 0),
        tm("IN83-E", "Indiana", "Indiana East", dms(37, 30), dms(-85, 40), 0.999966667, 100000, 250000),
        tm("IN83-W", "Indiana", "Indiana West", dms(37, 30), dms(-87, 5), 0.999966667, 900000, 250000),
        lcc("IA83-N", "Iowa", "Iowa North", dms(41, 30), dms(-93, 30), dms(42, 4), dms(43, 16), 1500000, 1000000),
        lcc("IA83-S", "Iowa", "Iowa South", 40, dms(-93, 30), dms(40, 37), dms(41, 47), 500000, 0),
        lcc("KS83-N", "Kansas", "Kansas North", dms(38, 20), -98, dms(38, 43), dms(39, 47), 400000, 0),
        lcc("KS83-S", "Kansas", "Kansas South", dms(36, 40), dms(-98, 30), dms(37, 16), dms(38, 34), 400000, 400000),
        lcc("KY83-N", "Kentucky", "Kentucky North", dms(37, 30), dms(-84, 15), dms(37, 58), dms(38, 58), 500000, 0),
        lcc("KY83-S", "Kentucky", "Kentucky South", dms(36, 20), dms(-85, 45), dms(36, 44), dms(37, 56), 500000, 500000),
        lcc("KY83-1Z", "Kentucky", "Kentucky Single Zone", dms(36, 20), dms(-85, 45), dms(37, 5), dms(38, 40), 1500000, 1000000),
        lcc("LA83-N", "Louisiana", "Louisiana North", dms(30, 30), dms(-92, 30), dms(31, 10), dms(32, 40), 1000000, 0),
        lcc("LA83-S", "Louisiana", "Louisiana South", dms(28, 30), dms(-91, 20), dms(29, 18), dms(30, 42), 1000000, 0),
        lcc("LA83-O", "Louisiana", "Louisiana Offshore", dms(25, 30), dms(-91, 20), dms(26, 10), dms(27, 50), 1000000, 0),
        tm("ME83-E", "Maine", "Maine East", dms(43, 40), dms(-68, 30), 0.9999, 300000, 0),
        tm("ME83-W", "Maine", "Maine West", dms(42, 50), dms(-70, 10), 0.999966667, 900000, 0),
        lcc("MD83", "Maryland", "Maryland", dms(37, 40), -77, dms(38, 18), dms(39, 27), 400000, 0),
        lcc("MA83-M", "Massachusetts", "Massachusetts Mainland", 41, dms(-71, 30), dms(41, 43), dms(42, 41), 200000, 750000),
        lcc("MA83-I", "Massachusetts", "Massachusetts Island", 41, dms(-70, 30), dms(41, 17), dms(41, 29), 500000, 0),
        lcc("MI83-N", "Michigan", "Michigan North", dms(44, 47), -87, dms(45, 29), dms(47, 5), 8000000, 0, ftIntl),
        lcc("MI83-C", "Michigan", "Michigan Central", dms(43, 19), dms(-84, 22), dms(44, 11), dms(45, 42), 6000000, 0, ftIntl),
        lcc("MI83-S", "Michigan", "Michigan South", dms(41, 30), dms(-84, 22), dms(42, 6), dms(43, 40), 4000000, 0, ftIntl),
        lcc("MN83-N", "Minnesota", "Minnesota North", dms(46, 30), dms(-93, 6), dms(47, 2), dms(48, 38), 800000, 100000),
        lcc("MN83-C", "Minnesota", "Minnesota Central", 45, dms(-94, 15), dms(45, 37), dms(47, 3), 800000, 100000),
        lcc("MN83-S", "Minnesota", "Minnesota South", 43, -94, dms(43, 47), dms(45, 13), 800000, 100000),
        tm("MS83-E", "Mississippi", "Mississippi East", dms(29, 30), dms(-88, 50), 0.99995, 300000, 0),
        tm("MS83-W", "Mississippi", "Mississippi West", dms(29, 30), dms(-90, 20), 0.99995, 700000, 0),
        tm("MO83-E", "Missouri", "Missouri East", dms(35, 50), dms(-90, 30), 0.999933333, 250000, 0),
        tm("MO83-C", "Missouri", "Missouri Central", dms(35, 50), dms(-92, 30), 0.999933333, 500000, 0),
        tm("MO83-W", "Missouri", "Missouri West", dms(36, 10), dms(-94, 30), 0.999941177, 850000, 0),
        lcc("MT83", "Montana", "Montana", dms(44, 15), dms(-109, 30), 45, 49, 600000, 0, ftIntl),
        lcc("NE83", "Nebraska", "Nebraska", dms(39, 50), -100, 40, 43, 500000, 0),
        tm("NV83-E", "Nevada", "Nevada East", dms(34, 45), dms(-115, 35), 0.9999, 200000, 8000000),
        tm("NV83-C", "Nevada", "Nevada Central", dms(34, 45), dms(-116, 40), 0.9999, 500000, 6000000),
        tm("NV83-W", "Nevada", "Nevada West", dms(34, 45), dms(-118, 35), 0.9999, 800000, 4000000),
        tm("NH83", "New Hampshire", "New Hampshire", dms(42, 30), dms(-71, 40), 0.999966667, 300000, 0),
        tm("NJ83", "New Jersey", "New Jersey", dms(38, 50), dms(-74, 30), 0.9999, 150000, 0),
        tm("NM83-E", "New Mexico", "New Mexico East", 31, dms(-104, 20), 0.999909091, 165000, 0),
        tm("NM83-C", "New Mexico", "New Mexico Central", 31, dms(-106, 15), 0.9999, 500000, 0),
        tm("NM83-W", "New Mexico", "New Mexico West", 31, dms(-107, 50), 0.999916667, 830000, 0),
        tm("NY83-E", "New York", "New York East", dms(38, 50), dms(-74, 30), 0.9999, 150000, 0),
        tm("NY83-C", "New York", "New York Central", 40, dms(-76, 35), 0.9999375, 250000, 0),
        tm("NY83-W", "New York", "New York West", 40, dms(-78, 35), 0.9999375, 350000, 0),
        lcc("NY83-LI", "New York", "New York Long Island", dms(40, 10), -74, dms(40, 40), dms(41, 2), 300000, 0),
        lcc("NC83", "North Carolina", "North Carolina", dms(33, 45), -79, dms(34, 20), dms(36, 10), 609601.22, 0),
        lcc("ND83-N", "North Dakota", "North Dakota North", 47, dms(-100, 30), dms(47, 26), dms(48, 44), 600000, 0, ftIntl),
        lcc("ND83-S", "North Dakota", "North Dakota South", dms(45, 40), dms(-100, 30), dms(46, 11), dms(47, 29), 600000, 0, ftIntl),
        lcc("OH83-N", "Ohio", "Ohio North", dms(39, 40), dms(-82, 30), dms(40, 26), dms(41, 42), 600000, 0),
        lcc("OH83-S", "Ohio", "Ohio South", 38, dms(-82, 30), dms(38, 44), dms(40, 2), 600000, 0),
        lcc("OK83-N", "Oklahoma", "Oklahoma North", 35, -98, dms(35, 34), dms(36, 46), 600000, 0),
        lcc("OK83-S", "Oklahoma", "Oklahoma South", dms(33, 20), -98, dms(33, 56), dms(35, 14), 600000, 0),
        lcc("OR83-N", "Oregon", "Oregon North", dms(43, 40), dms(-120, 30), dms(44, 20), 46, 2500000, 0, ftIntl),
        lcc("OR83-S", "Oregon", "Oregon South", dms(41, 40), dms(-120, 30), dms(42, 20), 44, 1500000, 0, ftIntl),
        lcc("PA83-N", "Pennsylvania", "Pennsylvania North", dms(40, 10), dms(-77, 45), dms(40, 53), dms(41, 57), 600000, 0),
        lcc("PA83-S", "Pennsylvania", "Pennsylvania South", dms(39, 20), dms(-77, 45), dms(39, 56), dms(40, 58), 600000, 0),
        tm("RI83", "Rhode Island", "Rhode Island", dms(41, 5), dms(-71, 30), 0.99999375, 100000, 0),
        lcc("SC83", "South Carolina", "South Carolina", dms(31, 50), -81, dms(32, 30), dms(34, 50), 609600, 0, ftIntl),
        lcc("SD83-N", "South Dakota", "South Dakota North", dms(43, 50), -100, dms(44, 25), dms(45, 41), 600000, 0),
        lcc("SD83-S", "South Dakota", "South Dakota South", dms(42, 20), dms(-100, 20), dms(42, 50), dms(44, 24), 600000, 0),
        lcc("TN83", "Tennessee", "Tennessee", dms(34, 20), -86, dms(35, 15), dms(36, 25), 600000, 0),
        lcc("TX83-N", "Texas", "Texas North", 34, dms(-101, 30), dms(34, 39), dms(36, 11), 200000, 1000000),
        lcc("TX83-NC", "Texas", "Texas North Central", dms(31, 40), dms(-98, 30), dms(32, 8), dms(33, 58), 600000, 2000000),
        lcc("TX83-C", "Texas", "Texas Central", dms(29, 40), dms(-100, 20), dms(30, 7), dms(31, 53), 700000, 3000000),
        lcc("TX83-SC", "Texas", "Texas South Central", dms(27, 50), -99, dms(28, 23), dms(30, 17), 600000, 4000000),
        lcc("TX83-S", "Texas", "Texas South", dms(25, 40), dms(-98, 30), dms(26, 10), dms(27, 50), 300000, 5000000),
        lcc("UT83-N", "Utah", "Utah North", dms(40, 20), dms(-111, 30), dms(40, 43), dms(41, 47), 500000, 1000000, ftIntl),
        lcc("UT83-C", "Utah", "Utah Central", dms(38, 20), dms(-111, 30), dms(39, 1), dms(40, 39), 500000, 2000000, ftIntl),
        lcc("UT83-S", "Utah", "Utah South", dms(36, 40), dms(-111, 30), dms(37, 13), dms(38, 21), 500000, 3000000, ftIntl),
        tm("VT83", "Vermont", "Vermont", dms(42, 30), dms(-72, 30), 0.999964286, 500000, 0),
        lcc("VA83-N", "Virginia", "Virginia North", dms(37, 40), dms(-78, 30), dms(38, 2), dms(39, 12), 3500000, 2000000),
        lcc("VA83-S", "Virginia", "Virginia South", dms(36, 20), dms(-78, 30), dms(36, 46), dms(37, 58), 3500000, 1000000),
        lcc("WA83-N", "Washington", "Washington North", 47, dms(-120, 50), dms(47, 30), dms(48, 44), 500000, 0),
        lcc("WA83-S", "Washington", "Washington South", dms(45, 20), dms(-120, 30), dms(45, 50), dms(47, 20), 500000, 0),
        lcc("WV83-N", "West Virginia", "West Virginia North", dms(38, 30), dms(-79, 30), 39, dms(40, 15), 600000, 0),
        lcc("WV83-S", "West Virginia", "West Virginia South", 37, -81, dms(37, 29), dms(38, 53), 600000, 0),
        lcc("WI83-N", "Wisconsin", "Wisconsin North", dms(45, 10), -90, dms(45, 34), dms(46, 46), 600000, 0),
        lcc("WI83-C", "Wisconsin", "Wisconsin Central", dms(43, 50), -90, dms(44, 15), dms(45, 30), 600000, 0),
        lcc("WI83-S", "Wisconsin", "Wisconsin South", 42, -90, dms(42, 44), dms(44, 4), 600000, 0),
        tm("WY83-E", "Wyoming", "Wyoming East", dms(40, 30), dms(-105, 10), 0.9999375, 200000, 0),
        tm("WY83-EC", "Wyoming", "Wyoming East Central", dms(40, 30), dms(-107, 20), 0.9999375, 400000, 100000),
        tm("WY83-WC", "Wyoming", "Wyoming West Central", dms(40, 30), dms(-108, 45), 0.9999375, 600000, 0),
        tm("WY83-W", "Wyoming", "Wyoming West", dms(40, 30), dms(-110, 5), 0.9999375, 800000, 100000),
        lcc("PR83", "Puerto Rico & Virgin Islands", "Puerto Rico and Virgin Islands", dms(17, 50), dms(-66, 26), dms(18, 2), dms(18, 26), 200000, 200000),
    ]

    /// UTM zones 1–60 north and south (WGS84/NAD83), metres.
    public static let utm: [CoordinateSystem] = (1...60).flatMap { z -> [CoordinateSystem] in
        [CoordinateSystem(code: "UTM83-\(z)N", name: "UTM Zone \(z) North (\(Double(z * 6 - 186))° to \(Double(z * 6 - 180))°)", region: "UTM", datum: "WGS84 / NAD83", kind: .utm(zone: z, south: false), falseEasting: 500000, falseNorthing: 0, preferredUnit: .meter),
         CoordinateSystem(code: "UTM-\(z)S", name: "UTM Zone \(z) South", region: "UTM", datum: "WGS84", kind: .utm(zone: z, south: true), falseEasting: 500000, falseNorthing: 10_000_000, preferredUnit: .meter)]
    }
}
