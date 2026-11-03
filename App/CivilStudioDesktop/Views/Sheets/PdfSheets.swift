import SwiftUI
import AppKit
import CivilCore

// Place PDF: a window showing the page where two control points are marked,
// then either typed drawing coordinates or two picks in the plan view.

/// The page with zoom/pan; clicks mark point A then B.
struct PdfPickView: NSViewRepresentable {
    let url: URL
    let pageIndex: Int
    @Binding var points: [Point2D]

    func makeNSView(context: Context) -> PdfPickNSView {
        let v = PdfPickNSView()
        v.onPick = { p in if points.count >= 2 { points = [p] } else { points.append(p) } }
        v.load(url: url, page: pageIndex)
        return v
    }

    func updateNSView(_ v: PdfPickNSView, context: Context) {
        if v.pageIndex != pageIndex || v.url != url { v.load(url: url, page: pageIndex) }
        v.markers = points
        v.needsDisplay = true
    }
}

final class PdfPickNSView: NSView {
    var url: URL?
    var pageIndex = -1
    var pageSize = CGSize(width: 612, height: 792)
    var markers: [Point2D] = []
    var onPick: ((Point2D) -> Void)?
    private var image: CGImage?
    private var scale: CGFloat = 1     // view pixels per PDF point
    private var offset = CGPoint.zero  // view position of the page's bottom-left
    private var fitted = false
    private var dragStart: CGPoint?
    private var dragMoved = false

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    func load(url: URL, page: Int) {
        self.url = url; pageIndex = page
        pageSize = PdfRenderCache.shared.pageSize(at: url, page: page) ?? pageSize
        image = PdfRenderCache.shared.image(at: url, page: page, pixelWidth: 2048)
        fitted = false
        needsDisplay = true
    }

    private func fit() {
        guard bounds.width > 0, pageSize.width > 0 else { return }
        scale = min((bounds.width - 20) / pageSize.width, (bounds.height - 20) / pageSize.height)
        offset = CGPoint(x: (bounds.width - pageSize.width * scale) / 2, y: (bounds.height - pageSize.height * scale) / 2)
        fitted = true
    }

    private func toView(_ p: Point2D) -> CGPoint { CGPoint(x: offset.x + CGFloat(p.x) * scale, y: offset.y + CGFloat(p.y) * scale) }
    private func toPage(_ v: CGPoint) -> Point2D { Point2D(x: Double((v.x - offset.x) / scale), y: Double((v.y - offset.y) / scale)) }

    override func layout() { super.layout(); if !fitted { fit() } }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if !fitted { fit() }
        ctx.setFillColor(NSColor(calibratedWhite: 0.35, alpha: 1).cgColor); ctx.fill(bounds)
        let rect = CGRect(x: offset.x, y: offset.y, width: pageSize.width * scale, height: pageSize.height * scale)
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 8, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(rect)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        if let image { ctx.interpolationQuality = .high; ctx.draw(image, in: rect) }
        for (i, m) in markers.enumerated() {
            let v = toView(m)
            let color = i == 0 ? NSColor.systemOrange : NSColor.systemBlue
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: v.x - 14, y: v.y)); ctx.addLine(to: CGPoint(x: v.x + 14, y: v.y))
            ctx.move(to: CGPoint(x: v.x, y: v.y - 14)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 14)); ctx.strokePath()
            ctx.strokeEllipse(in: CGRect(x: v.x - 6, y: v.y - 6, width: 12, height: 12))
            NSAttributedString(string: i == 0 ? "A" : "B", attributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: color]).draw(at: CGPoint(x: v.x + 9, y: v.y + 6))
        }
        if markers.count == 2 {
            ctx.setStrokeColor(NSColor.systemGreen.cgColor); ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.move(to: toView(markers[0])); ctx.addLine(to: toView(markers[1])); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        }
        let hint = markers.count < 2 ? "Click point \(markers.count == 0 ? "A" : "B") on the page · scroll to zoom · drag to pan" : "Two points marked · click again to start over"
        NSAttributedString(string: " \(hint) ", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.55)]).draw(at: CGPoint(x: 8, y: 8))
    }

    override func mouseDown(with event: NSEvent) { dragStart = convert(event.locationInWindow, from: nil); dragMoved = false }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let s = dragStart else { return }
        if !dragMoved, hypot(p.x - s.x, p.y - s.y) < 4 { return }
        dragMoved = true
        offset.x += p.x - s.x; offset.y += p.y - s.y
        dragStart = p
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        guard !dragMoved else { return }
        let v = convert(event.locationInWindow, from: nil)
        let p = toPage(v)
        guard p.x >= 0, p.y >= 0, p.x <= Double(pageSize.width), p.y <= Double(pageSize.height) else { return }
        onPick?(p)
    }
    override func scrollWheel(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 50 : event.scrollingDeltaY
        let factor = pow(1.25, dy * (event.isDirectionInvertedFromDevice ? -1 : 1))
        let before = toPage(v)
        scale = max(0.05, min(40, scale * factor))
        let after = toView(before)
        offset.x += v.x - after.x; offset.y += v.y - after.y
        needsDisplay = true
    }
    override func magnify(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        let before = toPage(v)
        scale = max(0.05, min(40, scale * (1 + event.magnification)))
        let after = toView(before)
        offset.x += v.x - after.x; offset.y += v.y - after.y
        needsDisplay = true
    }
}

/// PDFATTACH's dialog: page, two page points, drawing points typed or picked.
struct PlacePdfSheet: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let url: URL
    let existing: UUID?
    @State private var pageIndex = 0
    @State private var name = ""
    @State private var points: [Point2D] = []
    @State private var pick = true
    @State private var ax = 0.0
    @State private var ay = 0.0
    @State private var bx = 100.0
    @State private var by = 0.0
    @State private var opacity = 0.7
    @State private var frame = true
    @State private var mono = false

    private var pageCount: Int { PdfRenderCache.shared.pageCount(at: url) }
    private var pageSize: CGSize { PdfRenderCache.shared.pageSize(at: url, page: pageIndex) ?? CGSize(width: 612, height: 792) }

    private var draft: PdfUnderlay? {
        guard points.count == 2 else { return nil }
        let rel = ExternalReference.relativePath(of: url, to: document.fileURL)
        var u = PdfUnderlay(name: document.project.uniquePdfName(name.isEmpty ? url.deletingPathExtension().lastPathComponent : name), path: rel ?? url.path, isRelative: rel != nil, pageIndex: pageIndex, pageWidth: Double(pageSize.width), pageHeight: Double(pageSize.height), pagePoints: points, worldPoints: [Point2D(x: ax, y: ay), Point2D(x: bx, y: by)], opacity: opacity, layer: document.project.currentLayer, showFrame: frame, isMonochrome: mono)
        if let id = existing, let old = document.project.pdfUnderlay(id: id) { u.id = id; u.name = old.name; u.layer = old.layer; u.isOn = old.isOn }
        return u
    }

    var body: some View {
        SheetFrame(title: existing == nil ? "Place PDF" : "Re-place PDF", primary: pick ? "Place (pick points)" : "Place", canSubmit: draft != nil && (pick || Point2D(x: ax, y: ay).distance(to: Point2D(x: bx, y: by)) > 1e-9), onSubmit: {
            guard let d = draft else { return }
            if pick {
                PdfPlaceCommand.preset = (d, existing)
                DispatchQueue.main.async { commands.run("-PDFPLACE") }
            } else if existing != nil {
                commands.updatePdfUnderlay(d)
            } else {
                commands.addPdfUnderlay(d)
            }
        }) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    PdfPickView(url: url, pageIndex: pageIndex, points: $points).frame(width: 620, height: 460).cornerRadius(4)
                    HStack {
                        if pageCount > 1 {
                            Picker("Page", selection: Binding(get: { pageIndex }, set: { pageIndex = $0; points = [] })) { ForEach(0..<max(pageCount, 1), id: \.self) { Text("\($0 + 1) of \(pageCount)").tag($0) } }.frame(width: 160)
                        } else { Text("1 page").foregroundStyle(.secondary) }
                        Text(String(format: "%.1f × %.1f in", pageSize.width / 72, pageSize.height / 72)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear points") { points = [] }.disabled(points.isEmpty)
                    }.controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Form {
                        TextField("Name", text: $name)
                        LabeledContent("Point A", value: points.count > 0 ? String(format: "%.1f, %.1f pt", points[0].x, points[0].y) : "click on the page")
                        LabeledContent("Point B", value: points.count > 1 ? String(format: "%.1f, %.1f pt", points[1].x, points[1].y) : "click on the page")
                        if points.count == 2 { LabeledContent("A–B on paper", value: String(format: "%.3f in", points[0].distance(to: points[1]) / 72)) }
                        Picker("Drawing points", selection: $pick) {
                            Text("Pick in the plan view after Place").tag(true)
                            Text("Type coordinates").tag(false)
                        }.pickerStyle(.radioGroup)
                        if !pick {
                            NumberField(label: "A easting", value: $ax, format: "%.3f"); NumberField(label: "A northing", value: $ay, format: "%.3f")
                            NumberField(label: "B easting", value: $bx, format: "%.3f"); NumberField(label: "B northing", value: $by, format: "%.3f")
                            if let d = draft { LabeledContent("Resulting scale", value: String(format: "1 in = %.3f %@ · rotation %.2f°", d.unitsPerInch, document.project.linearUnit.abbreviation, d.rotation * 180 / .pi)) }
                        }
                        HStack { Text("Opacity"); Slider(value: $opacity, in: 0.1...1); Text(String(format: "%.0f%%", opacity * 100)).frame(width: 40) }
                        Toggle("Show frame", isOn: $frame)
                        Toggle("Monochrome", isOn: $mono)
                    }.formStyle(.columns).frame(width: 300)
                    Text("Mark two known points on the sheet (property corners, control points, a scale bar's ends), then give the same two points in the drawing. The sheet is scaled and rotated to fit them; it is never skewed. The PDF stays linked to its file.").font(.caption).foregroundStyle(.secondary).frame(width: 300, alignment: .leading)
                }
            }
        }
        .frame(width: 980)
        .onAppear {
            name = url.deletingPathExtension().lastPathComponent
            if let id = existing, let u = document.project.pdfUnderlay(id: id) {
                name = u.name; pageIndex = u.pageIndex; points = u.pagePoints; opacity = u.opacity; frame = u.showFrame; mono = u.isMonochrome
                if u.worldPoints.count == 2 { ax = u.worldPoints[0].x; ay = u.worldPoints[0].y; bx = u.worldPoints[1].x; by = u.worldPoints[1].y }
            }
        }
    }
}

/// Properties palette for a PDF underlay.
struct PdfUnderlayEditor: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var commands: AppCommands
    let index: Int
    @State private var name = ""

    private var p: Project { document.project }

    var body: some View {
        if index < p.pdfUnderlays.count { editor(p.pdfUnderlays[index]) }
    }

    @ViewBuilder private func editor(_ u: PdfUnderlay) -> some View {
        let url = u.fileURL(hostURL: document.fileURL)
        let exists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        SectionHeader("PDF Underlay")
        Form {
            Section("Sheet") {
                TextField("Name", text: Binding(get: { name.isEmpty ? u.name : name }, set: { name = $0 }), onCommit: { edit(u) { $0.name = name }; name = "" })
                LabeledContent("File", value: u.path + (u.isRelative ? " (relative)" : ""))
                LabeledContent("Status", value: exists ? "Found" : "Not found")
                if let url, exists, PdfRenderCache.shared.pageCount(at: url) > 1 {
                    Picker("Page", selection: Binding(get: { u.pageIndex }, set: { v in edit(u) { $0.pageIndex = v; if let s = PdfRenderCache.shared.pageSize(at: url, page: v) { $0.pageWidth = Double(s.width); $0.pageHeight = Double(s.height) } } })) {
                        ForEach(0..<PdfRenderCache.shared.pageCount(at: url), id: \.self) { Text("\($0 + 1)").tag($0) }
                    }
                } else { LabeledContent("Page", value: "\(u.pageIndex + 1)") }
                LabeledContent("Paper", value: String(format: "%.1f × %.1f in", u.pageWidth / 72, u.pageHeight / 72))
                LabeledContent("Scale", value: String(format: "1 in = %.3f %@", u.unitsPerInch, p.linearUnit.abbreviation))
                LabeledContent("Rotation", value: String(format: "%.2f°", u.rotation * 180 / .pi))
            }
            Section("Control points") {
                NumberField(label: "A easting", value: Binding(get: { u.worldPoints.first?.x ?? 0 }, set: { v in edit(u) { if !$0.worldPoints.isEmpty { $0.worldPoints[0].x = v } } }))
                NumberField(label: "A northing", value: Binding(get: { u.worldPoints.first?.y ?? 0 }, set: { v in edit(u) { if !$0.worldPoints.isEmpty { $0.worldPoints[0].y = v } } }))
                NumberField(label: "B easting", value: Binding(get: { u.worldPoints.count > 1 ? u.worldPoints[1].x : 0 }, set: { v in edit(u) { if $0.worldPoints.count > 1 { $0.worldPoints[1].x = v } } }))
                NumberField(label: "B northing", value: Binding(get: { u.worldPoints.count > 1 ? u.worldPoints[1].y : 0 }, set: { v in edit(u) { if $0.worldPoints.count > 1 { $0.worldPoints[1].y = v } } }))
                LabeledContent("Page A", value: u.pagePoints.first.map { String(format: "%.1f, %.1f pt", $0.x, $0.y) } ?? "—")
                LabeledContent("Page B", value: u.pagePoints.count > 1 ? String(format: "%.1f, %.1f pt", u.pagePoints[1].x, u.pagePoints[1].y) : "—")
            }
            Section("Display") {
                Toggle("Show", isOn: Binding(get: { u.isOn }, set: { v in edit(u) { $0.isOn = v } }))
                HStack { Text("Opacity"); Slider(value: Binding(get: { u.opacity }, set: { v in edit(u) { $0.opacity = v } }), in: 0.1...1); Text(String(format: "%.0f%%", u.opacity * 100)).frame(width: 40) }
                Toggle("Show frame", isOn: Binding(get: { u.showFrame }, set: { v in edit(u) { $0.showFrame = v } }))
                Toggle("Monochrome", isOn: Binding(get: { u.isMonochrome }, set: { v in edit(u) { $0.isMonochrome = v } }))
                Picker("Layer", selection: Binding(get: { u.layer }, set: { v in edit(u) { $0.layer = v } })) { ForEach(p.layers) { l in Text(l.name).tag(l.name) } }
            }
        }.formStyle(.grouped).scrollDisabled(true)
        HStack {
            Button("Re-place…") { if let url { commands.present(.placePdf(url, u.id)) } }.disabled(url == nil || !exists)
            Button("Zoom to") { document.viewState.selection = .pdfUnderlay(u.id); commands.zoomExtents() }
            Button("Move") { commands.run("MOVE") }
            Button("Delete", role: .destructive) { commands.delete(.pdfUnderlay(u.id)) }
        }.controlSize(.small)
    }

    private func edit(_ u: PdfUnderlay, _ change: @escaping (inout PdfUnderlay) -> Void) {
        document.mutate("Edit PDF Underlay") { proj in if let i = proj.pdfUnderlayIndex(u.id) { change(&proj.pdfUnderlays[i]) } }
    }
}
