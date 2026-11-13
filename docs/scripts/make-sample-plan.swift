// Draws a mock grading and drainage plan (22 x 17 in, 1 in = 20 ft) as a vector PDF, for trying the Agent
// Connector: 1 ft contours with the index contours labelled, spot elevations, two control points with
// coordinates, a storm network with a structure table and a pipe table, a title block and a north arrow.
// The ground is a formula, so what an agent builds from the sheet can be checked against it.
//
//   swift docs/scripts/make-sample-plan.swift plan.pdf
import AppKit

let pageW: CGFloat = 22 * 72, pageH: CGFloat = 17 * 72
let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "plan.pdf")
var box = CGRect(x: 0, y: 0, width: pageW, height: pageH)
let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
ctx.beginPDFPage(nil)
ctx.setFillColor(CGColor.white); ctx.fill(box)

// The site: 300 ft by 200 ft, its south-west corner at N 5000, E 5000, drawn at 1 in = 20 ft (3.6 points a foot).
let ptsPerFoot: CGFloat = 72.0 / 20.0
let origin = CGPoint(x: 150, y: 330)
func page(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + CGFloat(x) * ptsPerFoot, y: origin.y + CGFloat(y) * ptsPerFoot) }
func ground(_ x: Double, _ y: Double) -> Double { 1002 + 0.03 * x + 0.02 * y + 1.2 * sin(x / 70) * cos(y / 90) }

func text(_ s: String, at p: CGPoint, size: CGFloat, bold: Bool = false, angle: CGFloat = 0, centered: Bool = false, color: NSColor = .black) {
    let attrs: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: color]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y); ctx.rotate(by: angle)
    ctx.textPosition = CGPoint(x: centered ? -width / 2 : 0, y: centered ? -size * 0.35 : 0)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// Border and title block.
ctx.setStrokeColor(CGColor.black); ctx.setLineWidth(2.5); ctx.stroke(box.insetBy(dx: 36, dy: 36))
ctx.setLineWidth(1.2); ctx.stroke(CGRect(x: pageW - 36 - 330, y: 36, width: 330, height: 150))
text("CIVIL STUDIO SAMPLE", at: CGPoint(x: pageW - 350, y: 150), size: 18, bold: true)
text("GRADING AND DRAINAGE PLAN", at: CGPoint(x: pageW - 350, y: 122), size: 13)
text("SCALE: 1\" = 20'", at: CGPoint(x: pageW - 350, y: 96), size: 11)
text("CONTOUR INTERVAL 1 FT    UNITS: FEET", at: CGPoint(x: pageW - 350, y: 76), size: 9)
text("SHEET C-2", at: CGPoint(x: pageW - 350, y: 52), size: 11, bold: true)

// Site boundary.
ctx.setLineWidth(1.6); ctx.setLineDash(phase: 0, lengths: [14, 4, 3, 4])
ctx.stroke(CGRect(origin: origin, size: CGSize(width: 300 * ptsPerFoot, height: 200 * ptsPerFoot)))
ctx.setLineDash(phase: 0, lengths: [])

// Contours by marching squares on a 2 ft grid, chained into lines.
struct Key: Hashable { let x: Int, y: Int; init(_ p: (Double, Double)) { x = Int((p.0 * 1000).rounded()); y = Int((p.1 * 1000).rounded()) } }
func contour(_ level: Double) -> [[(Double, Double)]] {
    let step = 2.0
    var segments: [((Double, Double), (Double, Double))] = []
    for i in 0..<150 { for j in 0..<100 {
        let x0 = Double(i) * step, y0 = Double(j) * step
        let corners = [(x0, y0), (x0 + step, y0), (x0 + step, y0 + step), (x0, y0 + step)]
        let values = corners.map { ground($0.0, $0.1) - level }
        var crossings: [(Double, Double)] = []
        for k in 0..<4 {
            let a = values[k], b = values[(k + 1) % 4]
            if (a < 0) != (b < 0) {
                let t = a / (a - b)
                crossings.append((corners[k].0 + t * (corners[(k + 1) % 4].0 - corners[k].0), corners[k].1 + t * (corners[(k + 1) % 4].1 - corners[k].1)))
            }
        }
        if crossings.count == 2 { segments.append((crossings[0], crossings[1])) }
        else if crossings.count == 4 { segments.append((crossings[0], crossings[1])); segments.append((crossings[2], crossings[3])) }
    } }
    var at: [Key: [Int]] = [:]
    for (i, s) in segments.enumerated() { at[Key(s.0), default: []].append(i); at[Key(s.1), default: []].append(i) }
    var used = Set<Int>()
    var lines: [[(Double, Double)]] = []
    for start in segments.indices where !used.contains(start) {
        used.insert(start)
        var line = [segments[start].0, segments[start].1]
        for forward in [true, false] {
            while true {
                let end = forward ? line[line.count - 1] : line[0]
                guard let next = at[Key(end)]?.first(where: { !used.contains($0) }) else { break }
                used.insert(next)
                let other = Key(segments[next].0) == Key(end) ? segments[next].1 : segments[next].0
                if forward { line.append(other) } else { line.insert(other, at: 0) }
            }
        }
        if line.count > 4 { lines.append(line) }
    }
    return lines
}

let brown = CGColor(red: 0.55, green: 0.35, blue: 0.12, alpha: 1)
for level in stride(from: 1003.0, through: 1016.0, by: 1.0) {
    let index = Int(level) % 5 == 0
    for line in contour(level) {
        let pts = line.map { page($0.0, $0.1) }
        ctx.setStrokeColor(brown); ctx.setLineWidth(index ? 1.1 : 0.45)
        // An index contour is broken for its label, as plans are drawn.
        var gap: (Int, Int)?
        if index, pts.count > 40 {
            let mid = pts.count * 2 / 5
            gap = (mid - 4, mid + 4)
            let a = pts[mid - 4], b = pts[mid + 4]
            var angle = atan2(b.y - a.y, b.x - a.x)
            if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
            text(String(Int(level)), at: pts[mid], size: 8, angle: angle, centered: true, color: NSColor(cgColor: brown)!)
        }
        func stroke(_ part: ArraySlice<CGPoint>) {
            guard part.count > 1 else { return }
            ctx.move(to: part.first!); for p in part.dropFirst() { ctx.addLine(to: p) }; ctx.strokePath()
        }
        if let (a, b) = gap { stroke(pts[...a]); stroke(pts[b...]) } else { stroke(pts[...]) }
    }
}

// Control points with their coordinates.
ctx.setFillColor(CGColor.black)
for (x, y, name) in [(0.0, 0.0, "CP-1"), (300.0, 200.0, "CP-2")] {
    let p = page(x, y)
    ctx.move(to: CGPoint(x: p.x, y: p.y + 8)); ctx.addLine(to: CGPoint(x: p.x - 7, y: p.y - 4)); ctx.addLine(to: CGPoint(x: p.x + 7, y: p.y - 4)); ctx.closePath(); ctx.fillPath()
    text(name, at: CGPoint(x: p.x + 10, y: p.y + (y == 0 ? -14 : 12)), size: 9, bold: true)
    text(String(format: "N %.2f", 5000 + y), at: CGPoint(x: p.x + 10, y: p.y + (y == 0 ? -25 : 1)), size: 8)
    text(String(format: "E %.2f", 5000 + x), at: CGPoint(x: p.x + 10, y: p.y + (y == 0 ? -35 : -9)), size: 8)
}

// Spot elevations: a cross and the number.
ctx.setStrokeColor(CGColor.black); ctx.setLineWidth(0.6)
for (x, y) in [(20.0, 180.0), (150.0, 185.0), (285.0, 180.0), (15.0, 100.0), (110.0, 140.0), (210.0, 60.0), (285.0, 20.0), (150.0, 15.0), (40.0, 40.0), (250.0, 120.0), (95.0, 85.0), (200.0, 160.0)] {
    let p = page(x, y)
    ctx.move(to: CGPoint(x: p.x - 3, y: p.y - 3)); ctx.addLine(to: CGPoint(x: p.x + 3, y: p.y + 3)); ctx.move(to: CGPoint(x: p.x - 3, y: p.y + 3)); ctx.addLine(to: CGPoint(x: p.x + 3, y: p.y - 3)); ctx.strokePath()
    text(String(format: "%.2f", ground(x, y)), at: CGPoint(x: p.x + 5, y: p.y + 3), size: 7)
}

// The storm network: flow runs downhill to a headwall at the south-west.
struct Structure { var name: String, kind: String, x: Double, y: Double }
let structures = [Structure(name: "CB-1", kind: "CATCH BASIN", x: 240, y: 150), Structure(name: "CB-2", kind: "CATCH BASIN", x: 170, y: 40),
                  Structure(name: "MH-1", kind: "48\" MANHOLE", x: 160, y: 110), Structure(name: "MH-2", kind: "48\" MANHOLE", x: 80, y: 60), Structure(name: "HW-1", kind: "HEADWALL", x: 25, y: 25)]
func structure(_ name: String) -> Structure { structures.first { $0.name == name }! }
struct Pipe { var name: String, from: String, to: String, size: String, up: Double, down: Double }
func length(_ p: Pipe) -> Double { let a = structure(p.from), b = structure(p.to); return hypot(b.x - a.x, b.y - a.y) }
// Inverts follow the ground: each end a set depth under its rim, an incoming pipe a tenth above the outgoing one.
func rim(_ name: String) -> Double { let s = structure(name); return (ground(s.x, s.y) * 100).rounded() / 100 }
func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
let p1 = Pipe(name: "P-1", from: "CB-1", to: "MH-1", size: "12\" RCP", up: r2(rim("CB-1") - 3.5), down: r2(rim("MH-1") - 3.6))
let p2 = Pipe(name: "P-2", from: "MH-1", to: "MH-2", size: "15\" RCP", up: r2(p1.down - 0.1), down: r2(rim("MH-2") - 3.4))
let p3 = Pipe(name: "P-3", from: "CB-2", to: "MH-2", size: "12\" RCP", up: r2(rim("CB-2") - 3.5), down: r2(p2.down + 0.1))
let p4 = Pipe(name: "P-4", from: "MH-2", to: "HW-1", size: "18\" RCP", up: r2(p2.down - 0.1), down: r2(rim("HW-1") - 1.6))
let pipes = [p1, p2, p3, p4]

let blue = CGColor(red: 0.05, green: 0.25, blue: 0.75, alpha: 1)
ctx.setStrokeColor(blue); ctx.setLineWidth(2.2)
for p in pipes {
    let a = structure(p.from), b = structure(p.to)
    let pa = page(a.x, a.y), pb = page(b.x, b.y)
    ctx.move(to: pa); ctx.addLine(to: pb); ctx.strokePath()
    var angle = atan2(pb.y - pa.y, pb.x - pa.x)
    if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
    let mid = CGPoint(x: (pa.x + pb.x) / 2 - sin(angle) * 9, y: (pa.y + pb.y) / 2 + cos(angle) * 9)
    text("\(p.name)  \(p.size)", at: mid, size: 7.5, angle: angle, centered: true, color: NSColor(cgColor: blue)!)
}
ctx.setLineWidth(1.2)
for s in structures {
    let p = page(s.x, s.y)
    ctx.setFillColor(CGColor.white); ctx.setStrokeColor(blue)
    if s.kind.contains("MANHOLE") { ctx.fillEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)); ctx.strokeEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)) }
    else { ctx.fill(CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)); ctx.stroke(CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)) }
    text(s.name, at: CGPoint(x: p.x + 10, y: p.y + 8), size: 9, bold: true, color: NSColor(cgColor: blue)!)
}

// Tables: one row a structure and a pipe, columns far enough apart to read as cells.
func table(_ title: String, at top: CGPoint, columns: [(String, CGFloat)], rows: [[String]]) {
    text(title, at: CGPoint(x: top.x, y: top.y), size: 11, bold: true)
    var y = top.y - 18
    var x = top.x
    for (name, width) in columns { text(name, at: CGPoint(x: x, y: y), size: 8, bold: true); x += width }
    ctx.setStrokeColor(CGColor.black); ctx.setLineWidth(0.6)
    ctx.move(to: CGPoint(x: top.x - 4, y: y - 4)); ctx.addLine(to: CGPoint(x: x, y: y - 4)); ctx.strokePath()
    for row in rows {
        y -= 14; x = top.x
        for (cell, (_, width)) in zip(row, columns) { text(cell, at: CGPoint(x: x, y: y), size: 8); x += width }
    }
}
func f(_ v: Double) -> String { String(format: "%.2f", v) }
table("STRUCTURE TABLE", at: CGPoint(x: 150, y: 285), columns: [("STRUCTURE", 70), ("TYPE", 95), ("NORTHING", 70), ("EASTING", 70), ("RIM", 60)],
      rows: structures.map { [$0.name, $0.kind, f(5000 + $0.y), f(5000 + $0.x), f(ground($0.x, $0.y))] })
table("PIPE TABLE", at: CGPoint(x: 560, y: 285), columns: [("PIPE", 45), ("FROM", 50), ("TO", 50), ("SIZE", 70), ("LENGTH", 60), ("SLOPE", 55), ("INV UP", 60), ("INV DN", 60)],
      rows: pipes.map { [$0.name, $0.from, $0.to, $0.size, f(length($0)), String(format: "%.2f%%", ($0.up - $0.down) / length($0) * 100), f($0.up), f($0.down)] })

// North arrow.
ctx.setStrokeColor(CGColor.black); ctx.setLineWidth(1.6)
ctx.move(to: CGPoint(x: pageW - 120, y: pageH - 190)); ctx.addLine(to: CGPoint(x: pageW - 120, y: pageH - 90)); ctx.strokePath()
ctx.move(to: CGPoint(x: pageW - 130, y: pageH - 112)); ctx.addLine(to: CGPoint(x: pageW - 120, y: pageH - 90)); ctx.addLine(to: CGPoint(x: pageW - 110, y: pageH - 112)); ctx.strokePath()
text("N", at: CGPoint(x: pageW - 126, y: pageH - 82), size: 16, bold: true)

ctx.endPDFPage(); ctx.closePDF()
print("wrote \(url.path)")
