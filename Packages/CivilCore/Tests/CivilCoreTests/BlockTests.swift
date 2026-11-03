import XCTest
@testable import CivilCore

final class BlockTests: XCTestCase {
    /// A manhole symbol: circle r=1 on layer 0, a ByBlock-coloured line, a
    /// line on its own layer, and an ID attribute above.
    private func manholeProject() -> (Project, UUID) {
        var p = Project(name: "Blocks")
        p.ensureLayer("MH", color: 1); p.ensureLayer("SYM", color: 3)
        let source: [DrawingEntity] = [
            DrawingEntity(layer: "0", geometry: .circle(center: Point2D(x: 5, y: 5), radius: 1)),
            DrawingEntity(layer: "0", color: DrawingEntity.byBlockColor, geometry: .line(start: Point2D(x: 4, y: 5), end: Point2D(x: 6, y: 5))),
            DrawingEntity(layer: "SYM", color: 4, geometry: .line(start: Point2D(x: 5, y: 4), end: Point2D(x: 5, y: 6))),
            DrawingEntity(layer: "0", geometry: .attributeDefinition(AttributeDefinition(tag: "id", prompt: "Structure ID", defaultValue: "MH-?", insertion: Point2D(x: 5, y: 7), height: 0.5))),
        ]
        let def = BlockResolver.define(name: "MH", basePoint: Point2D(x: 5, y: 5), from: source)
        let id = p.defineBlock(def)
        return (p, id)
    }

    func testDefineMovesGeometryToBlockSpace() throws {
        let (p, id) = manholeProject()
        let def = try XCTUnwrap(p.block(id: id))
        XCTAssertEqual(def.entities.count, 3)
        XCTAssertEqual(def.attributes.count, 1)
        XCTAssertEqual(def.attributes[0].tag, "ID")
        guard case .circle(let c, _) = def.entities[0].geometry else { return XCTFail() }
        XCTAssertEqual(c.x, 0, accuracy: 1e-12); XCTAssertEqual(c.y, 0, accuracy: 1e-12)
        XCTAssertEqual(def.attributes[0].insertion.y, 2, accuracy: 1e-12)
        XCTAssertEqual(p.block(named: "mh")?.id, id, "block names are case-insensitive")
        XCTAssertEqual(p.uniqueBlockName("MH"), "MH (1)")
    }

    func testResolveSubstitutesLayerAndByBlockColour() throws {
        var (p, id) = manholeProject()
        let ins = try XCTUnwrap(p.insertBlock(id, at: BlockPlacement(position: Point2D(x: 100, y: 200), scale: Vector2D(dx: 2, dy: 2), rotation: .pi / 2), attributes: [AttributeValue(tag: "ID", value: "MH-7")], layer: "MH"))
        p.entities[p.entityIndex(ins.id)!].color = 6
        let r = BlockResolver.resolve(p.entities[0], in: p)
        XCTAssertEqual(r.count, 4)
        // Circle: layer 0 → MH, radius scaled.
        guard case .circle(let c, let rad) = r[0].geometry else { return XCTFail() }
        XCTAssertEqual(r[0].layer, "MH"); XCTAssertEqual(c.x, 100, accuracy: 1e-9); XCTAssertEqual(rad, 2, accuracy: 1e-9)
        // ByBlock line takes the insert's colour 6; the (−1,0)-(1,0) line rotated 90° runs vertical.
        XCTAssertEqual(r[1].color, 6)
        guard case .line(let a, let b) = r[1].geometry else { return XCTFail() }
        XCTAssertEqual(a.x, 100, accuracy: 1e-9); XCTAssertEqual(a.y, 198, accuracy: 1e-9); XCTAssertEqual(b.y, 202, accuracy: 1e-9)
        // Own layer and explicit colour survive.
        XCTAssertEqual(r[2].layer, "SYM"); XCTAssertEqual(r[2].color, 4)
        // Attribute text: value MH-7 at block (0,2) → rotated to (−4, 0) offset.
        guard case .text(let ti, let th, let trot, let tv) = r[3].geometry else { return XCTFail() }
        XCTAssertEqual(tv, "MH-7"); XCTAssertEqual(th, 1, accuracy: 1e-9)
        XCTAssertEqual(ti.x, 96, accuracy: 1e-9); XCTAssertEqual(ti.y, 200, accuracy: 1e-9); XCTAssertEqual(trot, .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(r[3].layer, "MH")
        XCTAssertEqual(p.insertCount(of: id), 1)
        let bb = try XCTUnwrap(p.bounds(of: p.entities[0]))
        XCTAssertEqual(bb.minY, 198, accuracy: 1e-9); XCTAssertGreaterThan(bb.maxY, 202, "the attribute text extends past the circle")
    }

    func testNonUniformScaleDistortsCircles() throws {
        var (p, id) = manholeProject()
        p.insertBlock(id, at: BlockPlacement(position: .zero, scale: Vector2D(dx: 3, dy: 1), rotation: 0))
        let r = BlockResolver.resolve(p.entities[0], in: p)
        guard case .polyline(let v, let closed) = r[0].geometry else { return XCTFail("circle should tessellate under 3:1 scale") }
        XCTAssertTrue(closed)
        let xs = v.map(\.point.x), ys = v.map(\.point.y)
        XCTAssertEqual(xs.max()!, 3, accuracy: 1e-6); XCTAssertEqual(ys.max()!, 1, accuracy: 1e-6)
    }

    func testPlacementSurvivesMoveRotateScaleMirror() throws {
        var (p, id) = manholeProject()
        let ins = try XCTUnwrap(p.insertBlock(id, at: BlockPlacement(position: Point2D(x: 10, y: 10), scale: Vector2D(dx: 2, dy: 2), rotation: 0.3)))
        let before = BlockResolver.resolve(ins, in: p)
        let t = Transform2D.translation(Vector2D(dx: 5, dy: -5))
            .concatenated(.rotation(angle: 0.7, about: Point2D(x: 1, y: 1)))
            .concatenated(.scaling(1.5, about: Point2D(x: -3, y: 2)))
            .concatenated(.mirror(Point2D(x: 0, y: 0), Point2D(x: 1, y: 1)))
        p.transformEntities([ins.id], by: t)
        let moved = p.entities[0]
        guard case .insert(_, let pl, _) = moved.geometry else { return XCTFail() }
        XCTAssertEqual(pl.scale.dx, 3, accuracy: 1e-9)
        XCTAssertEqual(pl.scale.dy, -3, accuracy: 1e-9, "a mirror flips the Y scale")
        // Resolving the transformed insert equals transforming the resolved entities.
        let after = BlockResolver.resolve(moved, in: p)
        XCTAssertEqual(after.count, before.count)
        for (a, b) in zip(after, before.map { t.apply($0) }) {
            guard let pa = a.bounds, let pb = b.bounds else { continue }
            XCTAssertEqual(pa.minX, pb.minX, accuracy: 1e-6); XCTAssertEqual(pa.maxY, pb.maxY, accuracy: 1e-6)
        }
        // Mirrored insert: the ByBlock line endpoints still map through the same transform.
        guard case .line(let la, _) = after[1].geometry, case .line(let lb, _) = t.apply(before[1]).geometry else { return XCTFail() }
        XCTAssertEqual(la.x, lb.x, accuracy: 1e-6); XCTAssertEqual(la.y, lb.y, accuracy: 1e-6)
    }

    func testNestedBlocksAndCycleGuard() throws {
        var (p, mh) = manholeProject()
        var pair = BlockDefinition(name: "PAIR")
        pair.entities = [
            DrawingEntity(geometry: .insert(block: mh, placement: BlockPlacement(position: Point2D(x: -3, y: 0)), attributes: [AttributeValue(tag: "ID", value: "A")])),
            DrawingEntity(geometry: .insert(block: mh, placement: BlockPlacement(position: Point2D(x: 3, y: 0)), attributes: [AttributeValue(tag: "ID", value: "B")])),
        ]
        let pairID = p.defineBlock(pair)
        p.insertBlock(pairID, at: BlockPlacement(position: Point2D(x: 50, y: 50)))
        let r = BlockResolver.resolve(p.entities[0], in: p)
        XCTAssertEqual(r.count, 8)
        let texts = r.compactMap { e -> String? in if case .text(_, _, _, let v) = e.geometry { return v } else { return nil } }
        XCTAssertEqual(texts, ["A", "B"])
        XCTAssertEqual(p.insertCount(of: mh), 2)
        XCTAssertEqual(p.purgeUnusedBlocks(), [], "both blocks are referenced")
        // A block referencing itself resolves finitely.
        var loop = BlockDefinition(name: "LOOP")
        let loopID = loop.id
        loop.entities = [DrawingEntity(geometry: .line(start: .zero, end: Point2D(x: 1, y: 0))), DrawingEntity(geometry: .insert(block: loopID, placement: BlockPlacement(position: Point2D(x: 1, y: 0)), attributes: []))]
        p.defineBlock(loop)
        p.insertBlock(loopID, at: BlockPlacement(position: .zero))
        XCTAssertEqual(BlockResolver.resolve(p.entities.last!, in: p).count, 1)
    }

    func testExplodeAndEditingEntities() throws {
        var (p, id) = manholeProject()
        let ins = try XCTUnwrap(p.insertBlock(id, at: BlockPlacement(position: Point2D(x: 10, y: 0)), attributes: [AttributeValue(tag: "ID", value: "X")]))
        let ex = BlockResolver.explode(ins, in: p)
        XCTAssertEqual(ex.count, 4)
        XCTAssertEqual(Set(ex.map(\.id)).count, 4)
        XCTAssertNotEqual(ex[0].id, p.block(id: id)!.entities[0].id)
        let editing = BlockResolver.editingEntities(of: p.block(id: id)!)
        XCTAssertEqual(editing.count, 4)
        XCTAssertTrue(editing.last!.geometry.isAttributeDefinition)
        // Redefining from the editing entities round-trips.
        let again = BlockResolver.define(name: "MH", basePoint: .zero, from: editing)
        XCTAssertEqual(again.entities.map(\.geometry), p.block(id: id)!.entities.map(\.geometry))
        XCTAssertEqual(again.attributes.map(\.tag), ["ID"])
    }

    func testDXFRoundTripKeepsBlocksAndAttributes() throws {
        var (p, id) = manholeProject()
        p.insertBlock(id, at: BlockPlacement(position: Point2D(x: 20, y: 30), scale: Vector2D(dx: 1, dy: 1), rotation: 0.25), attributes: [AttributeValue(tag: "ID", value: "MH-12")], layer: "MH")
        let text = DXFWriter.write(project: p)
        XCTAssertTrue(text.contains("\nBLOCKS\n")); XCTAssertTrue(text.contains("\nINSERT\n")); XCTAssertTrue(text.contains("\nATTRIB\n")); XCTAssertTrue(text.contains("\nATTDEF\n"))
        let r = try DXFReader.read(text: text)
        XCTAssertEqual(r.blocks.count, 1)
        XCTAssertEqual(r.blocks[0].entities.count, 3)
        XCTAssertEqual(r.blocks[0].attributes.map(\.tag), ["ID"])
        XCTAssertEqual(r.blocks[0].entities[1].color, DrawingEntity.byBlockColor)
        let ins = try XCTUnwrap(r.entities.first { $0.geometry.isInsert })
        guard case .insert(let bid, let pl, let values) = ins.geometry else { return XCTFail() }
        XCTAssertEqual(bid, r.blocks[0].id)
        XCTAssertEqual(pl.position.y, 30, accuracy: 1e-6); XCTAssertEqual(pl.rotation, 0.25, accuracy: 1e-6)
        XCTAssertEqual(values, [AttributeValue(tag: "ID", value: "MH-12")])
        XCTAssertEqual(ins.layer, "MH")
    }

    func testCodecRoundTripAndLegacyDecode() throws {
        var (p, id) = manholeProject()
        p.insertBlock(id, at: BlockPlacement(position: Point2D(x: 1, y: 2)))
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.formatVersion, Project.formatVersion)
        let old = try ProjectCodec.decode(Data("{\"formatVersion\":4,\"name\":\"x\",\"linearUnit\":\"meter\"}".utf8))
        XCTAssertTrue(old.blocks.isEmpty)
    }
}
