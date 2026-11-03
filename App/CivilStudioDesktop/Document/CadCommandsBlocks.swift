import Foundation
import AppKit
import CivilCore

// Block commands (AutoCAD's Insert tab ▸ Block / Block Definition panels):
// BLOCK, INSERT, BEDIT / BSAVE / BCLOSE, ATTDEF, EATTEDIT, BATTMAN, WBLOCK,
// PURGE. Block references are ordinary entities (`EntityGeometry.insert`), so
// MOVE/COPY/ROTATE/SCALE/MIRROR/ERASE, grips, layers and undo already apply.

/// BLOCK / -BLOCK: name, base point, objects → a block definition.
final class BlockCommand: SelectionCommandBase, CadCommand {
    static let names = ["BLOCK", "B", "-BLOCK", "-B", "BMAKE"]
    static let title = "Create Block"
    static let help = "Creates a block definition from selected objects: name, base point, objects, then Retain/Convert/Delete the originals"
    private enum Stage { case name, redefine, base, select, disposition }
    private var stage = Stage.name
    private var name = ""
    private var base: Point2D?
    private var preselected: [EntityRef] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        preselected = ctx.pickFirst.filter { !ctx.isLocked($0) }
        ctx.viewState.selectedRefs = []
        return .prompt(Prompt(message: "Enter block name", kind: .text, options: [PromptOption("?", "?")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.name, .keyword("?")):
            let names = ctx.project.namedBlocks
            ctx.log(names.isEmpty ? "No blocks defined." : "Defined blocks: " + names.map { "\($0.name) (\(ctx.project.insertCount(of: $0.id)))" }.joined(separator: ", "))
            return .prompt(Prompt(message: "Enter block name", kind: .text, options: [PromptOption("?", "?")]))
        case (.name, .text(let t)):
            let trimmed = t.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("*") else { ctx.error("Invalid block name."); return .prompt(Prompt(message: "Enter block name", kind: .text)) }
            name = trimmed
            if ctx.project.block(named: trimmed) != nil {
                stage = .redefine
                return .prompt(Prompt(message: "Block \"\(trimmed)\" already exists. Redefine it?", kind: .keyword, options: [PromptOption("Y", "Yes"), PromptOption("N", "No")], defaultValue: "N"))
            }
            stage = .base
            return .prompt(Prompt(message: "Specify insertion base point", kind: .point(base: nil)))
        case (.redefine, .keyword("Y")):
            stage = .base
            return .prompt(Prompt(message: "Specify insertion base point", kind: .point(base: nil)))
        case (.redefine, _):
            stage = .name
            return .prompt(Prompt(message: "Enter block name", kind: .text, options: [PromptOption("?", "?")]))
        case (.base, .point(let p)):
            base = p
            if !preselected.isEmpty { refs = preselected; return disposition(ctx) }
            stage = .select
            return .prompt(Prompt(message: "Select objects", kind: .selection))
        case (.select, .selection(let r)):
            refs = r
            return disposition(ctx)
        case (.disposition, .keyword(let k)):
            return finish(k, ctx)
        case (.disposition, .enter):
            return finish("C", ctx)
        case (_, .enter):
            return .done
        default:
            break
        }
        return .done
    }

    private func disposition(_ ctx: CommandContext) -> CommandStep {
        guard !refs.isEmpty else { ctx.error("No objects selected."); return .done }
        stage = .disposition
        return .prompt(Prompt(message: "\(refs.count) object(s) found. Originals", kind: .keyword, options: [PromptOption("R", "Retain"), PromptOption("C", "Convert to block"), PromptOption("D", "Delete")], defaultValue: "Convert"))
    }

    private func finish(_ k: String, _ ctx: CommandContext) -> CommandStep {
        guard let base else { return .done }
        let source = CommandSupport.ghosts(refs, ctx.document)
        let name = self.name
        let r = refs
        var newID: UUID?
        ctx.edit { p in
            var def = BlockResolver.define(name: name, basePoint: base, from: source)
            def.description = p.block(named: name)?.description ?? ""
            for e in def.entities { p.ensureLayer(e.layer) }
            let id = p.defineBlock(def)
            newID = id
            if k == "D" || k == "C" { CommandSupport.erase(r, in: &p) }
            if k == "C" { p.insertBlock(id, at: BlockPlacement(position: base), layer: p.currentLayer) }
        }
        if let id = newID, k == "C", let e = ctx.project.entities.last, e.geometry.blockID == id { ctx.engine.noteCreated(e.id); ctx.viewState.selectedRefs = [.drawing(e.id)] }
        else { ctx.viewState.selectedRefs = [] }
        let def = ctx.project.block(named: name)
        ctx.log("Block \"\(name)\" defined with \(def?.entities.count ?? 0) object(s)\(def.map { $0.attributes.isEmpty ? "" : " and \($0.attributes.count) attribute(s)" } ?? "")."+(k == "C" ? " Originals converted to a reference." : k == "D" ? " Originals deleted." : ""))
        return .done
    }
}

/// INSERT / I: places a block reference with scale, rotation and attribute values.
final class InsertCommand: CadCommand {
    static let names = ["INSERT", "I", "DDINSERT", "CLASSICINSERT", "-INSERT"]
    static let title = "Insert Block"
    static let help = "Inserts a block reference: block name (or File… to insert another drawing as a block), insertion point, scale, rotation and attribute values"
    /// Set by the Insert Block sheet so the command starts at the insertion point.
    static var preset: (blockID: UUID, scale: Vector2D, rotation: Double, explode: Bool)?
    static var lastBlockName = ""

    private enum Stage { case name, point, presetScale, presetRotation, scale, scaleX, scaleY, rotation, attributes }
    private var stage = Stage.name
    private var blockID: UUID?
    private var position: Point2D?
    private var scale = Vector2D(dx: 1, dy: 1)
    private var rotation = 0.0
    private var explodeAfter = false
    private var values: [AttributeValue] = []
    private var pendingAttributes: [AttributeDefinition] = []

    func begin(_ ctx: CommandContext) -> CommandStep {
        if let pre = InsertCommand.preset {
            InsertCommand.preset = nil
            blockID = pre.blockID; scale = pre.scale; rotation = pre.rotation; explodeAfter = pre.explode
            return pointPrompt(ctx)
        }
        return namePrompt(ctx)
    }

    private func namePrompt(_ ctx: CommandContext) -> CommandStep {
        let names = ctx.project.namedBlocks.map(\.name)
        let def = names.contains(InsertCommand.lastBlockName) ? InsertCommand.lastBlockName : names.first
        stage = .name
        return .prompt(Prompt(message: "Enter block name", kind: .text, options: [PromptOption("?", "?"), PromptOption("F", "File…")], defaultValue: def))
    }

    private func pointPrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .point
        return .prompt(Prompt(message: "Specify insertion point", kind: .point(base: nil), options: [PromptOption("S", "Scale"), PromptOption("R", "Rotation")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.name, .keyword("?")):
            let names = ctx.project.namedBlocks
            ctx.log(names.isEmpty ? "No blocks defined. Use BLOCK to create one or File to insert a drawing." : "Defined blocks: " + names.map(\.name).joined(separator: ", "))
            return namePrompt(ctx)
        case (.name, .keyword("F")):
            guard let id = ctx.document.commands.importBlockFromFile() else { return namePrompt(ctx) }
            blockID = id
            return pointPrompt(ctx)
        case (.name, .text(let t)):
            guard let def = ctx.project.block(named: t.trimmingCharacters(in: .whitespaces)) else { ctx.error("Block \"\(t)\" not found."); return namePrompt(ctx) }
            blockID = def.id; InsertCommand.lastBlockName = def.name
            return pointPrompt(ctx)
        case (.name, .enter):
            guard let def = ctx.project.block(named: InsertCommand.lastBlockName) ?? ctx.project.namedBlocks.first else { ctx.error("No blocks defined."); return .done }
            blockID = def.id; InsertCommand.lastBlockName = def.name
            return pointPrompt(ctx)
        case (.point, .keyword("S")):
            stage = .presetScale
            return .prompt(Prompt(message: "Specify scale factor for XY axes", kind: .real, defaultValue: ctx.fmt(scale.dx)))
        case (.point, .keyword("R")):
            stage = .presetRotation
            return .prompt(Prompt(message: "Specify rotation angle", kind: .angle(base: nil), defaultValue: String(format: "%.4f", rotation * 180 / .pi)))
        case (.presetScale, .number(let v)):
            if v != 0 { scale = Vector2D(dx: v, dy: v) }
            return pointPrompt(ctx)
        case (.presetScale, .enter), (.presetRotation, .enter):
            return pointPrompt(ctx)
        case (.presetRotation, .number(let v)):
            rotation = v * .pi / 180
            return pointPrompt(ctx)
        case (.point, .point(let p)):
            position = p
            stage = .scale
            return .prompt(Prompt(message: "Enter X scale factor", kind: .real, options: [PromptOption("XYZ", "XYZ")], defaultValue: ctx.fmt(scale.dx)))
        case (.scale, .keyword("XYZ")):
            stage = .scaleX
            return .prompt(Prompt(message: "Specify X scale factor", kind: .real, defaultValue: ctx.fmt(scale.dx)))
        case (.scaleX, .number(let v)) where v != 0:
            scale.dx = v
            stage = .scaleY
            return .prompt(Prompt(message: "Specify Y scale factor", kind: .real, defaultValue: ctx.fmt(v)))
        case (.scaleX, .enter):
            stage = .scaleY
            return .prompt(Prompt(message: "Specify Y scale factor", kind: .real, defaultValue: ctx.fmt(scale.dx)))
        case (.scale, .number(let v)):
            guard v != 0 else { ctx.error("Scale cannot be zero."); return .prompt(Prompt(message: "Enter X scale factor", kind: .real, options: [PromptOption("XYZ", "XYZ")], defaultValue: ctx.fmt(scale.dx))) }
            scale = Vector2D(dx: v, dy: v)
            return rotationPrompt(ctx)
        case (.scale, .enter):
            return rotationPrompt(ctx)
        case (.scaleY, .number(let v)):
            if v != 0 { scale.dy = v }
            return rotationPrompt(ctx)
        case (.scaleY, .enter):
            scale.dy = scale.dx
            return rotationPrompt(ctx)
        case (.rotation, .number(let deg)):
            rotation = deg * .pi / 180
            return attributesOrFinish(ctx)
        case (.rotation, .point(let p)):
            if let pos = position { rotation = (p - pos).angle }
            return attributesOrFinish(ctx)
        case (.rotation, .enter):
            return attributesOrFinish(ctx)
        case (.attributes, .text(let t)):
            if let a = pendingAttributes.first { values.append(AttributeValue(tag: a.tag, value: t)); pendingAttributes.removeFirst() }
            return attributesOrFinish(ctx)
        case (.attributes, .enter):
            if let a = pendingAttributes.first { values.append(AttributeValue(tag: a.tag, value: a.defaultValue)); pendingAttributes.removeFirst() }
            return attributesOrFinish(ctx)
        case (_, .enter):
            return .done
        default:
            break
        }
        return .done
    }

    private func rotationPrompt(_ ctx: CommandContext) -> CommandStep {
        stage = .rotation
        return .prompt(Prompt(message: "Specify rotation angle", kind: .angle(base: position), defaultValue: String(format: "%.4f", rotation * 180 / .pi)))
    }

    private func attributesOrFinish(_ ctx: CommandContext) -> CommandStep {
        if stage != .attributes {
            stage = .attributes
            pendingAttributes = ctx.project.block(id: blockID)?.attributes.filter { !$0.isConstant } ?? []
            values = ctx.project.block(id: blockID)?.attributes.filter(\.isConstant).map { AttributeValue(tag: $0.tag, value: $0.defaultValue) } ?? []
        }
        if let a = pendingAttributes.first {
            return .prompt(Prompt(message: a.prompt.isEmpty ? "Enter \(a.tag)" : a.prompt, kind: .text, defaultValue: a.defaultValue))
        }
        return finish(ctx)
    }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        guard let blockID, let position else { return .done }
        let placement = BlockPlacement(position: position, scale: scale, rotation: rotation)
        let vals = values, explode = explodeAfter
        var created: [EntityRef] = []
        ctx.edit { p in
            guard let e = p.insertBlock(blockID, at: placement, attributes: vals) else { return }
            if explode {
                let parts = BlockResolver.explode(e, in: p)
                p.entities.removeAll { $0.id == e.id }
                p.entities.append(contentsOf: parts)
                created = parts.map { .drawing($0.id) }
            } else {
                created = [.drawing(e.id)]
            }
        }
        for c in created { if let id = c.drawingID { ctx.engine.noteCreated(id) } }
        ctx.viewState.selectedRefs = created
        let name = ctx.project.block(id: blockID)?.name ?? "?"
        ctx.log(explode ? "Block \"\(name)\" inserted and exploded into \(created.count) object(s)." : String(format: "Block \"%@\" inserted at %@, scale %.3f × %.3f, rotation %.2f°.", name, ctx.fmtPoint(position), scale.dx, scale.dy, rotation * 180 / .pi))
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard let blockID, stage == .point || stage == .rotation, let p = position ?? cursor else { return [] }
        var rot = rotation
        if stage == .rotation, let pos = position, let c = cursor, c.distance(to: pos) > 1e-9 { rot = (c - pos).angle }
        let ghost = DrawingEntity(layer: ctx.project.currentLayer, geometry: .insert(block: blockID, placement: BlockPlacement(position: p, scale: scale, rotation: rot), attributes: ctx.project.block(id: blockID)?.defaultAttributeValues ?? []))
        return BlockResolver.resolve(ghost, in: ctx.project).map { .entity($0) } + [.marker(p)]
    }
}

/// BEDIT: opens a block for editing in place of model space.
final class BlockEditCommand: CadCommand {
    static let names = ["BEDIT", "BE", "REFEDIT"]
    static let title = "Block Editor"
    static let help = "Opens a block definition in the Block Editor: model space is set aside and the block's objects are edited with the normal commands; BSAVE writes them back, BCLOSE leaves"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if ctx.viewState.blockEdit != nil { ctx.error("The Block Editor is already open (BSAVE or BCLOSE first)."); return .done }
        // A selected block reference opens its block straight away.
        if ctx.pickFirst.count == 1, let e = ctx.entity(ctx.pickFirst[0]), let id = e.geometry.blockID, let def = ctx.project.block(id: id) {
            ctx.document.commands.beginBlockEdit(def.id)
            return .done
        }
        let names = ctx.project.namedBlocks.map(\.name)
        guard !names.isEmpty else { ctx.error("No blocks defined. Use BLOCK to create one."); return .done }
        return .prompt(Prompt(message: "Enter block name to edit", kind: .text, options: [PromptOption("?", "?")], defaultValue: names.first))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("?"):
            ctx.log("Defined blocks: " + ctx.project.namedBlocks.map(\.name).joined(separator: ", "))
            return .prompt(Prompt(message: "Enter block name to edit", kind: .text))
        case .text(let t):
            guard let def = ctx.project.block(named: t.trimmingCharacters(in: .whitespaces)) else { ctx.error("Block \"\(t)\" not found."); return .done }
            ctx.document.commands.beginBlockEdit(def.id)
        case .enter:
            if let def = ctx.project.namedBlocks.first { ctx.document.commands.beginBlockEdit(def.id) }
        default: break
        }
        return .done
    }
}

final class BlockSaveCommand: CadCommand {
    static let names = ["BSAVE"]
    static let title = "Save Block"
    static let help = "Saves the Block Editor's objects back into the block definition"
    func begin(_ ctx: CommandContext) -> CommandStep { ctx.document.commands.saveBlockEdit(); return .done }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

final class BlockCloseCommand: CadCommand {
    static let names = ["BCLOSE"]
    static let title = "Close Block Editor"
    static let help = "Closes the Block Editor, asking whether to save changes"
    func begin(_ ctx: CommandContext) -> CommandStep {
        guard let s = ctx.viewState.blockEdit else { ctx.error("The Block Editor is not open."); return .done }
        if s.opened == ctx.project.entities { ctx.document.commands.closeBlockEdit(save: false); return .done }
        return .prompt(Prompt(message: "Save changes to block \"\(s.name)\"?", kind: .keyword, options: [PromptOption("Y", "Yes"), PromptOption("N", "No"), PromptOption("C", "Cancel")], defaultValue: "Yes"))
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("N"): ctx.document.commands.closeBlockEdit(save: false)
        case .keyword("C"): break
        default: ctx.document.commands.closeBlockEdit(save: true)
        }
        return .done
    }
}

/// ATTDEF: an attribute definition that BLOCK turns into a block attribute.
final class AttDefCommand: CadCommand {
    static let names = ["ATTDEF", "ATT", "-ATTDEF", "DDATTDEF"]
    static let title = "Define Attribute"
    static let help = "Creates an attribute definition (tag, prompt, default) that becomes a fill-in text slot when the objects are made into a block"
    private enum Stage { case tag, prompt, value, point, height, rotation }
    private var stage = Stage.tag
    private var def = AttributeDefinition(tag: "TAG")
    static var lastHeight = 2.5

    func begin(_ ctx: CommandContext) -> CommandStep { tagPrompt() }

    private func tagPrompt() -> CommandStep {
        stage = .tag
        return .prompt(Prompt(message: "Enter attribute tag name\(def.isInvisible ? " (Invisible)" : "")\(def.isConstant ? " (Constant)" : "")", kind: .text, options: [PromptOption("I", "Invisible"), PromptOption("C", "Constant")]))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch (stage, input) {
        case (.tag, .keyword("I")): def.isInvisible.toggle(); return tagPrompt()
        case (.tag, .keyword("C")): def.isConstant.toggle(); return tagPrompt()
        case (.tag, .text(let t)):
            let tag = AttributeDefinition.normalized(t.trimmingCharacters(in: .whitespaces))
            guard !tag.isEmpty else { return tagPrompt() }
            def.tag = tag
            stage = .prompt
            return .prompt(Prompt(message: "Enter attribute prompt", kind: .text, defaultValue: tag))
        case (.prompt, .text(let t)): def.prompt = t; return valuePrompt()
        case (.prompt, .enter): def.prompt = def.tag; return valuePrompt()
        case (.value, .text(let t)): def.defaultValue = t; return pointPrompt()
        case (.value, .enter): return pointPrompt()
        case (.point, .point(let p)):
            def.insertion = p
            stage = .height
            return .prompt(Prompt(message: "Specify height", kind: .distance(base: p), defaultValue: ctx.fmt(AttDefCommand.lastHeight)))
        case (.height, .number(let h)) where h > 0: def.height = h; AttDefCommand.lastHeight = h; return rotationPrompt()
        case (.height, .point(let q)): def.height = max(q.distance(to: def.insertion), 1e-6); AttDefCommand.lastHeight = def.height; return rotationPrompt()
        case (.height, .enter): def.height = AttDefCommand.lastHeight; return rotationPrompt()
        case (.rotation, .number(let deg)): def.rotation = deg * .pi / 180; return finish(ctx)
        case (.rotation, .point(let q)): def.rotation = (q - def.insertion).angle; return finish(ctx)
        case (.rotation, .enter): return finish(ctx)
        case (_, .enter): return .done
        default: break
        }
        return .done
    }

    private func valuePrompt() -> CommandStep { stage = .value; return .prompt(Prompt(message: "Enter default attribute value", kind: .text, defaultValue: "")) }
    private func pointPrompt() -> CommandStep { stage = .point; return .prompt(Prompt(message: "Specify start point of attribute text", kind: .point(base: nil))) }
    private func rotationPrompt() -> CommandStep { stage = .rotation; return .prompt(Prompt(message: "Specify rotation angle of text", kind: .angle(base: def.insertion), defaultValue: "0")) }

    private func finish(_ ctx: CommandContext) -> CommandStep {
        let d = def
        var id: UUID?
        ctx.edit { p in id = p.addEntity(.attributeDefinition(d)).id }
        if let id { ctx.engine.noteCreated(id) }
        ctx.log("Attribute \(d.tag) defined\(ctx.viewState.blockEdit == nil ? "; select it with the block's objects when you run BLOCK." : ".")")
        return .done
    }

    func preview(cursor: Point2D?, _ ctx: CommandContext) -> [PreviewShape] {
        guard stage == .point || stage == .rotation, let c = cursor else { return [] }
        let p = stage == .point ? c : def.insertion
        let rot = stage == .rotation && c.distance(to: def.insertion) > 1e-9 ? (c - def.insertion).angle : def.rotation
        return [.entity(DrawingEntity(geometry: .text(insertion: p, height: def.height > 0 ? def.height : AttDefCommand.lastHeight, rotation: rot, value: def.tag)))]
    }
}

/// EATTEDIT: edit one reference's attribute values.
final class EditAttributesCommand: CadCommand {
    static let names = ["EATTEDIT", "ATTEDIT", "-ATTEDIT", "DDATTE"]
    static let title = "Edit Attributes"
    static let help = "Edits the attribute values of a block reference"

    func begin(_ ctx: CommandContext) -> CommandStep {
        if ctx.pickFirst.count == 1, let e = ctx.entity(ctx.pickFirst[0]), e.geometry.isInsert { return open(e, ctx) }
        return .prompt(Prompt(message: "Select block reference", kind: .pick))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        if case .pick(let ref, _) = input, let e = ctx.entity(ref) { return open(e, ctx) }
        return .done
    }

    private func open(_ e: DrawingEntity, _ ctx: CommandContext) -> CommandStep {
        guard case .insert(let b, _, _) = e.geometry else { ctx.error("That is not a block reference."); return .done }
        guard let def = ctx.project.block(id: b), !def.attributes.isEmpty else { ctx.error("The block has no attributes."); return .done }
        ctx.viewState.selectedRefs = [.drawing(e.id)]
        ctx.document.commands.present(.editAttributes(e.id))
        return .done
    }
}

/// BATTMAN: the Block Attribute Manager sheet.
final class BlockAttributeManagerCommand: CadCommand {
    static let names = ["BATTMAN", "ATTSYNC"]
    static let title = "Block Attribute Manager"
    static let help = "Adds, renames, reorders or removes a block's attribute definitions and syncs its references"
    func begin(_ ctx: CommandContext) -> CommandStep {
        var id: UUID? = nil
        if ctx.pickFirst.count == 1, let e = ctx.entity(ctx.pickFirst[0]) { id = e.geometry.blockID }
        if case .block(let b)? = ctx.viewState.selection { id = b }
        guard !ctx.project.namedBlocks.isEmpty else { ctx.error("No blocks defined."); return .done }
        ctx.document.commands.present(.blockAttributes(id ?? ctx.project.namedBlocks[0].id))
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}

/// WBLOCK: writes a block (or the selection) to its own .civil drawing.
final class WriteBlockCommand: CadCommand {
    static let names = ["WBLOCK", "W", "-WBLOCK"]
    static let title = "Write Block"
    static let help = "Writes a block definition, or the selected objects, to a .civil file that INSERT ▸ File can bring into other drawings"

    func begin(_ ctx: CommandContext) -> CommandStep {
        let pre = ctx.pickFirst
        if !pre.isEmpty {
            ctx.viewState.selectedRefs = []
            ctx.document.commands.writeBlock(selection: pre)
            return .done
        }
        return .prompt(Prompt(message: "Enter block name to write", kind: .text, options: [PromptOption("?", "?"), PromptOption("O", "Objects")], defaultValue: ctx.project.namedBlocks.first?.name))
    }

    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep {
        switch input {
        case .keyword("?"):
            ctx.log("Defined blocks: " + ctx.project.namedBlocks.map(\.name).joined(separator: ", "))
            return .prompt(Prompt(message: "Enter block name to write", kind: .text))
        case .keyword("O"):
            return .prompt(Prompt(message: "Select objects", kind: .selection))
        case .selection(let r):
            ctx.document.commands.writeBlock(selection: r)
        case .text(let t):
            guard let def = ctx.project.block(named: t.trimmingCharacters(in: .whitespaces)) else { ctx.error("Block \"\(t)\" not found."); return .done }
            ctx.document.commands.writeBlock(blockID: def.id)
        case .enter:
            if let def = ctx.project.namedBlocks.first { ctx.document.commands.writeBlock(blockID: def.id) }
        default: break
        }
        return .done
    }
}

/// PURGE (blocks): removes unreferenced block definitions.
final class PurgeCommand: CadCommand {
    static let names = ["PURGE", "PU", "-PURGE"]
    static let title = "Purge"
    static let help = "Removes block definitions nothing references"
    func begin(_ ctx: CommandContext) -> CommandStep {
        var removed: [String] = []
        ctx.edit { removed = $0.purgeUnusedBlocks() }
        ctx.log(removed.isEmpty ? "No unreferenced blocks found." : "Purged \(removed.count) block(s): " + removed.joined(separator: ", ") + ".")
        return .done
    }
    func receive(_ input: CommandInput, _ ctx: CommandContext) -> CommandStep { .done }
}
