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

    private var prospector: some View {
        List(selection: Binding(get: { viewState.selection }, set: { viewState.selection = $0 })) {
            Section(p.name) {
                DisclosureGroup {
                    if p.points.isEmpty { Text("No points").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.points.prefix(500)) { pt in
                        Label("\(pt.number)  \(pt.rawDescription)", systemImage: "circle.dotted").tag(Selection.point(pt.id))
                    }
                    if p.points.count > 500 { Text("… \(p.points.count - 500) more").font(.caption).foregroundStyle(.secondary) }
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

                DisclosureGroup {
                    ForEach(p.pointGroups) { g in
                        Label("\(g.name) (\(g.members(in: p.points).count))", systemImage: "folder").tag(Selection.pointGroup(g.id))
                            .contextMenu {
                                Button("Create Surface from Group…") { viewState.selection = .pointGroup(g.id); commands.present(.createSurface) }
                                Menu("Add to Surface") {
                                    ForEach(p.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: [.pointGroup(g.id)]) } }
                                    if p.surfaces.isEmpty { Text("No surfaces") }
                                }
                                Button("Delete", role: .destructive) { commands.delete(.pointGroup(g.id)) }
                            }
                    }
                } label: { Label("Point Groups", systemImage: "folder.badge.gearshape") }

                DisclosureGroup {
                    if p.surfaces.isEmpty && document.derivedSurfaces.isEmpty { Text("No surfaces").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.surfaces) { s in
                        Label(s.name, systemImage: "mountain.2").tag(Selection.surface(s.id))
                            .contextMenu {
                                Button("Surface Properties…") { commands.present(.surfaceProperties(s.id)) }
                                Button("Rebuild") { commands.rebuildSurface(s.id) }.disabled(!s.isRebuildable)
                                Button("Add Selection to Surface") { commands.addToSurface(s.id, items: commands.definitionFromSelection()) }.disabled(commands.definitionFromSelection().isEmpty)
                                Button("Delete", role: .destructive) { commands.delete(.surface(s.id)) }
                            }
                    }
                    ForEach(document.derivedSurfaces) { s in
                        Label(s.name, systemImage: "mountain.2").foregroundStyle(.secondary).tag(Selection.surface(s.id))
                            .contextMenu { Button("Extract as static surface") { commands.extractSurface(s) } }
                    }
                } label: { Label("Surfaces", systemImage: "square.3.layers.3d") }

                DisclosureGroup {
                    ForEach(Alignment.Kind.allCases, id: \.self) { kind in
                        let items = p.alignments.filter { $0.kind == kind }
                        if !items.isEmpty || kind == .centerline {
                            DisclosureGroup {
                                ForEach(items) { a in alignmentNode(a) }
                            } label: { Label("\(kind.rawValue) Alignments", systemImage: "folder") }
                        }
                    }
                } label: { Label("Alignments", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }

                DisclosureGroup {
                    if p.sites.isEmpty { Text("No sites").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.sites) { s in siteNode(s) }
                } label: { Label("Sites", systemImage: "map") }

                DisclosureGroup {
                    if p.corridors.isEmpty { Text("No corridors").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.corridors) { c in
                        Label(c.name, systemImage: "road.lanes").tag(Selection.corridor(c.id))
                            .contextMenu {
                                Button("Compute Materials…") { commands.present(.corridorVolumes(c.id)) }
                                Button("Delete", role: .destructive) { commands.delete(.corridor(c.id)) }
                            }
                    }
                } label: { Label("Corridors", systemImage: "road.lanes") }

                DisclosureGroup {
                    if p.assemblies.isEmpty { Text("No assemblies").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.assemblies) { a in
                        Label(a.name, systemImage: "square.split.diagonal").tag(Selection.assembly(a.id))
                            .contextMenu { Button("Delete", role: .destructive) { commands.delete(.assembly(a.id)) } }
                    }
                } label: { Label("Assemblies", systemImage: "square.split.diagonal") }

                DisclosureGroup {
                    if p.pipeNetworks.isEmpty { Text("No pipe networks").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.pipeNetworks) { n in networkNode(n) }
                } label: { Label("Pipe Networks", systemImage: "pipe.and.drop") }

                placeholder("Pressure Networks", "Pressure networks")

                DisclosureGroup {
                    if p.namedBlocks.isEmpty { Text("No blocks — BLOCK makes one from selected objects").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.namedBlocks) { b in
                        Label("\(b.name)  (\(p.insertCount(of: b.id)))", systemImage: "square.on.square.dashed").tag(Selection.block(b.id))
                            .contextMenu {
                                Button("Insert…") { InsertCommand.lastBlockName = b.name; commands.present(.insertBlock) }
                                Button("Edit Block") { commands.beginBlockEdit(b.id) }
                                Button("Attribute Manager…") { commands.present(.blockAttributes(b.id)) }
                                Button("Write Block…") { commands.writeBlock(blockID: b.id) }
                                Divider()
                                Button("Delete", role: .destructive) { commands.delete(.block(b.id)) }.disabled(p.insertCount(of: b.id) > 0)
                            }
                    }
                } label: {
                    Label("Blocks (\(p.namedBlocks.count))", systemImage: "square.on.square.dashed")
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
                        Label {
                            Text(x.name + (x.kind == .overlay ? "  (overlay)" : ""))
                        } icon: {
                            Image(systemName: r.status.isLoaded ? "doc.on.doc" : (x.isUnloaded ? "pause.circle" : "exclamationmark.triangle")).foregroundStyle(r.status.isLoaded ? Color.primary : (x.isUnloaded ? Color.secondary : Color.red))
                        }
                        .tag(Selection.xref(x.id))
                        .contextMenu {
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
                    Label("External References (\(p.xrefs.count))", systemImage: "doc.on.doc")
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
                        Label(u.name + (u.isOn ? "" : "  (hidden)"), systemImage: "doc.richtext").tag(Selection.pdfUnderlay(u.id))
                            .contextMenu {
                                Button("Re-place…") { if let url = u.fileURL(hostURL: document.fileURL) { commands.present(.placePdf(url, u.id)) } }
                                Button(u.isOn ? "Hide" : "Show") { document.mutate(u.isOn ? "Hide PDF" : "Show PDF") { if let i = $0.pdfUnderlayIndex(u.id) { $0.pdfUnderlays[i].isOn.toggle() } } }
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
                    Label("PDF Underlays (\(p.pdfUnderlays.count))", systemImage: "doc.richtext")
                        .contextMenu { Button("Place PDF…") { commands.attachPdf() } }
                }

                DisclosureGroup {
                    if p.pointClouds.isEmpty { Text("No point clouds — Attach Point Cloud… indexes a LAS/LAZ file").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.pointClouds) { c in
                        Label(c.name + (c.isUnloaded ? "  (unloaded)" : ""), systemImage: "aqi.medium").tag(Selection.pointCloud(c.id))
                            .contextMenu {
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
                                Button("Classify Ground…") { commands.present(.classifyPointCloud(c.id)) }
                                Button("Export…") { commands.present(.exportPointCloud(c.id)) }
                                Button(c.isUnloaded ? "Reload" : "Unload") { commands.setPointCloudUnloaded(c.id, !c.isUnloaded) }
                                Button("Zoom to") { viewState.selection = .pointCloud(c.id); commands.zoomExtents() }
                                Divider()
                                Button("Detach", role: .destructive) { commands.detachPointCloud(c.id) }
                            }
                    }
                } label: {
                    Label("Point Clouds (\(p.pointClouds.count))", systemImage: "aqi.medium")
                        .contextMenu {
                            Button("Attach Point Cloud…") { commands.attachPointCloud() }
                            Button("Point Cloud Manager…") { commands.present(.pointCloudManager) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: Selection.self) { items in
            if let sel = items.first {
                Button("Zoom to") { viewState.selection = sel; commands.zoomExtents() }
                Button("Delete", role: .destructive) { commands.delete(sel) }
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
            Label(a.name, systemImage: "point.topleft.down.to.point.bottomright.curvepath").tag(Selection.alignment(a.id))
                .contextMenu {
                    Button("Alignment Properties…") { commands.present(.alignmentProperties(a.id)) }
                    Button("Create Surface Profile…") { viewState.selection = .alignment(a.id); commands.present(.createSurfaceProfile) }
                    Button("Profile Creation Tools…") { viewState.selection = .alignment(a.id); commands.present(.createLayoutProfile) }
                    Button("Create Corridor…") { viewState.selection = .alignment(a.id); commands.present(.createCorridor) }
                    Button("Delete", role: .destructive) { commands.delete(.alignment(a.id)) }
                }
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
                if s.featureLines.isEmpty { Text("No superlines").foregroundStyle(.secondary).font(.caption) }
                ForEach(s.featureLines) { fl in
                    Label(fl.name, systemImage: "scribble").tag(Selection.featureLine(site: s.id, line: fl.id))
                        .contextMenu {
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
            } label: { Label("Superlines (\(s.featureLines.count))", systemImage: "folder") }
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
            Label(n.name, systemImage: "pipe.and.drop").tag(Selection.pipeNetwork(n.id))
                .contextMenu {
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
