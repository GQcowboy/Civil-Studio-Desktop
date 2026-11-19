import Foundation
import LazPerf

/// Builds a COPC octree from a LAS/LAZ file, following PotreeConverter 2.0's
/// out-of-core method: count points on a coarse grid, split the cloud into
/// octree-aligned chunks of a few million points, build each chunk's octree in
/// memory in parallel (leaves hold the points, each parent keeps one point per
/// cell of a 128³ grid taken from its children, so every point lives in exactly
/// one node), then merge the chunk roots the same way. Nodes are LAZ chunks
/// written as they are finished.
public final class PointCloudIndexer {
    public struct Options: Sendable {
        /// Points per leaf before a node is split.
        public var leafPointLimit = 10_000
        /// Points per chunk file (bounds the memory of one indexing task).
        public var chunkPointLimit = 4_000_000
        /// Sampling grid per node (COPC spacing = cube size / grid).
        public var samplingGrid = 128
        /// Counting grid; nil = 128/256/512 by point count.
        public var countingGrid: Int?
        public init() {}
    }

    public enum Phase: String, Sendable, CaseIterable {
        case counting = "Counting points"
        case distributing = "Sorting into chunks"
        case indexing = "Building octree"
        case merging = "Merging octree"
        case writing = "Finishing file"
    }

    public struct Result: Sendable {
        public var pointCount: UInt64
        public var nodeCount: Int
        public var byteCount: Int
        public var levels: Int
        public var info: CopcInfo
        public var minimum: Point3D
        public var maximum: Point3D
    }

    public struct Cancelled: Error { public init() {} }

    public typealias Progress = (Phase, Double) -> Void

    /// Indexes `source` into a COPC file at `output`.
    public static func build(source: LasFile, to output: URL, options: Options = Options(), progress: Progress? = nil, isCancelled: (() -> Bool)? = nil) throws -> Result {
        let job = try Job(source: source, output: output, options: options, progress: progress, isCancelled: isCancelled)
        return try job.run()
    }

    // MARK: - Job

    private final class Job {
        let source: LasFile
        let output: URL
        let options: Options
        let progress: Progress?
        let isCancelled: (() -> Bool)?
        let h: LasHeader
        let dstFormat: Int
        let dstRec: Int
        let eb: Int
        let gridSize: Int
        let maxLevel: Int
        let cubeMin: Point3D
        let cubeSize: Double
        let info: CopcInfo
        let tempDir: URL
        var chunks: [LasChunk] = []
        var writer: CopcWriter!
        var hierarchy: [CopcEntry] = []
        let hierarchyLock = NSLock()
        var chunkNodes: [VoxelKey] = []
        var chunkRoots: [Data?] = []
        var internalNodes: Set<VoxelKey> = []

        init(source: LasFile, output: URL, options: Options, progress: Progress?, isCancelled: (() -> Bool)?) throws {
            self.source = source; self.output = output; self.options = options; self.progress = progress; self.isCancelled = isCancelled
            h = source.header
            dstFormat = h.layout.copcFormat
            eb = h.extraBytes
            dstRec = LasPointLayout(format: dstFormat).baseSize + eb
            let count = h.pointCount
            gridSize = options.countingGrid ?? (count < 100_000_000 ? 128 : count < 500_000_000 ? 256 : 512)
            maxLevel = Int(log2(Double(gridSize)).rounded())
            let ext = Swift.max(h.max.x - h.min.x, h.max.y - h.min.y, h.max.z - h.min.z, 1e-3)
            // Padded by one scale unit: header bounds are often unquantised, so rounded points can sit just outside them.
            let half = ext / 2 * (1 + 1e-9) + Swift.max(h.scale.x, h.scale.y, h.scale.z) + 1e-9
            let center = Point3D(x: (h.min.x + h.max.x) / 2, y: (h.min.y + h.max.y) / 2, z: (h.min.z + h.max.z) / 2)
            cubeMin = Point3D(x: center.x - half, y: center.y - half, z: center.z - half)
            cubeSize = 2 * half
            info = CopcInfo(center: center, halfSize: half, spacing: cubeSize / Double(options.samplingGrid))
            tempDir = output.deletingLastPathComponent().appendingPathComponent(".\(output.deletingPathExtension().lastPathComponent)-indexing-\(UUID().uuidString.prefix(8))", isDirectory: true)
        }

        func check() throws { if isCancelled?() == true { throw Cancelled() } }

        func run() throws -> Result {
            defer { try? FileManager.default.removeItem(at: tempDir) }
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            chunks = try source.chunks()
            writer = try CopcWriter(url: output, source: source, format: dstFormat, extraBytes: eb, info: info)
            let counts = try countPoints()
            try partition(counts)
            try distribute()
            try indexChunks()
            try merge()
            progress?(.writing, 0)
            try writer.finish(hierarchy: hierarchy)
            progress?(.writing, 1)
            let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
            let levels = (hierarchy.map { Int($0.key.level) }.max() ?? 0) + 1
            return Result(pointCount: writer.pointCount, nodeCount: hierarchy.count, byteCount: size, levels: levels, info: writer.finalInfo, minimum: writer.minimum, maximum: writer.maximum)
        }

        // MARK: Cells

        @inline(__always) func cell(_ p: Point3D) -> Int {
            let g = Double(gridSize)
            var cx = Int((p.x - cubeMin.x) / cubeSize * g), cy = Int((p.y - cubeMin.y) / cubeSize * g), cz = Int((p.z - cubeMin.z) / cubeSize * g)
            cx = Swift.min(Swift.max(cx, 0), gridSize - 1); cy = Swift.min(Swift.max(cy, 0), gridSize - 1); cz = Swift.min(Swift.max(cz, 0), gridSize - 1)
            return (cz * gridSize + cy) * gridSize + cx
        }

        /// Cell index of every record in a block (records in the source format).
        func cells(of records: Data) -> [Int32] {
            let rec = Int(h.recordLength)
            let n = records.count / rec
            var out = [Int32](repeating: 0, count: n)
            records.withUnsafeBytes { raw in
                let base = raw.baseAddress!
                for i in 0..<n {
                    let p = base + i * rec
                    let pt = h.coordinate(x: p.loadUnaligned(as: Int32.self), y: p.loadUnaligned(fromByteOffset: 4, as: Int32.self), z: p.loadUnaligned(fromByteOffset: 8, as: Int32.self))
                    out[i] = Int32(cell(pt))
                }
            }
            return out
        }

        // MARK: Phase 1: counting

        func countPoints() throws -> [UInt32] {
            var counts = [UInt32](repeating: 0, count: gridSize * gridSize * gridSize)
            let batch = 64
            var done = 0
            while done < chunks.count {
                try check()
                let range = done..<Swift.min(done + batch, chunks.count)
                var cellLists = [[Int32]](repeating: [], count: range.count)
                var failure: Error?
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: range.count) { i in
                    do {
                        let c = try self.cells(of: try self.source.records(of: self.chunks[range.lowerBound + i]))
                        lock.lock(); cellLists[i] = c; lock.unlock()
                    } catch { lock.lock(); failure = error; lock.unlock() }
                }
                if let f = failure { throw f }
                for list in cellLists { for c in list { counts[Int(c)] &+= 1 } }
                done = range.upperBound
                progress?(.counting, Double(done) / Double(Swift.max(chunks.count, 1)))
            }
            return counts
        }

        // MARK: Phase 2: partition into chunks

        var chunkOfCell: [UInt32] = []

        func partition(_ counts: [UInt32]) throws {
            // Count pyramid: level maxLevel = counts, level L = sums of children.
            var pyramid: [[UInt64]] = Array(repeating: [], count: maxLevel + 1)
            pyramid[maxLevel] = counts.map { UInt64($0) }
            for level in stride(from: maxLevel - 1, through: 0, by: -1) {
                let g = 1 << level, gc = g * 2
                var arr = [UInt64](repeating: 0, count: g * g * g)
                let child = pyramid[level + 1]
                for z in 0..<gc { for y in 0..<gc { for x in 0..<gc {
                    let v = child[(z * gc + y) * gc + x]
                    if v != 0 { arr[((z >> 1) * g + (y >> 1)) * g + (x >> 1)] &+= v }
                } } }
                pyramid[level] = arr
            }
            chunkOfCell = [UInt32](repeating: .max, count: counts.count)
            func visit(_ key: VoxelKey) {
                let level = Int(key.level), g = 1 << level
                let count = pyramid[level][(Int(key.z) * g + Int(key.y)) * g + Int(key.x)]
                if count == 0 { return }
                if count <= UInt64(options.chunkPointLimit) || level == maxLevel {
                    let id = UInt32(chunkNodes.count)
                    chunkNodes.append(key)
                    let span = 1 << (maxLevel - level)
                    let x0 = Int(key.x) * span, y0 = Int(key.y) * span, z0 = Int(key.z) * span
                    for z in z0..<(z0 + span) { for y in y0..<(y0 + span) { for x in x0..<(x0 + span) { chunkOfCell[(z * gridSize + y) * gridSize + x] = id } } }
                } else {
                    internalNodes.insert(key)
                    for c in key.children { visit(c) }
                }
            }
            visit(.root)
            chunkRoots = Array(repeating: nil, count: chunkNodes.count)
        }

        // MARK: Phase 3: distribute records to chunk files

        func chunkFile(_ i: Int) -> URL { tempDir.appendingPathComponent("chunk-\(i).bin") }

        func distribute() throws {
            let batch = 64
            let rec = Int(h.recordLength)
            var done = 0
            while done < chunks.count {
                try check()
                let range = done..<Swift.min(done + batch, chunks.count)
                var blocks = [(Data, [Int32])?](repeating: nil, count: range.count)
                var failure: Error?
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: range.count) { i in
                    do {
                        let d = try self.source.records(of: self.chunks[range.lowerBound + i])
                        let c = self.cells(of: d)
                        lock.lock(); blocks[i] = (d, c); lock.unlock()
                    } catch { lock.lock(); failure = error; lock.unlock() }
                }
                if let f = failure { throw f }
                var buckets: [UInt32: [UInt8]] = [:]
                for case let (d, cells)? in blocks {
                    d.withUnsafeBytes { raw in
                        let base = raw.baseAddress!
                        for (i, c) in cells.enumerated() {
                            let id = chunkOfCell[Int(c)]
                            buckets[id, default: []].append(contentsOf: UnsafeRawBufferPointer(start: base + i * rec, count: rec))
                        }
                    }
                }
                for (id, bytes) in buckets {
                    let url = chunkFile(Int(id))
                    guard let fp = fopen(url.path, "ab") else { throw LasError.corrupt("cannot write \(url.lastPathComponent)") }
                    bytes.withUnsafeBytes { _ = fwrite($0.baseAddress, 1, $0.count, fp) }
                    fclose(fp)
                }
                done = range.upperBound
                progress?(.distributing, Double(done) / Double(Swift.max(chunks.count, 1)))
            }
        }

        // MARK: Phase 4: per-chunk octrees

        final class BuildNode {
            let key: VoxelKey
            let min: Point3D
            let size: Double
            var indices: [Int32] = []
            var children: [BuildNode?] = Array(repeating: nil, count: 8)
            init(key: VoxelKey, min: Point3D, size: Double) { self.key = key; self.min = min; self.size = size }
            var hasChildren: Bool { children.contains { $0 != nil } }
        }

        /// Decoded positions of a records buffer (destination format).
        struct Positions {
            var x: [Double], y: [Double], z: [Double]
            init(records: Data, rec: Int, header h: LasHeader) {
                let n = records.count / rec
                x = [Double](repeating: 0, count: n); y = x; z = x
                records.withUnsafeBytes { raw in
                    let base = raw.baseAddress!
                    for i in 0..<n {
                        let p = base + i * rec
                        let pt = h.coordinate(x: p.loadUnaligned(as: Int32.self), y: p.loadUnaligned(fromByteOffset: 4, as: Int32.self), z: p.loadUnaligned(fromByteOffset: 8, as: Int32.self))
                        x[i] = pt.x; y[i] = pt.y; z[i] = pt.z
                    }
                }
            }
            var count: Int { x.count }
        }

        func nodeBounds(_ key: VoxelKey) -> (Point3D, Double) {
            let size = cubeSize / Double(1 << key.level)
            return (Point3D(x: cubeMin.x + Double(key.x) * size, y: cubeMin.y + Double(key.y) * size, z: cubeMin.z + Double(key.z) * size), size)
        }

        /// Splits `node` until leaves hold at most `leafPointLimit` points.
        func split(_ node: BuildNode, _ pos: Positions, depthLimit: Int32) {
            guard node.indices.count > options.leafPointLimit, node.key.level < depthLimit else { return }
            var parts = [[Int32]](repeating: [], count: 8)
            let half = node.size / 2
            let cx = node.min.x + half, cy = node.min.y + half, cz = node.min.z + half
            for i in node.indices {
                let ii = Int(i)
                let o = (pos.x[ii] >= cx ? 1 : 0) | (pos.y[ii] >= cy ? 2 : 0) | (pos.z[ii] >= cz ? 4 : 0)
                parts[o].append(i)
            }
            node.indices = []
            for o in 0..<8 where !parts[o].isEmpty {
                let (mn, sz) = nodeBounds(node.key.child(o))
                let child = BuildNode(key: node.key.child(o), min: mn, size: sz)
                child.indices = parts[o]
                node.children[o] = child
                split(child, pos, depthLimit: depthLimit)
            }
        }

        /// Scratch buffers for one sampling task.
        final class Sampler {
            let grid: Int
            var best: [Int32]
            var bestDist: [Float]
            var touched: [Int32] = []
            var stamp: [Int32]
            var nodeStamp: Int32 = 0
            init(grid: Int, pointCount: Int) {
                self.grid = grid
                best = [Int32](repeating: -1, count: grid * grid * grid)
                bestDist = [Float](repeating: 0, count: grid * grid * grid)
                stamp = [Int32](repeating: 0, count: pointCount)
            }
        }

        /// Bottom-up: each internal node takes, from its children, the point
        /// nearest the centre of every occupied cell of its sampling grid.
        func sample(_ node: BuildNode, _ pos: Positions, _ s: Sampler) {
            guard node.hasChildren else { return }
            for case let c? in node.children { sample(c, pos, s) }
            s.nodeStamp &+= 1
            let g = Double(s.grid), cellSize = node.size / g
            s.touched.removeAll(keepingCapacity: true)
            for case let c? in node.children {
                for i in c.indices {
                    let ii = Int(i)
                    var cx = Int((pos.x[ii] - node.min.x) / cellSize), cy = Int((pos.y[ii] - node.min.y) / cellSize), cz = Int((pos.z[ii] - node.min.z) / cellSize)
                    cx = Swift.min(Swift.max(cx, 0), s.grid - 1); cy = Swift.min(Swift.max(cy, 0), s.grid - 1); cz = Swift.min(Swift.max(cz, 0), s.grid - 1)
                    let idx = (cz * s.grid + cy) * s.grid + cx
                    let dx = pos.x[ii] - (node.min.x + (Double(cx) + 0.5) * cellSize)
                    let dy = pos.y[ii] - (node.min.y + (Double(cy) + 0.5) * cellSize)
                    let dz = pos.z[ii] - (node.min.z + (Double(cz) + 0.5) * cellSize)
                    let d = Float(dx * dx + dy * dy + dz * dz)
                    if s.best[idx] < 0 { s.best[idx] = i; s.bestDist[idx] = d; s.touched.append(Int32(idx)) }
                    else if d < s.bestDist[idx] { s.best[idx] = i; s.bestDist[idx] = d }
                }
            }
            node.indices.reserveCapacity(s.touched.count)
            for t in s.touched {
                let i = s.best[Int(t)]
                node.indices.append(i)
                s.stamp[Int(i)] = s.nodeStamp
                s.best[Int(t)] = -1
            }
            for case let c? in node.children { c.indices.removeAll { s.stamp[Int($0)] == s.nodeStamp } }
        }

        /// Records of the given indices, gathered into one buffer.
        func gather(_ indices: [Int32], from records: Data) -> Data {
            var out = Data(count: indices.count * dstRec)
            records.withUnsafeBytes { src in
                out.withUnsafeMutableBytes { dst in
                    let sb = src.baseAddress!, db = dst.baseAddress!
                    for (k, i) in indices.enumerated() { (db + k * dstRec).copyMemory(from: sb + Int(i) * dstRec, byteCount: dstRec) }
                }
            }
            return out
        }

        func bounds(of indices: [Int32], _ pos: Positions) -> (Point3D, Point3D) {
            var lo = Point3D(x: .infinity, y: .infinity, z: .infinity), hi = Point3D(x: -.infinity, y: -.infinity, z: -.infinity)
            for i in indices {
                let ii = Int(i)
                lo.x = Swift.min(lo.x, pos.x[ii]); lo.y = Swift.min(lo.y, pos.y[ii]); lo.z = Swift.min(lo.z, pos.z[ii])
                hi.x = Swift.max(hi.x, pos.x[ii]); hi.y = Swift.max(hi.y, pos.y[ii]); hi.z = Swift.max(hi.z, pos.z[ii])
            }
            return (lo, hi)
        }

        /// Compresses and writes one node, adding its hierarchy entry.
        func emit(_ node: BuildNode, records: Data, _ pos: Positions) throws {
            guard !node.indices.isEmpty else { return }
            let data = gather(node.indices, from: records)
            let compressed = try compress(data, count: node.indices.count)
            let (lo, hi) = bounds(of: node.indices, pos)
            let off = try writer.append(chunk: compressed, pointCount: node.indices.count, minimum: lo, maximum: hi)
            hierarchyLock.lock()
            hierarchy.append(CopcEntry(key: node.key, offset: off, byteSize: Int32(compressed.count), pointCount: Int32(node.indices.count)))
            hierarchyLock.unlock()
        }

        func compress(_ records: Data, count: Int) throws -> Data {
            guard let c = lzp_compressor_create(Int32(dstFormat), Int32(eb)) else { throw LasError.decodeFailed("compressor") }
            defer { lzp_compressor_destroy(c) }
            records.withUnsafeBytes { raw in
                let base = raw.bindMemory(to: UInt8.self).baseAddress!
                for i in 0..<count { lzp_compressor_add(c, base + i * dstRec) }
            }
            var ptr: UnsafeMutablePointer<UInt8>? = nil
            let n = lzp_compressor_finish(c, &ptr)
            guard n > 0, let p = ptr else { throw LasError.decodeFailed("chunk compression") }
            defer { lzp_free(p) }
            return Data(bytes: p, count: Int(n))
        }

        func indexChunks() throws {
            let total = chunkNodes.count
            var finished = 0
            var failure: Error?
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: total) { i in
                if (try? self.check()) == nil { return }
                do {
                    try self.indexChunk(i)
                    lock.lock(); finished += 1; let f = finished; lock.unlock()
                    self.progress?(.indexing, Double(f) / Double(total))
                } catch { lock.lock(); failure = error; lock.unlock() }
            }
            if let f = failure { throw f }
            try check()
        }

        func indexChunk(_ i: Int) throws {
            let key = chunkNodes[i]
            let url = chunkFile(i)
            guard FileManager.default.fileExists(atPath: url.path) else { chunkRoots[i] = Data(); return }
            let raw = try Data(contentsOf: url)
            let records = LasRecordConverter.convert(raw, from: h, to: dstFormat)
            try? FileManager.default.removeItem(at: url)
            let pos = Positions(records: records, rec: dstRec, header: h)
            let (mn, sz) = nodeBounds(key)
            let root = BuildNode(key: key, min: mn, size: sz)
            root.indices = Array(0..<Int32(pos.count))
            split(root, pos, depthLimit: key.level + 24)
            let sampler = Sampler(grid: options.samplingGrid, pointCount: pos.count)
            sample(root, pos, sampler)
            // Write everything below the chunk root; the root's points go to the merge.
            func walk(_ n: BuildNode) throws {
                for case let c? in n.children { try emit(c, records: records, pos); try walk(c) }
            }
            try walk(root)
            let rootData = gather(root.indices, from: records)
            hierarchyLock.lock(); chunkRoots[i] = rootData; hierarchyLock.unlock()
        }

        // MARK: Phase 5: merge chunk roots

        func merge() throws {
            progress?(.merging, 0)
            // All chunk-root records in one buffer; each chunk root is a leaf of the partition tree.
            var all = Data()
            var starts: [Int] = []
            for d in chunkRoots { starts.append(all.count / dstRec); all.append(d ?? Data()) }
            let pos = Positions(records: all, rec: dstRec, header: h)
            var nodes: [VoxelKey: BuildNode] = [:]
            func node(_ key: VoxelKey) -> BuildNode {
                if let n = nodes[key] { return n }
                let (mn, sz) = nodeBounds(key)
                let n = BuildNode(key: key, min: mn, size: sz)
                nodes[key] = n
                if let p = key.parent {
                    let parent = node(p)
                    parent.children[Int(key.x & 1) | Int(key.y & 1) << 1 | Int(key.z & 1) << 2] = n
                }
                return n
            }
            for (i, key) in chunkNodes.enumerated() {
                let n = node(key)
                let count = (chunkRoots[i]?.count ?? 0) / dstRec
                n.indices = Array(Int32(starts[i])..<Int32(starts[i] + count))
            }
            let root = node(.root)
            if pos.count > 0 {
                let sampler = Sampler(grid: options.samplingGrid, pointCount: pos.count)
                sample(root, pos, sampler)
            }
            var emitted = 0
            let total = nodes.count
            for n in nodes.values.sorted(by: { $0.key < $1.key }) {
                try check()
                try emit(n, records: all, pos)
                emitted += 1
                progress?(.merging, Double(emitted) / Double(Swift.max(total, 1)))
            }
        }
    }
}
