import AppKit
import SceneKit
import CivilCore

/// Draws a catalog part's own shape (its `CatalogSolid`s): flat, seen from above or from the side, and as
/// SceneKit nodes for the 3D view.
enum CatalogSolidDrawing {
    enum Seen { case fromAbove, fromTheSide }

    /// The solids as outlines in a context whose origin is the part's origin, x to the part's front and y up
    /// the page (the part's left seen from above, up seen from the side); `scale` is points per unit.
    static func draw(_ solids: [CatalogSolid], _ seen: Seen, in ctx: CGContext, scale: CGFloat, fill: CGColor, stroke: CGColor, lineWidth: CGFloat = 1) {
        func flat(_ p: Point3D) -> CGPoint { CGPoint(x: CGFloat(p.x) * scale, y: CGFloat(seen == .fromAbove ? p.y : p.z) * scale) }
        func depth(_ s: CatalogSolid) -> Double { let b = s.bounds; return seen == .fromAbove ? b.max.z : -b.min.y }
        ctx.setLineWidth(lineWidth)
        ctx.setStrokeColor(stroke); ctx.setFillColor(fill)
        // Farthest first, so what is on top or in front is drawn last.
        for s in solids.sorted(by: { depth($0) < depth($1) }) {
            let path = CGMutablePath()
            switch s.kind {
            case .box:
                let b = s.bounds
                path.addRect(CGRect(x: flat(b.min).x, y: flat(b.min).y, width: flat(b.max).x - flat(b.min).x, height: flat(b.max).y - flat(b.min).y))
            case .cylinder, .cone, .elbow:
                let pts = (s.kind == .elbow ? s.elbowPath(step: 5) : [s.p, s.q]).map(flat)
                let r0 = CGFloat(s.radius) * scale, r1 = CGFloat(s.kind == .cone ? s.endRadius : s.radius) * scale
                let run = hypot(pts.last!.x - pts[0].x, pts.last!.y - pts[0].y)
                if s.kind != .elbow, run < 0.5 {
                    // Seen end on: a circle.
                    let r = max(r0, r1)
                    path.addEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: 2 * r, height: 2 * r))
                } else if s.kind == .cone {
                    let d = CGPoint(x: (pts[1].x - pts[0].x) / run, y: (pts[1].y - pts[0].y) / run), n = CGPoint(x: -d.y, y: d.x)
                    path.move(to: CGPoint(x: pts[0].x + n.x * r0, y: pts[0].y + n.y * r0)); path.addLine(to: CGPoint(x: pts[1].x + n.x * r1, y: pts[1].y + n.y * r1))
                    path.addLine(to: CGPoint(x: pts[1].x - n.x * r1, y: pts[1].y - n.y * r1)); path.addLine(to: CGPoint(x: pts[0].x - n.x * r0, y: pts[0].y - n.y * r0))
                    path.closeSubpath()
                } else {
                    let axis = CGMutablePath()
                    axis.addLines(between: pts)
                    path.addPath(axis.copy(strokingWithWidth: max(2 * r0, 0.5), lineCap: .butt, lineJoin: .round, miterLimit: 2))
                }
            }
            ctx.addPath(path); ctx.drawPath(using: .fillStroke)
        }
    }

    /// The solids as SceneKit geometry under one node, in the 3D view's axes (y up, the drawing's north
    /// toward -z). Elevations are multiplied by `exaggeration` as the rest of the model is.
    static func node(_ solids: [CatalogSolid], exaggeration: Double, color: (CatalogSolid) -> NSColor) -> SCNNode {
        let node = SCNNode()
        func place(_ p: Point3D) -> SIMD3<Float> { SIMD3(Float(p.x), Float(p.z * exaggeration), Float(-p.y)) }
        func bar(from a: SIMD3<Float>, to b: SIMD3<Float>, _ r0: CGFloat, _ r1: CGFloat, _ c: NSColor) {
            let d = b - a
            let h = simd_length(d)
            guard h > 1e-6 else { return }
            let geo: SCNGeometry = abs(r0 - r1) < 1e-9 ? SCNCylinder(radius: r0, height: CGFloat(h)) : SCNCone(topRadius: r1, bottomRadius: r0, height: CGFloat(h))
            let m = SCNMaterial(); m.diffuse.contents = c
            geo.materials = [m]
            let n = SCNNode(geometry: geo)
            n.simdPosition = (a + b) / 2
            n.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: d / h)
            node.addChildNode(n)
        }
        for s in solids {
            let c = color(s)
            switch s.kind {
            case .box:
                let b = s.bounds
                let geo = SCNBox(width: CGFloat(b.max.x - b.min.x), height: CGFloat((b.max.z - b.min.z) * exaggeration), length: CGFloat(b.max.y - b.min.y), chamferRadius: 0)
                let m = SCNMaterial(); m.diffuse.contents = c
                geo.materials = [m]
                let n = SCNNode(geometry: geo)
                n.simdPosition = place(Point3D(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2, z: (b.min.z + b.max.z) / 2))
                node.addChildNode(n)
            case .cylinder: bar(from: place(s.p), to: place(s.q), CGFloat(s.radius), CGFloat(s.radius), c)
            case .cone: bar(from: place(s.p), to: place(s.q), CGFloat(s.radius), CGFloat(s.endRadius), c)
            case .elbow:
                let pts = s.elbowPath(step: 10).map(place)
                for i in 1..<pts.count {
                    // Each piece runs a little past its end so the pieces meet without gaps on the outside of the bend.
                    let d = simd_normalize(pts[i] - pts[i - 1])
                    bar(from: pts[i - 1] - d * Float(s.radius * 0.09), to: pts[i] + d * Float(s.radius * 0.09), CGFloat(s.radius), CGFloat(s.radius), c)
                }
            }
        }
        return node
    }

    static func color(for material: String) -> NSColor {
        let m = material.lowercased()
        if m.contains("red") { return NSColor(calibratedRed: 0.8, green: 0.12, blue: 0.1, alpha: 1) }
        if m.contains("ductile") || m.contains("cast iron") || m.contains("steel") { return NSColor(calibratedWhite: 0.32, alpha: 1) }
        if m.contains("brass") || m.contains("bronze") { return NSColor(calibratedRed: 0.72, green: 0.55, blue: 0.2, alpha: 1) }
        if m.contains("pe ") || m.hasPrefix("pe") || m.contains("polyethylene") { return m.contains("yellow") || m.contains("2708") || m.contains("gas") ? NSColor(calibratedRed: 0.95, green: 0.8, blue: 0.1, alpha: 1) : NSColor(calibratedWhite: 0.15, alpha: 1) }
        if m.contains("pvc") || m.contains("plastic") || m.contains("polymer") || m.contains("fiberglass") { return NSColor(calibratedWhite: 0.88, alpha: 1) }
        return NSColor(calibratedWhite: 0.7, alpha: 1)
    }
}
