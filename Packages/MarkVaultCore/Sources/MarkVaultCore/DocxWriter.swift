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
        var builder = DocxBuilder(direction: direction, image: image, extensions: extensions)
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

    static func escape(_ text: String) -> String {
        // Drop characters XML 1.0 forbids (control characters other than tab, newline, carriage return).
        let allowed = text.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Package parts

    private static func contentTypes(images: [String]) -> String {
        var defaults = "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        for ext in Set(images.map { ($0 as NSString).pathExtension }) {
            defaults += "<Default Extension=\"\(ext)\" ContentType=\"image/\(ext == "jpg" ? "jpeg" : ext)\"/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\(defaults)\
        <Override PartName="/word/document.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
        <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
        <Override PartName="/word/numbering.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
        """
    }

    private static let rootRelationships = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rDoc" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
    Target="word/document.xml"/></Relationships>
    """

    /// Fonts: Latin text uses Calibri/Cambria; Arabic-script and Hebrew text (complex script) uses Vazirmatn
    /// when installed, with Word's own fallback otherwise.
    private static let styles: String = {
        func heading(_ level: Int, _ size: Int) -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/>"
                + "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/>"
                + "<w:spacing w:before=\"240\" w:after=\"80\"/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr>"
                + "<w:rPr><w:b/><w:bCs/><w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/><w:color w:val=\"2E4B3D\"/></w:rPr></w:style>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
        <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Vazirmatn" w:eastAsia="Calibri"/>\
        <w:sz w:val="22"/><w:szCs w:val="24"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>\
        <w:spacing w:after="120" w:line="300" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>\
        \(heading(1, 36))\(heading(2, 30))\(heading(3, 26))\(heading(4, 24))\(heading(5, 22))\(heading(6, 22))\
        <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr>\
        <w:start w:val="single" w:sz="18" w:space="8" w:color="37745A"/></w:pBdr><w:ind w:start="360"/></w:pPr><w:rPr><w:i/><w:iCs/>\
        <w:color w:val="555555"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:pPr>\
        <w:spacing w:after="0" w:line="240" w:lineRule="auto"/><w:shd w:val="clear" w:color="auto" w:fill="F1F4EF"/><w:bidi w:val="0"/>\
        </w:pPr><w:rPr><w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:cs="Menlo"/><w:sz w:val="18"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="Footnote"><w:name w:val="Footnote"/><w:basedOn w:val="Normal"/><w:rPr><w:sz w:val="18"/>\
        <w:szCs w:val="20"/><w:color w:val="555555"/></w:rPr></w:style>\
        <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr>\
        <w:spacing w:after="40"/></w:pPr></w:style>\
        <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="1F6FEB"/><w:u w:val="single"/>\
        </w:rPr></w:style>\
        <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders>\
        <w:top w:val="single" w:sz="4" w:color="CCCCCC"/><w:start w:val="single" w:sz="4" w:color="CCCCCC"/>\
        <w:bottom w:val="single" w:sz="4" w:color="CCCCCC"/>\
        <w:end w:val="single" w:sz="4" w:color="CCCCCC"/><w:insideH w:val="single" w:sz="4" w:color="CCCCCC"/>\
        <w:insideV w:val="single" w:sz="4" w:color="CCCCCC"/>\
        </w:tblBorders><w:tblCellMar><w:top w:w="60" w:type="dxa"/><w:start w:w="100" w:type="dxa"/><w:bottom w:w="60" w:type="dxa"/>\
        <w:end w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>\
        </w:styles>
        """
    }()

    private static func numbering(orderedStarts: [Int]) -> String {
        func levels(ordered: Bool) -> String {
            (0..<9).map { level in
                let format = ordered ? ["decimal", "lowerLetter", "lowerRoman"][level % 3] : "bullet"
                let text = ordered ? "%\(level + 1)." : ["•", "◦", "▪"][level % 3]
                return "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(text)\"/>"
                    + "<w:lvlJc w:val=\"start\"/><w:pPr><w:ind w:start=\"\(720 * (level + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>"
            }.joined()
        }
        let instances = orderedStarts.enumerated().map { index, start in
            "<w:num w:numId=\"\(index + 2)\"><w:abstractNumId w:val=\"1\"/>"
                + "<w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"\(start)\"/></w:lvlOverride></w:num>"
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
