import Foundation

// Converts other point cloud formats (PLY, XYZ/PTS/CSV text, E57) into an
// uncompressed LAS 1.4 file (point format 6 or 7) that the COPC indexer then
// reads. Coordinates are quantised at the writer's scale (1 mm / 0.001 unit
// by default), which is finer than any survey instrument's noise.

public enum PointCloudConverter {
    public static let lasExtensions: Set<String> = ["las", "laz"]
    public static let textExtensions: Set<String> = ["xyz", "txt", "pts", "csv", "asc"]
    public static let supportedExtensions: Set<String> = lasExtensions.union(textExtensions).union(["ply", "e57"])

    public static func needsConversion(_ url: URL) -> Bool { !lasExtensions.contains(url.pathExtension.lowercased()) }

    public struct Probe: Sendable {
        public var format: String
        public var pointCount: UInt64?
        public var hasColor: Bool
        public var scans: Int
    }

    public struct Result: Sendable {
        public var pointCount: UInt64
        public var hasColor: Bool
        public var skipped: Int
    }

    public typealias Progress = (Double) -> Void

    /// What the file holds, read from its header only.
    public static func probe(_ url: URL) throws -> Probe {
        switch url.pathExtension.lowercased() {
        case "ply":
            let h = try PlyReader.header(of: url)
            return Probe(format: "PLY (\(h.format.rawValue))", pointCount: UInt64(h.vertexCount), hasColor: h.hasColor, scans: 1)
        case "e57":
            let f = try E57Reader(url: url)
            return Probe(format: "E57 \(f.version)", pointCount: f.scans.reduce(0) { $0 + $1.recordCount }, hasColor: f.scans.contains { $0.hasColor }, scans: f.scans.count)
        case let e where textExtensions.contains(e):
            return Probe(format: "Text (\(e.uppercased()))", pointCount: nil, hasColor: TextCloudReader.columns(of: url)?.hasColor ?? false, scans: 1)
        default:
            throw LasError.unsupported("\(url.pathExtension) files")
        }
    }

    /// Writes `url` as LAS at `output`.
    public static func convertToLAS(_ url: URL, to output: URL, progress: Progress? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        switch url.pathExtension.lowercased() {
        case "ply": return try PlyReader.convert(url, to: output, progress: progress, isCancelled: isCancelled)
        case "e57": return try E57Reader(url: url).convert(to: output, progress: progress, isCancelled: isCancelled)
        case let e where textExtensions.contains(e): return try TextCloudReader.convert(url, to: output, progress: progress, isCancelled: isCancelled)
        default: throw LasError.unsupported("\(url.pathExtension) files")
        }
    }
}

/// One point handed to the LAS writer.
public struct CloudPoint {
    public var x: Double, y: Double, z: Double
    public var intensity: UInt16
    public var rgb: (UInt16, UInt16, UInt16)?
    public var classification: UInt8
    public init(x: Double, y: Double, z: Double, intensity: UInt16 = 0, rgb: (UInt16, UInt16, UInt16)? = nil, classification: UInt8 = 0) {
        self.x = x; self.y = y; self.z = z; self.intensity = intensity; self.rgb = rgb; self.classification = classification
    }
}

/// Streams points into an uncompressed LAS 1.4 file (format 6, or 7 with colour).
public final class LasWriter {
    public let url: URL
    public let hasColor: Bool
    public let scale: Double
    private let handle: FileHandle
    private var offset: Point3D?
    private var buffer = Data()
    private var count: UInt64 = 0
    private var minimum = Point3D(x: .infinity, y: .infinity, z: .infinity)
    private var maximum = Point3D(x: -.infinity, y: -.infinity, z: -.infinity)
    private let recordLength: Int
    private let headerSize = 375

    public init(url: URL, hasColor: Bool, scale: Double = 0.001) throws {
        self.url = url; self.hasColor = hasColor; self.scale = scale
        recordLength = hasColor ? 36 : 30
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw LasError.corrupt("cannot create \(url.lastPathComponent)") }
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data(count: headerSize))
        buffer.reserveCapacity(1 << 20)
    }

    public var pointCount: UInt64 { count }

    public func add(_ p: CloudPoint) throws {
        if offset == nil { offset = Point3D(x: (p.x / 1000).rounded() * 1000, y: (p.y / 1000).rounded() * 1000, z: (p.z / 1000).rounded() * 1000) }
        let o = offset!
        func q(_ v: Double, _ o: Double) throws -> Int32 {
            let s = ((v - o) / scale).rounded()
            guard s >= -2_147_483_648, s <= 2_147_483_647 else { throw LasError.unsupported("coordinate \(v) out of range for the LAS scale") }
            return Int32(s)
        }
        let ix = try q(p.x, o.x), iy = try q(p.y, o.y), iz = try q(p.z, o.z)
        buffer.appendLE(ix); buffer.appendLE(iy); buffer.appendLE(iz)
        buffer.appendLE(p.intensity)
        buffer.append(UInt8(0x11))          // return 1 of 1
        buffer.append(UInt8(0))             // flags
        buffer.append(p.classification)
        buffer.append(UInt8(0))             // user data
        buffer.appendLE(Int16(0))           // scan angle
        buffer.appendLE(UInt16(0))          // point source id
        buffer.appendLE(Double(0))          // GPS time
        if hasColor { let c = p.rgb ?? (0, 0, 0); buffer.appendLE(c.0); buffer.appendLE(c.1); buffer.appendLE(c.2) }
        count += 1
        minimum = Point3D(x: Swift.min(minimum.x, p.x), y: Swift.min(minimum.y, p.y), z: Swift.min(minimum.z, p.z))
        maximum = Point3D(x: Swift.max(maximum.x, p.x), y: Swift.max(maximum.y, p.y), z: Swift.max(maximum.z, p.z))
        if buffer.count >= 1 << 20 { try flush() }
    }

    private func flush() throws { try handle.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }

    public func finish() throws {
        try flush()
        var h = LasHeader()
        h.versionMajor = 1; h.versionMinor = 4; h.headerSize = UInt16(headerSize)
        h.systemIdentifier = "Civil Studio Desktop"; h.generatingSoftware = "Civil Studio converter"
        h.pointFormat = hasColor ? 7 : 6; h.recordLength = UInt16(recordLength); h.isCompressed = false
        h.pointDataOffset = UInt32(headerSize); h.vlrCount = 0
        h.pointCount = count
        h.pointsByReturn[0] = count
        h.scale = Point3D(x: scale, y: scale, z: scale)
        h.offset = offset ?? Point3D(x: 0, y: 0, z: 0)
        if count > 0 { h.min = minimum; h.max = maximum } else { h.min = h.offset; h.max = h.offset }
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: CopcWriter.headerBytes(h))
        try handle.close()
    }
}

// MARK: - Text clouds (XYZ, PTS, CSV, TXT)

public enum TextCloudReader {
    public struct Columns: Sendable {
        public var count: Int
        public var hasColor: Bool
        public var hasIntensity: Bool
        public var delimiter: Character
        public var ptsIntensity: Bool
    }

    /// Delimiter and column layout from the first numeric line.
    public static func columns(of url: URL) -> Columns? {
        guard let fh = try? FileHandle(forReadingFrom: url), let data = try? fh.read(upToCount: 1 << 16) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let isPTS = url.pathExtension.lowercased() == "pts"
        for line in text.split(separator: "\n").prefix(20) {
            let (fields, delim) = split(String(line))
            guard fields.count >= 3, fields.allSatisfy({ Double($0) != nil }) else { continue }
            return Columns(count: fields.count, hasColor: fields.count >= 6, hasIntensity: fields.count == 4 || fields.count >= 7, delimiter: delim, ptsIntensity: isPTS)
        }
        return nil
    }

    static func split(_ line: String) -> ([String], Character) {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        for d: Character in [",", ";", "\t"] where t.contains(d) {
            return (t.split(separator: d).map { $0.trimmingCharacters(in: .whitespaces) }, d)
        }
        return (t.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init), " ")
    }

    public static func convert(_ url: URL, to output: URL, progress: PointCloudConverter.Progress?, isCancelled: (() -> Bool)?) throws -> PointCloudConverter.Result {
        guard let cols = columns(of: url) else { throw LasError.unsupported("no numeric X Y Z lines found in \(url.lastPathComponent)") }
        let writer = try LasWriter(url: output, hasColor: cols.hasColor)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 1
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var carry = Data()
        var skipped = 0
        var readBytes = 0
        while let chunk = try fh.read(upToCount: 1 << 22), !chunk.isEmpty {
            if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
            readBytes += chunk.count
            var data = carry; data.append(chunk)
            let lastNL = data.lastIndex(of: 0x0A)
            let body = lastNL.map { data[..<$0] } ?? Data()
            carry = lastNL.map { Data(data[($0 + 1)...]) } ?? data
            for line in body.split(separator: 0x0A) {
                if !parse(String(decoding: line, as: UTF8.self), cols, into: writer) { skipped += 1 }
            }
            progress?(Double(readBytes) / Double(size))
        }
        if !carry.isEmpty, !parse(String(decoding: carry, as: UTF8.self), cols, into: writer) { skipped += 1 }
        try writer.finish()
        return PointCloudConverter.Result(pointCount: writer.pointCount, hasColor: cols.hasColor, skipped: skipped)
    }

    private static func parse(_ line: String, _ cols: Columns, into w: LasWriter) -> Bool {
        let (f, _) = split(line)
        guard f.count >= 3, let x = Double(f[0]), let y = Double(f[1]), let z = Double(f[2]) else { return false }
        var p = CloudPoint(x: x, y: y, z: z)
        var idx = 3
        if cols.hasIntensity, f.count > idx, let i = Double(f[idx]) {
            p.intensity = cols.ptsIntensity ? UInt16(max(0, min(65535, (i + 2048) * 16))) : i <= 1 ? UInt16(max(0, min(1, i)) * 65535) : i <= 255 ? UInt16(max(0, min(255, i)) * 257) : UInt16(max(0, min(65535, i)))
            idx += 1
        }
        if cols.hasColor, f.count >= idx + 3, let r = Double(f[idx]), let g = Double(f[idx + 1]), let b = Double(f[idx + 2]) {
            func c(_ v: Double) -> UInt16 { v <= 1 && (r <= 1 && g <= 1 && b <= 1) ? UInt16(max(0, v) * 65535) : v <= 255 ? UInt16(max(0, min(255, v)) * 257) : UInt16(max(0, min(65535, v))) }
            p.rgb = (c(r), c(g), c(b))
        }
        do { try w.add(p) } catch { return false }
        return true
    }
}

// MARK: - PLY

public enum PlyReader {
    public enum Format: String, Sendable { case ascii, binaryLittleEndian = "binary_little_endian", binaryBigEndian = "binary_big_endian" }
    public struct Property: Sendable { public var name: String; public var type: String; public var listCountType: String?; public var listItemType: String? }
    public struct Element: Sendable { public var name: String; public var count: Int; public var properties: [Property] }
    public struct Header: Sendable {
        public var format: Format
        public var elements: [Element]
        public var headerLength: Int
        public var vertexCount: Int { elements.first { $0.name == "vertex" }?.count ?? 0 }
        public var hasColor: Bool { elements.first { $0.name == "vertex" }?.properties.contains { ["red", "diffuse_red", "r"].contains($0.name.lowercased()) } ?? false }
    }

    static func size(of type: String) -> Int? {
        switch type {
        case "char", "int8", "uchar", "uint8": return 1
        case "short", "int16", "ushort", "uint16": return 2
        case "int", "int32", "uint", "uint32", "float", "float32": return 4
        case "double", "float64": return 8
        default: return nil
        }
    }

    public static func header(of url: URL) throws -> Header {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        guard let head = try fh.read(upToCount: 1 << 16), head.starts(with: Data("ply".utf8)) else { throw LasError.notALasFile }
        guard let endRange = head.range(of: Data("end_header".utf8)) else { throw LasError.corrupt("PLY header") }
        var headerEnd = endRange.upperBound
        while headerEnd < head.count, head[headerEnd] != 0x0A { headerEnd += 1 }
        headerEnd += 1
        let text = String(decoding: head[..<endRange.lowerBound], as: UTF8.self)
        var format = Format.ascii
        var elements: [Element] = []
        for line in text.split(separator: "\n") {
            let f = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
            guard let k = f.first else { continue }
            switch k {
            case "format": if f.count > 1, let fm = Format(rawValue: f[1]) { format = fm }
            case "element": if f.count > 2, let n = Int(f[2]) { elements.append(Element(name: f[1], count: n, properties: [])) }
            case "property":
                guard !elements.isEmpty else { continue }
                if f.count >= 5, f[1] == "list" { elements[elements.count - 1].properties.append(Property(name: f[4], type: "list", listCountType: f[2], listItemType: f[3])) }
                else if f.count >= 3 { elements[elements.count - 1].properties.append(Property(name: f[2], type: f[1], listCountType: nil, listItemType: nil)) }
            default: break
            }
        }
        return Header(format: format, elements: elements, headerLength: headerEnd)
    }

    public static func convert(_ url: URL, to output: URL, progress: PointCloudConverter.Progress?, isCancelled: (() -> Bool)?) throws -> PointCloudConverter.Result {
        let h = try header(of: url)
        guard let vi = h.elements.firstIndex(where: { $0.name == "vertex" }) else { throw LasError.unsupported("PLY without a vertex element") }
        guard vi == 0 else { throw LasError.unsupported("PLY with elements before the vertices") }
        let v = h.elements[vi]
        let names = v.properties.map { $0.name.lowercased() }
        func idx(_ candidates: [String]) -> Int? { for c in candidates { if let i = names.firstIndex(of: c) { return i } }; return nil }
        guard let xi = idx(["x"]), let yi = idx(["y"]), let zi = idx(["z"]) else { throw LasError.unsupported("PLY vertices without x y z") }
        let ri = idx(["red", "diffuse_red", "r"]), gi = idx(["green", "diffuse_green", "g"]), bi = idx(["blue", "diffuse_blue", "b"])
        let ii = idx(["intensity", "scalar_intensity", "scalar_intensity_", "i"])
        let ci = idx(["classification", "scalar_classification", "class"])
        let hasColor = ri != nil && gi != nil && bi != nil
        let writer = try LasWriter(url: output, hasColor: hasColor)
        let data = try Data(contentsOf: url, options: [.alwaysMapped])
        var skipped = 0
        func emit(_ vals: [Double]) throws {
            var p = CloudPoint(x: vals[xi], y: vals[yi], z: vals[zi])
            if let ii { let i = vals[ii]; p.intensity = i <= 1 ? UInt16(max(0, min(1, i)) * 65535) : i <= 255 ? UInt16(max(0, min(255, i)) * 257) : UInt16(max(0, min(65535, i))) }
            if hasColor {
                let r = vals[ri!], g = vals[gi!], b = vals[bi!]
                let scale: Double = v.properties[ri!].type.hasPrefix("float") || v.properties[ri!].type == "double" ? 65535 : 257
                p.rgb = (UInt16(max(0, min(65535, r * scale))), UInt16(max(0, min(65535, g * scale))), UInt16(max(0, min(65535, b * scale))))
            }
            if let ci { p.classification = UInt8(max(0, min(255, vals[ci]))) }
            try writer.add(p)
        }
        if h.format == .ascii {
            let text = String(decoding: data[h.headerLength...], as: UTF8.self)
            var n = 0
            for line in text.split(separator: "\n") {
                guard n < v.count else { break }
                let vals = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Double($0) }
                n += 1
                guard vals.count >= v.properties.count else { skipped += 1; continue }
                try emit(vals)
                if n % 100_000 == 0 { progress?(Double(n) / Double(v.count)); if isCancelled?() == true { throw PointCloudIndexer.Cancelled() } }
            }
        } else {
            let sizes = try v.properties.map { p -> Int in guard p.type != "list", let s = size(of: p.type) else { throw LasError.unsupported("PLY vertex property \(p.name) of type \(p.type)") }; return s }
            let stride = sizes.reduce(0, +)
            guard h.headerLength + stride * v.count <= data.count else { throw LasError.corrupt("truncated PLY") }
            let big = h.format == .binaryBigEndian
            var vals = [Double](repeating: 0, count: v.properties.count)
            try data.withUnsafeBytes { raw in
                let base = raw.baseAddress! + h.headerLength
                for n in 0..<v.count {
                    var p = base + n * stride
                    for (k, prop) in v.properties.enumerated() {
                        vals[k] = read(prop.type, at: p, big: big)
                        p += sizes[k]
                    }
                    try emit(vals)
                    if n % 200_000 == 0 { progress?(Double(n) / Double(v.count)); if isCancelled?() == true { throw PointCloudIndexer.Cancelled() } }
                }
            }
        }
        try writer.finish()
        return PointCloudConverter.Result(pointCount: writer.pointCount, hasColor: hasColor, skipped: skipped)
    }

    static func read(_ type: String, at p: UnsafeRawPointer, big: Bool) -> Double {
        switch type {
        case "char", "int8": return Double(p.load(as: Int8.self))
        case "uchar", "uint8": return Double(p.load(as: UInt8.self))
        case "short", "int16": let v = p.loadUnaligned(as: Int16.self); return Double(big ? Int16(bigEndian: v) : Int16(littleEndian: v))
        case "ushort", "uint16": let v = p.loadUnaligned(as: UInt16.self); return Double(big ? UInt16(bigEndian: v) : UInt16(littleEndian: v))
        case "int", "int32": let v = p.loadUnaligned(as: Int32.self); return Double(big ? Int32(bigEndian: v) : Int32(littleEndian: v))
        case "uint", "uint32": let v = p.loadUnaligned(as: UInt32.self); return Double(big ? UInt32(bigEndian: v) : UInt32(littleEndian: v))
        case "float", "float32": let v = p.loadUnaligned(as: UInt32.self); return Double(Float(bitPattern: big ? UInt32(bigEndian: v) : UInt32(littleEndian: v)))
        case "double", "float64": let v = p.loadUnaligned(as: UInt64.self); return Double(bitPattern: big ? UInt64(bigEndian: v) : UInt64(littleEndian: v))
        default: return 0
        }
    }
}

// MARK: - E57 (ASTM E2807)

/// Reads E57 files: the XML section describes scans (`data3D`) whose points
/// are CompressedVector binary sections of bit-packed fields; pages of 1024
/// bytes carry a CRC in their last 4 bytes, skipped by the logical reader.
public final class E57Reader {
    public struct Field: Sendable {
        public var name: String
        public enum Kind: Sendable { case integer, scaledInteger, float, double }
        public var kind: Kind
        public var minimum: Int64
        public var maximum: Int64
        public var scale: Double
        public var offset: Double
        public var bits: Int { kind == .float ? 32 : kind == .double ? 64 : E57Reader.bitsNeeded(maximum - minimum) }
    }

    public struct Scan: Sendable {
        public var name: String
        public var recordCount: UInt64
        public var fileOffset: UInt64      // physical offset of the binary section header
        public var fields: [Field]
        public var rotation: (w: Double, x: Double, y: Double, z: Double)
        public var translation: Point3D
        public var colorLimits: (Double, Double)?
        public var intensityLimits: (Double, Double)?
        public var hasColor: Bool { fields.contains { $0.name == "colorRed" } }
        public var isSpherical: Bool { !fields.contains { $0.name == "cartesianX" } && fields.contains { $0.name == "sphericalRange" } }
    }

    public let url: URL
    public let version: String
    public let scans: [Scan]
    private let data: Data
    static let pageSize = 1024, pageData = 1020

    public init(url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url, options: [.alwaysMapped])
        guard data.count >= 48, data.prefix(8) == Data("ASTM-E57".utf8) else { throw LasError.notALasFile }
        let major: UInt32 = data.le(8), minor: UInt32 = data.le(12)
        version = "\(major).\(minor)"
        let xmlPhysical: UInt64 = data.le(24), xmlLength: UInt64 = data.le(32)
        let xml = E57Reader.readLogical(data, physical: Int(xmlPhysical), count: Int(xmlLength))
        let tree = try E57XML.parse(xml)
        scans = try E57Reader.scans(from: tree)
    }

    static func bitsNeeded(_ range: Int64) -> Int { range <= 0 ? 0 : 64 - UInt64(range).leadingZeroBitCount }

    /// Logical offset of a physical one (pages hold 1020 data bytes + CRC).
    static func toLogical(_ physical: Int) -> Int { (physical / pageSize) * pageData + physical % pageSize }

    /// Reads `count` logical bytes starting at a physical offset, skipping page CRCs.
    static func readLogical(_ data: Data, physical: Int, count: Int) -> Data {
        var out = Data(capacity: count)
        var logical = toLogical(physical)
        var remaining = count
        while remaining > 0 {
            let page = logical / pageData, inPage = logical % pageData
            let start = page * pageSize + inPage
            let n = min(remaining, pageData - inPage)
            guard start + n <= data.count else { break }
            out.append(data[start..<(start + n)])
            logical += n; remaining -= n
        }
        return out
    }

    static func scans(from root: E57XML.Node) throws -> [Scan] {
        guard let data3D = root.child("data3D") else { return [] }
        var out: [Scan] = []
        for scan in data3D.children where scan.attr("type") == "Structure" {
            guard let points = scan.child("points"), points.attr("type") == "CompressedVector",
                  let off = UInt64(points.attr("fileOffset") ?? ""), let count = UInt64(points.attr("recordCount") ?? ""),
                  let proto = points.child("prototype") else { continue }
            var fields: [Field] = []
            for f in proto.children {
                let t = f.attr("type") ?? ""
                switch t {
                case "Integer":
                    fields.append(Field(name: f.name, kind: .integer, minimum: Int64(f.attr("minimum") ?? "0") ?? 0, maximum: Int64(f.attr("maximum") ?? "0") ?? 0, scale: 1, offset: 0))
                case "ScaledInteger":
                    fields.append(Field(name: f.name, kind: .scaledInteger, minimum: Int64(f.attr("minimum") ?? "0") ?? 0, maximum: Int64(f.attr("maximum") ?? "0") ?? 0, scale: Double(f.attr("scale") ?? "1") ?? 1, offset: Double(f.attr("offset") ?? "0") ?? 0))
                case "Float":
                    fields.append(Field(name: f.name, kind: f.attr("precision") == "single" ? .float : .double, minimum: 0, maximum: 0, scale: 1, offset: 0))
                default:
                    throw LasError.unsupported("E57 field \(f.name) of type \(t)")
                }
            }
            var rot = (w: 1.0, x: 0.0, y: 0.0, z: 0.0), tr = Point3D(x: 0, y: 0, z: 0)
            if let pose = scan.child("pose") {
                if let r = pose.child("rotation") { rot = (r.number("w") ?? 1, r.number("x") ?? 0, r.number("y") ?? 0, r.number("z") ?? 0) }
                if let t = pose.child("translation") { tr = Point3D(x: t.number("x") ?? 0, y: t.number("y") ?? 0, z: t.number("z") ?? 0) }
            }
            var colorLimits: (Double, Double)? = nil
            if let cl = scan.child("colorLimits"), let lo = cl.number("colorRedMinimum"), let hi = cl.number("colorRedMaximum"), hi > lo { colorLimits = (lo, hi) }
            var intensityLimits: (Double, Double)? = nil
            if let il = scan.child("intensityLimits"), let lo = il.number("intensityMinimum"), let hi = il.number("intensityMaximum"), hi > lo { intensityLimits = (lo, hi) }
            out.append(Scan(name: scan.child("name")?.text ?? "scan \(out.count + 1)", recordCount: count, fileOffset: off, fields: fields, rotation: rot, translation: tr, colorLimits: colorLimits, intensityLimits: intensityLimits))
        }
        return out
    }

    /// Converts every scan into one LAS file (scans transformed by their pose).
    public func convert(to output: URL, progress: PointCloudConverter.Progress?, isCancelled: (() -> Bool)?) throws -> PointCloudConverter.Result {
        let hasColor = scans.contains { $0.hasColor }
        let writer = try LasWriter(url: output, hasColor: hasColor)
        let total = Double(scans.reduce(0) { $0 + $1.recordCount })
        var done: UInt64 = 0
        var skipped = 0
        for scan in scans {
            try readScan(scan, isCancelled: isCancelled) { p in
                if let p { try writer.add(p) } else { skipped += 1 }
                done += 1
                if done % 100_000 == 0 { progress?(Double(done) / max(total, 1)) }
            }
        }
        try writer.finish()
        return PointCloudConverter.Result(pointCount: writer.pointCount, hasColor: hasColor, skipped: skipped)
    }

    /// Decodes a scan's records; `emit` gets nil for invalid points.
    public func readScan(_ scan: Scan, isCancelled: (() -> Bool)?, emit: (CloudPoint?) throws -> Void) throws {
        let hdr = E57Reader.readLogical(data, physical: Int(scan.fileOffset), count: 32)
        guard hdr.count == 32, hdr[0] == 1 else { throw LasError.corrupt("E57 CompressedVector section") }
        let dataPhysical: UInt64 = hdr.le(16)
        var logical = E57Reader.toLogical(Int(dataPhysical))
        let fields = scan.fields
        var readers = fields.map { BitStream(bits: $0.bits) }
        var decoded = [[Double]](repeating: [], count: fields.count)
        var records: UInt64 = 0
        let xi = fields.firstIndex { $0.name == "cartesianX" }, yi = fields.firstIndex { $0.name == "cartesianY" }, zi = fields.firstIndex { $0.name == "cartesianZ" }
        let ri = fields.firstIndex { $0.name == "sphericalRange" }, ai = fields.firstIndex { $0.name == "sphericalAzimuth" }, ei = fields.firstIndex { $0.name == "sphericalElevation" }
        let invC = fields.firstIndex { $0.name == "cartesianInvalidState" }, invS = fields.firstIndex { $0.name == "sphericalInvalidState" }
        let cr = fields.firstIndex { $0.name == "colorRed" }, cg = fields.firstIndex { $0.name == "colorGreen" }, cb = fields.firstIndex { $0.name == "colorBlue" }
        let ii = fields.firstIndex { $0.name == "intensity" }
        let (qw, qx, qy, qz) = scan.rotation
        let colorScale: Double = {
            if let l = scan.colorLimits { return 65535 / (l.1 - l.0) }
            if let cr { let f = fields[cr]; return f.kind == .integer && f.maximum > f.minimum ? 65535 / Double(f.maximum - f.minimum) : 65535 }
            return 65535
        }()
        let colorBase = scan.colorLimits?.0 ?? (cr.map { Double(fields[$0].minimum) } ?? 0)
        let intensityRange: (Double, Double) = scan.intensityLimits ?? (ii.map { f -> (Double, Double) in let x = fields[f]; return x.kind == .integer || x.kind == .scaledInteger ? (Double(x.minimum) * x.scale + x.offset, Double(x.maximum) * x.scale + x.offset) : (0, 1) } ?? (0, 1))

        func drain() throws {
            let n = decoded.map(\.count).min() ?? 0
            guard n > 0 else { return }
            for k in 0..<n {
                if let inv = invC, decoded[inv][k] != 0 { try emit(nil); continue }
                if let inv = invS, decoded[inv][k] != 0 { try emit(nil); continue }
                var x = 0.0, y = 0.0, z = 0.0
                if let xi, let yi, let zi { x = decoded[xi][k]; y = decoded[yi][k]; z = decoded[zi][k] }
                else if let ri, let ai, let ei {
                    let r = decoded[ri][k], az = decoded[ai][k], el = decoded[ei][k]
                    x = r * cos(el) * cos(az); y = r * cos(el) * sin(az); z = r * sin(el)
                } else { try emit(nil); continue }
                // Pose: p' = q p q* + t
                let (rx, ry, rz) = E57Reader.rotate(x, y, z, qw, qx, qy, qz)
                var p = CloudPoint(x: rx + scan.translation.x, y: ry + scan.translation.y, z: rz + scan.translation.z)
                if let cr, let cg, let cb {
                    func c(_ v: Double) -> UInt16 { UInt16(max(0, min(65535, (v - colorBase) * colorScale))) }
                    p.rgb = (c(decoded[cr][k]), c(decoded[cg][k]), c(decoded[cb][k]))
                }
                if let ii { let v = decoded[ii][k]; p.intensity = UInt16(max(0, min(65535, (v - intensityRange.0) / max(intensityRange.1 - intensityRange.0, 1e-12) * 65535))) }
                try emit(p)
            }
            for f in decoded.indices { decoded[f].removeFirst(n) }
            records += UInt64(n)
        }

        while records < scan.recordCount {
            if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
            let ph = E57Reader.readLogical(data, physical: E57Reader.toPhysical(logical), count: 6)
            guard ph.count == 6 else { throw LasError.corrupt("truncated E57 packet") }
            let type = ph[0]
            let length = Int(ph.le(2) as UInt16) + 1
            if type == 1 {
                let streamCount = Int(ph.le(4) as UInt16)
                let packet = E57Reader.readLogical(data, physical: E57Reader.toPhysical(logical), count: length)
                guard packet.count == length, streamCount == fields.count else { throw LasError.corrupt("E57 data packet") }
                var lengths: [Int] = []
                for s in 0..<streamCount { lengths.append(Int(packet.le(6 + 2 * s) as UInt16)) }
                var pos = 6 + 2 * streamCount
                for s in 0..<streamCount {
                    guard pos + lengths[s] <= packet.count else { throw LasError.corrupt("E57 bytestream") }
                    readers[s].append(packet[pos..<(pos + lengths[s])])
                    pos += lengths[s]
                    let f = fields[s]
                    let want = Int(scan.recordCount - records) - decoded[s].count
                    var taken = 0
                    while taken < want, let raw = readers[s].next() {
                        switch f.kind {
                        case .integer: decoded[s].append(Double(Int64(raw) + f.minimum))
                        case .scaledInteger: decoded[s].append(Double(Int64(raw) + f.minimum) * f.scale + f.offset)
                        case .float: decoded[s].append(Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw))))
                        case .double: decoded[s].append(Double(bitPattern: raw))
                        }
                        taken += 1
                    }
                }
                try drain()
            } else if type == 2 || type == 0 {
                // Empty or index packet: nothing to decode.
            } else {
                throw LasError.corrupt("unknown E57 packet type \(type)")
            }
            logical += length
            if type == 0 { break }
        }
        // Zero-width (constant) fields never consume bytes; they produce values on demand.
    }

    static func toPhysical(_ logical: Int) -> Int { (logical / pageData) * pageSize + logical % pageData }

    static func rotate(_ x: Double, _ y: Double, _ z: Double, _ w: Double, _ qx: Double, _ qy: Double, _ qz: Double) -> (Double, Double, Double) {
        // Rotation matrix from the unit quaternion.
        let xx = qx * qx, yy = qy * qy, zz = qz * qz, xy = qx * qy, xz = qx * qz, yz = qy * qz, wx = w * qx, wy = w * qy, wz = w * qz
        let rx = (1 - 2 * (yy + zz)) * x + 2 * (xy - wz) * y + 2 * (xz + wy) * z
        let ry = 2 * (xy + wz) * x + (1 - 2 * (xx + zz)) * y + 2 * (yz - wx) * z
        let rz = 2 * (xz - wy) * x + 2 * (yz + wx) * y + (1 - 2 * (xx + yy)) * z
        return (rx, ry, rz)
    }

    /// LSB-first bit unpacker fed packet by packet.
    struct BitStream {
        let bits: Int
        private var buffer: [UInt8] = []
        private var bitPos = 0
        init(bits: Int) { self.bits = bits }
        mutating func append(_ d: Data) {
            let consumedBytes = bitPos / 8
            if consumedBytes > 0 { buffer.removeFirst(consumedBytes); bitPos -= consumedBytes * 8 }
            buffer.append(contentsOf: d)
        }
        /// Next value, or nil until enough bits arrive. Zero-width fields yield 0 forever.
        mutating func next() -> UInt64? {
            if bits == 0 { return 0 }
            guard bitPos + bits <= buffer.count * 8 else { return nil }
            var v: UInt64 = 0
            var got = 0
            while got < bits {
                let byte = buffer[(bitPos + got) / 8]
                let bitInByte = (bitPos + got) % 8
                let take = min(8 - bitInByte, bits - got)
                let chunk = (UInt64(byte) >> UInt64(bitInByte)) & ((1 << UInt64(take)) - 1)
                v |= chunk << UInt64(got)
                got += take
            }
            bitPos += bits
            return v
        }
    }
}

/// Minimal XML tree for the E57 header.
enum E57XML {
    final class Node {
        var name: String
        var attributes: [String: String]
        var text: String = ""
        var children: [Node] = []
        init(name: String, attributes: [String: String]) { self.name = name; self.attributes = attributes }
        func child(_ n: String) -> Node? { children.first { $0.name == n } }
        func attr(_ k: String) -> String? { attributes[k] }
        func number(_ n: String) -> Double? { child(n).flatMap { Double($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    }

    final class Builder: NSObject, XMLParserDelegate {
        var stack: [Node] = [Node(name: "#root", attributes: [:])]
        var error: Error?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let n = Node(name: name, attributes: attributes)
            stack.last!.children.append(n); stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { stack.removeLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last!.text += string }
        func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { error = parseError }
    }

    /// The `e57Root` element.
    static func parse(_ xml: Data) throws -> Node {
        let p = XMLParser(data: xml)
        let b = Builder()
        p.delegate = b
        p.shouldProcessNamespaces = false
        guard p.parse(), let root = b.stack.first?.children.first else { throw LasError.corrupt("E57 XML: \(b.error?.localizedDescription ?? "parse error")") }
        return root
    }
}
