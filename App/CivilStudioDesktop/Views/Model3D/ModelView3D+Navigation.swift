import SceneKit
import simd
import CivilCore

// How the 3D view moves. Every move is about a point of the model found under the cursor at that moment:
// a zoom dollies toward it, a pan holds it under the cursor, an orbit turns about it. Nothing is kept from
// one move to the next but how deep the last such point was, which is what a move over empty space goes by.

/// A point of the model a move works about, and what it is ("object", "cloud point", "nearby", "open").
struct Anchor {
    var point: SIMD3<Double>
    var what: String
}

/// Scene points to view points (origin bottom-left) by plain arithmetic, for the thousands of vertices a
/// pick or a snap looks through.
struct ViewProjector {
    var eye: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>, forward: SIMD3<Double>
    /// View points per unit of slope from the view direction.
    var k: Double
    var cx: Double, cy: Double

    @inline(__always) func project(_ p: SIMD3<Double>, near: Double = 1e-9) -> (x: Double, y: Double, depth: Double)? {
        let v = p - eye
        let d = simd_dot(v, forward)
        guard d > near else { return nil }
        return (cx + simd_dot(v, right) / d * k, cy + simd_dot(v, up) / d * k, d)
    }
}

@inline(__always) func vec(_ v: SCNVector3) -> SIMD3<Double> { SIMD3(Double(v.x), Double(v.y), Double(v.z)) }
@inline(__always) func scn(_ v: SIMD3<Double>) -> SCNVector3 { SCNVector3(CGFloat(v.x), CGFloat(v.y), CGFloat(v.z)) }

extension ModelSCNView {
    // MARK: View geometry

    var tanHalfFov: Double { tan(Double(cameraNode.camera?.fieldOfView ?? 50) * .pi / 360) }
    var viewAspect: Double { bounds.height > 0 ? Double(bounds.width / bounds.height) : 1 }

    /// The direction from the eye through a view point (points, origin bottom-left).
    func rayDirection(at p: CGPoint) -> SIMD3<Double> {
        let w = max(Double(bounds.width), 1), h = max(Double(bounds.height), 1)
        return cam.direction(x: 2 * Double(p.x) / w - 1, y: 2 * Double(p.y) / h - 1, tanHalfFov: tanHalfFov, aspect: viewAspect)
    }

    var projector: ViewProjector {
        ViewProjector(eye: cam.eye, right: cam.right, up: cam.up, forward: cam.forward, k: Double(bounds.height) / (2 * tanHalfFov), cx: Double(bounds.width) / 2, cy: Double(bounds.height) / 2)
    }

    /// Where a scene point shows in the view; nil behind the eye.
    func viewPoint(of p: SIMD3<Double>) -> CGPoint? {
        projector.project(p, near: 1e-9).map { CGPoint(x: $0.x, y: $0.y) }
    }

    /// What a ray from the eye hits, nearest first: solids, surfaces and the cloud boxes (lines and points
    /// are not triangles; the pick registry finds those). Cast from the eye itself, so something nearer
    /// than the near clip plane still counts.
    func rayHits(_ dir: SIMD3<Double>) -> [SCNHitTestResult] {
        let far = Double(cameraNode.camera?.zFar ?? 100_000)
        let eye = cam.eye
        let hits = root.hitTestWithSegment(from: scn(eye), to: scn(eye + dir * far), options: [
            SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.all.rawValue,
            SCNHitTestOption.ignoreHiddenNodes.rawValue: true,
            SCNHitTestOption.backFaceCulling.rawValue: false,
        ])
        return hits.sorted { simd_length_squared(vec($0.worldCoordinates) - eye) < simd_length_squared(vec($1.worldCoordinates) - eye) }
    }

    /// The farthest the eye goes from the model.
    var maximumRange: Double { max(sceneRadius * 12, 1000) }

    // MARK: Anchors

    /// The point of the model under a view point: whichever is nearest the eye of the CAD object picked
    /// there and an actual point of each visible point cloud. A cloud's unseen extent box never counts.
    /// Nil over empty space.
    func objectAnchor(at p: CGPoint, beyond: Double = 0) -> Anchor? {
        let eye = cam.eye
        var best: (SIMD3<Double>, Double, String)?
        func offer(_ v: SIMD3<Double>, _ what: String) {
            let d = simd_length(v - eye)
            if d > beyond, best == nil || d < best!.1 { best = (v, d, what) }
        }
        if let h = pickDetail(at: p, beyond: beyond), h.kind != .cloud {
            // The ground drawn see-through over pipes: a pipe or structure close by the cursor is what is
            // being looked at, so the move goes to its depth, not to the ground above it.
            if h.kind == .surface, h.translucent, let d = solidDepth(near: p, beyond: beyond) {
                let dir = rayDirection(at: p)
                offer(cam.eye + dir * (d / max(simd_dot(dir, cam.forward), 1e-6)), "object")
            } else { offer(h.point, "object") }
        }
        if let doc = document {
            let hidden = doc.hiddenRefs
            for (c, _) in doc.pointClouds.visible() where !hidden.contains(.pointCloud(c.id)) {
                if let q = cloudPoint(under: p, cloud: c) { offer(q, "cloud point") }
            }
        }
        return best.map { Anchor(point: $0.0, what: $0.2) }
    }

    /// How deep the nearest pipe or structure within a couple of apertures of the cursor is; nil with none.
    func solidDepth(near p: CGPoint, beyond: Double) -> Double? {
        let hidden = document?.hiddenRefs ?? []
        var nearest: Double?
        for r in [10.0, 22.0] {
            for i in 0..<8 {
                let a = Double(i) * .pi / 4
                for hit in rayHits(rayDirection(at: CGPoint(x: Double(p.x) + r * cos(a), y: Double(p.y) + r * sin(a)))) {
                    guard let item = pickItem(for: hit.node), item.kind == .solid, !(EntityRef(item.target).map { hidden.contains($0) } ?? false) else { continue }
                    let w = vec(hit.worldCoordinates)
                    guard simd_length(w - cam.eye) > beyond else { continue }
                    let d = cam.depth(of: w)
                    if d > 0, nearest == nil || d < nearest! { nearest = d }
                    break
                }
            }
            if nearest != nil { break }
        }
        return nearest
    }

    /// The nearest visible point of a cloud within the pick aperture around the cursor, in scene coordinates.
    func cloudPoint(under p: CGPoint, cloud c: PointCloud) -> SIMD3<Double>? {
        guard let doc = document else { return nil }
        let dir = rayDirection(at: p)
        let tanPerPixel = 2 * tanHalfFov / Double(max(bounds.height, 1))
        let ex = doc.viewState.exaggeration3D, o = origin
        guard let d = doc.pointClouds.nearestLoadedPoint(in: c, eye: cam.eye, direction: dir, tanTolerance: Double(Self.pickTolerance) * tanPerPixel,
                                                         toScene: { SIMD3($0.x - o.x, ($0.z - o.z) * ex, -($0.y - o.y)) }) else { return nil }
        return vec(map(d, exaggeration: ex))
    }

    /// Over empty space: the nearest thing on screen, as a point of the model. The closest line or point
    /// vertex counts, and so does whatever a widening ring of rays around the cursor hits. Nil when the
    /// view shows nothing.
    func neighbour(around p: CGPoint, beyond: Double = 0) -> SIMD3<Double>? {
        let proj = projector, px = Double(p.x), py = Double(p.y)
        let w = Double(bounds.width), h = Double(bounds.height)
        let eye = cam.eye
        var vertex: (off: Double, point: SIMD3<Double>)?
        for item in picks where item.kind == .line || item.kind == .point {
            for v in item.vertices {
                let s = vec(v)
                guard let q = proj.project(s), q.x >= 0, q.x <= w, q.y >= 0, q.y <= h else { continue }
                let d = hypot(q.x - px, q.y - py)
                if vertex == nil || d < vertex!.off, simd_length(s - eye) > beyond { vertex = (d, s) }
            }
        }
        for r in [16.0, 40, 90, 180, 360, 720] {
            if let v = vertex, v.off <= r { return v.point }
            var nearest: (Double, SIMD3<Double>)?
            for i in 0..<(r > 100 ? 16 : 8) {
                let a = Double(i) * .pi / (r > 100 ? 8 : 4)
                let q = CGPoint(x: px + r * cos(a), y: py + r * sin(a))
                guard bounds.contains(q) else { continue }
                // Only what is drawn and can be picked: not the reference grid, nor a cloud's unseen box.
                guard let hit = rayHits(rayDirection(at: q)).first(where: { h in
                    guard let item = pickItem(for: h.node), item.kind != .cloud else { return false }
                    return simd_length(vec(h.worldCoordinates) - eye) > beyond
                }) else { continue }
                let s = vec(hit.worldCoordinates), d = simd_length(s - eye)
                if nearest == nil || d < nearest!.0 { nearest = (d, s) }
            }
            if let n = nearest { return n.1 }
        }
        return vertex?.point
    }

    /// The point a move at `p` works about. What is under the cursor when there is something. Over empty
    /// space, the nearest thing on screen ("nearby"): there is nothing under the cursor to hold still, so
    /// the move heads for the model instead of off into the air beside it. With nothing in sight at all,
    /// the middle of the model, or a point straight ahead when that is behind the eye ("open"). There is
    /// always one, and it is always in front of the eye.
    func anchor(at p: CGPoint, beyond: Double = 0) -> Anchor {
        if let a = objectAnchor(at: p, beyond: beyond) { return a }
        if let n = neighbour(around: p, beyond: beyond) { return Anchor(point: n, what: "nearby") }
        // Only point clouds in sight: the middle of the nearest one in front of the eye.
        var cloud: (Double, SIMD3<Double>)?
        for item in picks where item.kind == .cloud {
            let c = vec(item.node.position), d = cam.depth(of: c)
            if d > max(minimumDistance * 10, beyond), cloud == nil || d < cloud!.0 { cloud = (d, c) }
        }
        if let c = cloud { return Anchor(point: c.1, what: "nearby") }
        if cam.depth(of: sceneCentre) > max(minimumDistance * 10, beyond) { return Anchor(point: sceneCentre, what: "open") }
        // The model is behind the eye: a point straight ahead, far enough that backing away from it gets
        // somewhere.
        return Anchor(point: cam.eye + cam.forward * max(focusDepth, simd_length(cam.eye - sceneCentre) * 0.25, beyond * 2, minimumDistance * 2), what: "open")
    }

    // MARK: Zoom, pan, orbit

    /// Dolly toward (factor > 1) or away from whatever is under the cursor, so the point under the cursor
    /// stays put as in AutoCAD. Each step covers the same share of what is left, down to
    /// `minimumDistance` from the object; a step in from there goes on to the next thing behind it on the
    /// cursor's ray, or, with nothing behind, a hair's breadth through it, so the wheel never stalls
    /// against a wall or the ground. A run of steps with the cursor held still stays on the point the
    /// first one found.
    func zoom(by factor: Double, at p: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard factor > 0, factor != 1, factor.isFinite else { return }
        let reach = minimumDistance * 1.5
        func within(_ a: Anchor) -> Bool { simd_length(a.point - cam.eye) <= reach }
        var found: Anchor?
        if let m = zoomMemo, hypot(m.at.x - p.x, m.at.y - p.y) < 1.5, time - m.time < 0.4, cam.depth(of: m.anchor.point) > 0, factor < 1 || !within(m.anchor) {
            found = m.anchor
        } else if let first = objectAnchor(at: p) {
            // Up against it and still moving in: on to what is behind it.
            found = factor > 1 && within(first) ? objectAnchor(at: p, beyond: reach) : first
        } else {
            let a = anchor(at: p)
            // Nothing in sight and the model behind the eye: there is nothing to move in on, and going on
            // would only fly farther from it.
            if factor > 1, a.what == "open", cam.depth(of: sceneCentre) <= 0 { lastZoomAnchor = "nothing ahead"; return }
            if factor < 1 || !within(a) { found = a }
        }
        var next = cam
        if let a = found, next.dolly(toward: a.point, factor: factor, closest: minimumDistance) {
            lastZoomAnchor = a.what
            if factor < 1, simd_length(next.eye - sceneCentre) > maximumRange {
                // Out as far as the view goes and no farther: the longest step that stays in range.
                guard simd_length(cam.eye - sceneCentre) < maximumRange else { return }
                var lo = factor, hi = 1.0
                for _ in 0..<30 {
                    let mid = (lo * hi).squareRoot()
                    var t = cam
                    t.dolly(toward: a.point, factor: mid, closest: minimumDistance)
                    if simd_length(t.eye - sceneCentre) > maximumRange { lo = mid } else { hi = mid; next = t }
                }
                guard next != cam, simd_length(next.eye - sceneCentre) <= maximumRange else { return }
            }
            cam = next
            focusDepth = max(minimumDistance, cam.depth(of: a.point))
            zoomMemo = (p, time, a)
        } else if factor > 1 {
            // Nothing left ahead to close on: a small step straight through.
            cam.eye += rayDirection(at: p) * (reach * 3)
            lastZoomAnchor = "through"
            zoomMemo = nil
        } else { return }
        applyCamera()
        rebaseIfNeeded()
    }

    /// Slides the view by a number of view points, at the depth given (what was grabbed), so that what was
    /// under the cursor stays under it.
    func pan(dx: CGFloat, dy: CGFloat, depth: Double? = nil) {
        let per = OrbitCamera.unitsPerPoint(depth: depth ?? focusDepth, tanHalfFov: tanHalfFov, viewHeight: Double(bounds.height))
        cam.pan(right: -Double(dx) * per, up: -Double(dy) * per)
        zoomMemo = nil
        applyCamera()
    }

    /// Turns the view about a point of the model, which stays where it is on screen.
    func orbit(dx: CGFloat, dy: CGFloat, about pivot: SIMD3<Double>) {
        // Drag down = look from higher up, as in Civil 3D and most CAD orbits.
        cam.orbit(about: pivot, yawBy: -Double(dx) * 0.008, pitchBy: -Double(dy) * 0.008)
        let d = cam.depth(of: pivot)
        if d > minimumDistance { focusDepth = d }
        zoomMemo = nil
        applyCamera()
    }

    /// Starts a drag at a view point. An orbit turns about the object under the cursor; started over empty
    /// space it turns about what is in the middle of the view, so the model never swings off about a
    /// point out of sight. A pan holds what is under the cursor.
    func beginDrag(at p: CGPoint, orbit: Bool) {
        var a = objectAnchor(at: p)
        if a == nil, orbit { a = anchor(at: CGPoint(x: bounds.midX, y: bounds.midY)) }
        let found = a ?? anchor(at: p)
        dragAnchor = found
        dragDepth = max(cam.depth(of: found.point), minimumDistance)
        focusDepth = dragDepth
        lastDragAnchor = found
    }

    func endDrag() {
        let dragged = dragAnchor != nil
        dragAnchor = nil
        if orbitPivot != nil { orbitPivot = nil; regionOverlay.needsDisplay = true }
        if dragged { rebaseIfNeeded() }
    }

    /// Puts the camera node where `cam` says and sets the clip planes for where the eye now is.
    func applyCamera() {
        let f = cam.forward, r = cam.right, u = cam.up, e = cam.eye
        cameraNode.simdTransform = simd_float4x4(columns: (
            SIMD4(Float(r.x), Float(r.y), Float(r.z), 0),
            SIMD4(Float(u.x), Float(u.y), Float(u.z), 0),
            SIMD4(Float(-f.x), Float(-f.y), Float(-f.z), 0),
            SIMD4(Float(e.x), Float(e.y), Float(e.z), 1)))
        let clip = cam.clipPlanes(sceneCentre: sceneCentre, sceneRadius: sceneRadius, closest: minimumDistance)
        cameraNode.camera?.zNear = clip.near
        cameraNode.camera?.zFar = clip.far
        // The on-screen view tells the sheets how it is turned, so "3D View to Sheet" matches what is shown.
        if !isPlotting { document?.viewState.modelCamera = (cam.yaw, cam.pitch) }
        regionOverlay.needsDisplay = true
    }

    /// The sphere around what is selected, in scene coordinates; nil with nothing selected (or nothing of
    /// it drawn). `networkOnly` counts only a pipe network, run or structure picked in the Prospector.
    func selectionSphere(networkOnly: Bool = false) -> (SIMD3<Double>, Double)? {
        guard let vs = document?.viewState else { return nil }
        var targets = Set<Selection>()
        if networkOnly {
            guard let s = vs.selection else { return nil }
            switch s {
            case .pipeNetwork, .pipe, .structure: targets.insert(s)
            default: return nil
            }
        } else {
            targets = Set(vs.selectedRefs.map(\.selection))
            if let s = vs.selection { targets.insert(s) }
        }
        guard !targets.isEmpty else { return nil }
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        func add(_ v: SIMD3<Double>) { lo = simd_min(lo, v); hi = simd_max(hi, v) }
        for item in picks {
            var on = targets.contains(item.target)
            if !on, let n = item.target.networkID, targets.contains(.pipeNetwork(n)) { on = true }
            guard on else { continue }
            switch item.kind {
            case .line, .point: for v in item.vertices { add(vec(v)) }
            case .solid, .surface, .cloud:
                let (a, b) = item.node.boundingBox
                guard a.x <= b.x else { continue }
                for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] { add(vec(item.node.convertPosition(SCNVector3(x, y, z), to: root))) } } }
            }
        }
        guard lo.x.isFinite, hi.x.isFinite else { return nil }
        return ((lo + hi) / 2, max(simd_length(hi - lo) / 2, minimumDistance * 20))
    }

    /// A whole drag in one call, for the headless script: an orbit (or a pan) from a view point by a number
    /// of view points, in steps. Says what was held, and where it sat on screen before and after.
    func scriptedDrag(from p: CGPoint, dx: CGFloat, dy: CGFloat, orbits: Bool, steps: Int = 8, hold: Bool = false) -> String {
        beginDrag(at: p, orbit: orbits)
        guard let a = dragAnchor else { return "nothing to hold" }
        let before = viewPoint(of: a.point)
        for _ in 0..<steps {
            if orbits { orbit(dx: dx / CGFloat(steps), dy: dy / CGFloat(steps), about: a.point) } else { pan(dx: dx / CGFloat(steps), dy: dy / CGFloat(steps), depth: dragDepth) }
        }
        let after = viewPoint(of: a.point)
        if hold, orbits { dragAnchor = nil; orbitPivot = a.point; regionOverlay.needsDisplay = true } else { endDrag() }
        let w = unmap(a.point)
        func xy(_ q: CGPoint?) -> String { q.map { String(format: "%.1f,%.1f", $0.x, $0.y) } ?? "off screen" }
        return String(format: "%@ about %@ at %.3f,%.3f,%.3f, %.3f from the eye: on screen %@ → %@", orbits ? "orbit" : "pan", a.what, w.x, w.y, w.z, simd_length(a.point - cam.eye), xy(before), xy(after))
    }

    /// The camera in drawing terms, for the headless log.
    var cameraSummary: String {
        let e = unmap(cam.eye)
        return String(format: "eye %.3f,%.3f,%.3f yaw %.2f° pitch %.2f° focus %.4g near %.4g far %.6g, origin %.0f,%.0f (moved %d×), closest %.4g", e.x, e.y, e.z, cam.yaw * 180 / .pi, cam.pitch * 180 / .pi, focusDepth,
                      Double(cameraNode.camera?.zNear ?? 0), Double(cameraNode.camera?.zFar ?? 0), origin.x, origin.y, rebaseCount, minimumDistance)
    }
}
