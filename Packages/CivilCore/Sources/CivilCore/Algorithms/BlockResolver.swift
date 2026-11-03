import Foundation

/// Turns block references into world-space entities (what the plan view,
/// hit testing, snapping, the 3D view and EXPLODE work from).
public enum BlockResolver {
    public static let maximumDepth = 12

    /// The world-space entities drawn for `insert` (an empty array for a
    /// missing block; non-insert entities come back as themselves). Nested
    /// inserts recurse; cycles and depth are bounded.
    public static func resolve(_ insert: DrawingEntity, in project: Project, depth: Int = 0, visiting: Set<UUID> = []) -> [DrawingEntity] {
        guard case .insert(let blockID, let placement, let values) = insert.geometry else { return [insert] }
        guard depth < maximumDepth, !visiting.contains(blockID), let def = project.block(id: blockID) else { return [] }
        let t = placement.transform(basePoint: def.basePoint)
        var out: [DrawingEntity] = []
        var visiting = visiting; visiting.insert(blockID)
        for e in def.entities {
            var child = substituted(e, insert: insert)
            if case .attributeDefinition = child.geometry { continue }   // definitions inside a block are rendered from the values below
            child = t.applyExact(child)
            child.elevation += insert.elevation
            if child.geometry.isInsert {
                out.append(contentsOf: resolve(child, in: project, depth: depth + 1, visiting: visiting))
            } else {
                out.append(child)
            }
        }
        for a in def.attributes where !a.isInvisible {
            let value = a.isConstant ? a.defaultValue : (values.first { $0.tag == a.tag }?.value ?? a.defaultValue)
            guard !value.isEmpty else { continue }
            let text = DrawingEntity(id: attributeEntityID(insert.id, a.id), layer: insert.layer, color: insert.color == DrawingEntity.byBlockColor ? nil : insert.color, elevation: insert.elevation,
                                     geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: value))
            out.append(t.apply(text))
        }
        return out
    }

    /// EXPLODE one level: the block's entities in world space with fresh ids;
    /// attribute values become plain text.
    public static func explode(_ insert: DrawingEntity, in project: Project) -> [DrawingEntity] {
        guard case .insert(let blockID, let placement, let values) = insert.geometry, let def = project.block(id: blockID) else { return [] }
        let t = placement.transform(basePoint: def.basePoint)
        var out: [DrawingEntity] = []
        for e in def.entities {
            if case .attributeDefinition = e.geometry { continue }
            var child = t.applyExact(substituted(e, insert: insert))
            child.id = UUID()
            child.elevation += insert.elevation
            out.append(child)
        }
        for a in def.attributes where !a.isInvisible {
            let value = a.isConstant ? a.defaultValue : (values.first { $0.tag == a.tag }?.value ?? a.defaultValue)
            guard !value.isEmpty else { continue }
            out.append(t.apply(DrawingEntity(layer: insert.layer, color: insert.color == DrawingEntity.byBlockColor ? nil : insert.color, elevation: insert.elevation, geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: value))))
        }
        return out
    }

    /// Layer "0" and ByBlock colour/linetype take the insert's own.
    static func substituted(_ e: DrawingEntity, insert: DrawingEntity) -> DrawingEntity {
        var out = e
        if e.layer == "0" { out.layer = insert.layer }
        if e.isByBlockColor { out.color = insert.color }
        if e.isByBlockLinetype { out.linetype = insert.linetype }
        return out
    }

    /// Stable id for an attribute's rendered text so previews and caches can match it.
    static func attributeEntityID(_ insert: UUID, _ attribute: UUID) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        let a = insert.uuid, b = attribute.uuid
        let ab: [UInt8] = [a.0, a.1, a.2, a.3, a.4, a.5, a.6, a.7, a.8, a.9, a.10, a.11, a.12, a.13, a.14, a.15]
        let bb: [UInt8] = [b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7, b.8, b.9, b.10, b.11, b.12, b.13, b.14, b.15]
        for i in 0..<16 { bytes[i] = ab[i] ^ bb[(i + 7) % 16] }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// BLOCK: makes a definition from model-space entities, moving them into
    /// block space (base point at the origin); attribute definitions become
    /// the block's attributes.
    public static func define(name: String, basePoint: Point2D, from entities: [DrawingEntity], description: String = "") -> BlockDefinition {
        var def = BlockDefinition(name: name, description: description, basePoint: .zero)
        let t = Transform2D.translation(Vector2D(dx: -basePoint.x, dy: -basePoint.y))
        for e in entities {
            if case .attributeDefinition(var a) = e.geometry {
                a.insertion = t.apply(a.insertion)
                def.attributes.append(a)
            } else {
                var c = t.apply(e); c.id = UUID()
                def.entities.append(c)
            }
        }
        return def
    }

    /// The block as model-space entities for the block editor (base point at
    /// the origin; attribute definitions come back as ATTDEF entities).
    public static func editingEntities(of def: BlockDefinition) -> [DrawingEntity] {
        let t = Transform2D.translation(Vector2D(dx: -def.basePoint.x, dy: -def.basePoint.y))
        var out = def.entities.map { t.apply($0) }
        for a in def.attributes {
            var a = a; a.insertion = t.apply(a.insertion)
            out.append(DrawingEntity(layer: "0", geometry: .attributeDefinition(a)))
        }
        return out
    }
}
