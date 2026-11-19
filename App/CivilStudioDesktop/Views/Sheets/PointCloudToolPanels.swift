import SwiftUI
import AppKit
import CivilCore

// Two floating panels for point clouds, each staying over the drawing while
// the plan and 3D views are worked in: Classify Point Cloud (a class for the
// selected points, a drawn region, the crops or the whole cloud, plus the
// automatic classifiers) and Feature Extraction (a list of algorithms with
// their settings, run at picks on the cloud or on the selected points).

// MARK: - Classify Point Cloud

/// An automatic classifier offered in the Classify panel. A new one is one more entry in `all`.
struct CloudClassifier: Identifiable {
    let id: String
    let name: String
    let summary: String
    /// Why it cannot run right now, or nil.
    let unavailable: (Project) -> String?
    let run: (AppCommands, UUID?) -> Void

    static let all: [CloudClassifier] = [
        CloudClassifier(id: "auto", name: "Everything",
                        summary: "The whole cloud: Ground, Low / Medium / High vegetation by height, Building (roofs, walls, overhangs), and Noise. Nothing to set up; written to a new cloud file.",
                        unavailable: { _ in nil },
                        run: { commands, cloud in commands.present(.autoClassifyPointCloud(cloud)) }),
        CloudClassifier(id: "ground-surface", name: "Ground, from a Surface",
                        summary: "Points within a tolerance of a ground surface become Ground; the result is written to a new cloud file.",
                        unavailable: { $0.surfaces.isEmpty ? "Needs a ground surface: make one with Create Surface from Point Cloud." : nil },
                        run: { commands, cloud in commands.present(.classifyPointCloud(cloud)) }),
    ]
}

struct PointCloudClassifyView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    enum Where: String, CaseIterable, Identifiable {
        case selection = "The selected points"
        case polygon = "A polygon I draw"
        case rectangle = "A rectangle I draw"
        case crops = "The cloud's crops"
        case whole = "The whole cloud"
        var id: String { rawValue }
    }

    @State private var cloudID: UUID?
    @State private var toClass = 2
    @State private var place = Where.selection
    @State private var onlyFrom = -1
    @State private var limitElevation = false
    @State private var zMin = 0.0
    @State private var zMax = 0.0
    @State private var newClassName = ""

    private var p: Project { document.project }
    private var cloud: PointCloud? { p.pointCloud(id: cloudID) ?? p.pointClouds.first }
    private var hasSelection: Bool { !viewState.cloudSelection.isEmpty }
    /// The standard classes, then the drawing's own.
    private var classCodes: [Int] { PointCloudStyle.classificationNames.keys.sorted() + p.pointCloudClasses.map(\.code).filter { PointCloudStyle.classificationNames[$0] == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let c = cloud {
                Picker("Cloud", selection: Binding(get: { c.id }, set: { cloudID = $0 })) { ForEach(p.pointClouds) { Text($0.name).tag($0.id) } }
                Button { commands.present(.autoClassifyPointCloud(c.id)) } label: { Label("Auto Classify", systemImage: "wand.and.stars").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .help("Classify the whole cloud automatically: ground, vegetation by height, buildings and noise")
                assign(c)
                automatic(c)
                regions(c)
            } else {
                Text("No point clouds in the drawing.").foregroundStyle(.secondary)
                Button("Attach Point Cloud…") { commands.attachPointCloud() }
                Spacer()
            }
        }
        .padding(12)
        .frame(minWidth: 340, idealWidth: 360, maxWidth: .infinity, minHeight: 440, idealHeight: 640, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Assign a class

    private func assign(_ c: PointCloud) -> some View {
        GroupBox("Assign a Class") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Class", selection: $toClass) { ForEach(classCodes, id: \.self) { code in Text("\(p.pointCloudClassName(code)) (\(code))").tag(code) } }
                    Circle().fill(Color(nsColor: ThemeStore.shared.canvas.aci(p.pointCloudClassColor(toClass, on: c)))).frame(width: 12, height: 12)
                }
                HStack(spacing: 6) {
                    TextField("New class name", text: $newClassName).textFieldStyle(.roundedBorder)
                    Button("Add Class") {
                        if let def = commands.addPointCloudClass(name: newClassName) { toClass = def.code; newClassName = "" }
                    }.disabled(newClassName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .controlSize(.small)
                Picker("To", selection: $place) { ForEach(Where.allCases) { Text($0.rawValue).tag($0) } }
                if place == .selection {
                    Text(hasSelection ? (viewState.cloudSelectionSummary.isEmpty ? "\(viewState.cloudSelection.pieces.count) shape(s) selected." : viewState.cloudSelectionSummary)
                                      : "Nothing is selected: drag a window or draw a polygon in the plan or 3D view.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button { select("W") } label: { Label("Window", systemImage: "rectangle.dashed") }
                        Button { select("P") } label: { Label("Polygon", systemImage: "pentagon") }
                        Button("Clear") { commands.run("POINTCLOUDDESELECT") }.disabled(!hasSelection)
                    }.controlSize(.small)
                }
                Picker("Only points now", selection: $onlyFrom) {
                    Text("of any class").tag(-1)
                    ForEach(classCodes, id: \.self) { code in Text(p.pointCloudClassName(code)).tag(code) }
                }
                if place != .selection {
                    Toggle("Only between elevations", isOn: $limitElevation)
                    if limitElevation {
                        HStack {
                            TextField("low", value: $zMin, format: .number.precision(.fractionLength(0...3))).textFieldStyle(.roundedBorder).frame(width: 90)
                            Text("and")
                            TextField("high", value: $zMax, format: .number.precision(.fractionLength(0...3))).textFieldStyle(.roundedBorder).frame(width: 90)
                            Text(p.linearUnit.abbreviation).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button(actionTitle) { apply(c) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(place == .selection && !hasSelection)
                    Spacer()
                }
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(4)
        }
        .onAppear {
            let b = c.elevationRange(drawingUnit: p.linearUnit)
            zMin = b.lowerBound; zMax = b.upperBound
        }
    }

    private var actionTitle: String {
        switch place {
        case .selection: return "Classify the Selected Points"
        case .polygon: return "Draw the Polygon"
        case .rectangle: return "Draw the Rectangle"
        case .crops: return "Classify Inside the Crops"
        case .whole: return "Classify the Whole Cloud"
        }
    }

    private var hint: String {
        switch place {
        case .selection: return "The class is laid over the file's classes and can be removed below. Export Point Cloud writes it into a file."
        case .polygon: return "Click the corners in the plan view and press Return to close the region. The tool stays on for more regions; Return or Escape ends it."
        case .rectangle: return "Click two corners in the plan view. The tool stays on for more rectangles; Return or Escape ends it."
        case .crops: return "Every crop that keeps its inside becomes a region of this class."
        case .whole: return "Use with \"Only points now\" or an elevation range to reclass part of the cloud, such as everything above a height."
        }
    }

    private func select(_ keyword: String) {
        commands.run("POINTCLOUDSELECT")
        document.engine.inputText = keyword
        document.engine.submit()
        FloatingPanelController.focusDrawing()
    }

    private func apply(_ c: PointCloud) {
        let from: Int? = onlyFrom < 0 ? nil : onlyFrom
        let lo: Double? = limitElevation ? min(zMin, zMax) : nil, hi: Double? = limitElevation ? max(zMin, zMax) : nil
        switch place {
        case .selection:
            commands.classifyCloudSelection(toClass: toClass, fromClass: from)
        case .polygon, .rectangle:
            viewState.pendingCloudClassify = PendingCloudClassify(cloudID: c.id, toClass: toClass, fromClass: from, minZ: lo, maxZ: hi, rectangle: place == .rectangle)
            commands.run("PCCLASSIFYPICK")
            FloatingPanelController.focusDrawing()
        case .crops:
            let crops = c.crops.filter { $0.isEnabled && !$0.inverted && $0.vertices.count >= 3 }
            if crops.isEmpty { document.engine.log("\(c.name) has no crop that keeps its inside to use as a region.") }
            for crop in crops { commands.classifyCloudRegion(c.id, vertices: crop.vertices, minZ: lo ?? crop.minZ, maxZ: hi ?? crop.maxZ, fromClass: from, toClass: toClass) }
        case .whole:
            guard let b = c.bounds(drawingUnit: p.linearUnit)?.expanded(by: 1) else { return }
            commands.classifyCloudRegion(c.id, vertices: [Point2D(x: b.minX, y: b.minY), Point2D(x: b.maxX, y: b.minY), Point2D(x: b.maxX, y: b.maxY), Point2D(x: b.minX, y: b.maxY)], minZ: lo, maxZ: hi, fromClass: from, toClass: toClass)
        }
    }

    // MARK: Automatic

    private func automatic(_ c: PointCloud) -> some View {
        GroupBox("Automatic") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(CloudClassifier.all) { classifier in
                    let blocked = classifier.unavailable(p)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(classifier.name)
                            Text(blocked ?? classifier.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Button("Run…") { classifier.run(commands, c.id) }.controlSize(.small).disabled(blocked != nil)
                    }
                }
            }
            .padding(4)
        }
    }

    // MARK: Regions

    private func regions(_ c: PointCloud) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 2) {
                if c.classRegions.isEmpty { Text("None yet. Each class given above is a region here; turn one off or remove it to get the file's classes back.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(c.classRegions) { r in
                            HStack(spacing: 6) {
                                Toggle("", isOn: Binding(get: { r.isEnabled }, set: { v in var n = r; n.isEnabled = v; commands.updatePointCloudClassRegion(c.id, n) })).labelsHidden().controlSize(.small)
                                Circle().fill(Color(nsColor: ThemeStore.shared.canvas.aci(p.pointCloudClassColor(r.toClass, on: c)))).frame(width: 10, height: 10)
                                Text(p.pointCloudClassName(r.toClass)).lineLimit(1)
                                Text(describe(r)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 4)
                                Button { commands.removePointCloudClassRegion(c.id, r.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove the region; its points go back to their file class")
                            }
                            .frame(height: 20)
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(4)
        } label: {
            HStack {
                Text("Regions (\(c.classRegions.count))")
                Spacer()
                Button("Clear All") { commands.clearPointCloudClassRegions(c.id) }.controlSize(.small).disabled(c.classRegions.isEmpty)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func describe(_ r: PointCloudClassRegion) -> String {
        var s = r.volume != nil ? "selection" : "\(r.vertices.count)-corner area"
        if r.minZ != nil || r.maxZ != nil { s += ", \(r.minZ.map { String(format: "%.1f", $0) } ?? "…") to \(r.maxZ.map { String(format: "%.1f", $0) } ?? "…")" }
        if let f = r.fromClass { s += ", from \(p.pointCloudClassName(f))" }
        return s
    }
}

// MARK: - Feature Extraction

struct PointCloudFeatureView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    @State private var algorithmID = PointCloudFeatureCatalog.all[0].id
    /// The settings typed for each algorithm.
    @State private var values: [String: [String: Double]] = [:]

    private var p: Project { document.project }
    private var algorithm: FeatureAlgorithm { PointCloudFeatureCatalog.algorithm(id: algorithmID) ?? PointCloudFeatureCatalog.all[0] }
    private var hasSelection: Bool { !viewState.cloudSelection.isEmpty }
    private var current: [String: Double] { algorithm.defaults(unit: p.linearUnit).merging(values[algorithm.id] ?? [:]) { _, typed in typed } }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            List(selection: Binding(get: { Optional(algorithmID) }, set: { if let id = $0 { algorithmID = id } })) {
                ForEach(PointCloudFeatureCatalog.all) { a in
                    Label(a.name, systemImage: a.symbol).tag(a.id)
                }
            }
            .frame(width: 200)
            VStack(alignment: .leading, spacing: 10) {
                let a = algorithm
                Text(a.name).font(.headline)
                Text(a.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(a.parameters) { param in
                        GridRow {
                            Text(param.title)
                            TextField("", value: Binding(get: { current[param.id] ?? param.value(in: p.linearUnit) }, set: { v in
                                let r = param.limits(in: p.linearUnit)
                                values[a.id, default: [:]][param.id] = max(r.lowerBound, min(r.upperBound, v))
                            }), format: .number.precision(.fractionLength(0...3)))
                                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 80)
                            Text(param.kind == .length ? p.linearUnit.abbreviation : (param.kind == .percent ? "%" : "")).foregroundStyle(.secondary)
                        }
                        .help(param.help)
                    }
                }
                Divider()
                if a.input == .pick {
                    Button { pick(a) } label: { Label("Pick on the Cloud", systemImage: "scope") }.keyboardShortcut(.defaultAction)
                    Text("Click on the cloud in the plan or 3D view; the points within the radius are used. The tool stays on for more picks; Return or Escape ends it.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 6) {
                        Button { runOnSelection(a) } label: { Label("Run on the Selected Points", systemImage: "play.fill") }.keyboardShortcut(.defaultAction).disabled(!hasSelection)
                        Button { select("W") } label: { Label("Window", systemImage: "rectangle.dashed") }.controlSize(.small)
                        Button { select("P") } label: { Label("Polygon", systemImage: "pentagon") }.controlSize(.small)
                    }
                    Text(hasSelection ? (viewState.cloudSelectionSummary.isEmpty ? "\(viewState.cloudSelection.pieces.count) shape(s) selected." : viewState.cloudSelectionSummary)
                                      : "Select the cloud points to work on first: drag a window or draw a polygon in the plan or 3D view.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Lines are kept as superlines in the site Point Cloud Features; points as COGO points.").font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("Results").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if viewState.cloudFeatureLog.isEmpty { Text("Nothing yet.").font(.caption).foregroundStyle(.tertiary) }
                        ForEach(viewState.cloudFeatureLog) { e in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: e.found ? "checkmark.circle.fill" : "exclamationmark.triangle").foregroundStyle(e.found ? Color.green : Color.orange)
                                Text("\(e.algorithm): \(e.message)").font(.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .frame(minWidth: 520, idealWidth: 560, maxWidth: .infinity, minHeight: 420, idealHeight: 520, maxHeight: .infinity, alignment: .topLeading)
    }

    private func pick(_ a: FeatureAlgorithm) {
        viewState.pendingFeatureRun = (a.id, current)
        commands.run("PCFEATUREPICK")
        FloatingPanelController.focusDrawing()
    }

    private func runOnSelection(_ a: FeatureAlgorithm) {
        commands.runCloudFeature(a, values: current, points: commands.selectedCloudPoints())
    }

    private func select(_ keyword: String) {
        commands.run("POINTCLOUDSELECT")
        document.engine.inputText = keyword
        document.engine.submit()
        FloatingPanelController.focusDrawing()
    }
}
