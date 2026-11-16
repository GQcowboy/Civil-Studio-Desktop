import AppKit
import CivilCore

extension ProjectDocument {
    /// What crosses an alignment's profile, less what is hidden or switched off. `lengthwise` names the pipe
    /// networks the profile already draws along its length.
    func profileCrossings(alignment a: Alignment, lengthwise: Set<UUID>) -> [ProfileCrossing] {
        let key = "a \(a.id.uuidString) \(lengthwise.map(\.uuidString).sorted().joined(separator: ","))"
        return crossings(key) { ProfileCrossings.find(alignment: a, geometry: self.cache.geometry(for: a), project: self.project, options: .init(kinds: self.project.profileCrossingKinds, along: lengthwise)) }
    }

    /// What crosses a quick profile's line.
    func profileCrossings(path: PolylinePath) -> [ProfileCrossing] {
        crossings("q \(path.hashValue)") { ProfileCrossings.find(path: path, project: self.project, options: .init(kinds: self.project.profileCrossingKinds)) }
    }

    /// What crosses the profile the profile view is showing: the quick profile's line, or the alignment's,
    /// less the pipe networks that profile draws along its length (those referencing the alignment and the
    /// one selected).
    var showingProfileCrossings: [ProfileCrossing] {
        var found: [ProfileCrossing]
        if let qp = viewState.quickProfile {
            found = profileCrossings(path: qp.path)
        } else if let aid = contextAlignmentID, let a = alignment(aid) {
            let along = viewState.showPipeNetworks ? project.pipeNetworks.filter { $0.referenceAlignmentID == aid || viewState.selection?.networkID == $0.id }.map(\.id) : []
            found = profileCrossings(alignment: a, lengthwise: Set(along))
        } else {
            return []
        }
        if !viewState.showPipeNetworks { found.removeAll { $0.kind == .pipe || $0.kind == .structure } }
        return found
    }

    /// Found once for each state of the drawing: the views ask on every redraw.
    private func crossings(_ key: String, _ find: () -> [ProfileCrossing]) -> [ProfileCrossing] {
        if crossingMemo.generation != projectGeneration { crossingMemo = (projectGeneration, [:]) }
        let found: [ProfileCrossing]
        if let known = crossingMemo.found[key] { found = known } else { found = find(); crossingMemo.found[key] = found }
        let hidden = hiddenRefs
        return hidden.isEmpty ? found : found.filter { c in !hidden.contains(c.ref) }
    }
}

extension ProfileCrossing {
    /// The reference the plan view selects and hides this object by.
    var ref: EntityRef {
        switch kind {
        case .pipe: return .pipeRun(network: containerID ?? objectID, run: objectID)
        case .structure: return .structure(network: containerID ?? objectID, structure: objectID)
        case .superline: return .featureLine(site: containerID ?? objectID, line: objectID)
        case .parcel: return .parcel(site: containerID ?? objectID, parcel: objectID)
        case .alignment: return .alignment(objectID)
        case .linework: return .drawing(objectID)
        }
    }

    /// One line for the readout under the cursor.
    func readout(unit: LinearUnit) -> String {
        switch kind {
        case .pipe:
            return String(format: "%@%@: inv %.2f, crown %.2f", name, detail.isEmpty ? "" : " " + detail, elevation ?? 0, top ?? 0)
        case .structure:
            return String(format: "%@: rim %.2f, sump %.2f", name, top ?? 0, elevation ?? 0)
        case .superline:
            return String(format: "%@: %.2f", name, elevation ?? 0)
        case .alignment:
            let at = otherStation.map { " at " + StationFormatter(unit: unit).string(for: $0) } ?? ""
            return name + at + (elevation.map { String(format: ": %.2f", $0) } ?? "")
        case .parcel:
            return "Lot line: " + name
        case .linework:
            return name + " " + detail.lowercased() + (elevation.map { String(format: ": %.2f", $0) } ?? "")
        }
    }
}

/// Colours and lettering for crossings: one set for the profile view, one for sheets.
struct ProfileCrossingStyle {
    /// Lettering scale (1 on screen; a sheet's lettering factor).
    var k: CGFloat = 1
    var fontSize: CGFloat = 9
    var background: NSColor
    var pipe: (ProfileCrossing) -> NSColor
    var structure: NSColor
    var superline: NSColor
    var alignment: NSColor
    var parcel: NSColor
    var linework: NSColor
    var highlight: NSColor = .systemBlue
    /// Objects selected in the drawing, drawn in the highlight colour.
    var selected: Set<UUID> = []

    static func screen(selected: Set<UUID>) -> ProfileCrossingStyle {
        let theme = ThemeStore.shared.canvas
        return ProfileCrossingStyle(background: theme.profileBackground, pipe: { $0.color.map { theme.aci($0) } ?? NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1) }, structure: NSColor(calibratedRed: 0.4, green: 0.75, blue: 1, alpha: 1), superline: .systemOrange, alignment: .systemRed, parcel: .systemPurple, linework: theme.dim, selected: selected)
    }

    static func sheet(k: CGFloat) -> ProfileCrossingStyle {
        let pipe = NSColor(calibratedRed: 0.05, green: 0.45, blue: 0.65, alpha: 1)
        return ProfileCrossingStyle(k: k, fontSize: 6, background: .white, pipe: { _ in pipe }, structure: pipe, superline: NSColor(calibratedRed: 0.7, green: 0.35, blue: 0, alpha: 1), alignment: NSColor(calibratedRed: 0.6, green: 0.1, blue: 0.1, alpha: 1), parcel: NSColor(calibratedWhite: 0.3, alpha: 1), linework: NSColor(calibratedWhite: 0.45, alpha: 1), highlight: pipe)
    }
}

enum ProfileCrossingDrawing {
    /// How far above or below the profile's own elevations a crossing pipe or structure still widens the
    /// view to take it in; one drawn at elevation 0 under ground at 600 is left off the edge instead.
    static func reach(_ unit: LinearUnit) -> Double { unit.isMetric ? 15 : 50 }

    /// Widens an elevation range to take in the pipes and structures crossing within `stations`.
    static func widen(_ zmin: inout Double, _ zmax: inout Double, for crossings: [ProfileCrossing], stations: ClosedRange<Double>? = nil, unit: LinearUnit) {
        guard zmin.isFinite, zmax.isFinite else { return }
        let lo = zmin - reach(unit), hi = zmax + reach(unit)
        for c in crossings where c.kind == .pipe || c.kind == .structure {
            if let s = stations, !s.contains(c.station) { continue }
            guard let z = c.elevation, z >= lo, (c.top ?? z) <= hi else { continue }
            // With room under a pipe for its invert, and over it for its name.
            let room = c.kind == .pipe ? ((c.top ?? z) - z) + c.wall : 0
            zmin = min(zmin, z - room); zmax = max(zmax, (c.top ?? z) + room)
        }
    }

    /// More linework crossings than this in view are drawn as ticks without names.
    static let crowd = 60

    /// Draws the crossings into a profile's plot: `x` and `y` place a station and an elevation.
    static func draw(_ crossings: [ProfileCrossing], in ctx: CGContext, plot: CGRect, x: (Double) -> CGFloat, y: (Double) -> CGFloat, style: ProfileCrossingStyle) {
        let shown = crossings.filter { let px = x($0.station); return px >= plot.minX - 60 && px <= plot.maxX + 60 }
        guard !shown.isEmpty else { return }
        let k = style.k
        let ppu = x(1) - x(0), ppv = y(1) - y(0)
        let font = NSFont.systemFont(ofSize: max(style.fontSize * k, 1))
        var taken: [CGRect] = []

        func text(_ s: String, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]) }
        /// Puts a label at the first of the places that is free and inside the plot; none free, no label.
        func label(_ s: String, _ color: NSColor, at places: (CGSize) -> [CGPoint]) {
            let t = text(s, color), size = t.size()
            for p in places(size) {
                let r = CGRect(origin: p, size: size)
                guard plot.contains(r), !taken.contains(where: { $0.intersects(r.insetBy(dx: -1, dy: -1)) }) else { continue }
                // A wash behind the lettering keeps it readable over the profiles and the parts drawn along them.
                ctx.setFillColor(style.background.withAlphaComponent(0.8).cgColor); ctx.fill(r.insetBy(dx: -1.5 * k, dy: 0))
                t.draw(at: p); taken.append(r)
                return
            }
        }
        /// A name reading up the left of a full-height line, ending near the top of the plot.
        func upright(_ s: String, _ color: NSColor, at px: CGFloat) {
            let t = text(s, color), size = t.size()
            let r = CGRect(x: px - 2 * k - size.height, y: plot.maxY - 4 * k - size.width, width: size.height, height: size.width)
            guard r.minX >= plot.minX, r.minY >= plot.minY, !taken.contains(where: { $0.intersects(r.insetBy(dx: -1, dy: -1)) }) else { return }
            ctx.setFillColor(style.background.withAlphaComponent(0.8).cgColor); ctx.fill(r.insetBy(dx: 0, dy: -1.5 * k))
            ctx.saveGState()
            ctx.translateBy(x: px - 2 * k, y: r.minY)
            ctx.rotate(by: .pi / 2)
            t.draw(at: .zero)
            ctx.restoreGState()
            taken.append(r)
        }
        func color(_ c: ProfileCrossing, _ usual: NSColor) -> NSColor { style.selected.contains(c.objectID) ? style.highlight : usual }
        func fullHeight(at px: CGFloat, _ color: NSColor, dash: [CGFloat], width: CGFloat) {
            ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(width * k); ctx.setLineDash(phase: 0, lengths: dash.map { $0 * k })
            ctx.move(to: CGPoint(x: px, y: plot.minY)); ctx.addLine(to: CGPoint(x: px, y: plot.maxY)); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // Lines with no depth of their own run the height of the plot: linework faintest, then lot lines and alignments.
        let crowded = shown.filter { $0.kind == .linework }.count > crowd
        for c in shown where c.kind == .linework {
            let px = x(c.station), col = color(c, style.linework)
            if crowded {
                ctx.setStrokeColor(col.cgColor); ctx.setLineWidth(0.8 * k)
                ctx.move(to: CGPoint(x: px, y: plot.maxY)); ctx.addLine(to: CGPoint(x: px, y: plot.maxY - 8 * k)); ctx.strokePath()
            } else {
                fullHeight(at: px, col.withAlphaComponent(0.55), dash: [1, 3], width: 0.8)
                upright(c.name, col, at: px)
            }
            if let z = c.elevation {
                let py = y(z), h = 3 * k
                ctx.setStrokeColor(col.cgColor); ctx.setLineWidth(1 * k)
                ctx.move(to: CGPoint(x: px - h, y: py - h)); ctx.addLine(to: CGPoint(x: px + h, y: py + h))
                ctx.move(to: CGPoint(x: px - h, y: py + h)); ctx.addLine(to: CGPoint(x: px + h, y: py - h)); ctx.strokePath()
                if !crowded { label(String(format: "%.2f", z), col) { s in [CGPoint(x: px + 5 * k, y: py - s.height / 2), CGPoint(x: px - 5 * k - s.width, y: py - s.height / 2)] } }
            }
        }
        for c in shown where c.kind == .parcel {
            let px = x(c.station), col = color(c, style.parcel)
            fullHeight(at: px, col.withAlphaComponent(0.8), dash: [6, 4], width: 0.8)
            upright(c.name, col, at: px)
        }
        for c in shown where c.kind == .alignment {
            let px = x(c.station), col = color(c, style.alignment)
            fullHeight(at: px, col.withAlphaComponent(0.85), dash: [10, 3, 2, 3], width: 1)
            upright(c.name, col, at: px)
            if let z = c.elevation {
                let py = y(z), r = 3 * k
                ctx.setFillColor(style.background.cgColor); ctx.setStrokeColor(col.cgColor); ctx.setLineWidth(1.2 * k)
                ctx.addEllipse(in: CGRect(x: px - r, y: py - r, width: 2 * r, height: 2 * r)); ctx.drawPath(using: .fillStroke)
                label(String(format: "%@ %.2f", c.detail.isEmpty ? c.name : c.detail, z), col) { s in [CGPoint(x: px + 5 * k, y: py + 2 * k), CGPoint(x: px - 5 * k - s.width, y: py + 2 * k), CGPoint(x: px + 5 * k, y: py - s.height - 2 * k)] }
            }
        }

        // Superlines: a mark standing on the elevation they cross at.
        for c in shown where c.kind == .superline {
            guard let z = c.elevation else { continue }
            let px = x(c.station), py = y(z), col = color(c, style.superline)
            ctx.setFillColor(col.cgColor)
            ctx.move(to: CGPoint(x: px, y: py)); ctx.addLine(to: CGPoint(x: px - 4 * k, y: py + 7 * k)); ctx.addLine(to: CGPoint(x: px + 4 * k, y: py + 7 * k)); ctx.closePath(); ctx.fillPath()
            label(String(format: "%@ %.2f", c.name, z), col) { s in [CGPoint(x: px + 6 * k, y: py + 2 * k), CGPoint(x: px - 6 * k - s.width, y: py + 2 * k), CGPoint(x: px - s.width / 2, y: py - s.height - 2 * k)] }
        }

        // Structures the profile passes through: rim to sump.
        for c in shown where c.kind == .structure {
            guard let sump = c.elevation, let rim = c.top else { continue }
            let px = x(c.station), col = color(c, style.structure)
            let half = max(CGFloat(c.width / 2) * ppu, 2 * k)
            let box = CGRect(x: px - half, y: y(sump), width: 2 * half, height: y(rim) - y(sump))
            ctx.setFillColor(style.background.cgColor); ctx.fill(box)
            ctx.setStrokeColor(col.cgColor); ctx.setLineWidth((style.selected.contains(c.objectID) ? 2 : 1.2) * k); ctx.stroke(box)
            label(c.name, col) { s in [CGPoint(x: px - s.width / 2, y: box.maxY + 2 * k), CGPoint(x: box.maxX + 3 * k, y: box.midY - s.height / 2), CGPoint(x: box.minX - 3 * k - s.width, y: box.midY - s.height / 2)] }
        }

        // Pipes: the bore cut where it crosses, inside its wall. Both ways it is sized by the elevation scale,
        // so a round pipe crossed square is a circle between its invert and its crown whatever the vertical
        // exaggeration (at the station scale it would be a sliver); a skewed one is that much wider.
        for c in shown where c.kind == .pipe {
            guard let invert = c.elevation, let crown = c.top else { continue }
            let px = x(c.station), col = color(c, style.pipe(c))
            let stretch = min(1 / max(sin(c.skew * .pi / 180), 1e-6), ProfileCrossings.widestSkewedPipe)
            let bore = CGRect(x: px - CGFloat(c.width / 2) * ppv, y: y(invert), width: CGFloat(c.width) * ppv, height: y(crown) - y(invert))
            let wx = CGFloat(c.wall * stretch) * ppv, wy = CGFloat(c.wall) * ppv
            var outer = bore.insetBy(dx: -wx, dy: -wy)
            // However far out the view is, a pipe stays big enough to see, in its own proportions.
            let least = 5 * k
            let small = min(outer.width, outer.height) < least
            if small {
                let grow = least / max(min(outer.width, outer.height), 0.01)
                outer = CGRect(x: outer.midX - outer.width * grow / 2, y: outer.midY - outer.height * grow / 2, width: outer.width * grow, height: outer.height * grow)
            }
            func shape(_ r: CGRect) { if c.round { ctx.addEllipse(in: r) } else { ctx.addRect(r) } }
            ctx.setStrokeColor(col.cgColor); ctx.setLineWidth((style.selected.contains(c.objectID) ? 2 : 1) * k)
            ctx.setFillColor(col.withAlphaComponent(0.3).cgColor)
            shape(outer); ctx.drawPath(using: .fillStroke)
            if !small, min(wx, wy) >= 1 {
                ctx.setFillColor(style.background.cgColor); ctx.setLineWidth(0.6 * k)
                shape(bore); ctx.drawPath(using: .fillStroke)
            }
            let name = c.detail.isEmpty ? c.name : c.name + " " + c.detail
            label(name, col) { s in [CGPoint(x: px - s.width / 2, y: outer.maxY + 2 * k), CGPoint(x: outer.maxX + 3 * k, y: outer.midY), CGPoint(x: outer.minX - 3 * k - s.width, y: outer.midY)] }
            label(String(format: "INV %.2f", invert), col) { s in [CGPoint(x: px - s.width / 2, y: outer.minY - s.height - 1 * k), CGPoint(x: outer.maxX + 3 * k, y: outer.midY - s.height), CGPoint(x: outer.minX - 3 * k - s.width, y: outer.midY - s.height)] }
        }
    }
}
