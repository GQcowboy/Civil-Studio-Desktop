import SwiftUI
import AppKit
import CivilCore

// The Point Cloud Classes palette (Trimble RealWorks' classification layers,
// ReCap's regions): a floating panel that stays over the drawing and can be
// dragged anywhere, so points can be selected in the plan or 3D view while it
// is open. It sets density, colour mode and point size, shows or hides each
// class, creates the drawing's own classes and adds the selected points to a
// class. It never takes the keyboard from the views unless a text field is
// clicked, so Delete, Escape and the command line keep working.

final class PointCloudClassesPanelController {
    private var panel: NSPanel?
    /// The drawing's own window (see `FloatingPanelController.register`).
    weak var hostWindow: NSWindow?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(document: ProjectDocument) {
        if let p = panel, p.isVisible { p.orderFront(nil); return }
        let parent = hostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.filter { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 350, height: 640), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            p.title = "Point Cloud Classes"
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentViewController = NSHostingController(rootView: PointCloudClassesView(document: document, viewState: document.viewState, commands: document.commands))
            p.setContentSize(NSSize(width: 350, height: 640))
            return p
        }()
        panel = p
        if let w = parent {
            // Top right of the drawing window, clear of the ribbon; the user drags it from there.
            let f = w.frame
            let h = min(p.frame.height, max(360, f.height - 220))
            p.setFrame(NSRect(x: f.maxX - p.frame.width - 28, y: f.maxY - 190 - h, width: p.frame.width, height: h), display: false)
            if p.parent == nil { w.addChildWindow(p, ordered: .above) }
        }
        p.orderFront(nil)
    }

    func close() { panel?.close() }
}

struct PointCloudClassesView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    /// The cloud the panel edits; nil = every cloud.
    @State private var cloudID: UUID?
    @State private var newClassName = ""
    @State private var renaming: Int?
    @State private var renameText = ""
    @State private var showRegions = false
    /// Off: only the classes in use (found in the file, made by the user, or given points); on: every standard class too.
    @State private var showAllClasses = false

    private var p: Project { document.project }
    private var targets: [PointCloud] {
        if let id = cloudID, let c = p.pointCloud(id: id) { return [c] }
        return p.pointClouds
    }
    private var lead: PointCloud? { targets.first }
    private var targetIDs: [UUID] { targets.map(\.id) }
    private var hasSelection: Bool { !viewState.cloudSelection.isEmpty }

    static let colorChoices: [(Int, String)] = [(1, "Red"), (30, "Orange"), (2, "Yellow"), (3, "Green"), (94, "Dark Green"), (4, "Cyan"), (5, "Blue"), (140, "Light Blue"), (6, "Magenta"), (200, "Purple"), (32, "Brown"), (8, "Gray"), (9, "Light Gray"), (7, "Black / White")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if p.pointClouds.isEmpty {
                Text("No point clouds in the drawing.").foregroundStyle(.secondary)
                Button("Attach Point Cloud…") { commands.attachPointCloud() }
                Spacer()
            } else if let c = lead {
                cloudPicker
                display(c)
                classes(c)
                selection
                regions
            }
        }
        .padding(12)
        .frame(minWidth: 330, idealWidth: 350, maxWidth: .infinity, minHeight: 420, idealHeight: 640, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Cloud

    private var cloudPicker: some View {
        Picker("Cloud", selection: $cloudID) {
            if p.pointClouds.count > 1 { Text("All point clouds (\(p.pointClouds.count))").tag(UUID?.none) }
            ForEach(p.pointClouds) { c in Text(c.name).tag(UUID?.some(c.id)) }
        }
        .onAppear { if p.pointClouds.count == 1 { cloudID = p.pointClouds[0].id } }
    }

    private func setStyle(_ action: String, _ change: @escaping (inout PointCloudStyle) -> Void) {
        commands.setPointCloudStyles(targetIDs, action: action, change)
    }

    // MARK: Display

    private func display(_ c: PointCloud) -> some View {
        let s = c.style
        return GroupBox("Display") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Colour by", selection: Binding(get: { s.colorMode }, set: { v in setStyle("Point Cloud Colour") { $0.colorMode = v } })) {
                    ForEach(PointCloudStyle.ColorMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                HStack {
                    Text("Density").frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { s.density }, set: { v in setStyle("Point Cloud Density") { $0.density = max(0.01, min(1, v)) } }), in: 0.05...1)
                    Text("\(Int((s.density * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Text("Point size").frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { s.pointSize }, set: { v in setStyle("Point Cloud Point Size") { $0.pointSize = v.rounded() } }), in: 1...8, step: 1)
                    Text("\(Int(s.pointSize)) px").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Text("Density is this cloud's share of the \(PointCloudSettings.budget / 1_000_000) M-point budget per frame.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(4)
        }
    }

    // MARK: Classes

    private func classes(_ c: PointCloud) -> some View {
        let inFile = document.pointClouds.loaded(c)?.sampleClasses ?? []
        let regionClasses = Set(targets.flatMap { $0.classRegions.filter(\.isUsable).map(\.toClass) })
        let userCodes = Set(p.pointCloudClasses.map(\.code))
        let inUse = inFile.union(regionClasses).union(userCodes)
        // The drawing's own classes first, then the rest by code; unused standard classes only on request.
        let all = p.pointCloudClassCodes(for: c, extra: inFile)
        let listed = (showAllClasses || inUse.isEmpty) ? all : all.filter { inUse.contains($0) || c.style.classificationColors[$0] != nil }
        let codes = listed.filter { userCodes.contains($0) } + listed.filter { !userCodes.contains($0) }
        return GroupBox("Classes") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Show").foregroundStyle(.secondary)
                    Button("All") { filter(.all) }
                    Button("Ground") { filter(.ground) }
                    Button("Non-ground") { filter(.nonGround) }
                    Spacer()
                    Toggle("All classes", isOn: $showAllClasses).toggleStyle(.checkbox).help("List every standard class, not only the ones this cloud uses")
                }
                .controlSize(.small)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(codes, id: \.self) { code in
                            row(code, c, live: inUse.contains(code))
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(minHeight: 120, idealHeight: 230, maxHeight: .infinity)
                Divider()
                HStack(spacing: 6) {
                    TextField("New class name", text: $newClassName).textFieldStyle(.roundedBorder).onSubmit { addClass(withSelection: false) }
                    Button("Add") { addClass(withSelection: false) }
                    Button { addClass(withSelection: true) } label: { Label("From Selection", systemImage: "plus.circle") }
                        .disabled(!hasSelection)
                        .help("Create the class and add the selected points to it")
                }
                .controlSize(.small)
            }
            .padding(4)
        }
        .frame(maxHeight: .infinity)
    }

    private func filter(_ f: PointCloudStyle.ClassFilter) { for id in targetIDs { commands.setPointCloudClassFilter(id, f) } }

    private func addClass(withSelection: Bool) {
        guard let def = commands.addPointCloudClass(name: newClassName) else { return }
        newClassName = ""
        if withSelection { commands.classifyCloudSelection(toClass: def.code) }
    }

    @ViewBuilder private func row(_ code: Int, _ c: PointCloud, live: Bool) -> some View {
        let visible = !c.style.hiddenClasses.contains(code)
        let user = p.pointCloudClass(code: code)
        HStack(spacing: 6) {
            Button {
                if NSEvent.modifierFlags.contains(.option) { commands.showOnlyPointCloudClass(code, clouds: targetIDs) }
                else { commands.setPointCloudClass(code, visible: !visible, clouds: targetIDs) }
            } label: { Image(systemName: visible ? "eye" : "eye.slash").frame(width: 18) }
                .buttonStyle(.borderless)
                .foregroundStyle(visible ? Color.primary : Color.secondary)
                .help("Show or hide this class (⌥-click shows only this class)")
            Menu {
                ForEach(PointCloudClassesView.colorChoices, id: \.0) { choice in
                    Button(choice.1) { commands.setPointCloudClassColor(code, color: choice.0, clouds: targetIDs) }
                }
            } label: {
                // A drawn image: menu labels on macOS keep images and text, not shapes.
                Image(nsImage: PointCloudClassesView.swatch(ThemeStore.shared.canvas.aci(p.pointCloudClassColor(code, on: c))))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Class colour (shown when colouring by classification)")
            Text("\(code)").monospacedDigit().foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
            if renaming == code {
                TextField("Name", text: $renameText).textFieldStyle(.roundedBorder).controlSize(.small).onSubmit { commitRename(code) }
            } else {
                Text(p.pointCloudClassName(code))
                    .fontWeight(user != nil ? .semibold : .regular)
                    .foregroundStyle(live && visible ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { commands.classifyCloudSelection(toClass: code) } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .disabled(!hasSelection)
                .help("Add the selected points to \(p.pointCloudClassName(code))")
        }
        .frame(height: 20)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Show Only This Class") { commands.showOnlyPointCloudClass(code, clouds: targetIDs) }
            Button("Add Selected Points") { commands.classifyCloudSelection(toClass: code) }.disabled(!hasSelection)
            if user != nil {
                Divider()
                Button("Rename…") { renameText = p.pointCloudClassName(code); renaming = code }
                Button("Delete Class", role: .destructive) { commands.removePointCloudClass(code: code) }
            }
        }
    }

    /// A round colour chip for the class colour menu.
    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 13, height: 13), flipped: false) { r in
            color.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            NSColor.gray.withAlphaComponent(0.6).setStroke(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).stroke()
            return true
        }
    }

    private func commitRename(_ code: Int) {
        if var d = p.pointCloudClass(code: code), !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
            d.name = renameText.trimmingCharacters(in: .whitespaces)
            commands.updatePointCloudClass(d)
        }
        renaming = nil
    }

    // MARK: Selection

    private func startSelect(_ keyword: String) {
        commands.run("POINTCLOUDSELECT")
        document.engine.inputText = keyword
        document.engine.submit()
        // Hand the keyboard back to the drawing so Delete, Return and Escape reach it.
        FloatingPanelController.focusDrawing()
    }

    private var selection: some View {
        GroupBox("Selected Points") {
            VStack(alignment: .leading, spacing: 6) {
                Text(hasSelection ? (viewState.cloudSelectionSummary.isEmpty ? "\(viewState.cloudSelection.pieces.count) shape(s) selected." : viewState.cloudSelectionSummary)
                                  : "Nothing selected. Drag a window or draw a polygon in the plan or 3D view, then add the points to a class with its ⊕ button.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button { startSelect("W") } label: { Label("Window", systemImage: "rectangle.dashed") }
                    Button { startSelect("P") } label: { Label("Polygon", systemImage: "pentagon") }
                    Spacer()
                    Button("Clear") { commands.run("POINTCLOUDDESELECT") }.disabled(!hasSelection)
                    Button(role: .destructive) { commands.run("POINTCLOUDDELETEPOINTS") } label: { Image(systemName: "trash") }.disabled(!hasSelection).help("Delete the selected points")
                }
                .controlSize(.small)
            }
            .padding(4)
        }
    }

    // MARK: Regions

    private var regions: some View {
        let all = targets.flatMap { c in c.classRegions.map { (c, $0) } }
        return DisclosureGroup(isExpanded: $showRegions) {
            if all.isEmpty { Text("No regions yet. A region is made each time points are added to a class.").font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(all, id: \.1.id) { c, r in
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(get: { r.isEnabled }, set: { v in var n = r; n.isEnabled = v; commands.updatePointCloudClassRegion(c.id, n) })).labelsHidden().controlSize(.small)
                            Circle().fill(Color(nsColor: ThemeStore.shared.canvas.aci(p.pointCloudClassColor(r.toClass, on: c)))).frame(width: 10, height: 10)
                            Text(p.pointCloudClassName(r.toClass)).lineLimit(1)
                            Text(r.volume != nil ? "selection" : "\(r.vertices.count)-corner polygon").font(.caption).foregroundStyle(.secondary)
                            if targets.count > 1 { Text(c.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 4)
                            Button { commands.removePointCloudClassRegion(c.id, r.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove the region; its points go back to their file class")
                        }
                        .frame(height: 20)
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(maxHeight: 110)
        } label: { Text("Regions (\(all.count))") }
    }
}

// MARK: - Commands behind the panel

extension AppCommands {
    func showPointCloudClassesPanel() { cloudClassesPanel.show(document: document) }

    /// Changes the style of several clouds as one undo step.
    func setPointCloudStyles(_ ids: [UUID], action: String, _ change: (inout PointCloudStyle) -> Void) {
        document.mutate(action) { p in for id in ids { if let i = p.pointCloudIndex(id) { change(&p.pointClouds[i].style) } } }
    }

    @discardableResult
    func addPointCloudClass(name: String, color: Int? = nil) -> PointCloudClassDefinition? {
        var made: PointCloudClassDefinition?
        document.mutate("New Point Cloud Class") { p in made = p.addPointCloudClass(name: name, color: color) }
        if let m = made { document.engine.log("Point cloud class \(m.code) \"\(m.name)\" created.") } else { document.engine.log("All user class codes (64–255) are in use.") }
        return made
    }

    func updatePointCloudClass(_ def: PointCloudClassDefinition) {
        document.mutate("Edit Point Cloud Class") { p in
            guard let i = p.pointCloudClasses.firstIndex(where: { $0.code == def.code }) else { return }
            p.pointCloudClasses[i] = def
            for c in p.pointClouds.indices { for r in p.pointClouds[c].classRegions.indices where p.pointClouds[c].classRegions[r].toClass == def.code { p.pointClouds[c].classRegions[r].name = def.name } }
        }
    }

    func removePointCloudClass(code: Int) {
        let name = document.project.pointCloudClassName(code)
        document.mutate("Delete Point Cloud Class") { p in p.removePointCloudClass(code: code) }
        document.engine.log("Point cloud class \(code) \"\(name)\" deleted; its points show their file classes again.")
    }

    func setPointCloudClass(_ code: Int, visible: Bool, clouds: [UUID]) {
        setPointCloudStyles(clouds, action: "Point Cloud Filter") { if visible { $0.hiddenClasses.remove(code) } else { $0.hiddenClasses.insert(code) } }
        document.engine.log("\(document.project.pointCloudClassName(code)) (\(code)) \(visible ? "shown" : "hidden").")
    }

    func showOnlyPointCloudClass(_ code: Int, clouds: [UUID]) {
        setPointCloudStyles(clouds, action: "Point Cloud Filter") { $0.hiddenClasses = Set((0..<256).filter { $0 != code }) }
        document.engine.log("Showing only \(document.project.pointCloudClassName(code)) (\(code)).")
    }

    /// A user class's colour belongs to the drawing; a standard class's to each cloud's style.
    func setPointCloudClassColor(_ code: Int, color: Int, clouds: [UUID]) {
        document.mutate("Point Cloud Class Colour") { p in
            if let i = p.pointCloudClasses.firstIndex(where: { $0.code == code }) {
                p.pointCloudClasses[i].color = color
                for c in p.pointClouds.indices { p.pointClouds[c].style.classificationColors[code] = nil }
            } else {
                for id in clouds { if let c = p.pointCloudIndex(id) { p.pointClouds[c].style.classificationColors[code] = color } }
            }
        }
    }
}
