import Foundation
import CivilCore

/// Headless companion to the app (Civil 3D ships `accoreconsole.exe` for the
/// same purpose): convert LandXML or point files into a `.civilstudio`
/// document, build surfaces and print statistics without the UI.
///
///   civilstudio import <file.xml|points.txt> [more inputs…] -o out.civil [--surface NAME] [--metric|--imperial]
///   civilstudio info <file.civil|file.xml>
///   civilstudio export-landxml <file.civil> -o out.xml
///   civilstudio export-dxf <file.civil> -o out.dxf [--surfaces]
///   civilstudio export-dwg <file.civil> -o out.dwg [--surfaces]
///   civilstudio mcp [--file drawing.civil]     the Agent Connector for an AI client, over stdin/stdout
///   civilstudio pointcloud-index <in.las|laz|e57|ply|xyz|pts> [out.copc.laz]
///   civilstudio pointcloud-info <file.las|laz>
///   civilstudio pointcloud-classify <file.copc.laz|las|laz> [-o out.copc.laz] [--unit m|ft|usft] [--cell metres] [--keep 9,17] [--no-buildings] [--no-noise]
///   civilstudio pointcloud-picture <file.copc.laz> -o out.png [--color color|intensity|elevation|class|relief] [--extents minx,miny,maxx,maxy] [--width px] [--no-shade] [--lowest]
///   civilstudio import-dxf <file.dxf> [-o out.civil]
///   civilstudio import-dwg <file.dwg> [-o out.civil]     (AutoCAD 2000, 2004, 2010, 2013, 2018)
///   civilstudio dwg-info <file.dwg>                      (version, sections, object counts)
///   civilstudio build-sample <file.civil> -o out.civil
///       adds an assembly, corridor, parcels, graded pad and pipe network to a
///       drawing that already has a surface and an alignment (demo/verification)

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail("usage: civilstudio import|info|convert|export-landxml|export-dxf|export-dwg|import-dxf|import-ifc|export-ifc|build-catalog|catalog-info|pointcloud-index|pointcloud-info|pointcloud-classify|pointcloud-picture|build-sample …") }
args.removeFirst()

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}

func load(into project: inout Project, url: URL) {
    let ext = url.pathExtension.lowercased()
    if ext == "xml" {
        do {
            let r = try LandXMLReader.read(url: url)
            if let u = r.unit, project.points.isEmpty, project.surfaces.isEmpty { project.setLinearUnit(u) }
            let added = project.addPoints(r.points)
            for var s in r.surfaces { s.name = project.uniqueName(s.name, existing: project.surfaces.map(\.name)); project.surfaces.append(s) }
            for var a in r.alignments { a.name = project.uniqueName(a.name, existing: project.alignments.map(\.name)); project.alignments.append(a) }
            if !r.parcels.isEmpty {
                let si = project.defaultSiteIndex()
                for var pc in r.parcels { pc.number = project.sites[si].nextParcelNumber; project.sites[si].parcels.append(pc) }
            }
            for n in r.pipeNetworks { project.add(network: n) }
            print("\(url.lastPathComponent): \(added) points, \(r.surfaces.count) surfaces, \(r.alignments.count) alignments, \(r.parcels.count) parcels, \(r.pipeNetworks.count) pipe networks" + (r.warnings.isEmpty ? "" : "\n  " + r.warnings.joined(separator: "\n  ")))
        } catch { fail("LandXML read failed: \(error.localizedDescription)") }
    } else if ProjectCodec.isDrawingExtension(ext) {
        do {
            let data = try Data(contentsOf: url)
            if let s = try ProjectCodec.summary(of: data) {
                print("\(url.lastPathComponent): .civil container (format \(s.formatVersion), \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))), saved \(s.savedAt.formatted(date: .abbreviated, time: .shortened)) by \(s.application)" + (s.coordinateSystem.map { ", coordinate system \($0)" } ?? ""))
            } else {
                print("\(url.lastPathComponent): legacy plain-JSON .civilstudio drawing; save it from the app or run `civilstudio convert` to get a .civil file")
            }
            project = try ProjectCodec.decode(data)
        } catch { fail("Cannot read project: \(error.localizedDescription)") }
    } else if ext == "ifc" {
        do {
            let r = try IFCReader.read(url: url).scaled(to: project.linearUnit)
            var n = r.network
            n.name = url.deletingPathExtension().lastPathComponent
            n.referenceSurfaceID = project.surfaces.first?.id
            project.add(network: n)
            print("\(url.lastPathComponent) (\(r.schema)): \(r.pipeSegments) pipe segments → \(n.runs.count) runs, \(r.structures) structures, \(r.network.pendingPipeTypes.count) pipe types, \(r.network.pendingStructureTypes.count) structure types" + (r.skipped.isEmpty ? "" : "; skipped \(r.skipped.count)") + (r.warnings.isEmpty ? "" : "\n  " + r.warnings.joined(separator: "\n  ")))
        } catch { fail("IFC read failed: \(error)") }
    } else if ext == "dxf" || ext == "dwg" {
        do {
            let r = try CADFileReader.read(url: url)
            if let u = r.unit, project.bounds == nil { project.setLinearUnit(u) }
            for l in r.layers where project.layer(named: l.name) == nil { project.layers.append(l) }
            for var b in r.blocks { if project.block(named: b.name) != nil { b.name = project.uniqueBlockName(b.name) }; project.blocks.append(b) }
            for e in r.entities { project.ensureLayer(e.layer); project.entities.append(e) }
            for var s in r.surfaces { s.name = project.uniqueName(s.name, existing: project.surfaces.map(\.name)); project.surfaces.append(s) }
            print("\(url.lastPathComponent) (\(r.version)): \(r.entities.count) entities, \(r.layers.count) layers, \(r.blocks.count) block definitions, \(r.insertCount) block references\(r.surfaces.isEmpty ? "" : ", \(r.surfaces.count) surfaces")" + (r.warnings.isEmpty ? "" : "\n  " + r.warnings.joined(separator: "\n  ")))
        } catch { fail("DXF read failed: \(error)") }
    } else {
        guard let data = try? Data(contentsOf: url) else { fail("Cannot read \(url.path)") }
        let text = String(decoding: data, as: UTF8.self)
        let fmt = PointFileFormat.detect(text)
        let r = fmt.parse(text, startingNumber: project.nextPointNumber)
        let before = Set(project.points.map(\.id))
        _ = project.addPoints(r.points)
        let groupName = project.uniqueName(url.deletingPathExtension().lastPathComponent, existing: project.pointGroups.map(\.name))
        project.pointGroups.append(PointGroup(name: groupName, explicitPointNumbers: Set(project.points.filter { !before.contains($0.id) }.map(\.number))))
        print("\(url.lastPathComponent): \(r.points.count) points as \(fmt.name) (\(r.skippedLines) skipped) → point group \(groupName)")
    }
}

switch command {
case "import":
    let output = option("-o") ?? "project.civil"
    let surfaceName = option("--surface")
    let metric = flag("--metric"), imperial = flag("--imperial")
    guard !args.isEmpty else { fail("import: no input files") }
    var project = Project(name: URL(fileURLWithPath: output).deletingPathExtension().lastPathComponent)
    for a in args { load(into: &project, url: URL(fileURLWithPath: a)) }
    if metric { project.setLinearUnit(.meter) } else if imperial { project.setLinearUnit(.foot) }
    if let name = surfaceName, let group = project.pointGroups.last(where: { !$0.includeAll }) ?? project.pointGroups.first {
        let members = group.members(in: project.points).map(\.location)
        let r = DelaunayTriangulator.triangulate(members)
        var s = TinSurface(name: name, description: "From point group \(group.name)", vertices: r.vertices, triangles: r.triangles, sourcePointGroupID: group.id)
        s.majorContourInterval = project.linearUnit.defaultMajorContourInterval
        s.minorContourInterval = project.linearUnit.defaultMinorContourInterval
        project.surfaces.append(s)
        print("Surface \(name): \(r.vertices.count) vertices, \(r.triangles.count) triangles")
    }
    do { try ProjectCodec.encode(project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output)")

case "convert":
    // civilstudio convert <in.civilstudio|in.civil> [-o out.civil] [--json]
    guard let input = args.first else { fail("usage: civilstudio convert <file.civilstudio|file.civil> [-o out.civil] [--json]") }
    let inURL = URL(fileURLWithPath: input)
    let asJSON = flag("--json")
    let output = option("-o") ?? inURL.deletingPathExtension().appendingPathExtension(asJSON ? ProjectCodec.legacyFileExtension : ProjectCodec.fileExtension).path
    do {
        let project = try ProjectCodec.decode(Data(contentsOf: inURL))
        let data = asJSON ? try ProjectCodec.encodeJSON(project) : try ProjectCodec.encode(project)
        try data.write(to: URL(fileURLWithPath: output))
        print("wrote \(output) (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))")
    } catch { fail("convert failed: \(error.localizedDescription)") }
case "pointcloud-index":
    // pointcloud-index <in.las|laz> [out.copc.laz]: builds the COPC octree the app streams from.
    guard let first = args.first else { fail("pointcloud-index: missing input file") }
    var input = URL(fileURLWithPath: first)
    let output = args.count >= 2 ? URL(fileURLWithPath: args[1]) : input.deletingLastPathComponent().appendingPathComponent(input.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".copc", with: "") + ".copc.laz")
    var temp: URL? = nil
    defer { if let t = temp { try? FileManager.default.removeItem(at: t) } }
    do {
        if PointCloudConverter.needsConversion(input) {
            let t = output.deletingLastPathComponent().appendingPathComponent(".convert-\(UUID().uuidString.prefix(6)).las")
            temp = t
            let t0 = Date()
            let cr = try PointCloudConverter.convertToLAS(input, to: t)
            print(String(format: "converted %@: %llu points%@%@ in %.1f s", input.lastPathComponent, cr.pointCount, cr.hasColor ? " with colour" : "", cr.skipped > 0 ? ", \(cr.skipped) skipped" : "", Date().timeIntervalSince(t0)))
            input = t
        }
        let f = try LasFile(url: input)
        print("\(input.lastPathComponent): LAS \(f.header.version) point format \(f.header.pointFormat), \(f.header.pointCount) points, \(f.crsUnit?.rawValue ?? "unknown unit")\(f.isCOPC ? " (already COPC)" : "")")
        let t0 = Date()
        var lastPhase: PointCloudIndexer.Phase? = nil
        let r = try PointCloudIndexer.build(source: f, to: output, progress: { ph, _ in if ph != lastPhase { lastPhase = ph; print(String(format: "  %5.1f s  %@…", Date().timeIntervalSince(t0), ph.rawValue)) } })
        print(String(format: "wrote %@: %llu points, %d nodes, %d levels, %@ in %.1f s", output.path, r.pointCount, r.nodeCount, r.levels, ByteCountFormatter.string(fromByteCount: Int64(r.byteCount), countStyle: .file), Date().timeIntervalSince(t0)))
    } catch { fail("pointcloud-index: \(error.localizedDescription)") }
case "pointcloud-info":
    guard let first = args.first else { fail("pointcloud-info: missing file") }
    do {
        let f = try LasFile(url: URL(fileURLWithPath: first))
        let h = f.header
        print("LAS \(h.version) point format \(h.pointFormat)\(h.isCompressed ? " (LAZ)" : ""), record \(h.recordLength) bytes (\(h.extraBytes) extra), \(h.pointCount) points")
        print(String(format: "scale %g %g %g  offset %.4f %.4f %.4f", h.scale.x, h.scale.y, h.scale.z, h.offset.x, h.offset.y, h.offset.z))
        print(String(format: "extents X %.4f–%.4f  Y %.4f–%.4f  Z %.4f–%.4f", h.min.x, h.max.x, h.min.y, h.max.y, h.min.z, h.max.z))
        print("unit: \(f.crsUnit?.rawValue ?? "unknown")  software: \(h.generatingSoftware)")
        if let w = f.wkt { print("CRS: \(w.prefix(160))\(w.count > 160 ? "…" : "")") }
        print("VLRs: " + f.vlrs.map { "\($0.userID)/\($0.recordID)\($0.isExtended ? " (E)" : "") \($0.payloadLength) B" }.joined(separator: ", "))
        if let info = f.copc {
            let hier = PointCloudHierarchy(info: info, entries: try f.hierarchy())
            print(String(format: "COPC: centre %.3f %.3f %.3f  half size %.3f  root spacing %.4f  %d nodes, %d levels", info.center.x, info.center.y, info.center.z, info.halfSize, info.spacing, hier.entries.count, hier.maxLevel + 1))
            var perLevel: [Int: (Int, Int)] = [:]
            for e in hier.entries.values { perLevel[Int(e.key.level), default: (0, 0)].0 += 1; perLevel[Int(e.key.level), default: (0, 0)].1 += Int(e.pointCount) }
            for (l, v) in perLevel.sorted(by: { $0.key < $1.key }) { print("  level \(l): \(v.0) nodes, \(v.1) points") }
        } else {
            print("not COPC (\(try f.chunks().count) chunks)")
        }
    } catch { fail("pointcloud-info: \(error.localizedDescription)") }
case "pointcloud-classify":
    // pointcloud-classify <file.copc.laz|las|laz> [-o out.copc.laz] [--unit m|ft|usft] [--cell metres] [--keep 9,17] [--no-buildings] [--no-noise]
    // Auto Classify on a file by itself: ground, vegetation by height, buildings and noise. Prints how many
    // points went to each class, how much of the site has ground, and how long it took.
    guard let first = args.first, !first.hasPrefix("-") else { fail("pointcloud-classify: missing file") }
    var input = URL(fileURLWithPath: first)
    var output: URL? = nil
    var unit: LinearUnit? = nil
    var options = CloudAutoClassifier.Options()
    var i = 1
    while i < args.count {
        switch args[i] {
        case "-o": i += 1; if i < args.count { output = URL(fileURLWithPath: args[i]) }
        case "--unit":
            i += 1
            if i < args.count { unit = ["m": .meter, "ft": .foot, "usft": .usSurveyFoot][args[i].lowercased()]; if unit == nil { fail("pointcloud-classify: --unit is m, ft or usft") } }
        case "--cell": i += 1; if i < args.count { options.cellSize = Double(args[i]) }
        case "--keep": i += 1; if i < args.count { options.keepClasses = Set(args[i].split(separator: ",").compactMap { Int($0) }) }
        case "--no-buildings": options.findBuildings = false
        case "--no-noise": options.findNoise = false
        default: fail("pointcloud-classify: unknown option \(args[i])")
        }
        i += 1
    }
    var temp: URL? = nil
    defer { if let t = temp { try? FileManager.default.removeItem(at: t) } }
    do {
        let t0 = Date()
        var f = try LasFile(url: input)
        let out = output ?? input.deletingLastPathComponent().appendingPathComponent(input.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".copc", with: "") + "-classified.copc.laz")
        if !f.isCOPC {
            // The classifier reads the octree the app streams from: one is built beside the output first.
            let t = out.deletingLastPathComponent().appendingPathComponent(".classify-\(UUID().uuidString.prefix(6)).copc.laz")
            temp = t
            _ = try PointCloudIndexer.build(source: f, to: t)
            input = t; f = try LasFile(url: t)
            print(String(format: "indexed in %.1f s", Date().timeIntervalSince(t0)))
        }
        guard let info = f.copc else { fail("pointcloud-classify: not a point cloud this can read") }
        let hier = PointCloudHierarchy(info: info, entries: try f.hierarchy())
        let h = f.header
        let u = unit ?? f.crsUnit ?? .meter
        if unit == nil, f.crsUnit == nil { print("the file does not say its unit: taken as metres (--unit ft to say otherwise)") }
        let bounds = Bounds2D(minX: h.min.x, minY: h.min.y, maxX: h.max.x, maxY: h.max.y)
        print(String(format: "%llu points, %.1f × %.1f %@, %d nodes", h.pointCount, bounds.width, bounds.height, u.abbreviation, hier.entries.count))
        var before = [Int](repeating: 0, count: 256)
        var phase = ""
        let t1 = Date()
        let r = try CloudAutoClassifier.classify(file: f, hierarchy: hier, toDrawing: { $0 }, bounds: bounds, metersPerUnit: u.metersPerUnit, options: options, to: out,
                                                 after: nil, progress: { ph, _ in if ph != phase { phase = ph; print(String(format: "  %6.1f s  %@…", Date().timeIntervalSince(t1), ph)) } })
        // What the file said before, from its coarsest level (a sample of the whole).
        if let root = hier.entry(.root) { let b = f.decode(try f.records(of: root)); for j in 0..<b.count { before[Int(b.classification[j])] += 1 } }
        let sample = before.reduce(0, +)
        print(String(format: "classified in %.1f s: cells %.2f %@ (%d × %d), ground found in %.0f %% of the cells with points, %d roof cells", Date().timeIntervalSince(t1), r.cellSize, u.abbreviation, r.nx, r.ny, r.groundCover * 100, r.buildingCells))
        print("class                          points      share   (before, in a sample of \(sample))")
        for c in 0..<256 where r.count(c) > 0 || before[c] > 0 {
            let name = PointCloudStyle.classificationNames[c] ?? "Class \(c)"
            let was = sample > 0 ? String(format: "%5.1f %%", Double(before[c]) / Double(sample) * 100) : ""
            print(String(format: "%3d %@ %12d    %5.1f %%   %@", c, name.padding(toLength: 24, withPad: " ", startingAt: 0), r.count(c), Double(r.count(c)) / Double(max(r.points, 1)) * 100, was))
        }
        print("wrote \(out.path)")
    } catch { fail("pointcloud-classify: \(error.localizedDescription)") }
case "pointcloud-picture":
    // pointcloud-picture <file.copc.laz> -o out.png [--color …] [--extents minx,miny,maxx,maxy] [--width px] [--no-shade] [--lowest]
    // The cloud from straight above as a PNG, made from its points: the picture an agent gets from render_point_cloud.
    guard let first = args.first, !first.hasPrefix("-") else { fail("pointcloud-picture: missing file") }
    var output: URL? = nil
    var coloring = CloudPicture.Coloring.elevation
    var window: Bounds2D? = nil
    var width = 1200, shade = true, lowest = false
    var i = 1
    while i < args.count {
        switch args[i] {
        case "-o": i += 1; if i < args.count { output = URL(fileURLWithPath: args[i]) }
        case "--color": i += 1; if i < args.count { guard let c = CloudPicture.Coloring(rawValue: args[i].lowercased()) else { fail("pointcloud-picture: --color is color, intensity, elevation, class or relief") }; coloring = c }
        case "--extents":
            i += 1
            if i < args.count { let e = args[i].split(separator: ",").compactMap { Double($0) }; guard e.count == 4 else { fail("pointcloud-picture: --extents is minx,miny,maxx,maxy") }; window = Bounds2D(minX: min(e[0], e[2]), minY: min(e[1], e[3]), maxX: max(e[0], e[2]), maxY: max(e[1], e[3])) }
        case "--width": i += 1; if i < args.count { width = Int(args[i]) ?? width }
        case "--no-shade": shade = false
        case "--lowest": lowest = true
        default: fail("pointcloud-picture: unknown option \(args[i])")
        }
        i += 1
    }
    guard let out = output else { fail("pointcloud-picture: say where the picture goes with -o") }
    do {
        let source = try CloudSource.open(URL(fileURLWithPath: first))
        let h = source.file.header
        let cloud = PointCloud(name: "cloud", path: first, pointCount: h.pointCount, minimum: h.min, maximum: h.max)
        var o = CloudPicture.Options(extents: window ?? Bounds2D(minX: h.min.x, minY: h.min.y, maxX: h.max.x, maxY: h.max.y))
        o.pixelWidth = width; o.coloring = coloring; o.shade = shade; o.lowest = lowest
        let unit = source.file.crsUnit ?? .meter
        let r = try CloudPicture.raster(cloud, source: source, unit: unit, options: o)
        guard let png = CloudPicture.png(r) else { fail("pointcloud-picture: the picture could not be made") }
        try png.write(to: out)
        print(String(format: "%d by %d pixels, %.4f a pixel, x %.3f to %.3f, y %.3f to %.3f, %d points read%@", r.width, r.height, r.unitsPerPixel, r.extents.minX, r.extents.maxX, r.extents.minY, r.extents.maxY, r.pointsRead, r.complete ? " (all in the window)" : " (an even spread)"))
        print("wrote \(out.path)")
    } catch { fail("pointcloud-picture: \(error.localizedDescription)") }
case "info":
    guard let path = args.first else { fail("info: missing file") }
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: path))
    print("Units: \(project.linearUnit.rawValue)")
    print("Points: \(project.points.count)")
    print("Layers: \(project.layers.count) (current \(project.currentLayer)); entities: \(project.entities.count)")
    let byType = Dictionary(grouping: project.entities, by: \.typeName).mapValues(\.count)
    for (t, n) in byType.sorted(by: { $0.key < $1.key }) { print("  \(t): \(n)") }
    if !project.xrefs.isEmpty {
        print("External references: \(project.xrefs.count)")
        let host = URL(fileURLWithPath: path)
        let loader: XrefResolver.Loader = { u in
            if CADFileReader.isCAD(u) { return try CADFileReader.project(url: u) }
            return try ProjectCodec.decode(Data(contentsOf: u))
        }
        for x in project.xrefs {
            let r = XrefResolver.resolve(x, hostURL: host, hostUnit: project.linearUnit, loader: loader)
            print(String(format: "  %@  %@  %@  %@  at %.3f, %.3f  scale %.3f  rotation %.2f°%@", x.name, x.kind.rawValue, r.status.text, x.path, x.placement.position.x, x.placement.position.y, x.placement.scale.dx, x.placement.rotation * 180 / .pi, r.status.isLoaded ? "  (\(r.project.entities.count) entities, \(r.project.surfaces.count) surfaces, \(r.nested.count) nested)" : ""))
        }
    }
    if !project.pointClouds.isEmpty {
        print("Point clouds: \(project.pointClouds.count)")
        for c in project.pointClouds { print(String(format: "  %@  %llu points  %@  %@  %@", c.name, c.pointCount, c.path, (c.unit ?? project.linearUnit).rawValue, c.coordinateSystem ?? "")) }
    }
    if !project.pdfUnderlays.isEmpty {
        print("PDF underlays: \(project.pdfUnderlays.count)")
        for u in project.pdfUnderlays { print(String(format: "  %@  page %d  %@  1 in = %.3f  rotation %.2f°", u.name, u.pageIndex + 1, u.path, u.unitsPerInch, u.rotation * 180 / .pi)) }
    }
    if !project.blocks.isEmpty {
        print("Blocks: \(project.blocks.count)")
        for b in project.blocks { print("  \(b.name): \(b.entities.count) objects, \(b.attributes.count) attributes, \(project.insertCount(of: b.id)) references") }
    }
    for s in project.surfaces {
        if let st = s.statistics() {
            print(String(format: "Surface %@: %d pts, %d tris, z %.3f–%.3f, 2D area %.1f", s.name, st.pointCount, st.triangleCount, st.minimumElevation, st.maximumElevation, st.area2D))
        }
    }
    for a in project.alignments {
        let g = AlignmentGeometry(alignment: a)
        let f = StationFormatter(unit: project.linearUnit)
        print(String(format: "Alignment %@: %@ → %@, length %.3f, %d entities, %d profiles", a.name, f.string(for: g.startingStation), f.string(for: g.endStation), g.length, g.entities.count, a.profiles.count))
        for w in g.warnings { print("  warning: \(w)") }
    }
    for asm in project.assemblies { print("Assembly \(asm.name): \(asm.left.count) left + \(asm.right.count) right subassemblies") }
    for c in project.corridors {
        let q = project.surface(id: c.targetSurfaceID).map { SurfaceQuery(surface: $0) }
        let m = CorridorBuilder.build(c, project: project, targetQuery: q)
        print(String(format: "Corridor %@: %d sections, %d feature lines, cut %@, fill %@", c.name, m.sections.count, m.featureLines.count, project.volumes.string(m.totalCut), project.volumes.string(m.totalFill)))
        for w in m.warnings.prefix(3) { print("  warning: \(w)") }
    }
    for site in project.sites {
        print("Site \(site.name): \(site.parcels.count) parcels, \(site.featureLines.count) feature lines, \(site.gradingGroups.count) grading groups")
        for pc in site.parcels { print(String(format: "  Parcel %@: area %.2f, perimeter %.2f", pc.name, pc.area, pc.perimeter)) }
        for gg in site.gradingGroups {
            let gm = GradingBuilder.build(group: gg, site: site, project: project, targetQueries: { id in project.surface(id: id).map { SurfaceQuery(surface: $0) } })
            print(String(format: "  Grading group %@: %d gradings, surface %@, cut %@, fill %@", gg.name, gg.gradings.count, gm.surface == nil ? "no" : "yes", project.volumes.string(gm.volume?.cut ?? 0), project.volumes.string(gm.volume?.fill ?? 0)))
        }
    }
    for n in project.pipeNetworks {
        print("Pipe network \(n.name): \(n.structures.count) structures, \(n.runs.count) pipe runs")
        for r in n.runs {
            let t = project.pipeCatalog.type(id: r.pipeTypeID)
            print(String(format: "  %@: %@, %d vertices, L %.2f, inverts %.3f → %.3f", r.name, t?.name ?? "?", r.points.count, r.length, r.points.first?.z ?? 0, r.points.last?.z ?? 0))
        }
        for s in n.structures {
            let t = project.structureCatalog.type(id: s.structureTypeID)
            print(String(format: "  %@: %@, rim %.3f, sump %.3f, %d connections", s.name, t?.name ?? "?", s.rimElevation, n.sumpElevation(of: s, catalog: project.structureCatalog), n.connections(at: s.id).count))
        }
    }

case "export-landxml":
    guard let path = args.first else { fail("export-landxml: missing project") }
    let output = option("-o") ?? "export.xml"
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: path))
    do { try LandXMLWriter.write(project: project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output)")

case "export-dxf":
    guard let input = args.first, let output = option("-o") else { fail("usage: civilstudio export-dxf <file.civil> -o out.dxf [--surfaces]") }
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: input))
    var opts = DXFWriter.Options()
    opts.includeSurfaces = flag("--surfaces")
    do { try DXFWriter.write(project: project, options: opts).write(toFile: output, atomically: true, encoding: .utf8) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output)")

case "mcp":
    // mcp: the Agent Connector over standard input and output, for an AI client that starts it as a process.
    // With no file it passes calls to the drawing open in Civil Studio Desktop; with --file it works on a
    // drawing on disk (no command line, picture or undo), saving after every change. Nothing but protocol
    // messages may go to standard output here.
    if let file = option("--file") {
        let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
        var project = Project(name: url.deletingPathExtension().lastPathComponent)
        if FileManager.default.fileExists(atPath: url.path) {
            do { project = try ProjectCodec.decode(try Data(contentsOf: url)) } catch { fail("mcp: \(url.lastPathComponent) could not be read: \(error)") }
        }
        let host = AgentFileHost(project: project, url: url)
        let server = MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: host))
        MCPStdio.run { server.handle($0) }
    } else {
        MCPBridge.run()
    }

case "export-dwg":
    // export-dwg <file.civil|.dxf|.dwg> -o out.dwg [--surfaces]: writes an AutoCAD 2000 drawing.
    guard let input = args.first, let output = option("-o") else { fail("usage: civilstudio export-dwg <file.civil> -o out.dwg [--surfaces]") }
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: input))
    var opts = DWGWriter.Options()
    opts.includeSurfaces = flag("--surfaces")
    do { try DWGWriter.write(project: project, options: opts).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output)")

case "import-dxf", "import-dwg":
    guard let input = args.first else { fail("usage: civilstudio import-dwg <file.dwg|file.dxf> [-o out.civil]") }
    var project = Project(name: URL(fileURLWithPath: input).deletingPathExtension().lastPathComponent)
    load(into: &project, url: URL(fileURLWithPath: input))
    if let output = option("-o") {
        do { try ProjectCodec.encode(project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
        print("Wrote \(output)")
    }

case "import-ifc":
    guard let input = args.first else { fail("usage: civilstudio import-ifc <file.ifc> [-o out.civil]") }
    var project = Project(name: URL(fileURLWithPath: input).deletingPathExtension().lastPathComponent)
    load(into: &project, url: URL(fileURLWithPath: input))
    if let output = option("-o") {
        do { try ProjectCodec.encode(project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
        print("Wrote \(output)")
    }

case "export-ifc":
    guard let input = args.first else { fail("usage: civilstudio export-ifc <file> -o out.ifc [--position drawing|map|local] [--units drawing|metres]") }
    let output = option("-o") ?? "out.ifc"
    var ifcOptions = IFCExportOptions()
    switch option("--position") {
    case "map"?: ifcOptions.position = .mapConversion
    case "local"?: ifcOptions.position = .localOrigin
    case "drawing"?, nil: break
    case let other?: fail("--position is drawing, map or local, not \(other)")
    }
    switch option("--units") {
    case "metres"?, "meters"?: ifcOptions.units = .metres
    case "drawing"?, nil: break
    case let other?: fail("--units is drawing or metres, not \(other)")
    }
    var project = Project(name: URL(fileURLWithPath: input).deletingPathExtension().lastPathComponent)
    load(into: &project, url: URL(fileURLWithPath: input))
    do { try IFCWriter.write(project: project, options: ifcOptions).write(to: URL(fileURLWithPath: output), atomically: true, encoding: .utf8) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output): \(project.pipeNetworks.reduce(0) { $0 + $1.runs.count }) pipe runs, \(project.pipeNetworks.reduce(0) { $0 + $1.structures.count }) structures; \(ifcOptions.position.rawValue.lowercased()), in \(ifcOptions.fileUnit(for: project.linearUnit).abbreviation)")

case "build-catalog":
    // build-catalog <source.json>... -o <folder>: each source (see CatalogSource) becomes an IFC parts library.
    guard !args.isEmpty, let folder = option("-o") else { fail("usage: civilstudio build-catalog <source.json>... -o <folder>") }
    let out = URL(fileURLWithPath: folder, isDirectory: true)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for input in args {
        do {
            let source = try JSONDecoder().decode(CatalogSource.self, from: Data(contentsOf: URL(fileURLWithPath: input)))
            let library = try source.library()
            let text = IFCCatalogWriter.write(library)
            // Read back before it is kept: what the app will load is what was meant.
            let back = try IFCCatalogReader.read(text: text)
            guard back.pipes == library.pipes, back.structures.types.count == library.structures.types.count else { fail("\(input): the library does not read back as written.") }
            let url = out.appendingPathComponent(URL(fileURLWithPath: input).deletingPathExtension().lastPathComponent + ".ifc")
            try text.write(to: url, atomically: true, encoding: .utf8)
            print("Wrote \(url.lastPathComponent): \(library.name), \(library.pipes.count) pipe sizes, \(library.structures.types.count) parts")
        } catch { fail("\(input): \(error)") }
    }

case "catalog-info":
    // catalog-info <library.ifc>: the pipe sizes and parts an IFC library holds.
    guard let input = args.first else { fail("usage: civilstudio catalog-info <library.ifc> [--list]") }
    do {
        let lib = try IFCCatalogReader.read(url: URL(fileURLWithPath: input))
        print("\(lib.name): \(lib.pipes.count) pipe sizes, \(lib.structures.types.count) parts, lengths in units of \(lib.metersPerUnit) m")
        if !lib.description.isEmpty { print(lib.description) }
        var families: [String: Int] = [:]
        for p in lib.pipes { families[p.service + " " + p.material, default: 0] += 1 }
        for (k, v) in families.sorted(by: { $0.key < $1.key }) { print("  \(v) × \(k)") }
        var kinds: [String: Int] = [:]
        for t in lib.structures.types { kinds[t.category.rawValue, default: 0] += 1 }
        for (k, v) in kinds.sorted(by: { $0.key < $1.key }) { print("  \(v) × \(k)") }
        if flag("--list") {
            for p in lib.pipes { print(String(format: "  %@  ID %.4f  wall %.4f  %@", p.name, p.innerDiameter, p.wallThickness, p.notes)) }
            for t in lib.structures.types { print("  \(t.name)  [\(t.category.rawValue)]  \(t.solids.count) solids, \(t.parts.count) stacked  \(t.ifcType ?? "")") }
        }
    } catch { fail("\(input): \(error)") }

case "dwg-info":
    // dwg-info <file.dwg>: the DWG version, its sections and how many objects of each kind it holds.
    guard let first = args.first else { fail("dwg-info: missing file") }
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: first))
        let c = try DWGContainer(data: data)
        print("\(URL(fileURLWithPath: first).lastPathComponent): AutoCAD \(c.version.release) (\(c.version.rawValue)), \(c.objectMap.count) objects")
        for s in c.sections { print("  \(s.name): \(s.size) bytes") }
        let counts = DWGReader.objectCounts(c)
        for (name, n) in counts.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) { print(String(format: "  %7d  %@", n, name)) }
    } catch { fail("dwg-info: \(error)") }

case "dwg-handles":
    // dwg-handles <file.dwg>: every object's handle (hex) and type, for checking against a DXF's handles.
    guard let first = args.first else { fail("dwg-handles: missing file") }
    do {
        let c = try DWGContainer(data: try Data(contentsOf: URL(fileURLWithPath: first)))
        if flag("--audit") { for line in DWGReader.audit(c) { print(line) } }
        else { for (handle, name) in DWGReader.objectTypes(c) { print(String(handle, radix: 16, uppercase: true), name) } }
    } catch { fail("dwg-handles: \(error)") }

case "dwg-check":
    // dwg-check <file.dwg>: checks an AutoCAD 2000 drawing against what the DWG writer assumes.
    guard let first = args.first else { fail("dwg-check: missing file") }
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: first))
        if let n = option("--dump").flatMap({ Int($0) }) { for line in DWGInspector.dump(data, objects: n) { print(line) } }
        else if DWGContainer.version(of: data) == .r2000 { for line in DWGInspector.check(data) { print(line) } }
        else { for line in DWGInspector.checkBodies(data) { print(line) } }
    } catch { fail("dwg-check: \(error)") }

case "dwg-compare":
    // dwg-compare <a> <b>: compares two drawings as the import reads them, entity by entity (to check a re-saved DWG).
    guard args.count >= 2 else { fail("usage: civilstudio dwg-compare <first.dwg|.dxf> <second.dwg|.dxf>") }
    do {
        let a = try CADFileReader.project(url: URL(fileURLWithPath: args[0])), b = try CADFileReader.project(url: URL(fileURLWithPath: args[1]))
        /// Geometry with block ids replaced by block names, so two imports can be compared.
        /// Numbers to 12 significant figures: angles go through degrees on the way in, which moves their last digit.
        let number = try NSRegularExpression(pattern: "-?[0-9]+\\.[0-9]+(e[-+]?[0-9]+)?")
        func rounded(_ s: String) -> String {
            var out = s
            for m in number.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let r = Range(m.range, in: out), let v = Double(out[r]) else { continue }
                out.replaceSubrange(r, with: v == 0 ? "0" : String(format: "%.12g", v))   // and no telling -0 from 0
            }
            return out
        }
        func key(_ e: DrawingEntity, _ p: Project) -> String {
            if case .insert(let id, let placement, let values) = e.geometry { return rounded("insert \(DWGWriter.name(p.block(id: id)?.name ?? "?")) \(placement) \(values.sorted { $0.tag < $1.tag })") }
            return rounded("\(e.geometry)")
        }
        func layer(_ e: DrawingEntity) -> String { DWGWriter.name(e.layer).lowercased() }
        func same(_ x: [DrawingEntity], _ px: Project, _ y: [DrawingEntity], _ py: Project) -> Int {
            zip(x, y).filter { key($0, px) == key($1, py) && layer($0) == layer($1) && $0.color == $1.color && $0.elevation == $1.elevation }.count
        }
        print("model space: \(a.entities.count) and \(b.entities.count) entities, \(same(a.entities, a, b.entities, b)) identical in order")
        if flag("--show") {
            var shown = 0
            func show(_ x: [DrawingEntity], _ y: [DrawingEntity], _ place: String) {
                for (e, f) in zip(x, y) where shown < 6 {
                    if key(e, a) == key(f, b) && layer(e) == layer(f) && e.color == f.color && e.elevation == f.elevation { continue }
                    shown += 1
                    print("  \(place): \(e.typeName) layer \(e.layer)|\(f.layer) colour \(String(describing: e.color))|\(String(describing: f.color)) z \(e.elevation)|\(f.elevation)\n    \(key(e, a).prefix(260))\n    \(key(f, b).prefix(260))")
                }
            }
            show(a.entities, b.entities, "model")
            let other = Dictionary(b.blocks.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { x, _ in x })
            for block in a.blocks { if let o = other[DWGWriter.name(block.name).lowercased()] { show(block.entities, o.entities, "block") } }
        }
        print("layers: \(a.layers.count) and \(b.layers.count); only in the first: \(Set(a.layers.map { DWGWriter.name($0.name).lowercased() }).subtracting(b.layers.map { $0.name.lowercased() }).sorted().prefix(5))")
        let blocksB = Dictionary(b.blocks.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { x, _ in x })
        func named(_ block: BlockDefinition) -> BlockDefinition? { blocksB[DWGWriter.name(block.name).lowercased()] }
        var identical = 0, missing: [String] = [], different: [String] = []
        for block in a.blocks {
            guard let other = named(block) else { missing.append(block.name); continue }
            if block.entities.count == other.entities.count, same(block.entities, a, other.entities, b) == block.entities.count, block.basePoint == other.basePoint, block.attributes.map(\.tag) == other.attributes.map(\.tag) { identical += 1 }
            else { different.append("\(block.name) (\(block.entities.count) and \(other.entities.count), \(same(block.entities, a, other.entities, b)) identical)") }
        }
        if let like = option("--blocks") {
            for (label, p) in [("first", a), ("second", b)] {
                for block in p.blocks where block.name.lowercased().contains(like.lowercased()) { print("  \(label): \"\(block.name)\" \(block.entities.count) entities, base \(block.basePoint.x), \(block.basePoint.y)") }
            }
        }
        print("blocks: \(a.blocks.count) and \(b.blocks.count), \(identical) identical; missing from the second: \(missing.prefix(5)); different: \(different.prefix(5))")
    } catch { fail("dwg-compare: \(error)") }

case "dwg-read":
    // dwg-read <file.dwg|file.dxf>: what the import makes of a drawing, to compare a DWG with its DXF.
    guard let first = args.first else { fail("dwg-read: missing file") }
    do {
        let url = URL(fileURLWithPath: first)
        let r = url.pathExtension.lowercased() == "dwg" ? try DWGReader.read(url: url) : try DXFReader.read(url: url)
        var kinds: [String: Int] = [:]
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func note(_ p: Point2D) { minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y) }
        func kind(_ e: DrawingEntity) -> String {
            switch e.geometry {
            case .line(let a, let b): note(a); note(b); return "line"
            case .polyline(let v, _): v.forEach { note($0.point) }; return "polyline"
            case .circle(let c, _): note(c); return "circle"
            case .arc(let c, _, _, _): note(c); return "arc"
            case .text(let p, _, _, _): note(p); return "text"
            case .point(let p): note(p); return "point"
            case .insert(_, let pl, _): note(pl.position); return "insert"
            default: return "other"
            }
        }
        for e in r.entities { kinds[kind(e), default: 0] += 1 }
        let inBlocks = r.blocks.reduce(0) { $0 + $1.entities.count }
        print("\(r.version): \(r.layers.count) layers, \(r.entities.count) entities, \(r.blocks.count) blocks holding \(inBlocks), \(r.insertCount) inserts")
        print("  " + kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        if minX.isFinite { print(String(format: "  extents %.3f, %.3f to %.3f, %.3f", minX, minY, maxX, maxY)) }
        if flag("--layers") { for l in r.layers.sorted(by: { $0.name < $1.name }) { print("  layer \(l.name) colour \(l.color)\(l.isOn ? "" : " off")\(l.isFrozen ? " frozen" : "")\(l.isLocked ? " locked" : "")") } }
        for w in r.warnings { print("  " + w) }
    } catch { fail("dwg-read: \(error)") }

case "build-sample":
    guard let path = args.first else { fail("build-sample: missing project") }
    let output = option("-o") ?? "sample.civil"
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: path))
    guard let surface = project.surfaces.first, let ai = project.alignments.indices.first else { fail("build-sample needs a surface and an alignment") }
    let metric = project.linearUnit.isMetric
    let m = metric ? 1.0 : 3.28084
    let query = SurfaceQuery(surface: surface)
    let g = AlignmentGeometry(alignment: project.alignments[ai])
    // Layout profile: existing ground smoothed into a few PVIs, raised slightly.
    var fg = project.alignments[ai].profiles.first { $0.kind == .layout }
    if fg == nil {
        let eg = project.alignments[ai].profiles.first { $0.kind == .surface } ?? ProfileGeometry.surfaceProfile(alignment: project.alignments[ai], surface: surface, interval: 5)
        if !project.alignments[ai].profiles.contains(where: { $0.kind == .surface }) { project.alignments[ai].profiles.append(eg) }
        var pvis: [ProfilePVI] = []
        let n = 5
        for i in 0...n {
            let s = g.startingStation + g.length * Double(i) / Double(n)
            let z = ProfileGeometry.elevation(of: eg, at: s) ?? 0
            pvis.append(ProfilePVI(station: s, elevation: z + 0.3 * m, curveLength: (i == 0 || i == n) ? 0 : min(g.length / Double(n) * 0.6, 60 * m)))
        }
        let prof = Profile(name: "Layout (1)", kind: .layout, pvis: pvis)
        project.alignments[ai].profiles.append(prof)
        fg = prof
    }
    // Assembly and corridor.
    let asm = Assembly.fromTemplate(.basicRoad, name: "Basic Road", metric: metric)
    project.assemblies.append(asm)
    let region = CorridorRegion(assemblyID: asm.id, startStation: g.startingStation, endStation: g.endStation, frequency: metric ? 10 : 25)
    let corridor = Corridor(name: "Corridor - (1)", baselines: [CorridorBaseline(alignmentID: project.alignments[ai].id, profileID: fg!.id, regions: [region])], targetSurfaceID: surface.id)
    project.corridors.append(corridor)
    // Parcels: four lots on the left of the alignment near the middle.
    let si = project.defaultSiteIndex()
    if let (mid, dir) = g.point(at: g.startingStation + g.length * 0.5) {
        let left = dir.leftNormal, along = dir
        let roadHalf = 12 * m, depth = 35 * m, width = 25 * m
        for i in 0..<4 {
            let s0 = along * (Double(i - 2) * width), s1 = along * (Double(i - 1) * width)
            let v = [mid + s0 + left * roadHalf, mid + s1 + left * roadHalf, mid + s1 + left * (roadHalf + depth), mid + s0 + left * (roadHalf + depth)]
            project.sites[si].parcels.append(Parcel(number: project.sites[si].nextParcelNumber, style: "Single-Family", vertices: v))
        }
        // Graded building pad on the right, 20 m square, at mean ground + 1.
        let padC = mid + (dir.leftNormal * (-(roadHalf + 25 * m)))
        let h = 10 * m
        let corners = [padC + along * (-h) + left * (-h), padC + along * h + left * (-h), padC + along * h + left * h, padC + along * (-h) + left * h]
        let zs = corners.compactMap { query.elevation(at: $0) }
        let padZ = (zs.reduce(0, +) / Double(max(zs.count, 1))) + 1 * m
        let pad = FeatureLine(name: "Pad 1", points: corners.map { Point3D(x: $0.x, y: $0.y, z: padZ) }, closed: true)
        project.sites[si].featureLines.append(pad)
        let grading = Grading(name: "Pad 1 daylight", featureLineID: pad.id, side: pad.outsideSide ?? .right, criteria: GradingCriteria(target: .surface, cutSlope: 2, fillSlope: 3, maximumDistance: 60 * m), targetSurfaceID: surface.id, projectionInterval: 4 * m)
        project.sites[si].gradingGroups.append(GradingGroup(name: "Grading Group 1", gradings: [grading]))
    }
    // Storm network along the right curb line: one run with a catch basin at
    // every vertex and a manhole at the outfall end.
    var net = PipeNetwork(name: "Storm - (1)", referenceSurfaceID: surface.id, referenceAlignmentID: project.alignments[ai].id, defaultCover: metric ? 1 : 3)
    let storm = project.pipeCatalog.types.first { $0.service == "Storm" && $0.nominalSize == (metric ? "450 mm" : "18\"") } ?? project.pipeCatalog.types[0]
    var run = PipeRun(name: "Pipe - (1)", pipeTypeID: storm.id)
    let count = 6
    for i in 0...count {
        let s = g.startingStation + g.length * (0.2 + 0.6 * Double(i) / Double(count))
        guard let (p, d) = g.point(at: s) else { continue }
        let loc = p + Vector2D(dx: d.dy, dy: -d.dx) * (4.5 * m)
        let rim = (ProfileGeometry.elevation(of: fg!, at: s) ?? query.elevation(at: loc) ?? 0) - 0.09 * m
        let invert = rim - net.defaultCover - storm.outerHeight - Double(i) * 0.15 * m
        run.points.append(Point3D(x: loc.x, y: loc.y, z: invert))
        net.structures.append(NetworkStructure(name: "Structure - (\(i + 1))", structureTypeID: i == count ? StructureCatalog.Stock.manhole : StructureCatalog.Stock.catchBasin, location: loc, rimElevation: rim, rotation: d.angle * 180 / .pi))
    }
    net.runs.append(run)
    project.pipeNetworks.append(net)
    // Plain AutoCAD entities: a lot-line layer with a rectangle, a circle, text and an arc.
    project.ensureLayer("C-PROP-LINE", color: 2)
    project.ensureLayer("C-ANNO-TEXT", color: 7)
    if let b = project.bounds {
        let o = Point2D(x: b.minX + b.width * 0.1, y: b.minY + b.height * 0.1)
        let w = b.width * 0.12, h = b.height * 0.08
        let rect = [o, Point2D(x: o.x + w, y: o.y), Point2D(x: o.x + w, y: o.y + h), Point2D(x: o.x, y: o.y + h)]
        project.addEntity(.polyline(vertices: rect.map { PolylineVertex($0) }, closed: true), layer: "C-PROP-LINE")
        project.addEntity(.circle(center: Point2D(x: o.x + w / 2, y: o.y + h / 2), radius: min(w, h) * 0.3), layer: "C-PROP-LINE")
        project.addEntity(.line(start: o, end: Point2D(x: o.x + w, y: o.y + h)), layer: "C-PROP-LINE", color: 1)
        project.addEntity(.arc(center: Point2D(x: o.x + w * 1.4, y: o.y + h / 2), radius: h * 0.4, startAngle: 0, endAngle: .pi), layer: "C-PROP-LINE")
        project.addEntity(.text(insertion: Point2D(x: o.x, y: o.y - h * 0.3), height: h * 0.12, rotation: 0, value: "LOT 1  (drawn with LINE/PLINE/CIRCLE)"), layer: "C-ANNO-TEXT")
    }
    do { try ProjectCodec.encode(project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output): corridor, \(project.sites[si].parcels.count) parcels, graded pad, \(net.structures.count) structures, \(project.entities.count) entities")

default:
    fail("unknown command \(command)")
}
