import Foundation
import AppKit
import CivilCore

// Sitework: hardscapes built from superlines (HARDSCAPE), their quantities (HARDSCAPEREPORT) and the
// formwork for the concrete ones (FORMWORK).

/// What the Hardscape dialog opens on: an existing hardscape, or a perimeter and grade breaks just picked.
struct HardscapeDraft: Hashable {
    var id: UUID?
    var perimeter: SuperlineRef?
    var gradeBreaks: [SuperlineRef] = []
}

/// HARDSCAPE: pick a closed superline for the perimeter and any superlines inside it for grade breaks,
/// then give the pavement its material, thickness and courses.
final class HardscapeCommand: CadCommand {
    static let names = ["HARDSCAPE", "CREATEHARDSCAPE", "PAVEMENT"]
    static let title = "Hardscape"
    static let help = "Builds a paved area from a closed superline (the perimeter at the finish surface) and superlines inside it (grade breaks): material, thickness, base courses, surfaces"
    private var perimeter: SuperlineRef?

    private func superline(_ r: EntityRef) -> SuperlineRef? {
        if case .featureLine(let s, let l) = r { return SuperlineRef(site: s, line: l) }
        return nil
    }

    func begin(_ ctx: CommandContext) -> CommandStep {
        let lines = ctx.pickFirst.compactMap(superline)
        // A selection made first: the closed superline is the perimeter, the rest are grade breaks.
        if !lines.isEmpty {
            let closed = lines.first { ctx.project.site(id: $0.site)?.featureLine(id: $0.line)?.closed == true } ?? lines[0]
            ctx.viewState.selectedRefs = []
            ctx.document.commands.present(.hardscape(HardscapeDraft(id: nil, perimeter: closed, gradeBreaks: lines.filter { $0 != closed })))
            return .done
        }
        // A hardscape picked in the Prospector opens for editing.
        if case .hardscape(let id) = ctx.viewState.selection, ctx.project.hardscape(id: id) != nil {
            ctx.document.commands.present(.hardscape(HardscapeDraft(id: id)))
            return .done
        }
        guard ctx.project.sites.contains(where: { !$0.featureLines.isEmpty }) else {
            ctx.error("There are no superlines to build a hardscape from. Draw the perimeter with Superline (or Superlines from Objects) first.")
            return .done
        }
        return .prompt(Prompt(message: "Select the perimeter superline", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .pick(let ref, _):
            guard let line = superline(ref) else {
                ctx.error("That is not a superline. Superlines from Objects turns lines and polylines into superlines.")
                return .prompt(Prompt(message: "Select the perimeter superline", kind: .pick))
            }
            perimeter = line
            return .prompt(Prompt(message: "Select grade break superlines (Return for none)", kind: .selection))
        case .selection(let refs):
            guard let perimeter else { return .done }
            ctx.document.commands.present(.hardscape(HardscapeDraft(id: nil, perimeter: perimeter, gradeBreaks: refs.compactMap(superline).filter { $0 != perimeter })))
            return .done
        case .enter:
            guard let perimeter else { return .done }
            ctx.document.commands.present(.hardscape(HardscapeDraft(id: nil, perimeter: perimeter)))
            return .done
        default: return .done
        }
    }
}

/// HARDSCAPEREPORT: areas, volumes, weights and costs of the hardscapes, course by course.
final class HardscapeReportCommand: CadCommand {
    static let names = ["HARDSCAPEREPORT", "HARDSCAPEQUANTITIES", "PAVEMENTREPORT"]
    static let title = "Hardscape Quantities"
    static let help = "Reports the area, perimeter and the volume, weight and cost of every course of the hardscapes"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.hardscapes.isEmpty else { ctx.error("No hardscapes in the drawing."); return .done }
        var id: UUID?
        if case .hardscape(let h) = ctx.viewState.selection { id = h }
        ctx.document.commands.present(.hardscapeReport(id))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// FORMWORK: the forms for the concrete hardscapes, from a formwork template, with a cut list.
final class FormworkCommand: CadCommand {
    static let names = ["FORMWORK", "FORMWORKREPORT", "FORMS"]
    static let title = "Formwork"
    static let help = "Works out the form boards, stakes and fasteners for concrete hardscapes from a formwork template, with a cut list that wastes the least lumber"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.project.hardscapes.contains(where: { $0.section.isConcrete }) else { ctx.error("No concrete hardscapes in the drawing."); return .done }
        var id: UUID?
        if case .hardscape(let h) = ctx.viewState.selection { id = h }
        ctx.document.commands.present(.formwork(id))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// HARDSCAPESURFACE: lists the levels of hardscapes as surfaces: the finish surface, finish grade, subgrade.
final class HardscapeSurfacesCommand: CadCommand {
    static let names = ["HARDSCAPESURFACE", "HARDSCAPESURFACES", "SURFACEFROMHARDSCAPE", "CREATESURFACEFROMHARDSCAPE"]
    static let title = "Surface from Hardscape"
    static let help = "Creates surfaces from hardscapes: the finish surface (top of the hardscape), finish grade (top of the base, under the hardscape) and subgrade (bottom of the base), any or all of them"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.hardscapes.isEmpty else { ctx.error("No hardscapes in the drawing. Hardscape builds one from a closed superline."); return .done }
        var id: UUID?
        if case .hardscape(let h) = ctx.viewState.selection { id = h }
        ctx.document.commands.present(.hardscapeSurfaces(id))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

extension AppCommands {
    /// Lists, or stops listing, levels of the hardscapes named as surfaces, and says which there are now.
    func setHardscapeSurfaces(_ ids: Set<UUID>, levels: [HardscapeLevel: Bool]) {
        let before = Set(document.project.hardscapes.filter { ids.contains($0.id) }.flatMap { h in h.listedLevels.map { h.surfaceName($0) } })
        var after: [String] = []
        document.mutate("Hardscape Surfaces") { p in after = p.setHardscapeSurfaces(ids, levels: levels) }
        let made = after.filter { !before.contains($0) }, removed = before.subtracting(after).sorted()
        var msg = made.isEmpty ? "No new hardscape surfaces" : "Created \(made.count) surface\(made.count == 1 ? "" : "s") from hardscapes: \(made.joined(separator: ", "))"
        if !removed.isEmpty { msg += "; removed \(removed.joined(separator: ", "))" }
        msg += ". They follow their hardscapes and are listed under Surfaces."
        document.viewState.log(msg); document.engine.log(msg)
        // The first new one is selected, so it shows at once.
        if let name = made.first, let s = document.derivedSurfaces.first(where: { $0.name == name }) {
            document.viewState.selectedRefs = []
            document.viewState.selection = .surface(s.id)
        }
    }

    /// Every superline of the drawing with where it is, for the dialog's pickers.
    func superlines() -> [(ref: SuperlineRef, line: FeatureLine, site: String)] {
        document.project.sites.flatMap { s in s.featureLines.map { (SuperlineRef(site: s.id, line: $0.id), $0, s.name) } }
    }

    func hardscapeModel(_ id: UUID?) -> HardscapeBuilder.Model? {
        document.project.hardscape(id: id).map { document.cache.hardscapeModel(for: $0, project: document.project) }
    }

    /// The models of the hardscapes (all, or those named), in the drawing's order.
    func hardscapeModels(_ ids: Set<UUID>? = nil) -> [HardscapeBuilder.Model] {
        document.project.hardscapes.filter { ids == nil || ids!.contains($0.id) }.map { document.cache.hardscapeModel(for: $0, project: document.project) }
    }

    /// A name no other hardscape has: "Hardscape 3".
    func nextHardscapeName() -> String {
        let names = Set(document.project.hardscapes.map(\.name))
        var n = document.project.hardscapes.count + 1
        while names.contains("Hardscape \(n)") { n += 1 }
        return "Hardscape \(n)"
    }

    /// Adds a hardscape, or replaces the one with its id, and says what it came to.
    func saveHardscape(_ h: Hardscape) {
        let isNew = document.project.hardscape(id: h.id) == nil
        document.mutate(isNew ? "Create Hardscape" : "Edit Hardscape") { p in
            if let i = p.hardscapes.firstIndex(where: { $0.id == h.id }) { p.hardscapes[i] = h } else { p.hardscapes.append(h) }
            // A length of joint per tube typed for this hardscape is the tube size's from now on.
            if let e = h.expansionJoints, e.sealant, p.sealantTubes.first(where: { $0.id == e.tube.id }) != e.tube { p.saveSealantTube(e.tube) }
        }
        document.viewState.selection = .hardscape(h.id)
        document.viewState.selectedRefs = []
        guard let m = hardscapeModel(h.id) else { return }
        let p = document.project, q = p.quantities
        var msg = "\(isNew ? "Created" : "Updated") \(h.name): \(h.section.name), " + String(format: "%.1f %@² in plan", m.planArea, p.linearUnit.abbreviation)
        msg += m.layers.map { String(format: ", %@ %.2f %@", $0.layer.name.lowercased(), q.reported($0.volume), q.reportedLabel) }.joined()
        let surfaces = h.listedLevels.map { h.surfaceName($0) }
        if !surfaces.isEmpty { msg += "; surface\(surfaces.count == 1 ? "" : "s") \(surfaces.joined(separator: " and "))" }
        if let t = m.expansion {
            msg += String(format: "; %d expansion joint%@, %.1f %@", t.joints, t.joints == 1 ? "" : "s", t.length, p.linearUnit.abbreviation)
            if t.spec.voidCap { msg += ", void cap" }
            if t.spec.sealant { msg += ", \(t.tubes) tube\(t.tubes == 1 ? "" : "s") of Sikaflex" }
        }
        msg += "."
        document.viewState.log(msg); document.engine.log(msg)
        for w in m.warnings { document.engine.log("** \(h.name): \(w) **") }
    }

    func deleteHardscape(_ id: UUID) {
        guard let h = document.project.hardscape(id: id) else { return }
        document.mutate("Delete Hardscape") { $0.hardscapes.removeAll { $0.id == id } }
        if case .hardscape(id) = document.viewState.selection { document.viewState.selection = nil }
        document.engine.log("Deleted \(h.name) (its superlines stay).")
    }

    /// Keeps a pavement section in the drawing's own list (replacing one of the same name).
    func savePavementSection(_ s: PavementSection) {
        document.mutate("Save Pavement Section") { p in
            var list = p.pavementSections
            if let i = list.firstIndex(where: { $0.name == s.name }) { var kept = s; kept.id = list[i].id; list[i] = kept } else { var added = s; added.id = UUID(); list.append(added) }
            p.pavementSections = list
        }
        document.engine.log("Saved the pavement section \(s.name) in this drawing.")
    }

    /// The drawing's sealant tube sizes, with how much joint each seals; hardscapes that use a size follow it.
    func setSealantTubes(_ list: [SealantTube]) {
        guard !list.isEmpty, list != document.project.sealantTubes else { return }
        document.mutate("Sealant Tube Sizes") { p in
            p.sealantTubes = list
            for t in list { p.saveSealantTube(t) }
        }
        document.engine.log("Sealant tube sizes: " + list.map { String(format: "%@ %.1f %@ per tube", $0.name, $0.coverage, document.project.linearUnit.abbreviation) }.joined(separator: ", ") + ".")
    }

    /// Keeps a curb section in the drawing's own list (replacing one of the same name).
    func saveCurbSection(_ c: CurbSection) {
        document.mutate("Save Curb Section") { p in
            var list = p.curbSections
            if let i = list.firstIndex(where: { $0.name == c.name }) { var kept = c; kept.id = list[i].id; list[i] = kept } else { var added = c; added.id = UUID(); list.append(added) }
            p.curbSections = list
        }
        document.engine.log("Saved the curb section \(c.name) in this drawing.")
    }

    func saveFormworkTemplate(_ t: FormworkTemplate) {
        document.mutate("Save Formwork Template") { p in
            var list = p.formworkTemplates
            if let i = list.firstIndex(where: { $0.name == t.name }) { var kept = t; kept.id = list[i].id; list[i] = kept } else { var added = t; added.id = UUID(); list.append(added) }
            p.formworkTemplates = list
        }
        document.engine.log("Saved the formwork template \(t.name) in this drawing.")
    }

    /// The formwork for the concrete hardscapes named, from a template.
    func formworkTakeoff(_ ids: Set<UUID>, template: FormworkTemplate) -> FormworkBuilder.Takeoff {
        // Each hardscape is a pour, in the drawing's order; its islands and curbs are formed with it.
        FormworkBuilder.takeoff(edges: FormworkBuilder.edges(for: hardscapeModels(ids)), template: template, metric: document.project.linearUnit.isMetric)
    }

    /// The colour a paving material is drawn in, in the plan view, the 3D view and the dialogs.
    static func pavingColor(_ m: PavingMaterial) -> NSColor {
        switch m {
        case .concrete: return NSColor(calibratedRed: 0.80, green: 0.80, blue: 0.78, alpha: 1)
        case .asphalt: return NSColor(calibratedRed: 0.24, green: 0.24, blue: 0.26, alpha: 1)
        case .pavers: return NSColor(calibratedRed: 0.72, green: 0.42, blue: 0.32, alpha: 1)
        case .aggregate: return NSColor(calibratedRed: 0.62, green: 0.56, blue: 0.46, alpha: 1)
        case .sand: return NSColor(calibratedRed: 0.90, green: 0.82, blue: 0.58, alpha: 1)
        case .soil: return NSColor(calibratedRed: 0.50, green: 0.38, blue: 0.26, alpha: 1)
        case .other: return NSColor(calibratedRed: 0.60, green: 0.62, blue: 0.68, alpha: 1)
        }
    }
}
