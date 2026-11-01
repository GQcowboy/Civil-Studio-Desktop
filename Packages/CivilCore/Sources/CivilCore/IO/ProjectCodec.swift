import Foundation

/// JSON document format for `.civilstudio` files.
public enum ProjectCodec {
    public static let fileExtension = "civilstudio"

    public static func encode(_ project: Project) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(project)
    }

    public static func decode(_ data: Data) throws -> Project {
        try JSONDecoder().decode(Project.self, from: data)
    }
}
