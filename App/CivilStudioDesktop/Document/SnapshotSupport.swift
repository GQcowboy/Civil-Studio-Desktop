import AppKit
import SwiftUI
import SceneKit
import CivilCore

/// Developer hook: when `CIVILSTUDIO_SNAPSHOT=/path/out.png` is set, the app
/// renders its main window to that PNG shortly after the document opens and
/// then quits. `CIVILSTUDIO_SNAPSHOT_SELECT` may be `alignment`, `surface`,
/// `point`, `corridor`, `parcel`, `featureline`, `grading`, `assembly`,
/// `network` or `pipe` to select the first such object first (which also
/// populates the profile view and properties palette);
/// `CIVILSTUDIO_SNAPSHOT_LAYOUT` may be `plan`, `planAndModel` or `model`.
/// SceneKit views are composited from their own snapshots because
/// `cacheDisplay` cannot read a Metal layer. Used for headless UI verification.
enum SnapshotSupport {
    static var armed = false

    /// Opens a dialog by the name the captures know it by.
    static func openDialog(named name: String?, document: ProjectDocument) {
        let p = document.project
        switch name {
        case "elevationEditor":
            if case .featureLine(let sid, let lid)? = document.viewState.selection { document.commands.present(.elevationEditor(site: sid, line: lid)) }
            else if let s = p.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first { document.commands.present(.elevationEditor(site: s.id, line: fl.id)) }
        case "superlinesFromObjects": document.commands.present(.superlinesFromObjects)
        case "customizeRibbon": document.commands.present(.customizeRibbon)
        case "newSheet": document.commands.present(.newSheet)
        case "planSheets":
            // CIVILSTUDIO_SNAPSHOT_SHEETS=views|builder opens the manager on its Views tab or in the title block builder.
            switch ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SHEETS"] {
            case "views": document.viewState.sheetsOpenOnViews = true
            case "builder": document.viewState.sheetsOpenInBuilder = true
            default: break
            }
            document.commands.present(.planSheets)
        case "pipeRunElevations": if let n = p.pipeNetworks.first, let r = n.runs.first { document.commands.present(.pipeRunElevations(network: n.id, run: r.id)) }
        case "pipeCatalog": document.commands.present(.pipeCatalog)
        case "structureCatalog": document.commands.present(.structureCatalog)
        case "catalogLibraries": document.commands.present(.catalogLibraries)
        case "takeoff": document.commands.present(.takeoff)
        case "volumes": document.commands.present(.volumes)
        case "createSurface": document.commands.present(.createSurface)
        case "createPointGroup": document.commands.present(.createPointGroup)
        case "descriptionKeys": document.commands.present(.descriptionKeys)
        case "setLocation": document.commands.present(.setLocation)
        case "layerProperties": document.commands.present(.layerProperties)
        case "draftingSettings": document.commands.present(.draftingSettings)
        case "insertBlock": document.commands.present(.insertBlock)
        case "editAttributes": if let e = p.entities.first(where: { $0.geometry.isInsert }) { document.commands.present(.editAttributes(e.id)) }
        case "blockAttributes": if let b = p.namedBlocks.first { document.commands.present(.blockAttributes(b.id)) }
        case "xrefManager": document.commands.present(.xrefManager)
        case "placePdf": if let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_PDF"]?.split(separator: ",").first { document.commands.present(.placePdf(URL(fileURLWithPath: String(path)), p.pdfUnderlays.first?.id)) }
        case "attachXref": if let x = p.xrefs.first, let u = document.xrefs.resolved(x).url { document.commands.present(.attachXref(u, .attach)) }
        case "pointCloudManager": document.commands.present(.pointCloudManager)
        case "pointCloudCrops": document.commands.present(.pointCloudCrops)
        case "createSurfaceFromPointCloud": document.commands.present(.createSurfaceFromPointCloud(p.pointClouds.first?.id))
        case "exportPointCloud": document.commands.present(.exportPointCloud(p.pointClouds.first?.id))
        case "classifyPointCloud": document.commands.present(.classifyPointCloud(p.pointClouds.first?.id))
        case "autoClassifyPointCloud": document.commands.present(.autoClassifyPointCloud(p.pointClouds.first?.id))
        case "fitPointClouds": document.commands.present(.fitPointClouds(p.pointClouds.first?.id))
        case "drapeToCloud": document.commands.present(.drapeToCloud)
        case "pointCloudStyle": if let c = p.pointClouds.first { document.commands.present(.pointCloudStyle(c.id)) }
        case "attachPointCloud": if let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_POINTCLOUD"]?.split(separator: ",").first { document.commands.present(.attachPointCloud(URL(fileURLWithPath: String(path)))) }
        case "stakeout":
            var refs = document.viewState.selectedRefs
            if refs.isEmpty, let sel = document.viewState.selection, let r = EntityRef(sel) { refs = [r] }
            document.commands.present(.stakeout(refs))
        case "stakeoutReport": document.commands.present(.stakeoutReport)
        case "hardscape":
            if let h = p.hardscapes.first { document.commands.present(.hardscape(HardscapeDraft(id: h.id))) }
            else if let edge = document.commands.superlines().first(where: { $0.line.closed }) { document.commands.present(.hardscape(HardscapeDraft(id: nil, perimeter: edge.ref))) }
        case "hardscapeReport": document.commands.present(.hardscapeReport(nil))
        case "hardscapeSurfaces": document.commands.present(.hardscapeSurfaces(nil))
        case "formwork": document.commands.present(.formwork(nil))
        case "trenchTemplate": document.commands.present(.trenchTemplate(p.pipeNetworks.first?.id))
        case "trenchMaterials": document.commands.present(.trenchMaterials(p.pipeNetworks.first?.id))
        case "exportIFC": document.commands.present(.exportIFC)
        case "exportPoints": document.commands.present(.exportPoints)
        // CIVILSTUDIO_SNAPSHOT_POINTDISPLAY=labels opens Point Display on its Labels tab.
        case "pointDisplay": document.commands.present(.pointDisplay)
        case "floorFlatness": document.commands.present(.floorFlatness)
        case "agentConnector": document.commands.present(.agentConnector)
        case "importPoints":
            // CIVILSTUDIO_SNAPSHOT_POINTS names the point file; CIVILSTUDIO_SNAPSHOT_POINTFORMAT=custom opens the custom format editor.
            if let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_POINTS"] { document.commands.present(.importPoints(URL(fileURLWithPath: path))) }
        default: break
        }
    }

    /// The first thing in a dialog that can be pressed and is called `title` (a button), by way of the
    /// accessibility tree, which is how a SwiftUI button is reached from outside.
    static func press(_ title: String, in window: NSWindow) -> Bool {
        func walk(_ element: Any, depth: Int) -> Bool {
            guard depth < 40, let e = element as? NSAccessibilityElementProtocol & NSObjectProtocol else { return false }
            let object = e as AnyObject
            let label = (object.accessibilityLabel?() ?? nil) ?? (object.accessibilityTitle?() ?? nil) ?? ""
            let role = (object.accessibilityRole?() ?? nil)
            if label == title, role == .button, object.responds(to: #selector(NSAccessibilityButton.accessibilityPerformPress)) {
                return (object as? NSAccessibilityButton)?.accessibilityPerformPress() ?? (object.accessibilityPerformPress?() ?? false)
            }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] { if walk(child, depth: depth + 1) { return true } }
            return false
        }
        guard let content = window.contentView else { return false }
        // A question (an alert) has real buttons; a SwiftUI dialog's are reached through accessibility,
        // which is only there when something is using it.
        func button(_ v: NSView) -> NSButton? {
            if let b = v as? NSButton, b.title == title { return b }
            for sub in v.subviews { if let b = button(sub) { return b } }
            return nil
        }
        if let b = button(content) { b.performClick(nil); return true }
        return walk(content, depth: 0)
    }

    /// Return or Escape given to a dialog as its window would get it: its default button, or its Cancel.
    static func key(_ name: String, in window: NSWindow) -> Bool {
        let escape = name.lowercased().hasPrefix("esc")
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                           characters: escape ? "\u{1b}" : "\r", charactersIgnoringModifiers: escape ? "\u{1b}" : "\r", isARepeat: false, keyCode: escape ? 53 : 36) else { return false }
        if window.performKeyEquivalent(with: event) { return true }
        if escape, let panel = window as? DialogPanel { panel.cancelOperation(nil); return true }
        return false
    }

    static func armIfRequested(document: ProjectDocument) {
        guard !armed, let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"], !path.isEmpty else { return }
        // An untitled "Drawing1" restored from autosave can appear next to the
        // document given on the command line; only the named document is driven.
        if document.project.name == "Drawing1", document.project.bounds == nil, CommandLine.arguments.count > 1 { return }
        // Never a drawing the run did not name: the system can reopen the user's own document beside it (or
        // instead of it, when no file is given), and a script must not run in that.
        let named = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }
        if let url = document.fileURL {
            guard named.contains(url.standardizedFileURL.resolvingSymlinksInPath().path) else {
                FileHandle.standardError.write(Data("snapshot: left alone a document that was not named on the command line\n".utf8))
                return
            }
        } else if document.project.bounds != nil || !document.project.pipeNetworks.isEmpty || !document.project.pdfUnderlays.isEmpty {
            FileHandle.standardError.write(Data("snapshot: left alone an untitled document that already has a drawing in it\n".utf8))
            return
        }
        armed = true
        let title = document.project.name
        // The layout goes first so a 3D pane exists by the time the script runs.
        switch ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_LAYOUT"] {
        case "planAndModel": document.viewState.modelLayout = .planAndModel
        case "model": document.viewState.modelLayout = .model
        default: break
        }
        let select = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SELECT"]
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            // CIVILSTUDIO_SNAPSHOT_IMPORT: a DXF/LandXML/point file to import first.
            if let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_IMPORT"] {
                let url = URL(fileURLWithPath: path)
                switch url.pathExtension.lowercased() {
                case "dxf", "dwg": document.commands.importDXF(from: url)
                case "ifc": document.commands.importIFC(from: url)
                default: document.commands.importLandXML(from: url)
                }
            }
            // CIVILSTUDIO_SNAPSHOT_XREF=path[,overlay][,x,y] attaches a reference before the script runs.
            if let spec = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_XREF"] {
                let parts = spec.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                if let path = parts.first {
                    let url = URL(fileURLWithPath: path)
                    let kind: ExternalReference.Kind = parts.dropFirst().contains("overlay") ? .overlay : .attach
                    let nums = parts.dropFirst().compactMap { Double($0) }
                    let pos = nums.count >= 2 ? Point2D(x: nums[0], y: nums[1]) : .zero
                    document.commands.addXref(ExternalReference(name: document.project.uniqueXrefName(url.deletingPathExtension().lastPathComponent), path: url.path, kind: kind, placement: BlockPlacement(position: pos), layer: document.project.currentLayer))
                }
            }
            // CIVILSTUDIO_SNAPSHOT_PDF=path,page,ax,ay,bx,by,wx1,wy1,wx2,wy2 places a PDF sheet before the script runs
            // (page points in PDF points from the page's bottom-left; a bare path only serves the placePdf sheet).
            if let spec = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_PDF"] {
                let parts = spec.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                let nums = parts.dropFirst().compactMap { Double($0) }
                if let path = parts.first, nums.count >= 9 {
                    let url = URL(fileURLWithPath: path)
                    let size = PdfRenderCache.shared.pageSize(at: url, page: Int(nums[0])) ?? CGSize(width: 612, height: 792)
                    document.commands.addPdfUnderlay(PdfUnderlay(name: url.deletingPathExtension().lastPathComponent, path: url.path, pageIndex: Int(nums[0]), pageWidth: Double(size.width), pageHeight: Double(size.height), pagePoints: [Point2D(x: nums[1], y: nums[2]), Point2D(x: nums[3], y: nums[4])], worldPoints: [Point2D(x: nums[5], y: nums[6]), Point2D(x: nums[7], y: nums[8])], layer: document.project.currentLayer))
                }
            }
            // CIVILSTUDIO_SNAPSHOT_POINTCLOUD=path[,x,y] attaches a point cloud before the script runs.
            // A LAS/LAZ that is not COPC is indexed first (to <name>.copc.laz next to it, reused when present).
            // CIVILSTUDIO_SNAPSHOT_POINTCLOUD2 attaches a second one the same way (for Cloud to Cloud).
            for spec in ["CIVILSTUDIO_SNAPSHOT_POINTCLOUD", "CIVILSTUDIO_SNAPSHOT_POINTCLOUD2"].compactMap({ ProcessInfo.processInfo.environment[$0] }) {
                let parts = spec.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                if let path = parts.first {
                    let nums = parts.dropFirst().compactMap { Double($0) }
                    var url = URL(fileURLWithPath: path)
                    do {
                        if PointCloudConverter.needsConversion(url) {
                            let las = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".las")
                            if !FileManager.default.fileExists(atPath: las.path) { _ = try PointCloudConverter.convertToLAS(url, to: las) }
                            url = las
                        }
                        var f = try LasFile(url: url)
                        if !f.isCOPC {
                            let out = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".copc.laz")
                            if !FileManager.default.fileExists(atPath: out.path) { _ = try PointCloudIndexer.build(source: f, to: out) }
                            url = out; f = try LasFile(url: out)
                        }
                        var c = PointCloud(name: url.deletingPathExtension().deletingPathExtension().lastPathComponent, path: url.path, sourcePath: path, layer: document.project.currentLayer, unit: f.crsUnit, coordinateSystem: f.wkt.flatMap { AttachPointCloudSheet.crsName(fromWKT: $0) }, pointCount: f.header.pointCount, minimum: f.header.min, maximum: f.header.max)
                        if nums.count >= 2 { c.placement.position = Point2D(x: nums[0], y: nums[1]) }
                        document.commands.addPointCloud(c)
                    } catch { document.engine.log("snapshot: point cloud \(path) failed: \(error.localizedDescription)") }
                }
            }
            // CIVILSTUDIO_SNAPSHOT_PCSURFACE=spacing[,ground|classified|lowest|nearest] builds a surface from the first cloud.
            if let spec = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_PCSURFACE"], let c = document.project.pointClouds.first, let l = document.pointClouds.loaded(c) {
                let parts = spec.split(separator: ",").map(String.init)
                let spacing = Double(parts.first ?? "") ?? 5
                let filter: CloudSurfaceBuilder.Filter = parts.count > 1 ? (parts[1] == "classified" ? .groundClassified : parts[1] == "lowest" ? .lowest : parts[1] == "nearest" ? .nearest : .groundFilter) : .groundFilter
                let unit = document.project.linearUnit
                let t0 = Date()
                if let r = try? CloudSurfaceBuilder.build(file: l.file, hierarchy: l.hierarchy, options: .init(cellSize: spacing, filter: filter, ground: .defaults(metersPerUnit: (c.unit ?? unit).metersPerUnit), maximumTriangleLength: spacing * 5), accept: c.crops.isEmpty ? nil : { c.passesCrops(c.toDrawing($0, drawingUnit: unit)) }, classification: c.hasClassRegions ? { p, k in UInt8(c.classification(of: c.toDrawing(p, drawingUnit: unit), original: Int(k))) } : nil, toDrawing: { c.toDrawing($0, drawingUnit: unit) }) {
                    let s = TinSurface(name: "EG from \(c.name)", description: "headless", vertices: r.vertices, triangles: r.triangles, majorContourInterval: unit.defaultMajorContourInterval, minorContourInterval: unit.defaultMinorContourInterval, maximumTriangleLength: spacing * 5)
                    document.commands.addPointCloudSurface(s, pointsRead: r.grid.pointsRead, cells: r.grid.occupied, ground: r.groundCells)
                    document.engine.log(String(format: "snapshot: surface from point cloud in %.1f s", Date().timeIntervalSince(t0)))
                }
            }
            // CIVILSTUDIO_SNAPSHOT_PCCLASSIFY=tolerance classifies the first cloud's ground against the last surface
            // (the one PCSURFACE just built) into <name>-classified.copc.laz and switches the cloud to it.
            if let spec = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_PCCLASSIFY"], let tol = Double(spec), let c = document.project.pointClouds.first, let l = document.pointClouds.loaded(c), let s = document.project.surfaces.last, let url = c.fileURL(hostURL: document.fileURL) {
                let unit = document.project.linearUnit
                let out = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().deletingPathExtension().lastPathComponent + "-classified.copc.laz")
                let query = document.cache.query(for: s)
                if let (n, g) = try? GroundClassifier.classify(file: l.file, hierarchy: l.hierarchy, ground: query, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, tolerance: tol, to: out, classification: c.hasClassRegions ? { p, k in UInt8(c.classification(of: c.toDrawing(p, drawingUnit: unit), original: Int(k))) } : nil) {
                    document.commands.setPointCloudPath(c.id, path: out.path, relative: false)
                    if c.hasClassRegions { document.commands.clearPointCloudClassRegions(c.id) }
                    document.commands.setPointCloudStyle(c.id, { var st = c.style; st.colorMode = .classification; return st }())
                    document.engine.log("snapshot: classified \(n) points, \(g) ground")
                }
            }
            // CIVILSTUDIO_SNAPSHOT_SCRIPT: a file of command-line entries, one per
            // line, fed through the command engine (blank line = Return).
            if let script = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SCRIPT"], let text = try? String(contentsOfFile: script, encoding: .utf8) {
                // "@wait" lets SwiftUI render before the rest of the script runs (needed
                // before "@field", which types into the properties panel).
                func runScript(_ queue: [String]) {
                var rest = queue
                while !rest.isEmpty {
                    let raw = rest.removeFirst()
                    if raw.trimmingCharacters(in: .whitespaces) == "@wait" { let r = rest; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { runScript(r) }; return }
                    let line = raw.trimmingCharacters(in: .whitespaces)
                    if line.hasPrefix("#") { continue }
                    if line == "@zoom" {
                        // Zoom to the whole drawing (clears the selection first, since Zoom Extents follows it).
                        document.viewState.selectedRefs = []; document.viewState.selection = nil
                        document.viewState.zoomExtentsRequested += 1
                        continue
                    }
                    if line.hasPrefix("@cursor ") {
                        // Pretend the cursor sits at x,y (for side picks and previews).
                        let parts = line.dropFirst(8).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if parts.count == 2 { document.engine.cursor = Point2D(x: parts[0], y: parts[1]) }
                        continue
                    }
                    if line.hasPrefix("@importpoints ") {
                        // @importpoints path: Import Points as the button does it, the file panel shown and put away as
                        // if that file had been picked in it. The dialog should be open after (@dialogs says).
                        document.commands.importPoints(scripted: URL(fileURLWithPath: String(line.dropFirst(14)).trimmingCharacters(in: .whitespaces)))
                        document.engine.log("script: importpoints: dialogs open: " + document.commands.dialogs.open.map { $0.family }.joined(separator: ", "))
                        continue
                    }
                    if line.hasPrefix("@readout ") {
                        // @readout x,y: what Quick Elevation Edit's box beside the cursor would read at that point of the
                        // plan view: the station, elevation and grade of the superline or pipe run there.
                        let parts = line.dropFirst(9).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if parts.count == 2 {
                            let w = Point2D(x: parts[0], y: parts[1])
                            if let ref = CommandSupport.hit(at: w, tolerance: 2, document), let e = ElevatedRef(ref), let fl = e.line(in: document.project),
                               let r = QuickElevationEditCommand.readout(e, fl, at: w, unit: document.project.linearUnit, pickBox: document.engine.viewPickTolerance) {
                                document.engine.log(String(format: "script: readout %.3f,%.3f on \"%@\": %@; on the line at %.3f,%.3f", w.x, w.y, fl.name, r.lines.joined(separator: " | "), r.on.x, r.on.y))
                            } else { document.engine.log("script: readout \(parts[0]),\(parts[1]): no superline or pipe run there") }
                        }
                        continue
                    }
                    if line.hasPrefix("@pick ") {
                        // Pick the object nearest x,y.
                        let parts = line.dropFirst(6).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if parts.count == 2 {
                            let w = Point2D(x: parts[0], y: parts[1])
                            let hit = CommandSupport.hit(at: w, tolerance: 2, document)
                            document.engine.clickObject(hit, at: w, shift: false)
                            if hit == nil { document.engine.log("script: nothing at \(line)") }
                        }
                        continue
                    }
                    if line.hasPrefix("@listopen ") || line.hasPrefix("@listclose ") || line.hasPrefix("@listselectgroup ") {
                        // "@listopen Trees" / "@listclose Trees": a point group's folder in the Prospector opened or
                        // shut, and how many points it lists. "@listselectgroup Trees": Select its Points from its menu.
                        let name = line.drop { $0 != " " }.trimmingCharacters(in: .whitespaces)
                        guard let g = document.project.pointGroups.first(where: { $0.name == name }) else { document.engine.log("script: no point group \(name)"); continue }
                        if line.hasPrefix("@listselectgroup") { document.commands.selectPoints(of: g); continue }
                        if line.hasPrefix("@listopen") { document.viewState.openPointGroups.insert(g.id) } else { document.viewState.openPointGroups.remove(g.id) }
                        let pts = document.pointMembers(in: g)
                        document.engine.log("script: \(line.hasPrefix("@listopen") ? "listopen" : "listclose") \(g.name): \(pts.count) point(s): \(pts.prefix(12).map { String($0.number) }.joined(separator: " "))\(pts.count > 12 ? " …" : "")")
                        continue
                    }
                    if line.hasPrefix("@listselect") || line == "@listdelete" {
                        // "@listselect 1,3,group:Trees": the Prospector's rows selected together, as shift and ⌘ clicks
                        // leave them (survey points by number, point groups and surfaces by name), and what the
                        // drawing's selection is then. "@listdelete": Delete from the menu on those rows.
                        let vs = document.viewState
                        if line == "@listdelete" {
                            let n = vs.listSelection.count
                            document.commands.delete(Array(vs.listSelection))
                            document.engine.log("script: listdelete of \(n): \(document.project.points.count) point(s), \(document.project.pointGroups.count) point group(s), \(document.project.entities.count) entit(ies) left")
                            continue
                        }
                        var rows = Set<Selection>()
                        for word in line.dropFirst(11).split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                            if let n = Int(word), let pt = document.project.points.first(where: { $0.number == n }) { rows.insert(.point(pt.id)) }
                            else if word.hasPrefix("group:"), let g = document.project.pointGroups.first(where: { $0.name == word.dropFirst(6) }) { rows.insert(.pointGroup(g.id)) }
                            else if word.hasPrefix("surface:"), let s = document.project.surfaces.first(where: { $0.name == word.dropFirst(8) }) { rows.insert(.surface(s.id)) }
                        }
                        vs.listSelection = rows
                        func planIn(_ v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let p = v as? PlanNSView { return p }
                            for c in v.subviews { if let p = planIn(c) { return p } }
                            return nil
                        }
                        let plan = NSApp.windows.filter { $0.isVisible && $0.sheetParent == nil }.compactMap { planIn($0.contentView) }.first
                        document.engine.log("script: listselect \(rows.count) row(s) → list shows \(vs.listSelection.count), selection set \(vs.selectedRefs.count), single \(vs.selection.map { "\($0)".prefix(12) } ?? "none"), other rows \(vs.listExtras.count); menu: \(plan?.pointGroupMenuSummary ?? "")")
                        continue
                    }
                    if line.hasPrefix("@choose ") {
                        // "@choose n[,hover]": row n (from 1) of the list of objects under the last click, taken as a
                        // click on it would, or only pointed at.
                        let words = line.dropFirst(8).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        func planIn(_ v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let p = v as? PlanNSView { return p }
                            for c in v.subviews { if let p = planIn(c) { return p } }
                            return nil
                        }
                        if let n = words.first.flatMap({ Int($0) }), let plan = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil }).compactMap({ planIn($0.contentView) }).first {
                            let had = plan.pickChoiceSummary
                            plan.scriptedChoose(n - 1, hoverOnly: words.contains("hover"))
                            document.engine.log("script: choose \(n)\(words.contains("hover") ? " (pointed at)" : "") of \(had) → \(document.viewState.selectedRefs.count) selected: \(document.viewState.selectedRefs.map { CommandSupport.shortLabel($0, document) }.joined(separator: ", ")); pending \(document.engine.pendingSelection.count); \(plan.pickChoiceSummary)")
                        } else { document.engine.log("script: @choose needs a row number and the plan view") }
                        continue
                    }
                    if line.hasPrefix("@clickplan ") {
                        // "@clickplan x,y[,2][,shift]": a plain click (or a double-click, or a shift-click) at that point
                        // of the drawing in the plan view, through the same mouse handling as a real one, and what it selected.
                        let shiftClick = line.contains("shift"), commandClick = line.contains("cmd")
                        let parts = line.dropFirst(11).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        func planIn(_ v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let p = v as? PlanNSView { return p }
                            for c in v.subviews { if let p = planIn(c) { return p } }
                            return nil
                        }
                        let plan = NSApp.windows.filter { $0.isVisible && $0.sheetParent == nil }.compactMap { planIn($0.contentView) }.first
                        if parts.count >= 2, let plan {
                            plan.scriptedClick(at: Point2D(x: parts[0], y: parts[1]), count: parts.count > 2 ? Int(parts[2]) : 1, shift: shiftClick, command: commandClick)
                            let sel = document.viewState.selection.map { "\($0)" } ?? "nothing"
                            document.engine.log("script: clickplan \(parts[0]),\(parts[1]) selected \(sel.prefix(40)), \(document.viewState.selectedRefs.count) ref(s)\(document.viewState.selectedRefs.isEmpty ? "" : " (" + document.viewState.selectedRefs.map { CommandSupport.shortLabel($0, document) }.joined(separator: ", ") + ")"), pending \(document.engine.pendingSelection.count), sheet \(document.commands.dialogs.front.map { "\($0)".prefix(24) } ?? "none"); \(plan.pickChoiceSummary)\(plan.gatheredSummary.hasPrefix("0") ? "" : "; " + plan.gatheredSummary)")
                        } else { document.engine.log("script: @clickplan needs x,y and the plan view") }
                        continue
                    }
                    if line.hasPrefix("@wheel ") {
                        // Send a scroll-wheel event to the plan canvas: "@wheel 3" is
                        // three notches forward, "@wheel -120,precise" a trackpad swipe.
                        let parts = line.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let precise = parts.count > 1 && parts[1] == "precise"
                        func canvas(in v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let c = v as? PlanNSView { return c }
                            for s in v.subviews { if let c = canvas(in: s) { return c } }
                            return nil
                        }
                        if let dy = Double(parts.first ?? ""),
                           let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }),
                           let c = canvas(in: w.contentView),
                           let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0),
                           let ev = NSEvent(cgEvent: cg) {
                            let before = c.scale
                            c.scrollWheel(with: ev)
                            document.engine.log(String(format: "script: wheel %@ %g (deltaY %g, scrollingDeltaY %g, precise %@): scale %.4g → %.4g", precise ? "precise" : "notched", dy, ev.deltaY, ev.scrollingDeltaY, ev.hasPreciseScrollingDeltas ? "yes" : "no", before, c.scale))
                        }
                        continue
                    }
                    // Where an object of the first kind named projects in the 3D view, for
                    // @click3d and @wheel3d: pipe|structure|surface|point|entity|alignment|superline, and the
                    // places snaps land: rim|rim2|rim3|sump (a structure), invert|top (a pipe vertex), vertex (the ground),
                    // and cloud (the middle of the first point cloud).
                    func objectPoint3D(_ spec: String, in c: ModelSCNView) -> CGPoint? {
                        let pr = document.project
                        var at: Point3D?
                        switch spec {
                        case "pipe": if let n = pr.pipeNetworks.first, let r = n.runs.first, r.points.count >= 2, let t = pr.pipeCatalog.type(id: r.pipeTypeID) { let a = r.points[0], b = r.points[1]; at = Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2 + t.insideRise / 2) }
                        case "structure": if let n = pr.pipeNetworks.first, let st = n.structures.first { at = Point3D(x: st.location.x, y: st.location.y, z: st.rimElevation - 4) }
                        case "surface": if let s = pr.surfaces.first, let b = s.bounds { let q = Point2D(x: b.center.x + b.width * 0.3, y: b.center.y + b.height * 0.3); at = Point3D(x: q.x, y: q.y, z: document.cache.query(for: s).elevation(at: q) ?? 0) }
                        case "point": if let pt = pr.points.first { at = pt.location }
                        case "cloud":
                            if let cl = pr.pointClouds.first, let b = cl.bounds(drawingUnit: pr.linearUnit) {
                                let zr = cl.elevationRange(drawingUnit: pr.linearUnit)
                                at = Point3D(x: b.center.x, y: b.center.y, z: (zr.lowerBound + zr.upperBound) / 2)
                            }
                        case "rim", "rim2", "rim3", "sump":
                            if let n = pr.pipeNetworks.first, let st = n.structures.dropFirst(spec == "rim2" ? 1 : spec == "rim3" ? 2 : 0).first {
                                at = Point3D(x: st.location.x, y: st.location.y, z: spec == "sump" ? n.sumpElevation(of: st, catalog: pr.structureCatalog) : st.rimElevation)
                            }
                        case "invert", "top":
                            if let n = pr.pipeNetworks.first, let r = n.runs.first, r.points.count >= 2, let t = pr.pipeCatalog.type(id: r.pipeTypeID) {
                                let v = r.points[r.points.count / 2]
                                at = Point3D(x: v.x, y: v.y, z: spec == "top" ? v.z + t.insideRise / 2 + t.outerHeight / 2 : v.z)
                            }
                        case "vertex": if let s = pr.surfaces.first, let b = s.bounds, let v = s.vertices.min(by: { $0.plan.distance(to: b.center) < $1.plan.distance(to: b.center) }) { at = v }
                        case "entity": if let e = pr.entities.first, let q = e.polylinePoints(chordTolerance: 0.1).first { at = Point3D(x: q.x, y: q.y, z: e.elevation) }
                        case "alignment": if let a = pr.alignments.first, let g = document.geometry(for: a.id), let (q, _) = g.point(at: (g.startingStation + g.endStation) / 2) { at = Point3D(x: q.x, y: q.y, z: (document.elevation(at: q)?.0 ?? 0) + 0.1) }
                        case "superline": if let s = pr.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first, let q = fl.points.first { at = q }
                        case "hstop", "hsgrade", "hssub", "hsmid", "hsside", "hsnear", "curbtop", "curbnear":
                            // The first hardscape: a corner at its Finish Surface, Finish Grade or Subgrade, the middle of
                            // its first top edge, the middle of the side under that corner, a spot a third of the way
                            // along its first bottom edge, and the top of its first curb at a corner and between corners.
                            if let h = pr.hardscapes.first {
                                let m = document.cache.hardscapeModel(for: h, project: pr)
                                if m.ring.count >= 2 {
                                    let a = m.ring[0], b = m.ring[1], total = h.section.totalThickness
                                    switch spec {
                                    case "hstop": at = a
                                    case "hsgrade": at = Point3D(x: a.x, y: a.y, z: a.z - h.section.pavingThickness)
                                    case "hssub": at = Point3D(x: a.x, y: a.y, z: a.z - total)
                                    case "hsmid": at = Point3D(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2)
                                    case "hsside": at = Point3D(x: a.x, y: a.y, z: a.z - (m.layers.first?.bottom ?? total) / 2)
                                    case "hsnear": at = Point3D(x: a.x + (b.x - a.x) / 3, y: a.y + (b.y - a.y) / 3, z: a.z + (b.z - a.z) / 3 - total)
                                    default:
                                        if let c = m.curbs.first, let mesh = c.mesh, !c.profile.isEmpty {
                                            let n = c.profile.count, high = c.profile.map(\.z).max() ?? 0
                                            if let j = c.profile.firstIndex(where: { $0.z >= high - 1e-9 }), mesh.vertices.count >= 2 * n {
                                                let p0 = mesh.vertices[j], p1 = mesh.vertices[n + j]
                                                at = spec == "curbtop" ? p0 : Point3D(x: p0.x + (p1.x - p0.x) * 0.3, y: p0.y + (p1.y - p0.y) * 0.3, z: p0.z + (p1.z - p0.z) * 0.3)
                                            }
                                        }
                                    }
                                }
                            }
                        case "boxcorner":
                            // A top corner of the first structure that is a box (the snap list has it).
                            if let cnd = c.snapCandidates.first(where: { $0.label == "Structure corner" }) { at = cnd.world }
                        default:
                            // "snap:words" is the first place on the snap list whose name has those words in it (commas
                            // left out: "snap:frame and cover quadrant"), and "circle:words" a spot a tenth of the way
                            // round the first circle of a round part so named.
                            func plain(_ t: String) -> String { t.replacingOccurrences(of: ",", with: "").lowercased() }
                            if spec.hasPrefix("snap:") {
                                let words = plain(String(spec.dropFirst(5)))
                                at = c.snapCandidates.first { plain($0.label).contains(words) }?.world
                            } else if spec.hasPrefix("circle:") {
                                let words = plain(String(spec.dropFirst(7)))
                                if let ring = c.snapCircles.first(where: { plain($0.label).contains(words) }) { at = c.unmap(ring.point(at: 0.63)) }
                            }
                        }
                        return at.flatMap { c.screenPoint(of: $0) }
                    }
                    if line.hasPrefix("@profilezoom ") || line.hasPrefix("@profilepan ") || line == "@profilefit" {
                        // The profile view: "@profilezoom factor[,fx,fy]" zooms about a spot given as fractions of
                        // the view's width and height (its middle when left out), "@profilepan dx,dy" drags it by
                        // fractions of the view, "@profilefit" shows everything; each logs the stations on screen.
                        func view(in v: NSView?) -> ProfileNSView? {
                            guard let v else { return nil }
                            if let c = v as? ProfileNSView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        let nums = line.split(separator: " ", maxSplits: 1).dropFirst().first.map { $0.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } } ?? []
                        if let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }), let c = view(in: w.contentView) {
                            if line.hasPrefix("@profilezoom "), let f = nums.first {
                                c.zoom(by: f, at: CGPoint(x: c.bounds.width * (nums.count >= 3 ? nums[1] : 0.5), y: c.bounds.height * (nums.count >= 3 ? nums[2] : 0.5)))
                            } else if line.hasPrefix("@profilepan "), nums.count >= 2 {
                                c.pan(by: CGSize(width: c.bounds.width * nums[0], height: c.bounds.height * nums[1]))
                            } else if line == "@profilefit" { c.zoomExtents() }
                            if let r = c.visibleRanges {
                                document.engine.log(String(format: "script: %@: zoom %.3f, stations %.2f to %.2f, elevations %.2f to %.2f", line, Double(document.profileViewport?.zoom ?? 1.0), r.stations.lowerBound, r.stations.upperBound, r.elevations.lowerBound, r.elevations.upperBound))
                            } else { document.engine.log("script: \(line): the profile view shows nothing") }
                        } else { document.engine.log("script: \(line): no profile view") }
                        continue
                    }
                    if line.hasPrefix("@wheel3d ") {
                        // Same for the 3D model view; logs the camera distance. "@wheel3d n,fx,fy" or
                        // "@wheel3d n,point" dollies about that spot in the view (or object) instead of
                        // the cursor, calling the view's zoom directly so the test is deterministic.
                        let parts = line.dropFirst(9).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let precise = parts.count > 1 && parts[1] == "precise"
                        func view(in v: NSView?) -> ModelSCNView? {
                            guard let v else { return nil }
                            if let c = v as? ModelSCNView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        if let dy = Double(parts.first ?? ""),
                           let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }),
                           let c = view(in: w.contentView) {
                            // What a zoom changes: how far the eye is in perspective, how much shows in a parallel view.
                            func reach() -> Double { c.isOrthographic ? c.orthoHalfHeight * 2 : c.distance }
                            let what = c.isOrthographic ? "height shown" : "distance"
                            let before = reach()
                            var at: CGPoint?
                            if parts.count >= 3, let fx = Double(parts[1]), let fy = Double(parts[2]) { at = CGPoint(x: c.bounds.width * fx, y: c.bounds.height * fy) }
                            else if parts.count == 2, !precise { at = objectPoint3D(parts[1], in: c); if at == nil { document.engine.log("script: @wheel3d \(parts[1]): nothing to zoom at") } }
                            if let at {
                                c.zoom(by: pow(1.25, dy), at: at)
                                document.engine.log(String(format: "script: wheel3d %g at %.0f,%.0f: %@ %.4g → %.4g (%@)", dy, at.x, at.y, what, before, reach(), c.lastZoomAnchor))
                            } else if let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0),
                                      let ev = NSEvent(cgEvent: cg) {
                                c.scrollWheel(with: ev)
                                document.engine.log(String(format: "script: wheel3d %@ %g: %@ %.4g → %.4g", precise ? "precise" : "notched", dy, what, before, reach()))
                            }
                        }
                        continue
                    }
                    if line.hasPrefix("@orbit3d ") || line.hasPrefix("@pan3d ") || line.hasPrefix("@hover3d ") || line == "@cam3d" || line.hasPrefix("@frame3d") || line == "@bench3d" || line.hasPrefix("@projection3d ") || line.hasPrefix("@check3d") || line.hasPrefix("@osnap3d ") {
                        // The 3D view's moves, each logged with the camera after it:
                        //   @orbit3d fx,fy,dx,dy   drag from a spot (fractions of the view, origin bottom-left) by dx,dy points
                        //   @orbit3d pipe,dx,dy    the same from where that object shows (pipe|structure|surface|point|…)
                        //   @pan3d …               the same as a pan
                        //   @hover3d fx,fy | spec  move the cursor there and log the object snap a click would take
                        //   @cam3d                 log the camera
                        //   @frame3d [selection]   zoom extents (or to the selection, the view kept as turned)
                        //   @bench3d               time what a mouse move and a wheel step look up, over a grid of spots
                        //   @osnap3d NEA|END|…|off  a one-shot object snap for what follows (off: the running modes)
                        //   @projection3d orthographic|perspective   switch the projection (what is in the middle stays its size)
                        //   @check3d [spec]        where the view's own arithmetic and SceneKit put a point (an object's, or
                        //                          the model's middle), which must agree in either projection
                        func view(in v: NSView?) -> ModelSCNView? {
                            guard let v else { return nil }
                            if let c = v as? ModelSCNView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }), let c = view(in: w.contentView) else { document.engine.log("script: \(line) needs the 3D view"); continue }
                        let parts = line.split(separator: " ", maxSplits: 1).dropFirst().first.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
                        // The spot: two fractions, or the name of an object.
                        var at: CGPoint?, rest = parts[...]
                        if parts.count >= 2, let fx = Double(parts[0]), let fy = Double(parts[1]) { at = CGPoint(x: c.bounds.width * fx, y: c.bounds.height * fy); rest = parts.dropFirst(2) }
                        else if let spec = parts.first, Double(spec) == nil { at = objectPoint3D(spec, in: c); rest = parts.dropFirst() }
                        let nums = rest.compactMap { Double($0) }
                        if line == "@bench3d" {
                            var spots: [CGPoint] = []
                            for i in 1...6 { for j in 1...5 { spots.append(CGPoint(x: c.bounds.width * CGFloat(i) / 7, y: c.bounds.height * CGFloat(j) / 6)) } }
                            var t = CFAbsoluteTimeGetCurrent()
                            var snaps = 0
                            for p in spots { if c.pointForPrompt(at: p)?.mode != nil { snaps += 1 } }
                            let hover = (CFAbsoluteTimeGetCurrent() - t) * 1000 / Double(spots.count)
                            t = CFAbsoluteTimeGetCurrent()
                            var kinds: [String: Int] = [:]
                            for p in spots { kinds[c.anchor(at: p).what, default: 0] += 1 }
                            let anchor = (CFAbsoluteTimeGetCurrent() - t) * 1000 / Double(spots.count)
                            document.engine.log(String(format: "script: bench3d %d spots: snap lookup %.2f ms each (%d snapped, %d places to snap to), zoom anchor %.2f ms each (%@)", spots.count, hover, snaps, c.snapCandidates.count, anchor, kinds.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")))
                        } else if line.hasPrefix("@osnap3d ") {
                            // @osnap3d NEA|END|MID|…|off: the one-shot object snap for the next hovers and clicks.
                            let word = line.dropFirst(9).trimmingCharacters(in: .whitespaces).uppercased()
                            document.engine.snapOverride = OsnapMode.allCases.first { $0.abbreviation == word }
                            document.engine.log("script: osnap3d \(document.engine.snapOverride?.rawValue ?? "running modes")")
                        } else if line.hasPrefix("@projection3d ") {
                            let on = line.dropFirst(14).trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("o")
                            document.viewState.orthographic3D = on
                            c.setParallel(on)
                            document.engine.log("script: projection3d \(on ? "orthographic" : "perspective"): " + c.cameraSummary)
                        } else if line.hasPrefix("@check3d") {
                            // The view finds what is under the cursor with its own arithmetic; SceneKit draws. The two
                            // have to put a point of the model at the same place on screen.
                            let spec = line.dropFirst(8).trimmingCharacters(in: .whitespaces)
                            let mine = spec.isEmpty ? c.viewPoint(of: c.sceneCentre) : objectPoint3D(spec, in: c)
                            if let mine, let scene = c.sceneKitPoint(at: mine) {
                                document.engine.log(String(format: "script: check3d %@: view %.2f,%.2f, SceneKit %.2f,%.2f, apart %.3f pt (%@)", spec.isEmpty ? "middle" : spec, mine.x, mine.y, scene.x, scene.y, hypot(mine.x - scene.x, mine.y - scene.y), c.isOrthographic ? "orthographic" : "perspective"))
                            } else { document.engine.log("script: check3d: nothing to check") }
                        } else if line == "@cam3d" {
                            document.engine.log("script: cam3d " + c.cameraSummary)
                        } else if line.hasPrefix("@frame3d") {
                            c.frameAll(resetAngles: !line.contains("selection"), selection: line.contains("selection"))
                            document.engine.log("script: \(line): " + c.cameraSummary)
                        } else if line.hasPrefix("@hover3d ") {
                            guard let at else { document.engine.log("script: \(line): nothing there"); continue }
                            c.hover(at: at)
                            if let s = c.hoverSnap { document.engine.log(String(format: "script: hover3d at %.0f,%.0f: %@ (%@) %.3f,%.3f,%.3f", at.x, at.y, s.label, s.mode?.rawValue ?? "no snap", s.world.x, s.world.y, s.world.z)) }
                            else { document.engine.log(String(format: "script: hover3d at %.0f,%.0f: %@", at.x, at.y, c.wantsPoint ? "no point" : "no command is asking for a point")) }
                        } else if let at, nums.count >= 2 {
                            // "hold" leaves the pivot marker up, for a screenshot.
                            let said = c.scriptedDrag(from: at, dx: CGFloat(nums[0]), dy: CGFloat(nums[1]), orbits: line.hasPrefix("@orbit3d "), hold: parts.contains("hold"))
                            document.engine.log("script: \(said); " + c.cameraSummary)
                        } else { document.engine.log("script: \(line): needs a spot and dx,dy") }
                        continue
                    }
                    if line.hasPrefix("@click3d ") {
                        // @click3d fx,fy[,shift]: click the 3D view at a fraction of its width and height
                        // (origin bottom-left) and log what was picked.
                        let parts = line.dropFirst(9).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        func view(in v: NSView?) -> ModelSCNView? {
                            guard let v else { return nil }
                            if let c = v as? ModelSCNView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        // "@click3d pipe|structure|surface|point|entity|alignment|superline[,shift]" clicks where that
                        // object (the first one) projects, to check the pick end to end.
                        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }), let c = view(in: w.contentView), let spec = parts.first else { document.engine.log("script: @click3d needs the 3D view"); continue }
                        let shift = parts.contains("shift")
                        var p: CGPoint?
                        if parts.count >= 2, let fx = Double(parts[0]), let fy = Double(parts[1]) { p = CGPoint(x: c.bounds.width * fx, y: c.bounds.height * fy) }
                        else {
                            p = objectPoint3D(spec, in: c)
                            if p == nil { document.engine.log("script: @click3d \(spec): nothing to click") }
                        }
                        if let p {
                            let r = c.click(at: p, shift: shift)
                            document.engine.log(String(format: "script: click3d %@ at %.0f,%.0f of %.0f×%.0f → %@", spec, p.x, p.y, c.bounds.width, c.bounds.height, r.isEmpty ? "(none)" : r.components(separatedBy: "\n")[0]) + "; " + c.pickListSummary)
                        }
                        continue
                    }
                    if line.hasPrefix("@choose3d ") || line.hasPrefix("@presskey3d ") {
                        // "@choose3d n[,hover]": row n (from 1) of the 3D view's list of objects under the last click,
                        // taken or only pointed at. "@presskey3d tab|escape": that key in the 3D view.
                        func view(in v: NSView?) -> ModelSCNView? {
                            guard let v else { return nil }
                            if let c = v as? ModelSCNView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        guard let c = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil }).compactMap({ view(in: $0.contentView) }).first else { document.engine.log("script: \(line) needs the 3D view"); continue }
                        let words = line.drop { $0 != " " }.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        if line.hasPrefix("@choose3d "), let n = words.first.flatMap({ Int($0) }) { c.scriptedChoose(n - 1, hoverOnly: words.contains("hover")) }
                        else if words.first == "tab" { c.scriptedKey(48) } else if words.first == "escape" { c.scriptedKey(53) }
                        let vs = document.viewState
                        let sel = vs.selectedRefs.isEmpty ? (vs.selection.map { c.describe($0, in: document) } ?? "nothing") : vs.selectedRefs.map { CommandSupport.shortLabel($0, document) }.joined(separator: ", ")
                        document.engine.log("script: \(line.dropFirst()) → selected: \(sel); pending \(document.engine.pendingSelection.count); lit \(c.pickListLit.map { EntityRef($0).map { CommandSupport.shortLabel($0, document) } ?? c.describe($0, in: document) } ?? "nothing"); \(c.pickListSummary)")
                        continue
                    }
                    if line.hasPrefix("@surface") {
                        // Create a surface from the selection (plus _All Points when nothing selected provides points).
                        var def = document.commands.definitionFromSelection()
                        if !def.contains(where: { if case .points = $0 { return true }; if case .pointGroup = $0 { return true }; return false }), let g = document.project.pointGroups.first { def.insert(.pointGroup(g.id), at: 0) }
                        let name = line.dropFirst(8).trimmingCharacters(in: .whitespaces)
                        document.commands.createSurface(name: name.isEmpty ? "EG" : name, definition: def, maximumTriangleLength: nil)
                        continue
                    }
                    if line.hasPrefix("@cs ") {
                        // "@cs CO83-N" ties the drawing to a catalog coordinate system.
                        document.commands.setCoordinateSystem(code: String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces), adoptUnit: true)
                        if let m = MapSource(rawValue: ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_MAP"] ?? "") { document.commands.setBackgroundMap(m) }
                        continue
                    }
                    if line.hasPrefix("@location ") {
                        // "@location lat,lon[,rotation]" anchors a local coordinate system at the drawing centre.
                        let v = line.dropFirst(10).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if v.count >= 2 {
                            let c = document.project.bounds?.center ?? .zero
                            let map = MapSource(rawValue: ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_MAP"] ?? "") ?? .esriImagery
                            document.commands.setLocation(GeoLocation(projection: .local(anchorX: c.x, anchorY: c.y, latitude: v[0], longitude: v[1], rotation: v.count > 2 ? v[2] : 0)), map: map, opacity: 0.85)
                        }
                        continue
                    }
                    if line.hasPrefix("@dragplan ") {
                        // "@dragplan x1,y1 x2,y2[ shift]": the mouse pressed at the first point of the drawing, dragged
                        // and let go at the second (a grip dragged, or the gathered grips stretched together).
                        let parts = line.dropFirst(10).split(separator: " ").map(String.init)
                        func canvas(in v: NSView?) -> PlanNSView? { guard let v else { return nil }; if let c = v as? PlanNSView { return c }; for s in v.subviews { if let c = canvas(in: s) { return c } }; return nil }
                        if parts.count >= 2, let a = Optional(parts[0].split(separator: ",").compactMap { Double($0) }), a.count == 2,
                           let b = Optional(parts[1].split(separator: ",").compactMap { Double($0) }), b.count == 2,
                           let c = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil }).compactMap({ canvas(in: $0.contentView) }).first {
                            c.scriptedDrag(from: Point2D(x: a[0], y: a[1]), to: Point2D(x: b[0], y: b[1]), shift: parts.contains("shift"))
                            document.engine.log("script: dragplan \(parts[0]) → \(parts[1]); \(c.gatheredSummary)")
                        } else { document.engine.log("script: @dragplan needs x1,y1 x2,y2 and the plan view") }
                        continue
                    }
                    if line.hasPrefix("@grip ") {
                        // "@grip x,y Mode Name x2,y2": picks the selected object's grip nearest x,y,
                        // chooses the multifunctional mode by its label and drops it at x2,y2.
                        let parts = line.dropFirst(6).split(separator: " ").map(String.init)
                        if parts.count >= 3, let a = parts.first?.split(separator: ",").compactMap({ Double($0) }), a.count == 2,
                           let b = parts.last?.split(separator: ",").compactMap({ Double($0) }), b.count == 2,
                           let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }) {
                            func canvas(in v: NSView?) -> PlanNSView? { guard let v else { return nil }; if let c = v as? PlanNSView { return c }; for s in v.subviews { if let c = canvas(in: s) { return c } }; return nil }
                            let mode = parts[1..<(parts.count - 1)].joined(separator: " ")
                            if let c = canvas(in: w.contentView) {
                                let result = c.scriptGrip(at: Point2D(x: a[0], y: a[1]), mode: mode, to: Point2D(x: b[0], y: b[1]))
                                document.engine.log("script: grip \(mode) at \(parts[0]) → \(parts.last!): \(result)")
                            }
                        }
                        continue
                    }
                    if line == "@describe" {
                        if let r = document.viewState.selectedRefs.first { document.engine.log("script: model: " + CommandSupport.describe(r, document)) }
                        continue
                    }
                    if line.hasPrefix("@field ") {
                        // Type into the properties-panel field currently showing a value:
                        // "@field 218.019 219.5" focuses it, replaces the text and blurs.
                        let parts = line.dropFirst(7).split(separator: " ", maxSplits: 1).map { String($0) }
                        func fields(in v: NSView) -> [NSTextField] {
                            var out: [NSTextField] = []
                            if let t = v as? NSTextField, t.isEditable { out.append(t) }
                            for sub in v.subviews { out += fields(in: sub) }
                            return out
                        }
                        if parts.count == 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }), let cv = w.contentView {
                            let all = fields(in: cv)
                            if let f = all.first(where: { $0.stringValue == parts[0] }) {
                                w.makeFirstResponder(f)
                                if let ed = f.currentEditor() { ed.selectAll(nil); ed.insertText(parts[1]) } else { f.stringValue = parts[1] }
                                w.makeFirstResponder(nil)
                                document.engine.log("script: field \(parts[0]) → typed \(parts[1]); field now shows \(f.stringValue)")
                                if let r = document.viewState.selectedRefs.first { document.engine.log("script: model now: " + CommandSupport.describe(r, document)) }
                            } else {
                                document.engine.log("script: no editable field shows \(parts[0]) (\(all.count) editable fields: \(all.prefix(12).map(\.stringValue)))")
                            }
                        }
                        continue
                    }
                    if line.hasPrefix("@samplelines ") {
                        // @samplelines interval,left,right[,station]: sample line group on the first alignment with every surface.
                        let nums = line.dropFirst(13).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if let a = document.project.alignments.first {
                            document.commands.createSampleLines(alignmentID: a.id, name: "SL-1", interval: nums.count > 0 ? nums[0] : 100, left: nums.count > 1 ? nums[1] : 50, right: nums.count > 2 ? nums[2] : 50, surfaceIDs: document.project.surfaces.map(\.id))
                            if nums.count > 3 { document.viewState.sectionStation = nums[3] }
                        } else { document.engine.log("script: @samplelines needs an alignment") }
                        continue
                    }
                    if line.hasPrefix("@stakeout") {
                        // @stakeout interval,offset[,vertical[,NSEW]]: stakes the current selection (or the selected object) with the
                        // defaults; the letters pick the grid directions structures get offset points in.
                        let parts = line.dropFirst("@stakeout".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let nums = parts.compactMap { Double($0) }
                        var o = StakeoutOptions()
                        o.interval = nums.count > 0 && nums[0] > 0 ? nums[0] : nil
                        o.horizontalOffset = nums.count > 1 ? nums[1] : 0
                        o.verticalOffset = nums.count > 2 ? nums[2] : 0
                        if let letters = parts.first(where: { Double($0) == nil }) { o.structureDirections = Set(letters.uppercased().compactMap { StakeoutOptions.Direction(rawValue: String($0)) }) }
                        var refs = document.viewState.selectedRefs
                        if refs.isEmpty, let sel = document.viewState.selection, let r = EntityRef(sel) { refs = [r] }
                        let sources = document.commands.stakeoutSources(for: refs)
                        if sources.isEmpty { document.engine.log("script: @stakeout needs a selection") } else { document.commands.createStakeout(sources: sources, options: o, surfaceID: nil) }
                        continue
                    }
                    if line.hasPrefix("@hardscapesurfaces") {
                        // "@hardscapesurfaces [finish][,grade][,subgrade]": lists those levels of every hardscape as
                        // surfaces, as Surface from Hardscape does (no words: all three).
                        let parts = line.dropFirst("@hardscapesurfaces".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        var set: [HardscapeLevel: Bool] = [:]
                        if parts.isEmpty || parts.contains("finish") { set[.finishSurface] = true }
                        if parts.isEmpty || parts.contains("grade") { set[.finishGrade] = true }
                        if parts.isEmpty || parts.contains("subgrade") { set[.subgrade] = true }
                        document.commands.setHardscapeSurfaces(Set(document.project.hardscapes.map(\.id)), levels: set)
                        continue
                    }
                    if line.hasPrefix("@hardscape") {
                        // @hardscape [n][,finish][,subgrade]: builds a hardscape on the first closed superline that
                        // has none yet, with the open superlines that reach into it as grade breaks and the n-th
                        // pavement section of the drawing's list (1 = the first), listing the surfaces named.
                        let parts = line.dropFirst("@hardscape".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        let lines = document.commands.superlines()
                        let used = Set(document.project.hardscapes.map(\.perimeter))
                        // The largest closed superline without a hardscape (a smaller one inside it may be its island).
                        let taken = Set(document.project.hardscapes.flatMap(\.islands))
                        let free = lines.filter { $0.line.closed && !used.contains($0.ref) && !taken.contains($0.ref) }
                        if let edge = (parts.contains("islands") ? free.max(by: { PolygonGeometry.area($0.line.points.map(\.plan)) < PolygonGeometry.area($1.line.points.map(\.plan)) }) : free.first), let box = edge.line.bounds {
                            let breaks = lines.filter { l in
                                guard !l.line.closed, let b = l.line.bounds else { return false }
                                return b.minX <= box.maxX && b.maxX >= box.minX && b.minY <= box.maxY && b.maxY >= box.minY
                            }.map(\.ref)
                            let sections = document.project.pavementSections
                            let n = parts.compactMap { Int($0) }.first ?? 1
                            let metric = document.project.linearUnit.isMetric
                            // "single": one course of concrete (4 in or 100 mm), as the dialog's plain material and thickness give.
                            let section = parts.contains("single") ? PavementSection.single(.concrete, thickness: metric ? 0.1 : 4.0 / 12, metric: metric) : sections[max(0, min(sections.count - 1, n - 1))]
                            var h = Hardscape(name: document.commands.nextHardscapeName(), perimeter: edge.ref, gradeBreaks: breaks, section: section,
                                              finishSurface: parts.contains("finish"), subgradeSurface: parts.contains("subgrade"), finishGradeSurface: parts.contains("grade"))
                            // More words add what goes with concrete: "islands" (closed superlines inside the edge), "joints",
                            // "mesh" | "rebar" | "fibre", "curb" | "gutter" | "thick" (round the perimeter).
                            if parts.contains("islands") {
                                let ring = edge.line.points.map(\.plan)
                                h.islands = lines.filter { l in l.line.closed && l.ref != edge.ref && !used.contains(l.ref) && l.line.points.allSatisfy { PolygonGeometry.contains(ring, $0.plan) } }.map(\.ref)
                            }
                            if parts.contains("joints") { h.joints = JointSpec.suggested(thickness: section.concreteThickness, metric: metric); h.joints?.isolation = true }
                            // "expansion": expansion joints at the usual spacing, with a void cap and Sikaflex; "bothways" makes them a grid.
                            if parts.contains("expansion") {
                                var e = ExpansionJointSpec.suggested(thickness: section.concreteThickness, metric: metric, tubes: document.project.sealantTubes)
                                e.voidCap = true; e.sealant = true
                                if parts.contains("bothways") { e.direction = .both }
                                h.expansionJoints = e
                            }
                            if let kind = Reinforcement.Kind.allCases.first(where: { parts.contains($0.rawValue) }) { h.reinforcement = .stock(kind, metric: metric) }
                            let curbs = document.project.curbSections
                            if parts.contains("curb") { h.edges.append(HardscapeEdge(section: curbs[0])) }
                            if parts.contains("gutter") { h.edges.append(HardscapeEdge(section: curbs[1])) }
                            if parts.contains("thick") { h.edges.append(HardscapeEdge(section: curbs[3])) }
                            document.commands.saveHardscape(h)
                        } else { document.engine.log("script: @hardscape needs a closed superline without a hardscape") }
                        continue
                    }
                    if line.hasPrefix("@trench") {
                        // @trench [interval]: saves the stock template (with that section interval) on the first network and builds its surfaces.
                        if let n = document.project.pipeNetworks.first {
                            var t = n.trenchTemplate ?? TrenchTemplate.stock(metric: document.project.linearUnit.isMetric)
                            if let iv = Double(line.dropFirst("@trench".count).trimmingCharacters(in: .whitespaces)), iv > 0 { t.stationInterval = iv }
                            document.commands.setTrenchTemplate(networkID: n.id, template: t)
                            document.commands.buildTrenchSurfaces(networkID: n.id)
                        } else { document.engine.log("script: @trench needs a pipe network") }
                        continue
                    }
                    if line.hasPrefix("@window3d ") || line.hasPrefix("@profiledrag ") {
                        // @window3d fx1,fy1,fx2,fy2 drags that window of the 3D view, and @profiledrag fx1,fx2 drags
                        // across the profile view (fractions of the view's size, origin bottom-left), with real
                        // mouse events, for the prompts of MODELWINDOWTOSHEET and PROFILERANGETOSHEET.
                        let is3D = line.hasPrefix("@window3d ")
                        let nums = line.split(separator: " ", maxSplits: 1).last.map { $0.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } } ?? []
                        func find<T: NSView>(_ type: T.Type, in v: NSView?) -> T? {
                            guard let v else { return nil }
                            if let c = v as? T { return c }
                            for s in v.subviews { if let c = find(type, in: s) { return c } }
                            return nil
                        }
                        func drag(_ v: NSView, from a: CGPoint, to b: CGPoint) {
                            guard let w = v.window else { return }
                            func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                                NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                            }
                            if let e = event(.leftMouseDown, a) { v.mouseDown(with: e) }
                            if let e = event(.leftMouseDragged, b) { v.mouseDragged(with: e) }
                            if let e = event(.leftMouseUp, b) { v.mouseUp(with: e) }
                        }
                        let content = (NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }))?.contentView
                        if is3D, nums.count >= 4, let c = find(ModelSCNView.self, in: content) {
                            let b = c.bounds
                            drag(c, from: CGPoint(x: b.width * nums[0], y: b.height * nums[1]), to: CGPoint(x: b.width * nums[2], y: b.height * nums[3]))
                        } else if !is3D, nums.count >= 2, let c = find(ProfileNSView.self, in: content) {
                            let b = c.bounds
                            drag(c, from: CGPoint(x: b.width * nums[0], y: b.midY), to: CGPoint(x: b.width * nums[1], y: b.midY))
                        } else { document.engine.log("script: \(is3D ? "@window3d needs the 3D view and four numbers" : "@profiledrag needs the profile view and two numbers")") }
                        continue
                    }
                    if line.hasPrefix("@classifypick ") || line.hasPrefix("@featurepick ") {
                        // @classifypick code[,polygon] starts the Classify panel's region tool for a class (a rectangle
                        // unless ",polygon"), and @featurepick id the Feature Extraction panel's pick tool for an
                        // algorithm; the script lines that follow are the corners or picks.
                        let parts = line.split(separator: " ", maxSplits: 1).last.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
                        if line.hasPrefix("@classifypick "), let code = parts.first.flatMap({ Int($0) }), let c = document.project.pointClouds.first {
                            document.viewState.pendingCloudClassify = PendingCloudClassify(cloudID: c.id, toClass: code, fromClass: nil, minZ: nil, maxZ: nil, rectangle: !parts.contains("polygon"))
                            document.engine.run("PCCLASSIFYPICK")
                        } else if line.hasPrefix("@featurepick "), let id = parts.first {
                            document.viewState.pendingFeatureRun = (id, [:])
                            document.engine.run("PCFEATUREPICK")
                        }
                        continue
                    }
                    if line.hasPrefix("@classify ") {
                        // @classify code,x1,y1,x2,y2[,zmin,zmax]: gives the first cloud's points in a plan rectangle a
                        // class, as the Classify Point Cloud panel does for a rectangle drawn in the plan view.
                        let n = line.dropFirst(10).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                        if n.count >= 5, let c = document.project.pointClouds.first {
                            document.commands.classifyCloudRegion(c.id, vertices: [Point2D(x: n[1], y: n[2]), Point2D(x: n[3], y: n[2]), Point2D(x: n[3], y: n[4]), Point2D(x: n[1], y: n[4])],
                                                                 minZ: n.count >= 7 ? n[5] : nil, maxZ: n.count >= 7 ? n[6] : nil, fromClass: nil, toClass: Int(n[0]))
                        } else { document.engine.log("script: @classify needs a cloud and code,x1,y1,x2,y2") }
                        continue
                    }
                    if line.hasPrefix("@grab ") {
                        // @grab plan|profile|3d[,new]: what that view shows goes onto the sheet last worked on
                        // (or a new sheet with ",new"), as To Sheet does; the manager is not opened.
                        let parts = line.dropFirst(6).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let what: SheetGrab? = parts.first == "plan" ? .plan : (parts.first == "profile" ? .profile : (parts.first == "3d" ? .model3D : nil))
                        let target = parts.contains("new") ? nil : document.project.sheet(id: document.viewState.selectedSheetID)?.id
                        if let what { document.commands.grab(what, toSheet: target, open: false) } else { document.engine.log("script: @grab needs plan, profile or 3d") }
                        continue
                    }
                    if line.hasPrefix("@pcselect3d ") {
                        // @pcselect3d fx1,fy1,fx2,fy2[,remove]: a window in the 3D view (fractions of its size, origin
                        // bottom-left) added to (or taken from) the point cloud selection, as a pyramid from the eye.
                        let parts = line.dropFirst(12).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let nums = parts.compactMap { Double($0) }
                        func view(in v: NSView?) -> ModelSCNView? {
                            guard let v else { return nil }
                            if let c = v as? ModelSCNView { return c }
                            for s in v.subviews { if let c = view(in: s) { return c } }
                            return nil
                        }
                        if nums.count >= 4, let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }), let c = view(in: w.contentView) {
                            let b = c.bounds
                            let pts = [CGPoint(x: b.width * nums[0], y: b.height * nums[1]), CGPoint(x: b.width * nums[2], y: b.height * nums[1]), CGPoint(x: b.width * nums[2], y: b.height * nums[3]), CGPoint(x: b.width * nums[0], y: b.height * nums[3])]
                            document.viewState.cloudSelection.append(c.regionVolume(screen: pts, subtract: false), subtracting: parts.contains("remove"))
                            document.engine.log("script: pcselect3d → " + document.commands.describeCloudSelection())
                        } else { document.engine.log("script: @pcselect3d needs the 3D view and four numbers") }
                        continue
                    }
                    if line.hasPrefix("@pcselect ") {
                        // @pcselect x1,y1,x2,y2[,remove]: a plan window (drawing coordinates) added to (or taken from) the point cloud selection.
                        let parts = line.dropFirst(10).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let nums = parts.compactMap { Double($0) }
                        if nums.count >= 4 {
                            let a = Point2D(x: nums[0], y: nums[1]), b = Point2D(x: nums[2], y: nums[3])
                            document.viewState.cloudSelection.append(PointCloudVolume.prism([a, Point2D(x: b.x, y: a.y), b, Point2D(x: a.x, y: b.y)]), subtracting: parts.contains("remove"))
                            document.engine.log("script: pcselect → " + document.commands.describeCloudSelection())
                        } else { document.engine.log("script: @pcselect needs four numbers") }
                        continue
                    }
                    if line.hasPrefix("@bench") {
                        // "@bench [frames]" times full redraws of the plan view and logs where the time goes.
                        let frames = Int(line.dropFirst("@bench".count).trimmingCharacters(in: .whitespaces)) ?? 20
                        let content = (NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }))?.contentView
                        func planView(in v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let p = v as? PlanNSView { return p }
                            for c in v.subviews { if let p = planView(in: c) { return p } }
                            return nil
                        }
                        if line.hasPrefix("@benchmove"), let plan = planView(in: content), let w = plan.window {
                            // "@benchmove [moves]" moves the mouse across the plan view and times each move with
                            // everything it sets off: snaps, the redraw, and the panels that follow the cursor.
                            let n = max(1, Int(line.dropFirst("@benchmove".count).trimmingCharacters(in: .whitespaces)) ?? 40)
                            let b = plan.bounds
                            func move(_ i: Int) {
                                let p = CGPoint(x: b.width * (0.3 + 0.4 * CGFloat(i) / CGFloat(n)), y: b.height * (0.45 + 0.1 * CGFloat(i % 7) / 7))
                                if let e = NSEvent.mouseEvent(with: .mouseMoved, location: plan.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { plan.mouseMoved(with: e) }
                                RunLoop.current.run(mode: .default, before: Date())
                                w.displayIfNeeded()
                            }
                            move(0)
                            let t0 = CFAbsoluteTimeGetCurrent()
                            for i in 1...n { move(i) }
                            document.engine.log(String(format: "benchmove: %d points, %.2f ms a mouse move%@", document.project.points.count, (CFAbsoluteTimeGetCurrent() - t0) / Double(n) * 1000, document.engine.isActive ? " with a command running" : ""))
                            continue
                        }
                        if let plan = planView(in: content) { document.engine.log("bench: \(document.project.points.count) points, " + plan.benchmark(frames: frames)) }
                        else { document.engine.log("script: @bench needs the plan view") }
                        continue
                    }
                    if line == "@escape" || line == "@active" {
                        // "@escape" takes the keyboard away from the plan view (as a click in the Toolspace or the
                        // Properties panel does) and presses Escape as a real key event; "@active" then logs
                        // whether a command is still running.
                        if line == "@active" { document.engine.log("script: a command is \(document.engine.isActive ? "still running" : "not running")"); continue }
                        if let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.first(where: { $0.isVisible }) {
                            w.makeFirstResponder(nil)
                            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) {
                                document.engine.log("script: Escape pressed with the keyboard away from the plan view (a command is \(document.engine.isActive ? "running" : "not running"))")
                                NSApp.postEvent(e, atStart: false)
                            }
                        }
                        continue
                    }
                    if line.hasPrefix("@dialog ") || line.hasPrefix("@closedialog ") || line == "@dialogs" || line.hasPrefix("@press ") || line.hasPrefix("@key ") || line == "@focusdrawing" {
                        // Dialogs are windows over the drawing, several at a time, with the drawing still live:
                        //   @dialog name            open one (the names CIVILSTUDIO_SNAPSHOT_SHEET takes)
                        //   @closedialog family     close every dialog of a kind ("hardscape")
                        //   @press family,Title     press a button of the front dialog of that kind ("hardscape,Save")
                        //   @key family,return|escape   Return (the default button) or Escape (Cancel) in that dialog
                        //   @focusdrawing           give the keyboard to the drawing, as a click in it does
                        //   @dialogs                log which are open, and which window has the keyboard
                        let dialogs = document.commands.dialogs
                        if line.hasPrefix("@dialog ") { openDialog(named: String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces), document: document) }
                        else if line.hasPrefix("@closedialog ") { dialogs.dismiss(family: String(line.dropFirst(13)).trimmingCharacters(in: .whitespaces)) }
                        else if line == "@focusdrawing" { FloatingPanelController.focusDrawing() }
                        else if line.hasPrefix("@key ") {
                            let parts = line.dropFirst(5).split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                            if parts.count == 2, let panel = dialogs.panel(family: parts[0]) {
                                document.engine.log("script: key \(parts[1]) in \(parts[0]): \(key(parts[1], in: panel.attachedSheet ?? panel) ? "taken" : "not taken")")
                            } else { document.engine.log("script: @key needs an open dialog and a key: \(line)") }
                        }
                        else if line.hasPrefix("@press ") {
                            let parts = line.dropFirst(7).split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                            if parts.count == 2, let panel = dialogs.panel(family: parts[0]) {
                                // A question the dialog is asking (an alert on it) is pressed first.
                                let target = panel.attachedSheet ?? panel
                                document.engine.log("script: press \(parts[1]) in \(parts[0]): \(press(parts[1], in: target) ? "pressed" : "no such button")")
                            } else { document.engine.log("script: @press needs an open dialog and a button: \(line)") }
                        }
                        let key = NSApp.keyWindow
                        let keyName = key.map { $0 is DialogPanel ? "dialog \"\($0.title)\"" : ($0 is NSPanel ? "panel \"\($0.title)\"" : "the drawing") } ?? "nothing"
                        document.engine.log("script: dialogs open: \(dialogs.open.map(\.family).joined(separator: ", ").isEmpty ? "none" : dialogs.open.map(\.family).joined(separator: ", ")); keyboard: \(keyName); main window is the drawing: \(NSApp.mainWindow.map { !($0 is NSPanel) } ?? false); question showing: \(dialogs.open.contains { dialogs.panel(family: $0.family)?.attachedSheet != nil }); frames: \(dialogs.open.compactMap { k in dialogs.panel(family: k.family).map { String(format: "%@ %.0f,%.0f %.0f×%.0f", k.family, $0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height) } }.joined(separator: "; ")); drawing \(dialogs.hostWindow.map { String(format: "%.0f,%.0f %.0f×%.0f", $0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height) } ?? "?"), screen \(dialogs.hostWindow?.screen.map { String(format: "%.0f×%.0f", $0.visibleFrame.width, $0.visibleFrame.height) } ?? "none")")
                        continue
                    }
                    if line.hasPrefix("@cloudmove ") || line.hasPrefix("@cloudz ") {
                        // @cloudmove dx,dy,dz[,turn°[,lean°]]: the first cloud moved in space as registration moves one:
                        //   turned about the vertical and leaned about an east-west line, both through the middle of
                        //   its extents, then shifted. Logs its extents after.
                        // @cloudz x,y[,tolerance]: the loaded cloud point nearest a plan position, as a pick finds it.
                        let nums = line.split(separator: " ", maxSplits: 1).last.map { $0.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } } ?? []
                        guard let c = document.project.pointClouds.first else { document.engine.log("script: \(line): no point cloud"); continue }
                        let unit = document.project.linearUnit
                        if line.hasPrefix("@cloudmove "), nums.count >= 3, let b = c.bounds(drawingUnit: unit) {
                            let z = c.elevationRange(drawingUnit: unit)
                            let mid = Point3D(x: b.center.x, y: b.center.y, z: (z.lowerBound + z.upperBound) / 2)
                            var move = Transform3D.identity
                            if nums.count >= 4 { move = move.then(.rotation(angle: nums[3] * .pi / 180, axis: Point3D(x: 0, y: 0, z: 1), through: mid)) }
                            if nums.count >= 5 { move = move.then(.rotation(angle: nums[4] * .pi / 180, axis: Point3D(x: 1, y: 0, z: 0), through: mid)) }
                            move = move.then(.translation(Point3D(x: nums[0], y: nums[1], z: nums[2])))
                            document.commands.movePointCloud(c.id, by: move, named: "Move Point Cloud")
                            if let now = document.project.pointClouds.first, let nb = now.bounds(drawingUnit: unit) {
                                let nz = now.elevationRange(drawingUnit: unit)
                                document.engine.log(String(format: "script: cloudmove: extents X %.3f to %.3f, Y %.3f to %.3f, Z %.3f to %.3f; lean %.3f°, turn %.3f°", nb.minX, nb.maxX, nb.minY, nb.maxY, nz.lowerBound, nz.upperBound, now.attitude?.tilt ?? 0, now.attitude?.heading ?? 0))
                            }
                        } else if line.hasPrefix("@cloudz "), nums.count >= 2 {
                            if let q = document.pointClouds.nearestPoint(to: Point2D(x: nums[0], y: nums[1]), in: c, tolerance: nums.count >= 3 ? nums[2] : 0.5) {
                                document.engine.log(String(format: "script: cloudz %.3f,%.3f: point %.3f,%.3f,%.3f", nums[0], nums[1], q.x, q.y, q.z))
                            } else { document.engine.log(String(format: "script: cloudz %.3f,%.3f: no point", nums[0], nums[1])) }
                        }
                        continue
                    }
                    if line == "@heights" {
                        // @heights: the height of each selected object, or of every plain entity, COGO point, superline
                        //   and point cloud when nothing is selected. For checking that a move went up or down.
                        let p = document.project
                        var refs = document.viewState.selectedRefs
                        if refs.isEmpty {
                            refs = p.entities.map { .drawing($0.id) } + (p.points.count <= 10 ? p.points.map { .cogoPoint($0.id) } : []) + p.pointClouds.map { .pointCloud($0.id) }
                            for s in p.sites { refs += s.featureLines.map { .featureLine(site: s.id, line: $0.id) } }
                        }
                        for r in refs {
                            switch r {
                            case .drawing(let id):
                                if let e = p.entity(id: id) { document.engine.log(String(format: "script: heights %@ at elevation %.3f", e.typeName, e.elevation)) }
                            case .cogoPoint(let id):
                                if let pt = p.points.first(where: { $0.id == id }) { document.engine.log(String(format: "script: heights point %d at %.3f,%.3f elevation %.3f", pt.number, pt.location.x, pt.location.y, pt.location.z)) }
                            case .featureLine(let sid, let lid):
                                if let fl = p.site(id: sid)?.featureLine(id: lid) { document.engine.log("script: heights superline \"\(fl.name)\" elevations " + fl.points.map { String(format: "%.3f", $0.z) }.joined(separator: ", ")) }
                            case .pipeRun(let nid, let rid):
                                if let run = p.pipeNetworks.first(where: { $0.id == nid })?.run(id: rid) { document.engine.log("script: heights pipe \"\(run.name)\" inverts " + run.points.map { String(format: "%.3f", $0.z) }.joined(separator: ", ")) }
                            case .structure(let nid, let sid):
                                if let st = p.pipeNetworks.first(where: { $0.id == nid })?.structure(id: sid) { document.engine.log(String(format: "script: heights structure \"%@\" rim %.3f", st.name, st.rimElevation)) }
                            case .pointCloud(let id):
                                if let c = p.pointCloud(id: id) {
                                    let z = c.elevationRange(drawingUnit: p.linearUnit)
                                    document.engine.log(String(format: "script: heights cloud \"%@\" elevations %.3f to %.3f", c.name, z.lowerBound, z.upperBound))
                                }
                            case .parcel, .alignment, .xref, .pdf: break
                            }
                        }
                        continue
                    }
                    if line.hasPrefix("@linez") {
                        // @linez [x,y]: the selected superlines: how many vertices each has and its elevation range and,
                        //   given a position, the vertex nearest it. For checking a drape.
                        let nums = line.split(separator: " ", maxSplits: 1).dropFirst().last.map { $0.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } } ?? []
                        var any = false
                        for r in document.viewState.selectedRefs {
                            guard case .featureLine(let sid, let lid) = r, let fl = document.project.site(id: sid)?.featureLines.first(where: { $0.id == lid }), let z = fl.elevationRange else { continue }
                            any = true
                            var said = String(format: "script: linez \"%@\": %d vertices, elevations %.3f to %.3f", fl.name, fl.points.count, z.lowerBound, z.upperBound)
                            if nums.count >= 2, let v = fl.points.min(by: { $0.plan.distance(to: Point2D(x: nums[0], y: nums[1])) < $1.plan.distance(to: Point2D(x: nums[0], y: nums[1])) }) {
                                said += String(format: "; nearest %.3f,%.3f is the vertex %.3f,%.3f at %.3f", nums[0], nums[1], v.x, v.y, v.z)
                            }
                            document.engine.log(said)
                        }
                        if !any { document.engine.log("script: @linez: no superline is selected (\(document.project.sites.map(\.featureLines.count).reduce(0, +)) in the drawing)") }
                        continue
                    }
                    if line.hasPrefix("@presskey ") {
                        // @presskey delete|backspace|escape: that key pressed in the plan view, as from the keyboard.
                        let codes: [String: UInt16] = ["delete": 117, "backspace": 51, "escape": 53, "tab": 48]
                        func planIn(_ v: NSView?) -> PlanNSView? {
                            guard let v else { return nil }
                            if let p = v as? PlanNSView { return p }
                            for c in v.subviews { if let p = planIn(c) { return p } }
                            return nil
                        }
                        let name = line.dropFirst(10).trimmingCharacters(in: .whitespaces).lowercased()
                        if let code = codes[name], let plan = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil }).compactMap({ planIn($0.contentView) }).first, let window = plan.window,
                           let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                            plan.keyDown(with: e)
                            document.engine.log("script: presskey \(name): \(document.project.cropBoxes.count) crop box(es), \(document.viewState.selectedRefs.count) object(s) selected\(document.viewState.selectedRefs.first.map { " (" + CommandSupport.shortLabel($0, document) + ")" } ?? ""), crop box selected: \(document.viewState.activeCropBox != nil); \(plan.pickChoiceSummary)")
                        } else { document.engine.log("script: @presskey needs delete, backspace or escape, and the plan view") }
                        continue
                    }
                    if line.hasPrefix("@croppick ") {
                        // @croppick plan|3d[,n]: a click on the outline of the n-th crop box that is not being edited
                        //   (0 when left out), in the plan view or the 3D view, as the mouse clicks it.
                        let parts = line.dropFirst(10).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        let n = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                        func find<T: NSView>(_ type: T.Type, in v: NSView?) -> T? {
                            guard let v else { return nil }
                            if let t = v as? T { return t }
                            for s in v.subviews { if let t = find(type, in: s) { return t } }
                            return nil
                        }
                        let windows = NSApp.windows.filter { $0.isVisible && $0.sheetParent == nil }
                        var said = "needs the plan view or the 3D view"
                        if parts.first == "plan", let plan = windows.compactMap({ find(PlanNSView.self, in: $0.contentView) }).first { said = plan.scriptedCropPick(n) }
                        else if parts.first == "3d", let model = windows.compactMap({ find(ModelSCNView.self, in: $0.contentView) }).first { said = model.scriptedCropPick(n) }
                        document.engine.log("script: croppick \(parts.first ?? ""): \(said)")
                        continue
                    }
                    if line.hasPrefix("@cropgrip ") || line == "@cropcount" {
                        // The crop box's grips, dragged as the mouse drags them:
                        //   @cropgrip plan,grip,x,y     in the plan view, to a point of the drawing
                        //   @cropgrip 3d,grip,dx,dy     in the 3D view, by that many view points from where the grip shows
                        //   grips: move, rotate, side0…side3, corner0…corner3 (plan), top, bottom (3D)
                        //   @cropcount                  how many of the cloud's points now show (read from its file)
                        let commands = document.commands
                        func count() -> String {
                            // Every loaded cloud, one after another, as the crop boxes leave each.
                            let clouds = document.project.pointClouds.filter { !$0.isUnloaded }
                            guard !clouds.isEmpty else { return "no cloud" }
                            return clouds.map { c in "\(commands.shownPointCount(commands.shown(c)).formatted()) of \(c.pointCount.formatted()) points show" + (clouds.count > 1 ? " in \(c.name)" : "") }.joined(separator: ", ")
                        }
                        if line == "@cropcount" { document.engine.log("script: cropcount: " + count()); continue }
                        let parts = line.dropFirst(10).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        func handle(_ t: String) -> CropBox.Handle? {
                            switch t {
                            case "move": return .move
                            case "rotate": return .rotate
                            case "top": return .top
                            case "bottom": return .bottom
                            default:
                                if t.hasPrefix("side"), let i = Int(t.dropFirst(4)) { return .side(i) }
                                if t.hasPrefix("corner"), let i = Int(t.dropFirst(6)) { return .corner(i) }
                                return nil
                            }
                        }
                        func find<T: NSView>(_ type: T.Type, in v: NSView?) -> T? {
                            guard let v else { return nil }
                            if let c = v as? T { return c }
                            for sub in v.subviews { if let c = find(type, in: sub) { return c } }
                            return nil
                        }
                        let content = (NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) && !($0 is NSPanel) }) ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }))?.contentView
                        guard parts.count >= 4, let h = handle(parts[1]), let a = Double(parts[2]), let b = Double(parts[3]) else { document.engine.log("script: @cropgrip needs a view, a grip and two numbers: \(line)"); continue }
                        if parts[0] == "plan", let plan = find(PlanNSView.self, in: content) {
                            plan.scriptedCropDrag(h, to: Point2D(x: a, y: b))
                            if let box = commands.editedCropBox?.box {
                                document.engine.log(String(format: "script: cropgrip plan %@ → box %.3f × %.3f × %.3f, middle %.3f,%.3f, turn %.2f°; ", parts[1], box.length, box.width, box.height, box.center.x, box.center.y, box.rotation * 180 / .pi) + count())
                            } else { document.engine.log("script: @cropgrip: no crop box is selected") }
                        } else if parts[0] == "3d", let model = find(ModelSCNView.self, in: content) {
                            document.engine.log("script: cropgrip 3d \(parts[1]): " + model.scriptedCropDrag(h, dx: CGFloat(a), dy: CGFloat(b)) + "; " + count())
                        } else { document.engine.log("script: @cropgrip: that view is not showing") }
                        continue
                    }
                    if line.hasPrefix("@cloudfit") || line == "@cloudgap" {
                        // @cloudfit distance[,level]: Cloud to Cloud there and then: the first cloud fitted to the second
                        //   within that search distance, and moved. Logs the gap before and after and the move.
                        // @cloudgap: how far the first cloud is from the second now (the same measure, nothing moved).
                        let parts = line.split(separator: " ", maxSplits: 1).last.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
                        let clouds = document.project.pointClouds
                        guard clouds.count >= 2, let lm = document.pointClouds.loaded(clouds[0]), let lr = document.pointClouds.loaded(clouds[1]) else { document.engine.log("script: \(line) needs two loaded point clouds"); continue }
                        var o = CloudICP.Options(searchDistance: line == "@cloudgap" ? 3 : (Double(parts.first ?? "") ?? 1))
                        o.level = parts.contains("level")
                        if line == "@cloudgap" { o.iterations = 1 }
                        do {
                            let t0 = CFAbsoluteTimeGetCurrent()
                            let r = try AppCommands.fit(clouds[0], movingFile: lm.file, movingHierarchy: lm.hierarchy, to: clouds[1], referenceFile: lr.file, referenceHierarchy: lr.hierarchy, unit: document.project.linearUnit, options: o)
                            if line == "@cloudgap" { document.engine.log(String(format: "script: cloudgap %.4f over %d matched points", r.rmsBefore, r.matches)) }
                            else {
                                let said = document.commands.describe(r, of: clouds[0])
                                document.commands.movePointCloud(clouds[0].id, by: r.transform, named: "Cloud to Cloud")
                                document.engine.log(String(format: "script: cloudfit in %.1f s, %d rounds: ", CFAbsoluteTimeGetCurrent() - t0, r.iterations) + said)
                            }
                        } catch { document.engine.log("script: \(line) failed: \(error.localizedDescription)") }
                        continue
                    }
                    if line.hasPrefix("@autoclassify") {
                        // @autoclassify: Auto Classify on the first cloud, with the usual settings, there and then (the
                        // dialog and the command do it in the background); logs what it found.
                        if let c = document.project.pointClouds.first, let l = document.pointClouds.loaded(c), let url = c.fileURL(hostURL: document.fileURL) {
                            let out = AppCommands.classifiedURL(for: url)
                            do {
                                let t0 = CFAbsoluteTimeGetCurrent()
                                let r = try AppCommands.autoClassify(c, file: l.file, hierarchy: l.hierarchy, unit: document.project.linearUnit, options: .init(), to: out)
                                document.commands.finishAutoClassify(c.id, file: out, result: r)
                                document.engine.log(String(format: "script: autoclassify in %.1f s: cells %.2f, %d × %d, ground cover %.0f %%, %d roof cells", CFAbsoluteTimeGetCurrent() - t0, r.cellSize, r.nx, r.ny, r.groundCover * 100, r.buildingCells))
                            } catch { document.engine.log("script: autoclassify failed: \(error.localizedDescription)") }
                        } else { document.engine.log("script: @autoclassify needs a loaded point cloud") }
                        continue
                    }
                    if line == "@deselect" {
                        // Nothing selected, as after Escape.
                        document.viewState.selectedRefs = []; document.viewState.selection = nil
                        continue
                    }
                    if line.hasPrefix("@select ") {
                        if line.hasSuffix(" xref"), let x = document.project.xrefs.first { document.viewState.selectedRefs = [.xref(x.id)]; continue }
                        if line.hasSuffix(" pdf"), let u = document.project.pdfUnderlays.first { document.viewState.selectedRefs = [.pdf(u.id)]; continue }
                        if line.hasSuffix(" pointcloud"), let c = document.project.pointClouds.first { document.viewState.selectedRefs = [.pointCloud(c.id)]; continue }
                        // "@select alignment" picks the first alignment as the Toolspace does, so the profile view shows it.
                        if line.hasSuffix(" alignment"), let a = document.project.alignments.first { document.viewState.selection = .alignment(a.id); continue }
                        // "@select hardscape" picks the first hardscape as the Prospector does.
                        if line.hasSuffix(" hardscape"), let h = document.project.hardscapes.first { document.viewState.selectedRefs = []; document.viewState.selection = .hardscape(h.id); continue }
                        // "@select last" picks the entity drawn last, for the commands that convert a selection.
                        if line.hasSuffix(" last") { document.viewState.selectedRefs = document.project.entities.last.map { [.drawing($0.id)] } ?? []; continue }
                        document.viewState.selectedRefs = CommandSupport.refs(in: Bounds2D(minX: -1e12, minY: -1e12, maxX: 1e12, maxY: 1e12), crossing: true, document)
                        continue
                    }
                    document.engine.inputText = line
                    document.engine.submit()
                }
                }
                runScript(text.components(separatedBy: "\n"))
            }
            let p = document.project
            switch select {
            case "alignment": if let a = p.alignments.first { document.viewState.selection = .alignment(a.id) }
            case "surface": if let s = p.surfaces.first { document.viewState.selection = .surface(s.id) }
            case "point": if let pt = p.points.first { document.viewState.selection = .point(pt.id) }
            case "corridor": if let c = p.corridors.first { document.viewState.selection = .corridor(c.id) }
            case "assembly": if let a = p.assemblies.first { document.viewState.selection = .assembly(a.id) }
            case "parcel": if let s = p.sites.first(where: { !$0.parcels.isEmpty }), let pc = s.parcels.first { document.viewState.selection = .parcel(site: s.id, parcel: pc.id) }
            case "featureline": if let s = p.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first { document.viewState.selection = .featureLine(site: s.id, line: fl.id) }
            case "grading": if let s = p.sites.first(where: { !$0.gradingGroups.isEmpty }), let g = s.gradingGroups.first { document.viewState.selection = .gradingGroup(site: s.id, group: g.id) }
            case "network": if let n = p.pipeNetworks.first { document.viewState.selection = .pipeNetwork(n.id) }
            case "pipe": if let n = p.pipeNetworks.first, let pp = n.runs.first { document.viewState.selection = .pipe(network: n.id, pipe: pp.id) }
            case "structure": if let n = p.pipeNetworks.first, let st = n.structures.first { document.viewState.selection = .structure(network: n.id, structure: st.id) }
            case "entity": if let e = p.entities.first { document.viewState.selectedRefs = [.drawing(e.id)] }
            case "entities": document.viewState.selectedRefs = p.entities.map { .drawing($0.id) }
            case "insert": if let e = p.entities.first(where: { $0.geometry.isInsert }) { document.viewState.selectedRefs = [.drawing(e.id)] }
            case "block": if let b = p.namedBlocks.first { document.viewState.selectedRefs = []; document.viewState.selection = .block(b.id) }
            case "xref": if let x = p.xrefs.first { document.viewState.selectedRefs = [.xref(x.id)] }
            case "pdf": if let u = p.pdfUnderlays.first { document.viewState.selectedRefs = [.pdf(u.id)] }
            case "pointcloud": if let c = p.pointClouds.first { document.viewState.selectedRefs = [.pointCloud(c.id)] }
            case "superline": if let s = p.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first { document.viewState.selection = .featureLine(site: s.id, line: fl.id) }
            default: break
            }
            if let t = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_THEME"], let a = AppAppearance(rawValue: t.capitalized) {
                ThemeStore.shared.persists = false   // a capture's theme is not the user's preference
                ThemeStore.shared.appearance = a
                ThemeStore.shared.modelBackground = a == .light ? .light : .dark
            }
            // CIVILSTUDIO_SNAPSHOT_SHEET opens a dialog, which is then captured instead of the window.
            // CIVILSTUDIO_SNAPSHOT_DIALOGS=a,b opens dialogs that stay over the drawing in a capture of the window.
            openDialog(named: ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SHEET"], document: document)
            for name in (ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_DIALOGS"] ?? "").split(separator: ",") { openDialog(named: String(name), document: document) }
            // CIVILSTUDIO_SNAPSHOT_SIZE=WxH resizes the document window first.
            if let size = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SIZE"] {
                let parts = size.lowercased().split(separator: "x").compactMap { Double($0) }
                if parts.count == 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }) ?? NSApp.windows.filter({ $0.isVisible }).max(by: { $0.frame.width < $1.frame.width }) {
                    w.setFrame(NSRect(x: 40, y: 40, width: parts[0], height: parts[1]), display: true)
                }
            }
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_TOOLSPACE"] == "settings" { document.viewState.toolspaceTab = 1 }
            // Captures draw the default ribbon whatever the user has customised, and never save a layout.
            // CIVILSTUDIO_SNAPSHOT_RIBBON=dedupeFirst|dedupeLast shows it with the duplicate buttons removed;
            // =saved shows the user's saved layout as the app would load it (with items new to the default added).
            RibbonStore.shared.persists = false
            var ribbon = RibbonCatalog.defaultConfig
            switch ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_RIBBON"] {
            case "dedupeFirst": ribbon.removeDuplicates(keepFirst: true)
            case "dedupeLast": ribbon.removeDuplicates(keepFirst: false)
            case "saved": ribbon = RibbonStore.shared.config
            default: break
            }
            RibbonStore.shared.apply(ribbon)
            if let tab = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_TAB"], let t = ribbon.tabs.first(where: { $0.title.lowercased() == tab.lowercased() || $0.id.lowercased() == tab.lowercased() }) { document.viewState.ribbonTabID = t.id }
            document.viewState.zoomExtentsRequested += 1
            // CIVILSTUDIO_SNAPSHOT_PANEL=pointCloudClasses opens the floating classes panel (composited into the capture).
            // pointCloudClassify and pointCloudFeatures open the Classify Point Cloud and Feature Extraction panels.
            switch ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_PANEL"] {
            case "pointCloudClasses": document.commands.showPointCloudClassesPanel()
            case "pointCloudClassify": document.commands.showCloudClassifyPanel()
            case "pointCloudFeatures": document.commands.showCloudFeaturePanel()
            default: break
            }
        }
        // CIVILSTUDIO_SNAPSHOT_DELAY adds seconds before the capture (map tiles need to arrive).
        let extra = Double(ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_DELAY"] ?? "") ?? 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5 + extra) {
            // The largest visible window is the document window (not a crash-restore alert or panel).
            let candidates = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
            // A dialog is a panel over the drawing's window; CIVILSTUDIO_SNAPSHOT_SHEET captures it alone.
            let sheet: NSWindow? = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SHEET"] != nil ? document.commands.dialogs.frontPanel : nil
            let preferred = sheet ?? candidates.first { $0.title.contains(title) }
            guard let window = preferred ?? candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }), let view = window.contentView else {
                FileHandle.standardError.write(Data("snapshot: no window\n".utf8)); exit(2)
            }
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let image = NSImage(size: view.bounds.size)
            image.addRepresentation(rep)
            // Composite SceneKit views (Metal) from their own snapshots.
            var scnViews: [SCNView] = []
            func collect(_ v: NSView) { if let s = v as? SCNView { scnViews.append(s) }; v.subviews.forEach(collect) }
            collect(view)
            // Floating panels (child windows) are drawn where they sit over the document window.
            var panels: [(NSBitmapImageRep, CGRect, String)] = []
            let mainContent = window.contentRect(forFrameRect: window.frame)
            for child in window.childWindows ?? [] where child.isVisible {
                guard let cv = child.contentView else { continue }
                cv.layoutSubtreeIfNeeded(); cv.displayIfNeeded()
                guard let crep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds) else { continue }
                cv.cacheDisplay(in: cv.bounds, to: crep)
                let cc = child.contentRect(forFrameRect: child.frame)
                panels.append((crep, CGRect(x: cc.minX - mainContent.minX, y: cc.minY - mainContent.minY, width: cc.width, height: cc.height), child.title))
            }
            let composed = NSImage(size: view.bounds.size, flipped: false) { rect in
                image.draw(in: rect)
                for s in scnViews {
                    var f = s.convert(s.bounds, to: view)
                    if view.isFlipped { f.origin.y = view.bounds.height - f.origin.y - f.height }
                    ((s as? ModelSCNView)?.offscreenSnapshot() ?? s.snapshot()).draw(in: f)
                    // What the 3D view draws over its scene: the snap marker, measurements, the orbit pivot.
                    if let m = s as? ModelSCNView, let ctx = NSGraphicsContext.current?.cgContext {
                        ctx.saveGState(); ctx.translateBy(x: f.minX, y: f.minY); ctx.clip(to: CGRect(origin: .zero, size: f.size))
                        m.regionOverlay.draw(m.regionOverlay.bounds)
                        ctx.restoreGState()
                    }
                }
                for (rep, r, title) in panels {
                    let bar = CGRect(x: r.minX, y: r.maxY, width: r.width, height: 22)
                    let whole = r.union(bar)
                    NSColor.black.withAlphaComponent(0.18).setFill(); whole.offsetBy(dx: 2, dy: -3).fill()
                    NSColor.windowBackgroundColor.setFill(); whole.fill()
                    rep.draw(in: r)
                    NSColor(calibratedWhite: 0.88, alpha: 1).setFill(); bar.fill()
                    NSColor(calibratedWhite: 0.55, alpha: 1).setStroke(); NSBezierPath(rect: whole).stroke()
                    (title as NSString).draw(at: CGPoint(x: bar.minX + 8, y: bar.minY + 4), withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor(calibratedWhite: 0.15, alpha: 1)])
                }
                return true
            }
            guard let tiff = composed.tiffRepresentation, let finalRep = NSBitmapImageRep(data: tiff), let png = finalRep.representation(using: .png, properties: [:]) else { exit(4) }
            if let logPath = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_LOG"] {
                // Dump the command-line history for headless verification of command scripts.
                let text = document.engine.history.map(\.text).joined(separator: "\n") + "\n"
                try? text.write(toFile: logPath, atomically: true, encoding: .utf8)
            }
            do {
                try png.write(to: URL(fileURLWithPath: path))
                print("snapshot written to \(path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
            } catch {
                FileHandle.standardError.write(Data("snapshot: \(error)\n".utf8)); exit(5)
            }
            exit(0)
        }
    }
}
