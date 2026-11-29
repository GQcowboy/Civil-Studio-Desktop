import Foundation

/// The drawing-level container. In Civil 3D these collections live in the DWG
/// and are shown in the Toolspace Prospector tree in this order.
public struct Project: Codable, Hashable, Sendable {
    public static let formatVersion = 8

    public var formatVersion: Int
    public var name: String
    public var linearUnit: LinearUnit
    /// The volume unit chosen for the drawing; nil = the usual one for its linear unit.
    public var volumeUnitChoice: VolumeUnit?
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
    /// Plain AutoCAD entities (lines, polylines, circles, arcs, points, text, block references).
    public var entities: [DrawingEntity]
    /// Block definitions (the block table).
    public var blocks: [BlockDefinition]
    /// External references (other drawings shown read-only).
    public var xrefs: [ExternalReference]
    /// PDF plan sheets placed under the drawing.
    public var pdfUnderlays: [PdfUnderlay]
    public var pointClouds: [PointCloud]
    /// Stakeouts that were run (what was staked, options, point numbers) for the Stakeout Report.
    public var stakeoutSets: [StakeoutSet]
    /// User-defined point cloud classes (codes 64–255 with a name and colour) shared by every cloud.
    public var pointCloudClasses: [PointCloudClassDefinition]
    /// Plan sheets (pages with a title block and a scaled viewport) for PDF export.
    public var sheets: [PlanSheet]
    /// Title block layouts made with the title block builder.
    public var titleBlocks: [TitleBlockTemplate]
    /// Images kept in the drawing for sheets (logos, imported details).
    public var sheetImages: [SheetImage]
    /// Floor flatness and levelness reports made from point clouds.
    public var floorReports: [FloorFlatnessReport]
    /// Point styles, point label styles and the user's marker designs.
    public var pointDisplay: PointDisplay
    /// Sheets saved as templates.
    public var sheetTemplates: [SheetTemplate]
    /// Objects switched off with the eye in the Prospector (surfaces, alignments, corridors, pipe networks,
    /// blocks, references, point clouds): kept in the drawing, not drawn and not picked.
    public var hidden: HiddenObjects
    /// Kinds of crossing the profile views leave out; nil when every kind shows.
    public var profileCrossingsOff: [ProfileCrossing.Kind]?
    /// Paved areas built from superlines (Sitework ▸ Hardscape).
    public var hardscapes: [Hardscape] = []
    /// The drawing's pavement sections to pick from; nil until one is saved (the stock ones show meanwhile).
    public var pavementSectionLibrary: [PavementSection]?
    /// The drawing's formwork templates; nil until one is saved.
    public var formworkTemplateLibrary: [FormworkTemplate]?
    /// The drawing's curb sections; nil until one is saved.
    public var curbSectionLibrary: [CurbSection]?
    /// The drawing's sealant tube sizes, each with how much joint a tube seals; nil until one is changed.
    public var sealantTubeLibrary: [SealantTube]?
    /// The drawing's crop boxes: upright boxes that crop every point cloud. Nil until one is made (or one
    /// is found on a cloud of an older drawing, where a box belonged to its cloud). See `cropBoxes`.
    public var cropBoxList: [PointCloudCrop]?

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
        self.blocks = []
        self.xrefs = []
        self.pdfUnderlays = []
        self.pointClouds = []
        self.stakeoutSets = []
        self.pointCloudClasses = []
        self.sheets = []
        self.titleBlocks = []
        self.sheetImages = []
        self.pointDisplay = PointDisplay()
        self.floorReports = []
        self.sheetTemplates = []
        self.hidden = HiddenObjects()
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, name, linearUnit, volumeUnitChoice, points, pointGroups, surfaces, alignments, sites, assemblies, corridors, pipeNetworks, pipeCatalog, structureCatalog, descriptionKeys, geoLocation, backgroundMap, mapOpacity, layers, currentLayer, entities, blocks, xrefs, pdfUnderlays, pointClouds, stakeoutSets, pointCloudClasses, sheets, titleBlocks, sheetImages, sheetTemplates, pointDisplay, floorReports, hidden, profileCrossingsOff, hardscapes, pavementSectionLibrary, formworkTemplateLibrary, curbSectionLibrary, sealantTubeLibrary, cropBoxList
    }

    /// Format 1 documents lack the design collections added in format 2.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Drawing1"
        linearUnit = try c.decodeIfPresent(LinearUnit.self, forKey: .linearUnit) ?? .meter
        volumeUnitChoice = try c.decodeIfPresent(VolumeUnit.self, forKey: .volumeUnitChoice)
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
        blocks = try c.decodeIfPresent([BlockDefinition].self, forKey: .blocks) ?? []
        xrefs = try c.decodeIfPresent([ExternalReference].self, forKey: .xrefs) ?? []
        pdfUnderlays = try c.decodeIfPresent([PdfUnderlay].self, forKey: .pdfUnderlays) ?? []
        pointClouds = try c.decodeIfPresent([PointCloud].self, forKey: .pointClouds) ?? []
        stakeoutSets = try c.decodeIfPresent([StakeoutSet].self, forKey: .stakeoutSets) ?? []
        pointCloudClasses = try c.decodeIfPresent([PointCloudClassDefinition].self, forKey: .pointCloudClasses) ?? []
        sheets = try c.decodeIfPresent([PlanSheet].self, forKey: .sheets) ?? []
        titleBlocks = try c.decodeIfPresent([TitleBlockTemplate].self, forKey: .titleBlocks) ?? []
        sheetImages = try c.decodeIfPresent([SheetImage].self, forKey: .sheetImages) ?? []
        sheetTemplates = try c.decodeIfPresent([SheetTemplate].self, forKey: .sheetTemplates) ?? []
        pointDisplay = try c.decodeIfPresent(PointDisplay.self, forKey: .pointDisplay) ?? PointDisplay()
        floorReports = try c.decodeIfPresent([FloorFlatnessReport].self, forKey: .floorReports) ?? []
        hidden = try c.decodeIfPresent(HiddenObjects.self, forKey: .hidden) ?? HiddenObjects()
        profileCrossingsOff = try c.decodeIfPresent([ProfileCrossing.Kind].self, forKey: .profileCrossingsOff)
        hardscapes = try c.decodeIfPresent([Hardscape].self, forKey: .hardscapes) ?? []
        pavementSectionLibrary = try c.decodeIfPresent([PavementSection].self, forKey: .pavementSectionLibrary)
        formworkTemplateLibrary = try c.decodeIfPresent([FormworkTemplate].self, forKey: .formworkTemplateLibrary)
        curbSectionLibrary = try c.decodeIfPresent([CurbSection].self, forKey: .curbSectionLibrary)
        sealantTubeLibrary = try c.decodeIfPresent([SealantTube].self, forKey: .sealantTubeLibrary)
        cropBoxList = try c.decodeIfPresent([PointCloudCrop].self, forKey: .cropBoxList)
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
            if let s = key.pointStyleID, pointDisplay.style(id: s) != nil { points[i].pointStyleID = s }
            if let s = key.labelStyleID, pointDisplay.labelStyle(id: s) != nil { points[i].labelStyleID = s }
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

    // MARK: Shown and hidden objects

    /// Whether an object is switched off (the eye in the Prospector).
    public func isHidden(_ id: UUID) -> Bool { hidden.ids.contains(id) }

    /// Switches objects off or back on. A PDF sheet keeps its own switch (`isOn`), which this sets too.
    public mutating func setHidden(_ ids: [UUID], _ off: Bool) {
        for id in ids {
            if let i = pdfUnderlays.firstIndex(where: { $0.id == id }) { pdfUnderlays[i].isOn = !off; continue }
            if off { hidden.ids.insert(id) } else { hidden.ids.remove(id) }
        }
        forgetHiddenObjectsThatAreGone()
    }

    /// The kinds of crossing the drawing's profile views show (pipes, structures, superlines, alignments,
    /// lot lines, linework): all of them until some are switched off.
    public var profileCrossingKinds: Set<ProfileCrossing.Kind> {
        get { Set(ProfileCrossing.Kind.allCases).subtracting(profileCrossingsOff ?? []) }
        set {
            let off = ProfileCrossing.Kind.allCases.filter { !newValue.contains($0) }
            profileCrossingsOff = off.isEmpty ? nil : off
        }
    }

    /// Whether the eye beside an object in the Prospector is off: hidden, or a PDF sheet that is switched off.
    public func isOff(_ id: UUID) -> Bool { hidden.ids.contains(id) || pdfUnderlays.contains { $0.id == id && !$0.isOn } }

    /// One thing the Prospector can switch off, with the word for what it is.
    public struct Switchable: Hashable, Sendable {
        public var kind: String
        public var name: String
        public var id: UUID
    }

    /// Everything that can be switched off, in the Prospector's order.
    public var switchables: [Switchable] {
        pointGroups.map { Switchable(kind: "point group", name: $0.name, id: $0.id) }
            + surfaces.map { Switchable(kind: "surface", name: $0.name, id: $0.id) }
            + alignments.map { Switchable(kind: "alignment", name: $0.name, id: $0.id) }
            + sites.flatMap { $0.featureLines.map { Switchable(kind: "superline", name: $0.name, id: $0.id) } }
            + corridors.map { Switchable(kind: "corridor", name: $0.name, id: $0.id) }
            + pipeNetworks.map { Switchable(kind: "pipe network", name: $0.name, id: $0.id) }
            + hardscapes.flatMap { h in h.listedLevels.map { Switchable(kind: "surface", name: h.surfaceName($0), id: h.surfaceID($0)) } }
            + hardscapes.map { Switchable(kind: "hardscape", name: $0.name, id: $0.id) }
            + namedBlocks.map { Switchable(kind: "block", name: $0.name, id: $0.id) }
            + xrefs.map { Switchable(kind: "reference", name: $0.name, id: $0.id) }
            + pdfUnderlays.map { Switchable(kind: "PDF", name: $0.name, id: $0.id) }
            + pointClouds.map { Switchable(kind: "point cloud", name: $0.name, id: $0.id) }
    }

    /// What a typed name means: `*` is everything, a kind ("surfaces", "blocks", "pdfs") is all of that kind,
    /// anything else is the objects with that name (letter case aside).
    public func switchables(matching text: String) -> [Switchable] {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return [] }
        let all = switchables
        if t == "*" || t == "all" { return all }
        let named = all.filter { $0.name.lowercased() == t }
        if !named.isEmpty { return named }
        // A site's name is every superline in it.
        if let site = sites.first(where: { $0.name.lowercased() == t }) {
            let ids = Set(site.featureLines.map(\.id))
            return all.filter { $0.kind == "superline" && ids.contains($0.id) }
        }
        let kinds: [String: String] = ["point groups": "point group", "groups": "point group", "surfaces": "surface", "alignments": "alignment", "superlines": "superline", "feature lines": "superline", "corridors": "corridor", "pipe networks": "pipe network", "networks": "pipe network", "hardscapes": "hardscape", "hardscape": "hardscape",
                                       "blocks": "block", "references": "reference", "xrefs": "reference", "pdfs": "PDF", "point clouds": "point cloud", "clouds": "point cloud"]
        guard let kind = kinds[t] else { return [] }
        return all.filter { $0.kind == kind }
    }

    /// The points left out because the eye on a point group is off: a point is drawn while every group it
    /// belongs to is on. So a group's eye takes that group's points whatever other groups they are in, and
    /// the eye on the group of every point (`_All Points`) takes them all.
    public var pointIDsHiddenByGroups: Set<UUID> {
        let off = pointGroups.filter { hidden.ids.contains($0.id) }
        guard !off.isEmpty else { return [] }
        if off.contains(where: \.includeAll) { return Set(points.map(\.id)) }
        let matchers = off.map(PointGroupMatcher.init)
        let asksText = matchers.contains { $0.matchesText }
        var out = Set<UUID>()
        for p in points {
            let text = asksText ? p.rawDescription.uppercased() : ""
            if matchers.contains(where: { $0.contains(p, description: text) }) { out.insert(p.id) }
        }
        return out
    }

    /// The ids still worth keeping: what is hidden and still in the drawing (a deleted object's id is dropped on the next change).
    mutating func forgetHiddenObjectsThatAreGone() {
        guard !hidden.ids.isEmpty else { return }
        var live = Set(pointGroups.map(\.id) + surfaces.map(\.id) + alignments.map(\.id) + corridors.map(\.id) + pipeNetworks.map(\.id) + hardscapes.map(\.id) + blocks.map(\.id) + xrefs.map(\.id) + pointClouds.map(\.id))
        for site in sites { live.insert(site.id); for g in site.gradingGroups { live.insert(g.id) }; for fl in site.featureLines { live.insert(fl.id) } }
        // The surfaces a hardscape lists have eyes of their own.
        for h in hardscapes { for level in h.listedLevels { live.insert(h.surfaceID(level)) } }
        hidden.ids.formIntersection(live)
    }

    /// The pavement sections to pick from: the drawing's own once any has been saved, else the stock ones.
    public var pavementSections: [PavementSection] {
        get { pavementSectionLibrary ?? PavementSection.stock(metric: linearUnit.isMetric) }
        set { pavementSectionLibrary = newValue }
    }

    /// The sealant tube sizes to pick from, with the length of joint each seals: the drawing's own once any
    /// has been changed, else the stock ones.
    public var sealantTubes: [SealantTube] {
        get { sealantTubeLibrary ?? SealantTube.stock(metric: linearUnit.isMetric) }
        set { sealantTubeLibrary = newValue }
    }

    /// The curb sections to pick from: the drawing's own once any has been saved, else the stock ones.
    public var curbSections: [CurbSection] {
        get { curbSectionLibrary ?? CurbSection.stock(metric: linearUnit.isMetric) }
        set { curbSectionLibrary = newValue }
    }

    /// The formwork templates to pick from: the drawing's own once any has been saved, else the stock ones.
    public var formworkTemplates: [FormworkTemplate] {
        get { formworkTemplateLibrary ?? FormworkTemplate.stock(metric: linearUnit.isMetric) }
        set { formworkTemplateLibrary = newValue }
    }

    /// The unit every volume in the drawing is reported in: cubic yards in foot drawings and cubic metres in
    /// metric ones unless another is chosen (Toolspace ▸ Settings).
    public var volumeUnit: VolumeUnit {
        get { volumeUnitChoice ?? .standard(for: linearUnit) }
        set { volumeUnitChoice = newValue == .standard(for: linearUnit) ? nil : newValue }
    }
    /// Formats volumes (drawing units cubed) in the drawing's volume unit.
    public var volumes: VolumeFormat { VolumeFormat(unit: volumeUnit, linear: linearUnit) }
    /// Pricing and weighing units, with volumes shown in the drawing's volume unit.
    public var quantities: QuantityUnits { QuantityUnits(linearUnit, reporting: volumeUnit) }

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
        for e in entities where visible.contains(e.layer.lowercased()) { b = Bounds2D.union(b, bounds(of: e)) }
        return b
    }

    /// Plan extents of an entity; block references are resolved.
    public func bounds(of e: DrawingEntity) -> Bounds2D? {
        guard e.geometry.isInsert else { return e.bounds }
        var b: Bounds2D? = nil
        for r in BlockResolver.resolve(e, in: self) { b = Bounds2D.union(b, r.bounds) }
        return b ?? e.bounds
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

    /// Effective ACI colour of an entity (ByLayer resolved; ByBlock outside a
    /// block falls back to the layer, as AutoCAD draws it white/ByLayer).
    public func effectiveColor(of e: DrawingEntity) -> Int {
        if let c = e.color, c != DrawingEntity.byBlockColor { return c }
        return layer(named: e.layer)?.color ?? 7
    }
    public func effectiveLinetype(of e: DrawingEntity) -> String {
        if let lt = e.linetype, !e.isByBlockLinetype { return lt }
        return layer(named: e.layer)?.linetype ?? "Continuous"
    }

    // MARK: Blocks

    public func block(id: UUID?) -> BlockDefinition? { guard let id else { return nil }; return blocks.first { $0.id == id } }
    public func block(named name: String) -> BlockDefinition? { blocks.first { $0.matches(name: name) } }
    public func blockIndex(_ id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }
    /// Definitions shown to the user (anonymous ones hidden), sorted by name.
    public var namedBlocks: [BlockDefinition] { blocks.filter { !$0.isAnonymous }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    /// A block name free in this drawing ("MH", "MH (1)", …).
    public func uniqueBlockName(_ base: String) -> String { uniqueName(base, existing: blocks.map(\.name)) }

    /// References to a block in model space and inside other blocks.
    public func insertCount(of blockID: UUID) -> Int {
        entities.filter { $0.geometry.blockID == blockID }.count + blocks.reduce(0) { $0 + $1.entities.filter { $0.geometry.blockID == blockID }.count }
    }

    /// Adds or redefines a block (matching by name, case-insensitively) and
    /// returns its id; existing inserts of a redefined block update at once.
    @discardableResult
    public mutating func defineBlock(_ def: BlockDefinition) -> UUID {
        if let i = blocks.firstIndex(where: { $0.matches(name: def.name) }) {
            var d = def; d.id = blocks[i].id
            blocks[i] = d
            return d.id
        }
        blocks.append(def)
        return def.id
    }

    /// Points every reference to `old` at `new` (merging duplicate definitions).
    public mutating func remapBlock(from old: UUID, to new: UUID) {
        func remap(_ e: inout DrawingEntity) { if case .insert(let b, let pl, let a) = e.geometry, b == old { e.geometry = .insert(block: new, placement: pl, attributes: a) } }
        for i in entities.indices { remap(&entities[i]) }
        for bi in blocks.indices { for i in blocks[bi].entities.indices { remap(&blocks[bi].entities[i]) } }
    }

    /// PURGE: drops named blocks nothing references. Returns their names.
    @discardableResult
    public mutating func purgeUnusedBlocks() -> [String] {
        var removed: [String] = []
        var changed = true
        while changed {
            changed = false
            for b in blocks where !b.isAnonymous && insertCount(of: b.id) == 0 {
                blocks.removeAll { $0.id == b.id }; removed.append(b.name); changed = true; break
            }
        }
        return removed
    }

    // MARK: External references

    public func xref(id: UUID?) -> ExternalReference? { guard let id else { return nil }; return xrefs.first { $0.id == id } }
    public func xref(named name: String) -> ExternalReference? { xrefs.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    public func xrefIndex(_ id: UUID) -> Int? { xrefs.firstIndex { $0.id == id } }
    public func uniqueXrefName(_ base: String) -> String { uniqueName(base, existing: xrefs.map(\.name) + blocks.map(\.name)) }

    /// MOVE/ROTATE/SCALE/MIRROR of references adjust their placement.
    public mutating func transformXrefs(_ ids: Set<UUID>, by t: Transform2D) {
        for i in xrefs.indices where ids.contains(xrefs[i].id) { xrefs[i].placement = xrefs[i].placement.applying(t) }
    }

    // MARK: PDF underlays

    public func pdfUnderlay(id: UUID?) -> PdfUnderlay? { guard let id else { return nil }; return pdfUnderlays.first { $0.id == id } }
    public func pdfUnderlayIndex(_ id: UUID) -> Int? { pdfUnderlays.firstIndex { $0.id == id } }
    public func uniquePdfName(_ base: String) -> String { uniqueName(base, existing: pdfUnderlays.map(\.name)) }

    public mutating func transformPdfUnderlays(_ ids: Set<UUID>, by t: Transform2D) {
        for i in pdfUnderlays.indices where ids.contains(pdfUnderlays[i].id) { pdfUnderlays[i] = pdfUnderlays[i].applying(t) }
    }

    // MARK: Point clouds

    public func pointCloud(id: UUID?) -> PointCloud? { guard let id else { return nil }; return pointClouds.first { $0.id == id } }
    public func pointCloudIndex(_ id: UUID) -> Int? { pointClouds.firstIndex { $0.id == id } }
    public func uniquePointCloudName(_ base: String) -> String { uniqueName(base, existing: pointClouds.map(\.name)) }

    public mutating func transformPointClouds(_ ids: Set<UUID>, by t: Transform2D) {
        for i in pointClouds.indices where ids.contains(pointClouds[i].id) { pointClouds[i] = pointClouds[i].applying(t) }
    }

    /// Extents of the loaded, visible point clouds.
    public var pointCloudBounds: Bounds2D? {
        var b: Bounds2D? = nil
        for c in pointClouds where !c.isUnloaded && isLayerVisible(c.layer) { b = Bounds2D.union(b, c.bounds(drawingUnit: linearUnit)) }
        return b
    }

    /// Extents of the visible PDF underlays' frames.
    public var pdfBounds: Bounds2D? {
        var b: Bounds2D? = nil
        for u in pdfUnderlays where u.isOn && isLayerVisible(u.layer) { b = Bounds2D.union(b, u.bounds) }
        return b
    }

    /// Adds a block reference on the current layer (INSERT).
    @discardableResult
    public mutating func insertBlock(_ blockID: UUID, at placement: BlockPlacement, attributes: [AttributeValue]? = nil, layer: String? = nil) -> DrawingEntity? {
        guard let def = block(id: blockID) else { return nil }
        let values = attributes ?? def.defaultAttributeValues
        return addEntity(.insert(block: blockID, placement: placement, attributes: values), layer: layer)
    }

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

    // MARK: Crop boxes

    /// The crops of the drawing: its crop boxes and the boundaries drawn with POINTCLOUDCROP. Each crops
    /// every point cloud: what shows of a cloud is what is inside every one that keeps its inside and
    /// outside every inverted one. (A piece selected out of one cloud is that cloud's own crop.)
    public var drawingCrops: [PointCloudCrop] {
        get { cropBoxList ?? [] }
        set { cropBoxList = newValue }
    }

    /// The crop boxes among the drawing's crops.
    public var cropBoxes: [PointCloudCrop] {
        get { drawingCrops.filter { $0.box != nil } }
        set { cropBoxList = drawingCrops.filter { $0.box == nil } + newValue }
    }

    /// The boundaries among the drawing's crops (rectangles, polygons, circles, elevation limits), in the
    /// order they were made.
    public var cropBoundaries: [PointCloudCrop] {
        get { drawingCrops.filter { $0.box == nil } }
        set { cropBoxList = newValue + drawingCrops.filter { $0.box != nil } }
    }

    public func cropBox(id: UUID?) -> PointCloudCrop? { guard let id else { return nil }; return cropBoxes.first { $0.id == id } }

    /// Puts the drawing's crops on every cloud, as the crops everything that reads a cloud applies
    /// (`PointCloud.cropped(by:)`), so drawing, picking, sections, surfaces, export and the rest need not
    /// know the crops are the drawing's. Call it after any change: it costs nothing when nothing is out of
    /// step. A box or a boundary found on a cloud itself (an older drawing, where a crop belonged to one
    /// cloud) is taken into the drawing's list first, and from then on crops them all.
    public mutating func syncCropBoxes() {
        var found: [PointCloudCrop] = []
        let have = Set(drawingCrops.map(\.id))
        for c in pointClouds {
            // A cloud's copy of the drawing's crop (`ofDrawing`) is not one to take in: a crop deleted from the
            // drawing stays deleted. A piece selected out of a cloud (a volume that is not a box) is its own.
            for crop in c.crops where crop.ofDrawing != true && (crop.box != nil || crop.volume == nil) && !PointCloud.formerStandIns.contains(crop.id)
                && !have.contains(crop.id) && !found.contains(where: { $0.id == crop.id }) { found.append(crop) }
        }
        if !found.isEmpty { drawingCrops += found }
        let crops = drawingCrops
        for i in pointClouds.indices {
            let now = pointClouds[i].cropped(by: crops)
            if now != pointClouds[i] { pointClouds[i] = now }
        }
    }

    // MARK: Raising and lowering (MOVE and COPY between two points that carry elevations)

    public mutating func raiseEntities(_ ids: Set<UUID>, by dz: Double) {
        for i in entities.indices where ids.contains(entities[i].id) { entities[i].elevation += dz }
    }

    public mutating func raisePoints(_ ids: Set<UUID>, by dz: Double) {
        for i in points.indices where ids.contains(points[i].id) { points[i].location.z += dz }
    }

    public mutating func raiseFeatureLines(_ ids: Set<UUID>, by dz: Double) {
        for si in sites.indices { for li in sites[si].featureLines.indices where ids.contains(sites[si].featureLines[li].id) {
            for vi in sites[si].featureLines[li].points.indices { sites[si].featureLines[li].points[vi].z += dz }
        } }
    }

    /// Raises the inverts of whole pipe runs. A structure is raised only when it is named itself: its rim
    /// is the ground's, not the pipe's.
    public mutating func raisePipeRuns(_ ids: Set<UUID>, by dz: Double) {
        for ni in pipeNetworks.indices { for ri in pipeNetworks[ni].runs.indices where ids.contains(pipeNetworks[ni].runs[ri].id) {
            for vi in pipeNetworks[ni].runs[ri].points.indices { pipeNetworks[ni].runs[ri].points[vi].z += dz }
        } }
    }

    /// Raises structures whole: rim, a sump that was set by hand and the inverts set on their ports.
    public mutating func raiseStructures(_ ids: Set<UUID>, by dz: Double) {
        for ni in pipeNetworks.indices { for si in pipeNetworks[ni].structures.indices where ids.contains(pipeNetworks[ni].structures[si].id) {
            pipeNetworks[ni].structures[si].rimElevation += dz
            if let s = pipeNetworks[ni].structures[si].sumpOverride { pipeNetworks[ni].structures[si].sumpOverride = s + dz }
            pipeNetworks[ni].structures[si].portInverts = pipeNetworks[ni].structures[si].portInverts.mapValues { $0 + dz }
        } }
    }

    /// Raises point clouds; their crops and classification regions go with them.
    public mutating func raisePointClouds(_ ids: Set<UUID>, by dz: Double) {
        let up = Transform3D.translation(Point3D(x: 0, y: 0, z: dz))
        for i in pointClouds.indices where ids.contains(pointClouds[i].id) { pointClouds[i] = pointClouds[i].applying(up) }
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

/// The objects switched off in a drawing, by id. Written in a fixed order so a drawing saved twice is the same file.
public struct HiddenObjects: Codable, Hashable, Sendable {
    public var ids: Set<UUID>
    public init(ids: Set<UUID> = []) { self.ids = ids }
    public var isEmpty: Bool { ids.isEmpty }

    public init(from decoder: Decoder) throws {
        ids = Set(try decoder.singleValueContainer().decode([UUID].self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(ids.sorted { $0.uuidString < $1.uuidString })
    }
}
