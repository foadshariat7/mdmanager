import Foundation
import Markdown
import ImageIO

/// Accumulates WordprocessingML for `DocxWriter`: the document body, hyperlink relationships, embedded media,
/// and numbered-list starts.
struct DocxBuilder {
    /// An embedded image: relationship id, file name under `word/media/`, and bytes.
    struct Media {
        let id: String
        let name: String
        let data: Data
    }

    /// An empty paragraph with a bottom border (a horizontal rule).
    private static let ruleParagraph = "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" "
        + "w:color=\"BBBBBB\"/></w:pBdr></w:pPr></w:p>"
    let direction: TextDirection
    let image: (String) -> Data?
    let extensions: MarkdownExtensions
    var body = ""
    var links: [(id: String, url: String)] = []
    var media: [Media] = []
    var drawingID = 1
    /// Start number of each numbered list; list n uses numbering instance n + 2 (1 is bullets).
    var orderedStarts: [Int] = []

    init(direction: TextDirection, image: @escaping (String) -> Data?, extensions: MarkdownExtensions) {
        self.direction = direction
        self.image = image
        self.extensions = extensions
    }

    /// Footnotes as a numbered "Notes" list after a rule.
    mutating func footnotes() {
        guard !extensions.referenced.isEmpty else { return }
        body += Self.ruleParagraph
        for (offset, id) in extensions.referenced.enumerated() {
            let text = extensions.footnotes.first { $0.id == id }?.text ?? ""
            let note = Document(parsing: text)
            var runs = run("\(offset + 1). ", Format(bold: true))
            for child in note.children { runs += inlines(child, Format()) }
            paragraph(style: "Footnote", runs: runs, text: text)
        }
    }

    mutating func block(_ node: any Markup, listLevel: Int, numbering: (id: Int, ordered: Bool)?) {
        switch node {
        case let heading as Markdown.Heading:
            paragraph(style: "Heading\(min(heading.level, 6))", runs: inlines(heading, Format()), text: heading.plainText)
        case let paragraph as Paragraph:
            self.paragraph(style: nil, runs: inlines(paragraph, Format()), text: paragraph.plainText,
                           numbering: numbering.map { ($0.id, listLevel) })
        case let code as CodeBlock:
            let content = code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code
            for line in content.components(separatedBy: "\n") {
                paragraph(style: "Code", runs: run(line, Format(code: true)), text: "", forceLTR: true)
            }
        case is BlockQuote:
            for child in node.children {
                if let inner = child as? Paragraph {
                    paragraph(style: "Quote", runs: inlines(inner, Format()), text: inner.plainText)
                } else { block(child, listLevel: listLevel, numbering: numbering) }
            }
        case let list as UnorderedList:
            items(Array(list.listItems), numberID: 1, level: listLevel)
        case let list as OrderedList:
            orderedStarts.append(Int(list.startIndex))
            items(Array(list.listItems), numberID: orderedStarts.count + 1, level: listLevel)
        case let table as Markdown.Table:
            self.table(table)
        case is ThematicBreak:
            body += Self.ruleParagraph
        case let html as HTMLBlock:
            paragraph(style: "Code", runs: run(html.rawHTML, Format(code: true)), text: "", forceLTR: true)
        default:
            for child in node.children { block(child, listLevel: listLevel, numbering: numbering) }
        }
    }

    mutating func items(_ items: [ListItem], numberID: Int, level: Int) {
        for item in items {
            var first = true
            for child in item.children {
                if child is UnorderedList || child is OrderedList {
                    block(child, listLevel: level + 1, numbering: nil)
                } else if let paragraph = child as? Paragraph {
                    var runs = inlines(paragraph, Format())
                    if first, let box = item.checkbox { runs = run(box == .checked ? "☑ " : "☐ ", Format()) + runs }
                    self.paragraph(style: "ListParagraph", runs: runs, text: paragraph.plainText,
                                   numbering: first ? (numberID, min(level, 8)) : nil, indentLevel: level)
                    first = false
                } else {
                    block(child, listLevel: level, numbering: nil)
                }
            }
        }
    }

    mutating func table(_ table: Markdown.Table) {
        let rtl = isRTL(table.head.cells.map { $0.plainText }.joined())
        body += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"5000\" w:type=\"pct\"/>"
        body += (rtl ? "<w:bidiVisual/>" : "") + "</w:tblPr>"
        let rows = [Array(table.head.cells)] + table.body.rows.map { Array($0.cells) }
        for (index, cells) in rows.enumerated() {
            body += "<w:tr>"
            for cell in cells {
                let format = Format(bold: index == 0)
                body += "<w:tc><w:tcPr><w:tcW w:w=\"0\" w:type=\"auto\"/></w:tcPr>"
                body += paragraphXML(style: nil, runs: inlines(cell, format), rtl: isRTL(cell.plainText), numbering: nil, indentLevel: 0)
                body += "</w:tc>"
            }
            body += "</w:tr>"
        }
        body += "</w:tbl><w:p/>"
    }

    // MARK: Paragraphs and runs

    struct Format {
        var bold = false, italic = false, strike = false, code = false
    }

    mutating func paragraph(style: String?, runs: String, text: String, numbering: (Int, Int)? = nil,
                            indentLevel: Int = 0, forceLTR: Bool = false) {
        body += paragraphXML(style: style, runs: runs, rtl: !forceLTR && isRTL(text), numbering: numbering, indentLevel: indentLevel)
    }

    func paragraphXML(style: String?, runs: String, rtl: Bool, numbering: (Int, Int)?, indentLevel: Int) -> String {
        var properties = style.map { "<w:pStyle w:val=\"\($0)\"/>" } ?? ""
        if let (id, level) = numbering {
            properties += "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(id)\"/></w:numPr>"
        } else if indentLevel > 0 {
            properties += "<w:ind w:start=\"\(720 * (indentLevel + 1))\"/>"
        }
        if rtl { properties += "<w:bidi/>" }
        return "<w:p><w:pPr>\(properties)</w:pPr>\(runs)</w:p>"
    }

    /// Paragraph direction: the document setting, or (for Automatic) the first strong character.
    func isRTL(_ text: String) -> Bool {
        switch direction {
        case .rtl: return true
        case .ltr: return false
        case .auto:
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                return (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value)
            }
            return false
        }
    }

    mutating func inlines(_ node: any Markup, _ format: Format) -> String {
        node.children.map { inline($0, format) }.joined()
    }

    mutating func inline(_ node: any Markup, _ format: Format) -> String {
        var format = format
        switch node {
        case let text as Markdown.Text: return textRuns(EmojiShortcodes.replace(in: text.string), format)
        case is SoftBreak: return run(" ", format)
        case is LineBreak: return "<w:r><w:br/></w:r>"
        case is Strong: format.bold = true; return inlines(node, format)
        case is Emphasis: format.italic = true; return inlines(node, format)
        case is Strikethrough: format.strike = true; return inlines(node, format)
        case let code as InlineCode: format.code = true; return run(code.code, format)
        case let link as Markdown.Link:
            guard let destination = link.destination, let url = URL(string: destination),
                  ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return inlines(node, format) }
            let id = "rLink\(links.count + 1)"
            links.append((id, destination))
            return "<w:hyperlink r:id=\"\(id)\">" + inlines(node, format).replacingOccurrences(
                of: "<w:rPr>", with: "<w:rPr><w:rStyle w:val=\"Hyperlink\"/>") + "</w:hyperlink>"
        case let picture as Markdown.Image:
            guard let source = picture.source, let data = image(source), let size = pixelSize(data) else {
                return run(picture.plainText, format)
            }
            return drawing(data: data, source: source, size: size, alt: picture.plainText)
        default: return inlines(node, format)
        }
    }

    /// Text with math, footnote, and callout placeholders turned into their own runs.
    func textRuns(_ text: String, _ format: Format) -> String {
        let markers: Set<Character> = [MarkdownExtensions.mathOpen, MarkdownExtensions.noteOpen, MarkdownExtensions.calloutOpen]
        guard text.contains(where: { markers.contains($0) }) else { return run(text, format) }
        var output = ""
        var buffer = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let close: Character? = character == MarkdownExtensions.mathOpen ? MarkdownExtensions.mathClose
                : character == MarkdownExtensions.noteOpen ? MarkdownExtensions.noteClose
                : character == MarkdownExtensions.calloutOpen ? MarkdownExtensions.calloutClose : nil
            if let close, let end = text[index...].firstIndex(of: close),
               let number = Int(text[text.index(after: index)..<end]) {
                output += run(buffer, format)
                buffer = ""
                switch character {
                case MarkdownExtensions.mathOpen where extensions.math.indices.contains(number):
                    output += run(extensions.math[number].tex, Format(italic: true, code: true))
                case MarkdownExtensions.noteOpen:
                    output += "<w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:t>\(number)</w:t></w:r>"
                case MarkdownExtensions.calloutOpen where extensions.callouts.indices.contains(number):
                    let callout = extensions.callouts[number]
                    let title = callout.title.isEmpty ? callout.kind.prefix(1).uppercased() + callout.kind.dropFirst() : callout.title
                    output += run(title, Format(bold: true)) + "<w:r><w:br/></w:r>"
                default: break
                }
                index = text.index(after: end)
            } else {
                buffer.append(character)
                index = text.index(after: index)
            }
        }
        return output + run(buffer, format)
    }

    func run(_ text: String, _ format: Format) -> String {
        guard !text.isEmpty else { return "" }
        var properties = ""
        if format.code {
            properties += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\" w:cs=\"Menlo\"/>"
                + "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F1F4EF\"/>"
        }
        if format.bold { properties += "<w:b/><w:bCs/>" }
        if format.italic { properties += "<w:i/><w:iCs/>" }
        if format.strike { properties += "<w:strike/>" }
        if isRTL(text) && !format.code { properties += "<w:rtl/>" }
        return "<w:r><w:rPr>\(properties)</w:rPr><w:t xml:space=\"preserve\">\(escape(text))</w:t></w:r>"
    }
}

// MARK: Images and package parts

extension DocxBuilder {
    mutating func drawing(data: Data, source: String, size: (Int, Int), alt: String) -> String {
        let ext = (source as NSString).pathExtension.lowercased()
        let safeExt = ["png", "jpg", "jpeg", "gif"].contains(ext) ? ext : "png"
        let id = "rImg\(media.count + 1)"
        let name = "image\(media.count + 1).\(safeExt)"
        media.append(Media(id: id, name: name, data: data))
        // Fit within 6 inches (EMU: 914400 per inch), keep aspect ratio; 96 dpi pixels.
        let widthEMU = min(Double(size.0) * 9525, 6 * 914_400)
        let heightEMU = widthEMU * Double(size.1) / Double(max(1, size.0))
        let w = Int(widthEMU), h = Int(heightEMU)
        drawingID += 1
        return """
        <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(w)" cy="\(h)"/>\
        <wp:docPr id="\(drawingID)" name="Picture \(drawingID)" descr="\(escape(alt))"/>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
        <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:nvPicPr><pic:cNvPr id="\(drawingID)" name="\(name)"/><pic:cNvPicPr/></pic:nvPicPr>\
        <pic:blipFill><a:blip r:embed="\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
        <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(w)" cy="\(h)"/></a:xfrm>\
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
        </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
        """
    }

    func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    func documentXML() -> String {
        let sectionRTL = direction == .rtl ? "<w:bidi/>" : ""
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)\
        <w:sectPr>\(sectionRTL)<w:pgSz w:w="11906" w:h="16838"/>\
        <w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="708" w:footer="708" w:gutter="0"/>\
        </w:sectPr></w:body></w:document>
        """
    }

    private static let relationshipType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

    func relationshipsXML() -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        <Relationship Id="rNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" \
        Target="numbering.xml"/>
        """
        for link in links {
            xml += "<Relationship Id=\"\(link.id)\" Type=\"\(Self.relationshipType)hyperlink\" "
                + "Target=\"\(escape(link.url))\" TargetMode=\"External\"/>"
        }
        for item in media {
            xml += "<Relationship Id=\"\(item.id)\" Type=\"\(Self.relationshipType)image\" Target=\"media/\(item.name)\"/>"
        }
        return xml + "</Relationships>"
    }

    private func escape(_ text: String) -> String { DocxWriter.escape(text) }
}
