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
