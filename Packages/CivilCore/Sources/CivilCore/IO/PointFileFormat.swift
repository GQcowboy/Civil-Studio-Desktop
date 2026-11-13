import Foundation

/// The point file formats Civil 3D ships in its Point File Formats collection
/// (`PointFileFormat`): column orders of P (number), N, E, Z, D (description),
/// delimited by comma or whitespace; and formats a user makes: any order of
/// those columns with a point name and columns to skip, a comma, space, tab
/// or semicolon between them, header lines, and the decimals written.
public struct PointFileFormat: Hashable, Codable, Sendable, Identifiable {
    public enum Column: String, Codable, CaseIterable, Sendable {
        case number = "P", northing = "N", easting = "E", elevation = "Z", description = "D", name = "Name"
        /// A column of the file that is not read (written empty).
        case skip = "Skip"

        public var title: String {
            switch self {
            case .number: return "Point number"
            case .northing: return "Northing"
            case .easting: return "Easting"
            case .elevation: return "Elevation"
            case .description: return "Description"
            case .name: return "Point name"
            case .skip: return "Skip this column"
            }
        }
    }
    public enum Delimiter: String, Codable, CaseIterable, Sendable {
        case comma, space, tab, semicolon

        public var title: String {
            switch self {
            case .comma: return "Comma"
            case .space: return "Space"
            case .tab: return "Tab"
            case .semicolon: return "Semicolon"
            }
        }
        var separator: String {
            switch self {
            case .comma: return ","
            case .space: return " "
            case .tab: return "\t"
            case .semicolon: return ";"
            }
        }
        /// The usual file extension for a file delimited this way.
        public var fileExtension: String { self == .comma || self == .semicolon ? "csv" : "txt" }
    }

    public var id: String { name }
    public var name: String
    public var columns: [Column]
    public var delimiter: Delimiter
    /// Lines at the top of the file that are not points (titles, column names).
    public var headerLines: Int
    /// Write a first line naming the columns.
    public var writesHeader: Bool
    /// Decimals written for northings, eastings and elevations.
    public var decimals: Int

    public init(name: String, columns: [Column], delimiter: Delimiter, headerLines: Int = 0, writesHeader: Bool = false, decimals: Int = 4) {
        self.name = name
        self.columns = columns
        self.delimiter = delimiter
        self.headerLines = headerLines
        self.writesHeader = writesHeader
        self.decimals = decimals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        columns = try c.decode([Column].self, forKey: .columns)
        delimiter = try c.decodeIfPresent(Delimiter.self, forKey: .delimiter) ?? .comma
        headerLines = try c.decodeIfPresent(Int.self, forKey: .headerLines) ?? 0
        writesHeader = try c.decodeIfPresent(Bool.self, forKey: .writesHeader) ?? false
        decimals = try c.decodeIfPresent(Int.self, forKey: .decimals) ?? 4
    }

    /// The columns as letters, the way the formats are usually named ("PNEZD").
    public var columnCode: String {
        columns.map { $0 == .name ? "Nm" : ($0 == .skip ? "-" : $0.rawValue) }.joined()
    }

    /// The name a format of these columns and delimiter gets when none is typed.
    public var suggestedName: String { "\(columnCode) (\(delimiter.title.lowercased()) delimited)" }

    /// Why the format cannot be used, or nil: it needs a northing and an easting, each column once.
    public var problem: String? {
        if !columns.contains(.northing) || !columns.contains(.easting) { return "The format needs a northing and an easting column." }
        for c in Column.allCases where c != .skip && columns.filter({ $0 == c }).count > 1 { return "\(c.title) is in the format more than once." }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "The format needs a name." }
        return nil
    }

    public var isBuiltIn: Bool { PointFileFormat.builtIn.contains { $0.name == name } }

    public static let pnezdComma = PointFileFormat(name: "PNEZD (comma delimited)", columns: [.number, .northing, .easting, .elevation, .description], delimiter: .comma)
    public static let pnezdSpace = PointFileFormat(name: "PNEZD (space delimited)", columns: [.number, .northing, .easting, .elevation, .description], delimiter: .space)
    public static let penzdComma = PointFileFormat(name: "PENZD (comma delimited)", columns: [.number, .easting, .northing, .elevation, .description], delimiter: .comma)
    public static let penzdSpace = PointFileFormat(name: "PENZD (space delimited)", columns: [.number, .easting, .northing, .elevation, .description], delimiter: .space)
    public static let pnezComma = PointFileFormat(name: "PNEZ (comma delimited)", columns: [.number, .northing, .easting, .elevation], delimiter: .comma)
    public static let penzComma = PointFileFormat(name: "PENZ (comma delimited)", columns: [.number, .easting, .northing, .elevation], delimiter: .comma)
    public static let nezComma = PointFileFormat(name: "NEZ (comma delimited)", columns: [.northing, .easting, .elevation], delimiter: .comma)
    public static let enzComma = PointFileFormat(name: "ENZ (comma delimited)", columns: [.easting, .northing, .elevation], delimiter: .comma)
    public static let enzSpace = PointFileFormat(name: "ENZ (space delimited)", columns: [.easting, .northing, .elevation], delimiter: .space)
    public static let nezSpace = PointFileFormat(name: "NEZ (space delimited)", columns: [.northing, .easting, .elevation], delimiter: .space)

    public static let builtIn: [PointFileFormat] = [pnezdComma, pnezdSpace, penzdComma, penzdSpace, pnezComma, penzComma, nezComma, enzComma, nezSpace, enzSpace]

    public struct ParseResult: Sendable {
        public var points: [CogoPoint]
        public var skippedLines: Int
        public var format: PointFileFormat
    }

    /// Splits a line respecting double-quoted descriptions.
    func fields(of line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        // An empty quoted field ("") is still a field in a space-delimited line.
        var quoted = false
        for ch in line {
            if ch == "\"" { inQuote.toggle(); quoted = true; continue }
            let isSep: Bool
            switch delimiter {
            case .comma: isSep = ch == ","
            case .semicolon: isSep = ch == ";"
            case .tab: isSep = ch == "\t"
            case .space: isSep = ch == " " || ch == "\t"
            }
            if isSep && !inQuote {
                // Runs of spaces are one separator; every comma, tab or semicolon starts a new field.
                if delimiter != .space || !cur.isEmpty || quoted { out.append(cur); cur = "" }
                quoted = false
            } else {
                cur.append(ch)
            }
        }
        if delimiter != .space || !cur.isEmpty || quoted { out.append(cur) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    public func parse(_ text: String, startingNumber: Int = 1) -> ParseResult {
        var points: [CogoPoint] = []
        var skipped = 0
        var autoNumber = startingNumber
        // The last column that has to be there: descriptions, names and skipped columns may be missing at the end of a line.
        let needed = (columns.lastIndex { $0 != .description && $0 != .name && $0 != .skip } ?? -1) + 1
        var header = max(headerLines, 0)
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            if header > 0 { header -= 1; continue }
            // A tab-delimited line keeps its leading tabs: they are empty columns.
            let line = delimiter == .tab ? String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: " ")) : String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let f = fields(of: line)
            if f.count < needed { skipped += 1; continue }
            var number: Int? = nil, n: Double? = nil, e: Double? = nil, z: Double? = nil
            var desc = "", name: String? = nil
            var ok = true
            for (i, col) in columns.enumerated() {
                guard i < f.count else { if col == .description || col == .name || col == .skip { continue } else { ok = false; break } }
                let v = f[i]
                switch col {
                case .number: if let x = Int(v) ?? Double(v).map({ Int($0) }) { number = x } else { ok = false }
                case .northing: if let x = Double(v) { n = x } else { ok = false }
                case .easting: if let x = Double(v) { e = x } else { ok = false }
                case .elevation: if v.isEmpty { z = 0 } else if let x = Double(v) { z = x } else { ok = false }
                case .description:
                    // A description in the last column may contain the delimiter when quotes were stripped: join the rest.
                    desc = i == columns.count - 1 ? f[i...].joined(separator: delimiter.separator) : v
                case .name: name = v.isEmpty ? nil : v
                case .skip: break
                }
                if !ok { break }
            }
            // A format without an elevation column gives points at elevation 0.
            guard ok, let nn = n, let ee = e, let zz = z ?? (columns.contains(.elevation) ? nil : 0) else { skipped += 1; continue }
            let num = number ?? autoNumber
            autoNumber = max(autoNumber, num + 1)
            points.append(CogoPoint(number: num, name: name, location: Point3D(easting: ee, northing: nn, elevation: zz), rawDescription: desc))
        }
        return ParseResult(points: points, skippedLines: skipped, format: self)
    }

    /// Picks the built-in format that parses the most lines; ties prefer the
    /// order of `builtIn` (PNEZD first, as Civil 3D lists it).
    public static func detect(_ text: String) -> PointFileFormat {
        let sample = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).prefix(200).joined(separator: "\n")
        let hasComma = sample.contains(",")
        var best: (PointFileFormat, Int) = (hasComma ? .pnezdComma : .pnezdSpace, -1)
        for f in builtIn where (f.delimiter == .comma) == hasComma {
            let r = f.parse(sample)
            let score = r.points.count
            if score > best.1 { best = (f, score) }
        }
        // Heuristic for PNEZD vs PENZD: cannot be told apart by parsing, so
        // prefer the order whose first coordinate column is larger when the
        // data looks like a projected grid (northings usually exceed eastings
        // in national grids; Civil 3D tutorials use PENZD with E < N).
        if best.0.columns.count >= 4, let first = best.0.parse(sample).points.first {
            if best.0.columns[1] == .northing, first.northing < first.easting {
                best.0 = best.0.delimiter == .comma ? .penzdComma : .penzdSpace
            }
        }
        return best.0
    }

    public func serialize(_ points: [CogoPoint]) -> String {
        let sep = delimiter.separator
        let d = max(0, min(decimals, 12))
        // Text that holds the delimiter is quoted so it reads back as one field.
        func text(_ s: String) -> String {
            let needsQuotes = delimiter == .space ? true : s.contains(sep)
            return needsQuotes ? "\"\(s.replacingOccurrences(of: "\"", with: "'"))\"" : s
        }
        var lines: [String] = []
        if writesHeader { lines.append(columns.map { $0 == .skip ? "" : $0.title }.joined(separator: sep)) }
        for p in points {
            lines.append(columns.map { col -> String in
                switch col {
                case .number: return String(p.number)
                case .northing: return String(format: "%.\(d)f", p.northing)
                case .easting: return String(format: "%.\(d)f", p.easting)
                case .elevation: return String(format: "%.\(d)f", p.elevation)
                case .description: return delimiter == .space || p.rawDescription.contains(sep) ? text(p.rawDescription) : p.rawDescription
                case .name: return p.name.map(text) ?? (delimiter == .space ? "\"\"" : "")
                case .skip: return delimiter == .space ? "-" : ""
                }
            }.joined(separator: sep))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The format that reads a file best among the standard ones and any
    /// others offered (a user's own): the standard choice unless one of the
    /// others reads more lines.
    public static func detect(_ text: String, among others: [PointFileFormat]) -> PointFileFormat {
        let standard = detect(text)
        let sample = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }).prefix(200).joined(separator: "\n")
        var best = (standard, standard.parse(sample).points.count)
        for f in others where f.problem == nil {
            let n = f.parse(sample).points.count
            if n > best.1 { best = (f, n) }
        }
        return best.0
    }
}
