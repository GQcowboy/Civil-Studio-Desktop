import Foundation
import CivilCore

/// What is selected in the Toolspace or the plan view. Mirrors the object
/// types Civil 3D shows contextual ribbon tabs for.
enum Selection: Hashable {
    case point(UUID)
    case pointGroup(UUID)
    case surface(UUID)
    case alignment(UUID)
    case profile(alignment: UUID, profile: UUID)
    case sampleLineGroup(alignment: UUID, group: UUID)
    case site(UUID)
    case parcel(site: UUID, parcel: UUID)
    case featureLine(site: UUID, line: UUID)
    case gradingGroup(site: UUID, group: UUID)
    case assembly(UUID)
    case corridor(UUID)
    case pipeNetwork(UUID)
    case structure(network: UUID, structure: UUID)
    case pipe(network: UUID, pipe: UUID)
    /// A hardscape (a paved area built from superlines).
    case hardscape(UUID)
    /// A plain AutoCAD entity (line, polyline, circle, arc, point, text, block reference).
    case entity(UUID)
    /// A block definition picked in the Toolspace.
    case block(UUID)
    /// An external reference (one selectable object).
    case xref(UUID)
    /// A placed PDF plan sheet.
    case pdfUnderlay(UUID)
    /// An attached point cloud (one selectable object).
    case pointCloud(UUID)

    var entityID: UUID? {
        if case .entity(let id) = self { return id }
        return nil
    }

    var alignmentID: UUID? {
        switch self {
        case .alignment(let id), .profile(let id, _), .sampleLineGroup(let id, _): return id
        default: return nil
        }
    }

    var surfaceID: UUID? {
        if case .surface(let id) = self { return id }
        return nil
    }

    var siteID: UUID? {
        switch self {
        case .site(let id), .parcel(let id, _), .featureLine(let id, _), .gradingGroup(let id, _): return id
        default: return nil
        }
    }

    var corridorID: UUID? {
        if case .corridor(let id) = self { return id }
        return nil
    }

    var networkID: UUID? {
        switch self {
        case .pipeNetwork(let id), .structure(let id, _), .pipe(let id, _): return id
        default: return nil
        }
    }
}

/// Interactive tool active in the plan view.
enum PlanTool: Equatable {
    case select
    /// Alignment Creation Tools: picking PIs for the alignment with this id.
    case alignmentLayout(alignmentID: UUID)
    /// Parcel creation: picking boundary vertices.
    case parcelLayout(siteID: UUID, parcelID: UUID)
    /// Superline creation: picking vertices (elevations from a surface).
    case featureLineLayout(siteID: UUID, lineID: UUID, surfaceID: UUID?)
    /// Pick a point to inquire station/offset, elevation.
    case inquiry

    var isLayout: Bool {
        switch self {
        case .select, .inquiry: return false
        default: return true
        }
    }

    var title: String {
        switch self {
        case .select: return "Select"
        case .alignmentLayout: return "Alignment Layout Tools"
        case .parcelLayout: return "Parcel Layout Tools"
        case .featureLineLayout: return "Create Superline"
        case .inquiry: return "Inquiry"
        }
    }
}

/// How the model-space area is arranged (Civil 3D viewport configurations).
enum ModelLayout: String, CaseIterable, Identifiable {
    case plan = "Plan"
    case planAndModel = "Plan + 3D"
    case model = "3D Model"
    var id: String { rawValue }
}

/// What the plan view should do to its camera (ZOOM / PAN commands).
enum ZoomRequest {
    case extents
    case all
    case window(Bounds2D)
    case previous
    case scale(Double)
    case center(Point2D, height: Double?)
    case pan(Vector2D)
}

/// The Block Editor (BEDIT) session: model space is stashed while the block's
/// own entities are edited in its place with the ordinary commands.
struct BlockEditSession: Equatable {
    var blockID: UUID
    var name: String
    var stashedEntities: [DrawingEntity]
    var stashedCurrentLayer: String
    /// Entities when the session opened, to notice unsaved changes.
    var opened: [DrawingEntity]
}

/// Non-persistent UI state shared by the views.
final class ViewState: ObservableObject {
    /// Open Block Editor session, if any.
    @Published var blockEdit: BlockEditSession?
    /// The single object the Toolspace and properties palette work on.
    @Published var selection: Selection? {
        didSet {
            if !settingListSelection, !listExtras.isEmpty { listExtras = [] }
            guard !syncingSelection else { return }
            syncingSelection = true
            if let s = selection, let r = EntityRef(s) { if selectedRefs != [r] { selectedRefs = [r] } }
            else if selection == nil, !selectedRefs.isEmpty, selectedRefs.count == 1 { selectedRefs = [] }
            syncingSelection = false
            // Selecting something else lets a selected crop box go.
            if selection != nil, activeCropBox != nil { cropBoxDraft = nil; activeCropBox = nil }
        }
    }
    /// The CAD selection set (grips, noun-verb commands). One member keeps
    /// `selection` in sync so the properties palette follows.
    @Published var selectedRefs: [EntityRef] = [] {
        didSet {
            if !settingListSelection, !listExtras.isEmpty { listExtras = [] }
            guard !syncingSelection else { return }
            syncingSelection = true
            if selectedRefs.count == 1 { selection = selectedRefs[0].selection }
            else if selectedRefs.isEmpty, let s = selection, EntityRef(s) != nil { selection = nil }
            else if selectedRefs.count > 1 { selection = nil }
            syncingSelection = false
            if !selectedRefs.isEmpty, activeCropBox != nil { cropBoxDraft = nil; activeCropBox = nil }
        }
    }
    private var syncingSelection = false

    /// Rows of the Prospector selected together with others (shift and ⌘ clicks) that are not objects of
    /// the drawing's selection set: surfaces, point groups, sites. They last until the selection changes
    /// anywhere else.
    @Published private(set) var listExtras: Set<Selection> = []
    private var settingListSelection = false
    /// Everything selected, as the Prospector's list shows it: the selection set, or the one selected
    /// object, and the other rows selected with them. Setting it is a click in that list: one row is the
    /// selected object; several are the selection set (the points, lines and other objects among them).
    var listSelection: Set<Selection> {
        get {
            let base = selectedRefs.count > 1 ? Set(selectedRefs.map(\.selection)) : Set([selection].compactMap { $0 })
            return listExtras.isEmpty ? base : base.union(listExtras)
        }
        set {
            guard newValue != listSelection else { return }
            guard newValue.count > 1 else {
                listExtras = []
                selection = newValue.first
                if newValue.isEmpty, !selectedRefs.isEmpty { selectedRefs = [] }
                return
            }
            settingListSelection = true
            // Those selected already keep their order; the new ones follow.
            let kept = selectedRefs.filter { newValue.contains($0.selection) }
            let added = newValue.subtracting(kept.map(\.selection)).compactMap { EntityRef($0) }
            listExtras = newValue.filter { EntityRef($0) == nil }
            selectedRefs = kept + added
            if selectedRefs.isEmpty { selection = nil }
            settingListSelection = false
        }
    }
    /// The point groups whose folder is open in the Prospector, showing their points.
    @Published var openPointGroups: Set<UUID> = []
    @Published var zoomRequest: ZoomRequest?
    @Published var zoomRequestSerial = 0
    /// Grip being dragged (for the inspector to refresh) and generic redraw ticks.
    @Published var redrawTick = 0

    func requestZoom(_ r: ZoomRequest) { zoomRequest = r; zoomRequestSerial += 1 }

    @Published var tool: PlanTool = .select
    @Published var showTinEdges = false
    @Published var showContours = true
    @Published var showPoints = true
    @Published var showPointLabels = true
    @Published var showAlignmentStations = true
    @Published var showCorridors = true
    @Published var showCorridorSections = false
    @Published var showParcels = true
    @Published var showFeatureLines = true
    @Published var showPipeNetworks = true
    @Published var showProfileView = true
    @Published var showInspector = true
    @Published var showToolspace = true
    /// 0 = Prospector, 1 = Settings.
    @Published var toolspaceTab = 0
    @Published var modelLayout: ModelLayout = .plan
    @Published var shadeSurfaces3D = true
    @Published var wireframe3D = false
    /// The 3D view drawn as a parallel (orthographic) view instead of in perspective. Kept from one
    /// session to the next; a headless run starts in perspective and saves nothing.
    @Published var orthographic3D: Bool = ViewState.keepsProjection && UserDefaults.standard.bool(forKey: "modelOrthographic") {
        didSet { if ViewState.keepsProjection, orthographic3D != oldValue { UserDefaults.standard.set(orthographic3D, forKey: "modelOrthographic") } }
    }
    private static let keepsProjection: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["CIVILSTUDIO_SNAPSHOT"] == nil && env["CIVILSTUDIO_AGENT"] != "1"
    }()
    @Published var exaggeration3D: Double = 1
    /// Where the crosshair is in the drawing. Its own object, so that moving the mouse refreshes the
    /// coordinate readout and nothing else: the panels and the plan view do not follow every mouse move.
    let cursor = CursorTracker()
    var cursorWorld: Point2D? {
        get { cursor.world }
        set { if cursor.world != newValue { cursor.world = newValue } }
    }
    @Published var zoomExtentsRequested = 0
    /// The points of the measurement being taken (or last taken) in the 3D view, drawn there leg by leg
    /// with its distances until Escape or the next one.
    @Published var measure3D: [Point3D] = []
    /// The crop box whose grips are showing in the plan and 3D views, and, while one of them is being
    /// dragged, the box as it is under the cursor (the drawing is changed when the grip is let go).
    /// The selected crop box (its grips show in the plan and 3D views, and Properties is its own).
    @Published var activeCropBox: UUID?
    @Published var cropBoxDraft: CropBox?
    /// Crop boxes on show (View ▸ Crop Boxes): off, their outlines are not drawn or picked; they still crop.
    @Published var showCropBoxes = true {
        didSet { if !showCropBoxes, activeCropBox != nil { cropBoxDraft = nil; activeCropBox = nil } }
    }
    /// The pairs picked so far in Register by Points (a cloud point and where it should be), drawn in the
    /// plan and 3D views while the command runs.
    @Published var registrationPairs: [RegistrationPair] = []
    /// The Drape to Cloud settings last used, kept for the session.
    var cloudDrape: CloudDrape.Options?
    /// The ribbon tab showing, by its layout id (the layout is `RibbonStore.shared.config`).
    @Published var ribbonTabID = "home"
    @Published var profileExaggeration: Double = 10
    @Published var hoveredStation: Double?
    @Published var sectionStation: Double?
    /// Half-width of the slab of point cloud points drawn in section views (drawing units).
    @Published var sectionCloudThickness = 1.0
    /// Objects hidden by HIDEOBJECTS / ISOLATEOBJECTS (AutoCAD's object
    /// isolation): not drawn, not selectable, until UNISOLATEOBJECTS. Kept for
    /// the session, like OBJECTISOLATIONMODE 0.
    @Published var hiddenRefs: Set<EntityRef> = []
    /// The selected piece of the point clouds (POINTCLOUDSELECT): windows and
    /// polygons from the plan view, pyramids from the 3D view, drawn tinted;
    /// what Delete Points, Keep Only, To Layer, Split and Classify act on.
    @Published var cloudSelection = PointCloudVolume() { didSet { if cloudSelection.isEmpty, !cloudSelectionSummary.isEmpty { cloudSelectionSummary = "" } } }
    /// How many loaded points the selection holds, in words, for the classes panel.
    @Published var cloudSelectionSummary = ""
    /// Draw the plan sheets' viewport frames in the plan view.
    @Published var showSheetFrames = true
    /// What the plan view shows right now (not published: the plan view writes it as it draws).
    var planVisibleBounds: Bounds2D?
    /// The sheet the Plan Sheets manager opens on.
    var selectedSheetID: UUID?
    /// Open the Plan Sheets manager in the title block builder, or on its Views tab (captures).
    var sheetsOpenInBuilder = false
    var sheetsOpenOnViews = false
    /// The view the manager opens on (a view just added from the plan, profile or 3D view).
    var selectedSheetViewID: UUID?
    /// How the 3D model view is turned right now (written by the view), for 3D View to Sheet.
    var modelCamera: (yaw: Double, pitch: Double)?
    /// Where the next view picked on screen goes (set by a To Sheet menu; the pick commands take it). With
    /// none set they use the sheet last worked on.
    var sheetGrabTarget: SheetGrabTarget?
    /// The stretch being dragged in the profile view for a station range prompt.
    @Published var profileRangeDrag: ClosedRange<Double>?
    /// The part of the profile view on screen once it has been zoomed or panned; nil shows everything.
    @Published var profileViewport: ProfileViewport?
    /// What the Classify Point Cloud panel is set to, for the region being drawn in the plan view.
    var pendingCloudClassify: PendingCloudClassify?
    /// The algorithm and settings the Feature Extraction panel is picking for.
    var pendingFeatureRun: (algorithm: String, values: [String: Double])?
    /// What the feature algorithms found, newest first, for the panel.
    @Published var cloudFeatureLog: [CloudFeatureLogEntry] = []
    /// The settings of the FF/FL report whose area is being picked.
    var pendingFloorReport: PendingFloorReport?
    /// The FF/FL report drawn in the plan view (its area and sample lines) and opened in the dialog.
    @Published var shownFloorReportID: UUID?
    /// Open the New Sheet dialog set to a series along an alignment.
    var newSheetSeries = false
    /// The New Sheet dialog's choices while a window is being picked in the plan view.
    var pendingSheetOptions: NewSheetOptions?
    /// The temporary quick profile (CreateQuickProfile) shown in the profile view.
    @Published var quickProfile: QuickProfile?
    @Published var lastMessage: String = "Ready"
    @Published var eventLog: [String] = []

    func log(_ s: String) {
        lastMessage = s
        eventLog.append(s)
        if eventLog.count > 200 { eventLog.removeFirst() }
    }
}

/// The civil object, not SwiftUI's layout alignment, is what `Alignment`
/// means throughout the app module.
typealias Alignment = CivilCore.Alignment

/// The profile view's zoom and pan: how far in (1 = the whole profile fits) and how far the middle of the
/// view is from the middle of the fitted view, in stations and in elevation. It belongs to the profile it
/// was made on (`subject`: an alignment, or one quick profile) and is ignored for any other.
struct ProfileViewport: Equatable {
    var subject: String
    var zoom: Double = 1
    var station: Double = 0
    var elevation: Double = 0
}

/// The crosshair's position in the drawing, for the coordinate readout in the status bar.
final class CursorTracker: ObservableObject {
    @Published var world: Point2D?
}
