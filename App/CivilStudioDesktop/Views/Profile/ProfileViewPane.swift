import SwiftUI
import AppKit
import Combine
import CivilCore

/// Profile view: station along X, elevation (vertically exaggerated) along Y,
/// with the grid, EG and layout profiles and PVIs of the selected alignment.
/// It zooms and pans as the plan view does: the wheel or a pinch zooms about
/// the cursor, ⌥-drag or a middle-button drag pans, a two-finger scroll pans
/// (or zooms, per View ▸ Navigation), and the button in its header, or a
/// double-click of the middle button, shows the whole profile again.
/// Pipes, structures, superlines, other alignments, lot lines and linework
/// are drawn where they cross the profile's line; the Crossings menu in the
/// header chooses which kinds, for the drawing.
struct ProfileViewPane: View {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.caption).fontWeight(.semibold)
                Spacer()
                AddToSheetMenu(document: document, grab: .profile).font(.caption).controlSize(.small)
                Menu("Crossings") {
                    ForEach(ProfileCrossing.Kind.allCases, id: \.self) { kind in
                        Toggle(kind.title, isOn: Binding(get: { document.project.profileCrossingKinds.contains(kind) }, set: { on in
                            document.mutate(on ? "Show Profile Crossings" : "Hide Profile Crossings") { if on { $0.profileCrossingKinds.insert(kind) } else { $0.profileCrossingKinds.remove(kind) } }
                        }))
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().font(.caption).controlSize(.small)
                .help("What is drawn where it crosses the profile: pipes at their invert, structures the line passes through, superlines at their elevation, other alignments, lot lines and linework")
                if let v = document.profileViewport {
                    Text(v.zoom >= 10 ? String(format: "%.0f×", v.zoom) : String(format: "%.1f×", v.zoom)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { viewState.profileViewport = nil } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .buttonStyle(.borderless).disabled(document.profileViewport == nil)
                    .help("Show the whole profile (or double-click the middle button). Scroll or pinch zooms, ⌥-drag or middle-drag pans.")
                    .accessibilityLabel("Show the whole profile")
                if let qp = viewState.quickProfile {
                    Text("\(qp.surfaces.count) surface\(qp.surfaces.count == 1 ? "" : "s"), \(qp.cloud.count) cloud points").font(.caption).foregroundStyle(.secondary)
                    Button { document.commands.clearQuickProfile() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).help("Close the quick profile")
                } else if let aid = document.contextAlignmentID, let a = document.alignment(aid), !a.profiles.isEmpty {
                    Text("\(a.profiles.count) profile\(a.profiles.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).frame(height: 20).background(.bar)
            ProfileCanvas(document: document, viewState: viewState)
        }
    }

    private var title: String {
        if let qp = viewState.quickProfile { return String(format: "Quick Profile — %.2f %@", qp.length, document.project.linearUnit.abbreviation) }
        if let aid = document.contextAlignmentID, let a = document.alignment(aid) { return "Profile View — \(a.name)" }
        return "Profile View — select an alignment"
    }
}

struct ProfileCanvas: NSViewRepresentable {
    @ObservedObject var document: ProjectDocument
    @ObservedObject var viewState: ViewState

    func makeNSView(context: Context) -> ProfileNSView {
        let v = ProfileNSView(); v.document = document; return v
    }

    func updateNSView(_ nsView: ProfileNSView, context: Context) {
        nsView.document = document
        nsView.needsDisplay = true
    }
}

final class ProfileNSView: NSView {
    weak var document: ProjectDocument? { didSet { subscribe() } }
    private var cancellables: Set<AnyCancellable> = []
    private var trackingArea: NSTrackingArea?
    private let margin = CGSize(width: 56, height: 28)

    override var isFlipped: Bool { false }

    private func subscribe() {
        cancellables.removeAll()
        guard let doc = document else { return }
        doc.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
        doc.viewState.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(t); trackingArea = t
    }

    private struct Frame {
        var staRange: ClosedRange<Double>
        var elevRange: ClosedRange<Double>
        var plot: CGRect
        func x(_ s: Double) -> CGFloat { plot.minX + CGFloat((s - staRange.lowerBound) / max(staRange.upperBound - staRange.lowerBound, 1e-9)) * plot.width }
        func y(_ z: Double) -> CGFloat { plot.minY + CGFloat((z - elevRange.lowerBound) / max(elevRange.upperBound - elevRange.lowerBound, 1e-9)) * plot.height }
        func station(atX x: CGFloat) -> Double { staRange.lowerBound + Double((x - plot.minX) / max(plot.width, 1)) * (staRange.upperBound - staRange.lowerBound) }
        func elevation(atY y: CGFloat) -> Double { elevRange.lowerBound + Double((y - plot.minY) / max(plot.height, 1)) * (elevRange.upperBound - elevRange.lowerBound) }
        var stationSpan: Double { staRange.upperBound - staRange.lowerBound }
        var elevationSpan: Double { elevRange.upperBound - elevRange.lowerBound }
    }

    // MARK: Zoom and pan

    static let zoomLimits = 0.5...2000.0

    /// The fitted axes as the viewport shows them: the same plot, a smaller (or shifted) stretch of stations and
    /// elevations. Zooming scales both axes alike, so the vertical exaggeration stays what it is set to.
    private func viewed(_ fit: Frame) -> Frame {
        guard let v = document?.profileViewport else { return fit }
        let sc = (fit.staRange.lowerBound + fit.staRange.upperBound) / 2 + v.station
        let zc = (fit.elevRange.lowerBound + fit.elevRange.upperBound) / 2 + v.elevation
        let sh = fit.stationSpan / v.zoom / 2, zh = fit.elevationSpan / v.zoom / 2
        return Frame(staRange: (sc - sh)...(sc + sh), elevRange: (zc - zh)...(zc + zh), plot: fit.plot)
    }

    /// Stores a viewport, keeping its middle over the profile (it cannot be panned out of sight) and dropping
    /// it altogether when it is the fitted view again.
    private func setViewport(zoom: Double, station: Double, elevation: Double, fit: Frame) {
        guard let doc = document, let subject = doc.profileSubject else { return }
        let z = min(max(zoom, ProfileNSView.zoomLimits.lowerBound), ProfileNSView.zoomLimits.upperBound)
        let s = min(max(station, -fit.stationSpan / 2), fit.stationSpan / 2)
        let e = min(max(elevation, -fit.elevationSpan / 2), fit.elevationSpan / 2)
        let fitted = abs(z - 1) < 1e-6 && abs(s) < fit.stationSpan * 1e-6 && abs(e) < fit.elevationSpan * 1e-6
        let next = fitted ? nil : ProfileViewport(subject: subject, zoom: z, station: s, elevation: e)
        if doc.viewState.profileViewport != next { doc.viewState.profileViewport = next }
        needsDisplay = true
    }

    /// Zooms by a factor, keeping the station and elevation under `anchor` where they are.
    func zoom(by factor: Double, at anchor: CGPoint) {
        guard factor > 0, factor != 1, let fit = currentFrame(fitted: true), let doc = document else { return }
        let before = viewed(fit)
        let s0 = before.station(atX: anchor.x), z0 = before.elevation(atY: anchor.y)
        let old = doc.profileViewport
        let zoom = min(max((old?.zoom ?? 1) * factor, ProfileNSView.zoomLimits.lowerBound), ProfileNSView.zoomLimits.upperBound)
        // The same spot on screen, at the new zoom, with the middle where it was: move the middle by the difference.
        let fx = Double((anchor.x - fit.plot.midX) / max(fit.plot.width, 1)), fy = Double((anchor.y - fit.plot.midY) / max(fit.plot.height, 1))
        let sMid = (fit.staRange.lowerBound + fit.staRange.upperBound) / 2, zMid = (fit.elevRange.lowerBound + fit.elevRange.upperBound) / 2
        setViewport(zoom: zoom, station: s0 - fx * fit.stationSpan / zoom - sMid, elevation: z0 - fy * fit.elevationSpan / zoom - zMid, fit: fit)
    }

    /// Pans by a distance on screen (points): what is under the cursor follows it.
    func pan(by d: CGSize) {
        guard let fit = currentFrame(fitted: true), let doc = document else { return }
        let now = viewed(fit), old = doc.profileViewport
        setViewport(zoom: old?.zoom ?? 1,
                    station: (old?.station ?? 0) - Double(d.width) * now.stationSpan / Double(max(fit.plot.width, 1)),
                    elevation: (old?.elevation ?? 0) - Double(d.height) * now.elevationSpan / Double(max(fit.plot.height, 1)), fit: fit)
    }

    /// The whole profile again.
    func zoomExtents() { document?.viewState.profileViewport = nil; needsDisplay = true }

    /// The stations and elevations on screen, for the log of a headless check.
    var visibleRanges: (stations: ClosedRange<Double>, elevations: ClosedRange<Double>)? { currentFrame().map { ($0.staRange, $0.elevRange) } }

    /// Wheel, trackpad and pinch as in the plan view: a mouse wheel zooms a fixed step per notch; a two-finger
    /// scroll pans, or zooms when View ▸ Navigation says so; ⌘ flips that for one gesture.
    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        var zooms = !precise || ThemeStore.shared.scrollWheel == .zoom
        if event.modifierFlags.contains(.command) { zooms.toggle() }
        if zooms {
            let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            let factor: CGFloat
            if precise {
                factor = pow(1.004, event.scrollingDeltaY * flip)
            } else {
                var notches = event.deltaY * flip
                if notches == 0 { notches = event.scrollingDeltaY * flip > 0 ? 1 : (event.scrollingDeltaY * flip < 0 ? -1 : 0) }
                factor = pow(1.25, max(-4, min(4, notches)))
            }
            zoom(by: Double(factor), at: convert(event.locationInWindow, from: nil))
        } else {
            let k: CGFloat = precise ? 1 : 10
            pan(by: CGSize(width: event.scrollingDeltaX * k, height: -event.scrollingDeltaY * k))
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: Double(1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    private var panLast: CGPoint?

    override func otherMouseDown(with event: NSEvent) {
        if event.clickCount == 2 { panLast = nil; zoomExtents(); return }
        panLast = convert(event.locationInWindow, from: nil)
    }
    override func otherMouseDragged(with event: NSEvent) { dragPan(event) }
    override func otherMouseUp(with event: NSEvent) { panLast = nil }

    private func dragPan(_ event: NSEvent) {
        guard let last = panLast else { return }
        let v = convert(event.locationInWindow, from: nil)
        pan(by: CGSize(width: v.x - last.x, height: v.y - last.y))
        panLast = v
    }

    /// Pipe networks shown on this alignment's profile: those referencing it,
    /// plus the selected network.
    private func networks(for aid: UUID, doc: ProjectDocument) -> [PipeNetwork] {
        doc.project.pipeNetworks.filter { $0.referenceAlignmentID == aid || doc.viewState.selection?.networkID == $0.id }
    }

    /// What crosses the profile showing, found from the plan.
    func crossings(_ doc: ProjectDocument) -> [ProfileCrossing] { doc.showingProfileCrossings }

    private func crossingStyle(_ doc: ProjectDocument) -> ProfileCrossingStyle {
        var selected = Set(doc.viewState.selectedRefs.map { ref -> UUID in
            switch ref {
            case .drawing(let id), .cogoPoint(let id), .alignment(let id), .xref(let id), .pdf(let id), .pointCloud(let id): return id
            case .parcel(_, let id), .featureLine(_, let id), .structure(_, let id), .pipeRun(_, let id): return id
            }
        })
        switch doc.viewState.selection {
        case .pipe(_, let id)?, .structure(_, let id)?, .featureLine(_, let id)?, .parcel(_, let id)?, .entity(let id)?: selected.insert(id)
        default: break
        }
        return .screen(selected: selected)
    }

    private func frame(for a: Alignment, geometry g: AlignmentGeometry, exaggeration: Double, fitted: Bool = false) -> Frame? {
        var zmin = Double.infinity, zmax = -Double.infinity
        for p in a.profiles {
            for s in ProfileGeometry.samples(of: p, interval: 5) { zmin = min(zmin, s.elevation); zmax = max(zmax, s.elevation) }
        }
        if let doc = document {
            for n in networks(for: a.id, doc: doc) {
                for s in n.structures { zmin = min(zmin, n.sumpElevation(of: s, catalog: doc.project.structureCatalog)); zmax = max(zmax, s.rimElevation) }
                for r in n.runs { for v in r.points { zmin = min(zmin, v.z) } }
            }
        }
        // A pipe crossing a little below the profiles is part of the picture.
        if let doc = document { ProfileCrossingDrawing.widen(&zmin, &zmax, for: crossings(doc), unit: doc.project.linearUnit) }
        if !zmin.isFinite { zmin = 0; zmax = 10 }
        if zmax - zmin < 1 { zmax = zmin + 1 }
        let plot = CGRect(x: margin.width, y: margin.height, width: bounds.width - margin.width - 16, height: bounds.height - margin.height - 12)
        guard plot.width > 10, plot.height > 10 else { return nil }
        // Fit the exaggerated elevation range into the plot height: the
        // station span maps to the width, elevation span * exaggeration maps to
        // the same scale; grow the elevation range if the plot is taller.
        let staSpan = max(g.length, 1)
        let unitsPerPixel = staSpan / Double(plot.width)
        let neededZSpan = Double(plot.height) * unitsPerPixel / exaggeration
        let zSpan = max(zmax - zmin, neededZSpan)
        let zc = (zmin + zmax) / 2
        let fit = Frame(staRange: g.startingStation...(g.startingStation + staSpan), elevRange: (zc - zSpan / 2)...(zc + zSpan / 2), plot: plot)
        return fitted ? fit : viewed(fit)
    }

    private func frame(forQuick qp: QuickProfile, exaggeration: Double, fitted: Bool = false) -> Frame? {
        var (zmin, zmax) = qp.elevationRange.map { ($0.lowerBound, $0.upperBound) } ?? (0, 10)
        if qp.elevationRange != nil, let doc = document { ProfileCrossingDrawing.widen(&zmin, &zmax, for: crossings(doc), unit: doc.project.linearUnit) }
        if zmax - zmin < 1 { zmax = zmin + 1 }
        let plot = CGRect(x: margin.width, y: margin.height, width: bounds.width - margin.width - 16, height: bounds.height - margin.height - 12)
        guard plot.width > 10, plot.height > 10 else { return nil }
        let staSpan = max(qp.length, 1)
        let unitsPerPixel = staSpan / Double(plot.width)
        let neededZSpan = Double(plot.height) * unitsPerPixel / exaggeration
        let zSpan = max(zmax - zmin, neededZSpan)
        let zc = (zmin + zmax) / 2
        let fit = Frame(staRange: 0...staSpan, elevRange: (zc - zSpan / 2)...(zc + zSpan / 2), plot: plot)
        return fitted ? fit : viewed(fit)
    }

    /// The quick profile: cloud points first (scan colour or class colour),
    /// then every surface line with its name.
    private func drawQuick(_ ctx: CGContext, _ qp: QuickProfile, doc: ProjectDocument) {
        let unit = doc.project.linearUnit
        guard let fr = frame(forQuick: qp, exaggeration: doc.viewState.profileExaggeration) else { return }
        drawGrid(ctx, fr, unit: unit)
        ctx.saveGState()
        ctx.clip(to: fr.plot)
        if !qp.cloud.isEmpty {
            let aci = ThemeStore.shared.canvas
            let style = doc.project.pointClouds.first?.style
            for pt in qp.cloud {
                let color: NSColor = qp.cloudByClass ? aci.aci(style?.color(forClass: pt.cls) ?? 7) : NSColor(calibratedRed: CGFloat(pt.rgb.0) / 255, green: CGFloat(pt.rgb.1) / 255, blue: CGFloat(pt.rgb.2) / 255, alpha: 1)
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: fr.x(pt.offset) - 0.75, y: fr.y(pt.z) - 0.75, width: 1.5, height: 1.5))
            }
        }
        let colors = [NSColor(calibratedRed: 0.35, green: 0.8, blue: 0.35, alpha: 1), NSColor(calibratedRed: 0.35, green: 0.6, blue: 1, alpha: 1), NSColor.systemOrange, NSColor.systemPurple, NSColor.systemPink]
        for (i, line) in qp.surfaces.enumerated() {
            let base = colors[i % colors.count]
            ctx.setStrokeColor(base.cgColor); ctx.setLineWidth(1.6)
            for run in line.runs {
                guard let f = run.first else { continue }
                ctx.move(to: CGPoint(x: fr.x(f.offset), y: fr.y(f.elevation)))
                for smp in run.dropFirst() { ctx.addLine(to: CGPoint(x: fr.x(smp.offset), y: fr.y(smp.elevation))) }
                ctx.strokePath()
            }
            if let end = line.runs.last?.last {
                // The name sits at the line's end, or where the line leaves the right of a zoomed view.
                var at = (offset: end.offset, elevation: end.elevation)
                if end.offset > fr.staRange.upperBound, let z = qp.elevations(at: fr.staRange.upperBound).first(where: { $0.0 == line.name })?.1 { at = (fr.staRange.upperBound, z) }
                NSAttributedString(string: line.name, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: base]).draw(at: CGPoint(x: min(fr.x(at.offset) + 4, fr.plot.maxX - 80), y: fr.y(at.elevation) + 4 + CGFloat(i) * 2))
            }
        }
        let crossing = crossings(doc)
        ProfileCrossingDrawing.draw(crossing, in: ctx, plot: fr.plot, x: fr.x, y: fr.y, style: crossingStyle(doc))
        ctx.restoreGState()
        if qp.surfaces.isEmpty && qp.cloud.isEmpty { hint(ctx, "Nothing along the line: no surface covers it and no cloud points fall in the slab.") }
        if let h = doc.viewState.hoveredStation, fr.staRange.contains(h) {
            let x = fr.x(h)
            ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: x, y: fr.plot.minY)); ctx.addLine(to: CGPoint(x: x, y: fr.plot.maxY)); ctx.strokePath()
            var lines = [StationFormatter(unit: unit).string(for: h)]
            for (name, z) in qp.elevations(at: h) { lines.append(String(format: "%@: %.3f", name, z)) }
            let near = qp.cloud.filter { abs($0.offset - h) <= max(qp.length / 400, 0.1) }
            if let lo = near.map(\.z).min(), let hi = near.map(\.z).max() { lines.append(String(format: "cloud: %.2f – %.2f (%d pts)", lo, hi, near.count)) }
            for c in crossing where abs(fr.x(c.station) - x) <= 5 { lines.append(c.readout(unit: unit)) }
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: ThemeStore.shared.canvas.foreground]
            let s = NSAttributedString(string: lines.joined(separator: "\n"), attributes: attrs)
            let size = s.size()
            s.draw(at: CGPoint(x: min(x + 8, fr.plot.maxX - size.width), y: fr.plot.maxY - size.height - 4))
        }
    }

    // MARK: Picking a stretch (a station range prompt, as for Profile Stretch to Sheet)

    private var rangeDragStart: Double?

    private var wantsRange: Bool {
        if let pr = document?.engine.currentPrompt, case .screen(.stationRange) = pr.kind { return true }
        return false
    }

    /// The axes of what is showing: the quick profile, or the alignment's profiles.
    private func currentFrame(fitted: Bool = false) -> Frame? {
        guard let doc = document else { return nil }
        if let qp = doc.viewState.quickProfile { return frame(forQuick: qp, exaggeration: doc.viewState.profileExaggeration, fitted: fitted) }
        guard let aid = doc.contextAlignmentID, let a = doc.alignment(aid) else { return nil }
        let g = doc.cache.geometry(for: a)
        return g.length > 0 ? frame(for: a, geometry: g, exaggeration: doc.viewState.profileExaggeration, fitted: fitted) : nil
    }

    private func station(at event: NSEvent, _ fr: Frame) -> Double {
        let v = convert(event.locationInWindow, from: nil)
        return fr.station(atX: max(fr.plot.minX, min(fr.plot.maxX, v.x)))
    }

    /// The stretch being dragged (or the whole plot outlined while the prompt waits), over everything else.
    private func drawRangePick(_ ctx: CGContext, _ doc: ProjectDocument) {
        guard wantsRange, let fr = currentFrame() else { return }
        ctx.resetClip()
        let accent = NSColor.controlAccentColor
        if let r = doc.viewState.profileRangeDrag {
            let x0 = fr.x(r.lowerBound), x1 = fr.x(r.upperBound)
            let band = CGRect(x: x0, y: fr.plot.minY, width: max(x1 - x0, 1), height: fr.plot.height)
            ctx.setFillColor(accent.withAlphaComponent(0.18).cgColor); ctx.fill(band)
            ctx.setStrokeColor(accent.cgColor); ctx.setLineWidth(1.5); ctx.stroke(band)
            let fmt = StationFormatter(unit: doc.project.linearUnit, decimals: 0)
            let label = NSAttributedString(string: "\(fmt.string(for: r.lowerBound)) to \(fmt.string(for: r.upperBound))", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: accent])
            label.draw(at: CGPoint(x: min(max(x0 + 4, fr.plot.minX + 2), fr.plot.maxX - label.size().width - 2), y: fr.plot.minY + 4))
        } else {
            ctx.setStrokeColor(accent.withAlphaComponent(0.7).cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.stroke(fr.plot.insetBy(dx: 0.5, dy: 0.5)); ctx.setLineDash(phase: 0, lengths: [])
            let label = NSAttributedString(string: "Drag across the stretch to put on the sheet", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: accent])
            label.draw(at: CGPoint(x: fr.plot.midX - label.size().width / 2, y: fr.plot.minY + 4))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if panLast != nil { dragPan(event); return }
        guard let s = rangeDragStart, let fr = currentFrame(), let doc = document else { return }
        let e = station(at: event, fr)
        doc.viewState.profileRangeDrag = min(s, e)...max(s, e)
    }

    override func mouseUp(with event: NSEvent) {
        if panLast != nil { panLast = nil; return }
        guard let s = rangeDragStart, let fr = currentFrame(), let doc = document else { return }
        rangeDragStart = nil
        let e = station(at: event, fr)
        // A click without a drag is not a stretch.
        guard abs(fr.x(e) - fr.x(s)) >= 4 else { doc.viewState.profileRangeDrag = nil; return }
        doc.viewState.profileRangeDrag = nil
        doc.engine.submitScreenPick(.stationRange(min(s, e), max(s, e)))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let doc = document else { return }
        drawContent(ctx, doc)
        drawRangePick(ctx, doc)
    }

    private func drawContent(_ ctx: CGContext, _ doc: ProjectDocument) {
        let theme = ThemeStore.shared.canvas
        ctx.setFillColor(theme.profileBackground.cgColor); ctx.fill(bounds)
        if let qp = doc.viewState.quickProfile { drawQuick(ctx, qp, doc: doc); return }
        guard let aid = doc.contextAlignmentID, let a = doc.alignment(aid) else {
            hint(ctx, "Select an alignment, corridor or pipe network to see profiles.")
            return
        }
        let g = doc.cache.geometry(for: a)
        guard g.length > 0, let fr = frame(for: a, geometry: g, exaggeration: doc.viewState.profileExaggeration) else { return }
        let unit = doc.project.linearUnit
        drawGrid(ctx, fr, unit: unit)
        if a.profiles.isEmpty { hint(ctx, "No profiles. Use Home ▸ Profile (Create Surface Profile) or Profile Creation Tools.") }
        // Zoomed in, the profiles run past the axes: nothing is drawn outside the plot.
        ctx.saveGState()
        ctx.clip(to: fr.plot)
        for p in a.profiles {
            let selected: Bool = { if case .profile(_, let pid) = doc.viewState.selection { return pid == p.id } else { return false } }()
            drawProfile(ctx, p, fr, selected: selected)
        }
        if doc.viewState.showPipeNetworks {
            for n in networks(for: aid, doc: doc) { drawNetwork(ctx, n, geometry: g, fr, selection: doc.viewState.selection, doc: doc) }
        }
        let crossing = crossings(doc)
        ProfileCrossingDrawing.draw(crossing, in: ctx, plot: fr.plot, x: fr.x, y: fr.y, style: crossingStyle(doc))
        if let cid = doc.viewState.selection?.corridorID, let m = doc.corridorModel(cid) {
            // Corridor datum/top at the baseline across stations as dotted lines (ETW elevations).
            ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [2, 3])
            for side in [AssemblySide.left, .right] {
                guard let fl = m.featureLines.first(where: { $0.code == "ETW" && $0.side == side }) else { continue }
                var first = true
                for p in fl.points {
                    guard let so = g.stationOffset(of: p.plan) else { continue }
                    let pt = CGPoint(x: fr.x(so.station), y: fr.y(p.z))
                    if first { ctx.move(to: pt); first = false } else { ctx.addLine(to: pt) }
                }
                ctx.strokePath()
            }
            ctx.setLineDash(phase: 0, lengths: [])
        }
        ctx.restoreGState()
        if let h = doc.viewState.hoveredStation, fr.staRange.contains(h) {
            let x = fr.x(h)
            ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: x, y: fr.plot.minY)); ctx.addLine(to: CGPoint(x: x, y: fr.plot.maxY)); ctx.strokePath()
            var lines = [StationFormatter(unit: unit).string(for: h)]
            for p in a.profiles { if let z = ProfileGeometry.elevation(of: p, at: h) { lines.append(String(format: "%@: %.3f", p.name, z)) } }
            for c in crossing where abs(fr.x(c.station) - x) <= 5 { lines.append(c.readout(unit: unit)) }
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: ThemeStore.shared.canvas.foreground]
            let s = NSAttributedString(string: lines.joined(separator: "\n"), attributes: attrs)
            let size = s.size()
            let px = min(x + 8, fr.plot.maxX - size.width)
            s.draw(at: CGPoint(x: px, y: fr.plot.maxY - size.height - 4))
        }
    }

    private func hint(_ ctx: CGContext, _ text: String) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        let s = NSAttributedString(string: text, attributes: attrs)
        s.draw(at: CGPoint(x: bounds.midX - s.size().width / 2, y: bounds.midY))
    }

    private func niceStep(_ target: Double) -> Double {
        let p = pow(10, floor(log10(max(target, 1e-9))))
        for m in [1.0, 2.0, 2.5, 5.0, 10.0] where p * m >= target { return p * m }
        return p * 10
    }

    private func drawGrid(_ ctx: CGContext, _ fr: Frame, unit: LinearUnit) {
        let axis: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: ThemeStore.shared.canvas.dim]
        ctx.setStrokeColor(ThemeStore.shared.canvas.grid.cgColor); ctx.setLineWidth(1)
        let f = StationFormatter(unit: unit, decimals: 0)
        let staStep = niceStep((fr.staRange.upperBound - fr.staRange.lowerBound) / max(Double(fr.plot.width) / 80, 1))
        var s = ceil(fr.staRange.lowerBound / staStep) * staStep
        while s <= fr.staRange.upperBound + 1e-9 {
            let x = fr.x(s)
            ctx.move(to: CGPoint(x: x, y: fr.plot.minY)); ctx.addLine(to: CGPoint(x: x, y: fr.plot.maxY))
            let label = NSAttributedString(string: f.string(for: s), attributes: axis)
            label.draw(at: CGPoint(x: x - label.size().width / 2, y: fr.plot.minY - 14))
            s += staStep
        }
        let zStep = niceStep((fr.elevRange.upperBound - fr.elevRange.lowerBound) / max(Double(fr.plot.height) / 36, 1))
        var z = ceil(fr.elevRange.lowerBound / zStep) * zStep
        while z <= fr.elevRange.upperBound + 1e-9 {
            let y = fr.y(z)
            ctx.move(to: CGPoint(x: fr.plot.minX, y: y)); ctx.addLine(to: CGPoint(x: fr.plot.maxX, y: y))
            let label = NSAttributedString(string: String(format: "%.1f", z), attributes: axis)
            label.draw(at: CGPoint(x: fr.plot.minX - label.size().width - 6, y: y - 5))
            z += zStep
        }
        ctx.strokePath()
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.5, alpha: 1).cgColor)
        ctx.stroke(fr.plot)
    }

    private func drawProfile(_ ctx: CGContext, _ p: Profile, _ fr: Frame, selected: Bool) {
        var samples: [ProfileSample]
        if p.kind == .layout, document?.profileViewport != nil, let lo = p.pvis.map(\.station).min(), let hi = p.pvis.map(\.station).max() {
            // Zoomed in: the stretch on screen is sampled as finely as it is drawn, and the rest only at its
            // PVIs and curve ends, so a curve stays smooth however far in the view is.
            let step = max(fr.stationSpan / 800, 1e-4)
            var stations = p.pvis.flatMap { $0.curveLength > 0 ? [$0.station - $0.curveLength / 2, $0.station, $0.station + $0.curveLength / 2] : [$0.station] }
            var st = max(lo, fr.staRange.lowerBound - step)
            let end = min(hi, fr.staRange.upperBound + step)
            while st <= end { stations.append(st); st += step }
            stations = Array(Set(stations.filter { $0 >= lo && $0 <= hi }.map { ($0 * 1e6).rounded() / 1e6 })).sorted()
            samples = stations.compactMap { at in ProfileGeometry.elevation(of: p, at: at).map { ProfileSample(station: at, elevation: $0) } }
        } else {
            samples = ProfileGeometry.samples(of: p, interval: max(fr.stationSpan / 800, 0.25))
        }
        guard let first = samples.first else { return }
        let base = p.kind == .surface ? NSColor(calibratedRed: 0.35, green: 0.8, blue: 0.35, alpha: 1) : NSColor(calibratedRed: 0.35, green: 0.6, blue: 1, alpha: 1)
        ctx.setStrokeColor((selected ? base : base.withAlphaComponent(0.85)).cgColor)
        ctx.setLineWidth(selected ? 2.2 : 1.4)
        ctx.move(to: CGPoint(x: fr.x(first.station), y: fr.y(first.elevation)))
        for s in samples.dropFirst() { ctx.addLine(to: CGPoint(x: fr.x(s.station), y: fr.y(s.elevation))) }
        ctx.strokePath()
        if p.kind == .layout, p.pvis.count <= 40 {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: base]
            let pvis = p.pvis.sorted { $0.station < $1.station }
            // Tangent grades.
            for i in 0..<max(pvis.count - 1, 0) {
                let a = pvis[i], b = pvis[i + 1]
                let grade = (b.elevation - a.elevation) / max(b.station - a.station, 1e-9) * 100
                let mx = fr.x((a.station + b.station) / 2), my = fr.y((a.elevation + b.elevation) / 2)
                NSAttributedString(string: String(format: "%.2f%%", grade), attributes: attrs).draw(at: CGPoint(x: mx - 14, y: my + 6))
            }
            for pvi in pvis {
                let v = CGPoint(x: fr.x(pvi.station), y: fr.y(pvi.elevation))
                ctx.setStrokeColor(base.cgColor); ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: v.x - 4, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y + 5)); ctx.addLine(to: CGPoint(x: v.x + 4, y: v.y)); ctx.addLine(to: CGPoint(x: v.x, y: v.y - 5)); ctx.closePath(); ctx.strokePath()
                if pvi.curveLength > 0 {
                    ctx.setStrokeColor(base.withAlphaComponent(0.4).cgColor)
                    ctx.setLineDash(phase: 0, lengths: [3, 3])
                    for s in [pvi.station - pvi.curveLength / 2, pvi.station + pvi.curveLength / 2] {
                        let x = fr.x(s); ctx.move(to: CGPoint(x: x, y: fr.plot.minY)); ctx.addLine(to: CGPoint(x: x, y: fr.plot.maxY))
                    }
                    ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
                }
            }
        }
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: base]
        // The name sits at the profile's end, or where the profile leaves the right of a zoomed view.
        var last = samples[samples.count - 1]
        if last.station > fr.staRange.upperBound, let z = ProfileGeometry.elevation(of: p, at: fr.staRange.upperBound) { last = ProfileSample(station: fr.staRange.upperBound, elevation: z) }
        NSAttributedString(string: p.name, attributes: nameAttrs).draw(at: CGPoint(x: min(fr.x(last.station) + 4, fr.plot.maxX - 80), y: fr.y(last.elevation) + 4))
    }

    /// Structures as rim-to-sump boxes and pipe runs as invert/crown bands,
    /// projected onto the alignment by station (Civil 3D "Draw Parts in Profile View").
    private func drawNetwork(_ ctx: CGContext, _ n: PipeNetwork, geometry g: AlignmentGeometry, _ fr: Frame, selection: Selection?, doc: ProjectDocument) {
        let proj = doc.project
        let base = NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1)
        let selectedRuns = Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .pipeRun(_, let id) = r { return id } else { return nil } })
        let selectedStructs = Set(doc.viewState.selectedRefs.compactMap { r -> UUID? in if case .structure(_, let id) = r { return id } else { return nil } })
        for r in n.runs where r.points.count >= 2 {
            let t = proj.pipeCatalog.type(id: r.pipeTypeID)
            let rise = t?.insideRise ?? 0.3
            let color = t.map { ThemeStore.shared.canvas.aci($0.color) } ?? base
            let sel = selectedRuns.contains(r.id) || { if case .pipe(_, let pid) = selection { return pid == r.id } else { return false } }()
            let stroke = sel ? NSColor.systemBlue : color
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: stroke]
            let so = PipeGeometry.stationOffsets(r, alignment: g)
            let slopes = r.slopes()
            for i in 1..<r.points.count {
                guard let a = so[i - 1], let b = so[i] else { continue }
                let x0 = fr.x(a.station), x1 = fr.x(b.station)
                let z0 = r.points[i - 1].z, z1 = r.points[i].z
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x0, y: fr.y(z0)))
                path.addLine(to: CGPoint(x: x1, y: fr.y(z1)))
                path.addLine(to: CGPoint(x: x1, y: fr.y(z1 + rise)))
                path.addLine(to: CGPoint(x: x0, y: fr.y(z0 + rise)))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(stroke.withAlphaComponent(0.25).cgColor)
                ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(sel ? 2 : 1)
                ctx.drawPath(using: .fillStroke)
                if abs(x1 - x0) > 50 {
                    NSAttributedString(string: String(format: "%@ %@ %.2f%%", r.name, t?.sizeLabel ?? "", slopes[i - 1]), attributes: attrs).draw(at: CGPoint(x: (x0 + x1) / 2 - 20, y: fr.y((z0 + z1) / 2 + rise) + 3))
                }
            }
        }
        for s in n.structures {
            guard let st = g.stationOffset(of: s.location) else { continue }
            let sel = selectedStructs.contains(s.id) || { if case .structure(_, let sid) = selection { return sid == s.id } else { return false } }()
            let t = proj.structureCatalog.type(id: s.structureTypeID)
            let width = t.map { proj.structureCatalog.footprint(of: $0).length } ?? 0.6
            let sump = n.sumpElevation(of: s, catalog: proj.structureCatalog)
            let half = max(CGFloat(width / 2) * fr.plot.width / CGFloat(max(fr.staRange.upperBound - fr.staRange.lowerBound, 1)), 2)
            // From the bottom to the top of what it is made of: a buried fitting stops at the pipe, a hydrant stands above the rim.
            let reach = t.map { proj.structureCatalog.extent(of: $0, rim: s.rimElevation, sump: sump) } ?? (top: s.rimElevation, bottom: sump)
            let rect = CGRect(x: fr.x(st.station) - half, y: fr.y(reach.bottom), width: 2 * half, height: fr.y(reach.top) - fr.y(reach.bottom))
            ctx.setFillColor(ThemeStore.shared.canvas.profileBackground.cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor((sel ? NSColor.systemBlue : base).cgColor); ctx.setLineWidth(sel ? 2 : 1.2)
            ctx.stroke(rect)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: sel ? NSColor.systemBlue : base]
            NSAttributedString(string: s.name, attributes: attrs).draw(at: CGPoint(x: rect.minX - 4, y: rect.maxY + 3))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let doc = document else { return }
        if let qp = doc.viewState.quickProfile {
            guard let fr = frame(forQuick: qp, exaggeration: doc.viewState.profileExaggeration) else { return }
            let v = convert(event.locationInWindow, from: nil)
            doc.viewState.hoveredStation = fr.plot.contains(v) ? fr.station(atX: v.x) : nil
            return
        }
        guard let aid = doc.contextAlignmentID, let a = doc.alignment(aid) else { return }
        let g = doc.cache.geometry(for: a)
        guard let fr = frame(for: a, geometry: g, exaggeration: doc.viewState.profileExaggeration) else { return }
        let v = convert(event.locationInWindow, from: nil)
        if fr.plot.contains(v) { doc.viewState.hoveredStation = fr.station(atX: v.x) } else { doc.viewState.hoveredStation = nil }
    }

    override func mouseExited(with event: NSEvent) { document?.viewState.hoveredStation = nil }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) { panLast = convert(event.locationInWindow, from: nil); return }
        if wantsRange {
            guard let fr = currentFrame(), fr.plot.insetBy(dx: -8, dy: 0).contains(convert(event.locationInWindow, from: nil)) else { return }
            let s = station(at: event, fr)
            rangeDragStart = s
            document?.viewState.profileRangeDrag = s...s
            return
        }
        // Click in the profile view sets the current section station for sample line groups.
        guard let doc = document, doc.viewState.quickProfile == nil, let h = doc.viewState.hoveredStation else { return }
        doc.viewState.sectionStation = h
    }
}
