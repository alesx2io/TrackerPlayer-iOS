import SwiftUI
import UIKit

// MARK: - Mini player nella barra di sistema (stile Apple Music)

/// Il mini player dentro la barra di iOS 26 (`tabViewBottomAccessory`): copertina, titolo,
/// artista, play/pausa e avanti. Il vetro lo disegna il sistema.
struct YeAccessoryPlayer: View {
    var transitionNamespace: Namespace.ID?
    /// Barra ridotta (scorrendo, se "Riduci la barra" è attivo): l'accessorio sta in linea, stretto
    /// tra le schede. Come Musica: solo copertina, titolo e play; artista e "avanti" spariscono.
    var compact = false
    @ObservedObject private var engine = PlayerEngine.shared
    @State private var artwork: UIImage?
    @State private var artist: String?

    @State private var video = YeVideoSession.shared

    var body: some View {
        if video.isActive {
            YeVideoMiniBar(compact: true)
        } else if let track = engine.currentTrack {
            HStack(spacing: 10) {
                Button {
                    AppRouter.shared.isPlayerPresented = true
                } label: {
                    HStack(spacing: 10) {
                        ArtworkView(image: artwork, cornerRadius: compact ? 5 : 6)
                            .frame(width: compact ? 26 : 32, height: compact ? 26 : 32)
                            .modifier(YeTransitionSource(namespace: transitionNamespace))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            // Un brano che non parte lo dice qui (il mini player di Cosmos aveva
                            // un banner, questo nella barra di iOS 26 no): al posto dell'artista.
                            if compact {
                                // In linea c'è posto per una riga sola: il titolo.
                            } else if let message = engine.playbackErrorMessage {
                                Label(message, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            } else if let artist, !artist.isEmpty {
                                Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("In riproduzione, \(track.title)")

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.isPlaying ? engine.pause() : engine.play()
                } label: {
                    // In streaming, mentre arrivano i dati, una rotella al posto della pausa.
                    Group {
                        if engine.isBuffering && engine.isPlaying {
                            // Stesso colore delle icone accanto, non il colore d'accento.
                            ProgressView().tint(.primary)
                        } else {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(engine.isPlaying ? ("Pausa" as LocalizedStringKey) : "Riproduci")

                if !compact {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task { await engine.nextTrack() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .symbolEffect(.bounce, options: .nonRepeating, value: track.stableId)
                    .accessibilityLabel("Successivo")
                }
            }
            .padding(.horizontal, compact ? 8 : 12)
            .task(id: track.stableId) {
                artist = try? DatabaseManager.shared.getArtistDisplayName(
                    forTrackStableId: track.stableId, fallbackArtistId: track.artistId)
                artwork = await ArtworkManager.shared.getArtwork(for: track)
            }
        }
    }
}

/// Legge dove sta l'accessorio (sopra la barra o in linea con la barra ridotta) e lo passa al
/// mini player. La posizione esiste solo da iOS 26, come l'accessorio stesso.
@available(iOS 26.0, *)
struct YeAccessoryPlacementPlayer: View {
    var transitionNamespace: Namespace.ID?
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        YeAccessoryPlayer(transitionNamespace: transitionNamespace, compact: placement == .inline)
    }
}

struct YeTransitionSource: ViewModifier {
    var namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: MiniPlayerView.transitionID, in: namespace)
        } else {
            content
        }
    }
}

// MARK: - Barra di sistema: mini player e riduzione allo scorrimento

struct YeSystemTabBarModifier: ViewModifier {
    var enabled: Bool
    var hasTrack: Bool
    var minimize: Bool
    var namespace: Namespace.ID

    func body(content: Content) -> some View {
        if enabled, #available(iOS 26.1, *) {
            content
                .tabBarMinimizeBehavior(minimize ? .onScrollDown : .never)
                .tabViewBottomAccessory(isEnabled: hasTrack) {
                    YeAccessoryPlacementPlayer(transitionNamespace: namespace)
                }
        } else if enabled, #available(iOS 26.0, *) {
            if hasTrack {
                content
                    .tabBarMinimizeBehavior(minimize ? .onScrollDown : .never)
                    .tabViewBottomAccessory { YeAccessoryPlacementPlayer(transitionNamespace: namespace) }
            } else {
                content.tabBarMinimizeBehavior(minimize ? .onScrollDown : .never)
            }
        } else {
            content
        }
    }
}

// MARK: - Barra in alto

extension View {
    /// Barra in alto secondo le preferenze: vetro con sfumatura dei contenuti che scorrono sotto
    /// (così titolo e pulsanti restano leggibili) oppure barra piena.
    func yeTopBar() -> some View { modifier(YeTopBarModifier()) }
}

struct YeTopBarModifier: ViewModifier {
    @AppStorage(YePrefs.chromeStyle) private var chromeRaw = ""
    @AppStorage(YePrefs.glassTopBar) private var glassTop = true

    func body(content: Content) -> some View {
        let style = YeChromeStyle.resolve(chromeRaw)
        let solid = style == .classic || (style == .glass && !glassTop)
        if solid {
            content
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        } else if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

// MARK: - Ricerca in alto a destra e Impostazioni

extension View {
    /// Lente in alto a destra (se scelta) che apre la ricerca della libreria.
    func yeSearchToolbar(tracks: [Track]) -> some View { modifier(YeSearchToolbar(tracks: tracks)) }
}

struct YeSearchToolbar: ViewModifier {
    var tracks: [Track]
    @AppStorage(YePrefs.searchPlacement) private var placementRaw = YeSearchPlacement.tab.rawValue
    @State private var showSearch = false

    func body(content: Content) -> some View {
        if YeSearchPlacement(rawValue: placementRaw) == .toolbar {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel("Cerca")
                    }
                }
                .sheet(isPresented: $showSearch) {
                    NavigationStack {
                        SearchView(allTracks: tracks)
                            .libraryDestinations()
                            .yeOptionalBackdrop(.search)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Chiudi") { showSearch = false }
                                }
                            }
                    }
                    .tint(ThemeStore.shared.accent)
                    .environment(\.yeBackdropPlace, .search)
                }
        } else {
            content
        }
    }
}

// MARK: - Sfondo del tema (animazione di Cosmos e foto dell'utente)

/// Lo sfondo di ogni pagina: la foto scelta dall'utente (se attiva) con sopra, a scelta,
/// l'animazione del tema; altrimenti l'animazione del tema di Cosmos.
struct YeThemeBackdrop: View {
    var line: HaloLine
    @AppStorage(YePrefs.photoTheme) private var photoTheme = false
    @AppStorage(YePrefs.photoHalo) private var photoHalo = true
    @AppStorage(YePrefs.photoBlur) private var blur = 0.35
    @AppStorage(YePrefs.photoDim) private var dim = 0.35
    @AppStorage(YePrefs.photoVersion) private var version = 0
    @AppStorage(YePrefs.backdropPlaces) private var placesRaw = YePrefs.backdropDefault
    @Environment(\.yeBackdropPlace) private var place
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let place, !YeBackdropPlace.enabled(placesRaw).contains(place.rawValue) {
            // Sfondo spento per questa pagina: quello normale di sistema.
            Color(.systemBackground).ignoresSafeArea()
        } else if photoTheme, let image = YePhotoTheme.image(version: version) {
            ZStack {
                Color(.systemBackground)
                YePositionedPhoto(image: image, blur: blur)
                (scheme == .dark ? Color.black : Color.white).opacity(dim)
                if photoHalo {
                    HaloBackground(line: line, transparentBase: true, intensityScale: 0.8)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            HaloBackground(line: line)
        }
    }
}

/// La foto del tema con lo zoom e la posizione scelti nell'editor, e l'effetto prospettiva
/// (la foto si sposta un poco inclinando il telefono, come nella schermata di blocco).
struct YePositionedPhoto: View {
    var image: UIImage
    var blur: Double
    var scaleOverride: CGFloat? = nil
    var offsetOverride: CGSize? = nil
    @AppStorage(YePrefs.photoScale) private var storedScale = 1.0
    @AppStorage(YePrefs.photoOffsetX) private var storedX = 0.0
    @AppStorage(YePrefs.photoOffsetY) private var storedY = 0.0
    @AppStorage(YePrefs.photoParallax) private var parallax = false
    @State private var motion = YeMotion.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let scale = scaleOverride ?? storedScale
            let offset = offsetOverride ?? CGSize(width: storedX * geo.size.width, height: storedY * geo.size.height)
            let tilt = parallax && !reduceMotion ? motion.offset : .zero
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height)
                // Con la prospettiva la foto è un po' più grande, così muovendosi non scopre i bordi.
                .scaleEffect(scale * (parallax ? 1.08 : 1))
                .offset(x: offset.width + tilt.width, y: offset.height + tilt.height)
                .blur(radius: blur * 40, opaque: true)
                .clipped()
        }
        .onAppear { if parallax { motion.retain() } }
        .onDisappear { if parallax { motion.release() } }
        .onChange(of: parallax) { _, on in if on { motion.retain() } else { motion.release() } }
    }
}

/// La foto del tema personalizzato, salvata nell'app (ridotta a 1600 px).
enum YePhotoTheme {
    nonisolated static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("theme-photo.jpg")
    }()
    static let accentKey = "ye.photo.accentHex"

    @MainActor private static var cache: (version: Int, image: UIImage)?

    @MainActor static func image(version: Int) -> UIImage? {
        if let cache, cache.version == version { return cache.image }
        guard let image = UIImage(contentsOfFile: fileURL.path) else { return nil }
        cache = (version, image)
        return image
    }

    /// Salva la foto, ne ricava il colore principale e aggiorna lo sfondo.
    @MainActor static func save(_ data: Data) async {
        guard let source = UIImage(data: data) else { return }
        let scale = min(1, 1600 / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in source.draw(in: CGRect(origin: .zero, size: size)) }
        try? resized.jpegData(compressionQuality: 0.85)?.write(to: fileURL, options: .atomic)
        let palette = await PlayerPalette.make(from: resized, fallback: UIColor(ThemeStore.shared.accent))
        UserDefaults.standard.set(UIColor(palette.vividArtwork).yeHex, forKey: accentKey)
        let d = UserDefaults.standard
        d.set(d.integer(forKey: YePrefs.photoVersion) + 1, forKey: YePrefs.photoVersion)
        d.set(true, forKey: YePrefs.photoTheme)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        let d = UserDefaults.standard
        d.removeObject(forKey: accentKey)
        d.set(false, forKey: YePrefs.photoTheme)
        d.set(d.integer(forKey: YePrefs.photoVersion) + 1, forKey: YePrefs.photoVersion)
    }

    /// Il colore preso dalla foto, se il tema foto e l'opzione sono attivi.
    static var accent: Color? {
        let d = UserDefaults.standard
        guard d.bool(forKey: YePrefs.photoTheme), YePrefs.bool(YePrefs.photoAccent, default: true),
              let hex = d.string(forKey: accentKey) else { return nil }
        return Color(yeHex: hex)
    }
}

extension UIColor {
    var yeHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

// MARK: - Animazioni d'ingresso

extension View {
    /// Le righe e le copertine entrano con una leggera dissolvenza dal basso e un po' di scala,
    /// come le liste di Apple Music. Disattivabile nelle impostazioni e con Riduci movimento.
    func yeEntrance() -> some View { modifier(YeEntrance()) }
}

struct YeEntrance: ViewModifier {
    @AppStorage(YePrefs.entranceAnimations) private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if enabled && !reduceMotion {
            // Leggera e veloce: si nota senza rallentare lo scorrimento.
            content.scrollTransition(.animated(.smooth(duration: 0.28))) { view, phase in
                view
                    .opacity(phase.isIdentity ? 1 : 0.6)
                    .scaleEffect(phase.isIdentity ? 1 : 0.97)
                    .offset(y: phase.value > 0 ? 8 : 0)
            }
        } else {
            content
        }
    }
}

// MARK: - Pressione dei pulsanti

/// Il pulsante si rimpicciolisce e torna al suo posto con una molla, come i controlli di Apple Music.
struct YePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

// MARK: - Pulsanti tondi del player in vetro

/// Fondo dei pulsanti tondi del player (chiudi, cuore, ⋯): Liquid Glass su iOS 26 e successivi.
/// Segue le impostazioni del vetro: con lo stile Classico o "Pulsanti e sezioni" spento resta il
/// cerchio semitrasparente, come sulle versioni precedenti di iOS.
struct YePlayerButtonGlass: ViewModifier {
    @AppStorage(YePrefs.chromeStyle) private var chromeRaw = ""
    @AppStorage(YePrefs.glassButtons) private var glassButtons = true
    @AppStorage(YePrefs.glassIntensity) private var intensity = 0.6
    @AppStorage(YePrefs.glassTintMode) private var tintMode = "none"
    @AppStorage(YePrefs.glassTintHex) private var tintHex = "#8E5CF5"
    @AppStorage(YePrefs.glassTintStrength) private var tintStrength = 0.35
    @ObservedObject private var theme = ThemeStore.shared

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), glassButtons, YeChromeStyle.resolve(chromeRaw) != .classic {
            let tint = YeGlassTint.color(mode: tintMode, hex: tintHex, strength: tintStrength, accent: theme.accent)
            content.glassEffect((intensity >= 0.55 ? Glass.clear : Glass.regular).tint(tint).interactive(), in: .circle)
        } else {
            content.background(.white.opacity(0.14), in: Circle())
        }
    }
}

/// Più vetri vicini disegnati insieme, così reagiscono tra loro (iOS 26 e successivi).
struct YeGlassGroup<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Pulsante del trasporto (indietro, play, avanti): vibrazione di sistema alla pressione.
struct YeTransportButton: View {
    var systemImage: String
    var size: CGFloat
    var label: String
    var action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace.downUp))
                .frame(width: size + 34, height: size + 34)
                .contentShape(Circle())
        }
        // Come Apple Music: simboli pieni senza cerchio; premendo compare un alone tondo.
        .buttonStyle(YeTransportStyle())
        .sensoryFeedback(.impact(weight: size > 40 ? .medium : .light), trigger: taps)
        .accessibilityLabel(label)
    }
}

// MARK: - Controlli del player in stile Apple Music

/// Simbolo pieno senza cerchio; alla pressione si comprime e compare un alone tondo, come in Apple Music.
struct YeTransportStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.16 : 0))
                    .scaleEffect(configuration.isPressed ? 1 : 0.6)
            }
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Pulsante Scarica nel player, per i brani del tracker.
struct YePlayerDownloadButton: View {
    var stableId: String
    @State private var center = YeDownloadCenter.shared

    private var id: String { String(stableId.dropFirst("yetracker:".count)) }

    var body: some View {
        let state = center.state(id)
        Button {
            switch state {
            case .downloaded: center.remove(id)
            case .downloading: center.cancel(id)
            default: center.downloadCurrentTrack()
            }
        } label: {
            Group {
                switch state {
                case .downloaded: Image(systemName: "arrow.down.circle.fill")
                case .downloading(let p): YeProgressRing(value: p).frame(width: 22, height: 22)
                default: Image(systemName: "arrow.down.circle")
                }
            }
            .font(.title3)
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .downloaded ? Text("Scaricato, tocca per rimuovere") : Text("Scarica"))
    }
}

// MARK: - Orientamento

/// Su iPhone l'app è in verticale; foto e video a schermo intero possono ruotare.
@MainActor
enum YeOrientation {
    static var allowsLandscape = false

    static var mask: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return allowsLandscape ? .allButUpsideDown : .portrait
    }

    static func setLandscapeAllowed(_ allowed: Bool) {
        allowsLandscape = allowed
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let next = controller?.presentedViewController {
                    controller?.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = next
                }
                controller?.setNeedsUpdateOfSupportedInterfaceOrientations()
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            // Uscendo dal visualizzatore si torna in verticale.
            if !allowed, UIDevice.current.userInterfaceIdiom != .pad {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}

// MARK: - Effetto prospettiva

import CoreMotion

/// Inclinazione del telefono per l'effetto prospettiva della foto del tema.
@MainActor
@Observable
final class YeMotion {
    static let shared = YeMotion()
    /// Spostamento della foto, al massimo ~18 punti per lato.
    private(set) var offset: CGSize = .zero
    private let manager = CMMotionManager()
    private var users = 0

    func retain() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1 / 30
        manager.startDeviceMotionUpdates(to: .main) { data, _ in
            guard let gravity = data?.gravity else { return }
            let x = CGFloat(max(-1, min(1, gravity.x))) * 18
            let y = CGFloat(max(-1, min(1, gravity.y + 0.6))) * 18
            Task { @MainActor in
                withAnimation(.interpolatingSpring(stiffness: 60, damping: 14)) {
                    YeMotion.shared.offset = CGSize(width: -x, height: y)
                }
            }
        }
    }

    func release() {
        users = max(0, users - 1)
        if users == 0 { manager.stopDeviceMotionUpdates() }
    }
}


// MARK: - Scorrimento in corso

/// Mentre si scorre una lista lunga lo sfondo animato si ferma (riprende appena ci si ferma):
/// così la GPU disegna solo le copertine e lo scorrimento resta a 60 fps.
@MainActor
@Observable
final class YeScrollActivity {
    static let shared = YeScrollActivity()
    var isScrolling = false
}

extension View {
    func yeTracksScrolling() -> some View {
        onScrollPhaseChange { _, phase in
            let scrolling = phase != .idle
            if YeScrollActivity.shared.isScrolling != scrolling { YeScrollActivity.shared.isScrolling = scrolling }
        }
    }
}


/// Un valore che cambia a ogni fotogramma ma che non deve ridisegnare la vista.
final class YeScrollBox {
    var offset: CGFloat = 0
}
