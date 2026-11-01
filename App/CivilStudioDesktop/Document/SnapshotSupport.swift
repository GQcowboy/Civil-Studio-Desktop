import AppKit
import SwiftUI
import CivilCore

/// Developer hook: when `CIVILSTUDIO_SNAPSHOT=/path/out.png` is set, the app
/// renders its main window to that PNG shortly after the document opens and
/// then quits. `CIVILSTUDIO_SNAPSHOT_SELECT` may be `alignment`, `surface` or
/// `point` to select the first such object first (which also populates the
/// profile view and properties palette). Used for headless UI verification.
enum SnapshotSupport {
    static var armed = false

    static func armIfRequested(document: ProjectDocument) {
        guard !armed, let path = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"], !path.isEmpty else { return }
        armed = true
        let select = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_SELECT"]
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            switch select {
            case "alignment": if let a = document.project.alignments.first { document.viewState.selection = .alignment(a.id) }
            case "surface": if let s = document.project.surfaces.first { document.viewState.selection = .surface(s.id) }
            case "point": if let p = document.project.points.first { document.viewState.selection = .point(p.id) }
            default: break
            }
            document.viewState.zoomExtentsRequested += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let view = window.contentView else {
                FileHandle.standardError.write(Data("snapshot: no window\n".utf8)); exit(2)
            }
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { exit(4) }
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
