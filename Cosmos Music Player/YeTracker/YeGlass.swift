import SwiftUI

/// Liquid Glass su iOS 26 e successivi (con l'intensità scelta dall'utente), stili standard su iOS 18.
///
/// iOS ha due varianti native di vetro: `.regular` (smerigliato) e `.clear` (trasparente). L'intensità
/// sceglie la variante e quanto velo di sfondo mettere sotto il vetro: 0 = coprente, 1 = trasparente.
extension View {
    func yeGlassButton(prominent: Bool = false) -> some View {
        modifier(YeGlassButtonModifier(prominent: prominent))
    }

    func yeGlassBackground(cornerRadius: CGFloat) -> some View {
        modifier(YeGlassSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }

    func yeGlassCapsule() -> some View {
        modifier(YeGlassSurface(shape: Capsule(), interactive: true))
    }
}

struct YeGlassSurface<S: Shape>: ViewModifier {
    var shape: S
    var interactive = false
    @AppStorage(YePrefs.glassIntensity) private var intensity = 0.6
    @AppStorage(YePrefs.chromeStyle) private var chromeRaw = ""
    @AppStorage(YePrefs.glassButtons) private var glassButtons = true
    @AppStorage(YePrefs.glassTintMode) private var tintMode = "none"
    @AppStorage(YePrefs.glassTintHex) private var tintHex = "#8E5CF5"
    @AppStorage(YePrefs.glassTintStrength) private var tintStrength = 0.35
    @ObservedObject private var theme = ThemeStore.shared

    private var tint: Color? { YeGlassTint.color(mode: tintMode, hex: tintHex, strength: tintStrength, accent: theme.accent) }

    func body(content: Content) -> some View {
        let veil = max(0, 0.65 - intensity * 0.75)   // velo sotto il vetro, sparisce verso 1
        if YeChromeStyle.resolve(chromeRaw) == .classic || !glassButtons {
            // Senza trasparenza: superficie piena con un filo di bordo.
            content.background {
                shape.fill(SurfaceColor.card)
                    .overlay(shape.stroke(Color(.separator).opacity(0.4), lineWidth: 0.5))
            }
        } else if #available(iOS 26.0, *) {
            let base: Glass = (intensity >= 0.55 ? Glass.clear : Glass.regular).tint(tint)
            content
                .background(Color(.systemBackground).opacity(veil), in: shape)
                .glassEffect(interactive ? base.interactive() : base, in: shape)
        } else {
            content.background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color(.systemBackground).opacity(veil)))
                    .overlay(shape.fill(tint ?? .clear))
            }
        }
    }
}

/// Pulsanti di vetro: sopra metà intensità usano il vetro trasparente.
struct YeGlassButtonModifier: ViewModifier {
    var prominent: Bool
    @AppStorage(YePrefs.glassIntensity) private var intensity = 0.6
    @AppStorage(YePrefs.chromeStyle) private var chromeRaw = ""
    @AppStorage(YePrefs.glassButtons) private var glassButtons = true
    @AppStorage(YePrefs.glassTintMode) private var tintMode = "none"
    @AppStorage(YePrefs.glassTintHex) private var tintHex = "#8E5CF5"
    @AppStorage(YePrefs.glassTintStrength) private var tintStrength = 0.35
    @ObservedObject private var theme = ThemeStore.shared

    func body(content: Content) -> some View {
        let tint = YeGlassTint.color(mode: tintMode, hex: tintHex, strength: tintStrength, accent: theme.accent)
        if YeChromeStyle.resolve(chromeRaw) == .classic || !glassButtons {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        } else if #available(iOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass((intensity >= 0.55 ? Glass.clear : Glass.regular).tint(tint)))
            }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}
