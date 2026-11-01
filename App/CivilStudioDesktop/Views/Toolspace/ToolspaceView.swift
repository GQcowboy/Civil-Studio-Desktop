import SwiftUI
import CivilCore

/// The Prospector tab of Toolspace: the drawing's object collections in the
/// same order Civil 3D shows them (`AeccDbTreeNode` hierarchy).
struct ToolspaceView: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Prospector").tag(0)
                Text("Settings").tag(1)
            }.pickerStyle(.segmented).padding(6)
            if tab == 0 { prospector } else { settings }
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
                } label: { Label("Points (\(p.points.count))", systemImage: "circle.grid.3x3") }

                DisclosureGroup {
                    ForEach(p.pointGroups) { g in
                        Label("\(g.name) (\(g.members(in: p.points).count))", systemImage: "folder").tag(Selection.pointGroup(g.id))
                    }
                } label: { Label("Point Groups", systemImage: "folder.badge.gearshape") }

                DisclosureGroup {
                    if p.surfaces.isEmpty { Text("No surfaces").foregroundStyle(.secondary).font(.caption) }
                    ForEach(p.surfaces) { s in
                        Label(s.name, systemImage: "mountain.2").tag(Selection.surface(s.id))
                            .contextMenu {
                                Button("Surface Properties…") { commands.present(.surfaceProperties(s.id)) }
                                Button("Rebuild") { commands.rebuildSurface(s.id) }.disabled(s.sourcePointGroupID == nil)
                                Button("Delete", role: .destructive) { commands.delete(.surface(s.id)) }
                            }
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

                placeholder("Sites", "Parcels, grading groups and feature lines")
                placeholder("Corridors", "Corridor modelling")
                placeholder("Assemblies", "Assemblies and subassemblies")
                placeholder("Pipe Networks", "Gravity networks")
                placeholder("Pressure Networks", "Pressure networks")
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
                    Button("Delete", role: .destructive) { commands.delete(.alignment(a.id)) }
                }
        }
    }

    private func placeholder(_ name: String, _ help: String) -> some View {
        Label(name, systemImage: "folder").foregroundStyle(.tertiary).help("\(help) — not yet implemented in Civil Studio Desktop")
    }

    private var settings: some View {
        Form {
            Section("Drawing Settings") {
                TextField("Drawing name", text: Binding(get: { p.name }, set: { v in document.mutate("Rename Drawing") { $0.name = v } }))
                Picker("Linear units", selection: Binding(get: { p.linearUnit }, set: { v in document.mutate("Change Units") { $0.linearUnit = v } })) {
                    ForEach(LinearUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Section("Statistics") {
                LabeledContent("Points", value: "\(p.points.count)")
                LabeledContent("Surfaces", value: "\(p.surfaces.count)")
                LabeledContent("Alignments", value: "\(p.alignments.count)")
            }
        }
        .formStyle(.grouped)
    }
}
