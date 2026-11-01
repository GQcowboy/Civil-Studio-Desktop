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

    static func armIfRequested(document: ProjectDocument) {
        guard !armed, let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"], !path.isEmpty else { return }
        armed = true
        let select = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SELECT"]
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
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
            case "pipe": if let n = p.pipeNetworks.first, let pp = n.pipes.first { document.viewState.selection = .pipe(network: n.id, pipe: pp.id) }
            default: break
            }
            switch ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_LAYOUT"] {
            case "planAndModel": document.viewState.modelLayout = .planAndModel
            case "model": document.viewState.modelLayout = .model
            default: break
            }
            if let tab = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_TAB"], let t = RibbonTab.allCases.first(where: { $0.rawValue.lowercased() == tab.lowercased() }) { document.viewState.ribbonTab = t }
            document.viewState.zoomExtentsRequested += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            // The largest visible window is the document window (not a crash-restore alert or panel).
            let candidates = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
            guard let window = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }), let view = window.contentView else {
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
            let composed = NSImage(size: view.bounds.size, flipped: false) { rect in
                image.draw(in: rect)
                for s in scnViews {
                    var f = s.convert(s.bounds, to: view)
                    if view.isFlipped { f.origin.y = view.bounds.height - f.origin.y - f.height }
                    s.snapshot().draw(in: f)
                }
                return true
            }
            guard let tiff = composed.tiffRepresentation, let finalRep = NSBitmapImageRep(data: tiff), let png = finalRep.representation(using: .png, properties: [:]) else { exit(4) }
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
