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
        Button("Volumes Dashboard…") { document?.commands.present(.volumes) }.disabled(document == nil)
        Divider()
        Button("Zoom Extents") { document?.viewState.zoomExtentsRequested += 1 }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(document == nil)
    }
}
