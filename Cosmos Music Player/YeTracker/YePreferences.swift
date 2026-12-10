import SwiftUI

/// Preferenze di Ye Player (chiavi di UserDefaults condivise da @AppStorage).
enum YePrefs {
    /// true = un unico pulsante con la sezione corrente che apre l'elenco; false = schede scorrevoli.
    static let compactSections = "ye.compactSections"
    /// 0 = vetro smerigliato e coprente, 1 = vetro trasparente.
    static let glassIntensity = "ye.glassIntensity"
    /// L'app prende i colori dalla copertina del brano in riproduzione.
    static let songColors = "ye.songColors"
    static func viewMode(_ section: String) -> String { "ye.viewMode.\(section)" }

    // MARK: Barre e vetro

    /// Stile delle barre: vedi `YeChromeStyle`.
    static let chromeStyle = "ye.chromeStyle"
    /// Liquid Glass sui singoli elementi (vale per lo stile "Vetro personalizzato").
    static let glassTopBar = "ye.glass.topBar"
    static let glassTabBar = "ye.glass.tabBar"
    static let glassMiniPlayer = "ye.glass.miniPlayer"
    static let glassPlayerControls = "ye.glass.playerControls"
    static let glassButtons = "ye.glass.buttons"
    /// La barra delle schede si rimpicciolisce scorrendo (come Apple Music).
    static let tabBarMinimize = "ye.tabBar.minimize"

    // MARK: Schede

    /// Schede nascoste, separate da virgola (es. "home,library").
    static let hiddenTabs = "ye.tabs.hidden"
    /// Mostra i nomi sotto le icone della barra.
    static let tabLabels = "ye.tabs.labels"
    /// Dove sta la ricerca: vedi `YeSearchPlacement`.
    static let searchPlacement = "ye.search.placement"
    /// Le Impostazioni come scheda della barra (l'ingranaggio in alto nel Tracker c'è comunque).
    static let settingsTab = "ye.tabs.settings"

    // MARK: Pagine

    /// Pagina dell'era: vedi `YeAlbumStyle`.
    static let albumStyle = "ye.albumStyle"
    /// Animazioni d'ingresso di copertine e righe.
    static let entranceAnimations = "ye.entranceAnimations"

    // MARK: Tema da foto

    /// Usa la foto scelta dall'utente come sfondo dell'app.
    static let photoTheme = "ye.photoTheme"
    /// Sfocatura e oscuramento della foto (0...1).
    static let photoBlur = "ye.photo.blur"
    static let photoDim = "ye.photo.dim"
    /// Il colore dell'app viene preso dalla foto.
    static let photoAccent = "ye.photo.accent"
    /// L'animazione del tema sopra la foto.
    static let photoHalo = "ye.photo.halo"
    /// Cambia quando si sceglie una nuova foto (per ridisegnare lo sfondo).
    static let photoVersion = "ye.photo.version"

    static var glassIntensityValue: Double {
        UserDefaults.standard.object(forKey: glassIntensity) as? Double ?? 0.6
    }
    static var songColorsEnabled: Bool {
        UserDefaults.standard.object(forKey: songColors) as? Bool ?? true
    }
    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

enum YeViewMode: String { case album, list }

/// Come sono disegnate barra delle schede, mini player e barra in alto.
enum YeChromeStyle: String, CaseIterable, Identifiable {
    /// Barra di sistema di iOS 26 (Liquid Glass, mini player agganciato, si riduce scorrendo).
    case native
    /// Barre di Ye Player in vetro, con intensità e vetro elemento per elemento.
    case glass
    /// Senza trasparenze: barre piene, pulsanti e menu moderni.
    case classic

    var id: String { rawValue }
    var title: String {
        switch self {
        case .native: return String(localized: "Apple Music")
        case .glass: return String(localized: "Vetro personalizzato")
        case .classic: return String(localized: "Classico")
        }
    }
    var detail: String {
        switch self {
        case .native: return String(localized: "Barra di sistema in Liquid Glass, con il mini player agganciato")
        case .glass: return String(localized: "Liquid Glass regolabile elemento per elemento")
        case .classic: return String(localized: "Barre piene, senza trasparenze")
        }
    }

    static func resolve(_ raw: String) -> YeChromeStyle {
        let saved = YeChromeStyle(rawValue: raw) ?? (nativeAvailable ? .native : .glass)
        if saved == .native, !nativeAvailable { return .glass }
        return saved
    }

    static var current: YeChromeStyle {
        resolve(UserDefaults.standard.string(forKey: YePrefs.chromeStyle) ?? "")
    }

    static var nativeAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
}

enum YeSearchPlacement: String, CaseIterable, Identifiable {
    /// Scheda nella barra (a destra, separata, come in iOS 26).
    case tab
    /// Lente in alto a destra.
    case toolbar
    /// Nessun accesso rapido alla ricerca della libreria (resta la ricerca del Tracker).
    case hidden

    var id: String { rawValue }
    var title: String {
        switch self {
        case .tab: return String(localized: "Nella barra")
        case .toolbar: return String(localized: "In alto a destra")
        case .hidden: return String(localized: "Nascosta")
        }
    }
}

enum YeAlbumStyle: String, CaseIterable, Identifiable {
    /// Il colore della copertina riempie tutta la pagina (come Apple Music).
    case immersive
    /// Sfondo animato del tema con un velo del colore della copertina in alto.
    case classic

    var id: String { rawValue }
    var title: String {
        switch self {
        case .immersive: return String(localized: "Immersiva")
        case .classic: return String(localized: "Classica")
        }
    }
}

/// Le schede che si possono mostrare o nascondere.
enum YeTabItem: String, CaseIterable, Identifiable {
    case tracker, home, library, search, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tracker: return String(localized: "Tracker")
        case .home: return String(localized: "Home")
        case .library: return String(localized: "Libreria")
        case .search: return String(localized: "Cerca")
        case .settings: return String(localized: "Impostazioni")
        }
    }
    var symbol: String {
        switch self {
        case .tracker: return "opticaldisc"
        case .home: return "house"
        case .library: return "square.stack"
        case .search: return "magnifyingglass"
        case .settings: return "gearshape"
        }
    }
    var selectedSymbol: String {
        self == .search ? symbol : symbol + ".fill"
    }
}

/// Le preferenze delle schede, lette insieme da barra di sistema e barra personalizzata.
struct YeTabPrefs: Equatable {
    var hidden: Set<String>
    var showLabels: Bool
    var search: YeSearchPlacement
    var settingsTab: Bool

    init(hiddenRaw: String, showLabels: Bool, searchRaw: String, settingsTab: Bool) {
        hidden = Set(hiddenRaw.split(separator: ",").map(String.init))
        self.showLabels = showLabels
        search = YeSearchPlacement(rawValue: searchRaw) ?? .tab
        self.settingsTab = settingsTab
    }

    func shows(_ item: YeTabItem) -> Bool {
        switch item {
        case .tracker: return true   // la scheda principale c'è sempre
        case .search: return search == .tab
        case .settings: return settingsTab
        default: return !hidden.contains(item.rawValue)
        }
    }

    static func setHidden(_ item: YeTabItem, _ isHidden: Bool) {
        let d = UserDefaults.standard
        var set = Set((d.string(forKey: YePrefs.hiddenTabs) ?? "").split(separator: ",").map(String.init))
        if isHidden { set.insert(item.rawValue) } else { set.remove(item.rawValue) }
        d.set(set.sorted().joined(separator: ","), forKey: YePrefs.hiddenTabs)
    }
}

/// Interruttori di configurazione di Ye Player.
enum YePlayerConfig {
    /// La libreria locale di Cosmos (file in Documenti/iCloud) non viene indicizzata: si usa solo il tracker.
    static let localLibraryDisabled = true
}

// MARK: - Colore del vetro

enum YeGlassTintMode: String, CaseIterable, Identifiable {
    /// Vetro trasparente classico, senza colore.
    case none
    /// Il colore dell'app (tema, brano o foto).
    case accent
    /// Un colore scelto dall'utente.
    case custom

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .none: return "Trasparente"
        case .accent: return "Colore dell'app"
        case .custom: return "Personalizzato"
        }
    }
}

extension YePrefs {
    static let glassTintMode = "ye.glass.tintMode"
    static let glassTintHex = "ye.glass.tintHex"
    static let glassTintStrength = "ye.glass.tintStrength"
}

/// Il colore da dare al vetro, o nil per il vetro trasparente.
enum YeGlassTint {
    static func color(mode: String, hex: String, strength: Double, accent: Color) -> Color? {
        switch YeGlassTintMode(rawValue: mode) ?? .none {
        case .none: return nil
        case .accent: return accent.opacity(strength)
        case .custom: return (Color(yeHex: hex) ?? accent).opacity(strength)
        }
    }
}

// MARK: - Colore dell'app

extension YePrefs {
    /// Colore scelto con il selettore (esadecimale); vuoto = uno dei colori predefiniti.
    static let customAccentHex = "ye.accent.customHex"
}

/// Il colore dell'app: dalla copertina (se attivo) oppure quello scelto a mano.
enum YeAccent {
    /// Il colore scelto a mano: foto del tema (se attiva), colore personalizzato o predefinito.
    @MainActor static var manualBase: Color {
        if let photo = YePhotoTheme.accent { return photo }
        if let hex = UserDefaults.standard.string(forKey: YePrefs.customAccentHex), !hex.isEmpty,
           let custom = Color(yeHex: hex) { return custom }
        return DeleteSettings.load().backgroundColorChoice.color
    }

    /// Il colore della copertina. Se è quasi senza colore (bianco, nero, grigio) si usa un grigio
    /// che resta leggibile: chiaro in modalità scura, scuro in modalità chiara.
    static func fromArtwork(_ image: UIImage, palette: PlayerPalette) -> Color {
        var saturation: CGFloat = 0
        UIColor(palette.vividArtwork).getHue(nil, saturation: &saturation, brightness: nil, alpha: nil)
        if saturation >= 0.1 { return palette.vividArtwork }
        var average: CGFloat = 0
        UIColor(palette.glow).getHue(nil, saturation: nil, brightness: &average, alpha: nil)
        return Color(uiColor: neutral(lightCover: average > 0.8))
    }

    /// Grigio adattivo per le copertine senza colore. Creato fuori dal main actor: il colore
    /// dinamico viene risolto anche dal renderer in background.
    nonisolated static func neutral(lightCover: Bool) -> UIColor {
        UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            switch (lightCover, dark) {
            case (true, true): return UIColor(white: 0.86, alpha: 1)   // copertina chiara, tema scuro
            case (true, false): return UIColor(white: 0.32, alpha: 1)  // copertina chiara, tema chiaro
            case (false, true): return UIColor(white: 0.62, alpha: 1)  // copertina scura, tema scuro
            case (false, false): return UIColor(white: 0.12, alpha: 1) // copertina scura, tema chiaro
            }
        }
    }
}

// MARK: - Pulsanti del player

extension YePrefs {
    static let playerShowPrevious = "ye.player.previous"
    static let playerShowNext = "ye.player.next"
    static let playerShowShuffle = "ye.player.shuffle"
    static let playerShowRepeat = "ye.player.repeat"
    static let playerShowLike = "ye.player.like"
    static let playerShowQuality = "ye.player.quality"
    static let playerShowAirPlay = "ye.player.airplay"
    static let playerShowQueue = "ye.player.queue"
    static let playerShowDownload = "ye.player.download"
}

extension YePrefs {
    static let playerShowInfo = "ye.player.info"
    /// Pulsanti facoltativi della fila in basso del player: aggiungi a playlist, apri l'originale.
    static let playerShowPlaylist = "ye.player.playlist"
    static let playerShowSource = "ye.player.source"
    static let playerProgressStyle = "ye.player.progressStyle"
}

/// Stili della barra di avanzamento del player.
enum YeProgressStyle: String, CaseIterable, Identifiable {
    /// Sottile, si allarga quando la trascini (come Apple Music).
    case apple
    /// Spessa e colorata.
    case thick
    /// Onda animata nella parte già ascoltata.
    case wave
    /// Quella originale di Cosmos.
    case cosmos
    /// Binario di Liquid Glass con una goccia di vetro sulla posizione.
    case glass

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .apple: return "Apple Music"
        case .thick: return "Spessa"
        case .wave: return "Onda"
        case .cosmos: return "Classica"
        case .glass: return "Liquid Glass"
        }
    }
}

// MARK: - Qualità audio, griglia, foto

extension YePrefs {
    /// Dove sta il badge della qualità: vedi `YeQualityPlacement`.
    static let qualityPlacement = "ye.quality.placement"
    static let qualityFormat = "ye.quality.format"
    static let qualityBitrate = "ye.quality.bitrate"
    static let qualitySampleRate = "ye.quality.sampleRate"
    static let qualityBitDepth = "ye.quality.bitDepth"
    /// Copertine per riga nella griglia del Tracker (1...5).
    static let gridColumns = "ye.grid.columns"
    /// Didascalie sotto le copertine nella vista Album (OG File, Full, Partial...).
    static let eraCaptions = "ye.grid.captions"
    /// Pulsante "+" (aggiungi a playlist) nelle righe dei brani del Tracker.
    static let trackerRowAddButton = "ye.tracker.rowAdd"
    /// Posizione della foto del tema: zoom e spostamento (in frazioni dello schermo).
    static let photoScale = "ye.photo.scale"
    static let photoOffsetX = "ye.photo.offsetX"
    static let photoOffsetY = "ye.photo.offsetY"
    /// Effetto prospettiva: la foto si muove inclinando il telefono.
    static let photoParallax = "ye.photo.parallax"
    /// Velocità (moltiplicatore) e fotogrammi al secondo dello sfondo animato.
    static let haloSpeed = "ye.halo.speed"
    static let haloFPS = "ye.halo.fps"
    /// Variante della forma dell'animazione (dipende dallo stile, vedi `HaloStyle.yeVariants`).
    static let haloVariant = "ye.halo.variant"
}

enum YeQualityPlacement: String, CaseIterable, Identifiable {
    case artwork, progress, hidden
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .artwork: return "Sotto la copertina"
        case .progress: return "Sulla barra di avanzamento"
        case .hidden: return "Nascosto"
        }
    }
}

// MARK: - Dove mostrare lo sfondo

extension YePrefs {
    /// Pagine con lo sfondo animato (o la foto), separate da virgola.
    static let backdropPlaces = "ye.backdrop.places"
    static let backdropDefault = "tracker,home,library,albums"
}

enum YeBackdropPlace: String, CaseIterable, Identifiable {
    case tracker, home, library, search, albums, settings
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .tracker: return "Tracker"
        case .home: return "Home"
        case .library: return "Libreria"
        case .search: return "Cerca"
        case .albums: return "Pagine degli album"
        case .settings: return "Impostazioni"
        }
    }
    var symbol: String {
        switch self {
        case .tracker: return "opticaldisc"
        case .home: return "house"
        case .library: return "square.stack"
        case .search: return "magnifyingglass"
        case .albums: return "square.stack.3d.up"
        case .settings: return "gearshape"
        }
    }

    static func enabled(_ raw: String) -> Set<String> { Set(raw.split(separator: ",").map(String.init)) }
}

private struct YeBackdropPlaceKey: EnvironmentKey {
    static let defaultValue: YeBackdropPlace? = nil
}

extension EnvironmentValues {
    /// La pagina in cui si trova la vista (per sapere se mostrare lo sfondo).
    var yeBackdropPlace: YeBackdropPlace? {
        get { self[YeBackdropPlaceKey.self] }
        set { self[YeBackdropPlaceKey.self] = newValue }
    }
}

extension View {
    /// Sfondo del tema dietro una lista (Cerca, Impostazioni), se scelto per quella pagina.
    func yeOptionalBackdrop(_ place: YeBackdropPlace) -> some View { modifier(YeOptionalBackdrop(place: place)) }
}

struct YeOptionalBackdrop: ViewModifier {
    var place: YeBackdropPlace
    @AppStorage(YePrefs.backdropPlaces) private var placesRaw = YePrefs.backdropDefault

    func body(content: Content) -> some View {
        if YeBackdropPlace.enabled(placesRaw).contains(place.rawValue) {
            content
                .scrollContentBackground(.hidden)
                .background { YeThemeBackdrop(line: HaloLine(for: .library)).environment(\.yeBackdropPlace, place) }
        } else {
            content
        }
    }
}
