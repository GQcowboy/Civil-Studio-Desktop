import SwiftUI

// The ribbon as data: a catalog of everything that can be placed (buttons and
// controls, each with one identity), and a layout of tabs, panels and items
// that the ribbon draws from. The layout the app ships with is
// `RibbonCatalog.defaultConfig`; the Customize Ribbon sheet edits a copy and
// `RibbonStore` keeps the user's version in the preferences.

/// Something the ribbon can show: a command button or a control.
struct RibbonItemDef: Identifiable, Hashable {
    enum Kind { case button, control }
    let id: String
    let title: String
    let symbol: String
    let kind: Kind
    /// Rows a control takes in a three-row column (buttons take one, or the whole column when large).
    var rows = 1
}

/// One item placed on a panel.
struct RibbonItemConfig: Codable, Identifiable, Equatable {
    var id: String
    /// The catalog item.
    var ref: String
    /// A large button on its own, instead of a small one stacked three to a column.
    var large: Bool
    /// The user's label and SF Symbol, when they differ from the catalog's.
    var title: String?
    var symbol: String?
    /// Starts a new column of small items.
    var columnBreak: Bool
}

struct RibbonPanelConfig: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var items: [RibbonItemConfig]
}

struct RibbonTabConfig: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var isHidden: Bool
    var panels: [RibbonPanelConfig]
}

struct RibbonConfig: Codable, Equatable {
    var tabs: [RibbonTabConfig]

    /// Where an item is placed, as "Tab ▸ Panel" for each placement.
    func placements(of ref: String) -> [String] {
        var out: [String] = []
        for t in tabs { for p in t.panels where p.items.contains(where: { $0.ref == ref }) { out.append("\(t.title) ▸ \(p.title)") } }
        return out
    }

    /// How many times each item is placed.
    var useCounts: [String: Int] {
        var n: [String: Int] = [:]
        for t in tabs { for p in t.panels { for i in p.items { n[i.ref, default: 0] += 1 } } }
        return n
    }

    /// Placements beyond the first of each button (controls are left out: a
    /// second checkbox is rarely a mistake, and the tab-switch buttons are not commands).
    var duplicateCount: Int {
        useCounts.reduce(0) { $0 + (RibbonCatalog.def($1.key)?.kind == .button && $1.value > 1 ? $1.value - 1 : 0) }
    }

    /// Keeps one placement of every button, the first or the last in tab
    /// order, and drops panels left empty.
    mutating func removeDuplicates(keepFirst: Bool) {
        var seen = Set<String>()
        func visit(_ t: Int, _ p: Int) {
            var kept: [RibbonItemConfig] = []
            let items = keepFirst ? tabs[t].panels[p].items : tabs[t].panels[p].items.reversed()
            for item in items {
                if RibbonCatalog.def(item.ref)?.kind == .button, !seen.insert(item.ref).inserted { continue }
                kept.append(item)
            }
            tabs[t].panels[p].items = keepFirst ? kept : kept.reversed()
        }
        let tabOrder = keepFirst ? Array(tabs.indices) : Array(tabs.indices.reversed())
        for t in tabOrder {
            let panelOrder = keepFirst ? Array(tabs[t].panels.indices) : Array(tabs[t].panels.indices.reversed())
            for p in panelOrder { visit(t, p) }
            tabs[t].panels.removeAll { $0.items.isEmpty }
        }
    }
}

extension RibbonConfig {
    /// Places items that joined the default layout after this layout was saved, each where the default has
    /// it: in the panel of the same id, after the nearest item that precedes it in the default and is still
    /// there (else at the end). An item already placed anywhere is left alone, and one whose panel and tab
    /// are both gone is skipped (it stays in the Customize Ribbon catalog). Returns what was added.
    @discardableResult
    mutating func addNewItems(_ refs: [String], from defaults: RibbonConfig) -> [String] {
        var added: [String] = []
        for ref in refs where placements(of: ref).isEmpty {
            guard let dt = defaults.tabs.first(where: { $0.panels.contains { $0.items.contains { $0.ref == ref } } }),
                  let dp = dt.panels.first(where: { $0.items.contains { $0.ref == ref } }),
                  let di = dp.items.firstIndex(where: { $0.ref == ref }) else { continue }
            // The panel of the same id, in the tab of the same id first; else a new panel on that tab.
            let tabOrder = tabs.indices.sorted { a, _ in tabs[a].id == dt.id }
            var where_: (t: Int, p: Int)?
            for t in tabOrder { if let p = tabs[t].panels.firstIndex(where: { $0.id == dp.id }) { where_ = (t, p); break } }
            if where_ == nil, let t = tabs.firstIndex(where: { $0.id == dt.id }) {
                tabs[t].panels.append(RibbonPanelConfig(id: dp.id, title: dp.title, items: []))
                where_ = (t, tabs[t].panels.count - 1)
            }
            guard let (t, p) = where_ else { continue }
            var item = dp.items[di]
            if tabs[t].panels[p].items.contains(where: { $0.id == item.id }) { item.id = "\(dp.id)/+\(ref)" }
            var at = tabs[t].panels[p].items.count
            for before in dp.items[..<di].reversed() {
                if let i = tabs[t].panels[p].items.lastIndex(where: { $0.ref == before.ref }) { at = i + 1; break }
            }
            tabs[t].panels[p].items.insert(item, at: at)
            added.append(ref)
        }
        return added
    }
}

enum RibbonCatalog {
    /// The default layout's version: raised each time items join it, with those items listed in `additions`
    /// so that a saved layout made before then receives them once (and keeps them out if they are then removed).
    static let layoutVersion = 6
    static let additions: [Int: [String]] = [
        2: ["cmd.TITLEBLOCK", "ctl.output.add-to-sheet"],
        3: ["cmd.POINTDISPLAY"],
        4: ["cmd.POINTCLOUDEXTRACT", "cmd.FLOORFLATNESS"],
        5: ["app.exportDWG"],
        6: ["cmd.AGENTCONNECTOR"],
    ]

    static let byID: [String: RibbonItemDef] = Dictionary((builtInButtons + builtInControls).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// The catalog item for a reference: a built-in, or any command by name ("cmd.NAME").
    static func def(_ ref: String) -> RibbonItemDef? {
        if let d = byID[ref] { return d }
        if ref.hasPrefix("cmd."), let t = CommandEngine.commandType(named: String(ref.dropFirst(4))) {
            return RibbonItemDef(id: ref, title: t.title, symbol: "terminal", kind: .button)
        }
        return nil
    }

    /// Everything that can be placed: the built-in buttons and controls, then
    /// every other command the command line knows.
    static let all: [RibbonItemDef] = {
        let builtIn = builtInButtons + builtInControls
        let covered = Set(builtIn.map(\.id))
        let extra: [RibbonItemDef] = CommandEngine.commandTypes.compactMap { t in
            guard let name = t.names.first, !t.names.contains(where: { covered.contains("cmd.\($0)") }) else { return nil }
            return RibbonItemDef(id: "cmd.\(name)", title: t.title, symbol: "terminal", kind: .button)
        }
        return (builtIn + extra).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }()
}

/// The ribbon layout in use, kept in the preferences once it differs from the default.
final class RibbonStore: ObservableObject {
    static let shared = RibbonStore()
    static let key = "ribbonConfig.v1"
    /// The `RibbonCatalog.layoutVersion` the saved layout has been brought up to (1 when absent).
    static let versionKey = "ribbonConfig.layoutVersion"

    @Published private(set) var config: RibbonConfig
    /// False while a headless capture sets a layout, so captures never touch the user's ribbon.
    var persists = true
    /// Titles of the items a saved layout received at launch because they joined the default layout since.
    private(set) var addedAtLaunch: [String] = []

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: RibbonStore.key), var c = try? JSONDecoder().decode(RibbonConfig.self, from: data), !c.tabs.isEmpty {
            // A layout saved before items joined the default one gets them now, where the default has them.
            let saved = d.object(forKey: RibbonStore.versionKey) as? Int ?? 1
            var added: [String] = []
            for v in RibbonCatalog.additions.keys.sorted() where v > saved {
                added += c.addNewItems(RibbonCatalog.additions[v] ?? [], from: RibbonCatalog.defaultConfig)
            }
            config = c
            addedAtLaunch = added.compactMap { RibbonCatalog.def($0)?.title }
            // A headless capture shows the result but leaves the preferences as they are.
            let headless = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] != nil || ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT"] != nil
            if saved < RibbonCatalog.layoutVersion, !headless {
                if !added.isEmpty, let out = try? JSONEncoder().encode(c) { d.set(out, forKey: RibbonStore.key) }
                d.set(RibbonCatalog.layoutVersion, forKey: RibbonStore.versionKey)
            }
        } else {
            config = RibbonCatalog.defaultConfig
        }
    }

    var isCustomized: Bool { config != RibbonCatalog.defaultConfig }

    func apply(_ c: RibbonConfig) {
        config = c
        guard persists else { return }
        if c == RibbonCatalog.defaultConfig {
            UserDefaults.standard.removeObject(forKey: RibbonStore.key)
            UserDefaults.standard.removeObject(forKey: RibbonStore.versionKey)
        } else if let data = try? JSONEncoder().encode(c) {
            UserDefaults.standard.set(data, forKey: RibbonStore.key)
            UserDefaults.standard.set(RibbonCatalog.layoutVersion, forKey: RibbonStore.versionKey)
        }
    }

    func reset() { apply(RibbonCatalog.defaultConfig) }
}
