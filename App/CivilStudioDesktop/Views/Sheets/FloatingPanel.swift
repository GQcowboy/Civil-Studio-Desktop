import SwiftUI
import AppKit

/// A floating panel that stays over the drawing and can be dragged anywhere,
/// so the plan and 3D views can be worked in while it is open. It takes the
/// keyboard only when one of its text fields is clicked, so Delete, Escape
/// and the command line keep working.
final class FloatingPanelController {
    private var panel: NSPanel?
    /// The drawing's own window, given by the window itself; guessed only before it has said.
    weak var hostWindow: NSWindow?
    let title: String
    let size: NSSize
    /// How far in from the drawing window's right edge the panel first appears, so panels do not stack exactly.
    let inset: CGFloat

    init(title: String, size: NSSize, inset: CGFloat = 28) {
        self.title = title; self.size = size; self.inset = inset
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show<Content: View>(@ViewBuilder content: () -> Content) {
        if let p = panel, p.isVisible { p.orderFront(nil); return }
        let parent = hostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.filter { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            p.title = title
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentViewController = NSHostingController(rootView: content().background(Color(nsColor: .windowBackgroundColor)))
            p.setContentSize(size)
            return p
        }()
        panel = p
        if let w = parent {
            // Top right of the drawing window, clear of the ribbon; the user drags it from there.
            let f = w.frame
            let h = min(p.frame.height, max(360, f.height - 220))
            p.setFrame(NSRect(x: f.maxX - p.frame.width - inset, y: f.maxY - 190 - h, width: p.frame.width, height: h), display: false)
            if p.parent == nil { w.addChildWindow(p, ordered: .above) }
        }
        p.orderFront(nil)
    }

    func close() { panel?.close() }

    /// Hands the keyboard back to the drawing so Return, Delete and Escape reach it.
    /// A panel or a dialog is never the main window, so the main window is the drawing it sits over.
    static func focusDrawing() {
        (NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && !($0 is NSPanel) && $0.contentView != nil })?.makeKey()
    }

    /// Tells a drawing's floating panels which window is theirs.
    static func register(_ window: NSWindow, for commands: AppCommands) {
        commands.cloudClassifyPanel.hostWindow = window
        commands.cloudFeaturePanel.hostWindow = window
        commands.cloudClassesPanel.hostWindow = window
    }
}
