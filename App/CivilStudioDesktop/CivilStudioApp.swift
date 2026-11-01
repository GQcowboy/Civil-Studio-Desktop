import SwiftUI
import CivilCore

@main
struct CivilStudioApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { ProjectDocument() }) { config in
            MainWindow()
                .environmentObject(config.document)
                .frame(minWidth: 1100, minHeight: 700)
        }
        .commands {
            CommandGroup(after: .importExport) {
                ImportExportMenu()
            }
            CommandMenu("Civil") {
                CivilMenu()
            }
        }
    }
}

/// File menu additions, mirroring Civil 3D's Insert > Import and Output > Export panels.
struct ImportExportMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        Button("Import Points from File…") { document?.commands.importPoints() }
            .disabled(document == nil)
        Button("Import LandXML…") { document?.commands.importLandXML() }
            .disabled(document == nil)
        Divider()
        Button("Export to LandXML…") { document?.commands.exportLandXML() }
            .disabled(document == nil)
        Button("Export Points…") { document?.commands.exportPoints() }
            .disabled(document == nil || (document?.project.points.isEmpty ?? true))
    }
}

struct CivilMenu: View {
    @FocusedObject private var document: ProjectDocument?

    var body: some View {
        Button("Create Surface…") { document?.commands.present(.createSurface) }.disabled(document == nil)
        Button("Create Alignment…") { document?.commands.present(.createAlignment) }.disabled(document == nil)
        Button("Create Surface Profile…") { document?.commands.present(.createSurfaceProfile) }.disabled(document == nil)
        Button("Profile Creation Tools…") { document?.commands.present(.createLayoutProfile) }.disabled(document == nil)
        Button("Create Sample Lines…") { document?.commands.present(.createSampleLines) }.disabled(document == nil)
        Divider()
        Button("Create Assembly…") { document?.commands.present(.createAssembly) }.disabled(document == nil)
        Button("Create Corridor…") { document?.commands.present(.createCorridor) }.disabled(document == nil)
        Button("Create Parcel…") { document?.commands.present(.createParcel) }.disabled(document == nil)
        Button("Create Feature Line…") { document?.commands.present(.createFeatureLine) }.disabled(document == nil)
        Button("Grading Creation Tools…") { document?.commands.present(.createGrading) }.disabled(document == nil)
        Button("Create Pipe Network…") { document?.commands.present(.createPipeNetwork) }.disabled(document == nil)
        Divider()
        Button("Volumes Dashboard…") { document?.commands.present(.volumes) }.disabled(document == nil)
        Button("Compute Materials…") {
            if let d = document, let id = d.viewState.selection?.corridorID ?? d.project.corridors.first?.id { d.commands.present(.corridorVolumes(id)) }
        }.disabled(document == nil)
        Divider()
        Button("Zoom Extents") { document?.viewState.zoomExtentsRequested += 1 }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(document == nil)
        Picker("Model Viewports", selection: Binding(get: { document?.viewState.modelLayout ?? .plan }, set: { document?.viewState.modelLayout = $0 })) {
            ForEach(ModelLayout.allCases) { Text($0.rawValue).tag($0) }
        }.disabled(document == nil)
    }
}
