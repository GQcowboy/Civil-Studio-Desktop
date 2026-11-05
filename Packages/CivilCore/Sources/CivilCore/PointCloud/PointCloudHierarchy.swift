import Foundation

/// The octree of a COPC file as a tree, plus the per-frame node selection:
/// a frustum-culled traversal in order of projected size that stops at a point
/// budget, so the frame cost depends on the budget rather than on the file.
public final class PointCloudHierarchy {
    public let info: CopcInfo
    public let entries: [VoxelKey: CopcEntry]
    public let children: [VoxelKey: [VoxelKey]]
    public let pointCount: UInt64
    public let maxLevel: Int

    public init(info: CopcInfo, entries list: [CopcEntry]) {
        self.info = info
        var e: [VoxelKey: CopcEntry] = [:]
        var c: [VoxelKey: [VoxelKey]] = [:]
        var total: UInt64 = 0
        var maxL = 0
        for x in list where x.pointCount >= 0 {
            e[x.key] = x
            total += UInt64(x.pointCount)
            maxL = max(maxL, Int(x.key.level))
        }
        for k in e.keys { if let p = k.parent, e[p] != nil { c[p, default: []].append(k) } }
        for k in c.keys { c[k]!.sort() }
        entries = e; children = c; pointCount = total; maxLevel = maxL
    }

    public var root: CopcEntry? { entries[.root] }
    public func entry(_ key: VoxelKey) -> CopcEntry? { entries[key] }
    public func childKeys(of key: VoxelKey) -> [VoxelKey] { children[key] ?? [] }

    /// Cube of a node in file coordinates.
    public func bounds(of key: VoxelKey) -> (min: Point3D, max: Point3D) { info.bounds(of: key) }

    /// Point spacing of a node (file units).
    public func spacing(of key: VoxelKey) -> Double { info.spacing / Double(1 << key.level) }

    /// Nodes to display, parents before children, in priority order.
    /// `priority` returns the node's importance (e.g. projected screen size in
    /// pixels), or nil when the node is culled or too small to matter. The
    /// traversal stops once adding a node would exceed `budget` points.
    public func select(budget: Int, priority: (VoxelKey) -> Double?) -> [CopcEntry] {
        guard let r = root else { return [] }
        var heap = PriorityHeap<VoxelKey>()
        guard let rp = priority(r.key) else { return [] }
        heap.push(r.key, priority: rp)
        var out: [CopcEntry] = []
        var visible = 0
        while let key = heap.pop() {
            guard let e = entries[key] else { continue }
            if visible + Int(e.pointCount) > budget { break }
            visible += Int(e.pointCount)
            out.append(e)
            for c in childKeys(of: key) { if let p = priority(c) { heap.push(c, priority: p) } }
        }
        return out
    }
}

/// Max-heap keyed by a Double priority.
public struct PriorityHeap<T> {
    private var items: [(T, Double)] = []
    public init() {}
    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    public mutating func push(_ v: T, priority: Double) {
        items.append((v, priority))
        var i = items.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            guard items[i].1 > items[p].1 else { break }
            items.swapAt(i, p); i = p
        }
    }

    public mutating func pop() -> T? {
        guard !items.isEmpty else { return nil }
        let top = items[0].0
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1
                var m = i
                if l < items.count, items[l].1 > items[m].1 { m = l }
                if r < items.count, items[r].1 > items[m].1 { m = r }
                guard m != i else { break }
                items.swapAt(i, m); i = m
            }
        }
        return top
    }
}

/// Frustum/culling helpers shared by the 3D and plan selections.
public enum PointCloudCulling {
    /// Radius of a node's bounding sphere.
    public static func radius(cubeSize: Double) -> Double { cubeSize * 0.5 * 1.7320508 }

    /// Projected screen radius in pixels of a sphere at `distance` from a
    /// perspective camera (`projFactor` = viewportHeight/2 / tan(fovY/2)).
    public static func projectedSize(radius: Double, distance: Double, projFactor: Double) -> Double {
        distance <= 1e-9 ? .infinity : radius * projFactor / distance
    }
}
