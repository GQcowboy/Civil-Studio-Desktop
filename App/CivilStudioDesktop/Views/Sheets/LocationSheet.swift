import SwiftUI
import CivilCore

/// Set Location (Civil 3D's Insert ▸ Location ▸ Set Location and the drawing
/// coordinate system): tells the drawing where it is on the Earth so a
/// background map can be streamed under the plan view.
struct SetLocationSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var mode = 4
    @State private var region = "Colorado"
    @State private var systemCode = "CO83-N"
    @State private var adoptUnit = true
    // Local
    @State private var anchorX = 0.0
    @State private var anchorY = 0.0
    @State private var latitude = 37.7749
    @State private var longitude = -122.4194
    @State private var rotation = 0.0
    // UTM
    @State private var zone = 10
    @State private var south = false
    // TM / LCC
    @State private var lat0 = 0.0
    @State private var lon0 = -123.0
    @State private var k0 = 0.9999
    @State private var lat1 = 0.0
    @State private var lat2 = 0.0
    @State private var falseEasting = 2_000_000.0
    @State private var falseNorthing = 500_000.0
    @State private var map: MapSource = .esriImagery
    @State private var opacity = 0.8
    @State private var name = ""
    /// The drawing's location as it was when this dialog loaded it.
    @State private var opened: GeoLocation??

    private var geo: GeoLocation {
        switch mode {
        case 4: return (CoordinateSystemCatalog.system(code: systemCode) ?? CoordinateSystemCatalog.statePlane[0]).geoLocation(unit: effectiveUnit)
        case 1: return GeoLocation(projection: .utm(zone: zone, south: south), name: name)
        case 2: return GeoLocation(projection: .transverseMercator(lat0: lat0, lon0: lon0, k0: k0, falseEasting: falseEasting, falseNorthing: falseNorthing), name: name)
        case 3: return GeoLocation(projection: .lambertConformalConic(lat0: lat0, lon0: lon0, lat1: lat1, lat2: lat2, falseEasting: falseEasting, falseNorthing: falseNorthing), name: name)
        default: return GeoLocation(projection: .local(anchorX: anchorX, anchorY: anchorY, latitude: latitude, longitude: longitude, rotation: rotation), name: name)
        }
    }

    private var effectiveUnit: LinearUnit {
        if mode == 4, adoptUnit, let cs = CoordinateSystemCatalog.system(code: systemCode) { return cs.preferredUnit }
        return document.project.linearUnit
    }

    var body: some View {
        SheetFrame(title: "Set Location", primary: "Apply", canSubmit: true, onSubmit: {
            if mode == 4 {
                commands.setCoordinateSystem(code: systemCode, adoptUnit: adoptUnit)
                commands.setBackgroundMap(map); commands.setMapOpacity(opacity)
            } else {
                commands.setLocation(geo, map: map, opacity: opacity)
            }
        }, stale: StaleCheck(what: "The drawing's location", changed: { if let o = opened { return document.project.geoLocation != o }; return false }, reload: load)) {
            Picker("Coordinate system", selection: $mode) {
                Text("Catalog: NAD83 state plane or UTM zone").tag(4)
                Text("Local (pick a point and give its latitude/longitude)").tag(0)
                Text("UTM").tag(1)
                Text("Transverse Mercator (state plane TM zone)").tag(2)
                Text("Lambert Conformal Conic (state plane LCC zone)").tag(3)
            }.pickerStyle(.radioGroup)
            Form {
                if mode != 4 { TextField("Name (optional)", text: $name) }
                switch mode {
                case 4:
                    Picker("Region", selection: Binding(get: { region }, set: { region = $0; systemCode = CoordinateSystemCatalog.systems(in: $0).first?.code ?? "" })) {
                        ForEach(CoordinateSystemCatalog.regions, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Zone", selection: $systemCode) {
                        ForEach(CoordinateSystemCatalog.systems(in: region)) { cs in Text("\(cs.name) — \(cs.kindName), \(cs.preferredUnit.abbreviation)").tag(cs.code) }
                    }
                    if let cs = CoordinateSystemCatalog.system(code: systemCode) {
                        LabeledContent("Definition", value: String(format: "%@ · %@ · FE %.3f m · FN %.3f m", cs.datum, cs.kindName, cs.falseEasting, cs.falseNorthing))
                        if cs.preferredUnit != document.project.linearUnit {
                            Toggle("Switch the drawing from \(document.project.linearUnit.abbreviation) to the zone's \(cs.preferredUnit.abbreviation)", isOn: $adoptUnit)
                        }
                    }
                case 1:
                    NumberField(label: "Zone (1–60)", value: Binding(get: { Double(zone) }, set: { zone = max(1, min(60, Int($0))) }), format: "%.0f")
                    Toggle("Southern hemisphere", isOn: $south)
                case 2:
                    NumberField(label: "Latitude of origin (°)", value: $lat0, format: "%.6f")
                    NumberField(label: "Central meridian (°)", value: $lon0, format: "%.6f")
                    NumberField(label: "Scale factor k0", value: $k0, format: "%.6f")
                    NumberField(label: "False easting (\(document.project.linearUnit.abbreviation))", value: $falseEasting, format: "%.3f")
                    NumberField(label: "False northing (\(document.project.linearUnit.abbreviation))", value: $falseNorthing, format: "%.3f")
                case 3:
                    NumberField(label: "Latitude of origin (°)", value: $lat0, format: "%.6f")
                    NumberField(label: "Central meridian (°)", value: $lon0, format: "%.6f")
                    NumberField(label: "Standard parallel 1 (°)", value: $lat1, format: "%.6f")
                    NumberField(label: "Standard parallel 2 (°)", value: $lat2, format: "%.6f")
                    NumberField(label: "False easting (\(document.project.linearUnit.abbreviation))", value: $falseEasting, format: "%.3f")
                    NumberField(label: "False northing (\(document.project.linearUnit.abbreviation))", value: $falseNorthing, format: "%.3f")
                default:
                    NumberField(label: "Drawing point easting", value: $anchorX, format: "%.3f")
                    NumberField(label: "Drawing point northing", value: $anchorY, format: "%.3f")
                    NumberField(label: "…is at latitude (°)", value: $latitude, format: "%.6f")
                    NumberField(label: "…and longitude (°)", value: $longitude, format: "%.6f")
                    NumberField(label: "Drawing north rotation (° clockwise from true north)", value: $rotation, format: "%.3f")
                }
                Picker("Background map", selection: $map) { ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) } }
                HStack { Text("Map opacity"); Slider(value: $opacity, in: 0.1...1); Text(String(format: "%.0f%%", opacity * 100)).frame(width: 40) }
            }.formStyle(.columns)
            let c = document.project.bounds?.center ?? Point2D(x: anchorX, y: anchorY)
            let ll = geo.toLatLon(c, unit: document.project.linearUnit)
            Text(String(format: "Check: the drawing centre (E %.2f, N %.2f) maps to %.6f, %.6f. %@", c.x, c.y, ll.lat, ll.lon, mode == 4 ? "A catalog zone ties the drawing to the published SPCS83/UTM definition; the Toolspace Settings tab offers the same picker, so a fresh drawing can be tied to its zone before anything is drawn." : mode == 0 ? "Local mode suits a site drawn in local or assumed coordinates: pick the point in Local mode by selecting a drawing point first; the map is fitted at that point and rotated as given." : "Coordinates are taken as the drawing's unit on WGS84/NAD83; false easting/northing in that unit.")).font(.caption).foregroundStyle(.secondary).frame(width: 560, alignment: .leading)
        }
        .frame(width: 640)
        .onAppear(perform: load)
    }

    private func load() {
            let p = document.project
            opened = .some(p.geoLocation)
            map = MapSource(rawValue: p.backgroundMap) ?? .esriImagery
            opacity = p.mapOpacity
            if let g = p.geoLocation {
                name = g.name
                if let code = g.systemCode, let cs = CoordinateSystemCatalog.system(code: code) { mode = 4; region = cs.region; systemCode = code }
                switch g.projection {
                case .local(let ax, let ay, let lat, let lon, let rot): if g.systemCode == nil { mode = 0 }; anchorX = ax; anchorY = ay; latitude = lat; longitude = lon; rotation = rot
                case .utm(let z, let s): if g.systemCode == nil { mode = 1 }; zone = z; south = s
                case .transverseMercator(let a, let b, let k, let fe, let fn): if g.systemCode == nil { mode = 2 }; lat0 = a; lon0 = b; k0 = k; falseEasting = fe; falseNorthing = fn
                case .lambertConformalConic(let a, let b, let c1, let c2, let fe, let fn): if g.systemCode == nil { mode = 3 }; lat0 = a; lon0 = b; lat1 = c1; lat2 = c2; falseEasting = fe; falseNorthing = fn
                }
            } else {
                // Anchor on the selected point or the drawing centre; guess a UTM zone from the longitude.
                if case .point(let id)? = viewState.selection, let pt = p.points.first(where: { $0.id == id }) { anchorX = pt.location.x; anchorY = pt.location.y }
                else if let c = p.bounds?.center { anchorX = c.x; anchorY = c.y }
                zone = GeoLocation.utmZone(longitude: longitude)
            }
    }
}
