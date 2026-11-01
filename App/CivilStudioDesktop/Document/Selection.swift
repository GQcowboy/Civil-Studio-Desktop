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
    /// Feature line creation: picking vertices (elevations from a surface).
    case featureLineLayout(siteID: UUID, lineID: UUID, surfaceID: UUID?)
    /// Pipe Network Layout Tools: placing structures connected by pipes.
    case pipeLayout(networkID: UUID)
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
        case .featureLineLayout: return "Create Feature Line"
        case .pipeLayout: return "Pipe Network Layout Tools"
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

/// Non-persistent UI state shared by the views.
final class ViewState: ObservableObject {
    @Published var selection: Selection?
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
    @Published var modelLayout: ModelLayout = .plan
    @Published var shadeSurfaces3D = true
    @Published var wireframe3D = false
    @Published var exaggeration3D: Double = 1
    @Published var cursorWorld: Point2D?
    @Published var zoomExtentsRequested = 0
    @Published var ribbonTab: RibbonTab = .home
    @Published var profileExaggeration: Double = 10
    @Published var hoveredStation: Double?
    @Published var sectionStation: Double?
    @Published var lastMessage: String = "Ready"
    @Published var eventLog: [String] = []

    func log(_ s: String) {
        lastMessage = s
        eventLog.append(s)
        if eventLog.count > 200 { eventLog.removeFirst() }
    }
}

enum RibbonTab: String, CaseIterable, Identifiable {
    case home = "Home", insert = "Insert", modify = "Modify", analyze = "Analyze", view = "View", output = "Output"
    var id: String { rawValue }
}

/// The civil object, not SwiftUI's layout alignment, is what `Alignment`
/// means throughout the app module.
typealias Alignment = CivilCore.Alignment
