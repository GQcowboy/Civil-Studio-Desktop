import SwiftUI
import UniformTypeIdentifiers
import CivilCore

extension UTType {
    static let civilStudioProject = UTType(exportedAs: "com.civilstudio.project")
}

/// The drawing. `ReferenceFileDocument` so the views share one observable
/// object; mutations go through `mutate` so they are undoable.
final class ProjectDocument: ReferenceFileDocument, ObservableObject {
    typealias Snapshot = Project

    static var readableContentTypes: [UTType] { [.civilStudioProject] }
    static var writableContentTypes: [UTType] { [.civilStudioProject] }

    @Published var project: Project
    let viewState = ViewState()
    let cache = DerivedCache()
    lazy var commands = AppCommands(document: self)
    weak var undoManager: UndoManager?

    init() {
        project = Project()
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        project = try ProjectCodec.decode(data)
    }

    func snapshot(contentType: UTType) throws -> Project { project }

    func fileWrapper(snapshot: Project, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try ProjectCodec.encode(snapshot))
    }

    /// Applies an undoable change. The undo registration stores the previous
    /// value of the whole project; drawings in this slice are small enough.
    func mutate(_ actionName: String, _ change: (inout Project) -> Void) {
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
