import SwiftUI
import ZQCore

extension Color {
    static let brand = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.30, green: 0.53, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.07, green: 0.29, blue: 0.99, alpha: 1)
    })
    static let paper = Color(nsColor: .textBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
}

struct Brand: View {
    private static let mark = Bundle.main.url(forResource: "ZQMark", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        HStack(spacing: 8) {
            if let mark = Self.mark {
                Image(nsImage: mark).renderingMode(.original).resizable()
                    .frame(width: 26, height: 26).accessibilityHidden(true)
            }
            Text("ZQStudio").font(.system(size: 19, weight: .bold, design: .rounded))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ZQStudio")
    }
}

/// Draw the flowing thread motif from the ImageGen boards at any display scale.
/// Curves are generated once per palette, independently of playback updates.
struct VoiceOrb: View, Equatable {
    let index: Int
    var size: CGFloat
    private static let colors: [[Color]] = [
        [.init(red: 1, green: 0.77, blue: 0.47), .init(red: 1, green: 0.45, blue: 0.27),
         .init(red: 0.89, green: 0.25, blue: 0.38), .init(red: 1, green: 0.85, blue: 0.77)],
        [.init(red: 0.81, green: 0.58, blue: 1), .init(red: 0.34, green: 0.24, blue: 0.94),
         .init(red: 0.06, green: 0.46, blue: 1), .init(red: 0.62, green: 0.89, blue: 1)],
        [.init(red: 0.12, green: 0.93, blue: 0.8), .init(red: 0, green: 0.61, blue: 0.49),
         .init(red: 0.21, green: 0.78, blue: 0.46), .init(red: 0.82, green: 1, blue: 0.68)],
        [.yellow, .orange, .init(red: 0.85, green: 0.36, blue: 0.11), .init(red: 1, green: 0.86, blue: 0.64)],
        [.pink.opacity(0.6), .init(red: 0.59, green: 0.28, blue: 0.47), .pink.opacity(0.84), .pink.opacity(0.35)],
        [.cyan, .teal, .blue, .mint]
    ]

    private struct Thread {
        let path: Path
        let intensity: Double
        let width: Double
    }

    private static let threads: [[Thread]] = (0..<colors.count).map { variant in
        let phase = 1.31 * Double(variant)
        let count = 100
        return (0...count).map { row in
            let t = Double(row) / Double(count)
            let lat = (t - 0.5) * Double.pi
            var path = Path()
            for k in 0...100 {
                let x = Double(k) / 50 - 1
                let edge = sqrt(max(0, 1 - x*x))
                let ripple = sin(x * 3.8 + t * 6 + phase)
                let crest = 0.42 * sin(x * 3 + phase + 0.9) + 0.26 * ripple
                let fold = 0.36 * sin(4.1 * lat + 1.4 * x + 0.8 * sin(x * 3.5))
                let y = edge * sin(lat + (crest + fold) * cos(lat))
                let point = CGPoint(x: (x+1) * 100, y: (y+1) * 100)
                if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let light = pow(abs(cos(t * 9.4 + 0.4)), 4)
            return Thread(path: path, intensity: 0.23 + light * 0.44, width: 0.54 + 0.65 * light)
        }
    }

    var body: some View {
        let variant = max(0, index) % Self.colors.count
        let colors = Self.colors[variant]
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 200, y: canvas.height / 200)
            let disc = Path(ellipseIn: CGRect(x: 0, y: 0, width: 200, height: 200))
            context.clip(to: disc)
            context.fill(disc, with: .linearGradient(Gradient(colors: colors),
                startPoint: CGPoint(x: 11, y: 151), endPoint: CGPoint(x: 198, y: 51)))
            context.fill(disc, with: .radialGradient(Gradient(colors: [.white.opacity(0.4), .white.opacity(0.03), .clear]),
                center: CGPoint(x: 72, y: 29), startRadius: 0, endRadius: 140))
            context.translateBy(x: 100, y: 100)
            context.rotate(by: .degrees([-18, 13, -12, 7, -16, 14][variant]))
            context.translateBy(x: -100, y: -100)
            for thread in Self.threads[variant] {
                context.stroke(thread.path, with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.94), .white.opacity(thread.intensity), .white.opacity(0.8),
                                      .white.opacity(thread.intensity), .white.opacity(0.92)]),
                    startPoint: CGPoint(x: 0, y: 50), endPoint: CGPoint(x: 200, y: 130)),
                    lineWidth: thread.width)
            }
            context.fill(disc, with: .radialGradient(Gradient(stops: [
                .init(color: .clear, location: 0.50), .init(color: .white.opacity(0.03), location: 0.79),
                .init(color: .white.opacity(0.54), location: 1)
            ]), center: CGPoint(x: 100, y: 100), startRadius: 0, endRadius: 100))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white.opacity(0.45), lineWidth: 0.7))
        .accessibilityHidden(true)
    }
}

struct OrbTrio: View {
    var body: some View {
        HStack(spacing: -25) {
            VoiceOrb(index: 0, size: 88).offset(y: 9)
            VoiceOrb(index: 1, size: 132).zIndex(1).shadow(color: Color.brand.opacity(0.18), radius: 9, y: 7)
            VoiceOrb(index: 2, size: 79).offset(y: 12)
        }
        .accessibilityHidden(true)
    }
}

struct GroupCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(.background.opacity(0.78), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline, lineWidth: 0.8))
    }
}

struct FlatLabel: View {
    let title: String
    let icon: String
    init(_ title: String, _ icon: String) { self.title = title; self.icon = icon }
    var body: some View {
        Label(title, systemImage: icon).labelStyle(.titleAndIcon)
    }
}

extension AppLanguage {
    func bytes(_ amount: Int64) -> String {
        amount.formatted(.byteCount(style: .file).locale(locale))
    }
}

struct SectionLabel: View {
    var title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 20, weight: .bold))
            if let subtitle { Text(subtitle).font(.body).foregroundStyle(.secondary) }
        }
    }
}

struct AgentBadge: View {
    let isCodex: Bool
    var size: CGFloat = 36
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(isCodex ? AnyShapeStyle(Color.brand.gradient) : AnyShapeStyle(.white))
            .overlay {
                if isCodex {
                    Image(systemName: "terminal")
                        .font(.system(size: size * 0.57, weight: .medium))
                        .foregroundStyle(.white)
                } else {
                    ZStack {
                        ForEach(0..<6, id: \.self) { n in
                            Capsule().fill(Color(red: 0.91, green: 0.35, blue: 0.13))
                                .frame(width: size * 0.072, height: size * (n.isMultiple(of: 2) ? 0.77 : 0.69))
                                .rotationEffect(.degrees(13 + 30 * Double(n)))
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: size * 0.24).strokeBorder(.secondary.opacity(0.16)))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
            .accessibilityHidden(true)
    }
}
