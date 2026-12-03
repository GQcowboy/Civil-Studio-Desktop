import Foundation
import AppKit
import CivilCore

// MARK: - Entity references and selection sets

/// Anything a CAD command can select: a plain entity or a Civil 3D object.
enum EntityRef: Hashable {
    case drawing(UUID)
    case cogoPoint(UUID)
    case parcel(site: UUID, parcel: UUID)
    case featureLine(site: UUID, line: UUID)
    case alignment(UUID)
    case structure(network: UUID, structure: UUID)
    case pipeRun(network: UUID, run: UUID)
    case xref(UUID)
    case pdf(UUID)
    case pointCloud(UUID)

    var drawingID: UUID? { if case .drawing(let id) = self { return id } else { return nil } }

    /// The Toolspace/properties selection this reference corresponds to.
    var selection: Selection {
        switch self {
        case .drawing(let id): return .entity(id)
        case .cogoPoint(let id): return .point(id)
        case .parcel(let s, let p): return .parcel(site: s, parcel: p)
        case .featureLine(let s, let l): return .featureLine(site: s, line: l)
        case .alignment(let id): return .alignment(id)
        case .structure(let n, let s): return .structure(network: n, structure: s)
        case .pipeRun(let n, let r): return .pipe(network: n, pipe: r)
        case .xref(let id): return .xref(id)
        case .pdf(let id): return .pdfUnderlay(id)
        case .pointCloud(let id): return .pointCloud(id)
        }
    }

    init?(_ sel: Selection) {
        switch sel {
        case .entity(let id): self = .drawing(id)
        case .point(let id): self = .cogoPoint(id)
        case .parcel(let s, let p): self = .parcel(site: s, parcel: p)
        case .featureLine(let s, let l): self = .featureLine(site: s, line: l)
        case .alignment(let id): self = .alignment(id)
        case .structure(let n, let s): self = .structure(network: n, structure: s)
        case .pipe(let n, let r): self = .pipeRun(network: n, run: r)
        case .xref(let id): self = .xref(id)
        case .pdfUnderlay(let id): self = .pdf(id)
        case .pointCloud(let id): self = .pointCloud(id)
        default: return nil
        }
    }
}

// MARK: - Prompts and input

/// What a command is waiting for. The command line parses typed text
/// according to this, and the canvas decides what a click means.
enum PromptKind: Equatable {
    /// A point; `base` enables relative (@), polar (@d<a) and direct-distance entry.
    case point(base: Point2D?)
    /// A distance; may be typed or shown by picking a second point from `base`.
    case distance(base: Point2D?)
    /// An angle in degrees (or picked as a direction from `base`).
    case angle(base: Point2D?)
    case integer
    case real
    case text
    /// A set of objects (window/crossing/ALL/Last/Previous; Return finishes).
    case selection
    /// Exactly one object, picked at a point.
    case pick
    /// Keyword only (options).
    case keyword
    /// A piece of the point clouds drawn in a view: a window dragged out, or
    /// a polygon clicked corner by corner and finished with Return. The plan
    /// view answers with a vertical prism, the 3D view with a pyramid from the
    /// eye; ⇧ while drawing subtracts.
    case region(polygon: Bool)
    /// Something dragged out in a view other than the plan view: a window of
    /// the 3D view, or a stretch of stations in the profile view.
    case screen(ScreenPick)
}

/// What a `.screen` prompt asks for, and what the views answer with.
enum ScreenPick: Equatable { case modelWindow, stationRange }
enum ScreenPickResult {
    /// The camera that sees a window dragged in the 3D view.
    case modelWindow(SheetCamera)
    /// A stretch of the profile view: stations of the alignment, or distances along the quick profile.
    case stationRange(Double, Double)
}

struct PromptOption: Equatable {
    /// Keyword typed to choose it (the capitalised letters in AutoCAD prompts).
    var keyword: String
    var label: String
    init(_ keyword: String, _ label: String) { self.keyword = keyword; self.label = label }
}

struct Prompt: Equatable {
    var message: String
    var kind: PromptKind
    var options: [PromptOption] = []
    var defaultValue: String? = nil

    /// AutoCAD-style rendering: "Specify next point or [Close/Undo] <10.0>:".
    var text: String {
        var s = message
        if !options.isEmpty { s += " or [" + options.map(\.label).joined(separator: "/") + "]" }
        if let d = defaultValue { s += " <\(d)>" }
        return s + ":"
    }
}

enum CommandInput {
    case point(Point2D)
    case number(Double)
    case keyword(String)
    case text(String)
    case enter
    case selection([EntityRef])
    case pick(EntityRef, Point2D)
    case region(PointCloudVolume)
    case screen(ScreenPickResult)
}

enum CommandStep {
    case prompt(Prompt)
    case done
}

/// Ghost graphics a command shows while it runs.
enum PreviewShape {
    case entity(DrawingEntity)
    case rubber(Point2D, Point2D)
    case label(String, Point2D)
    case marker(Point2D)
    /// An object snap's glyph at a point, with a word beside it: where on an object a command is looking.
    case snap(Point2D, OsnapMode, String)
    /// A small box of lines beside a point (the cursor, usually): a running readout.
    case tooltip([String], Point2D)
}

/// Access the commands get to the drawing and the UI.
final class CommandContext {
    unowned let document: ProjectDocument
    unowned let engine: CommandEngine

    init(document: ProjectDocument, engine: CommandEngine) {
        self.document = document
        self.engine = engine
    }

    var project: Project { document.project }
    var viewState: ViewState { document.viewState }
    var cursor: Point2D? { engine.cursor }

    /// Edits the project inside the command's single undo transaction.
    func edit(_ change: (inout Project) -> Void) { document.editInTransaction(change) }
    func log(_ s: String) { engine.log(s) }
    func error(_ s: String) { engine.log("** \(s) **") }

    func entity(_ ref: EntityRef) -> DrawingEntity? { ref.drawingID.flatMap { project.entity(id: $0) } }

    /// Drawing entities in a selection (civil objects are skipped).
    func drawingEntities(_ refs: [EntityRef]) -> [DrawingEntity] { refs.compactMap(entity) }

    func isLocked(_ ref: EntityRef) -> Bool {
        guard let e = entity(ref) else { return false }
        return project.isLayerLocked(e.layer)
    }

    /// Current selection set, for noun-verb (PICKFIRST) commands.
    var pickFirst: [EntityRef] { viewState.selectedRefs }

    /// Formats a length with the drawing's precision.
    func fmt(_ v: Double) -> String { String(format: "%.4f", v) }
    func fmtPoint(_ p: Point2D) -> String { String(format: "%.4f, %.4f", p.x, p.y) }
    func fmtAngle(_ radians: Double) -> String {
        let az = CadGeometry.directionToAzimuth(radians)
        return String(format: "%.4f°  (%@)", CadGeometry.normalizeAngle(radians) * 180 / .pi, Bearing.quadrantBearing(from: .zero, to: Point2D(x: sin(az * .pi / 180), y: cos(az * .pi / 180))))
    }
}

/// A command implementation. Commands are small state machines: `begin`
/// returns the first prompt, each `receive` consumes one input and returns
/// the next prompt (or `.done`).
protocol CadCommand: AnyObject {
    /// Full name plus aliases (acad.pgp style), upper case.
    static var names: [String] { get }
    static var title: String { get }
    static var help: String { get }
    /// Whether the command may run transparently inside another ('ZOOM, 'PAN).
    static var isTransparent: Bool { get }
    init()
    func begin(_ ctx: CommandContext) -> CommandStep
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape]
    func cancelled(_ ctx: CommandContext)
}

extension CadCommand {
    static var isTransparent: Bool { false }
    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] { [] }
    func cancelled(_ ctx: CommandContext) {}
}

// MARK: - Transparent coordinate entry ('NE, 'BD, 'AD, 'ZD, 'DD, 'SO, 'PN, 'PO)

/// A Civil 3D transparent command that produces a point for the running
/// command's point prompt (Help: "About Transparent Commands").
/// Outcome of one input to a transparent command.
enum TransparentStep {
    case next(Prompt)
    case resolved(Point2D?)
}

final class TransparentPointEntry {
    enum Kind: String, CaseIterable {
        case northingEasting = "NE", bearingDistance = "BD", angleDistance = "AD", azimuthDistance = "ZD", deflectionDistance = "DD", stationOffset = "SO", pointNumber = "PN", pointName = "PA", pointObject = "PO"

        var title: String {
            switch self {
            case .northingEasting: return "Northing/Easting"
            case .bearingDistance: return "Bearing Distance"
            case .angleDistance: return "Angle Distance"
            case .azimuthDistance: return "Azimuth Distance"
            case .deflectionDistance: return "Deflection Distance"
            case .stationOffset: return "Station Offset"
            case .pointNumber: return "Point Number"
            case .pointName: return "Point Name"
            case .pointObject: return "Point Object"
            }
        }
    }

    let kind: Kind
    var base: Point2D?
    var previousDirection: Double?
    private var values: [Double] = []
    private var alignmentID: UUID?
    private var pointText = ""

    init(kind: Kind, base: Point2D?, previousDirection: Double?) {
        self.kind = kind; self.base = base; self.previousDirection = previousDirection
    }

    func firstPrompt(_ ctx: CommandContext) -> Prompt {
        switch kind {
        case .northingEasting: return Prompt(message: ">>Specify northing", kind: .real)
        case .bearingDistance:
            if base == nil { return Prompt(message: ">>Specify base point", kind: .point(base: nil)) }
            return Prompt(message: ">>Specify quadrant (1 NE, 2 SE, 3 SW, 4 NW) or bearing like N45.3015E", kind: .text)
        case .angleDistance, .azimuthDistance, .deflectionDistance:
            if base == nil { return Prompt(message: ">>Specify base point", kind: .point(base: nil)) }
            if kind == .angleDistance { return Prompt(message: ">>Specify angle (DDD.MMSS, from the previous direction, counter-clockwise)", kind: .real) }
            if kind == .deflectionDistance { return Prompt(message: ">>Specify deflection angle (DDD.MMSS, + right / - left)", kind: .real) }
            return Prompt(message: ">>Specify azimuth (DDD.MMSS clockwise from north)", kind: .real)
        case .stationOffset:
            alignmentID = ctx.document.contextAlignmentID ?? ctx.project.alignments.first?.id
            if alignmentID == nil { return Prompt(message: ">>Select alignment", kind: .pick) }
            return Prompt(message: ">>Specify station along \(ctx.project.alignment(id: alignmentID)?.name ?? "alignment")", kind: .real)
        case .pointNumber: return Prompt(message: ">>Specify point number", kind: .integer)
        case .pointName: return Prompt(message: ">>Specify point name", kind: .text)
        case .pointObject: return Prompt(message: ">>Select point object", kind: .pick)
        }
    }

    /// Returns the resolved point, or the next prompt.
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> TransparentStep {
        func angleFrom(_ v: Double) -> Double { (CadGeometry.parseAngleDegrees(String(format: "%.4f", v)) ?? v) * .pi / 180 }
        switch kind {
        case .northingEasting:
            if case .number(let v) = input { values.append(v) }
            if values.count == 1 { return .next(Prompt(message: ">>Specify easting", kind: .real)) }
            guard values.count >= 2 else { return .next(firstPrompt(ctx)) }
            return .resolved(Point2D(easting: values[1], northing: values[0]))
        case .bearingDistance:
            if base == nil, case .point(let p) = input { base = p; return .next(firstPrompt(ctx)) }
            if case .text(let t) = input, pointText.isEmpty {
                if let q = Int(t), (1...4).contains(q) { pointText = ["N?E", "S?E", "S?W", "N?W"][q - 1]; return .next(Prompt(message: ">>Specify bearing (DDD.MMSS)", kind: .real)) }
                if CadGeometry.directionFromBearing(t) != nil { pointText = t; return .next(Prompt(message: ">>Specify distance", kind: .distance(base: base))) }
                return .next(Prompt(message: ">>Invalid bearing. Specify quadrant (1-4) or a bearing like N45.3015E", kind: .text))
            }
            if case .number(let v) = input {
                if pointText.contains("?") {
                    pointText = pointText.replacingOccurrences(of: "?", with: String(format: "%.4f", v))
                    return .next(Prompt(message: ">>Specify distance", kind: .distance(base: base)))
                }
                values.append(v)
            }
            if case .point(let p) = input, let b = base { values.append(b.distance(to: p)) }
            guard let dir = CadGeometry.directionFromBearing(pointText), let d = values.first, let b = base else { return .next(firstPrompt(ctx)) }
            return .resolved(b + Vector2D(dx: cos(dir), dy: sin(dir)) * d)
        case .angleDistance, .azimuthDistance, .deflectionDistance:
            if base == nil, case .point(let p) = input { base = p; return .next(firstPrompt(ctx)) }
            if case .number(let v) = input { values.append(v) }
            if case .point(let p) = input, values.count == 1, let b = base { values.append(b.distance(to: p)) }
            if values.count == 1 { return .next(Prompt(message: ">>Specify distance", kind: .distance(base: base))) }
            guard values.count >= 2, let b = base else { return .next(firstPrompt(ctx)) }
            let a = angleFrom(values[0])
            let dir: Double
            switch kind {
            case .azimuthDistance: dir = CadGeometry.azimuthToDirection(a * 180 / .pi)
            case .angleDistance: dir = (previousDirection ?? 0) + a
            default: dir = (previousDirection ?? .pi / 2) - a  // deflection right is clockwise
            }
            return .resolved(b + Vector2D(dx: cos(dir), dy: sin(dir)) * values[1])
        case .stationOffset:
            if case .pick(let ref, _) = input, case .alignment(let id) = ref { alignmentID = id; return .next(Prompt(message: ">>Specify station", kind: .real)) }
            if case .number(let v) = input { values.append(v) }
            if values.count == 1 { return .next(Prompt(message: ">>Specify offset (+ right / - left)", kind: .real)) }
            guard values.count >= 2, let aid = alignmentID, let g = ctx.document.geometry(for: aid) else { return .next(firstPrompt(ctx)) }
            guard let (p, d) = g.point(at: values[0]) else { ctx.error("Station is off the alignment."); return .resolved(nil) }
            let right = Vector2D(dx: d.dy, dy: -d.dx)
            return .resolved(p + right * values[1])
        case .pointNumber:
            if case .number(let v) = input, let pt = ctx.project.points.first(where: { $0.number == Int(v) }) { return .resolved(pt.location.plan) }
            ctx.error("No point with that number."); return .resolved(nil)
        case .pointName:
            if case .text(let t) = input, let pt = ctx.project.points.first(where: { $0.name?.caseInsensitiveCompare(t) == .orderedSame }) { return .resolved(pt.location.plan) }
            ctx.error("No point with that name."); return .resolved(nil)
        case .pointObject:
            if case .pick(let ref, _) = input, case .cogoPoint(let id) = ref, let pt = ctx.project.points.first(where: { $0.id == id }) { return .resolved(pt.location.plan) }
            ctx.error("That is not a COGO point."); return .resolved(nil)
        }
    }
}

// MARK: - Engine

/// The AutoCAD command processor: parses command-line text, runs one command
/// at a time (plus transparent zoom/pan and Civil 3D coordinate entry),
/// collects selection sets and keeps the command history.
final class CommandEngine: ObservableObject {
    struct HistoryLine: Identifiable {
        let id = UUID()
        var text: String
        var isEcho: Bool
    }

    unowned let document: ProjectDocument
    @Published var history: [HistoryLine] = []
    @Published var inputText = ""
    @Published private(set) var prompt: Prompt? = nil
    @Published private(set) var activeTitle: String? = nil
    @Published var recent: [String] = []
    /// Objects picked so far for the current selection prompt.
    @Published var pendingSelection: [EntityRef] = []
    @Published var orthoMode = false
    @Published var polarTracking = true
    @Published var osnapEnabled = true
    @Published var dynamicInput = true
    @Published var osnapModes: Set<OsnapMode> = [.endpoint, .midpoint, .center, .intersection, .node, .perpendicular]
    /// AutoCAD's OSNAPZ. Off (0, as AutoCAD starts): an object snap gives the elevation of what it lands
    /// on, and MOVE, COPY, ALIGN and grips go up or down to it. On (1): snaps are flat, as if everything
    /// were at elevation 0, and those commands stay in plan. A point typed as x,y,z keeps its height
    /// either way. Kept from one session to the next; a headless run starts at 0 and saves nothing.
    @Published var snapFlat: Bool = CommandEngine.keepsSettings && UserDefaults.standard.bool(forKey: "osnapZ") {
        didSet { if CommandEngine.keepsSettings, snapFlat != oldValue { UserDefaults.standard.set(snapFlat, forKey: "osnapZ") } }
    }
    /// AutoCAD's SELECTIONCYCLING. On: a click on a spot where several objects lie lists them beside the
    /// pointer, the one taken first, to pick another from (Tab steps through them). Kept from one session
    /// to the next; a headless run starts with it on and saves nothing.
    @Published var selectionCycling: Bool = !(CommandEngine.keepsSettings && UserDefaults.standard.bool(forKey: "selectionCyclingOff")) {
        didSet { if CommandEngine.keepsSettings, selectionCycling != oldValue { UserDefaults.standard.set(!selectionCycling, forKey: "selectionCyclingOff") } }
    }
    private static let keepsSettings: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["CIVILSTUDIO_SNAPSHOT"] == nil && env["CIVILSTUDIO_AGENT"] != "1"
    }()
    @Published var showCommandLine = true

    var cursor: Point2D?
    /// One-shot object snap override (Shift+right-click menu): applies to the next point only.
    @Published var snapOverride: OsnapMode?
    /// "None" override: no running snaps for the next point.
    var osnapSuppressedOnce = false
    /// Pick-box size in drawing units for typed coordinates (the canvas uses pixels).
    var pickTolerance: Double = 1
    /// The plan view's pick box in drawing units at its present zoom: what a click there would pick within.
    var viewPickTolerance: Double = 1
    /// Shift held during the last canvas click (TRIM/EXTEND swap, selection remove).
    var shiftDown = false
    /// The window rectangle of the last window/crossing selection (STRETCH).
    var lastSelectionWindow: Bounds2D?
    private(set) var lastPoint: Point2D?
    /// The elevation of `lastPoint` when it has one: picked in the 3D view (a snap or a spot on an
    /// object), snapped in the plan view onto something with a height, or typed as x,y,z. Nil for a free
    /// pick in the plan view, a snap onto flat linework, or a point typed as x,y.
    private(set) var lastPointElevation: Double?
    /// The rise typed with a relative point (@dx,dy,dz): how far up from the point before.
    private(set) var lastPointRise: Double?
    /// The elevations of whatever else was at the same spot in plan as the snap `lastPoint` took.
    private(set) var lastPointOtherElevations: [Double] = []
    private var clickOtherElevations: [Double] = []
    /// The height `lastPoint` has from what it is on: its elevation, unless it was a spot in empty space in
    /// the 3D view (which has the level the view looks at, not a height of anything). What MOVE, COPY and
    /// ALIGN go up or down by.
    var lastPointHeight: Double? { lastPointInSpace || (snapFlat && !lastPointTyped) ? nil : lastPointElevation }
    private(set) var lastPointInSpace = false
    private var clickInSpace = false
    /// Whether `lastPoint` was typed (a displacement typed as dx,dy,dz is a rise; a pick is not).
    private(set) var lastPointTyped = false
    private var clickElevation: Double?
    private var clickRise: Double?
    private var clickTyped = false
    private(set) var lastDirection: Double?
    private var active: CadCommand?
    private var activeNames: [String] = []
    private var suspended: (CadCommand, Prompt)?   // the command a transparent command interrupted
    private var transparent: TransparentPointEntry?
    private var transparentOriginalPrompt: Prompt?
    private var lastCommandName: String?
    private var previousSelection: [EntityRef] = []
    private var lastCreatedID: UUID?
    private lazy var context = CommandContext(document: document, engine: self)

    init(document: ProjectDocument) {
        self.document = document
        history = [HistoryLine(text: "Civil Studio Desktop command line. Type a command (LINE, PLINE, CIRCLE, TRIM, OFFSET, LAYER…) or ? for a list.", isEcho: false)]
        // A customised ribbon that just received items new to the default layout says so once.
        if let note = document.importNote { history.append(HistoryLine(text: note, isEcho: false)) }
        let gained = RibbonStore.shared.addedAtLaunch
        if !gained.isEmpty { history.append(HistoryLine(text: "Your ribbon gained \(gained.joined(separator: ", ")); Customize Ribbon (CUI) moves or removes them.", isEcho: false)) }
    }

    var isActive: Bool { active != nil }
    var currentPrompt: Prompt? { prompt }

    /// The prompt as the status line shows it ("Command:" when idle).
    var promptText: String { prompt?.text ?? "Command:" }

    func log(_ s: String) {
        history.append(HistoryLine(text: s, isEcho: false))
        if history.count > 500 { history.removeFirst(history.count - 500) }
        document.viewState.lastMessage = s
    }

    private func echo(_ s: String) {
        history.append(HistoryLine(text: s, isEcho: true))
    }

    // MARK: Command table

    static let commandTypes: [CadCommand.Type] = [
        LineCommand.self, PolylineCommand.self, CircleCommand.self, ArcCommand.self, RectangCommand.self, PolygonCommand.self, PointCommand.self, TextCommand.self, XlineCommand.self, RayCommand.self,
        DivideCommand.self, MeasureCommand.self, CreatePointCommand.self,
        EraseCommand.self, MoveCommand.self, CopyCommand.self, RotateCommand.self, ScaleCommand.self, MirrorCommand.self, OffsetCommand.self, TrimCommand.self, ExtendCommand.self, FilletCommand.self, ChamferCommand.self, BreakCommand.self, BreakAtPointCommand.self, JoinCommand.self, ExplodeCommand.self, LengthenCommand.self, StretchCommand.self, ArrayCommand.self, AlignCommand.self, ReverseCommand.self, PeditCommand.self, InsertPICommand.self, DeletePICommand.self, MatchPropCommand.self,
        DistCommand.self, AreaCommand.self, IDCommand.self, ListCommand.self, MeasureGeomCommand.self,
        DrawOrderCommand.self, BringToFrontCommand.self, SendToBackCommand.self, HideObjectsCommand.self, IsolateObjectsCommand.self, UnisolateObjectsCommand.self, QuickProfileCommand.self, PointCloudFilterCommand.self, PointCloudClassifyRegionCommand.self,
        StakeoutCommand.self, StakeoutReportCommand.self, TrenchTemplateCommand.self, TrenchMaterialsCommand.self,
        HardscapeCommand.self, HardscapeReportCommand.self, FormworkCommand.self, HardscapeSurfacesCommand.self,
        LayerCommand.self, LayerCLICommand.self, LayOnCommand.self, LayThwCommand.self, LayUnisoCommand.self, LayMcurCommand.self, LayOffCommand.self, LayIsoCommand.self, LayFrzCommand.self, LayLckCommand.self, LayUlkCommand.self, LayCurCommand.self, LayMchCommand.self, LayDelCommand.self,
        ZoomCommand.self, PanCommand.self, OsnapZCommand.self, SelectionCyclingCommand.self, AddPointsToGroupCommand.self, RemovePointsFromGroupCommand.self, CropBoxDisplayCommand.self, PointCloudCropsCommand.self, RegenCommand.self, UndoCommand.self, RedoCommand.self, SelectCommand.self, PropertiesCommand.self, OsnapCommand.self, OrthoCommand.self, PerspectiveCommand.self, HelpCommand.self, QuickElevationEditCommand.self, ElevationsFromSurfaceCommand.self, RaiseLowerCommand.self, SetGradeCommand.self, FeatureLineFromObjectsCommand.self, ParcelFromObjectsCommand.self, AlignmentFromObjectsCommand.self,
        CatalogLibraryCommand.self, CatalogLibraryCLICommand.self, CatalogExportCLICommand.self,
        PipeRunCommand.self, PlaceStructureCommand.self, InsertNodeCommand.self, PipeRunFromObjectsCommand.self, PipeCatalogCommand.self, StructureCatalogCommand.self, TakeoffCommand.self,
        CogoInverseCommand.self, PointByBearingCommand.self, PointsFromEntitiesCommand.self, ApplyDescriptionKeysCommand.self, DescriptionKeysCommand.self, CreateSurfaceCommand.self,
        BlockCommand.self, InsertCommand.self, BlockEditCommand.self, BlockSaveCommand.self, BlockCloseCommand.self, AttDefCommand.self, EditAttributesCommand.self, BlockAttributeManagerCommand.self, WriteBlockCommand.self, PurgeCommand.self,
        XAttachCommand.self, XrefPlaceCommand.self, XrefManagerCommand.self, XrefCLICommand.self, XOpenCommand.self, XClipCommand.self, XBindCommand.self, XFadeCommand.self,
        PdfAttachCommand.self, PdfPlaceCommand.self,
        PointCloudAutoClassifyCommand.self, PointCloudAutoClassifyNowCommand.self, PointCloudRegisterCommand.self, PointCloudFitCommand.self, PointCloudCropBoxCommand.self, PointCloudDrapeCommand.self, PointCloudDrapeNowCommand.self,
        PointCloudAttachCommand.self, PointCloudManagerCommand.self, PointCloudCropCommand.self, PointCloudUncropCommand.self, PointCloudStyleCommand.self, PointCloudDensityCommand.self, PointCloudSurfaceCommand.self, PointCloudPointCommand.self, PointCloudExtractEdgeCommand.self, PointCloudExtractCornerCommand.self, PointCloudExtractCenterLineCommand.self, PointCloudExportCommand.self, PointCloudClassifyGroundCommand.self, PointCloudReloadCommand.self, PointCloudDetachCommand.self, PointCloudSelectCommand.self, PointCloudDeselectCommand.self, PointCloudDeletePointsCommand.self, PointCloudKeepPointsCommand.self, PointCloudPointsToLayerCommand.self, PointCloudSplitPointsCommand.self, PointCloudClassifySelectionCommand.self, PointCloudClassesCommand.self, PointCloudNewClassCommand.self, CustomizeRibbonCommand.self, SheetsCommand.self, CreateSheetCommand.self, SheetsAlongAlignmentCommand.self, ExportPdfCommand.self, ExportPdfCLICommand.self, TitleBlockCommand.self, TitleBlockCLICommand.self, NewSheetCommand.self, SheetSeriesCommand.self, SheetWindowCommand.self, PlanToSheetCommand.self, ProfileToSheetCommand.self, ModelToSheetCommand.self, PlanWindowToSheetCommand.self, ProfileRangeToSheetCommand.self, ModelWindowToSheetCommand.self, ExportIFCCLICommand.self, ExportDWGCommand.self, ExportDWGCLICommand.self, AgentConnectorCommand.self, VolumeUnitsCommand.self, ProfileCrossingsCommand.self, ObjectOffCommand.self, ObjectOnCommand.self, PointGroupCLICommand.self, PointGroupOnlyCommand.self, ExportPointsCLICommand.self, ImportPointsCLICommand.self, PointCloudClassifyPanelCommand.self, PointCloudClassifyPickCommand.self, PointCloudFeaturePanelCommand.self, PointCloudFeaturePickCommand.self, PointCloudFeatureCLICommand.self, FloorFlatnessCommand.self, FloorAreaPickCommand.self, FloorFlatnessCLICommand.self, PointDisplayCommand.self, PointStyleCLICommand.self, PointLabelStyleCLICommand.self, PointDesignCLICommand.self, SheetLogoCLICommand.self, SheetFieldCLICommand.self,
    ]

    static func commandType(named raw: String) -> CadCommand.Type? {
        let name = raw.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "_'. "))
        return commandTypes.first { $0.names.contains(name) }
    }

    /// Command names starting with `prefix`, for autocomplete.
    static func completions(for prefix: String) -> [String] {
        let p = prefix.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "_'"))
        guard !p.isEmpty else { return [] }
        var out: [String] = []
        for t in commandTypes {
            for n in t.names where n.hasPrefix(p) && !out.contains(n) { out.append(n) }
        }
        return Array(out.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(12))
    }

    // MARK: Running commands

    /// Starts a command by name (ribbon buttons, menus and the command line).
    func run(_ name: String) {
        guard let type = CommandEngine.commandType(named: name) else { log("Unknown command \"\(name.uppercased())\". Press F1 for help."); return }
        // While Select Cloud Points runs, its ribbon buttons, menu items and the
        // action commands feed it as options so the tool stays active.
        if active is PointCloudSelectCommand, case .region? = prompt?.kind {
            if PointCloudSelectCommand.names.contains(name.uppercased()) { return }
            if let k = PointCloudSelectCommand.actionKeywords[name.uppercased()] { inputText = k; submit(); return }
        }
        if let cur = active {
            if type.isTransparent {
                // 'ZOOM / 'PAN inside another command.
                guard suspended == nil, let p = prompt else { return }
                suspended = (cur, p)
            } else {
                cancel(silent: true)
            }
        }
        if !type.isTransparent {
            document.viewState.tool = .select
            document.beginTransaction()
        }
        let cmd = type.init()
        active = cmd
        activeNames = type.names
        activeTitle = type.title
        lastCommandName = type.names[0]
        recent.removeAll { $0 == type.names[0] }
        recent.insert(type.names[0], at: 0)
        if recent.count > 12 { recent.removeLast() }
        pendingSelection = []
        echo("Command: \(type.names[0])")
        apply(cmd.begin(context))
    }

    /// Runs MEASUREGEOM straight into a mode ("D", "R", "A", "AR", "P", "Q").
    func runMeasure(_ mode: String) {
        run("MEASUREGEOM")
        guard let m = active as? MeasureGeomCommand else { return }
        apply(m.start(mode, context))
    }

    func repeatLast() {
        if let n = lastCommandName { run(n) }
    }

    private func apply(_ step: CommandStep) {
        switch step {
        case .prompt(let p):
            prompt = p
            if case .selection = p.kind {} else { pendingSelection = [] }
            document.viewState.objectWillChange.send()
        case .done:
            finishActive()
        }
    }

    private func finishActive() {
        let wasTransparent = active.map { type(of: $0).isTransparent } ?? false
        active = nil
        activeTitle = nil
        prompt = nil
        pendingSelection = []
        if wasTransparent, let (cmd, p) = suspended {
            suspended = nil
            active = cmd
            activeTitle = type(of: cmd).title
            prompt = p
            echo("Resuming \(type(of: cmd).names[0]) command.")
        } else {
            document.commitTransaction(activeTitle ?? lastCommandName ?? "Command")
        }
        document.viewState.objectWillChange.send()
    }

    /// Esc.
    func cancel(silent: Bool = false) {
        if transparent != nil {
            transparent = nil
            if let p = transparentOriginalPrompt { prompt = p }
            transparentOriginalPrompt = nil
            if !silent { echo("*Cancel*") }
            return
        }
        if let cmd = active {
            cmd.cancelled(context)
            let wasTransparent = type(of: cmd).isTransparent
            active = nil; activeTitle = nil; prompt = nil; pendingSelection = []
            if wasTransparent, let (c, p) = suspended { suspended = nil; active = c; activeTitle = type(of: c).title; prompt = p }
            else { document.commitTransaction(lastCommandName ?? "Command") }
            if !silent { echo("*Cancel*") }
        } else {
            document.viewState.selectedRefs = []
            document.viewState.selection = nil
        }
        inputText = ""
        document.viewState.objectWillChange.send()
    }

    // MARK: Input from the canvas

    /// A click at a (snapped) point while a point/distance/angle prompt is up.
    func clickPoint(_ p: Point2D, elevation: Double? = nil, onObject: Bool = true, otherElevations: [Double] = []) {
        guard let pr = prompt else { return }
        switch pr.kind {
        case .point, .distance, .angle:
            clickElevation = elevation
            clickInSpace = !onObject
            clickOtherElevations = elevation == nil ? [] : otherElevations
            deliver(.point(p))
            clickElevation = nil
            clickInSpace = false
            clickOtherElevations = []
        default: break
        }
    }

    /// A window or polygon drawn in a view while a region prompt is up.
    /// A window dragged in the 3D view or a stretch dragged in the profile view, for a `.screen` prompt of that kind.
    func submitScreenPick(_ r: ScreenPickResult) {
        guard let pr = prompt, case .screen(let want) = pr.kind else { return }
        switch (want, r) {
        case (.modelWindow, .modelWindow), (.stationRange, .stationRange): deliver(.screen(r))
        default: break
        }
    }

    func submitRegion(_ v: PointCloudVolume) {
        guard let pr = prompt, case .region = pr.kind else { return }
        deliver(.region(v))
    }

    /// A click on an object (or empty space) while a selection or pick prompt is up.
    func clickObject(_ ref: EntityRef?, at p: Point2D, shift: Bool) {
        guard let pr = prompt else { return }
        switch pr.kind {
        case .pick:
            if let r = ref { deliver(.pick(r, p)) } else { log("Nothing found at that point.") }
        case .selection:
            if let r = ref {
                if shift || pendingSelection.contains(r) { pendingSelection.removeAll { $0 == r } } else { pendingSelection.append(r) }
                echo("\(pendingSelection.count) found")
            }
        default: break
        }
    }

    func addToSelection(_ refs: [EntityRef], remove: Bool) {
        guard let pr = prompt, case .selection = pr.kind else { return }
        if remove { pendingSelection.removeAll { refs.contains($0) } }
        else { for r in refs where !pendingSelection.contains(r) { pendingSelection.append(r) } }
        echo("\(pendingSelection.count) found")
    }

    /// Return / right-click.
    func enter() {
        if !inputText.isEmpty { submit(); return }
        guard active != nil, let pr = prompt else { repeatLast(); return }
        switch pr.kind {
        case .selection:
            let set = pendingSelection
            if !set.isEmpty { previousSelection = set }
            deliver(.selection(set))
        default:
            deliver(.enter)
        }
    }

    // MARK: Typed input

    /// Submits the command-line text.
    func submit() {
        let raw = inputText.trimmingCharacters(in: .whitespaces)
        inputText = ""
        if active == nil && transparent == nil {
            guard !raw.isEmpty else { repeatLast(); return }
            if raw == "?" { run("HELP"); return }
            run(raw)
            return
        }
        guard let pr = prompt else { return }
        echo("\(pr.text) \(raw)")
        if raw.isEmpty { enter(); return }
        // Transparent commands and coordinate entry inside the running command.
        if raw.hasPrefix("'") {
            let name = String(raw.dropFirst()).uppercased()
            if let k = TransparentPointEntry.Kind(rawValue: name) { startTransparent(k); return }
            if let t = CommandEngine.commandType(named: name), t.isTransparent { run(name); return }
            log("Unknown transparent command '\(name).")
            return
        }
        if case .region = pr.kind, let k = PointCloudSelectCommand.actionKeywords[raw.uppercased()] {
            // A typed action command (POINTCLOUDDELETEPOINTS…) inside Select Cloud Points is one of its options.
            deliver(.keyword(k)); return
        }
        if case .selection = pr.kind {
            // A typed coordinate picks the object at that point, as in AutoCAD.
            if let p = parsePoint(raw, base: lastPoint) {
                if let hit = CommandSupport.hit(at: p, tolerance: pickTolerance, document) { addToSelection([hit], remove: false) } else { log("Nothing found at \(raw).") }
                return
            }
            handleSelectionKeyword(raw); return
        }
        if case .pick = pr.kind, let p = parsePoint(raw, base: lastPoint) {
            if let hit = CommandSupport.hit(at: p, tolerance: pickTolerance, document) { deliver(.pick(hit, p)) } else { log("Nothing found at \(raw).") }
            return
        }
        if case .keyword = pr.kind, matchKeyword(raw, pr.options) == nil, pr.options.contains(where: { !$0.keyword.isEmpty }) {
            log("Invalid option keyword."); return
        }
        if let input = parse(raw, for: pr) {
            // A point typed with a third number has a height: x,y,z says it, @dx,dy,dz the rise from the point before.
            if case .point = input, let z = typedHeight(raw) {
                if z.relative { clickRise = z.value; clickElevation = lastPointElevation.map { $0 + z.value } } else { clickElevation = z.value }
            }
            if case .point = input { clickTyped = true }
            deliver(input)
            clickElevation = nil; clickRise = nil; clickTyped = false
        } else { log("Invalid input for this prompt: \(raw)") }
    }

    private func handleSelectionKeyword(_ raw: String) {
        let k = raw.uppercased()
        switch k {
        case "ALL", "A":
            addToSelection(allSelectable(), remove: false)
        case "L", "LAST":
            if let id = lastCreatedID, document.project.entity(id: id) != nil { addToSelection([.drawing(id)], remove: false) } else if let e = document.project.entities.last { addToSelection([.drawing(e.id)], remove: false) }
        case "P", "PREVIOUS":
            addToSelection(previousSelection, remove: false)
        case "W", "WINDOW", "C", "CROSSING":
            log("Drag a window in the plan view (left→right selects inside, right→left crosses).")
        case "R", "REMOVE":
            log("Shift-click objects to remove them from the set.")
        default:
            // Allow typed object counts like entity IDs? Treat as Enter finishing.
            log("Expects a point or ALL/Last/Previous/Window/Crossing/Remove.")
        }
    }

    func allSelectable() -> [EntityRef] {
        let p = document.project
        var out: [EntityRef] = p.entities.filter { p.isLayerVisible($0.layer) && !p.isLayerLocked($0.layer) }.map { .drawing($0.id) }
        out += p.points.map { .cogoPoint($0.id) }
        for s in p.sites { out += s.parcels.map { .parcel(site: s.id, parcel: $0.id) }; out += s.featureLines.map { .featureLine(site: s.id, line: $0.id) } }
        out += p.alignments.map { .alignment($0.id) }
        for n in p.pipeNetworks { out += n.structures.map { .structure(network: n.id, structure: $0.id) }; out += n.runs.map { .pipeRun(network: n.id, run: $0.id) } }
        let hidden = document.hiddenRefs
        return out.filter { !hidden.contains($0) }
    }

    private func startTransparent(_ kind: TransparentPointEntry.Kind) {
        guard let pr = prompt, case .point(let base) = pr.kind else { log("'\(kind.rawValue) needs a point prompt.") ; return }
        transparentOriginalPrompt = pr
        let t = TransparentPointEntry(kind: kind, base: base ?? lastPoint, previousDirection: lastDirection)
        transparent = t
        echo("'\(kind.rawValue)  (\(kind.title))")
        prompt = t.firstPrompt(context)
    }

    /// Parses typed text against the current prompt: coordinates, relative
    /// and polar entry, numbers, keywords.
    func parse(_ raw: String, for pr: Prompt) -> CommandInput? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        // Keywords (first letters of an option, case-insensitive) win where allowed.
        if let kw = matchKeyword(text, pr.options) { return .keyword(kw) }
        switch pr.kind {
        case .point(let base), .distance(let base), .angle(let base):
            if let p = parsePoint(text, base: base ?? lastPoint) { return .point(p) }
            if let v = parseNumber(text) {
                if case .point = pr.kind {
                    // Direct distance entry along the cursor direction (ortho/polar applied).
                    if let b = base ?? lastPoint, let c = cursor {
                        let d = constrainedDirection(from: b, to: c)
                        return .point(b + d * v)
                    }
                    return nil
                }
                return .number(v)
            }
            if case .angle = pr.kind, let deg = CadGeometry.parseAngleDegrees(text) { return .number(deg) }
            return nil
        case .integer:
            if let v = Int(text) { return .number(Double(v)) }
            return parseNumber(text).map { .number($0) }
        case .real:
            if let v = parseNumber(text) { return .number(v) }
            if let deg = CadGeometry.parseAngleDegrees(text) { return .number(deg) }
            return nil
        case .text:
            return .text(text)
        case .keyword:
            return .text(text)
        case .screen(.stationRange):
            // Two stations typed as "start,end".
            let parts = text.split(separator: ",").compactMap { parseNumber(String($0).trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, parts[0] != parts[1] { return .screen(.stationRange(min(parts[0], parts[1]), max(parts[0], parts[1]))) }
            return nil
        case .selection, .pick, .region, .screen:
            return .text(text)
        }
    }

    private func matchKeyword(_ text: String, _ options: [PromptOption]) -> String? {
        guard !text.isEmpty, !options.isEmpty, Double(text) == nil else { return nil }
        let t = text.uppercased()
        if let o = options.first(where: { $0.keyword.uppercased() == t }) { return o.keyword }
        if let o = options.first(where: { $0.label.uppercased() == t }) { return o.keyword }
        if let o = options.first(where: { $0.label.uppercased().hasPrefix(t) && t.count >= 1 && !$0.keyword.isEmpty && $0.keyword.uppercased().hasPrefix(String(t.prefix(1))) }) { return o.keyword }
        return nil
    }

    func parseNumber(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: "")
        if let v = Double(t) { return v }
        // Architectural feet-inches 12'6" or fractions like 3/4.
        if t.contains("/"), let slash = t.firstIndex(of: "/"), let a = Double(t[..<slash]), let b = Double(t[t.index(after: slash)...]), b != 0 { return a / b }
        if t.hasSuffix("'"), let v = Double(t.dropLast()) { return v }
        return nil
    }

    /// "x,y", "@dx,dy", "@d<angle", "d<angle".
    func parsePoint(_ s: String, base: Point2D?) -> Point2D? {
        var t = s.replacingOccurrences(of: " ", with: "")
        let relative = t.hasPrefix("@")
        if relative { t.removeFirst() }
        if t.contains("<") {
            let parts = t.split(separator: "<", maxSplits: 1).map(String.init)
            guard parts.count == 2, let d = Double(parts[0]), let deg = CadGeometry.parseAngleDegrees(parts[1]) else { return nil }
            let a = deg * .pi / 180
            let origin = relative ? (base ?? .zero) : .zero
            return origin + Vector2D(dx: cos(a), dy: sin(a)) * d
        }
        let parts = t.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        let p = Point2D(x: x, y: y)
        if relative { return (base ?? .zero) + Vector2D(dx: p.x, dy: p.y) }
        return p
    }

    /// The third number of a typed point: "x,y,z" or "@dx,dy,dz".
    func typedHeight(_ s: String) -> (value: Double, relative: Bool)? {
        var t = s.replacingOccurrences(of: " ", with: "")
        let relative = t.hasPrefix("@")
        if relative { t.removeFirst() }
        let parts = t.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, Double(parts[0]) != nil, Double(parts[1]) != nil, let z = Double(parts[2]) else { return nil }
        return (z, relative)
    }

    // MARK: Delivery

    private func deliver(_ input: CommandInput) {
        if let t = transparent {
            switch t.receive(input, context) {
            case .next(let next): prompt = next
            case .resolved(let point):
                transparent = nil
                let original = transparentOriginalPrompt
                transparentOriginalPrompt = nil
                prompt = original
                if let p = point {
                    echo(String(format: ">>Resolved E %.4f N %.4f", p.x, p.y))
                    deliver(.point(p))
                }
            }
            document.viewState.objectWillChange.send()
            return
        }
        guard let cmd = active else { return }
        if case .point(let p) = input {
            if let b = basePoint(of: prompt) { lastDirection = (p - b).angle }
            lastPoint = p
            lastPointElevation = clickElevation
            lastPointRise = clickRise
            lastPointInSpace = clickInSpace
            lastPointOtherElevations = clickOtherElevations
            lastPointTyped = clickTyped
            snapOverride = nil
            osnapSuppressedOnce = false
        }
        apply(cmd.receive(input, context))
    }

    private func basePoint(of p: Prompt?) -> Point2D? {
        guard let p else { return nil }
        switch p.kind {
        case .point(let b), .distance(let b), .angle(let b): return b
        default: return nil
        }
    }

    /// Applies ORTHO / polar tracking to a cursor direction.
    func constrainedDirection(from b: Point2D, to c: Point2D) -> Vector2D {
        let v = c - b
        guard v.length > 1e-12 else { return Vector2D(dx: 1, dy: 0) }
        if orthoMode {
            return abs(v.dx) >= abs(v.dy) ? Vector2D(dx: v.dx >= 0 ? 1 : -1, dy: 0) : Vector2D(dx: 0, dy: v.dy >= 0 ? 1 : -1)
        }
        return v.normalized
    }

    /// Applies ORTHO to a cursor point relative to the prompt's base.
    func constrain(_ p: Point2D) -> Point2D {
        guard orthoMode, let b = basePoint(of: prompt) ?? lastPoint, active != nil else { return p }
        let v = p - b
        return abs(v.dx) >= abs(v.dy) ? Point2D(x: p.x, y: b.y) : Point2D(x: b.x, y: p.y)
    }

    /// Base point of the current point prompt (for the rubber band / dynamic input).
    var currentBase: Point2D? { basePoint(of: prompt) }

    func previewShapes() -> [PreviewShape] {
        active?.preview(cursor: cursor, context) ?? []
    }

    func noteCreated(_ id: UUID) { lastCreatedID = id }

    func setPreviousSelection(_ refs: [EntityRef]) { previousSelection = refs }
}

/// Object snap modes (OSNAP). Marker glyphs follow AutoCAD's AutoSnap.
enum OsnapMode: String, CaseIterable, Identifiable {
    case endpoint = "Endpoint", midpoint = "Midpoint", center = "Center", node = "Node", quadrant = "Quadrant", intersection = "Intersection", perpendicular = "Perpendicular", tangent = "Tangent", nearest = "Nearest"
    var id: String { rawValue }

    var abbreviation: String {
        switch self {
        case .endpoint: return "END"
        case .midpoint: return "MID"
        case .center: return "CEN"
        case .node: return "NOD"
        case .quadrant: return "QUA"
        case .intersection: return "INT"
        case .perpendicular: return "PER"
        case .tangent: return "TAN"
        case .nearest: return "NEA"
        }
    }
}

struct SnapResult {
    var point: Point2D
    var mode: OsnapMode
    /// The elevation of what was snapped to: a point of a cloud, a COGO point, a vertex of a superline or
    /// a pipe, the rim of a structure, the elevation linework is drawn at; 0 on what is flat (linework at
    /// 0, parcels, alignments, PDF sheets), as in AutoCAD.
    var elevation: Double? = nil
    /// The elevations of the other things snapped to at the same spot in plan (a flat line ending on a
    /// COGO point gives the point's elevation, with the line's 0 here).
    var otherElevations: [Double] = []
}
