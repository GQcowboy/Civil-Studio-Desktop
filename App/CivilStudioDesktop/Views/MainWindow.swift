import SwiftUI
import CivilCore

/// Civil 3D layout: ribbon on top, Toolspace palette left, model space in the
/// centre (plan view over profile view), properties palette right, and a
/// status bar with the coordinate/station tracker.
struct MainWindow: View {
    @EnvironmentObject var document: ProjectDocument
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        MainWindowBody(document: document, viewState: document.viewState, commands: document.commands)
            .focusedSceneObject(document)
            .onAppear { document.undoManager = undoManager; SnapshotSupport.armIfRequested(document: document) }
            .onChange(of: undoManager) { _, new in document.undoManager = new }
    }
}

private struct MainWindowBody: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        VStack(spacing: 0) {
            RibbonBar(document: document, viewState: viewState, commands: commands)
            Divider()
            HSplitView {
                if viewState.showToolspace {
                    ToolspaceView(document: document, viewState: viewState, commands: commands)
                        .frame(minWidth: 220, idealWidth: 260, maxWidth: 420)
                }
                VSplitView {
                    PlanCanvas(document: document, viewState: viewState, commands: commands)
                        .frame(minHeight: 240)
                        .layoutPriority(1)
                    if viewState.showProfileView {
                        ProfileViewPane(document: document, viewState: viewState)
                            .frame(minHeight: 160, idealHeight: 240)
                    }
                }
                .layoutPriority(1)
                if viewState.showInspector {
                    InspectorView(document: document, viewState: viewState, commands: commands)
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 440)
                }
            }
            Divider()
            StatusBar(document: document, viewState: viewState, commands: commands)
        }
        .sheet(item: $commands.sheet) { kind in
            SheetRouter(kind: kind, document: document, viewState: viewState, commands: commands)
        }
    }
}

struct StatusBar: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        HStack(spacing: 14) {
            Text(viewState.lastMessage).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            Spacer()
            tracker
            Divider().frame(height: 14)
            Button { commands.zoomExtents() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                .buttonStyle(.borderless).help("Zoom Extents (⇧⌘E)")
            Toggle(isOn: $viewState.showToolspace) { Image(systemName: "sidebar.left") }.toggleStyle(.button).buttonStyle(.borderless).help("Toolspace")
            Toggle(isOn: $viewState.showProfileView) { Image(systemName: "chart.xyaxis.line") }.toggleStyle(.button).buttonStyle(.borderless).help("Profile View")
            Toggle(isOn: $viewState.showInspector) { Image(systemName: "sidebar.right") }.toggleStyle(.button).buttonStyle(.borderless).help("Properties")
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }

    @ViewBuilder private var tracker: some View {
        if let c = viewState.cursorWorld {
            let unit = document.project.linearUnit.abbreviation
            Text("E \(c.easting, specifier: "%.3f")  N \(c.northing, specifier: "%.3f")")
            if let (z, s) = document.elevation(at: c) {
                Text("Z \(z, specifier: "%.3f") \(unit) (\(s.name))")
            } else {
                Text("Z —")
            }
            if let aid = viewState.selection?.alignmentID, let g = document.geometry(for: aid), let so = g.stationOffset(of: c) {
                let f = StationFormatter(unit: document.project.linearUnit)
                Text("Sta \(f.string(for: so.station))  Off \(so.offset, specifier: "%+.3f")")
            }
        } else {
            Text("E —  N —")
        }
    }
}

struct SheetRouter: View {
    let kind: SheetKind
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        switch kind {
        case .createSurface: CreateSurfaceSheet(document: document, commands: commands)
        case .createAlignment: CreateAlignmentSheet(document: document, commands: commands)
        case .createSurfaceProfile: CreateSurfaceProfileSheet(document: document, viewState: viewState, commands: commands)
        case .createLayoutProfile: CreateLayoutProfileSheet(document: document, viewState: viewState, commands: commands)
        case .createSampleLines: CreateSampleLinesSheet(document: document, viewState: viewState, commands: commands)
        case .volumes: VolumesSheet(document: document, commands: commands)
        case .importPoints(let url): ImportPointsSheet(url: url, document: document, commands: commands)
        case .eventViewer: EventViewerSheet(viewState: viewState, commands: commands)
        case .surfaceProperties(let id): SurfacePropertiesSheet(surfaceID: id, document: document, commands: commands)
        case .alignmentProperties(let id): AlignmentPropertiesSheet(alignmentID: id, document: document, commands: commands)
        }
    }
}
