# Civil Studio Desktop

A native macOS recreation of the core of Autodesk Civil 3D, designed from an
REA (Reverse Engineer Anything) analysis of the Civil 3D 2025 installation.
See `docs/REA-ANALYSIS.md` for the analysis and the feature mapping.

## Layout

- `Packages/CivilCore` — Swift package with the civil object model and
  algorithms (COGO points, TIN surfaces, contours, alignments, profiles,
  sections, volumes) plus LandXML and point-file I/O. No UI dependencies.
- `App/` — SwiftUI macOS application (Toolspace, ribbon, plan view, profile view).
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
draw an alignment by picking PIs in the plan view, then create a surface profile.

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

## Headless UI check

Set `CIVILSTUDIO_SNAPSHOT=/path/out.png` (and optionally
`CIVILSTUDIO_SNAPSHOT_SELECT=alignment|surface|point`) when launching the app
binary with a document; it renders the window to the PNG and quits.

## Status

First slice, verified against the Civil 3D 2025 tutorial data: points
(PENZD/PNEZD/ENZ), TIN surfaces with contours and statistics, LandXML
import/export (including compound curves and clothoid spirals, which are
kept as imported entities), PI-based alignment layout with station labels,
surface and layout profiles with parabolic curves, sample lines and sections,
grid volumes. Corridors, assemblies, pipe networks, parcels, grading, survey
database, styles and DWG I/O are not implemented yet.
