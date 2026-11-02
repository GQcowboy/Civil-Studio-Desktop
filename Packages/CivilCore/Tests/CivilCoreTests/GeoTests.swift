import XCTest
@testable import CivilCore

final class GeoTests: XCTestCase {
    func testUTMKnownPoint() {
        // 105°W is zone 13's central meridian: easting is the false easting and
        // northing the scaled meridian arc to 40°N (4,429,529 m × 0.9996).
        let g = GeoLocation(projection: .utm(zone: 13, south: false))
        let p = g.fromLatLon(lat: 40, lon: -105, unit: .meter)
        XCTAssertEqual(p.x, 500_000, accuracy: 1e-6)
        XCTAssertEqual(p.y, 4_427_757, accuracy: 2)
        let east = g.fromLatLon(lat: 40, lon: -104, unit: .meter)
        XCTAssertEqual(east.x, 585_360, accuracy: 100)
        let back = g.toLatLon(p, unit: .meter)
        XCTAssertEqual(back.lat, 40, accuracy: 1e-7)
        XCTAssertEqual(back.lon, -105, accuracy: 1e-7)
        // Central meridian maps to the false easting; feet scale the numbers.
        XCTAssertEqual(g.fromLatLon(lat: 40, lon: -105, unit: .foot).x, p.x / 0.3048, accuracy: 1e-3)
        XCTAssertEqual(GeoLocation(projection: .utm(zone: 13, south: false)).fromLatLon(lat: 40, lon: -105, unit: .meter).x, p.x, accuracy: 1e-9)
        XCTAssertEqual(GeoLocation.utmZone(longitude: -105), 13)
        XCTAssertEqual(GeoLocation.utmZone(longitude: 0.5), 31)
    }

    func testLambertRoundTripAndOrigin() {
        // Colorado North (NAD83, US survey feet): lat0 39.333333, lon0 -105.5, parallels 39.716667 / 40.783333, FE 3,000,000 ft, FN 1,000,000 ft.
        let g = GeoLocation(projection: .lambertConformalConic(lat0: 39.3333333333, lon0: -105.5, lat1: 39.7166666667, lat2: 40.7833333333, falseEasting: 3_000_000, falseNorthing: 1_000_000))
        let origin = g.fromLatLon(lat: 39.3333333333, lon: -105.5, unit: .usSurveyFoot)
        XCTAssertEqual(origin.x, 3_000_000, accuracy: 0.01)
        XCTAssertEqual(origin.y, 1_000_000, accuracy: 0.01)
        let p = g.fromLatLon(lat: 40.0150, lon: -105.2705, unit: .usSurveyFoot)   // Boulder
        XCTAssertEqual(p.x, 3_064_000, accuracy: 3_000)
        XCTAssertEqual(p.y, 1_248_000, accuracy: 3_000)
        let back = g.toLatLon(p, unit: .usSurveyFoot)
        XCTAssertEqual(back.lat, 40.0150, accuracy: 1e-7)
        XCTAssertEqual(back.lon, -105.2705, accuracy: 1e-7)
    }

    func testTransverseMercatorRoundTrip() {
        let g = GeoLocation(projection: .transverseMercator(lat0: 30, lon0: -100, k0: 0.9999, falseEasting: 200_000, falseNorthing: 0))
        let p = g.fromLatLon(lat: 31.2, lon: -99.1, unit: .meter)
        let back = g.toLatLon(p, unit: .meter)
        XCTAssertEqual(back.lat, 31.2, accuracy: 1e-8)
        XCTAssertEqual(back.lon, -99.1, accuracy: 1e-8)
        XCTAssertEqual(g.fromLatLon(lat: 30, lon: -100, unit: .meter).x, 200_000, accuracy: 1e-6)
    }

    func testLocalTangentPlane() {
        // Drawing +Y is 30° clockwise of north; 100 m "up" the drawing is 100 m at azimuth 30°.
        let g = GeoLocation(projection: .local(anchorX: 1000, anchorY: 2000, latitude: 45, longitude: -90, rotation: 30))
        let ll = g.toLatLon(Point2D(x: 1000, y: 2100), unit: .meter)
        let (mlat, mlon) = GeoLocation.metersPerDegree(45)
        XCTAssertEqual((ll.lat - 45) * mlat, 100 * cos(30 * Double.pi / 180), accuracy: 0.01)
        XCTAssertEqual((ll.lon + 90) * mlon, 100 * sin(30 * Double.pi / 180), accuracy: 0.01)
        let back = g.fromLatLon(lat: ll.lat, lon: ll.lon, unit: .meter)
        XCTAssertEqual(back.x, 1000, accuracy: 1e-6)
        XCTAssertEqual(back.y, 2100, accuracy: 1e-6)
    }

    func testWebMercatorTiles() {
        let t = WebMercator.tile(lat: 0, lon: 0, zoom: 1)
        XCTAssertEqual(t.x, 1, accuracy: 1e-9); XCTAssertEqual(t.y, 1, accuracy: 1e-9)
        let ll = WebMercator.latLon(x: 1, y: 1, zoom: 1)
        XCTAssertEqual(ll.lat, 0, accuracy: 1e-9); XCTAssertEqual(ll.lon, 0, accuracy: 1e-9)
        XCTAssertEqual(WebMercator.metersPerPixel(lat: 0, zoom: 0), 156_543.03, accuracy: 0.1)
        XCTAssertEqual(WebMercator.zoom(forMetersPerPixel: 0.6, lat: 0, maxZoom: 19), 18)
    }
}

final class CoordinateSystemTests: XCTestCase {
    func testCatalogCoversEveryStateAndUTM() {
        let states = Set(CoordinateSystemCatalog.statePlane.map(\.region))
        XCTAssertEqual(states.count, 51)  // 50 states + Puerto Rico & VI (Alaska zone 1 excluded)
        XCTAssertEqual(CoordinateSystemCatalog.utm.count, 120)
        XCTAssertEqual(Set(CoordinateSystemCatalog.all.map(\.code)).count, CoordinateSystemCatalog.all.count)
        XCTAssertNotNil(CoordinateSystemCatalog.system(code: "TX83-C"))
    }

    func testColoradoNorthInSurveyFeet() {
        let cs = CoordinateSystemCatalog.system(code: "CO83-N")!
        let g = cs.geoLocation(unit: .usSurveyFoot)
        XCTAssertEqual(g.systemCode, "CO83-N")
        // The zone origin lands on the false easting/northing in US survey feet (3,000,000 / 1,000,000).
        let o = g.fromLatLon(lat: 39.3333333333, lon: -105.5, unit: .usSurveyFoot)
        XCTAssertEqual(o.x, 3_000_000, accuracy: 0.01)
        XCTAssertEqual(o.y, 1_000_000, accuracy: 0.01)
        // Denver's Union Station is near E 3,142,000 N 1,702,000 ft in Colorado Central... check North zone keeps the point sane and round-trips.
        let p = g.fromLatLon(lat: 39.7527, lon: -105.0, unit: .usSurveyFoot)
        let back = g.toLatLon(p, unit: .usSurveyFoot)
        XCTAssertEqual(back.lat, 39.7527, accuracy: 1e-7)
        XCTAssertEqual(back.lon, -105.0, accuracy: 1e-7)
    }

    func testArizonaEastInternationalFeet() {
        let cs = CoordinateSystemCatalog.system(code: "AZ83-E")!
        let g = cs.geoLocation(unit: .foot)
        let o = g.fromLatLon(lat: 31, lon: -110.1666666667, unit: .foot)
        XCTAssertEqual(o.x, 700_000, accuracy: 0.01)
        XCTAssertEqual(o.y, 0, accuracy: 0.01)
    }
}
