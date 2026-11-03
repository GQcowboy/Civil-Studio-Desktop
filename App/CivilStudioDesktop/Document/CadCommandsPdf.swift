import Foundation
import AppKit
import CivilCore

// PDF placement (Trimble Business Center's "Place PDF", AutoCAD's PDFATTACH):
// PDFATTACH opens the file and the Place PDF sheet, where two points are
// marked on the page; -PDFPLACE then asks for the matching two drawing
// points and the sheet is scaled, rotated and placed as an underlay.

final class PdfAttachCommand: CadCommand {
    static let names = ["PDFATTACH", "PDFPLACE", "PDF", "ATTACHPDF", "PLACEPDF"]
    static let title = "Place PDF"
    static let help = "Places a PDF plan sheet under the drawing: mark two points on the page, then pick the matching two points in the drawing"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.attachPdf(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Internal: the two drawing points for a sheet set up in the Place PDF sheet.
final class PdfPlaceCommand: CadCommand {
    static let names = ["-PDFPLACE"]
    static let title = "Place PDF (points)"
    static let help = "Specifies the two drawing points matching the page's control points"
    /// The underlay with page points set; `existing` means re-place that underlay.
    static var preset: (underlay: PdfUnderlay, existing: UUID?)?
    private var draft: PdfUnderlay?
    private var existing: UUID?
    private var a: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard let pre = PdfPlaceCommand.preset else { ctx.error("Use PDFATTACH."); return .done }
        PdfPlaceCommand.preset = nil
        draft = pre.underlay; existing = pre.existing
        return .prompt(Prompt(message: "Specify drawing point matching page point A", kind: .point(base: nil)))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .point(let p) where a == nil:
            a = p
            return .prompt(Prompt(message: "Specify drawing point matching page point B", kind: .point(base: p)))
        case .point(let p):
            guard var d = draft, let a else { return .done }
            guard p.distance(to: a) > 1e-9 else { ctx.error("The two points must differ."); return .prompt(Prompt(message: "Specify drawing point matching page point B", kind: .point(base: a))) }
            d.worldPoints = [a, p]
            if let id = existing { d.id = id; ctx.document.commands.updatePdfUnderlay(d) } else { ctx.document.commands.addPdfUnderlay(d) }
            return .done
        case .enter: return .done
        default: return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let c = cursor, var d = draft else { return [] }
        if let a {
            guard c.distance(to: a) > 1e-9 else { return [.marker(a)] }
            d.worldPoints = [a, c]
            return [.entity(DrawingEntity(geometry: .polyline(vertices: d.worldCorners.map { PolylineVertex($0) }, closed: true))), .rubber(a, c), .marker(a)]
        }
        return [.marker(c)]
    }
}
