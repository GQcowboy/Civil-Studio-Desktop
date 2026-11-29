import SwiftUI
import AppKit
import CivilCore

// Crop boxes: upright boxes in the drawing, each of which crops every point cloud (`Project.cropBoxes`).
// A box is an object of its own: click its outline in the plan view or the 3D view to select it, and its
// grips and its Properties show; Delete removes it. `CropBox` in CivilCore is the box and what dragging each
// grip does to it; this is the command, the box that is selected (`ViewState.activeCropBox`), and the live
// preview while a grip is dragged (`ViewState.cropBoxDraft`): the clouds are drawn with the box as it is
// under the cursor, and the drawing is changed once, when the grip is let go.

extension AppCommands {
    /// The selected crop box, as it now shows: a drag in progress included.
    var editedCropBox: (crop: PointCloudCrop, box: CropBox)? {
        let vs = document.viewState
        guard let crop = document.project.cropBox(id: vs.activeCropBox), let box = crop.box else { return nil }
        return (crop, vs.cropBoxDraft ?? box)
    }

    /// A cloud as it is drawn while a grip of a crop box is being dragged.
    func shown(_ c: PointCloud) -> PointCloud {
        let vs = document.viewState
        guard let draft = vs.cropBoxDraft, let id = vs.activeCropBox else { return c }
        var crops = document.project.drawingCrops
        guard let k = crops.firstIndex(where: { $0.id == id }) else { return c }
        crops[k].setBox(draft)
        return c.cropped(by: crops)
    }

    /// The clouds a new crop box is fitted round: the ones selected, else every one that shows.
    func cloudsForCropBox() -> [PointCloud] {
        let p = document.project, vs = document.viewState
        var picked = vs.selectedRefs.compactMap { r -> PointCloud? in if case .pointCloud(let id) = r { return p.pointCloud(id: id) } else { return nil } }
        if picked.isEmpty, case .pointCloud(let id)? = vs.selection, let c = p.pointCloud(id: id) { picked = [c] }
        return picked.isEmpty ? p.pointClouds.filter { !$0.isUnloaded && p.isLayerVisible($0.layer) } : picked
    }

    /// The elevations a box has to span to hold those clouds whole.
    func elevationsForCropBox() -> ClosedRange<Double>? {
        let unit = document.project.linearUnit
        let ranges = cloudsForCropBox().map { $0.elevationRange(drawingUnit: unit) }
        guard let lo = ranges.map(\.lowerBound).min(), let hi = ranges.map(\.upperBound).max() else { return nil }
        return lo...max(hi, lo + 1e-6)
    }

    /// The box that just holds those clouds.
    func boxAroundClouds() -> CropBox? {
        let unit = document.project.linearUnit
        var b: Bounds2D?
        for c in cloudsForCropBox() { b = Bounds2D.union(b, c.bounds(drawingUnit: unit)) }
        guard let bounds = b, let z = elevationsForCropBox() else { return nil }
        return CropBox(around: bounds, z: z)
    }

    private func changeCropBox(_ name: String, _ id: UUID, _ change: @escaping (inout PointCloudCrop) -> Void) {
        document.mutate(name) { p in
            var boxes = p.cropBoxes
            guard let k = boxes.firstIndex(where: { $0.id == id }) else { return }
            change(&boxes[k])
            p.cropBoxes = boxes
        }
    }

    /// Puts a crop box in the drawing and selects it. With a box already selected, that box is given the
    /// new shape instead of a second one being added.
    func setCropBox(_ box: CropBox) {
        let vs = document.viewState
        vs.cropBoxDraft = nil
        if let id = vs.activeCropBox, document.project.cropBox(id: id) != nil {
            changeCropBox("Crop Box", id) { $0.setBox(box) }
            return
        }
        let names = document.project.cropBoxes.map(\.name)
        var n = names.count + 1
        var name = names.isEmpty ? "Crop Box" : "Crop Box \(n)"
        while names.contains(name) { n += 1; name = "Crop Box \(n)" }
        let crop = PointCloudCrop(name: name, box: box)
        document.mutate("Crop Box") { $0.cropBoxes.append(crop) }
        selectCropBox(crop.id)
    }

    /// A grip was let go (or a number typed): the box in the drawing becomes this one, as one step to undo.
    func commitCropBox(_ box: CropBox) {
        let vs = document.viewState
        vs.cropBoxDraft = nil
        guard let id = vs.activeCropBox, let crop = document.project.cropBox(id: id), crop.box != box else { return }
        changeCropBox("Crop Box", id) { $0.setBox(box) }
    }

    func invertCropBox() {
        guard let (crop, _) = editedCropBox else { return }
        changeCropBox("Invert Crop Box", crop.id) { $0.inverted.toggle() }
    }

    /// Switches a crop box on or off: off, it stays in the drawing and crops nothing.
    func setCropBoxEnabled(_ id: UUID, _ on: Bool) {
        changeCropBox(on ? "Crop Box On" : "Crop Box Off", id) { $0.isEnabled = on }
    }

    func renameCropBox(_ id: UUID, _ name: String) {
        let t = name.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        changeCropBox("Rename Crop Box", id) { $0.name = t }
    }

    /// Deletes the selected crop box (the Delete key, the command, its Properties).
    func deleteCropBox() {
        guard let (crop, _) = editedCropBox else { return }
        document.viewState.activeCropBox = nil; document.viewState.cropBoxDraft = nil
        document.mutate("Delete Crop Box") { p in p.cropBoxes.removeAll { $0.id == crop.id } }
        let message = "\(crop.name) deleted."
        document.viewState.log(message); document.engine.log(message)
    }

    /// Deselects the crop box: its grips go away; the box stays.
    func endCropBox() {
        document.viewState.cropBoxDraft = nil
        if document.viewState.activeCropBox != nil { document.viewState.activeCropBox = nil }
    }

    /// Selects a crop box: its grips show and Properties is its own. Whatever else was selected is let go.
    func selectCropBox(_ id: UUID) {
        let vs = document.viewState
        vs.cropBoxDraft = nil
        if !vs.selectedRefs.isEmpty { vs.selectedRefs = [] }
        if vs.selection != nil { vs.selection = nil }
        vs.activeCropBox = id
    }

    /// The crop boxes there are to pick: every box bar the one selected, while crop boxes are on show
    /// (View ▸ Crop Boxes). They are drawn as thin outlines in the plan and 3D views.
    var idleCropBoxes: [(crop: PointCloudCrop, box: CropBox)] {
        let vs = document.viewState
        guard vs.showCropBoxes else { return [] }
        return document.project.cropBoxes.compactMap { crop in crop.id == vs.activeCropBox ? nil : crop.box.map { (crop, $0) } }
    }

    /// A crop box picked in a view, in the Prospector or by the command: it is selected, and the command
    /// line says what it is.
    func pickCropBox(_ id: UUID) {
        guard let crop = document.project.cropBox(id: id), let box = crop.box else { return }
        selectCropBox(id)
        let message = String(format: "%@: %.2f × %.2f × %.2f %@ high%@%@. Drag its grips to move, resize or turn it; Delete removes it, Escape lets it go.", crop.name, box.length, box.width, box.height,
                             document.project.linearUnit.abbreviation, crop.inverted ? ", inverted" : "", crop.isEnabled ? "" : ", switched off")
        document.viewState.log(message); document.engine.log(message)
    }

    /// The idle crop box whose outline in plan is nearest a point, and how far off it is.
    func cropBoxOutline(nearest w: Point2D) -> (crop: UUID, distance: Double)? {
        var best: (UUID, Double)?
        for (crop, box) in idleCropBoxes {
            let q = box.corners
            for i in 0..<4 {
                let a = q[i], b = q[(i + 1) % 4], ab = b - a
                let l2 = ab.dx * ab.dx + ab.dy * ab.dy
                let t = l2 > 1e-18 ? max(0, min(1, ((w.x - a.x) * ab.dx + (w.y - a.y) * ab.dy) / l2)) : 0
                let d = w.distance(to: a + ab * t)
                if best == nil || d < best!.1 { best = (crop.id, d) }
            }
        }
        return best
    }

    /// The points of a cloud that pass its crops and its class filter, counted from its file (every level).
    func shownPointCount(_ c: PointCloud) -> Int {
        guard let b = c.bounds(drawingUnit: document.project.linearUnit) else { return 0 }
        var n = 0
        document.pointClouds.visitPoints(in: c, bounds: b.expanded(by: 1)) { _ in n += 1; return true }
        return n
    }

    /// How many points show, over every cloud that is loaded, out of how many there are.
    func shownPointCounts() -> (shown: Int, of: Int) {
        var shown = 0, all = 0
        for c in document.project.pointClouds where !c.isUnloaded { shown += shownPointCount(self.shown(c)); all += Int(c.pointCount) }
        return (shown, all)
    }
}

/// POINTCLOUDCROPBOX: a crop box round the clouds (or round a window), with grips to move, resize and turn it.
final class PointCloudCropBoxCommand: CadCommand {
    static let names = ["POINTCLOUDCROPBOX", "PCCROPBOX", "CROPBOX"]
    static let title = "Crop Box"
    static let help = "Puts a crop box in the drawing: it crops every point cloud. Drag its grips in the plan or 3D view to move, resize and turn it; only what is inside it shows"
    private var first: Point2D?
    private var picking = false

    func begin(_ ctx: CommandContext) -> CommandStep {
        guard !ctx.project.pointClouds.isEmpty else { ctx.error("No point cloud to crop."); return .done }
        return prompt(ctx)
    }

    private func prompt(_ ctx: CommandContext) -> CommandStep {
        let editing = ctx.document.commands.editedCropBox != nil
        var options = [PromptOption("Fit", "Fit to the clouds")]
        if ctx.project.cropBoxes.contains(where: { $0.id != ctx.viewState.activeCropBox }) { options.append(PromptOption("Edit", "Edit a box that is there")) }
        if editing { options += [PromptOption("Invert", "Invert"), PromptOption("Delete", "Delete"), PromptOption("X", "eXit (let the box go)")] }
        return .prompt(Prompt(message: editing ? "Crop box: specify the first corner of a new window" : "Crop box: specify the first corner of a window", kind: .point(base: nil), options: options, defaultValue: "Fit"))
    }

    private func made(_ ctx: CommandContext, _ what: String) -> CommandStep {
        let commands = ctx.document.commands
        if let (crop, box) = commands.editedCropBox {
            let u = ctx.project.linearUnit.abbreviation
            let n = commands.shownPointCounts(), clouds = ctx.project.pointClouds.filter { !$0.isUnloaded }.count
            ctx.log(String(format: "%@ \"%@\": %.2f × %.2f × %.2f %@ high%@. %@ of %@ points show in %d cloud%@. Drag its grips in the plan or 3D view: sides and corners resize, the middle moves, the round grip turns; Delete removes it, Escape lets it go.",
                           what, crop.name, box.length, box.width, box.height, u, crop.inverted ? ", inverted" : "", n.shown.formatted(), n.of.formatted(), clouds, clouds == 1 ? "" : "s"))
        }
        return .done
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        let commands = ctx.document.commands
        switch input {
        case .enter, .keyword("Fit"):
            guard first == nil, let box = commands.boxAroundClouds() else { return .done }
            commands.setCropBox(box)
            return made(ctx, "Crop box")
        case .keyword("Edit"):
            // One other box is the one; with more, the one whose outline is picked.
            let others = ctx.project.cropBoxes.filter { $0.id != ctx.viewState.activeCropBox && $0.box != nil }
            guard !others.isEmpty else { ctx.error("No other crop box to edit."); return .done }
            if others.count == 1 { commands.pickCropBox(others[0].id); return .done }
            picking = true
            return .prompt(Prompt(message: "Pick the crop box to edit (on its outline)", kind: .point(base: nil)))
        case .point(let w) where picking:
            // Hidden outlines can still be picked by place: the nearest box of them all.
            var best: (UUID, Double)?
            for crop in ctx.project.cropBoxes where crop.id != ctx.viewState.activeCropBox {
                guard let q = crop.box?.corners else { continue }
                for i in 0..<4 {
                    let a = q[i], ab = q[(i + 1) % 4] - a, l2 = ab.dx * ab.dx + ab.dy * ab.dy
                    let t = l2 > 1e-18 ? max(0, min(1, ((w.x - a.x) * ab.dx + (w.y - a.y) * ab.dy) / l2)) : 0
                    let d = w.distance(to: a + ab * t)
                    if best == nil || d < best!.1 { best = (crop.id, d) }
                }
            }
            if let hit = best { commands.pickCropBox(hit.0) }
            return .done
        case .keyword("Invert"):
            commands.invertCropBox()
            return made(ctx, commands.editedCropBox?.crop.inverted == true ? "Crop box inverted:" : "Crop box keeps its inside again:")
        case .keyword("Delete"):
            commands.deleteCropBox()
            return .done
        case .keyword("X"):
            commands.endCropBox()
            return .done
        case .point(let w):
            guard let a = first else {
                first = w
                return .prompt(Prompt(message: "Specify the opposite corner", kind: .point(base: w)))
            }
            guard abs(w.x - a.x) > 1e-6, abs(w.y - a.y) > 1e-6, let z = commands.elevationsForCropBox() else { ctx.error("The window has no size."); return .done }
            commands.setCropBox(CropBox(around: Bounds2D(minX: min(a.x, w.x), minY: min(a.y, w.y), maxX: max(a.x, w.x), maxY: max(a.y, w.y)), z: z))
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

/// CROPBOXDISPLAY: whether crop boxes are on show (View ▸ Crop Boxes). Hidden, they still crop.
final class CropBoxDisplayCommand: CadCommand {
    static let names = ["CROPBOXDISPLAY", "CROPBOXES", "SHOWCROPBOXES"]
    static let title = "Show Crop Boxes"
    static let help = "Shows or hides the outlines of the crop boxes in the plan and 3D views; hidden, they still crop"
    static let isTransparent = true
    func begin(_ ctx: CommandContext) -> CommandStep { .prompt(Prompt(message: "Show crop boxes", kind: .keyword, options: [PromptOption("ON", "ON"), PromptOption("OFF", "OFF")], defaultValue: ctx.viewState.showCropBoxes ? "ON" : "OFF")) }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .keyword(let k) = input { ctx.viewState.showCropBoxes = k == "ON" }
        let n = ctx.project.cropBoxes.count
        ctx.log("Crop boxes \(ctx.viewState.showCropBoxes ? "shown" : "hidden") (\(n) in the drawing\(ctx.viewState.showCropBoxes ? "" : "; they still crop")).")
        return .done
    }
}

/// A crop box's own Properties: what it is called, its numbers to type over, whether it is on, Invert, Fit,
/// Delete. Shown while a crop box is selected.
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
            let clouds = document.project.pointClouds.filter { !$0.isUnloaded }.count
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("Crop Box")
                Text(clouds == 1 ? "Crops the point cloud." : "Crops all \(clouds) point clouds.").font(.caption).foregroundStyle(.secondary)
                Form {
                    TextField("Name", text: Binding(get: { edited.crop.name }, set: { commands.renameCropBox(edited.crop.id, $0) }))
                    Toggle("On", isOn: Binding(get: { edited.crop.isEnabled }, set: { commands.setCropBoxEnabled(edited.crop.id, $0) }))
                        .help("Off, the box stays in the drawing and crops nothing")
                    Toggle("Invert (hide what is inside)", isOn: Binding(get: { commands.editedCropBox?.crop.inverted ?? false }, set: { _ in commands.invertCropBox() }))
                    field("Middle E", { $0.center.x }) { $0.center.x = $1 }
                    field("Middle N", { $0.center.y }) { $0.center.y = $1 }
                    field("Bottom (\(unit))", { $0.bottom }) { b, v in let top = b.top; guard v < top else { return }; b.height = top - v; b.center.z = (top + v) / 2 }
                    field("Top (\(unit))", { $0.top }) { b, v in let bottom = b.bottom; guard v > bottom else { return }; b.height = v - bottom; b.center.z = (v + bottom) / 2 }
                    field("Length (\(unit))", { $0.length }) { b, v in if v > 0 { b.length = v } }
                    field("Width (\(unit))", { $0.width }) { b, v in if v > 0 { b.width = v } }
                    field("Turn (°)", { $0.rotation * 180 / .pi }) { $0.rotation = $1 * .pi / 180 }
                }
                .formStyle(.grouped).scrollDisabled(true)
                HStack {
                    Button("Fit") { if let b = commands.boxAroundClouds() { commands.commitCropBox(b) } }.help("Back to a box that just holds the clouds")
                    Button("Delete", role: .destructive) { commands.deleteCropBox() }
                    Spacer()
                    Button("Done") { commands.endCropBox() }
                }
                .controlSize(.small)
                Text("Drag its grips in the plan or 3D view. With several boxes, what shows is what is inside all of them, less what is inside an inverted one. Delete removes this box; Escape lets it go.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// POINTCLOUDCROPS: the dialog that lists every crop, to switch each off and on, invert it or remove it.
final class PointCloudCropsCommand: CadCommand {
    static let names = ["POINTCLOUDCROPS", "PCCROPS", "CROPS", "CROPMANAGER"]
    static let title = "Point Cloud Crops"
    static let help = "Lists the crop boxes and crop boundaries: switch each off and on, invert it, remove it, or remove them all"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.present(.pointCloudCrops); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// Point Cloud Crops: every crop in one place. The drawing's crop boxes and boundaries (each crops every
/// cloud), and the pieces selected out of single clouds, each with a switch, Invert and a bin; new crops
/// and the uncrop buttons below. It floats beside the drawing and follows it.
struct PointCloudCropsSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

    private var p: Project { document.project }

    /// Starts a command in the drawing, with the keyboard handed back to it for the points to pick.
    private func start(_ lines: [String]) {
        FloatingPanelController.focusDrawing()
        guard let first = lines.first else { return }
        document.engine.run(first)
        for l in lines.dropFirst() { document.engine.inputText = l; document.engine.submit() }
    }

    private func what(_ crop: PointCloudCrop) -> String {
        let u = p.linearUnit.abbreviation
        if let b = crop.box { return String(format: "Box, %.1f × %.1f × %.1f %@", b.length, b.width, b.height, u) }
        if let v = crop.volume { return "Selected piece, \(v.pieces.count) shape\(v.pieces.count == 1 ? "" : "s")" }
        var s = "Boundary, \(crop.vertices.count) vertices"
        if crop.minZ != nil || crop.maxZ != nil { s += String(format: ", Z %@ to %@", crop.minZ.map { String(format: "%.2f", $0) } ?? "bottom", crop.maxZ.map { String(format: "%.2f", $0) } ?? "top") }
        return s
    }

    /// One crop: its switch, what it is, Invert, and (a box) Select, then the bin.
    @ViewBuilder private func row(_ crop: PointCloudCrop, cloud: UUID?) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { crop.isEnabled }, set: { on in var n = crop; n.isEnabled = on; commands.updatePointCloudCrop(cloud ?? crop.id, n) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini).help(crop.isEnabled ? "Switch this crop off: it stays, and crops nothing" : "Switch this crop on")
            Image(systemName: crop.box != nil ? "cube.transparent" : (crop.volume != nil ? "scissors" : "skew")).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(crop.name).fontWeight(viewState.activeCropBox == crop.id ? .semibold : .regular)
                Text(what(crop)).font(.caption).foregroundStyle(.secondary)
            }
            .opacity(crop.isEnabled ? 1 : 0.5)
            Spacer(minLength: 8)
            Toggle("Invert", isOn: Binding(get: { crop.inverted }, set: { v in var n = crop; n.inverted = v; commands.updatePointCloudCrop(cloud ?? crop.id, n) }))
                .toggleStyle(.checkbox).controlSize(.small).help("Hide what is inside instead of what is outside")
            if crop.box != nil {
                Button("Select") { commands.pickCropBox(crop.id) }.controlSize(.small).help("Select the box in the drawing: its grips come out and Properties is its own")
            }
            Button(role: .destructive) { commands.removePointCloudCrop(cloud ?? crop.id, crop.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove this crop")
        }
    }

    var body: some View {
        let shared = p.cropBoxes + p.cropBoundaries
        let pieces = p.pointClouds.flatMap { c in c.ownCrops.map { (cloud: c, crop: $0) } }
        VStack(alignment: .leading, spacing: 10) {
            Text("Point Cloud Crops").font(.title3).fontWeight(.semibold)
            Text(p.pointClouds.count == 1 ? "What shows of the cloud is what is inside every crop that is on, less what is inside an inverted one."
                 : "Boxes and boundaries crop all \(p.pointClouds.count) point clouds. What shows is what is inside every crop that is on, less what is inside an inverted one.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if shared.isEmpty && pieces.isEmpty {
                Text("No crops. Crop Box puts a box with grips round the clouds; a boundary is a rectangle, polygon or circle in plan, or elevation limits.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(shared) { crop in row(crop, cloud: nil) }
                        if !pieces.isEmpty {
                            Divider()
                            Text("Pieces selected out of one cloud").font(.caption).foregroundStyle(.secondary)
                            ForEach(pieces, id: \.crop.id) { item in
                                VStack(alignment: .leading, spacing: 1) {
                                    row(item.crop, cloud: item.cloud.id)
                                    Text("of \(item.cloud.name)").font(.caption2).foregroundStyle(.tertiary).padding(.leading, 62)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 60, maxHeight: 300)
            }
            Divider()
            HStack {
                Button("Crop Box") { start(["POINTCLOUDCROPBOX"]) }.help("A new box round the clouds (Return), or round a window picked in the plan view")
                Menu("New Boundary") {
                    Button("Rectangular") { start(["POINTCLOUDCROP", "R"]) }
                    Button("Polygonal") { start(["POINTCLOUDCROP", "P"]) }
                    Button("Circular") { start(["POINTCLOUDCROP", "C"]) }
                    Button("Elevation Limits") { start(["POINTCLOUDCROP", "E"]) }
                }.fixedSize()
                Spacer()
                Toggle("Show crop boxes", isOn: $viewState.showCropBoxes).toggleStyle(.checkbox).help("The boxes' outlines in the plan and 3D views. Hidden, they still crop")
            }
            HStack {
                Button("All On") { setAll(true) }.disabled(shared.allSatisfy(\.isEnabled) && pieces.allSatisfy(\.crop.isEnabled))
                Button("All Off") { setAll(false) }.disabled(!shared.contains(where: \.isEnabled) && !pieces.contains(where: \.crop.isEnabled))
                    .help("Every crop stays in the drawing and crops nothing: the whole of every cloud shows")
                Spacer()
                Button("Uncrop Last") { commands.removeLastCropBoundary() }.disabled(p.cropBoundaries.isEmpty).help("Removes the boundary made last")
                Button("Uncrop All", role: .destructive) { uncropAll() }.disabled(shared.isEmpty && pieces.isEmpty).help("Removes every box, boundary and selected piece: the whole of every cloud shows. One step to undo")
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func setAll(_ on: Bool) {
        document.mutate(on ? "Crops On" : "Crops Off") { p in
            var all = p.drawingCrops
            for k in all.indices { all[k].isEnabled = on }
            p.drawingCrops = all
            for i in p.pointClouds.indices { for k in p.pointClouds[i].crops.indices { p.pointClouds[i].crops[k].isEnabled = on } }
        }
    }

    private func uncropAll() {
        viewState.cropBoxDraft = nil
        if viewState.activeCropBox != nil { viewState.activeCropBox = nil }
        document.mutate("Uncrop All") { p in
            p.drawingCrops = []
            for i in p.pointClouds.indices { p.pointClouds[i].crops.removeAll() }
        }
        let message = "Every crop removed: the whole of every cloud shows."
        viewState.log(message); document.engine.log(message)
    }
}
