import Foundation

/// A user-defined point cloud class (the classification layers of Trimble
/// RealWorks and similar tools): one of LAS's user-definable codes (64–255)
/// with a name and a colour. Classes belong to the drawing, so every cloud
/// lists them, selections can be added to them and the class filter can show
/// or hide them like the standard ASPRS classes.
public struct PointCloudClassDefinition: Identifiable, Codable, Hashable, Sendable {
    public var code: Int
    public var name: String
    /// ACI colour.
    public var color: Int
    public var id: Int { code }

    public init(code: Int, name: String, color: Int) { self.code = code; self.name = name; self.color = color }

    /// LAS 1.4 leaves these codes to the user.
    public static let userCodes = 64...255
    /// ACI colours handed to new classes in turn.
    public static let palette = [6, 4, 2, 200, 140, 1, 3, 210, 50, 110, 170, 230]
}

extension PointCloudStyle {
    /// The named ASPRS classes, without the reserved codes.
    public static let standardClassCodes: [Int] = classificationNames.filter { $0.value != "Reserved" }.keys.sorted()
}

extension Project {
    public func pointCloudClass(code: Int) -> PointCloudClassDefinition? { pointCloudClasses.first { $0.code == code } }

    /// A class's name: the user's, the ASPRS name, or "Class n".
    public func pointCloudClassName(_ code: Int) -> String {
        pointCloudClass(code: code)?.name ?? PointCloudStyle.classificationNames[code] ?? "Class \(code)"
    }

    /// The first free user code, nil when all 192 are taken.
    public var nextPointCloudClassCode: Int? {
        PointCloudClassDefinition.userCodes.first { code in !pointCloudClasses.contains { $0.code == code } }
    }

    /// Adds a user class with the next free code (a unique name; a palette colour unless given).
    @discardableResult
    public mutating func addPointCloudClass(name: String, color: Int? = nil) -> PointCloudClassDefinition? {
        guard let code = nextPointCloudClassCode else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var unique = trimmed.isEmpty ? "Class \(code)" : trimmed
        var n = 2
        while pointCloudClasses.contains(where: { $0.name.caseInsensitiveCompare(unique) == .orderedSame }) { unique = "\(trimmed.isEmpty ? "Class \(code)" : trimmed) \(n)"; n += 1 }
        let def = PointCloudClassDefinition(code: code, name: unique, color: color ?? PointCloudClassDefinition.palette[pointCloudClasses.count % PointCloudClassDefinition.palette.count])
        pointCloudClasses.append(def)
        return def
    }

    /// Removes a user class with the regions that assign points to it; those
    /// points fall back to the file's classes.
    public mutating func removePointCloudClass(code: Int) {
        pointCloudClasses.removeAll { $0.code == code }
        for i in pointClouds.indices {
            pointClouds[i].classRegions.removeAll { $0.toClass == code }
            pointClouds[i].style.hiddenClasses.remove(code)
            pointClouds[i].style.classificationColors[code] = nil
        }
    }

    /// The cloud as it is drawn: the drawing's class colours fill in wherever
    /// the cloud's own style sets none.
    public func displayed(_ c: PointCloud) -> PointCloud {
        guard !pointCloudClasses.isEmpty else { return c }
        var out = c
        for d in pointCloudClasses where out.style.classificationColors[d.code] == nil { out.style.classificationColors[d.code] = d.color }
        return out
    }

    /// The colour a class shows with on a cloud (ACI).
    public func pointCloudClassColor(_ code: Int, on c: PointCloud?) -> Int {
        if let s = c?.style.classificationColors[code] { return s }
        return pointCloudClass(code: code)?.color ?? PointCloudStyle.defaultClassificationColors[code] ?? 7
    }

    /// The classes to list for a cloud: the standard ones, the drawing's own,
    /// and any other code the cloud's regions, colours or filter mention
    /// (plus `extra`, such as the codes found in the file).
    public func pointCloudClassCodes(for c: PointCloud?, extra: Set<Int> = []) -> [Int] {
        var codes = Set(PointCloudStyle.standardClassCodes).union(pointCloudClasses.map(\.code)).union(extra)
        if let c {
            codes.formUnion(c.classRegions.map(\.toClass))
            codes.formUnion(c.style.classificationColors.keys)
            if c.style.classFilter == .custom, c.style.hiddenClasses.count < 128 { codes.formUnion(c.style.hiddenClasses) }
        }
        return codes.sorted()
    }
}
