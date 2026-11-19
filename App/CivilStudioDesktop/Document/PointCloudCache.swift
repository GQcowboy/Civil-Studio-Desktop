import Foundation
import AppKit
import Combine
import Metal
import simd
import CivilCore

/// Opens the COPC files behind the drawing's point clouds, decodes octree
/// nodes on demand in the background, keeps decoded nodes (and their GPU
/// buffers) in a bounded LRU cache, and tells the views when new data arrives.
final class PointCloudCache: ObservableObject {
    unowned let document: ProjectDocument

    /// Decoded node: file-space integer coordinates plus packed attributes
    /// (rgba8, intensity u16, classification u8, pad), 20 bytes per point.
    final class NodeData {
        let key: VoxelKey
        let count: Int
        let positions: [Int32]
        let attributes: [UInt8]
        var lastUse: UInt64 = 0
        private var gpu: (MTLBuffer, MTLBuffer)?
        private let lock = NSLock()

        init(key: VoxelKey, block: PointBlock, rgbScale: Double) {
            self.key = key
            count = block.count
            positions = block.xyz
            var a = [UInt8](repeating: 0, count: block.count * 8)
            for i in 0..<block.count {
                if let rgb = block.rgb {
                    a[8 * i] = UInt8(min(255, Double(rgb[3 * i]) * rgbScale))
                    a[8 * i + 1] = UInt8(min(255, Double(rgb[3 * i + 1]) * rgbScale))
                    a[8 * i + 2] = UInt8(min(255, Double(rgb[3 * i + 2]) * rgbScale))
                } else {
                    a[8 * i] = 200; a[8 * i + 1] = 200; a[8 * i + 2] = 200
                }
                a[8 * i + 3] = 255
                let it = block.intensity[i]
                a[8 * i + 4] = UInt8(it & 0xFF); a[8 * i + 5] = UInt8(it >> 8)
                a[8 * i + 6] = block.classification[i]
            }
            attributes = a
        }

        var byteCount: Int { count * 20 }

        /// Vertex buffers on `device`, created once.
        func buffers(on device: MTLDevice) -> (positions: MTLBuffer, attributes: MTLBuffer)? {
            lock.lock(); defer { lock.unlock() }
            if let g = gpu { return g }
            guard count > 0,
                  let p = positions.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
                  let a = attributes.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else { return nil }
            p.label = "pc.pos.\(key)"; a.label = "pc.attr.\(key)"
            gpu = (p, a)
            return gpu
        }
    }

    /// An opened COPC file with its hierarchy and node store.
    final class Loaded {
        let url: URL
        let file: LasFile
        let hierarchy: PointCloudHierarchy
        /// Intensity stretch measured on the root node (2nd–98th percentile).
        let intensityRange: (Double, Double)
        /// 16-bit → 8-bit colour factor (files often store 8-bit colour in 16-bit fields).
        let rgbScale: Double
        let hasColor: Bool
        private let lock = NSLock()
        private var nodes: [VoxelKey: NodeData] = [:]
        private var pending: Set<VoxelKey> = []
        private(set) var bytesLoaded = 0
        /// Classification codes found in the root node (a sample of the whole file), for the classes panel.
        private(set) var sampleClasses: Set<Int> = []

        init(url: URL) throws {
            self.url = url
            file = try LasFile(url: url)
            guard let info = file.copc else { throw LasError.unsupported("\(url.lastPathComponent) is not a COPC file (index it with Attach Point Cloud)") }
            hierarchy = PointCloudHierarchy(info: info, entries: try file.hierarchy())
            hasColor = file.header.layout.rgbOffset != nil
            var scale = 1.0 / 65535.0 * 255.0
            var range = (0.0, 65535.0)
            if let root = hierarchy.root, root.pointCount > 0, let block = try? file.decode(file.records(of: root)) {
                if let rgb = block.rgb, rgb.max() ?? 0 <= 255 { scale = 1 }
                let sorted = block.intensity.sorted()
                if !sorted.isEmpty {
                    let lo = Double(sorted[sorted.count * 2 / 100]), hi = Double(sorted[min(sorted.count - 1, sorted.count * 98 / 100)])
                    if hi > lo { range = (lo, hi) }
                }
                sampleClasses = Set(block.classification.map { Int($0) })
                let data = NodeData(key: root.key, block: block, rgbScale: scale)
                nodes[root.key] = data
                bytesLoaded = data.byteCount
            }
            rgbScale = scale
            intensityRange = range
        }

        func node(_ key: VoxelKey, tick: UInt64) -> NodeData? {
            lock.lock(); defer { lock.unlock() }
            guard let n = nodes[key] else { return nil }
            n.lastUse = tick
            return n
        }

        func isLoadedOrPending(_ key: VoxelKey) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return nodes[key] != nil || pending.contains(key)
        }

        var loadedCount: Int { lock.lock(); defer { lock.unlock() }; return nodes.count }
        var pendingCount: Int { lock.lock(); defer { lock.unlock() }; return pending.count }

        /// Marks keys pending and returns the ones that were not already known.
        fileprivate func claim(_ keys: [VoxelKey]) -> [VoxelKey] {
            lock.lock(); defer { lock.unlock() }
            var out: [VoxelKey] = []
            for k in keys where nodes[k] == nil && !pending.contains(k) { pending.insert(k); out.append(k) }
            return out
        }

        fileprivate func store(_ data: NodeData?, for key: VoxelKey) {
            lock.lock(); defer { lock.unlock() }
            pending.remove(key)
            if let data { nodes[key] = data; bytesLoaded += data.byteCount }
        }

        /// Drops least-recently used nodes (never the root) above `budget` bytes.
        fileprivate func evict(to budget: Int, keeping tick: UInt64) {
            lock.lock(); defer { lock.unlock() }
            guard bytesLoaded > budget else { return }
            let victims = nodes.values.filter { $0.key != .root && $0.lastUse < tick }.sorted { $0.lastUse < $1.lastUse }
            for v in victims {
                guard bytesLoaded > budget else { break }
                nodes[v.key] = nil
                bytesLoaded -= v.byteCount
            }
        }

        /// Loaded nodes whose cube (file space) intersects `box`.
        func loadedNodes(intersecting lo: Point3D, _ hi: Point3D) -> [NodeData] {
            lock.lock(); defer { lock.unlock() }
            return nodes.values.filter { n in
                let b = hierarchy.bounds(of: n.key)
                return b.max.x >= lo.x && b.min.x <= hi.x && b.max.y >= lo.y && b.min.y <= hi.y && b.max.z >= lo.z && b.min.z <= hi.z
            }
        }
    }

    enum Status {
        case loaded(Loaded)
        case notFound(String)
        case error(String)
        case unloaded

        var loaded: Loaded? { if case .loaded(let l) = self { return l } else { return nil } }
        var text: String {
            switch self {
            case .loaded(let l): return "Loaded (\(l.hierarchy.entries.count) nodes)"
            case .notFound(let p): return "Not found: \(p)"
            case .error(let e): return "Error: \(e)"
            case .unloaded: return "Unloaded"
            }
        }
    }

    private var entries: [UUID: (fingerprint: Int, status: Status)] = [:]
    private var files: [String: Loaded] = [:]
    private let decodeQueue = DispatchQueue(label: "civilstudio.pointcloud.decode", qos: .userInitiated, attributes: .concurrent)
    private let decodeLimit = DispatchSemaphore(value: max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
    private var bumpScheduled = false
    /// Bumped whenever node data arrives or a file is (re)opened.
    @Published private(set) var generation = 0
    var onChange: (() -> Void)?
    /// Bytes of decoded nodes kept per file.
    var memoryBudget = 1_200_000_000
    /// Incremented per rendered frame; nodes used in the frame are safe from eviction.
    private(set) var tick: UInt64 = 1

    init(document: ProjectDocument) { self.document = document }

    // MARK: Opening

    func status(of c: PointCloud) -> Status {
        if c.isUnloaded { return .unloaded }
        var h = Hasher()
        h.combine(c.path); h.combine(c.isRelative); h.combine(document.fileURL?.standardizedFileURL.path ?? "")
        let fp = h.finalize()
        if let e = entries[c.id], e.fingerprint == fp { return e.status }
        let status: Status
        if let url = c.fileURL(hostURL: document.fileURL) {
            let key = url.standardizedFileURL.path
            if let l = files[key] { status = .loaded(l) }
            else if !FileManager.default.fileExists(atPath: key) { status = .notFound(c.path) }
            else {
                do { let l = try Loaded(url: url); files[key] = l; status = .loaded(l) }
                catch { status = .error(error.localizedDescription) }
            }
        } else {
            status = .notFound(c.path)
        }
        entries[c.id] = (fp, status)
        return status
    }

    func loaded(_ c: PointCloud) -> Loaded? { status(of: c).loaded }

    /// Loaded, visible clouds with their files.
    func visible() -> [(PointCloud, Loaded)] {
        let p = document.project
        return p.pointClouds.compactMap { c in
            guard !c.isUnloaded, p.isLayerVisible(c.layer), let l = loaded(c) else { return nil }
            return (c, l)
        }
    }

    /// Forgets one cloud's file (or all) so it is re-read.
    func reload(_ id: UUID? = nil) {
        if let id, let e = entries[id], case .loaded(let l) = e.status { files[l.url.standardizedFileURL.path] = nil; entries[id] = nil }
        else { files.removeAll(); entries.removeAll() }
        bump()
    }

    func invalidate() { entries.removeAll(); bump() }

    private func bump() { generation += 1; onChange?() }

    func nextTick() { tick &+= 1 }

    // MARK: Loading

    /// Schedules background decoding of nodes not yet loaded. Safe from any thread.
    func request(_ l: Loaded, keys: [VoxelKey]) {
        let fresh = l.claim(keys)
        guard !fresh.isEmpty else { return }
        for key in fresh {
            decodeQueue.async { [weak self] in
                guard let self else { return }
                self.decodeLimit.wait()
                defer { self.decodeLimit.signal() }
                var data: NodeData? = nil
                if let e = l.hierarchy.entry(key), let records = try? l.file.records(of: e) {
                    data = NodeData(key: key, block: l.file.decode(records), rgbScale: l.rgbScale)
                }
                l.store(data, for: key)
                l.evict(to: self.memoryBudget, keeping: self.tick)
                self.scheduleBump()
            }
        }
    }

    private func scheduleBump() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.bumpScheduled else { return }
            self.bumpScheduled = true
            // Coalesce arrivals into at most ~30 redraws a second.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.033) {
                self.bumpScheduled = false
                self.bump()
            }
        }
    }

    // MARK: Geometry queries

    /// Nearest loaded point (drawing space) to a plan position within `tolerance`.
    func nearestPoint(to w: Point2D, in c: PointCloud, tolerance tol: Double) -> Point3D? {
        guard let l = loaded(c) else { return nil }
        let unit = document.project.linearUnit
        let lo = c.toFile(Point3D(x: w.x - tol, y: w.y - tol, z: 0), drawingUnit: unit), hi = c.toFile(Point3D(x: w.x + tol, y: w.y + tol, z: 0), drawingUnit: unit)
        let box = (Point3D(x: min(lo.x, hi.x), y: min(lo.y, hi.y), z: -.infinity), Point3D(x: max(lo.x, hi.x), y: max(lo.y, hi.y), z: .infinity))
        let h = l.file.header
        var best: (Double, Point3D)? = nil
        for n in l.loadedNodes(intersecting: box.0, box.1) {
            for i in 0..<n.count {
                let fp = h.coordinate(x: n.positions[3 * i], y: n.positions[3 * i + 1], z: n.positions[3 * i + 2])
                guard fp.x >= box.0.x, fp.x <= box.1.x, fp.y >= box.0.y, fp.y <= box.1.y else { continue }
                let d = c.toDrawing(fp, drawingUnit: unit)
                guard c.shows(d, class: Int(n.attributes[8 * i + 6])) else { continue }
                let dist = d.plan.distance(to: w)
                if dist <= tol, best == nil || dist < best!.0 { best = (dist, d) }
            }
        }
        return best?.1
    }

    /// Points of a cloud within `halfWidth` of the line a→b (drawing space), as
    /// (distance along the line, elevation, rgb). Reads the needed nodes synchronously.
    func sectionPoints(in c: PointCloud, from a: Point2D, to b: Point2D, halfWidth: Double, limit: Int = 300_000) -> [(offset: Double, z: Double, rgb: (UInt8, UInt8, UInt8), cls: Int)] {
        guard let l = loaded(c) else { return [] }
        let unit = document.project.linearUnit
        let len = a.distance(to: b)
        guard len > 1e-9 else { return [] }
        let dir = (b - a) * (1 / len)
        // File-space box around the slab.
        let corners = [a, b].flatMap { q in [Point2D(x: q.x - halfWidth, y: q.y - halfWidth), Point2D(x: q.x + halfWidth, y: q.y + halfWidth)] }.map { c.toFile(Point3D(x: $0.x, y: $0.y, z: 0), drawingUnit: unit) }
        let lo = Point3D(x: corners.map(\.x).min()!, y: corners.map(\.y).min()!, z: -.infinity), hi = Point3D(x: corners.map(\.x).max()!, y: corners.map(\.y).max()!, z: .infinity)
        let hier = l.hierarchy
        var keys: [VoxelKey] = []
        var stack: [VoxelKey] = [.root]
        while let k = stack.popLast() {
            guard let e = hier.entry(k) else { continue }
            let nb = hier.bounds(of: k)
            guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y else { continue }
            if e.pointCount > 0 { keys.append(k) }
            stack.append(contentsOf: hier.childKeys(of: k))
        }
        let h = l.file.header
        var out: [(offset: Double, z: Double, rgb: (UInt8, UInt8, UInt8), cls: Int)] = []
        for k in keys {
            guard let n = l.node(k, tick: tick) ?? loadNow(l, k) else { continue }
            for i in 0..<n.count {
                let fp = h.coordinate(x: n.positions[3 * i], y: n.positions[3 * i + 1], z: n.positions[3 * i + 2])
                guard fp.x >= lo.x, fp.x <= hi.x, fp.y >= lo.y, fp.y <= hi.y else { continue }
                let d = c.toDrawing(fp, drawingUnit: unit)
                let v = d.plan - a
                let along = v.dx * dir.dx + v.dy * dir.dy
                let across = abs(v.dx * dir.dy - v.dy * dir.dx)
                guard along >= 0, along <= len, across <= halfWidth, c.shows(d, class: Int(n.attributes[8 * i + 6])) else { continue }
                out.append((along, d.z, (n.attributes[8 * i], n.attributes[8 * i + 1], n.attributes[8 * i + 2]), c.classification(of: d, original: Int(n.attributes[8 * i + 6]))))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    /// Every point of a cloud within `radius` of a plan position (drawing space, crops applied), all levels.
    func points(near w: Point2D, radius: Double, in c: PointCloud) -> [Point3D] {
        guard let l = loaded(c) else { return [] }
        let unit = document.project.linearUnit
        let corners = [Point2D(x: w.x - radius, y: w.y - radius), Point2D(x: w.x + radius, y: w.y - radius), Point2D(x: w.x + radius, y: w.y + radius), Point2D(x: w.x - radius, y: w.y + radius)].map { c.toFile(Point3D(x: $0.x, y: $0.y, z: 0), drawingUnit: unit) }
        let lo = Point3D(x: corners.map(\.x).min()!, y: corners.map(\.y).min()!, z: -.infinity), hi = Point3D(x: corners.map(\.x).max()!, y: corners.map(\.y).max()!, z: .infinity)
        let hier = l.hierarchy
        var keys: [VoxelKey] = []
        var stack: [VoxelKey] = [.root]
        while let k = stack.popLast() {
            guard let e = hier.entry(k) else { continue }
            let nb = hier.bounds(of: k)
            guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y else { continue }
            if e.pointCount > 0 { keys.append(k) }
            stack.append(contentsOf: hier.childKeys(of: k))
        }
        let h = l.file.header
        var out: [Point3D] = []
        for k in keys {
            guard let n = l.node(k, tick: tick) ?? loadNow(l, k) else { continue }
            for i in 0..<n.count {
                let fp = h.coordinate(x: n.positions[3 * i], y: n.positions[3 * i + 1], z: n.positions[3 * i + 2])
                guard fp.x >= lo.x, fp.x <= hi.x, fp.y >= lo.y, fp.y <= hi.y else { continue }
                let d = c.toDrawing(fp, drawingUnit: unit)
                guard d.plan.distance(to: w) <= radius, c.shows(d, class: Int(n.attributes[8 * i + 6])) else { continue }
                out.append(d)
                if out.count >= 2_000_000 { return out }
            }
        }
        return out
    }

    /// Calls `visit` with every shown point of a cloud whose plan position is in a box (drawing space,
    /// crops and class filter applied, all levels, reading the nodes it needs). `visit` returns false to stop.
    func visitPoints(in c: PointCloud, bounds b: Bounds2D, _ visit: (Point3D) -> Bool) {
        guard let l = loaded(c) else { return }
        let unit = document.project.linearUnit
        let corners = [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)].map { c.toFile(Point3D(x: $0.x, y: $0.y, z: 0), drawingUnit: unit) }
        let lo = Point3D(x: corners.map(\.x).min()!, y: corners.map(\.y).min()!, z: -.infinity), hi = Point3D(x: corners.map(\.x).max()!, y: corners.map(\.y).max()!, z: .infinity)
        let hier = l.hierarchy
        var keys: [VoxelKey] = []
        var stack: [VoxelKey] = [.root]
        while let k = stack.popLast() {
            guard let e = hier.entry(k) else { continue }
            let nb = hier.bounds(of: k)
            guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y else { continue }
            if e.pointCount > 0 { keys.append(k) }
            stack.append(contentsOf: hier.childKeys(of: k))
        }
        let h = l.file.header
        for k in keys {
            guard let n = l.node(k, tick: tick) ?? loadNow(l, k) else { continue }
            for i in 0..<n.count {
                let fp = h.coordinate(x: n.positions[3 * i], y: n.positions[3 * i + 1], z: n.positions[3 * i + 2])
                guard fp.x >= lo.x, fp.x <= hi.x, fp.y >= lo.y, fp.y <= hi.y else { continue }
                let d = c.toDrawing(fp, drawingUnit: unit)
                guard d.x >= b.minX, d.x <= b.maxX, d.y >= b.minY, d.y <= b.maxY, c.shows(d, class: Int(n.attributes[8 * i + 6])) else { continue }
                if !visit(d) { return }
            }
        }
    }

    /// Every shown point of a cloud inside a selection volume, all levels (up to `limit`).
    func points(in v: PointCloudVolume, cloud c: PointCloud, limit: Int = 3_000_000) -> [Point3D] {
        guard !v.isEmpty else { return [] }
        let b = v.bounds ?? c.bounds(drawingUnit: document.project.linearUnit)
        guard let b else { return [] }
        var out: [Point3D] = []
        visitPoints(in: c, bounds: b) { d in
            if v.contains(d) { out.append(d) }
            return out.count < limit
        }
        return out
    }

    /// Decodes a node on the calling thread and stores it.
    private func loadNow(_ l: Loaded, _ key: VoxelKey) -> NodeData? {
        guard let e = l.hierarchy.entry(key), e.pointCount > 0, let records = try? l.file.records(of: e) else { return nil }
        _ = l.claim([key])
        let data = NodeData(key: key, block: l.file.decode(records), rgbScale: l.rgbScale)
        l.store(data, for: key)
        return data
    }

    /// The loaded, visible point of a cloud that a view ray passes closest to
    /// the eye: among the points within `tanTolerance` × depth of the ray
    /// (`eye` and the unit `direction` are in the caller's space, reached
    /// from drawing coordinates through `toScene`), the nearest one along it.
    /// Nodes are pruned by bounding sphere first, so clouds off the ray cost
    /// almost nothing. Nil when no point is under the cursor.
    func nearestLoadedPoint(in c: PointCloud, eye: SIMD3<Double>, direction: SIMD3<Double>, tanTolerance: Double, radius within: Double = 0, toScene: (Point3D) -> SIMD3<Double>) -> Point3D? {
        guard let l = loaded(c) else { return nil }
        let unit = document.project.linearUnit
        let h = l.file.header
        let hier = l.hierarchy
        let everything = (Point3D(x: -.infinity, y: -.infinity, z: -.infinity), Point3D(x: .infinity, y: .infinity, z: .infinity))
        var best: (depth: Double, point: Point3D)? = nil
        for n in l.loadedNodes(intersecting: everything.0, everything.1) {
            let b = hier.bounds(of: n.key)
            var corners: [SIMD3<Double>] = []
            for x in [b.min.x, b.max.x] { for y in [b.min.y, b.max.y] { for z in [b.min.z, b.max.z] { corners.append(toScene(c.toDrawing(Point3D(x: x, y: y, z: z), drawingUnit: unit))) } } }
            let centre = corners.reduce(SIMD3<Double>(repeating: 0), +) / Double(corners.count)
            let radius = corners.map { simd_length($0 - centre) }.max() ?? 0
            let rel = centre - eye
            let t = simd_dot(rel, direction)
            guard t + radius > 0 else { continue }                                   // wholly behind the eye
            if let best, t - radius >= best.depth { continue }                      // wholly beyond the best point
            guard simd_length(rel - direction * t) <= radius + within + tanTolerance * (t + radius) else { continue }
            for i in 0..<n.count {
                let fp = h.coordinate(x: n.positions[3 * i], y: n.positions[3 * i + 1], z: n.positions[3 * i + 2])
                let d = c.toDrawing(fp, drawingUnit: unit)
                let r = toScene(d) - eye
                let depth = simd_dot(r, direction)
                guard depth > 0, best == nil || depth < best!.depth else { continue }
                guard simd_length(r - direction * depth) <= within + tanTolerance * depth, c.shows(d, class: Int(n.attributes[8 * i + 6])) else { continue }
                best = (depth, d)
            }
        }
        return best?.point
    }

    /// Loaded, visible points of a cloud inside a volume: the drawn subset,
    /// so an estimate that grows as finer nodes stream in.
    func loadedPointCount(in v: PointCloudVolume, cloud c: PointCloud) -> Int {
        guard !v.isEmpty, let l = loaded(c) else { return 0 }
        let unit = document.project.linearUnit
        let h = l.file.header
        var lo = Point3D(x: -.infinity, y: -.infinity, z: -.infinity), hi = Point3D(x: .infinity, y: .infinity, z: .infinity)
        if let b = v.bounds {
            let corners = [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)].map { c.toFile(Point3D(x: $0.x, y: $0.y, z: 0), drawingUnit: unit) }
            lo = Point3D(x: corners.map(\.x).min()!, y: corners.map(\.y).min()!, z: -.infinity)
            hi = Point3D(x: corners.map(\.x).max()!, y: corners.map(\.y).max()!, z: .infinity)
        }
        var n = 0
        for node in l.loadedNodes(intersecting: lo, hi) {
            for i in 0..<node.count {
                let d = c.toDrawing(h.coordinate(x: node.positions[3 * i], y: node.positions[3 * i + 1], z: node.positions[3 * i + 2]), drawingUnit: unit)
                guard v.contains(d), c.shows(d, class: Int(node.attributes[8 * i + 6])) else { continue }
                n += 1
            }
        }
        return n
    }

    /// Plan distance to the nearest loaded point (infinite when none is near).
    func distance(from w: Point2D, to c: PointCloud, tolerance tol: Double) -> Double {
        nearestPoint(to: w, in: c, tolerance: tol).map { $0.plan.distance(to: w) } ?? .infinity
    }
}
