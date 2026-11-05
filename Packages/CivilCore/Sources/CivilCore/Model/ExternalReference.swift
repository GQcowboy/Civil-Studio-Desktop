import Foundation

/// An external reference (`AcDbBlockTableRecord` with the xref flag): another
/// drawing shown inside this one, read-only, re-read from its file. The
/// referenced content is never stored in the host; only where the file is
/// and how it is placed.
public struct ExternalReference: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Attached xrefs are carried along when this drawing is itself referenced.
        case attach = "Attach"
        /// Overlays are not.
        case overlay = "Overlay"
    }

    public var id: UUID
    /// Reference name (defaults to the file name without extension).
    public var name: String
    /// Path as saved: absolute, or relative to the host drawing's folder when
    /// `isRelative` is set (AutoCAD's "Relative path").
    public var path: String
    public var isRelative: Bool
    public var kind: Kind
    public var placement: BlockPlacement
    /// Layer the reference sits on (off/frozen hides the whole reference).
    public var layer: String
    /// Unloaded references keep their record but draw nothing (XREF Unload).
    public var isUnloaded: Bool
    /// Clip boundary in reference space (XCLIP), nil = unclipped.
    public var clip: ClipBoundary?
    /// Host-side overrides of the reference's layers (VISRETAIN), keyed by
    /// the reference layer's name, case preserved as in the file.
    public var layerOverrides: [String: LayerOverride]
    /// Description shown in the External References palette.
    public var description: String
    /// Draw order among the underlays (PDF sheets, point clouds, references);
    /// higher draws later, nearer the front. See `PointCloud.drawOrder`.
    public var drawOrder: Int

    public init(id: UUID = UUID(), name: String, path: String, isRelative: Bool = false, kind: Kind = .attach, placement: BlockPlacement = BlockPlacement(position: .zero), layer: String = "0", isUnloaded: Bool = false, clip: ClipBoundary? = nil, layerOverrides: [String: LayerOverride] = [:], description: String = "", drawOrder: Int = 0) {
        self.id = id
        self.name = name
        self.path = path
        self.isRelative = isRelative
        self.kind = kind
        self.placement = placement
        self.layer = layer
        self.isUnloaded = isUnloaded
        self.clip = clip
        self.layerOverrides = layerOverrides
        self.description = description
        self.drawOrder = drawOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, isRelative, kind, placement, layer, isUnloaded, clip, layerOverrides, description, drawOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        isRelative = try c.decodeIfPresent(Bool.self, forKey: .isRelative) ?? false
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .attach
        placement = try c.decodeIfPresent(BlockPlacement.self, forKey: .placement) ?? BlockPlacement(position: .zero)
        layer = try c.decodeIfPresent(String.self, forKey: .layer) ?? "0"
        isUnloaded = try c.decodeIfPresent(Bool.self, forKey: .isUnloaded) ?? false
        clip = try c.decodeIfPresent(ClipBoundary.self, forKey: .clip)
        layerOverrides = try c.decodeIfPresent([String: LayerOverride].self, forKey: .layerOverrides) ?? [:]
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        drawOrder = try c.decodeIfPresent(Int.self, forKey: .drawOrder) ?? 0
    }

    /// Reference space → host space.
    public var transform: Transform2D { placement.transform(basePoint: .zero) }

    /// The file this reference points at, given the host drawing's URL
    /// (needed for relative paths; a bare file name is also tried next to the host).
    public func fileURL(hostURL: URL?) -> URL? {
        if !isRelative, path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        guard let host = hostURL else { return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil }
        let folder = host.deletingLastPathComponent()
        return URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL
    }

    /// Prefers a path relative to the host folder when the file is inside it
    /// (or a sibling folder), as AutoCAD's "Relative path" does.
    public static func relativePath(of file: URL, to hostURL: URL?) -> String? {
        guard let host = hostURL else { return nil }
        let base = host.deletingLastPathComponent().standardizedFileURL.pathComponents
        let target = file.standardizedFileURL.pathComponents
        var common = 0
        while common < base.count, common < target.count, base[common] == target[common] { common += 1 }
        guard common >= 2, base.count - common <= 1 else { return nil }   // same folder, a subfolder, or one level up
        let ups = Array(repeating: "..", count: base.count - common)
        let rest = target[common...]
        return (ups + rest).joined(separator: "/")
    }
}

/// XCLIP boundary: a polygon in reference space; `inverted` shows the outside.
public struct ClipBoundary: Hashable, Codable, Sendable {
    public var polygon: [Point2D]
    public var inverted: Bool
    public var isEnabled: Bool

    public init(polygon: [Point2D], inverted: Bool = false, isEnabled: Bool = true) {
        self.polygon = polygon; self.inverted = inverted; self.isEnabled = isEnabled
    }

    public static func rectangle(_ a: Point2D, _ b: Point2D) -> ClipBoundary {
        ClipBoundary(polygon: [Point2D(x: min(a.x, b.x), y: min(a.y, b.y)), Point2D(x: max(a.x, b.x), y: min(a.y, b.y)), Point2D(x: max(a.x, b.x), y: max(a.y, b.y)), Point2D(x: min(a.x, b.x), y: max(a.y, b.y))])
    }

    /// Whether a reference-space point is shown.
    public func shows(_ p: Point2D) -> Bool {
        guard isEnabled, polygon.count >= 3 else { return true }
        return PolygonGeometry.contains(polygon, p) != inverted
    }
}

/// Host-side state of one layer of a reference.
public struct LayerOverride: Hashable, Codable, Sendable {
    public var isOn: Bool
    public var isFrozen: Bool
    public var color: Int?
    public init(isOn: Bool = true, isFrozen: Bool = false, color: Int? = nil) { self.isOn = isOn; self.isFrozen = isFrozen; self.color = color }
}
