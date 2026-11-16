# Civil 3D 2025 — REA analysis that drives Civil Studio Desktop

This document records what REA ("Reverse Engineer Anything", `rea-agents` 6.8.0)
observed in the Autodesk Civil 3D 2025 installation inside the Parallels
Windows 11 VM, and how those observations shaped the macOS recreation in this
repository. Evidence summaries are in `docs/evidence/`.

Target: `C:\Program Files\Autodesk\AutoCAD 2025\acad.exe`, launched by the
Parallels shortcut "Civil 3D 2025 Metric" (file types dwg, dxf, dws, idm, dwt,
dst). Read from macOS at `/Volumes/[C] Windows 11.hidden/...`.

## 1. Host architecture (REA `inspect-pe-imports`)

| Image | What REA found |
| --- | --- |
| `acad.exe` (PE32+, x64, 5.7 MB) | Imports 52 DLLs. Almost all logic lives in `accore.dll` (1,888 imports), `acdb25.dll` (997), `adui25.dll` (541), `acui25.dll` (225), `AcGe25.dll` (29). UI stack is MFC (`mfc140u.dll`, 1,463 imports) plus Qt WebEngine for HTML dialogs. |
| `C3D/AeccLand.dbx` (18.5 MB, the core civil object module) | Imports `acdb25.dll` (980), `AeccvBase.dbx` (2,093), `AecBase.dbx` (893), `AeccSurface.dll` (359), `AeccMath.dll` (355), `AeccRG.dll` (338), `AeccGraph.dll` (257), `AcGe25.dll` (252) and the ASM solid-modelling kernel (`ASMKERN230A.dll` etc.). Exports 24,232 C++ symbols. |

Conclusion: Civil 3D is AutoCAD (`acad.exe` + ObjectARX runtime) hosting a set
of ObjectDBX modules. Civil objects are custom database entities stored in the
DWG; their geometry engine is `AeccMath`/`AeccSurface`/`AeccGraph`, and a
relationship graph (`AeccRG`, `AeccRelGraph`) keeps dependent objects (profiles,
corridors, labels) in sync when sources change.

## 2. Civil 3D modules (REA `inspect-desktop-application` on `C3D/`)

5,204 files examined; 391 .NET assemblies detected (`dotnet` runtime candidate,
derived from CLI headers). The native modules map one-to-one onto product areas:

| Module | Product area |
| --- | --- |
| `AeccLand.dbx` | Points, point groups, surfaces, alignments, profiles, parcels, feature lines, grading, labels/styles |
| `AeccRoadway.dbx` | Corridors, assemblies, subassemblies (`AeccDbCorridor`, `AeccDbAssembly`, `AeccDbSubassembly`) |
| `AeccNetwork.dbx`, `AeccParamPart.dbx` | Gravity pipe networks and the parametric part catalog |
| `AeccPressurePipes.dbx` | Pressure networks |
| `AeccSurvey.dbx`, `AeccSurveyDal.dll`, `AeccTraverse*.dll` | Survey database, figures, traverse adjustment |
| `AeccHydrology.dbx`, `AeccHydroCalcs*` | Catchments, hydrology |
| `AeccPlanProd.dbx` | View frames, sheets (plan production) |
| `AeccRail.dbx`, `AeccBridge.dbx`, `AeccBuildingSite.dbx` | Rail, bridge, site modules |
| `AeccLandXmlSvc.dll`, `AeccLandXmlCmd.crx` | LandXML import/export |
| `AeccImportData.dbx`, `AeccFileInterpreter.dll` | Point-file import (PNEZD, PENZD, ENZ...) |
| `AeccDbMgd.dll` (+ `Aecc*Mgd.dll`) | The .NET API that mirrors the object model |
| `AeccUi*.arx` | Ribbon commands, Toolspace, dialogs |

## 3. Object model (REA `inspect-managed-members` on `AeccDbMgd.dll`)

5,141 type definitions; 732 in `Autodesk.Civil.DatabaseServices`, 341 in
`...DatabaseServices.Styles`, 251 in `Autodesk.Civil.Settings`. Grouping the 727
top-level DatabaseServices types by area gives the feature inventory the
product actually ships (full list: `docs/evidence/civil-object-model-types.json`):

| Area | Types | Representative types |
| --- | ---: | --- |
| Surfaces | 125 | `TinSurface`, `GridSurface`, `TinVolumeSurface`, `SurfaceAnalysisContour*`, `SurfaceBoundary`, `CorridorSurface` |
| Alignments | 71 | `Alignment`, `AlignmentLine`, `AlignmentArc`, `AlignmentSpiral`, `AlignmentSCS`, `AlignmentRegion`, `AlignmentPILabel` |
| Profiles | 51 | `Profile`, `ProfilePVI`, `ProfileTangent`, `ProfileParabolaSymmetric`, `ProfileView`, `ProfileViewBandSet` |
| Assemblies | 50 | `Assembly`, `AppliedSubassembly`, `OffsetAssembly` |
| Sections | 50 | `SampleLine`, `SampleLineGroup`, `Section`, `SectionView`, `Intersection` |
| Points | 49 | `CogoPoint`, `PointGroup`, `PointGroupQuery`, `PointDescriptionKey`, `PointFileFormat`, `PointCloud` |
| Corridors | 22 | `Corridor`, `Baseline`, `BaselineRegion`, `CorridorFeatureLine` |
| Labels | 21 | `Label`, `LabelGroup`, `StationOffsetLabel` |
| Feature lines | 19 | `FeatureLine`, `Grading` |
| Pipes / structures | 21 | `Pipe`, `Structure`, `Network`, `NetworkRule` |
| Materials / QTO | 24 | `QTOMaterialList`, `MassHaulLine`, `MassHaulView` |
| Parcels | 6 | `Parcel`, `ParcelSegment`, `ParcelAreaLabel` |

The native class census (`docs/evidence/native-aeccdb-classes.txt`) shows the
same shape at the ObjectARX level: everything derives from `AeccDbEntity` /
`AeccDbFeature`, styles from `AeccDbStyle`, labels from `AeccDbLabelStyle`, and
the Toolspace tree from `AeccDbTreeNode`/`AeccDbClassNode`.

## 4. UI structure (CUIx ribbon, `C3D/UserDataCache/Support/c3d.cuix`)

The ribbon is a zip of XML. `RibbonRoot.cui` defines 152 tabs and 274 panels
with 1,568 command buttons; `MenuGroup.cui` holds 3,187 command macros. The
static tabs and their panels (`docs/evidence/ribbon-map.json`):

- **Home**: Palettes (Toolspace: Prospector, Settings, Survey, Toolbox), Create
  Ground Data (Surfaces, Traverse, Import Survey Data), Create Design (Parcel,
  Feature Line, Grading, Alignment, Profile, Corridor, Assembly, Intersection,
  Pipe Network, Pressure Network), Profile & Section Views, Draw, Modify, Layers.
- **Insert**: Import (LandXML, Points from File, Land Desktop, Storm Sewers).
- **Annotate**, **Modify** (Ground Data, Design, Edit Geometry, Edit Elevations).
- **Analyze**: Ground Data (Mapcheck, Quick Profile, Water Drop, Catchments),
  Volumes and Materials (Volumes Dashboard, Compute Materials, Mass Haul), QTO,
  Inquiry (Station Tracker, Coordinate Tracker).
- **Output**: Plan Production, Export (LandXML, Points, IMX, FGDB).
- Contextual tabs appear per selected object type (Surface, Alignment, Profile,
  Corridor, COGO Point, Sample Line, Section View, Pipe Networks...).

Interaction model: the Toolspace palette (Prospector tree of the object
collections above) on the left, a model-space plan view in the centre, object
properties in a palette, contextual ribbon on selection, and a coordinate /
station tracker in the status bar.

## 5. Interchange formats Civil 3D ships and reads

- **LandXML 1.0 / 1.1 / 1.2** (`Help/Civil Tutorials/*.xml`, written by
  `AeccLandXmlSvc.dll`): `<CgPoints>`, `<Surfaces><Surface><Definition><Pnts>/<Faces>`,
  `<Alignments><Alignment><CoordGeom><Line|Curve|Spiral>`, `<Profile><ProfAlign><PVI|ParaCurve>`.
  Coordinates are written **northing easting [elevation]**.
- **Point files**: PENZD and PNEZD, space or comma delimited, descriptions in
  quotes; ENZ comma delimited (LIDAR). Sample files in `Help/Civil Tutorials/`.
- **DWG**: the native container. Read natively since round 14 (AutoCAD 2000 to
  2018) and written as AutoCAD 2000 since round 15, both from the published
  description of the format rather than the ODA/RealDWG libraries.

## 6. What Civil Studio Desktop recreates first

The macOS app follows the observed architecture (object collections + a
dependency graph + Toolspace/ribbon UI) and implements the ground-data and
design core that every other Civil 3D feature builds on:

| Civil 3D | Civil Studio Desktop (first slice) |
| --- | --- |
| COGO points, point groups, Import Points from File, Export Points, Point File Formats (the format list and the Point File Format editor: columns, delimiter, comment and header handling) | `CogoPoint`, `PointGroup`, `PointFileFormat` (standard PNEZD/PENZD/NEZ/ENZ formats with auto-detect, and custom formats: column order with point name and skipped columns, comma/space/tab/semicolon, header lines, decimals), a format picker with a Custom editor in the Import Points and Export Points dialogs, formats saved per user |
| Point styles and point label styles (Civil 3D's Point Style dialog: marker tab with AutoCAD POINT symbols, custom markers and block symbols, size options "use drawing scale / fixed scale / size in absolute units / size relative to screen", rotation; Point Label Style composer: components, text height, anchoring; styles assigned per point, by point group with display order, and by description key) | `PointStyle` (a `SurveyMarkerCatalog` marker or an imported design, size in screen points or drawing units, turn, colour, line weight), `PointLabelStyle` (ordered components with prefix, suffix and decimals; stacked or on one line; text height, colour, side and gap), `PointDisplay` in the drawing, `PointDisplayResolver` (point, then point group, then default); `PointMarkerRenderer` for the plan view and plotted sheets; Point Display dialog with previews, a user library, pickers on points, point groups and description keys. Not modelled: block symbols as markers, marker elevation display in 3D, label dragging and leaders, text styles. |
| TIN surfaces from point groups, contours, elevation inquiry | `TinSurface` (Bowyer–Watson Delaunay), major/minor contours, elevation at (E,N), surface statistics |
| Alignment creation tools (PI-based tangents + free curves), stationing | `Alignment` with lines and arcs from PIs, station/offset math, station ticks |
| Surface profile, profile layout (PVIs with parabolic curves), Profile View | `Profile` (EG sampled from TIN; layout PVIs with symmetric parabolas), Profile View pane |
| Sample lines / sections | `SampleLineGroup` with swath, cross sections cut from a surface |
| Volumes Dashboard | Surface-to-surface volume (grid sampling of two TINs) |
| LandXML import/export | Reader for LandXML 1.0–1.2 points, surfaces, alignments, profiles; writer for LandXML 1.2 |
| Toolspace Prospector, ribbon, coordinate tracker | SwiftUI sidebar tree, ribbon-style tabs, status bar tracker |

### Second slice: corridor design, sites and pipe networks

| Civil 3D | Civil Studio Desktop (second slice) |
| --- | --- |
| Assemblies and stock subassemblies (`C3DStockSubassemblies.dll`: LaneSuperelevationAOR, UrbanCurbGutterGeneral, UrbanSidewalk, ShoulderExtendAll, Ditch, DaylightGeneral) | `Assembly` with left/right `Subassembly` lists of six parametric kinds; templates for the stock "Basic Road" / "Rural Road" assemblies; point codes (Crown, ETW, EPS, Flange, Back_Curb, Sidewalk_In/Out, Ditch_In/Out, Daylight), link codes (Top, Datum, Pave, Curb…) and shapes |
| Corridors (`AeccRoadway.dbx`): baselines, regions, frequency, targets, corridor surfaces, feature lines, Compute Materials | `Corridor` → `CorridorBuilder`: assembly applied at frequency + geometry stations, daylight to the target TIN, feature lines per code and side, Top/Datum surfaces by strip triangulation, average-end-area earthwork (Datum vs EG) with a per-station report. Rebuild is automatic (derived cache keyed by the inputs). |
| Sites and parcels (`AeccLand.dbx` parcel topology), parcel segment labels | `Site`/`Parcel` with area, perimeter, centroid, segment bearings (quadrant DMS) and distances; Parcel Layout Tools (pick vertices) and a parcel report |
| Feature lines, Elevation Editor, Elevations from Surface | `FeatureLine` (3D polyline, open/closed), shown in the app as a **superline**, with grade table, raise/lower, drape on surface |
| Grading criteria and grading groups, grading volumes | `GradingCriteria` (Surface with cut/fill slopes, Distance, Elevation, Relative Elevation) projected along outward normals to the target; `GradingGroup` surface (slope strips + ear-clipped pad) and grid volumes vs the target surface |
| Surface definition (`AeccTinSurface`: point groups, point files, breaklines, boundaries), Create Points menu (manual, bearing/distance, from objects), description key sets, Survey tab | `SurfaceDefinitionItem` (point groups, points, superline/entity breaklines, drawing points) built by `SurfaceBuilder` with `ConstrainedEdges` enforcing breakline segments; add-to-surface from the Toolspace, plan and ribbon menus; Design and Survey ribbon tabs; `CREATEPOINT`, `POINTBYBEARING`, `POINTSFROMENTITIES`, `COGOINVERSE`; `DescriptionKey` set (code wildcard → layer, `$*`/`$n` format, point group) applied on create/import |
| Drawing coordinate system and Set Location / Bing Maps underlay (`AeccGeolocation`, Insert ▸ Location), AutoCAD multifunctional grips | `CoordinateSystemCatalog` (SPCS83 zones for every state, UTM 1–60 N/S) feeding `GeoLocation` (local tangent plane, UTM, Transverse Mercator, Lambert Conformal Conic; WGS84 series) and `WebMercator` tile maths; `TileCache` + `MapSource` (Esri, OSM, USGS) drawn under the plan view through per-tile affine fits; grips with Stretch/Lengthen, Add/Remove Vertex, Convert to Arc/Line, ⌃ cycling and a right-click grip menu |
| AutoCAD blocks (`acdb` BLOCK/INSERT/ATTDEF/ATTRIB, BEDIT, BATTMAN, WBLOCK, PURGE; 187 block-related CUIx macros in `ribbon-map.json`) | `BlockDefinition` + `EntityGeometry.insert` resolved by `BlockResolver` (nested, scaled, rotated, mirrored; layer-0/ByBlock substitution; attribute text); commands BLOCK/INSERT/BEDIT/BSAVE/BCLOSE/ATTDEF/EATTEDIT/BATTMAN/WBLOCK/PURGE in `CadCommandsBlocks.swift`, Insert Block gallery and attribute sheets, Toolspace Blocks node, DXF BLOCKS/INSERT/ATTRIB round trip. Dynamic blocks (parameters/actions/visibility states) not modelled. |
| External references (`XATTACH`, `XREF`/`EXTERNALREFERENCES` palette, `XOPEN`, `XCLIP`, `XBIND`, `XFADECTL`, `-XREF`; xref balloon notification) | `ExternalReference` records (path full/relative, Attach/Overlay, placement, layer, unload, clip, layer overrides) resolved by `XrefResolver` (unit conversion, nested attach, cycle guard, bind to block with `Name$0$Layer` renaming) and the app's `XrefCache` (loads .civil/.civilstudio/.dxf, watches files, reload notice); faded read-only drawing of entities, blocks, points, surfaces, parcels, superlines, alignments and pipes; selectable as one object; Attach sheet, External References palette, properties editor, Toolspace node. REFEDIT of xrefs not modelled (use XOPEN). |
| PDF underlays (AutoCAD `PDFATTACH`/`PDFCLIP`/`PDFFRAME`; placement by two points as in Trimble Business Center, user request) | `PdfUnderlay` (file path, page, two page points ↔ two drawing points; scale and rotation from `Transform2D.align`) drawn by `PdfRenderCache` (PDFKit) through an affine in the plan view; Place PDF window with point picking, typed or picked drawing points, re-place, opacity/frame/monochrome; frame selection, refit grips. Snapping to the PDF's vector geometry and PDFCLIP not modelled. |
| Point clouds (Civil 3D's Point Cloud panel over ReCap `.rcp`/`.rcs`: `POINTCLOUDATTACH`, Point Cloud Manager, style/colour map, density, crop rectangular/polygonal/circular, invert, uncrop; 50 point-cloud macros in `ribbon-map.json`) | `PointCloud` reference to a COPC file (LAS 1.4/LAZ octree, indexed in-app from LAS/LAZ by `PointCloudIndexer`, PotreeConverter 2.0 method, laz-perf for LAZ); `PointCloudCache` memory-maps the file and decodes nodes on demand; `PointCloudRenderer` (Metal, point budget, Eye-Dome Lighting) composited into the SceneKit 3D view and rendered top-down for the plan view; style (scan/intensity/elevation/classification/single), plan and elevation crops, unit conversion, node snaps; Create Surface from Point Cloud (`CloudSurfaceBuilder`: grid sampling, class-2 or progressive-morphological ground filter, Delaunay); cloud points in section views; E57/PLY/XYZ/PTS import via `PointCloudConverter`; Extract Edge/Corner/Center Line and Points from Cloud (`PointCloudExtraction`: RANSAC planes, cylinder fit), export to LAS/COPC/PNEZD, Classify Ground; class filter (all / ground / non-ground / custom, `POINTCLOUDFILTER`) honoured by rendering, snaps, sections and export; manual classification regions (`POINTCLOUDCLASSIFY`, applied over the file via a mask texture, baked on export); selecting pieces of a cloud (ReCap's window and fence selection, which Civil 3D lacks: `POINTCLOUDSELECT` windows and polygons in the plan view or the 3D view become `PointCloudVolume` half-space pieces evaluated per point on the GPU, tinted live, then Delete Points / Keep Only / To Layer / Split / Classify act on them as volume crops, split clouds over the same file, or volume classification regions); a movable Point Cloud Classes panel (`POINTCLOUDCLASSES`, after Trimble RealWorks' classification layers: density, colour mode, an eye and colour per class, user-defined classes on LAS user codes 64–255 stored in the drawing as `PointCloudClassDefinition`, and a button per class that adds the selected points to it); draw order among PDF sheets, clouds and references (`DRAWORDER`); quick profiles of surfaces and cloud slabs along a drawn or picked path (`CREATEQUICKPROFILE`). Not modelled: ReCap's own `.rcp`/`.rcs`, planar-segment object snaps, Add Points to a cloud. |
| Point cloud classification, feature extraction and floor analysis (ReCap's classify and region tools; Civil 3D's Extract Edge / Corner / Center Line; scan-to-BIM and RealWorks floor flatness reports per ASTM E1155) | Classify Point Cloud panel (`PointCloudClassifyView`: class, target = selection / drawn polygon or rectangle / crops / whole cloud, from-class and elevation limits, automatic classifiers from `CloudClassifier.all`, region list); Feature Extraction panel over `PointCloudFeatureCatalog` (`FeatureAlgorithm` with parameters and a run closure: edge, corner, centre line, flat surface outline, grid spot elevations); `FloorFlatness` (sample line layout, q and z differences, FF/FL, line combination, minimum readings) and `FloorFlatnessReport` kept in the drawing, read from the cloud by `AppCommands.makeFloorReport`, shown in `FloorFlatnessSheet` and in the plan view. Not modelled: defined traffic (Fmin) floors, automatic building, vegetation or noise classifiers. |
| Plan sheets and plotting (Civil 3D layouts, viewports, title blocks, `PLOT`/`PUBLISH`, Plan Production's Create View Frames, match lines and Create Sheets, plan/profile sheet templates, sheet set index) | `PlanSheet` with any number of `SheetView`s (plan with centre, scale and twist; profile; quick profile along a drawn line; section; 3D view; image; notes; sheet index; blank detail box), `SheetLayout` templates (plan, plan and profile, plan with 3D, sections, detail sheets, notes and details, cover) and saved `SheetTemplate`s, `TitleBlockTemplate` (cells of sheet fields, text and images, split and merged in the title block builder) with `SheetImage` logos embedded in the drawing, `PlanSheetSeries.along` (plan or plan and profile sheets following an alignment, with match lines); `PlanSheetRenderer` writes a PDF page per sheet with the plan view's own drawing code in plot mode (vectors for CAD and civil objects, rasters for point clouds, underlays, map tiles and the 3D view); `SHEETS` manager with live preview and draggable views, a New Sheet dialog with layout pictures (`CREATESHEET`, `SHEETSALONGALIGNMENT`; typed forms `-CREATESHEET`, `-SHEETSALONGALIGNMENT`), To Sheet menus on the plan, profile and 3D views that place what the view shows, or a part picked on screen (a plan window as an exact viewport, a stretch dragged in the profile view, a window dragged in the 3D view kept as a `SheetCamera`), on a sheet (`PlanSheet.place` fills an empty detail box, uses empty space on the page, or docks; `PLANTOSHEET`, `PROFILETOSHEET`, `MODELTOSHEET`, `PLANWINDOWTOSHEET`, `PROFILERANGETOSHEET`, `MODELWINDOWTOSHEET`), `TITLEBLOCK`, `EXPORTPDF`. Not modelled: paper-space drafting, profile and section data bands, CTB/STB plot styles, sheet set (DST) files. |
| Pipe networks (`AeccNetwork.dbx`, `AeccParamPart.dbx`): parts catalog and parts lists, structures, pipes, Draw Parts in Profile View | Redesigned 2026-11-02 around how Ryan draws: a **pipe run** is a superline-like 3D polyline (invert at every vertex, drawn with PIPERUN like PLINE, elevated in the Elevation Editor / QEE, nodes inserted along it), and it *is* a **Pipe Catalog** entry (service, material, shape, inside size, wall, colour), so plan and 3D draw the true size. Structures come from a **Structure Catalog** with a parts builder (box, cylinder, cone, slab, grate, frame-and-cover; wall thickness; a stretching riser) grouped into structure types; STRUCTURE places them on a run (snapping to or inserting a node), rims from the surface; connections (invert, in/out, entrance angle) are derived from the run vertices. Takeoff report (pipe length by type, structures by type with parts, CSV). Format 3 networks and LandXML Struct/Pipe migrate into runs. |
| 3D navigation, 3D object snaps and measuring (AutoCAD `3DORBIT` / `3DFORBIT` with the orbit about the selection or a picked point, wheel zoom at the cursor, `3DOSNAP`, `DIST` and `MEASUREGEOM` returning the distance in space with Delta Z; Civil 3D's Object Viewer) | `OrbitCamera` (eye and direction; dolly toward an anchor, orbit about a pivot, pan at a depth, frame a sphere, clip planes) driving the SceneKit view: every move is about the point of the model under the cursor (`ModelView3D+Navigation`), a reversed depth buffer shared with the point cloud pass, picking by rays from the eye, and a scene origin that follows the view so single precision never shows; `ModelView3D+Snapping`: running OSNAP modes in space (ends, middles, centres, nodes, pipe invert / top / centre / bottom, structure rim and sump, surface vertices, nearest), AutoSnap markers, points delivered with their elevation (`CommandEngine.lastPointElevation`), `Measure3D` (distance, plan distance, rise, grade, angle, ratio) behind DIST, Measure and ID, legs drawn in the view. Not modelled: free orbit with roll, 3D intersection / perpendicular / tangent snaps, UCS. |
| Stakeout (Civil 3D "Create Points – Alignments: Station/Offset Object", "Measure Object", "Interpolate" and the surveyor's stakeout report; the web version's stakeout modal) | `StakeoutOptions` (interval, vertices, centreline, horizontal offset by side, vertical offset, elevation source object/surface/fixed, structure rim/sump and N/S/E/W offset directions) → `StakeoutBuilder` stakes paths (lines, polylines, superlines, pipe runs: interpolated vertex elevation / invert, bisected offsets at bends), alignments (true-curve `point(at:)` stations plus geometry points) and structures (rim/sump at the centre plus grid-direction offset points); `STAKEOUT` sheet creates the COGO points in a point group and records a `StakeoutSet` for the Stakeout Report (station, offset, kind, N/E/Z, CSV) |
| Pipe trench earthwork (Civil 3D does this with sample lines, a pipe-trench subassembly corridor and Compute Materials; the web version's trench template modal and materials report) | `TrenchTemplate` on the network (bedding depth, pipe-zone cover, clearance, structure clearance, section interval; `TrenchLayer` material/grade/side slope/unit weight/unit cost; `MaterialWeight` library of common unit weights) → `TrenchBuilder`: a `TrenchSection` at every vertex and interval (layer half-widths widened by each layer's slope, ground sampled across the trench, bedding and pipe-zone trapezoids net of the pipe, backfill polygon to the ground), average end area between stations with structure boxes removed, structure boxes (footprint + clearance, sump − bedding to grade, box minus the structure solid); `StripSurface` builds `<Network> Trench Bottom / Bedding Top / Pipe Zone Top` with mitred bends as ordinary `TinSurface`s; Trench Materials report in `QuantityUnits` (cubic yards and short tons in foot drawings, m³ and tonnes in metric: runs, structures, materials with weight and cost, CSV) |
| Toolspace / ribbon reports scattered across Analyze and the object tabs | A **Reports** ribbon tab and Reports menu holding Takeoff, Trench Materials, Volumes Dashboard, Compute Materials, Alignment Report, Parcel Report, Stakeout Report |
| Object selection in the 3D Object Viewer / 3D orbit viewport (AutoCAD's pick in any view, with the same PICKBOX aperture) | `ModelSCNView` keeps a pick registry (`PickItem`: the `Selection` every scene node stands for); a click hit-tests solids (pipes, structures), surfaces and point-cloud boxes through SceneKit and lines/COGO points in screen space within the aperture, feeds the command engine's selection/pick/point prompts or sets the selection (⇧ toggles), highlights in place (blue diffuse / emission, enlarged points, cloud outline) without rebuilding the scene; right-click context menu and keys as in the plan view |
| Object Viewer / 3D orbit of model space | SceneKit model view: elevation-ramped TIN shading, corridor/grading surfaces, draped alignments, corridor feature lines, parcels, pipe solids, vertical exaggeration, orbit/pan/zoom |
| LandXML `Parcels`, `PlanFeatures`, `PipeNetworks` | Reader and writer for parcels and pipe networks (Struct/Pipe/Invert; bends become null-structure nodes), writer for feature lines; corridor and grading surfaces exported as `Surface` |
| IFC (Civil 3D exports pipe networks to IFC through the Autodesk IFC exporter) | `IFCWriter` (IFC4 STEP: IfcPipeSegment extrusions with hollow profiles, IfcDistributionChamberElement part stacks, property sets; `IFCExportOptions`: the site placed on the drawing's coordinates, or a local origin with or without IfcMapConversion, in drawing units or metres) and `IFCReader` (extruded and swept-disk solids, mapped items, unit and map conversion, materials) so pipe parts from other BIM tools come in as runs, pipe types and structure parts |

Simplifications relative to Civil 3D: one baseline/region set per corridor
(no intersections or superelevation), subassembly parameters are a subset of
the stock .NET ones, parcels are stored as closed figures rather than a
segment topology, pipe parts are circular only, and gradings grade the whole
feature line on one side.

### Third slice: AutoCAD drawing and editing commands

Civil 3D is AutoCAD underneath, so its users spend much of their time in
plain CAD commands. The CUIx evidence (`docs/evidence/ribbon-map.json`) lists
the Home ▸ **Draw**, **Modify** and **Layers** panels with 70+ buttons, the
Modify ▸ **Edit Geometry** / **Edit Elevations** panels for feature lines, and
3,187 command macros with their help strings (`^C^C_line` "Creates straight
line segments", `^C^C_trim` "Trims objects to meet the edges of other
objects", `^C^C_AeccInsertFeaturePI`, `'BD`/`'AD`/`'ZD`/`'DD`/`'NE`/`'SO`
transparent commands…). The third slice recreates that command layer:

| Civil 3D / AutoCAD | Civil Studio Desktop (third slice) |
| --- | --- |
| Command line (`AeccCommandLineCommandToggleButton`), command history, `acad.pgp` aliases, dynamic prompts with `[Options]` and `<defaults>`, right-click = Enter, autocomplete | `CommandEngine` + `CommandLineView`: prompt state machine (`Prompt` kinds point/distance/angle/integer/real/text/selection/pick/keyword), keyword matching, aliases (`L`, `PL`, `C`, `A`, `REC`, `POL`, `M`, `CO`, `RO`, `SC`, `MI`, `O`, `TR`, `EX`, `F`, `CHA`, `BR`, `J`, `X`, `LEN`, `S`, `AR`, `AL`, `PE`, `MA`, `DI`, `AA`, `LI`, `LA`, `Z`, `P`, `U`…), history pane, recent-commands menu, `?`/HELP |
| Coordinate entry: `x,y`, `@dx,dy`, `@d<ang`, direct distance entry, ORTHO (F8), object snaps (F3), dynamic input (F12) | Same syntax in `CommandEngine.parse`; `CommandSupport.snap` with END/MID/CEN/NOD/QUA/INT/PER/TAN/NEA markers (AutoSnap glyphs), Drafting Settings sheet, status-bar toggles |
| Civil 3D transparent commands `'BD 'AD 'ZD 'DD 'NE 'SO 'PN 'PA 'PO` (point filters inside any point prompt) | `TransparentPointEntry`: nested prompts that resolve to a point for the running command (quadrant bearings in DDD.MMSS, azimuths, deflections from the previous direction, station/offset along the context alignment, COGO point number/name/object) |
| `AcDbLine`, `AcDbPolyline` (bulges), `AcDbCircle`, `AcDbArc`, `AcDbPoint`, `AcDbText`, `AcDbXline`, `AcDbRay`; `AcDbLayerTableRecord` (on/freeze/lock, ACI colour, linetype) | `DrawingEntity`/`EntityGeometry`, `Layer`, `ACIPalette`, `Project.entities`/`layers`/`currentLayer` (format 3) |
| Draw: LINE, PLINE (Arc/Line/Close/Undo), CIRCLE (3P/2P/Ttr/Diameter), ARC (3P, Center, End/Radius, Angle), RECTANG (Fillet, Dimensions), POLYGON (Inscribed/Circumscribed/Edge), POINT, TEXT/DTEXT, XLINE, RAY, DIVIDE, MEASURE; `AeccCreatePointManual` | `CadCommandsDraw.swift` with live previews (rubber band, ghost entity, distance/bearing label) |
| Modify: ERASE, MOVE, COPY (multiple), ROTATE (Copy/Reference), SCALE (Copy/Reference), MIRROR, OFFSET (Through), TRIM / EXTEND (Return = all edges, Shift swaps), FILLET (Radius/Polyline/Trim/Multiple, `AeccCurveBetweenTwoLines`), CHAMFER, BREAK, BREAKATPOINT, JOIN, EXPLODE, LENGTHEN (DElta/Percent/Total/DYnamic, `AeccLineExtension`), STRETCH (crossing window), ARRAY (rectangular/polar), ALIGN, REVERSE, PEDIT (Close/Open/Join/Decurve/Reverse/Fillet), MATCHPROP, DRAWORDER (Above/Under/Front/Back), HIDEOBJECTS / ISOLATEOBJECTS / UNISOLATEOBJECTS (right-click Isolate, status-bar lightbulb); Edit Geometry: `AeccInsertFeaturePI`, `AeccDeleteFeaturePI`, `AeccBreakFeatures`, `AeccJoinFeatures`, `AeccReverseFeature`, `AeccOffsetFeature` (Stepped Offset), `AeccReverseAlignDirection`; Create Offset Alignment | `EntityEditing` (CivilCore: offset, trim, extend, fillet, chamfer, break, join, explode, lengthen, divide/measure, PEDIT) on `CurveSegment` chains so lines, arcs, circles and polylines behave alike; `CadCommandsModify.swift` applies them to selections mixing entities and Civil 3D objects (COGO points, parcels, feature lines, alignments and structures move/copy/rotate/scale/mirror/stretch/array; feature lines break/join/offset/reverse; alignments offset into `Offset` alignments and reverse; Insert/Delete PI on polylines, parcels, feature lines and alignments) |
| Noun-verb selection (PICKFIRST), window/crossing, ALL/Last/Previous, Shift to remove, grips (vertex, move, radius, arc end/mid) | `ViewState.selectedRefs`, `CommandSupport.hit`/`refs(in:)`, `PlanNSView` grip editing with snap and ortho |
| Inquiry: DIST, AREA (Object), ID, LIST, MEASUREGEOM (Distance/Radius/Angle/ARea/Quick); Civil 3D Analyze ▸ Inquiry Tool | `CadCommandsUtility.swift`; `MeasureGeomCommand` adds a Point mode with surface elevation, station/offset and parcel, DIST and ID report the same; results stay labelled in the view until the next measurement |
| Status-bar OSNAP drop-down of running snap modes; Shift+right-click object snap override menu | Status-bar OSNAP menu with per-mode toggles; Shift/Ctrl+right-click override menu (one-shot mode, or None) in the plan view |
| Layers: LAYER (Layer Properties Manager), `-LAYER`, LAYMCUR, LAYOFF, LAYISO, LAYUNISO, LAYFRZ, LAYTHW, LAYON, LAYLCK, LAYULK, LAYCUR, LAYMCH, LAYDEL; Home ▸ Layers panel (here on the CAD tab) | `LayerPropertiesSheet`, layer commands, current-layer picker, locked layers excluded from picking and drawn faded |
| View: ZOOM (All/Center/Extents/Previous/Window/Object/scale), PAN, REGEN, U/UNDO/REDO, SELECT, PROPERTIES, OSNAP/DSETTINGS, ORTHO | `ZoomRequest` handled by the plan canvas; one undo step per command (`ProjectDocument` transactions) |
| Grading Elevation Editor panorama (`AeccEditFeatureElevs`: Station, Elevation, Length, Grade Ahead, Grade Back; Zoom To, Raise/Lower, Raise/Lower Incrementally, Set Increment, Flatten, Insert/Delete Elevation Point, Elevations From Surface, Reverse, Show Grade Breaks Only, Unselect All), Quick Elevation Edit (`AeccQuickEditFeatureElevs`), `AeccFeatureElevsFromSurf`, `AeccRaiseLowerFeatures`, `AeccSetFeatureGrade`; Create Feature Lines dialog (site, name, erase existing entities, assign elevations from surface/value, intermediate grade break points, weed points) | `SuperlineElevationEditorSheet` with the same columns and toolbar (grade edits on a selected row apply to all selected rows), `QUICKELEVATIONEDIT`, `ELEVATIONSFROMSURFACE`, `RAISELOWER`, `SETGRADE`; `CreateSuperlinesFromObjectsSheet` with those options (`FeatureLine.weed`, `insertIntermediatePoints`) |
| `Create Feature Lines from Objects`, `Create Parcel from Objects`, `Create Alignment from Objects` (ribbon split buttons) | `FEATURELINEFROMOBJECTS`, `PARCELFROMOBJECTS`, `ALIGNMENTFROMOBJECTS` (polyline arcs become alignment curves with their PI and radius) |
| DWG (`OPEN`, `INSERT`, `XATTACH` of `.dwg`; the AcDb object database stored as bit-packed objects in a sectioned, compressed container; AC1015 to AC1032) | `DWGContainer` (version, 2000 section locators, 2004+ header decryption, page map, section map, page decompression, object map) and `DWGReader` (object heads, common entity and table data, per-entity geometry, text and handle streams, ownership) feeding `DXFReader.finish`; `CADFileReader` picks DWG or DXF by content; File ▸ Open, Insert ▸ DWG / DXF, external references and Insert Drawing as Block take `.dwg`; the original file is never written. Not modelled: AC1021 (2007) and R14 or older, Civil 3D (Aecc) custom objects, annotation objects, paper space. |
| Profile view navigation (a profile view is model-space geometry in Civil 3D, so ZOOM, PAN, the wheel and double-click-wheel Zoom Extents all work in it) | `ProfileViewport` (zoom, station and elevation shift, kept per alignment or quick profile in `ViewState`), applied to the fitted axes in `ProfileNSView.viewed`; wheel and pinch zoom about the cursor, ⌥-drag, middle-drag and two-finger scroll pan (the plan view's conventions and Trackpad Scroll preference), middle double-click and a header button fit; content clipped to the plot; zoomed layout profiles sampled over the visible stretch |
| Crossings in a profile view (Civil 3D draws a pipe network's parts in a profile view with a "crossing pipe" style that shows the pipe as an ellipse, and "Project Objects to Profile View" adds points, feature lines, blocks and 3D polylines one selection at a time) | `ProfileCrossings.find` (CivilCore) intersects the profile's line (the alignment, by true station and direction, or a quick profile's path) with pipe runs, structure footprints, superlines, other alignments, parcel sides and plain linework, and returns `ProfileCrossing`s (station, elevation, top, width along the profile, skew); what only runs along the line is dropped by following it 5 units either way. `ProfileCrossingDrawing` draws them in `ProfileNSView` and in `PlanSheetRenderer` profile and quick profile views; `Project.profileCrossingKinds` (saved with the drawing) is set from the Crossings menu or `PROFILECROSSINGS` | Every crossing is found automatically instead of projecting chosen objects; no per-object styles or labels sets; block, xref and PDF contents and points are not projected |
| Parts catalogs (Civil 3D ships pipe and structure catalogs and pressure network catalogs as .sqlite/.xml content packs edited in Part Builder and Content Catalog Editor, and takes parts from IFC only through Infrastructure Parts Editor) | Eight IFC4 libraries in the app's resources (`Catalogs/`): pipe sizes as `IfcPipeSegmentType` / `IfcCableCarrierSegmentType`, parts as their IFC type classes with representation maps and property sets, built by `civilstudio build-catalog` from `CatalogSource` JSON (`IFCCatalogWriter`) and read by `IFCCatalogReader` into `CatalogLibrary`; `Project.addCatalog` converts to the drawing's unit. Parts carry `CatalogSolid`s (cylinder, box, cone, elbow) on the pipe or at the rim, beside the stacked parts structures already had | One catalog model for gravity and pressure parts; libraries are plain IFC anyone can open or supply; part shapes are envelope-level around the published dimensions, not manufacturer geometry |
| Display performance with many COGO points (AutoCAD draws through its own GPU graphics system, `acgs`/OneGS on Direct3D, with adaptive degradation and level of detail; point labels are regenerated on REGEN, not on every pan) | The plan view keeps the drawing as a bitmap and repaints only the overlay on mouse moves; `PointDrawList` resolves each point's shown state, marker and label style once per change; `PointMarkerRenderer.stamp` draws a marker style once and copies it to each point (vectors on paper); labels are Core Text lines laid out once at a reference height. Measured with `@bench` / `@benchmove`: 5,000 points 119 ms → 6.8 ms a redraw, a mouse move 40 ms → 0.3 ms. Metal (already used for point clouds and 3D) measured and left for an on-screen layer if drawings reach hundreds of thousands of points. |
| Object visibility (Prospector has none per object: Civil 3D hides a surface by giving it a "No Display" style or freezing its layer; `HIDEOBJECTS` / `ISOLATEOBJECTS` hide for the session; xref and underlay Unload / `-LAYER`; the web version's eye toggles) | An eye on each point group, surface, alignment, corridor, pipe network, block, reference, PDF underlay and point cloud in the Prospector and on each collection heading (a point is drawn while every group it belongs to is on: `Project.pointIDsHiddenByGroups`; Civil 3D's point group display order with a "no display" style does this by precedence instead, and Show Only These Points / `POINTGROUPONLY` covers what precedence was used for); `Project.hidden` (`HiddenObjects`, ids, saved, written in a fixed order), `isHidden` / `isOff` / `setHidden`, `switchables(matching:)`; `ProjectDocument.hiddenRefs` joins it with the session's Hide/Isolate set so plan drawing, picking, window selection, snaps, the 3D scene and plan sheets share one filter; `OBJECTOFF` / `OBJECTON` by name |
| Volume units (Drawing Settings ▸ Units and Zone ▸ Ambient Settings ▸ Volume: cubic yard / cubic foot / cubic metre, one ambient setting behind every label and report) and report output (Toolbox reports to HTML/PDF/CSV, Volumes Dashboard "Generate Cut/Fill Report") | `VolumeUnit` and `Project.volumeUnitChoice` (nil follows the linear unit: yd³ for feet, m³ for metres), `Project.volumes` (`VolumeFormat`) used by the Volumes Dashboard, Compute Materials, corridor and grading earthwork, Trench Materials, the command line, the CLI and the agent tools; Toolspace ▸ Settings ▸ Volume units and `VOLUMEUNITS`. `ReportDocument` (title, facts, tables, notes; text and CSV) built for volumes, corridor earthwork, takeoff, trench, parcel, alignment, stakeout and FF/FL, printed by `ReportPDF` (CoreText; letter, landscape for wide tables, repeated column names, page numbers); Save PDF… on every report sheet; agent tool `create_report` |
| Agent Connector (no Civil 3D counterpart: Civil 3D is automated through its .NET/COM API and Dynamo; this exposes the open drawing to an AI agent over the Model Context Protocol) | `CivilCore/Agent`: `MCPServer` (JSON-RPC, tool list and calls, stdio), `AgentToolbox` (26 tools over an `AgentHost`: points, surfaces, pipe networks with a design check, PDF text/linework/crossings/placement/import, the command line, a plan picture, undo), `PDFExtractor` (text with positions through PDFKit, vector paths through the page's drawing instructions). App: `AgentConnector` (HTTP on 127.0.0.1 with a bearer token, off by default, activity log), `--agent-bridge`, Agent Connector panel; CLI `civilstudio mcp [--file]`. Not modelled: typed tools for alignments, profiles and corridors; an in-app agent; scanned sheets are read by picture only. |
| DWG output (`SAVEAS` AutoCAD 2000 DWG, `WBLOCK`; AcDb objects written to the AC1015 container: file header with section locators, header variables, classes, objects, object map, second header, each with its CRC) | `DWGSchema` (each record as typed fields that read and write it, proved bit for bit on real drawings by `DWGInspector`/`dwg-check`), `DWGWriter` (the tables, dictionaries, styles and layouts every drawing has, then layers, linetypes, block definitions, inserts with attributes and model space entities; civil objects as AutoCAD geometry like the DXF export), Output ▸ Export DWG, `EXPORTDWG`, `-EXPORTDWG`, `civilstudio export-dwg`. Not modelled: saving a document as DWG (Save stays `.civil`), Aecc objects, later DWG versions, paper space content, hatches, dimensions, text styles. Not verified in AutoCAD or Civil 3D (neither runs on the Mac). |
| DXFIN / DXFOUT (`AcDgnIO`-style interchange); AutoCAD writes CRLF ASCII (ANSI code page before 2007) or binary DXF, with most geometry inside block references | `DXFWriter` (R12 AC1009: LAYER/LTYPE tables, LINE, POLYLINE/VERTEX with bulges, CIRCLE, ARC, POINT, TEXT, XLINE, RAY; COGO points, parcels, feature lines (3D polylines), alignments and optionally surfaces as 3DFACE) and `DXFReader` (unicode-scalar tokenizer for CRLF/CR/LF, UTF-8 → CP1252 → Latin-1 → UTF-16 decoding, binary DXF one- and two-byte codes; LINE, LWPOLYLINE, POLYLINE/VERTEX, CIRCLE, ARC, POINT, TEXT/ATTRIB, MTEXT, XLINE, RAY, SOLID, 3DFACE (+ surfaces), HATCH boundaries, DIMENSION blocks, INSERT expansion with arrays and mirrored OCS, SPLINE/ELLIPSE approximated, paper space skipped, `$INSUNITS`) |

Civil 3D spreads the AutoCAD panels over its Home and Modify tabs; Civil
Studio Desktop groups them on a dedicated **CAD** tab (Draw, Modify, Layers, Drafting; Inquiry
sits on Analyze, draw order and isolation on View ▸ Visibility) so the Home
tab stays the civil workflow and the Modify tab
the civil Edit Geometry tools.

Simplifications relative to AutoCAD: no blocks, hatches, dimensions, splines
or MTEXT formatting; one text style; linetypes are five fixed patterns; FILLET
of a polyline rounds every corner (no per-vertex pick); TRIM/EXTEND of Civil 3D
objects is limited to the feature-line commands; undo is one step per command
(no partial UNDO inside a command).

Still deferred: pressure networks, survey database, labels/styles system,
plan production (sheets, view frames), intersections and superelevation,
hatches and dimensions.
