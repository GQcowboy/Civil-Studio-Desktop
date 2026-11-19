import SwiftUI
import AppKit
import CivilCore

/// Point Display: the drawing's point styles (the marker: a standard survey
/// symbol or a design of the user's, its size, turn and colour) and point
/// label styles (what the label says, its text and where it sits), with a
/// preview, and which points use each: the default, a point group, or the
/// selected points.
struct PointDisplaySheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState
    @ObservedObject var commands: AppCommands
    @Environment(\.closeDialog) private var dismiss

    enum Tab: String, CaseIterable { case markers = "Markers", labels = "Labels" }
    @State private var tab = Tab.markers
    @State private var styleID: UUID?
    @State private var labelID: UUID?
    @State private var library = PointStyleLibrary.Contents()

    private var p: Project { document.project }
    private var display: PointDisplay { p.pointDisplay }
    private var style: PointStyle? { display.style(id: styleID) }
    private var label: PointLabelStyle? { display.labelStyle(id: labelID) }
    private var selected: Set<UUID> { commands.selectedPointIDs }

    static let colors: [(Int?, String)] = [(nil, "By layer"), (1, "Red"), (30, "Orange"), (2, "Yellow"), (3, "Green"), (4, "Cyan"), (5, "Blue"), (6, "Magenta"), (7, "White / Black"), (8, "Grey"), (9, "Light grey")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Point Display").font(.headline)
                Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Spacer()
                libraryMenu
            }
            HStack(alignment: .top, spacing: 12) {
                list.frame(width: 210)
                ScrollView { Group { if tab == .markers { markerEditor } else { labelEditor } }.padding(.trailing, 6) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                side.frame(width: 250)
            }
            Divider()
            HStack {
                Text("A point uses its own style if it has one, else its point group's (the group lowest in the Point Groups list wins), else the default.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 1080, height: 700)
        .onAppear {
            styleID = display.defaultStyle.id
            labelID = display.defaultLabelStyle.id
            library = PointStyleLibrary.load()
            if ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT_POINTDISPLAY"] == "labels" { tab = .labels }
        }
    }

    // MARK: The lists

    private var list: some View {
        VStack(spacing: 6) {
            if tab == .markers {
                List(selection: $styleID) {
                    ForEach(display.styles) { s in
                        HStack(spacing: 8) {
                            PointPreview(style: s, label: nil, display: display, magnify: 1, fixedMarker: 18).frame(width: 24, height: 24)
                            Text(s.name).lineLimit(1)
                            Spacer()
                            if s.id == display.defaultStyle.id { Text("Default").font(.caption2).foregroundStyle(.secondary) }
                        }.tag(s.id)
                    }
                }
            } else {
                List(selection: $labelID) {
                    ForEach(display.labelStyles) { s in
                        HStack {
                            Image(systemName: s.isVisible ? "textformat" : "eye.slash").foregroundStyle(.secondary).frame(width: 18)
                            Text(s.name).lineLimit(1)
                            Spacer()
                            if s.id == display.defaultLabelStyle.id { Text("Default").font(.caption2).foregroundStyle(.secondary) }
                        }.tag(s.id)
                    }
                }
            }
            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }.help("New style")
                Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.help("Duplicate").disabled(tab == .markers ? style == nil : label == nil)
                Button { remove() } label: { Image(systemName: "minus") }.help("Delete: its points go back to their group's style or the default")
                    .disabled(tab == .markers ? (style == nil || display.styles.count <= 1) : (label == nil || display.labelStyles.count <= 1))
                Spacer()
            }
            .controlSize(.small)
        }
    }

    private func add() {
        if tab == .markers {
            let s = PointStyle(name: p.uniqueName("Point Style", existing: display.styles.map(\.name)), markerID: "circle-cross", size: 10)
            commands.savePointStyle(s); styleID = s.id
        } else {
            let s = PointLabelStyle(name: p.uniqueName("Label Style", existing: display.labelStyles.map(\.name)))
            commands.savePointLabelStyle(s); labelID = s.id
        }
    }

    private func duplicate() {
        if tab == .markers, var s = style {
            s.id = UUID(); s.name = p.uniqueName(s.name, existing: display.styles.map(\.name))
            commands.savePointStyle(s); styleID = s.id
        } else if tab == .labels, var s = label {
            s.id = UUID(); s.name = p.uniqueName(s.name, existing: display.labelStyles.map(\.name))
            s.components = s.components.map { var c = $0; c.id = UUID(); return c }
            commands.savePointLabelStyle(s); labelID = s.id
        }
    }

    private func remove() {
        if tab == .markers, let id = styleID { commands.removePointStyle(id); styleID = document.project.pointDisplay.defaultStyle.id }
        else if tab == .labels, let id = labelID { commands.removePointLabelStyle(id); labelID = document.project.pointDisplay.defaultLabelStyle.id }
    }

    // MARK: Marker editor

    private func set(_ change: (inout PointStyle) -> Void) {
        guard var s = style else { return }
        change(&s); commands.savePointStyle(s)
    }

    @ViewBuilder private var markerEditor: some View {
        if let s = style {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Name").frame(width: 76, alignment: .leading)
                    TextField("Style name", text: Binding(get: { s.name }, set: { v in set { $0.name = v } })).frame(maxWidth: 260)
                }
                ForEach(SurveyMarkerCatalog.categories, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(category).font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 36), spacing: 4)], alignment: .leading, spacing: 4) {
                            ForEach(SurveyMarkerCatalog.all.filter { $0.category == category }) { m in
                                markerButton(selected: s.imageID == nil && s.markerID == m.id, help: m.name) { set { $0.markerID = m.id; $0.imageID = nil } } content: {
                                    Image(nsImage: PointDisplaySheet.icon(m)).renderingMode(.template)
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("My designs").font(.caption).foregroundStyle(.secondary)
                        Button("Import Design…") { if let id = commands.importPointSymbols() { set { $0.imageID = id } } }.controlSize(.small)
                        if let id = s.imageID, display.symbol(id: id) != nil {
                            Button("Remove This Design") { commands.removePointSymbol(id) }.controlSize(.small)
                        }
                    }
                    if display.symbols.isEmpty {
                        Text("Bring in your own symbols as PNG, JPEG, TIFF, PDF or SVG. They are kept in the drawing.").font(.caption).foregroundStyle(.tertiary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 36), spacing: 4)], alignment: .leading, spacing: 4) {
                            ForEach(display.symbols) { design in
                                markerButton(selected: s.imageID == design.id, help: design.name) { set { $0.imageID = design.id } } content: {
                                    if let image = NSImage(data: design.data) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 26, height: 26) }
                                }
                            }
                        }
                    }
                }
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Size")
                        HStack {
                            number(s.size, width: 70) { v in set { $0.size = max(v, 0.1) } }
                            Picker("", selection: Binding(get: { s.sizeMode }, set: { v in set { $0.sizeMode = v } })) {
                                Text("points on screen and paper").tag(PointSizeMode.screen)
                                Text("\(p.linearUnit.abbreviation) in the drawing").tag(PointSizeMode.model)
                            }.labelsHidden().fixedSize()
                            if s.sizeMode == .screen { Slider(value: Binding(get: { s.size }, set: { v in set { $0.size = (v * 2).rounded() / 2 } }), in: 2...48).frame(width: 150) }
                        }
                    }
                    GridRow {
                        Text("Turn")
                        HStack {
                            number(s.rotation, width: 70) { v in set { $0.rotation = v } }
                            Text("degrees counter-clockwise").foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Colour")
                        HStack {
                            colorPicker(s.color) { v in set { $0.color = v } }
                            if s.imageID != nil {
                                Toggle("Draw my design in this colour", isOn: Binding(get: { s.tintImage }, set: { v in set { $0.tintImage = v } }))
                                    .help("For one-colour artwork on a transparent background: the design takes the point's colour instead of its own")
                            }
                        }
                    }
                    if s.imageID == nil {
                        GridRow {
                            Text("Line weight")
                            HStack {
                                number(s.lineWeight, width: 70) { v in set { $0.lineWeight = max(0.25, min(v, 8)) } }
                                Text("points").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        } else { Text("Choose a point style, or add one.").foregroundStyle(.secondary) }
    }

    static func icon(_ m: SurveyMarker) -> NSImage {
        let image = PointMarkerRenderer.icon(m, side: 24, color: .black)
        image.isTemplate = true
        return image
    }

    private func markerButton<C: View>(selected: Bool, help: String, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: action) {
            content()
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.22) : Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func number(_ value: Double, width: CGFloat, _ change: @escaping (Double) -> Void) -> some View {
        TextField("", value: Binding(get: { value }, set: { change($0) }), format: .number.precision(.fractionLength(0...3)))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: width)
    }

    private func colorPicker(_ value: Int?, unset: String = "By layer", _ change: @escaping (Int?) -> Void) -> some View {
        Picker("", selection: Binding(get: { value ?? -1 }, set: { change($0 < 0 ? nil : $0) })) {
            ForEach(PointDisplaySheet.colors, id: \.1) { c in Text(c.0 == nil ? unset : c.1).tag(c.0 ?? -1) }
            // A colour index set elsewhere that is not in the list.
            if let v = value, !PointDisplaySheet.colors.contains(where: { $0.0 == v }) { Text("Colour \(v)").tag(v) }
        }.labelsHidden().fixedSize()
    }

    // MARK: Label editor

    private func setLabel(_ change: (inout PointLabelStyle) -> Void) {
        guard var s = label else { return }
        change(&s); commands.savePointLabelStyle(s)
    }

    @ViewBuilder private var labelEditor: some View {
        if let s = label {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Name").frame(width: 76, alignment: .leading)
                    TextField("Style name", text: Binding(get: { s.name }, set: { v in setLabel { $0.name = v } })).frame(maxWidth: 260)
                    Toggle("Show the label", isOn: Binding(get: { s.isVisible }, set: { v in setLabel { $0.isVisible = v } }))
                }
                Text("What the label says").font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(s.components.enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: 6) {
                            Picker("", selection: Binding(get: { c.kind }, set: { v in setLabel { $0.components[i].kind = v } })) {
                                ForEach(PointLabelStyle.Component.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().frame(width: 150)
                            TextField("before", text: Binding(get: { c.prefix }, set: { v in setLabel { $0.components[i].prefix = v } })).frame(width: 80).help("Text in front, such as EL ")
                            TextField("after", text: Binding(get: { c.suffix }, set: { v in setLabel { $0.components[i].suffix = v } })).frame(width: 70).help("Text behind, such as '")
                            if c.kind.isNumeric {
                                Stepper("\(c.decimals) dec.", value: Binding(get: { c.decimals }, set: { v in setLabel { $0.components[i].decimals = v } }), in: 0...6).fixedSize()
                            } else { Spacer().frame(width: 84) }
                            Button { setLabel { $0.components.swapAt(i, i - 1) } } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                            Button { setLabel { $0.components.swapAt(i, i + 1) } } label: { Image(systemName: "chevron.down") }.disabled(i >= s.components.count - 1)
                            Button { setLabel { $0.components.remove(at: i) } } label: { Image(systemName: "minus") }
                        }
                        .controlSize(.small)
                    }
                    HStack {
                        Menu("Add") {
                            ForEach(PointLabelStyle.Component.Kind.allCases, id: \.self) { k in Button(k.rawValue) { setLabel { $0.components.append(PointLabelStyle.Component(k)) } } }
                        }.fixedSize().controlSize(.small)
                        Picker("", selection: Binding(get: { s.stacked }, set: { v in setLabel { $0.stacked = v } })) {
                            Text("One line each").tag(true); Text("All on one line").tag(false)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                        Spacer()
                    }
                }
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Text height")
                        HStack {
                            number(s.textHeight, width: 70) { v in setLabel { $0.textHeight = max(v, 0.01) } }
                            Picker("", selection: Binding(get: { s.sizeMode }, set: { v in setLabel { $0.sizeMode = v } })) {
                                Text("points on screen and paper").tag(PointSizeMode.screen)
                                Text("\(p.linearUnit.abbreviation) in the drawing").tag(PointSizeMode.model)
                            }.labelsHidden().fixedSize()
                            Toggle("Bold", isOn: Binding(get: { s.bold }, set: { v in setLabel { $0.bold = v } }))
                        }
                    }
                    GridRow {
                        Text("Colour")
                        colorPicker(s.color, unset: "Standard label colour") { v in setLabel { $0.color = v } }
                    }
                    GridRow {
                        Text("Position")
                        HStack {
                            Picker("", selection: Binding(get: { s.position }, set: { v in setLabel { $0.position = v } })) {
                                ForEach(PointLabelStyle.Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().fixedSize()
                            Text("of the marker, a gap of").foregroundStyle(.secondary)
                            number(s.gap, width: 56) { v in setLabel { $0.gap = max(0, min(v, 20)) } }
                            Text("text heights").foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Zoomed out")
                        Toggle("Leave the labels out when they would pile up", isOn: Binding(get: { s.hideWhenZoomedOut }, set: { v in setLabel { $0.hideWhenZoomedOut = v } }))
                    }
                }
                Text("The View tab's Point labels switch still turns every label off and on.").font(.caption).foregroundStyle(.secondary)
            }
        } else { Text("Choose a label style, or add one.").foregroundStyle(.secondary) }
    }

    // MARK: Preview and use

    private var side: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preview").font(.caption).foregroundStyle(.secondary)
            PointPreview(style: style ?? display.defaultStyle, label: label ?? display.defaultLabelStyle, display: display, magnify: 2, fixedMarker: nil)
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            Text("Twice its size on screen. Sizes in drawing units are shown at 1 \(p.linearUnit.abbreviation) = 4 points.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(tab == .markers ? "Use this marker for" : "Use this label for").font(.caption).foregroundStyle(.secondary)
            if tab == .markers, let s = style { uses(isDefault: s.id == display.defaultStyle.id, groupStyle: { $0.pointStyleID }, pointStyle: { $0.pointStyleID }, id: s.id,
                                                    makeDefault: { commands.setDefaultPointStyle(s.id) }, toSelected: { commands.applyPointStyle($0, toPoints: selected) }, toGroup: { commands.setPointStyle($1, forGroup: $0) }) }
            if tab == .labels, let s = label { uses(isDefault: s.id == display.defaultLabelStyle.id, groupStyle: { $0.labelStyleID }, pointStyle: { $0.labelStyleID }, id: s.id,
                                                   makeDefault: { commands.setDefaultPointLabelStyle(s.id) }, toSelected: { commands.applyPointLabelStyle($0, toPoints: selected) }, toGroup: { commands.setPointLabelStyle($1, forGroup: $0) }) }
            Spacer()
        }
    }

    @ViewBuilder private func uses(isDefault: Bool, groupStyle: @escaping (PointGroup) -> UUID?, pointStyle: @escaping (CogoPoint) -> UUID?, id: UUID,
                                   makeDefault: @escaping () -> Void, toSelected: @escaping (UUID?) -> Void, toGroup: @escaping (UUID, UUID?) -> Void) -> some View {
        let own = p.points.filter { pointStyle($0) == id }.count
        VStack(alignment: .leading, spacing: 6) {
            Button(isDefault ? "This Is the Default" : "All Points (Make It the Default)", action: makeDefault).disabled(isDefault)
            HStack {
                Button("The \(selected.count) Selected Point\(selected.count == 1 ? "" : "s")") { toSelected(id) }.disabled(selected.isEmpty)
                if !selected.isEmpty { Button("Clear") { toSelected(nil) }.help("The selected points go back to their group's style or the default") }
            }
            Menu("Point Groups") {
                ForEach(p.pointGroups) { g in
                    Button { toGroup(g.id, groupStyle(g) == id ? nil : id) } label: {
                        if groupStyle(g) == id { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                    }
                }
            }.fixedSize()
            let groups = p.pointGroups.filter { groupStyle($0) == id }.map(\.name)
            Text((isDefault ? "The default. " : "") + (groups.isEmpty ? "" : "Groups: \(groups.joined(separator: ", ")). ") + (own > 0 ? "\(own) point\(own == 1 ? "" : "s") set to it directly." : ""))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.small)
    }

    // MARK: Library (styles kept on this Mac for other drawings)

    private var libraryMenu: some View {
        Menu("My Library") {
            if tab == .markers {
                Button("Save This Marker Style to My Library") { if let s = style { PointStyleLibrary.save(s, display: display); library = PointStyleLibrary.load() } }.disabled(style == nil)
                if !library.styles.isEmpty {
                    Divider()
                    Menu("Add to This Drawing") { ForEach(library.styles) { s in Button(s.name) { styleID = commands.addPointStyleFromLibrary(s, library: library) } } }
                    Menu("Remove from My Library") { ForEach(library.styles) { s in Button(s.name) { PointStyleLibrary.remove(style: s.name); library = PointStyleLibrary.load() } } }
                }
            } else {
                Button("Save This Label Style to My Library") { if let s = label { PointStyleLibrary.save(s); library = PointStyleLibrary.load() } }.disabled(label == nil)
                if !library.labelStyles.isEmpty {
                    Divider()
                    Menu("Add to This Drawing") { ForEach(library.labelStyles) { s in Button(s.name) { labelID = commands.addPointLabelStyleFromLibrary(s) } } }
                    Menu("Remove from My Library") { ForEach(library.labelStyles) { s in Button(s.name) { PointStyleLibrary.remove(labelStyle: s.name); library = PointStyleLibrary.load() } } }
                }
            }
        }
        .fixedSize()
        .help("Styles and designs kept on this Mac, to use in other drawings")
    }
}

/// A sample point drawn with a marker style and, when given, a label style.
struct PointPreview: NSViewRepresentable {
    var style: PointStyle
    var label: PointLabelStyle?
    var display: PointDisplay
    /// How many times its real screen size the sample is drawn.
    var magnify: CGFloat
    /// A set marker size in points, for list rows (whatever the style's size).
    var fixedMarker: CGFloat?

    func makeNSView(context: Context) -> PointPreviewView { PointPreviewView() }
    func updateNSView(_ v: PointPreviewView, context: Context) {
        v.style = style; v.label = label; v.display = display; v.magnify = magnify; v.fixedMarker = fixedMarker
        v.needsDisplay = true
    }
}

final class PointPreviewView: NSView {
    var style = PointStyle.standard
    var label: PointLabelStyle?
    var display = PointDisplay()
    var magnify: CGFloat = 2
    var fixedMarker: CGFloat?

    static let sample = CogoPoint(number: 101, name: "CP1", location: Point3D(easting: 3_100_250.42, northing: 1_700_512.18, elevation: 5280.42), rawDescription: "IP 5/8", fullDescription: "IRON PIN 5/8")

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let theme = ThemeStore.shared.canvas
        let inList = fixedMarker != nil
        if !inList { ctx.setFillColor(theme.background.cgColor); ctx.fill(bounds) }
        // Sizes in drawing units are shown as if a unit were four points.
        let scale = 4.0
        let size = fixedMarker ?? CGFloat(style.screenSize(scale: scale)) * magnify
        let color = inList ? NSColor.labelColor : (style.color.map { theme.aci($0) } ?? theme.pointMarker)
        let raster = window?.backingScaleFactor ?? 2
        var at = CGPoint(x: bounds.midX, y: bounds.midY)
        var text: NSAttributedString?
        var h: CGFloat = 0
        if let label, label.isVisible, !inList {
            h = CGFloat(label.screenHeight(scale: scale)) * magnify
            let lines = label.lines(for: PointPreviewView.sample)
            if !lines.isEmpty {
                let labelColor = label.color.map { theme.aci($0) } ?? (theme.isDark ? NSColor(calibratedWhite: 0.85, alpha: 1) : theme.dim)
                text = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [.font: PointMarkerRenderer.labelFont(label, height: max(h, 1)), .foregroundColor: labelColor])
            }
            // The marker moves off centre so marker and label together sit in the middle.
            if let t = text {
                let d = label.position.direction, block = t.size()
                at.x -= CGFloat(d.x) * min(block.width / 2, bounds.width / 2 - size / 2 - 6)
                at.y -= CGFloat(d.y) * min(block.height / 2, bounds.height / 2 - size / 2 - 6)
            }
        }
        var shown = style
        if inList { shown.rotation = 0 }
        PointMarkerRenderer.draw(shown, display: display, at: [at], size: size, color: color, raster: raster, in: ctx)
        if let t = text, let label {
            t.draw(at: PointMarkerRenderer.labelOrigin(label, at: at, block: t.size(), markerSize: size, textHeight: h))
        }
    }
}

/// A marker or label style choice for a point, a point group or a description
/// key: "follow" (nothing set) or one of the drawing's styles.
struct PointStylePickers: View {
    @ObservedObject var document: ProjectDocument
    /// What nothing set means: "Group or default", "Not set", "Leave as it is".
    var unset: String
    var styleID: UUID?
    var labelStyleID: UUID?
    var setStyle: (UUID?) -> Void
    var setLabel: (UUID?) -> Void

    private static let none = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    var body: some View {
        let display = document.project.pointDisplay
        Picker("Marker style", selection: Binding(get: { display.style(id: styleID)?.id ?? PointStylePickers.none }, set: { setStyle($0 == PointStylePickers.none ? nil : $0) })) {
            Text(unset).tag(PointStylePickers.none)
            ForEach(display.styles) { Text($0.name).tag($0.id) }
        }
        Picker("Label style", selection: Binding(get: { display.labelStyle(id: labelStyleID)?.id ?? PointStylePickers.none }, set: { setLabel($0 == PointStylePickers.none ? nil : $0) })) {
            Text(unset).tag(PointStylePickers.none)
            ForEach(display.labelStyles) { Text($0.name).tag($0.id) }
        }
    }
}
