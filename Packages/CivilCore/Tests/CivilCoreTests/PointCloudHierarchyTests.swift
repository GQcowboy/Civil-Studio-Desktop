import XCTest
@testable import CivilCore

final class PointCloudHierarchyTests: XCTestCase {
    func testHeapOrdersByPriority() {
        var h = PriorityHeap<String>()
        h.push("b", priority: 2); h.push("a", priority: 5); h.push("c", priority: 1); h.push("d", priority: 4)
        XCTAssertEqual(h.pop(), "a"); XCTAssertEqual(h.pop(), "d"); XCTAssertEqual(h.pop(), "b"); XCTAssertEqual(h.pop(), "c"); XCTAssertNil(h.pop())
    }

    func testSelectionRespectsBudgetAndParents() {
        let info = CopcInfo(center: Point3D(x: 0, y: 0, z: 0), halfSize: 8, spacing: 1)
        var entries = [CopcEntry(key: .root, offset: 0, byteSize: 0, pointCount: 100)]
        for c in VoxelKey.root.children { entries.append(CopcEntry(key: c, offset: 0, byteSize: 0, pointCount: 50)) }
        for c in VoxelKey.root.child(0).children { entries.append(CopcEntry(key: c, offset: 0, byteSize: 0, pointCount: 20)) }
        let h = PointCloudHierarchy(info: info, entries: entries)
        XCTAssertEqual(h.pointCount, 100 + 400 + 160)
        XCTAssertEqual(h.maxLevel, 2)
        XCTAssertEqual(h.childKeys(of: .root).count, 8)
        XCTAssertEqual(h.spacing(of: VoxelKey(level: 2, x: 0, y: 0, z: 0)), 0.25)
        // Priority: bigger (shallower) nodes first; child 0 subtree favoured.
        let sel = h.select(budget: 330) { k in k.x == 0 && k.y == 0 && k.z == 0 ? 10.0 / Double(k.level + 1) : 1.0 / Double(k.level + 1) }
        XCTAssertEqual(sel.first?.key, .root)
        XCTAssertLessThanOrEqual(sel.reduce(0) { $0 + Int($1.pointCount) }, 330)
        // Every selected node's parent is selected too.
        let keys = Set(sel.map(\.key))
        for e in sel { if let p = e.key.parent { XCTAssertTrue(keys.contains(p)) } }
        // The favoured level-1 node comes before the others of its level.
        let level1 = sel.filter { $0.key.level == 1 }.map(\.key)
        XCTAssertEqual(level1.first, VoxelKey(level: 1, x: 0, y: 0, z: 0))
        // Culled nodes (nil priority) and their subtrees are skipped.
        let culled = h.select(budget: 10_000) { k in k.level == 1 && k.x == 1 ? nil : 1 }
        XCTAssertFalse(culled.contains { $0.key.level == 1 && $0.key.x == 1 })
        XCTAssertEqual(culled.count, 1 + 4 + 8)
        // Zero budget: nothing, even the root.
        XCTAssertTrue(h.select(budget: 50) { _ in 1 }.isEmpty)
    }
}
