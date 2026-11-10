import SwiftUI
import CivilCore

/// A ribbon with the Civil 3D tab/panel structure recovered from `c3d.cuix`:
/// Home (Palettes, Create Ground Data, Create Design, Profile & Section Views),
/// Design (every creation tool), Survey (points, COGO, feature codes), CAD (the
/// AutoCAD Draw, Modify, Layers and Drafting panels), Insert (blocks,
/// references, PDF, import, location), Point Cloud, Modify (civil object
/// editing), Analyze (inquiry, catalogs), Reports (every report), View, Output.
///
/// Panels collapse the way AutoCAD's do: when a tab is wider than the window,
/// panels fold from the right into one large button that opens the panel in a
/// popover, so nothing scrolls out of sight.
struct RibbonBar: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    /// Natural width and order of every panel seen expanded, per tab.
    @State private var metrics: [RibbonTab: [String: RibbonPanelMetric]] = [:]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(RibbonTab.allCases) { tab in
                    Button(tab.rawValue) { viewState.ribbonTab = tab }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(viewState.ribbonTab == tab ? Color(nsColor: .controlBackgroundColor) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .fontWeight(viewState.ribbonTab == tab ? .semibold : .regular)
                        .foregroundStyle(viewState.ribbonTab == tab ? .primary : .secondary)
                }
                if viewState.tool.isLayout {
                    Spacer()
                    Text(viewState.tool.title).font(.caption).foregroundStyle(.secondary)
                    if case .featureLineLayout = viewState.tool {
                        Button("Close (⇧↩)") { commands.finishLayout(close: true) }.controlSize(.small)
                    }
                    Button("Finish (↩)") { commands.finishLayout() }.controlSize(.small)
                    Button("Undo last") { commands.undoLastLayoutStep() }.controlSize(.small)
                    Button("Cancel (Esc)") { commands.cancelLayout() }.controlSize(.small)
                }
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(nsColor: .windowBackgroundColor))
            GeometryReader { geo in
                let tab = viewState.ribbonTab
                let collapsed = collapsedPanels(for: tab, available: geo.size.width - 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        if viewState.blockEdit != nil { blockEditorPanel }
                        switch tab {
                        case .home: homePanels
                        case .design: designPanels
                        case .survey: surveyPanels
                        case .cad: cadPanels
                        case .insert: insertPanels
                        case .pointCloud: pointCloudPanels
                        case .modify: modifyPanels
                        case .analyze: analyzePanels
                        case .reports: reportsPanels
                        case .view: viewPanels
                        case .output: outputPanels
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .coordinateSpace(name: "ribbon")
                    .environment(\.ribbonCollapsedPanels, collapsed)
                    .onPreferenceChange(RibbonPanelMetricKey.self) { seen in
                        var m = metrics[tab] ?? [:]
                        for (k, v) in seen where m[k] != v { m[k] = v }
                        if m != metrics[tab] { metrics[tab] = m }
                    }
                }
            }
            .frame(height: 94)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    /// Panels that fold into a button so the tab fits: from the right, until
    /// the expanded widths plus one button per collapsed panel fit.
    private func collapsedPanels(for tab: RibbonTab, available: CGFloat) -> Set<String> {
        guard let m = metrics[tab], !m.isEmpty, available > 0 else { return [] }
        let ordered = m.sorted { $0.value.x < $1.value.x }
        var total = ordered.reduce(0) { $0 + $1.value.width }
        var out = Set<String>()
        for p in ordered.reversed() where total > available {
            total -= p.value.width - RibbonLayout.collapsedPanelWidth
            out.insert(p.key)
        }
        return out
    }

    private var hasSurface: Bool { !document.project.surfaces.isEmpty }
    private var hasAlignment: Bool { !document.project.alignments.isEmpty }
    private var hasPoints: Bool { !document.project.points.isEmpty }
    private var hasAssembly: Bool { !document.project.assemblies.isEmpty }
    private var hasFeatureLine: Bool { document.project.sites.contains { !$0.featureLines.isEmpty } }
    private var hasCloud: Bool { !document.project.pointClouds.isEmpty }
    private var hasNetwork: Bool { !document.project.pipeNetworks.isEmpty }

    // MARK: Home

    @ViewBuilder private var homePanels: some View {
        RibbonPanel("Palettes") {
            RibbonButton("Toolspace", system: "sidebar.left", large: true) { viewState.showToolspace.toggle() }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Properties", system: "list.bullet.rectangle") { viewState.showInspector.toggle() }
                RibbonButton("Event Viewer", system: "exclamationmark.bubble") { commands.present(.eventViewer) }
            }
        }
        RibbonPanel("Create Ground Data") {
            RibbonButton("Surfaces", system: "mountain.2", large: true) { commands.present(.createSurface) }
                .contextMenu { surfaceMenuItems }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Create Point", system: "plus.circle") { commands.run("CREATEPOINT") }
                RibbonButton("Import Points", system: "square.and.arrow.down") { commands.importPoints() }
                RibbonButton("Import LandXML", system: "doc.badge.arrow.up") { commands.importLandXML() }
            }
        }
        RibbonPanel("Create Design") {
            RibbonButton("Alignment", system: "point.topleft.down.to.point.bottomright.curvepath", large: true) { commands.present(.createAlignment) }
            RibbonButton("Profile", system: "chart.line.uptrend.xyaxis", large: true) { commands.present(.createSurfaceProfile) }.disabled(!hasAlignment || !hasSurface)
            RibbonButton("Corridor", system: "road.lanes", large: true) { commands.present(.createCorridor) }.disabled(!hasAlignment || !hasAssembly)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Parcel", system: "square.dashed") { commands.present(.createParcel) }
                RibbonButton("Superline", system: "scribble") { commands.present(.createFeatureLine) }
                RibbonButton("Grading", system: "triangle.lefthalf.filled") { commands.present(.createGrading) }.disabled(!hasFeatureLine)
            }
            RibbonButton("Pipe Network", system: "pipe.and.drop", large: true) { commands.present(.createPipeNetwork) }
            RibbonButton("More…", system: "ellipsis.circle", large: true) { viewState.ribbonTab = .design }
        }
        RibbonPanel("Profile & Section Views") {
            RibbonButton("Profile View", system: "chart.xyaxis.line", large: true) { viewState.showProfileView.toggle() }
            RibbonButton("Quick Profile", system: "chart.line.uptrend.xyaxis", large: true) { commands.run("CREATEQUICKPROFILE") }.disabled(document.project.surfaces.isEmpty && document.project.pointClouds.isEmpty)
            RibbonButton("3D Model", system: "cube", large: true) { viewState.modelLayout = viewState.modelLayout == .plan ? .planAndModel : .plan }
            RibbonButton("Zoom Extents", system: "arrow.up.left.and.down.right.magnifyingglass", large: true) { commands.zoomExtents() }
        }
    }

    @ViewBuilder private var surfaceMenuItems: some View {
        Button("Create Surface…") { commands.present(.createSurface) }
        Button("Create Surface from Selection…") { commands.present(.createSurface) }.disabled(commands.definitionFromSelection().isEmpty)
        Menu("Add Selection to Surface") {
            ForEach(document.project.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: commands.definitionFromSelection()) } }
            if document.project.surfaces.isEmpty { Text("No surfaces") }
        }.disabled(commands.definitionFromSelection().isEmpty)
        Menu("Rebuild Surface") {
            ForEach(document.project.surfaces.filter(\.isRebuildable)) { s in Button(s.name) { commands.rebuildSurface(s.id) } }
        }
    }

    // MARK: Design

    /// Design tab: every creation tool, grouped as Civil 3D's Create Design menus.
    @ViewBuilder private var designPanels: some View {
        RibbonPanel("Surfaces") {
            RibbonButton("Create Surface", system: "mountain.2", large: true) { commands.present(.createSurface) }
                .contextMenu { surfaceMenuItems }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("From Selection", system: "cursorarrow.click.2") { commands.present(.createSurface) }.disabled(commands.definitionFromSelection().isEmpty)
                Menu { ForEach(document.project.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: commands.definitionFromSelection()) } }; if document.project.surfaces.isEmpty { Text("No surfaces") } } label: { Label("Add Selection to Surface", systemImage: "plus.square.on.square") }
                    .menuStyle(.borderlessButton).font(.caption).disabled(commands.definitionFromSelection().isEmpty).fixedSize()
                Menu { ForEach(document.project.surfaces.filter(\.isRebuildable)) { s in Button(s.name) { commands.rebuildSurface(s.id) } }; if document.project.surfaces.isEmpty { Text("No surfaces") } } label: { Label("Rebuild", systemImage: "arrow.clockwise") }
                    .menuStyle(.borderlessButton).font(.caption).fixedSize()
            }
        }
        RibbonPanel("Alignments & Profiles") {
            RibbonButton("Alignment", system: "point.topleft.down.to.point.bottomright.curvepath", large: true) { commands.present(.createAlignment) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Alignment from Objects", system: "arrow.triangle.2.circlepath") { commands.run("ALIGNMENTFROMOBJECTS") }
                RibbonButton("Surface Profile", system: "chart.line.uptrend.xyaxis") { commands.present(.createSurfaceProfile) }.disabled(!hasAlignment || !hasSurface)
                RibbonButton("Profile Creation Tools", system: "pencil.and.ruler") { commands.present(.createLayoutProfile) }.disabled(!hasAlignment)
            }
            RibbonButton("Sample Lines", system: "rectangle.split.3x1", large: true) { commands.present(.createSampleLines) }.disabled(!hasAlignment)
        }
        RibbonPanel("Corridors") {
            RibbonButton("Assembly", system: "square.split.diagonal", large: true) { commands.present(.createAssembly) }
            RibbonButton("Corridor", system: "road.lanes", large: true) { commands.present(.createCorridor) }.disabled(!hasAlignment || !hasAssembly)
        }
        RibbonPanel("Sites") {
            RibbonButton("Parcel", system: "square.dashed", large: true) { commands.present(.createParcel) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Parcel from Objects", system: "arrow.triangle.2.circlepath") { commands.run("PARCELFROMOBJECTS") }
                RibbonButton("Superline", system: "scribble") { commands.present(.createFeatureLine) }
                RibbonButton("Superlines from Objects", system: "arrow.triangle.2.circlepath") { commands.present(.superlinesFromObjects) }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Elevation Editor", system: "tablecells") { if case .featureLine(let sid, let lid)? = viewState.selection { commands.present(.elevationEditor(site: sid, line: lid)) } }.disabled({ if case .featureLine = viewState.selection { return false } else { return true } }())
                RibbonButton("Grading", system: "triangle.lefthalf.filled") { commands.present(.createGrading) }.disabled(!hasFeatureLine)
            }
        }
        RibbonPanel("Pipe Networks") {
            RibbonButton("Pipe Network", system: "pipe.and.drop", large: true) { commands.present(.createPipeNetwork) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Draw Pipe Run", system: "scribble.variable") { commands.run("PIPERUN") }
                RibbonButton("Place Structure", system: "circle.circle") { commands.run("STRUCTURE") }
                RibbonButton("Pipe Runs from Objects", system: "arrow.triangle.2.circlepath") { commands.run("PIPERUNFROMOBJECTS") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Pipe Catalog", system: "cylinder") { commands.present(.pipeCatalog) }
                RibbonButton("Structure Catalog", system: "shippingbox") { commands.present(.structureCatalog) }
                RibbonButton("Trench Template", system: "rectangle.split.1x2") { commands.run("TRENCHTEMPLATE") }.disabled(!hasNetwork)
            }
        }
    }

    // MARK: Survey

    /// Survey tab: points, COGO, feature codes and surfaces from survey data.
    @ViewBuilder private var surveyPanels: some View {
        RibbonPanel("Points") {
            RibbonButton("Create Point", system: "plus.circle", large: true) { commands.run("CREATEPOINT") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Bearing/Distance", system: "location.north.line") { commands.run("POINTBYBEARING") }
                RibbonButton("Points from Objects", system: "arrow.triangle.2.circlepath") { commands.run("POINTSFROMENTITIES") }
                RibbonButton("Stakeout", system: "scope") { commands.run("STAKEOUT") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Import Points", system: "square.and.arrow.down") { commands.importPoints() }
                RibbonButton("Export Points", system: "square.and.arrow.up") { commands.exportPoints() }.disabled(!hasPoints)
                RibbonButton("Create Point Group", system: "folder.badge.plus") { commands.present(.createPointGroup) }
            }
        }
        RibbonPanel("COGO") {
            RibbonButton("Inverse", system: "arrow.left.and.right", large: true) { commands.run("COGOINVERSE") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Measure", system: "ruler") { commands.run("MEASUREGEOM") }
                RibbonButton("Distance", system: "arrow.left.and.right") { commands.run("DIST") }
                RibbonButton("ID Point", system: "mappin.and.ellipse") { commands.run("ID") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Area", system: "square.dashed") { commands.run("AREA") }
                RibbonButton("Line by Bearing ('BD)", system: "line.diagonal") { commands.run("LINE"); document.engine.inputText = "'BD"; document.engine.submit() }
                RibbonButton("Create Line", system: "line.diagonal") { commands.run("LINE") }
            }
        }
        RibbonPanel("Feature Codes") {
            RibbonButton("Description Keys", system: "tag", large: true) { commands.present(.descriptionKeys) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Apply Keys", system: "wand.and.stars") { commands.run("APPLYDESCKEYS") }.disabled(!hasPoints)
                RibbonButton("Point Groups", system: "folder.badge.gearshape") { if let g = document.project.pointGroups.first { viewState.selection = .pointGroup(g.id) } }
            }
        }
        RibbonPanel("Surfaces") {
            RibbonButton("Create Surface", system: "mountain.2", large: true) { commands.present(.createSurface) }
                .contextMenu { surfaceMenuItems }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("From Selection", system: "cursorarrow.click.2") { commands.present(.createSurface) }.disabled(commands.definitionFromSelection().isEmpty)
                Menu { ForEach(document.project.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: commands.definitionFromSelection()) } }; if document.project.surfaces.isEmpty { Text("No surfaces") } } label: { Label("Add Selection to Surface", systemImage: "plus.square.on.square") }
                    .menuStyle(.borderlessButton).font(.caption).disabled(commands.definitionFromSelection().isEmpty).fixedSize()
                RibbonButton("Import LandXML", system: "doc.badge.arrow.up") { commands.importLandXML() }
            }
        }
    }

    // MARK: CAD

    /// CAD tab: the AutoCAD Draw, Modify, Layers and Drafting panels.
    @ViewBuilder private var cadPanels: some View {
        drawPanel
        modifyPanel
        layersPanel
        draftingPanel
    }

    /// CAD ▸ Draw (AutoCAD draw commands; Create Points and Line by Bearing live on Survey).
    @ViewBuilder private var drawPanel: some View {
        RibbonPanel("Draw") {
            RibbonButton("Line", system: "line.diagonal", large: true) { commands.run("LINE") }
            RibbonButton("Polyline", system: "scribble.variable", large: true) { commands.run("PLINE") }
            RibbonButton("Circle", system: "circle", large: true) { commands.run("CIRCLE") }
            RibbonButton("Arc", system: "circle.lefthalf.filled", large: true) { commands.run("ARC") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Rectangle", system: "rectangle") { commands.run("RECTANG") }
                RibbonButton("Polygon", system: "pentagon") { commands.run("POLYGON") }
                RibbonButton("Text", system: "textformat") { commands.run("TEXT") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Point", system: "plus.circle") { commands.run("POINT") }
                RibbonButton("Construction Line", system: "line.horizontal.3") { commands.run("XLINE") }
                RibbonButton("Divide / Measure", system: "ruler") { commands.run("DIVIDE") }
            }
        }
    }

    /// CAD ▸ Modify (AutoCAD modify commands; draw order and isolation are on View ▸ Visibility).
    @ViewBuilder private var modifyPanel: some View {
        RibbonPanel("Modify") {
            RibbonButton("Move", system: "arrow.up.and.down.and.arrow.left.and.right", large: true) { commands.run("MOVE") }
            RibbonButton("Copy", system: "doc.on.doc", large: true) { commands.run("COPY") }
            RibbonButton("Rotate", system: "rotate.right", large: true) { commands.run("ROTATE") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Stretch", system: "arrow.left.and.right") { commands.run("STRETCH") }
                RibbonButton("Mirror", system: "arrow.left.and.right.righttriangle.left.righttriangle.right") { commands.run("MIRROR") }
                RibbonButton("Scale", system: "arrow.up.left.and.arrow.down.right") { commands.run("SCALE") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Trim", system: "scissors") { commands.run("TRIM") }
                RibbonButton("Extend", system: "arrow.right.to.line") { commands.run("EXTEND") }
                RibbonButton("Offset", system: "square.on.square") { commands.run("OFFSET") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Fillet", system: "point.topleft.down.to.point.bottomright.curvepath.fill") { commands.run("FILLET") }
                RibbonButton("Chamfer", system: "triangle.lefthalf.filled") { commands.run("CHAMFER") }
                RibbonButton("Array", system: "square.grid.3x3") { commands.run("ARRAY") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Erase", system: "eraser") { commands.run("ERASE") }
                RibbonButton("Explode", system: "burst") { commands.run("EXPLODE") }
                RibbonButton("Join", system: "link") { commands.run("JOIN") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Break", system: "scissors.badge.ellipsis") { commands.run("BREAK") }
                RibbonButton("Lengthen", system: "arrow.left.and.line.vertical.and.arrow.right") { commands.run("LENGTHEN") }
                RibbonButton("Edit Polyline", system: "pencil.and.outline") { commands.run("PEDIT") }
            }
        }
    }

    /// CAD ▸ Layers.
    @ViewBuilder private var layersPanel: some View {
        RibbonPanel("Layers") {
            VStack(alignment: .leading, spacing: 4) {
                Picker("", selection: Binding(get: { document.project.currentLayer }, set: { v in document.mutate("Set Current Layer") { $0.currentLayer = v } })) {
                    ForEach(document.project.layers.filter { !$0.isFrozen }) { l in
                        HStack { RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(l.color))).frame(width: 10, height: 10); Text(l.name) }.tag(l.name)
                    }
                }.labelsHidden().frame(width: 150)
                RibbonButton("Layer Properties", system: "square.3.layers.3d.down.right") { commands.present(.layerProperties) }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Off", system: "lightbulb.slash") { commands.run("LAYOFF") }
                RibbonButton("Isolate", system: "square.stack.3d.up") { commands.run("LAYISO") }
                RibbonButton("Freeze", system: "snowflake") { commands.run("LAYFRZ") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Make Current", system: "checkmark.circle") { commands.run("LAYMCUR") }
                RibbonButton("Turn All On", system: "lightbulb") { commands.run("LAYON") }
                RibbonButton("Unisolate / Thaw", system: "square.stack.3d.down.right") { commands.run("LAYUNISO"); commands.run("LAYTHW") }
            }
        }
    }

    /// CAD ▸ Drafting (undo/redo, drafting settings, the status-bar toggles).
    @ViewBuilder private var draftingPanel: some View {
        RibbonPanel("Drafting") {
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Undo", system: "arrow.uturn.backward") { commands.run("UNDO") }
                RibbonButton("Redo", system: "arrow.uturn.forward") { commands.run("REDO") }
                RibbonButton("Drafting Settings", system: "gearshape") { commands.present(.draftingSettings) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Ortho (F8)", isOn: Binding(get: { document.engine.orthoMode }, set: { document.engine.orthoMode = $0 }))
                Toggle("Object snap (F3)", isOn: Binding(get: { document.engine.osnapEnabled }, set: { document.engine.osnapEnabled = $0 }))
                Toggle("Dynamic input (F12)", isOn: Binding(get: { document.engine.dynamicInput }, set: { document.engine.dynamicInput = $0 }))
            }.toggleStyle(.checkbox).font(.caption)
        }
    }

    // MARK: Insert

    /// Block panel (AutoCAD's Insert ▸ Block / Block Definition).
    @ViewBuilder private var blockPanel: some View {
        RibbonPanel("Block") {
            RibbonButton("Insert", system: "square.on.square.dashed", large: true) { commands.present(.insertBlock) }
            RibbonButton("Create Block", system: "square.on.square", large: true) { commands.run("BLOCK") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Edit Block", system: "pencil.and.outline") { commands.run("BEDIT") }
                RibbonButton("Define Attribute", system: "tag") { commands.run("ATTDEF") }
                RibbonButton("Edit Attributes", system: "tag.fill") { commands.run("EATTEDIT") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Attribute Manager", system: "list.bullet.rectangle") { commands.run("BATTMAN") }
                RibbonButton("Write Block", system: "square.and.arrow.up") { commands.run("WBLOCK") }
                RibbonButton("Explode", system: "burst") { commands.run("EXPLODE") }
            }
        }
    }

    /// Contextual panel while the Block Editor is open.
    @ViewBuilder private var blockEditorPanel: some View {
        RibbonPanel("Block Editor: \(viewState.blockEdit?.name ?? "")", collapsible: false) {
            RibbonButton("Save Block", system: "checkmark.square", large: true) { commands.run("BSAVE") }
            RibbonButton("Close Editor", system: "xmark.square", large: true) { commands.run("BCLOSE") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Define Attribute", system: "tag") { commands.run("ATTDEF") }
                RibbonButton("Zoom Extents", system: "arrow.up.left.and.arrow.down.right") { commands.zoomExtents() }
            }
        }
        .background(Color.yellow.opacity(0.18))
    }

    /// Insert ▸ Reference (XATTACH, External References palette, XCLIP, reload, bind).
    @ViewBuilder private var referencePanel: some View {
        RibbonPanel("Reference") {
            RibbonButton("Attach", system: "doc.on.doc", large: true) { commands.run("XATTACH") }
            RibbonButton("External References", system: "list.bullet.rectangle.portrait", large: true) { commands.present(.xrefManager) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Clip", system: "scissors") { commands.run("XCLIP") }
                RibbonButton("Reload All", system: "arrow.clockwise") { commands.reloadXref(nil) }
                RibbonButton("Bind", system: "link") { commands.run("XBIND") }
            }
        }
    }

    /// Insert ▸ PDF (Trimble-style two-point placement of plan sheets).
    @ViewBuilder private var pdfPanel: some View {
        RibbonPanel("PDF") {
            RibbonButton("Place PDF", system: "doc.richtext", large: true) { commands.attachPdf() }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Re-place", system: "arrow.triangle.2.circlepath") { commands.replaceSelectedPdf() }.disabled(document.project.pdfUnderlays.isEmpty)
                RibbonButton("Underlays", system: "square.stack") { viewState.showToolspace = true; viewState.toolspaceTab = 0 }
            }
        }
    }

    @ViewBuilder private var insertPanels: some View {
        blockPanel
        referencePanel
        pdfPanel
        RibbonPanel("Import") {
            RibbonButton("LandXML", system: "doc.badge.arrow.up", large: true) { commands.importLandXML() }
            RibbonButton("Points from File", system: "square.and.arrow.down", large: true) { commands.importPoints() }
            RibbonButton("DXF", system: "doc.richtext", large: true) { commands.importDXF() }
            RibbonButton("IFC", system: "cube.transparent", large: true) { commands.importIFC() }
            RibbonButton("Point Cloud", system: "aqi.medium", large: true) { commands.attachPointCloud() }
        }
        RibbonPanel("Location") {
            RibbonButton("Set Location", system: "mappin.and.ellipse", large: true) { commands.present(.setLocation) }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Map", selection: Binding(get: { MapSource(rawValue: document.project.backgroundMap) ?? .none }, set: { commands.setBackgroundMap($0) })) {
                    ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 190)
                Text(document.project.geoLocation?.summary ?? "No location set").font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 190, alignment: .leading)
            }
        }
    }

    // MARK: Point Cloud

    /// Point Cloud tab (Civil 3D's Point Cloud panel, spread over attach, display, crop, extract, ground and export).
    @ViewBuilder private var pointCloudPanels: some View {
        RibbonPanel("Point Cloud") {
            RibbonButton("Attach", system: "aqi.medium", large: true) { commands.attachPointCloud() }
            RibbonButton("Point Cloud Manager", system: "list.bullet.rectangle", large: true) { commands.present(.pointCloudManager) }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Reload", system: "arrow.clockwise") { commands.run("POINTCLOUDRELOAD") }.disabled(!hasCloud)
                RibbonButton("Detach", system: "xmark.circle") { commands.run("POINTCLOUDDETACH") }.disabled(!hasCloud)
                RibbonButton("Export", system: "square.and.arrow.up") { commands.run("POINTCLOUDEXPORT") }.disabled(!hasCloud)
            }
        }
        RibbonPanel("Display") {
            RibbonButton("Style", system: "paintpalette", large: true) { commands.run("POINTCLOUDSTYLE") }.disabled(!hasCloud)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Show All", system: "circle.grid.3x3.fill") { cloudFilter(.all) }.disabled(!hasCloud)
                RibbonButton("Ground Only", system: "circle.bottomhalf.filled") { cloudFilter(.ground) }.disabled(!hasCloud)
                RibbonButton("Non-ground", system: "circle.tophalf.filled") { cloudFilter(.nonGround) }.disabled(!hasCloud)
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Classes…", system: "line.3.horizontal.decrease.circle") { commands.run("POINTCLOUDCLASSES") }.disabled(!hasCloud)
                RibbonButton("Density", system: "circle.dotted") { commands.run("POINTCLOUDDENSITY") }.disabled(!hasCloud)
            }
        }
        RibbonPanel("Crop") {
            RibbonButton("Crop", system: "crop", large: true) { commands.run("POINTCLOUDCROP") }.disabled(!hasCloud)
            RibbonButton("Uncrop", system: "crop.rotate", large: true) { commands.run("POINTCLOUDUNCROP") }.disabled(!hasCloud)
        }
        RibbonPanel("Select Points") {
            RibbonButton("Select Points", system: "lasso", large: true) { commands.run("POINTCLOUDSELECT") }.disabled(!hasCloud)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Window", system: "rectangle.dashed") { runPointSelect("W") }.disabled(!hasCloud)
                RibbonButton("Polygon", system: "pentagon") { runPointSelect("P") }.disabled(!hasCloud)
                RibbonButton("Deselect", system: "xmark.rectangle") { commands.run("POINTCLOUDDESELECT") }.disabled(!hasPointSelection)
            }
        }
        RibbonPanel("Selected Points") {
            RibbonButton("Delete Points", system: "trash", large: true) { commands.run("POINTCLOUDDELETEPOINTS") }.disabled(!hasPointSelection)
            RibbonButton("To Layer", system: "square.3.layers.3d", large: true) { commands.run("POINTCLOUDPOINTSTOLAYER") }.disabled(!hasPointSelection)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Keep Only", system: "crop") { commands.run("POINTCLOUDKEEPPOINTS") }.disabled(!hasPointSelection)
                RibbonButton("Split to Cloud", system: "square.split.2x1") { commands.run("POINTCLOUDSPLITPOINTS") }.disabled(!hasPointSelection)
                RibbonButton("Classify", system: "tag") { commands.run("POINTCLOUDCLASSIFYSELECTION") }.disabled(!hasPointSelection)
            }
        }
        RibbonPanel("Extract") {
            RibbonButton("Points from Cloud", system: "smallcircle.filled.circle", large: true) { commands.run("POINTCLOUDCREATEPOINT") }.disabled(!hasCloud)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Extract Edge", system: "line.diagonal") { commands.run("POINTCLOUDEXTRACTEDGE") }.disabled(!hasCloud)
                RibbonButton("Extract Corner", system: "arrow.up.left.and.arrow.down.right") { commands.run("POINTCLOUDEXTRACTCORNER") }.disabled(!hasCloud)
                RibbonButton("Center Line", system: "cylinder") { commands.run("POINTCLOUDEXTRACTCENTERLINE") }.disabled(!hasCloud)
            }
        }
        RibbonPanel("Ground") {
            RibbonButton("Create Surface", system: "square.3.layers.3d.down.right", large: true) { commands.run("CREATESURFACEFROMPOINTCLOUD") }.disabled(!hasCloud)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Classify Ground", system: "mountain.2") { commands.run("POINTCLOUDCLASSIFYGROUND") }.disabled(!hasCloud || !hasSurface)
                RibbonButton("Classify Region", system: "lasso") { commands.run("POINTCLOUDCLASSIFY") }.disabled(!hasCloud)
                RibbonButton("Quick Profile", system: "chart.line.uptrend.xyaxis") { commands.run("CREATEQUICKPROFILE") }.disabled(!hasCloud && !hasSurface)
            }
        }
    }

    private var hasPointSelection: Bool { !viewState.cloudSelection.isEmpty }

    /// Select Points straight into window or polygon mode.
    private func runPointSelect(_ keyword: String) {
        commands.run("POINTCLOUDSELECT")
        document.engine.inputText = keyword
        document.engine.submit()
    }

    /// The selected cloud, else every cloud, takes the class filter.
    private func cloudFilter(_ f: PointCloudStyle.ClassFilter) {
        let picked = viewState.selectedRefs.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }
        for id in (picked.isEmpty ? document.project.pointClouds.map(\.id) : picked) { commands.setPointCloudClassFilter(id, f) }
    }

    // MARK: Modify

    @ViewBuilder private var modifyPanels: some View {
        RibbonPanel("Edit Elevations") {
            RibbonButton("Elevation Editor", system: "tablecells", large: true) {
                if case .featureLine(let sid, let lid)? = viewState.selection { commands.present(.elevationEditor(site: sid, line: lid)) }
                else if let s = document.project.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first { viewState.selection = .featureLine(site: s.id, line: fl.id); commands.present(.elevationEditor(site: s.id, line: fl.id)) }
            }.disabled(!hasFeatureLine)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Quick Elevation Edit", system: "bolt.badge.a") { commands.run("QUICKELEVATIONEDIT") }
                RibbonButton("Insert Elevation Point", system: "plus.circle") { commands.run("INSERTPI") }
                RibbonButton("Delete Elevation Point", system: "minus.circle") { commands.run("DELETEPI") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Elevations from Surface", system: "mountain.2") { commands.run("ELEVATIONSFROMSURFACE") }
                RibbonButton("Raise/Lower", system: "arrow.up.arrow.down") { commands.run("RAISELOWER") }
                RibbonButton("Set Grade Between Points", system: "angle") { commands.run("SETGRADE") }
            }
        }
        RibbonPanel("Edit Geometry") {
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Insert PI", system: "plus.diamond") { commands.run("INSERTPI") }
                RibbonButton("Delete PI", system: "minus.diamond") { commands.run("DELETEPI") }
                RibbonButton("Reverse", system: "arrow.uturn.backward") { commands.run("REVERSE") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Break", system: "scissors.badge.ellipsis") { commands.run("BREAK") }
                RibbonButton("Join", system: "link") { commands.run("JOIN") }
                RibbonButton("Stepped Offset", system: "square.on.square") { commands.run("OFFSET") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Superlines from Objects", system: "scribble") { commands.present(.superlinesFromObjects) }
                RibbonButton("Parcel from Objects", system: "square.dashed") { commands.run("PARCELFROMOBJECTS") }
                RibbonButton("Alignment from Objects", system: "point.topleft.down.to.point.bottomright.curvepath") { commands.run("ALIGNMENTFROMOBJECTS") }
            }
        }
        RibbonPanel("Ground Data") {
            RibbonButton("Rebuild Surface", system: "arrow.triangle.2.circlepath", large: true) {
                if let id = viewState.selection?.surfaceID { commands.rebuildSurface(id) }
            }.disabled(viewState.selection?.surfaceID == nil)
        }
        RibbonPanel("Design") {
            RibbonButton("Continue Alignment", system: "point.topleft.down.to.point.bottomright.curvepath", large: true) {
                if let id = viewState.selection?.alignmentID { viewState.tool = .alignmentLayout(alignmentID: id) }
            }.disabled(viewState.selection?.alignmentID == nil)
            RibbonButton("Pipe Elevations", system: "tablecells", large: true) {
                if case .pipe(let nid, let rid)? = viewState.selection { commands.present(.pipeRunElevations(network: nid, run: rid)) }
            }.disabled({ if case .pipe = viewState.selection { return false } else { return true } }())
            RibbonButton("Delete", system: "trash", large: true) {
                if let sel = viewState.selection { commands.delete(sel) }
            }.disabled(viewState.selection == nil)
        }
    }

    // MARK: Analyze

    @ViewBuilder private var analyzePanels: some View {
        RibbonPanel("Inquiry") {
            RibbonButton("Inquiry Tool", system: "scope", large: true) { document.engine.runMeasure("P") }
            RibbonButton("Measure", system: "ruler", large: true) { commands.run("MEASUREGEOM") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Distance", system: "arrow.left.and.right") { document.engine.runMeasure("D") }
                RibbonButton("Radius", system: "circle.dashed") { document.engine.runMeasure("R") }
                RibbonButton("Angle", system: "angle") { document.engine.runMeasure("A") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Area", system: "square.dashed.inset.filled") { document.engine.runMeasure("AR") }
                RibbonButton("Quick Measure", system: "bolt") { document.engine.runMeasure("Q") }
                RibbonButton("Match Properties", system: "paintbrush") { commands.run("MATCHPROP") }
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("ID Point", system: "mappin.and.ellipse") { commands.run("ID") }
                RibbonButton("List", system: "list.bullet.rectangle") { commands.run("LIST") }
                RibbonButton("Inverse", system: "arrow.left.and.right.square") { commands.run("COGOINVERSE") }
            }
        }
        RibbonPanel("Surfaces") {
            RibbonButton("Surface Properties", system: "info.circle", large: true) {
                if let id = viewState.selection?.surfaceID ?? document.project.surfaces.first?.id { commands.present(.surfaceProperties(id)) }
            }.disabled(!hasSurface)
            RibbonButton("Quick Profile", system: "chart.line.uptrend.xyaxis", large: true) { commands.run("CREATEQUICKPROFILE") }.disabled(!hasSurface && !hasCloud)
        }
        RibbonPanel("Pipe Networks") {
            RibbonButton("Pipe Catalog", system: "cylinder", large: true) { commands.present(.pipeCatalog) }
            RibbonButton("Structure Catalog", system: "shippingbox", large: true) { commands.present(.structureCatalog) }
            RibbonButton("Trench Template", system: "rectangle.split.1x2", large: true) { commands.run("TRENCHTEMPLATE") }.disabled(!hasNetwork)
        }
        RibbonPanel("Reports") {
            RibbonButton("Reports Tab", system: "doc.text.magnifyingglass", large: true) { viewState.ribbonTab = .reports }
        }
    }

    // MARK: Reports

    /// Reports tab: every report in one place (the web version's Reports page).
    @ViewBuilder private var reportsPanels: some View {
        RibbonPanel("Pipe Networks") {
            RibbonButton("Takeoff", system: "list.bullet.rectangle", large: true) { commands.present(.takeoff) }.disabled(!hasNetwork)
            RibbonButton("Trench Materials", system: "rectangle.split.1x2", large: true) { commands.run("TRENCHMATERIALS") }.disabled(!hasNetwork)
        }
        RibbonPanel("Volumes and Materials") {
            RibbonButton("Volumes Dashboard", system: "cube.transparent", large: true) { commands.present(.volumes) }.disabled(document.allSurfaces.count < 2)
            RibbonButton("Compute Materials", system: "tablecells", large: true) {
                if let id = viewState.selection?.corridorID ?? document.project.corridors.first?.id { commands.present(.corridorVolumes(id)) }
            }.disabled(document.project.corridors.isEmpty)
        }
        RibbonPanel("Design") {
            RibbonButton("Alignment Report", system: "doc.text.magnifyingglass", large: true) {
                if let id = document.contextAlignmentID ?? document.project.alignments.first?.id { commands.present(.alignmentProperties(id)) }
            }.disabled(!hasAlignment)
            RibbonButton("Parcel Report", system: "doc.plaintext", large: true) {
                if case .parcel(_, let pid)? = viewState.selection { commands.present(.parcelReport(pid)) }
                else if let pid = document.project.sites.flatMap(\.parcels).first?.id { commands.present(.parcelReport(pid)) }
            }.disabled(!document.project.sites.contains { !$0.parcels.isEmpty })
        }
        RibbonPanel("Survey") {
            RibbonButton("Stakeout Report", system: "scope", large: true) { commands.present(.stakeoutReport) }
        }
    }

    // MARK: View

    @ViewBuilder private var viewPanels: some View {
        RibbonPanel("Display") {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Points", isOn: $viewState.showPoints)
                Toggle("Point labels", isOn: $viewState.showPointLabels)
                Toggle("Contours", isOn: $viewState.showContours)
            }.toggleStyle(.checkbox).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("TIN edges", isOn: $viewState.showTinEdges)
                Toggle("Station labels", isOn: $viewState.showAlignmentStations)
                Toggle("Corridors", isOn: $viewState.showCorridors)
            }.toggleStyle(.checkbox).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Parcels", isOn: $viewState.showParcels)
                Toggle("Superlines / grading", isOn: $viewState.showFeatureLines)
                Toggle("Pipe networks", isOn: $viewState.showPipeNetworks)
            }.toggleStyle(.checkbox).font(.caption)
        }
        RibbonPanel("Model Viewports") {
            // Plan / Plan + 3D / 3D Model as three small stacked buttons, the current one tinted.
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ModelLayout.allCases) { layout in
                    Button { viewState.modelLayout = layout } label: {
                        HStack(spacing: 5) {
                            Image(systemName: layout == .plan ? "map" : (layout == .model ? "cube" : "rectangle.split.2x1")).font(.system(size: 11)).frame(width: 14)
                            Text(layout.rawValue).font(.system(size: 11))
                        }
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .frame(minWidth: 78, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4).fill(viewState.modelLayout == layout ? Color.accentColor.opacity(0.25) : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show the \(layout.rawValue.lowercased()) view")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Shaded surfaces", isOn: $viewState.shadeSurfaces3D)
                Toggle("Wireframe", isOn: $viewState.wireframe3D)
            }.toggleStyle(.checkbox).font(.caption)
            VStack(alignment: .leading) {
                Text("3D exaggeration \(viewState.exaggeration3D, specifier: "%.1f")×").font(.caption)
                Slider(value: $viewState.exaggeration3D, in: 1...10, step: 0.5).frame(width: 120)
            }
        }
        RibbonPanel("Navigation") {
            RibbonButton("Zoom", system: "magnifyingglass", large: true) { commands.run("ZOOM") }
            RibbonButton("Pan", system: "hand.raised", large: true) { commands.run("PAN") }
            RibbonButton("Zoom Extents", system: "arrow.up.left.and.down.right.magnifyingglass", large: true) { commands.zoomExtents() }
            VStack(alignment: .leading, spacing: 4) {
                Text("Trackpad scroll").font(.caption)
                Picker("", selection: Binding(get: { ThemeStore.shared.scrollWheel }, set: { ThemeStore.shared.scrollWheel = $0 })) {
                    ForEach(ScrollWheelAction.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 130)
                    .help("What a two-finger scroll does; the mouse wheel zooms, ⌘-scroll does the other, middle-drag pans, pinch zooms")
            }
        }
        RibbonPanel("Visibility") {
            RibbonButton("Isolate Objects", system: "eye", large: true) { commands.run("ISOLATEOBJECTS") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Hide Objects", system: "eye.slash") { commands.run("HIDEOBJECTS") }
                RibbonButton(viewState.hiddenRefs.isEmpty ? "End Isolation" : "End Isolation (\(viewState.hiddenRefs.count))", system: "lightbulb") { commands.run("UNISOLATEOBJECTS") }.disabled(viewState.hiddenRefs.isEmpty)
            }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Bring to Front", system: "square.3.stack.3d.top.filled") { commands.run("BRINGTOFRONT") }
                RibbonButton("Send to Back", system: "square.3.stack.3d.bottom.filled") { commands.run("SENDTOBACK") }
                RibbonButton("Draw Order…", system: "square.3.stack.3d") { commands.run("DRAWORDER") }
            }
        }
        RibbonPanel("Background Map") {
            RibbonButton("Set Location", system: "mappin.and.ellipse", large: true) { commands.present(.setLocation) }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Map", selection: Binding(get: { MapSource(rawValue: document.project.backgroundMap) ?? .none }, set: { commands.setBackgroundMap($0) })) {
                    ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 190)
                HStack { Text("Opacity").font(.caption); Slider(value: Binding(get: { document.project.mapOpacity }, set: { commands.setMapOpacity($0) }), in: 0.1...1).frame(width: 110) }
            }
        }
        RibbonPanel("Appearance") {
            VStack(alignment: .leading, spacing: 4) {
                Picker("Theme", selection: Binding(get: { ThemeStore.shared.appearance }, set: { ThemeStore.shared.appearance = $0 })) {
                    ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Picker("Model space", selection: Binding(get: { ThemeStore.shared.modelBackground }, set: { ThemeStore.shared.modelBackground = $0 })) {
                    ForEach(ModelBackground.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 200)
            }.font(.caption)
        }
        RibbonPanel("Profile View") {
            VStack(alignment: .leading) {
                Toggle("Show profile view", isOn: $viewState.showProfileView).toggleStyle(.checkbox).font(.caption)
                Text("Exaggeration \(viewState.profileExaggeration, specifier: "%.0f")×").font(.caption)
                Slider(value: $viewState.profileExaggeration, in: 1...50, step: 1).frame(width: 140)
            }
        }
    }

    // MARK: Output

    @ViewBuilder private var outputPanels: some View {
        RibbonPanel("Export") {
            RibbonButton("Export to LandXML", system: "square.and.arrow.up", large: true) { commands.exportLandXML() }
            RibbonButton("Export to DXF", system: "doc.richtext", large: true) { commands.exportDXF() }
            RibbonButton("Export to IFC", system: "cube.transparent", large: true) { commands.exportIFC() }.disabled(document.project.pipeNetworks.isEmpty)
            RibbonButton("Export Points", system: "list.number", large: true) { commands.exportPoints() }.disabled(!hasPoints)
            RibbonButton("Export Point Cloud", system: "aqi.medium", large: true) { commands.run("POINTCLOUDEXPORT") }.disabled(!hasCloud)
        }
    }
}

// MARK: - Panels

enum RibbonLayout {
    /// Width of a collapsed panel: one large button plus the panel padding and divider.
    static let collapsedPanelWidth: CGFloat = 64 + 20 + 1

    /// Symbol shown on a collapsed panel's button.
    static func icon(for title: String) -> String {
        switch title {
        case "Palettes": return "sidebar.left"
        case "Create Ground Data", "Surfaces", "Ground", "Ground Data": return "mountain.2"
        case "Create Design", "Design": return "pencil.and.ruler"
        case "Profile & Section Views", "Profile View": return "chart.xyaxis.line"
        case "Alignments & Profiles": return "point.topleft.down.to.point.bottomright.curvepath"
        case "Corridors": return "road.lanes"
        case "Sites": return "square.dashed"
        case "Pipe Networks": return "pipe.and.drop"
        case "Points": return "smallcircle.filled.circle"
        case "COGO", "Inquiry": return "ruler"
        case "Feature Codes": return "tag"
        case "Draw": return "pencil"
        case "Modify", "Edit Geometry": return "arrow.up.and.down.and.arrow.left.and.right"
        case "Layers": return "square.3.layers.3d.down.right"
        case "Drafting": return "gearshape"
        case "Block": return "square.on.square"
        case "Reference": return "doc.on.doc"
        case "PDF": return "doc.richtext"
        case "Import": return "square.and.arrow.down"
        case "Location", "Background Map": return "mappin.and.ellipse"
        case "Point Cloud": return "aqi.medium"
        case "Display": return "eye"
        case "Crop": return "crop"
        case "Extract": return "line.diagonal"
        case "Edit Elevations": return "tablecells"
        case "Reports": return "doc.text.magnifyingglass"
        case "Volumes and Materials": return "cube.transparent"
        case "Survey": return "scope"
        case "Model Viewports": return "cube"
        case "Navigation": return "hand.raised"
        case "Visibility": return "eye.slash"
        case "Appearance": return "paintpalette"
        case "Export": return "square.and.arrow.up"
        default: return "square.grid.2x2"
        }
    }
}

/// Natural width of a panel and its position in the tab, measured while expanded.
struct RibbonPanelMetric: Equatable {
    var x: CGFloat
    var width: CGFloat
}

struct RibbonPanelMetricKey: PreferenceKey {
    static var defaultValue: [String: RibbonPanelMetric] = [:]
    static func reduce(value: inout [String: RibbonPanelMetric], nextValue: () -> [String: RibbonPanelMetric]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct RibbonCollapsedPanelsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

extension EnvironmentValues {
    /// Titles of the panels the ribbon has folded into buttons.
    var ribbonCollapsedPanels: Set<String> {
        get { self[RibbonCollapsedPanelsKey.self] }
        set { self[RibbonCollapsedPanelsKey.self] = newValue }
    }
}

/// A titled group of ribbon controls. Expanded it lays its content out in a
/// row over the title and reports its width; collapsed (when the tab is too
/// wide for the window) it is one large button that opens the content in a
/// popover.
struct RibbonPanel<Content: View>: View {
    let title: String
    var collapsible = true
    @ViewBuilder let content: Content
    @Environment(\.ribbonCollapsedPanels) private var collapsed
    @State private var showPopover = false


    init(_ title: String, collapsible: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.collapsible = collapsible
        self.content = content()
    }

    var body: some View {
        if collapsible && collapsed.contains(title) {
            VStack(spacing: 2) {
                Button { showPopover.toggle() } label: {
                    VStack(spacing: 3) {
                        Image(systemName: RibbonLayout.icon(for: title)).font(.system(size: 22)).frame(height: 28)
                        Text(title).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(2).frame(width: 64)
                    }.frame(height: 52)
                }
                .buttonStyle(.borderless)
                .help("\(title) (click to open the panel)")
                .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                    VStack(spacing: 4) {
                        HStack(alignment: .top, spacing: 6) { content }
                        Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .padding(12)
                }
                Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(.secondary).frame(height: 12)
            }
            .padding(.horizontal, 10)
            .overlay(alignment: .trailing) { Divider().padding(.vertical, 4) }
        } else {
            VStack(spacing: 2) {
                HStack(alignment: .top, spacing: 6) { content }
                    .frame(minHeight: 52)
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .overlay(alignment: .trailing) { Divider().padding(.vertical, 4) }
            .background(GeometryReader { g in
                Color.clear.preference(key: RibbonPanelMetricKey.self, value: collapsible ? [title: RibbonPanelMetric(x: g.frame(in: .named("ribbon")).minX, width: g.size.width)] : [:])
            })
        }
    }
}

struct RibbonButton: View {
    let title: String
    let system: String
    var large = false
    let action: () -> Void

    init(_ title: String, system: String, large: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.system = system; self.large = large; self.action = action
    }

    var body: some View {
        Button(action: action) {
            if large {
                VStack(spacing: 3) {
                    Image(systemName: system).font(.system(size: 22)).frame(height: 28)
                    Text(title).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(2).frame(width: 64)
                }.frame(height: 52)
            } else {
                Label(title, systemImage: system).font(.system(size: 11)).labelStyle(.titleAndIcon)
            }
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
