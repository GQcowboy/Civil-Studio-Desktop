import AppKit
import SceneKit
import CivilCore

/// The objects that lay under the last click in the 3D view, when there was more than one: listed beside
/// the pointer as in the plan, the one the click took first. A row, or Tab, has the click take that one.
struct PickList3D {
    enum Mode { case replace, toggle, command(remove: Bool, world: Point2D) }
    var targets: [Selection]
    var labels: [String]
    var more: Int
    var current = 0
    var hover: Int?
    var anchor: CGPoint
    var mode: Mode
    /// What was selected before the click, so another choice starts from there.
    var before: [EntityRef]
    var selectionBefore: Selection?
    /// The drawing and the view as they were at the click: once either has changed the list is stale.
    var generation: Int
    var eye: SIMD3<Double>
    var forward: SIMD3<Double>

    var box: PickChoiceBox { PickChoiceBox(labels: labels, more: more, current: current, hover: hover, anchor: anchor) }
}

extension ModelSCNView {
    /// The list, while the drawing and the view are as they were when it was offered.
    var pickList: PickList3D? {
        guard let c = offeredPickList, c.generation == document?.projectGeneration,
              simd_distance(c.eye, cam.eye) < 1e-6, simd_distance(c.forward, cam.forward) < 1e-9 else { return nil }
        return c
    }

    private func label(_ s: Selection, _ doc: ProjectDocument) -> String {
        if let r = EntityRef(s) { return CommandSupport.shortLabel(r, doc) }
        let text = describe(s, in: doc)
        return text.isEmpty ? "Object" : text
    }

    func offerPickList(_ found: [PickHit], at p: CGPoint, mode: PickList3D.Mode, before: [EntityRef], selectionBefore: Selection?) {
        let had = offeredPickList != nil
        guard let doc = document, doc.engine.selectionCycling, found.count > 1 else {
            offeredPickList = nil
            if had { applyHighlights(); regionOverlay.needsDisplay = true }
            return
        }
        let shown = Array(found.prefix(8))
        offeredPickList = PickList3D(targets: shown.map(\.target), labels: shown.map { label($0.target, doc) }, more: found.count - shown.count, anchor: p, mode: mode,
                                     before: before, selectionBefore: selectionBefore, generation: doc.projectGeneration, eye: cam.eye, forward: cam.forward)
        regionOverlay.needsDisplay = true
    }

    func closePickList() {
        guard offeredPickList != nil else { return }
        let lit = offeredPickList?.hover != nil
        offeredPickList = nil
        if lit { applyHighlights() }
        regionOverlay.needsDisplay = true
    }

    /// The object a row of the list is pointing at, lit as the selected ones are.
    var pickListLit: Selection? { pickList.flatMap { c in c.hover.flatMap { c.targets.indices.contains($0) ? c.targets[$0] : nil } } }

    /// Has the click that offered the list take row `i` instead.
    func takePickListRow(_ i: Int, close: Bool) {
        guard var c = pickList, c.targets.indices.contains(i), let doc = document else { return }
        let vs = doc.viewState, target = c.targets[i]
        switch c.mode {
        case .replace:
            if let r = EntityRef(target) { vs.selectedRefs = [r] } else { vs.selectedRefs = []; vs.selection = target }
        case .toggle:
            if let r = EntityRef(target) {
                var refs = c.before
                if refs.contains(r) { refs.removeAll { $0 == r } } else { refs.append(r) }
                vs.selectedRefs = refs
            } else { vs.selectedRefs = []; vs.selection = target }
        case .command(let remove, let world):
            guard let r = EntityRef(target) else { return }
            doc.engine.pendingSelection = c.before
            doc.engine.clickObject(r, at: world, shift: remove)
        }
        if case .command = c.mode {} else { vs.log(EntityRef(target).map { CommandSupport.describe($0, doc) } ?? describe(target, in: doc)) }
        c.current = i
        if close { c.hover = nil }
        offeredPickList = close ? nil : c
        applyHighlights()
        regionOverlay.needsDisplay = true
    }

    /// A press while the list is up: on a row it takes that object (true: the press is used up); anywhere
    /// else the list goes and the press is a click like any other.
    func pickListClick(at p: CGPoint) -> Bool {
        guard let c = pickList else { offeredPickList = nil; return false }
        if let i = c.box.layout(in: bounds).rows.firstIndex(where: { $0.contains(p) }) { takePickListRow(i, close: true); return true }
        closePickList()
        return false
    }

    /// The row under the mouse lights its object; the list goes when the mouse has left it and the click.
    func pickListHover(at p: CGPoint) {
        guard let c = pickList else { if offeredPickList != nil { closePickList() }; return }
        let (box, rows) = c.box.layout(in: bounds)
        let row = rows.firstIndex { $0.contains(p) }
        if row != c.hover { offeredPickList?.hover = row; applyHighlights(); regionOverlay.needsDisplay = true }
        if !box.insetBy(dx: -70, dy: -70).contains(p), hypot(p.x - c.anchor.x, p.y - c.anchor.y) > 70 { closePickList() }
    }

    /// Tab steps to the next object under the click, Escape puts the list away and nothing else (true:
    /// the key is used up); any other key puts it away and does what it does.
    func pickListKey(_ event: NSEvent) -> Bool {
        guard let c = pickList else { return false }
        if event.keyCode == 48 { takePickListRow((c.current + (event.modifierFlags.contains(.shift) ? c.targets.count - 1 : 1)) % c.targets.count, close: false); return true }
        closePickList()
        return event.keyCode == 53
    }

    func drawPickList(_ ctx: CGContext) {
        guard let c = pickList else { return }
        c.box.draw(ctx, in: bounds)
    }

    /// For scripts: the list as it stands, and row `i` (from 0) taken as a click on it would be, or only pointed at.
    var pickListSummary: String { pickList.map { $0.box.summary(in: bounds) } ?? "no list" }
    func scriptedChoose(_ i: Int, hoverOnly: Bool) {
        guard pickList != nil else { return }
        if hoverOnly { offeredPickList?.hover = i; applyHighlights(); regionOverlay.needsDisplay = true } else { takePickListRow(i, close: true) }
    }
    func scriptedKey(_ code: UInt16, shift: Bool = false) {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, characters: code == 48 ? "\t" : "\u{1b}", charactersIgnoringModifiers: code == 48 ? "\t" : "\u{1b}", isARepeat: false, keyCode: code) else { return }
        keyDown(with: e)
    }
}
