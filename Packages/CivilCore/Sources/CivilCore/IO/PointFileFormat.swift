import Foundation

/// The point file formats Civil 3D ships in its Point File Formats collection
/// (`PointFileFormat`): column orders of P (number), N, E, Z, D (description),
/// delimited by comma or whitespace.
public struct PointFileFormat: Hashable, Codable, Sendable, Identifiable {
    public enum Column: String, Codable, CaseIterable, Sendable {
        case number = "P", northing = "N", easting = "E", elevation = "Z", description = "D", name = "Name"
    }
    public enum Delimiter: String, Codable, CaseIterable, Sendable {
        case comma, space
    }

    public var id: String { name }
    public var name: String
    public var columns: [Column]
    public var delimiter: Delimiter

    public init(name: String, columns: [Column], delimiter: Delimiter) {
        self.name = name
        self.columns = columns
        self.delimiter = delimiter
    }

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
        for ch in line {
            if ch == "\"" { inQuote.toggle(); continue }
            let isSep: Bool = delimiter == .comma ? (ch == ",") : (ch == " " || ch == "\t")
            if isSep && !inQuote {
                if delimiter == .comma || !cur.isEmpty { out.append(cur); cur = "" }
            } else {
                cur.append(ch)
            }
        }
        if delimiter == .comma || !cur.isEmpty { out.append(cur) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    public func parse(_ text: String, startingNumber: Int = 1) -> ParseResult {
        var points: [CogoPoint] = []
        var skipped = 0
        var autoNumber = startingNumber
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let f = fields(of: line)
            let numericNeeded = columns.filter { $0 != .description && $0 != .name }.count
            if f.count < numericNeeded { skipped += 1; continue }
            var number: Int? = nil, n: Double? = nil, e: Double? = nil, z: Double? = nil
            var desc = "", name: String? = nil
            var ok = true
            for (i, col) in columns.enumerated() {
                guard i < f.count else { if col == .description || col == .name { continue } else { ok = false; break } }
                let v = f[i]
                switch col {
                case .number: if let x = Int(v) ?? Double(v).map({ Int($0) }) { number = x } else { ok = false }
                case .northing: if let x = Double(v) { n = x } else { ok = false }
                case .easting: if let x = Double(v) { e = x } else { ok = false }
                case .elevation: if let x = Double(v) { z = x } else { ok = false }
                case .description:
                    // Description may contain the delimiter when quotes were stripped: join the rest.
                    desc = f[i...].joined(separator: delimiter == .comma ? "," : " ")
                case .name: name = v.isEmpty ? nil : v
                }
                if !ok { break }
            }
            guard ok, let nn = n, let ee = e, let zz = z else { skipped += 1; continue }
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
        let sep = delimiter == .comma ? "," : " "
        return points.map { p in
            columns.map { col -> String in
                switch col {
                case .number: return String(p.number)
                case .northing: return String(format: "%.4f", p.northing)
                case .easting: return String(format: "%.4f", p.easting)
                case .elevation: return String(format: "%.4f", p.elevation)
                case .description: return delimiter == .space ? "\"\(p.rawDescription)\"" : p.rawDescription
                case .name: return p.name ?? ""
                }
            }.joined(separator: sep)
        }.joined(separator: "\n") + "\n"
    }
}
