#!/usr/bin/env swift
// Renders the document icon for .civil drawings: a white page with a folded
// corner, the Civil Studio logo on it and a "CIVIL" badge, written as
// DocumentIcon.icns next to AppIcon.icns.
//
//   swift scripts/make-document-icon.swift docs/branding/logo.webp App/CivilStudioDesktop/Resources
import AppKit

let args = CommandLine.arguments
guard args.count >= 3, let logo = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("usage: make-document-icon.swift <logo.png|webp> <output dir>\n".utf8)); exit(1)
}
let outDir = URL(fileURLWithPath: args[2])
let iconset = outDir.appendingPathComponent("DocumentIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(_ size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
    // Page: 3:4-ish sheet centred on the canvas with a folded top-right corner.
    let w = s * 0.66, h = s * 0.84
    let page = CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h)
    let fold = w * 0.24
    let path = NSBezierPath()
    path.move(to: CGPoint(x: page.minX, y: page.minY))
    path.line(to: CGPoint(x: page.maxX, y: page.minY))
    path.line(to: CGPoint(x: page.maxX, y: page.maxY - fold))
    path.line(to: CGPoint(x: page.maxX - fold, y: page.maxY))
    path.line(to: CGPoint(x: page.minX, y: page.maxY))
    path.close()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor(calibratedWhite: 0, alpha: 0.28).cgColor)
    NSColor.white.setFill(); path.fill()
    ctx.restoreGState()
    ctx.saveGState()
    path.addClip()
    NSGradient(colors: [NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1), NSColor(calibratedRed: 0.93, green: 0.945, blue: 0.96, alpha: 1)])!.draw(in: page, angle: -90)
    // Logo in the upper two thirds of the page.
    let logoW = w * 0.74
    let logoRect = CGRect(x: page.midX - logoW / 2, y: page.minY + h * 0.36, width: logoW, height: logoW * (logo.size.height / max(logo.size.width, 1)))
    logo.draw(in: logoRect, from: .zero, operation: .multiply, fraction: 1)
    ctx.restoreGState()
    // Folded corner.
    let corner = NSBezierPath()
    corner.move(to: CGPoint(x: page.maxX - fold, y: page.maxY))
    corner.line(to: CGPoint(x: page.maxX - fold, y: page.maxY - fold))
    corner.line(to: CGPoint(x: page.maxX, y: page.maxY - fold))
    corner.close()
    NSColor(calibratedRed: 0.84, green: 0.86, blue: 0.89, alpha: 1).setFill(); corner.fill()
    // "CIVIL" badge along the bottom.
    let badgeH = h * 0.17
    let badge = NSBezierPath(roundedRect: CGRect(x: page.minX + w * 0.1, y: page.minY + h * 0.09, width: w * 0.8, height: badgeH), xRadius: badgeH * 0.22, yRadius: badgeH * 0.22)
    NSColor(calibratedRed: 0.12, green: 0.36, blue: 0.64, alpha: 1).setFill(); badge.fill()
    if size >= 32 {
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: badgeH * 0.62, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: para, .kern: badgeH * 0.06]
        let text = NSAttributedString(string: "CIVIL", attributes: attrs)
        let r = badge.bounds
        text.draw(in: CGRect(x: r.minX, y: r.minY + (r.height - text.size().height) / 2, width: r.width, height: text.size().height))
    }
    NSColor(calibratedWhite: 0, alpha: 0.18).setStroke()
    path.lineWidth = max(s / 512, 1); path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(String, Int)] = [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)]
for (name, px) in sizes {
    try! render(px).representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent("\(name).png"))
}
try! render(512).representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("DocumentIcon-512.png"))
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("DocumentIcon.icns").path]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "wrote \(outDir.appendingPathComponent("DocumentIcon.icns").path)" : "iconutil failed")
exit(task.terminationStatus)
