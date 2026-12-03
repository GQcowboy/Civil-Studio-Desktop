import SwiftUI
import UniformTypeIdentifiers
import CivilCore

extension UTType {
    /// The native `.civil` drawing (binary container, see `ProjectCodec`).
    static let civilDrawing = UTType(exportedAs: "com.civilstudio.drawing")
    /// The pre-0.2 plain-JSON `.civilstudio` drawing; still opened, and
    /// saved back as JSON so older builds can read it until Save As… .civil.
    static let civilStudioProject = UTType(exportedAs: "com.civilstudio.project")
    /// AutoCAD drawings, opened as new drawings and never written back.
    static let dwg = UTType(importedAs: "com.autodesk.dwg")
    static let dxf = UTType(importedAs: "com.autodesk.dxf")
    /// The CAD files Import, references and Insert Drawing take.
    static let cadDrawings: [UTType] = [.dwg, .dxf]
}

/// The drawing. `ReferenceFileDocument` so the views share one observable
/// object; mutations go through `mutate` so they are undoable.
final class ProjectDocument: ReferenceFileDocument, ObservableObject {
    typealias Snapshot = Project

    static var readableContentTypes: [UTType] { [.civilDrawing, .civilStudioProject, .dwg, .dxf] }
    static var writableContentTypes: [UTType] { [.civilDrawing, .civilStudioProject] }

    @Published var project: Project { didSet { projectGeneration &+= 1 } }
    /// Goes up whenever the drawing changes, so what is worked out from it can be kept until it does.
    private(set) var projectGeneration = 0
    let viewState = ViewState()
    let cache = DerivedCache()
    /// Where the document is saved (set by the DocumentGroup); external
    /// references with relative paths resolve against its folder.
    var fileURL: URL? {
        didSet { if fileURL?.standardizedFileURL != oldValue?.standardizedFileURL { xrefs.invalidate(); pointClouds.invalidate() } }
    }
    lazy var xrefs = XrefCache(document: self)
    lazy var pointClouds = PointCloudCache(document: self)
    lazy var commands = AppCommands(document: self)
    lazy var engine = CommandEngine(document: self)
    weak var undoManager: UndoManager?
    /// Project state when the running CAD command started (one undo step per command).
    private var transactionBefore: Project?

    init() {
        project = Project()
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        if configuration.contentType == .dwg || configuration.contentType == .dxf || CADFileReader.isDWG(data) {
            // A DWG or DXF opens as a new drawing holding its contents; saving asks for a .civil file.
            let name = (configuration.file.filename ?? configuration.file.preferredFilename).map { ($0 as NSString).deletingPathExtension } ?? "Drawing"
            do {
                // A drawing that does not say its unit is taken to be in feet where feet are the custom, else metres.
                let assumed: LinearUnit = Locale.current.measurementSystem == .us ? .foot : .meter
                let opened = try CADFileReader.project(data: data, name: name, defaultUnit: assumed)
                project = opened.project
                let unitNote = opened.result.unit == nil ? " Its unit is not known, so it is taken to be in \(assumed == .foot ? "feet" : "metres") (Toolspace ▸ Settings ▸ Linear units changes that)." : ""
                importNote = "Opened \(CADFileReader.describe(data)) \(name): \(opened.result.entities.count) entities on \(opened.result.layers.count) layers, \(opened.result.blocks.count) block definition(s), \(opened.result.insertCount) block reference(s). " + opened.result.warnings.joined(separator: " ") + unitNote + " Save keeps it as a .civil drawing; the original file is not changed."
            } catch {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "\(error)", NSLocalizedFailureReasonErrorKey: "\(error)"])
            }
        } else {
            project = try ProjectCodec.decode(data)
        }
        // A drawing from before crop boxes were the drawing's: the boxes on its clouds become the drawing's.
        project.syncCropBoxes()
    }

    /// What opening a DWG or DXF brought in, shown on the command line of the new window.
    var importNote: String?

    func snapshot(contentType: UTType) throws -> Project {
        if viewState.blockEdit != nil { throw BlockEditorOpenError() }
        return project
    }

    struct BlockEditorOpenError: LocalizedError {
        var errorDescription: String? { "The Block Editor is open. Save the block (BSAVE) and close it (BCLOSE) before saving the drawing." }
    }

    func fileWrapper(snapshot: Project, configuration: WriteConfiguration) throws -> FileWrapper {
        // Only the app's own formats are ever written: a DWG or DXF that was opened is never overwritten.
        guard configuration.contentType == .civilDrawing || configuration.contentType == .civilStudioProject else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let data = configuration.contentType == .civilStudioProject ? try ProjectCodec.encodeJSON(snapshot) : try ProjectCodec.encode(snapshot)
        return FileWrapper(regularFileWithContents: data)
    }

    /// Applies an undoable change. The undo registration stores the previous
    /// value of the whole project; drawings in this slice are small enough.
    func mutate(_ actionName: String, _ change: (inout Project) -> Void) {
        if transactionBefore != nil { editInTransaction(change); return }
        let before = project
        var after = project
        change(&after)
        after.syncCropBoxes()
        guard after != before else { return }
        project = after
        register(actionName, before: before, after: after)
    }

    /// Set while an agent's call is being carried out: each change registered then is its own step to undo.
    /// The undo manager puts everything registered between two events of the user's into one step, and an
    /// agent's calls arrive with no such event between them (the user is watching, not clicking): left to
    /// that, a whole run of calls would undo as one.
    var isolatesUndo = false

    private func register(_ actionName: String, before: Project, after: Project) {
        guard let undo = undoManager else { return }
        // Grouped by hand, round just this registration. Only when no group is open: one that is belongs to
        // something still going on, and this goes with it.
        let alone = isolatesUndo && undo.groupsByEvent && undo.groupingLevel == 0
        if alone { undo.groupsByEvent = false; undo.beginUndoGrouping() }
        undo.registerUndo(withTarget: self) { doc in
            doc.restore(before, redoTo: after, actionName: actionName)
        }
        undo.setActionName(actionName)
        if alone { undo.endUndoGrouping(); undo.groupsByEvent = true }
    }

    // MARK: Command transactions

    func beginTransaction() {
        if transactionBefore == nil { transactionBefore = project }
    }

    /// Applies a change inside the open transaction (or as its own undo step).
    func editInTransaction(_ change: (inout Project) -> Void) {
        guard transactionBefore != nil else { mutate("Edit", change); return }
        var after = project
        change(&after)
        after.syncCropBoxes()
        if after != project { project = after }
    }

    /// Registers the whole transaction as one undoable action.
    func commitTransaction(_ actionName: String) {
        guard let before = transactionBefore else { return }
        transactionBefore = nil
        let after = project
        guard after != before else { return }
        register(actionName, before: before, after: after)
    }

    /// Drops the open transaction without registering anything (UNDO/REDO commands).
    func abortTransaction() { transactionBefore = nil }

    var hasOpenTransaction: Bool { transactionBefore != nil }

    private func restore(_ value: Project, redoTo redo: Project, actionName: String) {
        project = value
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.restore(redo, redoTo: value, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: Hidden objects

    private var switchedOffMemo: (generation: Int, refs: Set<EntityRef>)?
    /// What crosses each profile showing, found once per state of the drawing (see `profileCrossings`).
    var crossingMemo: (generation: Int, found: [String: [ProfileCrossing]]) = (-1, [:])

    /// What is switched off in the Prospector, as the references the views draw and pick by: a network is its
    /// pipes and structures, a block is every reference to it in model space, a point group is its points. (Surfaces and corridors have no
    /// reference; the views ask `project.isHidden` for those.)
    var switchedOffRefs: Set<EntityRef> {
        if let m = switchedOffMemo, m.generation == projectGeneration { return m.refs }
        let p = project, off = p.hidden.ids
        var refs: Set<EntityRef> = []
        if !off.isEmpty {
            for id in p.pointIDsHiddenByGroups { refs.insert(.cogoPoint(id)) }
            for x in p.xrefs where off.contains(x.id) { refs.insert(.xref(x.id)) }
            for c in p.pointClouds where off.contains(c.id) { refs.insert(.pointCloud(c.id)) }
            for a in p.alignments where off.contains(a.id) { refs.insert(.alignment(a.id)) }
            for s in p.sites { for fl in s.featureLines where off.contains(fl.id) { refs.insert(.featureLine(site: s.id, line: fl.id)) } }
            for n in p.pipeNetworks where off.contains(n.id) {
                for r in n.runs { refs.insert(.pipeRun(network: n.id, run: r.id)) }
                for s in n.structures { refs.insert(.structure(network: n.id, structure: s.id)) }
            }
            if p.blocks.contains(where: { off.contains($0.id) }) {
                for e in p.entities { if let b = e.geometry.blockID, off.contains(b) { refs.insert(.drawing(e.id)) } }
            }
        }
        switchedOffMemo = (projectGeneration, refs)
        return refs
    }

    private var groupCountMemo: (generation: Int, counts: [UUID: Int])?
    /// How many points each point group has, counted once per state of the drawing (the Prospector shows
    /// the counts, and is drawn far more often than the points change).
    func pointCount(in group: PointGroup) -> Int {
        if let m = groupCountMemo, m.generation == projectGeneration { return m.counts[group.id] ?? 0 }
        let p = project
        let matchers = p.pointGroups.map(PointGroupMatcher.init)
        var counts = [Int](repeating: 0, count: matchers.count)
        let asksText = matchers.contains { $0.matchesText }
        for pt in p.points {
            let text = asksText ? pt.rawDescription.uppercased() : ""
            for (i, m) in matchers.enumerated() where m.contains(pt, description: text) { counts[i] += 1 }
        }
        let byID = Dictionary(zip(p.pointGroups.map(\.id), counts), uniquingKeysWith: { a, _ in a })
        groupCountMemo = (projectGeneration, byID)
        return byID[group.id] ?? 0
    }

    private var groupMemberMemo: (generation: Int, members: [UUID: [CogoPoint]]) = (-1, [:])
    /// The points of a point group, in the drawing's order, found once per state of the drawing and only
    /// for the groups that are asked about (the Prospector asks for the ones that are open).
    func pointMembers(in group: PointGroup) -> [CogoPoint] {
        if groupMemberMemo.generation != projectGeneration { groupMemberMemo = (projectGeneration, [:]) }
        if let m = groupMemberMemo.members[group.id] { return m }
        let found = group.members(in: project.points)
        groupMemberMemo.members[group.id] = found
        return found
    }

    /// Everything not to draw or pick: hidden for now (Hide Objects, Isolate) and switched off in the Prospector.
    var hiddenRefs: Set<EntityRef> {
        let off = switchedOffRefs, now = viewState.hiddenRefs
        return off.isEmpty ? now : (now.isEmpty ? off : now.union(off))
    }

    // MARK: Lookups

    func surface(_ id: UUID?) -> TinSurface? { project.surface(id: id) ?? derivedSurfaces.first { $0.id == id } }
    func alignment(_ id: UUID?) -> Alignment? { project.alignment(id: id) }
    func site(_ id: UUID?) -> Site? { project.site(id: id) }
    func corridor(_ id: UUID?) -> Corridor? { project.corridor(id: id) }
    func assembly(_ id: UUID?) -> Assembly? { project.assembly(id: id) }
    func pipeNetwork(_ id: UUID?) -> PipeNetwork? { project.pipeNetwork(id: id) }
    func entity(_ id: UUID?) -> DrawingEntity? { project.entity(id: id) }

    func alignmentIndex(_ id: UUID) -> Int? { project.alignments.firstIndex { $0.id == id } }
    func surfaceIndex(_ id: UUID) -> Int? { project.surfaces.firstIndex { $0.id == id } }
    func siteIndex(_ id: UUID) -> Int? { project.sites.firstIndex { $0.id == id } }
    func corridorIndex(_ id: UUID) -> Int? { project.corridors.firstIndex { $0.id == id } }
    func assemblyIndex(_ id: UUID) -> Int? { project.assemblies.firstIndex { $0.id == id } }
    func networkIndex(_ id: UUID) -> Int? { project.pipeNetworks.firstIndex { $0.id == id } }

    func profile(alignment aid: UUID, profile pid: UUID) -> Profile? {
        alignment(aid)?.profiles.first { $0.id == pid }
    }

    func geometry(for alignmentID: UUID) -> AlignmentGeometry? {
        alignment(alignmentID).map { cache.geometry(for: $0) }
    }

    func corridorModel(_ id: UUID) -> CorridorModel? {
        corridor(id).map { cache.corridorModel(for: $0, project: project) }
    }

    func gradingModel(site sid: UUID, group gid: UUID) -> GradingGroupModel? {
        guard let s = site(sid), let g = s.gradingGroups.first(where: { $0.id == gid }) else { return nil }
        return cache.gradingModel(for: g, site: s, project: project)
    }

    /// Corridor and grading surfaces (derived, always current).
    var derivedSurfaces: [TinSurface] { cache.derivedSurfaces(project: project) }

    /// Every surface the Volumes dashboard and 3D view can use.
    var allSurfaces: [TinSurface] { project.surfaces + derivedSurfaces }

    /// The alignment whose profile view should show: the selected one, or the
    /// baseline of the selected corridor, or the reference alignment of the
    /// selected pipe network.
    /// What the profile view is showing, as a name its zoom and pan are kept under: a quick profile (by its
    /// line), else the alignment in context.
    var profileSubject: String? {
        if let qp = viewState.quickProfile {
            let a = qp.path.points.first, b = qp.path.points.last
            return String(format: "quick %.4f %.4f %.4f %.4f %.4f", qp.length, a?.x ?? 0, a?.y ?? 0, b?.x ?? 0, b?.y ?? 0)
        }
        return contextAlignmentID?.uuidString
    }

    /// The profile view's zoom and pan, when it is for what the view is showing now.
    var profileViewport: ProfileViewport? {
        guard let v = viewState.profileViewport, v.subject == profileSubject else { return nil }
        return v
    }

    var contextAlignmentID: UUID? {
        guard let sel = viewState.selection else { return nil }
        if let a = sel.alignmentID { return a }
        if let c = sel.corridorID { return corridor(c)?.baselines.first?.alignmentID }
        if let n = sel.networkID { return pipeNetwork(n)?.referenceAlignmentID }
        return nil
    }

    /// Elevation at a plan point from the first surface that covers it
    /// (Civil 3D's coordinate tracker uses the "current" surface; we pick
    /// the selected one first).
    func elevation(at p: Point2D) -> (Double, TinSurface)? {
        var ordered = project.surfaces
        if let sid = viewState.selection?.surfaceID, let i = ordered.firstIndex(where: { $0.id == sid }) {
            ordered.swapAt(0, i)
        }
        for s in ordered {
            if let z = cache.query(for: s).elevation(at: p) { return (z, s) }
        }
        return nil
    }
}
