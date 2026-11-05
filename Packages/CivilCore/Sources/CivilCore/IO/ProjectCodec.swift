import Foundation

/// Civil Studio's own drawing format, `.civil`.
///
/// A `.civil` file is a binary container, not a text file: a fixed header,
/// then a sequence of typed chunks (the same idea as PNG or RIFF), each with
/// a CRC-32 so corruption is detected before anything is decoded.
///
///     offset  size  field
///     0       4     magic "CIVL"
///     4       2     container major version (readers reject a newer major)
///     6       2     container minor version (additive; readers ignore unknown chunks)
///     8       4     flags (bit 0: payload compressed)
///     12      4     header CRC-32 of bytes 0–11
///     16      …     chunks: 4-char type, UInt32 length, payload, UInt32 CRC-32 of type+payload
///
/// Chunks written today:
///   `META` – small plain JSON summary (name, unit, format versions, object
///            counts, save date) so the Finder/CLI can describe a drawing
///            without inflating it.
///   `PROJ` – the project, LZFSE-compressed JSON (the same schema as
///            `Project`'s `formatVersion`). Flags byte: compression (0 none,
///            1 LZFSE, 2 zlib).
///   `END ` – terminator with the total payload CRC.
///
/// Legacy `.civilstudio` files (plain JSON) are still read; `decode` sniffs
/// the magic, so every reader handles both.
public enum ProjectCodec {
    /// The native extension.
    public static let fileExtension = "civil"
    /// The pre-0.2 plain-JSON extension, still readable.
    public static let legacyFileExtension = "civilstudio"
    public static let magic: [UInt8] = Array("CIVL".utf8)
    public static let containerMajor: UInt16 = 1
    public static let containerMinor: UInt16 = 0

    public enum PayloadCompression: UInt8 { case none = 0, lzfse = 1, zlib = 2 }

    public enum CodecError: Error, LocalizedError, Equatable {
        case notACivilFile
        case newerContainer(major: UInt16)
        case corrupt(String)
        case missingProject

        public var errorDescription: String? {
            switch self {
            case .notACivilFile: return "This is not a Civil Studio drawing."
            case .newerContainer(let m): return "This drawing was saved by a newer Civil Studio (container version \(m)). Update the app to open it."
            case .corrupt(let what): return "The drawing file is damaged (\(what))."
            case .missingProject: return "The drawing file has no project data."
            }
        }
    }

    /// The summary stored in the `META` chunk.
    public struct Summary: Codable, Equatable {
        public var name: String
        public var linearUnit: LinearUnit
        public var formatVersion: Int
        public var application: String
        public var savedAt: Date
        public var points: Int
        public var surfaces: Int
        public var alignments: Int
        public var sites: Int
        public var corridors: Int
        public var pipeNetworks: Int
        public var entities: Int
        public var coordinateSystem: String?
        public var blocks: Int
        public var xrefs: Int
        public var pdfUnderlays: Int
        public var pointClouds: Int

        public init(_ p: Project, application: String = "Civil Studio Desktop", savedAt: Date = Date()) {
            name = p.name; linearUnit = p.linearUnit; formatVersion = p.formatVersion; self.application = application; self.savedAt = savedAt
            points = p.points.count; surfaces = p.surfaces.count; alignments = p.alignments.count; sites = p.sites.count
            corridors = p.corridors.count; pipeNetworks = p.pipeNetworks.count; entities = p.entities.count
            coordinateSystem = p.geoLocation?.systemCode ?? p.geoLocation?.name
            blocks = p.blocks.count; xrefs = p.xrefs.count; pdfUnderlays = p.pdfUnderlays.count; pointClouds = p.pointClouds.count
        }

        private enum CodingKeys: String, CodingKey { case name, linearUnit, formatVersion, application, savedAt, points, surfaces, alignments, sites, corridors, pipeNetworks, entities, coordinateSystem, blocks, xrefs, pdfUnderlays, pointClouds }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            linearUnit = try c.decode(LinearUnit.self, forKey: .linearUnit)
            formatVersion = try c.decode(Int.self, forKey: .formatVersion)
            application = try c.decode(String.self, forKey: .application)
            savedAt = try c.decode(Date.self, forKey: .savedAt)
            points = try c.decode(Int.self, forKey: .points); surfaces = try c.decode(Int.self, forKey: .surfaces)
            alignments = try c.decode(Int.self, forKey: .alignments); sites = try c.decode(Int.self, forKey: .sites)
            corridors = try c.decode(Int.self, forKey: .corridors); pipeNetworks = try c.decode(Int.self, forKey: .pipeNetworks)
            entities = try c.decode(Int.self, forKey: .entities)
            coordinateSystem = try c.decodeIfPresent(String.self, forKey: .coordinateSystem)
            blocks = try c.decodeIfPresent(Int.self, forKey: .blocks) ?? 0
            xrefs = try c.decodeIfPresent(Int.self, forKey: .xrefs) ?? 0
            pdfUnderlays = try c.decodeIfPresent(Int.self, forKey: .pdfUnderlays) ?? 0
            pointClouds = try c.decodeIfPresent(Int.self, forKey: .pointClouds) ?? 0
        }
    }

    // MARK: Public API

    /// Encodes a project as a `.civil` container.
    public static func encode(_ project: Project, compression: PayloadCompression = .lzfse) throws -> Data {
        let json = try encodeJSON(project)
        var out = Data()
        out.append(contentsOf: magic)
        out.append(le(containerMajor)); out.append(le(containerMinor))
        out.append(le(UInt32(compression == .none ? 0 : 1)))
        out.append(le(crc32(out)))

        let meta = try JSONEncoder.iso.encode(Summary(project))
        appendChunk(&out, type: "META", payload: meta)

        var proj = Data([compression.rawValue])
        proj.append(try compress(json, compression))
        appendChunk(&out, type: "PROJ", payload: proj)

        appendChunk(&out, type: "END ", payload: le(crc32(json)))
        return out
    }

    /// The project as plain JSON (the legacy `.civilstudio` format and the
    /// payload inside `.civil`).
    public static func encodeJSON(_ project: Project) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(project)
    }

    /// Decodes either a `.civil` container or legacy plain JSON.
    public static func decode(_ data: Data) throws -> Project {
        if isContainer(data) { return try decodeContainer(data).project }
        guard let first = data.first(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }), first == UInt8(ascii: "{") else {
            throw CodecError.notACivilFile
        }
        return try JSONDecoder().decode(Project.self, from: data)
    }

    /// Reads just the `META` chunk of a `.civil` file (no inflate); nil for
    /// legacy JSON files.
    public static func summary(of data: Data) throws -> Summary? {
        guard isContainer(data) else { return nil }
        return try decodeContainer(data, projectNeeded: false).summary
    }

    public static func isContainer(_ data: Data) -> Bool {
        data.count >= 16 && Array(data.prefix(4)) == magic
    }

    /// True when the path ends with a readable drawing extension.
    public static func isDrawingExtension(_ ext: String) -> Bool {
        let e = ext.lowercased()
        return e == fileExtension || e == legacyFileExtension
    }

    // MARK: Container

    private static func decodeContainer(_ data: Data, projectNeeded: Bool = true) throws -> (project: Project, summary: Summary?) {
        guard isContainer(data) else { throw CodecError.notACivilFile }
        let major: UInt16 = readLE(data, 4), flags: UInt32 = readLE(data, 8), headerCRC: UInt32 = readLE(data, 12)
        guard crc32(data.subdata(in: 0..<12)) == headerCRC else { throw CodecError.corrupt("header checksum") }
        guard major <= containerMajor else { throw CodecError.newerContainer(major: major) }
        _ = flags
        var summary: Summary?
        var project: Project?
        var endCRC: UInt32?, jsonCRC: UInt32?
        var offset = 16
        while offset + 8 <= data.count {
            let type = String(decoding: data.subdata(in: offset..<offset + 4), as: UTF8.self)
            let length = Int(readLE(data, offset + 4) as UInt32)
            let payloadStart = offset + 8, payloadEnd = payloadStart + length
            guard payloadEnd + 4 <= data.count else { throw CodecError.corrupt("truncated \(type) chunk") }
            let payload = data.subdata(in: payloadStart..<payloadEnd)
            let stored: UInt32 = readLE(data, payloadEnd)
            var check = data.subdata(in: offset..<offset + 4); check.append(payload)
            guard crc32(check) == stored else { throw CodecError.corrupt("\(type) chunk checksum") }
            switch type {
            case "META":
                summary = try? JSONDecoder.iso.decode(Summary.self, from: payload)
            case "PROJ" where projectNeeded:
                guard let c = payload.first, let comp = PayloadCompression(rawValue: c) else { throw CodecError.corrupt("unknown compression") }
                let json = try inflate(payload.dropFirst(), comp)
                jsonCRC = crc32(json)
                project = try JSONDecoder().decode(Project.self, from: json)
            case "END ":
                endCRC = readLE(payload, 0)
            default:
                break // unknown chunk from a newer minor version: skipped
            }
            offset = payloadEnd + 4
            if type == "END " { break }
        }
        if let e = endCRC, let j = jsonCRC, e != j { throw CodecError.corrupt("project checksum") }
        if projectNeeded {
            guard let p = project else { throw CodecError.missingProject }
            return (p, summary)
        }
        return (Project(), summary)
    }

    private static func appendChunk(_ out: inout Data, type: String, payload: Data) {
        var body = Data(type.utf8.prefix(4)); body.append(payload)
        out.append(body.prefix(4))
        out.append(le(UInt32(payload.count)))
        out.append(payload)
        out.append(le(crc32(body)))
    }

    private static func compress(_ data: Data, _ c: PayloadCompression) throws -> Data {
        switch c {
        case .none: return data
        case .lzfse: return try (data as NSData).compressed(using: .lzfse) as Data
        case .zlib: return try (data as NSData).compressed(using: .zlib) as Data
        }
    }

    private static func inflate(_ data: Data, _ c: PayloadCompression) throws -> Data {
        do {
            switch c {
            case .none: return Data(data)
            case .lzfse: return try (Data(data) as NSData).decompressed(using: .lzfse) as Data
            case .zlib: return try (Data(data) as NSData).decompressed(using: .zlib) as Data
            }
        } catch { throw CodecError.corrupt("compressed project data") }
    }

    // MARK: Little-endian helpers and CRC-32

    private static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    private static func readLE<T: FixedWidthInteger>(_ data: Data, _ offset: Int) -> T {
        var v: T = 0
        let n = MemoryLayout<T>.size
        guard offset + n <= data.count else { return 0 }
        withUnsafeMutableBytes(of: &v) { dst in data.copyBytes(to: dst, from: offset..<offset + n) }
        return T(littleEndian: v)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }
}

private extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
