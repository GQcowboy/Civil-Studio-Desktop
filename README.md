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
Materials), Parcels and Feature Lines by picking vertices, a Grading from a
feature line, and a Pipe Network by placing structures. The View tab (or the
cube button in the status bar) switches the model space to Plan + 3D or 3D.

## Headless CLI

`Packages/CivilCore` also builds a `civilstudio` command (the Civil Studio
equivalent of `accoreconsole`):

```bash
cd Packages/CivilCore && swift build -c release --product civilstudio
```

```bash
Packages/CivilCore/.build/release/civilstudio import "EG Surface and Alignment.xml" -o demo.civilstudio --imperial
```

```bash
Packages/CivilCore/.build/release/civilstudio import points.txt --surface EG -o demo.civilstudio
```

```bash
Packages/CivilCore/.build/release/civilstudio info demo.civilstudio
```

```bash
Packages/CivilCore/.build/release/civilstudio build-sample demo.civilstudio -o design.civilstudio
```

`build-sample` adds a Basic Road assembly, a corridor, four parcels, a graded
building pad and a storm network to a drawing that has a surface and an
alignment; `info` then prints corridor and grading volumes and pipe slopes.

## Headless UI check

Set `CIVILSTUDIO_SNAPSHOT=/path/out.png` (and optionally
`CIVILSTUDIO_SNAPSHOT_SELECT=alignment|surface|point|corridor|assembly|parcel|featureline|grading|network|pipe`,
`CIVILSTUDIO_SNAPSHOT_LAYOUT=plan|planAndModel|model`, `CIVILSTUDIO_SNAPSHOT_TAB=home|view|…`)
when launching the app binary with a document; it renders the window
(compositing the SceneKit view) to the PNG and quits.

## Status

Verified against the Civil 3D 2025 tutorial data: points (PENZD/PNEZD/ENZ),
TIN surfaces with contours and statistics, LandXML import/export (including
compound curves and clothoid spirals, which are kept as imported entities),
PI-based alignment layout with station labels, surface and layout profiles
with parabolic curves, sample lines and sections, grid volumes.

Second slice: assemblies with stock subassemblies, corridors (feature lines,
Top/Datum surfaces, average-end-area earthwork), sites with parcels (segment
bearings, reports), feature lines with an elevation editor, grading criteria
and grading-group surfaces with volumes, gravity pipe networks (layout tools,
rules, profile projection, Manning capacity), LandXML parcels and pipe
networks, and a SceneKit 3D model view with elevation shading. Corridor and
grading surfaces are derived objects that rebuild automatically.

Not implemented yet: pressure networks, survey database, styles and label
system, plan production, intersections and superelevation, DWG I/O.
