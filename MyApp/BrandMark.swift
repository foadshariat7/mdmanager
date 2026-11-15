import SwiftUI

/// MarkVault's emblem: an arched vault door with a keyhole cut through it. The keyhole's tapered stem doubles as
/// Markdown's ↓ arrow. Drawn as vector paths so it stays crisp at any size and in light or dark mode.
struct BrandEmblem: View {
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            VaultDoor()
                .fill(
                    LinearGradient(colors: [BrandPalette.light, BrandPalette.deep], startPoint: .top, endPoint: .bottom),
                    style: FillStyle(eoFill: true)
                )
            VaultDoor()
                .stroke(.white.opacity(0.22), lineWidth: max(0.5, size / 36))
                .blendMode(.plusLighter)
        }
        .frame(width: size * 0.8, height: size)
        .shadow(color: BrandPalette.deep.opacity(0.35), radius: size / 14, y: size / 28)
        .accessibilityHidden(true)
    }
}

/// The emblem's outline: a round-topped door with an even-odd keyhole (circle plus tapered stem).
private struct VaultDoor: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = rect.width, height = rect.height
        let radius = width / 2
        // Door: straight sides, semicircular top, softly rounded base corners.
        let corner = width * 0.16
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - corner, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - corner), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        // Keyhole: one outline, a circle flowing into a stem that narrows to a point, like a down arrow.
        let holeRadius = width * 0.15
        let center = CGPoint(x: rect.midX, y: rect.minY + height * 0.46)
        let tip = CGPoint(x: rect.midX, y: rect.minY + height * 0.80)
        let spread = 38.0  // degrees either side of straight down where the stem leaves the circle
        var keyhole: [CGPoint] = []
        for step in 0...48 {
            let degrees = (90 - spread) - Double(step) * (360 - 2 * spread) / 48
            let radians = degrees * .pi / 180
            keyhole.append(CGPoint(x: center.x + holeRadius * cos(radians), y: center.y + holeRadius * sin(radians)))
        }
        keyhole.append(tip)
        path.addLines(keyhole)
        path.closeSubpath()
        return path
    }
}

/// "Mark" upright, "Vault" in italic: a serif wordmark that reads like a book title.
struct BrandWordmark: View {
    var size: CGFloat = 14

    var body: some View {
        (Text(verbatim: "Mark")
            .font(.system(size: size, weight: .semibold, design: .serif))
            .foregroundStyle(.primary)
         + Text(verbatim: "Vault")
            .font(.system(size: size, weight: .regular, design: .serif).italic())
            .foregroundStyle(BrandPalette.text))
            .tracking(size * 0.01)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: "MarkVault"))
    }
}

/// Emblem and wordmark together, for the window toolbar and the library header.
struct BrandLockup: View {
    var size: CGFloat = 14
    var tagline: LocalizedStringKey?

    var body: some View {
        HStack(spacing: size * 0.5) {
            BrandEmblem(size: size * (tagline == nil ? 1.25 : 2.0))
            VStack(alignment: .leading, spacing: size * 0.12) {
                BrandWordmark(size: size)
                if let tagline {
                    Text(tagline)
                        .font(.system(size: size * 0.52, weight: .medium))
                        .textCase(.uppercase)
                        .tracking(size * 0.09)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Brand greens, tuned to stay legible on both light and dark backgrounds.
enum BrandPalette {
    static let light = Color(red: 0.42, green: 0.66, blue: 0.53)
    static let deep = Color(red: 0.16, green: 0.36, blue: 0.27)
    /// The italic "Vault": deeper green in light mode, softer green in dark mode.
    static let text = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.55, green: 0.78, blue: 0.64, alpha: 1)
            : NSColor(red: 0.20, green: 0.42, blue: 0.32, alpha: 1)
    })
}

/// A calligraphic flourish for one side of the title: a small diamond by the name, a line that sweeps outward
/// with a leaf on it, and a curl at the far end. Drawn for the right-hand side; mirror it for the left.
struct BrandFlourish: View {
    var height: CGFloat = 12

    var body: some View {
        let width = height * 5.2
        ZStack {
            FlourishSwash().stroke(BrandPalette.text.opacity(0.85),
                                   style: StrokeStyle(lineWidth: max(0.75, height / 14), lineCap: .round, lineJoin: .round))
            FlourishOrnaments().fill(BrandPalette.text.opacity(0.9))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// The stroked part: a gentle S-curve from the name outward that winds into an open spiral.
private struct FlourishSwash: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, midY = rect.midY
        var path = Path()
        let end = CGPoint(x: rect.minX + w * 0.78, y: midY + h * 0.06)
        path.move(to: CGPoint(x: rect.minX + w * 0.15, y: midY))
        path.addCurve(to: end,
                      control1: CGPoint(x: rect.minX + w * 0.36, y: midY - h * 0.36),
                      control2: CGPoint(x: rect.minX + w * 0.56, y: midY + h * 0.40))
        // Open spiral: continue rightward from the bottom of a circle, then wind up, back, and in.
        let startRadius = h * 0.36
        let center = CGPoint(x: end.x, y: end.y - startRadius)
        let steps = 40
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            let angle = Double.pi / 2 - t * Double.pi * 1.55
            let radius = startRadius * (1 - 0.62 * t)
            path.addLine(to: CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle)))
        }
        return path
    }
}

/// The filled parts: a diamond next to the name and two leaves on the curve, one above and one below.
private struct FlourishOrnaments: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, midY = rect.midY
        var path = Path()
        // Diamond.
        let dx = rect.minX + w * 0.065, half = h * 0.19
        path.move(to: CGPoint(x: dx - half, y: midY))
        path.addLine(to: CGPoint(x: dx, y: midY - half * 1.15))
        path.addLine(to: CGPoint(x: dx + half, y: midY))
        path.addLine(to: CGPoint(x: dx, y: midY + half * 1.15))
        path.closeSubpath()
        func leaf(from base: CGPoint, to tip: CGPoint, bulge: CGFloat) {
            let mid = CGPoint(x: (base.x + tip.x) / 2, y: (base.y + tip.y) / 2)
            let dx = tip.x - base.x, dy = tip.y - base.y
            let length = max(0.001, (dx * dx + dy * dy).squareRoot())
            let normal = CGPoint(x: -dy / length * bulge, y: dx / length * bulge)
            path.move(to: base)
            path.addQuadCurve(to: tip, control: CGPoint(x: mid.x + normal.x, y: mid.y + normal.y))
            path.addQuadCurve(to: base, control: CGPoint(x: mid.x - normal.x, y: mid.y - normal.y))
        }
        leaf(from: CGPoint(x: rect.minX + w * 0.33, y: midY - h * 0.15),
             to: CGPoint(x: rect.minX + w * 0.43, y: midY - h * 0.50), bulge: h * 0.15)
        leaf(from: CGPoint(x: rect.minX + w * 0.57, y: midY + h * 0.14),
             to: CGPoint(x: rect.minX + w * 0.65, y: midY + h * 0.44), bulge: h * 0.12)
        return path
    }
}

/// The window title: MarkVault between two mirrored flourishes.
struct BrandTitle: View {
    var size: CGFloat = 14

    var body: some View {
        HStack(spacing: size * 0.45) {
            BrandFlourish(height: size * 0.95).scaleEffect(x: -1, y: 1)
            BrandWordmark(size: size)
            BrandFlourish(height: size * 0.95)
        }
        .environment(\.layoutDirection, .leftToRight)  // the ornament reads the same in every language
        .accessibilityElement(children: .combine)
    }
}
