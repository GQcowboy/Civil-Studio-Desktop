import AppKit
import CoreText
import CivilCore

/// A drawing's points worked out once for drawing: which are shown (the eye on their point groups), each
/// one's marker style and colour, and its label style. Made when the drawing changes, not on every redraw,
/// so panning and zooming only place and draw what is already known. Label text is laid out the first time
/// a label is drawn and kept.
final class PointDrawList {
    struct Item {
        var x: Double, y: Double
        /// Where the point is in the drawing's `points`.
        var index: Int32
        var batch: Int16
        var label: Int16
    }
    /// The points that share a marker style and colour: one stamp, drawn at each place.
    struct Batch {
        var style: PointStyle
        /// The ACI colour, or -1 for the theme's point colour.
        var color: Int
    }
    /// A label's lines laid out at the reference text height, top line first, with the widest line's width.
    struct Label {
        var lines: [CTLine]
        var width: CGFloat
    }

    let items: [Item]
    let batches: [Batch]
    let labelStyles: [PointLabelStyle]
    let ids: [UUID]
    private var labels: [Label?]
    private var laidOut: [Bool]

    init(project: Project) {
        let resolver = PointDisplayResolver(project: project)
        let off = project.pointIDsHiddenByGroups
        let table = project.layerTable
        struct Key: Hashable { var style: UUID; var color: Int }
        var batchIndex: [Key: Int16] = [:], labelIndex: [UUID: Int16] = [:]
        var batches: [Batch] = [], labelStyles: [PointLabelStyle] = []
        var items: [Item] = [], ids: [UUID] = []
        items.reserveCapacity(project.points.count); ids.reserveCapacity(project.points.count)
        var layerColors: [String: Int] = [:]
        for (i, p) in project.points.enumerated() where off.isEmpty || !off.contains(p.id) {
            let (style, label) = resolver.resolve(p)
            var color = style.color ?? -1
            if style.color == nil, !p.layer.isEmpty {
                if let c = layerColors[p.layer] { color = c } else { color = table[p.layer.lowercased()]?.color ?? -1; layerColors[p.layer] = color }
            }
            let key = Key(style: style.id, color: color)
            let b: Int16
            if let known = batchIndex[key] { b = known } else { b = Int16(batches.count); batchIndex[key] = b; batches.append(Batch(style: style, color: color)) }
            let l: Int16
            if let known = labelIndex[label.id] { l = known } else { l = Int16(labelStyles.count); labelIndex[label.id] = l; labelStyles.append(label) }
            items.append(Item(x: p.location.x, y: p.location.y, index: Int32(i), batch: b, label: l))
            ids.append(p.id)
        }
        self.items = items; self.batches = batches; self.labelStyles = labelStyles; self.ids = ids
        labels = Array(repeating: nil, count: items.count)
        laidOut = Array(repeating: false, count: items.count)
    }

    /// The label of an item (nil when its style writes nothing for the point), laid out once.
    func label(_ i: Int, in points: [CogoPoint]) -> Label? {
        if laidOut[i] { return labels[i] }
        laidOut[i] = true
        let item = items[i], style = labelStyles[Int(item.label)]
        guard Int(item.index) < points.count else { return nil }
        let lines = style.lines(for: points[Int(item.index)])
        guard !lines.isEmpty else { return nil }
        let attrs = PointLabelLayout.attributes(bold: style.bold)
        var width: CGFloat = 0
        let laid = lines.map { text -> CTLine in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            width = max(width, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
            return line
        }
        labels[i] = Label(lines: laid, width: width)
        return labels[i]
    }
}

/// Point labels are laid out once at a reference text height and drawn scaled to the height on screen, so a
/// label's layout survives zooming. The colour comes from the context when the label is drawn.
enum PointLabelLayout {
    static let reference: CGFloat = 12

    struct Metrics { var font: NSFont; var lineHeight: CGFloat; var descent: CGFloat }
    private static var known: [Bool: Metrics] = [:]
    private static var attrs: [Bool: [NSAttributedString.Key: Any]] = [:]

    static func metrics(bold: Bool) -> Metrics {
        if let m = known[bold] { return m }
        let font = NSFont.monospacedDigitSystemFont(ofSize: reference, weight: bold ? .semibold : .regular)
        let m = Metrics(font: font, lineHeight: NSLayoutManager().defaultLineHeight(for: font), descent: abs(font.descender))
        known[bold] = m
        return m
    }

    static func attributes(bold: Bool) -> [NSAttributedString.Key: Any] {
        if let a = attrs[bold] { return a }
        let a: [NSAttributedString.Key: Any] = [.font: metrics(bold: bold).font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        attrs[bold] = a
        return a
    }

    /// Draws a label beside a marker at `v`, `height` tall on screen, in the context's fill colour.
    static func draw(_ label: PointDrawList.Label, style: PointLabelStyle, at v: CGPoint, markerSize: CGFloat, height: CGFloat, in ctx: CGContext) {
        let m = metrics(bold: style.bold), k = height / reference
        let block = CGSize(width: label.width * k, height: CGFloat(label.lines.count) * m.lineHeight * k)
        let o = PointMarkerRenderer.labelOrigin(style, at: v, block: block, markerSize: markerSize, textHeight: height)
        ctx.saveGState()
        ctx.translateBy(x: o.x, y: o.y); ctx.scaleBy(x: k, y: k)
        var y = m.descent + CGFloat(label.lines.count - 1) * m.lineHeight
        for line in label.lines {
            ctx.textPosition = CGPoint(x: 0, y: y)
            CTLineDraw(line, ctx)
            y -= m.lineHeight
        }
        ctx.restoreGState()
    }
}

/// The pixels a view draws into when it keeps its own bitmap, so marker stamps can be copied straight in.
/// Row 0 is the top of the view; each pixel is premultiplied BGRA.
struct PixelTarget {
    var pixels: UnsafeMutablePointer<UInt32>
    var width: Int, height: Int
    /// Pixels per view point.
    var scale: CGFloat
    var space: CGColorSpace
}
