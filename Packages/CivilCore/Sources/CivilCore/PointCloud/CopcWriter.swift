import Foundation
import LazPerf

/// Writes a COPC file: a LAS 1.4 / LAZ file whose chunks are octree nodes,
/// with the `copc` info VLR first, a laszip VLR, a WKT VLR, variable-size
/// chunks, the chunk table and a hierarchy EVLR.
final class CopcWriter {
    struct ChunkRecord { var offset: UInt64; var byteSize: UInt64; var pointCount: UInt64 }

    let url: URL
    let header: LasHeader
    private let handle: FileHandle
    private let lock = NSLock()
    private var written: [ChunkRecord] = []
    private var end: UInt64 = 0
    private let infoOffset: Int
    private var info: CopcInfo
    private let pointDataOffset: Int
    private(set) var pointCount: UInt64 = 0
    private(set) var minimum = Point3D(x: .infinity, y: .infinity, z: .infinity)
    private(set) var maximum = Point3D(x: -.infinity, y: -.infinity, z: -.infinity)

    /// `source` supplies scale/offset, CRS and extra-bytes VLRs; `format` is the COPC point format (6, 7 or 8).
    init(url: URL, source: LasFile, format: Int, extraBytes: Int, info: CopcInfo) throws {
        self.url = url
        self.info = info
        var h = LasHeader()
        h.versionMajor = 1; h.versionMinor = 4; h.headerSize = 375
        h.fileSourceID = source.header.fileSourceID
        h.globalEncoding = (source.header.globalEncoding & 0x1) | 0x10   // GPS time type kept, WKT flag set
        h.projectGUID = source.header.projectGUID
        h.systemIdentifier = "Civil Studio Desktop"
        h.generatingSoftware = "Civil Studio COPC indexer"
        let now = Calendar(identifier: .gregorian).dateComponents([.day, .year], from: Date())
        h.creationDay = UInt16(Calendar(identifier: .gregorian).ordinality(of: .day, in: .year, for: Date()) ?? 1)
        h.creationYear = UInt16(now.year ?? 2026)
        h.pointFormat = UInt8(format); h.isCompressed = true
        h.recordLength = UInt16(LasPointLayout(format: format).baseSize + extraBytes)
        h.scale = source.header.scale; h.offset = source.header.offset

        // VLRs: copc info (must be first), laszip, WKT, then the source's other records.
        var vlrs: [(String, UInt16, String, Data)] = []
        vlrs.append((CopcInfo.userID, CopcInfo.recordID, "COPC info", info.payload))
        var lazPtr: UnsafeMutablePointer<UInt8>? = nil
        let lazLen = lzp_laz_vlr_payload(Int32(format), Int32(extraBytes), LasFile.variableChunkSize, &lazPtr)
        guard lazLen > 0, let lp = lazPtr else { throw LasError.decodeFailed("laszip VLR") }
        vlrs.append((LasFile.lazUserID, LasFile.lazRecordID, "http://laszip.org", Data(bytes: lp, count: Int(lazLen))))
        lzp_free(lp)
        let wkt = source.wkt ?? ""
        vlrs.append(("LASF_Projection", 2112, "OGC WKT Coordinate System", Data((wkt + "\0").utf8)))
        for v in source.vlrs where !v.isExtended {
            if v.userID == LasFile.lazUserID || v.userID == CopcInfo.userID { continue }
            if v.userID == "LASF_Projection" && (v.recordID == 2112 || v.recordID == 4224) { continue }
            if v.userID == "liblas" { continue }
            vlrs.append((v.userID, v.recordID, v.description, source.payload(of: v)))
        }
        var out = Data()
        out.append(Data(count: 375))   // header patched in finish()
        infoOffset = 375 + 54
        var vlrBytes = Data()
        for (user, rid, desc, payload) in vlrs {
            vlrBytes.appendLE(UInt16(0)); vlrBytes.appendPadded(user, 16); vlrBytes.appendLE(rid)
            vlrBytes.appendLE(UInt16(min(payload.count, 65535))); vlrBytes.appendPadded(desc, 32)
            vlrBytes.append(payload.prefix(65535))
        }
        out.append(vlrBytes)
        h.vlrCount = UInt32(vlrs.count)
        pointDataOffset = out.count
        h.pointDataOffset = UInt32(pointDataOffset)
        header = h
        out.append(Data(count: 8))   // chunk table offset placeholder
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw LasError.corrupt("cannot create \(url.lastPathComponent)") }
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: out)
        end = UInt64(out.count)
    }

    /// Appends one compressed node chunk; returns its absolute offset.
    func append(chunk: Data, pointCount n: Int, minimum lo: Point3D, maximum hi: Point3D) throws -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        try handle.seek(toOffset: end)
        try handle.write(contentsOf: chunk)
        let off = end
        end += UInt64(chunk.count)
        written.append(ChunkRecord(offset: off, byteSize: UInt64(chunk.count), pointCount: UInt64(n)))
        pointCount += UInt64(n)
        minimum = Point3D(x: Swift.min(minimum.x, lo.x), y: Swift.min(minimum.y, lo.y), z: Swift.min(minimum.z, lo.z))
        maximum = Point3D(x: Swift.max(maximum.x, hi.x), y: Swift.max(maximum.y, hi.y), z: Swift.max(maximum.z, hi.z))
        return off
    }

    /// Writes the chunk table, the hierarchy EVLR and the final header.
    func finish(hierarchy: [CopcEntry]) throws {
        lock.lock(); defer { lock.unlock() }
        // Chunk table.
        try handle.seek(toOffset: end)
        let tableOffset = end
        var table = Data()
        table.appendLE(UInt32(0)); table.appendLE(UInt32(written.count))
        if !written.isEmpty {
            let counts = written.map(\.pointCount), sizes = written.map(\.byteSize)
            var ptr: UnsafeMutablePointer<UInt8>? = nil
            let n = lzp_compress_chunk_table(counts, sizes, written.count, 1, &ptr)
            guard n > 0, let p = ptr else { throw LasError.decodeFailed("chunk table") }
            table.append(Data(bytes: p, count: Int(n)))
            lzp_free(p)
        }
        try handle.write(contentsOf: table)
        end += UInt64(table.count)
        // Hierarchy EVLR (one page).
        let evlrOffset = end
        var page = Data(capacity: hierarchy.count * CopcEntry.byteLength)
        for e in hierarchy.sorted(by: { $0.key < $1.key }) { page.append(e.payload) }
        var evlr = Data()
        evlr.appendLE(UInt16(0)); evlr.appendPadded(CopcInfo.userID, 16); evlr.appendLE(CopcInfo.hierarchyRecordID)
        evlr.appendLE(UInt64(page.count)); evlr.appendPadded("COPC hierarchy", 32)
        evlr.append(page)
        try handle.write(contentsOf: evlr)
        end += UInt64(evlr.count)
        info.rootHierarchyOffset = evlrOffset + 60
        info.rootHierarchySize = UInt64(page.count)
        // Patches: chunk table offset, info VLR, header.
        try handle.seek(toOffset: UInt64(pointDataOffset))
        var tbl = Data(); tbl.appendLE(Int64(tableOffset))
        try handle.write(contentsOf: tbl)
        try handle.seek(toOffset: UInt64(infoOffset))
        try handle.write(contentsOf: info.payload)
        var h = header
        h.pointCount = pointCount
        h.evlrOffset = evlrOffset; h.evlrCount = 1
        if pointCount > 0 { h.min = minimum; h.max = maximum } else { h.min = info.center; h.max = info.center }
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: CopcWriter.headerBytes(h))
        try handle.close()
    }

    var finalInfo: CopcInfo { info }

    /// The 375-byte LAS 1.4 public header block.
    static func headerBytes(_ h: LasHeader) -> Data {
        var d = Data(capacity: 375)
        d.append(contentsOf: Array("LASF".utf8))
        d.appendLE(h.fileSourceID); d.appendLE(h.globalEncoding)
        d.append(contentsOf: h.projectGUID.prefix(16)); if h.projectGUID.count < 16 { d.append(Data(count: 16 - h.projectGUID.count)) }
        d.append(h.versionMajor); d.append(h.versionMinor)
        d.appendPadded(h.systemIdentifier, 32); d.appendPadded(h.generatingSoftware, 32)
        d.appendLE(h.creationDay); d.appendLE(h.creationYear)
        d.appendLE(h.headerSize); d.appendLE(h.pointDataOffset); d.appendLE(h.vlrCount)
        d.append(h.pointFormat | (h.isCompressed ? 0x80 : 0)); d.appendLE(h.recordLength)
        // Legacy counts must be zero for point formats 6 and up.
        let legacy = h.pointFormat >= 6 || h.pointCount > UInt64(UInt32.max) ? 0 : UInt32(h.pointCount)
        d.appendLE(legacy)
        for i in 0..<5 { d.appendLE(legacy == 0 ? UInt32(0) : UInt32(truncatingIfNeeded: h.pointsByReturn[i])) }
        d.appendLE(h.scale.x); d.appendLE(h.scale.y); d.appendLE(h.scale.z)
        d.appendLE(h.offset.x); d.appendLE(h.offset.y); d.appendLE(h.offset.z)
        d.appendLE(h.max.x); d.appendLE(h.min.x); d.appendLE(h.max.y); d.appendLE(h.min.y); d.appendLE(h.max.z); d.appendLE(h.min.z)
        d.appendLE(h.waveformOffset)
        d.appendLE(h.evlrOffset); d.appendLE(h.evlrCount)
        d.appendLE(h.pointCount)
        for i in 0..<15 { d.appendLE(i < h.pointsByReturn.count ? h.pointsByReturn[i] : 0) }
        return d
    }
}

/// Point record conversion between LAS point data record formats.
enum LasRecordConverter {
    /// Converts records from `src` layout to the COPC format (6/7/8) that carries
    /// its fields, dropping waveform packets and keeping extra bytes.
    static func convert(_ records: Data, from h: LasHeader, to dstFormat: Int) -> Data {
        let srcFormat = Int(h.pointFormat)
        let srcRec = Int(h.recordLength), eb = h.extraBytes
        guard srcFormat != dstFormat else { return records }
        let dstBase = LasPointLayout(format: dstFormat).baseSize
        let dstRec = dstBase + eb
        let n = records.count / srcRec
        var out = Data(count: n * dstRec)
        let srcLayout = h.layout
        let srcBase = srcLayout.baseSize
        records.withUnsafeBytes { s in
            out.withUnsafeMutableBytes { o in
                let sb = s.baseAddress!, ob = o.baseAddress!
                for i in 0..<n {
                    let sp = sb + i * srcRec, dp = ob + i * dstRec
                    if srcLayout.isExtended {
                        // 6–10 → 6/7/8: identical prefix up to the carried fields.
                        let common = min(srcBase, dstBase)
                        dp.copyMemory(from: sp, byteCount: common)
                    } else {
                        dp.copyMemory(from: sp, byteCount: 14)   // xyz + intensity
                        let flags = sp.load(fromByteOffset: 14, as: UInt8.self)
                        let cls = sp.load(fromByteOffset: 15, as: UInt8.self)
                        let returnNumber = flags & 0x7, numReturns = (flags >> 3) & 0x7
                        dp.storeBytes(of: returnNumber | (numReturns << 4), toByteOffset: 14, as: UInt8.self)
                        var classFlags = (cls >> 5) & 0x7            // synthetic, keypoint, withheld
                        classFlags |= (flags & 0x40) | (flags & 0x80) // scan direction, edge of flight line
                        dp.storeBytes(of: classFlags, toByteOffset: 15, as: UInt8.self)
                        dp.storeBytes(of: cls & 0x1F, toByteOffset: 16, as: UInt8.self)
                        dp.storeBytes(of: sp.load(fromByteOffset: 17, as: UInt8.self), toByteOffset: 17, as: UInt8.self)   // user data
                        let angle = Double(sp.load(fromByteOffset: 16, as: Int8.self))
                        dp.storeBytes(of: Int16((angle / 0.006).rounded()).littleEndian, toByteOffset: 18, as: Int16.self)
                        dp.storeBytes(of: sp.loadUnaligned(fromByteOffset: 18, as: UInt16.self), toByteOffset: 20, as: UInt16.self)   // point source id
                        if let g = srcLayout.gpsTimeOffset { dp.storeBytes(of: sp.loadUnaligned(fromByteOffset: g, as: UInt64.self), toByteOffset: 22, as: UInt64.self) }
                        else { dp.storeBytes(of: UInt64(0), toByteOffset: 22, as: UInt64.self) }
                        if dstFormat >= 7 {
                            if let r = srcLayout.rgbOffset { (dp + 30).copyMemory(from: sp + r, byteCount: 6) }
                            else { (dp + 30).initializeMemory(as: UInt8.self, repeating: 0, count: 6) }
                        }
                        if dstFormat == 8 { (dp + 36).initializeMemory(as: UInt8.self, repeating: 0, count: 2) }
                    }
                    if eb > 0 { (dp + dstBase).copyMemory(from: sp + srcBase, byteCount: eb) }
                }
            }
        }
        return out
    }
}
