import SwiftUI

/// Pagina di un'era: copertina, descrizione, Riproduci/Casuale e brani.
/// Due stili: "Immersiva" (i colori della copertina riempiono tutta la pagina, come gli album
/// di Apple Music) e "Classica" (lo sfondo animato del tema con un velo del colore della copertina).
struct TrackerEraView: View {
    var route: YeEraRoute
    @State private var model = TrackerModel.shared
    @State private var expanded = false
    /// Il nome dell'era è uscito in alto scorrendo: solo allora compare nella barra.
    @State private var scrolledPastName = false
    @State private var palette: PlayerPalette?
    @StateObject private var search = LibrarySearchState()
    private var query: String { search.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    @AppStorage(YePrefs.albumStyle) private var albumStyleRaw = YeAlbumStyle.immersive.rawValue
    @Environment(\.colorScheme) private var systemScheme

    private var immersive: Bool { YeAlbumStyle(rawValue: albumStyleRaw) != .classic }

    private var showsHeader: Bool { !search.isPresented && query.isEmpty && !search.yeFilter.isActive }
    private var showsBarTitle: Bool { scrolledPastName || !showsHeader }

    private var tab: YeTab? {
        if case .ready(_, let tab) = model.loads[route.sectionKey] { return tab }
        return nil
    }

    private var sectionLabel: String { yeSection(for: route.sectionKey).label }

    var body: some View {
        let era = route.era
        ScrollView {
            VStack(spacing: 16) {
                // Mentre si cerca l'intestazione (copertina, descrizione) si toglie: i risultati
                // partono subito sotto la barra di ricerca e non finiscono sotto la tastiera.
                if showsHeader {
                    header(era)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let tab {
                    // Ye Player: ricerca dei brani nell'album (titolo, titoli alternativi, crediti, note).
                    let all = YeTrackEntry.make(era.allTracks, prefix: era.id)
                    let byText = query.isEmpty ? all : all.filter { entry in
                        let t = entry.track
                        return yeMatches(query, t.title, t.name.raw, t.notes, t.era, (t.name.altTitles ?? []).joined(separator: " "), (t.name.credits ?? []).joined(separator: " "))
                    }
                    // Ye Player: filtri (scaricati, tipo, qualità) come su Android.
                    let filter = search.yeFilter
                    let shown = filter.isActive ? byText.filter { filter.matches($0.track, files: tab.fileMap, section: sectionLabel) } : byText
                    if shown.isEmpty {
                        ContentUnavailableView.search(text: query).padding(.top, 24)
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Le intestazioni delle sottosezioni: il primo brano di ogni gruppo.
                        let headings = Self.subsectionStarts(shown)
                        ForEach(shown) { entry in
                            let track = entry.track
                            if let sub = headings[entry.id] {
                                Text(sub).font(.title3.bold())
                                    .foregroundStyle(immersive ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                                    .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 4)
                            }
                            TrackRow(track: track, era: era, tab: tab, sectionKey: route.sectionKey,
                                     eraLabel: track.era.flatMap { $0 == era.name ? nil : $0 }) {
                                model.play(era.allTracks, era: era, tab: tab, start: track)
                            }
                            .yeEntrance()
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .yeTracksScrolling()
        // Copertina (12 + 250) e titolo: oltre, il nome nell'intestazione non si vede più.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 290 } action: { _, past in
            withAnimation(.easeInOut(duration: 0.2)) { scrolledPastName = past }
        }
        .modifier(YeSwipeActionsContainer())
        .background { background(era) }
        .navigationTitle(era.name)
        .navigationBarTitleDisplayMode(.inline)
        .yeFolderSearchField(.era, search, prompt: String(localized: "Cerca brani"))
        .toolbar {
            // Come negli album di Musica: in cima il nome sta già sotto la copertina. Nella barra
            // durante l'apertura finiva sotto i pulsanti della pagina prima, che si restringono.
            ToolbarItem(placement: .principal) {
                Text(era.name).font(.headline).lineLimit(1)
                    .opacity(showsBarTitle ? 1 : 0)
                    .accessibilityHidden(!showsBarTitle)
            }
            ToolbarItem(placement: .topBarTrailing) {
                YeFolderSearchButton(place: .era, state: search)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let tab { EraDownloadMenu(era: era, tab: tab, section: sectionLabel) }
                    Picker("Stile della pagina", selection: $albumStyleRaw) {
                        ForEach(YeAlbumStyle.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: { Image(systemName: "ellipsis") }
                // Sul vetro colorato della pagina immersiva il colore d'accento spariva.
                .tint(immersive ? .white : nil)
                .accessibilityLabel("Opzioni dell'era")
            }
        }
        // La pagina immersiva è scura come i colori della copertina: testo chiaro.
        .environment(\.colorScheme, immersive ? .dark : systemScheme)
        // Anche il titolo nella barra: con il tema chiaro restava nero sul colore scuro.
        .toolbarColorScheme(immersive ? .dark : nil, for: .navigationBar)
        .yeTopBar()
        .task(id: era.coverArt) {
            guard let local = await YeTrackerStore.shared.cover(for: era.coverArt),
                  let image = UIImage(contentsOfFile: local.path) else { return }
            let fallback = UIColor(Color(yeHex: era.color) ?? .gray)
            let result = await PlayerPalette.make(from: image, fallback: fallback)
            withAnimation(.easeInOut(duration: 0.5)) { palette = result }
        }
    }

    private static func subsectionStarts(_ entries: [YeTrackEntry]) -> [String: String] {
        var starts: [String: String] = [:]
        var previous: String?
        for entry in entries {
            if let sub = entry.track.subsection, sub != previous { starts[entry.id] = sub }
            previous = entry.track.subsection
        }
        return starts
    }

    @ViewBuilder
    private func background(_ era: YeEra) -> some View {
        if immersive {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [palette?.top ?? Color(yeHex: era.color) ?? .gray, palette?.bottom ?? .black],
                    startPoint: .top, endPoint: .bottom
                )
                // La copertina sfocata dietro l'intestazione, che sfuma nel colore della pagina.
                YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: 200) { Color.clear }
                .frame(height: 520)
                .blur(radius: 60, opaque: true)
                .clipped()
                .opacity(0.7)
                .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
            }
            .ignoresSafeArea()
        } else {
            ZStack(alignment: .top) {
                YeThemeBackdrop(line: HaloLine(for: .albumDetail))
                    .environment(\.yeBackdropPlace, .albums)
                LinearGradient(colors: [(palette?.glow ?? Color(yeHex: era.color) ?? .secondary).opacity(0.45), .clear],
                               startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            }
        }
    }

    private func header(_ era: YeEra) -> some View {
        let playable = tab.map { tab in era.allTracks.count { YeMediaCache.shared.files(of: $0, tab: tab).contains { $0.kind == .audio } } } ?? 0
        return VStack(spacing: 10) {
            YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: 260) {
                Rectangle().fill(Color(yeHex: era.color) ?? Color.secondary.opacity(0.2))
            }
            .frame(width: 250, height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
            .padding(.top, 12)

            VStack(spacing: 4) {
                Text(era.name).font(.title2.bold()).multilineTextAlignment(.center)
                ForEach(era.aka ?? [], id: \.self) {
                    Text($0).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Text("\(era.allTracks.count) brani · \(playable) riproducibili")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            // Margini come gli album di Apple Music: il testo non arriva ai bordi.
            .padding(.horizontal, 36)

            HStack(spacing: 12) {
                Button {
                    if let tab { model.play(era.allTracks, era: era, tab: tab) }
                } label: { Label("Riproduci", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button {
                    if let tab { model.play(era.allTracks, era: era, tab: tab, shuffle: true) }
                } label: { Label("Casuale", systemImage: "shuffle").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    // Neutro (fondo grigio, testo normale): col colore del tema si leggeva appena
                    // sulla pagina dell'era colorata.
                    .tint(.primary)
            }
            // Pulsanti pieni come in Musica: stanno nel contenuto, il vetro resta alle barre.
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(playable == 0)
            .padding(.horizontal, 20)
            .padding(.top, 4)

            if let description = era.description, !description.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(description).font(.callout).lineLimit(expanded ? nil : 3)
                    if expanded, let timeline = era.timeline, !timeline.isEmpty {
                        Text("Timeline").font(.subheadline.bold())
                        Text(timeline).font(.caption)
                    }
                    Text(expanded ? ("Meno" as LocalizedStringKey) : "Altro").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
            }
        }
    }
}

/// "Scarica tutti" e "Rimuovi i download" nel menu dell'era. In una vista sua: legge l'elenco dei
/// brani scaricati, e nella pagina dell'era la ridisegnava tutta a ogni download.
private struct EraDownloadMenu: View {
    var era: YeEra
    var tab: YeTab
    var section: String
    @State private var downloads = YeDownloadCenter.shared

    var body: some View {
        let files = era.allTracks.compactMap { track in
            YeMediaCache.shared.files(of: track, tab: tab).first { $0.kind == .audio }.map { (track, $0) }
        }
        let missing = files.filter { !downloads.downloaded.contains($0.1.id) }
        if !missing.isEmpty {
            Button {
                for (track, file) in missing {
                    downloads.download(file: file, track: track, era: era, section: section)
                }
            } label: { Label("Scarica tutti (\(missing.count))", systemImage: "arrow.down.circle") }
        }
        if missing.count < files.count {
            Button(role: .destructive) {
                for (_, file) in files where downloads.downloaded.contains(file.id) { downloads.remove(file.id) }
            } label: { Label("Rimuovi i download", systemImage: "trash") }
        }
    }
}

/// La rotella sul brano toccato mentre si prepara. In una vista sua: così un tocco non ridisegna
/// tutte le righe.
private struct PreparingSpinner: View {
    var fileId: String?
    @State private var model = TrackerModel.shared
    var body: some View {
        if let fileId, model.preparing == fileId { ProgressView().tint(.white) }
    }
}

/// Riga di un brano del tracker: copertina, titolo, crediti, etichette, stato del download e menu.
/// Un tocco riproduce; il menu (o la pressione prolungata) scarica e apre le informazioni della versione.
struct TrackRow: View {
    var track: YeTrack
    var era: YeEra
    var tab: YeTab
    var sectionKey: String
    var eraLabel: String?
    var onPlay: () -> Void
    @State private var downloads = YeDownloadCenter.shared
    @State private var showInfo = false
    @State private var viewer: YeViewerRequest?
    @State private var playlistRequest: YePlaylistRequest?
    @AppStorage(YePrefs.trackerRowAddButton) private var showAddButton = true

    var body: some View {
        let media = YeMediaCache.shared.files(of: track, tab: tab)
        let file = media.first { $0.kind == .audio }
        let playable = file != nil
        let state = file.map { downloads.state($0.id) } ?? .none
        let visual = media.filter { $0.kind == .video || $0.kind == .image }
        let hasVideo = visual.contains { $0.kind == .video }
        Button {
            if playable {
                onPlay()
            } else if let video = visual.first(where: { $0.kind == .video }), visual.count == 1 {
                // Solo un video: si apre subito nel player video.
                YeVideoPresenter.play(video.url, title: track.title, thumbnail: era.coverArt.flatMap(URL.init(string:)))
            } else if !visual.isEmpty {
                // Video o immagini senza audio: si aprono subito a schermo intero.
                viewer = YeViewerRequest(items: visual.map { YeViewerItem(file: $0, title: track.title) }, start: 0)
            } else {
                showInfo = true
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: 48)
                        .opacity(playable ? 1 : (visual.isEmpty ? 0.3 : 0.6))
                    PreparingSpinner(fileId: file?.id)
                    if !playable {
                        // Video, immagini oppure brano non disponibile (solo descrizione).
                        Image(systemName: hasVideo ? "play.rectangle.fill" : (visual.isEmpty ? "nosign" : "photo.fill"))
                            .font(.title3)
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                            .accessibilityLabel(hasVideo ? Text("Video") : (visual.isEmpty ? Text("Non disponibile") : Text("Immagini")))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(track.title).font(.body.weight(.medium)).lineLimit(2)
                            .foregroundStyle(playable || !visual.isEmpty ? .primary : .secondary)
                        if hasVideo {
                            Image(systemName: "play.rectangle.fill")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("Video")
                        }
                        if state == .downloaded {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("Scaricato")
                        }
                    }
                    let sub = [eraLabel, track.credits].compactMap { $0 }.joined(separator: " · ")
                    if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    YeChips(values: [track.quality, track.availableLength ?? track.releaseType, track.trackLength])
                }
                Spacer(minLength: 0)
                if case .downloading(let p) = state {
                    YeProgressRing(value: p).frame(width: 22, height: 22)
                        .onTapGesture { if let file { downloads.cancel(file.id) } }
                }
                if showAddButton, playable, let file {
                    Button { addToPlaylist(file) } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Aggiungi a playlist"))
                }
                Menu {
                    menuItems(file: file, state: state, playable: playable)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Altre azioni")
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menuItems(file: file, state: state, playable: playable) }
        // Scorrimenti laterali (attivi da iOS 27 grazie a swipeActionsContainer sulla pagina):
        // a destra "Aggiungi a playlist", a sinistra il download. Sono le stesse azioni del menu ⋯.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if playable, let file {
                Button { addToPlaylist(file) } label: { Label("Aggiungi a playlist", systemImage: "text.badge.plus") }
                    .tint(.accentColor)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let file {
                switch state {
                case .downloaded:
                    Button(role: .destructive) { downloads.remove(file.id) } label: {
                        Label("Rimuovi download", systemImage: "trash")
                    }
                case .downloading:
                    Button { downloads.cancel(file.id) } label: { Label("Annulla download", systemImage: "xmark.circle") }
                        .tint(.gray)
                case .none, .failed:
                    Button {
                        downloads.download(file: file, track: track, era: era, section: yeSection(for: sectionKey).label)
                    } label: { Label("Scarica", systemImage: "arrow.down.circle") }
                        .tint(.blue)
                }
            }
        }
        .fullScreenCover(item: $viewer) { YeMediaViewer(items: $0.items, start: $0.start) }
        .sheet(item: $playlistRequest) { YeAddToPlaylistSheet(stableIds: $0.stableIds) }
        .sheet(isPresented: $showInfo) {
            YeTrackInfoSheet(track: track, era: era, tab: tab, sectionKey: sectionKey)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    /// Mette il brano in libreria (se serve) e apre il selettore delle playlist.
    private func addToPlaylist(_ file: YeMediaFile) {
        Task {
            let section = yeSection(for: sectionKey).label
            if let id = await YeTrackerLibrary.stableIdForPlaylist(track: track, era: era, file: file, section: section) {
                playlistRequest = YePlaylistRequest(stableIds: [id])
            }
        }
    }

    @ViewBuilder
    private func menuItems(file: YeMediaFile?, state: YeDownloadCenter.State, playable: Bool) -> some View {
        if playable {
            Button(action: onPlay) { Label("Riproduci", systemImage: "play") }
        }
        if playable, let file {
            Button { addToPlaylist(file) } label: {
                Label("Aggiungi a playlist", systemImage: "plus")
            }
        }
        if let file {
            switch state {
            case .downloaded:
                Button(role: .destructive) { downloads.remove(file.id) } label: {
                    Label("Rimuovi download", systemImage: "trash")
                }
            case .downloading:
                Button { downloads.cancel(file.id) } label: { Label("Annulla download", systemImage: "xmark.circle") }
            case .none, .failed:
                Button {
                    downloads.download(file: file, track: track, era: era, section: yeSection(for: sectionKey).label)
                } label: {
                    Label(state == .failed ? "Riprova il download" : "Scarica", systemImage: "arrow.down.circle")
                }
            }
        }
        let videos = YeMediaCache.shared.files(of: track, tab: tab).filter { $0.kind == .video || $0.kind == .image }
        if !videos.isEmpty {
            Button {
                viewer = YeViewerRequest(items: videos.map { YeViewerItem(file: $0, title: track.title) }, start: 0)
            } label: {
                Label(videos.contains { $0.kind == .video } ? ("Guarda il video" as LocalizedStringKey) : "Mostra le immagini",
                      systemImage: videos.contains { $0.kind == .video } ? "play.rectangle" : "photo")
            }
        }
        Button { showInfo = true } label: { Label("Informazioni sulla versione", systemImage: "info.circle") }
        if let file {
            Link(destination: file.originalLink) { Label("Apri originale", systemImage: "arrow.up.right.square") }
            ShareLink(item: file.originalLink) { Label("Condividi link originale", systemImage: "square.and.arrow.up") }
        }
        if let link = track.externalLinks.first {
            ShareLink(item: link) { Label("Condividi link", systemImage: "link") }
        }
    }
}

/// Etichette (qualità, durata, tipo) in piccole capsule.
struct YeChips: View {
    var values: [String?]
    var body: some View {
        let items = values.compactMap { $0 }.filter { !$0.isEmpty }
        if !items.isEmpty {
            HStack(spacing: 4) {
                ForEach(items, id: \.self) {
                    Text($0).font(.caption2.weight(.medium)).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
        }
    }
}

struct YeProgressRing: View {
    var value: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.02, value))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: value)
            Image(systemName: "stop.fill").font(.system(size: 7)).foregroundStyle(.tint)
        }
        .accessibilityLabel("Download al \(Int(value * 100))%")
    }
}

/// Scheda con tutte le informazioni di una versione: titoli alternativi, crediti, note,
/// date, file originale, file disponibili (con download) e link.
struct YeTrackInfoSheet: View {
    var track: YeTrack
    var era: YeEra
    var tab: YeTab
    var sectionKey: String
    @State private var downloads = YeDownloadCenter.shared
    @State private var viewer: YeViewerRequest?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: 72)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.headline)
                            if let credits = track.name.credits, !credits.isEmpty {
                                Text(credits.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Text(track.era ?? era.name).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    YeChips(values: [track.quality, track.availableLength, track.releaseType, track.trackLength, track.bpm.map { "\($0) BPM" }])
                }

                if let alts = track.name.altTitles, !alts.isEmpty {
                    Section("Altri titoli") { ForEach(alts, id: \.self) { Text($0) } }
                }

                if let notes = track.notes, !notes.isEmpty {
                    Section("Descrizione") {
                        Text(notes).font(.callout).textSelection(.enabled)
                    }
                }

                let dates: [(String, String)] = [("Data del file", track.fileDate), ("Leak", track.leakDate), ("Uscita", track.releaseDate)]
                    .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
                if !dates.isEmpty || !(track.ogFilename ?? "").isEmpty {
                    Section("Dettagli") {
                        ForEach(dates, id: \.0) { LabeledContent(LocalizedStringKey($0.0), value: $0.1) }
                        if let og = track.ogFilename, !og.isEmpty {
                            LabeledContent("File originale") { Text(og).textSelection(.enabled).multilineTextAlignment(.trailing) }
                        }
                    }
                }

                let files = track.audioFiles(tab.fileMap)
                if !files.isEmpty {
                    Section("File audio") {
                        ForEach(files, id: \.id) { file in
                            HStack {
                                // Il nome del file apre la pagina originale in Safari.
                                Link(destination: file.originalLink) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "arrow.up.right.square").foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.fileName).font(.subheadline).lineLimit(2).foregroundStyle(.primary)
                                            Text([file.mime, file.size > 0 ? ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) : ""]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.borderless)
                                Spacer()
                                downloadButton(file)
                            }
                        }
                    }
                }

                // Video e immagini si aprono nel visualizzatore; i link esterni in Safari.
                YeMediaSections(links: track.links, files: tab.fileMap, title: track.title, viewer: $viewer, includeAudio: false)
            }
            .navigationTitle("Versione")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $viewer) { YeMediaViewer(items: $0.items, start: $0.start) }
    }

    @ViewBuilder
    private func downloadButton(_ file: YeMediaFile) -> some View {
        switch downloads.state(file.id) {
        case .downloaded:
            Button(role: .destructive) { downloads.remove(file.id) } label: {
                Image(systemName: "checkmark.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Scaricato, tocca per rimuovere")
        case .downloading(let p):
            YeProgressRing(value: p).frame(width: 24, height: 24)
                .onTapGesture { downloads.cancel(file.id) }
        case .none, .failed:
            Button {
                downloads.download(file: file, track: track, era: era, section: yeSection(for: sectionKey).label)
            } label: { Image(systemName: "arrow.down.circle").font(.title3) }
            .buttonStyle(.borderless)
            .accessibilityLabel("Scarica")
        }
    }
}

/// `swipeActionsContainer()` (iOS 27): attiva gli `swipeActions` delle righe anche fuori da una
/// `List`. Prima di iOS 27 non fa nulla e restano il menu ⋯ e il menu contestuale.
struct YeSwipeActionsContainer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.swipeActionsContainer()
        } else {
            content
        }
    }
}
