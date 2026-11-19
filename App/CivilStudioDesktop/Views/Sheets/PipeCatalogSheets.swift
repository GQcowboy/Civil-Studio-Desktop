import SwiftUI
import AppKit
import CivilCore

// MARK: - Pipe Catalog

/// The Pipe Catalog: what a drawn pipe run is (service, material, size, wall,
/// colour). Plan, 3D and the takeoff all read from here.
struct PipeCatalogSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: UUID?
    @State private var filter = ""

    private var catalog: PipeCatalog { document.project.pipeCatalog }
    private var types: [PipeType] {
        catalog.types.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.service.localizedCaseInsensitiveContains(filter) || $0.material.localizedCaseInsensitiveContains(filter) }
    }
    private var services: [String] {
        var out = PipeType.services
        for t in catalog.types where !out.contains(t.service) { out.append(t.service) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pipe Catalog").font(.headline)
                Text("— \(catalog.types.count) types, \(document.project.linearUnit.rawValue)").foregroundStyle(.secondary)
                Spacer()
                TextField("Filter", text: $filter).frame(width: 180)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    List(selection: $selected) {
                        ForEach(services, id: \.self) { svc in
                            let group = types.filter { $0.service == svc }
                            if !group.isEmpty {
                                Section(svc) {
                                    ForEach(group) { t in
                                        HStack {
                                            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(t.color))).frame(width: 10, height: 10)
                                            Text(t.name)
                                            Spacer()
                                            Text(t.material).foregroundStyle(.secondary).font(.caption)
                                            if commands.currentPipeTypeID == t.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue) }
                                        }.tag(t.id)
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: 320, height: 400)
                    HStack {
                        Button { add() } label: { Image(systemName: "plus") }.help("Add pipe type")
                        Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.disabled(selected == nil).help("Duplicate")
                        Button { remove() } label: { Image(systemName: "minus") }.disabled(selected == nil).help("Remove")
                        Spacer()
                        Button("Libraries…") { commands.present(.catalogLibraries) }.help("Add pipe sizes and parts from the IFC libraries: PVC, C900 and fire water, gas, conduit, drainage and wastewater structures")
                        Button("Reset to Stock") { document.mutate("Reset Pipe Catalog") { $0.pipeCatalog = .stock(metric: $0.linearUnit.isMetric) }; selected = nil }
                    }.controlSize(.small)
                }
                if let id = selected, let t = catalog.type(id: id) { editor(t) } else {
                    VStack {
                        Spacer()
                        Text("Select a pipe type to edit it, or add one. Sizes are in \(document.project.linearUnit.rawValue); the nominal size is the label shown in the drawing.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 360)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                }
            }
            HStack {
                Text("The current type (✓) is what PIPERUN draws. Larger pipe parts (fire or water mains) can also come in with Insert ▸ Import IFC.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1000, height: 580)
        .onAppear { selected = commands.currentPipeTypeID ?? catalog.types.first?.id }
    }

    private func edit(_ name: String, _ change: @escaping (inout PipeType) -> Void) {
        guard let id = selected else { return }
        document.mutate(name) { p in if let i = p.pipeCatalog.types.firstIndex(where: { $0.id == id }) { change(&p.pipeCatalog.types[i]) } }
    }

    @ViewBuilder private func editor(_ t: PipeType) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Form {
                TextField("Name", text: Binding(get: { t.name }, set: { v in edit("Rename Pipe Type") { $0.name = v } }))
                Picker("Service", selection: Binding(get: { t.service }, set: { v in edit("Pipe Service") { $0.service = v } })) {
                    ForEach(services, id: \.self) { Text($0).tag($0) }
                }
                TextField("Material", text: Binding(get: { t.material }, set: { v in edit("Pipe Material") { $0.material = v } }))
                Picker("Shape", selection: Binding(get: { t.shape }, set: { v in edit("Pipe Shape") { $0.shape = v } })) {
                    ForEach(PipeType.Shape.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Nominal size (label)", text: Binding(get: { t.nominalSize }, set: { v in edit("Pipe Size Label") { $0.nominalSize = v } }))
                NumberField(label: t.shape == .circular ? "Inside diameter" : "Inside width", value: Binding(get: { t.innerDiameter }, set: { v in edit("Pipe Size") { $0.innerDiameter = max(v, 0.001) } }), format: "%.4f")
                if t.shape != .circular {
                    NumberField(label: "Inside height", value: Binding(get: { t.innerHeight }, set: { v in edit("Pipe Size") { $0.innerHeight = max(v, 0.001) } }), format: "%.4f")
                }
                NumberField(label: "Wall thickness", value: Binding(get: { t.wallThickness }, set: { v in edit("Pipe Wall") { $0.wallThickness = max(v, 0) } }), format: "%.4f")
                LabeledContent("Outside", value: String(format: "%.4f × %.4f", t.outerDiameter, t.outerHeight))
                NumberField(label: "Manning n", value: Binding(get: { t.manningN }, set: { v in edit("Manning n") { $0.manningN = max(v, 0.001) } }), format: "%.3f")
                NumberField(label: "Colour (ACI)", value: Binding(get: { Double(t.color) }, set: { v in edit("Pipe Colour") { $0.color = max(1, min(255, Int(v))) } }), format: "%.0f")
                NumberField(label: "Unit cost (per length)", value: Binding(get: { t.unitCost ?? 0 }, set: { v in edit("Pipe Cost") { $0.unitCost = v > 0 ? v : nil } }), format: "%.2f")
                TextField("Notes", text: Binding(get: { t.notes }, set: { v in edit("Pipe Notes") { $0.notes = v } }))
            }
            .formStyle(.columns)
            HStack {
                Button(commands.currentPipeTypeID == t.id ? "Current for PIPERUN ✓" : "Use for PIPERUN") { commands.currentPipeTypeID = t.id }
                Spacer()
                PipeSectionPreview(type: t).frame(width: 120, height: 90)
            }
        }
        .frame(width: 600)
    }

    private func add() {
        let metric = document.project.linearUnit.isMetric
        let t = PipeType(name: "New pipe", service: "Storm", material: "PVC", nominalSize: "", innerDiameter: metric ? 0.3 : 1, wallThickness: metric ? 0.02 : 0.08)
        document.mutate("Add Pipe Type") { $0.pipeCatalog.types.append(t) }
        selected = t.id
    }

    private func duplicate() {
        guard let t = catalog.type(id: selected) else { return }
        var c = t; c.id = UUID(); c.name = "\(t.name) copy"
        document.mutate("Duplicate Pipe Type") { $0.pipeCatalog.types.append(c) }
        selected = c.id
    }

    private func remove() {
        guard let id = selected else { return }
        let used = document.project.pipeNetworks.contains { $0.runs.contains { $0.pipeTypeID == id } }
        if used { document.viewState.log("That pipe type is used by a pipe run; change the run's type first."); return }
        document.mutate("Remove Pipe Type") { $0.pipeCatalog.types.removeAll { $0.id == id } }
        selected = nil
    }
}

/// Cross-section of a pipe type to scale.
struct PipeSectionPreview: View {
    let type: PipeType
    var body: some View {
        Canvas { ctx, size in
            let ow = type.outerDiameter, oh = type.outerHeight
            let k = min((size.width - 10) / ow, (size.height - 10) / oh)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            func rect(_ w: Double, _ h: Double) -> CGRect { CGRect(x: c.x - w * k / 2, y: c.y - h * k / 2, width: w * k, height: h * k) }
            let color = Color(nsColor: CodeColors.aci(type.color))
            let outer = rect(ow, oh), inner = rect(type.innerDiameter, type.insideRise)
            switch type.shape {
            case .circular, .elliptical:
                ctx.fill(Path(ellipseIn: outer), with: .color(color.opacity(0.35)))
                ctx.stroke(Path(ellipseIn: outer), with: .color(color), lineWidth: 1)
                ctx.fill(Path(ellipseIn: inner), with: .color(.black.opacity(0.4)))
                ctx.stroke(Path(ellipseIn: inner), with: .color(color), lineWidth: 1)
            case .rectangular:
                ctx.fill(Path(outer), with: .color(color.opacity(0.35)))
                ctx.stroke(Path(outer), with: .color(color), lineWidth: 1)
                ctx.fill(Path(inner), with: .color(.black.opacity(0.4)))
                ctx.stroke(Path(inner), with: .color(color), lineWidth: 1)
            }
        }
    }
}

// MARK: - Structure Catalog

/// The Structure Catalog: a parts library (boxes, cylinders, cones, slabs,
/// grates, frames) and the structures built by stacking them from the rim.
struct StructureCatalogSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var tab = 0
    @State private var selectedType: UUID?
    @State private var selectedPart: UUID?

    private var catalog: StructureCatalog { document.project.structureCatalog }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Structure Catalog").font(.headline)
                Text("— \(catalog.types.count) structures from \(catalog.parts.count) parts").foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $tab) { Text("Structures").tag(0); Text("Parts").tag(1) }.pickerStyle(.segmented).frame(width: 220)
            }
            if tab == 0 { structuresPane } else { partsPane }
            HStack {
                Text(tab == 0 ? "A structure is its parts stacked from the rim down; the part marked “stretches” (riser, box) grows to reach the sump. Rotation and plan offsets place parts off-centre (eccentric cones, side inlets)." : "Dimensions are outside sizes in \(document.project.linearUnit.rawValue). Wall thickness makes a part hollow; a grate or slab is solid.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1320, height: 760)
        .onAppear { selectedType = commands.currentStructureTypeID ?? catalog.types.first?.id; selectedPart = catalog.parts.first?.id }
    }

    // MARK: Structures

    private func editType(_ name: String, _ change: @escaping (inout StructureType) -> Void) {
        guard let id = selectedType else { return }
        document.mutate(name) { p in if let i = p.structureCatalog.types.firstIndex(where: { $0.id == id }) { change(&p.structureCatalog.types[i]) } }
    }

    private var structuresPane: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                List(selection: $selectedType) {
                    ForEach(StructureType.Category.allCases, id: \.self) { cat in
                        let group = catalog.types.filter { $0.category == cat }
                        if !group.isEmpty {
                            Section(cat.rawValue) {
                                ForEach(group) { t in
                                    HStack {
                                        Text(t.name); Spacer()
                                        Text("\(t.parts.count) parts").foregroundStyle(.secondary).font(.caption)
                                        if commands.currentStructureTypeID == t.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue) }
                                    }.tag(t.id)
                                }
                            }
                        }
                    }
                }
                .frame(width: 290, height: 570)
                HStack {
                    Button { addType() } label: { Image(systemName: "plus") }.help("New structure")
                    Button { duplicateType() } label: { Image(systemName: "plus.square.on.square") }.disabled(selectedType == nil)
                    Button { removeType() } label: { Image(systemName: "minus") }.disabled(selectedType == nil)
                    Spacer()
                    Button("Libraries…") { commands.present(.catalogLibraries) }.help("Add parts from the IFC libraries: fittings, valves, hydrants, backflow assemblies, boxes, manholes, tanks")
                    Button("Reset to Stock") { document.mutate("Reset Structure Catalog") { $0.structureCatalog = .stock(metric: $0.linearUnit.isMetric) }; selectedType = nil; selectedPart = nil }
                }.controlSize(.small)
            }
            if let id = selectedType, let t = catalog.type(id: id) {
                VStack(alignment: .leading, spacing: 8) {
                    Form {
                        TextField("Name", text: Binding(get: { t.name }, set: { v in editType("Rename Structure") { $0.name = v } }))
                        Picker("Category", selection: Binding(get: { t.category }, set: { v in editType("Structure Category") { $0.category = v } })) {
                            ForEach(StructureType.Category.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        NumberField(label: "Sump depth below lowest invert", value: Binding(get: { t.sumpDepth }, set: { v in editType("Sump Depth") { $0.sumpDepth = max(v, 0) } }), format: "%.3f")
                        NumberField(label: "Unit cost (each)", value: Binding(get: { t.unitCost ?? 0 }, set: { v in editType("Structure Cost") { $0.unitCost = v > 0 ? v : nil } }), format: "%.2f")
                        TextField("Description", text: Binding(get: { t.description }, set: { v in editType("Structure Description") { $0.description = v } }))
                    }.formStyle(.columns)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Parts, rim down").font(.caption).foregroundStyle(.secondary)
                            ForEach(Array(t.parts.enumerated()), id: \.element.id) { i, pl in
                                HStack(spacing: 6) {
                                    Picker("", selection: Binding(get: { pl.partID }, set: { v in editType("Change Part") { $0.parts[i].partID = v } })) {
                                        ForEach(catalog.parts) { Text($0.name).tag($0.id) }
                                    }.labelsHidden().frame(width: 200)
                                    NumberField(label: "x", value: Binding(get: { pl.offsetX }, set: { v in editType("Part Offset") { $0.parts[i].offsetX = v } }), format: "%.2f").frame(width: 80)
                                    NumberField(label: "y", value: Binding(get: { pl.offsetY }, set: { v in editType("Part Offset") { $0.parts[i].offsetY = v } }), format: "%.2f").frame(width: 80)
                                    NumberField(label: "rot", value: Binding(get: { pl.rotation }, set: { v in editType("Part Rotation") { $0.parts[i].rotation = v } }), format: "%.0f").frame(width: 80)
                                    Button { editType("Move Part Up") { if i > 0 { $0.parts.swapAt(i, i - 1) } } } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                                    Button { editType("Move Part Down") { if i + 1 < $0.parts.count { $0.parts.swapAt(i, i + 1) } } } label: { Image(systemName: "arrow.down") }.disabled(i + 1 == t.parts.count)
                                    Button { editType("Remove Part") { $0.parts.remove(at: i) } } label: { Image(systemName: "minus") }
                                }
                            }
                            Menu("Add Part") {
                                ForEach(catalog.parts) { part in Button(part.name) { editType("Add Part") { $0.parts.append(StructurePartPlacement(partID: part.id)) } } }
                                if catalog.parts.isEmpty { Text("No parts; add some on the Parts tab") }
                            }.frame(width: 120)
                        }.controlSize(.small)
                        StructurePreview(catalog: catalog, type: t).frame(width: 320, height: 280)
                            .background(Color(nsColor: .controlBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Inverts (angle from the structure's front, depth below rim)").font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(t.ports.enumerated()), id: \.element.id) { i, port in
                            HStack(spacing: 6) {
                                Picker("", selection: Binding(get: { port.role }, set: { v in editType("Port Role") { $0.ports[i].role = v } })) {
                                    ForEach(StructurePort.Role.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }.labelsHidden().frame(width: 70)
                                TextField("Name", text: Binding(get: { port.name }, set: { v in editType("Port Name") { $0.ports[i].name = v } })).frame(width: 90)
                                NumberField(label: "angle", value: Binding(get: { port.angle }, set: { v in editType("Port Angle") { $0.ports[i].angle = v } }), format: "%.0f").frame(width: 100)
                                NumberField(label: "depth", value: Binding(get: { port.depthBelowRim }, set: { v in editType("Port Depth") { $0.ports[i].depthBelowRim = v } }), format: "%.3f").frame(width: 120)
                                TextField("pipe size", text: Binding(get: { port.pipeSize }, set: { v in editType("Port Size") { $0.ports[i].pipeSize = v } })).frame(width: 70)
                                Button { editType("Remove Port") { $0.ports.remove(at: i) } } label: { Image(systemName: "minus") }
                            }
                        }
                        HStack {
                            Button("Add In") { editType("Add Inlet") { let n = $0.inlets.count + 1; $0.ports.append(StructurePort(name: "In \(n)", role: .inlet, angle: 180, depthBelowRim: defaultPortDepth(t))) } }
                            Button("Add Out") { editType("Add Outlet") { let n = $0.outlets.count + 1; $0.ports.append(StructurePort(name: "Out \(n)", role: .outlet, angle: 0, depthBelowRim: defaultPortDepth(t))) } }
                        }
                    }.controlSize(.small)
                    Button(commands.currentStructureTypeID == t.id ? "Current for STRUCTURE ✓" : "Use for STRUCTURE") { commands.currentStructureTypeID = t.id }.controlSize(.small)
                }.frame(width: 960)
            } else {
                VStack { Spacer(); Text("Select a structure or add one.").foregroundStyle(.secondary); Spacer() }.frame(maxWidth: .infinity)
            }
        }
    }

    /// A sensible depth for a new port: the deepest existing port, else most of the nominal stack.
    private func defaultPortDepth(_ t: StructureType) -> Double {
        if let d = t.ports.map(\.depthBelowRim).max() { return d }
        let h = t.parts.compactMap { catalog.part(id: $0.partID) }.reduce(0.0) { $0 + $1.height }
        return max(h - t.sumpDepth - 0.3, 0.5)
    }

    private func addType() {
        let t = StructureType(name: "New structure", category: .other, parts: catalog.parts.first.map { [StructurePartPlacement(partID: $0.id)] } ?? [], sumpDepth: 0)
        document.mutate("New Structure") { $0.structureCatalog.types.append(t) }
        selectedType = t.id
    }

    private func duplicateType() {
        guard let t = catalog.type(id: selectedType) else { return }
        var c = t; c.id = UUID(); c.name = "\(t.name) copy"; c.parts = t.parts.map { var p = $0; p.id = UUID(); return p }
        document.mutate("Duplicate Structure") { $0.structureCatalog.types.append(c) }
        selectedType = c.id
    }

    private func removeType() {
        guard let id = selectedType else { return }
        if document.project.pipeNetworks.contains(where: { $0.structures.contains { $0.structureTypeID == id } }) { document.viewState.log("That structure type is placed in a network; change those structures first."); return }
        document.mutate("Remove Structure Type") { $0.structureCatalog.types.removeAll { $0.id == id } }
        selectedType = nil
    }

    // MARK: Parts

    private func editPart(_ name: String, _ change: @escaping (inout StructurePart) -> Void) {
        guard let id = selectedPart else { return }
        document.mutate(name) { p in if let i = p.structureCatalog.parts.firstIndex(where: { $0.id == id }) { change(&p.structureCatalog.parts[i]) } }
    }

    private var partsPane: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 6) {
                List(selection: $selectedPart) {
                    ForEach(catalog.parts) { p in
                        HStack { Text(p.name); Spacer(); Text(p.shape.rawValue).foregroundStyle(.secondary).font(.caption) }.tag(p.id)
                    }
                }
                .frame(width: 290, height: 570)
                HStack {
                    Button { addPart() } label: { Image(systemName: "plus") }.help("New part")
                    Button { duplicatePart() } label: { Image(systemName: "plus.square.on.square") }.disabled(selectedPart == nil)
                    Button { removePart() } label: { Image(systemName: "minus") }.disabled(selectedPart == nil)
                    Spacer()
                }.controlSize(.small)
            }
            if let id = selectedPart, let p = catalog.part(id: id) {
                VStack(alignment: .leading, spacing: 8) {
                    Form {
                        TextField("Name", text: Binding(get: { p.name }, set: { v in editPart("Rename Part") { $0.name = v } }))
                        Picker("Shape", selection: Binding(get: { p.shape }, set: { v in editPart("Part Shape") { $0.shape = v } })) {
                            ForEach(StructurePart.Shape.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        NumberField(label: p.shape.isRound ? "Outside diameter" : "Length (x)", value: Binding(get: { p.length }, set: { v in editPart("Part Size") { $0.length = max(v, 0.001) } }), format: "%.4f")
                        if !p.shape.isRound {
                            NumberField(label: "Width (y)", value: Binding(get: { p.width }, set: { v in editPart("Part Size") { $0.width = max(v, 0.001) } }), format: "%.4f")
                        }
                        if p.shape == .cone {
                            NumberField(label: "Top diameter", value: Binding(get: { p.topDiameter }, set: { v in editPart("Cone Top") { $0.topDiameter = max(v, 0) } }), format: "%.4f")
                        }
                        NumberField(label: p.stretches ? "Nominal height" : "Height", value: Binding(get: { p.height }, set: { v in editPart("Part Height") { $0.height = max(v, 0.001) } }), format: "%.4f")
                        NumberField(label: "Wall thickness (0 = solid)", value: Binding(get: { p.wallThickness }, set: { v in editPart("Part Wall") { $0.wallThickness = max(v, 0) } }), format: "%.4f")
                        TextField("Material", text: Binding(get: { p.material }, set: { v in editPart("Part Material") { $0.material = v } }))
                        Toggle("Stretches to reach the sump (riser, box)", isOn: Binding(get: { p.stretches }, set: { v in editPart("Part Stretches") { $0.stretches = v } }))
                        NumberField(label: "Unit cost (each, or per height when stretching)", value: Binding(get: { p.unitCost ?? 0 }, set: { v in editPart("Part Cost") { $0.unitCost = v > 0 ? v : nil } }), format: "%.2f")
                        if p.wallThickness > 0 { LabeledContent("Inside", value: String(format: "%.4f × %.4f", p.innerLength, p.innerWidth)) }
                    }.formStyle(.columns)
                    StructurePreview(catalog: catalog, type: StructureType(name: p.name, category: .other, parts: [StructurePartPlacement(partID: p.id)]), single: true)
                        .frame(width: 300, height: 200).background(Color(nsColor: .controlBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
                    let users = catalog.types.filter { $0.parts.contains { $0.partID == p.id } }
                    if !users.isEmpty { Text("Used by: " + users.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                }.frame(width: 960)
            } else {
                VStack { Spacer(); Text("Select a part or add one.").foregroundStyle(.secondary); Spacer() }.frame(maxWidth: .infinity)
            }
        }
    }

    private func addPart() {
        let metric = document.project.linearUnit.isMetric
        let p = StructurePart(name: "New part", shape: .box, length: metric ? 0.9 : 3, height: metric ? 0.3 : 1, wallThickness: metric ? 0.15 : 0.5)
        document.mutate("New Part") { $0.structureCatalog.parts.append(p) }
        selectedPart = p.id
    }

    private func duplicatePart() {
        guard let p = catalog.part(id: selectedPart) else { return }
        var c = p; c.id = UUID(); c.name = "\(p.name) copy"
        document.mutate("Duplicate Part") { $0.structureCatalog.parts.append(c) }
        selectedPart = c.id
    }

    private func removePart() {
        guard let id = selectedPart else { return }
        if catalog.types.contains(where: { $0.parts.contains { $0.partID == id } }) { document.viewState.log("That part is used by a structure; remove it there first."); return }
        document.mutate("Remove Part") { $0.structureCatalog.parts.removeAll { $0.id == id } }
        selectedPart = nil
    }
}

/// Side elevation (left) and plan (right) of a structure's part stack.
struct StructurePreview: View {
    let catalog: StructureCatalog
    let type: StructureType
    var single = false

    var body: some View {
        Canvas { ctx, size in
            let fixed = type.parts.compactMap { catalog.part(id: $0.partID) }.filter { !$0.stretches }.reduce(0.0) { $0 + $1.height }
            let stretch = type.parts.compactMap { catalog.part(id: $0.partID) }.filter { $0.stretches }.reduce(0.0) { max($0, $1.height) }
            let total = max(fixed + stretch, 0.1)
            let stack = catalog.stack(type, rim: 0, sump: -total)
            let fp = catalog.footprint(of: type)
            let widest = max(fp.length, fp.width, 0.1)
            let elevW = size.width * 0.55, planW = size.width * 0.4
            // A part with a shape of its own can stand above the rim (a hydrant) or hang below the stack.
            let reach = catalog.extent(of: type, rim: 0, sump: -total)
            let above = max(reach.top, 0), below = max(total, -reach.bottom)
            let k = min((elevW - 20) / widest, (size.height - 30) / max(above + below, 0.1))
            let cx = 10 + elevW / 2
            let top = 15.0 + above * k
            let fill = Color.gray.opacity(0.35), stroke = Color.primary
            for pl in stack {
                let p = pl.part
                let yTop = top + (-pl.top) * k, h = max(pl.height * k, 1)
                let w = p.footprint.length * k
                let ox = pl.placement.offsetX * k
                switch p.shape {
                case .cone:
                    var path = Path()
                    let tw = p.topDiameter * k
                    path.move(to: CGPoint(x: cx + ox - w / 2, y: yTop + h)); path.addLine(to: CGPoint(x: cx + ox + w / 2, y: yTop + h))
                    path.addLine(to: CGPoint(x: cx + ox + tw / 2, y: yTop)); path.addLine(to: CGPoint(x: cx + ox - tw / 2, y: yTop)); path.closeSubpath()
                    ctx.fill(path, with: .color(fill)); ctx.stroke(path, with: .color(stroke), lineWidth: 1)
                default:
                    let rect = CGRect(x: cx + ox - w / 2, y: yTop, width: w, height: h)
                    ctx.fill(Path(rect), with: .color(p.shape == .grate || p.shape == .frameAndCover ? Color.primary.opacity(0.5) : fill))
                    ctx.stroke(Path(rect), with: .color(stroke), lineWidth: 1)
                    if p.wallThickness > 0, p.shape != .slab {
                        let inner = rect.insetBy(dx: p.wallThickness * k, dy: 0)
                        ctx.stroke(Path(inner), with: .color(stroke.opacity(0.4)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 2]))
                    }
                }
                ctx.draw(Text(p.name).font(.system(size: 8)).foregroundColor(.secondary), at: CGPoint(x: cx + widest * k / 2 + 6, y: yTop + h / 2), anchor: .leading)
            }
            // The part's own shape, seen from the side: what sits on the pipe from the pipe's invert, the rest from the rim.
            if !type.solids.isEmpty {
                let fillColor = NSColor.gray.withAlphaComponent(0.35).cgColor, strokeColor = NSColor.labelColor.cgColor
                for atRim in [false, true] {
                    let solids = type.solids.filter { ($0.atRim || type.mount == .rim) == atRim }
                    guard !solids.isEmpty else { continue }
                    let z = atRim ? 0 : catalog.originElevation(of: type, rim: 0, sump: -total)
                    ctx.withCGContext { cg in
                        cg.translateBy(x: cx, y: top - z * k); cg.scaleBy(x: 1, y: -1)
                        CatalogSolidDrawing.draw(solids, .fromTheSide, in: cg, scale: k, fill: fillColor, stroke: strokeColor)
                    }
                }
            }
            // Rim line and labels.
            ctx.stroke(Path { $0.move(to: CGPoint(x: 4, y: top)); $0.addLine(to: CGPoint(x: elevW + 6, y: top)) }, with: .color(.green), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ctx.draw(Text("rim").font(.system(size: 8)).foregroundColor(.green), at: CGPoint(x: 6, y: top - 6), anchor: .leading)
            if !single { ctx.draw(Text(String(format: "%.2f deep at nominal riser", total)).font(.system(size: 8)).foregroundColor(.secondary), at: CGPoint(x: 6, y: size.height - 8), anchor: .leading) }
            // Plan view.
            let pk = min((planW - 20) / widest, (size.height - 40) / widest)
            let pc = CGPoint(x: elevW + 10 + planW / 2, y: size.height / 2)
            for pl in stack.reversed() {
                let p = pl.part
                let f = p.footprint
                let w = f.length * pk, h = f.width * pk
                let c = CGPoint(x: pc.x + pl.placement.offsetX * pk, y: pc.y - pl.placement.offsetY * pk)
                var path = p.shape.isRound ? Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - w / 2, width: w, height: w)) : Path(CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
                if !p.shape.isRound, pl.placement.rotation != 0 {
                    path = path.applying(CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -pl.placement.rotation * .pi / 180).translatedBy(x: -c.x, y: -c.y))
                }
                ctx.stroke(path, with: .color(stroke.opacity(0.8)), lineWidth: 1)
                if p.shape == .grate {
                    for i in 1..<4 { let x = c.x - w / 2 + w * Double(i) / 4; ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: c.y - h / 2)); $0.addLine(to: CGPoint(x: x, y: c.y + h / 2)) }, with: .color(stroke.opacity(0.6)), lineWidth: 0.5) }
                }
            }
            if !type.solids.isEmpty {
                ctx.withCGContext { cg in
                    cg.translateBy(x: pc.x, y: pc.y); cg.scaleBy(x: 1, y: -1)
                    CatalogSolidDrawing.draw(type.solids, .fromAbove, in: cg, scale: pk, fill: NSColor.gray.withAlphaComponent(0.25).cgColor, stroke: NSColor.labelColor.cgColor)
                }
            }
            // Ports as ticks on the plan outline, labelled In/Out.
            let rr = widest * pk / 2 + 2
            for port in type.ports {
                let a = port.angle * .pi / 180
                let p1 = CGPoint(x: pc.x + cos(a) * rr, y: pc.y - sin(a) * rr), p2 = CGPoint(x: pc.x + cos(a) * (rr + 10), y: pc.y - sin(a) * (rr + 10))
                ctx.stroke(Path { $0.move(to: p1); $0.addLine(to: p2) }, with: .color(port.role == .inlet ? .green : .orange), lineWidth: 2)
                ctx.draw(Text(port.name).font(.system(size: 7)).foregroundColor(port.role == .inlet ? .green : .orange), at: CGPoint(x: pc.x + cos(a) * (rr + 18), y: pc.y - sin(a) * (rr + 18)))
            }
            ctx.draw(Text("plan").font(.system(size: 8)).foregroundColor(.secondary), at: CGPoint(x: pc.x, y: size.height - 8))
        }
    }
}

// MARK: - Takeoff

/// Quantities of everything in the pipe networks: pipe length by type and
/// structures by type with their parts.
struct TakeoffSheet: View {
    @ObservedObject var document: ProjectDocument
    @Environment(\.closeDialog) private var dismiss
    @State private var networkIDs: Set<UUID> = []

    private var report: TakeoffReport { TakeoffReport.build(project: document.project, networkIDs: networkIDs.isEmpty ? nil : networkIDs) }

    var body: some View {
        let r = report
        let unit = document.project.linearUnit.abbreviation
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pipe Network Takeoff").font(.headline)
                Text("— \(r.networks.joined(separator: ", "))").foregroundStyle(.secondary)
                Spacer()
                if document.project.pipeNetworks.count > 1 {
                    Menu("Networks") {
                        ForEach(document.project.pipeNetworks) { n in
                            Button { if networkIDs.contains(n.id) { networkIDs.remove(n.id) } else { networkIDs.insert(n.id) } } label: {
                                HStack { if networkIDs.isEmpty || networkIDs.contains(n.id) { Image(systemName: "checkmark") }; Text(n.name) }
                            }
                        }
                    }.frame(width: 120)
                }
            }
            Text("Pipes").font(.subheadline).fontWeight(.semibold)
            Table(r.pipes) {
                TableColumn("Type") { Text($0.type.name) }
                TableColumn("Service") { Text($0.type.service) }.width(70)
                TableColumn("Material") { Text($0.type.material) }.width(90)
                TableColumn("Size") { Text($0.type.sizeLabel) }.width(60)
                TableColumn("Runs") { Text("\($0.runs)").monospacedDigit() }.width(40)
                TableColumn("Length (\(unit))") { Text(String(format: "%.2f", $0.length)).monospacedDigit() }.width(90)
                TableColumn("Slope length") { Text(String(format: "%.2f", $0.slopeLength)).monospacedDigit() }.width(90)
                TableColumn("Cost") { Text($0.cost.map { String(format: "%.2f", $0) } ?? "—").monospacedDigit() }.width(80)
            }
            .frame(height: 180)
            Text(String(format: "Total pipe %.2f %@ in %d run(s).", r.totalPipeLength, unit, r.pipes.reduce(0) { $0 + $1.runs })).font(.caption)
            Text("Structures").font(.subheadline).fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(r.structures) { line in
                        HStack {
                            Text(line.type.name).fontWeight(.semibold).frame(width: 260, alignment: .leading)
                            Text(line.type.category.rawValue).frame(width: 110, alignment: .leading)
                            Text("× \(line.count)").frame(width: 50, alignment: .trailing)
                            Text(line.cost.map { String(format: "%.2f", $0) } ?? "").frame(width: 80, alignment: .trailing)
                        }
                        ForEach(line.parts) { pt in
                            HStack {
                                Text("    \(pt.part.name) (\(pt.part.material))").foregroundStyle(.secondary).frame(width: 370, alignment: .leading)
                                Text("× \(pt.count)").frame(width: 50, alignment: .trailing)
                                Text(pt.part.stretches ? String(format: "%.2f %@ total height", pt.totalHeight, unit) : "").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if r.structures.isEmpty { Text("No structures.").foregroundStyle(.secondary) }
                }.font(.system(size: 11, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            Text("\(r.totalStructures) structure(s).").font(.caption)
            HStack {
                Button("Copy as CSV") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.csv(unit: document.project.linearUnit), forType: .string) }
                Button("Save CSV…") { saveCSV(r.csv(unit: document.project.linearUnit)) }
                ReportPDFButton(document: document, report: { .takeoff(r, project: document.project) })
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 860, height: 600)
    }

    private func saveCSV(_ text: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(document.project.name) takeoff.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
