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
        guard !ctx.project.pipeNetworks.isEmpty || !ctx.project.hardscapes.isEmpty else { ctx.error("No pipe networks or hardscapes to export."); return .done }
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

/// AGENTCONNECTOR: the panel that lets an AI agent on this Mac work on the drawing.
final class AgentConnectorCommand: CadCommand {
    static let names = ["AGENTCONNECTOR", "AGENT", "CONNECTOR", "MCP"]
    static let title = "Agent Connector"
    static let help = "Opens the Agent Connector: lets an AI agent on this Mac (Claude Desktop, Claude Code) read a plan PDF and build surfaces and pipe networks in the open drawing"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.agentConnector); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// VOLUMEUNITS: the unit every volume in the drawing is reported in.
final class VolumeUnitsCommand: CadCommand {
    static let names = ["VOLUMEUNITS", "VOLUMEUNIT", "VOLUNITS"]
    static let title = "Volume Units"
    static let help = "Sets the unit every volume is reported in (cubic yards, cubic feet or cubic metres): one setting for the Volumes Dashboard, earthwork, trench materials, reports and agents"
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Volume units <\(ctx.project.volumeUnit.name)>", kind: .keyword, options: [PromptOption("Y", "cubic Yards"), PromptOption("F", "cubic Feet"), PromptOption("M", "cubic Metres")]))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .keyword(let k) = input else { return .done }
        let unit: VolumeUnit = k == "F" ? .cubicFoot : (k == "M" ? .cubicMeter : .cubicYard)
        ctx.document.mutate("Change Volume Units") { $0.volumeUnit = unit }
        ctx.log("Volumes are reported in \(unit.name.lowercased()).")
        return .done
    }
}

/// PROFILECROSSINGS: which kinds of crossing the profile views draw, and a list of what crosses the one showing.
final class ProfileCrossingsCommand: CadCommand {
    static let names = ["PROFILECROSSINGS", "CROSSINGS"]
    static let title = "Profile Crossings"
    static let help = "Chooses what is drawn where it crosses a profile (pipes, structures, superlines, alignments, lot lines, linework), or lists what crosses the profile showing"

    /// The kind a typed word means: its name or the start of it ("pipe", "lot", "parcels", "lines").
    static func kind(_ word: String) -> ProfileCrossing.Kind? {
        let w = word.lowercased().replacingOccurrences(of: " ", with: "")
        guard !w.isEmpty else { return nil }
        if "parcels".hasPrefix(w) || "lotlines".hasPrefix(w) { return .parcel }
        if w == "lines" || w == "cad" { return .linework }
        return ProfileCrossing.Kind.allCases.first { $0.title.lowercased().hasPrefix(w) || $0.rawValue.hasPrefix(w) }
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        let showing = ProfileCrossing.Kind.allCases.filter { ctx.project.profileCrossingKinds.contains($0) }.map(\.title)
        return .prompt(Prompt(message: "Kinds to show (all, none, or names such as pipes,alignments), or list <\(showing.isEmpty ? "none" : showing.joined(separator: ", "))>", kind: .text))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input else { return .done }
        let typed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if !typed.isEmpty, typed != "list" {
            var kinds: Set<ProfileCrossing.Kind> = []
            if typed == "all" || typed == "*" {
                kinds = Set(ProfileCrossing.Kind.allCases)
            } else if typed != "none" {
                for word in typed.split(whereSeparator: { $0 == "," || $0 == ";" }) {
                    guard let k = Self.kind(String(word).trimmingCharacters(in: .whitespaces)) else {
                        ctx.error("\"\(word)\" is not a kind of crossing. There are: " + ProfileCrossing.Kind.allCases.map(\.title).joined(separator: ", ") + ".")
                        return .done
                    }
                    kinds.insert(k)
                }
            }
            ctx.document.mutate("Profile Crossings") { $0.profileCrossingKinds = kinds }
            let names = ProfileCrossing.Kind.allCases.filter { kinds.contains($0) }.map(\.title)
            ctx.log("Profile views show where these cross: " + (names.isEmpty ? "nothing" : names.joined(separator: ", ")) + ".")
        }
        let found = ctx.document.showingProfileCrossings
        let unit = ctx.project.linearUnit
        let quick = ctx.document.viewState.quickProfile != nil
        if found.isEmpty {
            ctx.log(quick || ctx.document.contextAlignmentID != nil ? "Nothing crosses the profile showing." : "No profile is showing: select an alignment or make a quick profile.")
        } else {
            ctx.log("\(found.count) crossing\(found.count == 1 ? "" : "s") of the profile showing:")
            for c in found { ctx.log("  " + (quick ? String(format: "%.2f", c.station) : StationFormatter(unit: unit).string(for: c.station)) + "  " + c.readout(unit: unit) + String(format: "  (%.0f°)", c.skew)) }
        }
        return .done
    }
}

/// -POINTGROUP: a point group from the command line, for scripts and agents: its name, then the description
/// its points match (`GND*`, `TREE*`; `*` is every point).
final class PointGroupCLICommand: CadCommand {
    static let names = ["-POINTGROUP"]
    static let title = "Point Group (command line)"
    static let help = "Makes a point group from a name and a description pattern (GND*, TREE*), or changes the pattern of the group with that name"
    private var name: String?
    required init() {}

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Name of the point group", kind: .text)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .done }
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard let name else { self.name = typed; return .prompt(Prompt(message: "Description the points match (such as GND*)", kind: .text)) }
        var count = 0
        ctx.document.mutate("Point Group") { p in
            if let i = p.pointGroups.firstIndex(where: { $0.name.lowercased() == name.lowercased() && !$0.includeAll }) { p.pointGroups[i].descriptionPattern = typed }
            else { p.pointGroups.append(PointGroup(name: name, descriptionPattern: typed)) }
            count = p.pointGroups.first { $0.name.lowercased() == name.lowercased() }?.members(in: p.points).count ?? 0
        }
        ctx.log("Point group \(name): \(count) point\(count == 1 ? "" : "s") matching \(typed).")
        return .done
    }
}

/// ADDPOINTSTOGROUP: the selected survey points into a point group, by number.
final class AddPointsToGroupCommand: CadCommand {
    static let names = ["ADDPOINTSTOGROUP", "POINTSTOGROUP"]
    static let title = "Add Points to a Point Group"
    static let help = "Puts the selected survey points in the named point group (made if there is none), beside whatever its description pattern finds"
    required init() {}

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.document.commands.selectedPointNumbers.isEmpty else { ctx.error("Select the survey points first, in the drawing or in the Prospector."); return .done }
        return .prompt(Prompt(message: "Name of the point group", kind: .text))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .done }
        let name = text.trimmingCharacters(in: .whitespaces)
        let cmd = ctx.document.commands
        if let g = ctx.project.pointGroups.first(where: { $0.name.lowercased() == name.lowercased() }) {
            guard !g.includeAll else { ctx.error("\(g.name) holds every point already."); return .done }
            cmd.addSelectedPoints(toGroup: g.id)
        } else {
            let numbers = cmd.selectedPointNumbers
            ctx.document.mutate("Create Point Group") { $0.pointGroups.append(PointGroup(name: name, explicitPointNumbers: Set(numbers))) }
            ctx.log("Point group \(name): made with the \(numbers.count) selected point\(numbers.count == 1 ? "" : "s").")
        }
        return .done
    }
}

/// REMOVEPOINTSFROMGROUP: takes the selected survey points out of a point group they were put in by number.
final class RemovePointsFromGroupCommand: CadCommand {
    static let names = ["REMOVEPOINTSFROMGROUP", "REMOVEFROMGROUP"]
    static let title = "Remove Points from a Point Group"
    static let help = "Takes the selected survey points out of the named point group; a point the group finds by its description stays in it"
    required init() {}

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.document.commands.selectedPointNumbers.isEmpty else { ctx.error("Select the survey points first, in the drawing or in the Prospector."); return .done }
        return .prompt(Prompt(message: "Name of the point group", kind: .text))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .done }
        let name = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let g = ctx.project.pointGroups.first(where: { $0.name.lowercased() == name }) else {
            ctx.error("There is no point group called \"\(text)\". There are: " + ctx.project.pointGroups.map(\.name).joined(separator: ", ") + ".")
            return .done
        }
        ctx.document.commands.removeSelectedPoints(fromGroup: g.id)
        return .done
    }
}

/// POINTGROUPONLY: leaves only one point group's points showing (the Prospector's Show Only These Points).
final class PointGroupOnlyCommand: CadCommand {
    static let names = ["POINTGROUPONLY", "GROUPONLY"]
    static let title = "Show Only a Point Group"
    static let help = "Hides for now every point that is not in the named point group; End Object Isolation shows them again"
    required init() {}

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Name of the point group to leave showing", kind: .text)) }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input else { return .done }
        let typed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let g = ctx.project.pointGroups.first(where: { $0.name.lowercased() == typed }) else {
            ctx.error("There is no point group called \"\(text)\". There are: " + ctx.project.pointGroups.map(\.name).joined(separator: ", ") + ".")
            return .done
        }
        ctx.document.commands.showOnlyPoints(of: g)
        return .done
    }
}

/// OBJECTOFF / OBJECTON: what the eye in the Prospector does, by name, for scripts and agents.
class ObjectOffCommand: CadCommand {
    class var names: [String] { ["OBJECTOFF", "OBJOFF"] }
    class var title: String { "Hide Object" }
    class var help: String { "Hides a point group, surface, alignment, superline (or a site's superlines, by the site's name), corridor, pipe network, block, reference, PDF or point cloud by name (a kind such as SURFACES, or * for everything); it stays in the drawing" }
    class var off: Bool { true }
    required init() {}

    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Name of the object to \(Self.off ? "hide" : "show") (a kind such as surfaces, or * for all)", kind: .text))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .done }
        let found = ctx.project.switchables(matching: text)
        guard !found.isEmpty else {
            ctx.error("Nothing called \"\(text)\" can be \(Self.off ? "hidden" : "shown"). There are: " + ctx.project.switchables.map { "\($0.name) (\($0.kind))" }.joined(separator: ", ") + ".")
            return .done
        }
        let what = found.count == 1 ? "\(found[0].kind.prefix(1).uppercased() + found[0].kind.dropFirst()) \(found[0].name)" : "\(found.count) objects"
        ctx.document.commands.setHidden(found.map(\.id), Self.off, what: what)
        return .done
    }
}

final class ObjectOnCommand: ObjectOffCommand {
    override class var names: [String] { ["OBJECTON", "OBJON"] }
    override class var title: String { "Show Object" }
    override class var help: String { "Shows an object hidden with the eye in the Prospector or OBJECTOFF, by name (a kind such as SURFACES, or * for everything)" }
    override class var off: Bool { false }
}
