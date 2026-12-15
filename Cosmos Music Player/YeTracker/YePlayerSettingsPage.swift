import SwiftUI
import PhotosUI

/// Le voci di Ye Player in cima alle Impostazioni (l'Aspetto arriva da SettingsView).
struct YeSettingsSections<Appearance: View>: View {
    @ViewBuilder var appearance: () -> Appearance

    var body: some View {
        Section {
            appearance()
            YeSettingsLink("Barre e Liquid Glass", detail: "Stile Apple Music, vetro per elemento", systemImage: "rectangle.on.rectangle", color: .blue) {
                YeBarsSettingsPage()
            }
            YeSettingsLink("Schede", detail: "Mostra, nascondi, solo icone, ricerca", systemImage: "dock.rectangle", color: .teal) {
                YeTabsSettingsPage()
            }
            YeSettingsLink("Player", detail: "Pulsanti da mostrare o nascondere", systemImage: "play.circle.fill", color: .pink) {
                YePlayerButtonsPage()
            }
            YeSettingsLink("Discord", detail: "«In ascolto su Ye Player» nel tuo stato", systemImage: "bubble.left.and.bubble.right.fill", color: .indigo) {
                YeDiscordSettingsPage()
            }
            YeSettingsLink("Ricerca", detail: "Ricerca in album, playlist, piaciuti, download", systemImage: "magnifyingglass", color: .indigo) {
                Form {
                    Section {
                        YeFolderSearchSettings()
                    } footer: {
                        Text("La lente in alto per cercare i brani dentro ogni album, playlist, nei brani piaciuti e nei download.")
                    }
                }
                .navigationTitle("Ricerca")
                .navigationBarTitleDisplayMode(.inline)
            }
            YeSettingsLink("Download", detail: "Brani scaricati per l'ascolto offline", systemImage: "arrow.down.circle.fill", color: .green) {
                YeDownloadsSettingsPage()
            }
            YeSettingsLink("Spazio e cache", detail: "Quanto occupa la cache, e svuotala", systemImage: "internaldrive.fill", color: .gray) {
                YeCacheSettingsPage()
            }
            YeSettingsLink("Aggiornamenti", detail: "Controlla, scarica, SideStore e AltStore", systemImage: "arrow.down.app.fill", color: .orange) {
                YeUpdatesSettingsPage()
            }
        }
    }
}

struct YeSettingsLink<Destination: View>: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    var systemImage: String
    var color: Color
    var destination: () -> Destination

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, systemImage: String, color: Color, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.color = color
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Barre e Liquid Glass

struct YeBarsSettingsPage: View {
    @AppStorage(YePrefs.chromeStyle) private var chromeRaw = ""
    @AppStorage(YePrefs.glassIntensity) private var intensity = 0.6
    @AppStorage(YePrefs.glassTopBar) private var glassTop = true
    @AppStorage(YePrefs.glassTabBar) private var glassTabBar = true
    @AppStorage(YePrefs.glassMiniPlayer) private var glassMini = true
    @AppStorage(YePrefs.glassButtons) private var glassButtons = true
    @AppStorage(YePrefs.tabBarMinimize) private var minimize = true
    @AppStorage(YePrefs.glassTintMode) private var tintMode = YeGlassTintMode.none.rawValue
    @AppStorage(YePrefs.glassTintHex) private var tintHex = "#8E5CF5"
    @AppStorage(YePrefs.glassTintStrength) private var tintStrength = 0.35

    private var style: YeChromeStyle { .resolve(chromeRaw) }

    private var tintColor: Binding<Color> {
        Binding(get: { Color(yeHex: tintHex) ?? .purple }, set: { tintHex = UIColor($0).yeHex })
    }

    var body: some View {
        Form {
            Section {
                // Scelta singola di sistema: spunta, colori e VoiceOver li gestisce iOS (prima era
                // una lista fatta a mano, con titoli e descrizioni tutti nel colore della tinta).
                Picker("Stile", selection: Binding(
                    get: { style },
                    set: { new in withAnimation(.snappy) { chromeRaw = new.rawValue } }
                )) {
                    ForEach(YeChromeStyle.allCases) { option in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                            Text(option.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        .tag(option)
                            .selectionDisabled(option == .native && !YeChromeStyle.nativeAvailable)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Stile")
            } footer: {
                Text(YeChromeStyle.nativeAvailable
                     ? "Apple Music usa la barra di sistema di iOS: il vetro lo gestisce iOS. Con \"Vetro personalizzato\" scegli tu intensità ed elementi."
                     : "Lo stile Apple Music richiede iOS 26.")
            }

            if style == .native {
                Section {
                    Toggle("Riduci la barra scorrendo", isOn: $minimize)
                } footer: {
                    Text("Come in Apple Music: scorrendo verso il basso la barra si rimpicciolisce e il mini player ci si affianca.")
                }
            }

            if style != .classic {
                Section {
                    GlassPreview()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Intensità Liquid Glass")
                            Spacer()
                            Text("\(Int(intensity * 100))%").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $intensity, in: 0...1) {
                            Text("Intensità Liquid Glass")
                        } minimumValueLabel: {
                            Image(systemName: "circle.fill").foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("A sinistra il vetro è più smerigliato e coprente, a destra più trasparente.")
                }
            }

            if style != .classic {
                Section {
                    Picker("Colore del vetro", selection: $tintMode) {
                        ForEach(YeGlassTintMode.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    if tintMode == YeGlassTintMode.custom.rawValue {
                        ColorPicker("Colore", selection: tintColor, supportsOpacity: false)
                    }
                    if tintMode != YeGlassTintMode.none.rawValue {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Intensità del colore")
                                Spacer()
                                Text("\(Int(tintStrength * 100))%").foregroundStyle(.secondary).monospacedDigit()
                            }
                            Slider(value: $tintStrength, in: 0.1...0.8)
                        }
                    }
                } header: {
                    Text("Colore del vetro")
                } footer: {
                    Text("Trasparente è il Liquid Glass classico. Con un colore il vetro viene tinto, come i pulsanti colorati di iOS. La barra di sistema dello stile Apple Music resta trasparente.")
                }
            }

            Section {
                Toggle("Barra in alto", isOn: $glassTop)
                    .disabled(style != .glass)
                Toggle("Barra delle schede", isOn: $glassTabBar)
                    .disabled(style != .glass)
                Toggle("Mini player", isOn: $glassMini)
                    .disabled(style != .glass)
                Toggle("Pulsanti e sezioni", isOn: $glassButtons)
                    .disabled(style == .classic)
            } header: {
                Text("Liquid Glass su")
            } footer: {
                Text("Spento, l'elemento diventa pieno, senza trasparenza. Barra in alto, schede e mini player si scelgono con \"Vetro personalizzato\".")
            }
        }
        .navigationTitle("Barre e Liquid Glass")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Anteprima del vetro su uno sfondo colorato, per vedere subito l'effetto dello slider.
private struct GlassPreview: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 14) {
                ForEach(["opticaldisc.fill", "house.fill", "square.stack.fill"], id: \.self) { symbol in
                    Image(systemName: symbol).font(.title3)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
            .yeGlassCapsule()
        }
        .frame(height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.vertical, 4)
    }
}

// MARK: - Schede

struct YeTabsSettingsPage: View {
    @AppStorage(YePrefs.hiddenTabs) private var hiddenRaw = ""
    @AppStorage(YePrefs.tabLabels) private var labels = true
    @AppStorage(YePrefs.searchPlacement) private var searchRaw = YeSearchPlacement.tab.rawValue
    @AppStorage(YePrefs.settingsTab) private var settingsTab = false
    @AppStorage(YePrefs.compactSections) private var compactSections = false
    @AppStorage(YePrefs.gridColumns) private var gridColumns = 2
    @AppStorage(YePrefs.eraCaptions) private var eraCaptions = true
    @AppStorage(YePrefs.trackerRowAddButton) private var rowAddButton = true

    private func binding(_ item: YeTabItem) -> Binding<Bool> {
        Binding(
            get: { !hiddenRaw.split(separator: ",").map(String.init).contains(item.rawValue) },
            set: { YeTabPrefs.setHidden(item, !$0) }
        )
    }

    var body: some View {
        Form {
            Section {
                Label("Tracker", systemImage: "opticaldisc.fill")
                    .badge(Text("Sempre"))
                Toggle(isOn: binding(.home)) { Label("Home", systemImage: "house.fill") }
                Toggle(isOn: binding(.library)) { Label("Libreria", systemImage: "square.stack.fill") }
                Toggle(isOn: $settingsTab) { Label("Impostazioni", systemImage: "gearshape.fill") }
            } header: {
                Text("Schede nella barra")
            } footer: {
                Text("Con le Impostazioni nella barra sparisce l'ingranaggio in alto nel Tracker.")
            }

            Section {
                Toggle("Nomi sotto le icone", isOn: $labels)
                Picker("Ricerca", selection: $searchRaw) {
                    ForEach(YeSearchPlacement.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } footer: {
                Text("\"In alto a destra\" mette la lente nella barra in alto di ogni scheda. La ricerca nel tracker resta sempre in cima alla pagina Tracker.")
            }

            Section("Tracker") {
                Picker("Selettore sezioni", selection: $compactSections) {
                    Text("Schede scorrevoli").tag(false)
                    Text("Menu compatto").tag(true)
                }
                Picker("Copertine per riga", selection: $gridColumns) {
                    ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle(isOn: $eraCaptions) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Info sotto le copertine")
                        Text("OG File, Full, Partial… Se non ci stanno, scorrono quando la griglia è ferma")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $rowAddButton) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pulsante + nelle righe dei brani")
                        Text("Aggiunge il brano a una playlist. Resta comunque nel menu ⋯")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    YeSectionsSettingsPage()
                } label: {
                    Text("Sezioni del tracker")
                }
            }
        }
        .navigationTitle("Schede")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Tema da foto

struct YePhotoThemePage: View {
    @AppStorage(YePrefs.photoTheme) private var photoTheme = false
    @AppStorage(YePrefs.photoBlur) private var blur = 0.35
    @AppStorage(YePrefs.photoDim) private var dim = 0.35
    @AppStorage(YePrefs.photoAccent) private var photoAccent = true
    @AppStorage(YePrefs.photoHalo) private var photoHalo = true
    @AppStorage(YePrefs.photoVersion) private var photoVersion = 0
    @State private var pick: PhotosPickerItem?
    @State private var loading = false
    @State private var editing = false
    @AppStorage(YePrefs.photoParallax) private var parallax = false

    var body: some View {
        Form {
            Section {
                if photoTheme, let image = YePhotoTheme.image(version: photoVersion) {
                    Button { editing = true } label: {
                        ZStack {
                            YePositionedPhoto(image: image, blur: blur * 0.5)
                            Color.black.opacity(dim)
                            VStack(spacing: 6) {
                                Text("Ye Player").font(.title2.bold())
                                Label("Tocca per posizionare", systemImage: "hand.pinch").font(.caption)
                            }
                            .foregroundStyle(.white)
                        }
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(YePressStyle())
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .fullScreenCover(isPresented: $editing) { YePhotoEditor(image: image) }
                }
                PhotosPicker(selection: $pick, matching: .images) { [photoTheme, loading] in
                    HStack {
                        Label(photoTheme ? "Cambia foto" : "Scegli una foto", systemImage: "photo")
                        if loading { Spacer(); ProgressView() }
                    }
                }
            } footer: {
                Text("La foto fa da sfondo a tutte le pagine. Si combina con il resto: colori dal brano, animazione, vetro.")
            }
            if photoTheme {
                Section {
                    VStack(alignment: .leading) {
                        Text("Sfocatura")
                        Slider(value: $blur, in: 0...1)
                    }
                    VStack(alignment: .leading) {
                        Text("Oscuramento")
                        Slider(value: $dim, in: 0...0.8)
                    }
                    Toggle("Effetto prospettiva", isOn: $parallax)
                    Toggle("Animazione sopra la foto", isOn: $photoHalo)
                    Toggle("Colore dell'app dalla foto", isOn: $photoAccent)
                } footer: {
                    Text("Sfocatura e oscuramento a zero e animazione spenta: solo la foto, nitida. Il colore dalla foto vale quando il colore dell'app è \"Scelto da te\".")
                }
                Section {
                    Button("Rimuovi la foto", role: .destructive) {
                        withAnimation { YePhotoTheme.remove() }
                        NotificationCenter.default.post(name: Notification.Name("BackgroundColorChanged"), object: nil)
                    }
                }
            }
        }
        .navigationTitle("Tema da foto")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pick) { _, item in
            guard let item else { return }
            loading = true
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await YePhotoTheme.save(data)
                    // Nuova foto: posizione da capo e subito l'editor.
                    let d = UserDefaults.standard
                    d.set(1.0, forKey: YePrefs.photoScale); d.set(0.0, forKey: YePrefs.photoOffsetX); d.set(0.0, forKey: YePrefs.photoOffsetY)
                    editing = true
                    NotificationCenter.default.post(name: Notification.Name("BackgroundColorChanged"), object: nil)
                }
                loading = false
                pick = nil
            }
        }
        .onChange(of: photoAccent) {
            NotificationCenter.default.post(name: Notification.Name("BackgroundColorChanged"), object: nil)
        }
    }
}

// MARK: - Player

struct YePlayerButtonsPage: View {
    @AppStorage(YePrefs.playerShowPrevious) private var previous = true
    @AppStorage(YePrefs.playerShowNext) private var next = true
    @AppStorage(YePrefs.playerShowShuffle) private var shuffle = true
    @AppStorage(YePrefs.playerShowRepeat) private var repeatMode = true
    @AppStorage(YePrefs.playerShowLike) private var like = true
    @AppStorage(YePrefs.playerShowQuality) private var quality = true
    @AppStorage(YePrefs.playerShowAirPlay) private var airPlay = true
    @AppStorage(YePrefs.playerShowQueue) private var queue = true
    @AppStorage(YePrefs.playerShowDownload) private var download = false
    @AppStorage(YePrefs.playerShowInfo) private var info = true
    @AppStorage(YePrefs.playerShowPlaylist) private var playlistButton = true
    @AppStorage(YePrefs.playerShowSource) private var sourceButton = false
    @AppStorage(YePrefs.qualityPlacement) private var qualityPlacement = YeQualityPlacement.artwork.rawValue
    @AppStorage(YePrefs.qualityFormat) private var qFormat = true
    @AppStorage(YePrefs.qualityBitrate) private var qKbps = true
    @AppStorage(YePrefs.qualitySampleRate) private var qRate = true
    @AppStorage(YePrefs.qualityBitDepth) private var qDepth = true
    @AppStorage(YePrefs.playerProgressStyle) private var progressStyle = YeProgressStyle.apple.rawValue
    @State private var settings = DeleteSettings.load()

    var body: some View {
        Form {
            Section {
                Picker("Barra di avanzamento", selection: $progressStyle) {
                    ForEach(YeProgressStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                YeProgressBar(style: YeProgressStyle(rawValue: progressStyle) ?? .apple, progress: 0.4, accent: .accentColor) { _ in }
                    .frame(height: 20)
                    .padding(.vertical, 8).padding(.horizontal, 6)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .allowsHitTesting(false)
            } header: {
                Text("Avanzamento")
            }
            Section {
                Picker("Badge", selection: $qualityPlacement) {
                    ForEach(YeQualityPlacement.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if qualityPlacement != YeQualityPlacement.hidden.rawValue {
                    YeQualityBadge(text: YeAudioQuality(format: "FLAC", kbps: 2116, sampleRate: 96000, bitDepth: 24)
                        .text(format: qFormat, kbps: qKbps, rate: qRate, depth: qDepth) ?? "—")
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Toggle("Formato", isOn: $qFormat)
                    Toggle("Bitrate (kbps)", isOn: $qKbps)
                    Toggle("Frequenza di campionamento", isOn: $qRate)
                    Toggle("Profondità in bit", isOn: $qDepth)
                }
            } header: {
                Text("Qualità audio")
            } footer: {
                Text("Letta dal file del brano. Gli MP3 e gli AAC non hanno una profondità in bit.")
            }
            Section {
                Toggle(isOn: $previous) { Label("Brano precedente", systemImage: "backward.fill") }
                Toggle(isOn: $next) { Label("Brano successivo", systemImage: "forward.fill") }
                Toggle(isOn: $shuffle) { Label("Casuale", systemImage: "shuffle") }
                Toggle(isOn: $repeatMode) { Label("Ripeti", systemImage: "repeat") }
            } header: {
                Text("Controlli")
            } footer: {
                Text("Gesti sulla copertina: scorri a sinistra o a destra per il brano successivo o precedente, in basso per chiudere il player, in alto per le informazioni del brano. Così puoi nascondere i pulsanti che non usi.")
            }
            Section {
                Toggle(isOn: $like) { Label("Mi piace", systemImage: "heart") }
                Toggle(isOn: $download) { Label("Scarica", systemImage: "arrow.down.circle") }
            } header: {
                Text("Sotto il titolo")
            } footer: {
                Text("Scarica salva il brano del tracker per l'ascolto offline.")
            }
            Section {
                Toggle(isOn: Binding(get: { settings.showLyricsButton }, set: { settings.showLyricsButton = $0; save() })) {
                    Label("Testi", systemImage: "quote.bubble")
                }
                Toggle(isOn: Binding(get: { settings.showSleepTimerButton }, set: { settings.showSleepTimerButton = $0; save() })) {
                    Label("Timer di spegnimento", systemImage: "moon.zzz")
                }
                Toggle(isOn: $airPlay) { Label("AirPlay e uscita audio", systemImage: "airplayaudio") }
                Toggle(isOn: $playlistButton) { Label("Aggiungi a playlist", systemImage: "plus") }
                Toggle(isOn: $sourceButton) { Label("Apri originale", systemImage: "arrow.up.right.square") }
                Toggle(isOn: $info) { Label("Informazioni sulla versione", systemImage: "info.circle") }
                Toggle(isOn: $queue) { Label("Prossimi brani", systemImage: "list.bullet") }
            } header: {
                Text("In basso")
            } footer: {
                Text("Apri originale apre in Safari la pagina del file sul tracker.")
            }
            Section {
                YeWidgetDiagnosticsView()
            } header: {
                Text("Widget")
            } footer: {
                Text("Dati per capire perché un widget non si aggiorna. \"widget last run\" dice quando il widget è partito l'ultima volta.")
            }
        }
        .navigationTitle("Player")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() {
        settings.save()
        NotificationCenter.default.post(name: .cosmosSettingsDidChange, object: nil)
    }
}

// MARK: - Icona

struct YeIconSettingsPage: View {
    private struct Option: Identifiable {
        var id: String { name ?? "auto" }
        var name: String?
        var title: LocalizedStringKey
        var preview: String
    }

    private let options = [
        Option(name: nil, title: "Automatica", preview: "AppLogo"),
        Option(name: "YeAltLight", title: "Chiara", preview: "YeAltLightPreview"),
        Option(name: "YeAltDark", title: "Scura", preview: "YeAltDarkPreview"),
        Option(name: "YeAltClearLight", title: "Vetro chiaro", preview: "YeAltClearLightPreview"),
        Option(name: "YeAltClearDark", title: "Vetro scuro", preview: "YeAltClearDarkPreview"),
        Option(name: "YeAltTinted", title: "Tinta", preview: "YeAltTintedPreview"),
    ]

    @State private var current = UIApplication.shared.alternateIconName
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 20)], spacing: 24) {
                ForEach(options) { option in
                    Button {
                        set(option.name)
                    } label: {
                        VStack(spacing: 8) {
                            Image(option.preview)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                                .overlay {
                                    if current == option.name {
                                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                                            .stroke(Color.accentColor, lineWidth: 3)
                                            .padding(-5)
                                    }
                                }
                            Text(option.title).font(.footnote.weight(current == option.name ? .semibold : .regular))
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(YePressStyle())
                }
            }
            .padding(20)
            Text("\"Automatica\" segue il tema del telefono (chiaro, scuro, vetro, tinta). Le altre restano fisse.")
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.horizontal, 24)
        }
        .navigationTitle("Icona dell'app")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Icona non cambiata", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func set(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons, name != current else { return }
        UIApplication.shared.setAlternateIconName(name) { err in
            Task { @MainActor in
                if let err { error = err.localizedDescription } else { current = name }
            }
        }
    }
}

// MARK: - Download

struct YeDownloadsSettingsPage: View {
    @State private var downloads = YeDownloadCenter.shared
    @State private var confirm = false
    @StateObject private var search = LibrarySearchState()
    // Ye Player: selezione multipla (Seleziona), eliminazione e aggiunta a playlist.
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmSelected = false
    @State private var playlistRequest: YePlaylistRequest?
    @AppStorage(YePrefs.downloadsWifiOnly) private var wifiOnly = false

    /// I brani scaricati, filtrati dalla ricerca (titolo, era, sezione).
    private var entries: [YeOffline.Entry] {
        _ = downloads.downloaded   // si aggiorna quando cambia l'elenco
        let q = search.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = search.yeFilter
        return YeOffline.entries.filter {
            yeMatches(q, $0.title, $0.era, $0.section)
                && (!filter.isActive || filter.matches(fileId: $0.id, extraSections: $0.section.isEmpty ? [] : [$0.section]))
        }
    }

    private var selecting: Bool { editMode.isEditing }

    private func play(_ entry: YeOffline.Entry) {
        Task {
            let all = YeOffline.entries
            let tracks = all.compactMap { try? DatabaseManager.shared.getTrack(byStableId: "yetracker:\($0.id)") }
            guard let track = try? DatabaseManager.shared.getTrack(byStableId: "yetracker:\(entry.id)") else { return }
            await PlayerEngine.shared.playTrack(track, queue: tracks)
        }
    }

    private func addToPlaylist(_ ids: [String]) {
        // Solo i brani presenti in libreria (lo sono tutti quelli scaricati dall'app).
        let stableIds = ids.map { "yetracker:\($0)" }
            .filter { (try? DatabaseManager.shared.getTrack(byStableId: $0)) != nil }
        guard !stableIds.isEmpty else { return }
        playlistRequest = YePlaylistRequest(stableIds: stableIds)
    }

    private func endSelection() {
        selection.removeAll()
        withAnimation { editMode = .inactive }
    }

    var body: some View {
        List(selection: $selection) {
            Section {
                LabeledContent("Brani scaricati", value: "\(downloads.downloaded.count)")
                LabeledContent("Spazio usato", value: ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file))
                if !downloads.progress.isEmpty {
                    LabeledContent("In corso", value: "\(downloads.progress.count)")
                }
            } footer: {
                Text("I file sono nell'app File, in \"Sul mio iPhone › Ye Player\", divisi per sezione ed era e con i nomi del tracker. I brani scaricati hanno il badge ⬇︎ nel tracker, in libreria e nella ricerca. Tieni premuto un brano o scorri verso sinistra per altre azioni.")
            }
            if !selecting {
                Section {
                    Toggle("Scarica solo con il Wi-Fi", isOn: $wifiOnly)
                } footer: {
                    Text("Senza Wi-Fi i download restano in attesa e partono quando torna.")
                }
            }
            // Ye Player: elenco dei brani scaricati, con la ricerca.
            if !downloads.downloaded.isEmpty {
                Section("Brani") {
                    let list = entries
                    if list.isEmpty {
                        ContentUnavailableView.search(text: search.text)
                    }
                    ForEach(list) { entry in
                        Button { if !selecting { play(entry) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).foregroundStyle(.primary).lineLimit(1)
                                Text([entry.era, entry.section].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .tag(entry.id)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { downloads.remove(entry.id) } label: {
                                Label("Elimina", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button { addToPlaylist([entry.id]) } label: {
                                Label("Aggiungi a playlist", systemImage: "plus")
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button { play(entry) } label: { Label("Riproduci", systemImage: "play") }
                            Button { addToPlaylist([entry.id]) } label: { Label("Aggiungi a playlist", systemImage: "plus") }
                            Link(destination: URL(string: "https://imgur.gg/f/\(entry.id)")!) {
                                Label("Apri originale", systemImage: "arrow.up.right.square")
                            }
                            Button(role: .destructive) { downloads.remove(entry.id) } label: {
                                Label("Elimina download", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            if !downloads.downloaded.isEmpty && !selecting {
                Section {
                    Button("Rimuovi tutti i download", role: .destructive) { confirm = true }
                        // Il pop-up di conferma compare vicino al pulsante, come nelle app di sistema.
                        .confirmationDialog("Rimuovere tutti i \(downloads.downloaded.count) brani scaricati?", isPresented: $confirm, titleVisibility: .visible) {
                            Button("Rimuovi", role: .destructive) { downloads.removeAll() }
                        }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .navigationTitle(selecting ? String(localized: "\(selection.count) selezionati") : String(localized: "Download"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !selecting {
                    YeFolderSearchButton(place: .downloads, state: search)
                }
            }
            if !downloads.downloaded.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "Fine" : "Seleziona") {
                        if selecting { endSelection() } else { withAnimation { editMode = .active } }
                    }
                    .fontWeight(selecting ? .semibold : .regular)
                }
            }
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        let all = Set(entries.map(\.id))
                        selection = selection == all ? [] : all
                    } label: {
                        Text(selection.count == entries.count && !entries.isEmpty ? LocalizedStringKey("Deseleziona tutti") : LocalizedStringKey("Seleziona tutti"))
                    }
                    Spacer()
                    Button { addToPlaylist(Array(selection)) } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityLabel(Text("Aggiungi a playlist"))
                    Button(role: .destructive) { confirmSelected = true } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(selection.isEmpty)
                    .accessibilityLabel(Text("Elimina"))
                    .confirmationDialog("Eliminare \(selection.count) download?", isPresented: $confirmSelected, titleVisibility: .visible) {
                        Button("Elimina", role: .destructive) {
                            selection.forEach { downloads.remove($0) }
                            endSelection()
                        }
                    } message: {
                        Text("Restano in libreria e nelle playlist e puoi riscaricarli quando vuoi.")
                    }
                }
            }
        }
        .sheet(item: $playlistRequest) { request in
            YeAddToPlaylistSheet(stableIds: request.stableIds) { endSelection() }
        }
        .yeFolderSearchField(.downloads, search, prompt: String(localized: "Cerca brani"))
    }
}
