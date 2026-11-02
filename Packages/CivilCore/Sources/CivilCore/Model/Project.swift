import Foundation

/// The drawing-level container. In Civil 3D these collections live in the DWG
/// and are shown in the Toolspace Prospector tree in this order.
public struct Project: Codable, Hashable, Sendable {
    public static let formatVersion = 4

    public var formatVersion: Int
    public var name: String
    public var linearUnit: LinearUnit
    public var points: [CogoPoint]
    public var pointGroups: [PointGroup]
    public var surfaces: [TinSurface]
    public var alignments: [Alignment]
    public var sites: [Site]
    public var assemblies: [Assembly]
    public var corridors: [Corridor]
    public var pipeNetworks: [PipeNetwork]
    /// The Pipe Catalog and Structure Catalog the networks draw from.
    public var pipeCatalog: PipeCatalog
    public var structureCatalog: StructureCatalog
    /// Description keys (feature code management) applied to survey points.
    public var descriptionKeys: [DescriptionKey]
    /// Where the drawing is on the Earth (Set Location), for background maps.
    public var geoLocation: GeoLocation?
    /// Background map source name and opacity (see the app's MapSource).
    public var backgroundMap: String
    public var mapOpacity: Double
    /// AutoCAD layers (layer "0" always exists).
    public var layers: [Layer]
    public var currentLayer: String
    /// Plain AutoCAD entities (lines, polylines, circles, arcs, points, text).
    public var entities: [DrawingEntity]

    public init(name: String = "Drawing1", linearUnit: LinearUnit = .meter) {
        self.formatVersion = Project.formatVersion
        self.name = name
        self.linearUnit = linearUnit
        self.points = []
        self.pointGroups = [PointGroup.allPoints()]
        self.surfaces = []
        self.alignments = []
        self.sites = []
        self.assemblies = []
        self.corridors = []
        self.pipeNetworks = []
        self.pipeCatalog = .stock(metric: linearUnit.isMetric)
        self.structureCatalog = .stock(metric: linearUnit.isMetric)
        self.descriptionKeys = DescriptionKey.stock()
        self.geoLocation = nil
        self.backgroundMap = "None"
        self.mapOpacity = 0.8
        self.layers = [Layer.zero()]
        self.currentLayer = "0"
        self.entities = []
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, name, linearUnit, points, pointGroups, surfaces, alignments, sites, assemblies, corridors, pipeNetworks, pipeCatalog, structureCatalog, descriptionKeys, geoLocation, backgroundMap, mapOpacity, layers, currentLayer, entities
    }

    /// Format 1 documents lack the design collections added in format 2.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Drawing1"
        linearUnit = try c.decodeIfPresent(LinearUnit.self, forKey: .linearUnit) ?? .meter
        points = try c.decodeIfPresent([CogoPoint].self, forKey: .points) ?? []
        pointGroups = try c.decodeIfPresent([PointGroup].self, forKey: .pointGroups) ?? [PointGroup.allPoints()]
        surfaces = try c.decodeIfPresent([TinSurface].self, forKey: .surfaces) ?? []
        alignments = try c.decodeIfPresent([Alignment].self, forKey: .alignments) ?? []
        sites = try c.decodeIfPresent([Site].self, forKey: .sites) ?? []
        assemblies = try c.decodeIfPresent([Assembly].self, forKey: .assemblies) ?? []
        corridors = try c.decodeIfPresent([Corridor].self, forKey: .corridors) ?? []
        pipeNetworks = try c.decodeIfPresent([PipeNetwork].self, forKey: .pipeNetworks) ?? []
        pipeCatalog = try c.decodeIfPresent(PipeCatalog.self, forKey: .pipeCatalog) ?? .stock(metric: linearUnit.isMetric)
        structureCatalog = try c.decodeIfPresent(StructureCatalog.self, forKey: .structureCatalog) ?? .stock(metric: linearUnit.isMetric)
        descriptionKeys = try c.decodeIfPresent([DescriptionKey].self, forKey: .descriptionKeys) ?? DescriptionKey.stock()
        geoLocation = try c.decodeIfPresent(GeoLocation.self, forKey: .geoLocation)
        backgroundMap = try c.decodeIfPresent(String.self, forKey: .backgroundMap) ?? "None"
        mapOpacity = try c.decodeIfPresent(Double.self, forKey: .mapOpacity) ?? 0.8
        layers = try c.decodeIfPresent([Layer].self, forKey: .layers) ?? [Layer.zero()]
        if !layers.contains(where: { $0.name == "0" }) { layers.insert(Layer.zero(), at: 0) }
        currentLayer = try c.decodeIfPresent(String.self, forKey: .currentLayer) ?? "0"
        entities = try c.decodeIfPresent([DrawingEntity].self, forKey: .entities) ?? []
        formatVersion = Project.formatVersion
        // Format 3 networks arrive with the pipe types their pipes were drawn with.
        for i in pipeNetworks.indices { absorbPendingTypes(networkIndex: i) }
    }

    /// Applies the description keys to points (all, or the given ids): layer,
    /// full description and point-group membership. Returns how many matched.
    @discardableResult
    public mutating func applyDescriptionKeys(to ids: Set<UUID>? = nil) -> Int {
        var matched = 0
        for i in points.indices where ids == nil || ids!.contains(points[i].id) {
            guard let key = descriptionKeys.first(where: { $0.matches(points[i]) }) else { continue }
            matched += 1
            points[i].fullDescription = key.expand(points[i].rawDescription)
            if !key.layer.isEmpty { points[i].layer = key.layer; _ = ensureLayer(key.layer) }
            if !key.pointGroup.isEmpty {
                if let gi = pointGroups.firstIndex(where: { $0.name == key.pointGroup }) { pointGroups[gi].explicitPointNumbers.insert(points[i].number) }
                else { pointGroups.append(PointGroup(name: key.pointGroup, explicitPointNumbers: [points[i].number])) }
            }
        }
        return matched
    }

    /// Moves a network's pending (imported/migrated) pipe types into the catalog
    /// and makes sure the structure types it references exist.
    public mutating func absorbPendingTypes(networkIndex i: Int) {
        let pending = pipeNetworks[i].pendingPipeTypes
        pipeNetworks[i].pendingPipeTypes = []
        var remap: [UUID: UUID] = [:]
        for t in pending { let id = pipeCatalog.adopt(t); if id != t.id { remap[t.id] = id } }
        if !remap.isEmpty { for ri in pipeNetworks[i].runs.indices { if let n = remap[pipeNetworks[i].runs[ri].pipeTypeID] { pipeNetworks[i].runs[ri].pipeTypeID = n } } }
        for part in pipeNetworks[i].pendingParts where structureCatalog.part(id: part.id) == nil { structureCatalog.parts.append(part) }
        for t in pipeNetworks[i].pendingStructureTypes where structureCatalog.type(id: t.id) == nil {
            var t = t
            t.name = uniqueName(t.name, existing: structureCatalog.types.map(\.name))
            structureCatalog.types.append(t)
        }
        pipeNetworks[i].pendingParts = []; pipeNetworks[i].pendingStructureTypes = []
        structureCatalog.ensureStock(typeIDs: Set(pipeNetworks[i].structures.map(\.structureTypeID)), metric: linearUnit.isMetric)
    }

    /// Appends an imported network, giving it a unique name and absorbing its catalog needs.
    public mutating func add(network: PipeNetwork) {
        var n = network
        n.name = uniqueName(n.name, existing: pipeNetworks.map(\.name))
        pipeNetworks.append(n)
        absorbPendingTypes(networkIndex: pipeNetworks.count - 1)
    }

    /// Changes the drawing unit; untouched stock catalogs switch to the stock
    /// of the new unit so sizes stay sensible.
    public mutating func setLinearUnit(_ u: LinearUnit) {
        let wasMetric = linearUnit.isMetric
        if pipeCatalog == .stock(metric: wasMetric) { pipeCatalog = .stock(metric: u.isMetric) }
        if structureCatalog == .stock(metric: wasMetric) { structureCatalog = .stock(metric: u.isMetric) }
        linearUnit = u
    }

    public var nextPointNumber: Int { (points.map(\.number).max() ?? 0) + 1 }

    public func surface(id: UUID?) -> TinSurface? {
        guard let id else { return nil }
        return surfaces.first { $0.id == id }
    }

    public func pointGroup(id: UUID?) -> PointGroup? {
        guard let id else { return nil }
        return pointGroups.first { $0.id == id }
    }

    public func alignment(id: UUID?) -> Alignment? {
        guard let id else { return nil }
        return alignments.first { $0.id == id }
    }

    public func site(id: UUID?) -> Site? {
        guard let id else { return nil }
        return sites.first { $0.id == id }
    }

    public func assembly(id: UUID?) -> Assembly? {
        guard let id else { return nil }
        return assemblies.first { $0.id == id }
    }

    public func corridor(id: UUID?) -> Corridor? {
        guard let id else { return nil }
        return corridors.first { $0.id == id }
    }

    public func pipeNetwork(id: UUID?) -> PipeNetwork? {
        guard let id else { return nil }
        return pipeNetworks.first { $0.id == id }
    }

    /// Plan extents of everything in the drawing.
    public var bounds: Bounds2D? {
        var b = Bounds2D(points: points.map { $0.location.plan })
        for s in surfaces { b = Bounds2D.union(b, s.bounds) }
        for a in alignments { b = Bounds2D.union(b, Bounds2D(points: a.pis.map(\.location))) }
        for s in sites { b = Bounds2D.union(b, s.bounds) }
        for n in pipeNetworks { b = Bounds2D.union(b, n.bounds) }
        let visible = visibleLayerNames
        for e in entities where visible.contains(e.layer.lowercased()) { b = Bounds2D.union(b, e.bounds) }
        return b
    }

    /// Lower-cased names of layers that are on and thawed (build once per pass;
    /// `layer(named:)` is a linear scan and drawings can have hundreds of layers).
    public var visibleLayerNames: Set<String> { Set(layers.filter { $0.isVisible }.map { $0.name.lowercased() }) }
    public var lockedLayerNames: Set<String> { Set(layers.filter { $0.isLocked }.map { $0.name.lowercased() }) }
    /// Layers keyed by lower-cased name.
    public var layerTable: [String: Layer] { Dictionary(layers.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a }) }

    // MARK: Layers and entities

    public func layer(named name: String) -> Layer? { layers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    public func layerIndex(named name: String) -> Int? { layers.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame } }

    public func isLayerVisible(_ name: String) -> Bool { layer(named: name)?.isVisible ?? true }
    public func isLayerLocked(_ name: String) -> Bool { layer(named: name)?.isLocked ?? false }

    /// Creates the layer if missing and returns its canonical name.
    @discardableResult
    public mutating func ensureLayer(_ name: String, color: Int = 7) -> String {
        if let l = layer(named: name) { return l.name }
        layers.append(Layer(name: name, color: color))
        return name
    }

    public func entity(id: UUID?) -> DrawingEntity? {
        guard let id else { return nil }
        return entities.first { $0.id == id }
    }

    public func entityIndex(_ id: UUID) -> Int? { entities.firstIndex { $0.id == id } }

    /// Entities on visible layers, in draw order.
    public var visibleEntities: [DrawingEntity] { let v = visibleLayerNames; return entities.filter { v.contains($0.layer.lowercased()) } }

    /// Effective ACI colour of an entity (ByLayer resolved).
    public func effectiveColor(of e: DrawingEntity) -> Int { e.color ?? layer(named: e.layer)?.color ?? 7 }
    public func effectiveLinetype(of e: DrawingEntity) -> String { e.linetype ?? layer(named: e.layer)?.linetype ?? "Continuous" }

    /// Adds an entity on the current layer unless it names another one.
    @discardableResult
    public mutating func addEntity(_ geometry: EntityGeometry, layer: String? = nil, color: Int? = nil, elevation: Double = 0) -> DrawingEntity {
        let e = DrawingEntity(layer: layer ?? currentLayer, color: color, elevation: elevation, geometry: geometry)
        entities.append(e)
        return e
    }

    // MARK: Transforms of civil objects (MOVE/COPY/ROTATE/SCALE/MIRROR)

    public mutating func transformPoints(_ ids: Set<UUID>, by t: Transform2D) {
        for i in points.indices where ids.contains(points[i].id) { points[i].location = t.apply(points[i].location) }
    }

    public mutating func transformParcels(_ ids: Set<UUID>, by t: Transform2D) {
        for si in sites.indices { for pi in sites[si].parcels.indices where ids.contains(sites[si].parcels[pi].id) {
            sites[si].parcels[pi].vertices = sites[si].parcels[pi].vertices.map { t.apply($0) }
        } }
    }

    public mutating func transformFeatureLines(_ ids: Set<UUID>, by t: Transform2D) {
        for si in sites.indices { for li in sites[si].featureLines.indices where ids.contains(sites[si].featureLines[li].id) {
            sites[si].featureLines[li].points = sites[si].featureLines[li].points.map { t.apply($0) }
        } }
    }

    public mutating func transformAlignments(_ ids: Set<UUID>, by t: Transform2D) {
        let k = t.scaleFactor
        for i in alignments.indices where ids.contains(alignments[i].id) {
            if let ents = alignments[i].importedEntities {
                alignments[i].importedEntities = ents.map { e in
                    switch e {
                    case .line(let s, let en): return .line(start: t.apply(s), end: t.apply(en))
                    case .arc(let s, let en, let c, let r, let cw, let pi):
                        return .arc(start: t.apply(s), end: t.apply(en), center: t.apply(c), radius: r * k, clockwise: t.isReflection ? !cw : cw, pi: t.apply(pi))
                    }
                }
            } else {
                alignments[i].pis = alignments[i].pis.map { AlignmentPI(location: t.apply($0.location), radius: $0.radius.map { $0 * k }) }
            }
        }
    }

    public mutating func transformStructures(_ ids: Set<UUID>, by t: Transform2D) {
        for ni in pipeNetworks.indices {
            for sid in pipeNetworks[ni].structures.map(\.id) where ids.contains(sid) {
                if let s = pipeNetworks[ni].structure(id: sid) { pipeNetworks[ni].moveStructure(sid, to: t.apply(s.location)) }
            }
        }
    }

    /// Transforms pipe runs in plan; structures sitting on their vertices follow.
    public mutating func transformPipeRuns(_ ids: Set<UUID>, by t: Transform2D) {
        for ni in pipeNetworks.indices {
            for ri in pipeNetworks[ni].runs.indices where ids.contains(pipeNetworks[ni].runs[ri].id) {
                let rid = pipeNetworks[ni].runs[ri].id
                for vi in pipeNetworks[ni].runs[ri].points.indices {
                    pipeNetworks[ni].moveVertex(run: rid, index: vi, to: t.apply(pipeNetworks[ni].runs[ri].points[vi].plan))
                }
            }
        }
    }

    /// Finds a run and its network.
    public func pipeRun(id: UUID?) -> (network: PipeNetwork, run: PipeRun)? {
        guard let id else { return nil }
        for n in pipeNetworks { if let r = n.run(id: id) { return (n, r) } }
        return nil
    }

    public mutating func transformEntities(_ ids: Set<UUID>, by t: Transform2D) {
        for i in entities.indices where ids.contains(entities[i].id) { entities[i] = t.apply(entities[i]) }
    }

    /// Civil 3D rejects duplicate names within a collection.
    public func uniqueName(_ base: String, existing: [String]) -> String {
        if !existing.contains(base) { return base }
        var i = 1
        while existing.contains("\(base) (\(i))") { i += 1 }
        return "\(base) (\(i))"
    }

    /// Adds points, renumbering collisions the way the Civil 3D point import
    /// "Add an offset" / "Sequence from" resolution does.
    public mutating func addPoints(_ incoming: [CogoPoint]) -> Int {
        var used = Set(points.map(\.number))
        var next = nextPointNumber
        var added = 0
        for var p in incoming {
            if used.contains(p.number) {
                while used.contains(next) { next += 1 }
                p.number = next
            }
            used.insert(p.number)
            points.append(p)
            added += 1
        }
        return added
    }

    /// The default site, created on demand (Civil 3D's "Site 1").
    public mutating func defaultSiteIndex() -> Int {
        if sites.isEmpty { sites.append(Site(name: "Site 1")) }
        return 0
    }
}
