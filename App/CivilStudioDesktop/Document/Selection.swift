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
}

/// Interactive tool active in the plan view.
enum PlanTool: Equatable {
    case select
    /// Alignment Creation Tools: picking PIs for the alignment with this id.
    case alignmentLayout(alignmentID: UUID)
    /// Pick a point to inquire station/offset, elevation.
    case inquiry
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
    @Published var showProfileView = true
    @Published var showInspector = true
    @Published var showToolspace = true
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
    case home = "Home", insert = "Insert", analyze = "Analyze", view = "View", output = "Output"
    var id: String { rawValue }
}

/// The civil object, not SwiftUI's layout alignment, is what `Alignment`
/// means throughout the app module.
typealias Alignment = CivilCore.Alignment
