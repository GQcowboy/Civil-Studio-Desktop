import Foundation

/// One field of a CSV line: quoted when it holds a comma, a quote (an inch mark in a pipe size) or a line break.
func csvField(_ s: String) -> String {
    s.contains(",") || s.contains("\"") || s.contains("\n") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
}

/// A report as data: a title, a few facts, tables and notes. Every report the
/// app makes is one of these, so each can be shown, copied as CSV, read by an
/// agent as text, or printed as a PDF (`ReportPDF`) the same way.
public struct ReportDocument: Sendable {
    public struct Fact: Sendable {
        public var label: String
        public var value: String
        public init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }

    public struct Table: Sendable {
        public var heading: String?
        public var columns: [String]
        public var rows: [[String]]
        public init(heading: String? = nil, columns: [String], rows: [[String]]) { self.heading = heading; self.columns = columns; self.rows = rows }
    }

    public var title: String
    /// What the report is about ("EG to FG", a network's name).
    public var subtitle: String
    /// The drawing's name.
    public var drawing: String
    public var date: Date
    public var facts: [Fact]
    public var tables: [Table]
    public var notes: [String]

    public init(title: String, subtitle: String = "", drawing: String, date: Date = Date(), facts: [Fact] = [], tables: [Table] = [], notes: [String] = []) {
        self.title = title
        self.subtitle = subtitle
        self.drawing = drawing
        self.date = date
        self.facts = facts
        self.tables = tables
        self.notes = notes
    }

    /// A file name for the report: "Job - Volume Report".
    public var fileName: String { "\(drawing) - \(title)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }

    // MARK: Text and CSV

    /// Plain text: what an agent reads, and what a person can paste into a message.
    public var text: String {
        var out = [title + (subtitle.isEmpty ? "" : ": " + subtitle), "Drawing: \(drawing)"]
        for f in facts { out.append("\(f.label): \(f.value)") }
        for t in tables {
            out.append("")
            if let h = t.heading { out.append(h) }
            out.append(t.columns.joined(separator: " | "))
            for r in t.rows { out.append(r.joined(separator: " | ")) }
        }
        if !notes.isEmpty { out.append(""); out += notes }
        return out.joined(separator: "\n")
    }

    public var csv: String {
        func cell(_ s: String) -> String { csvField(s) }
        var out = [cell(title + (subtitle.isEmpty ? "" : ": " + subtitle)), "Drawing,\(cell(drawing))"]
        for f in facts { out.append("\(cell(f.label)),\(cell(f.value))") }
        for t in tables {
            out.append("")
            if let h = t.heading { out.append(cell(h)) }
            out.append(t.columns.map(cell).joined(separator: ","))
            for r in t.rows { out.append(r.map(cell).joined(separator: ",")) }
        }
        for n in notes { out.append(""); out.append(cell(n)) }
        return out.joined(separator: "\n") + "\n"
    }

    /// One line of CSV as its cells (quotes honoured).
    static func cells(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { current.append("\""); i += 1 } else { quoted = false } }
                else { current.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { out.append(current); current = "" }
            else { current.append(c) }
            i += 1
        }
        out.append(current)
        // A leading indent is kept (a part listed under its structure); what trails is dropped.
        return out.map { cell in
            var c = cell
            while let last = c.last, last == " " || last == "\t" || last == "\r" { c.removeLast() }
            return c
        }
    }

    /// A report from CSV text laid out the way the app's reports write it: blocks apart by a blank line; a block
    /// of label and value pairs is facts; any other block is a table, with its heading on a line of its own
    /// above the column names when it has one.
    public init(csv: String, title: String, subtitle: String = "", drawing: String, date: Date = Date()) {
        self.init(title: title, subtitle: subtitle, drawing: drawing, date: date)
        var blocks: [[[String]]] = [[]]
        for line in csv.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { if !(blocks.last?.isEmpty ?? true) { blocks.append([]) } }
            else { blocks[blocks.count - 1].append(ReportDocument.cells(line)) }
        }
        for var block in blocks where !block.isEmpty {
            // A lone line that only names the report again is dropped.
            if block.count == 1, block[0].count == 1 { if subtitle.isEmpty, self.subtitle.isEmpty, block[0][0] != title { notes.append(block[0][0]) }; continue }
            if block.allSatisfy({ $0.count <= 2 }) {
                for row in block where row.count == 2 {
                    if row[0] == "Note" { notes.append(row[1]) } else { facts.append(Fact(row[0], row[1])) }
                }
                continue
            }
            var heading: String?
            if block[0].filter({ !$0.isEmpty }).count == 1, block.count > 1 { heading = block.removeFirst().first { !$0.isEmpty } }
            guard let columns = block.first else { continue }
            tables.append(Table(heading: heading, columns: columns, rows: Array(block.dropFirst())))
        }
    }
}

// MARK: - The reports

extension ReportDocument {
    static func f(_ v: Double, _ decimals: Int = 2) -> String { VolumeFormat.grouped(v, decimals: decimals) }

    /// Area in the drawing's units squared, with acres or hectares beside it.
    static func area(_ a: Double, _ p: Project) -> String {
        let u = p.linearUnit.abbreviation
        return p.linearUnit.isMetric ? "\(f(a, 1)) \(u)² (\(f(a / 10_000, 3)) ha)" : "\(f(a, 1)) \(u)² (\(f(a / 43_560, 3)) ac)"
    }

    /// Cut and fill between two surfaces.
    public static func volumes(base: TinSurface, comparison: TinSurface, result r: VolumeResult, project p: Project) -> ReportDocument {
        let v = p.volumes
        return ReportDocument(title: "Volume Report", subtitle: "\(base.name) to \(comparison.name)", drawing: p.name, facts: [
            Fact("Base surface", base.name), Fact("Comparison surface", comparison.name),
            Fact("Cut", v.string(r.cut)), Fact("Fill", v.string(r.fill)),
            Fact("Net", v.string(abs(r.net)) + (r.net >= 0 ? " fill" : " cut")),
            Fact("Area compared", area(r.sampledArea, p)), Fact("Grid cell", "\(f(r.cellSize, 3)) \(p.linearUnit.abbreviation)"),
        ], notes: ["Grid volume between the two surfaces over the area they share. Fill is where the comparison surface is above the base, cut where it is below."])
    }

    /// A corridor's earthwork, station by station.
    public static func corridorVolumes(name: String, target: String?, model m: CorridorModel, project p: Project) -> ReportDocument {
        let v = p.volumes, u = p.linearUnit.abbreviation
        let stations = StationFormatter(unit: p.linearUnit)
        let rows = m.volumes.map { r in
            [stations.string(for: r.station), f(r.cutArea), f(r.fillArea), v.number(r.cutVolume), v.number(r.fillVolume), v.number(r.cumulativeCut), v.number(r.cumulativeFill)]
        }
        let net = m.totalFill - m.totalCut
        return ReportDocument(title: "Corridor Earthwork Report", subtitle: name, drawing: p.name, facts: [
            Fact("Corridor", name), Fact("Existing ground", target ?? "none"),
            Fact("Total cut", v.string(m.totalCut)), Fact("Total fill", v.string(m.totalFill)), Fact("Net", v.string(abs(net)) + (net >= 0 ? " fill" : " cut")),
        ], tables: [Table(columns: ["Station", "Cut area (\(u)²)", "Fill area (\(u)²)", "Cut (\(v.label))", "Fill (\(v.label))", "Cumulative cut (\(v.label))", "Cumulative fill (\(v.label))"], rows: rows)],
                              notes: ["Average end area between the corridor's datum and the existing ground. Cut is where the ground is above the datum."])
    }

    /// Pipes and structures by type.
    public static func takeoff(_ report: TakeoffReport, project p: Project) -> ReportDocument {
        ReportDocument(csv: report.csv(unit: p.linearUnit), title: "Pipe Network Takeoff", subtitle: report.networks.joined(separator: ", "), drawing: p.name)
    }

    /// Trench quantities by run, by structure and by material.
    public static func trench(_ model: TrenchBuilder.Model, project p: Project) -> ReportDocument {
        var d = ReportDocument(csv: model.csv(p.quantities), title: "Trench Materials Report", subtitle: "\(model.networkName), \(model.template.name)", drawing: p.name)
        d.notes = d.notes.filter { !$0.hasPrefix("Trench materials") } + model.warnings
        if let ground = model.groundName { d.facts.insert(Fact("Existing ground", ground), at: 0) }
        return d
    }

    /// A parcel's area, perimeter and courses.
    public static func parcel(_ parcel: Parcel, project p: Project) -> ReportDocument {
        let u = p.linearUnit.abbreviation
        let rows = parcel.segments.map { s in ["L\(s.index)", s.bearing, f(s.length, 3), f(s.start.y, 3), f(s.start.x, 3), f(s.end.y, 3), f(s.end.x, 3)] }
        return ReportDocument(title: "Parcel Report", subtitle: parcel.name, drawing: p.name,
                              facts: [Fact("Parcel", parcel.name), Fact("Style", parcel.style), Fact("Area", area(parcel.area, p)), Fact("Perimeter", "\(f(parcel.perimeter, 3)) \(u)")],
                              tables: [Table(heading: "Courses", columns: ["Course", "Bearing", "Distance (\(u))", "Start northing", "Start easting", "End northing", "End easting"], rows: rows)])
    }

    /// An alignment's lines and curves, with the stations of its geometry points.
    public static func alignment(name: String, geometry g: AlignmentGeometry, project p: Project) -> ReportDocument {
        let u = p.linearUnit.abbreviation
        let stations = StationFormatter(unit: p.linearUnit)
        let rows = g.entities.enumerated().map { i, e -> [String] in
            var radius = "", direction: String
            if case .arc(_, _, _, let r, let clockwise, _) = e { radius = f(r, 3); direction = clockwise ? "Right" : "Left" }
            else {
                var azimuth = 90 - (e.end - e.start).angle * 180 / .pi
                while azimuth < 0 { azimuth += 360 }
                while azimuth >= 360 { azimuth -= 360 }
                direction = String(format: "Az %.4f°", azimuth)
            }
            return ["\(i + 1)", e.isCurve ? "Curve" : "Line", stations.string(for: g.entityStartStations[i]), f(e.length, 3), radius, direction, f(e.start.y, 3), f(e.start.x, 3)]
        }
        return ReportDocument(title: "Alignment Report", subtitle: name, drawing: p.name,
                              facts: [Fact("Alignment", name), Fact("Start station", stations.string(for: g.startingStation)), Fact("End station", stations.string(for: g.endStation)), Fact("Length", "\(f(g.length, 3)) \(u)")],
                              tables: [Table(heading: "Lines and curves", columns: ["No.", "Type", "Start station", "Length (\(u))", "Radius (\(u))", "Direction", "Start northing", "Start easting"], rows: rows),
                                       Table(heading: "Geometry points", columns: ["Point", "Station"], rows: g.geometryPoints().map { [$0.label, stations.string(for: $0.station)] })],
                              notes: g.warnings)
    }

    /// Floor flatness and levelness of a scanned floor.
    public static func floor(_ report: FloorFlatnessReport, project p: Project) -> ReportDocument {
        var d = ReportDocument(csv: report.csv(), title: "FF/FL Report", subtitle: report.name, drawing: p.name)
        d.notes = d.notes.filter { !$0.hasPrefix("Floor flatness and levelness") }
        d.notes.append("Computed as ASTM E1155 sets out, from point cloud elevations instead of a floor profiler. Treat the numbers as a survey check, not a certified test.")
        return d
    }
}
