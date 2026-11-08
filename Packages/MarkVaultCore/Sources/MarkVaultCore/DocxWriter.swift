import Foundation
import Markdown
import ImageIO

/// Writes a ZIP archive with stored (uncompressed) entries — enough for .docx packages.
public struct ZipWriter {
    private var data = Data()
    private var central = Data()
    private var count: UInt16 = 0

    /// Creates an empty archive.
    public init() {}

    /// Appends an uncompressed entry at `path`, with a UTF-8 file name and CRC-32 checksum.
    public mutating func add(_ path: String, _ content: Data) {
        let name = Data(path.utf8)
        let crc = CRC32.checksum(content)
        let offset = UInt32(data.count)
        // Local file header.
        data.append(le32(0x04034B50)); data.append(le16(20)); data.append(le16(0x0800)) // UTF-8 names
        data.append(le16(0)); data.append(le16(0)); data.append(le16(0x21))              // stored; 1980-01-01
        data.append(le32(crc)); data.append(le32(UInt32(content.count))); data.append(le32(UInt32(content.count)))
        data.append(le16(UInt16(name.count))); data.append(le16(0))
        data.append(name); data.append(content)
        // Central directory entry.
        central.append(le32(0x02014B50)); central.append(le16(20)); central.append(le16(20)); central.append(le16(0x0800))
        central.append(le16(0)); central.append(le16(0)); central.append(le16(0x21))
        central.append(le32(crc)); central.append(le32(UInt32(content.count))); central.append(le32(UInt32(content.count)))
        central.append(le16(UInt16(name.count))); central.append(le16(0)); central.append(le16(0))
        central.append(le16(0)); central.append(le16(0)); central.append(le32(0)); central.append(le32(offset))
        central.append(name)
        count += 1
    }

    /// The complete archive bytes (entries, central directory, end record); the writer is not modified.
    public func finish() -> Data {
        var output = data
        let start = UInt32(output.count)
        output.append(central)
        output.append(le32(0x06054B50)); output.append(le16(0)); output.append(le16(0))
        output.append(le16(count)); output.append(le16(count))
        output.append(le32(UInt32(central.count))); output.append(le32(start)); output.append(le16(0))
        return output
    }

    private func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

/// Builds a Word (.docx) document from Markdown: headings, paragraphs with bold/italic/strike/code, links,
/// lists (with nesting and task boxes), quotes, code blocks, tables, images, and right-to-left paragraphs.
public enum DocxWriter {
    /// - Parameter image: returns image bytes for a relative image path (nil to skip the image).
    public static func document(from source: String, direction: TextDirection,
                                image: @escaping (String) -> Data? = { _ in nil }) -> Data {
        LargeStack.run { build(NestingGuard.limit(source), direction: direction, image: image) }
    }

    private static func build(_ source: String, direction: TextDirection, image: @escaping (String) -> Data?) -> Data {
        let extensions = MarkdownExtensions(FrontMatter(source).body)
        var builder = Builder(direction: direction, image: image, extensions: extensions)
        let document = Document(parsing: extensions.text)
        for block in document.children { builder.block(block, listLevel: 0, numbering: nil) }
        builder.footnotes()
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data(contentTypes(images: builder.media.map { $0.name }).utf8))
        zip.add("_rels/.rels", Data(rootRelationships.utf8))
        zip.add("word/document.xml", Data(builder.documentXML().utf8))
        zip.add("word/styles.xml", Data(styles.utf8))
        zip.add("word/numbering.xml", Data(numbering(orderedStarts: builder.orderedStarts).utf8))
        zip.add("word/_rels/document.xml.rels", Data(builder.relationshipsXML().utf8))
        for media in builder.media { zip.add("word/media/" + media.name, media.data) }
        return zip.finish()
    }

    // MARK: Builder

    private struct Builder {
        let direction: TextDirection
        let image: (String) -> Data?
        let extensions: MarkdownExtensions
        var body = ""
        var links: [(id: String, url: String)] = []
        var media: [(id: String, name: String, data: Data)] = []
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
            body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"BBBBBB\"/></w:pBdr></w:pPr></w:p>"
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
                body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"BBBBBB\"/></w:pBdr></w:pPr></w:p>"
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
            if let (id, level) = numbering { properties += "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(id)\"/></w:numPr>" }
            else if indentLevel > 0 { properties += "<w:ind w:start=\"\(720 * (indentLevel + 1))\"/>" }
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
            if format.code { properties += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\" w:cs=\"Menlo\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F1F4EF\"/>" }
            if format.bold { properties += "<w:b/><w:bCs/>" }
            if format.italic { properties += "<w:i/><w:iCs/>" }
            if format.strike { properties += "<w:strike/>" }
            if isRTL(text) && !format.code { properties += "<w:rtl/>" }
            return "<w:r><w:rPr>\(properties)</w:rPr><w:t xml:space=\"preserve\">\(escape(text))</w:t></w:r>"
        }

        mutating func drawing(data: Data, source: String, size: (Int, Int), alt: String) -> String {
            let ext = (source as NSString).pathExtension.lowercased()
            let safeExt = ["png", "jpg", "jpeg", "gif"].contains(ext) ? ext : "png"
            let id = "rImg\(media.count + 1)"
            let name = "image\(media.count + 1).\(safeExt)"
            media.append((id, name, data))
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
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(w)" cy="\(h)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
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
            <w:sectPr>\(sectionRTL)<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>
            """
        }

        func relationshipsXML() -> String {
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
            <Relationship Id="rNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>
            """
            for link in links {
                xml += "<Relationship Id=\"\(link.id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"\(escape(link.url))\" TargetMode=\"External\"/>"
            }
            for item in media {
                xml += "<Relationship Id=\"\(item.id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/\(item.name)\"/>"
            }
            return xml + "</Relationships>"
        }
    }

    static func escape(_ text: String) -> String {
        // Drop characters XML 1.0 forbids (control characters other than tab, newline, carriage return).
        let allowed = text.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Package parts

    private static func contentTypes(images: [String]) -> String {
        var defaults = "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        for ext in Set(images.map { ($0 as NSString).pathExtension }) {
            defaults += "<Default Extension=\"\(ext)\" ContentType=\"image/\(ext == "jpg" ? "jpeg" : ext)\"/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\(defaults)\
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
        <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
        <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
        """
    }

    private static let rootRelationships = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rDoc" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
    """

    /// Fonts: Latin text uses Calibri/Cambria; Arabic-script and Hebrew text (complex script) uses Vazirmatn
    /// when installed, with Word's own fallback otherwise.
    private static let styles: String = {
        func heading(_ level: Int, _ size: Int) -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"80\"/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr><w:rPr><w:b/><w:bCs/><w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/><w:color w:val=\"2E4B3D\"/></w:rPr></w:style>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
        <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Vazirmatn" w:eastAsia="Calibri"/>\
        <w:sz w:val="22"/><w:szCs w:val="24"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>\
        \(heading(1, 36))\(heading(2, 30))\(heading(3, 26))\(heading(4, 24))\(heading(5, 22))\(heading(6, 22))\
        <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr><w:start w:val="single" w:sz="18" w:space="8" w:color="37745A"/></w:pBdr><w:ind w:start="360"/></w:pPr><w:rPr><w:i/><w:iCs/><w:color w:val="555555"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/><w:shd w:val="clear" w:color="auto" w:fill="F1F4EF"/><w:bidi w:val="0"/></w:pPr><w:rPr><w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:cs="Menlo"/><w:sz w:val="18"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Footnote"><w:name w:val="Footnote"/><w:basedOn w:val="Normal"/><w:rPr><w:sz w:val="18"/><w:szCs w:val="20"/><w:color w:val="555555"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="40"/></w:pPr></w:style>\
        <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="1F6FEB"/><w:u w:val="single"/></w:rPr></w:style>\
        <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders>\
        <w:top w:val="single" w:sz="4" w:color="CCCCCC"/><w:start w:val="single" w:sz="4" w:color="CCCCCC"/><w:bottom w:val="single" w:sz="4" w:color="CCCCCC"/>\
        <w:end w:val="single" w:sz="4" w:color="CCCCCC"/><w:insideH w:val="single" w:sz="4" w:color="CCCCCC"/><w:insideV w:val="single" w:sz="4" w:color="CCCCCC"/>\
        </w:tblBorders><w:tblCellMar><w:top w:w="60" w:type="dxa"/><w:start w:w="100" w:type="dxa"/><w:bottom w:w="60" w:type="dxa"/><w:end w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>\
        </w:styles>
        """
    }()

    private static func numbering(orderedStarts: [Int]) -> String {
        func levels(ordered: Bool) -> String {
            (0..<9).map { level in
                let format = ordered ? ["decimal", "lowerLetter", "lowerRoman"][level % 3] : "bullet"
                let text = ordered ? "%\(level + 1)." : ["•", "◦", "▪"][level % 3]
                return "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(text)\"/><w:lvlJc w:val=\"start\"/><w:pPr><w:ind w:start=\"\(720 * (level + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>"
            }.joined()
        }
        let instances = orderedStarts.enumerated().map { index, start in
            "<w:num w:numId=\"\(index + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"\(start)\"/></w:lvlOverride></w:num>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
        <w:abstractNum w:abstractNumId="0">\(levels(ordered: false))</w:abstractNum>\
        <w:abstractNum w:abstractNumId="1">\(levels(ordered: true))</w:abstractNum>\
        <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>\(instances)</w:numbering>
        """
    }
}
