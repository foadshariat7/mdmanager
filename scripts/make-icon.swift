// Renders MarkVault's app icon (all macOS sizes): a note page on a green tile, matching BrandEmblem in BrandMark.swift.
// Usage: swiftc -o /tmp/make-icon scripts/make-icon.swift && /tmp/make-icon mdmanager/Assets.xcassets/AppIcon.appiconset
import AppKit

/// Draws one icon at `size` pixels on Apple's macOS grid (824-pt tile inside a 1024-pt canvas).
func drawIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let cg = NSGraphicsContext.current?.cgContext else { fatalError("no context") }
    let scale = CGFloat(size) / 1024
    cg.scaleBy(x: scale, y: scale)
    // Flip to a top-left origin so the geometry reads like SwiftUI's.
    cg.translateBy(x: 0, y: 1024)
    cg.scaleBy(x: 1, y: -1)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    func gradient(_ colors: [CGColor]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)! }

    // Tile: MarkVault green, lighter at the top, with Apple's standard soft drop shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    cg.saveGState()
    // Shadow offsets ignore the flipped transform: negative height falls downward.
    cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.30))
    cg.addPath(tilePath); cg.setFillColor(color(0.22, 0.45, 0.34)); cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(tilePath); cg.clip()
    cg.drawLinearGradient(gradient([color(0.45, 0.69, 0.56), color(0.27, 0.51, 0.40), color(0.15, 0.34, 0.26)]),
                          start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    cg.drawRadialGradient(gradient([color(1, 1, 1, 0.16), color(1, 1, 1, 0)]),
                          startCenter: CGPoint(x: 420, y: 160), startRadius: 0,
                          endCenter: CGPoint(x: 420, y: 160), endRadius: 520, options: [])
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(tilePath); cg.setStrokeColor(color(1, 1, 1, 0.20)); cg.setLineWidth(6); cg.strokePath()
    cg.restoreGState()

    // Page: ivory sheet with a folded top-right corner.
    let page = CGRect(x: 512 - 190, y: 232, width: 380, height: 520)
    let fold: CGFloat = 116, radius: CGFloat = 40
    let pagePath = CGMutablePath()
    pagePath.move(to: CGPoint(x: page.minX + radius, y: page.minY))
    pagePath.addLine(to: CGPoint(x: page.maxX - fold, y: page.minY))
    pagePath.addLine(to: CGPoint(x: page.maxX, y: page.minY + fold))
    pagePath.addLine(to: CGPoint(x: page.maxX, y: page.maxY - radius))
    pagePath.addQuadCurve(to: CGPoint(x: page.maxX - radius, y: page.maxY), control: CGPoint(x: page.maxX, y: page.maxY))
    pagePath.addLine(to: CGPoint(x: page.minX + radius, y: page.maxY))
    pagePath.addQuadCurve(to: CGPoint(x: page.minX, y: page.maxY - radius), control: CGPoint(x: page.minX, y: page.maxY))
    pagePath.addLine(to: CGPoint(x: page.minX, y: page.minY + radius))
    pagePath.addQuadCurve(to: CGPoint(x: page.minX + radius, y: page.minY), control: CGPoint(x: page.minX, y: page.minY))
    pagePath.closeSubpath()
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0.03, 0.14, 0.09, 0.40))
    cg.addPath(pagePath); cg.setFillColor(color(0.99, 0.98, 0.95)); cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(pagePath); cg.clip()
    cg.drawLinearGradient(gradient([color(1, 1, 0.985), color(0.96, 0.95, 0.91)]),
                          start: CGPoint(x: 512, y: page.minY), end: CGPoint(x: 512, y: page.maxY), options: [])
    cg.restoreGState()
    // Folded flap, slightly shaded so it reads as paper turned over.
    let flap = CGMutablePath()
    flap.move(to: CGPoint(x: page.maxX - fold, y: page.minY))
    flap.addLine(to: CGPoint(x: page.maxX - fold, y: page.minY + fold - 18))
    flap.addQuadCurve(to: CGPoint(x: page.maxX, y: page.minY + fold), control: CGPoint(x: page.maxX - fold, y: page.minY + fold))
    flap.closeSubpath()
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: -4, height: 6), blur: 10, color: color(0, 0, 0, 0.16))
    cg.addPath(flap); cg.setFillColor(color(0.83, 0.88, 0.85)); cg.fillPath()
    cg.restoreGState()

    // Lines: a bold green heading, then lighter body lines of varied length.
    func pill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: CGColor) {
        cg.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
                          cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
        cg.setFillColor(fill); cg.fillPath()
    }
    let left = page.minX + 62
    pill(left, page.minY + 150, 128, 46, color(0.17, 0.38, 0.29))
    for (index, width) in [254.0, 222, 254, 156].enumerated() {
        pill(left, page.minY + 246 + CGFloat(index) * 66, CGFloat(width), 30, color(0.47, 0.66, 0.56, 0.85))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
for (points, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for scale in scales {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let data = drawIcon(size: points * scale).representation(using: .png, properties: [:])!
        try data.write(to: output.appendingPathComponent(name))
        print("wrote", name)
    }
}
