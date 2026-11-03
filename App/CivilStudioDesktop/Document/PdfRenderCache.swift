import Foundation
import AppKit
import PDFKit
import CivilCore

/// Opens PDF files and rasterises pages for the plan view and the Place PDF
/// sheet, cached by file, page and pixel size.
final class PdfRenderCache {
    static let shared = PdfRenderCache()

    private var documents: [String: (modified: Date?, doc: PDFDocument)] = [:]
    private var images: [String: CGImage] = [:]
    private var order: [String] = []

    func document(at url: URL) -> PDFDocument? {
        let key = url.standardizedFileURL.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: key))?[.modificationDate] as? Date
        if let e = documents[key], e.modified == modified { return e.doc }
        guard let doc = PDFDocument(url: url) else { return nil }
        documents[key] = (modified, doc)
        images = images.filter { !$0.key.hasPrefix(key + "|") }
        return doc
    }

    func pageCount(at url: URL) -> Int { document(at: url)?.pageCount ?? 0 }

    /// Page size in points after the page's own rotation.
    func pageSize(at url: URL, page index: Int) -> CGSize? {
        guard let page = document(at: url)?.page(at: index) else { return nil }
        let b = page.bounds(for: .mediaBox)
        return (page.rotation / 90) % 2 == 1 ? CGSize(width: b.height, height: b.width) : b.size
    }

    /// The page rendered `pixelWidth` pixels wide (rounded up to a power of two, at most 4096).
    func image(at url: URL, page index: Int, pixelWidth: CGFloat, monochrome: Bool = false) -> CGImage? {
        guard let size = pageSize(at: url, page: index), size.width > 0 else { return nil }
        var px: CGFloat = 256
        while px < pixelWidth, px < 4096 { px *= 2 }
        let key = "\(url.standardizedFileURL.path)|\(index)|\(Int(px))|\(monochrome ? "m" : "c")"
        if let img = images[key] { return img }
        guard let page = document(at: url)?.page(at: index) else { return nil }
        let thumb = page.thumbnail(of: NSSize(width: px, height: px * size.height / size.width), for: .mediaBox)
        var rect = NSRect(origin: .zero, size: thumb.size)
        guard var cg = thumb.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        if monochrome, let ci = CIFilter(name: "CIColorControls", parameters: [kCIInputImageKey: CIImage(cgImage: cg), kCIInputSaturationKey: 0])?.outputImage,
           let out = CIContext().createCGImage(ci, from: ci.extent) { cg = out }
        images[key] = cg
        order.append(key)
        if order.count > 24 { images[order.removeFirst()] = nil }
        return cg
    }
}
