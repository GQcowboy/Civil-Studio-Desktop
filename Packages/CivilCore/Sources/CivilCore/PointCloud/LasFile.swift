import Foundation
import LazPerf

// LAS / LAZ / COPC reading. The file is memory-mapped and read lazily: the
// header and VLRs up front, chunk table and COPC hierarchy on demand, point
// records per chunk or per octree node. Point records are kept as the raw
// LAS bytes (so re-encoding is lossless, extra bytes included) and decoded
// into `PointBlock` columns only where the app needs values.

public enum LasError: Error, LocalizedError, Equatable {
    case notALasFile
    case unsupported(String)
    case corrupt(String)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notALasFile: return "This is not a LAS or LAZ point cloud file."
        case .unsupported(let s): return "Unsupported point cloud: \(s)."
        case .corrupt(let s): return "The point cloud file is damaged (\(s))."
        case .decodeFailed(let s): return "Could not decode point data (\(s))."
        }
    }
}

/// The LAS public header block (1.2 to 1.4).
public struct LasHeader: Hashable, Sendable {
    public var versionMajor: UInt8 = 1
    public var versionMinor: UInt8 = 4
    public var fileSourceID: UInt16 = 0
    public var globalEncoding: UInt16 = 0
    public var projectGUID: [UInt8] = Array(repeating: 0, count: 16)
    public var systemIdentifier: String = ""
    public var generatingSoftware: String = ""
    public var creationDay: UInt16 = 0
    public var creationYear: UInt16 = 0
    public var headerSize: UInt16 = 375
    public var pointDataOffset: UInt32 = 0
    public var vlrCount: UInt32 = 0
    /// Point data record format with the LAZ compression bit stripped.
    public var pointFormat: UInt8 = 6
    public var isCompressed: Bool = false
    public var recordLength: UInt16 = 30
    public var pointCount: UInt64 = 0
    public var pointsByReturn: [UInt64] = Array(repeating: 0, count: 15)
    public var scale = Point3D(x: 0.01, y: 0.01, z: 0.01)
    public var offset = Point3D(x: 0, y: 0, z: 0)
    public var min = Point3D(x: 0, y: 0, z: 0)
    public var max = Point3D(x: 0, y: 0, z: 0)
    public var waveformOffset: UInt64 = 0
    public var evlrOffset: UInt64 = 0
    public var evlrCount: UInt32 = 0

    public init() {}

    public var version: String { "\(versionMajor).\(versionMinor)" }
    public var layout: LasPointLayout { LasPointLayout(format: Int(pointFormat)) }
    /// Extra bytes per record beyond the format's fixed fields.
    public var extraBytes: Int { Swift.max(0, Int(recordLength) - layout.baseSize) }

    /// Scaled integer → coordinate.
    public func coordinate(x: Int32, y: Int32, z: Int32) -> Point3D {
        Point3D(x: Double(x) * scale.x + offset.x, y: Double(y) * scale.y + offset.y, z: Double(z) * scale.z + offset.z)
    }
    /// Coordinate → scaled integer (rounded).
    public func integer(_ p: Point3D) -> (Int32, Int32, Int32) {
        (Int32(((p.x - offset.x) / scale.x).rounded()), Int32(((p.y - offset.y) / scale.y).rounded()), Int32(((p.z - offset.z) / scale.z).rounded()))
    }
}

/// Byte layout of the fixed fields of a point data record format.
public struct LasPointLayout: Hashable, Sendable {
    public let format: Int
    public init(format: Int) { self.format = format }

    public static let baseSizes = [20, 28, 26, 34, 57, 63, 30, 36, 38, 59, 67]
    public var baseSize: Int { format < LasPointLayout.baseSizes.count ? LasPointLayout.baseSizes[format] : 0 }
    public var isValid: Bool { format >= 0 && format <= 10 }
    public var isExtended: Bool { format >= 6 }
    public var hasWaveform: Bool { format == 4 || format == 5 || format == 9 || format == 10 }
    public var intensityOffset: Int { 12 }
    public var classificationOffset: Int { isExtended ? 16 : 15 }
    public var classificationMask: UInt8 { isExtended ? 0xFF : 0x1F }
    public var rgbOffset: Int? {
        switch format {
        case 2: return 20
        case 3, 5: return 28
        case 7, 8, 10: return 30
        default: return nil
        }
    }
    public var gpsTimeOffset: Int? {
        switch format {
        case 1, 3, 4, 5: return 20
        case 6, 7, 8, 9, 10: return 22
        default: return nil
        }
    }
    /// The COPC-legal (6/7/8) format that carries this format's fields.
    public var copcFormat: Int {
        switch format {
        case 0, 1, 4, 6, 9: return 6
        case 2, 3, 5, 7, 10: return 7
        default: return 8
        }
    }
}

/// A variable-length record (VLR or EVLR) with its payload location.
public struct LasVLR: Hashable, Sendable {
    public var userID: String
    public var recordID: UInt16
    public var description: String
    public var payloadOffset: Int
    public var payloadLength: Int
    public var isExtended: Bool
}

/// One LAZ chunk (or, for uncompressed LAS, one synthetic block of records).
public struct LasChunk: Hashable, Sendable {
    public var offset: Int
    public var byteSize: Int
    public var pointCount: Int
}

/// COPC `info` VLR (user "copc", record 1).
public struct CopcInfo: Hashable, Sendable {
    public var center: Point3D
    public var halfSize: Double
    public var spacing: Double
    public var rootHierarchyOffset: UInt64
    public var rootHierarchySize: UInt64
    public var gpsTimeMinimum: Double
    public var gpsTimeMaximum: Double

    public init(center: Point3D, halfSize: Double, spacing: Double, rootHierarchyOffset: UInt64 = 0, rootHierarchySize: UInt64 = 0, gpsTimeMinimum: Double = 0, gpsTimeMaximum: Double = 0) {
        self.center = center; self.halfSize = halfSize; self.spacing = spacing
        self.rootHierarchyOffset = rootHierarchyOffset; self.rootHierarchySize = rootHierarchySize
        self.gpsTimeMinimum = gpsTimeMinimum; self.gpsTimeMaximum = gpsTimeMaximum
    }

    public static let payloadLength = 160
    public static let userID = "copc"
    public static let recordID: UInt16 = 1
    public static let hierarchyRecordID: UInt16 = 1000

    public var payload: Data {
        var d = Data(capacity: CopcInfo.payloadLength)
        d.appendLE(center.x); d.appendLE(center.y); d.appendLE(center.z)
        d.appendLE(halfSize); d.appendLE(spacing)
        d.appendLE(rootHierarchyOffset); d.appendLE(rootHierarchySize)
        d.appendLE(gpsTimeMinimum); d.appendLE(gpsTimeMaximum)
        d.append(Data(count: 11 * 8))
        return d
    }

    init?(payload: Data) {
        guard payload.count >= CopcInfo.payloadLength else { return nil }
        center = Point3D(x: payload.le(0), y: payload.le(8), z: payload.le(16))
        halfSize = payload.le(24); spacing = payload.le(32)
        rootHierarchyOffset = payload.le(40); rootHierarchySize = payload.le(48)
        gpsTimeMinimum = payload.le(56); gpsTimeMaximum = payload.le(64)
    }

    /// Cube of the octree node `key`.
    public func bounds(of key: VoxelKey) -> (min: Point3D, max: Point3D) {
        let size = 2 * halfSize / Double(1 << key.level)
        let minX = center.x - halfSize + Double(key.x) * size
        let minY = center.y - halfSize + Double(key.y) * size
        let minZ = center.z - halfSize + Double(key.z) * size
        return (Point3D(x: minX, y: minY, z: minZ), Point3D(x: minX + size, y: minY + size, z: minZ + size))
    }
}

/// Octree node address (COPC / Entwine `Depth-X-Y-Z`).
public struct VoxelKey: Hashable, Sendable, Comparable, CustomStringConvertible {
    public var level: Int32
    public var x: Int32
    public var y: Int32
    public var z: Int32

    public init(level: Int32, x: Int32, y: Int32, z: Int32) { self.level = level; self.x = x; self.y = y; self.z = z }
    public static let root = VoxelKey(level: 0, x: 0, y: 0, z: 0)
    public var parent: VoxelKey? { level == 0 ? nil : VoxelKey(level: level - 1, x: x >> 1, y: y >> 1, z: z >> 1) }
    public func child(_ i: Int) -> VoxelKey { VoxelKey(level: level + 1, x: x * 2 + Int32(i & 1), y: y * 2 + Int32((i >> 1) & 1), z: z * 2 + Int32((i >> 2) & 1)) }
    public var children: [VoxelKey] { (0..<8).map { child($0) } }
    public var description: String { "\(level)-\(x)-\(y)-\(z)" }
    public static func < (a: VoxelKey, b: VoxelKey) -> Bool {
        if a.level != b.level { return a.level < b.level }
        if a.x != b.x { return a.x < b.x }
        if a.y != b.y { return a.y < b.y }
        return a.z < b.z
    }
}

/// One entry of the COPC hierarchy: where a node's points live.
public struct CopcEntry: Hashable, Sendable {
    public var key: VoxelKey
    public var offset: UInt64
    public var byteSize: Int32
    /// Points in the node's chunk; -1 marks a child hierarchy page, 0 an empty node.
    public var pointCount: Int32

    public init(key: VoxelKey, offset: UInt64, byteSize: Int32, pointCount: Int32) { self.key = key; self.offset = offset; self.byteSize = byteSize; self.pointCount = pointCount }
    public static let byteLength = 32

    public var payload: Data {
        var d = Data(capacity: 32)
        d.appendLE(key.level); d.appendLE(key.x); d.appendLE(key.y); d.appendLE(key.z)
        d.appendLE(offset); d.appendLE(byteSize); d.appendLE(pointCount)
        return d
    }
}

/// Decoded point columns for a block of records.
public struct PointBlock: Sendable {
    public var count: Int
    /// Scaled integer coordinates, 3 per point (x, y, z), in the file's scale/offset.
    public var xyz: [Int32]
    public var intensity: [UInt16]
    public var classification: [UInt8]
    /// 16-bit RGB, 3 per point, when the format carries colour.
    public var rgb: [UInt16]?

    public init(count: Int = 0, xyz: [Int32] = [], intensity: [UInt16] = [], classification: [UInt8] = [], rgb: [UInt16]? = nil) {
        self.count = count; self.xyz = xyz; self.intensity = intensity; self.classification = classification; self.rgb = rgb
    }

    public func point(_ i: Int, header h: LasHeader) -> Point3D { h.coordinate(x: xyz[3 * i], y: xyz[3 * i + 1], z: xyz[3 * i + 2]) }
}

/// A memory-mapped LAS, LAZ or COPC file.
public final class LasFile {
    public let url: URL
    public let data: Data
    public let header: LasHeader
    public let vlrs: [LasVLR]
    /// LAZ chunk size from the laszip VLR (0xFFFFFFFF = variable).
    public let lazChunkSize: UInt32?
    public let copc: CopcInfo?
    private var chunkCache: [LasChunk]?
    private var hierarchyCache: [CopcEntry]?
    private let lock = NSLock()

    public static let lazUserID = "laszip encoded"
    public static let lazRecordID: UInt16 = 22204
    public static let variableChunkSize: UInt32 = 0xFFFF_FFFF

    public init(url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url, options: [.alwaysMapped])
        guard data.count >= 227, data.prefix(4) == Data("LASF".utf8) else { throw LasError.notALasFile }
        header = try LasFile.parseHeader(data)
        vlrs = LasFile.parseVLRs(data, header: header)
        if let v = vlrs.first(where: { $0.userID == LasFile.lazUserID && $0.recordID == LasFile.lazRecordID }) {
            let payload = data.subdata(in: v.payloadOffset..<(v.payloadOffset + v.payloadLength))
            var chunk: UInt32 = 0, comp: UInt16 = 0
            let ok = payload.withUnsafeBytes { lzp_laz_vlr_parse($0.bindMemory(to: UInt8.self).baseAddress, payload.count, &chunk, &comp) }
            guard ok == 0 else { throw LasError.corrupt("laszip VLR") }
            lazChunkSize = chunk
        } else {
            lazChunkSize = nil
        }
        if header.isCompressed && lazChunkSize == nil { throw LasError.corrupt("compressed file without a laszip VLR") }
        if let v = vlrs.first(where: { $0.userID == CopcInfo.userID && $0.recordID == CopcInfo.recordID && !$0.isExtended }) {
            copc = CopcInfo(payload: data.subdata(in: v.payloadOffset..<(v.payloadOffset + v.payloadLength)))
        } else {
            copc = nil
        }
        guard header.layout.isValid else { throw LasError.unsupported("point data record format \(header.pointFormat)") }
        if header.layout.hasWaveform && header.isCompressed { throw LasError.unsupported("compressed waveform point formats") }
    }

    public var isCOPC: Bool { copc != nil }
    public var fileSize: Int { data.count }

    // MARK: Header and VLRs

    static func parseHeader(_ d: Data) throws -> LasHeader {
        var h = LasHeader()
        h.fileSourceID = d.le(4); h.globalEncoding = d.le(6)
        h.projectGUID = Array(d[8..<24])
        h.versionMajor = d[24]; h.versionMinor = d[25]
        guard h.versionMajor == 1, h.versionMinor <= 4 else { throw LasError.unsupported("LAS \(h.versionMajor).\(h.versionMinor)") }
        h.systemIdentifier = d.cString(26, 32); h.generatingSoftware = d.cString(58, 32)
        h.creationDay = d.le(90); h.creationYear = d.le(92)
        h.headerSize = d.le(94); h.pointDataOffset = d.le(96); h.vlrCount = d.le(100)
        let fmt: UInt8 = d[104]
        h.isCompressed = fmt & 0x80 != 0
        h.pointFormat = fmt & 0x3F
        h.recordLength = d.le(105)
        let legacyCount: UInt32 = d.le(107)
        h.pointCount = UInt64(legacyCount)
        h.pointsByReturn = (0..<5).map { UInt64(d.le(111 + 4 * $0) as UInt32) } + Array(repeating: 0, count: 10)
        h.scale = Point3D(x: d.le(131), y: d.le(139), z: d.le(147))
        h.offset = Point3D(x: d.le(155), y: d.le(163), z: d.le(171))
        h.max = Point3D(x: d.le(179), y: d.le(195), z: d.le(211))
        h.min = Point3D(x: d.le(187), y: d.le(203), z: d.le(219))
        if h.versionMinor >= 3, h.headerSize >= 235 { h.waveformOffset = d.le(227) }
        if h.versionMinor >= 4, h.headerSize >= 375 {
            h.evlrOffset = d.le(235); h.evlrCount = d.le(243)
            let count64: UInt64 = d.le(247)
            if count64 > 0 { h.pointCount = count64 }
            h.pointsByReturn = (0..<15).map { d.le(255 + 8 * $0) as UInt64 }
        }
        guard Int(h.headerSize) <= d.count, Int(h.pointDataOffset) <= d.count else { throw LasError.corrupt("header offsets") }
        guard h.scale.x > 0, h.scale.y > 0, h.scale.z > 0 else { throw LasError.corrupt("zero scale factor") }
        return h
    }

    static func parseVLRs(_ d: Data, header h: LasHeader) -> [LasVLR] {
        var out: [LasVLR] = []
        var off = Int(h.headerSize)
        for _ in 0..<h.vlrCount {
            guard off + 54 <= d.count else { break }
            let length = Int(d.le(off + 20) as UInt16)
            guard off + 54 + length <= d.count else { break }
            out.append(LasVLR(userID: d.cString(off + 2, 16), recordID: d.le(off + 18), description: d.cString(off + 22, 32), payloadOffset: off + 54, payloadLength: length, isExtended: false))
            off += 54 + length
        }
        if h.evlrCount > 0, h.evlrOffset > 0, Int(h.evlrOffset) < d.count {
            off = Int(h.evlrOffset)
            for _ in 0..<h.evlrCount {
                guard off + 60 <= d.count else { break }
                let length = Int(d.le(off + 20) as UInt64)
                guard length >= 0, off + 60 + length <= d.count else { break }
                out.append(LasVLR(userID: d.cString(off + 2, 16), recordID: d.le(off + 18), description: d.cString(off + 22, 32), payloadOffset: off + 60, payloadLength: length, isExtended: true))
                off += 60 + length
            }
        }
        return out
    }

    public func vlr(user: String, record: UInt16) -> LasVLR? { vlrs.first { $0.userID == user && $0.recordID == record } }
    public func payload(of v: LasVLR) -> Data { data.subdata(in: v.payloadOffset..<(v.payloadOffset + v.payloadLength)) }

    /// Coordinate reference system as WKT (OGC WKT VLR 2112, else PDAL's WKT2 record 4224).
    public var wkt: String? {
        for rid: UInt16 in [2112, 4224] {
            if let v = vlr(user: "LASF_Projection", record: rid) {
                let s = String(decoding: payload(of: v), as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
                if !s.isEmpty { return s }
            }
        }
        return nil
    }

    /// Linear unit of the projected CRS, read from its WKT (nil when unknown or geographic).
    public var crsUnit: LinearUnit? { wkt.flatMap { LasFile.unit(fromWKT: $0) } }

    public static func unit(fromWKT wkt: String) -> LinearUnit? {
        // First UNIT/LENGTHUNIT whose conversion factor is a length (skips the geographic "degree").
        let pattern = #"(?:LENGTH)?UNIT\s*\[\s*"([^"]*)"\s*,\s*([0-9.eE+-]+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = wkt as NSString
        for m in re.matches(in: wkt, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            guard let factor = Double(ns.substring(with: m.range(at: 2))) else { continue }
            if abs(factor - 0.3048006096) < 1e-7 || name.contains("us survey") || name.contains("us_survey") { return .usSurveyFoot }
            if abs(factor - 0.3048) < 1e-7 { return .foot }
            if abs(factor - 1) < 1e-9 && (name.contains("met") || name == "m") { return .meter }
        }
        return nil
    }

    // MARK: Chunks

    /// Point record blocks: LAZ chunks from the chunk table, or 65 536-record
    /// blocks of an uncompressed file.
    public func chunks() throws -> [LasChunk] {
        lock.lock(); defer { lock.unlock() }
        if let c = chunkCache { return c }
        let c = try buildChunks()
        chunkCache = c
        return c
    }

    private func buildChunks() throws -> [LasChunk] {
        let total = Int(header.pointCount)
        let rec = Int(header.recordLength)
        let start = Int(header.pointDataOffset)
        if !header.isCompressed {
            var out: [LasChunk] = []
            var done = 0
            while done < total {
                let n = Swift.min(65_536, total - done)
                guard start + (done + n) * rec <= data.count else { throw LasError.corrupt("truncated point data") }
                out.append(LasChunk(offset: start + done * rec, byteSize: n * rec, pointCount: n))
                done += n
            }
            return out
        }
        guard start + 8 <= data.count else { throw LasError.corrupt("chunk table offset") }
        let tableOffset = Int(data.le(start) as Int64)
        guard tableOffset > 0, tableOffset + 8 <= data.count else { throw LasError.corrupt("chunk table offset") }
        let numChunks = Int(data.le(tableOffset + 4) as UInt32)
        guard numChunks >= 0, numChunks < 50_000_000 else { throw LasError.corrupt("chunk count") }
        let variable = lazChunkSize == LasFile.variableChunkSize
        var counts = [UInt64](repeating: 0, count: numChunks)
        var sizes = [UInt64](repeating: 0, count: numChunks)
        if numChunks > 0 {
            let bodyStart = tableOffset + 8
            let rc = data.withUnsafeBytes { raw -> Int32 in
                let base = raw.bindMemory(to: UInt8.self).baseAddress! + bodyStart
                return lzp_decompress_chunk_table(base, data.count - bodyStart, numChunks, variable ? 1 : 0, &counts, &sizes)
            }
            guard rc == 0 else { throw LasError.corrupt("chunk table") }
        }
        var out: [LasChunk] = []
        out.reserveCapacity(numChunks)
        var off = start + 8
        var remaining = total
        let fixed = Int(lazChunkSize ?? 50_000)
        for i in 0..<numChunks {
            let n = variable ? Int(counts[i]) : Swift.min(fixed, remaining)
            let size = Int(sizes[i])
            guard off + size <= data.count || i == numChunks - 1 else { throw LasError.corrupt("chunk \(i) extends past the file") }
            out.append(LasChunk(offset: off, byteSize: size, pointCount: n))
            off += size
            remaining -= n
        }
        return out
    }

    /// Raw point records of a chunk (decompressed when the file is LAZ).
    public func records(of chunk: LasChunk) throws -> Data {
        try records(offset: chunk.offset, byteSize: chunk.byteSize, pointCount: chunk.pointCount)
    }

    /// Raw point records of a COPC node.
    public func records(of entry: CopcEntry) throws -> Data {
        guard entry.pointCount > 0 else { return Data() }
        return try records(offset: Int(entry.offset), byteSize: Int(entry.byteSize), pointCount: Int(entry.pointCount))
    }

    public func records(offset: Int, byteSize: Int, pointCount: Int) throws -> Data {
        let rec = Int(header.recordLength)
        guard pointCount >= 0, offset >= 0, offset <= data.count else { throw LasError.corrupt("point block offset") }
        if !header.isCompressed {
            guard offset + pointCount * rec <= data.count else { throw LasError.corrupt("truncated point data") }
            return data.subdata(in: offset..<(offset + pointCount * rec))
        }
        guard offset + byteSize <= data.count else { throw LasError.corrupt("truncated chunk") }
        var out = Data(count: pointCount * rec)
        let format = Int32(header.pointFormat), eb = Int32(header.extraBytes)
        let rc: Int32 = data.withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst in
                lzp_decompress_chunk(format, eb, src.bindMemory(to: UInt8.self).baseAddress! + offset, byteSize, dst.bindMemory(to: UInt8.self).baseAddress!, pointCount, rec)
            }
        }
        guard rc == 0 else { throw LasError.decodeFailed("chunk at \(offset)") }
        return out
    }

    // MARK: COPC hierarchy

    /// Every hierarchy entry of a COPC file, pages followed and flattened.
    public func hierarchy() throws -> [CopcEntry] {
        lock.lock(); defer { lock.unlock() }
        if let h = hierarchyCache { return h }
        guard let info = copc else { throw LasError.unsupported("not a COPC file") }
        var out: [CopcEntry] = []
        var pages: [(UInt64, UInt64)] = [(info.rootHierarchyOffset, info.rootHierarchySize)]
        var seen: Set<UInt64> = []
        while let (off, size) = pages.popLast() {
            guard !seen.contains(off) else { continue }
            seen.insert(off)
            let start = Int(off), count = Int(size) / CopcEntry.byteLength
            guard start >= 0, start + count * CopcEntry.byteLength <= data.count else { throw LasError.corrupt("hierarchy page") }
            for i in 0..<count {
                let o = start + i * CopcEntry.byteLength
                let e = CopcEntry(key: VoxelKey(level: data.le(o), x: data.le(o + 4), y: data.le(o + 8), z: data.le(o + 12)), offset: data.le(o + 16), byteSize: data.le(o + 24), pointCount: data.le(o + 28))
                if e.pointCount == -1 { pages.append((e.offset, UInt64(e.byteSize))) } else { out.append(e) }
            }
        }
        hierarchyCache = out
        return out
    }

    // MARK: Decoding

    /// Decodes raw records into columns.
    public func decode(_ records: Data) -> PointBlock { LasFile.decode(records, header: header) }

    public static func decode(_ records: Data, header h: LasHeader) -> PointBlock {
        let rec = Int(h.recordLength)
        guard rec > 0 else { return PointBlock() }
        let n = records.count / rec
        let layout = h.layout
        var xyz = [Int32](repeating: 0, count: 3 * n)
        var intensity = [UInt16](repeating: 0, count: n)
        var cls = [UInt8](repeating: 0, count: n)
        var rgb: [UInt16]? = layout.rgbOffset != nil ? [UInt16](repeating: 0, count: 3 * n) : nil
        records.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            for i in 0..<n {
                let p = base + i * rec
                xyz[3 * i] = p.loadUnaligned(as: Int32.self)
                xyz[3 * i + 1] = p.loadUnaligned(fromByteOffset: 4, as: Int32.self)
                xyz[3 * i + 2] = p.loadUnaligned(fromByteOffset: 8, as: Int32.self)
                intensity[i] = p.loadUnaligned(fromByteOffset: layout.intensityOffset, as: UInt16.self)
                cls[i] = p.load(fromByteOffset: layout.classificationOffset, as: UInt8.self) & layout.classificationMask
                if let ro = layout.rgbOffset {
                    rgb![3 * i] = p.loadUnaligned(fromByteOffset: ro, as: UInt16.self)
                    rgb![3 * i + 1] = p.loadUnaligned(fromByteOffset: ro + 2, as: UInt16.self)
                    rgb![3 * i + 2] = p.loadUnaligned(fromByteOffset: ro + 4, as: UInt16.self)
                }
            }
        }
        return PointBlock(count: n, xyz: xyz, intensity: intensity, classification: cls, rgb: rgb)
    }
}

// MARK: - Little-endian helpers

extension Data {
    func le<T: FixedWidthInteger>(_ offset: Int) -> T {
        guard offset >= 0, offset + MemoryLayout<T>.size <= count else { return 0 }
        return withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
    func le(_ offset: Int) -> Double {
        let bits: UInt64 = le(offset)
        return Double(bitPattern: bits)
    }
    func cString(_ offset: Int, _ length: Int) -> String {
        guard offset >= 0, offset + length <= count else { return "" }
        let bytes = self[offset..<(offset + length)].prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
    mutating func appendLE<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func appendLE(_ v: Double) { appendLE(v.bitPattern) }
    mutating func appendPadded(_ s: String, _ length: Int) {
        var bytes = Array(s.utf8.prefix(length))
        bytes += Array(repeating: 0, count: length - bytes.count)
        append(contentsOf: bytes)
    }
}
