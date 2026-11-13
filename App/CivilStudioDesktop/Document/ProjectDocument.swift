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

    @Published var project: Project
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
        guard after != before else { return }
        project = after
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.restore(before, redoTo: after, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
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
        if after != project { project = after }
    }

    /// Registers the whole transaction as one undoable action.
    func commitTransaction(_ actionName: String) {
        guard let before = transactionBefore else { return }
        transactionBefore = nil
        let after = project
        guard after != before else { return }
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.restore(before, redoTo: after, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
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
