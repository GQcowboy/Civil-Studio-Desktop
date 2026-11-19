import SwiftUI
import AppKit
import CivilCore

// The crop box: an upright box round part of a point cloud, edited by its grips in the plan view and the 3D
// view. `CropBox` in CivilCore is the box and what dragging each grip does to it; this is the command, the
// box that is being edited (`ViewState.activeCropBox`), and the live preview while a grip is dragged
// (`ViewState.cropBoxDraft`): the cloud is drawn with the box as it is under the cursor, and the drawing is
// changed once, when the grip is let go.

/// The crop box whose grips are showing.
struct ActiveCropBox: Equatable {
    var cloud: UUID
    var crop: UUID
}

extension AppCommands {
    /// The box being edited, as it now shows: a drag in progress included.
    var editedCropBox: (cloud: PointCloud, crop: PointCloudCrop, box: CropBox)? {
        let vs = document.viewState
        guard let a = vs.activeCropBox, let c = document.project.pointCloud(id: a.cloud), let crop = c.crops.first(where: { $0.id == a.crop }), let box = crop.box else { return nil }
        return (c, crop, vs.cropBoxDraft ?? box)
    }

    /// A cloud as it is drawn while a grip of its crop box is being dragged.
    func shown(_ c: PointCloud) -> PointCloud {
        let vs = document.viewState
        guard let draft = vs.cropBoxDraft, let a = vs.activeCropBox, a.cloud == c.id, let k = c.crops.firstIndex(where: { $0.id == a.crop }) else { return c }
        var out = c
        out.crops[k].setBox(draft)
        return out
    }

    /// The cloud a crop box command works on: the one selected, the one being edited, or the first that shows.
    func cloudForCropBox() -> PointCloud? {
        let p = document.project, vs = document.viewState
        let picked = vs.selectedRefs.compactMap { r -> UUID? in if case .pointCloud(let id) = r { return id } else { return nil } }.first
        if let c = p.pointCloud(id: picked) { return c }
        if case .pointCloud(let id)? = vs.selection, let c = p.pointCloud(id: id) { return c }
        if let a = vs.activeCropBox, let c = p.pointCloud(id: a.cloud) { return c }
        return p.pointClouds.first { !$0.isUnloaded && p.isLayerVisible($0.layer) }
    }

    /// The box that just holds a cloud.
    func boxAround(_ c: PointCloud) -> CropBox? {
        let unit = document.project.linearUnit
        guard let b = c.bounds(drawingUnit: unit) else { return nil }
        return CropBox(around: b, z: c.elevationRange(drawingUnit: unit))
    }

    /// Puts a crop box on a cloud and shows its grips. With a box already being edited on that cloud, that
    /// box is given the new shape instead of a second one being added.
    func setCropBox(on c: PointCloud, _ box: CropBox) {
        let vs = document.viewState
        vs.cropBoxDraft = nil
        if let a = vs.activeCropBox, a.cloud == c.id, var crop = c.crops.first(where: { $0.id == a.crop }) {
            crop.setBox(box)
            document.mutate("Crop Box") { p in if let i = p.pointCloudIndex(c.id), let k = p.pointClouds[i].crops.firstIndex(where: { $0.id == crop.id }) { p.pointClouds[i].crops[k] = crop } }
            return
        }
        let n = c.crops.filter { $0.box != nil }.count
        let crop = PointCloudCrop(name: n == 0 ? "Crop Box" : "Crop Box \(n + 1)", box: box)
        document.mutate("Crop Box") { p in if let i = p.pointCloudIndex(c.id) { p.pointClouds[i].crops.append(crop) } }
        vs.activeCropBox = ActiveCropBox(cloud: c.id, crop: crop.id)
    }

    /// A grip was let go (or a number typed): the box in the drawing becomes this one, as one step to undo.
    func commitCropBox(_ box: CropBox) {
        let vs = document.viewState
        vs.cropBoxDraft = nil
        guard let a = vs.activeCropBox, let c = document.project.pointCloud(id: a.cloud), var crop = c.crops.first(where: { $0.id == a.crop }), crop.box != box else { return }
        crop.setBox(box)
        document.mutate("Crop Box") { p in if let i = p.pointCloudIndex(c.id), let k = p.pointClouds[i].crops.firstIndex(where: { $0.id == crop.id }) { p.pointClouds[i].crops[k] = crop } }
    }

    func invertCropBox() {
        guard let (c, crop, _) = editedCropBox else { return }
        var n = crop; n.inverted.toggle()
        document.mutate("Invert Crop Box") { p in if let i = p.pointCloudIndex(c.id), let k = p.pointClouds[i].crops.firstIndex(where: { $0.id == n.id }) { p.pointClouds[i].crops[k] = n } }
    }

    func deleteCropBox() {
        guard let (c, crop, _) = editedCropBox else { return }
        document.viewState.activeCropBox = nil; document.viewState.cropBoxDraft = nil
        document.mutate("Delete Crop Box") { p in if let i = p.pointCloudIndex(c.id) { p.pointClouds[i].crops.removeAll { $0.id == crop.id } } }
    }

    /// Puts the grips away; the box stays.
    func endCropBox() {
        document.viewState.cropBoxDraft = nil
        document.viewState.activeCropBox = nil
    }

    /// Shows the grips of a crop box that is already on a cloud.
    func editCropBox(_ cloud: UUID, _ crop: UUID) {
        document.viewState.cropBoxDraft = nil
        document.viewState.activeCropBox = ActiveCropBox(cloud: cloud, crop: crop)
    }

    /// The points of a cloud that pass its crops and its class filter, counted from its file (every level).
    func shownPointCount(_ c: PointCloud) -> Int {
        guard let b = c.bounds(drawingUnit: document.project.linearUnit) else { return 0 }
        var n = 0
        document.pointClouds.visitPoints(in: c, bounds: b.expanded(by: 1)) { _ in n += 1; return true }
        return n
    }
}

/// POINTCLOUDCROPBOX: a crop box round a cloud (or round a window of it), with grips to move, resize and turn it.
final class PointCloudCropBoxCommand: CadCommand {
    static let names = ["POINTCLOUDCROPBOX", "PCCROPBOX", "CROPBOX"]
    static let title = "Crop Box"
    static let help = "Puts a crop box on a point cloud: drag its grips in the plan or 3D view to move, resize and turn it; only what is inside it shows"
    private var first: Point2D?

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard ctx.document.commands.cloudForCropBox() != nil else { ctx.error("No point cloud to crop."); return .done }
        return prompt(ctx)
    }

    private func prompt(_ ctx: CommandContext) -> CommandStep {
        let editing = ctx.document.commands.editedCropBox != nil
        var options = [PromptOption("Fit", "Fit to the cloud")]
        if editing { options += [PromptOption("Invert", "Invert"), PromptOption("Delete", "Delete"), PromptOption("eXit", "eXit (put the grips away)")] }
        return .prompt(Prompt(message: editing ? "Crop box: specify the first corner of a new window" : "Crop box: specify the first corner of a window", kind: .point(base: nil), options: options, defaultValue: "Fit"))
    }

    private func made(_ ctx: CommandContext, _ what: String) -> CommandStep {
        let commands = ctx.document.commands
        if let (c, crop, box) = commands.editedCropBox {
            let u = ctx.project.linearUnit.abbreviation
            ctx.log(String(format: "%@ on \"%@\": %.2f × %.2f × %.2f %@ high%@. %@ points show. Drag its grips in the plan or 3D view: sides and corners resize, the middle moves, the round grip turns; Escape puts them away.",
                           what, c.name, box.length, box.width, box.height, u, crop.inverted ? ", inverted" : "", commands.shownPointCount(commands.shown(ctx.project.pointCloud(id: c.id) ?? c)).formatted()))
        }
        return .done
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        guard let c = commands.cloudForCropBox() else { return .done }
        switch input {
        case .enter, .keyword("Fit"):
            guard first == nil, let box = commands.boxAround(c) else { return .done }
            commands.setCropBox(on: c, box)
            return made(ctx, "Crop box")
        case .keyword("Invert"):
            commands.invertCropBox()
            return made(ctx, "Crop box inverted")
        case .keyword("Delete"):
            commands.deleteCropBox()
            ctx.log("Crop box deleted.")
            return .done
        case .keyword("eXit"):
            commands.endCropBox()
            return .done
        case .point(let w):
            guard let a = first else {
                first = w
                return .prompt(Prompt(message: "Specify the opposite corner", kind: .point(base: w)))
            }
            guard abs(w.x - a.x) > 1e-6, abs(w.y - a.y) > 1e-6 else { ctx.error("The window has no size."); return .done }
            let z = c.elevationRange(drawingUnit: ctx.project.linearUnit)
            commands.setCropBox(on: c, CropBox(around: Bounds2D(minX: min(a.x, w.x), minY: min(a.y, w.y), maxX: max(a.x, w.x), maxY: max(a.y, w.y)), z: z))
            return made(ctx, "Crop box")
        default:
            return .done
        }
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let a = first, let c = cursor else { return [] }
        let b = Point2D(x: c.x, y: a.y), d = Point2D(x: a.x, y: c.y)
        return [.rubber(a, b), .rubber(b, c), .rubber(c, d), .rubber(d, a)]
    }
}

/// The numbers of the crop box being edited, in the cloud's Properties: typed values, Invert, Delete, Done.
struct CropBoxEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands

    /// A number of the box: shows what it is now, and a typed value becomes the box in the drawing.
    private func field(_ label: String, _ get: @escaping (CropBox) -> Double, _ set: @escaping (inout CropBox, Double) -> Void) -> some View {
        NumberField(label: label, value: Binding(get: { commands.editedCropBox.map { get($0.box) } ?? 0 }, set: { v in
            guard var b = commands.editedCropBox?.box, v.isFinite else { return }
            set(&b, v); commands.commitCropBox(b)
        }), format: "%.3f")
    }

    var body: some View {
        if let edited = commands.editedCropBox {
            let unit = document.project.linearUnit.abbreviation
            Section("Crop Box: \(edited.crop.name)") {
                field("Middle E", { $0.center.x }) { $0.center.x = $1 }
                field("Middle N", { $0.center.y }) { $0.center.y = $1 }
                field("Bottom (\(unit))", { $0.bottom }) { b, v in let top = b.top; guard v < top else { return }; b.height = top - v; b.center.z = (top + v) / 2 }
                field("Top (\(unit))", { $0.top }) { b, v in let bottom = b.bottom; guard v > bottom else { return }; b.height = v - bottom; b.center.z = (v + bottom) / 2 }
                field("Length (\(unit))", { $0.length }) { b, v in if v > 0 { b.length = v } }
                field("Width (\(unit))", { $0.width }) { b, v in if v > 0 { b.width = v } }
                field("Turn (°)", { $0.rotation * 180 / .pi }) { $0.rotation = $1 * .pi / 180 }
                HStack {
                    Toggle("Invert", isOn: Binding(get: { commands.editedCropBox?.crop.inverted ?? false }, set: { _ in commands.invertCropBox() }))
                    Spacer()
                    Button("Fit") { if let e = commands.editedCropBox, let b = commands.boxAround(e.cloud) { commands.commitCropBox(b) } }
                    Button("Delete", role: .destructive) { commands.deleteCropBox() }
                    Button("Done") { commands.endCropBox() }
                }
                .controlSize(.small)
            }
        }
    }
}
