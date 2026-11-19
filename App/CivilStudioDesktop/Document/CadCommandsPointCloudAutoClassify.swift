import SwiftUI
import AppKit
import CivilCore

// Auto Classify: the whole cloud given classes in one go (ground, vegetation by height, buildings, noise)
// with nothing to set up first. The work is `CloudAutoClassifier` in CivilCore; this is how the app runs it:
// a dialog with a progress bar, a command, and the switch of the cloud to the classified copy of its file.

extension AppCommands {
    /// Where the classified copy of a cloud's file goes: beside it, `<name>-classified.copc.laz`. A cloud
    /// that is already a classified copy is classified again from that copy into the next name, since a
    /// file cannot be read and rewritten at once; nothing of the user's is ever written over.
    static func classifiedURL(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        var base = source.deletingPathExtension().deletingPathExtension().lastPathComponent
        if let r = base.range(of: #"-classified(-\d+)?$"#, options: .regularExpression) { base.removeSubrange(r) }
        var n = 1
        while true {
            let name = n == 1 ? "\(base)-classified.copc.laz" : "\(base)-classified-\(n).copc.laz"
            let url = folder.appendingPathComponent(name)
            if url.standardizedFileURL.path != source.standardizedFileURL.path, !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// The reading and the writing, on whatever thread it is called from. Manual regions go on top of the
    /// automatic result, so hand work survives.
    static func autoClassify(_ c: PointCloud, file: LasFile, hierarchy: PointCloudHierarchy, unit: LinearUnit, options: CloudAutoClassifier.Options, to out: URL,
                             progress: ((String, Double) -> Void)? = nil, isCancelled: (() -> Bool)? = nil) throws -> CloudAutoClassifier.Result {
        guard let bounds = c.bounds(drawingUnit: unit) else { throw LasError.corrupt("the cloud has no extent") }
        return try CloudAutoClassifier.classify(file: file, hierarchy: hierarchy, toDrawing: { c.toDrawing($0, drawingUnit: unit) }, bounds: bounds, metersPerUnit: unit.metersPerUnit, options: options, to: out,
                                                after: c.hasClassRegions ? { d, k in c.classification(of: d, original: k) } : nil, progress: progress, isCancelled: isCancelled)
    }

    /// The cloud now draws from its classified copy, coloured by class, as one step to undo.
    func finishAutoClassify(_ id: UUID, file out: URL, result r: CloudAutoClassifier.Result) {
        let hadRegions = document.project.pointCloud(id: id)?.hasClassRegions ?? false
        document.mutate("Auto Classify") { p in
            guard let i = p.pointCloudIndex(id) else { return }
            p.pointClouds[i].path = out.path; p.pointClouds[i].isRelative = false
            p.pointClouds[i].classRegions.removeAll()   // baked into the new file
            p.pointClouds[i].style.colorMode = .classification
        }
        document.pointClouds.reload(id)
        document.engine.log(Self.autoClassifySummary(r, project: document.project) + " The cloud now uses \(out.lastPathComponent), coloured by classification." + (hadRegions ? " Its classification regions were applied on top and are part of the file now." : ""))
    }

    /// Moves a cloud in space as one step to undo: `move` takes where each of its points is in the drawing
    /// to where it should be. Its crops and classification regions go with it.
    func movePointCloud(_ id: UUID, by move: Transform3D, named name: String) {
        document.mutate(name) { p in
            guard let i = p.pointCloudIndex(id) else { return }
            p.pointClouds[i] = p.pointClouds[i].applying(move)
        }
    }

    /// One line of what Auto Classify found.
    static func autoClassifySummary(_ r: CloudAutoClassifier.Result, project p: Project) -> String {
        func share(_ n: Int) -> String { String(format: "%.1f %%", Double(n) / Double(max(r.points, 1)) * 100) }
        let parts = r.counts.sorted { $0.key < $1.key }.map { "\(p.pointCloudClassName($0.key)) \($0.value.formatted()) (\(share($0.value)))" }
        return "Auto Classify: \(r.points.formatted()) points. " + parts.joined(separator: ", ") + String(format: ". Ground found under %.0f %% of the cloud.", r.groundCover * 100)
    }
}

/// POINTCLOUDAUTOCLASSIFY: the dialog. -POINTCLOUDAUTOCLASSIFY runs it with the usual settings and no dialog.
final class PointCloudAutoClassifyCommand: CadCommand {
    static let names = ["POINTCLOUDAUTOCLASSIFY", "PCAUTOCLASSIFY", "AUTOCLASSIFY"]
    static let title = "Auto Classify"
    static let help = "Classifies a whole point cloud automatically: ground, vegetation by height, buildings and noise, written to a new COPC file"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point clouds in the drawing."); return .done }
        ctx.document.commands.present(.autoClassifyPointCloud(ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class PointCloudAutoClassifyNowCommand: CadCommand {
    static let names = ["-POINTCLOUDAUTOCLASSIFY", "-AUTOCLASSIFY"]
    static let title = "Auto Classify (no dialog)"
    static let help = "Classifies the selected point cloud (or the first) automatically with the usual settings"
    func begin(_ ctx: CommandContext) -> CommandStep {
        let p = ctx.project
        let picked = ctx.pickFirst.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first
        guard let c = p.pointCloud(id: picked) ?? p.pointClouds.first else { ctx.error("No point clouds in the drawing."); return .done }
        guard let l = ctx.document.pointClouds.loaded(c), let url = c.fileURL(hostURL: ctx.document.fileURL) else { ctx.error("The point cloud \(c.name) is not loaded."); return .done }
        let out = AppCommands.classifiedURL(for: url), unit = p.linearUnit
        let commands = ctx.document.commands
        ctx.log("Classifying \(c.name) (\(c.pointCount.formatted()) points)…")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try AppCommands.autoClassify(c, file: l.file, hierarchy: l.hierarchy, unit: unit, options: .init(), to: out)
                DispatchQueue.main.async { commands.finishAutoClassify(c.id, file: out, result: r) }
            } catch {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { commands.document.viewState.log("Auto Classify failed: \(error.localizedDescription)") }
            }
        }
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// The Auto Classify dialog: which cloud, what to look for, and (folded away) the heights and sizes it goes by.
struct AutoClassifyPointCloudSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let preselected: UUID?
    @Environment(\.closeDialog) private var dismiss
    @State private var cloudID: UUID?
    @State private var options = CloudAutoClassifier.Options()
    @State private var keep: Set<Int> = []
    @State private var showSettings = false
    @State private var running = false
    @State private var fraction = 0.0
    @State private var phase = ""
    @State private var error: String?
    @State private var loaded = false
    private let cancel = AttachPointCloudSheet.CancelFlag()

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) }
    /// Drawing units to a metre: the settings are kept in metres and shown in the drawing's unit.
    private var m: Double { p.linearUnit.metersPerUnit }
    private var unit: String { p.linearUnit.abbreviation }
    /// The classes found in a sample of the cloud's file, other than "never classified" and "unclassified".
    private var present: [Int] { (cloud.flatMap { document.pointClouds.loaded($0)?.sampleClasses } ?? []).filter { $0 > 1 }.sorted() }

    private func length(_ key: WritableKeyPath<CloudAutoClassifier.Options, Double>) -> Binding<Double> {
        Binding(get: { options[keyPath: key] / m }, set: { options[keyPath: key] = max($0, 0) * m })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Auto Classify").font(.headline)
            Text("Reads the whole cloud and gives every point a class: Ground, Low / Medium / High vegetation by height above the ground, Building under roofs, and Noise for stray points below the ground or far above it. Nothing needs setting up first.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Point cloud", selection: $cloudID) { ForEach(p.pointClouds) { c in Text("\(c.name) (\(c.pointCount.formatted()) points)").tag(Optional(c.id)) } }
                Toggle("Find buildings", isOn: $options.findBuildings)
                Toggle("Find noise", isOn: $options.findNoise)
                if !present.isEmpty {
                    LabeledContent("Keep as they are") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(present, id: \.self) { code in
                                Toggle(p.pointCloudClassName(code), isOn: Binding(get: { keep.contains(code) }, set: { on in if on { keep.insert(code) } else { keep.remove(code) } }))
                            }
                        }
                    }
                }
                Toggle("Keep the drawing's own classes (codes 64 and up)", isOn: $options.keepUserClasses)
                DisclosureGroup("Heights and sizes", isExpanded: $showSettings) {
                    NumberField(label: "Ground: within (\(unit)) of the ground found", value: length(\.groundTolerance), format: "%.2f")
                    NumberField(label: "Low vegetation up to (\(unit))", value: length(\.lowVegetation), format: "%.2f")
                    NumberField(label: "Medium vegetation up to (\(unit))", value: length(\.mediumVegetation), format: "%.2f")
                    NumberField(label: "A roof is at least this high (\(unit))", value: length(\.buildingHeight), format: "%.2f")
                    NumberField(label: "The largest building or object across (\(unit))", value: length(\.largestObject), format: "%.1f")
                    NumberField(label: "The steepest ground (rise over run)", value: $options.steepestGround, format: "%.2f")
                    NumberField(label: "Noise: more than this below the ground (\(unit))", value: length(\.lowNoiseDepth), format: "%.2f")
                    Button("Usual Settings") { let k = options; options = .init(); options.findBuildings = k.findBuildings; options.findNoise = k.findNoise; options.keepUserClasses = k.keepUserClasses }.controlSize(.small)
                }
            }
            .formStyle(.grouped)
            Text("It works by rules, not by learning: ground and tall vegetation are dependable; buildings are found by their roofs, so walls on their own, vehicles, wires and water come out as vegetation of their height. Classification regions you have drawn are applied on top. A new COPC file is written next to the cloud's file and the cloud is switched to it; Undo switches back.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if running { ProgressView(value: fraction) { Text(phase.isEmpty ? "Classifying…" : phase + "…") } }
            if let e = error { Text(e).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(running ? "Stop" : "Cancel") { cancel.value = true; if !running { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Auto Classify") { run() }.keyboardShortcut(.defaultAction).disabled(cloud == nil || running || options.steepestGround <= 0 || options.groundTolerance <= 0)
            }
        }
        .padding(20).frame(width: 540)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            cloudID = preselected ?? p.pointClouds.first?.id
        }
    }

    private func run() {
        guard let c = cloud, let l = document.pointClouds.loaded(c), let url = c.fileURL(hostURL: document.fileURL) else { error = "The point cloud is not loaded."; return }
        running = true; error = nil; cancel.value = false; fraction = 0; phase = ""
        var o = options
        o.keepClasses = keep
        let out = AppCommands.classifiedURL(for: url), unit = p.linearUnit, flag = cancel
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try AppCommands.autoClassify(c, file: l.file, hierarchy: l.hierarchy, unit: unit, options: o, to: out,
                                                     progress: { ph, f in DispatchQueue.main.async { phase = ph; fraction = f } }, isCancelled: { flag.value })
                DispatchQueue.main.async {
                    commands.finishAutoClassify(c.id, file: out, result: r)
                    dismiss()
                }
            } catch is PointCloudIndexer.Cancelled {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { running = false; phase = "" }
            } catch {
                try? FileManager.default.removeItem(at: out)
                DispatchQueue.main.async { running = false; self.error = error.localizedDescription }
            }
        }
    }
}
