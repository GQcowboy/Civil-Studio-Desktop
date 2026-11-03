// Draws a mock 24x36 in plan sheet (grading plan look-alike) to sheet.pdf.
import AppKit
let w: CGFloat = 36 * 72, h: CGFloat = 24 * 72
let url = URL(fileURLWithPath: CommandLine.arguments[1])
var box = CGRect(x: 0, y: 0, width: w, height: h)
let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
ctx.beginPDFPage(nil)
ctx.setFillColor(CGColor.white); ctx.fill(box)
// Border and title block.
ctx.setStrokeColor(CGColor.black); ctx.setLineWidth(3); ctx.stroke(box.insetBy(dx: 36, dy: 36))
ctx.setLineWidth(1.5); ctx.stroke(CGRect(x: w - 36 - 400, y: 36, width: 400, height: 220))
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false, angle: CGFloat = 0, gray: Bool = false) {
    let attrs: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: gray ? NSColor.darkGray : NSColor.black]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: angle); ctx.textPosition = .zero; CTLineDraw(line, ctx); ctx.restoreGState()
}
text("CIVIL STUDIO SAMPLE", w - 36 - 380, 36 + 180, 22, bold: true)
text("GRADING PLAN — LOT 7", w - 36 - 380, 36 + 140, 16)
text("SCALE 1\" = 20'", w - 36 - 380, 36 + 100, 14)
text("SHEET C-101", w - 36 - 380, 36 + 60, 14)
// Lot lines (a quadrilateral) and a building pad.
ctx.setLineWidth(2)
let lot: [CGPoint] = [CGPoint(x: 400, y: 400), CGPoint(x: 1800, y: 450), CGPoint(x: 1750, y: 1400), CGPoint(x: 450, y: 1350)]
ctx.move(to: lot[0]); for p in lot.dropFirst() { ctx.addLine(to: p) }; ctx.closePath(); ctx.strokePath()
ctx.setLineWidth(1.2); ctx.setStrokeColor(CGColor(gray: 0.25, alpha: 1))
ctx.stroke(CGRect(x: 800, y: 700, width: 600, height: 400))
text("PROPOSED BUILDING  FF = 1012.50", 830, 880, 16)
// Contours.
ctx.setLineWidth(0.8); ctx.setStrokeColor(CGColor(red: 0.5, green: 0.3, blue: 0.1, alpha: 1))
for i in 0..<9 {
    let y0 = 500 + CGFloat(i) * 100
    ctx.move(to: CGPoint(x: 420, y: y0)); ctx.addCurve(to: CGPoint(x: 1780, y: y0 + 60), control1: CGPoint(x: 800, y: y0 + 40), control2: CGPoint(x: 1300, y: y0 - 40)); ctx.strokePath()
    text("\(1000 + i * 2)", 430, y0 + 4, 9, gray: true)
}
// Control points: two property corners with a north arrow.
ctx.setFillColor(CGColor.black)
for (p, label) in [(lot[0], "CP-1  N 5000.00  E 5000.00"), (lot[1], "CP-2  N 5020.00  E 5560.00")] {
    ctx.fillEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
    text(label, p.x + 12, p.y - 24, 12, bold: true)
}
ctx.setLineWidth(2); ctx.setStrokeColor(CGColor.black)
ctx.move(to: CGPoint(x: 2200, y: 1300)); ctx.addLine(to: CGPoint(x: 2200, y: 1500)); ctx.strokePath()
ctx.move(to: CGPoint(x: 2185, y: 1470)); ctx.addLine(to: CGPoint(x: 2200, y: 1500)); ctx.addLine(to: CGPoint(x: 2215, y: 1470)); ctx.strokePath()
text("N", 2192, 1510, 18, bold: true)
ctx.endPDFPage(); ctx.closePDF()
print("wrote \(url.path)")
