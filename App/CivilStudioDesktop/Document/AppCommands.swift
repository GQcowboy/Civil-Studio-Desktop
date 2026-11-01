import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CivilCore

/// Sheets the ribbon and menus can present.
enum SheetKind: Identifiable {
    case createSurface, createAlignment, createSurfaceProfile, createLayoutProfile, createSampleLines, volumes, importPoints(URL), eventViewer, surfaceProperties(UUID), alignmentProperties(UUID)

    var id: String {
        switch self {
        case .createSurface: return "createSurface"
        case .createAlignment: return "createAlignment"
        case .createSurfaceProfile: return "createSurfaceProfile"
        case .createLayoutProfile: return "createLayoutProfile"
        case .createSampleLines: return "createSampleLines"
        case .volumes: return "volumes"
        case .importPoints(let u): return "importPoints:\(u.path)"
        case .eventViewer: return "eventViewer"
        case .surfaceProperties(let id): return "surfaceProps:\(id)"
        case .alignmentProperties(let id): return "alignProps:\(id)"
        }
    }
}

/// The command layer: everything the ribbon, menus and Toolspace invoke.
/// Each command corresponds to a Civil 3D command found in the CUIx
/// (`AeccCreateSurface`, `AeccImportPoints`, `AeccLandXMLIn`, ...).
final class AppCommands: ObservableObject {
    unowned let document: ProjectDocument
    @Published var sheet: SheetKind?

    init(document: ProjectDocument) {
        self.document = document
    }

    private var project: Project { document.project }
    private var vs: ViewState { document.viewState }

    func present(_ kind: SheetKind) { sheet = kind }

    // MARK: Import / export (Insert > Import, Output > Export)

    func importPoints() {
        let panel = NSOpenPanel()
        panel.title = "Import Points"
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, UTType(filenameExtension: "txt") ?? .plainText, .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a PNEZD / PENZD / ENZ point file"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sheet = .importPoints(url)
    }

    func importPoints(from url: URL, format: PointFileFormat, intoNewGroup groupName: String?) {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let result = format.parse(text, startingNumber: project.nextPointNumber)
            var group: PointGroup? = nil
            if let groupName, !groupName.isEmpty {
                group = PointGroup(name: project.uniqueName(groupName, existing: project.pointGroups.map(\.name)), explicitPointNumbers: [])
            }
            document.mutate("Import Points") { p in
                let before = Set(p.points.map(\.id))
                _ = p.addPoints(result.points)
                if var g = group {
                    g.explicitPointNumbers = Set(p.points.filter { !before.contains($0.id) }.map(\.number))
                    p.pointGroups.append(g)
                }
            }
            vs.log("Imported \(result.points.count) points from \(url.lastPathComponent) (\(format.name)); \(result.skippedLines) lines skipped.")
            vs.zoomExtentsRequested += 1
        } catch {
            vs.log("Import failed: \(error.localizedDescription)")
        }
    }

    func importLandXML() {
        let panel = NSOpenPanel()
        panel.title = "Import LandXML"
        panel.allowedContentTypes = [.xml]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importLandXML(from: url)
    }

    func importLandXML(from url: URL) {
        do {
            let r = try LandXMLReader.read(url: url)
            document.mutate("Import LandXML") { p in
                if let u = r.unit, p.points.isEmpty, p.surfaces.isEmpty, p.alignments.isEmpty { p.linearUnit = u }
                _ = p.addPoints(r.points)
                for var s in r.surfaces {
                    s.name = p.uniqueName(s.name, existing: p.surfaces.map(\.name))
                    p.surfaces.append(s)
                }
                for var a in r.alignments {
                    a.name = p.uniqueName(a.name, existing: p.alignments.map(\.name))
                    a.defaultCurveRadius = p.linearUnit.isMetric ? 200 : 500
                    p.alignments.append(a)
                }
            }
            var msg = "LandXML \(url.lastPathComponent): \(r.points.count) points, \(r.surfaces.count) surfaces, \(r.alignments.count) alignments."
            if !r.warnings.isEmpty { msg += " " + r.warnings.joined(separator: " ") }
            vs.log(msg)
            vs.zoomExtentsRequested += 1
        } catch {
            vs.log("LandXML import failed: \(error.localizedDescription)")
        }
    }

    func exportLandXML() {
        let panel = NSSavePanel()
        panel.title = "Export to LandXML"
        panel.allowedContentTypes = [.xml]
        panel.nameFieldStringValue = "\(project.name).xml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LandXMLWriter.write(project: project).write(to: url)
            vs.log("Exported LandXML to \(url.lastPathComponent).")
        } catch { vs.log("Export failed: \(error.localizedDescription)") }
    }

    func exportPoints() {
        let panel = NSSavePanel()
        panel.title = "Export Points (PNEZD comma delimited)"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(project.name) points.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PointFileFormat.pnezdComma.serialize(project.points).write(to: url, atomically: true, encoding: .utf8)
            vs.log("Exported \(project.points.count) points.")
        } catch { vs.log("Export failed: \(error.localizedDescription)") }
    }

    // MARK: Create Ground Data / Create Design

    func createSurface(name: String, pointGroupID: UUID, maximumTriangleLength: Double?) {
        guard let group = project.pointGroup(id: pointGroupID) else { return }
        let members = group.members(in: project.points).map(\.location)
        guard members.count >= 3 else { vs.log("Point group \(group.name) has fewer than 3 points."); return }
        let r = DelaunayTriangulator.triangulate(members, maximumTriangleLength: maximumTriangleLength)
        var s = TinSurface(name: project.uniqueName(name, existing: project.surfaces.map(\.name)), description: "From point group \(group.name)", vertices: r.vertices, triangles: r.triangles, sourcePointGroupID: pointGroupID, majorContourInterval: project.linearUnit.defaultMajorContourInterval, minorContourInterval: project.linearUnit.defaultMinorContourInterval, maximumTriangleLength: maximumTriangleLength)
        s.description = "From point group \(group.name)"
        document.mutate("Create Surface") { $0.surfaces.append(s) }
        vs.selection = .surface(s.id)
        vs.log("Created surface \(s.name): \(r.vertices.count) points, \(r.triangles.count) triangles.")
    }

    func rebuildSurface(_ id: UUID) {
        guard let s = project.surface(id: id), let gid = s.sourcePointGroupID, let g = project.pointGroup(id: gid) else { return }
        let r = DelaunayTriangulator.triangulate(g.members(in: project.points).map(\.location), maximumTriangleLength: s.maximumTriangleLength)
        document.mutate("Rebuild Surface") { p in
            guard let i = p.surfaces.firstIndex(where: { $0.id == id }) else { return }
            p.surfaces[i].vertices = r.vertices; p.surfaces[i].triangles = r.triangles
        }
        vs.log("Rebuilt \(s.name).")
    }

    func startAlignment(name: String, startingStation: Double, defaultRadius: Double, kind: Alignment.Kind) {
        let a = Alignment(name: project.uniqueName(name, existing: project.alignments.map(\.name)), kind: kind, startingStation: startingStation, pis: [], defaultCurveRadius: defaultRadius, majorStationInterval: project.linearUnit.defaultMajorStationInterval, minorStationInterval: project.linearUnit.defaultMinorStationInterval)
        document.mutate("Create Alignment") { $0.alignments.append(a) }
        vs.selection = .alignment(a.id)
        vs.tool = .alignmentLayout(alignmentID: a.id)
        vs.log("Alignment Layout Tools: click to place PIs for \(a.name); press Return or double-click to finish, Esc to cancel.")
    }

    func addPI(to alignmentID: UUID, at p: Point2D) {
        document.mutate("Add PI") { proj in
            guard let i = proj.alignments.firstIndex(where: { $0.id == alignmentID }) else { return }
            var pi = AlignmentPI(location: p)
            // Interior PIs get the default free curve radius, as the
            // "Tangent-Tangent (With Curves)" tool does.
            if proj.alignments[i].pis.count >= 1 { pi.radius = proj.alignments[i].defaultCurveRadius }
            if let last = proj.alignments[i].pis.last, last.location.distance(to: p) < 1e-6 { return }
            proj.alignments[i].editPIs { $0.append(pi) }
        }
    }

    func finishAlignmentLayout() {
        guard case .alignmentLayout(let id) = vs.tool else { return }
        vs.tool = .select
        if let a = project.alignment(id: id) {
            if a.pis.count < 2 {
                document.mutate("Cancel Alignment") { $0.alignments.removeAll { $0.id == id } }
                vs.selection = nil
                vs.log("Alignment cancelled (needs at least two PIs).")
            } else {
                // The last PI never carries a curve.
                document.mutate("Finish Alignment") { p in
                    if let i = p.alignments.firstIndex(where: { $0.id == id }) { p.alignments[i].editPIs { $0[$0.count - 1].radius = nil } }
                }
                let g = document.cache.geometry(for: project.alignment(id: id)!)
                vs.log("Alignment \(a.name) created: length \(String(format: "%.3f", g.length)). " + g.warnings.joined(separator: " "))
            }
        }
    }

    func createSurfaceProfile(alignmentID: UUID, surfaceID: UUID, interval: Double) {
        guard let a = project.alignment(id: alignmentID), let s = project.surface(id: surfaceID) else { return }
        let prof = ProfileGeometry.surfaceProfile(alignment: a, surface: s, interval: interval)
        document.mutate("Create Surface Profile") { p in
            if let i = p.alignments.firstIndex(where: { $0.id == alignmentID }) { p.alignments[i].profiles.append(prof) }
        }
        vs.selection = .profile(alignment: alignmentID, profile: prof.id)
        vs.showProfileView = true
        vs.log("Created surface profile \(prof.name) with \(prof.samples.count) samples.")
    }

    func createLayoutProfile(alignmentID: UUID, name: String) {
        guard let a = project.alignment(id: alignmentID) else { return }
        let g = document.cache.geometry(for: a)
        // Seed with a flat tangent at the mean existing-ground elevation so the
        // user can edit PVIs in the inspector right away.
        let eg = a.profiles.first { $0.kind == .surface }
        let z0 = eg.flatMap { ProfileGeometry.elevation(of: $0, at: g.startingStation) } ?? 0
        let z1 = eg.flatMap { ProfileGeometry.elevation(of: $0, at: g.endStation) } ?? 0
        let prof = Profile(name: project.uniqueName(name, existing: a.profiles.map(\.name)), kind: .layout, pvis: [ProfilePVI(station: g.startingStation, elevation: z0), ProfilePVI(station: g.endStation, elevation: z1)])
        document.mutate("Create Layout Profile") { p in
            if let i = p.alignments.firstIndex(where: { $0.id == alignmentID }) { p.alignments[i].profiles.append(prof) }
        }
        vs.selection = .profile(alignment: alignmentID, profile: prof.id)
        vs.showProfileView = true
        vs.log("Created layout profile \(prof.name). Edit PVIs in the properties panel.")
    }

    func createSampleLines(alignmentID: UUID, name: String, interval: Double, left: Double, right: Double, surfaceIDs: [UUID]) {
        let group = SampleLineGroup(name: name, stationInterval: interval, leftSwath: left, rightSwath: right, surfaceIDs: surfaceIDs)
        document.mutate("Create Sample Lines") { p in
            if let i = p.alignments.firstIndex(where: { $0.id == alignmentID }) { p.alignments[i].sampleLineGroups.append(group) }
        }
        vs.selection = .sampleLineGroup(alignment: alignmentID, group: group.id)
        vs.log("Created sample line group \(name).")
    }

    func delete(_ sel: Selection) {
        document.mutate("Delete") { p in
            switch sel {
            case .point(let id): p.points.removeAll { $0.id == id }
            case .pointGroup(let id): p.pointGroups.removeAll { $0.id == id && !$0.includeAll }
            case .surface(let id): p.surfaces.removeAll { $0.id == id }
            case .alignment(let id): p.alignments.removeAll { $0.id == id }
            case .profile(let aid, let pid):
                if let i = p.alignments.firstIndex(where: { $0.id == aid }) { p.alignments[i].profiles.removeAll { $0.id == pid } }
            case .sampleLineGroup(let aid, let gid):
                if let i = p.alignments.firstIndex(where: { $0.id == aid }) { p.alignments[i].sampleLineGroups.removeAll { $0.id == gid } }
            }
        }
        vs.selection = nil
    }

    func zoomExtents() { vs.zoomExtentsRequested += 1 }
}
