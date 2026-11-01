import SwiftUI
import CivilCore

/// A ribbon with the Civil 3D tab/panel structure recovered from `c3d.cuix`:
/// Home (Palettes, Create Ground Data, Create Design, Profile & Section Views),
/// Insert (Import), Analyze (Ground Data, Volumes and Materials, Inquiry),
/// View, Output (Export).
struct RibbonBar: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(RibbonTab.allCases) { tab in
                    Button(tab.rawValue) { viewState.ribbonTab = tab }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(viewState.ribbonTab == tab ? Color(nsColor: .controlBackgroundColor) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .fontWeight(viewState.ribbonTab == tab ? .semibold : .regular)
                        .foregroundStyle(viewState.ribbonTab == tab ? .primary : .secondary)
                }
                if case .alignmentLayout = viewState.tool {
                    Spacer()
                    Text("Alignment Layout Tools").font(.caption).foregroundStyle(.secondary)
                    Button("Finish (↩)") { commands.finishAlignmentLayout() }.controlSize(.small)
                    Button("Undo PI") { undoPI() }.controlSize(.small)
                }
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(nsColor: .windowBackgroundColor))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    switch viewState.ribbonTab {
                    case .home: homePanels
                    case .insert: insertPanels
                    case .analyze: analyzePanels
                    case .view: viewPanels
                    case .output: outputPanels
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    private var hasSurface: Bool { !document.project.surfaces.isEmpty }
    private var hasAlignment: Bool { !document.project.alignments.isEmpty }
    private var hasPoints: Bool { !document.project.points.isEmpty }

    private func undoPI() {
        guard case .alignmentLayout(let id) = viewState.tool else { return }
        document.mutate("Remove PI") { p in
            if let i = p.alignments.firstIndex(where: { $0.id == id }), !p.alignments[i].pis.isEmpty { p.alignments[i].editPIs { $0.removeLast() } }
        }
    }

    @ViewBuilder private var homePanels: some View {
        RibbonPanel("Palettes") {
            RibbonButton("Toolspace", system: "sidebar.left", large: true) { viewState.showToolspace.toggle() }
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Properties", system: "list.bullet.rectangle") { viewState.showInspector.toggle() }
                RibbonButton("Event Viewer", system: "exclamationmark.bubble") { commands.present(.eventViewer) }
            }
        }
        RibbonPanel("Create Ground Data") {
            RibbonButton("Surfaces", system: "mountain.2", large: true) { commands.present(.createSurface) }.disabled(!hasPoints)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Import Points", system: "square.and.arrow.down") { commands.importPoints() }
                RibbonButton("Import LandXML", system: "doc.badge.arrow.up") { commands.importLandXML() }
            }
        }
        RibbonPanel("Create Design") {
            RibbonButton("Alignment", system: "point.topleft.down.to.point.bottomright.curvepath", large: true) { commands.present(.createAlignment) }
            RibbonButton("Profile", system: "chart.line.uptrend.xyaxis", large: true) { commands.present(.createSurfaceProfile) }.disabled(!hasAlignment || !hasSurface)
            VStack(alignment: .leading, spacing: 2) {
                RibbonButton("Profile Creation Tools", system: "pencil.and.ruler") { commands.present(.createLayoutProfile) }.disabled(!hasAlignment)
                RibbonButton("Sample Lines", system: "rectangle.split.3x1") { commands.present(.createSampleLines) }.disabled(!hasAlignment)
            }
        }
        RibbonPanel("Profile & Section Views") {
            RibbonButton("Profile View", system: "chart.xyaxis.line", large: true) { viewState.showProfileView.toggle() }
            RibbonButton("Zoom Extents", system: "arrow.up.left.and.down.right.magnifyingglass", large: true) { commands.zoomExtents() }
        }
    }

    @ViewBuilder private var insertPanels: some View {
        RibbonPanel("Import") {
            RibbonButton("LandXML", system: "doc.badge.arrow.up", large: true) { commands.importLandXML() }
            RibbonButton("Points from File", system: "square.and.arrow.down", large: true) { commands.importPoints() }
        }
    }

    @ViewBuilder private var analyzePanels: some View {
        RibbonPanel("Ground Data") {
            RibbonButton("Inquiry Tool", system: "scope", large: true) { viewState.tool = viewState.tool == .inquiry ? .select : .inquiry }
            RibbonButton("Surface Properties", system: "info.circle", large: true) {
                if let id = viewState.selection?.surfaceID ?? document.project.surfaces.first?.id { commands.present(.surfaceProperties(id)) }
            }.disabled(!hasSurface)
        }
        RibbonPanel("Volumes and Materials") {
            RibbonButton("Volumes Dashboard", system: "cube.transparent", large: true) { commands.present(.volumes) }.disabled(document.project.surfaces.count < 2)
        }
        RibbonPanel("Design") {
            RibbonButton("Alignment Report", system: "doc.text.magnifyingglass", large: true) {
                if let id = viewState.selection?.alignmentID ?? document.project.alignments.first?.id { commands.present(.alignmentProperties(id)) }
            }.disabled(!hasAlignment)
        }
    }

    @ViewBuilder private var viewPanels: some View {
        RibbonPanel("Display") {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Points", isOn: $viewState.showPoints)
                Toggle("Point labels", isOn: $viewState.showPointLabels)
                Toggle("Contours", isOn: $viewState.showContours)
            }.toggleStyle(.checkbox).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("TIN edges", isOn: $viewState.showTinEdges)
                Toggle("Station labels", isOn: $viewState.showAlignmentStations)
            }.toggleStyle(.checkbox).font(.caption)
        }
        RibbonPanel("Profile View") {
            VStack(alignment: .leading) {
                Text("Vertical exaggeration \(viewState.profileExaggeration, specifier: "%.0f")×").font(.caption)
                Slider(value: $viewState.profileExaggeration, in: 1...50, step: 1).frame(width: 160)
            }
        }
    }

    @ViewBuilder private var outputPanels: some View {
        RibbonPanel("Export") {
            RibbonButton("Export to LandXML", system: "square.and.arrow.up", large: true) { commands.exportLandXML() }
            RibbonButton("Export Points", system: "list.number", large: true) { commands.exportPoints() }.disabled(!hasPoints)
        }
    }
}

struct RibbonPanel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .top, spacing: 6) { content }
                .frame(minHeight: 52)
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .overlay(alignment: .trailing) { Divider().padding(.vertical, 4) }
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
                    Text(title).font(.system(size: 10)).multilineTextAlignment(.center).frame(width: 64)
                }.frame(height: 52)
            } else {
                Label(title, systemImage: system).font(.system(size: 11)).labelStyle(.titleAndIcon)
            }
        }
        .buttonStyle(.borderless)
    }
}
