import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CivilCore

/// Saving and copying reports: every report in the app can be copied as CSV,
/// saved as CSV, or saved as a PDF (`ReportPDF`), from the same buttons.
enum ReportExport {
    /// Asks where, writes the PDF, and says so on the command line.
    static func savePDF(_ report: ReportDocument, document: ProjectDocument) {
        let panel = NSSavePanel()
        panel.title = "Save Report as PDF"
        panel.nameFieldStringValue = report.fileName + ".pdf"
        panel.allowedContentTypes = [.pdf]
        if let folder = document.fileURL?.deletingLastPathComponent() { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ReportPDF.write(report, to: url)
            let message = "Saved \(report.title) as \(url.lastPathComponent)."
            document.viewState.log(message); document.engine.log(message)
        } catch {
            document.engine.log("** The report could not be saved: \(error.localizedDescription) **")
        }
    }

    static func saveCSV(_ report: ReportDocument, document: ProjectDocument) {
        let panel = NSSavePanel()
        panel.title = "Save Report as CSV"
        panel.nameFieldStringValue = report.fileName + ".csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if let folder = document.fileURL?.deletingLastPathComponent() { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url { try? report.csv.write(to: url, atomically: true, encoding: .utf8) }
    }

    static func copyCSV(_ report: ReportDocument) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.csv, forType: .string)
    }
}

/// "Save PDF…" for a report (nil while there is nothing to report yet).
struct ReportPDFButton: View {
    let document: ProjectDocument
    let report: () -> ReportDocument?

    var body: some View {
        Button("Save PDF…") { if let r = report() { ReportExport.savePDF(r, document: document) } }
            .disabled(report() == nil)
            .help("Saves this report as a PDF")
    }
}

/// The three report buttons, for a report that had none: Copy as CSV, Save CSV…, Save PDF….
struct ReportButtons: View {
    let document: ProjectDocument
    let report: () -> ReportDocument?

    var body: some View {
        Button("Copy as CSV") { if let r = report() { ReportExport.copyCSV(r) } }.disabled(report() == nil)
        Button("Save CSV…") { if let r = report() { ReportExport.saveCSV(r, document: document) } }.disabled(report() == nil)
        ReportPDFButton(document: document, report: report)
    }
}
