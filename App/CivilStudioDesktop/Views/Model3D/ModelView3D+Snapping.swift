import SceneKit
import simd
import CivilCore

// Object snaps and measuring in the 3D view. While a command asks for a point, the cursor snaps to the
// ends, middles and nodes of what is drawn (the running OSNAP modes, as in the plan view), in space: the
// point a click gives carries its elevation, so DIST and Measure report the true distance, the rise and the
// slope between two picks.

/// A place an object snap can land, built with the scene.
struct SnapCandidate3D {
    enum Mode: UInt8 { case endpoint, midpoint, center, node, quadrant, intersection }
    var scene: SIMD3<Float>
    var world: Point3D
    var mode: Mode
    var label: String
    /// Later in line when several are as near the cursor (a share of the aperture).
    var weight: Float

    var osnap: OsnapMode {
        switch mode {
        case .endpoint: return .endpoint
        case .midpoint: return .midpoint
        case .center: return .center
        case .node: return .node
        case .quadrant: return .quadrant
        case .intersection: return .intersection
        }
    }
}

/// A circle of a round part (the rim of a barrel, the face of a nozzle): what the Nearest snap slides
/// round. The points `centre + cos t · u + sin t · v`, in scene coordinates.
struct SnapCircle3D {
    var centre: SIMD3<Double>
    var u: SIMD3<Double>
    var v: SIMD3<Double>
    var label: String
    func point(at t: Double) -> SIMD3<Double> { centre + u * cos(t) + v * sin(t) }
}

/// An edge of a solid (the rim of a slab, the top of a curb, the side of a catch basin): what the Nearest
/// snap slides along.
struct SnapEdge3D {
    var a: SIMD3<Double>
    var b: SIMD3<Double>
    var label: String
}

/// The point the next click gives: an object snap (with its mode) or the spot of the object under the cursor.
struct Snap3D {
    var world: Point3D
    var scene: SIMD3<Double>
    var mode: OsnapMode?
    var label: String
    /// A spot in empty space, at the level the view looks at: it is not the height of anything.
    var inSpace = false
}

extension ModelSCNView {
    /// Snap aperture in view points (AutoCAD's APERTURE).
    static let snapAperture = 10.0

    /// A command is waiting for a point, a distance or an angle.
    var wantsPoint: Bool {
        guard let pr = document?.engine.currentPrompt else { return false }
        switch pr.kind {
        case .point, .distance, .angle: return true
        default: return false
        }
    }

    /// The object snap within the aperture of a view point, by the running snap modes (or the one-shot
    /// override). An opaque surface under the cursor hides the snaps behind it; the ground drawn
    /// see-through over pipes hides nothing, and neither do pipes and structures.
    func objectSnap(at p: CGPoint, under hit: PickHit?) -> Snap3D? {
        guard let eng = document?.engine else { return nil }
        var modes: Set<OsnapMode>
        var tol = Self.snapAperture
        if let o = eng.snapOverride { modes = [o]; tol = 18 } else {
            guard eng.osnapEnabled, !eng.osnapSuppressedOnce else { return nil }
            modes = eng.osnapModes
        }
        var allowed = [Bool](repeating: false, count: 6)
        allowed[Int(SnapCandidate3D.Mode.endpoint.rawValue)] = modes.contains(.endpoint)
        allowed[Int(SnapCandidate3D.Mode.midpoint.rawValue)] = modes.contains(.midpoint)
        allowed[Int(SnapCandidate3D.Mode.center.rawValue)] = modes.contains(.center)
        allowed[Int(SnapCandidate3D.Mode.node.rawValue)] = modes.contains(.node)
        allowed[Int(SnapCandidate3D.Mode.quadrant.rawValue)] = modes.contains(.quadrant)
        allowed[Int(SnapCandidate3D.Mode.intersection.rawValue)] = modes.contains(.intersection)
        let proj = projector, px = Double(p.x), py = Double(p.y)
        var limit = Double.infinity
        // Pipes and structures hide nothing: the inverts and pipe ends worth snapping to are inside them.
        if let h = hit, h.kind == .surface, !h.translucent {
            let depth = cam.depth(of: h.point)
            // A parallel view's depths run from a plane well behind the model, so a share of the depth is
            // no measure of nearness there: a few apertures' worth instead, which a surface seen on the
            // slant needs.
            limit = isOrthographic ? depth + 6 * tol * parallelUnitsPerPoint : depth * 1.01 + 2 * tol * unitsPerPoint(atDepth: depth)
        }
        var best: (score: Double, depth: Double, index: Int)?
        for (i, c) in snapCandidates.enumerated() where allowed[Int(c.mode.rawValue)] {
            guard let q = proj.project(SIMD3<Double>(Double(c.scene.x), Double(c.scene.y), Double(c.scene.z))), q.depth <= limit else { continue }
            let dx = q.x - px, dy = q.y - py
            guard abs(dx) <= tol, abs(dy) <= tol else { continue }
            let d = (dx * dx + dy * dy).squareRoot()
            guard d <= tol else { continue }
            let score = d + Double(c.weight) * tol
            if best == nil || score < best!.score - 1e-6 || (abs(score - best!.score) <= 1e-6 && q.depth < best!.depth) { best = (score, q.depth, i) }
        }
        if let b = best {
            let c = snapCandidates[b.index]
            return Snap3D(world: c.world, scene: SIMD3(Double(c.scene.x), Double(c.scene.y), Double(c.scene.z)), mode: c.osnap, label: c.label)
        }
        // Nearest: the spot on the line under the cursor, else on the edge of a solid within the aperture.
        if modes.contains(.nearest) {
            if let h = hit, h.kind == .line { return Snap3D(world: unmap(h.point), scene: h.point, mode: .nearest, label: "Nearest") }
            if let e = nearestEdge(at: p, within: tol, nearerThan: limit) { return Snap3D(world: unmap(e.point), scene: e.point, mode: .nearest, label: "Nearest, " + e.label.prefix(1).lowercased() + e.label.dropFirst()) }
        }
        return nil
    }

    /// The spot on an edge of a solid that shows closest to a view point, within `tol` view points of it.
    /// Of two edges as close, the one nearer the eye.
    func nearestEdge(at p: CGPoint, within tol: Double, nearerThan limit: Double = .infinity) -> (point: SIMD3<Double>, label: String)? {
        let proj = projector, px = Double(p.x), py = Double(p.y)
        let near = max(Double(cameraNode.camera?.zNear ?? 1e-3), 1e-9)
        var best: (off: Double, depth: Double, point: SIMD3<Double>, label: String)?
        func offer(_ off: Double, _ at: SIMD3<Double>, _ label: String) {
            let depth = cam.depth(of: at)
            guard depth <= limit else { return }
            if best == nil || off < best!.off - 0.5 || (abs(off - best!.off) <= 0.5 && depth < best!.depth) { best = (off, depth, at, label) }
        }
        // Circles: walked round in steps, the closest step then narrowed to the spot on the circle itself.
        let steps = 48
        for c in snapCircles {
            guard let q0 = proj.project(c.centre, near: near) else { continue }
            // Not worth walking a circle whose whole extent is nowhere near the cursor.
            let reach = (simd_length(c.u) + simd_length(c.v)) * (proj.parallel ? proj.k : proj.k / q0.depth)
            guard abs(q0.x - px) <= reach + tol, abs(q0.y - py) <= reach + tol else { continue }
            var closest: (off: Double, t: Double)?
            var last: (x: Double, y: Double, depth: Double)? = proj.project(c.point(at: 0), near: near)
            for i in 1...steps {
                let t1 = Double(i) * 2 * .pi / Double(steps)
                let here = proj.project(c.point(at: t1), near: near)
                defer { last = here }
                guard let a = last, let b = here else { continue }
                let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
                let s = len2 > 1e-9 ? max(0, min(1, ((px - a.x) * dx + (py - a.y) * dy) / len2)) : 0
                let off = hypot(a.x + dx * s - px, a.y + dy * s - py)
                if off <= tol, closest == nil || off < closest!.off { closest = (off, t1 - (1 - s) * 2 * .pi / Double(steps)) }
            }
            if let hit = closest { offer(hit.off, c.point(at: hit.t), c.label) }
        }
        for e in snapEdges {
            var u = e.a, w = e.b
            let da = cam.depth(of: u), db = cam.depth(of: w)
            guard da > near || db > near else { continue }
            // An edge that runs behind the eye is cut at the near plane first.
            if da <= near { u = e.a + (e.b - e.a) * ((near * 1.0001 - da) / (db - da)) } else if db <= near { w = e.a + (e.b - e.a) * ((near * 1.0001 - da) / (db - da)) }
            guard let qa = proj.project(u, near: near * 0.5), let qb = proj.project(w, near: near * 0.5) else { continue }
            guard min(qa.x, qb.x) - tol <= px, max(qa.x, qb.x) + tol >= px, min(qa.y, qb.y) - tol <= py, max(qa.y, qb.y) + tol >= py else { continue }
            let dx = qb.x - qa.x, dy = qb.y - qa.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 1e-9 ? max(0, min(1, ((px - qa.x) * dx + (py - qa.y) * dy) / len2)) : 0
            let off = hypot(qa.x + dx * t - px, qa.y + dy * t - py)
            guard off <= tol else { continue }
            offer(off, u + (w - u) * proj.along(t, qa.depth, qb.depth), e.label)
        }
        return best.map { ($0.point, $0.label) }
    }

    /// The point a click at `p` gives a command: an object snap when one is within the aperture, else the
    /// spot of the object under the cursor, else a point of a cloud, else where the view ray meets the level
    /// plane through what is being looked at.
    func pointForPrompt(at p: CGPoint) -> Snap3D? {
        let hit = pickDetail(at: p)
        if let s = objectSnap(at: p, under: hit) { return s }
        if let h = hit, h.kind != .cloud {
            let label: String
            switch h.kind {
            case .solid:
                if case .structure = h.target { label = "On structure" } else if case .pipe = h.target { label = "On pipe" } else if case .hardscape = h.target { label = "On hardscape" } else { label = "On object" }
            case .surface: label = "On surface"
            case .line: label = "On line"
            case .point: label = "Point"
            case .cloud: label = "Cloud"
            }
            return Snap3D(world: unmap(h.point), scene: h.point, mode: nil, label: label)
        }
        if let doc = document {
            let hidden = doc.hiddenRefs
            var best: (SIMD3<Double>, Double)?
            for (c, _) in doc.pointClouds.visible() where !hidden.contains(.pointCloud(c.id)) {
                if let q = cloudPoint(under: p, cloud: c) { let d = range(of: q); if best == nil || d < best!.1 { best = (q, d) } }
            }
            if let b = best { return Snap3D(world: unmap(b.0), scene: b.0, mode: doc.engine.osnapEnabled && doc.engine.osnapModes.contains(.node) ? .node : nil, label: "Cloud point") }
        }
        if let g = groundPoint(at: p) { return Snap3D(world: unmap(g), scene: g, mode: nil, label: "Level plane", inSpace: true) }
        return nil
    }

    /// Follows the cursor while a command wants a point: finds the snap and shows it.
    func hover(at p: CGPoint) {
        guard wantsPoint else { clearHover(); return }
        hoverSnap = pointForPrompt(at: p)
        if let w = hoverSnap?.world { document?.viewState.cursorWorld = w.plan }
        regionOverlay.needsDisplay = true
    }

    func clearHover() {
        guard hoverSnap != nil else { return }
        hoverSnap = nil
        regionOverlay.needsDisplay = true
    }

    /// The last point given to the running command, in space, when it came from this view: where the rubber
    /// band starts.
    var promptBase: Point3D? {
        guard let eng = document?.engine, let b = eng.currentBase, let z = eng.lastPointElevation, let l = eng.lastPoint, l.distance(to: b) < 1e-9 else { return nil }
        return Point3D(x: b.x, y: b.y, z: z)
    }

    // MARK: Overlay drawing

    /// Everything drawn over the scene that follows the camera: finished measurements, the rubber band from
    /// the last point to the cursor with its running distance, the snap marker, and the orbit pivot.
    func drawOverlay(_ ctx: CGContext) {
        guard let doc = document else { return }
        let ex = doc.viewState.exaggeration3D
        let unit = doc.project.linearUnit.abbreviation
        let proj = projector
        let near = max(Double(cameraNode.camera?.zNear ?? 1e-3), 1e-9)
        func view(_ w: Point3D) -> CGPoint? { proj.project(vec(map(w, exaggeration: ex)), near: near).map { CGPoint(x: $0.x, y: $0.y) } }
        let yellow = NSColor(calibratedRed: 0.98, green: 0.82, blue: 0.2, alpha: 1)

        /// A leg between two points in space, cut at the eye's near plane when one end is behind it.
        func leg(_ a: Point3D, _ b: Point3D) -> (CGPoint, CGPoint)? {
            var u = vec(map(a, exaggeration: ex)), w = vec(map(b, exaggeration: ex))
            let da = cam.depth(of: u), db = cam.depth(of: w)
            guard da > near || db > near else { return nil }
            if da <= near { u = u + (w - u) * ((near * 1.001 - da) / (db - da)) } else if db <= near { w = u + (w - u) * ((near * 1.001 - da) / (db - da)) }
            guard let p = proj.project(u, near: near * 0.5), let q = proj.project(w, near: near * 0.5) else { return nil }
            return (CGPoint(x: p.x, y: p.y), CGPoint(x: q.x, y: q.y))
        }
        /// The middle of the part of a leg that is in the view, where its label goes; nil when none of it is.
        func visibleMiddle(_ a: CGPoint, _ b: CGPoint) -> CGPoint? {
            let r = bounds.insetBy(dx: 4, dy: 4)
            var t0: CGFloat = 0, t1: CGFloat = 1
            let dx = b.x - a.x, dy = b.y - a.y
            for (p, q) in [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)] {
                if abs(p) < 1e-12 { if q < 0 { return nil } else { continue } }
                let t = q / p
                if p < 0 { if t > t1 { return nil }; t0 = max(t0, t) } else { if t < t0 { return nil }; t1 = min(t1, t) }
            }
            let m = (t0 + t1) / 2
            return CGPoint(x: a.x + dx * m, y: a.y + dy * m)
        }
        func inView(_ p: CGPoint) -> Bool { bounds.insetBy(dx: -8, dy: -8).contains(p) }
        func stroke(_ a: CGPoint, _ b: CGPoint, dashed: Bool) {
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor); ctx.setLineWidth(3.5)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            ctx.setStrokeColor(yellow.cgColor); ctx.setLineWidth(1.5)
            if dashed { ctx.setLineDash(phase: 0, lengths: [6, 4]) }
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        func dot(_ p: CGPoint) {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor); ctx.fillEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
            ctx.setFillColor(yellow.cgColor); ctx.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
        }
        /// A leg's label: above the middle of what shows of it, or beside it when the leg runs up the view.
        func legLabel(_ text: String, _ a: CGPoint, _ b: CGPoint) {
            guard let m = visibleMiddle(a, b) else { return }
            if abs(b.x - a.x) < abs(b.y - a.y) * 0.6 {
                let half = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)]).size().width / 2
                pill(text, at: CGPoint(x: m.x - half - 16, y: m.y))
            } else { pill(text, at: CGPoint(x: m.x, y: m.y + 14)) }
        }
        func pill(_ text: String, at p: CGPoint, color: NSColor = .white) {
            let s = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: color])
            let size = s.size()
            var r = CGRect(x: p.x - size.width / 2 - 6, y: p.y - size.height / 2 - 2.5, width: size.width + 12, height: size.height + 5)
            // Kept inside the view.
            r.origin.x = max(2, min(bounds.width - r.width - 2, r.origin.x)); r.origin.y = max(2, min(bounds.height - r.height - 2, r.origin.y))
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)); ctx.fillPath()
            s.draw(at: CGPoint(x: r.minX + 6, y: r.minY + 2.5))
        }

        // Finished (and running) measurements.
        let chain = doc.viewState.measure3D
        if chain.count >= 2 {
            for (a, b) in zip(chain, chain.dropFirst()) {
                guard let (p, q) = leg(a, b) else { continue }
                stroke(p, q, dashed: false)
                legLabel(Measure3D(from: a, to: b).label(unit: unit), p, q)
            }
            for w in chain { if let p = view(w) { dot(p) } }
            if chain.count > 2 {
                // The total sits by the last point, or in the corner when that is out of the view.
                let text = String(format: "Total %.3f %@", Measure3D.total(chain), unit)
                if let p = view(chain[chain.count - 1]), inView(p) { pill(text, at: CGPoint(x: p.x, y: p.y + 18), color: yellow) } else { pill(text, at: CGPoint(x: bounds.width, y: 0), color: yellow) }
            }
        } else if let w = chain.first, let p = view(w) { dot(p) }

        // The crop boxes that are not being edited: thin, there to be clicked.
        for (crop, box) in doc.commands.idleCropBoxes {
            ctx.setLineDash(phase: 0, lengths: crop.inverted ? [7, 4] : [])
            ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(crop.isEnabled ? 0.9 : 0.4).cgColor); ctx.setLineWidth(1.25)
            for (a, b) in Self.cropEdges(box) { if let (p, q) = leg(a, b) { ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath() } }
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // The crop box being edited: its twelve edges and its grips (a side each way, top, bottom, move, turn).
        if let (crop, box) = doc.commands.editedCropBox {
            let orange = NSColor.systemOrange
            let c = box.corners
            let low = c.map { Point3D(x: $0.x, y: $0.y, z: box.bottom) }, high = c.map { Point3D(x: $0.x, y: $0.y, z: box.top) }
            ctx.setLineDash(phase: 0, lengths: crop.inverted ? [7, 4] : [])
            ctx.setStrokeColor(orange.cgColor); ctx.setLineWidth(1.5)
            for i in 0..<4 {
                for (a, b) in [(low[i], low[(i + 1) % 4]), (high[i], high[(i + 1) % 4]), (low[i], high[i])] {
                    if let (p, q) = leg(a, b) { ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath() }
                }
            }
            ctx.setLineDash(phase: 0, lengths: [])
            let arm = cropTurnArm(box)
            if let (p, q) = leg(box.position(of: .side(0)), box.position(of: .rotate, arm: arm)) { ctx.setLineWidth(1); ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath() }
            for h in Self.cropHandles {
                guard let v = view(box.position(of: h, arm: arm)), inView(v) else { continue }
                let r = CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)
                ctx.setFillColor((cropGrip == h ? NSColor.systemRed : (h == .move || h == .rotate ? NSColor.white : orange)).cgColor)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor); ctx.setLineWidth(1)
                if h == .rotate { ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r) } else { ctx.fill(r); ctx.stroke(r) }
            }
            if cropGrip != nil, let v = view(Point3D(x: box.center.x, y: box.center.y, z: box.top)) {
                pill(String(format: "%.2f × %.2f × %.2f %@   %.1f°", box.length, box.width, box.height, unit, box.rotation * 180 / .pi), at: CGPoint(x: v.x, y: v.y + 22), color: yellow)
            }
        }

        // Register by Points: each cloud point picked, numbered, with a line to where it is to go.
        for (i, pair) in doc.viewState.registrationPairs.enumerated() {
            if let to = pair.to, let (p, q) = leg(pair.from, to) { stroke(p, q, dashed: true); dot(q) }
            if let p = view(pair.from), inView(p) { dot(p); pill("\(i + 1)", at: CGPoint(x: p.x + 12, y: p.y + 12), color: yellow) }
        }

        // The rubber band from the last point given, with the distance so far.
        if wantsPoint, let base = promptBase, let s = hoverSnap, let (p, q) = leg(base, s.world) {
            stroke(p, q, dashed: true)
            dot(p)
            legLabel(Measure3D(from: base, to: s.world).label(unit: unit), p, q)
        }

        // The snap marker, with AutoCAD's AutoSnap glyphs, and what it is at what elevation.
        if wantsPoint, let s = hoverSnap, let v = proj.project(s.scene, near: near).map({ CGPoint(x: $0.x, y: $0.y) }), inView(v) {
            let r: CGFloat = 6.5
            func glyph() {
                switch s.mode {
                case .endpoint?: ctx.stroke(CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
                case .midpoint?: ctx.move(to: CGPoint(x: v.x, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.closePath(); ctx.strokePath()
                case .center?: ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
                case .node?:
                    ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
                    ctx.move(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.strokePath()
                case .quadrant?: ctx.move(to: CGPoint(x: v.x, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y)); ctx.closePath(); ctx.strokePath()
                case .intersection?: ctx.move(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.strokePath()
                case .nearest?: ctx.move(to: CGPoint(x: v.x - r, y: v.y + r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x - r, y: v.y - r)); ctx.addLine(to: CGPoint(x: v.x + r, y: v.y + r)); ctx.closePath(); ctx.strokePath()
                default:
                    // Not a snap: a small cross on the object.
                    ctx.move(to: CGPoint(x: v.x - 4, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 4, y: v.y)); ctx.move(to: CGPoint(x: v.x, y: v.y - 4)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 4)); ctx.strokePath()
                }
            }
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(3.5); glyph()
            ctx.setStrokeColor(yellow.cgColor); ctx.setLineWidth(1.6); glyph()
            let text = String(format: "%@   Z %.3f", s.label, s.world.z)
            let half = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)]).size().width / 2
            pill(text, at: CGPoint(x: v.x + 18 + half, y: v.y - 18), color: s.mode == nil ? .white : yellow)
        }

        // What an orbit is turning about.
        if let pivot = orbitPivot, let v = viewPoint(of: pivot) {
            ctx.setLineDash(phase: 0, lengths: [])
            for (color, width) in [(NSColor.black.withAlphaComponent(0.55), CGFloat(3.5)), (NSColor.systemOrange, CGFloat(1.5))] {
                ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(width)
                ctx.strokeEllipse(in: CGRect(x: v.x - 7, y: v.y - 7, width: 14, height: 14))
                ctx.move(to: CGPoint(x: v.x - 11, y: v.y)); ctx.addLine(to: CGPoint(x: v.x - 3, y: v.y)); ctx.move(to: CGPoint(x: v.x + 3, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 11, y: v.y))
                ctx.move(to: CGPoint(x: v.x, y: v.y - 11)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - 3)); ctx.move(to: CGPoint(x: v.x, y: v.y + 3)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 11))
                ctx.strokePath()
            }
        }
    }
}

// MARK: Crop box grips

extension ModelSCNView {
    /// The crop box's grips in the 3D view: one on each side, on its top and its bottom, its middle, and the turn grip.
    static let cropHandles: [CropBox.Handle] = [.side(0), .side(1), .side(2), .side(3), .top, .bottom, .move, .rotate]

    /// How far off its side the turn grip stands: a share of the box, so it is clear of it at any zoom.
    func cropTurnArm(_ box: CropBox) -> Double { max(box.length, box.width) * 0.12 }

    /// What of the crop box and its draft the clouds are drawn with.
    static func cropBoxState(_ vs: ViewState) -> Int {
        var h = Hasher()
        h.combine(vs.activeCropBox); h.combine(vs.cropBoxDraft)
        return h.finalize()
    }

    /// The clouds redrawn with the box as it is under the cursor, without building the scene again.
    func refreshCropBoxIfNeeded() {
        guard let doc = document else { return }
        let state = Self.cropBoxState(doc.viewState)
        guard state != cropBoxHash else { return }
        cropBoxHash = state
        let project = doc.project
        cloudLock.lock()
        for i in cloudSpecs.indices { if let c = project.pointCloud(id: cloudSpecs[i].cloud.id) { cloudSpecs[i].cloud = doc.commands.shown(project.displayed(c)) } }
        cloudLock.unlock()
        needsDisplay = true
        regionOverlay.needsDisplay = true
    }

    /// The twelve edges of a crop box.
    static func cropEdges(_ box: CropBox) -> [(Point3D, Point3D)] {
        let c = box.corners
        let low = c.map { Point3D(x: $0.x, y: $0.y, z: box.bottom) }, high = c.map { Point3D(x: $0.x, y: $0.y, z: box.top) }
        var out: [(Point3D, Point3D)] = []
        for i in 0..<4 {
            let j = (i + 1) % 4
            out.append((low[i], low[j])); out.append((high[i], high[j])); out.append((low[i], high[i]))
        }
        return out
    }

    /// The idle crop box with an edge under a view point: of several, the one whose edge is nearest the cursor.
    func cropBoxEdge(at p: CGPoint) -> UUID? {
        guard let doc = document else { return nil }
        let ex = doc.viewState.exaggeration3D, proj = projector
        var best: (UUID, Double)?
        for (crop, box) in doc.commands.idleCropBoxes {
            for (a, b) in Self.cropEdges(box) {
                guard let u = proj.project(vec(map(a, exaggeration: ex))), let v = proj.project(vec(map(b, exaggeration: ex))) else { continue }
                let dx = v.x - u.x, dy = v.y - u.y, l2 = dx * dx + dy * dy
                let t = l2 > 1e-12 ? max(0, min(1, ((Double(p.x) - u.x) * dx + (Double(p.y) - u.y) * dy) / l2)) : 0
                let d = hypot(Double(p.x) - (u.x + dx * t), Double(p.y) - (u.y + dy * t))
                if d <= 5, best == nil || d < best!.1 { best = (crop.id, d) }
            }
        }
        return best?.0
    }

    /// The same as a click on a crop box's edge, for the headless script: the n-th idle box, clicked on the middle of a top edge.
    func scriptedCropPick(_ n: Int) -> String {
        guard let doc = document else { return "no document" }
        let idle = doc.commands.idleCropBoxes
        guard n >= 0, n < idle.count else { return "no such crop box (\(idle.count) to pick)" }
        let box = idle[n].box, c = box.corners
        for i in 0..<4 {
            let m = c[i].interpolated(to: c[(i + 1) % 4], t: 0.5)
            guard let v = viewPoint(of: vec(map(Point3D(x: m.x, y: m.y, z: box.top), exaggeration: doc.viewState.exaggeration3D))), bounds.contains(v) else { continue }
            _ = click(at: v, shift: false)
            return doc.commands.editedCropBox.map { "\($0.crop.name) selected" } ?? "nothing picked"
        }
        return "the box is out of view"
    }

    func cropHandle(at p: CGPoint) -> CropBox.Handle? {
        guard let doc = document, let (_, box) = doc.commands.editedCropBox else { return nil }
        let ex = doc.viewState.exaggeration3D, proj = projector, arm = cropTurnArm(box)
        var best: (CropBox.Handle, Double, Double)?
        for h in Self.cropHandles {
            guard let q = proj.project(vec(map(box.position(of: h, arm: arm), exaggeration: ex))) else { continue }
            let d = hypot(q.x - Double(p.x), q.y - Double(p.y))
            // Of two grips under the cursor, the one nearer the eye.
            if d <= 8, best == nil || q.depth < best!.2 { best = (h, d, q.depth) }
        }
        return best?.0
    }

    /// The line of sight through a view point, in the drawing's coordinates (the scene's heights are exaggerated).
    private func drawingRay(at p: CGPoint) -> (origin: Point3D, direction: Vector3D) {
        let r = ray(at: p)
        let a = unmap(r.origin), b = unmap(r.point(at: 1))
        return (a, (b - a).normalized)
    }

    /// A grip of the crop box dragged to a place in the view. A side, the top or the bottom slides along its
    /// own direction to where that line comes closest to the line of sight; the middle and the turn grip
    /// follow the cursor over the level plane through the box's middle.
    func dragCropBox(_ h: CropBox.Handle, at p: CGPoint) {
        guard let doc = document, let stored = doc.project.cropBox(id: doc.viewState.activeCropBox)?.box else { return }
        let sight = drawingRay(at: p)
        let o = sight.origin, d = sight.direction
        var target: Point3D?
        switch h {
        case .move, .rotate:
            guard abs(d.dz) > 1e-9 else { return }
            let t = (stored.center.z - o.z) / d.dz
            guard t > 0 else { return }
            target = o + d * t
        case .side, .top, .bottom:
            let start = stored.position(of: h)
            let n: Vector3D
            switch h {
            case .side(let i):
                let ax = stored.axisX, ay = stored.axisY
                n = [Vector3D(dx: ax.dx, dy: ax.dy, dz: 0), Vector3D(dx: ay.dx, dy: ay.dy, dz: 0), Vector3D(dx: -ax.dx, dy: -ax.dy, dz: 0), Vector3D(dx: -ay.dx, dy: -ay.dy, dz: 0)][((i % 4) + 4) % 4]
            default: n = Vector3D(dx: 0, dy: 0, dz: 1)
            }
            // The point of the line start + n·s nearest the line of sight o + d·t.
            let w = start - o
            let nd = n.dot(d), denom = 1 - nd * nd
            guard denom > 1e-6 else { return }   // looking straight along the way it slides: no telling how far
            let s = (w.dot(d) * nd - w.dot(n)) / denom
            target = start + n * s
        case .corner:
            return
        }
        guard let to = target else { return }
        let reach = max(stored.length, stored.width, stored.height)
        doc.viewState.cropBoxDraft = stored.dragging(h, to: to, minimum: reach * 1e-3)
        refreshCropBoxIfNeeded()
        regionOverlay.needsDisplay = true
    }

    /// The same as a drag with the mouse, for the headless script: a grip taken `dx`, `dy` view points from
    /// where it shows, and let go. Says where it was and what the box is after.
    func scriptedCropDrag(_ h: CropBox.Handle, dx: CGFloat, dy: CGFloat) -> String {
        guard let doc = document, let (_, box) = doc.commands.editedCropBox, let v = viewPoint(of: vec(map(box.position(of: h, arm: cropTurnArm(box)), exaggeration: doc.viewState.exaggeration3D))) else { return "no crop box in view" }
        let found = cropHandle(at: v)
        dragCropBox(h, at: CGPoint(x: v.x + dx, y: v.y + dy))
        if let b = doc.viewState.cropBoxDraft { doc.commands.commitCropBox(b) }
        guard let now = doc.commands.editedCropBox?.box else { return "no crop box" }
        return String(format: "grip at %.0f,%.0f (%@ under the cursor) → box %.3f × %.3f × %.3f, middle %.3f,%.3f,%.3f, bottom %.3f, top %.3f, turn %.2f°", v.x, v.y, found == h ? "that grip" : "another",
                      now.length, now.width, now.height, now.center.x, now.center.y, now.center.z, now.bottom, now.top, now.rotation * 180 / .pi)
    }
}

/// What is drawn over the 3D scene: the window or polygon of a region prompt (orange, like the plan
/// view's), and the 3D view's own snap marker, rubber band, measurements and orbit pivot. Clicks pass
/// through to the view.
final class ModelOverlayView: NSView {
    weak var model: ModelSCNView?
    var rect: CGRect? { didSet { needsDisplay = true } }
    var points: [CGPoint] = [] { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemOrange.cgColor); ctx.setFillColor(NSColor.systemOrange.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        if let r = rect { ctx.fill(r); ctx.stroke(r) }
        if points.count >= 2 {
            ctx.move(to: points[0]); for q in points.dropFirst() { ctx.addLine(to: q) }
            if points.count > 2 { ctx.closePath() }
            ctx.strokePath()
        } else if let p = points.first { ctx.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)) }
        ctx.restoreGState()
        model?.drawOverlay(ctx)
        model?.drawPickList(ctx)
    }
}
