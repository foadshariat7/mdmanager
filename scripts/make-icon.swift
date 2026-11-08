// Renders MarkVault's app icon (all macOS sizes) from vector paths that match the in-app emblem (BrandMark.swift).
// Usage: swiftc -o /tmp/make-icon scripts/make-icon.swift && /tmp/make-icon MyApp/Assets.xcassets/AppIcon.appiconset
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

    // Tile: warm paper, with Apple's standard soft drop shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    cg.saveGState()
    // Shadow offsets ignore the flipped transform: negative height falls downward.
    cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.30))
    cg.addPath(tilePath); cg.setFillColor(color(0.97, 0.95, 0.90)); cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(tilePath); cg.clip()
    cg.drawLinearGradient(gradient([color(0.995, 0.985, 0.955), color(0.925, 0.900, 0.840)]),
                          start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    cg.restoreGState()

    // Door geometry (same proportions as the in-app emblem: width = 0.8 × height).
    let door = CGRect(x: 512 - 232, y: 214, width: 464, height: 580)
    func doorPath(_ rect: CGRect) -> CGMutablePath {
        let path = CGMutablePath()
        let radius = rect.width / 2, corner = rect.width * 0.16
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + radius), radius: radius,
                    startAngle: .pi, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - corner, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - corner), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
    func keyholePath(_ rect: CGRect) -> CGMutablePath {
        let path = CGMutablePath()
        let holeRadius = rect.width * 0.15
        let center = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.46)
        let tip = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.80)
        let spread = 38.0
        var points: [CGPoint] = []
        for step in 0...96 {
            let radians = ((90 - spread) - Double(step) * (360 - 2 * spread) / 96) * .pi / 180
            points.append(CGPoint(x: center.x + holeRadius * cos(radians), y: center.y + holeRadius * sin(radians)))
        }
        points.append(tip)
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    // Door: green gradient with a grounded shadow on the paper.
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: color(0.10, 0.25, 0.18, 0.35))
    cg.addPath(doorPath(door)); cg.setFillColor(color(0.20, 0.42, 0.32)); cg.fillPath()
    cg.restoreGState()
    cg.saveGState()
    cg.addPath(doorPath(door)); cg.clip()
    cg.drawLinearGradient(gradient([color(0.45, 0.69, 0.56), color(0.25, 0.49, 0.38), color(0.14, 0.33, 0.25)]),
                          start: CGPoint(x: 512, y: door.minY), end: CGPoint(x: 512, y: door.maxY), options: [])
    // Soft sheen across the top of the arch.
    cg.drawRadialGradient(gradient([color(1, 1, 1, 0.22), color(1, 1, 1, 0)]),
                          startCenter: CGPoint(x: 470, y: door.minY + 70), startRadius: 0,
                          endCenter: CGPoint(x: 470, y: door.minY + 70), endRadius: 260, options: [])
    cg.restoreGState()

    // Inner frame: a fine inset line, like the edge of a heavy door.
    let inset = door.insetBy(dx: 30, dy: 30)
    cg.saveGState()
    cg.addPath(doorPath(CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: inset.height + 30 - 8)))
    cg.setStrokeColor(color(1, 1, 1, 0.20)); cg.setLineWidth(5); cg.strokePath()
    cg.restoreGState()
    // Outer edge highlight.
    cg.saveGState()
    cg.addPath(doorPath(door)); cg.setStrokeColor(color(1, 1, 1, 0.28)); cg.setLineWidth(3); cg.strokePath()
    cg.restoreGState()

    // Keyhole: deep green opening, darker at the top, with a faint glow rising from inside.
    let hole = keyholePath(door)
    cg.saveGState()
    cg.addPath(hole); cg.clip()
    cg.drawLinearGradient(gradient([color(0.04, 0.12, 0.09), color(0.08, 0.22, 0.16)]),
                          start: CGPoint(x: 512, y: door.minY + door.height * 0.36),
                          end: CGPoint(x: 512, y: door.minY + door.height * 0.80),
                          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    cg.drawRadialGradient(gradient([color(0.55, 0.85, 0.68, 0.35), color(0.55, 0.85, 0.68, 0)]),
                          startCenter: CGPoint(x: 512, y: door.minY + door.height * 0.70), startRadius: 0,
                          endCenter: CGPoint(x: 512, y: door.minY + door.height * 0.70), endRadius: 120, options: [])
    cg.restoreGState()
    // Lit lower lip of the keyhole, so it reads as cut into the door.
    cg.saveGState()
    cg.addPath(hole); cg.setStrokeColor(color(1, 1, 1, 0.16)); cg.setLineWidth(4); cg.strokePath()
    cg.restoreGState()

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
