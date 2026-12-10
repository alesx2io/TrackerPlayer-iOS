import SwiftUI

/// Animazioni di sfondo aggiunte da Ye Player, nello stile del "halo" di Cosmos: lente,
/// morbide, nel colore del tema (o della copertina), ferme con Riduci movimento.
///
/// - Mesh: un gradiente a maglia che respira, come gli sfondi animati dei testi di Apple Music.
/// - Bokeh: cerchi di luce sfocati che fluttuano.
/// - Onde: linee sinuose che scorrono, con un alone.
/// - Stelle: un cielo di puntini che brillano piano.
struct YeHaloExtra: View {
    let style: HaloStyle
    let color: Color
    let intensity: Double
    let isDark: Bool
    let size: CGSize
    let phase: TimeInterval
    private var variant: Int { UserDefaults.standard.integer(forKey: YePrefs.haloVariant) }

    var body: some View {
        switch style {
        case .mesh: mesh
        case .bokeh: lowRes(drawBokeh)
        case .waves:
            // Alone a bassa risoluzione (economico) + linee nitide a piena risoluzione.
            ZStack {
                lowRes(drawWaveGlow)
                canvas(drawWaveLines)
            }
        case .stars: canvas(drawStars)
        default: Color.clear
        }
    }

    private func canvas(_ draw: @escaping (inout GraphicsContext, CGSize) -> Void) -> some View {
        Canvas { context, size in draw(&context, size) }
            .drawingGroup()
    }

    /// Disegnato a un quarto della dimensione e ingrandito: per gli aloni sfocati non si nota
    /// e costa molto meno alla GPU (come fa Cosmos per i suoi sfondi).
    private func lowRes(_ draw: @escaping (inout GraphicsContext, CGSize) -> Void) -> some View {
        let scale: CGFloat = 4
        return Canvas { context, small in
            context.scaleBy(x: 1 / scale, y: 1 / scale)
            draw(&context, CGSize(width: small.width * scale, height: small.height * scale))
        }
        .frame(width: size.width / scale, height: size.height / scale)
        .drawingGroup()
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: Mesh

    private var mesh: some View {
        let t = Float(phase * (variant == 1 ? 0.45 : 0.25))
        let base = UIColor(color)
        let tones: [Color] = [
            Color(base.shifted(hue: -0.06, brightness: 1.1)),
            Color(base.shifted(hue: 0.0, brightness: 0.85)),
            Color(base.shifted(hue: 0.08, brightness: 1.0)),
        ]
        let clear = Color(.systemBackground).opacity(0)
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.5 + 0.18 * sin(t), 0.5 + 0.16 * cos(t * 1.3)], [1, 0.5 + 0.1 * sin(t * 0.7)],
            [0, 1], [0.5 + 0.12 * cos(t * 0.9), 1], [1, 1],
        ]
        let colors: [Color] = [
            tones[0], clear, tones[2],
            clear, tones[1], clear,
            tones[2], clear, tones[0],
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
            .opacity(intensity * (isDark ? 1.2 : 0.9) * (variant == 1 ? 1.35 : 1))
            .blendMode(isDark ? .plusLighter : .normal)
    }

    // MARK: Bokeh

    private func drawBokeh(_ context: inout GraphicsContext, _ size: CGSize) {
        var rng = SeededRandom(seed: 7)
        let short = min(size.width, size.height)
        var glow = context
        glow.addFilter(.blur(radius: short * 0.04))
        if isDark { glow.blendMode = .plusLighter }
        let base = UIColor(color)
        let count = [14, 32, 6][min(2, max(0, variant))]
        let sizeScale: CGFloat = [1, 0.5, 2.0][min(2, max(0, variant))]
        for i in 0..<count {
            let speed = 0.03 + rng.next() * 0.05
            let x = (rng.next() + sin(phase * speed + Double(i)) * 0.08).truncatingRemainder(dividingBy: 1)
            let y = (rng.next() - phase * speed * 0.15).truncatingRemainder(dividingBy: 1)
            let r = short * (0.05 + rng.next() * 0.12) * sizeScale
            let point = CGPoint(x: abs(x) * size.width, y: (y < 0 ? y + 1 : y) * size.height)
            let pulse = 0.6 + 0.4 * sin(phase * 0.6 + Double(i) * 1.7)
            let tone = Color(base.shifted(hue: (rng.next() - 0.5) * 0.12, brightness: 1.15))
            glow.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                      with: .color(tone.opacity(intensity * 0.55 * pulse)))
        }
    }

    // MARK: Onde

    private func wavePath(_ i: Int, in size: CGSize) -> Path {
        let fi = Double(i)
        // Variante 1: increspature, più linee sottili e fitte.
        let ripple = variant == 1
        let baseline = size.height * (ripple ? 0.35 + fi * 0.06 : 0.55 + fi * 0.09)
        let amplitude = size.height * (ripple ? 0.02 + fi * 0.004 : 0.05 + fi * 0.012)
        let length = size.width * (ripple ? 0.4 + fi * 0.08 : 0.9 + fi * 0.25)
        var path = Path()
        stride(from: 0.0, through: Double(size.width), by: 8).forEach { x in
            let y = baseline + amplitude * sin(x / length * 2 * .pi + phase * (0.35 + fi * 0.08) + fi)
                + amplitude * 0.4 * sin(x / length * 5 * .pi - phase * 0.2)
            if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }

    private func waveTone(_ i: Int) -> Color {
        Color(UIColor(color).shifted(hue: Double(i) * 0.03 - 0.04, brightness: 1.1))
    }

    private func drawWaveGlow(_ context: inout GraphicsContext, _ size: CGSize) {
        var glow = context
        glow.addFilter(.blur(radius: 10))
        if isDark { glow.blendMode = .plusLighter }
        for i in 0..<(variant == 1 ? 9 : 4) {
            glow.stroke(wavePath(i, in: size), with: .color(waveTone(i).opacity(intensity * 0.9)), lineWidth: 16)
        }
    }

    private func drawWaveLines(_ context: inout GraphicsContext, _ size: CGSize) {
        for i in 0..<(variant == 1 ? 9 : 4) {
            context.stroke(wavePath(i, in: size), with: .color(waveTone(i).opacity(intensity * (isDark ? 1.1 : 0.9))), lineWidth: 1.2)
        }
    }

    // MARK: Stelle

    private func drawStars(_ context: inout GraphicsContext, _ size: CGSize) {
        var rng = SeededRandom(seed: 42)
        let base = UIColor(color)
        // Un velo del colore del tema da un angolo, come "Glow".
        let center = CGPoint(x: size.width * 0.15, y: size.height * 0.1)
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [color.opacity(intensity * 0.55), .clear]),
            center: center, startRadius: 0, endRadius: max(size.width, size.height) * 0.8))
        for i in 0..<(variant == 1 ? 260 : 110) {
            let x = rng.next() * size.width
            let y = rng.next() * size.height
            let r = 0.6 + rng.next() * 1.6
            let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(phase * (0.8 + rng.next() * 1.5) + Double(i)))
            let tone = isDark ? Color.white : Color(base.shifted(hue: 0, brightness: 0.7))
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(tone.opacity(twinkle * (isDark ? 0.8 : 0.5))))
        }
    }
}

private struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

extension UIColor {
    /// Il colore con la tinta spostata e la luminosità scalata (per le sfumature delle animazioni).
    func shifted(hue delta: Double, brightness factor: Double) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var nh = h + CGFloat(delta)
        if nh < 0 { nh += 1 }
        if nh > 1 { nh -= 1 }
        return UIColor(hue: nh, saturation: s, brightness: min(1, b * CGFloat(factor)), alpha: a)
    }
}


extension HaloStyle {
    /// Le varianti disponibili per lo stile (vuoto = nessuna scelta).
    var yeVariants: [LocalizedStringKey] {
        switch self {
        case .glow: return ["Angolo", "Dall'alto", "Dal basso", "Al centro", "Due angoli", "Anello"]
        case .mesh: return ["Morbida", "Vivace"]
        case .bokeh: return ["Normale", "Tante luci", "Grandi"]
        case .waves: return ["Onde", "Increspature"]
        case .stars: return ["Normale", "Cielo fitto"]
        default: return []
        }
    }
}
