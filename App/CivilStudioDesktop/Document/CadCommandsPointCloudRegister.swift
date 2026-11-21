import SwiftUI
import AppKit
import CivilCore

// Registration: moving a point cloud so it lines up.
//
//   POINTCLOUDREGISTER   by points: pick a point of the cloud and where it should be, pair after pair.
//   POINTCLOUDFIT        cloud to cloud: one cloud fitted to another it overlaps, no points picked.
//
// The maths is `RigidFit` and `CloudICP` in CivilCore. A registered cloud keeps its plan placement and
// carries the rest (a turn, a lean, a rise) in `PointCloud.attitude`.

/// A point of a cloud and where it should be, while Register by Points runs. Drawn in the plan and 3D views.
struct RegistrationPair: Equatable {
    var from: Point3D
    var to: Point3D?
}

extension AppCommands {
    /// What a registration did to a cloud, in words: how far it went, how much it turned and leaned.
    static func describe(_ move: Transform3D, about p: Point3D, unit: String) -> String {
        let q = move.apply(p)
        var s = String(format: "moved %.3f east, %.3f north, %.3f up (%@)", q.x - p.x, q.y - p.y, q.z - p.z, unit)
        if abs(move.heading) > 1e-4 { s += String(format: ", turned %.4f°", move.heading) }
        if move.tilt > 1e-4 { s += String(format: ", leaned %.4f°", move.tilt) }
        return s
    }

    /// The middle of a cloud as it stands in the drawing.
    func middle(of c: PointCloud) -> Point3D {
        let unit = document.project.linearUnit
        let z = c.elevationRange(drawingUnit: unit)
        let b = c.bounds(drawingUnit: unit)?.center ?? .zero
        return Point3D(x: b.x, y: b.y, z: (z.lowerBound + z.upperBound) / 2)
    }

    /// A spread of a cloud's shown points in drawing space, about `target` of them, from the part of it over `window`.
    static func sample(_ c: PointCloud, file: LasFile, hierarchy: PointCloudHierarchy, unit: LinearUnit, target: Int, over window: Bounds2D?) throws -> [Point3D] {
        let box = window.map { c.fileBox(over: $0, drawingUnit: unit) }
        return try PointCloudSampler.points(file: file, hierarchy: hierarchy, target: target, within: box) { p, cls in
            let d = c.toDrawing(p, drawingUnit: unit)
            if let w = window, !(d.x >= w.minX && d.x <= w.maxX && d.y >= w.minY && d.y <= w.maxY) { return nil }
            return c.shows(d, class: Int(cls)) ? d : nil
        }
    }

    /// Cloud to cloud: the move that fits `moving` to `reference` where they overlap. Any thread.
    static func fit(_ moving: PointCloud, movingFile: LasFile, movingHierarchy: PointCloudHierarchy, to reference: PointCloud, referenceFile: LasFile, referenceHierarchy: PointCloudHierarchy,
                    unit: LinearUnit, options: CloudICP.Options, progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> CloudICP.Result {
        guard let mb = moving.bounds(drawingUnit: unit), let rb = reference.bounds(drawingUnit: unit) else { throw CloudICP.Failure.tooFewPoints }
        let reach = options.searchDistance * 2
        // Only where the two are over the same ground.
        let overlap = Bounds2D(minX: max(mb.minX, rb.minX) - reach, minY: max(mb.minY, rb.minY) - reach, maxX: min(mb.maxX, rb.maxX) + reach, maxY: min(mb.maxY, rb.maxY) + reach)
        guard overlap.width > 0, overlap.height > 0 else { throw CloudICP.Failure.noOverlap(matches: 0, sample: 0) }
        progress?("Reading the clouds", 0)
        let ref = try sample(reference, file: referenceFile, hierarchy: referenceHierarchy, unit: unit, target: 250_000, over: overlap)
        if isCancelled?() == true { throw PointCloudIndexer.Cancelled() }
        let mov = try sample(moving, file: movingFile, hierarchy: movingHierarchy, unit: unit, target: 15_000, over: overlap)
        progress?("Fitting", 0.2)
        return try CloudICP.fit(moving: mov, reference: ref, options: options, progress: { progress?("Fitting", 0.2 + $0 * 0.8) }, isCancelled: isCancelled)
    }

    /// One line on a cloud-to-cloud fit.
    func describe(_ r: CloudICP.Result, of c: PointCloud) -> String {
        let unit = document.project.linearUnit.abbreviation
        return String(format: "gap between the clouds %.4f → %.4f %@ over %@ matched points; ", r.rmsBefore, r.rmsAfter, unit, r.matches.formatted()) + Self.describe(r.transform, about: middle(of: c), unit: unit) + (r.converged ? "" : " (stopped after \(r.iterations) rounds, still moving)")
    }
}

/// POINTCLOUDREGISTER: pick a point of the cloud, then where it should be; again for more pairs; Return to move the cloud.
final class PointCloudRegisterCommand: CadCommand {
    static let names = ["POINTCLOUDREGISTER", "PCREGISTER", "REGISTERCLOUD", "REGISTERBYPOINTS"]
    static let title = "Register by Points"
    static let help = "Moves a point cloud so points picked on it land on points picked in the model: one pair shifts it, two turn it, three or more lean it too"

    private enum Stage { case from, to, elevation }
    private var stage = Stage.from
    private var cloudID: UUID?
    private var pairs: [(from: Point3D, to: Point3D)] = []
    private var pendingFrom: Point3D?
    private var pendingTo: Point2D?
    private var level = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        let p = ctx.project
        guard !p.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        // A cloud already selected is the one; else the first cloud point picked says which.
        cloudID = ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first ?? (p.pointClouds.count == 1 ? p.pointClouds[0].id : nil)
        ctx.log("Pick a point of the cloud, then where it should be. One pair shifts the cloud; two also turn it and raise or lower it; three or more that are not in a line lean it too.")
        return fromPrompt(ctx)
    }

    private func cloud(_ ctx: CommandContext) -> PointCloud? { ctx.project.pointCloud(id: cloudID) }

    private func fromPrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .from
        sync(ctx)
        let name = cloud(ctx).map { "\"\($0.name)\"" } ?? "the cloud to move"
        var options = [PromptOption("Level", level ? "Level (now: keep level)" : "Level (now: may lean)")]
        if !pairs.isEmpty { options.insert(PromptOption("Undo", "Undo"), at: 0) }
        return .prompt(Prompt(message: "Pair \(pairs.count + 1): pick a point of \(name)" + (pairs.isEmpty ? "" : " (Return to move the cloud)"), kind: .point(base: nil), options: options))
    }

    private func toPrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .to
        sync(ctx)
        return .prompt(Prompt(message: "Pair \(pairs.count + 1): pick where that point should be", kind: .point(base: pendingFrom?.plan), options: [PromptOption("Undo", "Undo")]))
    }

    /// The pairs shown in the views.
    private func sync(_ ctx: CommandContext) {
        var shown = pairs.map { RegistrationPair(from: $0.from, to: $0.to) }
        if let f = pendingFrom { shown.append(RegistrationPair(from: f, to: nil)) }
        if ctx.viewState.registrationPairs != shown { ctx.viewState.registrationPairs = shown }
    }

    /// The point of the cloud that was picked: in the 3D view the pick carries its elevation and is matched
    /// in space; in the plan view the nearest point in plan is taken, with its own elevation.
    private func cloudPoint(at w: Point2D, _ ctx: CommandContext) -> (PointCloud, Point3D)? {
        let p = ctx.project, tol = PointCloudPick.tolerance(ctx) * 3
        let candidates = cloudID.flatMap { p.pointCloud(id: $0) }.map { [$0] } ?? PointCloudPick.clouds(at: w, ctx)
        var best: (PointCloud, Point3D, Double)?
        let z = ctx.engine.lastPointElevation
        for c in candidates where !c.isUnloaded {
            if let z {
                for q in ctx.document.pointClouds.points(near: w, radius: tol, in: c) {
                    let d = ((q.x - w.x) * (q.x - w.x) + (q.y - w.y) * (q.y - w.y) + (q.z - z) * (q.z - z)).squareRoot()
                    if d <= tol * 2, best == nil || d < best!.2 { best = (c, q, d) }
                }
            } else if let q = ctx.document.pointClouds.nearestPoint(to: w, in: c, tolerance: tol) {
                let d = q.plan.distance(to: w)
                if best == nil || d < best!.2 { best = (c, q, d) }
            }
        }
        // A snap in the plan view may have landed on something else at that spot, at another height (a COGO
        // point under the cloud): the cloud's own point there in plan is still the one meant.
        if best == nil, z != nil {
            for c in candidates where !c.isUnloaded {
                if let q = ctx.document.pointClouds.nearestPoint(to: w, in: c, tolerance: tol) {
                    let d = q.plan.distance(to: w)
                    if best == nil || d < best!.2 { best = (c, q, d) }
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (_, .keyword("Undo")):
            if pendingFrom != nil { pendingFrom = nil; pendingTo = nil } else if !pairs.isEmpty { pairs.removeLast() }
            return fromPrompt(ctx)
        case (.from, .keyword("Level")):
            level.toggle()
            ctx.log(level ? "The cloud will be shifted and turned about the vertical only." : "With three or more pairs the cloud may also lean.")
            return fromPrompt(ctx)
        case (.from, .point(let w)):
            guard let (c, q) = cloudPoint(at: w, ctx) else {
                ctx.error("No point of \(cloud(ctx).map { "\"\($0.name)\"" } ?? "a cloud") near \(ctx.fmt(w.x)), \(ctx.fmt(w.y)).")
                return fromPrompt(ctx)
            }
            cloudID = c.id
            pendingFrom = q
            ctx.log(String(format: "  cloud point E %.3f  N %.3f  Z %.3f", q.x, q.y, q.z))
            return toPrompt(ctx)
        case (.to, .point(let w)):
            guard let from = pendingFrom else { return fromPrompt(ctx) }
            if let z = ctx.engine.lastPointElevation { return finishPair(from, Point3D(x: w.x, y: w.y, z: z), ctx) }
            // Picked in the plan view or typed: it has no elevation of its own.
            pendingTo = w
            stage = .elevation
            return .prompt(Prompt(message: "Elevation there (Return: leave the height of this point as it is)", kind: .real, defaultValue: ctx.fmt(from.z)))
        case (.elevation, .number(let z)):
            guard let from = pendingFrom, let w = pendingTo else { return fromPrompt(ctx) }
            return finishPair(from, Point3D(x: w.x, y: w.y, z: z), ctx)
        case (.elevation, .enter):
            guard let from = pendingFrom, let w = pendingTo else { return fromPrompt(ctx) }
            return finishPair(from, Point3D(x: w.x, y: w.y, z: from.z), ctx)
        case (.from, .enter):
            return apply(ctx)
        default:
            ctx.viewState.registrationPairs = []
            return .done
        }
    }

    private func finishPair(_ from: Point3D, _ to: Point3D, _ ctx: CommandContext) -> CommandStep {
        pairs.append((from, to))
        pendingFrom = nil; pendingTo = nil
        ctx.log(String(format: "  pair %d: to E %.3f  N %.3f  Z %.3f, %.3f away", pairs.count, to.x, to.y, to.z, Measure3D(from: from, to: to).distance))
        if let r = RigidFit.fit(from: pairs.map(\.from), to: pairs.map(\.to), level: level), pairs.count >= 2 {
            ctx.log(String(format: "  with %d pairs the fit misses by %.4f %@ (RMS)", pairs.count, r.rms, ctx.project.linearUnit.abbreviation))
        }
        return fromPrompt(ctx)
    }

    private func apply(_ ctx: CommandContext) -> CommandStep {
        defer { ctx.viewState.registrationPairs = [] }
        guard let c = cloud(ctx), !pairs.isEmpty, let r = RigidFit.fit(from: pairs.map(\.from), to: pairs.map(\.to), level: level) else { ctx.log("No pairs: the cloud was not moved."); return .done }
        let unit = ctx.project.linearUnit.abbreviation
        let commands = ctx.document.commands
        let about = commands.middle(of: c)
        commands.movePointCloud(c.id, by: r.transform, named: "Register Point Cloud")
        ctx.log("Registered \"\(c.name)\" from \(pairs.count) pair\(pairs.count == 1 ? "" : "s"): " + AppCommands.describe(r.transform, about: about, unit: unit) + ".")
        if pairs.count >= 2 {
            ctx.log(String(format: "  misses: %@; RMS %.4f %@", r.residuals.enumerated().map { String(format: "pair %d %.4f", $0.offset + 1, $0.element) }.joined(separator: ", "), r.rms, unit))
        }
        if let n = r.note { ctx.log("  " + n) }
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        var out: [PreviewShape] = []
        for (i, pair) in pairs.enumerated() {
            out += [.marker(pair.from.plan), .marker(pair.to.plan), .rubber(pair.from.plan, pair.to.plan), .label("\(i + 1)", pair.from.plan)]
        }
        if let f = pendingFrom {
            out += [.marker(f.plan), .label("\(pairs.count + 1)", f.plan)]
            if let c = cursor, stage == .to { out.append(.rubber(f.plan, c)) }
            if let t = pendingTo { out += [.marker(t), .rubber(f.plan, t)] }
        }
        return out
    }

    func cancelled(_ ctx: CommandContext) { ctx.viewState.registrationPairs = [] }
}

/// POINTCLOUDFIT: the cloud-to-cloud dialog.
final class PointCloudFitCommand: CadCommand {
    static let names = ["POINTCLOUDFIT", "PCFIT", "CLOUDTOCLOUD", "REGISTERCLOUDTOCLOUD"]
    static let title = "Cloud to Cloud"
    static let help = "Fits one point cloud to another it overlaps (iterative closest point), with or without leaning it"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.project.pointClouds.count >= 2 else { ctx.error("Cloud to Cloud needs two point clouds in the drawing: the one to move and the one to fit it to."); return .done }
        ctx.document.commands.present(.fitPointClouds(ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Cloud to Cloud: which cloud moves, which it is fitted to, how far apart they may be; Fit shows what it
/// would do, Apply does it.
struct FitPointCloudsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var movingID: UUID?
    @State private var referenceID: UUID?
    @State private var distance = 0.0
    @State private var level = true
    @State private var running = false
    @State private var fraction = 0.0
    @State private var phase = ""
    @State private var error: String?
    @State private var result: CloudICP.Result?
    /// The cloud the result was worked out for, as it stood then: Apply refuses if it has moved since.
    @State private var fitted: PointCloud?
    @State private var loaded = false
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var moving: PointCloud? { p.pointCloud(id: movingID) }
    private var reference: PointCloud? { p.pointCloud(id: referenceID) }
    private var unit: String { p.linearUnit.abbreviation }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cloud to Cloud").font(.headline)
            Text("Moves one cloud so that it fits another where the two overlap. No points are picked: each point of the moving cloud is matched to the surface of the other near it, and the cloud is moved to close the gaps, over and over until it settles.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Move", selection: $movingID) { ForEach(p.pointClouds) { c in Text(c.name).tag(Optional(c.id)) } }
                Picker("Fit it to", selection: $referenceID) { ForEach(p.pointClouds.filter { $0.id != movingID }) { c in Text(c.name).tag(Optional(c.id)) } }
                NumberField(label: "They are now within (\(unit)) of each other", value: $distance, format: "%.2f")
                Toggle("Keep level (shift, turn about the vertical, raise or lower; no lean)", isOn: $level)
            }
            .formStyle(.grouped)
            .onChange(of: movingID) { _, _ in result = nil; if referenceID == movingID { referenceID = p.pointClouds.first { $0.id != movingID }?.id } }
            .onChange(of: referenceID) { _, _ in result = nil }
            .onChange(of: level) { _, _ in result = nil }
            Text("The clouds must already be roughly together, closer than the distance above: use Register by Points or Move first if they are not. Only the points each cloud shows (its crops and class filter) are used, so showing ground only fits ground to ground.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if running { ProgressView(value: fraction) { Text(phase.isEmpty ? "Fitting…" : phase + "…") } }
            if let r = result, let c = moving {
                GroupBox("Fit") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "Gap between the clouds: %.4f → %.4f %@ (RMS, matched points to the other cloud's surface)", r.rmsBefore, r.rmsAfter, unit))
                        Text("\(r.matches.formatted()) of \(r.sample.formatted()) sampled points matched" + (r.converged ? "" : "; stopped after \(r.iterations) rounds, still moving"))
                        Text("The cloud would be " + AppCommands.describe(r.transform, about: commands.middle(of: c), unit: unit) + ".")
                    }
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(running ? "Stop" : "Close") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Fit") { fit() }.disabled(moving == nil || reference == nil || running || distance <= 0)
                Button("Apply") { apply() }.keyboardShortcut(.defaultAction).disabled(result == nil || running)
            }
        }
        .padding(20).frame(width: 560)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            movingID = preselected ?? p.pointClouds.first?.id
            referenceID = p.pointClouds.first { $0.id != movingID }?.id
            distance = p.linearUnit.isMetric ? 1 : 3
        }
    }

    private func fit() {
        guard let m = moving, let r = reference, let lm = document.pointClouds.loaded(m), let lr = document.pointClouds.loaded(r) else { error = "Both clouds must be loaded."; return }
        running = true; error = nil; result = nil; cancel.value = false; fraction = 0; phase = ""
        var o = CloudICP.Options(searchDistance: distance)
        o.level = level
        let unit = p.linearUnit, flag = cancel
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let found = try AppCommands.fit(m, movingFile: lm.file, movingHierarchy: lm.hierarchy, to: r, referenceFile: lr.file, referenceHierarchy: lr.hierarchy, unit: unit, options: o,
                                                progress: { ph, f in DispatchQueue.main.async { phase = ph; fraction = f } }, isCancelled: { flag.value })
                DispatchQueue.main.async { running = false; result = found; fitted = m }
            } catch is PointCloudIndexer.Cancelled {
                DispatchQueue.main.async { running = false }
            } catch {
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }

    private func apply() {
        guard let r = result, let c = moving else { return }
        // The fit is for the cloud as it stood: if it has been moved since, fit again.
        guard c.placement == fitted?.placement, c.attitude == fitted?.attitude else { error = "The cloud has been moved since it was fitted: Fit again."; result = nil; return }
        commands.movePointCloud(c.id, by: r.transform, named: "Cloud to Cloud")
        document.engine.log("Fitted \"\(c.name)\" to \"\(reference?.name ?? "")\": " + commands.describe(r, of: c) + ".")
        dismiss()
    }
}
