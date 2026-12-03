# Civil Studio Desktop

A native macOS recreation of the core of Autodesk Civil 3D, designed from an
REA (Reverse Engineer Anything) analysis of the Civil 3D 2025 installation.
See `docs/REA-ANALYSIS.md` for the analysis and the feature mapping.

## Layout

- `Packages/CivilCore` — Swift package with the civil object model and
  algorithms (COGO points, TIN surfaces, contours, alignments, profiles,
  sections, volumes, assemblies and corridors, parcels, feature lines and
  grading, pipe networks) plus LandXML and point-file I/O. No UI dependencies.
- `App/` — SwiftUI macOS application (Toolspace, ribbon, plan view, profile
  view, SceneKit 3D model view, properties palette).
- `project.yml` — XcodeGen spec. Run `xcodegen generate` to produce
  `CivilStudioDesktop.xcodeproj`.

## Build

```bash
cd Packages/CivilCore && swift test
```

```bash
xcodegen generate && xcodebuild -scheme CivilStudioDesktop -configuration Debug build
```

## Try it

Import the Civil 3D tutorial data (`Existing Ground Points - PENZD.txt`, or any
LandXML such as `EG_Surface_Metric.xml`), create a surface from the point group,
draw an alignment by picking PIs in the plan view, then create a surface profile
and a layout profile. From there, Home ▸ Create Design offers the design
workflow: create an Assembly (stock templates), a Corridor on the alignment and
layout profile (daylighting to the surface, Top/Datum surfaces, Compute
Materials), Parcels and Superlines (Civil 3D's feature lines) by picking
vertices or converting lines, arcs and polylines (Create Superlines from
Objects: site, name, erase originals, elevations from a surface or a value,
intermediate grade breaks, weeding), a Grading from a superline, and Pipe
Networks drawn as pipe runs (see below). The Superline Elevation Editor (Modify ▸ Edit
Elevations, the properties panel or the Toolspace context menu) is the
Civil 3D panorama: station, elevation, length, grade ahead/back per vertex,
editable in place, with raise/lower, increments, flatten, insert/delete
elevation point, elevations from surface, reverse and grade-breaks-only.
Quick Elevation Edit, Elevations from Surface, Raise/Lower and Set Grade
between Points are also command-line commands. The View tab (or the
cube button in the status bar) switches the model space to Plan + 3D or 3D.

### CAD commands

The command line under the model space works like AutoCAD's. Type a command
or its alias (`L`, `PL`, `C`, `A`, `REC`, `POL`, `TR`, `EX`, `F`, `O`, `M`,
`CO`, `RO`, `SC`, `MI`, `BR`, `J`, `X`, `LEN`, `S`, `AR`, `AL`, `PE`, `MA`,
`DI`, `AA`, `LI`, `LA`, `Z`, `P`, `U`…), answer the prompts by clicking in the
plan view or typing `x,y`, `@dx,dy`, `@dist<angle` or a bare distance along
the cursor, pick options with their capital letters, and press Return
(or right-click) to finish; Return on an empty command line repeats the last
command and `?` lists everything. Inside any point prompt the Civil 3D
transparent commands `'BD`, `'AD`, `'ZD`, `'DD`, `'NE`, `'SO`, `'PN`, `'PA` and
`'PO` enter points by bearing/azimuth/deflection and distance, northing and
easting, station and offset, or COGO point. The CAD ribbon tab (Draw, Modify,
Layers, Drafting panels) and the Draw/Modify menus run the same commands; the
Modify tab keeps the Civil 3D Edit Geometry tools, Analyze holds Inquiry and
View ▸ Visibility the draw order and isolation tools. Click objects
(Shift adds), drag a window (left→right inside, right→left crossing) and use
the grips; F3 toggles object snaps, F8 ortho, F12 dynamic input; ⌥-drag or
middle-drag pans. The mouse wheel zooms 25 % per notch about the cursor,
forward = in whatever the system's natural-scrolling setting; a two-finger
trackpad (or Magic Mouse) scroll pans, pinch zooms, and ⌘-scroll zooms for
one gesture (View ▸ Navigation ▸ Trackpad scroll can make the swipe zoom
instead). The 3D model view follows the same rules and zooms toward the point
under the cursor, whether that is a surface, a pipe, a line or a single COGO
point, right down to a thousandth of a unit; a drag orbits about what was
grabbed, ⌥-drag and middle-drag pan holding what was grabbed, and the cursor
snaps and measures in space (see Moving around, snapping and measuring in 3D).
The 3D view is drawn in perspective or as an orthographic view (the picker in
its header, right-click, View ▸ Model Viewports ▸ Orthographic 3D, or
`PERSPECTIVE` 1 / 0).
**Selection works in
3D for every object**: a click picks pipes, structures, surfaces (ground,
corridor, grading and trench surfaces), lines, polylines, alignments,
superlines, parcels, corridor and grading lines, COGO points, external
references and point clouds, ⇧-click adds and removes, a click on nothing
clears; the pick feeds a running command's object or point prompt the same
way, Return/Space/Escape/Delete and typed input go to the command line, and
right-click gives Repeat, Isolate, Erase/Move/Copy/Rotate/List, Stakeout,
Trench Template, Zoom to Selection and Zoom Extents. Solids and surfaces are
found with SceneKit's hit test, lines and points in screen space within the
pick aperture (lines draped on the ground win over the ground, a solid under
the cursor wins unless a line or point is right there), and selected objects
turn blue without rebuilding the scene (`docs/screenshots/select3d-model.png`,
`docs/scripts/select3d-demo.txt`; `zoom3d-model.png` is the wheel parked a
thousandth of a foot from a COGO point, `zoom3d-cloud-model.png` the same inside a
point cloud, where the wheel dollies onto the nearest actual point under the
cursor rather than the cloud's extent box). The OSNAP button in the status bar opens the running
snap-mode menu, and Shift+right-click in the drawing pops up the object snap
override menu for a one-shot snap on the next point. Measure (MEASUREGEOM,
alias MEA; Analyze ▸ Inquiry) measures distances along a
chain of points, radii, angles between lines, areas, a point's elevation and
station/offset (the Inquiry Tool), or hovers in Quick mode to read the length
of the object under the cursor and the gaps to its neighbours. Modify commands accept Civil 3D objects as well as plain
entities (move a parcel, mirror COGO points, offset an alignment, break a
feature line). Insert ▸ DWG / DXF and Output ▸ Export DWG and Export DXF exchange
drawings with AutoCAD; `docs/scripts/cad-demo.txt` is a complete command script.

## Agent Connector

An AI agent can work on the drawing that is open: give it a plan sheet as a
PDF and it places the sheet, reads its text and linework, and builds the
ground surface and the pipe networks from it, while you watch them appear.
The connector is a Model Context Protocol server, so anything that speaks MCP
can use it; it was built for Claude Desktop and Claude Code.

**Turn it on** with Home ▸ Agents ▸ Agent Connector (Civil ▸ Agent Connector…,
or `AGENTCONNECTOR`). It is off until you do. The panel shows whether it is
listening, the two ways to point Claude at it (each with a Copy button), and
a running list of what agents have done:

- **Claude Desktop**: Settings ▸ Developer ▸ Edit Config, add the
  `civil-studio` server the panel shows, restart Claude.
- **Claude Code**: `claude mcp add --scope user civil-studio --
  "/Applications/Civil Studio Desktop.app/Contents/MacOS/CivilStudioDesktop"
  --agent-bridge`

Both start the app's own binary with `--agent-bridge`: a small bridge that
passes the client's calls to the running app and the answers back. Then ask
in plain words, for example: *"Read ~/Jobs/C-2.pdf, place it by its control
points, and build the existing ground and the storm network from it."*

![Agent Connector](docs/screenshots/agent-connector.png)

**What an agent can do** (52 tools, in `CivilCore/Agent`):

| | |
|---|---|
| The drawing | `get_drawing`, `set_unit` (feet or metres, and the volume unit), `list_points`, `delete_objects`, `undo` |
| Changing what is there | `get_breakline` (a breakline vertex by vertex: station, elevation, grade ahead; and what it is at any point along it), `edit_breakline` (set elevations and grades, raise the line, add a vertex at a station or a place on it; a hardscape built on it follows), `move_objects` (points, breaklines, hardscapes, pipe networks, layers, point clouds and PDF sheets, by `[dx, dy, dz]` or from one `[x, y, z]` to another), `set_visibility` (the Prospector's eyes: a name, a site's name for its breaklines, a kind, or `*`) |
| Points and surfaces | `add_points`, `set_point_group` (make a point group or change one: points in or out by number, the description it looks for), `add_polylines` (contours at an elevation), `add_breaklines`, `create_surface`, `get_surface`, `sample_surface` |
| Pipe networks | `list_catalog` (pipe and structure types, pavement sections, formwork templates), `create_pipe_network`, `add_structures`, `add_pipes`, `get_pipe_network`, `remove_from_network` |
| Sitework | `create_hardscape` (from breaklines by name or from vertices; a pavement section, courses, or a material and thickness; finish surface, finish grade and subgrade surfaces; `replace` updates), `get_hardscape`, `hardscape_surfaces` (the three levels of one hardscape or all of them as surfaces), `save_sealant_tube` (a Sikaflex tube size and the joint it seals), `save_formwork_template`, `export_ifc` (pipes and hardscapes) |
| PDF sheets | `pdf_info`, `pdf_render`, `pdf_text`, `pdf_linework`, `pdf_crossings`, `place_pdf`, `import_pdf_linework` |
| Point clouds | `get_point_cloud`, `attach_point_cloud`, `render_point_cloud` (the scan from above, as a picture), `point_cloud_section` (a cut through it: picture and table), `sample_point_cloud`, `drape_to_point_cloud` (lines to 3D breaklines), `extract_point_cloud_feature` (an edge, followed; a corner; a pipe's centre line), `auto_classify_point_cloud`, `register_point_cloud`, `fit_point_clouds`, `crop_point_cloud`, `set_point_cloud_crop` (one crop switched off, inverted, resized or removed), `set_point_cloud_display` |
| Reports | `create_report`: volumes, takeoff, trench, corridor, parcel, alignment, hardscape or formwork, as text, and as a PDF or CSV file when asked |
| The app itself | `run_command` (the whole command line), `render_plan` (a picture of the plan view), `render_3d` (a picture of the 3D model from a compass direction and tilt, of everything or a box of the drawing, in perspective or orthographic) |

**Changing what is there.** What the app does by hand since the point cloud tools went in is on the
connector too:

- **Grades.** `get_breakline` is the Elevation Editor's table, and with `at` it is Quick Elevation Edit's
  readout: the station, the elevation the line has at that spot and the grade of that stretch.
  `edit_breakline` is what a hardscape's Properties and Quick Elevation Edit do: elevations by vertex, a
  grade ahead (the vertex holds, the next one moves), the whole line raised, and a new vertex at a station
  or at the place nearest a point. `get_hardscape` then shows the slab's slope as it now is.
- **Moves in height.** `move_objects` moves in plan and in height in one step. On the command line
  (`run_command`), MOVE and COPY take points as `x,y,z` and `@dx,dy,dz` says the rise.
- **Eyes.** `set_visibility` hides and shows what the Prospector's eyes do, superlines included (one by
  name, a site's by the site's name). `get_drawing` lists what is hidden.
- **Crops.** `crop_point_cloud` makes a crop that is the drawing's and crops every cloud;
  `set_point_cloud_crop` is the Point Cloud Crops dialog: a crop switched off or on, inverted, removed, or
  a crop box resized by its numbers, by name or `all`. `get_drawing` lists them (`point_cloud_crops`).
- **Orthographic.** `render_3d` takes `projection: "orthographic"`.

`docs/scripts/agent-edit-demo.py` runs them end to end against the running app (a pad's breaklines, a
hardscape on them, the edits, a move, hiding, a crop box, both projections, an undo);
`docs/screenshots/agent-edit-orthographic.png` is its orthographic picture. `AgentEditToolsTests` (6).

**Working from a PDF.** The point of the PDF tools is that numbers are read,
not guessed from a picture:

- `pdf_text` returns every piece of text with where it is on the page: a
  table comes out cell by cell, a rotated label with its angle. With `marks`
  it also gives the symbol each piece sits beside, because a spot elevation
  is at its cross and a structure at its symbol, not at the lettering.
- `pdf_linework` reads the vector lines a CAD plot is made of and sorts them
  by colour, width and dash, which is how contours, pipes and property lines
  are told apart; `pdf_crossings` lists the lines a cut across the page
  crosses, in order, with the number written on each, which is how the
  unlabelled contours between two index contours get their elevations.
- `place_pdf` ties two points on the page to two points in the drawing
  (control points or grid ticks with coordinates, or the sheet's scale); the
  same placement Insert ▸ PDF makes. After it everything is reported in
  drawing coordinates.
- `import_pdf_linework` draws chosen lines in the drawing without the agent
  retyping their coordinates. For contours it takes each line's elevation
  from the label written on it (a whole number on the line, or in the gap
  the line is broken for; a spot elevation beside the line is not a label),
  carries it to the pieces the line is broken into, and lists any line left
  without one.
- `get_pipe_network` reports what looks wrong (a pipe running uphill, too
  little cover, an end on no structure, a pipe coming in below the one going
  out, a rim off the ground), and `sample_surface` and `render_plan` let the
  agent compare its work with the sheet.

**Working from a point cloud.** The aim is linework: an agent that looks at a
scan and draws the curbs, edges of pavement, walls and flow lines on it as
breaklines with the scan's elevations. Nothing is guessed from a screenshot
of the app; the tools read the cloud's file.

- `get_point_cloud` says what the cloud holds (extents, elevations, point
  spacing, classes and their shares, crops, registration). `get_drawing`
  lists the clouds.
- `render_point_cloud` is the scan from straight above, north up, made from
  the points: by the scan's own colours, intensity, elevation, class, or
  plain relief, lit from the north-west with heights stretched three times
  so curbs, walls and banks show as lines of light and dark. The reply says
  what a pixel measures and how to turn a pixel into coordinates, so an agent
  looks at the whole cloud and then asks for a smaller window, down to a few
  points a pixel. Breaklines are drawn over it in yellow and polylines in
  light blue, which is how it checks its own lines against the scan.
- `point_cloud_section` cuts a slab along a line: a picture of the points
  (distance along the cut across, elevation up, stretched, coloured by class)
  and a table of the lowest, middle, highest and ground elevation at stations.
  A cut square across a curb shows its face and reads where along the cut it is.
- `drape_to_point_cloud` is the Drape to Cloud of the app: lines given as
  plan vertices (traced from the picture), breaklines by name, or a layer's
  polylines get a vertex at a spacing, each at the elevation read from the
  cloud by Ground class, Lowest, Median or Highest. It says how many vertices
  had no points near and the longest such stretch.
- `extract_point_cloud_feature` fits planes round a place: an edge where two
  meet, a corner where three do, the axis of a pipe. With `follow`, an edge
  is followed both ways a step at a time (`PointCloudExtraction.followEdge`:
  the planes are fitted afresh round each next place, and the line carries on
  to where two of them meet as long as that is the same way, within 40°, near
  where it was heading and at much the same height), so one place on a curb
  traces the curb.
- `auto_classify_point_cloud`, `register_point_cloud` (pairs of a cloud point
  and where it should be), `fit_point_clouds` (cloud to cloud),
  `crop_point_cloud` (a box, an outline, a slice by elevation) and
  `set_point_cloud_display` (ground only, chosen classes) are the app's
  commands as tools. What a cloud shows is what every tool reads, so cropping
  to the site or showing ground only changes what pictures, sections and
  draping see.

Reading a cloud's file is too long to do on the thread the drawing lives on,
so those tools work in three steps (`AgentWork`): what is needed is taken
from the drawing, the file is read on another thread while the app stays
usable, and the result is put into the drawing at the end. A call that takes
more than 45 seconds (Auto Classify on a large scan, indexing a file being
attached) answers "still working" and carries on; `get_drawing` then lists
what is running with its progress, and what finished after its caller left,
with its result. Calls no longer wait in one line behind each other.

On a synthetic 2.1 million point site in the app: Auto Classify 13 s, a
picture of the whole cloud 4 s, of a 50 by 30 m window 1 s, a section 0.2 s,
a drape 0.4 s (`docs/scripts/agent-pointcloud-demo.py`). On a synthetic
street (`AgentPointCloudToolsTests`, 8 tests: pavement falling to a curved
curb with a 6 cm face, a walk, a bush) one place on the curb is followed for
more than 24 of its 30 m with every vertex on the face, and a line traced in
the gutter is draped to within 12 mm. What this has not been tried on is a
real scan with an agent choosing the places: real curbs seen from above have
few points on the face, noise, parked cars and gaps, and edge following will
stop short or wander there where draping a traced line will not. Treat the
linework as a draft to check against the pictures.

![What the agent sees: the classified scan from above, with the line it draped](docs/screenshots/agent-pointcloud-linework.png)
![A section through a building, as the agent gets it](docs/screenshots/agent-pointcloud-section.png)

**What to expect.** A vector PDF with real text (most CAD plots) can be read
exactly: tables, labels, spot elevations, linework. A scan has neither text
nor lines, and the tools say so; the agent then reads the picture
(`pdf_render`, zooming in), and positions taken from a picture are
approximate. Of ten plan PDFs tried on the development Mac, six had vectors
or text and four were scans. Lettering plotted as lines (no text to read)
and index-only contour labels need the agent's judgment. Treat what an agent
builds as a draft for an engineer to check.

**Safety.** The connector listens on this Mac only (127.0.0.1), refuses any
caller that does not send its token and any request from a web page, and
keeps the token in a file only you can read
(`~/Library/Application Support/Civil Studio Desktop/agent-connector.json`),
which is where the bridge finds it. Every change an agent makes is one step
in Edit ▸ Undo and is echoed on the command line (`Agent ▸ add_pipes: …`).
(It used not to be: the undo manager makes one step of everything registered
between two events of the user's, and an agent's calls come with none in
between when the user is only watching, so a run of calls undid as one. Each
change an agent makes is now grouped by itself, `ProjectDocument.isolatesUndo`.)
A command that would open a dialog waits for you; the agent is told after
three minutes that the app is waiting.

Without the app, `civilstudio mcp --file drawing.civil` serves the same
tools on a drawing on disk (no command line, picture or undo).

**Trying it without Claude.** `docs/scripts/make-sample-plan.swift` draws a
sample grading and drainage plan (1 ft contours with index labels, spot
elevations, control points, a storm network with structure and pipe tables),
and `docs/scripts/agent-connector-demo.py plan.pdf` does through the
connector what an agent does with it, step by step, then checks the result:
the surface it builds agrees with the plan's rim elevations within 0.02 ft,
and the pipes' lengths and slopes match the pipe table.

![The sample sheet](docs/screenshots/agent-connector-sample-sheet.png)
![Built from it, over the sheet](docs/screenshots/agent-connector-plan.png)

Headless: `CIVILSTUDIO_AGENT=1` turns the connector on for one run without
touching the saved setting, `CIVILSTUDIO_AGENT_INFO=<file>` says where that
run writes its port and token (never the app's own file), and
`CIVILSTUDIO_AGENT_PORT` picks the port; `CIVILSTUDIO_SNAPSHOT_SHEET=agentConnector`
captures the panel.

`AgentConnectorTests` covers the protocol, every design tool, the pipe
checks, and the PDF tools on a sheet drawn by the test;
`AgentPointCloudToolsTests` the point cloud tools and long work answered
late. `CIVILSTUDIO_AGENT_PATIENCE` sets the seconds a call waits for long work. Not yet done: a run
driven by Claude itself on a real job (the tools were exercised by the demo
script and by hand, through the same server and bridge Claude would use);
profiles, alignments and corridors as typed tools (an agent reaches them
through `run_command`); an agent panel inside the app.

## DWG import

AutoCAD drawings are read natively, with no converter and no third-party
library: **AutoCAD 2000, 2004, 2010, 2013 and 2018 DWG** (AC1015, AC1018,
AC1024, AC1027, AC1032; 2018 is what AutoCAD and Civil 3D 2018 to 2025
save). A DWG comes in the same way its DXF would, through four doors:

- **File ▸ Open** (or dropping a `.dwg` on the app, or Open With): the
  drawing opens as a new drawing holding its layers, blocks and entities.
  The original is never written: Save asks for a `.civil` file. The unit is
  read from an AutoCAD 2000 drawing that says feet, metres or US survey feet
  (so a drawing exported here keeps its unit); otherwise the drawing is taken
  to be in feet where feet are the custom and metres elsewhere (Toolspace ▸
  Settings ▸ Linear units changes it).
- **Insert ▸ DWG / DXF** (Import DWG or DXF…): adds the drawing to the one
  that is open.
- **External references** (`XATTACH`): a `.dwg` attaches as a read-only
  reference and reloads when its file changes, like a `.civil` or `.dxf`.
- **Insert Drawing as Block**, and `civilstudio import-dwg <file.dwg>
  [-o out.civil]`.

`IO/DWGContainer.swift` opens the file: the 2000 layout with its sections at
file offsets, or the 2004-and-later layout (a header XORed with a fixed byte
stream, a page map, a section map, and pages packed with a copy-and-literal
compression and headed by an address-masked header), down to the object map
and the object data. `IO/DWGReader.swift` decodes the bit-packed objects
(layers, block records and every entity's common data and geometry,
including the separate text and handle streams of 2010 and later), sorts
entities into model space and their blocks by owner, and hands DXF-style
groups to the conversion DXF import already uses (`DXFReader.finish`), so
both formats share one path from there: LINE, POINT, CIRCLE, ARC, ELLIPSE,
TEXT, MTEXT, ATTRIB, INSERT and MINSERT with attributes, LWPOLYLINE, 2D and
3D POLYLINE, SPLINE, SOLID, TRACE, 3DFACE, RAY, XLINE, HATCH boundaries and
dimensions through their anonymous blocks. True colours map to the nearest
basic colour index. Anonymous blocks share a name in a drawing's block table
("*U", "*X"), so they are told apart by handle and each insert draws its own
block, and text written as `\U+XXXX` (how drawings before AutoCAD 2007 spell
a character outside their code page) is read as that character, in DXF too. Written from the published description of the format
(the Open Design Specification for .dwg files).

Not read: AutoCAD 2007 DWG (AC1021, a different container) and R14 or older,
which say so and ask for a resave; **Civil 3D objects** (surfaces,
alignments, pipe networks and the rest are custom objects only Civil 3D can
decode: bring those across with LandXML); leaders, multileaders, tables,
images, wipeouts, 3D solids and viewports (counted as skipped); linetypes,
lineweights and text styles; paper space; password-protected drawings.
Writing is covered in [DWG export](#dwg-export) below.

Checked on 61 real drawings: all 59 in a readable version come in whole
(every entity read, each on a layer of its drawing and under a known owner),
and the drawings that also exist as DXF give the same layers, blocks and
entities either way. `civilstudio dwg-info <file.dwg>` lists a drawing's
version, sections and object counts, and `dwg-read <file.dwg|file.dxf>`
what the import makes of it. `DWGTests` covers the bit codes, page
decompression and object map with hand-made data, and reads every drawing in
a folder named by `CIVILSTUDIO_DWG_SAMPLES` (no DWG files are in the repo).

## DWG export

**Output ▸ Export DWG** (File ▸ Export to DWG…, or `EXPORTDWG` / `DWGOUT`)
saves the drawing as an **AutoCAD 2000 DWG** (AC1015), written natively like
the reader, with no converter and no third-party library. AutoCAD 2000 is the
format every AutoCAD since opens, and its container is the plain one
(sections at file offsets, nothing compressed or scrambled), so it is the one
that can be written with confidence. `-EXPORTDWG` takes a typed path for
scripts (Surfaces adds the surfaces), and `civilstudio export-dwg <in> -o
out.dwg [--surfaces]` does it from the shell, also straight from a `.dxf` or
another `.dwg`.

What goes in is what the DXF export writes, at full precision (DXF rounds to
six decimals; a DWG holds the coordinates exactly):

- **Layers** with colour, on/off, frozen, locked and linetype; the linetypes
  Continuous, DASHED, HIDDEN, CENTER, PHANTOM and DOT.
- **Block definitions** with their entities and attribute definitions, and
  **inserts** with scale, rotation and attribute values (a value whose block
  has no definition for it is kept as an invisible attribute).
- **Entities**: LINE, LWPOLYLINE (arc segments as bulges), CIRCLE, ARC,
  POINT, TEXT, XLINE, RAY, ATTDEF, each with its layer, colour, linetype and
  elevation.
- **Civil objects as AutoCAD geometry**: COGO points as a POINT and a TEXT
  label on `COGO Points`, parcels as closed polylines on `Parcels`,
  superlines as 3D polylines on `Feature Lines`, alignments as polylines
  with arcs on `Alignments`, and, when ticked in the save panel, surfaces as
  3D faces on `Surface-<name>`.

Text outside Windows Latin is written as `\U+XXXX`, which AutoCAD reads (and
both importers here now read back); characters AutoCAD refuses in a layer or
block name become underscores. Not written: Civil 3D objects as such (a
surface or an alignment arrives as lines, not as an object Civil 3D can edit:
use LandXML for that), profiles, corridors and pipe networks, external
references, PDF underlays, point clouds, plan sheets (the file has an empty
Layout1), text styles other than Standard, hatches and dimensions. The
drawing's own file stays `.civil`: Save does not write DWG, and exporting a
drawing that was opened from a DWG writes what the import kept, not the
original file.

`IO/DWGSchema.swift` describes each record (the header variables and every
kind of object) as a list of typed fields that both reads the record and
writes it; `IO/DWGWriter.swift` builds the objects every drawing has (the ten
tables, the named-object dictionaries, layer 0, the Standard text and
dimension styles, model and paper space with their layouts), the drawing's
own layers, blocks and entities, the object map, both file headers, and every
checksum. How it was checked:

- **Against real drawings, before writing any.** `civilstudio dwg-check
  <file.dwg>` reads each record of a real drawing with its description, which
  must use the record up exactly and write the same bits back. On the 24
  AutoCAD 2000 drawings on hand that is the header variables and 35,721
  objects of 28 kinds with no difference, and 117,347 object checksums
  reproduced; the entity descriptions were then run over the 35 drawings in
  2004 to 2018 format as well (246,156 lines, polylines, inserts, text,
  points, arcs, circles, faces and vertices, all bit for bit), since the
  AutoCAD 2000 samples hold few kinds of entity. The same drawings settled
  the details the samples could not: a table's record count is a long (seen
  on drawings with 259 to 310,280 records), a block record lists its inserts
  as soft pointers, and text carries a closing zero byte in the 2004 and
  later formats but not in the 2000 one.
- **On what it writes.** `dwg-check` on an exported file must find every
  object exact and every checksum right, and `dwg-compare <a> <b>` compares
  two drawings entity by entity. Each of the 59 readable real drawings was
  read, written as a DWG and read again. All 59 came back with the same
  layers, blocks and entities (142,927 in model space and 5,875 block
  definitions), each compared to twelve significant figures; the only
  differences anywhere are the last digits of 31 arc angles in two drawings
  (the reader takes angles through degrees, which can move the sixteenth
  digit) and the sign of a zero bulge. That comparison also found a fault in
  the reader, now fixed: see anonymous blocks under DWG import.
- `DWGWriterTests` covers the bit writer against the reader, the checksum,
  a round trip of a drawing with one of everything (coordinates must come
  back exactly), the civil objects against the DXF export, the file's
  structure, awkward names and text, and a drawing large enough to span
  several runs of the object map.

**Not checked: an exported DWG has not been opened in AutoCAD or Civil 3D**,
because neither runs on this Mac. Everything above shows the file is built
the way real ones are and reads back whole here; it does not prove AutoCAD
accepts it. If AutoCAD reports a problem, `RECOVER` usually opens such a
file, and the DXF export remains the fallback.

`docs/scripts/dwg-export-demo.txt` draws a block with an attribute, inserts
it, adds layers, a polyline with an arc, a circle, an arc, a construction
line and text, and exports the lot with `-EXPORTDWG`; the second picture is
that file opened again with File ▸ Open.

![Export to DWG](docs/screenshots/dwg-export.png)
![The exported DWG opened again](docs/screenshots/dwg-export-reopened.png)

## DXF import

Insert ▸ DWG / DXF (or `civilstudio import-dxf`) reads ASCII DXF with any line
endings and code page, and binary DXF, from R12 through AutoCAD 2018
(AC1032). Block definitions are expanded through INSERT (nested, arrayed,
scaled, rotated, mirrored), dimensions through their anonymous blocks, hatch
boundaries become polylines, SOLID/3DFACE become closed polylines and 3DFACE
meshes also become a surface per layer; TEXT, MTEXT and ATTRIB become text,
SPLINE and ELLIPSE are approximated, and paper-space entities are skipped.
MULTILEADER, IMAGE, WIPEOUT and other annotation objects are reported as
skipped. Verified on a dozen real AutoCAD 2007–2018 drawings, including a
70,000-entity site plan (under a second in a Release build).

## Appearance

View ▸ Appearance (or the View menu) switches the window chrome between
System, Light and Dark, and the model-space background between Dark, Light
and Follow appearance. On a light background ACI colour 7 draws black and
the pure yellow/cyan are darkened, as AutoCAD does. The choice is remembered
in user defaults and applied again when the app launches; the theme a
headless capture forces with `CIVILSTUDIO_SNAPSHOT_THEME` is never saved.

## Dialogs are windows

Every dialog (Hardscape, Layer Properties, the catalogs, Plan Sheets, the reports, all sixty of them) opens
as a window of its own over the drawing, not as a sheet fixed to the top of it. It is dragged by its title
bar, the drawing behind it is not dimmed and stays in use, and several can be open at once: the Hardscape
dialog and a report side by side, or Layer Properties left up while drawing.

- **Keyboard.** A dialog takes the keyboard when it opens or is clicked: Return is its default button,
  Escape its Cancel (or closes a dialog that has none). A click in the drawing hands the keyboard back, so
  typing goes to the command line again with the dialog still up.
- **The same dialog twice.** Opening a dialog that is already open brings it forward with what was typed
  in it kept. Two of a kind on different objects (the properties of two surfaces) are two windows.
- **Where it goes.** The middle of the drawing's window the first time, stepped off any dialog already
  there, then wherever it was last left (for the session). It follows the drawing's window when that
  moves, and its top left corner stays put when the dialog grows or shrinks.
- **A drawing changed underneath.** Five dialogs edit a copy and write the whole of it back (Hardscape,
  the Formwork and Trench templates, Block Attribute Manager, Set Location). With the drawing in use
  behind them that copy can go stale, so on Save they compare what they loaded with what the drawing now
  holds and, when it differs, ask: **Overwrite**, **Reload** or Cancel. The others write each change as it
  is made and always show the drawing as it is.
- With several drawings open a dialog belongs to the window it was opened from, as do the floating point
  cloud panels (they used to attach to whichever window was in front).

`DialogPanelController` (`Views/Sheets/DialogPanels.swift`) replaces the one `.sheet(item:)`; the dialogs
themselves are unchanged apart from `@Environment(\.closeDialog)` in place of SwiftUI's dismiss, which
does nothing in a hosted panel. A dialog's window is as narrow as its layout allows and as tall as it then
wants to be, which is what a sheet was (`DialogSizer`). Headless: `CIVILSTUDIO_SNAPSHOT_SHEET=name` still
captures one dialog alone; `CIVILSTUDIO_SNAPSHOT_DIALOGS=a,b` and the script lines `@dialog name`,
`@closedialog kind`, `@key kind,return|escape`, `@press kind,Title` (a button of a question) and
`@dialogs` drive dialogs over a live drawing. Checked that way: two dialogs open while a line is drawn
from the command line and a hardscape picked in the plan; the Hardscape dialog asked Overwrite / Reload
after its hardscape was changed underneath, and Reload showed the change; every dialog name opens at the
size it had as a sheet. Not checkable headless, where no window has the keyboard: that a click in the
drawing takes the keyboard back, and whether the app's menus stay enabled while a dialog has it.

## Installer

`scripts/build-installer.sh` builds a Release copy, signs it (ad-hoc unless
`SIGN_IDENTITY` names a Developer ID), and writes `dist/Civil Studio Desktop
<version>.dmg` (drag to Applications) and `dist/Civil Studio Desktop
<version>.pkg`. An ad-hoc signed build runs on the Mac that built it; on
another Mac, right-click the app and choose Open the first time. The app icon
comes from `docs/branding/logo.webp` via `scripts/make-icon.swift`, which
renders the macOS tile and writes `App/CivilStudioDesktop/Resources/AppIcon.icns`.

## The `.civil` drawing format

Drawings are saved as **`.civil`** files: Civil Studio's own binary container
(`Packages/CivilCore/Sources/CivilCore/IO/ProjectCodec.swift`), registered as
the `com.civilstudio.drawing` type with its own Finder document icon. A file
is a 16-byte header (`CIVL` magic, container major/minor version, flags,
header CRC-32) followed by typed chunks in the PNG/RIFF style, each with its
own CRC-32:

| chunk | contents |
|---|---|
| `META` | small plain JSON summary: name, unit, format version, object counts, save date, application, coordinate system, so the CLI or a future Quick Look plug-in can describe a drawing without inflating it |
| `PROJ` | the project (the same `Project` schema as before, `formatVersion` 4) LZFSE-compressed; the first byte names the compression (none / LZFSE / zlib) |
| `END ` | terminator carrying the CRC-32 of the uncompressed project |

Readers reject a newer container *major* version with a clear message, skip
chunks they do not know (so minor versions can add thumbnails, previews or
attachments), and report damage by chunk. `ProjectCodec.decode` sniffs the
magic, so the older plain-JSON **`.civilstudio`** files still open; they are
saved back as JSON until you Save As… `.civil`, and `civilstudio convert
file.civilstudio` converts one from the command line (`--json` goes the other
way for debugging). Typical drawings shrink to roughly a third of the JSON.

## Headless CLI

`Packages/CivilCore` also builds a `civilstudio` command (the Civil Studio
equivalent of `accoreconsole`):

```bash
cd Packages/CivilCore && swift build -c release --product civilstudio
```

```bash
Packages/CivilCore/.build/release/civilstudio import "EG Surface and Alignment.xml" -o demo.civil --imperial
```

```bash
Packages/CivilCore/.build/release/civilstudio import points.txt --surface EG -o demo.civil
```

```bash
Packages/CivilCore/.build/release/civilstudio info demo.civil
Packages/CivilCore/.build/release/civilstudio convert old.civilstudio -o demo.civil
```

```bash
Packages/CivilCore/.build/release/civilstudio build-sample demo.civil -o design.civil
```

`build-sample` adds a Basic Road assembly, a corridor, four parcels, a graded
building pad and a storm network (plus a few plain entities) to a drawing that
has a surface and an alignment; `info` then prints corridor and grading
volumes, pipe runs and structures and the entity/layer counts. `export-dxf <in>
-o out.dxf [--surfaces]` and `import-dxf <in.dxf> [-o out.civil]` convert
to and from DXF, and `export-dwg <in> -o out.dwg [--surfaces]` and `import-dwg`
to and from DWG (`dwg-info`, `dwg-read`, `dwg-check` and `dwg-compare` inspect
drawings); `mcp [--file drawing.civil]` is the Agent Connector over standard input and
output; `import-ifc <in.ifc> [-o out]` and `export-ifc <in> -o out.ifc [--position drawing|map|local] [--units drawing|metres]`
do the same for pipe networks.

## Surfaces, survey points and the Design and Survey tabs

Create Surface (Home, Design or Survey ▸ Surfaces, `CREATESURFACE`) builds a
TIN from a **definition** you assemble in the dialog: any point groups, the
selected COGO points, superlines as **breaklines**, and selected drawing
lines/polylines (breaklines) or point entities. Breakline segments are
enforced as triangle edges (constrained Delaunay), so a swale or curb line
drawn as a superline shapes the surface instead of being bridged by the
triangles. The definition stays with the surface: Rebuild follows later edits,
the properties panel lists and removes items, and more data is added from the
context menus: right-click a superline (Add to Surface as Breakline, Create
Surface with this Breakline), a point group (Create Surface from Group, Add to
Surface), a surface (Add Selection to Surface) or a plan selection (Create
Surface from Selection, Add Selection to Surface).

The ribbon gains a **Design** tab with every creation tool (surfaces,
alignments and profiles, assemblies and corridors, parcels, superlines and
grading, pipe networks) and a **Survey** tab: Create Point (`CREATEPOINT`),
Bearing/Distance (`POINTBYBEARING`: base point, quadrant bearing or azimuth,
distance, description, elevation, repeating from each new point), Points from
Objects (`POINTSFROMENTITIES`), import/export, Create Point Group (name,
description wildcard, selected points), COGO Inverse (`COGOINVERSE`: bearing,
azimuth, horizontal and slope distance, ΔZ and grade), Measure/Distance/ID/Area,
and **Feature Codes**: the Description Keys editor (`DESCRIPTIONKEYS`), a
stock set of codes (GRND, EP, BC, TC, CL, TREE, MH, CB, WV, FH, PP, BLDG, FNC,
IP, CP) that set a point's layer, full description (`$*`, `$1`…) and point
group as points are created or imported, and Apply Keys (`APPLYDESCKEYS`) for
existing points. Points draw in their layer's colour and label with the full
description. The Civil menu lists the same commands.

### Point display

**Point Display** (Survey ▸ Points, the Civil menu, a point's properties,
`POINTDISPLAY`) sets how COGO points are drawn, as Civil 3D's point styles
and point label styles do (`Model/PointStyles.swift`):

- **Markers** tab: a point style is a marker, a size, a turn, a colour and a
  line weight. The marker is one of about fifty **standard survey markers**
  in five groups (basic shapes; control and boundary: control point,
  benchmark, traverse station, iron pin found and set, rebar and cap,
  monuments, hub and tack, nail, section corner; utilities: manholes, catch
  basin, curb inlet, cleanout, valves, hydrant, meter, poles, guy anchor,
  well; vegetation; site), or one of **your designs**: Import Design… brings
  PNG, JPEG, TIFF, PDF or SVG files into the drawing, and "Draw my design in
  this colour" gives one-colour artwork the point's colour. The size is in
  points on screen and paper (the same at every zoom, and on a plotted sheet)
  or in drawing units (a tree 14 ft across).
- **Labels** tab: a label style lists what the label says, in order (point
  number, name, elevation, description, raw description, northing, easting;
  each with text before and after and its decimals), one line each or all on
  one line, the text height (screen points or drawing units), bold, colour,
  which side of the marker it sits on and how far off, and whether labels
  are left out when zoomed far out. No Label is a style too.
- **Who uses a style**: All Points (the default), the selected points, or
  point groups. A point uses its own style if it has one, else its point
  group's (the group lowest in the Point Groups list wins, so `_All Points`
  at the top is the fallback), else the default. The pickers are also in a
  point's and a point group's properties, and a **description key** can give
  matching points a marker and label style as they are imported.
- **My Library** keeps styles with their designs on this Mac
  (`~/Library/Application Support/Civil Studio Desktop/PointStyles.json`) to
  add to other drawings.

Styles and designs are saved in the drawing; drawings from before look as
they did (a small cross with number, elevation and description). The plan
view, references and plotted sheets all draw points through
`PointMarkerRenderer`. From the command line: `-POINTSTYLE` (name, marker,
size, screen or drawing units, then Default / Selected points / Group),
`-POINTLABELSTYLE` (name, letters for what it shows, text height, side) and
`-POINTDESIGN path` (`docs/screenshots/point-display-markers.png`,
`point-display-labels.png`, `point-display-plan.png`;
`docs/scripts/point-display-demo.txt`; headless:
`CIVILSTUDIO_SNAPSHOT_SHEET=pointDisplay`, with
`CIVILSTUDIO_SNAPSHOT_POINTDISPLAY=labels` for the Labels tab). The 3D view
still draws points as dots.

### Point file formats

Import Points and **Export Points** each have a format picker
(`PointFormatPicker`): the standard formats (PNEZD, PENZD, PNEZ, PENZ, NEZ,
ENZ; comma or space delimited), then **My formats**, then **Custom…**.
Custom opens the format's settings in the dialog: the columns in order
(point number, northing, easting, elevation, description, point name, or
Skip for a column to ignore; click a column to change, move or remove it),
the delimiter (comma, space, tab, semicolon), header lines to skip on import,
and decimals and a header line on export. The preview follows every change.
A custom format can be used once as it is or kept with **Save Format**; saved
formats are edited and deleted from the picker and live on this Mac
(`~/Library/Application Support/Civil Studio Desktop/PointFileFormats.json`),
so every drawing has them. Import picks the format that reads the file best,
your own included; Export Points also chooses all points, the selected points
or a point group, shows how the file will start, and remembers the last
format. A missing elevation reads as 0, and text holding the delimiter is
quoted. From the command line: `-EXPORTPOINTS` and `-IMPORTPOINTS` (Format
names a format, then the path)
(`docs/screenshots/import-points-custom.png`, `export-points-custom.png`;
`docs/scripts/import-export-demo.txt`; headless:
`CIVILSTUDIO_SNAPSHOT_SHEET=exportIFC|exportPoints|importPoints`, with
`CIVILSTUDIO_SNAPSHOT_POINTS=file` for the import dialog and
`CIVILSTUDIO_SNAPSHOT_POINTFORMAT=custom` to open the custom settings).

A point file is read whatever it was saved as: UTF-8 with or without a
byte order mark, UTF-16 (a spreadsheet's "Unicode text"), Windows-1252 or
Mac Roman from older data collectors, with either kind of line ending. A
file in a cloud folder (iCloud Drive, Google Drive) is fetched first. What
the dialog previews is what is imported: the file is read once. A file that
cannot be read, is empty, or gives no points in the chosen format says so
in the dialog, and a failed import is reported on the command line too.

The Import Points dialog opens in the middle of the drawing's window and
wholly on the screen. It used not to: its table gives the window no size
to be measured by, so the dialog stayed where its empty window had been
put, its top left corner at the middle of the drawing, and with a small
window, or one to the side of the screen, its Import button was off the
screen. Dialogs like it are now placed by the size their window takes, a
dialog that has not been measured within a second is shown at a plain
size, and asking again for a dialog that is open but on no screen brings
it back over the drawing (`docs/scripts/import-points-dialog-demo.txt`:
`@importpoints path` stands in for picking the file in the file panel, and
`@dialogs` reports where the dialog is).

## Coordinate systems and background maps

Toolspace ▸ Settings ▸ Coordinate System ties the drawing to a catalog system:
every **NAD83 state plane zone** (SPCS83 definitions for all 50 states and
Puerto Rico; Alaska zone 1's oblique Mercator is the one omission) and **UTM**
zones 1–60 north and south. Pick a region and zone and the drawing's location
is set from the published parameters, the background map turns on, and for a
fresh drawing the drawing unit switches to the zone's unit (US survey or
international feet, or metres) so coordinates typed or imported land where they
should. The same catalog is the first mode of Set Location; the manual modes
remain for anything else. Set Location (Insert ▸ Location, View ▸ Background
Map, Civil ▸ Set Location) tells the drawing where it is: a **local** system (a drawing point with its
latitude/longitude and the drawing's north rotation, for site drawings in
assumed coordinates), **UTM** (zone and hemisphere), **Transverse Mercator** or
**Lambert Conformal Conic** with the zone's parameters (state plane zones; false
easting/northing in the drawing's unit, WGS84/NAD83). The plan view then streams
**Web Mercator tiles** under the drawing: Esri World Imagery, Esri Streets or
Topographic, OpenStreetMap, USGS Imagery or USGS Topo, at the zoom matching the
view scale, warped through the coordinate system, with an opacity slider,
attribution, and a disk cache in ~/Library/Caches. The location and map choice
save with the drawing.

## Multifunctional grips

Grips work like AutoCAD's: hover one to see its modes, drag for the default,
press ⌃ while dragging to switch, or right-click the grip for the menu. Line
and arc endpoints offer **Stretch** and **Lengthen** (the end moves along the
line's direction; the dynamic readout shows the new length and the change).
Polyline vertices offer Stretch Vertex, Add Vertex and Remove Vertex; the
new diamond grips at segment midpoints offer Stretch Segment, Add Vertex and
Convert to Arc (drag the midpoint to set the bulge) or Convert to Line.
Superlines and pipe runs get the same vertex and midpoint grips (Add Vertex
interpolates the elevation). Esc cancels a grip picked from the menu.

## Moving in height: snaps carry elevations (OSNAPZ)

An object snap gives a point its height as well as its place, in the plan view as in the 3D view, and
MOVE, COPY and ALIGN use it: between two points that each have a height, what is moved goes up or down by
the difference, so the point picked on it lands exactly on the point snapped to. Move a point cloud from
one of its points onto a point of another cloud, a COGO point or a superline vertex and it arrives at
that elevation; the command line says how far it went (`Lowered 105.0000 ft.`), and it is one undo step.

**The switch.** This is AutoCAD's `OSNAPZ`, and it works the same way. At 0, as AutoCAD starts, snaps
take the elevation of what they land on. At 1 ("Replace Z value with current elevation") snaps are flat,
as if everything were at elevation 0, and MOVE, COPY, ALIGN and grips stay in plan. **SNAP Z** in the
status bar is the switch (lit = snapping to elevations); it is also in the OSNAP menu beside it, in
Drafting Settings, and on the command line as `OSNAPZ`. It is kept from one session to the next.

**What a snap gives (OSNAPZ 0).** A point of a cloud, a COGO point, a vertex or the middle of a segment
of a superline or a pipe (its invert), a structure (its rim), and the elevation linework is drawn at:
a contour from a DWG at its elevation, and 0 for flat linework, parcels, alignments and PDF sheets. So a
graded superline moved by its vertex onto the corner of a flat traced line drops to 0, as it does in
Civil 3D; switch SNAP Z off for moves that should stay in plan. Anything picked on an object in the 3D
view has the height it is seen at. A point typed as `x,y,z` has that height whatever the switch says;
`@dx,dy,dz` as the second point says the rise outright, and a typed displacement (MOVE ▸ Displacement)
takes a third number the same way.

**What has no height.** A free pick in the plan view, and a spot in empty space in the 3D view. With
none on the second point the move stays in plan. With none on the first, the move is measured from the
one elevation the selection sits at, if it has one: a flat line picked anywhere and dropped on a cloud
point goes up to it, as does a level superline or a single COGO point. A selection with no single
elevation (a cloud, a sloping superline) needs its first point snapped on itself.

**Several things at one spot.** Where the first point lands on more than one thing in plan (a flat line
that ends on a COGO point), the one being moved says how high that spot is: the line moves from its own
0, not from the point's elevation. For the second point, the one that is not flat is taken.

**What goes up.** Plain entities (their elevation), COGO points, superlines (every vertex), pipe runs
(every invert), structures (rim, a sump set by hand, inverts set on ports) and point clouds (with their
crops and classification regions; the cloud stays level). A structure follows its pipe in plan as before
but is raised only when it is selected itself, since its rim is the ground's. Parcels, alignments,
xrefs and PDF sheets have no height and move in plan only; when part of a selection stays, the command
line says so.

**Grips.** A COGO point, a superline vertex, or an entity dragged whole by its Move grip takes the
elevation of what it is dropped on (`Elevation 109.0000 from the snap.`), with SNAP Z on. Pipe vertices
and structures keep theirs: an invert does not belong at the elevation of a ground shot it was dragged
across.

**Inquiry.** With SNAP Z on, ID gives the elevation of what it snapped to, and DIST between two snapped
points reports the true distance, the rise and the slope, in the plan view as it already did in 3D.

Not as AutoCAD: a free pick is not treated as being at elevation 0 (there, moving from a vertex at 100
to a free pick drops the object 100). STRETCH, ROTATE, SCALE and MIRROR stay in plan.
`docs/scripts/move-in-height-demo.txt` runs each case, both settings of the switch included, and logs
the heights after (`@heights`, `@cloudz`); `docs/screenshots/move-in-height.png` is a cloud moved by
typed points onto a COGO point, 105.79 ft up. `RaiseTests` covers the rise for each kind of object.

## Blocks

AutoCAD-style blocks (`Packages/CivilCore/Sources/CivilCore/Model/Block.swift`,
`Algorithms/BlockResolver.swift`): a **block definition** is named geometry
in its own coordinate space with a base point and attribute definitions; a
**block reference** is an ordinary entity (`EntityGeometry.insert`) with a
position, X/Y scale, rotation and attribute values, so MOVE/COPY/ROTATE/
SCALE/MIRROR/STRETCH/ERASE, grips, layers, undo and selection all apply to it
unchanged. References are resolved into world-space entities for drawing,
hit testing, object snaps (INSertion point and every piece), the 3D view and
EXPLODE; layer "0" and ByBlock colour/linetype inside a block follow the
reference, and a non-uniform scale tessellates circles and arcs as AutoCAD
does. Commands (CAD and Insert tabs ▸ Block panel, Draw ▸ Block menu):

| command | does |
|---|---|
| `BLOCK` / `-BLOCK` / `B` | name, base point, objects (noun-verb or ALL), then Retain / Convert to block / Delete the originals |
| `INSERT` / `I` | block name (or `File…` to insert another `.civil`/`.civilstudio`/`.dxf` as a block named after the file), insertion point, X scale (`XYZ` for separate X and Y), rotation, one prompt per attribute; the ribbon's **Insert** opens a gallery sheet with previews, scale/rotation and Explode-after-insert |
| `BEDIT` / `BE`, `BSAVE`, `BCLOSE` | the Block Editor: model space is stashed, the block's objects (base point at 0,0, attribute definitions as ATTDEF entities) are edited with the normal commands under a yellow banner and a contextual ribbon panel; BSAVE writes them back (every reference updates), BCLOSE asks to save; the drawing refuses to save while the editor is open |
| `ATTDEF` / `ATT` | tag, prompt, default, insertion, height, rotation, Invisible/Constant; BLOCK sweeps definitions into the block's attributes |
| `EATTEDIT` / `ATTEDIT` | edits one reference's values (also double-click a reference, or edit them in the Properties palette) |
| `BATTMAN` | Block Attribute Manager: add/rename/reorder/remove tags, then every reference is synced (ATTSYNC) |
| `EXPLODE` | a reference becomes its objects (attribute values become text) |
| `WBLOCK` / `W` | writes a block, or the selection, to its own `.civil` file |
| `PURGE` | drops unreferenced block definitions |

The Toolspace Prospector lists **Blocks** (insert count, context menu to
insert, edit, write, delete) and selecting one shows the definition's
preview and properties; the Properties palette edits a reference's block,
position, scales, rotation and attribute values. DXF keeps blocks on both
sides: `DXFReader` returns named blocks as definitions with their ATTDEFs and
turns INSERTs (arrays expanded per cell, ATTRIB values attached) into
references (`expandInserts: true` restores the old flattening), and
`DXFWriter` emits a BLOCKS section plus INSERT/ATTRIB/SEQEND. Drawing
format 5 adds `blocks`.

## External references (xrefs)

Insert ▸ Reference ▸ **Attach** (`XATTACH`) links another `.civil`,
`.civilstudio` or `.dxf` drawing into the current one the way AutoCAD xrefs
do (`Packages/CivilCore/Sources/CivilCore/Model/ExternalReference.swift`,
`Algorithms/XrefResolver.swift`, app-side `Document/XrefCache.swift`). The
host stores only the reference record: name, path (full, or relative to the
host's folder), Attach or Overlay, insertion point / scale / rotation,
layer, unloaded flag, clip boundary and per-layer on/frozen/colour
overrides (VISRETAIN). The referenced file is read from disk, converted to
the host's unit, placed, and drawn faded under the host content: entities
and blocks, COGO points, surfaces (contours), parcels, superlines,
alignments and pipe networks, all read-only and all snappable. Attached
references of the referenced drawing come along (overlays do not), with a
depth limit and a cycle guard. The reference is one selectable object:
MOVE/COPY/ROTATE/SCALE/MIRROR change its placement, ERASE detaches it, the
Properties palette edits its placement, path, layer visibility and clip.

| command | does |
|---|---|
| `XATTACH` / `ATTACH` | file panel, then the Attach sheet: name, Attach/Overlay, Full/Relative path, insertion point, scale and rotation typed or specified on screen |
| `XREF` / `EXTERNALREFERENCES` | the External References palette: status, type, size/date, saved and found paths; Reload, Reload All, Unload/Load, Detach, Bind (Bind or Insert), Open, Change Path, Make Relative/Absolute |
| `-XREF` | command-line ?/Attach/Overlay/Reload/Unload/Detach/Bind/Path |
| `XOPEN` | opens the referenced drawing in its own window; saving it there triggers the host's reload notice |
| `XCLIP` | New boundary (Rectangular / Polygonal / Select polyline), Delete, ON, OFF, Invert; the boundary is kept in reference space |
| `XBIND` | Bind: the reference becomes a block named after it, with layers and nested blocks renamed `Name$0$Layer`; Insert: merged as-is; civil objects are copied with unique names |
| `XFADECTL` | fade percentage (also View ▸ Reference Fade) |

Referenced files are watched: when one changes on disk (or when the window
becomes active and a modification date differs) the status bar shows
"n reference(s) changed — Reload", like AutoCAD's balloon. Drawing format 6
adds `xrefs`; DXF export skips references (bind first). The CLI's `info`
resolves and lists a drawing's references.

## PDF placement

Insert ▸ PDF ▸ **Place PDF** (`PDFATTACH`) places a PDF plan sheet under
the drawing the way Trimble Business Center does: pick the file, mark two
known points on the page in the Place PDF window (scroll to zoom, drag to
pan, click A then B), then either type the two matching drawing
coordinates or press Place and pick them in the plan view. The sheet is
scaled and rotated so the two points coincide (never skewed), drawn through
PDFKit at the zoom's resolution with its opacity, optional frame and
monochrome rendering (`Model/PdfUnderlay.swift`, app-side
`Document/PdfRenderCache.swift`). The host keeps only the file path (full
or relative), page, the two page points and the two drawing points, so a
sheet can be **re-placed** (Properties palette, Toolspace PDF Underlays
node, or the ribbon's Re-place) and the file stays linked. The underlay
selects by its frame, so geometry traced on top of it stays pickable; its
control-point grips refit the sheet and the centre grip moves it;
MOVE/ROTATE/SCALE carry the control points along; the frame corners and
control points are snappable. Drawing format 7 adds `pdfUnderlays`.

## Point clouds

Point Cloud ▸ **Attach** (also Insert ▸ Import) (`POINTCLOUDATTACH`) attaches a LAS, LAZ
or COPC survey/LiDAR/photogrammetry cloud the way Civil 3D's Point Cloud
panel does, without a separate ReCap step: the Attach Point Cloud sheet
shows the file's points, format, coordinate system and detected unit, and
indexes the file once into a **COPC** octree (`<name>.copc.laz` next to the
drawing). COPC is a standard LAZ 1.4 file whose chunks are octree nodes, so
the indexed file is also a lossless archive any GIS tool (QGIS, PDAL,
CloudCompare, LAStools) can read; a file that is already COPC is attached
in place. The drawing stores only a reference (`Model/PointCloud.swift`:
file path, unit, placement, style, crops; format 8), like an xref.

The indexer (`PointCloud/PointCloudIndexer.swift`) follows PotreeConverter
2.0: a counting grid, octree-aligned chunks of a few million points, local
octrees built in parallel with 10 000-point leaves and parents that keep
the point nearest each cell centre of a 128³ grid taken from their
children, then a merge of the chunk roots. Every point lives in exactly one
node; nothing is thinned away. LAZ compression comes from a vendored copy
of [laz-perf](https://github.com/hobuinc/laz-perf) (Apache-2.0,
`Packages/CivilCore/Sources/LazPerf`). A 70-million-point drone survey
indexes in about 8 s on an M-series Mac (`civilstudio pointcloud-index`
from the CLI does the same).

Rendering (`Render/PointCloudRenderer.swift`) is a Metal pass shared by
both views: each frame it walks the octree front to back by projected
size, stops at a **point budget** (Point Cloud Manager, 1–20 M points,
default 5 M), streams the missing nodes in the background from the
memory-mapped file, and shades with **Eye-Dome Lighting** so bare LiDAR
reads as relief. Points reach the GPU as the file's integer coordinates and
are placed relative to their node, so state-plane coordinates render
without jitter. In the 3D view the pass is composited into SceneKit's frame
with depth, so surfaces, pipes and the cloud occlude each other; the plan
view renders the visible window top-down into an image under the drawing.
Shaders compile at run time, so no Metal toolchain is needed to build.

Point Cloud Manager (`POINTCLOUDMANAGER`) lists clouds with status, unload/
reload, detach and the budget; **Style** (`POINTCLOUDSTYLE`) colours by scan
colour, intensity, elevation ramp, classification (ASPRS codes with Civil
3D-like colours, classes can be hidden) or a single colour, sets point size,
lighting and density (the Point Cloud Classes panel, or `-POINTCLOUDDENSITY`
on the command line); **Crop** (`POINTCLOUDCROP`)
applies rectangular, polygonal or circular boundaries (invert, on/off) and
**Uncrop** removes them. A cloud is one selectable object: it selects by its
nearest point, MOVE/ROTATE/SCALE change its placement, Node/Nearest snaps
pick cloud points, and LIST describes it. Units in the file's WKT (US
survey foot, foot, metre) convert to the drawing's unit automatically.

**Create Surface from Point Cloud** (`CREATESURFACEFROMPOINTCLOUD`, the
Point Cloud panel, Toolspace or the cloud's properties) builds a TIN the way
Civil 3D's command does, with the filtering Trimble Business Center adds:
the cloud is read at the detail a grid spacing needs (fast / normal / full
resolution) and binned into cells, keeping the lowest point or the point
nearest the cell centre; the surface uses ground-classified points
(ASPRS class 2), an **automatic ground filter** (a progressive morphological
filter, `PointCloud/PointCloudSampler.swift`: opening with windows growing
to the largest object size drops trees and buildings whose height above
the opened terrain exceeds a slope-dependent threshold), the lowest points,
or everything; long hull triangles are trimmed. The result is an ordinary
static surface with contours, profiles, sections and volumes. A 70 M-point
survey at a 3 ft grid gives a 64 000-vertex ground surface in about 13 s.

**Sections** through a cloud: with a sample line group selected, the
section view draws every cloud point inside a slab of adjustable thickness
around the sample line (scan colours), under the surface lines, so a
surface can be checked against the raw scan. **Elevation crops**
(`POINTCLOUDCROP` ▸ Elevation, editable in the properties palette) keep a
Z band, which with a plan crop makes Civil 3D's 3D crop box.

**Formats**: besides LAS/LAZ/COPC, Attach accepts **E57** (ASTM E2807: the
XML section, CompressedVector bit-packed fields, scaled integers, floats,
per-scan poses, colour and intensity limits, spherical coordinates and
invalid-state flags are handled; every scan goes into one cloud), **PLY**
(ASCII and binary, any x/y/z, colour, intensity and classification
properties) and **XYZ/PTS/CSV/TXT** text (space, comma, semicolon or tab
delimited, optional intensity and RGB, header lines skipped). They convert
to LAS 1.4 at 1 mm resolution (`PointCloud/PointCloudConverter.swift`) and
index from there; `civilstudio pointcloud-index` does the same.

**Extraction** (`PointCloud/PointCloudExtraction.swift`, Civil 3D's Extract
Edge/Corner/Center Line): each tool takes a pick on the cloud and a search
radius (Radius option, default 2 ft / 0.6 m) and fits planes by RANSAC to
the neighbourhood. **Extract Edge** (`POINTCLOUDEXTRACTEDGE`) draws the
intersection of the most perpendicular pair of the three dominant planes as
a superline (curb lines, building edges); **Extract Corner**
(`POINTCLOUDEXTRACTCORNER`) creates a COGO point where three planes meet;
**Extract Center Line** (`POINTCLOUDEXTRACTCENTERLINE`) fits a cylinder
(principal axis, circle fit, inlier refinement) to a pole or pipe and draws
its axis as a superline, reporting the diameter. **Points from Cloud**
(`POINTCLOUDCREATEPOINT`) makes COGO points at picked cloud points with the
cloud's elevation. Extracted superlines land in a "Point Cloud Features"
site. **Export** (`POINTCLOUDEXPORT`) writes a cloud, inside its crops, to
LAS, COPC or PNEZD text; **Classify Ground from a Surface**
(`POINTCLOUDCLASSIFYGROUND`) marks points within a tolerance of a ground
surface as class 2 in a new COPC file the cloud is switched to. It only
judges points over the surface: beyond the surface's edge every point keeps
its class. (It used to strike the file's ground off everywhere the surface
did not reach, so a surface over part of a site left ground "only in a small
area".)

**Auto Classify** (Point Cloud ▸ Ground ▸ Auto Classify, the button at the
top of the Classify panel, the cloud's Toolspace menu, `POINTCLOUDAUTOCLASSIFY`;
`-POINTCLOUDAUTOCLASSIFY` runs it with no dialog) classifies the whole cloud
with nothing set up first: no surface, no regions. It reads the file twice
(`CloudAutoClassifier`, in drawing space, so a cloud in metres in a foot
drawing is measured as it stands):

1. Every point is binned into a grid, about three point spacings to a cell
   (a third of a metre to two metres), keeping each cell's three lowest
   points, its highest and its count.
2. **Ground** is the progressive morphological filter on the lowest point per
   cell, after single low strays are set aside. Then the ground grows outward
   from what the filter kept into every cell that can be walked onto without
   a step (the filter is hard on banks and crests; a wall or a car is a
   step), and the ground at each cell's centre is fitted through the lowest
   points round it where they actually are (the lowest point of a cell on a
   slope is at its downhill edge).
3. **Buildings** are cells well above the ground whose points lie in a thin
   layer (a roof is a surface, a tree is a volume) and whose tops fit a plane
   with their neighbours', joined into patches of at least 10 m². What stands
   under a roof patch, and in the ring of cells round it, is building too.
   That is a building seen from the air. A scanner on the ground sees walls,
   and the undersides of overhangs and canopies with the ground in plain
   sight beneath them, which the roof rule turns away (it wants nothing seen
   under a roof). So the file is read once more for what stands above the
   ground now known, and each cell's points higher than low vegetation are
   tallied: their spread in plan, their top, and which half-metre levels hold
   any. A **wall** is tall, has points at half its levels or more (windows
   leave gaps), and is thin in plan with its neighbours (0.12 m across, and
   two and a half times as long). A **slab** has its points above 2.5 m in
   layers no more than two levels thick, and a top on a plane with the slab
   cells round it. Walls and slabs that join into something of a building's
   size (10 m², or a wall 4 m long) are building, and so is a clump of tall
   cells that building mostly closes in (where a wall and a slab share a
   cell). A tree is thick both ways; the far side of a crown, a thin shell
   when seen from one side, is lumpy, not flat. Under a slab only the slab is
   building: a car parked beneath an overhang is not.
4. Each point then gets its class by its height above the ground: **Ground**
   (2) within 0.15 m; **Low noise** (7) more than half a metre below;
   **Building** (6) under a roof; **High noise** (18) for lone points far
   above; else **Low / Medium / High vegetation** (3 / 4 / 5) up to 0.5 m,
   2 m and beyond.

Classes ticked in the dialog, and the drawing's own classes (64 and up), are
left as they are. Classification regions drawn by hand are applied on top of
the result and become part of the file. The result is a new
`<name>-classified.copc.laz` beside the cloud's file; the cloud is switched to
it and coloured by classification as one step to undo, and the command line
reports the count per class and how much of the cloud has ground under it.
The heights and sizes are in the dialog under *Heights and sizes*.

It works by rules, not by a trained model. Ground and tall vegetation are
dependable. Buildings are found by their shape, so a roof under trees,
vehicles, low walls and fences (under 2.5 m), wires and water come out as
vegetation of their height, as may a part of a building that is cluttered or
thinly scanned; and anything larger across than the limit (30 m by default)
stays on the ground. On a real scan of a building taken from the ground
(2.2 million points) the first version called the walls and overhangs high
vegetation and found 1.7 % of the points to be building; with the wall and
slab rules it is 20.5 %, the two trees stay trees, and it takes 2.6 s. On a synthetic 2.1 million point site (rolling ground, 39 trees,
six buildings two of them gabled, 45 stray points) it classed 99 % of the
roof points Building, all the ground Ground and every high stray High noise,
in 14 s (`docs/scripts/pointcloud-auto-classify-demo.txt`,
`docs/screenshots/pointcloud-auto-classify.png`, `-dialog.png`).
`civilstudio pointcloud-classify <file>` does the same on a file by itself
and prints the counts, and `civilstudio pointcloud-picture <file> -o out.png
--color class` draws the result from above (the picture `render_point_cloud`
gives an agent). `CloudAutoClassifierTests` (10): terrain with trees, a
pitched roof and strays; the same in feet; a metre cloud placed in a foot
drawing; a 1 in 3 bank; kept classes; hand regions on top; a building
scanned from the ground (a wall with windows, an overhang with a car under
it, a tree seen from one side).

### Registration: moving a cloud into place

A cloud's place in the drawing is its plan placement (insertion point, scale,
rotation) and, once it has been registered, an **attitude**: a rotation in
space and a shift, applied in drawing units (`PointCloud.attitude`, a
`Transform3D`; none for a cloud that was never registered, so old drawings and
MOVE / ROTATE / SCALE are as they were). Everything that asks where a point
is goes through it: drawing in plan and 3D (the renderer takes one 3 × 3),
picking, snapping, sections and quick profiles, crops, Auto Classify, Export.
A cloud that is moved, by registration or by MOVE and ROTATE, takes its crops
and classification regions with it (they used to stay behind). **Export** has
*As it stands in the drawing*, which writes the points where the drawing has
them (unit, placement and registration applied), on by default for a
registered cloud. Create Surface reads the file's own columns of points, so
for a cloud that registration has leaned it asks for that export first.

**Register by Points** (Point Cloud ▸ Register, the Point Cloud menu,
`POINTCLOUDREGISTER`, `PCREGISTER`): pick a point of the cloud, then where it
should be, pair after pair, and Return. The cloud point is any point of the
cloud, picked in the plan view (its elevation is the cloud's there) or the 3D
view; the target is any point of the model, with object snaps. A target
picked in the 3D view carries its elevation; one picked in plan or typed asks
for it (Return: no vertical change from that pair).

- **One pair** shifts the cloud.
- **Two pairs** shift it, turn it about the vertical and raise or lower it.
  Two points cannot fix a lean (the cloud could still roll about the line
  between them), so it stays as level as it was.
- **Three or more**, not in a line, also lean it: the full rigid fit in space
  by least squares (Horn's method, `RigidFit`). *Level* in the prompt keeps it
  to a shift, a turn and a rise whatever the number of pairs.

Each pair is drawn in both views, numbered, with a line from the cloud point
to its target; the command line gives each pair's miss and the RMS before the
cloud moves, and what the move was after (so far east, north and up, turned
and leaned by how much). *Undo* takes back the last pair; the whole
registration is one step to undo.

**Cloud to Cloud** (Point Cloud ▸ Register, `POINTCLOUDFIT`, `PCFIT`, the
cloud's Toolspace menu) fits one cloud to another it overlaps with no points
picked: iterative closest point, each sampled point of the moving cloud
matched to the plane of the other cloud's points near it (`CloudICP`), the
worst fifth of the matches left out each round, the reach shrinking as the
clouds close. The dialog asks which cloud moves, which it is fitted to, how
far apart they are now, and *Keep level*; **Fit** shows the gap before and
after (RMS), how many points matched and the move it found, and **Apply**
makes it (one undo step; it refuses if the cloud has been moved since the
fit). The clouds have to be roughly together first, by Register by Points or
MOVE: it says so when too few points match. Only the points each cloud shows
are used, so with both showing ground only it fits ground to ground.

Checked on two samplings of one 100 × 70 m site (350,000 points each): one
knocked 0.6 m off, turned 0.5° and leaned 0.3° came back to 0.600 m, 0.5005°
and 0.3000° in 16 rounds, 9 s. `RegistrationTests` (7): three exact pairs and
many noisy ones recover a known move; one pair and two; keep level, and pairs
in a line; the eigen solver behind the fit; cloud to cloud closes a known
gap, with and without leaning, and is refused when the clouds are apart.
`CloudPlacementTests` (3): a registered cloud to the drawing and back, and
crops and regions going with their cloud.
`docs/scripts/pointcloud-register-demo.txt`,
`docs/screenshots/pointcloud-register-points.png`,
`pointcloud-cloud-to-cloud-dialog.png`.

### Crop boxes

A **crop box** is an object of the drawing, and it crops **every point cloud** in it: several scans of one
site are cut by the same box. Only what is inside draws, and only that is exported, surfaced, sectioned,
classified or fitted. **Crop Box** (Point Cloud ▸ Crop, `POINTCLOUDCROPBOX`, `CROPBOX`) makes one round the
clouds (the selected ones, else all that show), or round a window dragged in plan.

- **Several boxes** narrow it down: what shows is what is inside every box that keeps its inside, less
  what is inside an **inverted** one. A second box trims what the first left; an inverted box cuts a hole.
- **Selecting one.** A crop box shows as a thin orange outline in the plan view and a wire box in the 3D
  view (dashed when inverted, faint when switched off). Click the outline and the box is selected: its
  grips come out and Properties is the box's own, with its name, *On*, *Invert*, its middle, bottom, top,
  length, width and turn to type over, and *Fit*, *Delete*, *Done*. Only the outline picks, so the clouds
  inside are still clicked as before. Selecting anything else, a click on empty space, or Escape lets
  the box go.
- **Delete** (or Backspace) with a box selected deletes it. So do *Delete* in its Properties and `CROPBOX` ▸ *Delete*.
- **Grips, plan view**: a grip on each side and each corner resizes it with the opposite side or corner
  held; the grip in the middle moves it; the round grip off one side turns it about its middle.
  **3D view**: the same, plus a grip on the top and one on the bottom. The clouds redraw while a grip is
  dragged; letting go is one step to undo.
- **View ▸ Crop Boxes** (the menu bar's View menu, the View tab's Display panel, `CROPBOXDISPLAY`) shows
  or hides the outlines. Hidden, the boxes still crop; nothing of them is drawn or picked.
- **Prospector**: Point Clouds ▸ Crop Boxes lists them. A click selects one; its eye switches it off
  and on (off, it stays in the drawing and crops nothing).

The box stands upright (it turns about the vertical, it does not lean), and it stays where it is in the
drawing when a cloud is moved or registered.

**Boundaries crop every cloud too.** `POINTCLOUDCROP` (a rectangle, polygon or circle in plan, or elevation
limits) no longer asks which cloud: the boundary is the drawing's and crops all of them, with the boxes.
*Invert* and *ON* / *OFF* in that command, and `POINTCLOUDUNCROP` (*Last*, *All*), work on the drawing's
boundaries; crop boxes are left alone by Uncrop and deleted as boxes. Only a **piece selected out of one
cloud** (Select Points ▸ Delete, Keep or Split) is that cloud's own. A drawing saved when a box or a
boundary belonged to one cloud opens with it as the drawing's, cropping them all.

**Point Cloud Crops** (Prospector ▸ Point Clouds ▸ Crops ▸ *Manage Crops…*, Point Cloud ▸ Crop ▸ *Crops*,
`POINTCLOUDCROPS`) is every crop in one small dialog that floats beside the drawing: each box, boundary
and selected piece with a **switch** (off, it stays and crops nothing), **Invert**, *Select* for a box, and
a bin. Below: *Crop Box*, *New Boundary* (Rectangular, Polygonal, Circular, Elevation Limits), *Show crop
boxes*, *All On*, *All Off*, *Uncrop Last* and *Uncrop All* (every box, boundary and piece, one step to
undo). The Prospector's Crops branch lists the same boxes and boundaries with an eye each.

![Point Cloud Crops](docs/screenshots/pointcloud-crops-dialog.png)

Underneath, `Project.drawingCrops` is the list (`cropBoxes` and `cropBoundaries` are its two kinds) and
`Project.syncCropBoxes()` puts a copy of each crop that is on onto every cloud after each change (marked `ofDrawing`, so it is not taken for the cloud's own), and the
renderer, picking, sections, surfaces and export read the clouds as before. `CropBoxTests` (4): what a turned box holds, each grip's arithmetic, a box surviving a
save; `RaiseTests`: two boxes showing what is in both, an inverted one, one switched off, a moved cloud, a
deleted box, an older drawing.
Headless: `@cropgrip plan,grip,x,y`, `@cropgrip 3d,grip,dx,dy`, `@cropcount` (points showing in each
cloud), `@croppick plan[,n]` and `@croppick 3d[,n]` (a click on the n-th idle box's outline),
`@presskey delete` (`docs/scripts/pointcloud-crop-box-demo.txt`, `pointcloud-crop-box-select-demo.txt`,
`pointcloud-crops-demo.txt` for boundaries across two clouds and the dialog;
`docs/screenshots/pointcloud-crop-box-select.png` is one box across two clouds, selected, with its
Properties).

### Drape to Cloud: linework at the cloud's elevations

**Drape to Cloud** (Point Cloud ▸ Extract, the Point Cloud menu,
`POINTCLOUDDRAPE`, `PCDRAPE`) gives lines, arcs, polylines and superlines
their elevations from a cloud. Each keeps its place in plan and gets a vertex
at its own vertices and at a spacing between them, each at the elevation read
from the cloud's points within the search distance of it:

| Read the cloud by | The elevation is | For |
| --- | --- | --- |
| **Ground class** | the middle of the points classed Ground | ground under trees, cars and buildings (after Auto Classify) |
| **Lowest** | the low edge of the points (the 5th in 100 from the bottom, so one stray does not decide it) | ground under grass and brush, a flow line |
| **Median** | the middle of all the points | a clean hard surface |
| **Highest** | the high edge of the points | the top of a curb, a wall, a roof edge |

Where there are no points to read (no ground under a building, a gap in the
scan) the line runs straight between the nearest places that have them, and
the command line says how many vertices that was and how long the longest
such stretch is. A weed tolerance drops the vertices the line passes within
that of anyway, keeping the line's own.

A line, arc or polyline has one elevation, so it is draped as a new
**superline** in the "Point Cloud Features" site (the original stays, or is
erased, as ticked); a superline is updated where it is, or copied. The points
are read from the whole file, not from what happens to be loaded for the
screen, and only those the cloud shows, so crops and the class filter count.
A registered (leaned) cloud is read where it stands.

The dialog is a window beside the drawing that works on whatever is selected:
select a line, press **Drape**, select the next. Its search distance starts
at 0.5 ft (0.15 m), or one and a half point spacings for a sparser cloud.
`-POINTCLOUDDRAPE` asks the same four things on the command line. On the
synthetic site a polyline across a 32 m building came out on the ground
either side and straight underneath by Ground class (14 vertices with no
ground near, longest stretch 30 m) and 10.5 m up on the roof by Highest
(`docs/scripts/pointcloud-drape-demo.txt`,
`docs/screenshots/pointcloud-drape.png`, `pointcloud-drape-dialog.png`).
`CloudDrapeTests` (2): each rule on rolling ground with brush and a building;
bends, a closed line, weeding within its tolerance, a line half off the
cloud, one nowhere near it.

Two faults this turned up are fixed. The number fields of the Properties
palette wrote the number they *showed* back into the drawing whenever the
value changed underneath them, or a field was clicked through: a superline
whose vertices were replaced had them rounded to the two or three decimals on
show, as an extra undo step. A field now changes a value only when something
is typed in it. And undoing the making of a superline while it was selected
crashed the palette.

**Filtering by class** (Civil 3D filters a cloud by classification): the
Point Cloud ▸ Display panel's **Show All / Ground Only / Non-ground** buttons,
the right-click Point Cloud submenu, the Toolspace node, the properties
panel's *Show* picker, the Point Cloud Classes panel and, on the command
line, `-POINTCLOUDFILTER` (All / Ground / Nonground / Show classes / Hide
classes / List) set which classes a cloud draws; the style
sheet's class table is the custom set. Ground is ASPRS class 2, so after
Classify Ground the three buttons show everything, the terrain or the
left-overs (trees, buildings, cars). The filter is honoured everywhere the
cloud is read: plan and 3D rendering, node snaps, section views, quick
profiles, extraction picks, and (as an option) export.

**Classify** (`POINTCLOUDCLASSIFY`, Point Cloud ▸ Ground) opens the
**Classify Point Cloud** panel, which floats over the drawing so the views
stay in reach: pick a class (or add one), then what gets it: the selected
points, a polygon or a rectangle drawn in the plan view (the tool stays on
for more regions), the cloud's crops or the whole cloud, optionally only
points now of one class and only between two elevations. Under Automatic are
the classifiers that work out a class themselves (Ground, from a Surface is
the first; `CloudClassifier.all` is the list a new one is added to), and
below that the regions made so far, each with an enable switch and delete.
`-POINTCLOUDCLASSIFY` is the earlier command-line version. A region
(ReCap's classify-selection) assigns
a class to the points inside a drawn polygon or rectangle, the current crops,
or an elevation band: Ground, Building, Vegetation, Water, Road, Noise,
Unclassified or any code, optionally only for points of one class
(*From class*) or within Z limits. Regions are stored on the cloud and
applied over the file's classes when the cloud is drawn (a mask texture in
the Metal pass), sampled, sectioned, surfaced or exported, so the 600 MB
file is never rewritten; later regions win where they overlap, and the
properties panel lists them with their class, an enable toggle and delete.
Export and Classify Ground bake the regions into the new file (Classify
Ground then clears them, since the file now carries the classes).
Regions apply in the order they were made, each to the class the one before
left: "only points that are now Unclassified" looks at the class a point has
at that moment, not at what the file said, so a second region no longer
undoes the first. On screen up to 32 regions are evaluated in that same order
(as volumes in the Metal pass); beyond that polygon regions go through the
index mask, where a texel holds only the last region over it.

**Selecting pieces of a cloud** (`POINTCLOUDSELECT` / `PCSELECT`, Point
Cloud ▸ Select Points, the right-click Select Points…; ReCap's window and
fence selection, which Civil 3D lacks). In the plan view drag a window or
click the corners of a polygon (Return, double-click or right-click finishes,
Backspace undoes a corner); in the 3D model view do the same on screen, and
the selection is everything the eye sees through the shape, a pyramid that
reaches through the cloud. Each shape adds to the selection, ⇧ (or the
Remove option) takes away, Clear starts over, and the selected points draw
tinted blue in both views with their plan outlines dashed orange. The tool
stays running after every action, so you can keep windowing and deleting
(the Delete key deletes the selected points while it runs; Delete, Keep,
Layer, Split and classiFy are its options too) until Return or Escape leaves
it. The selection is a `PointCloudVolume`: convex pieces of half-spaces (vertical
prisms, optionally between two elevations, or view pyramids; concave shapes
are split into triangles) that the Metal pass tests per point, so even a
70-million-point cloud answers at once. The Selected Points panel then acts
on it: **Delete Points** (`POINTCLOUDDELETEPOINTS`, also the Delete key when
nothing else is selected) and **Keep Only** (`POINTCLOUDKEEPPOINTS`) add a
volume crop to each touched cloud, so Uncrop or the properties panel brings
the points back; **To Layer** (`POINTCLOUDPOINTSTOLAYER`) and **Split to
Cloud** (`POINTCLOUDSPLITPOINTS`) make a new point cloud over the same file
that keeps only the piece, on the layer you name or with the name you give,
while the original loses it, so the piece can be styled, hidden by layer,
exported or detached on its own; **Classify** (`POINTCLOUDCLASSIFYSELECTION`)
adds a volume classification region. The log counts the loaded points inside
the selection as it grows (`docs/screenshots/pointcloud-select-plan.png`,
`pointcloud-select-3d.png`, `pointcloud-select-actions.png`;
`docs/scripts/pointcloud-select-plan-demo.txt`, `pointcloud-select-3d-demo.txt`,
`pointcloud-select-stay-demo.txt`).

**Point Cloud Classes panel** (`POINTCLOUDCLASSES`; Point Cloud ▸ Display ▸
Classes… and Density, `POINTCLOUDFILTER` and `POINTCLOUDDENSITY` open it too;
the classification layers of Trimble RealWorks). A floating panel that stays
over the drawing and can be dragged anywhere, so you select points in the
plan or 3D view while it is open; it only takes the keyboard when you click
one of its text fields, so Delete, Return and Escape keep reaching the
selection tool. It sets, for one cloud or all of them, the colour mode, the
density and the point size, and lists the classes in use (the drawing's own
first, then those found in the file or given points; *All classes* lists
every standard class). Each row has an eye to show or hide the class
(⌥-click shows only that class), a colour chip, and a ⊕ button that adds the
selected points to the class. **New class** creates a class of your own (a LAS
user code from 64 with a name and colour, stored in the drawing and shared by
every cloud; `POINTCLOUDNEWCLASS` on the command line), and *From Selection*
creates it and puts the selected points in it in one step. User classes
filter, colour, section and export exactly like the ASPRS ones; right-click
renames or deletes them. The Selected Points box starts a window or polygon
selection, clears it or deletes the points, and Regions lists every region
made, with an enable toggle and a delete button
(`docs/screenshots/pointcloud-classes-panel.png`,
`pointcloud-classes-panel-3d.png`; `docs/scripts/pointcloud-classes-demo.txt`
with `CIVILSTUDIO_SNAPSHOT_PANEL=pointCloudClasses`).

**Draw order** (`DRAWORDER` / `DR`, Modify ▸ Bring to Front / Send to Back,
the right-click Draw Order submenu): Front, Back, Above objects and Under
objects. Drawing entities reorder within the entity list, as in AutoCAD;
PDF sheets, point clouds and external references carry a `drawOrder`
among the underlays, so a sheet can sit over a cloud (Bring to Front on the
PDF) or under it, while drawing entities always draw over the underlays.

**Object isolation** (`HIDEOBJECTS`, `ISOLATEOBJECTS`, `UNISOLATEOBJECTS`;
Modify ▸ Hide / Isolate / End Isolation and the right-click **Isolate**
submenu, as in AutoCAD): hidden objects (entities, points, parcels,
superlines, alignments, pipes, structures, PDF sheets, point clouds,
references) are not drawn in plan or 3D and cannot be picked, windowed or
selected with ALL until End Object Isolation; the status bar shows an
orange *n hidden* lightbulb that ends the isolation when clicked. Like
AutoCAD's default `OBJECTISOLATIONMODE` 0, the hidden set is kept for the
session, not saved in the drawing.

**Quick Profile** (`CREATEQUICKPROFILE` / `QP`, Home ▸ Quick Profile, Civil ▸
Quick Profile, the Point Cloud panel, right-click): draw a line (any number of
points) across the site, or *Select object* to use a line, polyline, arc,
superline, alignment or parcel, and the profile view shows every surface along
it as a line and every loaded cloud's points in a slab (*Thickness* option,
default the section slab thickness) coloured by scan colour or class, with
stations from 0+00 at the first point. Moving the mouse over the profile shows
the station, each surface's elevation and the cloud's elevation range there,
and marks the station on the path in plan, which draws dashed with station
ticks. The quick profile is temporary (close it with the × in the profile
view's title bar), as in Civil 3D.

### Feature extraction

**Feature Extraction** (`POINTCLOUDEXTRACT`, Point Cloud ▸ Extract) is a
floating panel listing the extraction algorithms, each with a description
and its settings. Algorithms that start from a pick (Edge, Corner, Centre
Line of a Pipe or Pole) run at each click on the cloud, on the points within
the Radius, and stay on for more picks; those that work on an area (Flat
Surface Outline, which also reports slope and the way it falls; Spot
Elevations on a Grid, from the lowest, middle or any share of each cell's
elevations) run on the selected cloud points. Lines are kept as superlines
in the site Point Cloud Features and points as COGO points, and the panel
keeps a list of what each run found or why it found nothing.

The list is a catalog (`PointCloudFeatureCatalog.all` in
`PointCloud/PointCloudFeatures.swift`): an algorithm is a `FeatureAlgorithm`
with an id, name, summary, what it needs (`.pick` or `.selection`), its
`FeatureParameter`s (lengths default in feet and follow the drawing unit)
and a `run` closure from points to `ExtractedFeature`s and a message. Adding
one entry puts a new algorithm in the panel, with its settings, and makes it
runnable by name from `-POINTCLOUDEXTRACT`. The older one-purpose commands
(`POINTCLOUDEXTRACTEDGE` and the rest) are still there.

### FF/FL floor flatness report

**FF/FL Report** (`FLOORFLATNESS`, Reports ▸ Survey and Point Cloud ▸ Ground)
gives the floor flatness (FF) and floor levelness (FL) numbers of an area of
a scanned slab. New Report sets the name, the cloud, the floor class to
check against (Conventional 20/15, Moderately flat 25/20, Flat 35/25, Very
flat 45/35, Super flat 60/40, or typed values), how the sample lines run
(along and across the longest side, or at 45°), the distance between lines
(4 ft), the clearance from the edge (2 ft) and the reading radius; then the
dialog closes for a rectangle or polygon picked in the plan view and comes
back with the report: the composite FF and FL with pass or fail, the minimum
local values (three fifths of the specified ones), the lowest line, the area
and reading counts against the fewest E1155 asks for, warnings, every sample
line with its own numbers, and CSV to copy or save. Show in the Plan View
draws the area and its lines, coloured by how each does. Reports are kept in
the drawing (`Project.floorReports`).

The numbers are computed the way ASTM E1155 (inch-pound) sets out
(`Algorithms/FloorFlatness.swift`): elevations every 12 in. along each line;
q = the change in slope between successive 12 in. steps and z = the
elevation difference over 120 in.; FF = 4.57 / (3·Sq + |mean q|) and
FL = 12.5 / (3·Sz + |mean z|) in inches; lines combined two at a time
weighted by their reading counts. Each reading is the middle elevation of
the cloud points within the radius, leaving out anything more than a tenth
of a foot above the lowest, so furniture, walls and a ceiling over the floor
do not count. Scanner noise lowers the numbers (a clean 1/16 in. wave that
would score FF 59 reads about FF 52 with 0.3 mm noise), so this is a survey
check and not a certified test; the standard's text was not available to
check the constants against, which are the commonly published ones.
`-FLOORFLATNESS` takes two corners from the command line
(`docs/screenshots/floor-flatness-report.png`, `floor-flatness-plan.png`,
`pointcloud-classify-panel.png`, `pointcloud-feature-extraction.png`;
`docs/scripts/pointcloud-tools-demo.txt`; headless:
`CIVILSTUDIO_SNAPSHOT_PANEL=pointCloudClassify|pointCloudFeatures`,
`CIVILSTUDIO_SNAPSHOT_SHEET=floorFlatness`, and the script directives
`@classify code,x1,y1,x2,y2[,zmin,zmax]`, `@classifypick code[,polygon]` and
`@featurepick id`, which start the panels' own region and pick tools for the
corners or picks on the lines that follow).

## Pipe networks

Pipe networks work the way you draw them, not the way Civil 3D's structure-to-
structure layout does. A **pipe run** is a 3D polyline like a superline: `PIPERUN`
(Home ▸ Draw Pipe Run) picks vertices in plan like PLINE, each vertex gets its
invert from the reference surface minus the network's cover (or stays flat),
and the inverts are then edited in the Pipe Run Elevation Editor (the same
panorama as superlines: station, invert, grade ahead/back, insert/delete
elevation point, raise/lower, flatten, elevations from surface), with `QEE`,
`RAISELOWER`, `SETGRADE`, the properties panel or the vertex grips.
`INSERTNODE` adds a vertex on a run where you click; `PIPERUNFROMOBJECTS`
turns lines, polylines and superlines into runs.

What a run *is* comes from the **Pipe Catalog** (`PIPECATALOG`, Analyze ▸ Pipe
Networks, Toolspace Settings): service (storm, sanitary, water, fire, gas…),
material, circular/rectangular/elliptical, nominal size, inside size, wall
thickness, Manning n, colour and unit cost. A 2" water line is drawn as a 2"
pipe: plan shows the outside edges at true width (dashed centreline, flow
arrow, size and slope label), 3D shows a true-diameter cylinder, and the
profile view shows the invert/crown band. The stock catalog has storm RCP and
HDPE, sanitary PVC, water PVC and DIP, fire DIP and gas PE sizes in the drawing's
units; add, duplicate or edit types freely.

Structures come from the **Structure Catalog** (`STRUCTURECATALOG`), which has
a parts builder and a structure builder. A part is a box, cylinder, cone, slab,
grate or frame-and-cover with outside dimensions, wall thickness and material;
a structure is a group of parts stacked from the rim down (a catch basin is a
20" grate on a 24×24 box on a base slab; a manhole is a frame and cover, an
eccentric cone, a riser and a base), with the part marked *stretches* growing
to reach the sump, a sump depth below the lowest invert, and per-part plan
offsets and rotation for eccentric cones or side inlets, and its **inverts**:
any number of In and Out ports, each with a name, an angle from the
structure's front and a depth below the rim (a manhole comes with one Out and
two Ins; a catch basin with an Out and an In). The sheet previews the stack in
elevation and the ports on the plan outline. `STRUCTURE` (Home ▸ Place Structure) places
the current structure type: on a run it snaps to the vertex under the cursor
or inserts a node there, takes its rim from the surface and faces along the
pipe. Every value in the properties panel is a field: click it, type, and the
change applies as you type (one undo step per edit). The panel lists its parts
with elevations and its inverts:
each port with the pipe run that meets it (matched by In/Out role and the
closest entrance angle), the invert editable in place so you can set a pipe's
invert at the structure, unconnected ports showing their catalog depth, pipes
without a matching port listed separately, and a button to reset the
connected inverts to the catalog depths. Plan shows the ports as green (in)
and orange (out) ticks on the structure. Moving a structure drags the run
vertices on it and vice versa.

`TAKEOFF` (Reports ▸ Takeoff) reports pipe length by type (plan and slope
length, runs, cost) and structures by type with their parts and total riser
height, with Copy/Save as CSV. Networks save in the drawing (format 4; format 3
structure-to-structure networks migrate into runs and catalog types), round
trip through LandXML (bends become null-structure nodes), and export to
**IFC4** (Insert/Output ▸ IFC): each run segment is an IfcPipeSegment with a
hollow circular or rectangular profile, each structure an
IfcDistributionChamberElement built from its parts, tagged with property
sets. **Export to IFC** opens a dialog (`IFCExportOptions`) for the networks
to write, where the model sits and its unit:

- *On the drawing's coordinates* (the default): the IfcSite is placed at the
  networks' real easting and northing, so every viewer and every model it is
  linked into shows the pipes on the drawing's coordinate system. Element
  coordinates stay relative to the site, which keeps large state plane values
  from losing precision in single-precision viewers.
- *At a local origin, with a map conversion*: the model sits near 0,0 and the
  offset is an IfcMapConversion, which georeferencing software applies and
  many viewers ignore (this was the only behaviour before).
- *At a local origin*: near 0,0 with no georeference.
- Units: the drawing's (feet and US survey feet are written as
  IfcConversionBasedUnit, so the numbers in the file are the drawing's) or
  metres. A catalog coordinate system is named in IfcProjectedCRS.

The dialog shows where the lower-left corner of the networks lands in the
file and remembers the choices. `-EXPORTIFC` does the same from the command
line (Position, Units, then the path), and the CLI takes
`--position drawing|map|local --units drawing|metres`
(`docs/screenshots/export-ifc-dialog.png`). IFC import reads
IfcPipeSegment/IfcPipeFitting extrusions and swept-disk solids (Revit-style)
and IfcDistributionChamberElement solids, with units, map conversion, mapped
items and materials, so larger pipe parts (fire or water mains) from other
BIM tools arrive as runs, pipe types and structure parts in the catalogs.

## Stakeout, trench templates and the Reports tab

**Stakeout** (Survey ▸ Points ▸ Stakeout, the Civil menu, the plan and 3D
context menus, `STAKEOUT` / `STK`) is Points from Objects with the
stakeout modal of the web version: select lines, polylines, superlines,
alignments, pipe runs and structures, then choose the station **interval**
(points also at vertices and alignment geometry points), a **horizontal
offset** with the side (left, right, both) and whether the centreline is
staked too, a **vertical offset**, the **elevation source** (the object's own
elevation — a pipe run's invert, a superline's vertex elevation — or a surface,
or a fixed value), the description prefix and the point group. Centreline
points get `STK 1+25.00`, offset points `STK 1+25.00 L5.00` / `R5.00`;
structures stake their **rim**, **sump** or both (`STK MH - (1) RIM`) and,
with a horizontal offset, points **north, south, east and west** of the
centre in grid directions — the N/S/E/W toggles with N–S, E–W, All and None
shortcuts, so a manhole can be staked on both contrary sides or all around
(`STK MH - (1) RIM N5.00`). The sheet shows a live count and sample
descriptions. Every stakeout is recorded
(`Project.stakeoutSets`) so the **Stakeout Report** (Reports ▸ Survey,
`STAKEOUTREPORT`) lists its points with station, offset, kind, N/E/Z and
description, with CSV copy/save.

**Trench Template** (Design or Analyze ▸ Pipe Networks, the network's context
menu, `TRENCHTEMPLATE` / `TRENCH`) is the trench cross-section applied along
every run of a pipe network: **bedding** below the pipe (depth), the **pipe
zone** around and over it (cover above the crown) and **backfill** up to the
existing surface, each with a material, a grade/spec, a side slope (0 =
vertical), a **unit weight** (short tons per cubic yard in foot drawings,
tonnes per cubic metre in metric ones — typed, or picked from the **Common**
menu of material weights, which starts with crushed stone, sand, native soil,
gravel, topsoil, rip rap, flowable fill, asphalt and concrete and keeps the
weights you save under a material's name across drawings) and an optional
unit cost per cubic yard / cubic metre; the trench is the pipe's outside
diameter plus a clearance each side, structures get an excavation box
(footprint plus clearance, from the sump minus the bedding depth up to grade).
A live cross-section preview draws the layers around the network's pipe.
**Build Surfaces** creates (or rebuilds in place) `<Network> Trench Bottom`,
`<Network> Bedding Top` and `<Network> Pipe Zone Top` as ordinary surfaces —
strip-triangulated along each run with mitred corners at bends, the
structure boxes added — so they draw in plan and 3D, work in the Volumes
Dashboard and export like any surface. The template is saved on the network
(`PipeNetwork.trenchTemplate`).

**Trench Materials** (Reports ▸ Pipe Networks, `TRENCHMATERIALS`) reports the
quantities from the template: at every run vertex and section interval the
template section is cut against the ground surface (the network's reference
surface, else the first surface) and the end areas are integrated by average
end area between stations, skipping the structure boxes; the pipe's own
volume is subtracted from the pipe zone. Volumes are reported in the
drawing's volume unit (**cubic yards** in a foot drawing unless changed, see
*Volume units and report PDFs*): per run (bedding, pipe zone,
backfill, excavation), per structure (box area, depth, bedding, backfill,
excavation) and totals by material with the unit weight, the **weight in
tons** and the cost, with CSV copy/save, Save PDF… and a Build Surfaces
button. Unit weights and unit costs stay per cubic yard (per cubic metre in a
metric drawing) whatever unit volumes are shown in.

The **Reports** ribbon tab now holds every report: Takeoff and Trench
Materials, Volumes Dashboard and Compute Materials, Alignment Report and
Parcel Report, Stakeout Report (Stakeout itself lives on the Survey tab). They left the Analyze and Design
tabs (Analyze keeps the catalogs, inquiry and surface properties) and the
Reports menu lists the same items. Verified headlessly with
`docs/scripts/stakeout-trench-demo.txt` (`docs/screenshots/stakeout-plan.png`,
`stakeout-sheet.png`, `stakeout-report.png`, `trench-template-sheet.png`,
`trench-surfaces-3d.png`, `trench-materials-report.png`).

## Sitework: hardscapes, pavement sections and formwork

A **hardscape** is a paved area (a walk, a slab, a drive, a pad) built from superlines. A closed superline
is its perimeter at the finish surface; any superlines inside it are grade breaks (a ridge, a valley, a crown);
a pavement section says what it is made of from the finish surface down. Thickness is measured straight
down, so the pavement goes in the -z direction from the superlines.

**Building one.** Design ▸ Sitework ▸ Hardscape (`HARDSCAPE`, Civil ▸ Hardscape…): select the perimeter
superline, then the grade breaks (Return for none), or select the superlines first and run the command
(the closed one is the perimeter). The dialog (`docs/screenshots/hardscape-dialog.png`) has:

- the name, the perimeter, and a checklist of the superlines that reach into it for grade breaks;
- the **pavement section**: one row per course with its name, material (concrete, asphalt, pavers,
  aggregate base, sand, compacted soil, other), spec, thickness (inches in foot drawings, millimetres in
  metric ones), unit weight and unit cost. One row is the plain case, a material and a thickness; Add
  Course Below puts a base or bedding under it. Sections lists seven stock sections (concrete walk 4 in on
  4 in of base, concrete pavement 6 on 6, heavy concrete 8 on 6, asphalt drive 3 on 8, asphalt road 2 over
  4 on 10, pavers on sand and base, gravel) and any saved in the drawing; Save Section keeps the one
  being edited. A picture of the section is drawn to scale beside it;
- **Finish Surface**, **Finish Grade** and **Subgrade** checkboxes: any of them are listed with the
  drawing's surfaces ("<Name> Finish Surface", "<Name> Finish Grade", "<Name> Subgrade") for contours,
  profiles and volumes against the ground (see Surface from Hardscape below for what each level is);
- the plan area, perimeter, slope range and each course's volume as you type, and any warnings.

The finish surface is a triangulation of the perimeter with the grade breaks held as triangle edges. A
break drawn past the perimeter is cut to it; where a break lands on an edge it puts a point on the edge at
the break's elevation; where it lands on a perimeter corner at another elevation the corner's elevation
stands, with a warning. Each course is the finish surface dropped by the courses above it, and its
volume is the plan area times its thickness. Nothing is stored but the choice of superlines and the
section: move or regrade a superline and the hardscape, its surfaces and its quantities follow.

**Where it shows.** Prospector ▸ Hardscapes lists them with an eye each (Edit, Hide, Quantities, Formwork,
Delete); Properties shows the area, perimeter, thickness, slope and courses. The plan view fills the
area in the surface material's colour with the name, material and thickness, on sheets too. The 3D
view draws each course as a solid in its material's colour, selectable, with snaps at every corner and
along every edge of every course and curb, each named for its level (Finish Surface, Finish Grade,
Subgrade, Top of curb), for measuring down through the pavement (`docs/screenshots/hardscape-plan-3d.png`,
`hardscape-3d-courses.png`, `model3d-solid-snaps.png`; see Moving around, snapping and measuring in 3D).

**IFC.** Output ▸ Export to IFC (the dialog is no longer only for pipe networks) has a Hardscapes checkbox.
Each course goes out as an `IfcSlab` (the surface course `.PAVING.`, the courses under it user-defined
by their course name) whose body is a closed `IfcTriangulatedFaceSet`, with its `IfcMaterial`, a
`Pset_CivilStudioHardscape` (hardscape, section, course, material, spec, thickness, depth below finish,
plan area, volume) and `Qto_SlabBaseQuantities` (depth, perimeter, gross area, gross volume). `-EXPORTIFC`
writes them too. Checked by reading the file back: every reference defined, every solid closed and
consistently wound. It has not been opened in an IFC viewer here.

**Hardscape Quantities** (Reports ▸ Sitework, `HARDSCAPEREPORT`; `docs/screenshots/hardscape-quantities.png`):
for all hardscapes or one, a table of hardscapes (section, plan and surface area, perimeter, thickness,
finish elevations, slope, surfaces), a table of courses (material, spec, thickness, area, volume in the
drawing's volume unit, weight, cost) and totals by material. Copy as CSV, Save CSV, Save PDF.

**Formwork** (Reports ▸ Sitework, `FORMWORK`; `docs/screenshots/formwork-report.png`): tick the concrete
hardscapes and pick or edit a **formwork template**:

- form boards: by slab thickness (the shortest board as tall as the concrete, a board allowed to stand
  3/4 in (19 mm) short of it as a 2x4 forms a 4 in walk; boards are stacked when none is tall enough), or
  one fixed size. Dimension lumber 2x4 to 2x12 (38 x 89 to 38 x 286 in metric drawings);
- the stock lengths boards are bought in (8 to 20 ft, 2.4 to 6.0 m), the saw cut, the shortest piece
  worth setting;
- the stake (1x2 or 2x2 wood, 3/4 in steel nail stakes, each in its stock lengths), the spacing on straight
  forms and on curves, how far it goes into the ground, a stake at each board joint, fasteners per stake;
- what curved edges are formed with and the length it comes in, and the angle from which a bend is a
  corner.

The report lists what to buy (boards by size and stock length, curved form, stakes by length, fasteners),
a **cut list** board by board, and the forms run by run with their boards, pieces and stakes; its facts
give the form length, form contact area, lumber bought against lumber needed, waste as a length and a
percentage, and what the cut plan saves against cutting each piece from its own board. Templates are
saved in the drawing; two stock ones start it off.

How the forms are worked out: the perimeter is walked into straight runs between corners and curved runs
(short segments with gentle bends); a stretch shared by two of the chosen hardscapes is formed once, at the
taller of the two. A straight run is whole stock boards with the last cut to fit, in the combination of
lengths that overshoots least (a run within half an inch of whole boards takes them uncut; a sliver at
the end is evened out with the board before it). The pieces of every run are then cut from stock
lengths so the least is bought: up to 13 pieces left over after the whole boards are shared out by
trying every split (27 ft of pieces 7, 7, 5, 5, 3 come out of a 16 and a 12, one foot over, where a board
each would take 40 ft), and a larger job places its longest pieces greedily first, each board in the
stock length its pieces fill best. Lengths follow the slope of the edge.

**For agents.** The connector builds all of this: `create_hardscape` takes the edge and grade breaks as
breakline names or as [x, y, z] vertices (it adds the breaklines), and the pavement as a section name,
a list of courses, or one material and thickness (inches in foot drawings, millimetres in metric ones;
a thickness past 60 in or 1500 mm is refused as a unit slip); `replace` updates one in place.
`get_hardscape` returns areas, slope range, course volumes and warnings; `get_drawing` lists hardscapes,
breaklines (with whether each is closed) and the surfaces hardscapes make, which `get_surface`,
`sample_surface` and the volumes report read like any other; `list_catalog` lists pavement sections
and formwork templates; `save_formwork_template` makes or changes a template; `create_report` has
`hardscape` and `formwork`; `export_ifc` writes pipes and hardscapes; `delete_objects` takes hardscapes;
`render_3d` returns a picture of the 3D model. The connector's instructions tell an agent how to go
about pavement. Checked through the tools on a file (`HardscapeTests.testAgentsBuildHardscapes`) and
against the running app's connector (create, describe, volumes against the ground, both pictures, a
template, the formwork report, the IFC file, undo).

`docs/scripts/hardscape-demo.txt` builds three hardscapes (concrete pavement with a ridge, a concrete walk
beside it, an asphalt drive) and logs their quantities; headless, `@hardscape [n][,finish][,subgrade]`
builds one on the first closed superline without one, `@select hardscape` selects the first, and
`CIVILSTUDIO_SNAPSHOT_SHEET=hardscape|hardscapeReport|formwork` opens each dialog. `HardscapeTests` (20)
covers areas, volumes and closed solids on flat, sloped and concave slabs, grade breaks, the cut plan,
runs, board choice, formwork with shared and curved edges, the reports, IFC and the agent tool.

### Editing a hardscape's superlines from its Properties

A hardscape is worked out from its superlines as they are, so the place to change its grades is the lines.
With a hardscape selected, its Properties lists them under the quantities: the **Edge**, each **Grade
break**, each **Island**, and any line that carries a curb. Open one and there is a row a vertex, with
its station, its **elevation** and the **grade ahead** to the next vertex. Type in either and the
superline changes, and the hardscape with it: the slope range, the volumes and the warnings at the top of
the panel, the paving in the plan view and the solid in the 3D view all follow at once. A typed grade
holds that vertex and moves the next one. Each change is one undo step.

- **Raise/lower all** lifts or drops every line of the hardscape together by an amount.
- **Editor…** opens the Elevation Editor for that line, floating beside the drawing with the hardscape
  still selected. **Quick Edit** starts Quick Elevation Edit. **Open** selects the superline itself, for
  its eastings and northings and its grips.

![A hardscape's superlines in its Properties, and Quick Elevation Edit's readout](docs/screenshots/hardscape-lines-edit.png)

### Quick Elevation Edit: a readout beside the cursor

`QEE` (Quick Elevation Edit) says where it is, and works anywhere along a superline. While the cursor is
over a superline or a pipe run, a **box beside the cursor** reads the station, the elevation the line has at
that spot, the grade of that stretch, and what a click will do:

- **Near a vertex**, a square marks it and the box reads that vertex. Click and its elevation is edited.
- **Anywhere else along a superline**, a **Nearest glyph** rides the line under the cursor. Click and a
  **new vertex** goes in at that spot, with the elevation typed (the line's own there is the default).
  On a pipe run, which has no vertices to spare, the nearest vertex is edited instead.

While the elevation (or *Grade ahead*, or *Surface*) is typed, the marker stays on the place with its
station and what it is now. Return with nothing typed ends the command and adds nothing. A hardscape built
on the line follows each change. The readout is `FeatureLine.location(nearest:)` and the new vertex
`insertVertex(at:)` (CivilCore, `SuperlineTests`); it is drawn in the plan view. In the 3D view QEE still
picks, without the readout. Headless: `@readout x,y` logs what the box would read there, and `@cursor x,y`
puts the cursor there for a capture (`docs/scripts/hardscape-lines-edit-demo.txt`;
`docs/screenshots/quick-elevation-edit-vertex.png` is a vertex being edited).

### Surface from Hardscape

A hardscape has three levels, and each can be a surface of the drawing:

| Level | What it is |
| --- | --- |
| **Finish Surface** | the top of the hardscape |
| **Finish Grade** | the top of the base, which is the bottom of the hardscape (the concrete, asphalt or pavers) |
| **Subgrade** | the bottom of the base: the bottom of the lowest course |

The hardscape is the surface course and any bound courses under it (a binder under an asphalt surface);
the base is everything from the first aggregate, sand or soil course down. A section with no base has
its finish grade at its subgrade, and the dialog says so.

**Design ▸ Sitework ▸ Surface from Hardscape** (`HARDSCAPESURFACE`; also Civil ▸ Surface from Hardscape,
Create Surfaces on a hardscape in the Prospector, and Surfaces on its properties) opens a dialog
(`docs/screenshots/hardscape-surfaces-dialog.png`): tick the hardscapes (the one selected, or all of
them), tick any of the three levels, and Create Surfaces. The section is drawn with the three levels
marked, and a list shows each surface that will be made, how far below the finish surface it is and its
elevations, and whether it is new or already listed. Each surface is called "<Hardscape> Finish Surface",
"<Hardscape> Finish Grade" or "<Hardscape> Subgrade", follows its hardscape when the superlines or the
section change, and is listed under Surfaces like the other derived surfaces: contours, profiles, the
3D view, LandXML export and volumes against the existing ground. A level left unticked is left as it is
unless Remove the surfaces of the levels left unticked is on. One undo step.

Each of these surfaces has its own **eye** in the Prospector, under Surfaces
(`docs/screenshots/hardscape-surface-eyes.png`), and Show / Hide on its menu; the eye on the Surfaces
heading and `OBJECTOFF` / `OBJECTON` by name take them too. On, a hardscape surface draws in the plan view
as any surface does (contours and triangles, by the view's switches); off, it is not drawn, selected or
not. In the 3D view the surfaces are inside the hardscape's solids, so they show there when the
hardscape itself is switched off: its finish surface, finish grade and subgrade, whichever are on.

**Picking them in the plan view.** A click on the paving picks the hardscape; clicking the same paving
again goes on to its finish surface, then finish grade, then subgrade, and round to the hardscape again
(the status line says which, and the one picked is outlined). With the hardscape switched off the first
click picks the top surface that is on, as a click in the 3D view does. Surfaces that are off are
skipped. The Properties panel shows a picked hardscape surface as it does any surface: its
name, the hardscape, pavement section and level it comes from, how far below the finish surface it is,
and its statistics (points, triangles, elevations, areas, contour interval), with Hardscape, Surfaces,
Show / Hide and Extract buttons (`docs/screenshots/hardscape-surface-properties.png`). Corridor and
grading surfaces get the same panel.

The Hardscape dialog has the same three checkboxes for the one hardscape, and its section picture marks
the levels. Agents: `hardscape_surfaces` (hardscapes by name or all; `finish_surface`, `finish_grade`,
`subgrade`, true to list and false to remove), `create_hardscape` takes `finish_grade_surface`, and
`get_hardscape` gives the three `levels` with their depths. Headless: `@hardscape` takes `grade`,
`@hardscapesurfaces [finish][,grade][,subgrade]` does what the dialog does for every hardscape,
`CIVILSTUDIO_SNAPSHOT_SHEET=hardscapeSurfaces` opens the dialog, and
`docs/scripts/hardscape-surfaces-demo.txt` builds three hardscapes and makes their surfaces.
`HardscapeTests.testFinishSurfaceFinishGradeAndSubgrade` covers the levels of each stock section, the
surfaces' elevations, names and ids, saving, and a drawing saved before finish grade was a level.

### Islands, joints, reinforcement, curbs

These were the open items of the first hardscape round; all are in the Hardscape dialog
(`docs/screenshots/hardscape-details-dialog.png`), the reports, IFC and the agent tools.

- **Islands.** Closed superlines inside the perimeter, ticked under Islands, are left out of the pavement
  (a planter, a tree well, a column pad). Their elevations are the finish surface along the cut-out; grade
  breaks stop at them; the solids get a wall round each hole; areas, volumes, joints and bars leave them
  out. An island that crosses the perimeter or another island is refused with a warning.
- **Joints** (concrete). Control joints every so far (the dialog suggests 30 times the thickness, up to
  15 ft or 4.5 m): the fewest evenly spaced lines each way, along and square to the longest edge, that
  keep panels within the spacing, cut to the pavement. Sawcut or tooled, a quarter of the thickness deep.
  An isolation joint can run along the whole edge, islands included. The report gives lengths; the plan
  view draws the joints dashed.
- **Expansion joints** (concrete; `docs/screenshots/hardscape-expansion-joints-dialog.png`). Tick
  Expansion joints every, give the spacing, and pick the direction (Across: joints across the slab,
  spaced along its length; Lengthwise: joints running its length; Both ways: a grid) and the **size** of
  the filler from the list (3/8, 1/2, 3/4 and 1 in wide by 3-1/2 to 8 in deep; 10 to 25 mm by 100 to
  200 mm in metric drawings). The dialog starts from 1/2 in (12 mm) as deep as the slab, every 40 ft
  (12 m). Joints are spaced evenly so that nothing between them is wider than the spacing, are cut by
  islands, and are drawn in the plan view as a heavy unbroken line; **control joints then divide what
  lies between the expansion joints**, so the two never fall on the same line.
  - **Void cap**: a cap over the filler, pulled after the pour to leave room for the sealant; counted by
    the joint's length in 10 ft (3 m) lengths, as the filler is.
  - **Sikaflex**: sealant in the joint, with a list of **tube sizes** (10.1 oz cartridge, 20 oz sausage,
    29 oz cartridge; 300, 600 and 850 mL in metric drawings). Each size has its own **feet per tube**,
    typed beside the list or set for every size under Tube Sizes, where sizes are added, renamed and
    removed. The stock figures are for a 1/2 in joint sealed 1/4 in deep (12, 24 and 35 ft); a wider or
    deeper bead takes its own figure. The sizes are kept with the drawing, and every hardscape that uses
    a size is counted again when its figure changes. Tubes are the joint's length over the feet per tube,
    rounded up.
  - **Reports** (`docs/screenshots/hardscape-expansion-joints-report.png`): Hardscape Quantities gets an
    Expansion joints table (size, spacing, direction, joints, length, filler lengths, void cap length and
    lengths, tube size, feet per tube, tubes for each hardscape) and an Expansion joint materials table of
    what to buy over all the hardscapes reported (filler by size, void cap by width, Sikaflex by tube
    size: offcuts and part tubes carry from one hardscape to the next). Control joints stay in the Joints
    table. The dialog, the properties panel and the command line give the same counts.
  - Agents: `create_hardscape` takes `expansion_joints` (`spacing`, `direction`, `size`, `void_cap`,
    `sealant`, `tube`, `length_per_tube`); `get_hardscape` returns them with the lengths and tubes;
    `list_catalog` lists the filler sizes and the drawing's tubes; `save_sealant_tube` adds, changes or
    removes a tube size. Headless, `@hardscape` takes `expansion` (with a void cap and Sikaflex) and
    `bothways`; `docs/scripts/hardscape-expansion-joints-demo.txt` builds a slab with both kinds of joint.
    `HardscapeTests.testExpansionJointsVoidCapAndSealant` covers the layout, the counts, the tube sizes,
    saving and the report.
- **Reinforcement** (concrete). Welded wire mesh (sheets with their laps), a rebar grid (bar size,
  spacing each way, one or two mats, held 3 in or 75 mm off the edge, bars longer than stock lapped 40
  diameters, the stock bars to buy worked out by the same cut planner as the forms, and the weight), or
  fibre (dosage times the concrete volume).
- **Curbs and thickened edges.** Add picks a curb section (vertical curb, curb and gutter, flush band,
  thickened edge; sizes editable per curb) and what it follows: the whole perimeter, or another superline
  (to its right, or flipped to its left). **Round the perimeter a curb stands inside it**, its back on the
  perimeter superline, so the superline is the border of the work and nothing reaches past it
  (`docs/screenshots/curb-inside-border.png`); Beyond on its row stands it outside the perimeter instead.
  The slab and the base stop at the curb: each course's volume leaves out what the curb stands in the
  place of, and a thickened edge takes its share out of the base in the same way. Along another superline
  a curb stands beside the line. A curb runs from its depth below the finish surface to its height above; a thickened edge hangs under the slab inside the edge, exactly as wide
  as its W and as deep (from the finish surface) as its D. Its inside face is plumb unless it is given a Taper
  (run per unit of rise: 1 is a haunch at one to one), which adds to the width at the slab's underside
  only; an edge that reaches the middle of the slab says so. In the 3D view it is a darker concrete than
  the slab, and the view has a second, weaker light from underneath, so from below the edge reads as a
  rim under the slab and not as one thick slab (`docs/screenshots/thickened-edge-underside.png`). Each is
  reported by length, section area and volume, drawn in the plan view as a
  band and in the 3D view as a solid swept along the line with mitred corners, and exported to IFC as an
  `IfcBuildingElementProxy` solid.
- **Plan hatches.** Each material has its own pattern over the colour: concrete stipple with triangles,
  asphalt a dense stipple, pavers a herringbone, aggregate small stones, sand a light stipple, soil short
  strokes. The pattern keeps its density at every zoom, is tied to the drawing so it does not swim when
  panning, and plots on sheets (`docs/screenshots/hardscape-details-plan-3d.png`).

Formwork follows (`docs/screenshots/formwork-curbs-islands.png`):

- islands are formed; a thickened edge round the perimeter makes the edge form as deep as it is; both
  faces of a curb are formed, and where a curb stands against the slab the one form between them is the
  curb's;
- **shared edges need not share their ends**: wherever two edges lie on the same line, the stretch they
  share is formed once, at the taller of the two, and the rest of each is formed as usual;
- **reuse**: with Reuse forms pour to pour, each hardscape is a pour in the order listed; a piece comes
  from a board an earlier pour left when one is long enough, only what is left over is bought, and stakes
  and curved form are bought for the largest pour (fasteners every time);
- **costs**: boards by the foot or metre per size, stakes and fasteners each, curved form by length; the
  report prices each line and totals them.

**Picking a hardscape in the plan view.** A click on its paving (inside the perimeter, outside its
islands, and not on a line) selects the hardscape, as the Prospector and the 3D view do; a click on the
perimeter still picks the superline, and a click in an island picks what is under it. A double-click
opens the Hardscape dialog on it (`docs/screenshots/hardscape-plan-select.png`).

**Dialogs that fit the screen.** The Formwork dialog's settings (the concrete list, the template and
Costs) scroll, so with Costs open everything from the top down stays in reach, and the dialog is never
taller than the screen (`docs/screenshots/formwork-costs-scroll.png`); the Hardscape dialog scrolls its
settings once courses, curbs and warnings make it taller than the screen.

Agents: `create_hardscape` takes `islands` (or `island_vertices`), `joints` (spacing, depth, kind,
isolation), `reinforcement` (mesh with sheet size and lap; rebar with bar, spacing, mats, stock length and
cover; fibre with dosage) and `curbs` (a section by name, or a kind with sizes in inches or millimetres;
a thickened edge takes `taper`; `save_as` keeps it in the drawing's list); `get_hardscape` reports them
with their sizes, and for a thickened edge its `taper` and `reach_under_slab`; `list_catalog`
lists curb sections and bar sizes; `save_formwork_template` takes `reuse_forms` and the costs; the
connector's instructions say all this. An update that does not mention one of them keeps it; `false`
removes it. Checked on a file (`HardscapeTests.testAgentsBuildHardscapes`) and against a test instance of
the app's connector (a plaza with an island, joints, bars and a curb of its own size; both pictures; the
quantities and a priced, reused formwork report; the IFC file). Headless, `@hardscape` takes the words `islands`, `joints`, `mesh` / `rebar` / `fibre`, and `curb` /
`gutter` / `thick`, and `single` for one course of concrete; `@clickplan x,y[,2]` clicks (or double-clicks)
that point of the plan view through the real mouse handling and logs what it selected;
`CIVILSTUDIO_SNAPSHOT_COSTS=1` opens the Formwork dialog with Costs expanded.
`docs/scripts/hardscape-details-demo.txt` builds a slab with a planter island, joints,
bars and a curb, a walk against part of its side, and an asphalt drive;
`docs/scripts/hardscape-pick-thick-demo.txt` builds a walk with a planter and a thickened edge and clicks
on its paving, its island and its perimeter.

Not done: curbs have four parametric shapes, not a drawn profile, and no curb transitions or drop curbs;
a curb's offset is a plain mitre (a tight inside corner narrower than the curb overlaps itself); a
curb or thickened edge inside the perimeter comes out of the course volumes but not out of the course
solids (in 3D and IFC the curb's solid overlaps the slab's); bars are straight and not bent
or hooked, and chairs and ties are not counted; joints are a grid, not laid out by hand; curves are still
recognised from their segments, since superlines have no true arcs; a hatch has one scale.

## Profile view zoom and pan

The profile view (an alignment's profiles, or a quick profile) zooms and
pans the way the plan view does:

- **Mouse wheel** zooms about the cursor, 25 % a notch; **pinch** zooms too.
- A **two-finger scroll** pans, or zooms when View ▸ Navigation has the
  trackpad set to zoom; ⌘ flips that for one gesture.
- **⌥-drag** or a **middle-button drag** pans.
- The magnifier button in the view's header, or a **double-click of the
  middle button**, shows the whole profile again. The header shows how far
  in the view is (`3.0×`) while it is zoomed.

Zooming scales stations and elevations alike, so the vertical exaggeration
stays what it is set to; the grid and its labels follow, layout profiles are
sampled as finely as the stretch on screen needs (curves stay smooth), and
profile and surface names stay in view where their lines leave the right
edge. The view cannot be dragged off the profile: its middle stops at the
profile's ends. Each profile keeps its own view: zooming an alignment's
profile does not zoom another alignment's, or a quick profile. The station
readout under the cursor, the click that sets the section station, and
dragging a stretch for a sheet all work on the zoomed view. Sheets are not
affected: a profile put on a sheet is still drawn from its station range.

![The profile view zoomed in](docs/screenshots/profile-zoom.png)

Headless: `@profilezoom factor[,fx,fy]`, `@profilepan dx,dy` (fractions of
the view) and `@profilefit` in a snapshot script drive the view and log the
stations and elevations on screen; `@select alignment` picks the first
alignment so the view shows it. `docs/scripts/profile-zoom-demo.txt` zooms
3× (a third of the stations on screen), zooms in and back out to the same
stations, tries to drag the view out of sight, and fits again. The wheel,
pinch and drag handlers themselves were not exercised headlessly (the
script calls the same zoom and pan they call). Not done: zooming one axis
only, and a zoom window.

## Moving around, snapping and measuring in 3D

The 3D view used to keep an orbit target and a distance to it. A zoom moved the target part of the way
to what was under the cursor, a pan slid it at the target's depth, and an orbit turned about it, so after
a few moves the target sat somewhere behind or in front of what was on screen: the orbit swung the model
about a point out of sight, and the wheel dollied toward a plane through that target whenever the cursor
was not exactly on an object, which is how it flew past the model. Three more things made close-ups fail:
the closest approach was a share of the drawing's overall extent, so one stray object far from the site
(a point at 0,0 on a state plane job) stopped the wheel tens of feet short; scene coordinates are
single-precision numbers measured from the middle of the drawing, good to an eighth of a foot a million
feet from it; and SceneKit's own picking works between the clip planes, so anything nearer than the near
plane (a thousandth of the distance to that target) was not found and the zoom went to whatever was
behind it.

Now the camera is an eye and a direction (`OrbitCamera` in CivilCore, tested on its own), and every move
is about a point of the model found under the cursor at that moment:

- **Zoom** (wheel, pinch, trackpad scroll when set to zoom) dollies toward the point under the cursor,
  which stays under the cursor; each notch covers a fifth of what is left, down to a thousandth of a
  unit from the object. With the ground drawn see-through over pipes, a pipe or structure within a
  couple of apertures of the cursor sets the depth, not the ground above it. A run of notches with the
  cursor held still stays on the point the first one found. At the closest approach one more notch goes on
  to the next thing behind on the cursor's ray, or a hair's breadth through when there is nothing behind,
  so the wheel never stalls against the ground or a wall.
- **Over empty space** there is nothing to hold still, so the zoom heads for the nearest thing on screen
  (the closest line or point vertex, or what a widening ring of rays around the cursor hits), and with
  nothing in sight for the middle of the model. With nothing in sight and the model behind the eye, moving
  in does nothing and moving out backs away at a rate that gets back to the model in a few notches.
  Zooming out stops twelve model radii away.
- **Orbit** (drag, or Shift+middle-drag) turns about the object grabbed, which stays where it is on
  screen; a drag started over empty space turns about what is in the middle of the view. A small orange
  target marks the pivot while the drag lasts (`docs/screenshots/orbit3d-pivot.png`).
- **Pan** (⌥-drag, middle-drag, two-finger scroll) moves at the depth of what was grabbed, so it stays
  under the cursor.
- **Zoom Extents** shows everything and turns the view back to its starting angles (with a pipe network,
  run or structure picked in the Prospector it frames that, as before); right-click ▸ Zoom to Selection
  frames whatever is selected and a double-click of the wheel shows everything, both keeping the view as
  it is turned.

Under that:

- The view draws with a reversed depth buffer (near plane 1, far plane 0), which keeps one part in ten
  million at every distance, so the near plane sits a quarter of a thousandth of a unit from the eye
  while the far plane is past the farthest object, and lines drawn on the ground no longer flicker in the
  distance of a close-up. The point cloud pass writes its depths the same way (its own projection, built
  in double precision), so points and CAD geometry hide each other correctly.
- Picking casts its ray from the eye, not the near plane, and projects lines and points itself, cutting
  segments that run behind the eye; the spot found on a line is the true one (halfway along a line on
  screen is not halfway along it in space).
- The scene's origin follows the view. When the eye is close enough to something for single precision
  to show (a quarter of a view point), the origin moves to what is being looked at and the scene is built
  again around it, once; Zoom Extents puts it back. The eye is kept in drawing coordinates across every
  rebuild, so an edit that moves the drawing's middle no longer moves the view. A sheet's window of the
  3D view is drawn with its origin at what it looks at.

Checked headless on the point cloud test drawing, whose cloud sits 5.8 million feet from a point at 0,0:
before, the closest approach there was about 58 ft (a hundred-thousandth of the extent); now the wheel goes from extents to 70 ft off the cloud in
13 steps, the origin moves once, and the closest approach is a thousandth of a foot.

**Snaps.** While a command asks for a point, the cursor in the 3D view snaps by the running OSNAP modes
(and the one-shot override), in space: Endpoint and Midpoint on lines, polylines, superlines, parcels,
corridor lines and daylight lines; Center; Node on COGO points, AutoCAD points and the rim and sump of a
structure; on a pipe, each vertex gives its invert, the top and bottom of the pipe outside and the
centre, and each length its middle at the invert and the top; surface vertices come last in line; Nearest
gives the spot on a line or on the edge of a solid. The solids the program builds snap as solids do in a
modeller, at their corners and edges (`HardscapeBuilder.Mesh.creases`: the edges where two faces meet at an
angle, not the diagonals that only split a flat face into triangles):

- **Hardscapes.** Every corner of every course is an Endpoint named for the level it is on: Finish
  Surface (the top of the hardscape, where the perimeter superline's own Endpoint also is and comes first),
  Finish Grade (the top of the base), Subgrade (the bottom of the base), or "Top of <material>" for a
  course between. Corners where a grade break or an island meets the pavement count. The middle of every
  edge is a Midpoint ("Subgrade edge, middle", "Hardscape side, middle" halfway down a vertical corner),
  and Nearest slides along any edge.
- **Curbs and thickened edges.** Every corner of the section at every vertex of the line it follows: the
  top of a curb is "Top of curb", the rest carry the section's kind (Vertical curb, Curb and gutter, Flush
  band, Thickened edge); middles and Nearest along the edges, the gutter's flow line included. Where a
  curb's corner is also a corner of the pavement, the pavement's level is what is named.
- **Structures.** A box, slab or grate of a structure (a catch basin, a vault) snaps at its eight corners
  and at the middle of its top and bottom edges, where it sits and turned as it is; Nearest along its edges.
  Rim and sump are Nodes as before.
- **Round parts** (a cover, a cone, a riser, a base, a valve box, a cleanout) have no corners, and the
  corners of the facets they are drawn with mean nothing, so they snap to what defines them, worked out
  from the part's own sizes (`StructureCatalog.snaps`): the **Center** of the circle at every joint between
  parts, named for the part ("Bottom of 48\" eccentric cone, centre"); with the **Quadrant** snap, the four
  points round the cover and round the base, on the structure's front, left, back and right; and with
  **Nearest**, any spot round a rim. Quadrants are offered at the top and bottom of the stack only: at
  every joint of a tall manhole they would crowd the centre.
- **Fittings, valves and hydrants** (a catalog part's own shape, `CatalogSolid`): the Center of every end
  of every round piece; at the open ends (the face of a bell, of a nozzle, of a cap; not the joints hidden
  inside the part) the Quadrants too, which on a level barrel are the crown, the invert and the two spring
  lines, and the circle for Nearest; a bend's **Intersection**, where the centre lines either side of it
  meet (the point it is set out from); corners and edges of its box-shaped pieces. An upright piece has a
  "top" and a "bottom", any other an "end".
- **Pipes at a structure's wall.** Where each pipe passes through the outside face of a structure that
  stands on the ground (`PipeNetwork.wallCrossings`): the invert, the centre and the top of the pipe there,
  on the pipe's own line ("Pipe invert at wall").

Center and Intersection are among the running snaps as the program starts; Quadrant and Nearest are not
(as in AutoCAD): tick them in Drafting Settings (`OSNAP`), or pick one for the next point from the plan
view's Shift+right-click menu. `docs/screenshots/model3d-round-snaps.png` is a measurement from the foot of
a manhole's cone out to a quadrant of its base (`docs/scripts/model3d-round-snaps-demo.txt`).
- **Surfaces the design makes.** Corridor top and datum surfaces, grading surfaces and a hardscape's
  listed surfaces (shown when the hardscape itself is switched off) snap at the corners of their triangles,
  as the ground does.

With no snap in the aperture a click on a hardscape still takes the spot under the cursor ("On hardscape").
`docs/screenshots/model3d-solid-snaps.png` is a measurement from the top corner of a slab to Subgrade
under it (1.000 ft straight down). The marker is AutoCAD's AutoSnap glyph with what it is and its elevation
("Pipe invert  Z 104.923"). With no snap in the aperture the click takes the spot of the object under
the cursor (on the surface, pipe or structure, or a point of a cloud), marked with a small cross. An
opaque surface hides the snaps behind it; the ground drawn see-through over pipes, and the pipes and
structures themselves, hide nothing, since the inverts worth snapping to are inside them. The point
goes to the command with its elevation.

**Measuring.** DIST, Measure ▸ Distance and ID use that elevation. Between two points picked in the 3D
view DIST reports the distance in space, the plan distance, the rise, the slope as a percentage, an angle
and a ratio, the bearing and the deltas; Measure chains legs with a running total; ID gives the point's
own elevation and the ground's there. While the second point is being picked a rubber band runs from the
first with the distance, plan distance, rise and slope so far, and the finished legs stay drawn in the
view with their figures until Escape or the next measurement (`docs/screenshots/measure3d-snap.png`:
rim to pipe invert 4.333 ft straight down, and the cursor snapped to a ground point 20.339 ft away,
+3.697, 18.49 %). The ruler button in the 3D pane's header starts Measure ▸ Distance. Points from the
plan view or the keyboard carry no elevation, so a measurement that mixes them is the plan one, as before.

Timing on the 20,000-point benchmark drawing (optimised build): finding the snap for a mouse move
0.8 ms with 40,000 places to snap to, finding a zoom's anchor 0.75 ms.

`docs/scripts/nav3d-demo.txt` runs all of it and logs the camera; `OrbitCameraTests` covers the maths
(the anchor stays under the cursor through a zoom and converges without passing it, the pivot stays put
through an orbit, a pan moves what was grabbed by the pixels dragged, framing, clip planes, and the 3D
measure).

**Perspective or orthographic.** The picker in the 3D view's header (also right-click in the view, View ▸
Model Viewports ▸ Orthographic 3D, and AutoCAD's `PERSPECTIVE` set to 1 or 0, which can be run inside
another command as `'PERSPECTIVE`) switches between the two. Perspective has a vanishing point: what is
farther away looks smaller. The orthographic view has none: everything is the size it is wherever it
stands and parallel lines stay parallel, so two things can be compared by eye and a view straight along a
curb or a pipe shows its section true. The choice is kept from one session to the next.

- Switching keeps what is in the middle of the view where it is, turned the same way and the same size
  (the orthographic view shows as much as the perspective one did at the depth of what was being looked
  at, and the other way about).
- **Zoom** makes what the view shows larger or smaller about the cursor, which stays over the same point
  of the model. Nothing moves toward anything, so there is nothing to run into or pass through; the view
  stops at the tightest and widest a perspective view would go. **Orbit** turns about what was grabbed,
  **pan** holds it, Zoom Extents and Zoom to Selection frame as before.
- Picking, snapping, measuring, the rubber band, point cloud points under the cursor, a window or lasso
  of cloud points (a prism through the model instead of a pyramid from the eye) and the snap list are the
  same in both: every line of sight is `ModelSCNView.ray(at:)`, from the eye in perspective, straight
  ahead from the eye's plane in the orthographic view, and `ViewProjector` projects either way.
- Point clouds are drawn with the matching projection and depths, so points and CAD geometry still hide
  each other correctly.
- **Sheets.** To Sheet puts the 3D view on a sheet in the projection it is in, and a window dragged in an
  orthographic view stays orthographic (`SheetView.parallel`, `SheetCamera.parallelHeight`); views already
  on sheets are unchanged.
- Underneath, the orthographic view's eye is a plane kept outside the whole model, so nothing is ever
  behind it, while SceneKit's own camera is seated at what is being looked at with a near plane behind
  it: its single-precision numbers stay small where the view is tight, and what it draws stays under the
  snap marker however far in the view goes.
- Point clouds are shaded (eye-dome lighting) by comparing each point's depth with its neighbours'. In the
  orthographic view that depth is measured along the line of sight and compared against the height of
  the view, so the shading is the same all over the picture and as strong as in perspective. (It used to
  be taken along the drawing's north axis: seen from the north the whole cloud vanished, from the east or
  west it was cut along a slanted plane, and what was left was shaded in bands. `docs/scripts/pointcloud-orthographic-demo.txt`
  frames a cloud and turns the view to look from the north; `docs/screenshots/pointcloud-orthographic.png`.)

Checked headless (`docs/scripts/model3d-snaps-orthographic-demo.txt`, `docs/screenshots/model3d-orthographic.png`):
`@check3d` puts a corner of the model through the view's own arithmetic and through SceneKit, and the two
land 0.000 pt apart in both projections, after zooms, orbits and pans, and at a view 0.003 ft tall on a
drawing 2.1 million feet from the origin; a cloud laid through a slab is hidden by it the same in both;
half of a framed cloud's window selects half its points; a sheet with the whole model and a window of it,
both orthographic, exports to PDF. `ParallelViewTests` covers the arithmetic (a point shows by its
sideways distance whatever its depth, a zoom holds what is under the cursor, an orbit holds its pivot,
moving the eye's plane changes nothing shown, the two projections show the thing looked at the same size)
and the creases of a slab, a grade break and a curb.

Not done: snaps to intersections, perpendiculars and tangents in space; snapping to the nearest point
on a pipe's or structure's surface as a named snap (the click takes that spot, but unnamed); a part's
ports as its catalog gives them are not snaps (the pipes that are actually there are); the outside of a
structure is taken as its widest part when finding where a pipe crosses it; expansion and
control joints are not drawn in 3D, so there is nothing of theirs to snap to; standard views (top, front,
side) and a view straight down (the orbit stops just short of it); the agent's `render_3d` is always in
perspective; measured
legs are not drawn in the plan view; an orbit has no roll and stops just short of straight up and down;
the origin move rebuilds the whole scene, which on a very large drawing is a pause of a moment, once.

## Escape ends a command from anywhere

Escape cancels the command in progress wherever the keyboard is: in the
Toolspace, the Properties panel, the profile view, the ribbon or a floating
tool panel, not only in the plan view and the command line. With no command
running the key goes where it always went (a text field drops its edit, the
plan view clears the selection), and a dialog keeps its own Cancel.
Headless: `@escape` in a snapshot script takes the keyboard away from the
plan view and presses Escape as a real key event; `@active` logs whether a
command is still running.

## IFC catalog libraries

The app comes with eight parts libraries, each an IFC4 file: 258 pipe and
conduit sizes and 1,126 parts.

| Library | Pipe sizes | Parts |
| --- | --- | --- |
| PVC Schedule 40 pressure pipe and fittings | 15 (1/2 to 16 in, ASTM D1785) | 101 socket fittings (D2466): tees, 90 and 45 elbows, couplings, reducers, bushings, male adapters, caps, unions |
| PVC Schedule 80 pressure pipe and fittings | 15 | 102 socket fittings (D2467) |
| C900 and ductile iron water main | 55: C900 DR 14, 18, 25 (4 to 24 in), ductile iron CL350 and CL250, HDPE DIPS DR 11 | 303: AWWA C153 mechanical-joint bends (90, 45, 22.5, 11.25), tees, reducing tees, crosses, reducers, sleeves, caps, plugs, adapters, hydrant tees, MJ glands, Megalug 1100 and 2000PV restraints, resilient wedge gate valves (with and without a valve box), curb and corporation stops, service saddles, meter boxes, air valves |
| Fire water | 30: C900 DR 14 and DR 18 and ductile iron CL350 fire main | 86: dry and wet barrel hydrants, hydrant tees and ell, gate valves with valve boxes, OS&Y gate valves, post indicator valves with their posts, double check and reduced pressure detector assemblies (DCDA, RPDA) and DCVA and RPZ assemblies, swing check valves, a fire department connection, a detector check vault |
| Polyethylene gas pipe and fittings | 28: PE2708 and PE4710, IPS and CTS (ASTM D2513) | 131: butt-fusion elbows, tees, reducing tees, reducers and caps, socket-fusion fittings, electrofusion couplings, PE ball valves, PE to steel transition fittings, anodeless meter risers, a gas valve box |
| Underground electrical and telecom conduit | 115: PVC Schedule 40 and 80, EB and DB utility duct, HDPE conduit and innerduct, rigid galvanized steel | 242: standard-radius elbows and 18 to 60 in sweeps, couplings, end bells, terminal adapters, polymer concrete handholes, concrete pull boxes, electrical vaults, transformer pads, ground rods |
| Precast drainage structures and manholes | | 24: catch basins 12x12 to 48x48, 24x36 and 36x78, curb and drop inlets, two-chamber basins, 36 to 96 in manholes with cone or flat tops |
| Precast septic and wastewater tanks | | 137: septic, holding, dosing and processing tanks 450 to 7500 gal, grease and sand interceptors, clarifiers, distribution boxes |

The drainage and wastewater libraries come from the precast catalog sheets
supplied for the purpose (drainage structures, sanitary sewer, septic
system, waste water); the others from published pipe tables and
manufacturers' dimension sheets. Each part's description names its table,
and says so when a row could not be checked against a source or when part
of its shape is drawn in proportion because the sheet gives no dimension
for it (a valve's bonnet, a hydrant's barrel diameter).

**Catalog Libraries** (the Libraries button in the Pipe Catalog and the
Structure Catalog, or `CATALOGLIBRARY`) lists them with what each holds.
**Add to the Drawing** puts a library's pipe sizes in the Pipe Catalog and
its parts in the Structure Catalog, converted to the drawing's unit, as one
undo step; adding it again adds nothing. **Add from IFC File** reads any
IFC with pipe segment, conduit and part types (sizes from the standard
property sets, shapes as bounding boxes when the file is not one of these).
**Export the Catalogs as IFC** writes the drawing's own catalogs as a
library. `-CATALOGLIBRARY` (a name, a file path, `?` to list, `*` for all)
and `-CATALOGEXPORT` do the same from the command line and for agents.

What a library file is:

- Every pipe size is an `IfcPipeSegmentType` (conduit an
  `IfcCableCarrierSegmentType`) with `Pset_PipeSegmentTypeCommon`; every
  part is the type class for what it is (`IfcPipeFittingType`,
  `IfcValveType`, `IfcFireSuppressionTerminalType`,
  `IfcDistributionChamberElementType`, `IfcTankType`, `IfcInterceptorType`,
  `IfcJunctionBoxType` and so on) with its material.
- Each type has its shape as a representation map: extrusions, tapered
  extrusions and, for elbows and sweeps, revolved solids.
- One occurrence of every type is set out in rows on the site, so an IFC
  viewer shows the library as a sheet of parts.
- The file is the same every time it is built, and reads back as it was
  written (`civilstudio build-catalog` checks that before keeping it).

Parts in a drawing:

- A part with a shape of its own is drawn as that shape in the plan view
  (once big enough to make out), the 3D view and the Structure Catalog's
  preview. Fittings and valves sit on the pipe; a hydrant's shoe sits on its
  lead, its lower barrel stretches to grade and its upper barrel and nozzles
  stand above it; a post indicator valve and a gate valve with a valve box
  work the same way. Backflow assemblies are drawn above grade on two
  risers for 36 in of cover.
- A fitting placed on a run turns to meet the pipes either side of it, so
  one bend serves left and right turns.
- Profiles show a part from its real bottom to its real top.
- A part the catalog turns or sets off centre is drawn that way in the plan
  view as it is in 3D: the stock headwall is set square to its pipe
  (turned 90°), and one turned in the Structure Catalog follows.
- Exporting the drawing to IFC writes each library part as what it is, with
  its shape.

![Catalog Libraries](docs/screenshots/catalog-libraries.png)

![A fire main drawn from the libraries](docs/screenshots/catalog-fire-main.png)

Rebuilding: `scripts/build-catalogs.sh` runs `Catalogs/build_sources.py`
(dimension tables in `Catalogs/data` to library sources in
`Catalogs/source`) and `civilstudio build-catalog` (sources to the IFC files
in the app's resources). `civilstudio catalog-info <file.ifc> [--list]`
prints what a library holds. `docs/scripts/catalog-libraries-demo.txt` adds
two libraries and draws a fire main with a valve, bends, a hydrant, a post
indicator valve and a detector assembly. Tests: `CatalogLibraryTests`.

Not done or not found:

- The IFC files were checked by reading them back with the app's own
  reader, not in another IFC viewer or validator.
- No published dimensions were found for tapping sleeves, butterfly valves,
  bell restraint harnesses, wall indicator posts, blow-offs, PE mechanical
  couplings or excess flow valves, so those are not in the libraries; thrust
  blocks, conduit spacers and flanges are left out as well.
- Handhole and pull box sizes are the makers' nominal ones, with walls
  drawn 1 in thick.
- A drawing's IFC import still reads only pipes and chambers, so library
  parts exported to IFC do not come back as structures.
- Part shapes cannot be edited in the Structure Catalog, and eccentric
  cones are drawn concentric.

## Crossings in the profile view

Whatever crosses the line a profile is cut along is drawn in the profile
where it crosses, for an alignment's profiles and for a quick profile:

- **Pipes** at their invert: the bore as it is cut inside its wall, with its
  name, size and material above and `INV` below. A round pipe crossed square
  is a circle between its invert and its crown, whatever the vertical
  exaggeration: the pipe is sized by the elevation scale both ways, so along
  the stations it is drawn wider than it is (ten times at 10× exaggeration;
  at the station scale it would be a sliver). A pipe crossing on the skew is
  that much wider (twice at 30°; the stretch stops at eight spans), and a
  box pipe is a rectangle.
- **Structures** the line passes through, as a box from sump to rim.
- **Superlines** as a mark standing on the elevation they have where they
  cross, with that elevation.
- **Other alignments** as a dash-dot line the height of the view with the
  alignment's name, and a ring at its design grade there when it has a
  layout profile.
- **Lot lines** as a dashed line named for the parcels either side.
- **Linework** (lines, polylines, arcs and circles on layers that are
  showing) as a faint dotted line named for its layer, with a cross at its
  elevation when it has one. More than 60 in view are drawn as ticks along
  the top without names.

The **Crossings** menu in the profile view's header chooses which kinds
show. The choice is saved with the drawing, is one undo step, and applies to
profile and quick profile views on sheets as well. `PROFILECROSSINGS`
(`CROSSINGS`) does the same from the command line (`all`, `none`, or names
such as `pipes,alignments`) and `list` prints what crosses the profile
showing: station, object, elevations and the angle it crosses at.

Details:

- A pipe network the profile already draws along its length (one that
  references the alignment, or the selected one) is not drawn twice: its
  structures stay as they were, and its pipes count as crossings only where
  they meet the profile at 30° or more (a lateral across the main).
- An object that runs along the profile's line instead of across it is not a
  crossing: the alignment a quick profile was made from, or a pipe drawn
  down the centreline. One that stops on the line (a lateral into a
  manhole) is.
- Objects switched off in the Prospector, hidden with Hide Objects, or on
  layers that are off or frozen are left out; pipes and structures follow
  the pipe network display switch.
- The view widens to take in pipes and structures up to 50 ft (15 m) above
  or below the profiles; one farther off (a pipe left at elevation 0) is
  found by panning.
- The readout under the cursor adds each crossing within a few pixels:
  `Pipe - (2) 12" RCP: inv 98.40, crown 99.40`.
- Selected objects are drawn in the highlight colour.

![Crossings in the profile view](docs/screenshots/profile-crossings.png)

![Crossings in a profile on a sheet](docs/screenshots/profile-crossings-sheet.png)

`ProfileCrossings.find` (CivilCore) does the finding from the plan and is
covered by `ProfileCrossingTests`. Headless:
`docs/scripts/profile-crossings-demo.txt` draws one of each kind across the
sample alignment and lists them; `@select last` in a snapshot script picks
the entity drawn last. Not done: clicking a crossing to select the object,
crossings of block and external reference contents and of PDF linework,
points near the line, and a clearance check between a crossing pipe and the
design profile.

## Drawing speed with many points

The plan view used to slow down with a few thousand survey points and stop
being usable around twenty thousand. Measured before changing anything
(`@bench`, below), the cause was not the processor being short of help
from the GPU. Three things were:

1. **Markers were stroked as one path.** Core Graphics resolves every
   overlap inside a path, so the time grew with the square of the number of
   markers: 21 ms for 2,000 points, 111 ms for 5,000, about 2.2 s for
   20,000.
2. **Every label was laid out again on every redraw** (41 µs each).
3. **Every mouse move redrew the whole drawing** and asked every panel in
   the window to refresh, because the crosshair's position was published
   with everything else the views watch.

What changed:

- Each marker style is drawn **once as a small bitmap and stamped** at its
  points (`PointMarkerRenderer.stamp`). On screen the stamp's pixels are
  copied straight into the view's bitmap: about a fifth of a microsecond a
  marker. On paper (plan sheets, PDF) markers stay vectors, now stroked one
  at a time, which at 2,000 markers is eleven times faster than the single
  path.
- A drawing's points are **worked out once per change**, not per redraw
  (`PointDrawList`): who is shown, each point's marker and label style.
  Label text is laid out the first time a label is drawn and kept, at a
  reference height that is scaled when drawn, so zooming keeps it too.
- The plan view **keeps the drawing as a bitmap** and repaints only what
  lies over it (crosshair, snap marker, rubber band, selection window,
  grips) while the mouse moves. The drawing is drawn again when it, the
  view or what is shown changes. The crosshair's position is its own
  object (`ViewState.cursor`), followed only by the coordinate readout.
- The 3D view checked for changes by hashing the whole drawing on every
  refresh of the window; it now asks the drawing's change counter.

Measured on an Apple M5 Max, plan view 1098 × 571 points at 2×, the
optimised build. The "before" column is the same benchmark on the code as
it was, in the Debug build; nearly all of that time was inside Core
Graphics, which is the same in either build:

| | Before | After |
|---|---|---|
| Full redraw, 2,000 points | 24.7 ms | 5.3 ms |
| Full redraw, 5,000 points | 119 ms | 6.8 ms |
| Full redraw, 20,000 points | about 2.2 s (the old marker method on its own) | 15.1 ms, 8 ms of it contours |
| 774 labels in view | 31.9 ms | 2.5 ms |
| A mouse move, 5,000 points | 36–45 ms | 0.3 ms |
| A mouse move with LINE running (snaps on) | 45 ms | 1.4 ms |

**Where Metal stands.** The point cloud view and the 3D view already draw
with Metal. For survey points the measurements say the GPU is not what
was missing: 20,000 markers stamp in 3 ms on the processor, and drawing
them with Metal into an image that Core Graphics then composites costs
more than that in copying the image back (1 ms to draw, 3–5 ms to read
back and place at this window size, more on a larger window). Metal wins
only when it draws straight to the screen, with no copy back: a million
markers took 6 ms that way in the test. That means a Metal layer for the
plan view's points, lines and text, with a second vector path kept for
PDF output; it is the step to take if drawings reach hundreds of
thousands of survey points or surfaces with millions of triangles, and it
is not done here. `docs/scripts/point-drawing-benchmark.swift` is the test
behind these numbers (`swiftc -O`, then run it): each way of drawing
markers and labels, timed at 2,000 to a million points.

To measure a drawing: `@bench [frames]` in a headless script times full
redraws of the plan view and each pass of them, and the redraw with the
drawing unchanged; `@benchmove [moves]` moves the mouse across the plan
view and times each move with everything it sets off.
`docs/scripts/point-performance-bench.txt` runs both on a drawing made by
`docs/scripts/make-benchmark-points.py`. The Debug build is the wrong one
to time: its marker loop runs without the optimiser and is over a hundred
times slower.

Not done: the 3D view's rebuild after an edit was not timed; snapping
still tests every point on each mouse move while a command runs.

## Drawing speed with heavy linework

A drawing imported from DWG is mostly block references: a few hundred
objects in model space, hundreds of thousands of lines and arcs inside the
blocks they point to. Zooming and panning one was slow (300 ms a redraw on
a real site plan of 17,000 pieces; 1.2 s on the benchmark drawing below),
and so was just moving the mouse over it. Measured before changing
anything, the causes were these, in the order they were found:

1. **The block table was hashed for every block reference, every frame.**
   The cache of resolved references checked it was current by hashing every
   entity of every block. It now compares the arrays themselves, which
   Swift answers at once when they share storage, as they do until edited.
2. **Linework was rebuilt for every frame.** It is now kept as runs: paths
   in the drawing's own coordinates, one colour and linetype each, made
   once per change and stroked through the view's transform.
3. **Core Graphics works out how the pieces of one path overlap**, which
   costs little for a few pieces and a great deal for thousands that cross
   each other, as a block's lines do once it is zoomed out to a few pixels:
   half a million short lines took 5.7 s in paths of 1,300 and a quarter of
   a second in paths of 8 to 32. A run is therefore a couple of dozen
   pieces (an entity is never split), and each colour fills its own runs,
   so a block whose lines alternate between layers is not one run a line.
4. **Dense polylines and small arcs cost four to five times more a piece
   zoomed out than spread out.** A run whose vertices fall within a pixel
   of each other is stroked from a thinned copy (vertices closer than half
   a point left out, small curves as their chords, every stretch keeping
   its ends), made the first time that zoom needs it. A run smaller than a
   pixel is a dot. On paper every vertex is drawn.
5. **One core did the stroking.** Past 20,000 pieces the runs are stroked
   in up to sixteen bands at once, each band a context onto its own rows
   of the view's bitmap, so no two touch the same memory; a run crossing
   bands is stroked in each and clipped to it. References get the same,
   with their fade and clip.
6. **Every mouse move worked out the drawing's extents**, resolving every
   block reference to do it (45 ms on the benchmark drawing, far more with
   a heavy drawing attached as a reference). They are now kept until the
   drawing or a reference changes.

Panning and zooming no longer redraw a heavy drawing on every step: when a
full redraw takes more than 12 ms, the picture already drawn is moved and
scaled to where it belongs (2.5 ms) and the drawing is redrawn sharp when
the gesture pauses, or every so often on the way when that takes under
60 ms. A light drawing is still drawn afresh on every step.

Measured on an Apple M5 Max (18 cores), plan view 1098 × 571 points at 2×,
the optimised build, on a drawing of 628,620 pieces in 432 block references
(`docs/scripts/make-benchmark-linework.py`, then `civilstudio import-dxf`):

| | Before | After |
|---|---|---|
| Full redraw, whole drawing in view | 1,197 ms | 77 ms |
| Full redraw, a tenth of it in view (59,500 pieces) | | 16.5 ms |
| Full redraw, zoomed into one block | | 4.6 ms |
| A pan or zoom step, whole drawing in view | 1,197 ms (a full redraw) | 2.6 ms |
| A mouse move | 45 ms | 0.2 ms |

The real site plan went from 300 ms a redraw to 28 ms, 16 ms of that the
background map's tiles, and 2.5 ms a pan or zoom step.

`docs/scripts/linework-performance-bench.txt` is the script behind the
table (`docs/screenshots/linework-speed.png` is its middle zoom); `@bench` now also reports a pan or zoom step, and how many runs,
pieces and bands a redraw had. What is drawn changed in one way: inside a
block, lines are drawn run by run (by colour, roughly in the block's
order) and text after the lines, where they used to be drawn strictly in
the block's order.

Not done: drawing lines with Metal or a rasteriser of our own, which is
the step after this one if drawings reach millions of pieces (Core
Graphics is still what strokes them); the background map is drawn again
with every full redraw; hatches have no level of detail.

## Selecting: a point under lines, the list beside the pointer, point groups from a selection

**A point under a line.** A click takes the object nearest to it, and a
line that ends on a survey point is exactly as near as the point: the
line used to win every time, so a point with linework drawn to it could
not be picked. Now a survey point, a drawing point or a structure within
three quarters of the pick reach (6 of its 8 points on screen) comes
before any line over it, and an external reference, a PDF or a point
cloud comes after everything drawn on it (`PickRanking` in CivilCore).
Prompts that ask for one object by name (`Select a line`, `Select the
breakline`) are unchanged: they still take the nearest.

**The list.** Where more than one object lies under a click, the click
takes the first and the others are listed beside the pointer, the one
taken ticked (AutoCAD's selection cycling):

![Four objects under one click, listed beside the pointer](docs/screenshots/selection-cycling.png)

- pointing at a row lights that object in the drawing, and a click on
  the row takes it instead;
- **Tab** steps to the next one (Shift+Tab the one before) and leaves
  the list up;
- Escape, a click anywhere else, a pan or zoom, any other key, or moving
  the mouse away puts the list away; the selection stays as it is;
- lines and arcs show their length and circles their radius, since two
  lines on one layer otherwise read alike;
- inside a command's `Select objects:` the list works the same way on
  what the command is gathering.

It never asks for anything: the click has already selected. `SC` in the
status bar turns it off and on, as does `SELECTIONCYCLING` (0 or 2); it
is kept from one session to the next.

**Shift and ⌘.** Either adds the object to the selection, and takes it
out again when it is in it already. This now works on a survey point
too: a selected point is all grip, and the click used to be taken for a
grip drag that went nowhere. For the same reason a plain click on the
end grip of a selected line, let go where it was, takes the point under
the grip; and a click on an object that is selected already brings the
list back.

**The Prospector.** Rows select as files do in the Finder: a click takes
one, ⌘ adds or drops one, Shift takes the run between. Points, lines and
other drawing objects selected there are the drawing's selection set
(they light up in the plan view, and MOVE, ERASE and the rest act on
them); surfaces, point groups and the like can be selected along with
them for the menu. Right-click on several rows: **Zoom to** goes round
all of them and **Delete N Objects** is one undo step.

**Point groups from a selection.** With survey points selected, in the
Prospector or in the drawing, right-click offers **Create Point Group
from N Points…** (the dialog, with the points ticked in) and **Add N
Points to Point Group ▸** with the groups there are. Points go in by
number, beside whatever the group's description pattern finds; those in
it already are counted and left alone. `ADDPOINTSTOGROUP` does the same
from the command line and makes the group if there is none.

Checked headless through the plan view's own mouse and key handling
(`@clickplan x,y[,shift|cmd]`, `@presskey tab`, `@choose n[,hover]`) and
through the Prospector's selection binding (`@listselect`); the
Prospector's own Shift and ⌘ clicks and its right-click menu are
SwiftUI's list and were not clicked by a script.

The list in the 3D view, Shift on grips to stretch several at once and
taking points out of a group from the menu came next: see the section
below.

Script: `docs/scripts/selection-cycling-demo.txt`.

## Point groups as folders, grips stretched together, the list in 3D

**Point groups open.** A point group in the Prospector is a folder: the
triangle beside it (or **Show its Points** on its menu) lists the points
it holds, those it finds by its description and those put in by number
alike, in the drawing's order.

![Two point groups open in the Prospector, listing their points](docs/screenshots/point-group-folders.png)

- A point is the same selection wherever it is listed: selected under a
  group it is selected in the drawing and under Points, and the same
  right-click menu applies (a point group of them, add to one, zoom to,
  delete). Shift and ⌘ select several within a group as they do under
  Points.
- **Select its Points** on a group's menu selects them all, in the
  drawing too.
- Only a group that is open is searched for its points, once per change
  to the drawing, so a drawing with many groups costs nothing while they
  are shut.
- A list shows 500 points and then **… N more. Show 2000 more**, which
  lengthens that list (under Points as well, which used to stop at 500).

**Taking points out of a group.** With survey points selected, the
right-click menu (Prospector and drawing) now has **Remove from Point
Group ▸**, listing the groups that hold any of them by number.
`REMOVEPOINTSFROMGROUP` (`REMOVEFROMGROUP`) does the same from the
command line. A number only undoes a number: a point the group finds by
its description stays in it, and the command line says so (`Point group
Curb: the selected point is in it by description (TC*), not by number,
so it stays.`). `_All Points` holds every point and gives none up.

**Several grips, one stretch.** Shift on a grip of a selected object
gathers it, as AutoCAD's Shift does: it turns red, and so does every
other grip at the same place (the corner of a rectangle and the end of a
line that meets it are two grips). Shift on a gathered grip lets it go.
A drag on any gathered grip then moves them all by the same amount, as
one undo step, with the usual object snap on the grip being dragged.

![Three grips of two objects gathered, shown red](docs/screenshots/grips-gathered.png)

- Ends, vertices, segment grips, arc grips and a circle's radius grips
  gather. A segment's grip stands for its two ends, and a vertex
  gathered twice (by itself and by a segment) moves once.
- A grip that moves the whole object is not gathered: Shift on it is for
  the selection, as before.
- A survey point or a structure comes first, as in picking: Shift on the
  end of a selected line that ends on a survey point puts the point in
  the selection, or takes it out. ⌘ always means the selection.
- Escape lets the gathered grips go and keeps the selection; a second
  Escape clears the selection. A plain drag on a grip that is not
  gathered stretches that grip alone and lets the others go.

**The list in the 3D view.** A click in the 3D view where more than one
object lies now lists them beside the pointer, as the plan does, with
the same Tab, Shift+Tab, Escape, row click and pointing (the object a
row points at lights up as the selected ones do). The click takes a
survey point before a line passing nearer and before the surface it
sits on, then solids, lines, surfaces and point clouds in the order the
3D pick has always used. The list goes when the view is turned, panned
or zoomed, and `SC` / `SELECTIONCYCLING` turns it off in both views.
Inside a command's `Select objects:` it works on what the command is
gathering.

![A survey point and the surface under it, listed in the 3D view](docs/screenshots/pick-list-3d.png)

**The Agent Connector** has `set_point_group`: it makes a point group or
changes the one of that name (points in or out by number, the
description it looks for, a new name), and names the points that stay in
because their description fits. `list_points` with a group's name lists
what it holds, and `get_drawing` now gives each group's description.

Checked headless through the views' own mouse and key handling
(`@clickplan x,y,shift`, `@dragplan x1,y1 x2,y2`, `@click3d`,
`@presskey3d tab`, `@choose3d n[,hover]`) and the Prospector's own state
(`@listopen Name`, `@listselectgroup Name`). The Prospector's triangles
and its right-click menus are SwiftUI's and were not clicked by a
script; a selected row draws as a black bar in an offscreen capture,
which is the capture and not the app.

Not done: gathered grips are a plan view matter (the 3D view has no
object grips); a point cannot be shut out of a group that finds it by
description (Civil 3D's Exclude tab).

Scripts: `docs/scripts/point-group-folders-demo.txt`,
`docs/scripts/grips-gathered-demo.txt`,
`docs/scripts/pick-list-3d-demo.txt`.

## Showing and hiding objects

Every larger object has an **eye** beside it in the Prospector: point
groups, surfaces, alignments, superlines, corridors, pipe networks, blocks, external
references, PDF underlays and point clouds. Click it and the object is switched off: it
stays in the drawing and keeps working (a hidden ground still gives pipes
their cover, profiles and volumes still use it), but it is not drawn in the
plan view, the 3D view or on plan sheets, cannot be picked or snapped to,
and is left out of quick profiles. Click again and it is back. The eye on a
collection's heading (Surfaces, Blocks…) switches everything in it off, or
everything back on when all of it is off; the same Hide / Show is in each
object's right-click menu. A hidden block hides every reference to it in
model space; a hidden pipe network hides its pipes and structures.

![Eyes in the Prospector](docs/screenshots/prospector-eyes.png)

**Superlines, site by site.** The Prospector has a **Superlines** branch, with a group for each site that
has any. Every superline has an eye, each site has one for all of its superlines, and the Superlines
heading has one for every superline in the drawing. A hidden superline stays in its site, in the
surfaces it is a breakline of and under the hardscapes built on it; it is not drawn in the plan view or
the 3D view, and cannot be picked, snapped to or caught by a selection window. Each superline's
right-click menu (Hide / Show, Elevation Editor, Add to Surface as Breakline, Zoom to, Delete) is here
too, and a site's has Create Superline. Sites keeps the parcels and grading groups. On the command
line, `OBJECTOFF` / `OBJECTON` take a superline's name, a site's name (every superline in it) or
`superlines`. `docs/scripts/superlines-prospector-demo.txt` makes two sites' worth and hides a site, then
one line.

![Superlines by site, one switched off](docs/screenshots/superlines-prospector.png)

**Point groups.** The eye on a point group takes that group's points off:
they stay in the drawing, in their surfaces and in the point list, but are
not drawn, labelled, picked or snapped to, in the plan view, the 3D view
and on sheets. The rule is one sentence: *a point is drawn while every
group it belongs to is on*. So Ground off hides the ground shots even
though they are also in `_All Points` and in the group their import made;
`_All Points` off hides every point; the eye on the Point Groups heading
switches them all.

![Ground switched off](docs/screenshots/point-group-eyes.png)

Because points sit in several groups at once, the eyes cannot say "only
this group". That is **Show Only These Points** in a group's right-click
menu (`POINTGROUPONLY`): every point outside the group is hidden for now,
the status bar counts them, and End Object Isolation brings them back.
(Civil 3D does both jobs with the point group display order and a "no
display" style; here an eye means the same thing wherever the group is in
the list.)

![Only the trees](docs/screenshots/point-group-only.png)

What is hidden is **saved with the drawing** (`hidden` in the `.civil`
file, a list of object ids) and each change is one step in Edit ▸ Undo.
This is separate from Hide Objects / Isolate (Modify tab), which hide
picked objects until End Object Isolation and are not saved, and from
unloading a reference or point cloud, which drops it from memory.

`OBJECTOFF` and `OBJECTON` do the same by name on the command line: a name
(`FG`, `Ground`), a kind (`point groups`, `surfaces`, `blocks`, `pdfs`,
`references`, `point clouds`, `alignments`, `corridors`, `networks`) or `*`
for everything, which is how a
script or an agent (`run_command`) switches things; `get_drawing` lists
what is hidden. `docs/scripts/object-visibility-demo.txt` is the headless
check (`CIVILSTUDIO_SNAPSHOT_EXPAND=1` opens Surfaces and Pipe Networks in
the Prospector for a capture); `docs/scripts/point-groups-eye-demo.txt`
does the same for point groups, with `-POINTGROUP` (a name, then the
description its points match, such as `GND*`) making the groups. Not done:
eyes for sites, parcels and the derived corridor and grading surfaces; a
reference's own point groups follow the reference's file, not the host's
Prospector; a block nested inside
another block is not hidden when its definition is switched off; a hidden
object is still written by DXF, DWG, IFC and LandXML export.

## Volume units and report PDFs

**One volume unit for the whole drawing.** Toolspace ▸ Settings ▸ Drawing
Settings ▸ **Volume units** (or `VOLUMEUNITS`: cubic **Y**ards, cubic
**F**eet, cubic **M**etres) sets the unit every volume is shown in: the
Volumes Dashboard, Compute Materials and the corridor and grading earthwork
in the Properties panel, Trench Materials, the messages on the command line,
`civilstudio info`, every report, and what an agent is told. A foot drawing
starts in **cubic yards** and a metric one in cubic metres; the choice is
saved with the drawing (`volumeUnitChoice` in the `.civil` file, absent
until something other than the usual unit is picked, so a drawing that
changes between feet and metres keeps following its linear unit). Before
this the Volumes Dashboard and the corridor reports showed the drawing's
units cubed (cubic feet in a foot drawing) while Trench Materials showed
cubic yards.

![Volumes Dashboard](docs/screenshots/volumes-dashboard.png)

**Every report saves as a PDF.** Volumes Dashboard, Compute Materials,
Takeoff, Trench Materials, Alignment Report, Parcel Report, Stakeout Report
and the FF/FL report each have **Save PDF…** beside Copy as CSV and Save
CSV… (the Volumes Dashboard, Compute Materials, Alignment and Parcel reports
had no export at all before). The PDF is a letter page with the report's
title, what it is about, its facts and tables and notes, and a footer with
the drawing, the date and the page number; a long table runs onto more
pages with its column names repeated, and a table too wide to read upright
turns the page on its side.

![A report as a PDF](docs/screenshots/report-pdf-trench.png)

Underneath, every report is one `ReportDocument` (`CivilCore/Reports`: a
title, facts, tables, notes) that can be shown, written as text or CSV, or
printed by `ReportPDF` (CoreText, no AppKit, so the CLI and the agent tools
print the same page the app does). The takeoff and trench CSV now quote
cells that hold an inch mark or a comma (`"12"" Storm RCP"`), which used to
split a column.

**For agents**: `create_report` returns a report as text and, when the user
asks for a file, saves the PDF (and CSV) at a path or beside the drawing
(`"pdf": "auto"`); `set_unit` takes `volume_unit`, and `get_drawing` says
which unit is in force. `docs/scripts/reports-demo.py` builds a small job
through the tools and makes the volumes, takeoff and trench PDFs
(`docs/screenshots/report-pdf-volumes.png`, `report-pdf-trench.png`).
`ReportTests` covers the unit conversions and the default, the saved choice,
the report model and its CSV round trip, the PDF's pages, and the agent
tool. Not done: an app-wide default volume unit for new drawings (each
drawing starts from its linear unit), and report PDFs carry no company name
or logo.

## Plan sheets and PDF export

A **plan sheet** is a page with a border, a title block and any number of
**views** (Civil 3D's layouts with viewports, and Plan Production's sheets).
Sheets, title blocks, images and sheet templates are kept in the drawing
(`Project.sheets`, `titleBlocks`, `sheetImages`, `sheetTemplates`;
`Model/PlanSheet.swift`, `Model/SheetTitleBlocks.swift`) and exported as a
PDF sheet set. The tools are on Output ▸ Plan Sheets.

**Views.** Each view is a rectangle of the page with an optional label under
it (title, scale, and a detail bubble with the detail and sheet numbers):

- **Plan**: the model at a plan scale (1" = 10' … 500' in foot drawings,
  1:50 … 1:5000 in metre drawings, or any typed scale), centred on a point
  and optionally turned, with a north arrow, graphic scale and background
  map. It is drawn by the plan view's own code, so everything the plan shows
  is on the sheet as vectors (point clouds, underlays and map tiles as
  images). A plan view pointed at details drawn in model space is a detail.
- **Profile**: the alignment's ground and design profiles over a station
  range, on a station and elevation grid, with PVIs, grades and the pipe
  networks that reference the alignment; horizontal scale and vertical
  exaggeration (Fit Vertical picks the largest usual one that shows it all).
- **Quick Profile**: every surface, and the point cloud points within a
  slab, along a line drawn in the plan view (`CREATEQUICKPROFILE`), on the
  same grid as a profile. The view keeps the line, so it is recomputed when
  the sheet is drawn and needs no alignment; From and To limit it to a
  stretch of the line.
- **Section**: every surface (ground, corridor top and datum, grading) cut
  across the alignment at a station, with left and right swaths.
- **3D View**: the 3D model view (surfaces, pipes, structures, point clouds)
  from a turn and tilt, framed to fit, as an image; or, when a window of the
  3D view was picked, the model seen from where the view was, looking through
  that window (`SheetCamera`: eye, aim point, angle and shape).
- **Image**: a PNG, JPEG, TIFF, PDF or SVG imported into the drawing (a PDF
  stays vector). **Notes**: wrapped text at a text height. **Sheet Index**:
  every sheet's number and title. **Blank**: an empty labelled box, the
  starting point of a detail.

**Making sheets.** **New Sheet** (`CREATESHEET`, `NEWSHEET`) opens a dialog
instead of asking on the command line: the layouts as pictures of the page
(Plan, Plan and Profile, Plan with 3D View, Cross Sections 3 × 2 with
stations spread along the alignment, Detail Sheets 2 × 2, 3 × 2 and 4 × 3 of
numbered detail boxes, Notes and Details, a Cover Sheet with title, site map
and sheet index, and your saved templates), then number, title, paper,
orientation, title block, what the plan shows (the whole drawing or what the
plan view shows now), its scale (fit, or a standard scale) and the alignment
for profiles and sections. **Pick a Window in the Plan View** closes the
dialog, takes two corners (`SHEETWINDOW`) and makes the sheet with those
choices. **Sheets Along Alignment** (`SHEETSALONGALIGNMENT`, Civil 3D's
Create View Frames and Create Sheets) opens the same dialog with "A series
of sheets along it" on: plan, or plan and profile, sheets that follow an
alignment at a scale, each turned so its stretch runs left to right and
overlapping the next by a tenth; where two sheets meet, each plan gets a
**match line** across the alignment with its station and the sheet to turn
to, and the profile under a plan covers the same stretch at the same scale.
Any sheet can be saved as a **template** (paper, title block and views) and
new sheets started from it. The typed versions remain for scripts as
`-CREATESHEET` and `-SHEETSALONGALIGNMENT`.

**Putting a view on a sheet.** The plan view (top right corner), the profile
view and the 3D view each have a **To Sheet** menu with two lists of the
sheets to send it to (New Sheet, or any sheet in the drawing):

- **All of what the view shows**: the plan area at the nearest standard scale
  that shows it, the alignment's profile or the quick profile on screen, or
  the whole model from the angle the 3D view is turned to (`PLANTOSHEET`,
  `PROFILETOSHEET`, `MODELTOSHEET`).
- **A part picked on screen**: *A Window I Pick in the Plan View* takes two
  corners and makes a viewport of exactly that window at the nearest standard
  scale (`PLANWINDOWTOSHEET`); *A Stretch I Drag in the Profile View* outlines
  the profile view, takes a drag across it (or `start,end` typed) and shows
  that stretch of the alignment's profile or the quick profile
  (`PROFILERANGETOSHEET`); *A Window I Drag in the 3D View* takes a window of
  the 3D view, switching to Plan + 3D if the 3D view is hidden, and keeps its
  shape (`MODELWINDOWTOSHEET`). Esc cancels a pick.

Where the view lands: it fills the first empty detail box; else it goes into
a sizeable empty area of the page (a profile takes the top of it); else it
makes room, a profile docking along the bottom and a plan or 3D view down
the right, with the views already there squeezed (a plan then shows less at
the same scale, and a profile moves to the next scale that still shows all
of it). The manager then opens on the new view. The same choices are on
Output ▸ Plan Sheets ▸ Add View to Sheet, the app menu, the plan and 3D
right-click menus (Add This View / Add a Window to a Sheet) and the
manager's Views "+" menu, where a pick closes the manager and reopens it on
the new view. Typed without a menu, the commands use the sheet last worked
on, else a new one.

**Plan Sheets** (`SHEETS`) is the manager: the sheets on the left; a live
preview of the selected sheet's PDF page in the middle, where a click
selects a view, a drag moves it and its lower-right corner resizes it
(snapped to an eighth of an inch); and on the right the Sheet tab (number,
title, paper from ANSI A–E, ARCH C–E and ISO A4–A0, orientation, title block
layout and values, Save as Template) or the Views tab (the view list with
add, duplicate, remove and Arrange from a layout, and the selected view's
settings and position).

**Title block builder** (`TITLEBLOCK`, or the Title Blocks mode of the
manager). A title block is a strip along the bottom of the border or a
column down its right side, divided into cells. Three are built in (Standard
Strip, Strip with Logo, Right Side Block); Duplicate copies one into the
drawing to edit. Click a cell in the preview, then set what it holds: a
sheet field (project, client, company, sheet title, sheet number, sheet n of
N, scale, date, drawn by, checked by, revision, drawing name), fixed text, or
an image; its small caption, text height, weight and alignment; and Split
Left | Right, Split Top | Bottom or Delete to shape the grid (a deleted
cell's space goes to the neighbour sharing its edge; the cell rectangle can
also be typed in per cent). **Import Logo…** brings a PNG, JPEG, TIFF, PDF or
SVG into the drawing and fits it in the cell (`-SHEETLOGO path` does it from
the command line, copying a built-in block first). Use on This Sheet / All
Sheets applies a block; sheets keep their views in place when a block's edge
or size changes. The Library menu saves a block with its logos on this Mac
and adds it to other drawings.

**Export PDF** (`EXPORTPDF` / `PLOT`, or Export This Sheet / Export All in
the manager; `-EXPORTPDF` takes a typed path, a bare file name landing next
to the drawing) writes one PDF with a page per sheet at true paper size. The
page is white with ACI 7 drawn black, and nothing of the screen (grid,
selection, grips, command previews) is plotted; the export waits for point
cloud nodes and map tiles to load.

The plan view outlines every plan view of every sheet as a dashed purple
frame with its sheet number (switch in the manager). `PlanSheetRenderer`
composes the page; `PlanNSView.configureForPlot` and
`ModelSCNView.configureForPlot` put the plan and 3D views in plot mode
(`docs/screenshots/new-sheet-dialog.png`, `to-sheet-buttons.png`, `sheet-view-grabbed.png`,
`plan-sheet-picked-views.png`, `profile-stretch-pick.png`,
`plan-sheet-quick-profile.png`, `plan-sheets-manager.png`, `title-block-builder.png`,
`plan-sheets-frames.png`, `plan-sheet-cover.png`,
`plan-sheet-plan-profile.png`, `plan-sheet-3d.png`,
`plan-sheet-sections.png`, `plan-sheet-details.png`,
`plan-sheet-pointcloud.png`; `docs/scripts/plan-sheets-demo.txt`,
`sheet-grab-demo.txt`, `sheet-pick-demo.txt`; headless:
`CIVILSTUDIO_SNAPSHOT_SHEET=newSheet`, or `planSheets` with
`CIVILSTUDIO_SNAPSHOT_SHEETS=views|builder`; the script directive
`@grab plan|profile|3d[,new]` does what To Sheet does for the sheet last
worked on or a new one, and `@profiledrag fx1,fx2` and
`@window3d fx1,fy1,fx2,fy2` drag across the profile view and the 3D view
with real mouse events (fractions of the view) to answer the pick prompts;
command-line helpers
`-TITLEBLOCK name`, `-SHEETLOGO path`, `-SHEETFIELD field value`). Not yet:
plot styles (monochrome, lineweights), free-form lines and text drawn on the
sheet itself, and profile or section views with data bands.

## The ribbon

The ribbon is data: a catalog of every button and control (each command has
one identity however many tabs show it) and a layout of tabs, panels and
items that the ribbon draws from (`Views/Ribbon/RibbonCatalog.swift`,
`RibbonConfig.swift`, `RibbonBar+Items.swift`). The layout it ships with has
eleven tabs: **Home** (Palettes, Create Ground Data, Create Design, Profile &
Section Views), **Design** (Surfaces, Alignments & Profiles, Corridors,
Sites, Pipe Networks), **Survey** (Points with Stakeout, COGO, Feature Codes,
Surfaces), **CAD** (Draw, Modify, Layers, Drafting), **Insert** (Block,
Reference, PDF, Import, Location), **Point Cloud** (Point Cloud, Display,
Crop, Select Points, Selected Points, Extract, Ground), **Modify** (Edit
Elevations, Edit Geometry, Ground Data, Design), **Analyze** (Inquiry,
Surfaces, Pipe Networks), **Reports** (Pipe Networks, Volumes and Materials,
Design, Survey), **View** (Display, Model Viewports, Navigation, Visibility,
Background Map, Appearance, Profile View) and **Output** (Export, Plan
Sheets). Every
button has a tooltip. When a tab is wider than the window, panels fold from
the right into one button that opens the panel in a popover (as AutoCAD's
ribbon does), so nothing is ever scrolled out of sight
(`docs/screenshots/ribbon-cad-1440.png`, `ribbon-view-1440.png`,
`ribbon-pointcloud-1680.png`).

**Customize Ribbon** (`CUI`; the sliders button at the right end of the tab
strip, a right-click on the ribbon, or View ▸ Appearance ▸ Customize Ribbon)
edits the whole ribbon in four lists: the tabs, the panels of the selected
tab, the buttons and controls of the selected panel, and the catalog of
everything that can be placed, which is every built-in button and control
plus every command the command line knows. Tabs can be renamed, reordered,
hidden, added and deleted; panels renamed, reordered, added, deleted and
moved to another tab; items reordered, moved to another panel, removed,
given their own label and SF Symbol, made large or small, and set to start a
new column (small items stack three to a column). Drag rows or use the
arrows. The catalog is searchable, shows how often each item is used and can
list only the unused ones; a double-click adds an item to the selected
panel. The shipped layout repeats many buttons across tabs (Home mirrors the
others): the header counts the duplicate placements, each duplicated row
shows ×n with the places it also appears, and **Remove Duplicates** keeps
either the first place each button appears (Home keeps its buttons) or the
last (the specialised tabs keep theirs). Apply shows the draft on the ribbon,
Done applies and closes, Reset to Default restores the shipped layout, and
Import / Export read and write the layout as JSON. The layout is kept in the
preferences once it differs from the default. A saved layout still receives
buttons that join the default layout in a later version: each is added once,
in the panel where the default has it, after the nearest neighbour that is
still there, and the command line says what the ribbon gained; an item you
then remove stays removed (`RibbonCatalog.layoutVersion` and `additions`,
`RibbonConfig.addNewItems`)
(`docs/screenshots/ribbon-customize.png`, `ribbon-home-deduplicated.png`;
headless: `CIVILSTUDIO_SNAPSHOT_SHEET=customizeRibbon`,
`CIVILSTUDIO_SNAPSHOT_RIBBON=dedupeFirst|dedupeLast|saved`; captures draw
the default layout, or with `saved` the layout in the preferences as the app
would load it, and never save one).

## Headless UI check

Set `CIVILSTUDIO_SNAPSHOT=/path/out.png` (and optionally
`CIVILSTUDIO_SNAPSHOT_SELECT=alignment|surface|point|corridor|assembly|parcel|featureline|grading|network|pipe|structure|entity|entities|insert|block|xref|pdf|pointcloud`,
`CIVILSTUDIO_SNAPSHOT_LAYOUT=plan|planAndModel|model`, `CIVILSTUDIO_SNAPSHOT_TAB=home|view|…`,
`CIVILSTUDIO_SNAPSHOT_SIZE=1680x1050`, `CIVILSTUDIO_SNAPSHOT_SHEET=elevationEditor|superlinesFromObjects|layerProperties|draftingSettings|pipeRunElevations|pipeCatalog|structureCatalog|takeoff|volumes|createSurface|createPointGroup|descriptionKeys|setLocation|stakeout|stakeoutReport|trenchTemplate|trenchMaterials` to capture a sheet, `CIVILSTUDIO_SNAPSHOT_TOOLSPACE=settings`, `CIVILSTUDIO_SNAPSHOT_IMPORT=file.xml|.dxf|.ifc`, `CIVILSTUDIO_SNAPSHOT_THEME=light|dark`) when launching the app binary with a
document path; it renders the window (compositing the SceneKit view) to the
PNG and quits. `CIVILSTUDIO_SNAPSHOT_SCRIPT=file` feeds a command-line script
first (one entry per line, blank line = Return, `@pick x,y` picks an object,
`@zoom` zooms to the drawing's extents with nothing selected; `@wheel n` rolls the mouse wheel n notches and `@wheel px,precise` swipes a trackpad;
`@wheel3d` does the same in the 3D model view (`@wheel3d n,fx,fy` or `@wheel3d n,point` dollies about that spot or object and logs what it anchored on, as in `docs/scripts/zoom3d-demo.txt` and `zoom3d-cloud-demo.txt`); `@orbit3d spot,dx,dy[,hold]` and `@pan3d spot,dx,dy` drag the 3D view from a spot (`fx,fy` or an object: `pipe`, `structure`, `surface`, `point`, `entity`, `alignment`, `superline`, `cloud`, and the places snaps land, `rim`, `rim2`, `rim3`, `sump`, `invert`, `top`, `vertex`) and log what was held and where it sat on screen before and after, `@hover3d spot` logs the object snap a click there would take (more spots on the first hardscape: `hstop`, `hsgrade`, `hssub`, `hsmid`, `hsside`, `hsnear`, `curbtop`, `curbnear`, `boxcorner` on a structure, `snap:words` for the first place on the snap list with those words in its name, and `circle:words` for a spot on a round part's circle so named), `@osnap3d NEA|END|…|off` sets a one-shot object snap for what follows, `@projection3d orthographic|perspective` switches the projection, `@check3d [spot]` logs where the view's own arithmetic and SceneKit put the same point of the model (they must agree), `@cam3d` logs the camera, `@frame3d [selection]` zooms to extents or to the selection, and `@bench3d` times the snap and zoom lookups (`docs/scripts/nav3d-demo.txt`); `@surface name` creates a surface from the
selection; `@cs CODE` ties the drawing to a catalog coordinate system (e.g. `CO83-C`), `@location lat,lon[,rotation]` anchors a local coordinate system at the drawing centre
(`CIVILSTUDIO_SNAPSHOT_MAP` names the tile source, `CIVILSTUDIO_SNAPSHOT_DELAY` adds seconds for tiles to load; `CIVILSTUDIO_SNAPSHOT_XREF=path[,overlay][,x,y]` attaches a reference before the script runs and `@select xref` selects it; `CIVILSTUDIO_SNAPSHOT_PDF=path,page,ax,ay,bx,by,wx1,wy1,wx2,wy2` places a PDF sheet by two points and `@select pdf` selects it; `CIVILSTUDIO_SNAPSHOT_POINTCLOUD=file.copc.laz[,x,y]` attaches a point cloud (a plain LAS/LAZ is indexed first) and `@select pointcloud` selects it; sheets `pointCloudManager`, `pointCloudStyle`, `attachPointCloud`, `createSurfaceFromPointCloud`, `exportPointCloud`, `classifyPointCloud`, `autoClassifyPointCloud`, and `@autoclassify` runs Auto Classify on the first cloud there and then; `CIVILSTUDIO_SNAPSHOT_PCSURFACE=spacing[,ground|classified|lowest|nearest]` builds a surface from the first cloud, `CIVILSTUDIO_SNAPSHOT_PCCLASSIFY=tolerance` then classifies the cloud's ground against it, and `@samplelines interval,left,right[,station]` adds a sample line group to the first alignment; `@hardscape [n][,finish][,subgrade]` builds a hardscape on the first closed superline without one (section n of the list, the surfaces named), `@select hardscape` selects the first and `@deselect` clears the selection; sheets `hardscape`, `hardscapeReport`, `formwork`; `@stakeout interval,offset[,vertical[,NSEW]]` stakes the selection (the letters are the structure offset directions) and `@trench [interval]` saves the stock trench template on the first network and builds its surfaces; `@click3d fx,fy[,shift]` clicks the 3D view at a fraction of its size and `@click3d pipe|structure|surface|point|entity|alignment|superline[,shift]` clicks where that object projects, logging what was picked; `@pcselect x1,y1,x2,y2[,remove]` adds a plan window to the point cloud selection (`CIVILSTUDIO_SNAPSHOT_PANEL=pointCloudClasses` opens the floating classes panel, which the capture draws over the window) and `@pcselect3d fx1,fy1,fx2,fy2[,remove]` a window of the 3D view, logging the loaded points inside); `@bench [frames]` times redraws of the plan view pass by pass and `@benchmove [moves]` times mouse moves across it (see Drawing speed with many points); `@wait` lets the UI render before the
next line, `@field <shown> <typed>` types into the properties-panel field showing a
value, `@describe` logs the selected object;
for point clouds, `CIVILSTUDIO_SNAPSHOT_POINTCLOUD=path[,x,y]` and `…_POINTCLOUD2` attach clouds before the script,
`@autoclassify` runs Auto Classify, `@cloudmove dx,dy,dz[,turn°[,lean°]]` moves the first cloud as registration does,
`@cloudz x,y[,tolerance]` logs the cloud point nearest a position, `@cloudfit distance[,level]` and `@cloudgap` fit the
first cloud to the second and measure the gap, `@cropgrip plan,grip,x,y` / `@cropgrip 3d,grip,dx,dy` drag a crop box
grip and `@cropcount` counts the points showing, and `@linez [x,y]` logs the selected superlines' vertex counts,
elevation ranges and the vertex nearest a position; `@heights` logs the height of each selected object, or of
every plain entity, superline and point cloud when nothing is selected; `@clickplan x,y` during a point prompt
takes the object snap under it, height and all, as a real click does, and `@grip` drops onto the snap at its target)
and `CIVILSTUDIO_SNAPSHOT_LOG=file` saves the resulting command history, so
drawing and editing commands can be verified without a mouse:

```bash
CIVILSTUDIO_SNAPSHOT=/tmp/cad.png CIVILSTUDIO_SNAPSHOT_SCRIPT=docs/scripts/cad-demo.txt CIVILSTUDIO_SNAPSHOT_LOG=/tmp/cad.log CIVILSTUDIO_SNAPSHOT_SIZE=1680x1050 "$DERIVED/Build/Products/Debug/CivilStudioDesktop.app/Contents/MacOS/CivilStudioDesktop" "Drawing.civil"
```

## Status

Verified against the Civil 3D 2025 tutorial data: points (PENZD/PNEZD/ENZ),
TIN surfaces with contours and statistics, LandXML import/export (including
compound curves and clothoid spirals, which are kept as imported entities),
PI-based alignment layout with station labels, surface and layout profiles
with parabolic curves, sample lines and sections, grid volumes.

Second slice: assemblies with stock subassemblies, corridors (feature lines,
Top/Datum surfaces, average-end-area earthwork), sites with parcels (segment
bearings, reports), feature lines with an elevation editor, grading criteria
and grading-group surfaces with volumes, gravity pipe networks, LandXML
parcels and pipe networks, and a SceneKit 3D model view with elevation
shading. Corridor and grading surfaces are derived objects that rebuild
automatically.

Fourth slice: pipe networks redone as pipe runs with a Pipe Catalog, a
Structure Catalog with a parts builder, structure inverts, takeoff, and IFC4
in/out; surfaces built from definitions with breaklines (constrained
Delaunay) and add-to-surface menus; Design and Survey ribbon tabs with COGO
commands and description keys; background map tiles through a drawing
coordinate system (local, UTM, TM, LCC); multifunctional grips.

Third slice: the AutoCAD command layer. Command line with prompts, options,
aliases and autocomplete; drawing commands (LINE, PLINE with arcs, CIRCLE,
ARC, RECTANG, POLYGON, POINT, TEXT, XLINE, RAY, DIVIDE, MEASURE, Create
Points); modify commands (ERASE, MOVE, COPY, ROTATE, SCALE, MIRROR, OFFSET,
TRIM, EXTEND, FILLET, CHAMFER, BREAK, JOIN, EXPLODE, LENGTHEN, STRETCH, ARRAY,
ALIGN, REVERSE, PEDIT, Insert/Delete PI, MATCHPROP) that also act on Civil 3D
objects; superline elevation editing (Elevation Editor panorama, Quick
Elevation Edit, Set Grade, Raise/Lower, Create Superlines from Objects);
inquiry (DIST, AREA, ID, LIST); layers with a Layer Properties
Manager and the LAY* commands; ZOOM/PAN/UNDO/REDO; object snaps, ortho,
dynamic input, grips, window/crossing selection; Civil 3D transparent
coordinate commands; DXF import/export. Verified by running
`docs/scripts/cad-demo.txt` headlessly (`docs/screenshots/cad-tab.png`, `cad-commands.png`,
`entity-grips.png`).

Not implemented yet: pressure networks, survey database, styles and label
system, plan production, intersections and superelevation, DWG I/O, blocks,
hatches and dimensions.
