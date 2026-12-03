import AppKit

/// The list of the objects under a click, drawn beside the pointer: the plan view and the 3D view show
/// the same one. Coordinates are the view's own (origin bottom-left).
struct PickChoiceBox {
    var labels: [String]
    /// How many more lay under the click than are listed.
    var more: Int
    /// The row the click took.
    var current: Int
    /// The row under the mouse.
    var hover: Int?
    /// Where the click was.
    var anchor: CGPoint

    static let rowHeight: CGFloat = 21, headerHeight: CGFloat = 19
    static let font = NSFont.systemFont(ofSize: 11.5), headerFont = NSFont.systemFont(ofSize: 10)

    /// The box and its rows: beside the pointer, to the right and below, or on the other side where the view ends.
    func layout(in bounds: CGRect) -> (box: CGRect, rows: [CGRect]) {
        let widest = labels.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).size().width }.max() ?? 0
        let width = min(max(widest + 44, 206), 340)
        let height = Self.headerHeight + CGFloat(labels.count) * Self.rowHeight + (more > 0 ? 16 : 0) + 6
        var x = anchor.x + 18, top = anchor.y - 12
        if x + width > bounds.maxX - 4 { x = anchor.x - 18 - width }
        if top - height < bounds.minY + 4 { top = min(bounds.maxY - 4, anchor.y + 12 + height) }
        x = max(bounds.minX + 4, x)
        let box = CGRect(x: x, y: top - height, width: width, height: height)
        let rows = labels.indices.map { i in CGRect(x: x + 3, y: top - Self.headerHeight - CGFloat(i + 1) * Self.rowHeight, width: width - 6, height: Self.rowHeight) }
        return (box, rows)
    }

    func draw(_ ctx: CGContext, in bounds: CGRect) {
        let (box, rows) = layout(in: bounds)
        let path = CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.setFillColor(NSColor.windowBackgroundColor.withAlphaComponent(0.97).cgColor)
        ctx.addPath(path); ctx.fillPath()
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.separatorColor.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(path); ctx.strokePath()
        let header = "\(labels.count + more) objects here  ·  Tab for the next"
        NSAttributedString(string: header, attributes: [.font: Self.headerFont, .foregroundColor: NSColor.secondaryLabelColor]).draw(at: CGPoint(x: box.minX + 10, y: box.maxY - Self.headerHeight + 2))
        for (i, r) in rows.enumerated() {
            let hovered = hover == i
            if hovered {
                ctx.setFillColor(NSColor.controlAccentColor.cgColor)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
            }
            let color: NSColor = hovered ? .white : .labelColor
            if i == current { NSAttributedString(string: "✓", attributes: [.font: Self.font, .foregroundColor: color]).draw(at: CGPoint(x: r.minX + 7, y: r.minY + 3)) }
            let label = NSMutableAttributedString(string: labels[i], attributes: [.font: i == current ? NSFont.systemFont(ofSize: 11.5, weight: .semibold) : Self.font, .foregroundColor: color])
            let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
            label.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: label.length))
            label.draw(in: CGRect(x: r.minX + 24, y: r.minY + 2, width: r.width - 30, height: r.height - 3))
        }
        if more > 0 {
            NSAttributedString(string: "and \(more) more: zoom in to pick among them", attributes: [.font: Self.headerFont, .foregroundColor: NSColor.secondaryLabelColor]).draw(at: CGPoint(x: box.minX + 10, y: box.minY + 5))
        }
    }

    /// For scripts: the list as it stands.
    func summary(in bounds: CGRect) -> String {
        let (box, _) = layout(in: bounds)
        return "list of \(labels.count + more) at \(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))×\(Int(box.height)): " + labels.enumerated().map { ($0.offset == current ? "✓ " : "") + $0.element }.joined(separator: " | ")
    }
}
