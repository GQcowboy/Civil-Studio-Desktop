import Foundation
import AppKit
import CivilCore

/// Background map tile sources (Civil 3D's Bing/Esri map underlay).
enum MapSource: String, CaseIterable, Identifiable, Codable {
    case none = "None"
    case esriImagery = "Esri World Imagery"
    case esriStreets = "Esri Streets"
    case esriTopo = "Esri Topographic"
    case osm = "OpenStreetMap"
    case usgsImagery = "USGS Imagery"
    case usgsTopo = "USGS Topo"

    var id: String { rawValue }

    /// {z}/{x}/{y} URL template.
    var template: String? {
        switch self {
        case .none: return nil
        case .esriImagery: return "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"
        case .esriStreets: return "https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}"
        case .esriTopo: return "https://server.arcgisonline.com/ArcGIS/rest/services/World_Topo_Map/MapServer/tile/{z}/{y}/{x}"
        case .osm: return "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
        case .usgsImagery: return "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}"
        case .usgsTopo: return "https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}"
        }
    }

    var attribution: String {
        switch self {
        case .none: return ""
        case .esriImagery: return "Imagery © Esri, Maxar, Earthstar Geographics, and the GIS User Community"
        case .esriStreets, .esriTopo: return "© Esri, HERE, Garmin, FAO, NOAA, USGS and others"
        case .osm: return "© OpenStreetMap contributors"
        case .usgsImagery, .usgsTopo: return "USGS The National Map"
        }
    }

    var maxZoom: Int {
        switch self {
        case .none: return 0
        case .osm: return 19
        case .usgsImagery, .usgsTopo: return 16
        default: return 19
        }
    }

    func url(z: Int, x: Int, y: Int) -> URL? {
        guard let t = template else { return nil }
        return URL(string: t.replacingOccurrences(of: "{z}", with: "\(z)").replacingOccurrences(of: "{x}", with: "\(x)").replacingOccurrences(of: "{y}", with: "\(y)"))
    }
}

/// Fetches and caches map tiles (memory + ~/Library/Caches) and tells the
/// view to redraw when one arrives.
final class TileCache {
    static let shared = TileCache()

    struct Key: Hashable { var source: MapSource; var z: Int; var x: Int; var y: Int }

    private var memory: [Key: CGImage] = [:]
    private var order: [Key] = []
    private var pending: Set<Key> = []
    private var failed: [Key: Date] = [:]
    private let session: URLSession
    private let diskRoot: URL
    var onTileLoaded: (() -> Void)?
    var pendingCount: Int { pending.count }

    private init() {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = ["User-Agent": "CivilStudioDesktop/0.1 (macOS; background map underlay)"]
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        diskRoot = caches.appendingPathComponent("CivilStudioDesktop/tiles", isDirectory: true)
    }

    func image(for key: Key) -> CGImage? {
        if let img = memory[key] { return img }
        let file = diskURL(key)
        if let data = try? Data(contentsOf: file), let img = Self.decode(data) {
            store(key, img)
            return img
        }
        request(key)
        return nil
    }

    private func diskURL(_ k: Key) -> URL {
        diskRoot.appendingPathComponent("\(k.source.rawValue.replacingOccurrences(of: " ", with: "_"))/\(k.z)/\(k.x)", isDirectory: true).appendingPathComponent("\(k.y).img")
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private func store(_ key: Key, _ img: CGImage) {
        memory[key] = img
        order.append(key)
        if order.count > 600 { let old = order.removeFirst(); memory[old] = nil }
    }

    private func request(_ key: Key) {
        guard !pending.contains(key), let url = key.source.url(z: key.z, x: key.x, y: key.y) else { return }
        if let t = failed[key], Date().timeIntervalSince(t) < 60 { return }
        pending.insert(key)
        session.dataTask(with: url) { [weak self] data, response, _ in
            guard let self else { return }
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async {
                self.pending.remove(key)
                if ok, let data, let img = Self.decode(data) {
                    self.store(key, img)
                    let file = self.diskURL(key)
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file)
                } else {
                    self.failed[key] = Date()
                }
                self.onTileLoaded?()
            }
        }.resume()
    }
}
