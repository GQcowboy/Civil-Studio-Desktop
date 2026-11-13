import Foundation
import AppKit
import UniformTypeIdentifiers
import CivilCore

// Point display: the commands and actions behind the Point Display dialog
// (point styles, point label styles, the user's marker designs) and their
// command-line forms for scripts.

/// POINTDISPLAY: the Point Display dialog.
final class PointDisplayCommand: CadCommand {
    static let names = ["POINTDISPLAY", "POINTSTYLE", "POINTSTYLES", "POINTLABELSTYLE", "EDITPOINTSTYLE"]
    static let title = "Point Display"
    static let help = "Opens Point Display: marker shapes and sizes (standard survey markers or your own designs), label contents and layout, and which points use them"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.pointDisplay); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -POINTSTYLE: makes or changes a point style from the command line and puts it to use.
final class PointStyleCLICommand: CadCommand {
    static let names = ["-POINTSTYLE"]
    static let title = "Point Style (command line)"
    static let help = "Makes or changes a point style: its name, a standard marker (by name) or one of your designs, its size on screen or in drawing units, then where to use it (the default, the selected points or a point group)"
    private enum Stage { case name, marker, size, mode, apply, group }
    private var stage = Stage.name
    private var style = PointStyle(name: "")

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the point style name", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch (stage, input) {
        case (.name, .text(let t)):
            let name = t.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .done }
            style = ctx.project.pointDisplay.styles.first { $0.name.lowercased() == name.lowercased() } ?? PointStyle(name: name)
            stage = .marker
            return .prompt(Prompt(message: "Enter the marker name", kind: .text, defaultValue: SurveyMarkerCatalog.marker(id: style.markerID)?.name))
        case (.marker, .text(let t)):
            let want = t.trimmingCharacters(in: .whitespaces).lowercased()
            if let m = SurveyMarkerCatalog.all.first(where: { $0.name.lowercased() == want || $0.id == want }) ?? SurveyMarkerCatalog.all.first(where: { $0.name.lowercased().hasPrefix(want) }) {
                style.markerID = m.id; style.imageID = nil
            } else if let design = ctx.project.pointDisplay.symbols.first(where: { $0.name.lowercased() == want || $0.name.lowercased().hasPrefix(want) }) {
                style.imageID = design.id
            } else {
                ctx.error("No marker or design is called \"\(t)\". Standard markers: " + SurveyMarkerCatalog.all.map(\.name).joined(separator: ", ") + ".")
                return .prompt(Prompt(message: "Enter the marker name", kind: .text))
            }
            fallthrough
        case (.marker, .enter):
            stage = .size
            return .prompt(Prompt(message: "Enter the marker size", kind: .real, defaultValue: SheetScale.trimmed(style.size)))
        case (.size, .number(let v)):
            if v > 0 { style.size = v }
            fallthrough
        case (.size, .enter):
            stage = .mode
            return .prompt(Prompt(message: "Size is in", kind: .keyword, options: [PromptOption("S", "Screen points"), PromptOption("D", "Drawing units")], defaultValue: style.sizeMode == .screen ? "S" : "D"))
        case (.mode, .keyword(let k)):
            style.sizeMode = k == "D" ? .model : .screen
            fallthrough
        case (.mode, .enter):
            commands.savePointStyle(style)
            stage = .apply
            return .prompt(Prompt(message: "Use it for", kind: .keyword, options: [PromptOption("D", "Default"), PromptOption("S", "Selected points"), PromptOption("G", "Group"), PromptOption("N", "None")], defaultValue: "N"))
        case (.apply, .keyword("D")):
            commands.setDefaultPointStyle(style.id)
            return .done
        case (.apply, .keyword("S")):
            commands.applyPointStyle(style.id, toPoints: commands.selectedPointIDs)
            return .done
        case (.apply, .keyword("G")):
            stage = .group
            return .prompt(Prompt(message: "Enter the point group name", kind: .text))
        case (.group, .text(let t)):
            if let g = ctx.project.pointGroups.first(where: { $0.name.lowercased() == t.trimmingCharacters(in: .whitespaces).lowercased() }) { commands.setPointStyle(style.id, forGroup: g.id) }
            else { ctx.error("No point group is called \"\(t)\".") }
            return .done
        default:
            return .done
        }
    }
}

/// -POINTLABELSTYLE: makes or changes a point label style from the command line and puts it to use.
final class PointLabelStyleCLICommand: CadCommand {
    static let names = ["-POINTLABELSTYLE"]
    static let title = "Point Label Style (command line)"
    static let help = "Makes or changes a point label style: its name, what it shows (letters: P number, M name, Z elevation, D description, R raw description, N northing, E easting), the text height, the side of the marker, then where to use it"
    private enum Stage { case name, parts, height, position, apply, group }
    private var stage = Stage.name
    private var style = PointLabelStyle(name: "")

    static let letters: [Character: PointLabelStyle.Component.Kind] = ["P": .number, "M": .name, "Z": .elevation, "D": .description, "R": .rawDescription, "N": .northing, "E": .easting]

    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the label style name", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch (stage, input) {
        case (.name, .text(let t)):
            let name = t.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .done }
            style = ctx.project.pointDisplay.labelStyles.first { $0.name.lowercased() == name.lowercased() } ?? PointLabelStyle(name: name)
            stage = .parts
            return .prompt(Prompt(message: "Enter what it shows as letters (P number, M name, Z elevation, D description, R raw, N northing, E easting)", kind: .text))
        case (.parts, .text(let t)):
            let kinds = t.uppercased().compactMap { PointLabelStyleCLICommand.letters[$0] }
            if !kinds.isEmpty { style.components = kinds.map { PointLabelStyle.Component($0) } }
            fallthrough
        case (.parts, .enter):
            stage = .height
            return .prompt(Prompt(message: "Enter the text height in screen points", kind: .real, defaultValue: SheetScale.trimmed(style.textHeight)))
        case (.height, .number(let v)):
            if v > 0 { style.textHeight = v; style.sizeMode = .screen }
            fallthrough
        case (.height, .enter):
            stage = .position
            return .prompt(Prompt(message: "Label goes", kind: .keyword, options: [PromptOption("R", "Right"), PromptOption("L", "Left"), PromptOption("A", "Above"), PromptOption("B", "Below")], defaultValue: "R"))
        case (.position, .keyword(let k)):
            style.position = k == "L" ? .left : (k == "A" ? .above : (k == "B" ? .below : .right))
            fallthrough
        case (.position, .enter):
            style.isVisible = true
            commands.savePointLabelStyle(style)
            stage = .apply
            return .prompt(Prompt(message: "Use it for", kind: .keyword, options: [PromptOption("D", "Default"), PromptOption("S", "Selected points"), PromptOption("G", "Group"), PromptOption("N", "None")], defaultValue: "N"))
        case (.apply, .keyword("D")):
            commands.setDefaultPointLabelStyle(style.id)
            return .done
        case (.apply, .keyword("S")):
            commands.applyPointLabelStyle(style.id, toPoints: commands.selectedPointIDs)
            return .done
        case (.apply, .keyword("G")):
            stage = .group
            return .prompt(Prompt(message: "Enter the point group name", kind: .text))
        case (.group, .text(let t)):
            if let g = ctx.project.pointGroups.first(where: { $0.name.lowercased() == t.trimmingCharacters(in: .whitespaces).lowercased() }) { commands.setPointLabelStyle(style.id, forGroup: g.id) }
            else { ctx.error("No point group is called \"\(t)\".") }
            return .done
        default:
            return .done
        }
    }
}

/// -POINTDESIGN: brings an image file in as a marker design, from the command line.
final class PointDesignCLICommand: CadCommand {
    static let names = ["-POINTDESIGN", "-POINTSYMBOL"]
    static let title = "Import Marker Design (command line)"
    static let help = "Brings an image (PNG, JPEG, TIFF, PDF, SVG) into the drawing as a marker design that point styles can use; the path is typed"
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the image file path", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let t) = input, let url = typedFileURL(t, ctx) else { return .done }
        guard let data = try? Data(contentsOf: url) else { ctx.error("Could not read \(url.lastPathComponent)."); return .done }
        if ctx.document.commands.addPointSymbol(name: url.deletingPathExtension().lastPathComponent, data: data) == nil { ctx.error("\(url.lastPathComponent) is not an image this Mac can draw.") }
        return .done
    }
}

extension AppCommands {
    /// The COGO points selected in the views.
    var selectedPointIDs: Set<UUID> {
        var ids = Set(document.viewState.selectedRefs.compactMap { r -> UUID? in if case .cogoPoint(let id) = r { return id } else { return nil } })
        if case .point(let id)? = document.viewState.selection { ids.insert(id) }
        return ids
    }

    // MARK: Point styles

    /// Adds a point style, or replaces the one with its id.
    func savePointStyle(_ s: PointStyle) {
        document.mutate("Edit Point Style") { p in
            if let i = p.pointDisplay.styles.firstIndex(where: { $0.id == s.id }) { p.pointDisplay.styles[i] = s } else { p.pointDisplay.styles.append(s) }
        }
    }

    func removePointStyle(_ id: UUID) { document.mutate("Delete Point Style") { $0.removePointStyle(id) } }

    func setDefaultPointStyle(_ id: UUID) {
        document.mutate("Default Point Style") { $0.pointDisplay.defaultStyleID = id }
        document.engine.log("Points with no style of their own or their group's now use \(document.project.pointDisplay.style(id: id)?.name ?? "that style").")
    }

    /// Gives points a style of their own (nil = back to their group's or the default).
    func applyPointStyle(_ id: UUID?, toPoints ids: Set<UUID>) {
        guard !ids.isEmpty else { document.engine.log("No points are selected."); return }
        document.mutate("Point Style") { p in for i in p.points.indices where ids.contains(p.points[i].id) { p.points[i].pointStyleID = id } }
        document.engine.log("\(ids.count) point\(ids.count == 1 ? "" : "s") \(id == nil ? "follow their group or the default again" : "now use \(document.project.pointDisplay.style(id: id)?.name ?? "that style")").")
    }

    func setPointStyle(_ id: UUID?, forGroup group: UUID) {
        document.mutate("Point Group Style") { p in if let i = p.pointGroups.firstIndex(where: { $0.id == group }) { p.pointGroups[i].pointStyleID = id } }
    }

    // MARK: Point label styles

    func savePointLabelStyle(_ s: PointLabelStyle) {
        document.mutate("Edit Point Label Style") { p in
            if let i = p.pointDisplay.labelStyles.firstIndex(where: { $0.id == s.id }) { p.pointDisplay.labelStyles[i] = s } else { p.pointDisplay.labelStyles.append(s) }
        }
    }

    func removePointLabelStyle(_ id: UUID) { document.mutate("Delete Point Label Style") { $0.removePointLabelStyle(id) } }

    func setDefaultPointLabelStyle(_ id: UUID) {
        document.mutate("Default Point Label Style") { $0.pointDisplay.defaultLabelStyleID = id }
        document.engine.log("Points with no label style of their own or their group's now use \(document.project.pointDisplay.labelStyle(id: id)?.name ?? "that style").")
    }

    func applyPointLabelStyle(_ id: UUID?, toPoints ids: Set<UUID>) {
        guard !ids.isEmpty else { document.engine.log("No points are selected."); return }
        document.mutate("Point Label Style") { p in for i in p.points.indices where ids.contains(p.points[i].id) { p.points[i].labelStyleID = id } }
        document.engine.log("\(ids.count) point\(ids.count == 1 ? "" : "s") \(id == nil ? "follow their group or the default label again" : "now use the label style \(document.project.pointDisplay.labelStyle(id: id)?.name ?? "")").")
    }

    func setPointLabelStyle(_ id: UUID?, forGroup group: UUID) {
        document.mutate("Point Group Label Style") { p in if let i = p.pointGroups.firstIndex(where: { $0.id == group }) { p.pointGroups[i].labelStyleID = id } }
    }

    // MARK: The user's marker designs

    /// Adds an image to the drawing as a marker design; nil when it is not an image.
    @discardableResult
    func addPointSymbol(name: String, data: Data) -> UUID? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let symbol = PointSymbolImage(name: document.project.uniqueName(name, existing: document.project.pointDisplay.symbols.map(\.name)), data: data)
        document.mutate("Import Marker Design") { $0.pointDisplay.symbols.append(symbol) }
        document.engine.log("Marker design \(symbol.name) added (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))).")
        return symbol.id
    }

    /// Asks for image files and adds each as a marker design; returns the last one added.
    func importPointSymbols() -> UUID? {
        let panel = NSOpenPanel()
        panel.title = "Import Marker Designs"
        panel.message = "Choose images to use as point markers. One-colour artwork on a transparent background can take the point's colour."
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .pdf, .svg, .gif, .bmp, .heic]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return nil }
        var last: UUID?
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let id = addPointSymbol(name: url.deletingPathExtension().lastPathComponent, data: data) { last = id }
            else { document.engine.log("\(url.lastPathComponent) is not an image this Mac can draw.") }
        }
        return last
    }

    func removePointSymbol(_ id: UUID) {
        document.mutate("Delete Marker Design") { $0.removePointSymbol(id) }
        PointMarkerRenderer.forget(id)
    }
}

/// Point styles, label styles and marker designs kept on this Mac, to bring
/// into other drawings (a company's standard symbols).
enum PointStyleLibrary {
    struct Contents: Codable {
        var styles: [PointStyle] = []
        var labelStyles: [PointLabelStyle] = []
        var symbols: [PointSymbolImage] = []
    }

    private static var url: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Civil Studio Desktop", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PointStyles.json")
    }

    static func load() -> Contents {
        guard let url, let data = try? Data(contentsOf: url) else { return Contents() }
        return (try? JSONDecoder().decode(Contents.self, from: data)) ?? Contents()
    }

    private static func write(_ c: Contents) {
        guard ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] == nil, let url, let data = try? JSONEncoder().encode(c) else { return }
        try? data.write(to: url)
    }

    /// Saves a point style, with its design, in place of one of the same name.
    static func save(_ s: PointStyle, display: PointDisplay) {
        var c = load()
        c.styles.removeAll { $0.name == s.name }
        c.styles.append(s)
        if let symbol = display.symbol(id: s.imageID), !c.symbols.contains(where: { $0.id == symbol.id }) { c.symbols.append(symbol) }
        write(c)
    }

    static func save(_ s: PointLabelStyle) {
        var c = load()
        c.labelStyles.removeAll { $0.name == s.name }
        c.labelStyles.append(s)
        write(c)
    }

    static func remove(style name: String) { var c = load(); c.styles.removeAll { $0.name == name }; c.symbols.removeAll { s in !c.styles.contains { $0.imageID == s.id } }; write(c) }
    static func remove(labelStyle name: String) { var c = load(); c.labelStyles.removeAll { $0.name == name }; write(c) }
}

extension AppCommands {
    /// Copies a library point style (and its design) into the drawing; returns the style's id here.
    @discardableResult
    func addPointStyleFromLibrary(_ s: PointStyle, library: PointStyleLibrary.Contents) -> UUID {
        var copy = s
        copy.id = UUID()
        copy.name = document.project.uniqueName(s.name, existing: document.project.pointDisplay.styles.map(\.name))
        document.mutate("Add Point Style") { p in
            if let design = library.symbols.first(where: { $0.id == s.imageID }), p.pointDisplay.symbol(id: design.id) == nil { p.pointDisplay.symbols.append(design) }
            p.pointDisplay.styles.append(copy)
        }
        return copy.id
    }

    @discardableResult
    func addPointLabelStyleFromLibrary(_ s: PointLabelStyle) -> UUID {
        var copy = s
        copy.id = UUID()
        copy.name = document.project.uniqueName(s.name, existing: document.project.pointDisplay.labelStyles.map(\.name))
        document.mutate("Add Point Label Style") { $0.pointDisplay.labelStyles.append(copy) }
        return copy.id
    }
}
