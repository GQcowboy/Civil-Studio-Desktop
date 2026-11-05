# Point cloud support: research and recommendation

Written 2026-11-04 from a cited deep-research run (23 claims confirmed by
adversarial verification, 2 refuted) plus direct inspection of this
repository at commit b834f97. Sections marked **(unverified)** are domain
knowledge or inference that the research run could not confirm; treat them as
assumptions to validate during implementation.

## 1. What graphics the app uses today

| View | Framework | Notes |
|---|---|---|
| 3D model view | SceneKit (`ModelSCNView: SCNView`, `App/CivilStudioDesktop/Views/Model3D/ModelView3D.swift`) | SceneKit renders through Metal on every supported Mac, but the app has no `import Metal`, no `MTKView` and no `.metal` shader. MSAA 4×. |
| Plan view | Core Graphics (`CGContext` in `App/CivilStudioDesktop/Views/Plan/PlanCanvas.swift`) | Entirely CPU-drawn, per redraw. |
| Profile view | Core Graphics (`ProfileViewPane.swift`) | |

Two existing details matter for point clouds:

- COGO points are already drawn as SceneKit point primitives
  (`SCNGeometryElement` with `primitiveType: .point`, `pointSize`,
  `minimumPointScreenSpaceRadius`, `maximumPointScreenSpaceRadius`) at
  `ModelView3D.swift:429`.
- The 3D view already subtracts a local origin (the drawing's bounds centre)
  before converting doubles to `SCNVector3` (`ModelView3D.swift:175`, `:244`).
  That is the same technique a point cloud renderer needs for state-plane
  coordinates.

`CivilCore` is pure Swift with no third-party dependencies
(`Packages/CivilCore/Package.swift`), macOS 14 deployment target, Swift 5.9.

## 2. Test data on this Mac

`~/Documents/pix4dsurvey/AGHS/exports/AGHS_-_352982-…Point_Cloud_2025-05-02_09-11-06.laz`

| Property | Value |
|---|---|
| Size | 534 MB (LAZ) |
| Version / point format | LAS 1.4, PDRF 7 (XYZ, intensity, RGB, GPS time, classification) |
| Points | 70,690,160 |
| CRS | NAD83 / California zone 5 (ftUS) + NAVD88 (ftUS), WKT in VLRs |
| Extent | X 5,790,581–5,791,627; Y 2,236,445–2,237,485; Z 95–185 |
| Scale / offset | 0.0001 ft; offset 5,791,104 / 2,236,965 / 140 |
| Generator | PDAL / PIX4Dsurvey 1.68.1 |

At X ≈ 5.8 million, a Float32 has about 0.5 ft of resolution, so sending raw
coordinates to the GPU is not an option; a per-cloud (or per-node) origin is
mandatory. The file is also exactly the kind of input Civil 3D cannot open
without ReCap, which is a selling point if we read it natively.

## 3. Recommendation in one paragraph

Convert on import to a **COPC** file (Cloud-Optimized Point Cloud: a normal
LAZ 1.4 with an embedded octree) stored next to the drawing and referenced
from the `.civil` file the way xrefs and PDF underlays are. Decode with a
vendored **laz-perf** C++ target (Apache-2.0, 15 source files, no
dependencies). Render the cloud in the 3D view with a **custom Metal pass**
that is composited into the existing `SCNView` (keep SceneKit for everything
else), driven by a **Potree-style frustum-culled, screen-size-ordered octree
traversal under a point budget** so the frame rate is independent of the
cloud's size, with **Eye-Dome Lighting** for relief. Render the **plan view**
from the same Metal renderer with a top-down orthographic camera into an
image that the canvas draws under the entities, as the PDF underlay already
does. Every original point is preserved on disk at the file's own scale;
nothing is thinned permanently.

## 4. Evidence and reasoning

### 4.1 Rendering: Metal pass, not SceneKit points (confidence: medium)

- SceneKit can draw point clouds natively once all three point properties
  are set, and gives perspective-correct adaptive point size with a pixel
  clamp for free (Apple docs for `pointSize`,
  `minimumPointScreenSpaceRadius`). That is what the COGO point path uses.
- But Apple's own point-cloud sample ("Displaying a Point Cloud Using Scene
  Depth") renders with a custom Metal pipeline in an `MTKView`, never
  SceneKit, and the claim that SceneKit points are a viable *large-scale*
  baseline was refuted in verification (developer forum threads 94075 and
  780421 report point size being ignored; no evidence of per-node streaming
  or point budgets through SceneKit geometry).
- SceneKit cannot stream: every `SCNGeometry` is immutable once built, so an
  octree whose nodes come and go every frame would churn geometry objects.
  A Metal pass owns its `MTLBuffer`s per node and swaps them freely.
- **(unverified, to settle in the prototype)** How to composite: SceneKit
  exposes `SCNSceneRenderer.currentRenderCommandEncoder` inside
  `renderer(_:willRenderScene:atTime:)` / `didRenderScene`, which lets a
  delegate encode extra Metal draw calls into SceneKit's own render pass,
  sharing its depth buffer. The alternative is to render the cloud into our
  own colour+depth textures, run EDL there, and composite with a full-screen
  quad that writes depth, which also keeps SceneKit geometry correctly
  occluded. The second is the safer design and is what the plan proposes;
  the first is the fallback if the quad approach shows depth-precision
  seams. Migrating the whole 3D view to `MTKView` is not recommended: it
  throws away the working CAD scene for no gain.

### 4.2 Shading: Eye-Dome Lighting (confidence: high)

EDL is a screen-space pass that needs only the depth buffer: each pixel is
darkened when ring neighbours are closer to the viewer. No normals, no
preprocessing. Potree measured 0.35 ms at 1.8 megapixels with 4 samples on a
2016 notebook GPU, independent of point count (Schuetz 2016 thesis §6.1;
Boucheny and Ribes, Kitware 2011). It is the production standard in Potree,
CloudCompare, ParaView, CesiumJS and ArcGIS Pro. Raw LiDAR without it reads
as noise.

### 4.3 Level of detail: Potree's nested octree + point budget (confidence: high)

- Every point lives in exactly one node (no duplicates; the union of all
  nodes is the original data). Root spacing is the bounding cube width / 128,
  halved per level; internal nodes keep a point only if nothing is within the
  spacing, leaves hold the rest (Schuetz 2016 §3.2–3.3).
- Per frame: frustum-cull, order nodes by projected screen size
  (`screenHeight/2 · radius / (tan(fov/2) · distance)`), stop when the visible
  point sum exceeds a user-settable **point budget** or a node projects below
  a minimum pixel size. Only the 4–5 largest *missing* visible nodes are
  scheduled for loading per frame, and at most 2 GPU uploads per frame, so
  nodes about to leave the view never load (Potree `updateVisibility`).
- Render time is roughly linear in the budget (3 M points ≈ 15 ms on a 2016
  GTX 860M in WebGL). That linearity is the mechanism that makes "no
  degradation" possible: the budget, not the file, sets the frame cost.

### 4.4 Building the index on import: PotreeConverter 2.0 (confidence: high)

Three-step out-of-core pipeline (Schuetz, Ohrhallinger, Wimmer, CGF 2020):

1. **Chunking**: stream the input once into a 128³/256³/512³ counting grid
   (8 MB–536 MB of counters; 128 for < 100 M points, 512 for > 500 M), then
   once more to write chunk files of ≈ 10 M points.
2. **Indexing**: one thread per chunk, build a local octree in memory with
   ≈ 10k-point leaves, fill coarser levels bottom-up by subsampling
   (Poisson-disk gives the best-looking LOD; uniform random is fastest).
3. **Merging**: subsample chunk roots bottom-up into the global octree.

Throughput on an SSD: ≈ 6 M points/s (Poisson) to 9–11 M points/s (random)
on a 2020 Ryzen; an order of magnitude faster than PotreeConverter 1.x and
Entwine. RAM guideline ≥ 2 × threads × chunk size. The 70 M-point test file
should index in well under a minute on the M5 Max once decoding is parallel
**(unverified estimate)**.

### 4.5 On-disk format: COPC (confidence: high)

- A COPC file **is** a LAZ 1.4 file (PDRF 6/7/8, variable chunks) whose
  chunks are octree nodes. Any LAZ reader (LASzip, laz-perf, PDAL, LAStools,
  QGIS, CloudCompare) reads it sequentially; an octree-aware reader uses the
  hierarchy for subset reads. So the archival copy and the streaming index
  are **the same file**, and the user can hand it to any other tool.
- Info VLR (user `copc`, record 1, 160 bytes, first VLR at offset 375) holds
  centre, halfsize, root spacing (halved per level) and the root hierarchy
  page offset. Hierarchy VLR (record 1000) holds 32-byte entries
  (VoxelKey level/x/y/z, byte offset, byte size, point count; −1 = child
  page, 0 = empty). A reader bootstraps from the first 589 bytes plus the
  laszip VLR, then decodes any node's LAZ chunk by offset, so a memory-mapped
  file plus per-node decode is all the streaming layer needs.
- Entwine Point Tile is the directory-based predecessor with the same
  VoxelKey addressing; one traversal serves both. 3D Tiles `.pnts` was not
  found to add anything for a desktop app.
- LAZ is bitwise lossless against LAS. The only place fidelity can be lost
  is choosing the scale when quantising E57/PLY floating-point inputs; using
  the source's own scale (or 0.1 mm) makes that loss smaller than any survey
  instrument's noise.

### 4.6 Decoder: laz-perf, with LASzip as the alternative (confidence: high)

| | laz-perf | LASzip |
|---|---|---|
| Licence | Apache-2.0 since 2022-02-01 (pre-2022 snapshots are LGPL) | Apache-2.0 since January 2022 (LAStools/LASlib are **not**) |
| Size | 15 translation units, zero dependencies, C++11; compiles clean with Apple clang | Larger; CMake; plain C API |
| LAS support | PDRF 0–3, 6–8, variable chunks, COPC info VLR helpers (exactly what COPC needs) | PDRF 0–10, selective field decompression, LAX spatial index, LAS 1.5 (3.5.0, Dec 2025) |
| Used by | PDAL, copc-lib | LAStools, many GIS tools |

Vendor laz-perf as a C++ SPM target (`cxxLanguageStandard: .cxx17`) with a
small C-callable shim; no published `Package.swift` exists, so the wrapper is
ours. Writing COPC also needs a LAZ *compressor*, which laz-perf has.

### 4.7 Precision (confidence: low on specifics, the practice is standard)

The research refuted the specific "Potree stores 32-bit fixed point" claim,
so no numbers are cited. The safe design: keep LAS's int32 + double
offset/scale on disk, pick a Float32 origin per octree node (the node's
centre), and have the vertex shader add the node-local float position to a
camera-relative translation computed in double on the CPU each frame. The
existing 3D view's single bounds-centre origin is not enough for a cloud a
few kilometres across at 0.1 mm scale, hence per node.

### 4.8 What the research could not verify

No claims survived on: competitor feature sets, Apple Silicon memory and
throughput numbers, E57/PLY parsers, the 2D plan-view strategy, or civil
workflows (ground classification, surface from cloud, cross-sections, crop
boxes). The sections below fill those from the repo's own evidence and domain
knowledge, marked accordingly.

## 5. What Civil 3D 2025 ships (from `docs/evidence/ribbon-map.json`)

Civil 3D's point cloud support is Autodesk ReCap's: drawings attach `.rcp`
project and `.rcs` scan files, and LAS/LAZ/E57 must first be indexed by ReCap
("Launches ReCap to index scans and create and edit point cloud project
files"). Commands in the ribbon evidence:

- Attach Point Cloud (POINTCLOUDATTACH), Point Cloud Manager (scan and
  region visibility), Point Cloud ReCap.
- Stylisation: Point Cloud Style and Color Map (scan colour, elevation,
  intensity, classification, normal; custom ranges and class colours),
  Density and Realtime Density (percentage of the display limit).
- Cropping: Crop Rectangular / Polygonal / Circular, Crop Invert, Uncrop,
  3D cropping boundary, Create Mask from a solid or polygon.
- Create Surface from Point Cloud ("Creates a TIN surface from .RCP and .RCS
  format point clouds"), Add Points to a point cloud from a data source,
  Add/Remove C3D Properties (primitive ↔ Civil 3D point cloud).
- Extraction: Extract Center Line (cylindrical segment), Extract Corner,
  Extract Edge, extract 2D geometry for the active section plane; section
  objects can be created by clicking a point cloud segment.
- Object snaps: node, nearest, nearest plane, perpendicular, intersection,
  perpendicular to planar segment, nearest/perpendicular to edge.

**(unverified)** Trimble Business Center imports LAS/LAZ/E57/RCP directly,
offers automatic classification (ground, vegetation, buildings…), region
creation, feature extraction (poles, curbs, lines) and Create Surface from
point cloud by sampling; Carlson Point Cloud and CloudCompare offer similar
ground filters and decimation. These are the workflows users will compare us
against.

## 6. Proposed architecture

```
Packages/CivilCore
  Sources/LazPerf        C++ target: vendored hobuinc/laz-perf (Apache-2.0) + C shim
  Sources/CivilCore
    Model/PointCloud.swift        PointCloud { id, name, path (COPC, relative), crs, bounds,
                                   pointCount, placement, layer, crops: [CropBoundary],
                                   style: colourMode/ramp/pointSize/density, classification map }
    IO/LasReader.swift            LAS/LAZ/COPC header, VLRs (WKT CRS), chunk table, per-node decode
    IO/LasWriter.swift            LAZ/COPC writer (chunks per octree node, hierarchy VLR)
    IO/E57Reader.swift (slice 2)  E57 XML + binary section reader (CRC-32C pages; no Xerces)
    Algorithms/PointCloudIndexer  PotreeConverter-2.0 pipeline → COPC (counting grid, chunks, parallel local octrees, merge)
    Algorithms/PointCloudOctree   VoxelKey hierarchy, traversal with budget + frustum + min pixel size, 2D (ortho) traversal
    Algorithms/GroundFilter (s2)  progressive morphological / cloth-simulation ground classification
    Algorithms/CloudToSurface(s2) decimate (grid / Poisson) → Delaunay.triangulate → TinSurface
App/CivilStudioDesktop
  Document/PointCloudCache.swift  mmap COPC, LRU of decoded nodes (CPU) and MTLBuffers (GPU), background decode queue
  Render/PointCloudRenderer.swift Metal: per-node buffers, vertex shader (node origin + camera-relative double→float),
                                   adaptive point size, colour modes, crop boxes as clip planes, EDL post-pass
  Render/PointCloud.metal
  Views/Model3D/ModelView3D.swift SCNSceneRendererDelegate hook: composite renderer output (colour + depth quad)
  Views/Plan/PlanCanvas.swift     drawPointClouds: orthographic render → CGImage under the grid, cached per view transform
  Document/CadCommandsPointCloud  POINTCLOUDATTACH, PCMANAGER, crop/uncrop, style, density, CREATESURFACEFROMPOINTCLOUD…
  Views/Sheets/PointCloudSheets   Attach (import progress), Manager, Style/Color Map
```

Key behaviours:

- **Import** = index once. Attaching a LAS/LAZ/E57 shows a progress sheet and
  writes `<name>.copc.laz` next to the drawing (or in a user-chosen folder);
  attaching a file that is already COPC skips the build. The `.civil` file
  stores only the reference (like `ExternalReference` and `PdfUnderlay`),
  with a relative path, CRS, bounds and style. Format version 8.
- **Streaming**: `PointCloudCache` memory-maps the COPC file, decodes
  requested nodes on a background queue (laz-perf, one node per task, several
  in parallel), uploads at most N nodes per frame, and evicts least-recently
  used nodes beyond a byte budget (default a few hundred MB of GPU memory;
  Apple Silicon unified memory makes CPU→GPU upload a copy, not a transfer).
- **Budget**: default 5 M points on screen (Civil 3D's "density" slider maps
  to this), adjustable; the traversal guarantees the frame cost regardless of
  the file. During orbit/pan the budget can drop and climb back when the
  camera rests, as Potree does.
- **Colour modes**: RGB, intensity, elevation ramp, classification (ASPRS
  codes with Civil 3D-style class colours), single colour; EDL on/off and
  point size in the style.
- **Crops**: rectangular/polygonal/circular in plan and a 3D box, stored
  per cloud, evaluated in the shader as clip planes (so no re-indexing) and
  in the traversal as node culling.
- **Snapping**: node snap uses the loaded nodes' points nearest the cursor
  ray (3D) or window (plan); nearest-plane/edge snaps are slice 3.
- **Surface from point cloud**: traverse the octree at a user-chosen
  spacing (e.g. 0.5 ft) within an optional boundary, keep ground-classified
  points when the file has classification (or run the ground filter),
  decimate on a grid, then feed `Delaunay.triangulate`; the result is an
  ordinary `TinSurface` with a "point cloud" definition item so it can
  rebuild.
- **Cross-sections**: sample lines already cut surfaces; a cloud section
  extracts the points within ±swath of the sample line and draws them in the
  section view as dots (slice 2).

## 7. Slices

1. **Core + import + 3D** (biggest): laz-perf target, LAS/LAZ/COPC reader,
   COPC indexer and writer, `PointCloud` model, cache, Metal renderer with
   EDL composited into the 3D view, POINTCLOUDATTACH with progress, Point
   Cloud Manager and style sheet, Toolspace node, Inspector editor, plan-view
   underlay render, crop rectangular/polygonal/uncrop, node osnap, density.
   Verified against the 70.7 M-point AGHS file: steady frame rate while
   orbiting, no stalls on load, exact point count round trip.
2. **Civil workflows**: Create Surface from Point Cloud (with ground filter
   and decimation options), section views through the cloud, elevation
   ramps/classification colour map editor, 3D crop box, E57 and PLY import.
3. **Extraction and snaps**: extract edge/corner/centreline, nearest-plane
   snaps, add points to a cloud, export subsets (LAS/LAZ, PNEZD) and COGO
   points from picked cloud points.

## 8. Decisions needed before slice 1

1. Renderer hosting: Metal pass composited into the existing SceneKit view
   (recommended) vs migrating the 3D view to `MTKView`.
2. Storage: COPC sidecar next to the drawing (recommended; shareable,
   re-attachable, same file serves as archive) vs embedding points in
   `.civil` (would make drawings gigabytes and slow every save).
3. Decoder: vendor laz-perf (recommended) vs LASzip.
4. Slice boundaries above, in particular whether E57 belongs in slice 1.

## 9. Sources

- Apple, *Displaying a Point Cloud Using Scene Depth* (ARKit sample, Metal):
  https://developer.apple.com/documentation/arkit/displaying-a-point-cloud-using-scene-depth
- Apple, `SCNGeometryElement.pointSize` / `minimumPointScreenSpaceRadius`:
  https://developer.apple.com/documentation/scenekit/scngeometryelement/pointsize
- Apple Developer Forums threads 94075 and 780421 (SceneKit point size issues).
- Boucheny & Ribes, *Eye-Dome Lighting*, Kitware 2011:
  https://www.kitware.com/eye-dome-lighting-a-non-photorealistic-shading-technique/
- Schuetz, *Potree: Rendering Large Point Clouds in Web Browsers*, TU Wien 2016:
  https://www.cg.tuwien.ac.at/research/publications/2016/SCHUETZ-2016-POT/SCHUETZ-2016-POT-thesis.pdf
- Schuetz, Ohrhallinger, Wimmer, *Fast Out-of-Core Octree Generation for Massive Point Clouds*, CGF 2020:
  https://www.cg.tuwien.ac.at/research/publications/2020/SCHUETZ-2020-MPC/SCHUETZ-2020-MPC-paper.pdf
- Potree and PotreeConverter sources: https://github.com/potree/potree, https://github.com/potree/PotreeConverter
- COPC specification: https://copc.io/ ; EPT: https://entwine.io/en/latest/entwine-point-tile.html
- laz-perf: https://github.com/hobuinc/laz-perf (COPYING: Apache-2.0)
- LASzip: https://github.com/LASzip/LASzip (COPYING.txt, CHANGES.txt, dll/laszip_api.h)
- copc-lib: https://github.com/RockRobotic/copc-lib ; PDAL readers.copc/ept: https://pdal.io/
- Civil 3D 2025 ribbon evidence: `docs/evidence/ribbon-map.json` (this repo).
