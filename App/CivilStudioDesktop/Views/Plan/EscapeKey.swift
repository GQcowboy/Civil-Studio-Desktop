import AppKit

/// Escape ends the command in progress wherever the keyboard is: in the Toolspace, the Properties panel,
/// the profile view, a floating panel or the ribbon, not only in the plan view and the command line.
/// With no command running the key goes where it always went (a text field drops its edit, the plan
/// view clears the selection).
enum EscapeKey {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in handle(event) ? nil : event }
    }

    /// True when the key was Escape and ended something in the drawing, so nothing else should see it.
    static func handle(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let window = event.window else { return false }
        // A dialog keeps its own Cancel; a floating tool panel belongs to the drawing window under it.
        guard !window.isSheet, window.attachedSheet == nil else { return false }
        let host: NSWindow? = (window is NSPanel) ? ((window.styleMask.contains(.utilityWindow) ? window.parent : nil)) : window
        guard let host, host.attachedSheet == nil, let plan = planView(in: host.contentView), let doc = plan.document else { return false }
        // Already the plan view's key: it handles it as it always has.
        if window === host, window.firstResponder === plan { return false }
        let engine = doc.engine
        guard engine.isActive || !engine.inputText.isEmpty || doc.viewState.tool.isLayout else { return false }
        plan.keyDown(with: event)
        return true
    }

    private static func planView(in view: NSView?) -> PlanNSView? {
        guard let view else { return nil }
        if let plan = view as? PlanNSView { return plan }
        for sub in view.subviews { if let plan = planView(in: sub) { return plan } }
        return nil
    }
}
