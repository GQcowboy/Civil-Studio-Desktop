import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CivilCore

/// Sheets the ribbon and menus can present.
enum SheetKind: Identifiable {
    case createSurface, createAlignment, createSurfaceProfile, createLayoutProfile, createSampleLines, volumes, importPoints(URL), eventViewer, surfaceProperties(UUID), alignmentProperties(UUID)
    case createAssembly, createCorridor, createParcel, createFeatureLine, createGrading, createPipeNetwork, corridorVolumes(UUID), parcelReport(UUID)
    case layerProperties, draftingSettings, customizeRibbon, planSheets, newSheet
    case elevationEditor(site: UUID, line: UUID), superlinesFromObjects
    case pipeRunElevations(network: UUID, run: UUID), pipeCatalog, structureCatalog, catalogLibraries, takeoff
    case createPointGroup, descriptionKeys, setLocation
    case insertBlock, editAttributes(UUID), blockAttributes(UUID)
    case attachXref(URL, ExternalReference.Kind), xrefManager
    case placePdf(URL, UUID?)
    case attachPointCloud(URL)
    case pointCloudManager
    case pointCloudCrops
    case pointCloudStyle(UUID)
    case createSurfaceFromPointCloud(UUID?)
    case exportPointCloud(UUID?)
    case classifyPointCloud(UUID?)
    case autoClassifyPointCloud(UUID?)
    case fitPointClouds(UUID?)
    case drapeToCloud
    case stakeout([EntityRef]), stakeoutReport
    case trenchTemplate(UUID?), trenchMaterials(UUID?)
    case exportIFC, exportPoints, pointDisplay, floorFlatness
    case agentConnector
    case hardscape(HardscapeDraft), hardscapeReport(UUID?), formwork(UUID?), hardscapeSurfaces(UUID?)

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
        case .createAssembly: return "createAssembly"
        case .createCorridor: return "createCorridor"
        case .createParcel: return "createParcel"
        case .createFeatureLine: return "createFeatureLine"
        case .createGrading: return "createGrading"
        case .createPipeNetwork: return "createPipeNetwork"
        case .corridorVolumes(let id): return "corridorVolumes:\(id)"
        case .parcelReport(let id): return "parcelReport:\(id)"
        case .layerProperties: return "layerProperties"
        case .customizeRibbon: return "customizeRibbon"
        case .planSheets: return "planSheets"
        case .newSheet: return "newSheet"
        case .elevationEditor(_, let l): return "elevationEditor:\(l)"
        case .superlinesFromObjects: return "superlinesFromObjects"
        case .draftingSettings: return "draftingSettings"
        case .pipeRunElevations(_, let r): return "pipeRunElevations:\(r)"
        case .pipeCatalog: return "pipeCatalog"
        case .structureCatalog: return "structureCatalog"
        case .catalogLibraries: return "catalogLibraries"
        case .takeoff: return "takeoff"
        case .createPointGroup: return "createPointGroup"
        case .descriptionKeys: return "descriptionKeys"
        case .setLocation: return "setLocation"
        case .insertBlock: return "insertBlock"
        case .editAttributes(let id): return "editAttributes:\(id)"
        case .blockAttributes(let id): return "blockAttributes:\(id)"
        case .attachXref(let u, _): return "attachXref:\(u.path)"
        case .xrefManager: return "xrefManager"
        case .placePdf(let u, let id): return "placePdf:\(u.path):\(id?.uuidString ?? "")"
        case .attachPointCloud(let u): return "attachPointCloud:\(u.path)"
        case .pointCloudManager: return "pointCloudManager"
        case .pointCloudCrops: return "pointCloudCrops"
        case .pointCloudStyle(let id): return "pointCloudStyle:\(id)"
        case .createSurfaceFromPointCloud(let id): return "createSurfaceFromPointCloud:\(id?.uuidString ?? "")"
        case .exportPointCloud(let id): return "exportPointCloud:\(id?.uuidString ?? "")"
        case .classifyPointCloud(let id): return "classifyPointCloud:\(id?.uuidString ?? "")"
        case .autoClassifyPointCloud(let id): return "autoClassifyPointCloud:\(id?.uuidString ?? "")"
        case .fitPointClouds(let id): return "fitPointClouds:\(id?.uuidString ?? "")"
        case .drapeToCloud: return "drapeToCloud"
        case .stakeout(let refs): return "stakeout:\(refs.count)"
        case .stakeoutReport: return "stakeoutReport"
        case .trenchTemplate(let id): return "trenchTemplate:\(id?.uuidString ?? "")"
        case .trenchMaterials(let id): return "trenchMaterials:\(id?.uuidString ?? "")"
        case .exportIFC: return "exportIFC"
        case .exportPoints: return "exportPoints"
        case .pointDisplay: return "pointDisplay"
        case .floorFlatness: return "floorFlatness"
        case .agentConnector: return "agentConnector"
        case .hardscape(let d): return "hardscape:\(d.id?.uuidString ?? d.perimeter?.line.uuidString ?? "")"
        case .hardscapeReport(let id): return "hardscapeReport:\(id?.uuidString ?? "")"
        case .formwork(let id): return "formwork:\(id?.uuidString ?? "")"
        case .hardscapeSurfaces(let id): return "hardscapeSurfaces:\(id?.uuidString ?? "")"
        }
    }
}

/// The command layer: everything the ribbon, menus and Toolspace invoke.
/// Each command corresponds to a Civil 3D command found in the CUIx
/// (`AeccCreateSurface`, `AeccImportPoints`, `AeccLandXMLIn`,
/// `AeccCreateCorridor`, `AeccCreateParcelByLayout`, `AeccCreateNetwork`...).
final class AppCommands: ObservableObject {
    unowned let document: ProjectDocument
    /// The dialogs open over this drawing: each a window of its own that can be moved about, with the
    /// drawing behind it still in use (see `DialogPanelController`).
    let dialogs = DialogPanelController()
    /// Defaults for the pipe commands: the network new runs and structures go
    /// into and the catalog entries they use.
    @Published var currentNetworkID: UUID?
    @Published var currentPipeTypeID: UUID?
    @Published var currentStructureTypeID: UUID?
    /// The floating Point Cloud Classes palette (density, class filter, user classes).
    let cloudClassesPanel = PointCloudClassesPanelController()
    let cloudClassifyPanel = FloatingPanelController(title: "Classify Point Cloud", size: NSSize(width: 360, height: 640), inset: 60)
    let cloudFeaturePanel = FloatingPanelController(title: "Feature Extraction", size: NSSize(width: 560, height: 520), inset: 92)

    init(document: ProjectDocument) {
        self.document = document
    }

    private var project: Project { document.project }
    private var vs: ViewState { document.viewState }

    /// Opens a dialog, or brings it forward when it is already open.
    func present(_ kind: SheetKind) { dialogs.present(kind) }
    func dismiss(_ kind: SheetKind) { dialogs.dismiss(kind) }

    // MARK: Import / export (Insert > Import, Output > Export)

    /// `scripted` is the headless check's stand-in for the file a person picks: the panel is shown and put
    /// away again as if that file had been chosen, so what follows the panel is what is checked.
    func importPoints(scripted: URL? = nil) {
        let panel = NSOpenPanel()
        panel.title = "Import Points"
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, UTType(filenameExtension: "txt") ?? .plainText, .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a point file: the format is picked in the next step"
        if let scripted {
            // Put away once it is up (a busy drawing can keep it from showing for a while), and again until it has gone.
            // A run with no screen may never show it at all: then the wait for it is ended instead. A timer,
            // since the script itself runs as a block of the main queue, which runs no other block meanwhile.
            var tries = 0
            let timer = Timer(timeInterval: 0.4, repeats: true) { _ in
                tries += 1
                if panel.isVisible { panel.cancel(nil) } else if tries > 3 { NSApp.abortModal() }
            }
            RunLoop.main.add(timer, forMode: .common)
            _ = panel.runModal()
            timer.invalidate()
            DispatchQueue.main.async { [weak self] in self?.present(.importPoints(scripted)) }
            return
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Once the file panel has gone (it is still closing here): the dialog then opens over the drawing,
        // in front, with the keyboard.
        DispatchQueue.main.async { [weak self] in self?.present(.importPoints(url)) }
    }

    /// A point file's text, whatever it was saved as: UTF-8 (with or without a byte order mark), UTF-16 from
    /// a spreadsheet's "Unicode text", or the Windows and Mac encodings older data collectors write. A file
    /// kept in a cloud folder is fetched first. Throws with the reason when it cannot be read at all.
    static func pointFileText(_ url: URL) throws -> String {
        var data: Data?
        var failure: Error?
        var coordinating: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinating) { u in
            do { data = try Data(contentsOf: u) } catch { failure = error }
        }
        if let e = failure ?? coordinating { throw e }
        guard var d = data else { throw CocoaError(.fileReadUnknown) }
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d.removeFirst(3) }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]), let s = String(data: d, encoding: .utf16) { return s }
        if let s = String(data: d, encoding: .utf8) { return s }
        // Every other byte zero: UTF-16 with no mark.
        if d.count >= 4, d[1] == 0, d[3] == 0, let s = String(data: d, encoding: .utf16LittleEndian) { return s }
        if let s = String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .macOSRoman) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    func importPoints(from url: URL, format: PointFileFormat, intoNewGroup groupName: String?, text given: String? = nil) {
        do {
            // The dialog hands over the text it read and showed, so what is imported is what was previewed.
            let text = try given ?? Self.pointFileText(url)
            let result = format.parse(text, startingNumber: project.nextPointNumber)
            var group: PointGroup? = nil
            if let groupName, !groupName.isEmpty {
                group = PointGroup(name: project.uniqueName(groupName, existing: project.pointGroups.map(\.name)), explicitPointNumbers: [])
            }
            var keyed = 0
            document.mutate("Import Points") { p in
                let before = Set(p.points.map(\.id))
                _ = p.addPoints(result.points)
                let added = Set(p.points.filter { !before.contains($0.id) }.map(\.id))
                if var g = group {
                    g.explicitPointNumbers = Set(p.points.filter { added.contains($0.id) }.map(\.number))
                    p.pointGroups.append(g)
                }
                keyed = p.applyDescriptionKeys(to: added)
            }
            vs.log("Imported \(result.points.count) points from \(url.lastPathComponent) (\(format.name)); \(result.skippedLines) lines skipped; \(keyed) matched description keys.")
            document.engine.log("Imported \(result.points.count) points from \(url.lastPathComponent) as \(format.name); \(result.skippedLines) lines skipped.")
            vs.zoomExtentsRequested += 1
        } catch {
            let message = "Import failed: \(url.lastPathComponent) could not be read (\(error.localizedDescription))."
            vs.log(message); document.engine.log(message)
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
                if let u = r.unit, p.points.isEmpty, p.surfaces.isEmpty, p.alignments.isEmpty { p.setLinearUnit(u) }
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
                if !r.parcels.isEmpty {
                    let si = p.defaultSiteIndex()
                    for var pc in r.parcels { pc.number = p.sites[si].nextParcelNumber; p.sites[si].parcels.append(pc) }
                }
                for var n in r.pipeNetworks {
                    n.referenceSurfaceID = p.surfaces.first?.id
                    p.add(network: n)
                }
            }
            var msg = "LandXML \(url.lastPathComponent): \(r.points.count) points, \(r.surfaces.count) surfaces, \(r.alignments.count) alignments, \(r.parcels.count) parcels, \(r.pipeNetworks.count) pipe networks."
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
            try LandXMLWriter.write(project: project, extraSurfaces: document.derivedSurfaces).write(to: url)
            vs.log("Exported LandXML to \(url.lastPathComponent) (including corridor and grading surfaces).")
        } catch { vs.log("Export failed: \(error.localizedDescription)") }
    }

    // MARK: DXF (DXFIN / DXFOUT)

    func importDXF() {
        let panel = NSOpenPanel()
        panel.title = "Import DWG or DXF"
        panel.message = "AutoCAD drawings (2000 to 2018 DWG) and DXF: layers, blocks and entities are added to this drawing"
        panel.allowedContentTypes = UTType.cadDrawings
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importDXF(from: url)
    }

    /// Adds a DWG or DXF drawing's layers, blocks and entities to this drawing.
    func importDXF(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let kind = CADFileReader.describe(data)
            let r = try CADFileReader.read(data: data)
            document.mutate("Import DXF") { p in
                if let u = r.unit, p.bounds == nil { p.setLinearUnit(u) }
                for l in r.layers where p.layer(named: l.name) == nil { p.layers.append(l) }
                AppCommands.merge(blocks: r.blocks, into: &p)
                for e in r.entities { p.ensureLayer(e.layer); p.entities.append(e) }
                for var s in r.surfaces {
                    s.name = p.uniqueName(s.name, existing: p.surfaces.map(\.name))
                    s.majorContourInterval = p.linearUnit.defaultMajorContourInterval
                    s.minorContourInterval = p.linearUnit.defaultMinorContourInterval
                    p.surfaces.append(s)
                }
            }
            var msg = "\(kind) \(url.lastPathComponent): \(r.entities.count) entities from \(r.layers.count) layers, \(r.blocks.count) block definition(s), \(r.insertCount) block reference(s)\(r.surfaces.isEmpty ? "" : ", \(r.surfaces.count) surface(s) from 3D faces")."
            if !r.warnings.isEmpty { msg += " " + r.warnings.joined(separator: " ") }
            vs.log(msg)
            document.engine.log(msg)
            vs.zoomExtentsRequested += 1
        } catch {
            vs.log("Import failed: \(error)")
            document.engine.log("Import of \(url.lastPathComponent) failed: \(error)")
        }
    }

    func importIFC() {
        let panel = NSOpenPanel()
        panel.title = "Import IFC"
        panel.allowedContentTypes = [UTType(filenameExtension: "ifc") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importIFC(from: url)
    }

    /// Reads IfcPipeSegment / IfcDistributionChamberElement geometry into a new
    /// pipe network, adding the pipe sizes and structure parts it finds to the catalogs.
    func importIFC(from url: URL) {
        do {
            let r = try IFCReader.read(url: url).scaled(to: project.linearUnit)
            var n = r.network
            n.name = url.deletingPathExtension().lastPathComponent
            n.referenceSurfaceID = project.surfaces.first?.id
            n.referenceAlignmentID = document.contextAlignmentID
            n.defaultCover = project.linearUnit.isMetric ? 1 : 3
            document.mutate("Import IFC") { p in p.add(network: n) }
            currentNetworkID = project.pipeNetworks.last?.id
            vs.showPipeNetworks = true
            var msg = "IFC \(url.lastPathComponent) (\(r.schema)): \(r.pipeSegments) pipe segments → \(n.runs.count) run(s), \(r.structures) structure(s); \(r.network.pendingPipeTypes.count) pipe type(s) and \(r.network.pendingStructureTypes.count) structure type(s) added to the catalogs."
            if !r.skipped.isEmpty { msg += " Skipped \(r.skipped.count) element(s) without readable geometry." }
            if !r.warnings.isEmpty { msg += " " + r.warnings.joined(separator: " ") }
            vs.log(msg)
            document.engine.log(msg)
            if let id = project.pipeNetworks.last?.id { vs.selection = .pipeNetwork(id) }
            vs.zoomExtentsRequested += 1
        } catch {
            vs.log("IFC import failed: \(error)")
            document.engine.log("IFC import failed: \(error)")
        }
    }

    /// Export to IFC: the dialog that asks where the model sits and in what unit.
    func exportIFC() { present(.exportIFC) }

    /// Writes the pipe networks (all, or those named) and the hardscapes (all, those named, or none for an
    /// empty set) to an IFC file; asks where when no file is given.
    func exportIFC(options: IFCExportOptions, networkIDs: Set<UUID>?, hardscapeIDs: Set<UUID>? = nil, to file: URL? = nil) {
        var url = file
        if url == nil {
            let panel = NSSavePanel()
            panel.title = "Export to IFC"
            panel.allowedContentTypes = [UTType(filenameExtension: "ifc") ?? .data]
            panel.nameFieldStringValue = "\(project.name).ifc"
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        guard let url else { return }
        let nets = project.pipeNetworks.filter { networkIDs == nil || networkIDs!.contains($0.id) }
        do {
            try IFCWriter.write(project: project, networkIDs: networkIDs, hardscapeIDs: hardscapeIDs, options: options).write(to: url, atomically: true, encoding: .utf8)
            let unit = options.fileUnit(for: project.linearUnit)
            let paved = hardscapeModels(hardscapeIDs).filter(\.isValid)
            let courses = paved.reduce(0) { $0 + $1.layers.filter { $0.layer.thickness > 0 }.count }
            let msg = "Exported IFC4 to \(url.lastPathComponent): \(nets.reduce(0) { $0 + $1.runs.count }) pipe runs and \(nets.reduce(0) { $0 + $1.structures.count }) structures" + (paved.isEmpty ? "" : ", \(paved.count) hardscape\(paved.count == 1 ? "" : "s") (\(courses) course\(courses == 1 ? "" : "s"))") + ", \(options.position.rawValue.lowercased()), in \(unit == .meter ? "metres" : unit.abbreviation)."
            vs.log(msg); document.engine.log(msg)
        } catch {
            vs.log("Export failed: \(error.localizedDescription)"); document.engine.log("Export failed: \(error.localizedDescription)")
        }
    }

    /// Set Location: stores the coordinate system and background map choice.
    func setLocation(_ geo: GeoLocation, map: MapSource, opacity: Double) {
        document.mutate("Set Location") { p in p.geoLocation = geo; p.backgroundMap = map.rawValue; p.mapOpacity = opacity }
        let c = project.bounds?.center
        let ll = c.map { geo.toLatLon($0, unit: project.linearUnit) }
        vs.log("Location set: \(geo.summary)\(ll.map { String(format: "; drawing centre at %.6f, %.6f", $0.lat, $0.lon) } ?? ""). Background map: \(map.rawValue).")
        vs.redrawTick += 1
    }

    /// Ties the drawing to a catalog coordinate system: the location follows
    /// automatically (and the map turns on if none was chosen). `adoptUnit`
    /// switches the drawing to the zone's unit first (for a fresh drawing).
    func setCoordinateSystem(code: String?, adoptUnit: Bool = false) {
        guard let code, let cs = CoordinateSystemCatalog.system(code: code) else {
            document.mutate("Clear Coordinate System") { $0.geoLocation = nil }
            vs.log("Coordinate system cleared; the drawing is in local coordinates.")
            vs.redrawTick += 1
            return
        }
        var switched = false
        document.mutate("Set Coordinate System") { p in
            if adoptUnit, p.linearUnit != cs.preferredUnit { p.setLinearUnit(cs.preferredUnit); switched = true }
            p.geoLocation = cs.geoLocation(unit: p.linearUnit)
            if MapSource(rawValue: p.backgroundMap) == nil || p.backgroundMap == MapSource.none.rawValue { p.backgroundMap = MapSource.esriImagery.rawValue }
        }
        let c = project.bounds?.center
        let ll = c.map { project.geoLocation!.toLatLon($0, unit: project.linearUnit) }
        vs.log("Coordinate system: \(cs.name) (\(cs.kindName), \(cs.datum))\(switched ? "; drawing units set to \(cs.preferredUnit.abbreviation)" : "")\(ll.map { String(format: "; drawing centre at %.6f, %.6f", $0.lat, $0.lon) } ?? ""). Background map: \(project.backgroundMap).")
        vs.redrawTick += 1
    }

    func setBackgroundMap(_ map: MapSource) {
        document.mutate("Background Map") { $0.backgroundMap = map.rawValue }
        if map != .none, project.geoLocation == nil { vs.log("Set the drawing's location first (Set Location) so the map can be placed."); present(.setLocation) }
        vs.redrawTick += 1
    }

    func setMapOpacity(_ v: Double) { document.mutate("Map Opacity") { $0.mapOpacity = max(0.05, min(1, v)) }; vs.redrawTick += 1 }

    func exportDXF() {
        let panel = NSSavePanel()
        panel.title = "Export to DXF"
        panel.allowedContentTypes = [UTType(filenameExtension: "dxf") ?? .data]
        panel.nameFieldStringValue = "\(project.name).dxf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DXFWriter.write(project: project).write(to: url, atomically: true, encoding: .utf8)
            vs.log("Exported DXF to \(url.lastPathComponent) (entities, blocks, COGO points, parcels, superlines, alignments)." + (project.xrefs.isEmpty ? "" : " External references are not written; bind them first to include them."))
        } catch { vs.log("Export failed: \(error.localizedDescription)") }
    }

    /// Writes the drawing as an AutoCAD 2000 DWG, which every AutoCAD since opens; asks where when no file is given.
    func exportDWG(to file: URL? = nil, surfaces: Bool = false) {
        var url = file
        var options = DWGWriter.Options()
        options.includeSurfaces = surfaces
        if url == nil {
            let panel = NSSavePanel()
            panel.title = "Export to DWG"
            panel.message = "Saves an AutoCAD 2000 drawing: layers, blocks and entities, with COGO points, parcels, superlines and alignments as AutoCAD objects."
            panel.allowedContentTypes = [UTType(filenameExtension: "dwg") ?? .data]
            panel.nameFieldStringValue = "\(project.name).dwg"
            let faces = NSButton(checkboxWithTitle: "Include surfaces as 3D faces", target: nil, action: nil)
            faces.isEnabled = !project.surfaces.isEmpty
            let holder = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 32))
            faces.frame = NSRect(x: 16, y: 6, width: 300, height: 20)
            holder.addSubview(faces)
            panel.accessoryView = holder
            guard panel.runModal() == .OK else { return }
            options.includeSurfaces = faces.state == .on
            url = panel.url
        }
        guard let url else { return }
        do {
            let out = DWGWriter.export(project: project, options: options)
            try out.data.write(to: url, options: .atomic)
            let msg = "Exported DWG (AutoCAD 2000 format) to \(url.lastPathComponent): \(out.layers) layer\(out.layers == 1 ? "" : "s"), \(out.blocks) block\(out.blocks == 1 ? "" : "s"), \(out.entities) model space entit\(out.entities == 1 ? "y" : "ies")." + (project.xrefs.isEmpty ? "" : " External references are not written; bind them first to include them.")
            vs.log(msg); document.engine.log(msg)
        } catch { vs.log("Export failed: \(error.localizedDescription)"); document.engine.log("Export failed: \(error.localizedDescription)") }
    }

    /// Runs a CAD command by name (ribbon and menu buttons).
    func run(_ command: String) { document.engine.run(command) }

    // MARK: Superlines from objects (Create Feature Lines from Objects)

    struct SuperlineConversionOptions {
        enum ElevationSource { case entity, surface, fixed }
        var siteID: UUID?
        var name = "Superline"
        var eraseEntities = true
        var elevationSource = ElevationSource.surface
        var surfaceID: UUID?
        var fixedElevation = 0.0
        var relativeOffset = 0.0
        var intermediateInterval: Double?
        var weed: (Double, Double)?
    }

    func createSuperlines(from entities: [DrawingEntity], options o: SuperlineConversionOptions) {
        let ents = entities.filter { !$0.segments.isEmpty }
        guard !ents.isEmpty else { vs.log("Select lines, arcs or polylines first."); return }
        let sid = ensureSite(o.siteID)
        let query = o.elevationSource == .surface ? o.surfaceID.flatMap { document.surface($0) }.map { document.cache.query(for: $0) } : nil
        var created: [EntityRef] = []
        document.mutate("Create Superlines from Objects") { p in
            guard let si = p.sites.firstIndex(where: { $0.id == sid }) else { return }
            for (k, e) in ents.enumerated() {
                var pts = e.polylinePoints(chordTolerance: 0.05)
                if e.isClosed, pts.count > 1, pts.first!.distance(to: pts.last!) < 1e-9 { pts.removeLast() }
                let base = ents.count == 1 ? o.name : "\(o.name) (\(k + 1))"
                var fl = FeatureLine(name: p.uniqueName(base, existing: p.sites[si].featureLines.map(\.name)), points: pts.map { q in
                    let z: Double
                    switch o.elevationSource {
                    case .entity: z = e.elevation
                    case .fixed: z = o.fixedElevation
                    case .surface: z = (query?.elevation(at: q) ?? e.elevation) + o.relativeOffset
                    }
                    return Point3D(x: q.x, y: q.y, z: z)
                }, closed: e.isClosed)
                if let iv = o.intermediateInterval, iv > 0 {
                    fl.insertIntermediatePoints(interval: iv, surface: query)
                    if o.relativeOffset != 0, query != nil { for i in fl.points.indices { fl.points[i].z += o.relativeOffset } }
                }
                if let (d, t) = o.weed { fl.weed(distance: d, tolerance: t) }
                p.sites[si].featureLines.append(fl)
                created.append(.featureLine(site: sid, line: fl.id))
                if o.eraseEntities { p.entities.removeAll { $0.id == e.id } }
            }
        }
        vs.showFeatureLines = true
        vs.selectedRefs = created
        vs.log("Created \(created.count) superline(s) in \(project.site(id: sid)?.name ?? "site")\(query != nil ? " with elevations from the surface" : "").")
    }

    /// Export Points: the dialog that asks which points and in which format.
    func exportPoints() { present(.exportPoints) }

    /// Writes points to a file in a point file format; asks where when no file is given.
    func exportPoints(_ points: [CogoPoint], format: PointFileFormat, what: String, to file: URL? = nil) {
        var url = file
        if url == nil {
            let panel = NSSavePanel()
            panel.title = "Export Points (\(format.name))"
            panel.allowedContentTypes = [UTType(filenameExtension: format.delimiter.fileExtension) ?? .plainText, .plainText]
            panel.allowsOtherFileTypes = true
            panel.nameFieldStringValue = "\(project.name) points.\(format.delimiter.fileExtension)"
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        guard let url else { return }
        do {
            try format.serialize(points).write(to: url, atomically: true, encoding: .utf8)
            let msg = "Exported \(points.count) points (\(what)) to \(url.lastPathComponent) as \(format.name)."
            vs.log(msg); document.engine.log(msg)
        } catch {
            vs.log("Export failed: \(error.localizedDescription)"); document.engine.log("Export failed: \(error.localizedDescription)")
        }
    }

    // MARK: Create Ground Data / Create Design

    /// Builds a surface from a definition (point groups, points, breaklines,
    /// drawing objects), as Civil 3D's Create Surface followed by adding data.
    func createSurface(name: String, definition: [SurfaceDefinitionItem], maximumTriangleLength: Double?) {
        let r = SurfaceBuilder.build(definition: definition, project: project, maximumTriangleLength: maximumTriangleLength)
        guard r.triangles.count >= 1 else { vs.log("Surface not created: " + (r.warnings.first ?? "fewer than 3 points.")); return }
        let s = TinSurface(name: project.uniqueName(name, existing: project.surfaces.map(\.name)), description: describe(definition), vertices: r.vertices, triangles: r.triangles, definition: definition, majorContourInterval: project.linearUnit.defaultMajorContourInterval, minorContourInterval: project.linearUnit.defaultMinorContourInterval, maximumTriangleLength: maximumTriangleLength)
        document.mutate("Create Surface") { $0.surfaces.append(s) }
        vs.selection = .surface(s.id)
        vs.showContours = true
        var msg = "Created surface \(s.name): \(r.vertices.count) points, \(r.triangles.count) triangles"
        if r.breaklineSegments > 0 { msg += ", \(r.enforcedSegments)/\(r.breaklineSegments) breakline segments enforced" }
        if !r.warnings.isEmpty { msg += ". " + r.warnings.joined(separator: " ") }
        vs.log(msg + ".")
        document.engine.log(msg + ".")
    }

    func rebuildSurface(_ id: UUID) {
        guard let s = project.surface(id: id), s.isRebuildable else { vs.log("That surface has no definition to rebuild from."); return }
        let r = SurfaceBuilder.build(definition: s.definition, project: project, maximumTriangleLength: s.maximumTriangleLength)
        guard !r.triangles.isEmpty else { vs.log("Rebuild of \(s.name) produced no triangles: " + (r.warnings.first ?? "")); return }
        document.mutate("Rebuild Surface") { p in
            guard let i = p.surfaces.firstIndex(where: { $0.id == id }) else { return }
            p.surfaces[i].vertices = r.vertices; p.surfaces[i].triangles = r.triangles
        }
        vs.log("Rebuilt \(s.name): \(r.vertices.count) points, \(r.triangles.count) triangles" + (r.breaklineSegments > 0 ? ", \(r.enforcedSegments)/\(r.breaklineSegments) breakline segments" : "") + ".")
    }

    /// Adds definition items (from the selection or a menu) to a surface and rebuilds it.
    func addToSurface(_ id: UUID, items: [SurfaceDefinitionItem]) {
        guard let s = project.surface(id: id) else { return }
        let fresh = items.filter { !s.definition.contains($0) }
        guard !fresh.isEmpty else { vs.log("Nothing new to add to \(s.name)."); return }
        document.mutate("Add to Surface") { p in
            guard let i = p.surfaces.firstIndex(where: { $0.id == id }) else { return }
            p.surfaces[i].definition += fresh
            let r = SurfaceBuilder.build(definition: p.surfaces[i].definition, project: p, maximumTriangleLength: p.surfaces[i].maximumTriangleLength)
            if !r.triangles.isEmpty { p.surfaces[i].vertices = r.vertices; p.surfaces[i].triangles = r.triangles }
            p.surfaces[i].description = self.describe(p.surfaces[i].definition)
        }
        vs.log("Added \(fresh.count) item(s) to \(s.name) and rebuilt it: " + fresh.map { describe([$0]) }.joined(separator: ", ") + ".")
    }

    func removeFromSurface(_ id: UUID, item: SurfaceDefinitionItem) {
        document.mutate("Remove from Surface") { p in
            guard let i = p.surfaces.firstIndex(where: { $0.id == id }) else { return }
            p.surfaces[i].definition.removeAll { $0 == item }
            let r = SurfaceBuilder.build(definition: p.surfaces[i].definition, project: p, maximumTriangleLength: p.surfaces[i].maximumTriangleLength)
            if !r.triangles.isEmpty { p.surfaces[i].vertices = r.vertices; p.surfaces[i].triangles = r.triangles }
        }
    }

    /// Definition items for the current selection: COGO points, superlines
    /// (as breaklines), drawing lines/polylines (as breaklines) and drawing points.
    func definitionFromSelection() -> [SurfaceDefinitionItem] {
        var out: [SurfaceDefinitionItem] = []
        var numbers: [Int] = [], breaklines: [UUID] = [], pointEntities: [UUID] = []
        for r in vs.selectedRefs {
            switch r {
            case .cogoPoint(let id): if let pt = project.points.first(where: { $0.id == id }) { numbers.append(pt.number) }
            case .featureLine(let sid, let lid): out.append(.breakline(site: sid, line: lid))
            case .drawing(let id):
                guard let e = project.entity(id: id) else { continue }
                if case .point = e.geometry { pointEntities.append(id) } else if !e.segments.isEmpty { breaklines.append(id) }
            default: break
            }
        }
        if case .pointGroup(let g)? = vs.selection { out.append(.pointGroup(g)) }
        if case .featureLine(let sid, let lid)? = vs.selection, !out.contains(.breakline(site: sid, line: lid)) { out.append(.breakline(site: sid, line: lid)) }
        if !numbers.isEmpty { out.append(.points(numbers)) }
        out += breaklines.map { .entityBreakline($0) }
        if !pointEntities.isEmpty { out.append(.entityPoints(pointEntities)) }
        return out
    }

    func describe(_ items: [SurfaceDefinitionItem]) -> String {
        items.map { item -> String in
            switch item {
            case .pointGroup(let g): return "point group \(project.pointGroup(id: g)?.name ?? "?")"
            case .points(let n): return "\(n.count) points"
            case .breakline(let sid, let lid): return "breakline \(project.site(id: sid)?.featureLine(id: lid)?.name ?? "?")"
            case .entityBreakline(let e): return "breakline \(project.entity(id: e)?.typeName.lowercased() ?? "entity")"
            case .entityPoints(let ids): return "\(ids.count) drawing points"
            }
        }.joined(separator: ", ")
    }

    /// Saves a derived (corridor/grading) surface as a regular surface object.
    func extractSurface(_ s: TinSurface) {
        var copy = s
        copy.id = UUID()
        copy.name = project.uniqueName(s.name, existing: project.surfaces.map(\.name))
        document.mutate("Extract Surface") { $0.surfaces.append(copy) }
        vs.selection = .surface(copy.id)
        vs.log("Extracted \(copy.name) as a static surface.")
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
        guard let a = project.alignment(id: alignmentID), let s = document.surface(surfaceID) else { return }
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

    // MARK: Assemblies and corridors (Home ▸ Create Design ▸ Assembly / Corridor)

    func createAssembly(name: String, template: Assembly.Template) {
        let a = Assembly.fromTemplate(template, name: project.uniqueName(name, existing: project.assemblies.map(\.name)), metric: project.linearUnit.isMetric)
        document.mutate("Create Assembly") { $0.assemblies.append(a) }
        vs.selection = .assembly(a.id)
        vs.log("Created assembly \(a.name) (\(a.subassemblies.count) subassemblies). Edit subassembly parameters in the properties panel.")
    }

    func createCorridor(name: String, alignmentID: UUID, profileID: UUID, assemblyID: UUID, targetSurfaceID: UUID?, frequency: Double) {
        guard let a = project.alignment(id: alignmentID) else { return }
        let g = document.cache.geometry(for: a)
        let region = CorridorRegion(assemblyID: assemblyID, startStation: g.startingStation, endStation: g.endStation, frequency: frequency)
        let c = Corridor(name: project.uniqueName(name, existing: project.corridors.map(\.name)), baselines: [CorridorBaseline(alignmentID: alignmentID, profileID: profileID, regions: [region])], targetSurfaceID: targetSurfaceID)
        document.mutate("Create Corridor") { $0.corridors.append(c) }
        vs.selection = .corridor(c.id)
        vs.showCorridors = true
        let m = document.cache.corridorModel(for: c, project: project)
        vs.log(String(format: "Created corridor %@: %d sections, cut %@, fill %@. %@", c.name, m.sections.count, project.volumes.string(m.totalCut), project.volumes.string(m.totalFill), m.warnings.first ?? ""))
    }

    // MARK: Sites: parcels, superlines, grading

    private func ensureSite(_ id: UUID?) -> UUID {
        if let id, project.site(id: id) != nil { return id }
        var newID: UUID? = nil
        document.mutate("Create Site") { p in
            let i = p.defaultSiteIndex()
            newID = p.sites[i].id
        }
        return newID ?? project.sites[0].id
    }

    func createSite(name: String) {
        let s = Site(name: project.uniqueName(name, existing: project.sites.map(\.name)))
        document.mutate("Create Site") { $0.sites.append(s) }
        vs.selection = .site(s.id)
    }

    func startParcel(siteID: UUID?, name: String?, style: String) {
        let sid = ensureSite(siteID)
        guard let site = project.site(id: sid) else { return }
        let pc = Parcel(number: site.nextParcelNumber, name: name, style: style)
        document.mutate("Create Parcel") { p in
            if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].parcels.append(pc) }
        }
        vs.selection = .parcel(site: sid, parcel: pc.id)
        vs.tool = .parcelLayout(siteID: sid, parcelID: pc.id)
        vs.showParcels = true
        vs.log("Parcel Layout Tools: click the boundary vertices of \(pc.name); Return or double-click closes the parcel, Esc cancels.")
    }

    func addParcelVertex(siteID: UUID, parcelID: UUID, at p: Point2D) {
        document.mutate("Add Parcel Vertex") { proj in
            guard let si = proj.sites.firstIndex(where: { $0.id == siteID }), let pi = proj.sites[si].parcels.firstIndex(where: { $0.id == parcelID }) else { return }
            if let last = proj.sites[si].parcels[pi].vertices.last, last.distance(to: p) < 1e-6 { return }
            proj.sites[si].parcels[pi].vertices.append(p)
        }
    }

    func startFeatureLine(siteID: UUID?, name: String, surfaceID: UUID?) {
        let sid = ensureSite(siteID)
        guard let site = project.site(id: sid) else { return }
        let fl = FeatureLine(name: project.uniqueName(name, existing: site.featureLines.map(\.name)))
        document.mutate("Create Superline") { p in
            if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].featureLines.append(fl) }
        }
        vs.selection = .featureLine(site: sid, line: fl.id)
        vs.tool = .featureLineLayout(siteID: sid, lineID: fl.id, surfaceID: surfaceID)
        vs.showFeatureLines = true
        vs.log("Create Superline: click vertices (elevations from \(document.surface(surfaceID)?.name ?? "the last vertex")); Return finishes, ⇧Return closes, Esc cancels.")
    }

    func addFeatureLineVertex(siteID: UUID, lineID: UUID, surfaceID: UUID?, at p: Point2D) {
        let z = surfaceID.flatMap { document.surface($0) }.flatMap { document.cache.query(for: $0).elevation(at: p) }
        document.mutate("Add Superline Vertex") { proj in
            guard let si = proj.sites.firstIndex(where: { $0.id == siteID }), let li = proj.sites[si].featureLines.firstIndex(where: { $0.id == lineID }) else { return }
            let last = proj.sites[si].featureLines[li].points.last
            if let last, last.plan.distance(to: p) < 1e-6 { return }
            proj.sites[si].featureLines[li].points.append(Point3D(x: p.x, y: p.y, z: z ?? last?.z ?? 0))
        }
    }

    func createGrading(siteID: UUID, featureLineID: UUID, groupName: String, side: GradingSide, criteria: GradingCriteria, targetSurfaceID: UUID?, interval: Double) {
        guard let site = project.site(id: siteID), let fl = site.featureLine(id: featureLineID) else { return }
        let grading = Grading(name: "\(fl.name) grading", featureLineID: featureLineID, side: side, criteria: criteria, targetSurfaceID: targetSurfaceID, projectionInterval: interval)
        var groupID: UUID? = site.gradingGroups.first { $0.name == groupName }?.id
        document.mutate("Create Grading") { p in
            guard let si = p.sites.firstIndex(where: { $0.id == siteID }) else { return }
            if let gid = groupID, let gi = p.sites[si].gradingGroups.firstIndex(where: { $0.id == gid }) {
                p.sites[si].gradingGroups[gi].gradings.append(grading)
            } else {
                let g = GradingGroup(name: groupName, gradings: [grading])
                groupID = g.id
                p.sites[si].gradingGroups.append(g)
            }
        }
        if let gid = groupID { vs.selection = .gradingGroup(site: siteID, group: gid) }
        if let gid = groupID, let m = document.gradingModel(site: siteID, group: gid) {
            let g = m.gradings.last
            vs.log("Created grading from \(fl.name): \(g?.projections.count ?? 0) projections. " + (g?.warnings.first ?? ""))
        }
    }

    // MARK: Pipe networks

    @discardableResult
    func createPipeNetwork(name: String, surfaceID: UUID?, alignmentID: UUID?, cover: Double) -> UUID {
        let n = PipeNetwork(name: project.uniqueName(name, existing: project.pipeNetworks.map(\.name)), referenceSurfaceID: surfaceID, referenceAlignmentID: alignmentID, defaultCover: cover)
        document.mutate("Create Pipe Network") { $0.pipeNetworks.append(n) }
        currentNetworkID = n.id
        vs.selection = .pipeNetwork(n.id)
        vs.showPipeNetworks = true
        vs.log("Pipe network \(n.name) created. PIPERUN draws pipe runs into it, STRUCTURE places structures.")
        return n.id
    }

    /// The network new runs and structures go into: the selected one, the
    /// current one, the last one, or a new "Network - (1)".
    func targetNetworkID(in p: inout Project) -> UUID {
        if let id = vs.selection?.networkID, p.pipeNetwork(id: id) != nil { currentNetworkID = id; return id }
        if let id = currentNetworkID, p.pipeNetwork(id: id) != nil { return id }
        if let n = p.pipeNetworks.last { currentNetworkID = n.id; return n.id }
        let n = PipeNetwork(name: p.uniqueName("Network - (1)", existing: p.pipeNetworks.map(\.name)), referenceSurfaceID: p.surfaces.first?.id, referenceAlignmentID: document.contextAlignmentID, defaultCover: p.linearUnit.isMetric ? 1 : 3)
        p.pipeNetworks.append(n)
        currentNetworkID = n.id
        return n.id
    }

    func defaultPipeType() -> PipeType? { project.pipeCatalog.type(id: currentPipeTypeID) ?? project.pipeCatalog.types.first }
    func defaultStructureType() -> StructureType? { project.structureCatalog.type(id: currentStructureTypeID) ?? project.structureCatalog.types.first }

    /// Invert for a new run vertex: the surface minus the network's cover and
    /// the pipe's outside height, else the previous invert (flat), else 0.
    func defaultInvert(network n: PipeNetwork, type t: PipeType, at p: Point2D, previous: Double?) -> Double {
        let surf = n.referenceSurfaceID.flatMap { document.surface($0) } ?? project.surfaces.first
        if let s = surf, let z = document.cache.query(for: s).elevation(at: p) { return z - n.defaultCover - t.outerHeight }
        return previous ?? 0
    }

    /// Sets every vertex of a run from the surface (invert = surface − cover − outside height).
    func setRunElevationsFromSurface(networkID: UUID, runID: UUID) {
        guard let n = project.pipeNetwork(id: networkID), let r = n.run(id: runID), let t = project.pipeCatalog.type(id: r.pipeTypeID) else { return }
        let surf = n.referenceSurfaceID.flatMap { document.surface($0) } ?? project.surfaces.first
        guard let s = surf else { vs.log("No surface to take elevations from."); return }
        let q = document.cache.query(for: s)
        document.mutate("Inverts from Surface") { p in
            guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == networkID }), let ri = p.pipeNetworks[ni].runs.firstIndex(where: { $0.id == runID }) else { return }
            for i in p.pipeNetworks[ni].runs[ri].points.indices {
                if let z = q.elevation(at: p.pipeNetworks[ni].runs[ri].points[i].plan) { p.pipeNetworks[ni].runs[ri].points[i].z = z - n.defaultCover - t.outerHeight }
            }
        }
        vs.log("Inverts of \(r.name) set from \(s.name) at \(n.defaultCover) cover.")
    }

    /// Sets a structure's rim from the surface.
    func setRimFromSurface(networkID: UUID, structureID: UUID) {
        guard let n = project.pipeNetwork(id: networkID), let st = n.structure(id: structureID) else { return }
        let surf = n.referenceSurfaceID.flatMap { document.surface($0) } ?? project.surfaces.first
        guard let s = surf, let z = document.cache.query(for: s).elevation(at: st.location) else { vs.log("No surface elevation at \(st.name)."); return }
        document.mutate("Rim from Surface") { p in
            guard let ni = p.pipeNetworks.firstIndex(where: { $0.id == networkID }), let si = p.pipeNetworks[ni].structures.firstIndex(where: { $0.id == structureID }) else { return }
            p.pipeNetworks[ni].structures[si].rimElevation = z
        }
    }

    // MARK: Generic layout control (Return / Esc)

    func finishLayout(close: Bool = false) {
        switch vs.tool {
        case .alignmentLayout: finishAlignmentLayout()
        case .parcelLayout(let sid, let pid):
            vs.tool = .select
            let count = project.site(id: sid)?.parcels.first { $0.id == pid }?.vertices.count ?? 0
            if count < 3 {
                document.mutate("Cancel Parcel") { p in if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].parcels.removeAll { $0.id == pid } } }
                vs.selection = nil
                vs.log("Parcel cancelled (needs at least three vertices).")
            } else if let pc = project.site(id: sid)?.parcels.first(where: { $0.id == pid }) {
                vs.log(String(format: "Parcel %@ created: area %.2f, perimeter %.2f.", pc.name, pc.area, pc.perimeter))
            }
        case .featureLineLayout(let sid, let lid, _):
            vs.tool = .select
            let count = project.site(id: sid)?.featureLine(id: lid)?.points.count ?? 0
            if count < 2 {
                document.mutate("Cancel Superline") { p in if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].featureLines.removeAll { $0.id == lid } } }
                vs.selection = nil
                vs.log("Superline cancelled (needs at least two vertices).")
            } else {
                if close, count >= 3 {
                    document.mutate("Close Superline") { p in
                        if let i = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[i].featureLines.firstIndex(where: { $0.id == lid }) { p.sites[i].featureLines[li].closed = true }
                    }
                }
                vs.log("Superline created with \(count) vertices. Use Home ▸ Grading to project from it.")
            }
        default:
            vs.tool = .select
        }
    }

    func cancelLayout() {
        switch vs.tool {
        case .alignmentLayout(let id):
            document.mutate("Cancel Alignment") { $0.alignments.removeAll { $0.id == id } }
            vs.selection = nil
            vs.log("Alignment layout cancelled.")
        case .parcelLayout(let sid, let pid):
            document.mutate("Cancel Parcel") { p in if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].parcels.removeAll { $0.id == pid } } }
            vs.selection = nil
            vs.log("Parcel layout cancelled.")
        case .featureLineLayout(let sid, let lid, _):
            document.mutate("Cancel Superline") { p in if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].featureLines.removeAll { $0.id == lid } } }
            vs.selection = nil
            vs.log("Superline cancelled.")
        default:
            vs.selection = nil
        }
        vs.tool = .select
    }

    /// Removes the last placed vertex/PI/structure of the active layout tool.
    func undoLastLayoutStep() {
        switch vs.tool {
        case .alignmentLayout(let id):
            document.mutate("Remove PI") { p in
                if let i = p.alignments.firstIndex(where: { $0.id == id }), !p.alignments[i].pis.isEmpty { p.alignments[i].editPIs { $0.removeLast() } }
            }
        case .parcelLayout(let sid, let pid):
            document.mutate("Remove Vertex") { p in
                if let i = p.sites.firstIndex(where: { $0.id == sid }), let pi = p.sites[i].parcels.firstIndex(where: { $0.id == pid }), !p.sites[i].parcels[pi].vertices.isEmpty { p.sites[i].parcels[pi].vertices.removeLast() }
            }
        case .featureLineLayout(let sid, let lid, _):
            document.mutate("Remove Vertex") { p in
                if let i = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[i].featureLines.firstIndex(where: { $0.id == lid }), !p.sites[i].featureLines[li].points.isEmpty { p.sites[i].featureLines[li].points.removeLast() }
            }
        default: break
        }
    }


    // MARK: Blocks

    /// Adds imported block definitions, renaming clashes ("MH (1)") and
    /// keeping the inserts pointing at the right ids. Definitions identical
    /// to an existing one of the same name are reused.
    static func merge(blocks: [BlockDefinition], into p: inout Project) {
        for var b in blocks {
            if let existing = p.block(named: b.name) {
                if existing.entities.map(\.geometry) == b.entities.map(\.geometry), existing.attributes.map(\.tag) == b.attributes.map(\.tag) {
                    // Same block: point the imported inserts at the existing definition.
                    p.remapBlock(from: b.id, to: existing.id)
                    continue
                }
                b.name = p.uniqueBlockName(b.name)
            }
            for e in b.entities { p.ensureLayer(e.layer) }
            p.blocks.append(b)
        }
    }

    /// INSERT ▸ File: another drawing's model space becomes a block named after the file.
    @discardableResult
    func importBlockFromFile() -> UUID? {
        let panel = NSOpenPanel()
        panel.title = "Insert Drawing as Block"
        panel.allowedContentTypes = [.civilDrawing, .civilStudioProject] + UTType.cadDrawings
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return importBlock(from: url)
    }

    @discardableResult
    func importBlock(from url: URL) -> UUID? {
        do {
            let source: Project
            if CADFileReader.isCAD(url) {
                source = try CADFileReader.project(url: url, defaultUnit: project.linearUnit)
            } else {
                source = try ProjectCodec.decode(Data(contentsOf: url))
            }
            let factor = source.linearUnit.metersPerUnit / project.linearUnit.metersPerUnit
            let name = project.uniqueBlockName(url.deletingPathExtension().lastPathComponent)
            var id: UUID?
            document.mutate("Insert Drawing as Block") { p in
                for l in source.layers where p.layer(named: l.name) == nil { p.layers.append(l) }
                AppCommands.merge(blocks: source.blocks.map { b in var b = b; b.id = UUID(); b.name = b.name; return b.scaled(by: factor) }, into: &p)
                var entities = source.entities.map { Transform2D.scaling(factor, about: .zero).apply($0) }
                // Civil objects come along as plain geometry.
                for site in source.sites {
                    for pc in site.parcels { entities.append(DrawingEntity(layer: "Parcels", geometry: .polyline(vertices: pc.vertices.map { PolylineVertex(Transform2D.scaling(factor, about: .zero).apply($0)) }, closed: true))) }
                    for fl in site.featureLines { entities.append(DrawingEntity(layer: "Superlines", geometry: .polyline(vertices: fl.points.map { PolylineVertex(Transform2D.scaling(factor, about: .zero).apply($0.plan)) }, closed: fl.closed))) }
                }
                for e in entities { p.ensureLayer(e.layer) }
                let def = BlockDefinition(name: name, description: "Inserted from \(url.lastPathComponent)", basePoint: .zero, entities: entities)
                id = p.defineBlock(def)
            }
            vs.log("Drawing \(url.lastPathComponent) added as block \"\(name)\" (\(source.entities.count) entities).")
            return id
        } catch {
            vs.log("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }

    /// WBLOCK: a block definition to its own .civil file.
    func writeBlock(blockID: UUID) {
        guard let def = project.block(id: blockID) else { return }
        var out = Project(name: def.name, linearUnit: project.linearUnit)
        out.layers = project.layers
        out.entities = def.entities + def.attributes.map { DrawingEntity(layer: "0", geometry: .attributeDefinition($0)) }
        // Nested blocks the definition uses.
        out.blocks = project.blocks.filter { b in def.entities.contains { $0.geometry.blockID == b.id } }
        save(out, suggested: def.name)
    }

    /// WBLOCK ▸ Objects: the selection to its own .civil file.
    func writeBlock(selection: [EntityRef]) {
        let ents = CommandSupport.ghosts(selection, document)
        guard !ents.isEmpty else { vs.log("Nothing to write."); return }
        var out = Project(name: "Block", linearUnit: project.linearUnit)
        out.layers = project.layers
        out.entities = ents
        out.blocks = project.blocks.filter { b in ents.contains { $0.geometry.blockID == b.id } }
        save(out, suggested: "Block")
    }

    private func save(_ p: Project, suggested: String) {
        let panel = NSSavePanel()
        panel.title = "Write Block"
        panel.allowedContentTypes = [.civilDrawing]
        panel.nameFieldStringValue = suggested + ".civil"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ProjectCodec.encode(p).write(to: url)
            vs.log("Wrote \(url.lastPathComponent): \(p.entities.count) object(s), \(p.blocks.count) nested block(s).")
        } catch { vs.log("Write Block failed: \(error.localizedDescription)") }
    }

    // MARK: External references

    /// XATTACH: choose a file, then the Attach sheet.
    func attachXref(kind: ExternalReference.Kind) {
        let panel = NSOpenPanel()
        panel.title = kind == .overlay ? "Overlay External Reference" : "Attach External Reference"
        panel.allowedContentTypes = [.civilDrawing, .civilStudioProject] + UTType.cadDrawings
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.standardizedFileURL == document.fileURL?.standardizedFileURL { vs.log("A drawing cannot reference itself."); return }
        present(.attachXref(url, kind))
    }

    func addXref(_ x: ExternalReference) {
        document.mutate("Attach External Reference") { p in p.ensureLayer(x.layer); p.xrefs.append(x) }
        let r = document.xrefs.resolved(x)
        vs.selectedRefs = [.xref(x.id)]
        vs.log("Reference \"\(x.name)\" \(x.kind.rawValue.lowercased())ed: \(r.status.text)" + (r.status.isLoaded ? " (\(r.project.entities.count) entities, \(r.project.points.count) points, \(r.project.surfaces.count) surfaces, \(r.project.alignments.count) alignments, \(r.project.pipeNetworks.count) networks)" : "") + ".")
        vs.zoomExtentsRequested += 1
    }

    func reloadXref(_ id: UUID?) {
        document.xrefs.reload(id)
        vs.log(id == nil ? "All external references reloaded." : "Reference reloaded.")
    }

    func setXrefUnloaded(_ id: UUID, _ unloaded: Bool) {
        document.mutate(unloaded ? "Unload Reference" : "Load Reference") { p in if let i = p.xrefIndex(id) { p.xrefs[i].isUnloaded = unloaded } }
    }

    func detachXref(_ id: UUID) {
        let name = project.xref(id: id)?.name ?? "?"
        document.mutate("Detach Reference") { p in p.xrefs.removeAll { $0.id == id } }
        vs.selectedRefs = []; vs.selection = nil
        vs.log("Reference \"\(name)\" detached.")
    }

    func bindXref(_ id: UUID, asInsert: Bool) {
        guard let x = project.xref(id: id) else { return }
        let r = document.xrefs.resolved(x)
        guard r.status.isLoaded else { vs.log("Reference \"\(x.name)\" is not loaded (\(r.status.text)); it cannot be bound."); return }
        var blockID: UUID?
        document.mutate(asInsert ? "Insert Reference" : "Bind Reference") { p in blockID = XrefResolver.bind(r, into: &p, asInsert: asInsert) }
        vs.selectedRefs = []; vs.selection = nil
        vs.log(asInsert ? "Reference \"\(x.name)\" inserted into the drawing." : "Reference \"\(x.name)\" bound as block \"\(project.block(id: blockID)?.name ?? x.name)\" (layers renamed \(x.name)$0$…).")
    }

    func openXref(_ id: UUID) {
        guard let x = project.xref(id: id), let url = document.xrefs.resolved(x).url else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { self.vs.log("Could not open \(url.lastPathComponent): \(error.localizedDescription)") }
        }
    }

    func setXrefPath(_ id: UUID, path: String) {
        document.mutate("Change Reference Path") { p in
            guard let i = p.xrefIndex(id) else { return }
            p.xrefs[i].path = path
            p.xrefs[i].isRelative = !path.hasPrefix("/")
        }
        document.xrefs.reload(id)
    }

    func browseXrefPath(_ id: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Locate Reference"
        panel.allowedContentTypes = [.civilDrawing, .civilStudioProject] + UTType.cadDrawings
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let rel = ExternalReference.relativePath(of: url, to: document.fileURL), project.xref(id: id)?.isRelative == true { setXrefPath(id, path: rel) } else { setXrefPath(id, path: url.path) }
    }

    func setXrefRelative(_ id: UUID, _ relative: Bool) {
        guard let x = project.xref(id: id) else { return }
        let url = document.xrefs.resolved(x).url ?? URL(fileURLWithPath: x.path)
        if relative { guard let rel = ExternalReference.relativePath(of: url, to: document.fileURL) else { vs.log("No relative path: the file is not near the drawing."); return }; setXrefPath(id, path: rel) }
        else { setXrefPath(id, path: url.path) }
    }

    func setXrefClip(_ id: UUID, _ clip: ClipBoundary?) {
        document.mutate(clip == nil ? "Delete Clip" : "Clip Reference") { p in if let i = p.xrefIndex(id) { p.xrefs[i].clip = clip } }
    }

    func setXrefLayerOverride(_ id: UUID, layer: String, _ o: LayerOverride) {
        document.mutate("Reference Layer") { p in if let i = p.xrefIndex(id) { p.xrefs[i].layerOverrides[layer] = o } }
    }

    func renameXref(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, project.xref(named: n) == nil || project.xref(named: n)?.id == id else { return }
        document.mutate("Rename Reference") { p in if let i = p.xrefIndex(id) { p.xrefs[i].name = n } }
    }

    // MARK: PDF underlays

    /// PDFATTACH: choose a PDF, then the Place PDF sheet.
    func attachPdf() {
        let panel = NSOpenPanel()
        panel.title = "Place PDF"
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard PdfRenderCache.shared.pageCount(at: url) > 0 else { vs.log("\(url.lastPathComponent) could not be opened as a PDF."); return }
        present(.placePdf(url, nil))
    }

    func addPdfUnderlay(_ u: PdfUnderlay) {
        document.mutate("Place PDF") { p in p.ensureLayer(u.layer); p.pdfUnderlays.append(u) }
        vs.selectedRefs = [.pdf(u.id)]
        vs.log(String(format: "PDF \"%@\" placed: page %d, 1 in = %.3f %@, rotation %.2f°.", u.name, u.pageIndex + 1, u.unitsPerInch, project.linearUnit.abbreviation, u.rotation * 180 / .pi))
        vs.zoomExtentsRequested += 1
    }

    func updatePdfUnderlay(_ u: PdfUnderlay) {
        document.mutate("Re-place PDF") { p in if let i = p.pdfUnderlayIndex(u.id) { p.pdfUnderlays[i] = u } }
        vs.selectedRefs = [.pdf(u.id)]
        vs.log(String(format: "PDF \"%@\" re-placed: 1 in = %.3f %@, rotation %.2f°.", u.name, u.unitsPerInch, project.linearUnit.abbreviation, u.rotation * 180 / .pi))
    }

    /// Re-place the selected underlay (ribbon button).
    func replaceSelectedPdf() {
        guard let id = vs.selectedRefs.compactMap({ r -> UUID? in if case .pdf(let id) = r { return id } else { return nil } }).first ?? project.pdfUnderlays.first?.id,
              let u = project.pdfUnderlay(id: id), let url = u.fileURL(hostURL: document.fileURL) else { vs.log("No PDF underlay to re-place."); return }
        present(.placePdf(url, id))
    }

    // MARK: Point clouds

    /// POINTCLOUDATTACH: choose a LAS/LAZ/COPC file, then the Attach Point Cloud sheet (which indexes it).
    func attachPointCloud() {
        let panel = NSOpenPanel()
        panel.title = "Attach Point Cloud"
        panel.allowedContentTypes = PointCloudConverter.supportedExtensions.sorted().compactMap { UTType(filenameExtension: $0) } + [.data, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "LAS, LAZ, COPC, E57, PLY or XYZ/PTS/CSV text clouds"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard PointCloudConverter.supportedExtensions.contains(url.pathExtension.lowercased()) else { vs.log("\(url.lastPathComponent) is not a supported point cloud (LAS, LAZ, E57, PLY, XYZ, PTS, CSV)."); return }
        present(.attachPointCloud(url))
    }

    /// Where the indexed COPC copy of `source` goes: next to the drawing, else next to the source.
    func defaultCopcURL(for source: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".copc", with: "")
        let folder = document.fileURL?.deletingLastPathComponent() ?? source.deletingLastPathComponent()
        return folder.appendingPathComponent(base + ".copc.laz")
    }

    func addPointCloud(_ c: PointCloud) {
        var cloud = c
        cloud.name = project.uniquePointCloudName(c.name)
        if let host = document.fileURL, let rel = ExternalReference.relativePath(of: URL(fileURLWithPath: c.path), to: host) { cloud.path = rel; cloud.isRelative = true }
        document.mutate("Attach Point Cloud") { p in p.ensureLayer(cloud.layer); p.pointClouds.append(cloud) }
        vs.selectedRefs = [.pointCloud(cloud.id)]
        vs.log(String(format: "Point cloud \"%@\" attached: %llu points, %@.", cloud.name, cloud.pointCount, cloud.coordinateSystem ?? "no coordinate system"))
        vs.zoomExtentsRequested += 1
    }

    func updatePointCloud(_ c: PointCloud, action: String = "Edit Point Cloud") {
        document.mutate(action) { p in if let i = p.pointCloudIndex(c.id) { p.pointClouds[i] = c } }
    }

    func setPointCloudStyle(_ id: UUID, _ style: PointCloudStyle) {
        document.mutate("Point Cloud Style") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].style = style } }
    }

    func setPointCloudDensity(_ id: UUID, _ density: Double) {
        document.mutate("Point Cloud Density") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].style.density = max(0.01, min(1, density)) } }
    }

    /// Adds a crop boundary (a rectangle, polygon, circle or elevation limits). It is the drawing's: it
    /// crops every point cloud, as a crop box does.
    func addCropBoundary(_ crop: PointCloudCrop) {
        document.mutate("Crop Point Clouds") { $0.drawingCrops.append(crop) }
    }

    /// Changes a crop: one of the drawing's (a boundary or a box), else one of that cloud's own pieces.
    func updatePointCloudCrop(_ id: UUID, _ crop: PointCloudCrop) {
        document.mutate("Edit Crop") { p in
            var shared = p.drawingCrops
            if let k = shared.firstIndex(where: { $0.id == crop.id }) { shared[k] = crop; shared[k].ofDrawing = nil; p.drawingCrops = shared; return }
            if let i = p.pointCloudIndex(id), let k = p.pointClouds[i].crops.firstIndex(where: { $0.id == crop.id }) { p.pointClouds[i].crops[k] = crop }
        }
    }

    /// Removes the boundary made last. Crop boxes are deleted as boxes.
    func removeLastCropBoundary() {
        guard let last = project.cropBoundaries.last else { return }
        document.mutate("Uncrop Point Clouds") { p in p.drawingCrops.removeAll { $0.id == last.id } }
    }

    func removePointCloudCrop(_ id: UUID, _ cropID: UUID) {
        document.mutate("Remove Crop") { p in
            p.drawingCrops.removeAll { $0.id == cropID }
            if let i = p.pointCloudIndex(id) { p.pointClouds[i].crops.removeAll { $0.id == cropID } }
        }
    }

    /// Removes every boundary of the drawing and, for a cloud, the pieces selected out of it. Crop boxes stay.
    func clearPointCloudCrops(_ id: UUID?) {
        document.mutate("Uncrop Point Clouds") { p in
            p.cropBoundaries = []
            if let id, let i = p.pointCloudIndex(id) { p.pointClouds[i].crops.removeAll() }
        }
    }

    /// Show all points, ground only, non-ground only (Civil 3D's point cloud
    /// filter by classification), or keep the style sheet's custom set.
    func setPointCloudClassFilter(_ id: UUID, _ filter: PointCloudStyle.ClassFilter) {
        document.mutate("Point Cloud Filter") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].style.setClassFilter(filter) } }
        if let c = project.pointCloud(id: id) { vs.log("\(c.name): showing \(filter.rawValue.lowercased()).") }
    }

    func addPointCloudClassRegion(_ id: UUID, _ region: PointCloudClassRegion) {
        document.mutate("Classify Point Cloud Region") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].classRegions.append(region) } }
    }

    func updatePointCloudClassRegion(_ id: UUID, _ region: PointCloudClassRegion) {
        document.mutate("Edit Classification Region") { p in if let i = p.pointCloudIndex(id), let k = p.pointClouds[i].classRegions.firstIndex(where: { $0.id == region.id }) { p.pointClouds[i].classRegions[k] = region } }
    }

    func removePointCloudClassRegion(_ id: UUID, _ regionID: UUID?) {
        document.mutate("Remove Classification Region") { p in
            guard let i = p.pointCloudIndex(id) else { return }
            if let r = regionID { p.pointClouds[i].classRegions.removeAll { $0.id == r } } else if !p.pointClouds[i].classRegions.isEmpty { p.pointClouds[i].classRegions.removeLast() }
        }
    }

    func clearPointCloudClassRegions(_ id: UUID) {
        document.mutate("Clear Classification Regions") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].classRegions.removeAll() } }
    }

    // MARK: Object isolation and draw order

    /// HIDEOBJECTS: the objects disappear until End Object Isolation.
    func hideObjects(_ refs: [EntityRef]) {
        guard !refs.isEmpty else { return }
        vs.hiddenRefs.formUnion(refs)
        vs.selectedRefs.removeAll { vs.hiddenRefs.contains($0) }
        if let sel = vs.selection, let r = EntityRef(sel), vs.hiddenRefs.contains(r) { vs.selection = nil }
        vs.log("\(refs.count) object(s) hidden (\(vs.hiddenRefs.count) in all). Modify ▸ End Object Isolation shows them again.")
    }

    /// Leaves only a point group's points showing: the other points are hidden for now, like Hide Objects,
    /// and End Object Isolation brings them back. (The eyes cannot say this: a point in two groups is drawn
    /// only while both are on.)
    func showOnlyPoints(of group: PointGroup) {
        if project.isOff(group.id) { setHidden([group.id], false, what: "Point group \(group.name)") }
        let m = PointGroupMatcher(group)
        let others = project.points.filter { !m.contains($0, description: $0.rawDescription.uppercased()) }.map { EntityRef.cogoPoint($0.id) }
        guard !others.isEmpty else { vs.log("Every point is in \(group.name).") ; return }
        vs.hiddenRefs.formUnion(others)
        vs.selectedRefs.removeAll { vs.hiddenRefs.contains($0) }
        let message = "Only the points of \(group.name) are showing (\(others.count) hidden). Modify ▸ End Object Isolation shows the rest again."
        vs.log(message); document.engine.log(message)
    }

    /// ISOLATEOBJECTS: everything but the objects disappears.
    func isolateObjects(_ refs: [EntityRef]) {
        guard !refs.isEmpty else { return }
        let keep = Set(refs)
        vs.hiddenRefs = Set(CommandSupport.allRefs(document).filter { !keep.contains($0) })
        vs.log("\(refs.count) object(s) isolated; \(vs.hiddenRefs.count) hidden.")
    }

    /// The eye in the Prospector (and OBJECTOFF / OBJECTON): switches objects off or back on. An object that is
    /// off stays in the drawing and still works (a hidden ground still gives pipes their cover); it is not
    /// drawn in the plan, the 3D view or on sheets, and cannot be picked. Saved with the drawing.
    func setHidden(_ ids: [UUID], _ off: Bool, what: String) {
        let changing = ids.filter { project.isOff($0) != off }
        guard !changing.isEmpty else { return }
        document.mutate(off ? "Hide \(what)" : "Show \(what)") { $0.setHidden(changing, off) }
        if off {
            let gone = document.switchedOffRefs.union(changing.map { EntityRef.pdf($0) })
            vs.selectedRefs.removeAll { gone.contains($0) }
        }
        let message = off ? "\(what) hidden. The eye in the Prospector shows \(changing.count == 1 ? "it" : "them") again." : "\(what) shown."
        vs.log(message); document.engine.log(message)
    }

    /// UNISOLATEOBJECTS: every hidden object comes back.
    func endIsolation() {
        let n = vs.hiddenRefs.count
        vs.hiddenRefs = []
        vs.log(n == 0 ? "No hidden objects." : "\(n) hidden object(s) shown again.")
    }

    enum DrawOrderMove { case front, back, above(EntityRef), under(EntityRef) }

    /// DRAWORDER: drawing entities reorder within the entity list; PDF sheets,
    /// point clouds and references reorder among the underlays (entities
    /// always draw over the underlays).
    func drawOrder(_ refs: [EntityRef], _ move: DrawOrderMove) {
        guard !refs.isEmpty else { return }
        let ids = Set(refs.compactMap(\.drawingID))
        let underlays = refs.filter { if case .drawing = $0 { return false } else { return true } }
        document.mutate("Draw Order") { p in
            if !ids.isEmpty {
                let moving = p.entities.filter { ids.contains($0.id) }
                var rest = p.entities.filter { !ids.contains($0.id) }
                switch move {
                case .front: rest.append(contentsOf: moving)
                case .back: rest.insert(contentsOf: moving, at: 0)
                case .above(let r):
                    if let rid = r.drawingID, let i = rest.firstIndex(where: { $0.id == rid }) { rest.insert(contentsOf: moving, at: i + 1) } else { rest.append(contentsOf: moving) }
                case .under(let r):
                    if let rid = r.drawingID, let i = rest.firstIndex(where: { $0.id == rid }) { rest.insert(contentsOf: moving, at: i) } else { rest.insert(contentsOf: moving, at: 0) }
                }
                p.entities = rest
            }
            guard !underlays.isEmpty else { return }
            func order(_ r: EntityRef) -> Int? {
                switch r {
                case .pdf(let id): return p.pdfUnderlays.first { $0.id == id }?.drawOrder
                case .pointCloud(let id): return p.pointCloud(id: id)?.drawOrder
                case .xref(let id): return p.xrefs.first { $0.id == id }?.drawOrder
                default: return nil
                }
            }
            let all = p.pdfUnderlays.map(\.drawOrder) + p.pointClouds.map(\.drawOrder) + p.xrefs.map(\.drawOrder)
            let target: Int
            switch move {
            case .front: target = (all.max() ?? 0) + 1
            case .back: target = (all.min() ?? 0) - 1
            case .above(let r): target = (order(r) ?? (all.max() ?? 0)) + 1
            case .under(let r): target = (order(r) ?? (all.min() ?? 0)) - 1
            }
            for r in underlays {
                switch r {
                case .pdf(let id): if let i = p.pdfUnderlayIndex(id) { p.pdfUnderlays[i].drawOrder = target }
                case .pointCloud(let id): if let i = p.pointCloudIndex(id) { p.pointClouds[i].drawOrder = target }
                case .xref(let id): if let i = p.xrefs.firstIndex(where: { $0.id == id }) { p.xrefs[i].drawOrder = target }
                default: break
                }
            }
        }
        let what: String
        switch move {
        case .front: what = "brought to the front"
        case .back: what = "sent to the back"
        case .above: what = "brought above the reference object"
        case .under: what = "sent under the reference object"
        }
        vs.log("\(refs.count) object(s) \(what).")
    }

    // MARK: Quick profile

    /// CreateQuickProfile: samples every surface and the point clouds along the
    /// path into the profile view (temporary, not saved with the drawing).
    func createQuickProfile(_ path: PolylinePath, thickness: Double? = nil) {
        guard path.isValid else { vs.log("A quick profile needs a line with some length."); return }
        if let t = thickness { vs.sectionCloudThickness = max(0.05, t) }
        let qp = QuickProfileBuilder.make(path: path, thickness: vs.sectionCloudThickness, document: document)
        vs.quickProfile = qp
        vs.showProfileView = true
        vs.hoveredStation = nil
        vs.log(String(format: "Quick profile: %.2f %@ long, %d surface(s), %d point cloud points in a %.2f slab.", path.length, project.linearUnit.abbreviation, qp.surfaces.count, qp.cloud.count, vs.sectionCloudThickness))
    }

    func clearQuickProfile() { vs.quickProfile = nil; vs.hoveredStation = nil }

    func setPointCloudUnloaded(_ id: UUID, _ unloaded: Bool) {
        document.mutate(unloaded ? "Unload Point Cloud" : "Reload Point Cloud") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].isUnloaded = unloaded } }
        document.pointClouds.invalidate()
    }

    func reloadPointCloud(_ id: UUID?) { document.pointClouds.reload(id) }

    func detachPointCloud(_ id: UUID) {
        guard let c = project.pointCloud(id: id) else { return }
        document.mutate("Detach Point Cloud") { p in p.pointClouds.removeAll { $0.id == id } }
        vs.selectedRefs.removeAll { $0 == .pointCloud(id) }
        if vs.selection == .pointCloud(id) { vs.selection = nil }
        vs.log("Point cloud \"\(c.name)\" detached; its file stays at \(c.path).")
    }

    /// Adds the TIN built by Create Surface from Point Cloud.
    func addPointCloudSurface(_ s: TinSurface, pointsRead: Int, cells: Int, ground: Int) {
        document.mutate("Create Surface from Point Cloud") { $0.surfaces.append(s) }
        vs.selection = .surface(s.id)
        vs.showContours = true
        vs.log(String(format: "Surface \"%@\" created from the point cloud: %d points read, %d cells, %d vertices, %d triangles.", s.name, pointsRead, cells, s.vertices.count, s.triangles.count))
    }

    /// A COGO point from a cloud pick; returns its number.
    @discardableResult
    func addCloudPoint(_ q: Point3D, description: String) -> Int {
        let pt = CogoPoint(number: project.nextPointNumber, location: q, rawDescription: description, fullDescription: description, layer: project.currentLayer)
        document.mutate("Point from Point Cloud") { _ = $0.addPoints([pt]) }
        vs.showPoints = true
        return pt.number
    }

    /// A superline from extracted 3D points in the "Point Cloud Features" site; returns its name.
    @discardableResult
    func addCloudFeatureLine(_ pts: [Point3D], name base: String, closed: Bool = false) -> String {
        let sid: UUID
        if let s = project.sites.first(where: { $0.name == "Point Cloud Features" }) { sid = s.id } else {
            let s = Site(name: "Point Cloud Features")
            document.mutate("Create Site") { $0.sites.append(s) }
            sid = s.id
        }
        guard let site = project.site(id: sid) else { return base }
        let fl = FeatureLine(name: project.uniqueName(base, existing: site.featureLines.map(\.name)), points: pts, closed: closed)
        document.mutate("Extract from Point Cloud") { p in if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].featureLines.append(fl) } }
        vs.showFeatureLines = true
        vs.selection = .featureLine(site: sid, line: fl.id)
        return fl.name
    }

    func renamePointCloud(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        document.mutate("Rename Point Cloud") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].name = n } }
    }

    func setPointCloudPath(_ id: UUID, path: String, relative: Bool) {
        document.mutate("Point Cloud Path") { p in if let i = p.pointCloudIndex(id) { p.pointClouds[i].path = path; p.pointClouds[i].isRelative = relative } }
        document.pointClouds.reload(id)
    }

    // MARK: Block Editor session

    func beginBlockEdit(_ blockID: UUID) {
        guard vs.blockEdit == nil, let def = project.block(id: blockID) else { return }
        let stash = project.entities
        let editing = BlockResolver.editingEntities(of: def)
        vs.selectedRefs = []; vs.selection = nil
        document.undoManager?.removeAllActions()
        document.mutate("Open Block Editor") { p in
            p.entities = editing
            for e in editing { p.ensureLayer(e.layer) }
            p.currentLayer = "0"
        }
        vs.blockEdit = BlockEditSession(blockID: blockID, name: def.name, stashedEntities: stash, stashedCurrentLayer: project.currentLayer, opened: editing)
        document.undoManager?.removeAllActions()
        vs.zoomExtentsRequested += 1
        vs.log("Block Editor: editing block \"\(def.name)\". The base point is at 0,0. BSAVE saves, BCLOSE leaves.")
    }

    func saveBlockEdit() {
        guard let s = vs.blockEdit else { vs.log("The Block Editor is not open."); return }
        let entities = project.entities
        document.mutate("Save Block") { p in
            guard let i = p.blockIndex(s.blockID) else { return }
            var def = BlockResolver.define(name: p.blocks[i].name, basePoint: .zero, from: entities, description: p.blocks[i].description)
            def.id = p.blocks[i].id
            p.blocks[i] = def
        }
        vs.blockEdit?.opened = entities
        document.cache.invalidateBlocks()
        let references = s.stashedEntities.filter { $0.geometry.blockID == s.blockID }.count + project.blocks.reduce(0) { $0 + $1.entities.filter { $0.geometry.blockID == s.blockID }.count }
        vs.log("Block \"\(s.name)\" saved (\(references) reference(s) will update).")
    }

    func closeBlockEdit(save: Bool) {
        guard let s = vs.blockEdit else { return }
        if save { saveBlockEdit() }
        document.undoManager?.removeAllActions()
        document.mutate("Close Block Editor") { p in
            p.entities = s.stashedEntities
            p.currentLayer = s.stashedCurrentLayer
        }
        vs.blockEdit = nil
        vs.selectedRefs = []; vs.selection = nil
        document.undoManager?.removeAllActions()
        vs.zoomExtentsRequested += 1
        vs.log("Block Editor closed\(save ? "" : " without saving").")
    }

    func renameBlock(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.hasPrefix("*"), project.block(named: n) == nil || project.block(named: n)?.id == id else { return }
        document.mutate("Rename Block") { p in if let i = p.blockIndex(id) { p.blocks[i].name = n } }
    }

    /// The numbers of the survey points in the selection set.
    var selectedPointNumbers: [Int] {
        let ids = Set(vs.selectedRefs.compactMap { r -> UUID? in if case .cogoPoint(let id) = r { return id } else { return nil } })
        return ids.isEmpty ? [] : project.points.filter { ids.contains($0.id) }.map(\.number)
    }

    /// The point groups points can be put in by hand: every one but _All Points.
    var pointGroupsToAddTo: [PointGroup] { project.pointGroups.filter { !$0.includeAll } }

    /// Puts the selected survey points in a point group, by number, beside whatever its description
    /// pattern already finds.
    @discardableResult func addSelectedPoints(toGroup id: UUID) -> Int {
        let numbers = selectedPointNumbers
        guard !numbers.isEmpty, let g = project.pointGroups.first(where: { $0.id == id }), !g.includeAll else { return 0 }
        let m = PointGroupMatcher(g)
        let chosen = Set(numbers)
        let new = project.points.filter { chosen.contains($0.number) && !m.contains($0, description: $0.rawDescription.uppercased()) }.count
        if new > 0 {
            document.mutate("Add Points to Point Group") { p in
                if let i = p.pointGroups.firstIndex(where: { $0.id == id }) { p.pointGroups[i].explicitPointNumbers.formUnion(numbers) }
            }
        }
        let total = project.pointGroups.first { $0.id == id }.map { document.pointCount(in: $0) } ?? 0
        document.engine.log(new == 0 ? "Point group \(g.name): the \(numbers.count) selected point\(numbers.count == 1 ? " is" : "s are") in it already."
            : "Point group \(g.name): \(new) point\(new == 1 ? "" : "s") added\(new < numbers.count ? " (\(numbers.count - new) in it already)" : ""), \(total) in all.")
        return new
    }

    /// Selects every point of a point group, in the drawing and in the Prospector.
    func selectPoints(of group: PointGroup) {
        let pts = document.pointMembers(in: group)
        vs.selectedRefs = pts.map { .cogoPoint($0.id) }
        if pts.count == 1 { vs.selection = .point(pts[0].id) }
        document.engine.log("Point group \(group.name): \(pts.count) point\(pts.count == 1 ? "" : "s") selected.")
    }

    /// The point groups that hold any of these points by number, which is what taking a point out undoes.
    func pointGroupsToRemoveFrom(_ numbers: [Int]) -> [PointGroup] {
        let asked = Set(numbers)
        return asked.isEmpty ? [] : project.pointGroups.filter { !$0.includeAll && !$0.explicitPointNumbers.isDisjoint(with: asked) }
    }
    var pointGroupsToRemoveFrom: [PointGroup] { pointGroupsToRemoveFrom(selectedPointNumbers) }

    /// Takes the selected survey points out of a point group. Only a point put in by number comes out: one
    /// the group finds by its description stays, and the log says so.
    @discardableResult func removeSelectedPoints(fromGroup id: UUID) -> Int {
        let numbers = Set(selectedPointNumbers)
        guard !numbers.isEmpty, var g = project.pointGroups.first(where: { $0.id == id }) else { return 0 }
        guard !g.includeAll else { document.engine.log("\(g.name) holds every point: none can be taken out of it."); return 0 }
        let r = g.remove(numbers: numbers, from: project.points)
        let rule = g.descriptionPattern.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
        if r.removed > 0 {
            document.mutate("Remove Points from Point Group") { p in
                if let i = p.pointGroups.firstIndex(where: { $0.id == id }) { p.pointGroups[i].explicitPointNumbers.subtract(numbers) }
            }
        }
        let left = project.pointGroups.first { $0.id == id }.map { document.pointCount(in: $0) } ?? 0
        let stays = r.stay == 0 ? "" : " \(r.stay) \(r.stay == 1 ? "stays" : "stay") in it by description\(rule)."
        document.engine.log(r.removed == 0
            ? "Point group \(g.name): the selected point\(numbers.count == 1 ? " is" : "s are") in it by description\(rule), not by number, so \(numbers.count == 1 ? "it stays" : "they stay")."
            : "Point group \(g.name): \(r.removed) point\(r.removed == 1 ? "" : "s") taken out, \(left) left.\(stays)")
        return r.removed
    }

    func delete(_ sel: Selection) { delete([sel]) }

    /// Deletes several objects as one undo step.
    func delete(_ sels: [Selection]) {
        guard !sels.isEmpty else { return }
        let points = Set(sels.compactMap { s -> UUID? in if case .point(let id) = s { return id } else { return nil } })
        let entities = Set(sels.compactMap { s -> UUID? in if case .entity(let id) = s { return id } else { return nil } })
        document.mutate(sels.count == 1 ? "Delete" : "Delete \(sels.count) Objects") { p in
            if !points.isEmpty { p.points.removeAll { points.contains($0.id) } }
            if !entities.isEmpty { p.entities.removeAll { entities.contains($0.id) } }
            for sel in sels {
            switch sel {
            case .point: break
            case .pointGroup(let id): p.pointGroups.removeAll { $0.id == id && !$0.includeAll }
            case .surface(let id): p.surfaces.removeAll { $0.id == id }
            case .alignment(let id):
                p.alignments.removeAll { $0.id == id }
                p.corridors.removeAll { $0.baselines.contains { $0.alignmentID == id } }
            case .profile(let aid, let pid):
                if let i = p.alignments.firstIndex(where: { $0.id == aid }) { p.alignments[i].profiles.removeAll { $0.id == pid } }
            case .sampleLineGroup(let aid, let gid):
                if let i = p.alignments.firstIndex(where: { $0.id == aid }) { p.alignments[i].sampleLineGroups.removeAll { $0.id == gid } }
            case .site(let id): p.sites.removeAll { $0.id == id }
            case .parcel(let sid, let pid):
                if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].parcels.removeAll { $0.id == pid } }
            case .featureLine(let sid, let lid):
                if let i = p.sites.firstIndex(where: { $0.id == sid }) {
                    p.sites[i].featureLines.removeAll { $0.id == lid }
                    for gi in p.sites[i].gradingGroups.indices { p.sites[i].gradingGroups[gi].gradings.removeAll { $0.featureLineID == lid } }
                }
            case .gradingGroup(let sid, let gid):
                if let i = p.sites.firstIndex(where: { $0.id == sid }) { p.sites[i].gradingGroups.removeAll { $0.id == gid } }
            case .assembly(let id):
                p.assemblies.removeAll { $0.id == id }
                for ci in p.corridors.indices { for bi in p.corridors[ci].baselines.indices { p.corridors[ci].baselines[bi].regions.removeAll { $0.assemblyID == id } } }
            case .corridor(let id): p.corridors.removeAll { $0.id == id }
            case .hardscape(let id): p.hardscapes.removeAll { $0.id == id }
            case .pipeNetwork(let id): p.pipeNetworks.removeAll { $0.id == id }
            case .structure(let nid, let sid):
                if let i = p.pipeNetworks.firstIndex(where: { $0.id == nid }) { p.pipeNetworks[i].removeStructure(sid) }
            case .pipe(let nid, let pid):
                if let i = p.pipeNetworks.firstIndex(where: { $0.id == nid }) { p.pipeNetworks[i].removeRun(pid) }
            case .entity: break
            case .block(let id):
                guard p.insertCount(of: id) == 0 else { continue }
                p.blocks.removeAll { $0.id == id }
            case .xref(let id): p.xrefs.removeAll { $0.id == id }
            case .pdfUnderlay(let id): p.pdfUnderlays.removeAll { $0.id == id }
            case .pointCloud(let id): p.pointClouds.removeAll { $0.id == id }
            }
            }
        }
        vs.selection = nil
        vs.selectedRefs = []
    }

    func zoomExtents() { vs.zoomExtentsRequested += 1 }
}
