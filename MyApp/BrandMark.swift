import SwiftUI

/// MarkVault's emblem: a sheet of notes on a green tile, with a highlighted heading line and a folded corner.
/// Drawn as vector shapes (matching the app icon) so it stays crisp at any size and in light or dark mode.
struct BrandEmblem: View {
    var size: CGFloat = 18

    var body: some View {
        let page = CGSize(width: size * 0.46, height: size * 0.6)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [BrandPalette.light, BrandPalette.deep], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: max(0.5, size / 40))
            NotePage(fold: page.width * 0.3)
                .fill(Color(red: 0.99, green: 0.98, blue: 0.95))
                .frame(width: page.width, height: page.height)
                .shadow(color: .black.opacity(0.25), radius: size / 30, y: size / 40)
            NoteFold(fold: page.width * 0.3)
                .fill(Color(red: 0.84, green: 0.88, blue: 0.85))
                .frame(width: page.width, height: page.height)
            NoteLines(size: page)
                .frame(width: page.width, height: page.height)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A page with its top-right corner folded down.
private struct NotePage: Shape {
    let fold: CGFloat
    func path(in rect: CGRect) -> Path {
        let radius = rect.width * 0.12
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + fold))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The folded-over corner flap.
private struct NoteFold: Shape {
    let fold: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX - fold, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.minY + fold * 0.85))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + fold),
                          control: CGPoint(x: rect.maxX - fold, y: rect.minY + fold))
        path.closeSubpath()
        return path
    }
}

/// Text lines on the page: a bold green heading, then lighter body lines of varied length.
private struct NoteLines: View {
    let size: CGSize
    var body: some View {
        let inset = size.width * 0.17, line = size.height * 0.07
        VStack(alignment: .leading, spacing: line * 1.25) {
            Capsule().fill(BrandPalette.deep).frame(width: size.width * 0.36, height: line * 1.35)
                .padding(.bottom, line * 0.4)
            ForEach([0.66, 0.58, 0.42], id: \.self) { fraction in
                Capsule().fill(BrandPalette.light.opacity(0.75)).frame(width: size.width * fraction, height: line)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, inset).padding(.top, size.height * 0.24)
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

/// The library header: a crest with the note emblem framed by flourishes above, the wordmark in the middle, and
/// the tagline over a downward-curling flourish below.
struct BrandCrest: View {
    var size: CGFloat = 22
    var tagline: LocalizedStringKey

    var body: some View {
        VStack(spacing: size * 0.28) {
            HStack(spacing: size * 0.22) {
                BrandFlourish(height: size * 0.62).scaleEffect(x: -1, y: 1)
                BrandEmblem(size: size * 1.05)
                BrandFlourish(height: size * 0.62)
            }
            BrandWordmark(size: size)
            Text(tagline)
                .font(.system(size: size * 0.36, weight: .medium))
                .textCase(.uppercase)
                .tracking(size * 0.075)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            HStack(spacing: size * 0.1) {
                BrandFlourish(height: size * 0.5).scaleEffect(x: -1, y: -1)
                Diamond().fill(BrandPalette.text.opacity(0.9)).frame(width: size * 0.2, height: size * 0.26)
                BrandFlourish(height: size * 0.5).scaleEffect(x: 1, y: -1)
            }
        }
        .environment(\.layoutDirection, .leftToRight)  // the ornament reads the same in every language
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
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
