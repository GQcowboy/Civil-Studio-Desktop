import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CivilCore

// Point file formats in the app: the standard ones, the user's own (kept on
// this Mac so every drawing has them), the picker that chooses among them or
// builds a custom one, and the Export Points and Export to IFC dialogs.

/// The user's own point file formats, in Application Support.
final class PointFormatStore: ObservableObject {
    static let shared = PointFormatStore()

    @Published private(set) var custom: [PointFileFormat] = []
    /// False during a headless capture, so captures never change the user's formats.
    var persists = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] == nil

    private static var url: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Civil Studio Desktop", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PointFileFormats.json")
    }

    private init() {
        if let url = PointFormatStore.url, let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([PointFileFormat].self, from: data) {
            custom = list.filter { !$0.isBuiltIn }
        }
    }

    /// The standard formats, then the user's.
    var all: [PointFileFormat] { PointFileFormat.builtIn + custom }

    func format(named name: String?) -> PointFileFormat? {
        guard let name else { return nil }
        return all.first { $0.name == name }
    }

    /// Why a format cannot be saved, or nil.
    func problem(saving f: PointFileFormat, replacing old: String? = nil) -> String? {
        if let p = f.problem { return p }
        if f.isBuiltIn { return "That name belongs to a standard format: give yours another name." }
        if f.name != old, custom.contains(where: { $0.name == f.name }) { return "You already have a format called \(f.name)." }
        return nil
    }

    /// Saves a format, in place of the one it was edited from when that is named.
    func save(_ f: PointFileFormat, replacing old: String? = nil) {
        guard problem(saving: f, replacing: old) == nil else { return }
        if let old, let i = custom.firstIndex(where: { $0.name == old }) { custom[i] = f } else { custom.append(f) }
        write()
    }

    func remove(_ name: String) {
        custom.removeAll { $0.name == name }
        write()
    }

    private func write() {
        guard persists, let url = PointFormatStore.url, let data = try? JSONEncoder().encode(custom) else { return }
        try? data.write(to: url)
    }
}

/// Chooses a point file format: a standard one, one of the user's, or
/// "Custom…", which opens the format's settings (columns, delimiter, header
/// lines, decimals) to set up on the spot and, if wanted, save for next time.
struct PointFormatPicker: View {
    @Binding var format: PointFileFormat
    /// Export shows what is written (decimals, a header line); import what is skipped.
    var exporting: Bool
    @ObservedObject private var store = PointFormatStore.shared
    @State private var customChosen = false
    /// The custom settings show when Custom… was chosen, and for any format that is not in the list (one
    /// set up for a single file and never saved).
    private var isCustom: Bool { customChosen || store.format(named: format.name) == nil }
    /// The saved format being edited, which Save replaces.
    @State private var editing: String?
    @State private var nameTyped = false

    private static let customTag = "\u{1}custom"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Point file format", selection: Binding(get: { isCustom ? PointFormatPicker.customTag : format.name }, set: choose)) {
                    Section("Standard") { ForEach(PointFileFormat.builtIn) { Text($0.name).tag($0.name) } }
                    if !store.custom.isEmpty { Section("My formats") { ForEach(store.custom) { Text($0.name).tag($0.name) } } }
                    Divider()
                    Text("Custom…").tag(PointFormatPicker.customTag)
                }
                if !isCustom, !format.isBuiltIn, store.format(named: format.name) != nil {
                    Button("Edit") { editing = format.name; nameTyped = true; customChosen = true }.controlSize(.small)
                    Button("Delete") { let name = format.name; format = .pnezdComma; store.remove(name) }.controlSize(.small)
                }
            }
            if isCustom { editor } else {
                Text(PointFormatPicker.summary(format, exporting: exporting)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    static func summary(_ f: PointFileFormat, exporting: Bool) -> String {
        var s = f.columns.map { $0 == .skip ? "(skipped)" : $0.title }.joined(separator: ", ") + "; \(f.delimiter.title.lowercased()) delimited"
        if exporting { s += "; \(f.decimals) decimals" + (f.writesHeader ? "; a header line" : "") }
        else if f.headerLines > 0 { s += "; \(f.headerLines) header line\(f.headerLines == 1 ? "" : "s") skipped" }
        return s
    }

    private func choose(_ tag: String) {
        if tag == PointFormatPicker.customTag {
            // A custom format starts from the one that was chosen.
            editing = nil; nameTyped = false; customChosen = true
            format.name = format.suggestedName
        } else if let f = store.format(named: tag) {
            customChosen = false; editing = nil; format = f
        }
    }

    // MARK: The custom format's settings

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("Columns").frame(width: 70, alignment: .leading)
                ForEach(Array(format.columns.enumerated()), id: \.offset) { i, col in columnChip(i, col) }
                Menu {
                    ForEach(PointFileFormat.Column.allCases, id: \.self) { c in
                        Button(c.title) { format.columns.append(c); renamed() }.disabled(c != .skip && format.columns.contains(c))
                    }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderedButton).menuIndicator(.hidden).fixedSize().help("Add a column at the end")
            }
            HStack(spacing: 14) {
                Picker("Delimiter", selection: Binding(get: { format.delimiter }, set: { format.delimiter = $0; renamed() })) {
                    ForEach(PointFileFormat.Delimiter.allCases, id: \.self) { Text($0.title).tag($0) }
                }.fixedSize()
                if exporting {
                    Stepper("Decimals: \(format.decimals)", value: $format.decimals, in: 0...8).fixedSize()
                    Toggle("Header line", isOn: $format.writesHeader).help("Write a first line naming the columns")
                } else {
                    Stepper("Header lines to skip: \(format.headerLines)", value: $format.headerLines, in: 0...50).fixedSize()
                }
            }
            HStack {
                Text("Name").frame(width: 70, alignment: .leading)
                TextField("Format name", text: Binding(get: { format.name }, set: { format.name = $0; nameTyped = true })).frame(maxWidth: 280)
                Button(editing == nil ? "Save Format" : "Save Changes") {
                    store.save(format, replacing: editing)
                    customChosen = false; editing = nil
                }
                .disabled(store.problem(saving: format, replacing: editing) != nil)
                .help("Keep this format in the list for every drawing")
                if editing != nil { Button("Cancel") { if let f = store.format(named: editing) { format = f }; customChosen = false; editing = nil } }
            }
            if let p = format.problem { Text(p).font(.caption).foregroundStyle(.red) }
            else { Text("Use it as it is for this file, or save it to have it in the list next time.").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
    }

    /// The name follows the columns and delimiter until one is typed.
    private func renamed() { if !nameTyped { format.name = format.suggestedName } }

    private func columnChip(_ i: Int, _ col: PointFileFormat.Column) -> some View {
        Menu {
            ForEach(PointFileFormat.Column.allCases, id: \.self) { c in
                Button(c.title) { format.columns[i] = c; renamed() }.disabled(c != .skip && c != col && format.columns.contains(c))
            }
            Divider()
            Button("Move Left") { format.columns.swapAt(i, i - 1); renamed() }.disabled(i == 0)
            Button("Move Right") { format.columns.swapAt(i, i + 1); renamed() }.disabled(i >= format.columns.count - 1)
            Button("Remove") { format.columns.remove(at: i); renamed() }.disabled(format.columns.count <= 2)
        } label: { Text(PointFormatPicker.short(col)) }
            .menuStyle(.borderedButton).fixedSize().help("\(col.title): click to change, move or remove this column")
    }

    static func short(_ c: PointFileFormat.Column) -> String {
        switch c {
        case .number: return "Number"
        case .northing: return "Northing"
        case .easting: return "Easting"
        case .elevation: return "Elevation"
        case .description: return "Description"
        case .name: return "Name"
        case .skip: return "Skip"
        }
    }
}

/// Remembers the last format used for importing and for exporting, by name.
enum PointFormatDefaults {
    static func last(_ key: String) -> PointFileFormat? { PointFormatStore.shared.format(named: UserDefaults.standard.string(forKey: key)) }
    static func remember(_ f: PointFileFormat, _ key: String) {
        guard ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] == nil, PointFormatStore.shared.format(named: f.name) != nil else { return }
        UserDefaults.standard.set(f.name, forKey: key)
    }
    static let exportKey = "pointFormat.export"
}

// MARK: Export Points

/// Export Points: which points, in which format (standard, the user's, or a
/// custom one set up here), with the first lines of the file shown.
struct ExportPointsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var format: PointFileFormat = .pnezdComma
    /// "all", "selected" or a point group id.
    @State private var source = "all"

    private var p: Project { document.project }
    private var selectedIDs: Set<UUID> {
        Set(document.viewState.selectedRefs.compactMap { if case .cogoPoint(let id) = $0 { return id } else { return nil } })
    }
    private var points: [CogoPoint] {
        if source == "selected" { let ids = selectedIDs; return p.points.filter { ids.contains($0.id) } }
        if let g = p.pointGroups.first(where: { $0.id.uuidString == source }) { return g.members(in: p.points) }
        return p.points
    }
    private var sourceName: String {
        if source == "selected" { return "selected points" }
        return p.pointGroups.first { $0.id.uuidString == source }.map { "point group \($0.name)" } ?? "all points"
    }

    var body: some View {
        let pts = points
        SheetFrame(title: "Export Points", primary: "Export \(pts.count) Points…", canSubmit: !pts.isEmpty && format.problem == nil, onSubmit: {
            PointFormatDefaults.remember(format, PointFormatDefaults.exportKey)
            commands.exportPoints(pts, format: format, what: sourceName)
        }) {
            Picker("Points", selection: $source) {
                Text("All points (\(p.points.count))").tag("all")
                if !selectedIDs.isEmpty { Text("Selected points (\(selectedIDs.count))").tag("selected") }
                if !p.pointGroups.isEmpty {
                    Section("Point groups") { ForEach(p.pointGroups) { g in Text("\(g.name) (\(g.members(in: p.points).count))").tag(g.id.uuidString) } }
                }
            }
            PointFormatPicker(format: $format, exporting: true)
            Text("The file will start like this").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                Text(preview(pts)).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(height: 118)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        }
        .frame(minWidth: 680)
        .onAppear {
            if let f = PointFormatDefaults.last(PointFormatDefaults.exportKey) { format = f }
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_POINTFORMAT"] == "custom" { format = SnapshotFormats.custom }
            if !selectedIDs.isEmpty { source = "selected" }
        }
    }

    private func preview(_ pts: [CogoPoint]) -> String {
        guard format.problem == nil else { return "" }
        // Tabs are shown as arrows so the columns can be told apart.
        return format.serialize(Array(pts.prefix(6))).replacingOccurrences(of: "\t", with: "  →  ")
    }
}

/// A format for captures of the custom editor.
enum SnapshotFormats {
    static let custom = PointFileFormat(name: "NmENZD (tab delimited)", columns: [.name, .easting, .northing, .elevation, .description], delimiter: .tab, headerLines: 1, writesHeader: true, decimals: 3)
}

// MARK: Export to IFC

/// Export to IFC: where the model sits in the file and the unit it is written
/// in. On the drawing's coordinates is the default: every viewer then shows
/// the pipes at their eastings and northings.
struct ExportIFCSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @State private var position = IFCExportOptions.Position.drawingCoordinates
    @State private var units = IFCExportOptions.Units.drawing
    /// "" = every network.
    @State private var network = ""
    /// Hardscapes go out too, each course a solid.
    @State private var hardscapes = true

    private var p: Project { document.project }
    private var networkIDs: Set<UUID>? { p.pipeNetworks.first { $0.id.uuidString == network }.map { [$0.id] } }
    private var options: IFCExportOptions { IFCExportOptions(position: position, units: units) }

    private static let positionKey = "ifcExport.position", unitsKey = "ifcExport.units"

    var body: some View {
        let nets = p.pipeNetworks.filter { networkIDs == nil || networkIDs!.contains($0.id) }
        let runs = nets.reduce(0) { $0 + $1.runs.count }, structures = nets.reduce(0) { $0 + $1.structures.count }
        let paved = hardscapes ? p.hardscapes.count : 0
        SheetFrame(title: "Export to IFC", primary: "Export…", canSubmit: runs + structures + paved > 0, onSubmit: {
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] == nil {
                UserDefaults.standard.set(position.rawValue, forKey: ExportIFCSheet.positionKey)
                UserDefaults.standard.set(units.rawValue, forKey: ExportIFCSheet.unitsKey)
            }
            commands.exportIFC(options: options, networkIDs: networkIDs, hardscapeIDs: hardscapes ? nil : [])
        }) {
            Form {
                Picker("Networks", selection: $network) {
                    Text("All pipe networks (\(p.pipeNetworks.count))").tag("")
                    ForEach(p.pipeNetworks) { Text($0.name).tag($0.id.uuidString) }
                }
                if !p.hardscapes.isEmpty {
                    Toggle("Hardscapes (\(p.hardscapes.count)), each course of the pavement a solid", isOn: $hardscapes)
                }
                Picker("Position", selection: $position) {
                    ForEach(IFCExportOptions.Position.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Picker("Units", selection: $units) {
                    Text("Drawing units (\(p.linearUnit.abbreviation))").tag(IFCExportOptions.Units.drawing)
                    Text("Metres").tag(IFCExportOptions.Units.metres)
                }
                .pickerStyle(.radioGroup)
            }
            .formStyle(.columns)
            VStack(alignment: .leading, spacing: 6) {
                Text(explanation).fixedSize(horizontal: false, vertical: true)
                Text(landing(nets)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                Text("\(runs) pipe run\(runs == 1 ? "" : "s") and \(structures) structure\(structures == 1 ? "" : "s")" + (paved > 0 ? ", \(paved) hardscape\(paved == 1 ? "" : "s") as IfcSlab pavings" : "") + ", IFC4.").foregroundStyle(.secondary)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 560)
        .onAppear {
            let d = UserDefaults.standard
            if let v = d.string(forKey: ExportIFCSheet.positionKey), let x = IFCExportOptions.Position(rawValue: v) { position = x }
            if let v = d.string(forKey: ExportIFCSheet.unitsKey), let x = IFCExportOptions.Units(rawValue: v) { units = x }
        }
    }

    private var explanation: String {
        switch position {
        case .drawingCoordinates:
            return "The site is placed at its real easting and northing, so the model lands on the drawing's coordinate system in any viewer or when linked into another model. Coordinates inside each pipe and structure stay small, which keeps large state plane values from losing precision."
        case .mapConversion:
            return "The model sits near 0,0 and its real position is written as an IfcMapConversion. Software that reads georeferencing moves it into place; many viewers ignore it and show the model at the origin."
        case .localOrigin:
            return "The model sits near 0,0 with nothing in the file saying where it belongs. Use this to share geometry without its location."
        }
    }

    /// Where the lower-left corner of the networks ends up in the file.
    private func landing(_ nets: [PipeNetwork]) -> String {
        guard !nets.isEmpty || (hardscapes && !p.hardscapes.isEmpty) else { return "" }
        let o = IFCWriter.localOrigin(project: p, networkIDs: networkIDs, hardscapeIDs: hardscapes ? nil : [])
        let unit = options.fileUnit(for: p.linearUnit)
        let k = p.linearUnit.metersPerUnit / unit.metersPerUnit
        let real = String(format: "E %.3f, N %.3f %@", o.x * k, o.y * k, unit.abbreviation)
        switch position {
        case .drawingCoordinates: return "Lower-left corner of the networks in the file: \(real)"
        case .mapConversion: return "Lower-left corner in the file: 0, 0; map conversion: \(real)"
        case .localOrigin: return "Lower-left corner in the file: 0, 0 (really \(real))"
        }
    }
}
