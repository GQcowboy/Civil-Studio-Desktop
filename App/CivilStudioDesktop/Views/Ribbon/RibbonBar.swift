import SwiftUI
import CivilCore

/// A ribbon with the Civil 3D tab/panel structure recovered from `c3d.cuix`:
/// Home (Palettes, Create Ground Data, Create Design, Profile & Section Views),
/// Design (every creation tool), Survey (points, COGO, feature codes), CAD (the
/// AutoCAD Draw, Modify, Layers and Drafting panels), Insert (blocks,
/// references, PDF, import, location), Point Cloud, Modify (civil object
/// editing), Analyze (inquiry, catalogs), Reports (every report), View, Output.
///
/// Panels collapse the way AutoCAD's do: when a tab is wider than the window,
/// panels fold from the right into one large button that opens the panel in a
/// popover, so nothing scrolls out of sight.
struct RibbonBar: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    /// The layout being drawn: the default, or the user's from Customize Ribbon.
    @ObservedObject private var ribbon = RibbonStore.shared
    /// Natural width and order of every panel seen expanded, per tab.
    @State private var metrics: [String: [String: RibbonPanelMetric]] = [:]

    private var visibleTabs: [RibbonTabConfig] { ribbon.config.tabs.filter { !$0.isHidden } }
    private var currentTab: RibbonTabConfig? { visibleTabs.first { $0.id == viewState.ribbonTabID } ?? visibleTabs.first }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(visibleTabs) { tab in
                    let on = tab.id == currentTab?.id
                    Button(tab.title) { viewState.ribbonTabID = tab.id }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(on ? Color(nsColor: .controlBackgroundColor) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .fontWeight(on ? .semibold : .regular)
                        .foregroundStyle(on ? .primary : .secondary)
                }
                if viewState.tool.isLayout {
                    Spacer()
                    Text(viewState.tool.title).font(.caption).foregroundStyle(.secondary)
                    if case .featureLineLayout = viewState.tool {
                        Button("Close (⇧↩)") { commands.finishLayout(close: true) }.controlSize(.small)
                    }
                    Button("Finish (↩)") { commands.finishLayout() }.controlSize(.small)
                    Button("Undo last") { commands.undoLastLayoutStep() }.controlSize(.small)
                    Button("Cancel (Esc)") { commands.cancelLayout() }.controlSize(.small)
                }
                Spacer()
                Button { commands.present(.customizeRibbon) } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help("Customize Ribbon… (CUI): choose the tabs, panels and buttons")
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(nsColor: .windowBackgroundColor))
            .contextMenu { Button("Customize Ribbon…") { commands.present(.customizeRibbon) } }
            GeometryReader { geo in
                let tab = currentTab
                let tabID = tab?.id ?? ""
                let collapsed = collapsedPanels(for: tabID, available: geo.size.width - 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        if viewState.blockEdit != nil { blockEditorPanel }
                        ForEach(tab?.panels ?? []) { panel in panelView(panel) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .coordinateSpace(name: "ribbon")
                    .environment(\.ribbonCollapsedPanels, collapsed)
                    .onPreferenceChange(RibbonPanelMetricKey.self) { seen in
                        var m = metrics[tabID] ?? [:]
                        for (k, v) in seen where m[k] != v { m[k] = v }
                        if m != metrics[tabID] { metrics[tabID] = m }
                    }
                }
                .contextMenu { Button("Customize Ribbon…") { commands.present(.customizeRibbon) } }
            }
            .frame(height: 94)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    /// Panels that fold into a button so the tab fits: from the right, until
    /// the expanded widths plus one button per collapsed panel fit.
    private func collapsedPanels(for tab: String, available: CGFloat) -> Set<String> {
        guard let m = metrics[tab], !m.isEmpty, available > 0 else { return [] }
        let ordered = m.sorted { $0.value.x < $1.value.x }
        var total = ordered.reduce(0) { $0 + $1.value.width }
        var out = Set<String>()
        for p in ordered.reversed() where total > available {
            total -= p.value.width - RibbonLayout.collapsedPanelWidth
            out.insert(p.key)
        }
        return out
    }

    // MARK: Drawing the layout

    /// One column of a panel: a large button on its own, or up to three rows of small items.
    struct Column: Identifiable {
        let id: String
        var items: [RibbonItemConfig]
        var isLarge: Bool
    }

    /// Lays a panel's items out the way the ribbon always has: large buttons
    /// side by side, small buttons and controls stacked three rows to a column.
    static func columns(of p: RibbonPanelConfig) -> [Column] {
        var out: [Column] = []
        var rows = 0
        for item in p.items {
            guard let def = RibbonCatalog.def(item.ref) else { continue }
            if def.kind == .button && item.large { out.append(Column(id: item.id, items: [item], isLarge: true)); rows = 0; continue }
            if let last = out.last, !last.isLarge, !item.columnBreak, rows + def.rows <= 3 {
                out[out.count - 1].items.append(item); rows += def.rows
            } else {
                out.append(Column(id: item.id, items: [item], isLarge: false)); rows = def.rows
            }
        }
        return out
    }

    @ViewBuilder private func panelView(_ p: RibbonPanelConfig) -> some View {
        let cols = RibbonBar.columns(of: p)
        if !cols.isEmpty {
            RibbonPanel(p.title, key: p.id) {
                ForEach(cols) { col in
                    if col.isLarge, let item = col.items.first { itemView(item) }
                    else { VStack(alignment: .leading, spacing: 2) { ForEach(col.items) { itemView($0) } } }
                }
            }
        }
    }

    @ViewBuilder private func itemView(_ item: RibbonItemConfig) -> some View {
        if let def = RibbonCatalog.def(item.ref) {
            if def.kind == .control {
                controlView(def.id)
            } else {
                RibbonButton(itemTitle(def.id, item.title ?? def.title), system: item.symbol ?? def.symbol, large: item.large) { runItem(def.id) }
                    .disabled(!isItemEnabled(def.id))
                    .contextMenu {
                        if itemHasSurfaceMenu(def.id) { surfaceMenuItems; Divider() }
                        Button("Customize Ribbon…") { commands.present(.customizeRibbon) }
                    }
            }
        }
    }

    var hasSurface: Bool { !document.project.surfaces.isEmpty }
    var hasAlignment: Bool { !document.project.alignments.isEmpty }
    var hasPoints: Bool { !document.project.points.isEmpty }
    var hasAssembly: Bool { !document.project.assemblies.isEmpty }
    var hasFeatureLine: Bool { document.project.sites.contains { !$0.featureLines.isEmpty } }
    var hasCloud: Bool { !document.project.pointClouds.isEmpty }
    var hasNetwork: Bool { !document.project.pipeNetworks.isEmpty }

    @ViewBuilder var surfaceMenuItems: some View {
        Button("Create Surface…") { commands.present(.createSurface) }
        Button("Create Surface from Selection…") { commands.present(.createSurface) }.disabled(commands.definitionFromSelection().isEmpty)
        Menu("Add Selection to Surface") {
            ForEach(document.project.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: commands.definitionFromSelection()) } }
            if document.project.surfaces.isEmpty { Text("No surfaces") }
        }.disabled(commands.definitionFromSelection().isEmpty)
        Menu("Rebuild Surface") {
            ForEach(document.project.surfaces.filter(\.isRebuildable)) { s in Button(s.name) { commands.rebuildSurface(s.id) } }
        }
    }

    /// Contextual panel while the Block Editor is open.
    @ViewBuilder private var blockEditorPanel: some View {
        RibbonPanel("Block Editor: \(viewState.blockEdit?.name ?? "")", collapsible: false) {
            RibbonButton("Save Block", system: "checkmark.square", large: true) { commands.run("BSAVE") }
            RibbonButton("Close Editor", system: "xmark.square", large: true) { commands.run("BCLOSE") }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Define Attribute", system: "tag") { commands.run("ATTDEF") }
                RibbonButton("Zoom Extents", system: "arrow.up.left.and.arrow.down.right") { commands.zoomExtents() }
            }
        }
        .background(Color.yellow.opacity(0.18))
    }

    var hasPointSelection: Bool { !viewState.cloudSelection.isEmpty }

    /// Select Points straight into window or polygon mode.
    func runPointSelect(_ keyword: String) {
        commands.run("POINTCLOUDSELECT")
        document.engine.inputText = keyword
        document.engine.submit()
    }

    /// The selected cloud, else every cloud, takes the class filter.
    func cloudFilter(_ f: PointCloudStyle.ClassFilter) {
        let picked = viewState.selectedRefs.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }
        for id in (picked.isEmpty ? document.project.pointClouds.map(\.id) : picked) { commands.setPointCloudClassFilter(id, f) }
    }

}

// MARK: - Panels

enum RibbonLayout {
    /// Width of a collapsed panel: one large button plus the panel padding and divider.
    static let collapsedPanelWidth: CGFloat = 64 + 20 + 1

    /// Symbol shown on a collapsed panel's button.
    static func icon(for title: String) -> String {
        switch title {
        case "Palettes": return "sidebar.left"
        case "Create Ground Data", "Surfaces", "Ground", "Ground Data": return "mountain.2"
        case "Create Design", "Design": return "pencil.and.ruler"
        case "Profile & Section Views", "Profile View": return "chart.xyaxis.line"
        case "Alignments & Profiles": return "point.topleft.down.to.point.bottomright.curvepath"
        case "Corridors": return "road.lanes"
        case "Sites": return "square.dashed"
        case "Pipe Networks": return "pipe.and.drop"
        case "Points": return "smallcircle.filled.circle"
        case "COGO", "Inquiry": return "ruler"
        case "Feature Codes": return "tag"
        case "Draw": return "pencil"
        case "Modify", "Edit Geometry": return "arrow.up.and.down.and.arrow.left.and.right"
        case "Layers": return "square.3.layers.3d.down.right"
        case "Drafting": return "gearshape"
        case "Block": return "square.on.square"
        case "Reference": return "doc.on.doc"
        case "PDF": return "doc.richtext"
        case "Import": return "square.and.arrow.down"
        case "Location", "Background Map": return "mappin.and.ellipse"
        case "Point Cloud": return "aqi.medium"
        case "Display": return "eye"
        case "Crop": return "crop"
        case "Extract": return "line.diagonal"
        case "Edit Elevations": return "tablecells"
        case "Reports": return "doc.text.magnifyingglass"
        case "Volumes and Materials": return "cube.transparent"
        case "Survey": return "scope"
        case "Model Viewports": return "cube"
        case "Navigation": return "hand.raised"
        case "Visibility": return "eye.slash"
        case "Appearance": return "paintpalette"
        case "Export": return "square.and.arrow.up"
        case "Plan Sheets": return "doc.richtext"
        default: return "square.grid.2x2"
        }
    }
}

/// Natural width of a panel and its position in the tab, measured while expanded.
struct RibbonPanelMetric: Equatable {
    var x: CGFloat
    var width: CGFloat
}

struct RibbonPanelMetricKey: PreferenceKey {
    static var defaultValue: [String: RibbonPanelMetric] = [:]
    static func reduce(value: inout [String: RibbonPanelMetric], nextValue: () -> [String: RibbonPanelMetric]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct RibbonCollapsedPanelsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

extension EnvironmentValues {
    /// Titles of the panels the ribbon has folded into buttons.
    var ribbonCollapsedPanels: Set<String> {
        get { self[RibbonCollapsedPanelsKey.self] }
        set { self[RibbonCollapsedPanelsKey.self] = newValue }
    }
}

/// A titled group of ribbon controls. Expanded it lays its content out in a
/// row over the title and reports its width; collapsed (when the tab is too
/// wide for the window) it is one large button that opens the content in a
/// popover.
struct RibbonPanel<Content: View>: View {
    let title: String
    /// What the collapse logic knows the panel by (its layout id; the title for fixed panels).
    let key: String
    var collapsible = true
    @ViewBuilder let content: Content
    @Environment(\.ribbonCollapsedPanels) private var collapsed
    @State private var showPopover = false

    init(_ title: String, key: String? = nil, collapsible: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.key = key ?? title
        self.collapsible = collapsible
        self.content = content()
    }

    var body: some View {
        if collapsible && collapsed.contains(key) {
            VStack(spacing: 2) {
                Button { showPopover.toggle() } label: {
                    VStack(spacing: 3) {
                        Image(systemName: RibbonLayout.icon(for: title)).font(.system(size: 22)).frame(height: 28)
                        Text(title).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(2).frame(width: 64)
                    }.frame(height: 52)
                }
                .buttonStyle(.borderless)
                .help("\(title) (click to open the panel)")
                .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                    VStack(spacing: 4) {
                        HStack(alignment: .top, spacing: 6) { content }
                        Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .padding(12)
                }
                Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(.secondary).frame(height: 12)
            }
            .padding(.horizontal, 10)
            .overlay(alignment: .trailing) { Divider().padding(.vertical, 4) }
        } else {
            VStack(spacing: 2) {
                HStack(alignment: .top, spacing: 6) { content }
                    .frame(minHeight: 52)
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .overlay(alignment: .trailing) { Divider().padding(.vertical, 4) }
            .background(GeometryReader { g in
                Color.clear.preference(key: RibbonPanelMetricKey.self, value: collapsible ? [key: RibbonPanelMetric(x: g.frame(in: .named("ribbon")).minX, width: g.size.width)] : [:])
            })
        }
    }
}

struct RibbonButton: View {
    let title: String
    let system: String
    var large = false
    let action: () -> Void

    init(_ title: String, system: String, large: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.system = system; self.large = large; self.action = action
    }

    var body: some View {
        Button(action: action) {
            if large {
                VStack(spacing: 3) {
                    Image(systemName: system).font(.system(size: 22)).frame(height: 28)
                    Text(title).font(.system(size: 10)).multilineTextAlignment(.center).lineLimit(2).frame(width: 64)
                }.frame(height: 52)
            } else {
                Label(title, systemImage: system).font(.system(size: 11)).labelStyle(.titleAndIcon)
            }
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
