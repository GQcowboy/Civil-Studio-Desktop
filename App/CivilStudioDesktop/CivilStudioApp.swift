import SwiftUI
import CivilCore

struct CivilStudioApp: App {
    @ObservedObject private var theme = ThemeStore.shared

    init() { AgentConnector.shared.startIfEnabled(); EscapeKey.install() }

    var body: some Scene {
        DocumentGroup(newDocument: { ProjectDocument() }) { config in
            MainWindow()
                .environmentObject(config.document)
                .frame(minWidth: 1100, minHeight: 700)
                // The headless hook is armed here, once the document knows its file: it only drives a document named on the command line.
                .onAppear { theme.apply(); config.document.fileURL = config.fileURL; SnapshotSupport.armIfRequested(document: config.document) }
                .onChange(of: config.fileURL) { _, u in config.document.fileURL = u }
        }
        .commands {
            CommandGroup(after: .importExport) {
                ImportExportMenu()
            }
            CommandGroup(after: .toolbar) {
                Picker("Theme", selection: Binding(get: { ThemeStore.shared.appearance }, set: { ThemeStore.shared.appearance = $0 })) {
                    ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Model Space Background", selection: Binding(get: { ThemeStore.shared.modelBackground }, set: { ThemeStore.shared.modelBackground = $0 })) {
                    ForEach(ModelBackground.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Trackpad Scroll", selection: Binding(get: { ThemeStore.shared.scrollWheel }, set: { ThemeStore.shared.scrollWheel = $0 })) {
                    ForEach(ScrollWheelAction.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Reference Fade", selection: Binding(get: { Int((ThemeStore.shared.xrefFade * 100).rounded()) }, set: { ThemeStore.shared.xrefFade = Double($0) / 100 })) {
                    ForEach([0, 25, 50, 70, 90], id: \.self) { Text("\($0)%").tag($0) }
                }
                Divider()
                ViewCropBoxesMenu()
            }
            CommandMenu("Draw") { DrawMenu() }
            CommandMenu("Modify") { ModifyMenu() }
            CommandMenu("Reports") { ReportsMenu() }
            CommandMenu("Civil") {
                CivilMenu()
            }
        }
    }
}

/// File menu additions, mirroring Civil 3D's Insert > Import and Output > Export panels.
struct ImportExportMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        Button("Import Points from File…") { document?.commands.importPoints() }
            .disabled(document == nil)
        Button("Import LandXML…") { document?.commands.importLandXML() }
            .disabled(document == nil)
        Button("Import DWG or DXF…") { document?.commands.importDXF() }
            .disabled(document == nil)
        Button("Import IFC (pipe networks)…") { document?.commands.importIFC() }
            .disabled(document == nil)
        Divider()
        Button("Export to LandXML…") { document?.commands.exportLandXML() }
            .disabled(document == nil)
        Button("Export to DWG…") { document?.commands.exportDWG() }
            .disabled(document == nil)
        Button("Export to DXF…") { document?.commands.exportDXF() }
            .disabled(document == nil)
        Button("Export to IFC…") { document?.commands.exportIFC() }
            .disabled(document == nil || (document?.project.pipeNetworks.isEmpty ?? true))
        Button("Export Points…") { document?.commands.exportPoints() }
            .disabled(document == nil || (document?.project.points.isEmpty ?? true))
    }
}

/// View ▸ Crop Boxes: the point cloud crop boxes' outlines on show or not, in the drawing in front.
struct ViewCropBoxesMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        if let doc = document { ViewCropBoxesToggle(viewState: doc.viewState) } else { Toggle("Crop Boxes", isOn: .constant(true)).disabled(true) }
    }
}

private struct ViewCropBoxesToggle: View {
    @ObservedObject var viewState: ViewState
    var body: some View { Toggle("Crop Boxes", isOn: $viewState.showCropBoxes) }
}

struct CivilMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        Button("Create Surface…") { document?.commands.present(.createSurface) }.disabled(document == nil)
        Button("Create COGO Point") { document?.commands.run("CREATEPOINT") }.disabled(document == nil)
        Button("Create Point by Bearing/Distance") { document?.commands.run("POINTBYBEARING") }.disabled(document == nil)
        Button("Create Points from Objects") { document?.commands.run("POINTSFROMENTITIES") }.disabled(document == nil)
        Button("Stakeout…") { document?.commands.run("STAKEOUT") }.disabled(document == nil)
        Button("Create Point Group…") { document?.commands.present(.createPointGroup) }.disabled(document == nil)
        Button("Description Keys…") { document?.commands.present(.descriptionKeys) }.disabled(document == nil)
        Button("Point Display…") { document?.commands.present(.pointDisplay) }.disabled(document == nil)
        Button("Agent Connector…") { document?.commands.present(.agentConnector) }.disabled(document == nil)
        Button("COGO Inverse") { document?.commands.run("COGOINVERSE") }.disabled(document == nil)
        Divider()
        Button("Set Location (Background Map)…") { document?.commands.present(.setLocation) }.disabled(document == nil)
        Divider()
        Button("Create Alignment…") { document?.commands.present(.createAlignment) }.disabled(document == nil)
        Button("Create Surface Profile…") { document?.commands.present(.createSurfaceProfile) }.disabled(document == nil)
        Button("Profile Creation Tools…") { document?.commands.present(.createLayoutProfile) }.disabled(document == nil)
        Button("Quick Profile") { document?.engine.run("CREATEQUICKPROFILE") }.disabled(document == nil)
        Button("Create Sample Lines…") { document?.commands.present(.createSampleLines) }.disabled(document == nil)
        Divider()
        Button("Create Assembly…") { document?.commands.present(.createAssembly) }.disabled(document == nil)
        Button("Create Corridor…") { document?.commands.present(.createCorridor) }.disabled(document == nil)
        Button("Create Parcel…") { document?.commands.present(.createParcel) }.disabled(document == nil)
        Button("Create Superline…") { document?.commands.present(.createFeatureLine) }.disabled(document == nil)
        Button("Grading Creation Tools…") { document?.commands.present(.createGrading) }.disabled(document == nil)
        Button("Create Pipe Network…") { document?.commands.present(.createPipeNetwork) }.disabled(document == nil)
        Button("Draw Pipe Run") { document?.commands.run("PIPERUN") }.disabled(document == nil)
        Button("Place Structure") { document?.commands.run("STRUCTURE") }.disabled(document == nil)
        Button("Pipe Catalog…") { document?.commands.present(.pipeCatalog) }.disabled(document == nil)
        Button("Structure Catalog…") { document?.commands.present(.structureCatalog) }.disabled(document == nil)
        Button("Trench Template…") { document?.commands.run("TRENCHTEMPLATE") }.disabled(document == nil || (document?.project.pipeNetworks.isEmpty ?? true))
        Button("Hardscape…") { document?.commands.run("HARDSCAPE") }.disabled(document == nil)
        Button("Surface from Hardscape…") { document?.commands.run("HARDSCAPESURFACE") }.disabled(document == nil || (document?.project.hardscapes.isEmpty ?? true))
        Divider()
        Button("Zoom Extents") { document?.viewState.zoomExtentsRequested += 1 }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(document == nil)
        Picker("Model Viewports", selection: Binding(get: { document?.viewState.modelLayout ?? .plan }, set: { document?.viewState.modelLayout = $0 })) {
            ForEach(ModelLayout.allCases) { Text($0.rawValue).tag($0) }
        }.disabled(document == nil)
    }
}

/// Reports menu: everything the Reports ribbon tab holds.
struct ReportsMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        Button("Pipe Network Takeoff…") { document?.commands.present(.takeoff) }.disabled(document == nil || (document?.project.pipeNetworks.isEmpty ?? true))
        Button("Trench Materials…") { document?.commands.run("TRENCHMATERIALS") }.disabled(document == nil || (document?.project.pipeNetworks.isEmpty ?? true))
        Button("Hardscape Quantities…") { document?.commands.run("HARDSCAPEREPORT") }.disabled(document == nil || (document?.project.hardscapes.isEmpty ?? true))
        Button("Formwork…") { document?.commands.run("FORMWORK") }.disabled(document == nil || !(document?.project.hardscapes.contains { $0.section.isConcrete } ?? false))
        Divider()
        Button("Volumes Dashboard…") { document?.commands.present(.volumes) }.disabled(document == nil)
        Button("Compute Materials…") {
            if let d = document, let id = d.viewState.selection?.corridorID ?? d.project.corridors.first?.id { d.commands.present(.corridorVolumes(id)) }
        }.disabled(document == nil || (document?.project.corridors.isEmpty ?? true))
        Divider()
        Button("Alignment Report…") {
            if let d = document, let id = d.contextAlignmentID ?? d.project.alignments.first?.id { d.commands.present(.alignmentProperties(id)) }
        }.disabled(document == nil || (document?.project.alignments.isEmpty ?? true))
        Button("Parcel Report…") {
            guard let d = document else { return }
            if case .parcel(_, let pid)? = d.viewState.selection { d.commands.present(.parcelReport(pid)) }
            else if let pid = d.project.sites.flatMap(\.parcels).first?.id { d.commands.present(.parcelReport(pid)) }
        }.disabled(document == nil || !(document?.project.sites.contains { !$0.parcels.isEmpty } ?? false))
        Divider()
        Button("Stakeout Report…") { document?.commands.present(.stakeoutReport) }.disabled(document == nil)
    }
}

/// AutoCAD Draw menu.
struct DrawMenu: View {
    @FocusedObject private var document: ProjectDocument?

    private func item(_ title: String, _ command: String, _ key: KeyEquivalent? = nil) -> some View {
        let b = Button(title) {
            guard let eng = document?.engine else { return }
            let parts = command.split(separator: " ")
            eng.run(String(parts[0]))
            if parts.count > 1 { eng.inputText = String(parts[1]); eng.submit() }
        }.disabled(document == nil)
        return Group { if let k = key { b.keyboardShortcut(k, modifiers: [.command, .option]) } else { b } }
    }

    var body: some View {
        item("Line", "LINE", "l")
        item("Polyline", "PLINE", "p")
        item("Circle", "CIRCLE", "c")
        item("Arc", "ARC", "a")
        item("Rectangle", "RECTANG", "r")
        item("Polygon", "POLYGON")
        item("Point", "POINT")
        item("Text", "TEXT", "t")
        item("Construction Line", "XLINE")
        item("Ray", "RAY")
        Divider()
        Menu("Block") {
            Button("Insert Block…") { document?.commands.present(.insertBlock) }.disabled(document == nil)
            item("Insert (command line)", "INSERT")
            Button("Insert Drawing as Block…") { document?.commands.importBlockFromFile() }.disabled(document == nil)
            Divider()
            item("Create Block", "BLOCK")
            item("Edit Block (Block Editor)", "BEDIT")
            item("Save Block", "BSAVE")
            item("Close Block Editor", "BCLOSE")
            Divider()
            item("Define Attribute", "ATTDEF")
            item("Edit Attributes", "EATTEDIT")
            item("Block Attribute Manager", "BATTMAN")
            Divider()
            item("Write Block…", "WBLOCK")
            item("Purge Unused Blocks", "PURGE")
        }
        Menu("PDF") {
            item("Place PDF…", "PDFATTACH")
            Button("Re-place Selected PDF…") { document?.commands.replaceSelectedPdf() }.disabled(document == nil)
        }
        Menu("Point Cloud") {
            item("Attach Point Cloud…", "POINTCLOUDATTACH")
            item("Point Cloud Manager…", "POINTCLOUDMANAGER")
            item("Style…", "POINTCLOUDSTYLE")
            item("Crop…", "POINTCLOUDCROP")
            item("Uncrop", "POINTCLOUDUNCROP")
            item("Crops…", "POINTCLOUDCROPS")
            item("Create Surface from Point Cloud…", "CREATESURFACEFROMPOINTCLOUD")
            Divider()
            item("Points from Cloud", "POINTCLOUDCREATEPOINT")
            item("Extract Edge", "POINTCLOUDEXTRACTEDGE")
            item("Extract Corner", "POINTCLOUDEXTRACTCORNER")
            item("Extract Center Line", "POINTCLOUDEXTRACTCENTERLINE")
            item("Drape Lines to Cloud…", "POINTCLOUDDRAPE")
            Divider()
            Menu("Show") {
                item("All Points", "-POINTCLOUDFILTER A"); item("Ground Only", "-POINTCLOUDFILTER G"); item("Non-ground Only", "-POINTCLOUDFILTER N"); item("Filter…", "POINTCLOUDFILTER")
            }
            item("Classify Region…", "POINTCLOUDCLASSIFY")
            item("Quick Profile", "CREATEQUICKPROFILE")
            Divider()
            item("Export…", "POINTCLOUDEXPORT")
            item("Crop Box", "POINTCLOUDCROPBOX")
            item("Register by Points", "POINTCLOUDREGISTER")
            item("Cloud to Cloud…", "POINTCLOUDFIT")
            item("Auto Classify…", "POINTCLOUDAUTOCLASSIFY")
            item("Classify Ground from a Surface…", "POINTCLOUDCLASSIFYGROUND")
            item("Density…", "POINTCLOUDDENSITY")
            item("Reload All", "POINTCLOUDRELOAD")
        }
        Menu("External Reference") {
            item("Attach…", "XATTACH")
            item("External References…", "XREF")
            item("Clip", "XCLIP")
            item("Bind", "XBIND")
            item("Open Reference", "XOPEN")
            item("Reference Fade…", "XFADECTL")
        }
        item("Customize Ribbon…", "CUI")
        Divider()
        item("Plan Sheets…", "SHEETS")
        item("New Sheet…", "CREATESHEET")
        Menu("Add View to Sheet") {
            item("Plan View", "PLANTOSHEET")
            item("Profile or Quick Profile", "PROFILETOSHEET")
            item("3D View", "MODELTOSHEET")
            Divider()
            item("A Window of the Plan View…", "PLANWINDOWTOSHEET")
            item("A Stretch of the Profile View…", "PROFILERANGETOSHEET")
            item("A Window of the 3D View…", "MODELWINDOWTOSHEET")
        }
        item("Title Block Builder…", "TITLEBLOCK")
        item("Export Sheets to PDF…", "EXPORTPDF")
        Divider()
        item("Divide", "DIVIDE")
        item("Measure", "MEASURE")
        Divider()
        item("Create COGO Points (manual)", "CREATEPOINT")
        Button("Create Superlines from Objects…") { document?.commands.present(.superlinesFromObjects) }.disabled(document == nil)
        item("Superlines from Objects (command line)", "SUPERLINEFROMOBJECTS")
        item("Parcel from Objects", "PARCELFROMOBJECTS")
        item("Alignment from Objects", "ALIGNMENTFROMOBJECTS")
        Divider()
        Button("Layer Properties…") { document?.commands.present(.layerProperties) }.disabled(document == nil)
        Button("Drafting Settings…") { document?.commands.present(.draftingSettings) }.disabled(document == nil)
    }
}

/// AutoCAD Modify menu.
struct ModifyMenu: View {
    @FocusedObject private var document: ProjectDocument?

    private func item(_ title: String, _ command: String) -> some View {
        Button(title) { document?.engine.run(command) }.disabled(document == nil)
    }

    var body: some View {
        item("Erase", "ERASE"); item("Move", "MOVE"); item("Copy", "COPY"); item("Rotate", "ROTATE"); item("Scale", "SCALE"); item("Mirror", "MIRROR"); item("Stretch", "STRETCH"); item("Align", "ALIGN"); item("Array…", "ARRAY")
        Divider()
        item("Offset", "OFFSET"); item("Trim", "TRIM"); item("Extend", "EXTEND"); item("Fillet", "FILLET"); item("Chamfer", "CHAMFER"); item("Break", "BREAK"); item("Break at Point", "BREAKATPOINT"); item("Join", "JOIN"); item("Explode", "EXPLODE"); item("Lengthen", "LENGTHEN"); item("Reverse", "REVERSE"); item("Edit Polyline", "PEDIT")
        Divider()
        item("Insert PI", "INSERTPI"); item("Delete PI", "DELETEPI")
        Divider()
        Button("Superline Elevation Editor…") {
            if let d = document, case .featureLine(let sid, let lid)? = d.viewState.selection { d.commands.present(.elevationEditor(site: sid, line: lid)) }
        }.disabled(document == nil)
        item("Quick Elevation Edit", "QUICKELEVATIONEDIT"); item("Elevations from Surface", "ELEVATIONSFROMSURFACE"); item("Raise/Lower Superline", "RAISELOWER"); item("Set Grade Between Points", "SETGRADE")
        Divider()
        Menu("Draw Order") {
            item("Bring to Front", "BRINGTOFRONT"); item("Send to Back", "SENDTOBACK"); item("Draw Order…", "DRAWORDER")
        }
        Menu("Isolate") {
            item("Isolate Objects", "ISOLATEOBJECTS"); item("Hide Objects", "HIDEOBJECTS"); item("End Object Isolation", "UNISOLATEOBJECTS")
        }
        Divider()
        item("Match Properties", "MATCHPROP"); item("List", "LIST"); item("Measure (Distance/Radius/Angle/Area/Point/Quick)", "MEASUREGEOM"); item("Distance", "DIST"); item("Area", "AREA"); item("ID Point", "ID")
    }
}
