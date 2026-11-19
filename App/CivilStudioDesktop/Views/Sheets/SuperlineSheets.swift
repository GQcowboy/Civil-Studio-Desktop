import SwiftUI
import CivilCore

/// The Superline Elevation Editor: Civil 3D's Grading Elevation Editor
/// panorama (Station, Elevation, Length, Grade Ahead, Grade Back) with its
/// toolbar (zoom to, raise/lower, increments, flatten, insert/delete
/// elevation point, elevations from surface, reverse, grade breaks only).
struct SuperlineElevationEditorSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    /// A superline, or a pipe run whose vertices are inverts.
    let target: ElevatedRef
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: Set<Int> = []
    @State private var increment = 1.0
    @State private var raiseAmount = 0.0
    @State private var insertStation = 0.0
    @State private var gradeBreaksOnly = false
    @State private var relativeSurfaceID: UUID?

    struct Row: Identifiable {
        var id: Int
        var index: Int
        var station: Double
        var point: Point3D
        var length: Double?
        var gradeAhead: Double?
        var gradeBack: Double?
        var isBreak: Bool
        var relative: Double?
    }

    private var line: FeatureLine? { target.line(in: document.project) }
    private var isRun: Bool { target.isPipeRun }

    private var rows: [Row] {
        guard let fl = line else { return [] }
        let st = fl.stations()
        let breaks = Set(fl.gradeBreakIndices())
        let surf = relativeSurfaceID.flatMap { document.surface($0) }.map { document.cache.query(for: $0) }
        return fl.points.indices.compactMap { i in
            if gradeBreaksOnly, !breaks.contains(i) { return nil }
            return Row(id: i, index: i, station: st[i], point: fl.points[i], length: fl.segmentLength(i), gradeAhead: fl.gradeAhead(i), gradeBack: fl.gradeBack(i), isBreak: breaks.contains(i), relative: surf?.elevation(at: fl.points[i].plan).map { fl.points[i].z - $0 })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isRun ? "Pipe Run Elevation Editor" : "Superline Elevation Editor").font(.headline)
                if let fl = line { Text("— \(fl.name)  (\(fl.points.count) points, length \(String(format: "%.3f", fl.length)))").foregroundStyle(.secondary) }
                Spacer()
                Picker("Relative to surface", selection: $relativeSurfaceID) {
                    Text("None").tag(UUID?.none)
                    ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                }.frame(width: 260)
            }
            toolbar
            Table(rows, selection: $selected) {
                TableColumn("") { r in
                    Image(systemName: r.isBreak ? "triangle.fill" : "circle").font(.system(size: 8)).foregroundStyle(r.isBreak ? .green : .secondary)
                }.width(16)
                TableColumn("Station") { r in Text(StationFormatter(unit: document.project.linearUnit).string(for: r.station)).monospacedDigit() }.width(90)
                TableColumn("Easting") { r in Text(String(format: "%.3f", r.point.x)).monospacedDigit() }.width(96)
                TableColumn("Northing") { r in Text(String(format: "%.3f", r.point.y)).monospacedDigit() }.width(96)
                TableColumn(isRun ? "Invert" : "Elevation") { r in
                    EditableNumber(value: r.point.z, format: "%.3f") { z in setElevation(r.index, z) }.textFieldStyle(.plain)
                }.width(100)
                TableColumn("Relative") { r in Text(r.relative.map { String(format: "%+.3f", $0) } ?? "—").monospacedDigit().foregroundStyle(.secondary) }.width(70)
                TableColumn("Length") { r in Text(r.length.map { String(format: "%.3f", $0) } ?? "—").monospacedDigit() }.width(90)
                TableColumn("Grade Ahead") { r in
                    if r.gradeAhead != nil { EditableNumber(value: r.gradeAhead!, format: "%.2f%%") { g in setGradeAhead(r.index, g) }.textFieldStyle(.plain) } else { Text("—") }
                }.width(100)
                TableColumn("Grade Back") { r in
                    if r.gradeBack != nil { EditableNumber(value: r.gradeBack!, format: "%.2f%%") { g in setGradeBack(r.index, g) }.textFieldStyle(.plain) } else { Text("—") }
                }.width(100)
            }
            .frame(minHeight: 260)
            Text("Edit Elevation, Grade Ahead or Grade Back in place and press Return. With several rows selected, a grade entered on one of them applies to all selected rows; Raise/Lower and Flatten act on the selection, or the whole superline when nothing is selected. Stations follow the plan geometry and cannot be edited here.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 1040, minHeight: 600)
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { zoomTo() } label: { Label("Zoom To", systemImage: "scope") }.disabled(selected.isEmpty)
                Divider().frame(height: 18)
                HStack(spacing: 4) {
                    NumberField(label: "", value: $raiseAmount, format: "%.3f").frame(width: 80)
                    Button("Raise/Lower") { edit("Raise/Lower") { $0.raise(by: raiseAmount, rows: selectedOrAll) } }
                }
                HStack(spacing: 2) {
                    Button { edit("Raise Incrementally") { $0.raise(by: increment, rows: selectedOrAll) } } label: { Image(systemName: "arrow.up") }.help("Raise Incrementally")
                    Button { edit("Lower Incrementally") { $0.raise(by: -increment, rows: selectedOrAll) } } label: { Image(systemName: "arrow.down") }.help("Lower Incrementally")
                    NumberField(label: "", value: $increment, format: "%.3f").frame(width: 70).help("Set Increment")
                }
                Divider().frame(height: 18)
                Menu("Flatten") {
                    Button("To first row's elevation") { edit("Flatten Elevations") { $0.flatten(rows: selectedOrAll) } }
                    Button("To constant grade") { edit("Flatten to Grade") { $0.flattenToConstantGrade(rows: selectedOrAll) } }
                }.frame(width: 90)
                Menu("Elevations from Surface") {
                    ForEach(document.allSurfaces) { s in
                        Button(s.name) {
                            let q = document.cache.query(for: s)
                            edit("Elevations from Surface") { fl in
                                for i in fl.points.indices where selectedOrAll == nil || selectedOrAll!.contains(i) { if let z = q.elevation(at: fl.points[i].plan) { fl.points[i].z = z } }
                            }
                        }
                    }
                    if document.allSurfaces.isEmpty { Text("No surfaces") }
                }.frame(width: 180).disabled(document.allSurfaces.isEmpty)
                Spacer()
            }
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    NumberField(label: "Station", value: $insertStation, format: "%.2f").frame(width: 140)
                    Button("Insert Elevation Point") {
                        if selected.count == 1, let i = selected.first, insertStation == 0 { edit("Insert Elevation Point") { _ = $0.insertMidpoint(after: i) } }
                        else { edit("Insert Elevation Point") { _ = $0.insertElevationPoint(atStation: insertStation) } }
                    }.help("Inserts at the station typed, or at the midpoint after the single selected row")
                }
                Button("Delete Elevation Point") { if selected.count == 1, let i = selected.first { edit("Delete Elevation Point") { fl in if fl.points.count > 2 { fl.points.remove(at: i) } }; selected = [] } }
                    .disabled(selected.count != 1)
                Divider().frame(height: 18)
                Button("Reverse") { edit("Reverse") { $0.points.reverse() } }
                Toggle("Show grade breaks only", isOn: $gradeBreaksOnly).toggleStyle(.checkbox).fixedSize()
                Button("Unselect All Rows") { selected = [] }.disabled(selected.isEmpty)
                Spacer()
            }
        }
        .controlSize(.small)
    }

    private var selectedOrAll: Set<Int>? { selected.isEmpty ? nil : selected }

    private func edit(_ name: String, _ change: @escaping (inout FeatureLine) -> Void) {
        document.mutate(name) { p in target.edit(&p, change) }
    }

    private func setElevation(_ i: Int, _ z: Double) {
        let targets = selected.contains(i) ? selected : [i]
        edit("Edit Elevation") { fl in for k in targets where k < fl.points.count { fl.points[k].z = z } }
    }

    private func setGradeAhead(_ i: Int, _ g: Double) {
        let targets = selected.contains(i) ? Array(selected).sorted() : [i]
        edit("Edit Grade Ahead") { fl in for k in targets { fl.setGradeAhead(k, percent: g) } }
    }

    private func setGradeBack(_ i: Int, _ g: Double) {
        let targets = selected.contains(i) ? Array(selected).sorted() : [i]
        edit("Edit Grade Back") { fl in for k in targets { fl.setGradeBack(k, percent: g) } }
    }

    private func zoomTo() {
        guard let fl = line, let i = selected.first, i < fl.points.count else { return }
        viewState.requestZoom(.center(fl.points[i].plan, height: 60))
    }
}

/// A table cell that shows a number and commits an edit on Return.
struct EditableNumber: View {
    let value: Double
    var format: String = "%.3f"
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .font(.system(.body, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .focused($focused)
            .onAppear { text = String(format: format, value) }
            .onChange(of: value) { _, v in if !focused { text = String(format: format, v) } }
            .onChange(of: focused) { _, f in if !f { commitText() } }
            .onChange(of: text) { _, t in
                let cleaned = t.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: "")
                if let v = Double(cleaned), abs(v - value) > 1e-9 { commit(v) }
            }
            .onSubmit { commitText() }
    }

    private func commitText() {
        let cleaned = text.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: "")
        if let v = Double(cleaned), abs(v - value) > 1e-9 { commit(v) } else { text = String(format: format, value) }
    }
}

/// Create Superlines from Objects: Civil 3D's Create Feature Lines dialog
/// (site, name, erase existing entities, assign elevations from a surface or
/// a value, intermediate grade breaks, weed points).
struct CreateSuperlinesFromObjectsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var siteID: UUID?
    @State private var name = "Superline"
    @State private var erase = true
    @State private var elevations = 1
    @State private var surfaceID: UUID?
    @State private var fixedElevation = 0.0
    @State private var relativeOffset = 0.0
    @State private var intermediate = false
    @State private var interval = 10.0
    @State private var weed = false
    @State private var weedDistance = 0.5
    @State private var weedTolerance = 0.05

    private var candidates: [DrawingEntity] {
        viewState.selectedRefs.compactMap { $0.drawingID }.compactMap { document.entity($0) }.filter { !$0.segments.isEmpty }
    }

    var body: some View {
        SheetFrame(title: "Create Superlines from Objects", primary: "Create \(candidates.count) Superline\(candidates.count == 1 ? "" : "s")", canSubmit: !candidates.isEmpty, onSubmit: {
            var o = AppCommands.SuperlineConversionOptions()
            o.siteID = siteID; o.name = name; o.eraseEntities = erase
            o.elevationSource = elevations == 0 ? .entity : (elevations == 1 ? .surface : .fixed)
            o.surfaceID = surfaceID; o.fixedElevation = fixedElevation; o.relativeOffset = relativeOffset
            o.intermediateInterval = intermediate ? interval : nil
            o.weed = weed ? (weedDistance, weedTolerance) : nil
            commands.createSuperlines(from: candidates, options: o)
        }) {
            Form {
                LabeledContent("Selected objects", value: candidates.isEmpty ? "none — select lines, arcs or polylines first" : "\(candidates.count) (" + Dictionary(grouping: candidates, by: \.typeName).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ") + ")")
                SitePicker(document: document, siteID: $siteID)
                TextField("Name", text: $name)
                Toggle("Erase existing entities", isOn: $erase)
                Picker("Assign elevations", selection: $elevations) {
                    Text("Keep the entities' elevation").tag(0)
                    Text("From surface").tag(1)
                    Text("Elevation value").tag(2)
                }
                if elevations == 1 {
                    Picker("Surface", selection: $surfaceID) {
                        ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                        if document.allSurfaces.isEmpty { Text("No surfaces").tag(UUID?.none) }
                    }
                    NumberField(label: "Relative elevation to surface", value: $relativeOffset, format: "%.3f")
                    Toggle("Insert intermediate grade break points", isOn: $intermediate)
                    if intermediate { NumberField(label: "Interval", value: $interval, format: "%.2f") }
                } else if elevations == 2 {
                    NumberField(label: "Elevation", value: $fixedElevation, format: "%.3f")
                }
                Toggle("Weed points", isOn: $weed)
                if weed {
                    NumberField(label: "Close-point distance", value: $weedDistance, format: "%.3f")
                    NumberField(label: "Tolerance (3D distance)", value: $weedTolerance, format: "%.3f")
                }
            }
            .formStyle(.columns)
            Text("Lines, arcs and polylines become superlines (Civil 3D feature lines) in the chosen site; arcs are tessellated. The command-line equivalent is SUPERLINEFROMOBJECTS (FLO).").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            siteID = viewState.selection?.siteID ?? document.project.sites.first?.id
            surfaceID = document.project.surfaces.first?.id
            if document.project.surfaces.isEmpty { elevations = 0 }
            let count = document.project.sites.reduce(0) { $0 + $1.featureLines.count } + 1
            name = "Superline - (\(count))"
        }
    }
}
