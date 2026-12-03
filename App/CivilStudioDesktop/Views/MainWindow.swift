import SwiftUI
import CivilCore

/// Civil 3D layout: ribbon on top, Toolspace palette left, model space in the
/// centre (plan view and/or 3D model over profile view), properties palette
/// right, and a status bar with the coordinate/station tracker.
struct MainWindow: View {
    @EnvironmentObject var document: ProjectDocument
    @Environment(\.undoManager) private var undoManager
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        MainWindowBody(document: document, viewState: document.viewState, commands: document.commands, engine: document.engine)
            .focusedSceneObject(document)
            .onAppear { document.undoManager = undoManager; AgentConnector.shared.register(document) }
            .onChange(of: activeState) { _, state in if state == .key { AgentConnector.shared.setCurrent(document) } }
            .onChange(of: undoManager) { _, new in document.undoManager = new }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in document.xrefs.checkForChanges() }
    }
}

struct MainWindowBody: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @ObservedObject var engine: CommandEngine

    var body: some View {
        VStack(spacing: 0) {
            RibbonBar(document: document, viewState: viewState, commands: commands)
            Divider()
            HSplitView {
                if viewState.showToolspace {
                    ToolspaceView(document: document, viewState: viewState, commands: commands)
                        .frame(minWidth: 220, idealWidth: 260, maxWidth: 420)
                }
                VStack(spacing: 0) {
                    VSplitView {
                        modelSpace
                            .frame(minHeight: 240)
                            .layoutPriority(1)
                        if viewState.showProfileView {
                            ProfileViewPane(document: document, viewState: viewState)
                                .frame(minHeight: 160, idealHeight: 240)
                        }
                    }
                    .layoutPriority(1)
                    if engine.showCommandLine {
                        Divider()
                        CommandLineView(engine: engine, viewState: viewState)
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
        // Dialogs are windows of their own over this one (not sheets): this window says which it is and how
        // to build a dialog's view, and `commands.present` does the rest.
        .background(WindowReader { window in
            let dialogs = commands.dialogs
            if dialogs.content == nil {
                dialogs.content = { [weak document] kind in
                    guard let document else { return AnyView(EmptyView()) }
                    return AnyView(SheetRouter(kind: kind, document: document, viewState: document.viewState, commands: document.commands)
                        .environmentObject(document)
                        .focusedSceneObject(document))
                }
            }
            if let window { dialogs.hostWindow = window; FloatingPanelController.register(window, for: commands) }
        })
    }

    @ViewBuilder private var modelSpace: some View {
        switch viewState.modelLayout {
        case .plan:
            planPane
        case .planAndModel:
            HSplitView {
                planPane.frame(minWidth: 300).layoutPriority(1)
                ModelPane(document: document, viewState: viewState).frame(minWidth: 300)
            }
        case .model:
            ModelPane(document: document, viewState: viewState)
        }
    }
}

extension MainWindowBody {
    /// The plan view with its "To Sheet" button in the corner.
    var planPane: some View {
        PlanCanvas(document: document, viewState: viewState, commands: commands, engine: engine)
            .overlay(alignment: .topTrailing) {
                AddToSheetMenu(document: document, grab: .plan)
                    .font(.caption).controlSize(.small)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(6)
            }
    }
}

struct ModelPane: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("3D Model").font(.caption).fontWeight(.semibold).fixedSize()
                Spacer(minLength: 4)
                // The hint gives way first when the pane is narrow.
                Text("wheel: zoom on the cursor · drag: orbit about what you grab · ⌥drag or middle-drag: pan").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                Button { document.engine.runMeasure("D") } label: { Image(systemName: "ruler") }.buttonStyle(.borderless)
                    .help("Measure between points in 3D: the cursor snaps to ends, middles, inverts, rims and points")
                AddToSheetMenu(document: document, grab: .model3D).font(.caption).controlSize(.small)
                Picker("", selection: $viewState.orthographic3D) {
                    Text("Perspective").tag(false)
                    Text("Orthographic").tag(true)
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small).font(.caption).fixedSize()
                .help("Perspective: things farther away look smaller. Orthographic: no vanishing point, so everything is the size it is and parallel lines stay parallel (PERSPECTIVE 1 or 0)")
                Toggle("Shaded", isOn: $viewState.shadeSurfaces3D).toggleStyle(.checkbox).font(.caption).fixedSize()
                Toggle("Wire", isOn: $viewState.wireframe3D).toggleStyle(.checkbox).font(.caption).fixedSize()
                Button { viewState.zoomExtentsRequested += 1 } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }.buttonStyle(.borderless).help("Frame all")
            }
            .padding(.horizontal, 8).frame(height: 20).background(.bar)
            ModelView3D(document: document, viewState: viewState)
        }
    }
}

struct StatusBar: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @ObservedObject var engine: CommandEngine

    @ObservedObject var xrefs: XrefCache

    init(document: ProjectDocument, viewState: ViewState, commands: AppCommands) {
        self.document = document; self.viewState = viewState; self.commands = commands; self.engine = document.engine; self.xrefs = document.xrefs
    }

    var body: some View {
        HStack(spacing: 14) {
            Text(viewState.lastMessage).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            if !xrefs.changedPaths.isEmpty {
                // AutoCAD's xref balloon: a referenced file changed on disk.
                Button { commands.reloadXref(nil) } label: {
                    Label("\(xrefs.changedPaths.count) reference\(xrefs.changedPaths.count == 1 ? "" : "s") changed — Reload", systemImage: "exclamationmark.arrow.circlepath")
                }.buttonStyle(.borderless).foregroundStyle(.orange).help(xrefs.changedPaths.sorted().joined(separator: "\n"))
            }
            Spacer()
            CursorReadout(document: document, cursor: viewState.cursor)
            Divider().frame(height: 14)
            Text("Layer: \(document.project.currentLayer)").foregroundStyle(.secondary)
            Toggle(isOn: $engine.orthoMode) { Text("ORTHO") }.toggleStyle(.button).buttonStyle(.borderless).help("Ortho mode (F8)")
            Menu {
                Toggle("Object Snap On (F3)", isOn: $engine.osnapEnabled)
                Divider()
                ForEach(OsnapMode.allCases) { m in
                    Toggle(m.rawValue, isOn: Binding(get: { engine.osnapModes.contains(m) }, set: { on in if on { engine.osnapModes.insert(m) } else { engine.osnapModes.remove(m) } }))
                }
                Divider()
                Button("Select All") { engine.osnapModes = Set(OsnapMode.allCases) }
                Button("Clear All") { engine.osnapModes = [] }
                Divider()
                Toggle("Snap to Elevations (OSNAPZ 0)", isOn: Binding(get: { !engine.snapFlat }, set: { engine.snapFlat = !$0 }))
                Button("Object Snap Settings…") { commands.present(.draftingSettings) }
            } label: {
                Text("OSNAP").fontWeight(engine.osnapEnabled ? .bold : .regular).foregroundStyle(engine.osnapEnabled ? Color.accentColor : .secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Running object snaps: click to choose modes (F3 toggles; Shift+right-click in the drawing for a one-shot override)")
            Button { engine.snapFlat.toggle() } label: {
                Text("SNAP Z").fontWeight(engine.snapFlat ? .regular : .bold).foregroundStyle(engine.snapFlat ? Color.secondary : Color.accentColor)
            }.buttonStyle(.borderless)
                .help("On: an object snap takes the elevation of what it lands on, and MOVE, COPY, ALIGN and grips go up or down to it (OSNAPZ 0). Off: snaps are flat, as if everything were at elevation 0, and they stay in plan (OSNAPZ 1).")
            Button { engine.selectionCycling.toggle() } label: {
                Text("SC").fontWeight(engine.selectionCycling ? .bold : .regular).foregroundStyle(engine.selectionCycling ? Color.accentColor : Color.secondary)
            }.buttonStyle(.borderless)
                .help("Selection cycling: a click where several objects lie (a point under a line) lists them beside the pointer, to pick another from; Tab steps through them (SELECTIONCYCLING).")
            Toggle(isOn: $engine.dynamicInput) { Text("DYN") }.toggleStyle(.button).buttonStyle(.borderless).help("Dynamic input (F12)")
            Toggle(isOn: $engine.showCommandLine) { Image(systemName: "terminal") }.toggleStyle(.button).buttonStyle(.borderless).help("Command line")
            if !viewState.hiddenRefs.isEmpty {
                Button { commands.endIsolation() } label: { Label("\(viewState.hiddenRefs.count) hidden", systemImage: "lightbulb.slash") }
                    .buttonStyle(.borderless).foregroundStyle(Color.orange).help("Objects hidden by Hide/Isolate Objects: click to end object isolation")
            }
            Divider().frame(height: 14)
            Button { commands.zoomExtents() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                .buttonStyle(.borderless).help("Zoom Extents (⇧⌘E)")
            Toggle(isOn: $viewState.showToolspace) { Image(systemName: "sidebar.left") }.toggleStyle(.button).buttonStyle(.borderless).help("Toolspace")
            Toggle(isOn: Binding(get: { viewState.modelLayout != .plan }, set: { viewState.modelLayout = $0 ? .planAndModel : .plan })) { Image(systemName: "cube") }.toggleStyle(.button).buttonStyle(.borderless).help("3D Model")
            Toggle(isOn: $viewState.showProfileView) { Image(systemName: "chart.xyaxis.line") }.toggleStyle(.button).buttonStyle(.borderless).help("Profile View")
            Toggle(isOn: $viewState.showInspector) { Image(systemName: "sidebar.right") }.toggleStyle(.button).buttonStyle(.borderless).help("Properties")
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }
}

/// The crosshair's coordinates, the ground elevation under it and its station on the alignment in hand.
/// The only view that follows the mouse.
struct CursorReadout: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var cursor: CursorTracker

    var body: some View {
        if let c = cursor.world {
            let unit = document.project.linearUnit.abbreviation
            Text("E \(c.easting, specifier: "%.3f")  N \(c.northing, specifier: "%.3f")")
            if let (z, s) = document.elevation(at: c) {
                Text("Z \(z, specifier: "%.3f") \(unit) (\(s.name))")
            } else {
                Text("Z —")
            }
            if let aid = document.contextAlignmentID, let g = document.geometry(for: aid), let so = g.stationOffset(of: c) {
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
        case .createAssembly: CreateAssemblySheet(document: document, commands: commands)
        case .createCorridor: CreateCorridorSheet(document: document, viewState: viewState, commands: commands)
        case .createParcel: CreateParcelSheet(document: document, viewState: viewState, commands: commands)
        case .createFeatureLine: CreateFeatureLineSheet(document: document, viewState: viewState, commands: commands)
        case .createGrading: CreateGradingSheet(document: document, viewState: viewState, commands: commands)
        case .createPipeNetwork: CreatePipeNetworkSheet(document: document, viewState: viewState, commands: commands)
        case .corridorVolumes(let id): CorridorVolumesSheet(corridorID: id, document: document)
        case .parcelReport(let id): ParcelReportSheet(parcelID: id, document: document)
        case .layerProperties: LayerPropertiesSheet(document: document, commands: commands)
        case .customizeRibbon: RibbonCustomizeSheet()
        case .planSheets: PlanSheetsSheet(document: document, viewState: viewState, commands: commands)
        case .newSheet: NewSheetSheet(document: document, viewState: viewState, commands: commands)
        case .draftingSettings: DraftingSettingsSheet(engine: document.engine)
        case .elevationEditor(let sid, let lid): SuperlineElevationEditorSheet(document: document, viewState: viewState, target: .superline(site: sid, line: lid))
        case .pipeRunElevations(let nid, let rid): SuperlineElevationEditorSheet(document: document, viewState: viewState, target: .pipeRun(network: nid, run: rid))
        case .pipeCatalog: PipeCatalogSheet(document: document, commands: commands)
        case .structureCatalog: StructureCatalogSheet(document: document, commands: commands)
        case .catalogLibraries: CatalogLibrarySheet(document: document, commands: commands)
        case .takeoff: TakeoffSheet(document: document)
        case .createPointGroup: CreatePointGroupSheet(document: document, viewState: viewState)
        case .descriptionKeys: DescriptionKeysSheet(document: document, commands: commands)
        case .setLocation: SetLocationSheet(document: document, viewState: viewState, commands: commands)
        case .insertBlock: InsertBlockSheet(document: document, commands: commands)
        case .editAttributes(let id): EditAttributesSheet(document: document, entityID: id)
        case .blockAttributes(let id): BlockAttributeManagerSheet(document: document, blockID: id)
        case .attachXref(let url, let kind): AttachXrefSheet(document: document, commands: commands, url: url, kind: kind)
        case .xrefManager: XrefManagerSheet(document: document, commands: commands)
        case .placePdf(let url, let id): PlacePdfSheet(document: document, commands: commands, url: url, existing: id)
        case .attachPointCloud(let url): AttachPointCloudSheet(document: document, commands: commands, url: url)
        case .pointCloudManager: PointCloudManagerSheet(document: document, commands: commands)
        case .pointCloudCrops: PointCloudCropsSheet(document: document, viewState: viewState, commands: commands)
        case .pointCloudStyle(let id): PointCloudStyleSheet(document: document, commands: commands, cloudID: id)
        case .createSurfaceFromPointCloud(let id): CreateSurfaceFromPointCloudSheet(document: document, commands: commands, preselected: id)
        case .exportPointCloud(let id): ExportPointCloudSheet(document: document, commands: commands, preselected: id)
        case .classifyPointCloud(let id): ClassifyPointCloudSheet(document: document, commands: commands, preselected: id)
        case .autoClassifyPointCloud(let id): AutoClassifyPointCloudSheet(document: document, commands: commands, preselected: id)
        case .fitPointClouds(let id): FitPointCloudsSheet(document: document, commands: commands, preselected: id)
        case .drapeToCloud: DrapeToCloudSheet(document: document, viewState: viewState, commands: commands)
        case .superlinesFromObjects: CreateSuperlinesFromObjectsSheet(document: document, viewState: viewState, commands: commands)
        case .stakeout(let refs): StakeoutSheet(refs: refs, document: document, viewState: viewState, commands: commands)
        case .stakeoutReport: StakeoutReportSheet(document: document, commands: commands)
        case .trenchTemplate(let id): TrenchTemplateSheet(document: document, commands: commands, preselected: id)
        case .trenchMaterials(let id): TrenchMaterialsSheet(document: document, commands: commands, preselected: id)
        case .exportIFC: ExportIFCSheet(document: document, commands: commands)
        case .hardscape(let draft): HardscapeSheet(document: document, commands: commands, draft: draft)
        case .hardscapeReport(let id): HardscapeReportSheet(document: document, commands: commands, preselected: id)
        case .formwork(let id): FormworkSheet(document: document, commands: commands, preselected: id)
        case .hardscapeSurfaces(let id): HardscapeSurfacesSheet(document: document, commands: commands, preselected: id)
        case .exportPoints: ExportPointsSheet(document: document, commands: commands)
        case .pointDisplay: PointDisplaySheet(document: document, viewState: viewState, commands: commands)
        case .floorFlatness: FloorFlatnessSheet(document: document, viewState: viewState, commands: commands)
        case .agentConnector: AgentConnectorSheet(connector: AgentConnector.shared)
        }
    }
}
