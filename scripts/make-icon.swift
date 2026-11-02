#!/usr/bin/env swift
// Renders the Civil Studio logo into a macOS app icon: a rounded-square tile
// with a soft gradient and the logo centred, then writes an .iconset and
// AppIcon.icns next to it.
//
//   swift scripts/make-icon.swift docs/branding/logo.webp App/CivilStudioDesktop/Resources
import AppKit

let args = CommandLine.arguments
guard args.count >= 3, let logo = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <logo.png|webp> <output dir>\n".utf8)); exit(1)
}
let outDir = URL(fileURLWithPath: args[2])
let iconset = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(_ size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
    // macOS icon grid: the tile occupies ~80% of the canvas with ~22.4% corner radius.
    let inset = s * 0.1
    let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.2237, yRadius: tile.height * 0.2237)
    ctx.saveGState()
    path.addClip()
    let gradient = NSGradient(colors: [NSColor(calibratedRed: 0.985, green: 0.985, blue: 0.99, alpha: 1), NSColor(calibratedRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)])!
    gradient.draw(in: tile, angle: -90)
    // Logo: the source has a white background, so draw it multiplied so only the dark marks show.
    let logoInset = tile.width * 0.09
    let logoRect = tile.insetBy(dx: logoInset, dy: logoInset)
    logo.draw(in: logoRect, from: .zero, operation: .multiply, fraction: 1)
    ctx.restoreGState()
    // Subtle edge.
    NSColor(calibratedWhite: 0, alpha: 0.12).setStroke()
    path.lineWidth = max(s / 512, 1)
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(String, Int)] = [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)]
for (name, px) in sizes {
    let rep = render(px)
    try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent("\(name).png"))
}
// Also keep a 1024 preview for docs.
try! render(1024).representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("AppIcon-1024.png"))

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "wrote \(outDir.appendingPathComponent("AppIcon.icns").path)" : "iconutil failed")
exit(task.terminationStatus)
