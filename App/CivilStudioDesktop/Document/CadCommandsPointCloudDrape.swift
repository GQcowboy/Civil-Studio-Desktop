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

    /// Drapes each source onto a cloud, reading its file. Any thread. A source with no cloud points near any
    /// of its vertices comes back with no result.
    static func drape(_ sources: [DrapeSource], onto c: PointCloud, hostURL: URL?, unit: LinearUnit, options: CloudDrape.Options,
                      progress: ((Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> [(DrapeSource, CloudDrape.Result?)] {
        let results = try CloudDrape.drape(sources.map { ($0.path, $0.closed) }, onto: c, source: try CloudSource.open(c, hostURL: hostURL), unit: unit, options: options, progress: progress, isCancelled: isCancelled)
        return Array(zip(sources, results))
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
        o = ctx.viewState.cloudDrape ?? CloudDrape.usual(ctx.project.linearUnit, cloud: ctx.document.commands.cloudUnder(sources))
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
            guard let c = commands.cloudUnder(sources) else { ctx.error("No loaded point cloud."); return .done }
            ctx.viewState.cloudDrape = o
            do {
                let done = try AppCommands.drape(sources, onto: c, hostURL: ctx.document.fileURL, unit: ctx.project.linearUnit, options: o)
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
            o = viewState.cloudDrape ?? CloudDrape.usual(p.linearUnit, cloud: cloud)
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
        guard let c = cloud, !s.isEmpty else { return }
        running = true; error = nil; said = nil; cancel.value = false; fraction = 0
        viewState.cloudDrape = o
        let unit = p.linearUnit, flag = cancel, options = o, how = superlines, eraseSources = erase, hostURL = document.fileURL
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let done = try AppCommands.drape(s, onto: c, hostURL: hostURL, unit: unit, options: options,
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
