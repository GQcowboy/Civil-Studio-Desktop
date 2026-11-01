import Foundation
import CivilCore

/// Headless companion to the app (Civil 3D ships `accoreconsole.exe` for the
/// same purpose): convert LandXML or point files into a `.civilstudio`
/// document, build surfaces and print statistics without the UI.
///
///   civilstudio import <file.xml|points.txt> [more inputs…] -o out.civilstudio [--surface NAME] [--metric|--imperial]
///   civilstudio info <file.civilstudio|file.xml>
///   civilstudio export-landxml <file.civilstudio> -o out.xml

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail("usage: civilstudio import|info|export-landxml …") }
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
            if let u = r.unit, project.points.isEmpty, project.surfaces.isEmpty { project.linearUnit = u }
            let added = project.addPoints(r.points)
            for var s in r.surfaces { s.name = project.uniqueName(s.name, existing: project.surfaces.map(\.name)); project.surfaces.append(s) }
            for var a in r.alignments { a.name = project.uniqueName(a.name, existing: project.alignments.map(\.name)); project.alignments.append(a) }
            print("\(url.lastPathComponent): \(added) points, \(r.surfaces.count) surfaces, \(r.alignments.count) alignments" + (r.warnings.isEmpty ? "" : "\n  " + r.warnings.joined(separator: "\n  ")))
        } catch { fail("LandXML read failed: \(error.localizedDescription)") }
    } else if ext == "civilstudio" {
        do { project = try ProjectCodec.decode(Data(contentsOf: url)) } catch { fail("Cannot read project: \(error.localizedDescription)") }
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
    let output = option("-o") ?? "project.civilstudio"
    let surfaceName = option("--surface")
    let metric = flag("--metric"), imperial = flag("--imperial")
    guard !args.isEmpty else { fail("import: no input files") }
    var project = Project(name: URL(fileURLWithPath: output).deletingPathExtension().lastPathComponent)
    for a in args { load(into: &project, url: URL(fileURLWithPath: a)) }
    if metric { project.linearUnit = .meter } else if imperial { project.linearUnit = .foot }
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

case "info":
    guard let path = args.first else { fail("info: missing file") }
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: path))
    print("Units: \(project.linearUnit.rawValue)")
    print("Points: \(project.points.count)")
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

case "export-landxml":
    guard let path = args.first else { fail("export-landxml: missing project") }
    let output = option("-o") ?? "export.xml"
    var project = Project()
    load(into: &project, url: URL(fileURLWithPath: path))
    do { try LandXMLWriter.write(project: project).write(to: URL(fileURLWithPath: output)) } catch { fail("Write failed: \(error.localizedDescription)") }
    print("Wrote \(output)")

default:
    fail("unknown command \(command)")
}
