import Foundation

// The ribbon catalog: every button and control the ribbon can show, each with
// one identity however many tabs used to repeat it, and the default layout
// (the Civil 3D tab and panel structure the app shipped with). The Customize
// Ribbon sheet edits a copy of this layout; `RibbonBar+Items.swift` holds what
// each item does.

extension RibbonCatalog {
    private static func b(_ id: String, _ title: String, _ symbol: String) -> RibbonItemDef { RibbonItemDef(id: id, title: title, symbol: symbol, kind: .button, rows: 1) }
    private static func c(_ id: String, _ title: String, _ rows: Int) -> RibbonItemDef { RibbonItemDef(id: id, title: title, symbol: "slider.horizontal.3", kind: .control, rows: rows) }
    private static func i(_ ref: String, large: Bool = false, title: String? = nil, symbol: String? = nil, brk: Bool = false) -> RibbonItemConfig {
        RibbonItemConfig(id: "", ref: ref, large: large, title: title, symbol: symbol, columnBreak: brk)
    }
    private static func panel(_ id: String, _ title: String, _ items: [RibbonItemConfig]) -> RibbonPanelConfig {
        RibbonPanelConfig(id: id, title: title, items: items.enumerated().map { n, item in var item = item; item.id = "\(id)/\(n)"; return item })
    }

    /// The built-in buttons.
    static let builtInButtons: [RibbonItemDef] = [
        b("toggle.showToolspace", "Toolspace", "sidebar.left"),
        b("toggle.showInspector", "Properties", "list.bullet.rectangle"),
        b("sheet.eventViewer", "Event Viewer", "exclamationmark.bubble"),
        b("sheet.createSurface", "Surfaces", "mountain.2"),
        b("cmd.CREATEPOINT", "Create Point", "plus.circle"),
        b("app.importPoints", "Import Points", "square.and.arrow.down"),
        b("app.importLandXML", "Import LandXML", "doc.badge.arrow.up"),
        b("sheet.createAlignment", "Alignment", "point.topleft.down.to.point.bottomright.curvepath"),
        b("sheet.createSurfaceProfile", "Profile", "chart.line.uptrend.xyaxis"),
        b("sheet.createCorridor", "Corridor", "road.lanes"),
        b("sheet.createParcel", "Parcel", "square.dashed"),
        b("sheet.createFeatureLine", "Superline", "scribble"),
        b("sheet.createGrading", "Grading", "triangle.lefthalf.filled"),
        b("sheet.createPipeNetwork", "Pipe Network", "pipe.and.drop"),
        b("home.create-design.more", "More…", "ellipsis.circle"),
        b("toggle.showProfileView", "Profile View", "chart.xyaxis.line"),
        b("cmd.CREATEQUICKPROFILE", "Quick Profile", "chart.line.uptrend.xyaxis"),
        b("home.profile-section-views.3d-model", "3D Model", "cube"),
        b("app.zoomExtents", "Zoom Extents", "arrow.up.left.and.down.right.magnifyingglass"),
        b("design.surfaces.from-selection", "From Selection", "cursorarrow.click.2"),
        b("cmd.ALIGNMENTFROMOBJECTS", "Alignment from Objects", "arrow.triangle.2.circlepath"),
        b("sheet.createLayoutProfile", "Profile Creation Tools", "pencil.and.ruler"),
        b("sheet.createSampleLines", "Sample Lines", "rectangle.split.3x1"),
        b("sheet.createAssembly", "Assembly", "square.split.diagonal"),
        b("cmd.PARCELFROMOBJECTS", "Parcel from Objects", "arrow.triangle.2.circlepath"),
        b("sheet.superlinesFromObjects", "Superlines from Objects", "arrow.triangle.2.circlepath"),
        b("design.sites.elevation-editor", "Elevation Editor", "tablecells"),
        b("cmd.PIPERUN", "Draw Pipe Run", "scribble.variable"),
        b("cmd.STRUCTURE", "Place Structure", "circle.circle"),
        b("cmd.PIPERUNFROMOBJECTS", "Pipe Runs from Objects", "arrow.triangle.2.circlepath"),
        b("sheet.pipeCatalog", "Pipe Catalog", "cylinder"),
        b("sheet.structureCatalog", "Structure Catalog", "shippingbox"),
        b("cmd.TRENCHTEMPLATE", "Trench Template", "rectangle.split.1x2"),
        b("cmd.HARDSCAPE", "Hardscape", "square.stack.3d.up"),
        b("cmd.HARDSCAPEREPORT", "Hardscape Quantities", "square.stack.3d.up.badge.automatic"),
        b("cmd.FORMWORK", "Formwork", "ruler"),
        b("cmd.HARDSCAPESURFACE", "Surface from Hardscape", "square.3.layers.3d.top.filled"),
        b("cmd.POINTBYBEARING", "Bearing/Distance", "location.north.line"),
        b("cmd.POINTSFROMENTITIES", "Points from Objects", "arrow.triangle.2.circlepath"),
        b("cmd.STAKEOUT", "Stakeout", "scope"),
        b("cmd.POINTDISPLAY", "Point Display", "mappin.and.ellipse"),
        b("app.exportPoints", "Export Points", "square.and.arrow.up"),
        b("sheet.createPointGroup", "Create Point Group", "folder.badge.plus"),
        b("cmd.COGOINVERSE", "Inverse", "arrow.left.and.right"),
        b("cmd.MEASUREGEOM", "Measure", "ruler"),
        b("cmd.DIST", "Distance", "arrow.left.and.right"),
        b("cmd.ID", "ID Point", "mappin.and.ellipse"),
        b("cmd.AREA", "Area", "square.dashed"),
        b("survey.cogo.line-by-bearing-bd", "Line by Bearing ('BD)", "line.diagonal"),
        b("cmd.LINE", "Create Line", "line.diagonal"),
        b("sheet.descriptionKeys", "Description Keys", "tag"),
        b("cmd.APPLYDESCKEYS", "Apply Keys", "wand.and.stars"),
        b("survey.feature-codes.point-groups", "Point Groups", "folder.badge.gearshape"),
        b("cmd.PLINE", "Polyline", "scribble.variable"),
        b("cmd.CIRCLE", "Circle", "circle"),
        b("cmd.ARC", "Arc", "circle.lefthalf.filled"),
        b("cmd.RECTANG", "Rectangle", "rectangle"),
        b("cmd.POLYGON", "Polygon", "pentagon"),
        b("cmd.TEXT", "Text", "textformat"),
        b("cmd.POINT", "Point", "plus.circle"),
        b("cmd.XLINE", "Construction Line", "line.horizontal.3"),
        b("cmd.DIVIDE", "Divide / Measure", "ruler"),
        b("cmd.MOVE", "Move", "arrow.up.and.down.and.arrow.left.and.right"),
        b("cmd.COPY", "Copy", "doc.on.doc"),
        b("cmd.ROTATE", "Rotate", "rotate.right"),
        b("cmd.STRETCH", "Stretch", "arrow.left.and.right"),
        b("cmd.MIRROR", "Mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right"),
        b("cmd.SCALE", "Scale", "arrow.up.left.and.arrow.down.right"),
        b("cmd.TRIM", "Trim", "scissors"),
        b("cmd.EXTEND", "Extend", "arrow.right.to.line"),
        b("cmd.OFFSET", "Offset", "square.on.square"),
        b("cmd.FILLET", "Fillet", "point.topleft.down.to.point.bottomright.curvepath.fill"),
        b("cmd.CHAMFER", "Chamfer", "triangle.lefthalf.filled"),
        b("cmd.ARRAY", "Array", "square.grid.3x3"),
        b("cmd.ERASE", "Erase", "eraser"),
        b("cmd.EXPLODE", "Explode", "burst"),
        b("cmd.JOIN", "Join", "link"),
        b("cmd.BREAK", "Break", "scissors.badge.ellipsis"),
        b("cmd.LENGTHEN", "Lengthen", "arrow.left.and.line.vertical.and.arrow.right"),
        b("cmd.PEDIT", "Edit Polyline", "pencil.and.outline"),
        b("sheet.layerProperties", "Layer Properties", "square.3.layers.3d.down.right"),
        b("cmd.LAYOFF", "Off", "lightbulb.slash"),
        b("cmd.LAYISO", "Isolate", "square.stack.3d.up"),
        b("cmd.LAYFRZ", "Freeze", "snowflake"),
        b("cmd.LAYMCUR", "Make Current", "checkmark.circle"),
        b("cmd.LAYON", "Turn All On", "lightbulb"),
        b("cad.layers.unisolate-thaw", "Unisolate / Thaw", "square.stack.3d.down.right"),
        b("cmd.UNDO", "Undo", "arrow.uturn.backward"),
        b("cmd.REDO", "Redo", "arrow.uturn.forward"),
        b("sheet.draftingSettings", "Drafting Settings", "gearshape"),
        b("sheet.insertBlock", "Insert", "square.on.square.dashed"),
        b("cmd.BLOCK", "Create Block", "square.on.square"),
        b("cmd.BEDIT", "Edit Block", "pencil.and.outline"),
        b("cmd.ATTDEF", "Define Attribute", "tag"),
        b("cmd.EATTEDIT", "Edit Attributes", "tag.fill"),
        b("cmd.BATTMAN", "Attribute Manager", "list.bullet.rectangle"),
        b("cmd.WBLOCK", "Write Block", "square.and.arrow.up"),
        b("cmd.XATTACH", "Attach", "doc.on.doc"),
        b("sheet.xrefManager", "External References", "list.bullet.rectangle.portrait"),
        b("cmd.XCLIP", "Clip", "scissors"),
        b("insert.reference.reload-all", "Reload All", "arrow.clockwise"),
        b("cmd.XBIND", "Bind", "link"),
        b("app.attachPdf", "Place PDF", "doc.richtext"),
        b("app.replaceSelectedPdf", "Re-place", "arrow.triangle.2.circlepath"),
        b("insert.pdf.underlays", "Underlays", "square.stack"),
        b("app.importDXF", "DWG / DXF", "doc.richtext"),
        b("app.importIFC", "IFC", "cube.transparent"),
        b("app.attachPointCloud", "Point Cloud", "aqi.medium"),
        b("sheet.setLocation", "Set Location", "mappin.and.ellipse"),
        b("sheet.pointCloudManager", "Point Cloud Manager", "list.bullet.rectangle"),
        b("sheet.pointCloudCrops", "Crops", "checklist"),
        b("cmd.POINTCLOUDRELOAD", "Reload", "arrow.clockwise"),
        b("cmd.POINTCLOUDDETACH", "Detach", "xmark.circle"),
        b("cmd.POINTCLOUDEXPORT", "Export", "square.and.arrow.up"),
        b("cmd.POINTCLOUDSTYLE", "Style", "paintpalette"),
        b("pointCloud.display.show-all", "Show All", "circle.grid.3x3.fill"),
        b("pointCloud.display.ground-only", "Ground Only", "circle.bottomhalf.filled"),
        b("pointCloud.display.non-ground", "Non-ground", "circle.tophalf.filled"),
        b("cmd.POINTCLOUDCLASSES", "Classes…", "line.3.horizontal.decrease.circle"),
        b("cmd.POINTCLOUDDENSITY", "Density", "circle.dotted"),
        b("cmd.POINTCLOUDCROP", "Crop", "crop"),
        b("cmd.POINTCLOUDUNCROP", "Uncrop", "crop.rotate"),
        b("cmd.POINTCLOUDSELECT", "Select Points", "lasso"),
        b("pointCloud.select-points.window", "Window", "rectangle.dashed"),
        b("pointCloud.select-points.polygon", "Polygon", "pentagon"),
        b("cmd.POINTCLOUDDESELECT", "Deselect", "xmark.rectangle"),
        b("cmd.POINTCLOUDDELETEPOINTS", "Delete Points", "trash"),
        b("cmd.POINTCLOUDPOINTSTOLAYER", "To Layer", "square.3.layers.3d"),
        b("cmd.POINTCLOUDKEEPPOINTS", "Keep Only", "crop"),
        b("cmd.POINTCLOUDSPLITPOINTS", "Split to Cloud", "square.split.2x1"),
        b("cmd.POINTCLOUDCLASSIFYSELECTION", "Classify", "tag"),
        b("cmd.POINTCLOUDCREATEPOINT", "Points from Cloud", "smallcircle.filled.circle"),
        b("cmd.POINTCLOUDEXTRACTEDGE", "Extract Edge", "line.diagonal"),
        b("cmd.POINTCLOUDEXTRACTCORNER", "Extract Corner", "arrow.up.left.and.arrow.down.right"),
        b("cmd.POINTCLOUDEXTRACTCENTERLINE", "Center Line", "cylinder"),
        b("cmd.CREATESURFACEFROMPOINTCLOUD", "Create Surface", "square.3.layers.3d.down.right"),
        b("cmd.POINTCLOUDAUTOCLASSIFY", "Auto Classify", "wand.and.stars"),
        b("cmd.POINTCLOUDCROPBOX", "Crop Box", "cube.transparent"),
        b("cmd.POINTCLOUDREGISTER", "Register by Points", "point.topleft.down.to.point.bottomright.curvepath"),
        b("cmd.POINTCLOUDFIT", "Cloud to Cloud", "square.on.square.intersection.dashed"),
        b("cmd.POINTCLOUDDRAPE", "Drape to Cloud", "point.bottomleft.forward.to.point.topright.scurvepath"),
        b("cmd.POINTCLOUDCLASSIFYGROUND", "Classify Ground", "mountain.2"),
        b("cmd.POINTCLOUDCLASSIFY", "Classify", "lasso"),
        b("cmd.POINTCLOUDEXTRACT", "Feature Extraction", "wand.and.stars"),
        b("cmd.FLOORFLATNESS", "FF/FL Report", "square.grid.3x3.middle.filled"),
        b("modify.edit-elevations.elevation-editor", "Elevation Editor", "tablecells"),
        b("cmd.QUICKELEVATIONEDIT", "Quick Elevation Edit", "bolt.badge.a"),
        b("cmd.INSERTPI", "Insert Elevation Point", "plus.circle"),
        b("cmd.DELETEPI", "Delete Elevation Point", "minus.circle"),
        b("cmd.ELEVATIONSFROMSURFACE", "Elevations from Surface", "mountain.2"),
        b("cmd.RAISELOWER", "Raise/Lower", "arrow.up.arrow.down"),
        b("cmd.SETGRADE", "Set Grade Between Points", "angle"),
        b("cmd.REVERSE", "Reverse", "arrow.uturn.backward"),
        b("modify.ground-data.rebuild-surface", "Rebuild Surface", "arrow.triangle.2.circlepath"),
        b("modify.design.continue-alignment", "Continue Alignment", "point.topleft.down.to.point.bottomright.curvepath"),
        b("modify.design.pipe-elevations", "Pipe Elevations", "tablecells"),
        b("modify.design.delete", "Delete", "trash"),
        b("measure.P", "Inquiry Tool", "scope"),
        b("measure.D", "Distance", "arrow.left.and.right"),
        b("measure.R", "Radius", "circle.dashed"),
        b("measure.A", "Angle", "angle"),
        b("measure.AR", "Area", "square.dashed.inset.filled"),
        b("measure.Q", "Quick Measure", "bolt"),
        b("cmd.MATCHPROP", "Match Properties", "paintbrush"),
        b("cmd.LIST", "List", "list.bullet.rectangle"),
        b("analyze.surfaces.surface-properties", "Surface Properties", "info.circle"),
        b("analyze.reports.reports-tab", "Reports Tab", "doc.text.magnifyingglass"),
        b("sheet.takeoff", "Takeoff", "list.bullet.rectangle"),
        b("cmd.TRENCHMATERIALS", "Trench Materials", "rectangle.split.1x2"),
        b("sheet.volumes", "Volumes Dashboard", "cube.transparent"),
        b("reports.volumes-and-materials.compute-materials", "Compute Materials", "tablecells"),
        b("reports.design.alignment-report", "Alignment Report", "doc.text.magnifyingglass"),
        b("reports.design.parcel-report", "Parcel Report", "doc.plaintext"),
        b("sheet.stakeoutReport", "Stakeout Report", "scope"),
        b("cmd.ZOOM", "Zoom", "magnifyingglass"),
        b("cmd.PAN", "Pan", "hand.raised"),
        b("cmd.ISOLATEOBJECTS", "Isolate Objects", "eye"),
        b("cmd.HIDEOBJECTS", "Hide Objects", "eye.slash"),
        b("cmd.UNISOLATEOBJECTS", "End Isolation", "lightbulb"),
        b("cmd.BRINGTOFRONT", "Bring to Front", "square.3.stack.3d.top.filled"),
        b("cmd.SENDTOBACK", "Send to Back", "square.3.stack.3d.bottom.filled"),
        b("cmd.DRAWORDER", "Draw Order…", "square.3.stack.3d"),
        b("app.exportLandXML", "Export to LandXML", "square.and.arrow.up"),
        b("app.exportDWG", "Export DWG", "doc.badge.arrow.up"),
        b("cmd.AGENTCONNECTOR", "Agent Connector", "sparkles"),
        b("app.exportDXF", "Export DXF", "doc.richtext"),
        b("app.exportIFC", "Export to IFC", "cube.transparent"),
        b("cmd.CUI", "Customize Ribbon", "slider.horizontal.3"),
        b("cmd.SHEETS", "Plan Sheets", "doc.richtext"),
        b("cmd.CREATESHEET", "New Sheet", "plus.rectangle.on.rectangle"),
        b("cmd.SHEETSALONGALIGNMENT", "Sheets Along Alignment", "rectangle.split.3x1"),
        b("cmd.EXPORTPDF", "Export PDF", "arrow.down.doc"),
        b("cmd.TITLEBLOCK", "Title Blocks", "rectangle.bottomthird.inset.filled"),
    ]

    /// The built-in controls (pickers, checkboxes, sliders, menus).
    static let builtInControls: [RibbonItemDef] = [
        c("ctl.output.add-to-sheet", "Add View to Sheet (menu)", 1),
        c("ctl.design.surfaces.no-surfaces", "Add Selection to Surface (menu)", 1),
        c("ctl.design.surfaces.no-surfaces-2", "Rebuild Surface (menu)", 1),
        c("ctl.cad.layers.set-current-layer", "Current Layer", 1),
        c("ctl.cad.drafting.ortho-f8", "Ortho (F8)", 1),
        c("ctl.cad.drafting.object-snap-f3", "Object snap (F3)", 1),
        c("ctl.cad.drafting.dynamic-input-f12", "Dynamic input (F12)", 1),
        c("ctl.insert.location.map", "Background Map and Location", 2),
        c("ctl.view.display.points", "Points", 1),
        c("ctl.view.display.point-labels", "Point labels", 1),
        c("ctl.view.display.contours", "Contours", 1),
        c("ctl.view.display.tin-edges", "TIN edges", 1),
        c("ctl.view.display.station-labels", "Station labels", 1),
        c("ctl.view.display.corridors", "Corridors", 1),
        c("ctl.view.display.parcels", "Parcels", 1),
        c("ctl.view.display.superlines-grading", "Superlines / grading", 1),
        c("ctl.view.display.pipe-networks", "Pipe networks", 1),
        c("ctl.view.display.crop-boxes", "Crop boxes", 1),
        c("ctl.view.model-viewports.map", "View Layout (Plan / Plan + 3D / 3D)", 3),
        c("ctl.view.model-viewports.shaded-surfaces", "Shaded surfaces", 1),
        c("ctl.view.model-viewports.wireframe", "Wireframe", 1),
        c("ctl.view.model-viewports.orthographic", "Orthographic 3D", 1),
        c("ctl.view.model-viewports.x", "3D Exaggeration", 2),
        c("ctl.view.navigation.trackpad-scroll", "Trackpad Scroll", 2),
        c("ctl.view.background-map.map", "Background Map and Opacity", 2),
        c("ctl.view.appearance.theme", "Theme", 1),
        c("ctl.view.appearance.model-space", "Model Space Background", 1),
        c("ctl.view.profile-view.show-profile-view", "Profile View Options", 3),
    ]

    private static func tab_home() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("home.palettes", "Palettes", [
            i("toggle.showToolspace", large: true),
            i("toggle.showInspector", brk: true),
            i("sheet.eventViewer"),
        ]))
        p.append(panel("home.create-ground-data", "Create Ground Data", [
            i("sheet.createSurface", large: true),
            i("cmd.CREATEPOINT", brk: true),
            i("app.importPoints"),
            i("app.importLandXML"),
        ]))
        p.append(panel("home.create-design", "Create Design", [
            i("sheet.createAlignment", large: true),
            i("sheet.createSurfaceProfile", large: true),
            i("sheet.createCorridor", large: true),
            i("sheet.createParcel", brk: true),
            i("sheet.createFeatureLine"),
            i("sheet.createGrading"),
            i("sheet.createPipeNetwork", large: true),
            i("home.create-design.more", large: true),
        ]))
        p.append(panel("home.profile-section-views", "Profile & Section Views", [
            i("toggle.showProfileView", large: true),
            i("cmd.CREATEQUICKPROFILE", large: true),
            i("home.profile-section-views.3d-model", large: true),
            i("app.zoomExtents", large: true),
        ]))
        p.append(panel("home.agents", "Agents", [
            i("cmd.AGENTCONNECTOR", large: true),
        ]))
        return RibbonTabConfig(id: "home", title: "Home", isHidden: false, panels: p)
    }

    private static func tab_design() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("design.surfaces", "Surfaces", [
            i("sheet.createSurface", large: true, title: "Create Surface"),
            i("design.surfaces.from-selection", brk: true),
            i("ctl.design.surfaces.no-surfaces"),
            i("ctl.design.surfaces.no-surfaces-2"),
        ]))
        p.append(panel("design.alignments-profiles", "Alignments & Profiles", [
            i("sheet.createAlignment", large: true),
            i("cmd.ALIGNMENTFROMOBJECTS", brk: true),
            i("sheet.createSurfaceProfile", title: "Surface Profile"),
            i("sheet.createLayoutProfile"),
            i("sheet.createSampleLines", large: true),
        ]))
        p.append(panel("design.corridors", "Corridors", [
            i("sheet.createAssembly", large: true),
            i("sheet.createCorridor", large: true),
        ]))
        p.append(panel("design.sites", "Sites", [
            i("sheet.createParcel", large: true),
            i("cmd.PARCELFROMOBJECTS", brk: true),
            i("sheet.createFeatureLine"),
            i("sheet.superlinesFromObjects"),
            i("design.sites.elevation-editor", brk: true),
            i("sheet.createGrading"),
        ]))
        p.append(panel("design.pipe-networks", "Pipe Networks", [
            i("sheet.createPipeNetwork", large: true),
            i("cmd.PIPERUN", brk: true),
            i("cmd.STRUCTURE"),
            i("cmd.PIPERUNFROMOBJECTS"),
            i("sheet.pipeCatalog", brk: true),
            i("sheet.structureCatalog"),
            i("cmd.TRENCHTEMPLATE"),
        ]))
        p.append(panel("design.sitework", "Sitework", [
            i("cmd.HARDSCAPE", large: true),
            i("cmd.HARDSCAPESURFACE", brk: true),
            i("cmd.HARDSCAPEREPORT"),
            i("cmd.FORMWORK"),
        ]))
        return RibbonTabConfig(id: "design", title: "Design", isHidden: false, panels: p)
    }

    private static func tab_survey() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("survey.points", "Points", [
            i("cmd.CREATEPOINT", large: true),
            i("cmd.POINTBYBEARING", brk: true),
            i("cmd.POINTSFROMENTITIES"),
            i("cmd.STAKEOUT"),
            i("app.importPoints", brk: true),
            i("app.exportPoints"),
            i("sheet.createPointGroup"),
            i("cmd.POINTDISPLAY", large: true),
        ]))
        p.append(panel("survey.cogo", "COGO", [
            i("cmd.COGOINVERSE", large: true),
            i("cmd.MEASUREGEOM", brk: true),
            i("cmd.DIST"),
            i("cmd.ID"),
            i("cmd.AREA", brk: true),
            i("survey.cogo.line-by-bearing-bd"),
            i("cmd.LINE"),
        ]))
        p.append(panel("survey.feature-codes", "Feature Codes", [
            i("sheet.descriptionKeys", large: true),
            i("cmd.APPLYDESCKEYS", brk: true),
            i("survey.feature-codes.point-groups"),
        ]))
        p.append(panel("survey.surfaces", "Surfaces", [
            i("sheet.createSurface", large: true, title: "Create Surface"),
            i("design.surfaces.from-selection", brk: true),
            i("ctl.design.surfaces.no-surfaces"),
            i("app.importLandXML"),
        ]))
        return RibbonTabConfig(id: "survey", title: "Survey", isHidden: false, panels: p)
    }

    private static func tab_cad() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("cad.draw", "Draw", [
            i("cmd.LINE", large: true, title: "Line"),
            i("cmd.PLINE", large: true),
            i("cmd.CIRCLE", large: true),
            i("cmd.ARC", large: true),
            i("cmd.RECTANG", brk: true),
            i("cmd.POLYGON"),
            i("cmd.TEXT"),
            i("cmd.POINT", brk: true),
            i("cmd.XLINE"),
            i("cmd.DIVIDE"),
        ]))
        p.append(panel("cad.modify", "Modify", [
            i("cmd.MOVE", large: true),
            i("cmd.COPY", large: true),
            i("cmd.ROTATE", large: true),
            i("cmd.STRETCH", brk: true),
            i("cmd.MIRROR"),
            i("cmd.SCALE"),
            i("cmd.TRIM", brk: true),
            i("cmd.EXTEND"),
            i("cmd.OFFSET"),
            i("cmd.FILLET", brk: true),
            i("cmd.CHAMFER"),
            i("cmd.ARRAY"),
            i("cmd.ERASE", brk: true),
            i("cmd.EXPLODE"),
            i("cmd.JOIN"),
            i("cmd.BREAK", brk: true),
            i("cmd.LENGTHEN"),
            i("cmd.PEDIT"),
        ]))
        p.append(panel("cad.layers", "Layers", [
            i("ctl.cad.layers.set-current-layer", brk: true),
            i("sheet.layerProperties"),
            i("cmd.LAYOFF", brk: true),
            i("cmd.LAYISO"),
            i("cmd.LAYFRZ"),
            i("cmd.LAYMCUR", brk: true),
            i("cmd.LAYON"),
            i("cad.layers.unisolate-thaw"),
        ]))
        p.append(panel("cad.drafting", "Drafting", [
            i("cmd.UNDO", brk: true),
            i("cmd.REDO"),
            i("sheet.draftingSettings"),
            i("ctl.cad.drafting.ortho-f8", brk: true),
            i("ctl.cad.drafting.object-snap-f3"),
            i("ctl.cad.drafting.dynamic-input-f12"),
        ]))
        return RibbonTabConfig(id: "cad", title: "CAD", isHidden: false, panels: p)
    }

    private static func tab_insert() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("insert.block", "Block", [
            i("sheet.insertBlock", large: true),
            i("cmd.BLOCK", large: true),
            i("cmd.BEDIT", brk: true),
            i("cmd.ATTDEF"),
            i("cmd.EATTEDIT"),
            i("cmd.BATTMAN", brk: true),
            i("cmd.WBLOCK"),
            i("cmd.EXPLODE"),
        ]))
        p.append(panel("insert.reference", "Reference", [
            i("cmd.XATTACH", large: true),
            i("sheet.xrefManager", large: true),
            i("cmd.XCLIP", brk: true),
            i("insert.reference.reload-all"),
            i("cmd.XBIND"),
        ]))
        p.append(panel("insert.pdf", "PDF", [
            i("app.attachPdf", large: true),
            i("app.replaceSelectedPdf", brk: true),
            i("insert.pdf.underlays"),
        ]))
        p.append(panel("insert.import", "Import", [
            i("app.importLandXML", large: true, title: "LandXML"),
            i("app.importPoints", large: true, title: "Points from File"),
            i("app.importDXF", large: true),
            i("app.importIFC", large: true),
            i("app.attachPointCloud", large: true),
        ]))
        p.append(panel("insert.location", "Location", [
            i("sheet.setLocation", large: true),
            i("ctl.insert.location.map", brk: true),
        ]))
        return RibbonTabConfig(id: "insert", title: "Insert", isHidden: false, panels: p)
    }

    private static func tab_pointCloud() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("pointCloud.point-cloud", "Point Cloud", [
            i("app.attachPointCloud", large: true, title: "Attach"),
            i("sheet.pointCloudManager", large: true),
            i("cmd.POINTCLOUDRELOAD", brk: true),
            i("cmd.POINTCLOUDDETACH"),
            i("cmd.POINTCLOUDEXPORT"),
        ]))
        p.append(panel("pointCloud.display", "Display", [
            i("cmd.POINTCLOUDSTYLE", large: true),
            i("pointCloud.display.show-all", brk: true),
            i("pointCloud.display.ground-only"),
            i("pointCloud.display.non-ground"),
            i("cmd.POINTCLOUDCLASSES", brk: true),
            i("cmd.POINTCLOUDDENSITY"),
        ]))
        p.append(panel("pointCloud.crop", "Crop", [
            i("cmd.POINTCLOUDCROPBOX", large: true),
            i("cmd.POINTCLOUDCROP", large: true),
            i("cmd.POINTCLOUDUNCROP", large: true),
            i("sheet.pointCloudCrops", large: true),
        ]))
        p.append(panel("pointCloud.select-points", "Select Points", [
            i("cmd.POINTCLOUDSELECT", large: true),
            i("pointCloud.select-points.window", brk: true),
            i("pointCloud.select-points.polygon"),
            i("cmd.POINTCLOUDDESELECT"),
        ]))
        p.append(panel("pointCloud.selected-points", "Selected Points", [
            i("cmd.POINTCLOUDDELETEPOINTS", large: true),
            i("cmd.POINTCLOUDPOINTSTOLAYER", large: true),
            i("cmd.POINTCLOUDKEEPPOINTS", brk: true),
            i("cmd.POINTCLOUDSPLITPOINTS"),
            i("cmd.POINTCLOUDCLASSIFYSELECTION"),
        ]))
        p.append(panel("pointCloud.extract", "Extract", [
            i("cmd.POINTCLOUDEXTRACT", large: true),
            i("cmd.POINTCLOUDDRAPE", large: true),
            i("cmd.POINTCLOUDCREATEPOINT", large: true),
            i("cmd.POINTCLOUDEXTRACTEDGE", brk: true),
            i("cmd.POINTCLOUDEXTRACTCORNER"),
            i("cmd.POINTCLOUDEXTRACTCENTERLINE"),
        ]))
        p.append(panel("pointCloud.register", "Register", [
            i("cmd.POINTCLOUDREGISTER", large: true),
            i("cmd.POINTCLOUDFIT", large: true),
        ]))
        p.append(panel("pointCloud.ground", "Ground", [
            i("cmd.POINTCLOUDAUTOCLASSIFY", large: true),
            i("cmd.CREATESURFACEFROMPOINTCLOUD", large: true),
            i("cmd.POINTCLOUDCLASSIFYGROUND", brk: true),
            i("cmd.POINTCLOUDCLASSIFY"),
            i("cmd.CREATEQUICKPROFILE"),
            i("cmd.FLOORFLATNESS", large: true),
        ]))
        return RibbonTabConfig(id: "pointCloud", title: "Point Cloud", isHidden: false, panels: p)
    }

    private static func tab_modify() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("modify.edit-elevations", "Edit Elevations", [
            i("modify.edit-elevations.elevation-editor", large: true),
            i("cmd.QUICKELEVATIONEDIT", brk: true),
            i("cmd.INSERTPI"),
            i("cmd.DELETEPI"),
            i("cmd.ELEVATIONSFROMSURFACE", brk: true),
            i("cmd.RAISELOWER"),
            i("cmd.SETGRADE"),
        ]))
        p.append(panel("modify.edit-geometry", "Edit Geometry", [
            i("cmd.INSERTPI", title: "Insert PI", symbol: "plus.diamond", brk: true),
            i("cmd.DELETEPI", title: "Delete PI", symbol: "minus.diamond"),
            i("cmd.REVERSE"),
            i("cmd.BREAK", brk: true),
            i("cmd.JOIN"),
            i("cmd.OFFSET", title: "Stepped Offset"),
            i("sheet.superlinesFromObjects", symbol: "scribble", brk: true),
            i("cmd.PARCELFROMOBJECTS", symbol: "square.dashed"),
            i("cmd.ALIGNMENTFROMOBJECTS", symbol: "point.topleft.down.to.point.bottomright.curvepath"),
        ]))
        p.append(panel("modify.ground-data", "Ground Data", [
            i("modify.ground-data.rebuild-surface", large: true),
        ]))
        p.append(panel("modify.design", "Design", [
            i("modify.design.continue-alignment", large: true),
            i("modify.design.pipe-elevations", large: true),
            i("modify.design.delete", large: true),
        ]))
        return RibbonTabConfig(id: "modify", title: "Modify", isHidden: false, panels: p)
    }

    private static func tab_analyze() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("analyze.inquiry", "Inquiry", [
            i("measure.P", large: true),
            i("cmd.MEASUREGEOM", large: true),
            i("measure.D", brk: true),
            i("measure.R"),
            i("measure.A"),
            i("measure.AR", brk: true),
            i("measure.Q"),
            i("cmd.MATCHPROP"),
            i("cmd.ID", brk: true),
            i("cmd.LIST"),
            i("cmd.COGOINVERSE", symbol: "arrow.left.and.right.square"),
        ]))
        p.append(panel("analyze.surfaces", "Surfaces", [
            i("analyze.surfaces.surface-properties", large: true),
            i("cmd.CREATEQUICKPROFILE", large: true),
        ]))
        p.append(panel("analyze.pipe-networks", "Pipe Networks", [
            i("sheet.pipeCatalog", large: true),
            i("sheet.structureCatalog", large: true),
            i("cmd.TRENCHTEMPLATE", large: true),
        ]))
        p.append(panel("analyze.reports", "Reports", [
            i("analyze.reports.reports-tab", large: true),
        ]))
        return RibbonTabConfig(id: "analyze", title: "Analyze", isHidden: false, panels: p)
    }

    private static func tab_reports() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("reports.pipe-networks", "Pipe Networks", [
            i("sheet.takeoff", large: true),
            i("cmd.TRENCHMATERIALS", large: true),
        ]))
        p.append(panel("reports.sitework", "Sitework", [
            i("cmd.HARDSCAPEREPORT", large: true),
            i("cmd.FORMWORK", large: true),
        ]))
        p.append(panel("reports.volumes-and-materials", "Volumes and Materials", [
            i("sheet.volumes", large: true),
            i("reports.volumes-and-materials.compute-materials", large: true),
        ]))
        p.append(panel("reports.design", "Design", [
            i("reports.design.alignment-report", large: true),
            i("reports.design.parcel-report", large: true),
        ]))
        p.append(panel("reports.survey", "Survey", [
            i("sheet.stakeoutReport", large: true),
            i("cmd.FLOORFLATNESS", large: true),
        ]))
        return RibbonTabConfig(id: "reports", title: "Reports", isHidden: false, panels: p)
    }

    private static func tab_view() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("view.display", "Display", [
            i("ctl.view.display.points", brk: true),
            i("ctl.view.display.point-labels"),
            i("ctl.view.display.contours"),
            i("ctl.view.display.tin-edges", brk: true),
            i("ctl.view.display.station-labels"),
            i("ctl.view.display.corridors"),
            i("ctl.view.display.parcels", brk: true),
            i("ctl.view.display.superlines-grading"),
            i("ctl.view.display.pipe-networks"),
            i("ctl.view.display.crop-boxes"),
        ]))
        p.append(panel("view.model-viewports", "Model Viewports", [
            i("ctl.view.model-viewports.map", brk: true),
            i("ctl.view.model-viewports.shaded-surfaces", brk: true),
            i("ctl.view.model-viewports.wireframe"),
            i("ctl.view.model-viewports.orthographic"),
            i("ctl.view.model-viewports.x", brk: true),
        ]))
        p.append(panel("view.navigation", "Navigation", [
            i("cmd.ZOOM", large: true),
            i("cmd.PAN", large: true),
            i("app.zoomExtents", large: true),
            i("ctl.view.navigation.trackpad-scroll", brk: true),
        ]))
        p.append(panel("view.visibility", "Visibility", [
            i("cmd.ISOLATEOBJECTS", large: true),
            i("cmd.HIDEOBJECTS", brk: true),
            i("cmd.UNISOLATEOBJECTS"),
            i("cmd.BRINGTOFRONT", brk: true),
            i("cmd.SENDTOBACK"),
            i("cmd.DRAWORDER"),
        ]))
        p.append(panel("view.background-map", "Background Map", [
            i("sheet.setLocation", large: true),
            i("ctl.view.background-map.map", brk: true),
        ]))
        p.append(panel("view.appearance", "Appearance", [
            i("ctl.view.appearance.theme", brk: true),
            i("ctl.view.appearance.model-space"),
            i("cmd.CUI"),
        ]))
        p.append(panel("view.profile-view", "Profile View", [
            i("ctl.view.profile-view.show-profile-view", brk: true),
        ]))
        return RibbonTabConfig(id: "view", title: "View", isHidden: false, panels: p)
    }

    private static func tab_output() -> RibbonTabConfig {
        var p: [RibbonPanelConfig] = []
        p.append(panel("output.export", "Export", [
            i("app.exportLandXML", large: true),
            i("app.exportDWG", large: true),
            i("app.exportDXF", large: true),
            i("app.exportIFC", large: true),
            i("app.exportPoints", large: true, symbol: "list.number"),
            i("cmd.POINTCLOUDEXPORT", large: true, title: "Export Point Cloud", symbol: "aqi.medium"),
        ]))
        p.append(panel("output.plan-sheets", "Plan Sheets", [
            i("cmd.SHEETS", large: true),
            i("cmd.CREATESHEET", large: true),
            i("cmd.SHEETSALONGALIGNMENT", large: true),
            i("cmd.EXPORTPDF", large: true),
            i("cmd.TITLEBLOCK", large: true),
            i("ctl.output.add-to-sheet", brk: true),
        ]))
        return RibbonTabConfig(id: "output", title: "Output", isHidden: false, panels: p)
    }

    /// The layout the app ships with.
    static let defaultConfig = RibbonConfig(tabs: [tab_home(), tab_design(), tab_survey(), tab_cad(), tab_insert(), tab_pointCloud(), tab_modify(), tab_analyze(), tab_reports(), tab_view(), tab_output()])
}
