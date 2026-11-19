import SwiftUI
import AppKit
import CivilCore

// MARK: - Stakeout

/// The stakeout modal: interval, horizontal offset by side, vertical offset,
/// elevation source and description for the selected objects; structures
/// stake their rim and/or sump.
struct StakeoutSheet: View {
    let refs: [EntityRef]
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var useInterval = true
    @State private var interval = 25.0
    @State private var includeVertices = true
    @State private var includeCentreline = true
    @State private var offset = 0.0
    @State private var side: StakeoutOptions.Side = .both
    @State private var verticalOffset = 0.0
    @State private var elevation = 0   // 0 object, 1 surface, 2 fixed
    @State private var surfaceID: UUID?
    @State private var fixedElevation = 0.0
    @State private var structureElevation: StakeoutOptions.StructureElevation = .rim
    @State private var directions: Set<StakeoutOptions.Direction> = []
    @State private var description = "STK"
    @State private var pointGroup = "Stakeout"

    private var sources: [StakeoutSource] { commands.stakeoutSources(for: refs) }

    private var options: StakeoutOptions {
        var o = StakeoutOptions()
        o.interval = useInterval ? max(interval, 0.01) : nil
        o.includeVertices = includeVertices
        o.includeCentreline = includeCentreline
        o.horizontalOffset = max(offset, 0)
        o.side = side
        o.verticalOffset = verticalOffset
        o.elevation = elevation == 0 ? .object : (elevation == 1 ? .surface : .fixed(fixedElevation))
        o.structureElevation = structureElevation
        o.structureDirections = directions
        o.description = description.trimmingCharacters(in: .whitespaces)
        o.pointGroup = pointGroup.trimmingCharacters(in: .whitespaces)
        return o
    }

    private var preview: [(source: StakeoutSource, points: [StakeoutPoint])] { commands.stakeoutPoints(sources: sources, options: options, surfaceID: surfaceID) }

    var body: some View {
        let src = sources
        let pv = preview
        let count = pv.reduce(0) { $0 + $1.points.count }
        let unit = document.project.linearUnit.abbreviation
        SheetFrame(title: "Stakeout", primary: "Create \(count) Point\(count == 1 ? "" : "s")", canSubmit: count > 0, onSubmit: {
            commands.createStakeout(sources: src, options: options, surfaceID: surfaceID)
        }) {
            Form {
                LabeledContent("Objects", value: src.isEmpty ? "none — select lines, polylines, superlines, alignments, pipe runs or structures" : summary(src))
                Section("Stations") {
                    Toggle("Point at every interval", isOn: $useInterval)
                    if useInterval { NumberField(label: "Interval (\(unit))", value: $interval, format: "%.2f") }
                    Toggle("Points at vertices / geometry points", isOn: $includeVertices)
                }
                Section("Offsets") {
                    NumberField(label: "Horizontal offset (\(unit))", value: $offset, format: "%.3f")
                    if offset > 0 {
                        if src.contains(where: { !$0.isStructure }) {
                            Picker("Side", selection: $side) { ForEach(StakeoutOptions.Side.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        }
                        Toggle(src.allSatisfy(\.isStructure) ? "Also stake the centre" : "Also stake the centreline", isOn: $includeCentreline)
                    }
                    if src.contains(where: \.isStructure) {
                        LabeledContent("Structures") {
                            HStack(spacing: 6) {
                                ForEach(StakeoutOptions.Direction.allCases, id: \.self) { d in
                                    Toggle(d.rawValue, isOn: Binding(get: { directions.contains(d) }, set: { on in if on { directions.insert(d) } else { directions.remove(d) } }))
                                        .toggleStyle(.button).help(directionName(d))
                                }
                                Divider().frame(height: 16)
                                Button("N–S") { directions = StakeoutOptions.Direction.northSouth }.help("North and south of each structure")
                                Button("E–W") { directions = StakeoutOptions.Direction.eastWest }.help("East and west of each structure")
                                Button("All") { directions = StakeoutOptions.Direction.all }.help("All four directions")
                                Button("None") { directions = [] }.help("Centre only")
                            }.controlSize(.small)
                        }.disabled(offset <= 0).help("Offset points at the horizontal offset north, south, east and west of each structure (grid directions)")
                        if offset <= 0 { Text("Set a horizontal offset to stake points around the structures.").font(.caption).foregroundStyle(.secondary) }
                    }
                    NumberField(label: "Vertical offset (\(unit))", value: $verticalOffset, format: "%.3f")
                }
                Section("Elevation") {
                    Picker("Elevation from", selection: $elevation) {
                        Text("Object (vertex elevation / pipe invert)").tag(0)
                        Text("Surface").tag(1)
                        Text("Fixed value").tag(2)
                    }
                    if elevation == 1 || src.contains(where: { if case .alignment = $0 { return true } else { return false } }) {
                        Picker("Surface", selection: $surfaceID) {
                            ForEach(document.allSurfaces) { Text($0.name).tag(UUID?.some($0.id)) }
                            if document.allSurfaces.isEmpty { Text("No surfaces").tag(UUID?.none) }
                        }
                    }
                    if elevation == 2 { NumberField(label: "Elevation", value: $fixedElevation, format: "%.3f") }
                    if src.contains(where: \.isStructure) {
                        Picker("Structures", selection: $structureElevation) { ForEach(StakeoutOptions.StructureElevation.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    }
                }
                Section("Points") {
                    TextField("Description", text: $description, prompt: Text("prefix; station and side are appended"))
                    TextField("Point group", text: $pointGroup, prompt: Text("optional"))
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 430)
            if count > 0 {
                let f = StationFormatter(unit: document.project.linearUnit)
                let sample = pv.first { !$0.points.isEmpty }!.points.prefix(3).map { "\($0.description) (\(f.string(for: $0.station)), Z \(String(format: "%.3f", $0.location.z)))" }
                Text("e.g. " + sample.joined(separator: "; ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Text("Centreline points go at the vertices and every interval with the object's elevation (a pipe run's invert) plus the vertical offset; offset points sit perpendicular at the same stations. Structures stake their centre and, with an offset, points north/south/east/west of it (grid directions). The command-line equivalent is STAKEOUT (STK); the Stakeout Report lists what was created.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(minWidth: 520)
        .onAppear {
            surfaceID = document.project.surfaces.first?.id
            interval = document.project.linearUnit.isMetric ? 10 : 25
            if document.project.surfaces.isEmpty, elevation == 1 { elevation = 0 }
        }
    }

    private func directionName(_ d: StakeoutOptions.Direction) -> String {
        switch d { case .north: return "North"; case .south: return "South"; case .east: return "East"; case .west: return "West" }
    }

    private func summary(_ src: [StakeoutSource]) -> String {
        let groups = Dictionary(grouping: src, by: \.kind)
        return groups.keys.sorted().map { k in let n = groups[k]!.count; return "\(n) \(k)\(n == 1 ? "" : "s")" }.joined(separator: ", ")
    }
}

// MARK: - Stakeout Report

/// Reports ▸ Stakeout Report: the points of each stakeout with station, offset, side and elevation.
struct StakeoutReportSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var setID: UUID?

    struct Row: Identifiable {
        var id: Int { number }
        var number: Int
        var station: Double
        var offset: Double
        var kind: StakeoutPoint.Kind
        var point: CogoPoint?
    }

    private var set: StakeoutSet? { document.project.stakeoutSets.first { $0.id == setID } ?? document.project.stakeoutSets.last }
    private var rows: [Row] {
        guard let s = set else { return [] }
        let byNumber = Dictionary(document.project.points.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        return s.entries.map { Row(number: $0.number, station: $0.station, offset: $0.offset, kind: $0.kind, point: byNumber[$0.number]) }
    }

    var body: some View {
        let unit = document.project.linearUnit.abbreviation
        let f = StationFormatter(unit: document.project.linearUnit)
        let r = rows
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Stakeout Report").font(.headline)
                if let s = set { Text("— \(s.source)").foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                Picker("Stakeout", selection: Binding(get: { set?.id }, set: { setID = $0 })) {
                    ForEach(document.project.stakeoutSets.reversed()) { Text($0.name).tag(UUID?.some($0.id)) }
                    if document.project.stakeoutSets.isEmpty { Text("None").tag(UUID?.none) }
                }.frame(width: 200)
            }
            if let s = set {
                let o = s.options
                Text("\(s.created.formatted(date: .abbreviated, time: .shortened)) · interval \(o.interval.map { String(format: "%.2f", $0) } ?? "vertices only") · offset \(String(format: "%.2f", o.horizontalOffset)) \(o.makesOffsets ? o.side.rawValue.lowercased() : "")\(o.makesStructureOffsets ? " · structures " + StakeoutOptions.Direction.allCases.filter { o.structureDirections.contains($0) }.map(\.rawValue).joined() : "") · vertical \(String(format: "%+.3f", o.verticalOffset)) · \(r.count) points" + (o.pointGroup.isEmpty ? "" : " · group \(o.pointGroup)")).font(.caption).foregroundStyle(.secondary)
            }
            Table(r) {
                TableColumn("Point") { Text("\($0.number)").monospacedDigit() }.width(60)
                TableColumn("Station") { row in Text(row.kind.isStructure ? "—" : f.string(for: row.station)).monospacedDigit() }.width(90)
                TableColumn("Offset") { row in Text(offsetText(row)).monospacedDigit() }.width(70)
                TableColumn("Kind") { Text($0.kind.rawValue) }.width(60)
                TableColumn("Northing") { Text($0.point.map { String(format: "%.3f", $0.northing) } ?? "deleted").monospacedDigit() }.width(110)
                TableColumn("Easting") { Text($0.point.map { String(format: "%.3f", $0.easting) } ?? "").monospacedDigit() }.width(110)
                TableColumn("Elevation (\(unit))") { Text($0.point.map { String(format: "%.3f", $0.elevation) } ?? "").monospacedDigit() }.width(100)
                TableColumn("Description") { Text($0.point?.displayDescription ?? "") }
            }
            .frame(minHeight: 260)
            if document.project.stakeoutSets.isEmpty { Text("No stakeouts yet: select objects and run Stakeout (Survey ▸ Points ▸ Stakeout, or STK).").foregroundStyle(.secondary) }
            HStack {
                Button("Copy as CSV") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(csv(r, f: f, unit: unit), forType: .string) }.disabled(r.isEmpty)
                Button("Save CSV…") { saveCSV(csv(r, f: f, unit: unit)) }.disabled(r.isEmpty)
                ReportPDFButton(document: document, report: { r.isEmpty ? nil : ReportDocument(csv: csv(r, f: f, unit: unit), title: "Stakeout Report", subtitle: set?.name ?? "", drawing: document.project.name) })
                Button("Delete Record") { if let s = set { commands.deleteStakeoutSet(s.id); setID = nil } }.disabled(set == nil).help("Removes the report entry; the points stay in the drawing")
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 900, height: 520)
    }

    /// "L5.00" / "R5.00" along objects, "N5.00" etc. around structures.
    private func offsetText(_ row: Row) -> String {
        if let d = row.kind.direction { return String(format: "%@%.2f", d.rawValue, abs(row.offset)) }
        return row.offset == 0 ? "0.00" : String(format: "%@%.2f", row.offset < 0 ? "L" : "R", abs(row.offset))
    }

    private func csv(_ rows: [Row], f: StationFormatter, unit: String) -> String {
        var s = "Point,Station,Offset,Kind,Northing,Easting,Elevation (\(unit)),Description\n"
        for r in rows {
            s += "\(r.number),\(r.kind.isStructure ? "" : f.string(for: r.station)),\(offsetText(r)),\(r.kind.rawValue),\(r.point.map { String(format: "%.3f", $0.northing) } ?? ""),\(r.point.map { String(format: "%.3f", $0.easting) } ?? ""),\(r.point.map { String(format: "%.3f", $0.elevation) } ?? ""),\"\(r.point?.displayDescription ?? "")\"\n"
        }
        return s
    }

    private func saveCSV(_ text: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(document.project.name) stakeout.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
