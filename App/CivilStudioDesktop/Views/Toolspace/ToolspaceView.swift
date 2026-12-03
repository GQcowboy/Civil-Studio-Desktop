import SwiftUI
import CivilCore

/// The Prospector tab of Toolspace: the drawing's object collections in the
/// same order Civil 3D shows them (`AeccDbTreeNode` hierarchy).
struct ToolspaceView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $viewState.toolspaceTab) {
                Text("Prospector").tag(0)
                Text("Settings").tag(1)
            }.pickerStyle(.segmented).padding(6)
            if viewState.toolspaceTab == 0 { prospector } else { settings }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var p: Project { document.project }

    /// Surfaces and Pipe Networks open when a headless capture asks (CIVILSTUDIO_SNAPSHOT_EXPAND), shut otherwise.
    @State private var surfacesOpen = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_EXPAND"] != nil
    @State private var networksOpen = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_EXPAND"] != nil
    @State private var pointGroupsOpen = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_EXPAND"] != nil
    @State private var hardscapesOpen = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_EXPAND"] != nil
    /// Superlines open when a capture asks for them by name (CIVILSTUDIO_SNAPSHOT_EXPAND=superlines); each site under them starts open.
    @State private var superlinesOpen = ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_EXPAND"]?.lowercased().contains("superlines") ?? false
    @State private var superlineSitesShut: Set<UUID> = []

    /// How many points a list shows, by what it is under (a point group, or Points itself): 500 until more are asked for.
    @State private var pointRowLimits: [UUID: Int] = [:]
    private static let allPointsRows = UUID()
    private struct PointRowID: Hashable { let list: UUID, point: UUID }

    /// Survey points as rows, under Points or under a point group. The same point is the same selection
    /// wherever it is listed, so selecting it under a group selects it in the drawing and under Points too.
    @ViewBuilder private func pointRows(_ points: [CogoPoint], under list: UUID) -> some View {
        let limit = pointRowLimits[list] ?? 500
        if points.isEmpty { Text("No points").foregroundStyle(.secondary).font(.caption) }
        ForEach(points.prefix(limit), id: \.id) { pt in
            Label("\(pt.number)  \(pt.rawDescription)", systemImage: "circle.dotted").tag(Selection.point(pt.id))
                .id(PointRowID(list: list, point: pt.id))
        }
        if points.count > limit {
            let more = min(2000, points.count - limit)
            Button("… \(points.count - limit) more. Show \(more == points.count - limit ? "them" : "\(more) more")") { pointRowLimits[list] = limit + more }
                .buttonStyle(.link).font(.caption)
        }
    }

    /// A row with the eye that switches its object off and on (kept in the drawing, not drawn or picked).
    /// The surfaces the hardscapes list: finish surface, finish grade, subgrade.
    private var pavingSurfaces: [UUID] { p.hardscapes.flatMap { h in h.listedLevels.map { h.surfaceID($0) } } }

    private func eyeRow<L: View>(_ id: UUID, _ what: String, @ViewBuilder label: () -> L) -> some View {
        let off = p.isOff(id)
        return HStack(spacing: 4) {
            label().opacity(off ? 0.45 : 1)
            Spacer(minLength: 4)
            Button { commands.setHidden([id], !off, what: what) } label: { Image(systemName: off ? "eye.slash" : "eye") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).opacity(off ? 0.9 : 0.55)
                .help(off ? "Show \(what)" : "Hide \(what): it stays in the drawing, but is not drawn or picked")
                .accessibilityLabel(off ? "Show \(what)" : "Hide \(what)")
        }
    }

    /// A collection's heading with one eye for everything in it: all off when any is on, all on when none is.
    private func eyeHeading(_ title: String, systemImage: String, ids: [UUID], what: String) -> some View {
        let anyOn = ids.contains { !p.isOff($0) }
        return HStack(spacing: 4) {
            Label(title, systemImage: systemImage)
            Spacer(minLength: 4)
            if !ids.isEmpty {
                Button { commands.setHidden(ids, anyOn, what: ids.count == 1 ? "1 \(what)" : "\(ids.count) \(what)s") } label: { Image(systemName: anyOn ? "eye" : "eye.slash") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).opacity(anyOn ? 0.55 : 0.9)
                    .help(anyOn ? "Hide every \(what)" : "Show every \(what)")
                    .accessibilityLabel(anyOn ? "Hide every \(what)" : "Show every \(what)")
            }
        }
    }

    private var prospector: some View {
        // Rows select as files do in the Finder: a click takes one, ⌘ adds or drops one, shift takes the run.
        List(selection: Binding(get: { viewState.listSelection }, set: { viewState.listSelection = $0 })) {
            Section(p.name) {
                DisclosureGroup {
                    pointRows(p.points, under: Self.allPointsRows)
                } label: {
                    Label("Points (\(p.points.count))", systemImage: "circle.grid.3x3")
                        .contextMenu {
                            Button("Create Point") { commands.run("CREATEPOINT") }
                            Button("Create Point: Bearing/Distance") { commands.run("POINTBYBEARING") }
                            Button("Create Points from Objects") { commands.run("POINTSFROMENTITIES") }
                            Button("Import Points…") { commands.importPoints() }
                            Divider()
                            Button("Create Point Group…") { commands.present(.createPointGroup) }
                            Button("Description Keys…") { commands.present(.descriptionKeys) }
                            Button("Apply Description Keys") { commands.run("APPLYDESCKEYS") }
                        }
                }

                DisclosureGroup(isExpanded: $pointGroupsOpen) {
                    ForEach(p.pointGroups) { g in
                        // A folder: open, it lists the group's points, which select as the ones under Points do.
                        let open = viewState.openPointGroups.contains(g.id)
                        DisclosureGroup(isExpanded: Binding(get: { viewState.openPointGroups.contains(g.id) }, set: { o in
                            if o { viewState.openPointGroups.insert(g.id) } else { viewState.openPointGroups.remove(g.id) }
                        })) {
                            // Only an open group's points are looked for.
                            if open { pointRows(document.pointMembers(in: g), under: g.id) }
                        } label: {
                            eyeRow(g.id, "Point group \(g.name)") { Label("\(g.name) (\(document.pointCount(in: g)))", systemImage: open ? "folder.fill" : "folder") }.tag(Selection.pointGroup(g.id))
                                .contextMenu {
                                    Button(open ? "Close Folder" : "Show its Points") {
                                        if open { viewState.openPointGroups.remove(g.id) } else { viewState.openPointGroups.insert(g.id) }
                                    }
                                    Button("Select its Points") { commands.selectPoints(of: g) }
                                    Divider()
                                    Button(p.isOff(g.id) ? "Show Points" : "Hide Points") { commands.setHidden([g.id], !p.isOff(g.id), what: "Point group \(g.name)") }
                                    Button("Show Only These Points") { commands.showOnlyPoints(of: g) }.disabled(g.includeAll)
                                    Divider()
                                    Button("Create Surface from Group…") { viewState.selection = .pointGroup(g.id); commands.present(.createSurface) }
                                    Menu("Add to Surface") {
                                        ForEach(p.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: [.pointGroup(g.id)]) } }
                                        if p.surfaces.isEmpty { Text("No surfaces") }
                                    }
                                    Button("Delete", role: .destructive) { commands.delete(.pointGroup(g.id)) }
                                }
                        }
                    }
                } label: { eyeHeading("Point Groups", systemImage: "folder.badge.gearshape", ids: p.pointGroups.map(\.id), what: "point group") }

                DisclosureGroup(isExpanded: $surfacesOpen) {
                    if p.surfaces.isEmpty && document.derivedSurfaces.isEmpty { Text("No surfaces").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.surfaces) { s in
                        eyeRow(s.id, "Surface \(s.name)") { Label(s.name, systemImage: "mountain.2") }.tag(Selection.surface(s.id))
                            .contextMenu {
                                Button(p.isOff(s.id) ? "Show" : "Hide") { commands.setHidden([s.id], !p.isOff(s.id), what: "Surface \(s.name)") }
                                Button("Surface Properties…") { commands.present(.surfaceProperties(s.id)) }
                                Button("Rebuild") { commands.rebuildSurface(s.id) }.disabled(!s.isRebuildable)
                                Button("Add Selection to Surface") { commands.addToSurface(s.id, items: commands.definitionFromSelection()) }.disabled(commands.definitionFromSelection().isEmpty)
                                Button("Delete", role: .destructive) { commands.delete(.surface(s.id)) }
                            }
                    }
                    ForEach(document.derivedSurfaces) { s in
                        if pavingSurfaces.contains(s.id) {
                            // A hardscape's finish surface, finish grade or subgrade: switched off by its eye like any surface.
                            eyeRow(s.id, "Surface \(s.name)") {
                                // Cut in the middle when the panel is narrow, so the level at the end still reads.
                                Label { Text(s.name).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "mountain.2") }.foregroundStyle(.secondary).help(s.name)
                            }.tag(Selection.surface(s.id))
                                .contextMenu {
                                    Button(p.isOff(s.id) ? "Show" : "Hide") { commands.setHidden([s.id], !p.isOff(s.id), what: "Surface \(s.name)") }
                                    Button("Extract as static surface") { commands.extractSurface(s) }
                                }
                        } else {
                            Label(s.name, systemImage: "mountain.2").foregroundStyle(.secondary).tag(Selection.surface(s.id))
                                .contextMenu { Button("Extract as static surface") { commands.extractSurface(s) } }
                        }
                    }
                } label: { eyeHeading("Surfaces", systemImage: "square.3.layers.3d", ids: p.surfaces.map(\.id) + pavingSurfaces, what: "surface") }

                DisclosureGroup {
                    ForEach(Alignment.Kind.allCases, id: \.self) { kind in
                        let items = p.alignments.filter { $0.kind == kind }
                        if !items.isEmpty || kind == .centerline {
                            DisclosureGroup {
                                ForEach(items) { a in alignmentNode(a) }
                            } label: { Label("\(kind.rawValue) Alignments", systemImage: "folder") }
                        }
                    }
                } label: { eyeHeading("Alignments", systemImage: "point.topleft.down.to.point.bottomright.curvepath", ids: p.alignments.map(\.id), what: "alignment") }

                DisclosureGroup {
                    if p.sites.isEmpty { Text("No sites").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.sites) { s in siteNode(s) }
                } label: { Label("Sites", systemImage: "map") }

                superlinesNode

                DisclosureGroup {
                    if p.corridors.isEmpty { Text("No corridors").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.corridors) { c in
                        eyeRow(c.id, "Corridor \(c.name)") { Label(c.name, systemImage: "road.lanes") }.tag(Selection.corridor(c.id))
                            .contextMenu {
                                Button(p.isOff(c.id) ? "Show" : "Hide") { commands.setHidden([c.id], !p.isOff(c.id), what: "Corridor \(c.name)") }
                                Button("Compute Materials…") { commands.present(.corridorVolumes(c.id)) }
                                Button("Delete", role: .destructive) { commands.delete(.corridor(c.id)) }
                            }
                    }
                } label: { eyeHeading("Corridors", systemImage: "road.lanes", ids: p.corridors.map(\.id), what: "corridor") }

                DisclosureGroup {
                    if p.assemblies.isEmpty { Text("No assemblies").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.assemblies) { a in
                        Label(a.name, systemImage: "square.split.diagonal").tag(Selection.assembly(a.id))
                            .contextMenu { Button("Delete", role: .destructive) { commands.delete(.assembly(a.id)) } }
                    }
                } label: { Label("Assemblies", systemImage: "square.split.diagonal") }

                DisclosureGroup(isExpanded: $networksOpen) {
                    if p.pipeNetworks.isEmpty { Text("No pipe networks").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.pipeNetworks) { n in networkNode(n) }
                } label: { eyeHeading("Pipe Networks", systemImage: "pipe.and.drop", ids: p.pipeNetworks.map(\.id), what: "pipe network") }

                DisclosureGroup(isExpanded: $hardscapesOpen) {
                    if p.hardscapes.isEmpty { Text("No hardscapes").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.hardscapes) { h in
                        eyeRow(h.id, "Hardscape \(h.name)") {
                            Label { Text(h.name) + Text("  \(h.section.surface?.material.label ?? "")").foregroundColor(.secondary).font(.caption) } icon: { Image(systemName: "square.stack.3d.up") }
                        }
                        .tag(Selection.hardscape(h.id))
                        .contextMenu {
                            Button("Edit…") { commands.present(.hardscape(HardscapeDraft(id: h.id))) }
                            Button(p.isOff(h.id) ? "Show" : "Hide") { commands.setHidden([h.id], !p.isOff(h.id), what: "Hardscape \(h.name)") }
                            Button("Create Surfaces…") { commands.present(.hardscapeSurfaces(h.id)) }
                            Button("Quantities…") { commands.present(.hardscapeReport(h.id)) }
                            if h.section.isConcrete { Button("Formwork…") { commands.present(.formwork(h.id)) } }
                            Button("Delete", role: .destructive) { commands.deleteHardscape(h.id) }
                        }
                    }
                } label: { eyeHeading("Hardscapes", systemImage: "square.stack.3d.up", ids: p.hardscapes.map(\.id), what: "hardscape") }

                placeholder("Pressure Networks", "Pressure networks")

                DisclosureGroup {
                    if p.namedBlocks.isEmpty { Text("No blocks — BLOCK makes one from selected objects").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.namedBlocks) { b in
                        eyeRow(b.id, "Block \(b.name)") { Label("\(b.name)  (\(p.insertCount(of: b.id)))", systemImage: "square.on.square.dashed") }.tag(Selection.block(b.id))
                            .contextMenu {
                                Button(p.isOff(b.id) ? "Show" : "Hide") { commands.setHidden([b.id], !p.isOff(b.id), what: "Block \(b.name)") }
                                Button("Insert…") { InsertCommand.lastBlockName = b.name; commands.present(.insertBlock) }
                                Button("Edit Block") { commands.beginBlockEdit(b.id) }
                                Button("Attribute Manager…") { commands.present(.blockAttributes(b.id)) }
                                Button("Write Block…") { commands.writeBlock(blockID: b.id) }
                                Divider()
                                Button("Delete", role: .destructive) { commands.delete(.block(b.id)) }.disabled(p.insertCount(of: b.id) > 0)
                            }
                    }
                } label: {
                    eyeHeading("Blocks (\(p.namedBlocks.count))", systemImage: "square.on.square.dashed", ids: p.namedBlocks.map(\.id), what: "block")
                        .contextMenu {
                            Button("Create Block") { commands.run("BLOCK") }
                            Button("Insert Block…") { commands.present(.insertBlock) }
                            Button("Insert Drawing as Block…") { commands.importBlockFromFile() }
                            Button("Define Attribute") { commands.run("ATTDEF") }
                            Divider()
                            Button("Purge Unused") { commands.run("PURGE") }
                        }
                }

                DisclosureGroup {
                    if p.xrefs.isEmpty { Text("No external references — Attach… links another drawing").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.xrefs) { x in
                        let r = document.xrefs.resolved(x)
                        eyeRow(x.id, "Reference \(x.name)") {
                            Label {
                                Text(x.name + (x.kind == .overlay ? "  (overlay)" : ""))
                            } icon: {
                                Image(systemName: r.status.isLoaded ? "doc.on.doc" : (x.isUnloaded ? "pause.circle" : "exclamationmark.triangle")).foregroundStyle(r.status.isLoaded ? Color.primary : (x.isUnloaded ? Color.secondary : Color.red))
                            }
                        }
                        .tag(Selection.xref(x.id))
                        .contextMenu {
                            Button(p.isOff(x.id) ? "Show" : "Hide") { commands.setHidden([x.id], !p.isOff(x.id), what: "Reference \(x.name)") }
                            Button("Reload") { commands.reloadXref(x.id) }
                            Button(x.isUnloaded ? "Load" : "Unload") { commands.setXrefUnloaded(x.id, !x.isUnloaded) }
                            Button("Open") { commands.openXref(x.id) }
                            Button("Clip…") { viewState.selectedRefs = [.xref(x.id)]; commands.run("XCLIP") }
                            Menu("Bind") {
                                Button("Bind") { commands.bindXref(x.id, asInsert: false) }
                                Button("Insert") { commands.bindXref(x.id, asInsert: true) }
                            }
                            Divider()
                            Button("Detach", role: .destructive) { commands.detachXref(x.id) }
                        }
                    }
                } label: {
                    eyeHeading("External References (\(p.xrefs.count))", systemImage: "doc.on.doc", ids: p.xrefs.map(\.id), what: "reference")
                        .contextMenu {
                            Button("Attach…") { commands.attachXref(kind: .attach) }
                            Button("Overlay…") { commands.attachXref(kind: .overlay) }
                            Button("External References…") { commands.present(.xrefManager) }
                            Button("Reload All") { commands.reloadXref(nil) }
                        }
                }

                DisclosureGroup {
                    if p.pdfUnderlays.isEmpty { Text("No PDF sheets — Place PDF… fits a plan sheet by two points").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.pdfUnderlays) { u in
                        eyeRow(u.id, "PDF \(u.name)") { Label(u.name, systemImage: "doc.richtext") }.tag(Selection.pdfUnderlay(u.id))
                            .contextMenu {
                                Button("Re-place…") { if let url = u.fileURL(hostURL: document.fileURL) { commands.present(.placePdf(url, u.id)) } }
                                Button(u.isOn ? "Hide" : "Show") { commands.setHidden([u.id], u.isOn, what: "PDF \(u.name)") }
                                Menu("Draw Order") {
                                    Button("Bring to Front") { commands.drawOrder([.pdf(u.id)], .front) }
                                    Button("Send to Back") { commands.drawOrder([.pdf(u.id)], .back) }
                                }
                                Button("Zoom to") { viewState.selection = .pdfUnderlay(u.id); commands.zoomExtents() }
                                Divider()
                                Button("Delete", role: .destructive) { commands.delete(.pdfUnderlay(u.id)) }
                            }
                    }
                } label: {
                    eyeHeading("PDF Underlays (\(p.pdfUnderlays.count))", systemImage: "doc.richtext", ids: p.pdfUnderlays.map(\.id), what: "PDF")
                        .contextMenu { Button("Place PDF…") { commands.attachPdf() } }
                }

                DisclosureGroup {
                    if p.pointClouds.isEmpty { Text("No point clouds — Attach Point Cloud… indexes a LAS/LAZ file").foregroundStyle(.secondary).font(.caption) }
                    // The drawing's crop boxes: each crops every cloud. A click selects one (its grips and its
                    // Properties show); its eye switches it off and on.
                    if !p.pointClouds.isEmpty {
                        DisclosureGroup {
                            Button { commands.present(.pointCloudCrops) } label: { Label("Manage Crops…", systemImage: "checklist").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                                .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                                .help("Every crop in one place: switch each off and on, invert it, remove it, or uncrop")
                            ForEach(p.cropBoxes) { crop in
                                HStack(spacing: 4) {
                                    Button { commands.pickCropBox(crop.id) } label: {
                                        Label(crop.name + (crop.inverted ? "  (inverted)" : ""), systemImage: "cube.transparent").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain).opacity(crop.isEnabled ? 1 : 0.45)
                                        .fontWeight(viewState.activeCropBox == crop.id ? .semibold : .regular)
                                    Button { commands.setCropBoxEnabled(crop.id, !crop.isEnabled) } label: { Image(systemName: crop.isEnabled ? "eye" : "eye.slash") }
                                        .buttonStyle(.borderless).foregroundStyle(.secondary).opacity(crop.isEnabled ? 0.55 : 0.9)
                                        .help(crop.isEnabled ? "Switch \(crop.name) off: it stays in the drawing and crops nothing" : "Switch \(crop.name) on")
                                }
                                .contextMenu {
                                    Button("Select") { commands.pickCropBox(crop.id) }
                                    Button(crop.isEnabled ? "Switch Off" : "Switch On") { commands.setCropBoxEnabled(crop.id, !crop.isEnabled) }
                                    Button("Delete", role: .destructive) { commands.pickCropBox(crop.id); commands.deleteCropBox() }
                                }
                            }
                            // Boundaries (POINTCLOUDCROP): they crop every cloud too. Not objects to select; the eye switches one off.
                            ForEach(p.cropBoundaries) { crop in
                                HStack(spacing: 4) {
                                    Label(crop.name + (crop.inverted ? "  (inverted)" : ""), systemImage: "skew").frame(maxWidth: .infinity, alignment: .leading).opacity(crop.isEnabled ? 1 : 0.45)
                                    Button { var n = crop; n.isEnabled.toggle(); commands.updatePointCloudCrop(crop.id, n) } label: { Image(systemName: crop.isEnabled ? "eye" : "eye.slash") }
                                        .buttonStyle(.borderless).foregroundStyle(.secondary).opacity(crop.isEnabled ? 0.55 : 0.9)
                                        .help(crop.isEnabled ? "Switch this boundary off: it stays in the drawing and crops nothing" : "Switch this boundary on")
                                }
                                .contextMenu {
                                    Button(crop.isEnabled ? "Switch Off" : "Switch On") { var n = crop; n.isEnabled.toggle(); commands.updatePointCloudCrop(crop.id, n) }
                                    Button(crop.inverted ? "Keep the Inside" : "Invert") { var n = crop; n.inverted.toggle(); commands.updatePointCloudCrop(crop.id, n) }
                                    Button("Delete", role: .destructive) { commands.removePointCloudCrop(crop.id, crop.id) }
                                }
                            }
                        } label: {
                            Label("Crops (\(p.drawingCrops.count))", systemImage: "cube.transparent")
                                .contextMenu {
                                    Button("Manage Crops…") { commands.present(.pointCloudCrops) }
                                    Button("Crop Box") { commands.run("POINTCLOUDCROPBOX") }
                                    Button("Crop…") { commands.run("POINTCLOUDCROP") }
                                    Button("Uncrop") { commands.run("POINTCLOUDUNCROP") }
                                }
                        }
                    }
                    ForEach(p.pointClouds) { c in
                        eyeRow(c.id, "Point cloud \(c.name)") { Label(c.name + (c.isUnloaded ? "  (unloaded)" : ""), systemImage: "aqi.medium") }.tag(Selection.pointCloud(c.id))
                            .contextMenu {
                                Button(p.isOff(c.id) ? "Show" : "Hide") { commands.setHidden([c.id], !p.isOff(c.id), what: "Point cloud \(c.name)") }
                                Button("Style…") { commands.present(.pointCloudStyle(c.id)) }

                                Menu("Show") {
                                    ForEach(PointCloudStyle.ClassFilter.allCases.filter { $0 != .custom }, id: \.self) { f in
                                        Button(f.rawValue + (c.style.classFilter == f ? "  ✓" : "")) { commands.setPointCloudClassFilter(c.id, f) }
                                    }
                                }
                                Button("Classify Region…") { viewState.selectedRefs = [.pointCloud(c.id)]; commands.run("POINTCLOUDCLASSIFY") }
                                Button("Quick Profile…") { commands.run("CREATEQUICKPROFILE") }
                                Menu("Draw Order") {
                                    Button("Bring to Front") { commands.drawOrder([.pointCloud(c.id)], .front) }
                                    Button("Send to Back") { commands.drawOrder([.pointCloud(c.id)], .back) }
                                }
                                Button("Create Surface…") { commands.present(.createSurfaceFromPointCloud(c.id)) }
                                Button("Crop Box") { viewState.selectedRefs = [.pointCloud(c.id)]; commands.run("POINTCLOUDCROPBOX") }
                                Button("Register by Points") { viewState.selectedRefs = [.pointCloud(c.id)]; commands.run("POINTCLOUDREGISTER") }
                                Button("Fit to Another Cloud…") { commands.present(.fitPointClouds(c.id)) }.disabled(document.project.pointClouds.count < 2)
                                Button("Auto Classify…") { commands.present(.autoClassifyPointCloud(c.id)) }
                                Button("Classify Ground from a Surface…") { commands.present(.classifyPointCloud(c.id)) }
                                Button("Export…") { commands.present(.exportPointCloud(c.id)) }
                                Button(c.isUnloaded ? "Reload" : "Unload") { commands.setPointCloudUnloaded(c.id, !c.isUnloaded) }
                                Button("Zoom to") { viewState.selection = .pointCloud(c.id); commands.zoomExtents() }
                                Divider()
                                Button("Detach", role: .destructive) { commands.detachPointCloud(c.id) }
                            }
                    }
                } label: {
                    eyeHeading("Point Clouds (\(p.pointClouds.count))", systemImage: "aqi.medium", ids: p.pointClouds.map(\.id), what: "point cloud")
                        .contextMenu {
                            Button("Attach Point Cloud…") { commands.attachPointCloud() }
                            Button("Point Cloud Manager…") { commands.present(.pointCloudManager) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: Selection.self) { items in
            // The rows the menu is for: the selected ones when the click was on one of them, else that row.
            let points = items.filter { if case .point = $0 { return true } else { return false } }
            if !points.isEmpty, points.count == items.count {
                Button(points.count == 1 ? "Create Point Group from this Point…" : "Create Point Group from \(points.count) Points…") {
                    viewState.listSelection = items; commands.present(.createPointGroup)
                }
                Menu(points.count == 1 ? "Add to Point Group" : "Add \(points.count) Points to Point Group") {
                    ForEach(commands.pointGroupsToAddTo) { g in Button(g.name) { viewState.listSelection = items; commands.addSelectedPoints(toGroup: g.id) } }
                    if commands.pointGroupsToAddTo.isEmpty { Text("No point groups yet") }
                }
                // Only the groups that hold one of them by number: that is what taking a point out undoes.
                let ids = Set(points.compactMap { s -> UUID? in if case .point(let id) = s { return id } else { return nil } })
                let holding = commands.pointGroupsToRemoveFrom(p.points.filter { ids.contains($0.id) }.map(\.number))
                if !holding.isEmpty {
                    Menu(points.count == 1 ? "Remove from Point Group" : "Remove \(points.count) Points from Point Group") {
                        ForEach(holding) { g in Button(g.name) { viewState.listSelection = items; commands.removeSelectedPoints(fromGroup: g.id) } }
                    }
                }
                Divider()
            }
            if !items.isEmpty {
                Button("Zoom to") { viewState.listSelection = items; commands.zoomExtents() }
                Button(items.count == 1 ? "Delete" : "Delete \(items.count) Objects", role: .destructive) { commands.delete(Array(items)) }
            }
        }
    }

    @ViewBuilder private func alignmentNode(_ a: Alignment) -> some View {
        DisclosureGroup {
            DisclosureGroup {
                if a.profiles.isEmpty { Text("No profiles").foregroundStyle(.secondary).font(.caption) }
                ForEach(a.profiles) { prof in
                    Label(prof.name, systemImage: prof.kind == .surface ? "waveform.path.ecg" : "chart.line.uptrend.xyaxis")
                        .tag(Selection.profile(alignment: a.id, profile: prof.id))
                }
            } label: { Label("Profiles", systemImage: "folder") }
            DisclosureGroup {
                if a.sampleLineGroups.isEmpty { Text("No sample line groups").foregroundStyle(.secondary).font(.caption) }
                ForEach(a.sampleLineGroups) { g in
                    Label(g.name, systemImage: "rectangle.split.3x1").tag(Selection.sampleLineGroup(alignment: a.id, group: g.id))
                }
            } label: { Label("Sample Line Groups", systemImage: "folder") }
        } label: {
            eyeRow(a.id, "Alignment \(a.name)") { Label(a.name, systemImage: "point.topleft.down.to.point.bottomright.curvepath") }.tag(Selection.alignment(a.id))
                .contextMenu {
                    Button(p.isOff(a.id) ? "Show" : "Hide") { commands.setHidden([a.id], !p.isOff(a.id), what: "Alignment \(a.name)") }
                    Button("Alignment Properties…") { commands.present(.alignmentProperties(a.id)) }
                    Button("Create Surface Profile…") { viewState.selection = .alignment(a.id); commands.present(.createSurfaceProfile) }
                    Button("Profile Creation Tools…") { viewState.selection = .alignment(a.id); commands.present(.createLayoutProfile) }
                    Button("Create Corridor…") { viewState.selection = .alignment(a.id); commands.present(.createCorridor) }
                    Button("Delete", role: .destructive) { commands.delete(.alignment(a.id)) }
                }
        }
    }

    /// Superlines, site by site. Every superline has an eye, each site has one for all of its superlines,
    /// and the heading has one for the lot.
    @ViewBuilder private var superlinesNode: some View {
        let sites = p.sites.filter { !$0.featureLines.isEmpty }
        DisclosureGroup(isExpanded: $superlinesOpen) {
            if sites.isEmpty { Text("No superlines").foregroundStyle(.secondary).font(.caption) }
            ForEach(sites) { s in
                DisclosureGroup(isExpanded: Binding(get: { !superlineSitesShut.contains(s.id) }, set: { open in if open { superlineSitesShut.remove(s.id) } else { superlineSitesShut.insert(s.id) } })) {
                    ForEach(s.featureLines) { fl in superlineRow(fl, in: s) }
                } label: {
                    eyeHeading("\(s.name) (\(s.featureLines.count))", systemImage: "map", ids: s.featureLines.map(\.id), what: "superline")
                        .contextMenu {
                            let ids = s.featureLines.map(\.id), anyOn = ids.contains { !p.isOff($0) }
                            Button(anyOn ? "Hide Superlines of \(s.name)" : "Show Superlines of \(s.name)") { commands.setHidden(ids, anyOn, what: "Superlines of \(s.name)") }
                            Button("Create Superline…") { viewState.selection = .site(s.id); commands.present(.createFeatureLine) }
                            Button("Create Superlines from Objects…") { viewState.selection = .site(s.id); commands.present(.superlinesFromObjects) }
                        }
                }
            }
        } label: {
            eyeHeading("Superlines (\(sites.reduce(0) { $0 + $1.featureLines.count }))", systemImage: "scribble", ids: sites.flatMap { $0.featureLines.map(\.id) }, what: "superline")
        }
    }

    @ViewBuilder private func superlineRow(_ fl: FeatureLine, in s: Site) -> some View {
        eyeRow(fl.id, "Superline \(fl.name)") { Label(fl.name, systemImage: "scribble") }.tag(Selection.featureLine(site: s.id, line: fl.id))
            .contextMenu {
                Button(p.isOff(fl.id) ? "Show" : "Hide") { commands.setHidden([fl.id], !p.isOff(fl.id), what: "Superline \(fl.name)") }
                Button("Elevation Editor…") { viewState.selection = .featureLine(site: s.id, line: fl.id); commands.present(.elevationEditor(site: s.id, line: fl.id)) }
                Button("Create Surface with this Breakline…") { viewState.selection = .featureLine(site: s.id, line: fl.id); commands.present(.createSurface) }
                Menu("Add to Surface as Breakline") {
                    ForEach(p.surfaces) { surf in Button(surf.name) { commands.addToSurface(surf.id, items: [.breakline(site: s.id, line: fl.id)]) } }
                    if p.surfaces.isEmpty { Text("No surfaces") }
                }
                Button("Zoom to") { viewState.selection = .featureLine(site: s.id, line: fl.id); commands.zoomExtents() }
                Button("Delete", role: .destructive) { commands.delete(.featureLine(site: s.id, line: fl.id)) }
            }
    }

    @ViewBuilder private func siteNode(_ s: Site) -> some View {
        DisclosureGroup {
            DisclosureGroup {
                if s.parcels.isEmpty { Text("No parcels").foregroundStyle(.secondary).font(.caption) }
                ForEach(s.parcels) { pc in
                    Label("\(pc.name) (\(String(format: "%.1f", pc.area)))", systemImage: "square.dashed").tag(Selection.parcel(site: s.id, parcel: pc.id))
                        .contextMenu { Button("Report…") { commands.present(.parcelReport(pc.id)) } }
                }
            } label: { Label("Parcels (\(s.parcels.count))", systemImage: "folder") }
            DisclosureGroup {
                if s.gradingGroups.isEmpty { Text("No grading groups").foregroundStyle(.secondary).font(.caption) }
                ForEach(s.gradingGroups) { g in
                    Label("\(g.name) (\(g.gradings.count))", systemImage: "triangle.lefthalf.filled").tag(Selection.gradingGroup(site: s.id, group: g.id))
                }
            } label: { Label("Grading Groups (\(s.gradingGroups.count))", systemImage: "folder") }
        } label: {
            Label(s.name, systemImage: "map").tag(Selection.site(s.id))
                .contextMenu {
                    Button("Create Parcel…") { viewState.selection = .site(s.id); commands.present(.createParcel) }
                    Button("Create Superline…") { viewState.selection = .site(s.id); commands.present(.createFeatureLine) }
                    Button("Create Superlines from Objects…") { viewState.selection = .site(s.id); commands.present(.superlinesFromObjects) }
                    Button("Delete", role: .destructive) { commands.delete(.site(s.id)) }
                }
        }
    }

    @ViewBuilder private func networkNode(_ n: PipeNetwork) -> some View {
        DisclosureGroup {
            DisclosureGroup {
                ForEach(n.runs) { r in
                    Label("\(r.name) — \(p.pipeCatalog.type(id: r.pipeTypeID)?.name ?? "?")", systemImage: "line.diagonal").tag(Selection.pipe(network: n.id, pipe: r.id))
                }
            } label: { Label("Pipe Runs (\(n.runs.count))", systemImage: "folder") }
            DisclosureGroup {
                ForEach(n.structures) { s in
                    Label("\(s.name) — \(p.structureCatalog.type(id: s.structureTypeID)?.name ?? "?")", systemImage: "circle.circle").tag(Selection.structure(network: n.id, structure: s.id))
                }
            } label: { Label("Structures (\(n.structures.count))", systemImage: "folder") }
        } label: {
            eyeRow(n.id, "Pipe network \(n.name)") { Label(n.name, systemImage: "pipe.and.drop") }.tag(Selection.pipeNetwork(n.id))
                .contextMenu {
                    Button(p.isOff(n.id) ? "Show" : "Hide") { commands.setHidden([n.id], !p.isOff(n.id), what: "Pipe network \(n.name)") }
                    Button("Draw Pipe Run") { commands.currentNetworkID = n.id; commands.run("PIPERUN") }
                    Button("Place Structure") { commands.currentNetworkID = n.id; commands.run("STRUCTURE") }
                    Button("Trench Template…") { commands.present(.trenchTemplate(n.id)) }
                    Button("Trench Materials…") { commands.present(.trenchMaterials(n.id)) }
                    Button("Takeoff Report…") { commands.present(.takeoff) }
                    Button("Delete", role: .destructive) { commands.delete(.pipeNetwork(n.id)) }
                }
        }
    }

    private func placeholder(_ name: String, _ help: String) -> some View {
        Label(name, systemImage: "folder").foregroundStyle(.tertiary).help("\(help) — not yet implemented in Civil Studio Desktop")
    }

    @State private var csRegion = ""
    @State private var adoptZoneUnit = true

    private var settings: some View {
        Form {
            Section("Drawing Settings") {
                TextField("Drawing name", text: Binding(get: { p.name }, set: { v in document.mutate("Rename Drawing") { $0.name = v } }))
                Picker("Linear units", selection: Binding(get: { p.linearUnit }, set: { v in document.mutate("Change Units") { $0.setLinearUnit(v) } })) {
                    ForEach(LinearUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Volume units", selection: Binding(get: { p.volumeUnit }, set: { v in document.mutate("Change Volume Units") { $0.volumeUnit = v } })) {
                    ForEach(VolumeUnit.allCases, id: \.self) { Text($0.label).tag($0) }       // the short form: the Toolspace is narrow
                }
                .help("The unit every volume is shown in: the Volumes Dashboard, corridor and grading earthwork, trench materials, reports and what agents are told")
            }
            Section("Coordinate System") {
                Picker("Region", selection: Binding(get: { csRegion.isEmpty ? (CoordinateSystemCatalog.system(code: p.geoLocation?.systemCode)?.region ?? "") : csRegion }, set: { csRegion = $0; if $0.isEmpty { commands.setCoordinateSystem(code: nil) } })) {
                    Text("None (local coordinates)").tag("")
                    ForEach(CoordinateSystemCatalog.regions, id: \.self) { Text($0).tag($0) }
                }
                let currentRegion = csRegion.isEmpty ? (CoordinateSystemCatalog.system(code: p.geoLocation?.systemCode)?.region ?? "") : csRegion
                if !currentRegion.isEmpty {
                    Picker("Zone", selection: Binding(get: { p.geoLocation?.systemCode ?? "" }, set: { code in commands.setCoordinateSystem(code: code.isEmpty ? nil : code, adoptUnit: adoptZoneUnit) })) {
                        Text("Choose…").tag("")
                        ForEach(CoordinateSystemCatalog.systems(in: currentRegion)) { cs in Text("\(cs.name) — \(cs.kindName), \(cs.preferredUnit.abbreviation)").tag(cs.code) }
                    }
                    Toggle("Switch the drawing to the zone's unit", isOn: $adoptZoneUnit)
                }
                if let g = p.geoLocation {
                    LabeledContent("Location", value: g.summary)
                    if let c = p.bounds?.center {
                        let ll = g.toLatLon(c, unit: p.linearUnit)
                        LabeledContent("Drawing centre", value: String(format: "%.6f, %.6f", ll.lat, ll.lon))
                    }
                } else {
                    Text("Pick a state and zone (NAD83 state plane) or a UTM zone and the background map places itself; Set Location… covers custom systems.").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Set Location…") { commands.present(.setLocation) }
                    Picker("Map", selection: Binding(get: { MapSource(rawValue: p.backgroundMap) ?? .none }, set: { commands.setBackgroundMap($0) })) {
                        ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
            }
            Section("Layers (current: \(p.currentLayer))") {
                ForEach(p.layers) { l in
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(l.color))).frame(width: 10, height: 10)
                        Text(l.name).fontWeight(l.name == p.currentLayer ? .semibold : .regular)
                        Spacer()
                        Text("\(p.entities.filter { $0.layer == l.name }.count)").foregroundStyle(.secondary)
                        if !l.isOn { Image(systemName: "lightbulb.slash").foregroundStyle(.secondary) }
                        if l.isFrozen { Image(systemName: "snowflake").foregroundStyle(.secondary) }
                        if l.isLocked { Image(systemName: "lock").foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if !l.isFrozen { document.mutate("Set Current Layer") { $0.currentLayer = l.name } } }
                }
                Button("Layer Properties…") { commands.present(.layerProperties) }
            }
            Section("Pipe Networks") {
                LabeledContent("Pipe catalog", value: "\(p.pipeCatalog.types.count) types")
                LabeledContent("Structure catalog", value: "\(p.structureCatalog.types.count) structures, \(p.structureCatalog.parts.count) parts")
                HStack {
                    Button("Pipe Catalog…") { commands.present(.pipeCatalog) }
                    Button("Structure Catalog…") { commands.present(.structureCatalog) }
                    Button("Takeoff…") { commands.present(.takeoff) }
                }
            }
            Section("Statistics") {
                LabeledContent("Entities", value: "\(p.entities.count)")
                LabeledContent("Blocks", value: "\(p.namedBlocks.count) (\(p.entities.filter { $0.geometry.isInsert }.count) references)")
                LabeledContent("External references", value: "\(p.xrefs.count)")
                LabeledContent("PDF underlays", value: "\(p.pdfUnderlays.count)")
                LabeledContent("Point clouds", value: "\(p.pointClouds.count) (\(p.pointClouds.reduce(0) { $0 + Int($1.pointCount) }) points)")
                LabeledContent("Points", value: "\(p.points.count)")
                LabeledContent("Surfaces", value: "\(p.surfaces.count) (+\(document.derivedSurfaces.count) derived)")
                LabeledContent("Alignments", value: "\(p.alignments.count)")
                LabeledContent("Corridors", value: "\(p.corridors.count)")
                LabeledContent("Parcels", value: "\(p.sites.reduce(0) { $0 + $1.parcels.count })")
                LabeledContent("Pipe networks", value: "\(p.pipeNetworks.count)")
            }
        }
        .formStyle(.grouped)
    }
}
