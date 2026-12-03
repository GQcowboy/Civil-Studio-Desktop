import SwiftUI
import AppKit

// Dialogs are windows of their own. Each one opens as a titled panel over its drawing's window: it can be
// dragged anywhere by its title bar, the drawing behind it is not dimmed and stays live, and several can be
// open at once. A dialog takes the keyboard when it is clicked (Return is its default button, Escape
// cancels it); a click in the drawing hands the keyboard back, so typing goes to the command line again.
//
// They used to be window-modal sheets: one at a time, fixed to the top of the window, with everything
// behind them out of reach until they closed.

/// What a dialog calls to close itself: `dismiss()`. Stands in for SwiftUI's own dismiss action, which
/// does nothing in a view that a panel hosts.
struct CloseDialogAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

private struct CloseDialogKey: EnvironmentKey {
    static let defaultValue = CloseDialogAction(action: {})
}

extension EnvironmentValues {
    var closeDialog: CloseDialogAction {
        get { self[CloseDialogKey.self] }
        set { self[CloseDialogKey.self] = newValue }
    }
}

extension SheetKind {
    /// The case without what it carries ("hardscape", "surfaceProperties"): one kind of dialog.
    var family: String {
        let text = String(describing: self)
        return String(text.prefix { $0 != "(" })
    }

    /// The title on the dialog's window.
    var windowTitle: String {
        switch family {
        case "xrefManager": return "External References"
        case "attachXref": return "Attach External Reference"
        case "placePdf": return "Place PDF"
        case "exportIFC": return "Export IFC"
        case "planSheets": return "Plan Sheets"
        case "newSheet": return "New Sheet"
        case "pipeRunElevations": return "Pipe Run Elevations"
        case "elevationEditor": return "Elevation Editor"
        case "superlinesFromObjects": return "Superlines from Objects"
        case "createSurfaceFromPointCloud": return "Surface from Point Cloud"
        case "classifyPointCloud": return "Classify Ground from a Surface"
        case "autoClassifyPointCloud": return "Auto Classify"
        case "fitPointClouds": return "Cloud to Cloud"
        case "pointCloudCrops": return "Point Cloud Crops"
        case "drapeToCloud": return "Drape to Cloud"
        case "floorFlatness": return "Floor Flatness"
        case "hardscapeReport": return "Hardscape Quantities"
        case "hardscapeSurfaces": return "Surface from Hardscape"
        case "takeoff": return "Pipe Network Takeoff"
        case "volumes": return "Volumes Dashboard"
        default:
            // "createLayoutProfile" → "Create Layout Profile".
            var out = ""
            for ch in family {
                if ch.isUppercase, let last = out.last, !last.isUppercase, last != " " { out.append(" ") }
                out.append(out.isEmpty ? Character(ch.uppercased()) : ch)
            }
            return out
        }
    }
}

/// A dialog's window. It can take the keyboard (its fields and its default button need it) but is never
/// the main window: the drawing's window stays that, so the app's menus still act on the drawing.
final class DialogPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Escape closes a dialog that has no Cancel button of its own to take it.
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// The dialogs open over one drawing's window.
final class DialogPanelController: NSObject, NSWindowDelegate {
    /// The drawing's own window, given by the window itself (`WindowReader`), so that with several drawings
    /// open a dialog belongs to the one it was opened from.
    weak var hostWindow: NSWindow? {
        didSet {
            guard hostWindow !== oldValue else { return }
            if let o = closeObserver { NotificationCenter.default.removeObserver(o); closeObserver = nil }
            guard let w = hostWindow else { return }
            // The drawing closing takes its dialogs with it.
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in self?.dismissAll() }
            for kind in waiting { present(kind) }
            waiting = []
        }
    }
    /// Builds a dialog's view. Set once by the drawing's window.
    var content: ((SheetKind) -> AnyView)?

    private var panels: [String: DialogPanel] = [:]
    private var kinds: [String: SheetKind] = [:]
    /// Most recently opened or clicked last.
    private var order: [String] = []
    /// Where each kind of dialog was last left, for the session.
    private var lastOrigin: [String: NSPoint] = [:]
    /// Asked for before the drawing's window existed.
    private var waiting: [SheetKind] = []
    /// Open, but not yet measured with its view on screen.
    private var unmeasured: Set<String> = []
    private var lastFit: [String: TimeInterval] = [:]
    private var sizings: [String: DialogSizing] = [:]
    /// Where each open dialog's top left corner belongs.
    private var anchor: [String: NSPoint] = [:]
    private var closeObserver: NSObjectProtocol?

    /// The dialogs that are open, the front one last.
    var open: [SheetKind] { order.compactMap { kinds[$0] } }
    var front: SheetKind? { order.last.flatMap { kinds[$0] } }
    /// The front dialog's window, for the headless capture.
    var frontPanel: NSPanel? { order.last.flatMap { panels[$0] } }
    func isOpen(_ kind: SheetKind) -> Bool { panels[kind.id] != nil }
    /// The window of the dialog of a kind opened last, for the headless script.
    func panel(family: String) -> NSPanel? { order.last { kinds[$0]?.family == family }.flatMap { panels[$0] } }

    /// Opens a dialog, or brings it forward when that very dialog is already open (what has been typed
    /// into it is kept).
    func present(_ kind: SheetKind) {
        if let p = panels[kind.id] {
            raise(kind.id)
            // Asked for again, it has to be seen: one that is up but on no screen (a display since unplugged,
            // a place it was dragged to) is brought back over the drawing.
            if !unmeasured.contains(kind.id), let host = hostWindow ?? p.parent ?? Self.guessHost() {
                let seen = NSScreen.screens.contains { s in let r = s.visibleFrame.intersection(p.frame); return r.width > 80 && r.height > 60 }
                if !seen { lastOrigin[kind.family] = nil; place(p, family: kind.family, over: host, size: p.frame.size) }
            }
            p.makeKeyAndOrderFront(nil)
            ensureShown(id: kind.id, final: true)
            return
        }
        guard let host = hostWindow ?? Self.guessHost(), let content else { waiting.append(kind); return }
        let p = DialogPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.title = kind.windowTitle
        p.isFloatingPanel = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = false
        p.delegate = self
        p.identifier = NSUserInterfaceItemIdentifier(kind.id)
        let id = kind.id
        // The window is the size a sheet would have been: as narrow as the dialog's layout allows (its fixed
        // parts at their widths, its text wrapped to them) and as tall as it then wants to be (a form or a
        // list at its full height, not squeezed to nothing). `DialogSizer` does that in two steps: with no
        // width given the hosting view reports the least width; given that width it reports the height. The
        // height is asked for again as the dialog is used (`refit`), since a dialog can grow or shrink.
        let sizing = DialogSizing()
        let root = DialogSizer(sizing: sizing) {
            content(kind).environment(\.closeDialog, CloseDialogAction { [weak self] in self?.dismiss(id: id) })
        }
        .background(Color(nsColor: .windowBackgroundColor))
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = [.minSize]
        p.contentViewController = hosting
        sizings[id] = sizing
        panels[id] = p; kinds[id] = kind; order.append(id)
        unmeasured.insert(id)
        place(p, family: kind.family, over: host)
        host.addChildWindow(p, ordered: .above)
        p.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in self?.refit(id: id) }
        // Until it has been measured the window is a title bar of no width: nothing to see. Measuring takes
        // two passes of the run loop and can come up empty-handed (the view not laid out yet), so it is tried
        // again, and a dialog still unmeasured after a second is shown at a plain size instead of not at all.
        for delay in [0.05, 0.15, 0.4] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.ensureShown(id: id, final: false) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.ensureShown(id: id, final: true) }
    }

    private func ensureShown(id: String, final: Bool) {
        guard let p = panels[id] else { return }
        if unmeasured.contains(id) { refit(id: id) }
        guard final, let host = hostWindow ?? p.parent ?? Self.guessHost(), let kind = kinds[id] else { return }
        if unmeasured.contains(id) || p.frame.width < 80 || p.frame.height < 60 {
            let plain = p.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 480, height: 320)).size
            unmeasured.remove(id)
            place(p, family: kind.family, over: host, size: p.frame.width > 80 && p.frame.height > 60 ? p.frame.size : plain)
        }
        if !p.isVisible {
            if p.parent == nil { host.addChildWindow(p, ordered: .above) }
            p.makeKeyAndOrderFront(nil)
        }
    }

    func dismiss(_ kind: SheetKind) { dismiss(id: kind.id) }

    /// Closes every open dialog of a kind ("planSheets"), whatever it was opened on.
    func dismiss(family: String) {
        for (id, kind) in kinds where kind.family == family { dismiss(id: id) }
    }

    func dismissAll() { for id in Array(panels.keys) { dismiss(id: id) } }

    func dismiss(id: String) {
        guard let p = panels[id] else { return }
        forget(id, panel: p)
        p.delegate = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
        // The view goes with the window, so the dialog starts afresh the next time it is opened.
        p.contentViewController = nil
        p.close()
        // The keyboard goes back to the drawing, unless another dialog is still up to take it.
        if let next = order.last.flatMap({ panels[$0] }), next.isVisible, NSApp.keyWindow == nil || NSApp.keyWindow === p { next.makeKey() }
        else if NSApp.keyWindow == nil || NSApp.keyWindow === p { hostWindow?.makeKey() }
    }

    /// Makes a dialog's window the size its dialog now needs. (AppKit grows the window by itself when the
    /// dialog needs more room; this also lets it shrink.) `windowDidResize` keeps the top left corner put.
    private func refit(id: String) {
        guard let p = panels[id], let view = p.contentViewController?.view, p.attachedSheet == nil, let sizing = sizings[id] else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        guard size.width > 10, size.height > 10 else {
            // Some dialogs report no fitting size at all (Import Points, with its table, is one), while their
            // window still takes the size they need. Such a dialog is placed by the size its window has taken:
            // left alone it stayed where the empty window was put, its top left corner in the middle of the
            // drawing, and ran off the screen from there when the drawing's window was small or to one side.
            if unmeasured.contains(id), p.frame.width > 80, p.frame.height > 60 { settle(id, p, size: p.frame.size) }
            return
        }
        if sizing.width == nil {
            // Step one: the least width. The height comes once the dialog has been laid out at it.
            sizing.width = size.width
            DispatchQueue.main.async { [weak self] in self?.refit(id: id) }
            return
        }
        let now = p.contentRect(forFrameRect: p.frame).size
        if abs(now.width - size.width) > 0.5 || abs(now.height - size.height) > 0.5 { p.setContentSize(size) }
        if unmeasured.contains(id) { settle(id, p, size: p.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size) }
    }

    /// A dialog's window has its true size for the first time: only now can it be put in the middle of the
    /// drawing (or wholly on screen).
    private func settle(_ id: String, _ p: NSPanel, size: NSSize) {
        guard unmeasured.remove(id) != nil, let host = hostWindow ?? p.parent, let kind = kinds[id] else { return }
        // The window may not have taken its new size yet (it is given it in the same pass): the place is
        // worked out from the size it is going to have, and the frame set whole.
        place(p, family: kind.family, over: host, size: size)
    }

    private func forget(_ id: String, panel p: NSPanel) {
        // The top left corner, which is what stays put when a dialog is a different height next time.
        if let kind = kinds[id], !unmeasured.contains(id) { lastOrigin[kind.family] = NSPoint(x: p.frame.minX, y: p.frame.maxY) }
        panels[id] = nil; kinds[id] = nil
        unmeasured.remove(id); lastFit[id] = nil; anchor[id] = nil; sizings[id] = nil
        order.removeAll { $0 == id }
    }

    private func raise(_ id: String) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    /// Where a dialog first appears: where its kind was last left, else the middle of the drawing's window,
    /// stepped down and across from any dialog already there so they do not hide each other. Always wholly
    /// on the screen the drawing is on.
    private func place(_ p: NSPanel, family: String, over host: NSWindow, size given: NSSize? = nil) {
        let size = given ?? p.frame.size
        var origin: NSPoint
        if let last = lastOrigin[family] { origin = NSPoint(x: last.x, y: last.y - size.height) } else {
            let f = host.frame
            origin = NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2 + 20)
            let step = CGFloat(max((order.firstIndex { panels[$0] === p } ?? 0), 0)) * 26
            origin.x += step; origin.y -= step
        }
        if let screen = (host.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = max(screen.minX + 4, min(origin.x, screen.maxX - size.width - 4))
            origin.y = max(screen.minY + 4, min(origin.y, screen.maxY - size.height - 4))
        }
        if let id = p.identifier?.rawValue, !unmeasured.contains(id) { anchor[id] = NSPoint(x: origin.x, y: origin.y + size.height) }
        if given != nil { p.setFrame(NSRect(origin: origin, size: size), display: true) } else { p.setFrameOrigin(origin) }
    }

    private static func guessHost() -> NSWindow? {
        NSApp.mainWindow ?? NSApp.windows.filter { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    }

    // MARK: NSWindowDelegate

    /// The red button: the dialog closes as Cancel does.
    func windowWillClose(_ notification: Notification) {
        guard let p = notification.object as? DialogPanel, let id = p.identifier?.rawValue, panels[id] === p else { return }
        forget(id, panel: p)
        p.delegate = nil
        p.parent?.removeChildWindow(p)
        DispatchQueue.main.async { p.contentViewController = nil }
    }

    /// AppKit says a window has been through an event: the moment to see whether its dialog has changed
    /// size (a section opened, a row added). Not more than a few times a second for any one dialog.
    func windowDidUpdate(_ notification: Notification) {
        guard let p = notification.object as? DialogPanel, let id = p.identifier?.rawValue, panels[id] === p else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastFit[id], now - last < 0.2, !unmeasured.contains(id) { return }
        lastFit[id] = now
        refit(id: id)
    }

    /// However a dialog's window came to change size, its top left corner stays where it was: a window
    /// left to itself grows upward from its bottom edge, and a dialog that gained a row would climb the screen.
    func windowDidResize(_ notification: Notification) {
        guard let p = notification.object as? DialogPanel, let id = p.identifier?.rawValue, panels[id] === p, p.frame.width > 10 else { return }
        if unmeasured.contains(id) { return }   // still being measured: `refit` places it
        if let a = anchor[id], abs(p.frame.minX - a.x) > 0.5 || abs(p.frame.maxY - a.y) > 0.5 { p.setFrameTopLeftPoint(a) }
    }

    /// Dragged (or put) somewhere: that is where its top left corner now belongs.
    func windowDidMove(_ notification: Notification) {
        guard let p = notification.object as? DialogPanel, let id = p.identifier?.rawValue, panels[id] === p, !unmeasured.contains(id) else { return }
        anchor[id] = NSPoint(x: p.frame.minX, y: p.frame.maxY)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let p = notification.object as? DialogPanel, let id = p.identifier?.rawValue, panels[id] === p else { return }
        raise(id)
    }
}

/// The width a dialog is laid out at, once it has been measured.
final class DialogSizing: ObservableObject {
    @Published var width: CGFloat?
}

/// Lays a dialog out the way a sheet did: at a given width (none while that is being found out) and at
/// whatever height it then wants.
struct DialogSizer<Content: View>: View {
    @ObservedObject var sizing: DialogSizing
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: sizing.width)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Tells its owner which window a SwiftUI view is in.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class Probe: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: Probe, context: Context) { nsView.onWindow = onWindow }
}

// A dialog that edits a copy of something (a hardscape, a template) and writes the whole of it back on Save
// could, now that the drawing stays in use behind it, write over a change made there meanwhile. Such a
// dialog remembers what it loaded and, when that is no longer what the drawing holds, asks before saving.

extension View {
    /// The question a dialog asks when what it is editing was changed in the drawing while it was open.
    func changedUnderneath(_ isPresented: Binding<Bool>, what: String, overwrite: @escaping () -> Void, reload: @escaping () -> Void) -> some View {
        alert("\(what) was changed in the drawing while this dialog was open.", isPresented: isPresented) {
            Button("Overwrite", role: .destructive, action: overwrite)
            Button("Reload", action: reload)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Overwrite replaces what is in the drawing with what is in this dialog. Reload drops what is in this dialog and shows what the drawing has now.")
        }
    }
}

/// For a dialog in `SheetFrame`: how to tell that the drawing changed underneath, and how to load again.
struct StaleCheck {
    let what: String
    let changed: () -> Bool
    let reload: () -> Void
}
