import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CivilCore

/// FF/FL Report: floor flatness and levelness numbers of an area of a scanned
/// floor. New Report sets the class to check against and how the sample
/// lines are laid, then the area is picked in the plan view; the report shows
/// the section's composite FF and FL, every sample line, and what to watch.
struct FloorFlatnessSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

    @State private var reportID: UUID?
    @State private var name = ""
    @State private var options = FloorFlatnessOptions.defaults(unit: .foot)
    @State private var cloudID: UUID?
    @State private var setUp = false

    private var p: Project { document.project }
    private var unit: LinearUnit { p.linearUnit }
    private var report: FloorFlatnessReport? { p.floorReports.first { $0.id == reportID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FF/FL Report").font(.headline)
                Text("floor flatness and levelness from a point cloud").foregroundStyle(.secondary)
                Spacer()
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    List(selection: $reportID) {
                        ForEach(p.floorReports) { r in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.name).fontWeight(.semibold)
                                Text("FF \(f(r.ff))   FL \(f(r.fl))").font(.caption).foregroundStyle(.secondary)
                            }.tag(r.id)
                        }
                    }
                    HStack(spacing: 4) {
                        Button { setUp = true; reportID = nil } label: { Label("New Report", systemImage: "plus") }
                        Button { if let id = reportID { commands.removeFloorReport(id); reportID = p.floorReports.last?.id } } label: { Image(systemName: "minus") }.disabled(report == nil)
                        Spacer()
                    }
                    .controlSize(.small)
                }
                .frame(width: 200)
                Group {
                    if let r = report, !setUp { results(r) } else { newReport }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            HStack {
                Text("Computed as ASTM E1155 sets out, from point cloud elevations instead of a floor profiler. Scanner noise lowers the numbers; treat them as a survey check, not a certified test.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 980, height: 660)
        .onAppear {
            options = .defaults(unit: unit)
            reportID = p.floorReports.first { $0.id == viewState.shownFloorReportID }?.id ?? p.floorReports.last?.id
            setUp = p.floorReports.isEmpty
        }
    }

    private func f(_ v: Double?, _ d: Int = 1) -> String { v.map { String(format: "%.\(d)f", $0) } ?? "n/a" }

    // MARK: New report

    private var newReport: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Report").font(.title3).fontWeight(.semibold)
            if p.pointClouds.isEmpty { Text("Attach a point cloud of the floor first.").foregroundStyle(.secondary) }
            Form {
                TextField("Name", text: $name, prompt: Text(p.uniqueName("Floor", existing: p.floorReports.map(\.name))))
                Picker("Point cloud", selection: $cloudID) {
                    Text("Every cloud shown").tag(UUID?.none)
                    ForEach(p.pointClouds) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                specification(ff: $options.specifiedFF, fl: $options.specifiedFL)
                Picker("Sample lines", selection: $options.orientation) { ForEach(FloorFlatnessOptions.Orientation.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                LabeledContent("Between lines") { length($options.lineSpacing) }
                LabeledContent("Clear of the edge") { length($options.edgeClearance) }
                LabeledContent("Reading radius") { length($options.readingRadius, decimals: 3) }
            }
            .formStyle(.columns)
            Text("Readings are taken every 12 in. along each line. Each reading is the middle elevation of the cloud points within the radius, leaving out anything more than a tenth of a foot above the lowest (furniture, walls, a ceiling). Hide classes or crop the cloud first if the floor is cluttered.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { pick(polygon: false) } label: { Label("Pick a Rectangle in the Plan View", systemImage: "rectangle.dashed") }.keyboardShortcut(.defaultAction)
                Button { pick(polygon: true) } label: { Label("Pick a Polygon", systemImage: "pentagon") }
                if !p.floorReports.isEmpty { Button("Cancel") { setUp = false; reportID = p.floorReports.last?.id } }
            }
            .disabled(p.pointClouds.isEmpty)
            Text("The dialog closes for the pick and comes back with the report.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func length(_ value: Binding<Double>, decimals: Int = 2) -> some View {
        HStack {
            TextField("", value: value, format: .number.precision(.fractionLength(0...decimals))).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 80)
            Text(unit.abbreviation).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func specification(ff: Binding<Double>, fl: Binding<Double>) -> some View {
        LabeledContent("Specified") {
            HStack {
                Menu("Floor Class") {
                    ForEach(FloorFlatnessOptions.classes, id: \.name) { c in Button("\(c.name): FF \(Int(c.ff)) / FL \(Int(c.fl))") { ff.wrappedValue = c.ff; fl.wrappedValue = c.fl } }
                }.fixedSize()
                Text("FF")
                TextField("", value: ff, format: .number.precision(.fractionLength(0...1))).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 56)
                Text("FL")
                TextField("", value: fl, format: .number.precision(.fractionLength(0...1))).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 56)
            }
        }
    }

    private func pick(polygon: Bool) {
        commands.pickFloorArea(PendingFloorReport(name: name, options: options, cloudID: cloudID, polygon: polygon))
    }

    // MARK: Results

    private func results(_ r: FloorFlatnessReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Name", text: Binding(get: { r.name }, set: { v in var n = r; n.name = v; commands.updateFloorReport(n) })).font(.title3).textFieldStyle(.plain).frame(maxWidth: 260)
                Text("\(r.cloudName), \(r.created.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Show in the plan view", isOn: Binding(get: { viewState.shownFloorReportID == r.id }, set: { viewState.shownFloorReportID = $0 ? r.id : nil }))
            }
            HStack(spacing: 14) {
                number("FF", "Flatness", r.ff, r.options.specifiedFF, r.passesFF)
                number("FL", "Levelness", r.fl, r.options.specifiedFL, r.passesFL)
                VStack(alignment: .leading, spacing: 4) {
                    Form { specification(ff: Binding(get: { r.options.specifiedFF }, set: { v in var n = r; n.options.specifiedFF = v; commands.updateFloorReport(n) }),
                                         fl: Binding(get: { r.options.specifiedFL }, set: { v in var n = r; n.options.specifiedFL = v; commands.updateFloorReport(n) })) }.formStyle(.columns)
                    Text("Minimum local values: FF \(f(FloorFlatnessOptions.minimumLocal(r.options.specifiedFF))), FL \(f(FloorFlatnessOptions.minimumLocal(r.options.specifiedFL))). Lowest line: FF \(f(r.lowestLineFF)), FL \(f(r.lowestLineFL)).")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("\(f(r.areaSquareFeet, 0)) sq ft, \(r.lines.count) lines, \(r.qCount) q and \(r.zCount) z readings (at least \(r.minimumReadings) z asked)" + (r.elevationRange.map { String(format: "; elevations %.3f to %.3f %@", $0.lowerBound, $0.upperBound, r.unit.abbreviation) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(r.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Table(Array(r.lines.enumerated()).map { LineRow(index: $0.offset + 1, line: $0.element) }) {
                TableColumn("Line") { Text("\($0.index)") }.width(40)
                TableColumn("Length (\(r.unit.abbreviation))") { Text(String(format: "%.1f", $0.line.length)) }.width(80)
                TableColumn("Readings") { Text("\($0.line.count)") }.width(64)
                TableColumn("Missing") { Text($0.line.missing == 0 ? "" : "\($0.line.missing)") }.width(60)
                TableColumn("FF") { row in Text(f(row.line.ff)).foregroundStyle(color(row.line.ff, r.options.specifiedFF)) }.width(60)
                TableColumn("FL") { row in Text(f(row.line.fl)).foregroundStyle(color(row.line.fl, r.options.specifiedFL)) }.width(60)
                TableColumn("From") { Text(String(format: "%.2f, %.2f", $0.line.start.x, $0.line.start.y)) }
                TableColumn("To") { Text(String(format: "%.2f, %.2f", $0.line.end.x, $0.line.end.y)) }
            }
            HStack {
                Button("Copy as CSV") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.csv(), forType: .string) }
                Button("Save CSV…") { save(r) }
                ReportPDFButton(document: document, report: { .floor(r, project: document.project) })
                Spacer()
                Text("Green meets the specified value, orange the minimum local value, red neither.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    struct LineRow: Identifiable {
        let index: Int
        let line: FloorSampleLine
        var id: UUID { line.id }
    }

    private func color(_ v: Double?, _ specified: Double) -> Color {
        guard let v else { return .secondary }
        return v >= specified ? .green : (v >= FloorFlatnessOptions.minimumLocal(specified) ? .orange : .red)
    }

    private func number(_ symbol: String, _ title: String, _ value: Double?, _ specified: Double, _ passes: Bool?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(symbol).font(.title3).foregroundStyle(.secondary)
                Text(f(value)).font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            if let passes {
                Label(passes ? "meets \(f(specified, 0))" : "below \(f(specified, 0))", systemImage: passes ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.caption).foregroundStyle(passes ? Color.green : Color.red)
            } else { Text("not enough readings").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(width: 150, height: 96)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
    }

    private func save(_ r: FloorFlatnessReport) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(r.name) FF FL.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url { try? r.csv().write(to: url, atomically: true, encoding: .utf8) }
    }
}
