import SwiftUI
import CivilCore

/// The Layer Properties Manager: one row per layer with on/freeze/lock,
/// colour, linetype and the current-layer marker.
struct LayerPropertiesSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: UUID?
    @State private var newName = ""

    private var p: Project { document.project }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Layer Properties Manager").font(.headline)
                Spacer()
                Text("Current layer: \(p.currentLayer)").foregroundStyle(.secondary)
            }
            Table(p.layers, selection: $selected) {
                TableColumn("") { l in
                    Image(systemName: l.name == p.currentLayer ? "checkmark.circle.fill" : "circle").foregroundStyle(l.name == p.currentLayer ? .green : .secondary)
                        .onTapGesture { setCurrent(l) }
                }.width(22)
                TableColumn("Name") { l in
                    TextField("", text: Binding(get: { l.name }, set: { v in rename(l, to: v) })).disabled(l.name == "0")
                }
                TableColumn("On") { l in
                    Toggle("", isOn: Binding(get: { l.isOn }, set: { v in edit(l) { $0.isOn = v } })).labelsHidden()
                }.width(36)
                TableColumn("Freeze") { l in
                    Toggle("", isOn: Binding(get: { l.isFrozen }, set: { v in edit(l) { $0.isFrozen = v } })).labelsHidden().disabled(l.name == p.currentLayer)
                }.width(48)
                TableColumn("Lock") { l in
                    Toggle("", isOn: Binding(get: { l.isLocked }, set: { v in edit(l) { $0.isLocked = v } })).labelsHidden()
                }.width(40)
                TableColumn("Color") { l in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(l.color))).frame(width: 14, height: 14)
                        Picker("", selection: Binding(get: { l.color }, set: { v in edit(l) { $0.color = v } })) {
                            ForEach(1...9, id: \.self) { i in Text(ACIPalette.names[i] ?? "\(i)").tag(i) }
                            ForEach([10, 30, 50, 70, 90, 110, 130, 150, 170, 190, 210, 230, 250, 252, 254], id: \.self) { i in Text("\(i)").tag(i) }
                            if !(1...9).contains(l.color), ![10, 30, 50, 70, 90, 110, 130, 150, 170, 190, 210, 230, 250, 252, 254].contains(l.color) { Text("\(l.color)").tag(l.color) }
                        }.labelsHidden()
                    }
                }.width(130)
                TableColumn("Linetype") { l in
                    Picker("", selection: Binding(get: { l.linetype }, set: { v in edit(l) { $0.linetype = v } })) {
                        ForEach(Layer.linetypes, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }.width(120)
                TableColumn("Objects") { l in Text("\(p.entities.filter { $0.layer == l.name }.count)").foregroundStyle(.secondary) }.width(56)
                TableColumn("Description") { l in
                    TextField("", text: Binding(get: { l.description }, set: { v in edit(l) { $0.description = v } }))
                }
            }
            .frame(minHeight: 260)
            HStack {
                TextField("New layer name", text: $newName).frame(width: 180).onSubmit(addLayer)
                Button("New Layer", action: addLayer).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Set Current") { if let l = selectedLayer { setCurrent(l) } }.disabled(selectedLayer == nil || selectedLayer?.isFrozen == true)
                Button("Delete", role: .destructive) { if let l = selectedLayer { deleteLayer(l) } }
                    .disabled(selectedLayer == nil || selectedLayer?.name == "0" || selectedLayer?.name == p.currentLayer)
                Spacer()
                Button("Turn All On") { document.mutate("Layer On") { p in for i in p.layers.indices { p.layers[i].isOn = true } } }
                Button("Thaw All") { document.mutate("Layer Thaw") { p in for i in p.layers.indices { p.layers[i].isFrozen = false } } }
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Frozen and off layers hide their objects; locked layers show them faded and keep them out of selections. Layer 0 and the current layer cannot be deleted. Command line: LAYER, -LAYER, LAYMCUR, LAYOFF, LAYISO, LAYUNISO, LAYFRZ, LAYTHW, LAYON, LAYLCK, LAYULK, LAYCUR, LAYMCH, LAYDEL.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 820, minHeight: 420)
    }

    private var selectedLayer: Layer? { p.layers.first { $0.id == selected } }

    private func edit(_ l: Layer, _ change: @escaping (inout Layer) -> Void) {
        document.mutate("Edit Layer") { proj in if let i = proj.layers.firstIndex(where: { $0.id == l.id }) { change(&proj.layers[i]) } }
    }

    private func rename(_ l: Layer, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != l.name, p.layer(named: n) == nil else { return }
        document.mutate("Rename Layer") { proj in
            guard let i = proj.layers.firstIndex(where: { $0.id == l.id }) else { return }
            let old = proj.layers[i].name
            proj.layers[i].name = n
            for ei in proj.entities.indices where proj.entities[ei].layer == old { proj.entities[ei].layer = n }
            if proj.currentLayer == old { proj.currentLayer = n }
        }
    }

    private func setCurrent(_ l: Layer) {
        guard !l.isFrozen else { return }
        document.mutate("Set Current Layer") { $0.currentLayer = l.name }
    }

    private func addLayer() {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, p.layer(named: n) == nil else { return }
        document.mutate("New Layer") { $0.layers.append(Layer(name: n, color: 7)) }
        newName = ""
    }

    private func deleteLayer(_ l: Layer) {
        document.mutate("Delete Layer") { proj in
            proj.entities.removeAll { $0.layer == l.name }
            proj.layers.removeAll { $0.id == l.id }
        }
    }
}

/// Drafting Settings: running object snaps, ortho, polar and dynamic input.
struct DraftingSettingsSheet: View {
    @ObservedObject var engine: CommandEngine
    @Environment(\.closeDialog) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Drafting Settings").font(.headline)
            Toggle("Object Snap On (F3)", isOn: $engine.osnapEnabled)
            Text("Object Snap modes").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                ForEach(OsnapMode.allCases) { m in
                    Toggle(m.rawValue, isOn: Binding(get: { engine.osnapModes.contains(m) }, set: { v in if v { engine.osnapModes.insert(m) } else { engine.osnapModes.remove(m) } }))
                }
            }
            HStack {
                Button("Select All") { engine.osnapModes = Set(OsnapMode.allCases) }
                Button("Clear All") { engine.osnapModes = [] }
            }.controlSize(.small)
            Toggle("Replace Z value with current elevation (OSNAPZ)", isOn: $engine.snapFlat)
            Text("Off: an object snap takes the elevation of what it lands on (0 on flat linework), and MOVE, COPY, ALIGN and grips go up or down to it. On: snaps are flat and they stay in plan. A point typed as x,y,z keeps its height either way.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("Ortho Mode (F8)", isOn: $engine.orthoMode)
            Toggle("Dynamic Input (F12)", isOn: $engine.dynamicInput)
            Toggle("Show command line", isOn: $engine.showCommandLine)
            Text("Perpendicular and Tangent snaps work relative to the previous point of the running command. Nearest has the lowest priority and is off by default.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("OK") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(width: 460)
    }
}
