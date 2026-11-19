import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Customize Ribbon (AutoCAD's CUI): the whole ribbon as four lists. Tabs,
/// the panels of the selected tab, the items of the selected panel, and the
/// catalog of everything that can be placed (every built-in button and
/// control plus every command the command line knows). Everything can be
/// renamed, reordered (drag, or the arrows), moved, hidden, added or removed;
/// duplicates are counted and can be removed in one step. Edits are made on a
/// draft: Apply shows them on the ribbon, Done applies and closes, Cancel
/// drops what was not applied.
struct RibbonCustomizeSheet: View {
    @Environment(\.closeDialog) private var dismiss
    @State private var draft = RibbonStore.shared.config
    @State private var tabID: String?
    @State private var panelID: String?
    @State private var itemID: String?
    @State private var catalogID: String?
    @State private var search = ""
    @State private var unusedOnly = false

    private var tabIndex: Int? { draft.tabs.firstIndex { $0.id == tabID } }
    private var panelIndex: Int? { tabIndex.flatMap { t in draft.tabs[t].panels.firstIndex { $0.id == panelID } } }
    private var itemIndex: Int? {
        guard let t = tabIndex, let p = panelIndex else { return nil }
        return draft.tabs[t].panels[p].items.firstIndex { $0.id == itemID }
    }
    private var panels: [RibbonPanelConfig] { tabIndex.map { draft.tabs[$0].panels } ?? [] }
    private var items: [RibbonItemConfig] {
        guard let t = tabIndex, let p = panelIndex else { return [] }
        return draft.tabs[t].panels[p].items
    }

    var body: some View {
        let counts = draft.useCounts
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Customize Ribbon").font(.headline)
                Spacer()
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 10) {
                tabsColumn.frame(width: 190)
                panelsColumn.frame(width: 205)
                itemsColumn(counts).frame(minWidth: 290, maxWidth: .infinity)
                catalogColumn(counts).frame(width: 290)
            }
            Divider()
            HStack(spacing: 8) {
                Menu("Remove Duplicates") {
                    Button("Keep the first place each button appears (Home keeps its buttons)") { draft.removeDuplicates(keepFirst: true); fixSelection() }
                    Button("Keep the last place each button appears (the specialised tabs keep theirs)") { draft.removeDuplicates(keepFirst: false); fixSelection() }
                }
                .fixedSize().disabled(draft.duplicateCount == 0)
                Button("Reset to Default") { draft = RibbonCatalog.defaultConfig; fixSelection() }.disabled(draft == RibbonCatalog.defaultConfig)
                Button("Import…") { importLayout() }
                Button("Export…") { exportLayout() }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { RibbonStore.shared.apply(draft) }.disabled(draft == RibbonStore.shared.config)
                Button("Done") { RibbonStore.shared.apply(draft); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1100, height: 660)
        .onAppear { fixSelection() }
    }

    private var summary: String {
        let panels = draft.tabs.reduce(0) { $0 + $1.panels.count }
        let items = draft.tabs.reduce(0) { $0 + $1.panels.reduce(0) { $0 + $1.items.count } }
        let d = draft.duplicateCount
        return "\(draft.tabs.count) tabs · \(panels) panels · \(items) items · " + (d == 0 ? "no duplicates" : "\(d) duplicate placement\(d == 1 ? "" : "s")")
    }

    /// Keeps the three selections pointing at things that still exist.
    private func fixSelection() {
        if tabIndex == nil { tabID = draft.tabs.first?.id }
        if panelIndex == nil { panelID = panels.first?.id }
        if itemIndex == nil { itemID = nil }
    }

    private func column<L: View, F: View>(_ title: String, @ViewBuilder list: () -> L, @ViewBuilder footer: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            list().listStyle(.bordered).alternatingRowBackgrounds()
            HStack(spacing: 4) { footer() }.controlSize(.small)
        }
    }

    private func arrows(up: @escaping () -> Void, down: @escaping () -> Void, canUp: Bool, canDown: Bool) -> some View {
        HStack(spacing: 2) {
            Button(action: up) { Image(systemName: "chevron.up") }.disabled(!canUp).help("Move up")
            Button(action: down) { Image(systemName: "chevron.down") }.disabled(!canDown).help("Move down")
        }
    }

    // MARK: Tabs

    private func tabTitle(_ id: String) -> Binding<String> {
        Binding(get: { draft.tabs.first { $0.id == id }?.title ?? "" }, set: { v in if let i = draft.tabs.firstIndex(where: { $0.id == id }) { draft.tabs[i].title = v } })
    }

    private var tabsColumn: some View {
        column("Tabs") {
            List(selection: $tabID) {
                ForEach(draft.tabs) { tab in
                    HStack(spacing: 6) {
                        Button { if let i = draft.tabs.firstIndex(where: { $0.id == tab.id }) { draft.tabs[i].isHidden.toggle() } } label: { Image(systemName: tab.isHidden ? "eye.slash" : "eye").frame(width: 16) }
                            .buttonStyle(.borderless).help(tab.isHidden ? "Hidden: click to show the tab" : "Shown: click to hide the tab")
                        TextField("Tab name", text: tabTitle(tab.id)).textFieldStyle(.plain).foregroundStyle(tab.isHidden ? Color.secondary : Color.primary)
                        Text("\(tab.panels.count)").font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(tab.id)
                }
                .onMove { draft.tabs.move(fromOffsets: $0, toOffset: $1) }
            }
            .onChange(of: tabID) { _, _ in panelID = panels.first?.id; itemID = nil }
        } footer: {
            Button { addTab() } label: { Image(systemName: "plus") }.help("New tab")
            Button { if let t = tabIndex { draft.tabs.remove(at: t); tabID = nil; fixSelection() } } label: { Image(systemName: "minus") }.disabled(tabIndex == nil || draft.tabs.count <= 1).help("Delete the tab and its panels")
            Spacer()
            arrows(up: { if let t = tabIndex { draft.tabs.swapAt(t, t - 1) } }, down: { if let t = tabIndex { draft.tabs.swapAt(t, t + 1) } },
                   canUp: (tabIndex ?? 0) > 0, canDown: tabIndex.map { $0 < draft.tabs.count - 1 } ?? false)
        }
    }

    private func addTab() {
        let tab = RibbonTabConfig(id: UUID().uuidString, title: "New Tab", isHidden: false, panels: [])
        draft.tabs.insert(tab, at: tabIndex.map { $0 + 1 } ?? draft.tabs.count)
        tabID = tab.id
    }

    // MARK: Panels

    private func panelTitle(_ id: String) -> Binding<String> {
        Binding(get: { panels.first { $0.id == id }?.title ?? "" }, set: { v in if let t = tabIndex, let i = draft.tabs[t].panels.firstIndex(where: { $0.id == id }) { draft.tabs[t].panels[i].title = v } })
    }

    private var panelsColumn: some View {
        column("Panels" + (tabIndex.map { " on \(draft.tabs[$0].title)" } ?? "")) {
            List(selection: $panelID) {
                ForEach(panels) { panel in
                    HStack(spacing: 6) {
                        TextField("Panel name", text: panelTitle(panel.id)).textFieldStyle(.plain)
                        Text("\(panel.items.count)").font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(panel.id)
                }
                .onMove { from, to in if let t = tabIndex { draft.tabs[t].panels.move(fromOffsets: from, toOffset: to) } }
            }
            .onChange(of: panelID) { _, _ in itemID = nil }
        } footer: {
            Button { addPanel() } label: { Image(systemName: "plus") }.disabled(tabIndex == nil).help("New panel")
            Button { if let t = tabIndex, let p = panelIndex { draft.tabs[t].panels.remove(at: p); panelID = nil; fixSelection() } } label: { Image(systemName: "minus") }.disabled(panelIndex == nil).help("Delete the panel")
            Menu("Move to") {
                ForEach(draft.tabs.filter { $0.id != tabID }) { tab in Button(tab.title) { movePanel(to: tab.id) } }
            }
            .fixedSize().disabled(panelIndex == nil || draft.tabs.count < 2)
            Spacer()
            arrows(up: { if let t = tabIndex, let p = panelIndex { draft.tabs[t].panels.swapAt(p, p - 1) } }, down: { if let t = tabIndex, let p = panelIndex { draft.tabs[t].panels.swapAt(p, p + 1) } },
                   canUp: (panelIndex ?? 0) > 0, canDown: panelIndex.map { $0 < panels.count - 1 } ?? false)
        }
    }

    private func addPanel() {
        guard let t = tabIndex else { return }
        let panel = RibbonPanelConfig(id: UUID().uuidString, title: "New Panel", items: [])
        draft.tabs[t].panels.insert(panel, at: panelIndex.map { $0 + 1 } ?? draft.tabs[t].panels.count)
        panelID = panel.id
    }

    private func movePanel(to tab: String) {
        guard let t = tabIndex, let p = panelIndex, let dest = draft.tabs.firstIndex(where: { $0.id == tab }) else { return }
        let panel = draft.tabs[t].panels.remove(at: p)
        draft.tabs[dest].panels.append(panel)
        tabID = tab
        panelID = panel.id
    }

    // MARK: Items

    private func itemsColumn(_ counts: [String: Int]) -> some View {
        column("Buttons and controls" + (panelIndex.map { " on \(panels[$0].title)" } ?? "")) {
            VStack(alignment: .leading, spacing: 6) {
                List(selection: $itemID) {
                    ForEach(items) { item in
                        let def = RibbonCatalog.def(item.ref)
                        HStack(spacing: 6) {
                            Image(systemName: item.symbol ?? def?.symbol ?? "questionmark.square").frame(width: 18)
                            Text(item.title ?? def?.title ?? "Missing (\(item.ref))").lineLimit(1)
                            if def?.kind == .control { Text("control").font(.caption2).foregroundStyle(.secondary) }
                            Spacer(minLength: 4)
                            if item.columnBreak, !item.large { Image(systemName: "arrow.turn.down.right").font(.caption2).foregroundStyle(.secondary).help("Starts a new column") }
                            if item.large { Text("Large").font(.caption2).foregroundStyle(.secondary) }
                            if def?.kind == .button, let n = counts[item.ref], n > 1 {
                                Text("×\(n)").font(.caption.weight(.semibold)).foregroundStyle(.orange).help("Also on: " + draft.placements(of: item.ref).joined(separator: ", "))
                            }
                        }
                        .tag(item.id)
                    }
                    .onMove { from, to in if let t = tabIndex, let p = panelIndex { draft.tabs[t].panels[p].items.move(fromOffsets: from, toOffset: to) } }
                }
                inspector(counts)
            }
        } footer: {
            Button { removeItem() } label: { Image(systemName: "minus") }.disabled(itemIndex == nil).help("Remove from this panel")
            Menu("Move to") {
                ForEach(draft.tabs) { tab in
                    Menu(tab.title) { ForEach(tab.panels.filter { $0.id != panelID }) { panel in Button(panel.title) { moveItem(to: panel.id) } } }
                }
            }
            .fixedSize().disabled(itemIndex == nil)
            Spacer()
            arrows(up: { if let t = tabIndex, let p = panelIndex, let i = itemIndex { draft.tabs[t].panels[p].items.swapAt(i, i - 1) } },
                   down: { if let t = tabIndex, let p = panelIndex, let i = itemIndex { draft.tabs[t].panels[p].items.swapAt(i, i + 1) } },
                   canUp: (itemIndex ?? 0) > 0, canDown: itemIndex.map { $0 < items.count - 1 } ?? false)
        }
    }

    /// Edits one field of the selected item.
    private func itemField<T>(_ get: @escaping (RibbonItemConfig) -> T, _ set: @escaping (inout RibbonItemConfig, T) -> Void, default d: T) -> Binding<T> {
        Binding(get: { itemIndex.map { get(items[$0]) } ?? d },
                set: { v in if let t = tabIndex, let p = panelIndex, let i = itemIndex { set(&draft.tabs[t].panels[p].items[i], v) } })
    }

    @ViewBuilder private func inspector(_ counts: [String: Int]) -> some View {
        if let i = itemIndex {
            let item = items[i]
            let def = RibbonCatalog.def(item.ref)
            VStack(alignment: .leading, spacing: 5) {
                if def?.kind == .button {
                    HStack {
                        Text("Label").frame(width: 50, alignment: .leading)
                        TextField(def?.title ?? "", text: itemField({ $0.title ?? "" }, { $0.title = $1.isEmpty ? nil : $1 }, default: ""))
                    }
                    HStack {
                        Text("Symbol").frame(width: 50, alignment: .leading)
                        TextField(def?.symbol ?? "", text: itemField({ $0.symbol ?? "" }, { $0.symbol = $1.isEmpty ? nil : $1 }, default: "")).help("An SF Symbols name, such as pencil.and.ruler")
                    }
                    Toggle("Large button", isOn: itemField({ $0.large }, { $0.large = $1 }, default: false))
                }
                if !item.large { Toggle("Start a new column here", isOn: itemField({ $0.columnBreak }, { $0.columnBreak = $1 }, default: false)) }
                let places = draft.placements(of: item.ref)
                if places.count > 1 { Text("Also on: " + places.joined(separator: ", ")).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                Text(item.ref).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .controlSize(.small)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        } else {
            Text("Select a button to rename it, change its symbol or size, or see where else it appears. Small items stack three to a column.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func removeItem() {
        guard let t = tabIndex, let p = panelIndex, let i = itemIndex else { return }
        draft.tabs[t].panels[p].items.remove(at: i)
        itemID = draft.tabs[t].panels[p].items.indices.contains(i) ? draft.tabs[t].panels[p].items[i].id : draft.tabs[t].panels[p].items.last?.id
    }

    private func moveItem(to panel: String) {
        guard let t = tabIndex, let p = panelIndex, let i = itemIndex else { return }
        let item = draft.tabs[t].panels[p].items.remove(at: i)
        for dt in draft.tabs.indices { if let dp = draft.tabs[dt].panels.firstIndex(where: { $0.id == panel }) { draft.tabs[dt].panels[dp].items.append(item) } }
        itemID = nil
    }

    // MARK: Catalog

    private func catalogColumn(_ counts: [String: Int]) -> some View {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = RibbonCatalog.all.filter { d in
            (q.isEmpty || d.title.lowercased().contains(q) || d.id.lowercased().contains(q)) && (!unusedOnly || (counts[d.id] ?? 0) == 0)
        }
        return column("All commands and controls (\(shown.count))") {
            VStack(spacing: 4) {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).controlSize(.small)
                List(selection: $catalogID) {
                    ForEach(shown) { d in
                        HStack(spacing: 6) {
                            Image(systemName: d.symbol).frame(width: 18)
                            Text(d.title).lineLimit(1)
                            Spacer(minLength: 4)
                            let n = counts[d.id] ?? 0
                            Text(n == 0 ? "unused" : "×\(n)").font(.caption).foregroundStyle(n > 1 && d.kind == .button ? Color.orange : Color.secondary)
                        }
                        .tag(d.id)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { add(d) }
                        .help(d.id + ((counts[d.id] ?? 0) > 0 ? " — on: " + draft.placements(of: d.id).joined(separator: ", ") : ""))
                    }
                }
            }
        } footer: {
            Button { if let d = RibbonCatalog.def(catalogID ?? "") { add(d) } } label: { Label("Add to Panel", systemImage: "arrow.left") }
                .disabled(panelIndex == nil || catalogID == nil).help("Add to the selected panel (or double-click)")
            Spacer()
            Toggle("Unused only", isOn: $unusedOnly).toggleStyle(.checkbox)
        }
    }

    private func add(_ d: RibbonItemDef) {
        guard let t = tabIndex, let p = panelIndex else { return }
        let item = RibbonItemConfig(id: UUID().uuidString, ref: d.id, large: false, title: nil, symbol: nil, columnBreak: false)
        draft.tabs[t].panels[p].items.insert(item, at: itemIndex.map { $0 + 1 } ?? draft.tabs[t].panels[p].items.count)
        itemID = item.id
    }

    // MARK: Files

    private func exportLayout() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Civil Studio Ribbon.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(draft).write(to: url)
    }

    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(RibbonConfig.self, from: data), !c.tabs.isEmpty else { return }
        draft = c
        tabID = nil; panelID = nil; itemID = nil
        fixSelection()
    }
}
