import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CivilCore

/// The parts libraries that come with the app: IFC files in its resources (built by
/// `civilstudio build-catalog` from the sources in the repository's Catalogs folder).
enum CatalogLibraries {
    struct Entry: Identifiable {
        let id: String
        let url: URL
        let library: CatalogLibrary
    }

    /// Read once, in name order. A file that will not read is left out and said why in `problems`.
    static let loaded: (entries: [Entry], problems: [String]) = {
        var entries: [Entry] = [], problems: [String] = []
        for url in (Bundle.main.urls(forResourcesWithExtension: "ifc", subdirectory: nil) ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                let lib = try IFCCatalogReader.read(url: url)
                if !lib.isEmpty { entries.append(Entry(id: url.deletingPathExtension().lastPathComponent, url: url, library: lib)) }
            } catch { problems.append("\(url.lastPathComponent): \(error)") }
        }
        return (entries.sorted { $0.library.name.localizedStandardCompare($1.library.name) == .orderedAscending }, problems)
    }()

    static var bundled: [Entry] { loaded.entries }

    /// The library a typed name means: its name or file name, or the start of either, letter case aside.
    static func find(_ query: String) -> Entry? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        return bundled.first { $0.library.name.lowercased() == q || $0.id.lowercased() == q }
            ?? bundled.first { $0.library.name.lowercased().hasPrefix(q) || $0.id.lowercased().hasPrefix(q) }
            ?? bundled.first { $0.library.name.lowercased().contains(q) }
    }
}

extension AppCommands {
    /// Adds a library's pipe sizes and parts to the drawing's catalogs as one undo step, and says what was added.
    @discardableResult
    func addCatalogLibrary(_ library: CatalogLibrary) -> (pipes: Int, parts: Int) {
        var added = (pipes: 0, parts: 0)
        document.mutate("Add Catalog Library") { added = $0.addCatalog(library) }
        let message = added.pipes + added.parts == 0
            ? "\(library.name) is already in the drawing's catalogs."
            : "Added \(library.name): \(added.pipes) pipe size\(added.pipes == 1 ? "" : "s") to the Pipe Catalog and \(added.parts) part\(added.parts == 1 ? "" : "s") to the Structure Catalog."
        document.engine.log(message)
        return added
    }

    /// Adds the library in an IFC file; a file with no pipe or part types says so.
    @discardableResult
    func addCatalogLibrary(from url: URL) -> Bool {
        do {
            let lib = try IFCCatalogReader.read(url: url)
            guard !lib.isEmpty else { document.engine.log("** \(url.lastPathComponent) has no pipe segment types or part types to add. **"); return false }
            addCatalogLibrary(lib)
            return true
        } catch {
            document.engine.log("** \(url.lastPathComponent) could not be read: \(error) **")
            return false
        }
    }

    /// The drawing's Pipe Catalog and Structure Catalog as an IFC library.
    func catalogAsLibrary() -> CatalogLibrary {
        let p = document.project
        return CatalogLibrary(name: p.name + " catalog", description: "Pipe Catalog and Structure Catalog of \(p.name)", metersPerUnit: p.linearUnit.metersPerUnit, pipes: p.pipeCatalog.types, structures: p.structureCatalog)
    }

    @discardableResult
    func exportCatalog(to url: URL) -> Bool {
        let lib = catalogAsLibrary()
        do {
            try IFCCatalogWriter.write(lib).write(to: url, atomically: true, encoding: .utf8)
            document.engine.log("Wrote \(url.lastPathComponent): \(lib.pipes.count) pipe sizes and \(lib.structures.types.count) parts as an IFC library.")
            return true
        } catch {
            document.engine.log("** \(url.lastPathComponent) could not be written: \(error.localizedDescription) **")
            return false
        }
    }
}

/// The libraries that come with the app, each with what it holds and a button to add it to the drawing.
struct CatalogLibrarySheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: String?

    private func missing(_ lib: CatalogLibrary) -> Int {
        let p = document.project
        return lib.pipes.filter { p.pipeCatalog.type(id: $0.id) == nil }.count + lib.structures.types.filter { p.structureCatalog.type(id: $0.id) == nil }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Catalog Libraries").font(.title3).fontWeight(.semibold)
            Text("Pipe sizes and parts as IFC libraries. Adding one puts its pipe sizes in the Pipe Catalog and its parts in the Structure Catalog, in \(document.project.linearUnit.rawValue).")
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 14) {
                List(selection: $selected) {
                    ForEach(CatalogLibraries.bundled) { e in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.library.name)
                                Text("\(e.library.pipes.count) pipe sizes, \(e.library.structures.types.count) parts").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if missing(e.library) == 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("In the drawing's catalogs") }
                        }
                        .tag(e.id)
                    }
                }
                .frame(width: 300, height: 420)
                if let e = CatalogLibraries.bundled.first(where: { $0.id == selected }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(e.library.name).font(.headline)
                        if !e.library.description.isEmpty { Text(e.library.description).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(contents(e.library), id: \.self) { line in Text(line).font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }
                        HStack {
                            let n = missing(e.library)
                            Button(n == 0 ? "In the Drawing" : "Add to the Drawing") { commands.addCatalogLibrary(e.library) }.disabled(n == 0).keyboardShortcut(.defaultAction)
                            Text(e.url.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 420, height: 420, alignment: .topLeading)
                } else {
                    Text("Choose a library to see what it holds.").foregroundStyle(.secondary).frame(width: 420, height: 420)
                }
            }
            HStack {
                Button("Add from IFC File…") { open() }
                Button("Export the Catalogs as IFC…") { save() }
                Spacer()
                Button("Pipe Catalog") { commands.present(.pipeCatalog) }
                Button("Structure Catalog") { commands.present(.structureCatalog) }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .onAppear { if selected == nil { selected = CatalogLibraries.bundled.first?.id } }
    }

    /// What a library holds, grouped: pipe families with their sizes, then parts by category.
    private func contents(_ lib: CatalogLibrary) -> [String] {
        var out: [String] = []
        var families: [(String, [String])] = []
        for p in lib.pipes {
            let key = p.material.isEmpty ? p.service : p.material
            if let i = families.firstIndex(where: { $0.0 == key }) { families[i].1.append(p.nominalSize) } else { families.append((key, [p.nominalSize])) }
        }
        for (name, sizes) in families { out.append("\(name): " + sizes.joined(separator: ", ")) }
        for c in StructureType.Category.allCases {
            let names = lib.structures.types.filter { $0.category == c }.map(\.name)
            if !names.isEmpty { out.append(""); out.append("\(c.rawValue) (\(names.count))"); out += names.map { "   " + $0 } }
        }
        return out
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ifc") ?? .data]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { for url in panel.urls { commands.addCatalogLibrary(from: url) } }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(document.project.name) catalog.ifc"
        panel.allowedContentTypes = [UTType(filenameExtension: "ifc") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { commands.exportCatalog(to: url) }
    }
}

/// CATALOGLIBRARY: the libraries sheet.
final class CatalogLibraryCommand: CadCommand {
    static let names = ["CATALOGLIBRARY", "CATALOGLIBRARIES", "PARTSLIBRARY", "IFCCATALOG"]
    static let title = "Catalog Libraries"
    static let help = "Opens the IFC parts libraries (PVC, C900 and fire water, gas, conduit, drainage and wastewater structures) to add to the drawing's catalogs"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.catalogLibraries); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// -CATALOGLIBRARY: adds a library by name or from an IFC file, for scripts and agents.
final class CatalogLibraryCLICommand: CadCommand {
    static let names = ["-CATALOGLIBRARY", "-PARTSLIBRARY"]
    static let title = "Add Catalog Library"
    static let help = "Adds an IFC parts library to the drawing's catalogs by name or file path (? lists the libraries that come with the app, * adds them all)"
    func begin(_ ctx: CommandContext) -> CommandStep {
        .prompt(Prompt(message: "Library name or IFC file path (? lists them, * adds all)", kind: .text))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input else { return .done }
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return .done }
        let commands = ctx.document.commands
        if typed == "?" {
            ctx.log("\(CatalogLibraries.bundled.count) libraries:")
            for e in CatalogLibraries.bundled { ctx.log("  \(e.library.name): \(e.library.pipes.count) pipe sizes, \(e.library.structures.types.count) parts  (\(e.id).ifc)") }
            for p in CatalogLibraries.loaded.problems { ctx.error(p) }
            return .done
        }
        if typed == "*" { for e in CatalogLibraries.bundled { commands.addCatalogLibrary(e.library) }; return .done }
        if typed.lowercased().hasSuffix(".ifc") {
            let path = (typed as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : (ctx.document.fileURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).appendingPathComponent(path)
            commands.addCatalogLibrary(from: url)
            return .done
        }
        guard let e = CatalogLibraries.find(typed) else {
            ctx.error("No library is called \"\(typed)\". There are: " + CatalogLibraries.bundled.map(\.library.name).joined(separator: ", ") + ".")
            return .done
        }
        commands.addCatalogLibrary(e.library)
        return .done
    }
}

/// -CATALOGEXPORT: the drawing's catalogs as an IFC library file.
final class CatalogExportCLICommand: CadCommand {
    static let names = ["-CATALOGEXPORT", "-EXPORTCATALOG"]
    static let title = "Export Catalogs as IFC"
    static let help = "Writes the drawing's Pipe Catalog and Structure Catalog as an IFC parts library"
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Enter the IFC file path", kind: .text)) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        guard case .text(let text) = input, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .done }
        let path = (text.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : (ctx.document.fileURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).appendingPathComponent(path)
        ctx.document.commands.exportCatalog(to: url)
        return .done
    }
}
