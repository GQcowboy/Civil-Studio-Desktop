import SwiftUI
import AppKit
import CivilCore

// Drape to Cloud: linework that takes its elevations from a point cloud.
//
//   POINTCLOUDDRAPE    the dialog: the selected lines, arcs, polylines and superlines are draped onto a cloud.
//   -POINTCLOUDDRAPE   the same from the command line: rule, search distance, vertex spacing, weeding.
//
// A plain line has one elevation, so a draped line, arc or polyline becomes a new superline (in the
// "Point Cloud Features" site); a superline is updated where it is, or copied. The reading of the cloud is
// `CloudDrape` in CivilCore; the points come from the whole file, not from what happens to be on screen.

/// Reads the points of a cloud that lie beside a stretch of a line, straight from its file. Any thread.
final class CloudStripReader {
    let cloud: PointCloud
    let file: LasFile
    let hierarchy: PointCloudHierarchy
    let unit: LinearUnit
    let halfWidth: Double
    var isCancelled: (() -> Bool)?
    private(set) var cancelled = false
    private(set) var failed: Error?
    /// Decoded nodes, kept while neighbouring stretches of the line want them again.
    private var blocks: [VoxelKey: PointBlock] = [:]
    private var order: [VoxelKey] = []
    private var held = 0
    private let budget = 12_000_000

    init(cloud: PointCloud, file: LasFile, hierarchy: PointCloudHierarchy, unit: LinearUnit, halfWidth: Double) {
        self.cloud = cloud; self.file = file; self.hierarchy = hierarchy; self.unit = unit; self.halfWidth = halfWidth
    }

    private func block(_ k: VoxelKey, _ e: CopcEntry) -> PointBlock? {
        if let b = blocks[k] { return b }
        do {
            let b = file.decode(try file.records(of: e))
            blocks[k] = b; order.append(k); held += b.count
            while held > budget, order.count > 1 { let old = order.removeFirst(); held -= blocks[old]?.count ?? 0; blocks[old] = nil }
            return b
        } catch { failed = error; return nil }
    }

    /// The cloud's shown points within the half width of the stretch a→b and of its two ends, each with its
    /// distance along it from `a` (negative before `a`, more than the length past `b`).
    func samples(from a: Point2D, to b: Point2D) -> [CloudDrape.Sample] {
        let len = a.distance(to: b)
        guard len > 1e-9, !cancelled else { return [] }
        let dir = (b - a) * (1 / len)
        let h = file.header
        var out: [CloudDrape.Sample] = []
        // The stretch, run on by the half width at both ends, is read in pieces, so that a long line running
        // corner to corner does not ask for every node in the rectangle it spans.
        let from = -halfWidth, to = len + halfWidth
        let pieces = max(1, Int(((to - from) / max(halfWidth * 40, len / 400)).rounded(.up)))
        for i in 0..<pieces {
            if isCancelled?() == true { cancelled = true; return [] }
            let s0 = from + (to - from) * Double(i) / Double(pieces), s1 = from + (to - from) * Double(i + 1) / Double(pieces)
            let p0 = Point2D(x: a.x + dir.dx * s0, y: a.y + dir.dy * s0), p1 = Point2D(x: a.x + dir.dx * s1, y: a.y + dir.dy * s1)
            let (lo, hi) = cloud.fileBox(over: Bounds2D(minX: min(p0.x, p1.x) - halfWidth, minY: min(p0.y, p1.y) - halfWidth, maxX: max(p0.x, p1.x) + halfWidth, maxY: max(p0.y, p1.y) + halfWidth), drawingUnit: unit)
            var stack: [VoxelKey] = [.root]
            while let k = stack.popLast() {
                guard let e = hierarchy.entry(k) else { continue }
                let nb = hierarchy.bounds(of: k)
                guard nb.max.x >= lo.x, nb.min.x <= hi.x, nb.max.y >= lo.y, nb.min.y <= hi.y, nb.max.z >= lo.z, nb.min.z <= hi.z else { continue }
                stack.append(contentsOf: hierarchy.childKeys(of: k))
                guard e.pointCount > 0, let blk = block(k, e) else { continue }
                for j in 0..<blk.count {
                    let fp = blk.point(j, header: h)
                    guard fp.x >= lo.x, fp.x <= hi.x, fp.y >= lo.y, fp.y <= hi.y else { continue }
                    let d = cloud.toDrawing(fp, drawingUnit: unit)
                    let v = d.plan - a
                    let along = v.dx * dir.dx + v.dy * dir.dy
                    // Each piece takes the points from its start up to (not at) its end; the last takes its end too.
                    guard along >= s0, i == pieces - 1 ? along <= s1 : along < s1, abs(v.dx * dir.dy - v.dy * dir.dx) <= halfWidth else { continue }
                    let cls = Int(blk.classification[j])
                    guard cloud.shows(d, class: cls) else { continue }
                    out.append(.init(along: along, z: d.z, cls: cloud.classification(of: d, original: cls)))
                }
            }
        }
        return out
    }
}

/// One thing to drape: where it runs in plan, and what it is.
struct DrapeSource: Equatable {
    var ref: EntityRef
    var name: String
    var path: [Point2D]
    var closed: Bool
    var isSuperline: Bool { if case .featureLine = ref { return true } else { return false } }
}

/// What becomes of a superline that is draped.
enum DrapeSuperlines: String, CaseIterable, Identifiable {
    case update = "Update it where it is"
    case copy = "Make a draped copy"
    var id: String { rawValue }
}

extension AppCommands {
    /// The lines, arcs, polylines and superlines among some objects, as things to drape.
    func drapeSources(_ refs: [EntityRef]) -> [DrapeSource] {
        let p = document.project
        return refs.compactMap { r in
            switch r {
            case .drawing(let id):
                guard let e = p.entity(id: id) else { return nil }
                var pts: [Point2D] = []
                for seg in e.segments {
                    let n: Int
                    switch seg {
                    case .line: n = 1
                    case .arc(let g, _): n = max(4, Int(abs(g.endAngle - g.startAngle) / (2 * .pi) * 180))
                    }
                    if pts.isEmpty { pts.append(seg.start) }
                    for i in 1...n { pts.append(seg.point(at: Double(i) / Double(n))) }
                }
                guard pts.count >= 2 else { return nil }
                return DrapeSource(ref: r, name: e.layer, path: pts, closed: e.isClosed)
            case .featureLine(let sid, let lid):
                guard let fl = p.site(id: sid)?.featureLines.first(where: { $0.id == lid }), fl.points.count >= 2 else { return nil }
                return DrapeSource(ref: r, name: fl.name, path: fl.points.map(\.plan), closed: fl.closed)
            default: return nil
            }
        }
    }

    /// The loaded cloud a set of lines most likely means: the first whose extent they cross.
    func cloudUnder(_ sources: [DrapeSource]) -> PointCloud? {
        let unit = document.project.linearUnit
        let loaded = document.project.pointClouds.filter { document.pointClouds.loaded($0) != nil }
        guard let b = Bounds2D(points: sources.flatMap(\.path)) else { return loaded.first }
        func crosses(_ c: PointCloud) -> Bool {
            guard let cb = c.bounds(drawingUnit: unit) else { return false }
            return cb.minX <= b.maxX && cb.maxX >= b.minX && cb.minY <= b.maxY && cb.maxY >= b.minY
        }
        return loaded.first(where: crosses) ?? loaded.first
    }

    /// The usual settings for a drawing in this unit: read within half a foot (15 cm), a vertex every 5 ft (2 m),
    /// vertices that change the line by less than 0.03 ft (1 cm) dropped.
    /// For a sparse cloud the search distance is widened to one and a half times the distance between its
    /// points, so that most places along a line have points to read.
    static func usualDrape(_ unit: LinearUnit, cloud: PointCloud? = nil) -> CloudDrape.Options {
        var o: CloudDrape.Options = unit.isMetric ? .init(rule: .lowest, searchWidth: 0.15, spacing: 2, weed: 0.01) : .init(rule: .lowest, searchWidth: 0.5, spacing: 5, weed: 0.03)
        if let c = cloud, c.pointCount > 0, let b = c.bounds(drawingUnit: unit), b.width > 0, b.height > 0 {
            let between = (b.width * b.height / Double(c.pointCount)).squareRoot()
            let step = unit.isMetric ? 0.05 : 0.1
            o.searchWidth = max(o.searchWidth, (between * 1.5 / step).rounded(.up) * step)
        }
        return o
    }

    /// Drapes each source onto a cloud. Any thread. A source nowhere near the cloud comes back with no result.
    static func drape(_ sources: [DrapeSource], onto c: PointCloud, file: LasFile, hierarchy: PointCloudHierarchy, unit: LinearUnit, options: CloudDrape.Options,
                      progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> [(DrapeSource, CloudDrape.Result?)] {
        let reader = CloudStripReader(cloud: c, file: file, hierarchy: hierarchy, unit: unit, halfWidth: max(options.searchWidth, 1e-6))
        reader.isCancelled = isCancelled
        let total = max(sources.map { PolygonGeometry.perimeter($0.path, closed: $0.closed) }.reduce(0, +), 1e-9)
        var before = 0.0
        var out: [(DrapeSource, CloudDrape.Result?)] = []
        for s in sources {
            let len = PolygonGeometry.perimeter(s.path, closed: s.closed)
            let r = CloudDrape.drape(s.path, closed: s.closed, options: options, strip: { reader.samples(from: $0, to: $1) }, progress: { progress?((before + $0 * len) / total) })
            if reader.cancelled { throw PointCloudIndexer.Cancelled() }
            if let e = reader.failed { throw e }
            out.append((s, r))
            before += len
        }
        return out
    }

    /// Puts draped lines into the drawing as one undo step; returns what to tell the user.
    /// A source that has changed in the drawing since it was read is left alone.
    @discardableResult
    func applyDrape(_ done: [(DrapeSource, CloudDrape.Result?)], cloud: PointCloud, rule: CloudDrape.Rule, superlines: DrapeSuperlines, eraseSources: Bool) -> String {
        let now = Dictionary(drapeSources(done.map(\.0.ref)).map { ($0.ref, $0) }, uniquingKeysWith: { a, _ in a })
        var made: [EntityRef] = []
        var placed = 0, kept = 0, interpolated = 0, longest = 0.0, off = 0, changed = 0
        document.mutate("Drape to Point Cloud") { p in
            for (s, result) in done {
                guard now[s.ref]?.path == s.path else { changed += 1; continue }
                guard let r = result, r.points.count >= 2 else { off += 1; continue }
                placed += r.stations; kept += r.points.count; interpolated += r.interpolated; longest = max(longest, r.longestGap)
                switch s.ref {
                case .featureLine(let sid, let lid):
                    guard let si = p.sites.firstIndex(where: { $0.id == sid }), let li = p.sites[si].featureLines.firstIndex(where: { $0.id == lid }) else { continue }
                    if superlines == .update {
                        p.sites[si].featureLines[li].points = r.points
                        made.append(s.ref)
                    } else {
                        var copy = p.sites[si].featureLines[li]
                        copy.id = UUID()
                        copy.name = p.uniqueName(s.name + " draped", existing: p.sites[si].featureLines.map(\.name))
                        copy.points = r.points
                        p.sites[si].featureLines.append(copy)
                        made.append(.featureLine(site: sid, line: copy.id))
                    }
                case .drawing(let id):
                    if p.sites.firstIndex(where: { $0.name == "Point Cloud Features" }) == nil { p.sites.append(Site(name: "Point Cloud Features")) }
                    guard let si = p.sites.firstIndex(where: { $0.name == "Point Cloud Features" }) else { continue }
                    let fl = FeatureLine(name: p.uniqueName("Draped Line", existing: p.sites[si].featureLines.map(\.name)), points: r.points, closed: s.closed)
                    p.sites[si].featureLines.append(fl)
                    made.append(.featureLine(site: p.sites[si].id, line: fl.id))
                    if eraseSources { p.entities.removeAll { $0.id == id } }
                default: break
                }
            }
        }
        if !made.isEmpty { document.viewState.showFeatureLines = true; document.viewState.selectedRefs = made }
        let unit = document.project.linearUnit.abbreviation
        var said = made.isEmpty ? "Nothing was draped" : "Draped \(made.count) line\(made.count == 1 ? "" : "s") onto \"\(cloud.name)\" by \(rule.rawValue): \(kept.formatted()) vertices" + (kept < placed ? " (\(placed.formatted()) read, the rest said nothing and were weeded out)" : "")
        if interpolated > 0 { said += String(format: "; %d had no points near and run straight between their neighbours (longest stretch %.2f %@)", interpolated, longest, unit) }
        if off > 0 { said += "; \(off) had no cloud points near any of \(off == 1 ? "its" : "their") vertices and \(off == 1 ? "was" : "were") left alone" }
        if changed > 0 { said += "; \(changed) changed in the drawing meanwhile and \(changed == 1 ? "was" : "were") left alone" }
        return said + "."
    }
}

/// POINTCLOUDDRAPE: the dialog, on what is selected (it follows the selection while it is open).
final class PointCloudDrapeCommand: CadCommand {
    static let names = ["POINTCLOUDDRAPE", "PCDRAPE", "DRAPETOCLOUD", "DRAPE"]
    static let title = "Drape to Cloud"
    static let help = "Gives lines, arcs, polylines and superlines their elevations from a point cloud: a vertex at a spacing, each read from the cloud's points beside it"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.project.pointClouds.contains(where: { ctx.document.pointClouds.loaded($0) != nil }) else { ctx.error("Drape to Cloud needs a loaded point cloud in the drawing."); return .done }
        if !ctx.document.commands.drapeSources(ctx.pickFirst).isEmpty { ctx.document.commands.present(.drapeToCloud); return .done }
        return .prompt(Prompt(message: "Select lines, arcs, polylines or superlines to drape onto the cloud", kind: .selection))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .selection(let refs) = input {
            let keep = ctx.document.commands.drapeSources(refs).map(\.ref)
            if keep.isEmpty, !refs.isEmpty { ctx.error("None of those can be draped: select lines, arcs, polylines or superlines.") } else if !keep.isEmpty { ctx.viewState.selectedRefs = keep }
        }
        ctx.document.commands.present(.drapeToCloud)
        return .done
    }
}

/// -POINTCLOUDDRAPE: no dialog. Rule, search distance, vertex spacing, weeding, then it drapes what is selected.
final class PointCloudDrapeNowCommand: CadCommand {
    static let names = ["-POINTCLOUDDRAPE", "-PCDRAPE", "-DRAPETOCLOUD"]
    static let title = "Drape to Cloud (no dialog)"
    static let help = "Drapes the selected lines and superlines onto the point cloud under them, from the command line"
    private enum Stage { case select, rule, width, spacing, weed }
    private var stage = Stage.select
    private var sources: [DrapeSource] = []
    private var o = CloudDrape.Options(searchWidth: 0.5, spacing: 5)

    private func rulePrompt() -> CommandStep {
        stage = .rule
        return .prompt(Prompt(message: "Read the cloud by", kind: .keyword, options: [PromptOption("G", "Ground class"), PromptOption("L", "Lowest"), PromptOption("M", "Median"), PromptOption("H", "Highest")], defaultValue: String(o.rule.rawValue.prefix(1))))
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.project.pointClouds.contains(where: { ctx.document.pointClouds.loaded($0) != nil }) else { ctx.error("Drape to Cloud needs a loaded point cloud in the drawing."); return .done }
        sources = ctx.document.commands.drapeSources(ctx.pickFirst)
        o = ctx.viewState.cloudDrape ?? AppCommands.usualDrape(ctx.project.linearUnit, cloud: ctx.document.commands.cloudUnder(sources))
        if !sources.isEmpty { return rulePrompt() }
        return .prompt(Prompt(message: "Select lines, arcs, polylines or superlines to drape onto the cloud", kind: .selection))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.select, .selection(let refs)):
            sources = ctx.document.commands.drapeSources(refs)
            guard !sources.isEmpty else { ctx.error("Nothing that can be draped was selected."); return .done }
            return rulePrompt()
        case (.rule, .keyword(let k)):
            if let r = CloudDrape.Rule.allCases.first(where: { $0.rawValue.uppercased().hasPrefix(k.uppercased()) }) { o.rule = r }
            fallthrough
        case (.rule, .enter):
            stage = .width
            return .prompt(Prompt(message: "Read points within this distance of the line", kind: .distance(base: nil), defaultValue: ctx.fmt(o.searchWidth)))
        case (.width, .number(let v)) where v > 0: o.searchWidth = v; fallthrough
        case (.width, .enter):
            stage = .spacing
            return .prompt(Prompt(message: "A vertex at least every (0 for the line's own vertices only)", kind: .distance(base: nil), defaultValue: ctx.fmt(o.spacing)))
        case (.spacing, .number(let v)) where v >= 0: o.spacing = v; fallthrough
        case (.spacing, .enter):
            stage = .weed
            return .prompt(Prompt(message: "Drop vertices that change the line by less than (0 keeps them all)", kind: .distance(base: nil), defaultValue: ctx.fmt(o.weed)))
        case (.weed, .number(let v)) where v >= 0: o.weed = v; fallthrough
        case (.weed, .enter):
            let commands = ctx.document.commands
            guard let c = commands.cloudUnder(sources), let l = ctx.document.pointClouds.loaded(c) else { ctx.error("No loaded point cloud."); return .done }
            ctx.viewState.cloudDrape = o
            do {
                let done = try AppCommands.drape(sources, onto: c, file: l.file, hierarchy: l.hierarchy, unit: ctx.project.linearUnit, options: o)
                ctx.log(commands.applyDrape(done, cloud: c, rule: o.rule, superlines: .update, eraseSources: false))
            } catch { ctx.error("Drape to Cloud failed: \(error.localizedDescription)") }
            return .done
        default: return .done
        }
    }
}

/// The Drape to Cloud dialog. It stays open beside the drawing and works on whatever is selected there, so
/// line after line can be picked and draped without opening it again.
struct DrapeToCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var cloudID: UUID?
    @State private var o = CloudDrape.Options(searchWidth: 0.5, spacing: 5)
    @State private var superlines = DrapeSuperlines.update
    @State private var erase = false
    @State private var running = false
    @State private var fraction = 0.0
    @State private var said: String?
    @State private var error: String?
    @State private var loaded = false
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var unit: String { p.linearUnit.abbreviation }
    private var sources: [DrapeSource] { commands.drapeSources(viewState.selectedRefs) }
    private var clouds: [PointCloud] { p.pointClouds.filter { document.pointClouds.loaded($0) != nil } }
    private var cloud: PointCloud? { clouds.first { $0.id == cloudID } ?? commands.cloudUnder(sources) }

    private var selectedText: String {
        let s = sources
        let plain = s.filter { !$0.isSuperline }.count, lines = s.count - plain
        if s.isEmpty { return "Nothing to drape is selected. Select lines, arcs, polylines or superlines in the drawing: this window stays open." }
        var parts: [String] = []
        if plain > 0 { parts.append("\(plain) line\(plain == 1 ? "" : "s") or polyline\(plain == 1 ? "" : "s")") }
        if lines > 0 { parts.append("\(lines) superline\(lines == 1 ? "" : "s")") }
        let len = s.map { PolygonGeometry.perimeter($0.path, closed: $0.closed) }.reduce(0, +)
        return "Selected: " + parts.joined(separator: " and ") + String(format: ", %.1f %@ in all.", len, unit)
    }

    var body: some View {
        let s = sources
        VStack(alignment: .leading, spacing: 12) {
            Text("Drape to Cloud").font(.headline)
            Text("Gives linework its elevations from a point cloud. Each line keeps its place in plan and gets a vertex at its own vertices and at the spacing below, each at the elevation read from the cloud's points beside it.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text(selectedText).font(.callout).foregroundStyle(s.isEmpty ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Point cloud", selection: Binding(get: { cloud?.id }, set: { cloudID = $0 })) { ForEach(clouds) { c in Text(c.name).tag(Optional(c.id)) } }
                Picker("Read the cloud by", selection: $o.rule) { ForEach(CloudDrape.Rule.allCases) { Text($0.rawValue).tag($0) } }
                NumberField(label: "Search distance (\(unit))", value: $o.searchWidth, format: "%.2f")
                NumberField(label: "Vertex spacing (\(unit))", value: $o.spacing, format: "%.2f")
                NumberField(label: "Weed tolerance (\(unit))", value: $o.weed, format: "%.3f")
                if s.contains(where: \.isSuperline) {
                    Picker("A superline", selection: $superlines) { ForEach(DrapeSuperlines.allCases) { Text($0.rawValue).tag($0) } }
                }
                if s.contains(where: { !$0.isSuperline }) {
                    Toggle("Erase the original lines and polylines", isOn: $erase)
                }
            }
            .formStyle(.grouped)
            Text(ruleNote + " Points within the search distance of the line are read. A vertex is put at least every spacing along it (0: at the line's own vertices only), and one that changes the line by less than the weed tolerance is dropped (0 keeps them all).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("A line, arc or polyline has one elevation, so it is draped as a new superline in the Point Cloud Features site. Only the points the cloud shows (its crops and class filter) are read, from the whole file.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if running { ProgressView(value: fraction) { Text("Reading the cloud along the lines…") } }
            if let t = said { Text(t).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(running ? "Stop" : "Close") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Drape") { drape() }.keyboardShortcut(.defaultAction).disabled(s.isEmpty || cloud == nil || running || o.searchWidth <= 0 || o.spacing < 0 || o.weed < 0)
            }
        }
        .padding(16)
        .frame(width: 520)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            o = viewState.cloudDrape ?? AppCommands.usualDrape(p.linearUnit, cloud: cloud)
        }
    }

    private var ruleNote: String {
        switch o.rule {
        case .ground: return "Ground class reads only points classed Ground (Auto Classify gives a cloud its classes), so the line runs under trees, cars and buildings; where no ground is seen it runs straight across."
        case .lowest: return "Lowest follows the low edge of the points: the ground under grass and brush, the flow line of a gutter."
        case .median: return "Median follows the middle of the points: right for a clean hard surface."
        case .highest: return "Highest follows the top of the points: the top of a curb, a wall or a roof edge."
        }
    }

    private func drape() {
        let s = sources
        guard let c = cloud, let l = document.pointClouds.loaded(c), !s.isEmpty else { return }
        running = true; error = nil; said = nil; cancel.value = false; fraction = 0
        viewState.cloudDrape = o
        let unit = p.linearUnit, flag = cancel, options = o, how = superlines, eraseSources = erase
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let done = try AppCommands.drape(s, onto: c, file: l.file, hierarchy: l.hierarchy, unit: unit, options: options,
                                                 progress: { f in DispatchQueue.main.async { fraction = f } }, isCancelled: { flag.value })
                DispatchQueue.main.async {
                    running = false
                    // The cloud may have been moved or cropped while it was being read: then what was read is not where it is.
                    guard let nowCloud = p.pointCloud(id: c.id), nowCloud.placement == c.placement, nowCloud.attitude == c.attitude else { error = "The cloud was moved while it was being read: Drape again."; return }
                    let text = commands.applyDrape(done, cloud: c, rule: options.rule, superlines: how, eraseSources: eraseSources)
                    said = text
                    document.engine.log(text)
                }
            } catch is PointCloudIndexer.Cancelled {
                DispatchQueue.main.async { running = false }
            } catch {
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }
}
