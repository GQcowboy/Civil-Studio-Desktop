import Foundation

// Where a solid turns a corner. A mesh is triangles; what a person sees, and wants to snap to, is its
// edges and corners: the lines where two faces meet at an angle, and the points those lines run through.
// The diagonals that only split a flat face into triangles are not edges of the solid and are left out.

extension HardscapeBuilder.Mesh {
    /// The edges and corners of the solid, by vertex index.
    public struct Creases: Sendable {
        /// One index for every place a crease runs through (vertices at the same place count once).
        public var corners: [Int] = []
        /// Each crease once, as a pair of corner indices.
        public var edges: [(Int, Int)] = []
    }

    /// The edges where two faces meet at more than `degrees`, or where the mesh simply ends, and the
    /// corners along them. Vertices at the same place are taken as one, so a mesh that repeats its corners
    /// face by face reads the same as one that shares them.
    public func creases(sharperThan degrees: Double = 0.25) -> Creases {
        guard !vertices.isEmpty, !triangles.isEmpty else { return Creases() }
        // Weld by place, to a millionth of a unit.
        struct Key: Hashable { var x: Int64, y: Int64, z: Int64 }
        func key(_ p: Point3D) -> Key { Key(x: Int64((p.x * 1e6).rounded()), y: Int64((p.y * 1e6).rounded()), z: Int64((p.z * 1e6).rounded())) }
        var first: [Key: Int] = [:]
        var welded = [Int](repeating: 0, count: vertices.count)
        for (i, p) in vertices.enumerated() {
            let k = key(p)
            if let j = first[k] { welded[i] = j } else { first[k] = i; welded[i] = i }
        }
        struct Edge: Hashable { var a: Int, b: Int }
        var faces: [Edge: [(Double, Double, Double)]] = [:]
        var order: [Edge] = []
        for t in triangles {
            let ia = welded[t.a], ib = welded[t.b], ic = welded[t.c]
            guard ia != ib, ib != ic, ia != ic else { continue }
            let a = vertices[ia], b = vertices[ib], c = vertices[ic]
            let ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z, wx = c.x - a.x, wy = c.y - a.y, wz = c.z - a.z
            var n = (uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx)
            let len = (n.0 * n.0 + n.1 * n.1 + n.2 * n.2).squareRoot()
            guard len > 1e-14 else { continue }
            n = (n.0 / len, n.1 / len, n.2 / len)
            for (p, q) in [(ia, ib), (ib, ic), (ic, ia)] {
                let e = Edge(a: min(p, q), b: max(p, q))
                if faces[e] == nil { order.append(e) }
                faces[e, default: []].append(n)
            }
        }
        let flat = cos(degrees * .pi / 180)
        var out = Creases()
        var seen = Set<Int>()
        for e in order {
            guard let n = faces[e] else { continue }
            var sharp = n.count != 2
            if !sharp { sharp = n[0].0 * n[1].0 + n[0].1 * n[1].1 + n[0].2 * n[1].2 < flat }
            guard sharp else { continue }
            out.edges.append((e.a, e.b))
            for i in [e.a, e.b] where seen.insert(i).inserted { out.corners.append(i) }
        }
        return out
    }
}
