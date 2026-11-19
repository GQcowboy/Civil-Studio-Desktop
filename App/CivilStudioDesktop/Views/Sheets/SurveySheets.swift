import SwiftUI
import AppKit
import CivilCore

// MARK: - Create Surface (definition: point groups, points, breaklines, drawing objects)

struct CreateSurfaceSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var name = "EG"
    @State private var groups: Set<UUID> = []
    @State private var breaklines: Set<UUID> = []
    @State private var useSelectedPoints = true
    @State private var useSelectedEntities = true
    @State private var maxLength = 0.0

    private var selectedPointNumbers: [Int] {
        document.viewState.selectedRefs.compactMap { r -> Int? in if case .cogoPoint(let id) = r { return document.project.points.first { $0.id == id }?.number } else { return nil } }
    }
    private var selectedEntities: [DrawingEntity] { document.viewState.selectedRefs.compactMap { $0.drawingID }.compactMap { document.entity($0) } }
    private var selectedBreaklines: [DrawingEntity] { selectedEntities.filter { !$0.segments.isEmpty } }
    private var selectedPointEntities: [DrawingEntity] { selectedEntities.filter { if case .point = $0.geometry { return true } else { return false } } }

    private var definition: [SurfaceDefinitionItem] {
        var d: [SurfaceDefinitionItem] = document.project.pointGroups.filter { groups.contains($0.id) }.map { .pointGroup($0.id) }
        if useSelectedPoints, !selectedPointNumbers.isEmpty { d.append(.points(selectedPointNumbers)) }
        for site in document.project.sites { for fl in site.featureLines where breaklines.contains(fl.id) { d.append(.breakline(site: site.id, line: fl.id)) } }
        if useSelectedEntities {
            for e in selectedBreaklines { d.append(.entityBreakline(e.id)) }
            if !selectedPointEntities.isEmpty { d.append(.entityPoints(selectedPointEntities.map(\.id))) }
        }
        return d
    }

    private var estimatedPoints: Int {
        var n = document.project.pointGroups.filter { groups.contains($0.id) }.reduce(0) { $0 + $1.members(in: document.project.points).count }
        if useSelectedPoints { n += selectedPointNumbers.count }
        for site in document.project.sites { for fl in site.featureLines where breaklines.contains(fl.id) { n += fl.points.count } }
        if useSelectedEntities { n += selectedBreaklines.reduce(0) { $0 + $1.polylinePoints(chordTolerance: 0.05).count } + selectedPointEntities.count }
        return n
    }

    var body: some View {
        SheetFrame(title: "Create Surface", primary: "Create", canSubmit: !name.isEmpty && estimatedPoints >= 3, onSubmit: {
            commands.createSurface(name: name, definition: definition, maximumTriangleLength: maxLength > 0 ? maxLength : nil)
        }) {
            Form {
                TextField("Name", text: $name)
                NumberField(label: "Maximum triangle length (0 = none)", value: $maxLength, format: "%.1f")
            }.formStyle(.columns)
            Text("Definition").font(.subheadline).fontWeight(.semibold)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Point groups").font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(document.project.pointGroups) { g in
                                Toggle("\(g.name) (\(g.members(in: document.project.points).count))", isOn: Binding(get: { groups.contains(g.id) }, set: { on in if on { groups.insert(g.id) } else { groups.remove(g.id) } }))
                            }
                            if document.project.pointGroups.isEmpty { Text("No point groups").foregroundStyle(.secondary) }
                        }
                    }.frame(width: 240, height: 150)
                    Toggle("Selected COGO points (\(selectedPointNumbers.count))", isOn: $useSelectedPoints).disabled(selectedPointNumbers.isEmpty)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Breaklines (superlines)").font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(document.project.sites) { site in
                                ForEach(site.featureLines) { fl in
                                    Toggle("\(fl.name) (\(fl.points.count) pts)", isOn: Binding(get: { breaklines.contains(fl.id) }, set: { on in if on { breaklines.insert(fl.id) } else { breaklines.remove(fl.id) } }))
                                }
                            }
                            if document.project.sites.allSatisfy({ $0.featureLines.isEmpty }) { Text("No superlines").foregroundStyle(.secondary) }
                        }
                    }.frame(width: 240, height: 150)
                    Toggle("Selected drawing objects: \(selectedBreaklines.count) as breaklines, \(selectedPointEntities.count) points", isOn: $useSelectedEntities).disabled(selectedEntities.isEmpty)
                }
            }
            .toggleStyle(.checkbox).controlSize(.small).frame(width: 560, alignment: .leading)
            Text("TIN surface: Delaunay triangulation of the points, with every breakline segment enforced as a triangle edge (constrained), then hull triangles longer than the maximum removed. \(estimatedPoints) points so far. The definition is kept, so Rebuild follows later edits, and more data can be added from the context menus.").font(.caption).foregroundStyle(.secondary).frame(width: 560, alignment: .leading)
        }
        .frame(width: 640)
        .onAppear {
            name = document.project.uniqueName("EG", existing: document.project.surfaces.map(\.name))
            let selected = Set(document.viewState.selectedRefs.compactMap { r -> UUID? in if case .featureLine(_, let l) = r { return l } else { return nil } })
            if !selected.isEmpty { breaklines = selected }
            else if case .featureLine(_, let l)? = document.viewState.selection { breaklines = [l] }
            if case .pointGroup(let g)? = document.viewState.selection { groups = [g] }
            else if selectedPointNumbers.isEmpty, selectedEntities.isEmpty, selected.isEmpty, let g = document.project.pointGroups.first(where: { !$0.members(in: document.project.points).isEmpty }) { groups = [g.id] }
        }
    }
}

// MARK: - Create Point Group

struct CreatePointGroupSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @State private var name = "Point Group"
    @State private var pattern = ""
    @State private var includeSelected = true

    private var selectedNumbers: Set<Int> {
        Set(viewState.selectedRefs.compactMap { r -> Int? in if case .cogoPoint(let id) = r { return document.project.points.first { $0.id == id }?.number } else { return nil } })
    }

    var body: some View {
        SheetFrame(title: "Create Point Group", primary: "Create", canSubmit: !name.isEmpty, onSubmit: {
            let g = PointGroup(name: document.project.uniqueName(name, existing: document.project.pointGroups.map(\.name)), descriptionPattern: pattern.isEmpty ? nil : pattern, explicitPointNumbers: includeSelected ? selectedNumbers : [])
            document.mutate("Create Point Group") { $0.pointGroups.append(g) }
            viewState.selection = .pointGroup(g.id)
            viewState.log("Point group \(g.name): \(g.members(in: document.project.points).count) members.")
        }) {
            Form {
                TextField("Name", text: $name)
                TextField("Raw description matches", text: $pattern, prompt: Text("e.g. GRND* or EP* (blank = explicit points only)"))
                Toggle("Include the \(selectedNumbers.count) selected points", isOn: $includeSelected).disabled(selectedNumbers.isEmpty)
            }.formStyle(.columns)
            Text("Civil 3D point groups are query-based: the description wildcard matches raw descriptions as points are added; explicit points are listed by number. Description keys can also route points into groups by code.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { name = document.project.uniqueName("Point Group", existing: document.project.pointGroups.map(\.name)) }
    }
}

// MARK: - Description keys (feature code management)

struct DescriptionKeysSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss
    @State private var selected: UUID?

    private var keys: [DescriptionKey] { document.project.descriptionKeys }

    private func edit(_ name: String, _ change: @escaping (inout DescriptionKey) -> Void) {
        guard let id = selected else { return }
        document.mutate(name) { p in if let i = p.descriptionKeys.firstIndex(where: { $0.id == id }) { change(&p.descriptionKeys[i]) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Description Keys").font(.headline)
                Text("— \(keys.count) codes; applied to points as they are created or imported").foregroundStyle(.secondary)
                Spacer()
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    List(selection: $selected) {
                        ForEach(keys) { k in
                            HStack {
                                Text(k.code).fontWeight(.semibold).frame(width: 70, alignment: .leading)
                                Text(k.layer).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                                Text(k.pointGroup).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(document.project.points.filter { k.matches($0) }.count)").foregroundStyle(.tertiary)
                            }.tag(k.id)
                        }
                        .onMove { from, to in document.mutate("Reorder Keys") { $0.descriptionKeys.move(fromOffsets: from, toOffset: to) } }
                    }
                    .frame(width: 380, height: 360)
                    HStack {
                        Button { add() } label: { Image(systemName: "plus") }
                        Button { remove() } label: { Image(systemName: "minus") }.disabled(selected == nil)
                        Spacer()
                        Button("Reset to Stock") { document.mutate("Reset Description Keys") { $0.descriptionKeys = DescriptionKey.stock() }; selected = nil }
                    }.controlSize(.small)
                }
                if let id = selected, let k = keys.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Form {
                            TextField("Code (wildcard on the first word)", text: Binding(get: { k.code }, set: { v in edit("Key Code") { $0.code = v } }))
                            TextField("Layer", text: Binding(get: { k.layer }, set: { v in edit("Key Layer") { $0.layer = v } }))
                            TextField("Format ($* raw, $0 code, $1… words)", text: Binding(get: { k.format }, set: { v in edit("Key Format") { $0.format = v } }))
                            TextField("Point group", text: Binding(get: { k.pointGroup }, set: { v in edit("Key Group") { $0.pointGroup = v } }))
                            TextField("Description", text: Binding(get: { k.description }, set: { v in edit("Key Description") { $0.description = v } }))
                            PointStylePickers(document: document, unset: "Leave as it is", styleID: k.pointStyleID, labelStyleID: k.labelStyleID,
                                              setStyle: { v in edit("Key Marker Style") { $0.pointStyleID = v } }, setLabel: { v in edit("Key Label Style") { $0.labelStyleID = v } })
                        }.formStyle(.columns)
                        let sample = document.project.points.first { k.matches($0) }
                        Text(sample.map { "Example: \"\($0.rawDescription)\" → \"\(k.expand($0.rawDescription))\"" } ?? "No current point matches this code.").font(.caption).foregroundStyle(.secondary)
                    }.frame(width: 460)
                } else {
                    VStack { Spacer(); Text("Select a key to edit it. Keys are matched top to bottom; the first match wins.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 300); Spacer() }.frame(width: 460)
                }
            }
            HStack {
                Button("Apply to All Points") { commands.run("APPLYDESCKEYS") }
                Text("sets layer, full description and point group on every matching point").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 900, height: 480)
        .onAppear { selected = keys.first?.id }
    }

    private func add() {
        let k = DescriptionKey(code: "NEW*", layer: "V-NODE", format: "$*")
        document.mutate("Add Description Key") { $0.descriptionKeys.append(k) }
        selected = k.id
    }

    private func remove() {
        guard let id = selected else { return }
        document.mutate("Remove Description Key") { $0.descriptionKeys.removeAll { $0.id == id } }
        selected = nil
    }
}
