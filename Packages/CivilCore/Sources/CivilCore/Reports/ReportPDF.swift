#if canImport(CoreText)
import Foundation
import CoreGraphics
import CoreText

/// Prints a report as a PDF: a title block, the facts, each table with its
/// column names repeated on every page it runs onto, the notes, and a footer
/// with the drawing, the date and the page number. Letter size, turned on its
/// side when a table is too wide to read upright.
public enum ReportPDF {
    public static func data(_ report: ReportDocument) -> Data {
        let wide = report.tables.contains { naturalWidth($0, size: 9) > 612 - 2 * margin }
        var layout = Layout(report: report, page: wide ? CGSize(width: 792, height: 612) : CGSize(width: 612, height: 792), context: nil, pageCount: 0)
        layout.run()                                   // a dry run, to learn how many pages there are
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: layout.page)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        var printing = Layout(report: report, page: layout.page, context: context, pageCount: layout.pageNumber)
        printing.run()
        context.closePDF()
        return data as Data
    }

    public static func write(_ report: ReportDocument, to url: URL) throws {
        let data = data(report)
        guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
    }

    static let margin: CGFloat = 46

    static func font(_ size: CGFloat, bold: Bool = false) -> CTFont { CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil) }

    static func line(_ text: String, size: CGFloat, bold: Bool = false, gray: CGFloat = 0) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font(size, bold: bold),
                                                         NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1)]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    static func width(_ text: String, size: CGFloat, bold: Bool = false) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line(text, size: size, bold: bold), nil, nil, nil)) }

    /// A column of numbers is set flush right.
    static func isNumber(_ text: String) -> Bool {
        let t = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && Double(t) != nil
    }

    static func columnWidths(_ table: ReportDocument.Table, size: CGFloat) -> [CGFloat] {
        table.columns.indices.map { c in
            var w = width(table.columns[c], size: size, bold: true)
            for row in table.rows where c < row.count { w = max(w, width(row[c], size: size)) }
            return w + 12
        }
    }

    static func naturalWidth(_ table: ReportDocument.Table, size: CGFloat) -> CGFloat { columnWidths(table, size: size).reduce(0, +) }

    struct Layout {
        let report: ReportDocument
        let page: CGSize
        let context: CGContext?
        /// The number of pages, known on the second pass.
        let pageCount: Int
        var pageNumber = 0
        /// Where the next thing goes, measured up from the bottom of the page.
        var y: CGFloat = 0

        var left: CGFloat { margin }
        var right: CGFloat { page.width - margin }
        var usable: CGFloat { page.width - 2 * margin }
        var bottom: CGFloat { margin + 16 }

        mutating func newPage() {
            if pageNumber > 0 { context?.endPDFPage() }
            pageNumber += 1
            context?.beginPDFPage(nil)
            y = page.height - margin
            // The footer: the program, the drawing and date, the page.
            let stamp = DateFormatter.localizedString(from: report.date, dateStyle: .medium, timeStyle: .short)
            draw("Civil Studio Desktop", x: left, y: margin - 6, size: 7.5, gray: 0.45)
            draw("\(report.drawing)  ·  \(stamp)", x: page.width / 2, y: margin - 6, size: 7.5, gray: 0.45, align: 0.5)
            draw("Page \(pageNumber)" + (pageCount > 0 ? " of \(pageCount)" : ""), x: right, y: margin - 6, size: 7.5, gray: 0.45, align: 1)
            rule(margin + 6, gray: 0.8)
        }

        mutating func need(_ height: CGFloat) { if y - height < bottom { newPage() } }

        func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, gray: CGFloat = 0, align: CGFloat = 0, maxWidth: CGFloat? = nil) {
            guard let context else { return }
            var l = line(text, size: size, bold: bold, gray: gray)
            // Text too long for its column is cut short with an ellipsis rather than run into the next.
            if let maxWidth, CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) > maxWidth {
                l = CTLineCreateTruncatedLine(l, Double(maxWidth), .end, line("…", size: size, bold: bold, gray: gray)) ?? l
            }
            let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
            context.textPosition = CGPoint(x: x - w * align, y: y)
            CTLineDraw(l, context)
        }

        func rule(_ at: CGFloat, gray: CGFloat = 0.6, width: CGFloat = 0.5, from: CGFloat? = nil, to: CGFloat? = nil) {
            guard let context else { return }
            context.setStrokeColor(CGColor(gray: gray, alpha: 1)); context.setLineWidth(width)
            context.move(to: CGPoint(x: from ?? left, y: at)); context.addLine(to: CGPoint(x: to ?? right, y: at)); context.strokePath()
        }

        /// Text that wraps to the usable width; returns the lines.
        func wrapped(_ text: String, size: CGFloat, width: CGFloat) -> [String] {
            var lines: [String] = []
            var current = ""
            for word in text.split(separator: " ", omittingEmptySubsequences: false) {
                let candidate = current.isEmpty ? String(word) : current + " " + word
                if ReportPDF.width(candidate, size: size) > width, !current.isEmpty { lines.append(current); current = String(word) } else { current = candidate }
            }
            if !current.isEmpty { lines.append(current) }
            return lines
        }

        mutating func run() {
            pageNumber = 0
            newPage()
            // Title block.
            y -= 16
            draw(report.title, x: left, y: y, size: 17, bold: true)
            if !report.subtitle.isEmpty { y -= 16; draw(report.subtitle, x: left, y: y, size: 11, gray: 0.25, maxWidth: usable) }
            y -= 8
            rule(y, gray: 0.15, width: 1)
            y -= 6

            // Facts: label and value, two columns of pairs when there are many short ones.
            if !report.facts.isEmpty {
                let labelWidth = min(report.facts.map { ReportPDF.width($0.label, size: 9.5) }.max() ?? 0, usable * 0.4) + 14
                for fact in report.facts {
                    let lines = wrapped(fact.value, size: 9.5, width: usable - labelWidth)
                    need(CGFloat(max(lines.count, 1)) * 13 + 2)
                    y -= 13
                    draw(fact.label, x: left, y: y, size: 9.5, gray: 0.4, maxWidth: labelWidth - 6)
                    for (i, text) in lines.enumerated() {
                        if i > 0 { y -= 13 }
                        draw(text, x: left + labelWidth, y: y, size: 9.5, bold: i == 0 && lines.count == 1)
                    }
                }
                y -= 8
            }

            for table in report.tables { lay(table) }

            if !report.notes.isEmpty {
                y -= 6
                for note in report.notes {
                    let lines = wrapped(note, size: 8.5, width: usable)
                    need(CGFloat(lines.count) * 11 + 4)
                    for text in lines { y -= 11; draw(text, x: left, y: y, size: 8.5, gray: 0.35) }
                    y -= 4
                }
            }
            context?.endPDFPage()
        }

        mutating func lay(_ table: ReportDocument.Table) {
            guard !table.columns.isEmpty else { return }
            // The type shrinks a little before columns are squeezed; squeezed text is cut with an ellipsis.
            var size: CGFloat = 9
            var widths = columnWidths(table, size: size)
            while widths.reduce(0, +) > usable, size > 6.5 { size -= 0.5; widths = columnWidths(table, size: size) }
            let total = widths.reduce(0, +)
            if total > usable { widths = widths.map { $0 * usable / total } }
            else if total < usable * 0.55 { widths = widths.map { $0 * (usable * 0.55) / total } }      // a narrow table is not left cramped
            let rowHeight = size + 5
            let numeric = table.columns.indices.map { c -> Bool in
                let cells = table.rows.compactMap { c < $0.count && !$0[c].isEmpty ? $0[c] : nil }
                return !cells.isEmpty && Double(cells.filter(isNumber).count) >= Double(cells.count) * 0.7
            }
            let tableRight = left + widths.reduce(0, +)

            func header(_ layout: inout Layout) {
                layout.y -= rowHeight + 2
                var x = layout.left
                for (c, name) in table.columns.enumerated() {
                    layout.draw(name, x: numeric[c] ? x + widths[c] - 6 : x + 2, y: layout.y, size: size, bold: true, align: numeric[c] ? 1 : 0, maxWidth: widths[c] - 6)
                    x += widths[c]
                }
                layout.y -= 4
                layout.rule(layout.y, gray: 0.2, width: 0.8, to: tableRight)
            }

            y -= 8
            need(rowHeight * 3 + (table.heading == nil ? 0 : 18))
            if let heading = table.heading { y -= 13; draw(heading, x: left, y: y, size: 11, bold: true) }
            header(&self)
            for (i, row) in table.rows.enumerated() {
                if y - rowHeight < bottom { newPage(); header(&self) }
                y -= rowHeight
                let total = row.first.map { $0.lowercased().hasPrefix("total") } ?? false
                if total { rule(y + rowHeight - 2, gray: 0.5, to: tableRight) }
                else if i % 2 == 1, let context { context.setFillColor(CGColor(gray: 0.96, alpha: 1)); context.fill(CGRect(x: left, y: y - 3, width: tableRight - left, height: rowHeight)) }
                var x = left
                for c in table.columns.indices {
                    let text = c < row.count ? row[c] : ""
                    if !text.isEmpty { draw(text, x: numeric[c] ? x + widths[c] - 6 : x + 2, y: y, size: size, bold: total, align: numeric[c] ? 1 : 0, maxWidth: widths[c] - 6) }
                    x += widths[c]
                }
            }
            y -= 4
            rule(y, gray: 0.75, to: tableRight)
        }
    }
}
#endif
