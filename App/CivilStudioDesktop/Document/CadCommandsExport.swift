import Foundation
import AppKit
import UniformTypeIdentifiers
import CivilCore

// Command-line forms of the import and export dialogs, for scripts:
// -EXPORTIFC, -EXPORTDWG, -EXPORTPOINTS and -IMPORTPOINTS take a typed path
// (a bare file name is next to the drawing) and their options as keywords.

/// A typed path: absolute, ~ expanded, or a file name next to the drawing.
func typedFileURL(_ text: String, _ ctx: CommandContext) -> URL? {
    let t = text.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    let path = (t as NSString).expandingTildeInPath
    return path.hasPrefix("/") ? URL(fileURLWithPath: path)
        : (ctx.document.fileURL?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(path)
}

/// A point file format by name: exact, else the only one that starts with what was typed (case ignored).
func pointFormat(named text: String) -> PointFileFormat? {
    let all = PointFormatStore.shared.all
    let t = text.trimmingCharacters(in: .whitespaces).lowercased()
    if let f = all.first(where: { $0.name.lowercased() == t }) { return f }
    let starts = all.filter { $0.name.lowercased().hasPrefix(t) }
    return starts.count == 1 ? starts[0] : nil
}

/// -EXPORTIFC: the pipe networks to an IFC file, positioned and in the units chosen.
final class ExportIFCCLICommand: CadCommand {
    static let names = ["-EXPORTIFC", "-IFCEXPORT"]
    static let title = "Export to IFC (command line)"
    static let help = "Writes the pipe networks to the IFC file whose path is typed; Position puts the model on the drawing's coordinates, at a local origin with a map conversion, or at a local origin; Units writes drawing units or metres"
    private var options = IFCExportOptions()
    private enum Stage { case path, position, units }
    private var stage = Stage.path

    private func pathPrompt() -> CommandStep {
        stage = .path
        return .prompt(Prompt(message: "Enter the IFC file path (\(options.position.rawValue.lowercased()), \(options.units.rawValue.lowercased()))", kind: .text, options: [PromptOption("P", "Position"), PromptOption("U", "Units")]))
    }
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pipeNetworks.isEmpty else { ctx.error("No pipe networks to export."); return .done }
        return pathPrompt()
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.path, .keyword("P")):
            stage = .position
            return .prompt(Prompt(message: "Position", kind: .keyword, options: [PromptOption("D", "Drawing coordinates"), PromptOption("M", "Map conversion"), PromptOption("L", "Local origin")]))
        case (.path, .keyword("U")):
            stage = .units
            return .prompt(Prompt(message: "Units", kind: .keyword, options: [PromptOption("D", "Drawing units"), PromptOption("M", "Metres")]))
        case (.position, .keyword(let k)):
            options.position = k == "M" ? .mapConversion : (k == "L" ? .localOrigin : .drawingCoordinates)
            return pathPrompt()
        case (.units, .keyword(let k)):
            options.units = k == "M" ? .metres : .drawing
            return pathPrompt()
        case (.path, .text(let t)):
            if let url = typedFileURL(t, ctx) { ctx.document.commands.exportIFC(options: options, networkIDs: nil, to: url) }
            return .done
        case (.position, _), (.units, _):
            return pathPrompt()
        default:
            return .done
        }
    }
}

/// -EXPORTPOINTS: every point to a file in a named format.
final class ExportPointsCLICommand: CadCommand {
    static let names = ["-EXPORTPOINTS"]
    static let title = "Export Points (command line)"
    static let help = "Writes the points to the file whose path is typed, in PNEZD (comma delimited) or the format named with Format (a standard one or one of yours)"
    private var format = PointFileFormat.pnezdComma
    private var namingFormat = false

    private func pathPrompt() -> CommandStep {
        namingFormat = false
        return .prompt(Prompt(message: "Enter the point file path (\(format.name))", kind: .text, options: [PromptOption("F", "Format")]))
    }
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.points.isEmpty else { ctx.error("No points to export."); return .done }
        return pathPrompt()
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if namingFormat {
            if case .text(let t) = input {
                if let f = pointFormat(named: t) { format = f } else { ctx.error("No point file format is called \"\(t)\". There are: " + PointFormatStore.shared.all.map(\.name).joined(separator: "; ") + ".") }
            }
            return pathPrompt()
        }
        switch input {
        case .keyword("F"):
            namingFormat = true
            return .prompt(Prompt(message: "Enter the format name", kind: .text))
        case .text(let t):
            if let url = typedFileURL(t, ctx) { ctx.document.commands.exportPoints(ctx.project.points, format: format, what: "all points", to: url) }
            return .done
        default:
            return .done
        }
    }
}

/// -IMPORTPOINTS: a point file read in the format that fits it best, or the one named.
final class ImportPointsCLICommand: CadCommand {
    static let names = ["-IMPORTPOINTS"]
    static let title = "Import Points (command line)"
    static let help = "Reads points from the file whose path is typed, in the format that reads it best or the one named with Format (a standard one or one of yours)"
    private var format: PointFileFormat?
    private var namingFormat = false

    private func pathPrompt() -> CommandStep {
        namingFormat = false
        return .prompt(Prompt(message: "Enter the point file path (\(format?.name ?? "format chosen from the file"))", kind: .text, options: [PromptOption("F", "Format")]))
    }
    func begin(_ ctx: CommandContext) -> CommandStep { pathPrompt() }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if namingFormat {
            if case .text(let t) = input {
                if let f = pointFormat(named: t) { format = f } else { ctx.error("No point file format is called \"\(t)\". There are: " + PointFormatStore.shared.all.map(\.name).joined(separator: "; ") + ".") }
            }
            return pathPrompt()
        }
        switch input {
        case .keyword("F"):
            namingFormat = true
            return .prompt(Prompt(message: "Enter the format name", kind: .text))
        case .text(let t):
            guard let url = typedFileURL(t, ctx) else { return .done }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { ctx.error("Could not read \(url.lastPathComponent)."); return .done }
            let f = format ?? PointFileFormat.detect(text, among: PointFormatStore.shared.custom)
            ctx.document.commands.importPoints(from: url, format: f, intoNewGroup: url.deletingPathExtension().lastPathComponent)
            return .done
        default:
            return .done
        }
    }
}

/// EXPORTDWG: the drawing as an AutoCAD drawing, asking where to save it.
final class ExportDWGCommand: CadCommand {
    static let names = ["EXPORTDWG", "DWGOUT", "SAVEASDWG"]
    static let title = "Export to DWG"
    static let help = "Saves the drawing as an AutoCAD 2000 DWG, which every AutoCAD since opens"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.exportDWG(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -EXPORTDWG: the drawing to the DWG file whose path is typed.
final class ExportDWGCLICommand: CadCommand {
    static let names = ["-EXPORTDWG", "-DWGOUT"]
    static let title = "Export to DWG (command line)"
    static let help = "Saves the drawing as an AutoCAD 2000 DWG at the path typed; Surfaces adds the surfaces' triangles as 3D faces"
    private var surfaces = false

    private func pathPrompt() -> CommandStep {
        .prompt(Prompt(message: "Enter the DWG file path (surfaces \(surfaces ? "included" : "left out"))", kind: .text, options: [PromptOption("S", "Surfaces")]))
    }
    func begin(_ ctx: CommandContext) -> CommandStep { pathPrompt() }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("S"):
            surfaces.toggle()
            return pathPrompt()
        case .text(let t):
            if var url = typedFileURL(t, ctx) {
                if url.pathExtension.isEmpty { url.appendPathExtension("dwg") }
                ctx.document.commands.exportDWG(to: url, surfaces: surfaces)
            }
            return .done
        default:
            return .done
        }
    }
}
