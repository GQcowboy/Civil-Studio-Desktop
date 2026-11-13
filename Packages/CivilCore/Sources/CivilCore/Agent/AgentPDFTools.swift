#if canImport(PDFKit)
import Foundation

// PDF tools: look at a plan sheet, read its text and linework with positions,
// tie the sheet to drawing coordinates, and bring linework (contours, most of
// all) into the drawing without the agent retyping thousands of coordinates.

extension AgentToolbox {
    /// The PDF a call names: a full path, or the name of a sheet already placed in the drawing.
    static func pdf(_ a: JSONValue, host: AgentHost) throws -> (extractor: PDFExtractor, url: URL, page: Int, placed: PdfUnderlay?) {
        guard var path = a["path"]?.string, !path.isEmpty else { throw AgentToolError("Give the PDF's path.") }
        let p = host.project
        if path.hasPrefix("file://"), let u = URL(string: path) { path = u.path }
        path = (path as NSString).expandingTildeInPath
        var url = URL(fileURLWithPath: path)
        if !path.hasPrefix("/") {
            if let sheet = p.pdfUnderlays.first(where: { $0.name.caseInsensitiveCompare(path) == .orderedSame }), let u = sheet.fileURL(hostURL: host.drawingURL) { url = u }
            else if let folder = host.drawingURL?.deletingLastPathComponent() { url = folder.appendingPathComponent(path) }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { throw AgentToolError("There is no file at \(url.path). Give the PDF's full path.") }
        guard let extractor = PDFExtractor.shared(for: url) else { throw AgentToolError("\(url.lastPathComponent) could not be opened as a PDF.") }
        let page = (a["page"]?.int ?? 1) - 1
        guard page >= 0, page < extractor.pageCount else { throw AgentToolError("\(url.lastPathComponent) has \(extractor.pageCount) page\(extractor.pageCount == 1 ? "" : "s"); page \(page + 1) is not one of them.") }
        let placed = p.pdfUnderlays.first { $0.pageIndex == page && $0.fileURL(hostURL: host.drawingURL)?.standardizedFileURL.path == url.standardizedFileURL.path }
        return (extractor, url, page, placed)
    }

    static func region(_ v: JSONValue?) -> Bounds2D? {
        guard let n = v?.numbers, n.count >= 4 else { return nil }
        return Bounds2D(minX: min(n[0], n[2]), minY: min(n[1], n[3]), maxX: max(n[0], n[2]), maxY: max(n[1], n[3]))
    }

    static func inside(_ b: Bounds2D, _ p: Point2D) -> Bool { p.x >= b.minX && p.x <= b.maxX && p.y >= b.minY && p.y <= b.maxY }

    /// How positions are reported: on the page, or in the drawing once the sheet is placed.
    struct Frame {
        var placed: PdfUnderlay?
        var inDrawing: Bool
        var decimals: Int { inDrawing ? 3 : 2 }
        func place(_ p: Point2D) -> Point2D { inDrawing ? placed!.transform.apply(p) : p }
        func point(_ p: Point2D) -> JSONValue { .point(place(p), decimals) }
        func length(_ v: Double) -> JSONValue { .rounded(inDrawing ? v * placed!.scale : v, decimals) }
        var note: String {
            if inDrawing { return "Positions are drawing coordinates (the sheet is placed)." }
            return "Positions are PDF points from the page's bottom-left corner" + (placed == nil ? "; place_pdf ties the sheet to the drawing." : ".")
        }
    }

    static func frame(_ a: JSONValue, placed: PdfUnderlay?) throws -> Frame {
        switch a["coordinates"]?.string?.lowercased() {
        case "page"?: return Frame(placed: placed, inDrawing: false)
        case "drawing"?:
            guard placed != nil else { throw AgentToolError("This page is not placed in the drawing yet: use place_pdf first, or ask for page coordinates.") }
            return Frame(placed: placed, inDrawing: true)
        default: return Frame(placed: placed, inDrawing: placed != nil)
        }
    }

    struct PathFilter {
        var region: Bounds2D?
        var stroke: String?
        var width: Double?
        var dashed: Bool?
        var minLength: Double
        var ids: Set<Int>?

        init(_ a: JSONValue) {
            region = AgentToolbox.region(a["region"])
            stroke = a["stroke"]?.string?.lowercased()
            width = a["width"]?.double
            dashed = a["dashed"]?.bool
            minLength = a["min_length"]?.double ?? 0
            if let list = a["ids"]?.array { ids = Set(list.compactMap(\.int)) }
        }

        func keeps(_ path: PDFPath) -> Bool {
            if let ids, !ids.contains(path.id) { return false }
            if let stroke, path.stroke != stroke { return false }
            if let width, abs(path.lineWidth - width) > max(0.02, width * 0.05) { return false }
            if let dashed, path.dashed != dashed { return false }
            if minLength > 0, path.length < minLength { return false }
            if let region, let b = path.bounds, b.maxX < region.minX || b.minX > region.maxX || b.maxY < region.minY || b.minY > region.maxY { return false }
            return true
        }
    }

    static let filterSchema: [String: JSONValue] = [
        "path": Schema.string("The PDF's full path, or the name of a sheet placed in the drawing."),
        "page": Schema.integer("Page number, from 1 (default 1)."),
        "region": Schema.numbers("Only what touches this part of the page: [min x, min y, max x, max y] in PDF points."),
        "stroke": Schema.string("Only lines of this colour, as #rrggbb (from the summary)."),
        "width": Schema.number("Only lines of this width in points (from the summary)."),
        "dashed": Schema.bool("Only dashed lines (true) or only solid ones (false)."),
        "min_length": Schema.number("Only lines at least this long, in points."),
        "ids": Schema.array(["type": "integer"], "Only these paths."),
    ]

    static func pdfTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "pdf_info", title: "Describe a PDF",
                      description: "A PDF's pages and their sizes in points (72 to the inch), and whether each is placed in the drawing. The first thing to call on a plan set.",
                      inputSchema: Schema.object(["path": Schema.string("The PDF's full path.")], required: ["path"]), readOnly: true) { a in
                let (extractor, url, _, _) = try pdf(a, host: host)
                let p = host.project
                var pages: [JSONValue] = []
                for i in 0..<min(extractor.pageCount, 200) {
                    guard let size = extractor.pageSize(i) else { continue }
                    var o: [String: JSONValue] = [:]
                    o["page"] = .number(Double(i + 1))
                    o["width"] = .rounded(size.width, 1)
                    o["height"] = .rounded(size.height, 1)
                    o["inches"] = .string(String(format: "%.1f x %.1f", size.width / 72, size.height / 72))
                    if let u = p.pdfUnderlays.first(where: { $0.pageIndex == i && $0.fileURL(hostURL: host.drawingURL)?.standardizedFileURL.path == url.standardizedFileURL.path }) {
                        let turned = JSONValue.rounded(u.rotation * 180 / .pi, 2)
                        o["placed"] = .object(["name": .string(u.name), "units_per_inch": .rounded(u.unitsPerInch), "rotation": turned])
                    }
                    pages.append(.object(o))
                }
                return AgentToolResult(json: ["file": .string(url.path), "pages": .array(pages), "page_count": .number(Double(extractor.pageCount))])
            },

            AgentTool(name: "pdf_render", title: "Look at a PDF page",
                      description: "A picture of a page, or of a region of it to read small text and detail. The region is in PDF points from the page's bottom-left corner, the same positions pdf_text and pdf_linework report.",
                      inputSchema: Schema.object(["path": filterSchema["path"]!, "page": filterSchema["page"]!, "region": Schema.numbers("[min x, min y, max x, max y] in PDF points; the whole page if left out."),
                                                  "width": Schema.integer("Longer side in pixels (default 1500, at most 2000).")], required: ["path"]),
                      readOnly: true) { a in
                let (extractor, url, page, _) = try pdf(a, host: host)
                let area = region(a["region"])
                guard let png = extractor.render(page: page, region: area, maxPixels: max(300, min(2000, a["width"]?.int ?? 1500))), let size = extractor.pageSize(page) else { throw AgentToolError("The page could not be drawn.") }
                let shown = area ?? Bounds2D(minX: 0, minY: 0, maxX: size.width, maxY: size.height)
                return AgentToolResult(String(format: "%@ page %d, x %.0f to %.0f and y %.0f to %.0f in PDF points (y up from the bottom of the page).", url.lastPathComponent, page + 1, shown.minX, shown.maxX, shown.minY, shown.maxY),
                                       images: [(png, "image/png")])
            },

            AgentTool(name: "pdf_text", title: "Read a PDF page's text",
                      description: "Every piece of text on a page with where it is: [text, x, y, letter height, angle in degrees] rows, top of the page first. Labels, spot elevations, tables and notes come out as written, so numbers are read, not guessed from a picture. Narrow with region or contains on a busy sheet.",
                      inputSchema: Schema.object(["path": filterSchema["path"]!, "page": filterSchema["page"]!, "region": filterSchema["region"]!,
                                                  "contains": Schema.string("Only text containing this (case ignored)."),
                                                  "numbers_only": Schema.bool("Only text that is a number (spot elevations, contour labels, inverts)."),
                                                  "marks": Schema.bool("Add a sixth column: the middle of the small symbol next to the text (the cross of a spot elevation, a structure's symbol, a control point), or null. That is where the thing is; the text only sits beside it."),
                                                  "limit": Schema.integer("Most rows to return (default 400, at most 3000)."),
                                                  "coordinates": Schema.string("\"page\" or \"drawing\"; default: drawing once the page is placed, else page.")], required: ["path"]),
                      readOnly: true) { a in
                let (extractor, _, page, placed) = try pdf(a, host: host)
                let f = try frame(a, placed: placed)
                var items = extractor.text(page: page)
                let total = items.count
                if let r = region(a["region"]) { items = items.filter { inside(r, $0.center) } }
                if let needle = a["contains"]?.string?.lowercased(), !needle.isEmpty { items = items.filter { $0.text.lowercased().contains(needle) } }
                if a["numbers_only"]?.bool == true { items = items.filter { number($0.text) != nil } }
                items.sort { (first: PDFTextItem, second: PDFTextItem) -> Bool in
                    if abs(first.center.y - second.center.y) > 2 { return first.center.y > second.center.y }
                    return first.center.x < second.center.x
                }
                let limit = max(1, min(3000, a["limit"]?.int ?? 400))
                let turn = f.inDrawing ? (placed?.rotation ?? 0) : 0
                let wantMarks = a["marks"]?.bool == true
                let symbols = wantMarks ? symbols(extractor.paths(page: page)) : []
                let rows: [JSONValue] = items.prefix(limit).map { (item: PDFTextItem) -> JSONValue in
                    let at = f.place(item.center)
                    let degrees = (item.angle + turn) * 180 / .pi
                    var row: [JSONValue] = [.string(item.text), .rounded(at.x, f.decimals), .rounded(at.y, f.decimals), f.length(item.height), .rounded(degrees, 1)]
                    if wantMarks { row.append(mark(for: item, among: symbols).map { f.point($0) } ?? .null) }
                    return .array(row)
                }
                let columns: [JSONValue] = wantMarks ? ["text", "x", "y", "height", "angle", "mark"] : ["text", "x", "y", "height", "angle"]
                var o: [String: JSONValue] = ["columns": .array(columns), "text": .array(rows), "matching": .number(Double(items.count)), "on_page": .number(Double(total)), "note": .string(f.note)]
                if items.count > limit { o["truncated"] = .string("Showing the first \(limit) of \(items.count): narrow with region or contains, or raise limit.") }
                if total == 0 { o["note"] = "This page has no text to read: it is a scan or its lettering is drawn as lines. Use pdf_render and read the picture." }
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "pdf_linework", title: "Read a PDF page's lines",
                      description: "The vector lines a page is drawn with. With no filter it gives a summary: one row for each kind of line (colour, width, dashed or solid) with how many there are and how long in all, which is how contours, pipes, property lines and the border are told apart. With a filter (stroke, width, dashed, region, min_length, ids) it lists the matching paths: id, length, ends, the number written on the line as its label (a contour's elevation) and other text near it. Set vertices to get the points themselves; to bring lines into the drawing use import_pdf_linework, which needs only the ids or the filter.",
                      inputSchema: Schema.object(filterSchema.merging([
                        "vertices": Schema.bool("Include each listed path's points."),
                        "label_distance": Schema.number("How near text must be to count as a path's label, in points (default 14)."),
                        "limit": Schema.integer("Most paths to list (default 60, at most 500)."),
                        "coordinates": Schema.string("\"page\" or \"drawing\"; default: drawing once the page is placed, else page."),
                      ]) { a, _ in a }, required: ["path"]),
                      readOnly: true) { a in
                let (extractor, _, page, placed) = try pdf(a, host: host)
                let f = try frame(a, placed: placed)
                let all = extractor.paths(page: page)
                guard !all.isEmpty else { return AgentToolResult("This page has no vector lines: it is a scan (a picture of a drawing). Use pdf_render and read the picture; positions taken from it are approximate.") }
                let filter = PathFilter(a)
                let filtered = filter.stroke != nil || filter.width != nil || filter.dashed != nil || filter.ids != nil || filter.minLength > 0
                let matching = all.filter(filter.keeps)
                guard filtered else {
                    // The kinds of line on the page (or in the region), most ink first.
                    struct Kind: Hashable { var stroke: String?; var fill: String?; var width: Double; var dashed: Bool }
                    var kinds: [Kind: (count: Int, length: Double, example: Int)] = [:]
                    for path in matching {
                        let k = Kind(stroke: path.stroke, fill: path.stroke == nil ? path.fill : nil, width: (path.lineWidth * 100).rounded() / 100, dashed: path.dashed)
                        let e = kinds[k] ?? (0, 0, path.id)
                        kinds[k] = (e.count + 1, e.length + path.length, e.example)
                    }
                    let rows: [JSONValue] = kinds.sorted { $0.value.length > $1.value.length }.prefix(40).map { k, v in
                        var o: [String: JSONValue] = ["paths": .number(Double(v.count)), "total_length": f.length(v.length), "example_id": .number(Double(v.example))]
                        if let s = k.stroke { o["stroke"] = .string(s); o["width"] = .rounded(k.width, 2); o["dashed"] = .bool(k.dashed) } else { o["filled"] = .string(k.fill ?? "?") }
                        return .object(o)
                    }
                    return AgentToolResult(json: ["kinds_of_line": .array(rows), "paths": .number(Double(matching.count)), "note": .string("Filter by stroke and width to list one kind. Widths are in points. " + f.note)])
                }
                let limit = max(1, min(500, a["limit"]?.int ?? 60))
                let reach = a["label_distance"]?.double ?? 14
                let texts = extractor.text(page: page)
                let withPoints = a["vertices"]?.bool == true
                let labels = labelled(matching, texts: texts, reach: 10, multiple: nil, region: nil).elevation
                let rows: [JSONValue] = matching.sorted { $0.length > $1.length }.prefix(limit).map { path in
                    var o: [String: JSONValue] = ["id": .number(Double(path.id)), "length": f.length(path.length), "points": .number(Double(path.points.count)), "closed": .bool(path.closed)]
                    if let first = path.points.first, let last = path.points.last { o["start"] = f.point(first); o["end"] = f.point(last) }
                    if let z = labels[path.id] { o["label"] = .rounded(z) }
                    if let b = path.bounds {
                        let near = texts.filter { $0.center.x > b.minX - reach && $0.center.x < b.maxX + reach && $0.center.y > b.minY - reach && $0.center.y < b.maxY + reach }
                            .map { ($0, path.distance(to: $0.center)) }.filter { $0.1 <= reach }.sorted { $0.1 < $1.1 }.prefix(3)
                        if !near.isEmpty { o["near_text"] = .array(near.map { .string($0.0.text) }) }
                    }
                    if withPoints { o["vertices"] = .array(path.simplified(tolerance: 0.2).map { f.point($0) }) }
                    return .object(o)
                }
                var o: [String: JSONValue] = ["paths": .array(rows), "matching": .number(Double(matching.count)), "note": .string(f.note)]
                if matching.count > limit { o["truncated"] = .string("Listing the \(limit) longest of \(matching.count).") }
                return AgentToolResult(json: .object(o))
            },

            AgentTool(name: "pdf_crossings", title: "Lines crossed along a cut",
                      description: "The lines a straight cut across the page crosses, in order from its start: each line's id, how far along the cut, and the number written on it if there is one. This is how contours are read: cut across them from one labelled contour to the next, and the unlabelled ones in between take the elevations in between (at the contour interval). Give the same filter as pdf_linework to cut only one kind of line.",
                      inputSchema: Schema.object(filterSchema.merging([
                        "from": Schema.numbers("[x, y] where the cut starts, in PDF points."), "to": Schema.numbers("[x, y] where it ends."),
                        "label_distance": Schema.number("How near a number must be to a line to be its label, in points (default 10)."),
                        "label_multiple": Schema.number("What counts as a label. Left out: whole numbers written without a decimal point. A number: any multiple of it (0.5 for half-foot contours). 0: any number."),
                      ]) { a, _ in a }, required: ["path", "from", "to"]),
                      readOnly: true) { a in
                let (extractor, _, page, _) = try pdf(a, host: host)
                guard let start = point2(a["from"]), let end = point2(a["to"]), start.distance(to: end) > 1 else { throw AgentToolError("Give from and to as [x, y] in PDF points, apart from each other.") }
                let filter = PathFilter(a)
                let chosen = extractor.paths(page: page).filter(filter.keeps)
                let labels = labelled(chosen, texts: extractor.text(page: page), reach: a["label_distance"]?.double ?? 10, multiple: a["label_multiple"]?.double, region: nil).elevation
                let cut = end - start
                var hits: [(along: Double, id: Int)] = []
                for path in chosen {
                    var ring = path.points
                    if path.closed, let first = ring.first { ring.append(first) }
                    for (p, q) in zip(ring, ring.dropFirst()) {
                        let edge = q - p
                        let cross = cut.dx * edge.dy - cut.dy * edge.dx
                        guard abs(cross) > 1e-12 else { continue }
                        let offset = p - start
                        let t = (offset.dx * edge.dy - offset.dy * edge.dx) / cross, u = (offset.dx * cut.dy - offset.dy * cut.dx) / cross
                        if t >= 0, t <= 1, u >= 0, u <= 1 { hits.append((t * cut.length, path.id)) }
                    }
                }
                hits.sort { $0.along < $1.along }
                // A cut through a corner of a line meets both of its sides there: that is one crossing.
                var once: [(along: Double, id: Int)] = []
                for hit in hits where !once.contains(where: { $0.id == hit.id && abs($0.along - hit.along) < 0.05 }) { once.append(hit) }
                hits = once
                let rows: [JSONValue] = hits.prefix(400).map { hit in
                    var o: [String: JSONValue] = ["id": .number(Double(hit.id)), "along": .rounded(hit.along, 1)]
                    if let z = labels[hit.id] { o["label"] = .rounded(z) }
                    return .object(o)
                }
                return AgentToolResult(json: ["crossed": .array(rows), "cut_length": .rounded(cut.length, 1), "note": "In order from the start of the cut; distances in PDF points."])
            },

            AgentTool(name: "place_pdf", title: "Place a PDF sheet in the drawing",
                      description: "Ties a PDF page to the drawing by two points: where each is on the page (PDF points) and where it is in the drawing. The sheet then shows under the drawing in the app, and pdf_text, pdf_linework and import_pdf_linework work in drawing coordinates. Use two points as far apart as the sheet gives: grid ticks or control points with stated coordinates. With only a scale, make them up consistently: at 1 in = 20 ft, page [0, 0] is drawing [0, 0] and page [720, 0] is drawing [200, 0] (north up the page). Calling it again for the same page re-places the sheet.",
                      inputSchema: Schema.object(["path": Schema.string("The PDF's full path."), "page": filterSchema["page"]!,
                                                  "page_points": Schema.points("[[x, y], [x, y]] on the page, in PDF points."), "drawing_points": Schema.points("[[x, y], [x, y]]: the same two places in the drawing."),
                                                  "name": Schema.string("A name for the sheet in the drawing (default: the file's name).")], required: ["path", "page_points", "drawing_points"]),
                      readOnly: false) { a in
                let (extractor, url, page, placed) = try pdf(a, host: host)
                let on = (a["page_points"]?.array ?? []).compactMap { point2($0) }, at = (a["drawing_points"]?.array ?? []).compactMap { point2($0) }
                guard on.count == 2, at.count == 2 else { throw AgentToolError("Give two page_points and the two drawing_points they match.") }
                guard on[0].distance(to: on[1]) > 1, at[0].distance(to: at[1]) > 1e-6 else { throw AgentToolError("The two points must be apart, on the page and in the drawing.") }
                guard let size = extractor.pageSize(page) else { throw AgentToolError("The page could not be read.") }
                let p = host.project
                var sheet = placed ?? PdfUnderlay(name: p.uniquePdfName(a["name"]?.string ?? url.deletingPathExtension().lastPathComponent + (extractor.pageCount > 1 ? " p\(page + 1)" : "")), path: url.path,
                                                  pageIndex: page, pageWidth: size.width, pageHeight: size.height, pagePoints: on, worldPoints: at)
                sheet.pagePoints = on; sheet.worldPoints = at
                sheet.pageWidth = size.width; sheet.pageHeight = size.height
                host.mutate(placed == nil ? "Agent: Place PDF" : "Agent: Re-place PDF") { q in
                    _ = q.ensureLayer(sheet.layer)
                    if let i = q.pdfUnderlayIndex(sheet.id) { q.pdfUnderlays[i] = sheet } else { q.pdfUnderlays.append(sheet) }
                }
                let corners = sheet.worldCorners
                return AgentToolResult(String(format: "%@ sheet \"%@\": 1 in on the page = %.3f %@, turned %.2f°. The page covers x %.2f to %.2f, y %.2f to %.2f in the drawing.", placed == nil ? "Placed" : "Re-placed", sheet.name,
                                              sheet.unitsPerInch, unitName(p.linearUnit), sheet.rotation * 180 / .pi, corners.map(\.x).min() ?? 0, corners.map(\.x).max() ?? 0, corners.map(\.y).min() ?? 0, corners.map(\.y).max() ?? 0))
            },

            AgentTool(name: "import_pdf_linework", title: "Bring PDF lines into the drawing",
                      description: "Draws a placed sheet's lines in the drawing as polylines on a layer, chosen by the same filter as pdf_linework (or by ids). For contours, set elevations to \"labels\": each line takes the elevation of the number written on it, pieces of a line broken by its label are joined to it, and the lines left without an elevation are listed so you can give theirs with elevations as {\"id\": elevation}. A single number puts every line at that elevation. create_surface then builds from the layer.",
                      inputSchema: Schema.object(filterSchema.merging([
                        "layer": Schema.string("The layer to draw on (made if needed)."),
                        "color": Schema.integer("AutoCAD colour index for a new layer, 1 to 255 (default 7)."),
                        "elevations": ["description": "\"labels\" to read each line's elevation from the number written on it; a number for every line; or {\"path id\": elevation, …}."],
                        "more_elevations": Schema.loose("With \"labels\": elevations for lines that carry no number, as {\"path id\": elevation, …} (from pdf_crossings)."),
                        "label_distance": Schema.number("How near a number must be to a line to be its label, in points (default 10)."),
                        "join_distance": Schema.number("Pieces of a line whose ends are this near and in line share an elevation, in points (default 40; 0 to turn off)."),
                        "label_multiple": Schema.number("What counts as a label. Left out: whole numbers written without a decimal point (so spot elevations are not taken for labels). A number: any multiple of it (0.5 for half-foot contours). 0: any number."),
                        "skip_unlabelled": Schema.bool("With \"labels\": leave out lines that got no elevation (default true); false draws them at elevation 0."),
                      ]) { a, _ in a }, required: ["path", "layer"]),
                      readOnly: false) { a in
                let (extractor, _, page, placed) = try pdf(a, host: host)
                guard let sheet = placed else { throw AgentToolError("Place the sheet first (place_pdf), so its lines land in the right place.") }
                guard let layerName = a["layer"]?.string, !layerName.isEmpty else { throw AgentToolError("Give the layer to draw on.") }
                let filter = PathFilter(a)
                let chosen = extractor.paths(page: page).filter(filter.keeps)
                guard !chosen.isEmpty else { throw AgentToolError("No lines match. pdf_linework with no filter shows the kinds of line on the page.") }
                guard chosen.count <= 20_000 else { throw AgentToolError("\(chosen.count) lines match: narrow the filter (stroke, width, region, min_length).") }

                var elevation: [Int: Double] = [:]
                var notes: [String] = []
                var fromLabels = false
                if let every = a["elevations"]?.double, a["elevations"]?.string == nil { for path in chosen { elevation[path.id] = every } }
                else if a["elevations"]?.string?.lowercased() == "labels" || a["elevations"]?.object != nil {
                    fromLabels = true
                    if a["elevations"]?.string != nil {
                        let read = labelled(chosen, texts: extractor.text(page: page), reach: a["label_distance"]?.double ?? 10, multiple: a["label_multiple"]?.double, region: filter.region)
                        elevation = read.elevation
                        if !read.conflicts.isEmpty {
                            notes.append("\(read.conflicts.count) line\(read.conflicts.count == 1 ? " has" : "s have") two different numbers on \(read.conflicts.count == 1 ? "it" : "them") and got none: ids " + read.conflicts.sorted().prefix(20).map(String.init).joined(separator: ", "))
                        }
                    }
                    // Elevations the agent worked out itself (from a cut across the contours) add to, and overrule, the labels.
                    for table in [a["elevations"]?.object, a["more_elevations"]?.object] {
                        for (k, v) in table ?? [:] { if let id = Int(k), let z = v.double { elevation[id] = z } }
                    }
                    joinPieces(chosen, elevation: &elevation, reach: a["join_distance"]?.double ?? 40)
                }
                let unlabelled = fromLabels ? chosen.filter { elevation[$0.id] == nil } : []

                let skip = fromLabels && (a["skip_unlabelled"]?.bool ?? true)
                let toDraw = chosen.filter { !skip || elevation[$0.id] != nil }
                let transform = sheet.transform
                var drawn = 0
                host.mutate("Agent: Import PDF Linework") { p in
                    let layer = p.ensureLayer(layerName, color: max(1, min(255, a["color"]?.int ?? 7)))
                    for path in toDraw {
                        let vertices = path.simplified(tolerance: 0.15).map { PolylineVertex(transform.apply($0)) }
                        guard vertices.count >= 2 else { continue }
                        _ = p.addEntity(.polyline(vertices: vertices, closed: path.closed), layer: layer, elevation: elevation[path.id] ?? 0)
                        drawn += 1
                    }
                }
                var o: [String: JSONValue] = ["drawn": .number(Double(drawn)), "layer": .string(layerName)]
                if !elevation.isEmpty {
                    let byElevation = Dictionary(grouping: toDraw.compactMap { elevation[$0.id] }, by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key }
                    o["lines_at_each_elevation"] = .array(byElevation.prefix(80).map { [.rounded($0.key), .number(Double($0.value))] })
                }
                if !unlabelled.isEmpty {
                    let f = Frame(placed: sheet, inDrawing: true)
                    o[skip ? "left_out_no_elevation" : "drawn_at_zero_no_elevation"] = .array(unlabelled.sorted { $0.length > $1.length }.prefix(40).map { path in
                        ["id": .number(Double(path.id)), "length": f.length(path.length), "start": f.point(path.points[0]), "end": f.point(path.points[path.points.count - 1])]
                    })
                    notes.append("\(unlabelled.count) line\(unlabelled.count == 1 ? "" : "s") got no elevation: work \(unlabelled.count == 1 ? "it" : "them") out from the neighbours and call again with ids and elevations as {\"id\": elevation}")
                }
                if !notes.isEmpty { o["notes"] = .array(notes.map { .string($0) }) }
                return AgentToolResult(json: .object(o))
            },
        ]
    }

    /// Small symbols on the page (a cross, a little square or circle, a triangle): the middle of each, taken as
    /// the average of its corners, which is the point a symmetric symbol is drawn about.
    static func symbols(_ paths: [PDFPath]) -> [Point2D] {
        var groups: [(box: Bounds2D, sum: Point2D, count: Int)] = []
        for path in paths {
            guard let b = path.bounds, b.maxX - b.minX <= 16, b.maxY - b.minY <= 16, b.maxX - b.minX + b.maxY - b.minY > 1 else { continue }
            var corners = path.points
            if corners.count > 2, let first = corners.first, let last = corners.last, first.distance(to: last) < 1e-6 { corners.removeLast() }
            let sum = corners.reduce(Point2D.zero) { Point2D(x: $0.x + $1.x, y: $0.y + $1.y) }
            // Strokes that overlap are one symbol (the two strokes of a cross).
            if let i = groups.firstIndex(where: { $0.box.minX <= b.maxX + 1 && $0.box.maxX >= b.minX - 1 && $0.box.minY <= b.maxY + 1 && $0.box.maxY >= b.minY - 1 }) {
                groups[i].box.include(b); groups[i].sum = Point2D(x: groups[i].sum.x + sum.x, y: groups[i].sum.y + sum.y); groups[i].count += corners.count
            } else { groups.append((b, sum, corners.count)) }
        }
        return groups.filter { $0.box.maxX - $0.box.minX <= 20 && $0.box.maxY - $0.box.minY <= 20 && $0.count > 0 }.map { Point2D(x: $0.sum.x / Double($0.count), y: $0.sum.y / Double($0.count)) }
    }

    /// The symbol a piece of text sits beside: the nearest one within about two letter heights of the text's box.
    static func mark(for item: PDFTextItem, among symbols: [Point2D]) -> Point2D? {
        let reach = max(item.height * 2, 10)
        var best: (Point2D, Double)?
        for s in symbols {
            let dx = max(item.bounds.minX - s.x, 0, s.x - item.bounds.maxX), dy = max(item.bounds.minY - s.y, 0, s.y - item.bounds.maxY)
            let d = (dx * dx + dy * dy).squareRoot()
            if d <= reach, best == nil || d < best!.1 { best = (s, d) }
        }
        return best?.0
    }

    /// Each label on the page goes to the line it is written on: the line nearest it (and a second piece about as
    /// near), or, when the line is broken for the label, the two pieces whose ends it sits between. A line with
    /// two different numbers gets none. What counts as a label: by default a whole number written without a
    /// decimal point (contour labels; a spot elevation such as 1007.79 is not one); `multiple` > 0 takes any
    /// multiple of it instead, and 0 any number.
    static func labelled(_ paths: [PDFPath], texts: [PDFTextItem], reach: Double, multiple: Double?, region: Bounds2D?, gap: Double = 90) -> (elevation: [Int: Double], conflicts: Set<Int>) {
        var elevation: [Int: Double] = [:]
        var conflicts = Set<Int>()
        func give(_ id: Int, _ value: Double) {
            if let had = elevation[id], abs(had - value) > 1e-9 { conflicts.insert(id) } else { elevation[id] = value }
        }
        var ends: [(id: Int, at: Point2D)] = []
        for path in paths where !path.closed && path.points.count >= 2 { ends.append((path.id, path.points[0])); ends.append((path.id, path.points[path.points.count - 1])) }
        for label in texts {
            guard let value = number(label.text), region.map({ inside($0, label.center) }) ?? true else { continue }
            if let m = multiple {
                if m > 0, abs((value / m).rounded() - value / m) > 1e-6 { continue }
            } else if label.text.contains(".") { continue }
            var near: [(Int, Double)] = []
            for path in paths {
                guard let b = path.bounds, label.center.x > b.minX - reach, label.center.x < b.maxX + reach, label.center.y > b.minY - reach, label.center.y < b.maxY + reach else { continue }
                let d = path.distance(to: label.center)
                if d <= reach { near.append((path.id, d)) }
            }
            near.sort { $0.1 < $1.1 }
            if let nearest = near.first {
                for (id, d) in near where d <= max(nearest.1 * 1.5, nearest.1 + 2) { give(id, value) }
                continue
            }
            // In a gap: between two line ends that face each other across the label.
            let close = ends.filter { $0.at.distance(to: label.center) <= gap }
            var best: (Int, Int, Double)?
            for (i, first) in close.enumerated() { for second in close.dropFirst(i + 1) {
                let across = second.at - first.at
                let length = across.length
                guard length > 1e-6, length <= gap else { continue }
                let to = label.center - first.at
                let t = (to.dx * across.dx + to.dy * across.dy) / (length * length)
                let off = abs(to.dx * across.dy - to.dy * across.dx) / length
                guard t > 0.15, t < 0.85, off <= max(reach, label.height) else { continue }
                if best == nil || off < best!.2 { best = (first.id, second.id, off) }
            } }
            if let best { give(best.0, value); give(best.1, value) }
        }
        for id in conflicts { elevation[id] = nil }
        return (elevation, conflicts)
    }

    /// A piece with no elevation takes that of the piece it carries on from: their ends are near and in line.
    static func joinPieces(_ paths: [PDFPath], elevation: inout [Int: Double], reach: Double) {
        guard reach > 0 else { return }
        func ends(_ path: PDFPath) -> [(at: Point2D, out: Vector2D)] {
            guard path.points.count >= 2, !path.closed else { return [] }
            let n = path.points.count
            func direction(_ from: Point2D, _ to: Point2D) -> Vector2D { let d = to - from; let l = max(d.length, 1e-12); return Vector2D(dx: d.dx / l, dy: d.dy / l) }
            return [(path.points[0], direction(path.points[min(2, n - 1)], path.points[0])), (path.points[n - 1], direction(path.points[max(n - 3, 0)], path.points[n - 1]))]
        }
        let endsOf = Dictionary(uniqueKeysWithValues: paths.map { ($0.id, ends($0)) })
        var changed = true
        var rounds = 0
        while changed, rounds < 50 {
            changed = false; rounds += 1
            for path in paths where elevation[path.id] == nil {
                var best: (Double, Double)?
                for other in paths where other.id != path.id && other.stroke == path.stroke {
                    guard let z = elevation[other.id] else { continue }
                    for mine in endsOf[path.id] ?? [] { for theirs in endsOf[other.id] ?? [] {
                        let gap = theirs.at - mine.at
                        let d = gap.length
                        guard d <= reach else { continue }
                        // In line: this end points at the other's end, and that end points back at this one (within about 20°).
                        let along = d > 1e-6 ? (gap.dx * mine.out.dx + gap.dy * mine.out.dy) / d : 1
                        let back = d > 1e-6 ? -(gap.dx * theirs.out.dx + gap.dy * theirs.out.dy) / d : 1
                        if along > 0.94, back > 0.94, best == nil || d < best!.0 { best = (d, z) }
                    } }
                }
                if let best { elevation[path.id] = best.1; changed = true }
            }
        }
    }

    /// Text that is a number, as plans write them ("1,012.5", "98.40'", "+12.5").
    static func number(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        while let last = s.last, "'\"′″".contains(last) { s.removeLast() }
        guard !s.isEmpty, s.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" }), s.contains(where: \.isNumber) else { return nil }
        return Double(s)
    }
}
#endif
