import Foundation

/// An attribute definition (`AcDbAttributeDefinition`, ATTDEF): a named text
/// slot in a block that every insert fills with its own value.
public struct AttributeDefinition: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// Tag, upper-case and without spaces as AutoCAD requires.
    public var tag: String
    public var prompt: String
    public var defaultValue: String
    public var insertion: Point2D
    public var height: Double
    public var rotation: Double
    /// Invisible attributes carry data but are not drawn.
    public var isInvisible: Bool
    /// Constant attributes always show the default and are not prompted for.
    public var isConstant: Bool

    public init(id: UUID = UUID(), tag: String, prompt: String = "", defaultValue: String = "", insertion: Point2D = .zero, height: Double = 2.5, rotation: Double = 0, isInvisible: Bool = false, isConstant: Bool = false) {
        self.id = id
        self.tag = AttributeDefinition.normalized(tag)
        self.prompt = prompt
        self.defaultValue = defaultValue
        self.insertion = insertion
        self.height = height
        self.rotation = rotation
        self.isInvisible = isInvisible
        self.isConstant = isConstant
    }

    /// AutoCAD tag rules: upper case, no spaces.
    public static func normalized(_ tag: String) -> String {
        tag.uppercased().replacingOccurrences(of: " ", with: "_")
    }
}

/// One attribute's value on a block reference.
public struct AttributeValue: Hashable, Codable, Sendable {
    public var tag: String
    public var value: String
    public init(tag: String, value: String) { self.tag = AttributeDefinition.normalized(tag); self.value = value }
}

/// A block definition (`AcDbBlockTableRecord`): named geometry in its own
/// coordinate space, placed by `EntityGeometry.insert` references.
public struct BlockDefinition: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    /// Point in block space that lands on the insertion point.
    public var basePoint: Point2D
    /// Block-space entities. Layer "0" and ByBlock colour/linetype follow the insert.
    public var entities: [DrawingEntity]
    public var attributes: [AttributeDefinition]

    public init(id: UUID = UUID(), name: String, description: String = "", basePoint: Point2D = .zero, entities: [DrawingEntity] = [], attributes: [AttributeDefinition] = []) {
        self.id = id
        self.name = name
        self.description = description
        self.basePoint = basePoint
        self.entities = entities
        self.attributes = attributes
    }

    /// AutoCAD's anonymous blocks (`*D12` dimensions, `*U3` dynamic block
    /// instances, `*X` hatches) are hidden from the block lists.
    public var isAnonymous: Bool { name.hasPrefix("*") }

    /// Extents of the block-space geometry (attribute text included).
    public var bounds: Bounds2D? {
        var b: Bounds2D? = nil
        for e in entities { b = Bounds2D.union(b, e.bounds) }
        for a in attributes where !a.isInvisible {
            b = Bounds2D.union(b, DrawingEntity(geometry: .text(insertion: a.insertion, height: a.height, rotation: a.rotation, value: a.defaultValue.isEmpty ? a.tag : a.defaultValue)).bounds)
        }
        return b
    }

    /// Block names are case-insensitive, like layer names.
    public func matches(name other: String) -> Bool { name.caseInsensitiveCompare(other) == .orderedSame }

    /// The definition in another drawing unit (entities, base point and attribute text scaled).
    public func scaled(by k: Double) -> BlockDefinition {
        guard abs(k - 1) > 1e-12 else { return self }
        var out = self
        let t = Transform2D.scaling(k, about: .zero)
        out.basePoint = t.apply(basePoint)
        out.entities = entities.map { t.apply($0) }
        out.attributes = attributes.map { var a = $0; a.insertion = t.apply(a.insertion); a.height *= k; return a }
        return out
    }

    /// The attribute values a fresh insert of this block starts with.
    public var defaultAttributeValues: [AttributeValue] { attributes.map { AttributeValue(tag: $0.tag, value: $0.defaultValue) } }
}

/// The reference parameters of an `EntityGeometry.insert`, kept together so
/// the plan transform can be built in one place.
public struct BlockPlacement: Hashable, Codable, Sendable {
    public var position: Point2D
    /// X and Y scale; a negative X scale is a mirrored insert.
    public var scale: Vector2D
    public var rotation: Double

    public init(position: Point2D, scale: Vector2D = Vector2D(dx: 1, dy: 1), rotation: Double = 0) {
        self.position = position; self.scale = scale; self.rotation = rotation
    }

    /// Block space → world: subtract the base point, scale, rotate, translate.
    public func transform(basePoint: Point2D) -> Transform2D {
        Transform2D.translation(Vector2D(dx: -basePoint.x, dy: -basePoint.y))
            .concatenated(Transform2D(a: scale.dx, b: 0, c: 0, d: scale.dy))
            .concatenated(.rotation(angle: rotation, about: .zero))
            .concatenated(.translation(Vector2D(dx: position.x, dy: position.y)))
    }

    /// The placement after a plan transform (MOVE/ROTATE/SCALE/MIRROR): the
    /// transformed basis vectors give the new rotation and scales; a
    /// reflection flips the Y scale, which is what AutoCAD's MIRROR does.
    public func applying(_ t: Transform2D) -> BlockPlacement {
        let cs = cos(rotation), sn = sin(rotation)
        let xAxis = t.apply(Vector2D(dx: cs * scale.dx, dy: sn * scale.dx))
        let yAxis = t.apply(Vector2D(dx: -sn * scale.dy, dy: cs * scale.dy))
        // Keep the X scale positive; the handedness of the new frame decides the Y sign.
        let sy = (xAxis.cross(yAxis) < 0 ? -1.0 : 1.0) * yAxis.length
        return BlockPlacement(position: t.apply(position), scale: Vector2D(dx: xAxis.length, dy: sy), rotation: xAxis.angle)
    }

    public var isUniformlyScaled: Bool { abs(abs(scale.dx) - abs(scale.dy)) < 1e-12 }
}
