import Foundation

/// The HTML page around rendered note content: theme palette, fonts, styles, and bundled scripts.
extension MarkdownRenderer {
    /// Which bundled scripts a rendered note needs.
    struct PageFeatures {
        var code = false
        var math = false
        var diagrams = false
    }

    static func palette(for theme: PreviewTheme) -> String {
        switch theme {
        case .system:
            ":root{color-scheme:light dark;--bg:light-dark(#fffefa,#202223);--fg:light-dark(#323b3b,#e0e6e3);"
                + "--muted:light-dark(#73827b,#9baaa3);--line:light-dark(#e8ece7,#3a4540);"
                + "--accent:light-dark(#37745a,#8bcab0);--code:light-dark(#f1f4ef,#2b342f)}"
        case .paper: ":root{--bg:#fffefa;--fg:#323b3b;--muted:#73827b;--line:#e8ece7;--accent:#37745a;--code:#f1f4ef}"
        case .sepia: ":root{--bg:#f5eddb;--fg:#534635;--muted:#8a785e;--line:#dfd1b9;--accent:#856037;--code:#ece0c7}"
        case .midnight: ":root{--bg:#202523;--fg:#e0e6e3;--muted:#9baaa3;--line:#3a4540;--accent:#8bcab0;--code:#2b342f}"
        case .contrast: ":root{--bg:#fff;--fg:#000;--muted:#333;--line:#000;--accent:#0645ad;--code:#eee}"
        }
    }

    /// The page around rendered content. Scripts, when enabled, load only from the app bundle (`mv-asset:`);
    /// the content itself never contains script, so nothing in a note can run code.
    static func shell(body: String, direction: String, palette: String, options: RenderOptions,
                      features: PageFeatures) -> String {
        let asset = "mv-asset://local/"
        let scriptPolicy = options.scripts ? " script-src \(asset);" : ""
        let fonts = fontFaces(asset: asset)
        let head = options.scripts ? scriptTags(asset: asset, theme: options.theme, features: features) : ""
        let styles = stylesheet(family: fontFamily(options.font), options: options)
        return """
        <!doctype html><html dir="\(direction)" data-theme="\(options.theme.rawValue)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';\
        \(scriptPolicy) style-src 'unsafe-inline' \(asset); font-src \(asset) data:; \
        img-src vault-asset: \(asset) data:\(options.remoteImages ? " https:" : ""); base-uri 'none'; form-action 'none'">
        \(head)<style>\(palette)\(fonts)
        \(styles)
        \(options.customCSS.replacingOccurrences(of: "</", with: "<\\/"))
        </style></head><body><article>\(body)</article></body></html>
        """
    }

    private static func fontFaces(asset: String) -> String {
        """
        @font-face{font-family:"Vazirmatn";src:url("\(asset)Vazirmatn.ttf") format("truetype");font-weight:100 900;\
        unicode-range:U+0600-06FF,U+0750-077F,U+08A0-08FF,U+FB50-FDFF,U+FE70-FEFF,U+200C-200F}
        @font-face{font-family:"Noto Naskh Arabic";src:url("\(asset)NotoNaskhArabic.ttf") format("truetype");font-weight:400 700;\
        unicode-range:U+0600-06FF,U+0750-077F,U+08A0-08FF,U+FB50-FDFF,U+FE70-FEFF,U+200C-200F}
        @font-face{font-family:"Noto Sans Hebrew";src:url("\(asset)NotoSansHebrew.ttf") format("truetype");font-weight:100 900;\
        unicode-range:U+0590-05FF,U+FB1D-FB4F}
        """
    }

    /// The bundled Arabic-script and Hebrew fonts come first: their `unicode-range` limits them to those scripts,
    /// so Latin text keeps the system font. Unlike the system Arabic font, they also give exported PDFs a correct
    /// text layer, so Persian and Arabic text can be searched and copied.
    private static func fontFamily(_ font: PreviewFont) -> String {
        switch font {
        case .system: "\"Vazirmatn\",\"Noto Sans Hebrew\",-apple-system,BlinkMacSystemFont,sans-serif"
        case .serif: "\"Noto Naskh Arabic\",\"Noto Sans Hebrew\",\"New York\",ui-serif,Georgia,serif"
        case .naskh: "\"Noto Naskh Arabic\",\"Noto Sans Hebrew\",-apple-system,BlinkMacSystemFont,sans-serif"
        case .rounded: "\"Vazirmatn\",\"Noto Sans Hebrew\",ui-rounded,-apple-system,sans-serif"
        }
    }

    private static func scriptTags(asset: String, theme: PreviewTheme, features: PageFeatures) -> String {
        var head = ""
        if features.code {
            switch theme {
            case .system:
                head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-light.css\" media=\"(prefers-color-scheme: light)\">"
                head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-dark.css\" media=\"(prefers-color-scheme: dark)\">"
            case .midnight: head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-dark.css\">"
            default: head += "<link rel=\"stylesheet\" href=\"\(asset)mv-hljs-light.css\">"
            }
            head += "<script src=\"\(asset)mv-highlight.min.js\" defer></script>"
        }
        if features.math {
            head += "<link rel=\"stylesheet\" href=\"\(asset)katex.min.css\"><script src=\"\(asset)katex.min.js\" defer></script>"
        }
        if features.diagrams { head += "<script src=\"\(asset)mermaid.min.js\" defer></script>" }
        head += "<script src=\"\(asset)mv-preview.js\" defer></script>"
        return head
    }

    /// Built-in styles; `family` is the CSS font stack for the chosen typeface.
    private static func stylesheet(family: String, options: RenderOptions) -> String {
        textStyles(family: family, options: options) + "\n" + componentStyles
    }

    /// Page, heading, paragraph, link, code, quote, and task styles.
    private static func textStyles(family: String, options: RenderOptions) -> String {
        """
        *{box-sizing:border-box}html{background:var(--bg);color:var(--fg)}
        body{font-family:\(family);font-size:\(options.fontSize)px;line-height:\(options.lineHeight);margin:0;padding:48px 52px 100px;\
        overflow-wrap:anywhere}
        article{max-width:\(options.contentWidth)px;margin:auto}h1,h2,h3,h4{line-height:1.35;letter-spacing:-.025em;font-weight:650;\
        margin:1.5em 0 .65em}h1{font-size:2.1em;margin-top:0}h2{font-size:1.45em;border-bottom:1px solid var(--line);padding-bottom:.4em}\
        h3{font-size:1.12em}
        :is(h1,h2,h3,h4,p,li,td,th):dir(rtl){letter-spacing:0;line-height:calc(\(options.lineHeight)em + .15em)}\
        :is(h1,h2,h3,h4):dir(rtl){line-height:1.6}
        p{margin:.8em 0 1.2em}a{color:var(--accent);text-underline-offset:3px}\
        a.note-link{text-decoration:none;border-bottom:1px solid color-mix(in srgb,var(--accent) 40%,transparent)}\
        a.tag{text-decoration:none;font-size:.88em;padding:.05em .4em;border-radius:5px;\
        background:color-mix(in srgb,var(--accent) 12%,transparent)}a.note-link.missing{color:var(--muted);border-bottom-style:dashed}
        code{font-family:"Vazirmatn",ui-monospace,Menlo,monospace;font-size:.84em;background:var(--code);\
        padding:.16em .35em;border-radius:4px;\
        unicode-bidi:isolate;display:inline-block}
        pre{background:var(--code);padding:18px 22px;overflow:auto;border-radius:0 0 8px 8px;margin-top:0;text-align:left;white-space:pre}\
        pre code{background:none;padding:0;display:block;line-height:1.65}pre code.hljs{background:none;padding:0}
        .code-label{font:11px ui-monospace,monospace;color:var(--muted);background:var(--code);border-bottom:1px solid var(--line);\
        padding:9px 22px;border-radius:8px 8px 0 0;margin-top:24px}
        blockquote{border-inline-start:3px solid var(--accent);background:var(--code);margin:24px 0;padding:2px 24px;color:var(--fg);\
        border-radius:0 6px 6px 0}li{padding-inline-start:5px}li p{display:inline}li.task{list-style:none;margin-inline-start:-22px}\
        li.task.done>p,li.task.done{color:var(--muted)}a.task-box{display:inline-block;width:15px;height:15px;\
        border:1.5px solid var(--muted);border-radius:4px;margin-inline-end:9px;vertical-align:-2px;text-decoration:none}\
        a.task-box:hover{border-color:var(--accent)}a.task-box.checked{background:var(--accent);border-color:var(--accent);\
        background-image:linear-gradient(45deg,transparent 45%,var(--bg) 45%,var(--bg) 55%,transparent 55%)}\
        @media print{a.task-box{border-color:#666}\
        *{-webkit-print-color-adjust:exact;print-color-adjust:exact}h1,h2,h3,h4,h5,h6{break-after:avoid}}ul,ol{padding-inline-start:26px}
        """
    }

    /// Table, rule, image, callout, math, diagram, copy-button, footnote, print, and accessibility styles.
    private static let componentStyles = """
    table{width:100%;border-collapse:collapse;font-size:.9em}\
    th,td{padding:11px 15px;border:1px solid var(--line);text-align:start;overflow-wrap:break-word;min-width:7em}\
    th{background:var(--code);font-weight:600}.table-scroll{overflow:auto;margin:24px 0}.align-start{text-align:start}\
    .align-center{text-align:center}.align-end{text-align:end}
    hr{border:0;border-top:1px solid var(--line);margin:32px 0}img{max-width:100%;border-radius:8px}\
    .asset-note{color:var(--muted);font-style:italic}
    .callout{--c:#3b82f6;border-inline-start:4px solid var(--c);background:color-mix(in srgb,var(--c) 9%,var(--bg));border-radius:8px;\
    padding:12px 20px;margin:24px 0}.callout-title{font-weight:650;color:var(--c);margin-bottom:4px}\
    .callout>p:last-child{margin-bottom:.4em}
    .callout-tip{--c:#16a34a}.callout-important{--c:#9333ea}.callout-warning{--c:#d97706}.callout-danger{--c:#dc2626}\
    .callout-example{--c:#7c3aed}.callout-quote{--c:var(--muted)}
    .math-display{display:block;text-align:center;margin:1.2em 0;overflow-x:auto;unicode-bidi:isolate}\
    .math-inline{unicode-bidi:isolate}\
    .math:not(.rendered){font-family:"Vazirmatn",ui-monospace,Menlo,monospace;font-size:.9em;color:var(--muted)}
    .mermaid{display:block;text-align:center;margin:24px 0;unicode-bidi:isolate}\
    .mermaid:not([data-processed]){white-space:pre;text-align:left;font:12px ui-monospace,monospace;background:var(--code);\
    padding:16px;border-radius:8px}
    .copy-link{text-decoration:none;color:var(--muted);font:11px -apple-system,sans-serif;opacity:0;transition:opacity .15s}\
    .code-label .copy-link{float:right;opacity:.75}.code-label .copy-link:hover,.copy-link:focus{opacity:1;color:var(--accent)}
    h1:hover .heading-copy,h2:hover .heading-copy,h3:hover .heading-copy,h4:hover .heading-copy{opacity:.7}\
    .heading-copy{margin-inline-start:.4em;font-size:.5em;vertical-align:middle}
    .table-scroll{position:relative}.table-copy{position:absolute;inset-inline-end:6px;top:4px}\
    .table-scroll:hover .table-copy{opacity:.8}@media print{.copy-link{display:none}}
    .footnotes{font-size:.88em;color:var(--muted);margin-top:48px}.footnotes ol{padding-inline-start:22px}\
    .footnote-ref a{text-decoration:none;font-size:.8em}.footnote-back{text-decoration:none}
    @media(max-width:500px){body{padding:28px 24px}}@media print{html,body{background:white}body{padding:0;color:black}\
    pre,.code-block,blockquote,tr,.callout,.mermaid{break-inside:avoid}}
    @media(prefers-contrast:more){:root{--muted:var(--fg);--line:var(--fg)}}\
    @media(prefers-reduced-motion:reduce){*{scroll-behavior:auto!important;animation:none!important;transition:none!important}}
    """
}
