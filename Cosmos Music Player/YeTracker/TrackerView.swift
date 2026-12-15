import SwiftUI

/// Pagina di un'era: la usa la navigazione della scheda Tracker.
struct YeEraRoute: Hashable {
    var sectionKey: String
    var era: YeEra
}

/// Scheda Tracker: sezioni del tracker, griglia delle ere, ricerca.
struct TrackerView: View {
    @Binding var showSettings: Bool
    /// L'ingranaggio in alto (nascosto se le Impostazioni sono già una scheda).
    var showsSettingsButton = true
    @State private var model = TrackerModel.shared
    /// Posizione dello scorrimento: la legge solo la barra laterale, così la pagina non si
    /// ridisegna a ogni fotogramma mentre si scorre (era la causa degli scatti).
    @State private var scrollPosition = YeScrollFraction()
    @Namespace private var chipBubble
    /// Lo zoom di sistema dalla copertina di un'era alla sua pagina.
    @Namespace private var eraZoom
    @State private var scrubTarget: String?
    @State private var query = ""
    @AppStorage(YePrefs.compactSections) private var compactSections = false
    @AppStorage(YePrefs.gridColumns) private var gridColumns = 2
    @AppStorage(YeSectionPrefs.orderKey) private var sectionOrder = ""
    @AppStorage(YeSectionPrefs.hiddenKey) private var sectionHidden = ""

    /// Le sezioni visibili, nell'ordine scelto dall'utente.
    private var visibleSections: [YeSection] { YeSectionPrefs.visible(order: sectionOrder, hidden: sectionHidden) }
    @State private var viewModeTick = 0

    /// La vista (Album/Elenco) è ricordata per ogni sezione.
    private var viewMode: YeViewMode {
        YeViewMode(rawValue: UserDefaults.standard.string(forKey: YePrefs.viewMode(model.selected)) ?? "") ?? .album
    }

    private func toggleViewMode() {
        let next: YeViewMode = viewMode == .album ? .list : .album
        UserDefaults.standard.set(next.rawValue, forKey: YePrefs.viewMode(model.selected))
        viewModeTick += 1   // aggiorna la vista
    }

    /// Le ere della sezione aperta (per la barra di scorrimento veloce).
    private var currentEras: [YeEra] {
        if case .ready(let eras, _) = model.loads[model.selected] { return eras }
        return []
    }

    var body: some View {
        #if DEBUG
        let _ = YeRenderProbe.tick()
        #endif
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if compactSections { compactSelector } else { sectionPicker }
                    content
                }
                .padding(.bottom, 12)
            }
            // La barra di sistema era difficile da afferrare sopra le copertine: al suo posto
            // una barra di scorrimento veloce per ere, con la sua area di tocco dedicata.
            .scrollIndicators(currentEras.count > 6 && query.isEmpty ? .hidden : .automatic)
            // Trascina in giù per aggiornare, come nelle app di sistema (c'è anche "Aggiorna" nel menu ⋯).
            .refreshable { await model.refresh(model.selected) }
            .yeTracksScrolling()
            // Scorrimenti sulle righe della vista Elenco e dei risultati (iOS 27).
            .modifier(YeSwipeActionsContainer())
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                let range = geo.contentSize.height - geo.containerSize.height
                return range > 0 ? max(0, min(1, (geo.contentOffset.y + geo.contentInsets.top) / range)) : 0
            } action: { _, value in scrollPosition.value = value }
            .overlay(alignment: .trailing) {
                if currentEras.count > 6 && query.isEmpty {
                    YeEraScrubber(eras: currentEras, position: scrollPosition) { era in
                        proxy.scrollTo(era.id, anchor: .top)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .background(YeThemeBackdrop(line: HaloLine(for: .library)))
        .navigationTitle("Tracker")
        .toolbar {
            if showsSettingsButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Impostazioni")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if yeSection(for: model.selected).kind == .tracks {
                    Button { withAnimation(.snappy) { toggleViewMode() } } label: {
                        Image(systemName: viewMode == .album ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(viewMode == .album ? ("Mostra come elenco" as LocalizedStringKey) : "Mostra come album")
                }
                Menu {
                    Button { model.load(model.selected, force: true) } label: {
                        Label("Aggiorna", systemImage: "arrow.clockwise")
                    }
                    Picker("Selettore sezioni", selection: $compactSections) {
                        Label("Schede scorrevoli", systemImage: "rectangle.split.3x1").tag(false)
                        Label("Menu compatto", systemImage: "list.bullet.rectangle").tag(true)
                    }
                    Picker("Vista", selection: Binding(get: { viewMode }, set: { if $0 != viewMode { toggleViewMode() } })) {
                        Label("Album", systemImage: "square.grid.2x2").tag(YeViewMode.album)
                        Label("Elenco", systemImage: "list.bullet").tag(YeViewMode.list)
                    }
                    Section("Copertine per riga") {
                        // Una fila di numeri nel menu stesso, senza sottomenu.
                        Picker("Copertine per riga", selection: Binding(get: { gridColumns }, set: { v in withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { gridColumns = v } })) {
                            ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .pickerStyle(.palette)
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("Opzioni")
            }
        }
        .searchable(text: $query, prompt: "Cerca in \(yeSection(for: model.selected).label)")
        .yeSingleSearch()
        .navigationDestination(for: YeEraRoute.self) { route in
            TrackerEraView(route: route)
                .navigationTransition(.zoom(sourceID: route.era.id, in: eraZoom))
        }
        // Se la sezione aperta viene nascosta si passa alla prima visibile.
        .onChange(of: sectionHidden) {
            if !visibleSections.contains(where: { $0.key == model.selected }), let first = visibleSections.first {
                model.select(first.key)
            }
        }
        .task {
            model.start()
            #if DEBUG
            // -yeDebugVideo <url>: apre un video all'avvio, per provare player e rotazione.
            if let raw = UserDefaults.standard.string(forKey: "yeDebugVideo"), let url = URL(string: raw) {
                try? await Task.sleep(for: .seconds(2))
                YeVideoPresenter.play(url, title: "Video di prova")
            }
            #endif
        }
        .alert("Errore", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private var sectionPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visibleSections) { section in
                        let isSelected = section.key == model.selected
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { model.select(section.key) }
                        } label: {
                            HStack(spacing: 6) {
                                Text(section.emoji)
                                Text(section.label).fontWeight(isSelected ? .semibold : .regular)
                                if let n = model.counts[section.key] {
                                    Text("\(n)").foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary)).monospacedDigit()
                                }
                            }
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background {
                                // La bolla colorata scivola da una sezione all'altra.
                                if isSelected {
                                    Capsule().fill(.tint)
                                        .matchedGeometryEffect(id: "sectionBubble", in: chipBubble)
                                }
                            }
                            // Il vetro resta alle barre: nel contenuto un fondo pieno di sistema.
                            .background(isSelected ? AnyShapeStyle(.clear) : AnyShapeStyle(.fill.tertiary), in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(YePressStyle())
                        .id(section.key)
                    }
                    Menu { sectionMenuItems } label: { Image(systemName: "square.grid.3x3.fill") }
                        .menuOrder(.fixed)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Tutte le sezioni")
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
            .onChange(of: model.selected) { _, key in
                withAnimation { proxy.scrollTo(key, anchor: .center) }
            }
        }
    }

    /// Un unico pulsante con la sezione corrente: apre l'elenco di tutte le sezioni.
    /// Le sezioni come voci di un menu nativo, con quella aperta spuntata.
    @ViewBuilder
    private var sectionMenuItems: some View {
        // Toggle nel menu = voce con la spunta; il secondo Text diventa il sottotitolo.
        ForEach(visibleSections) { item in
            Toggle(isOn: Binding(
                get: { model.selected == item.key },
                set: { _ in withAnimation(.snappy) { model.select(item.key) } }
            )) {
                Text("\(item.emoji)  \(item.label)")
                if let n = model.counts[item.key] { Text("\(n) brani") }
            }
        }
    }

    /// Menu compatto: un menu nativo che si apre sul pulsante stesso, in alto a sinistra,
    /// con la sezione attuale spuntata e il numero di brani sotto il nome.
    /// Il pulsante sta nel contenuto che scorre, quindi niente vetro: il fondo pieno di sistema
    /// (`.bordered`). Il vetro resta alle barre. (Il menu sul titolo, `toolbarTitleMenu`, è stato
    /// provato: con il titolo grande di iOS 26 non si apre.)
    private var compactSelector: some View {
        let section = yeSection(for: model.selected)
        return HStack {
            Menu {
                sectionMenuItems
            } label: {
                HStack(spacing: 8) {
                    Text(section.emoji)
                    Text(section.label).font(.title3.bold())
                    if let n = model.counts[section.key] { Text("· \(n)").foregroundStyle(.secondary).monospacedDigit() }
                    Image(systemName: "chevron.up.chevron.down").font(.subheadline.bold())
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
            }
            .menuOrder(.fixed)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("Sezione \(section.label), cambia sezione")
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var content: some View {
        let section = yeSection(for: model.selected)
        if section.kind != .tracks {
            YeExtraSectionView(section: section, query: query)
                .id(section.key)
        } else {
            trackContent
        }
    }

    @ViewBuilder
    private var trackContent: some View {
        switch model.loads[model.selected] {
        case nil, .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 300)
        case .failed(let message):
            ContentUnavailableView {
                Label("Impossibile caricare il tracker", systemImage: "wifi.exclamationmark")
            } description: { Text(message) } actions: {
                Button("Riprova") { model.load(model.selected, force: true) }.buttonStyle(.borderedProminent)
            }
        case .ready(let eras, let tab):
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                indexed { TrackerSearchResults(index: $0, sectionKey: model.selected, query: query).id(model.selected) }
            } else if viewModeTick >= 0 && viewMode == .list {  // viewModeTick: ridisegna al cambio
                indexed { sectionList($0) }
            } else {
                eraGrid(eras, tab: tab)
            }
        }
    }

    /// Elenco e ricerca usano l'indice della sezione, preparato la prima volta che serve.
    @ViewBuilder
    private func indexed(@ViewBuilder _ content: (YeSectionIndex) -> some View) -> some View {
        if let index = model.indexes[model.selected] {
            content(index)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                .task(id: model.selected) { model.prepareIndex(model.selected) }
        }
    }

    private func eraGrid(_ eras: [YeEra], tab: YeTab) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Conteggio e, a destra, Riproduci e Casuale per tutta la sezione.
            HStack(spacing: 10) {
                Text("\(eras.count) ere · \(eras.reduce(0) { $0 + $1.allTracks.count }) brani")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                // Due pulsanti tondi della stessa misura (40 pt, quasi l'altezza del selettore
                // delle sezioni): Riproduci pieno nel colore del tema, Casuale con il fondo di sistema.
                Button {
                    model.play(eras.flatMap { era in era.allTracks.map { ($0, era) } }, tab: tab)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.tint))
                        .contentShape(Circle())
                }
                .buttonStyle(YePressStyle())
                .accessibilityLabel(Text("Riproduci tutto"))
                Button {
                    model.play(eras.flatMap { era in era.allTracks.map { ($0, era) } }, tab: tab, shuffle: true)
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.fill.tertiary, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(YePressStyle())
                .accessibilityLabel(Text("Riproduci in ordine casuale"))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
            let spacing: CGFloat = gridColumns >= 4 ? 10 : 14
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: gridColumns), spacing: gridColumns >= 4 ? 14 : 18) {
                ForEach(eras) { era in
                    NavigationLink(value: YeEraRoute(sectionKey: model.selected, era: era)) {
                        EraCard(era: era, columns: gridColumns, zoom: eraZoom)
                    }
                    .buttonStyle(YePressStyle())
                    .modifier(YeEntranceIf(enabled: gridColumns <= 2))
                    .id(era.id)
                }
            }
            // Margini uguali ai due lati: la barra delle ere sta nel margine destro.
            .padding(.horizontal, 20)
        }
    }

    /// Vista Elenco: tutti i brani della sezione, uno sotto l'altro, con le ere come intestazioni.
    private func sectionList(_ index: YeSectionIndex) -> some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(index.groups.count) ere · \(index.trackCount) brani · \(index.playableCount) riproducibili")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button { model.play(index.pairs, tab: index.tab) } label: {
                        Label("Riproduci", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { model.play(index.pairs, tab: index.tab, shuffle: true) } label: {
                        Label("Casuale", systemImage: "shuffle").lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    // Testo nero o bianco, come nella pagina dell'era: col colore del tema si leggeva male.
                    .tint(.primary)
                }
                .controlSize(.large)
                .buttonBorderShape(.capsule)
                .disabled(index.playableCount == 0)
            }
            .padding(.horizontal).padding(.bottom, 6)
            ForEach(index.groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        TrackRow(track: entry.track, era: group.era, tab: index.tab, sectionKey: model.selected, eraLabel: nil) {
                            model.play(index.pairs, tab: index.tab, start: entry.track)
                        }
                    }
                } header: {
                    EraListHeader(era: group.era).id(group.era.id)
                }
            }
        }
    }
}

/// Risultati della ricerca nella sezione. Il filtro gira fuori dal main, 150 ms dopo l'ultima
/// lettera; i risultati di prima restano finché arrivano i nuovi.
private struct TrackerSearchResults: View {
    var index: YeSectionIndex
    var sectionKey: String
    var query: String
    @State private var results: [YeSectionIndex.Result]?

    private struct Request: Hashable { var query: String; var version: UUID }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let results {
                Text("\(results.count) risultati").font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                ForEach(results) { result in
                    TrackRow(track: result.entry.track, era: result.era, tab: index.tab, sectionKey: sectionKey,
                             eraLabel: result.entry.track.era ?? result.era.name) {
                        TrackerModel.shared.play(
                            results.filter { $0.era.id == result.era.id }.map(\.entry.track),
                            era: result.era, tab: index.tab, start: result.entry.track
                        )
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .task(id: Request(query: query, version: index.version)) {
            if results != nil {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            let found = await Task.detached(priority: .userInitiated) { [index, query] in index.search(query) }.value
            guard !Task.isCancelled else { return }
            results = found
        }
    }
}

struct EraCard: View {
    var era: YeEra
    var columns: Int = 2
    /// Lo zoom verso la pagina dell'era parte dalla sola copertina: con tutta la scheda anche il
    /// titolo si ingrandiva e passava, doppio, sopra la pagina.
    var zoom: Namespace.ID
    @AppStorage(YePrefs.eraCaptions) private var showCaption = true

    /// Angoli più tondi sulle copertine grandi, come le griglie di Apple Music.
    private var radius: CGFloat { [1: 22, 2: 16, 3: 12, 4: 10, 5: 8][columns] ?? 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: columns >= 4 ? 4 : 6) {
            // Copertina quadrata: riempie il riquadro senza uscirne.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ZStack {
                        Rectangle().fill(Color(yeHex: era.color) ?? Color.secondary.opacity(0.2))
                        Text(String(era.name.prefix(2)).uppercased())
                            .font(.system(size: columns >= 4 ? 18 : 40, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(yeHex: era.textColor) ?? .primary)
                        YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: [1: 420, 2: 220, 3: 150, 4: 110, 5: 90][columns] ?? 200) { Color.clear }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .matchedTransitionSource(id: era.id, in: zoom) { $0.clipShape(.rect(cornerRadius: radius, style: .continuous)) }
                // L'ombra costa molto con tante copertine a schermo: solo nelle griglie larghe.
                .shadow(color: .black.opacity(columns <= 2 ? 0.12 : 0), radius: columns <= 2 ? 8 : 0, y: columns <= 2 ? 4 : 0)

            VStack(alignment: .leading, spacing: 1) {
                Text(era.name)
                    .font(columns >= 4 ? .caption.weight(.semibold) : (columns == 1 ? .title3.weight(.semibold) : .subheadline.weight(.semibold)))
                    .lineLimit(columns >= 4 ? 1 : 2)
                    .foregroundStyle(.primary)
                if columns <= 3 && showCaption {
                    // Tutte le informazioni: se non ci stanno, a griglia ferma la riga scorre piano.
                    let stats = era.statsSummary(max: 6)
                    YeMarqueeText(text: stats.isEmpty ? String(localized: "\(era.allTracks.count) brani") : stats)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }
}


/// Intestazione di un'era nella vista Elenco.
struct EraListHeader: View {
    var era: YeEra
    var body: some View {
        HStack(spacing: 12) {
            YeRemoteImage(url: era.coverArt.flatMap(URL.init(string:)), maxPoints: 44) { Color(yeHex: era.color) ?? Color.secondary.opacity(0.2) }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(era.name).font(.headline).lineLimit(1)
                Text("\(era.allTracks.count) brani").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .yeGlassBackground(cornerRadius: 18)
        .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
    }
}

/// Elenco di tutte le sezioni (selettore compatto e pulsante "tutte le sezioni").
struct SectionSheet: View {
    var selected: String
    var counts: [String: Int]
    var onSelect: (String) -> Void
    @AppStorage(YeSectionPrefs.orderKey) private var sectionOrder = ""
    @AppStorage(YeSectionPrefs.hiddenKey) private var sectionHidden = ""
    @State private var editing = false

    var body: some View {
        NavigationStack {
            Group {
                if editing {
                    YeSectionsEditor(counts: counts)
                        .transition(.opacity)
                } else {
                    let visible = YeSectionPrefs.visible(order: sectionOrder, hidden: sectionHidden)
                    let tracks = visible.filter { $0.kind == .tracks }
                    let extras = visible.filter { $0.kind != .tracks }
                    List {
                        if !tracks.isEmpty {
                            Section("Brani") { ForEach(tracks) { row($0) } }
                        }
                        if !extras.isEmpty {
                            Section("Extra") { ForEach(extras) { row($0) } }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle("Sezioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editing ? "Fine" : "Modifica") {
                        withAnimation(.smooth(duration: 0.25)) { editing.toggle() }
                    }
                    .fontWeight(editing ? .semibold : .regular)
                }
            }
        }
    }

    private func row(_ section: YeSection) -> some View {
        Button { onSelect(section.key) } label: {
            HStack(spacing: 12) {
                Text(section.emoji).font(.title3)
                VStack(alignment: .leading) {
                    Text(section.label).font(.body.weight(section.key == selected ? .semibold : .regular))
                    if let n = counts[section.key] {
                        Text(section.kind == .tracks ? ("\(n) brani" as LocalizedStringKey) : "\(n) voci").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if section.key == selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .foregroundStyle(.primary)
    }
}


/// Barra di scorrimento veloce sul bordo destro: si tiene premuta e si trascina per saltare
/// da un'era all'altra, con un'etichetta che mostra copertina e nome (come l'indice di Contatti
/// e la barra di scorrimento di Apple Music). Ha una sua area di tocco, così non finisce sulle copertine.
@MainActor
@Observable
final class YeScrollFraction {
    var value: CGFloat = 0
}

struct YeEraScrubber: View {
    var eras: [YeEra]
    var position: YeScrollFraction
    private var fraction: CGFloat { position.value }
    var onSelect: (YeEra) -> Void
    @State private var dragging: Int?
    @State private var dragY: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let thumbH: CGFloat = 44
            let y = dragging != nil ? dragY : fraction * (h - thumbH) + thumbH / 2
            ZStack(alignment: .topTrailing) {
                Color.clear.contentShape(Rectangle())
                Capsule()
                    .fill(dragging != nil ? Color.accentColor : Color.secondary.opacity(0.55))
                    .frame(width: dragging != nil ? 6 : 4, height: thumbH)
                    .position(x: geo.size.width - 6, y: min(max(y, thumbH / 2), h - thumbH / 2))
                if let i = dragging, eras.indices.contains(i) {
                    HStack(spacing: 8) {
                        YeRemoteImage(url: eras[i].coverArt.flatMap(URL.init(string:)), maxPoints: 34) { Color(yeHex: eras[i].color) ?? .secondary }
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Text(eras[i].name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
                    .yeGlassBackground(cornerRadius: 14)
                    .fixedSize()
                    .position(x: -96, y: min(max(dragY, 30), h - 30))
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragY = min(max(value.location.y, 0), h)
                        let index = min(eras.count - 1, max(0, Int(dragY / h * CGFloat(eras.count))))
                        if index != dragging {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.snappy(duration: 0.15)) { dragging = index }
                            onSelect(eras[index])
                        }
                    }
                    .onEnded { _ in withAnimation(.smooth) { dragging = nil } }
            )
        }
        .frame(width: 20)
        .accessibilityElement()
        .accessibilityLabel("Scorrimento veloce per era")
        .accessibilityAdjustableAction { direction in
            let current = Int(fraction * CGFloat(eras.count - 1))
            let next = direction == .increment ? min(eras.count - 1, current + 1) : max(0, current - 1)
            onSelect(eras[next])
        }
    }
}


/// Animazione d'ingresso solo dove non rallenta lo scorrimento.
struct YeEntranceIf: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.yeEntrance() } else { content }
    }
}


#if DEBUG
/// Solo per le prove: conta quante volte la pagina del Tracker viene ridisegnata.
enum YeRenderProbe {
    nonisolated(unsafe) static var count = 0
    static func tick() {
        count += 1
        if UserDefaults.standard.bool(forKey: "yeRenderProbe") { print("🧪 TrackerView body #\(count)") }
    }
}
#endif
