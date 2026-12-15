import SwiftUI

/// Ye Player: filtri delle ricerche per i brani del tracker, come su Android: scaricati, sezioni,
/// tipo (OG File, Full, Tagged…) e qualità. Dentro un gruppo basta una delle voci scelte (Best Of
/// *o* Special), fra gruppi diversi servono tutte (Best Of *e* Full). Si usano nella ricerca
/// generale e in quella dentro album, era, playlist, brani piaciuti e download.
struct YeSearchFilter: Equatable {
    var downloaded = false
    var sections: Set<String> = []
    var types: Set<String> = []
    var qualities: Set<String> = []

    var isActive: Bool { downloaded || !sections.isEmpty || !types.isEmpty || !qualities.isEmpty }
    /// Sezioni, tipo e qualità si ricavano dalle sezioni del tracker caricate.
    var needsTrackerData: Bool { !sections.isEmpty || !types.isEmpty || !qualities.isEmpty }

    static let typeOrder = ["OG File", "Full", "Tagged", "Partial", "Snippet", "Stem Bounce", "Beat Only"]
    static let qualityOrder = ["Lossless", "CD Quality", "High Quality", "Low Quality", "Recording"]

    /// Un brano della libreria.
    @MainActor func matches(_ track: Track) -> Bool {
        let fileId = track.stableId.hasPrefix("yetracker:") ? String(track.stableId.dropFirst("yetracker:".count)) : nil
        return matches(fileId: fileId, extraSections: track.genre.map { [$0] } ?? [])
    }

    /// Un brano del tracker (nella pagina di un'era o di un album).
    @MainActor func matches(_ track: YeTrack, files: [String: YeFile], section: String) -> Bool {
        let fileIds = track.audioFiles(files).map(\.id)
        guard !fileIds.isEmpty else { return !isActive }
        if !types.isEmpty, !types.contains(track.availableLength ?? track.releaseType ?? "") { return false }
        if !qualities.isEmpty, !qualities.contains(track.quality ?? "") { return false }
        var lite = self
        lite.types = []; lite.qualities = []
        return fileIds.contains { lite.matches(fileId: $0, extraSections: [section]) }
    }

    /// Un file del tracker per id (es. un download).
    @MainActor func matches(fileId: String?, extraSections: Set<String> = []) -> Bool {
        if downloaded {
            guard let fileId, YeDownloadCenter.shared.state(fileId) == .downloaded else { return false }
        }
        guard needsTrackerData else { return true }
        guard let fileId else { return false }
        let tag = YeTrackTagIndex.tags()[fileId]
        if !sections.isEmpty {
            let trackSections = (tag?.sections ?? []).union(extraSections)
            guard !trackSections.isDisjoint(with: sections) else { return false }
        }
        if !types.isEmpty {
            guard let type = tag?.type, types.contains(type) else { return false }
        }
        if !qualities.isEmpty {
            guard let quality = tag?.quality, qualities.contains(quality) else { return false }
        }
        return true
    }
}

/// Un filtro come gettone nel campo di ricerca di sistema (`.searchable` con `tokens`), come in
/// Foto e Mail: si aggiunge dai suggerimenti e si toglie con il tasto cancella.
struct YeFilterToken: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable { case downloaded, section, type, quality }
    var kind: Kind
    /// Il valore salvato nel filtro (nome della sezione, tipo o qualità).
    var value: String
    /// Il testo del gettone (per le sezioni con l'emoji davanti).
    var label: String
    var symbol: String?
    var id: String { kind.rawValue + ":" + value }
}

extension YeSearchFilter {
    /// I filtri attivi come gettoni, nell'ordine dei chip di prima.
    @MainActor var tokens: [YeFilterToken] {
        Self.allTokens().filter { contains($0) }
    }

    func contains(_ token: YeFilterToken) -> Bool {
        switch token.kind {
        case .downloaded: return downloaded
        case .section: return sections.contains(token.value)
        case .type: return types.contains(token.value)
        case .quality: return qualities.contains(token.value)
        }
    }

    /// Rifà il filtro dai gettoni rimasti nel campo.
    mutating func set(tokens: [YeFilterToken]) {
        downloaded = tokens.contains { $0.kind == .downloaded }
        sections = Set(tokens.filter { $0.kind == .section }.map(\.value))
        types = Set(tokens.filter { $0.kind == .type }.map(\.value))
        qualities = Set(tokens.filter { $0.kind == .quality }.map(\.value))
    }

    /// Tutti i filtri possibili, nello stesso ordine dei chip: scaricati, sezioni, tipo, qualità.
    @MainActor static func allTokens(showSections: Bool = true) -> [YeFilterToken] {
        var list = [YeFilterToken(kind: .downloaded, value: "downloaded",
                                  label: String(localized: "Scaricati"), symbol: "arrow.down.circle")]
        if showSections {
            list += yeSections.filter { $0.kind == .tracks }.map {
                YeFilterToken(kind: .section, value: $0.label, label: "\($0.emoji) \($0.label)")
            }
        }
        list += typeOrder.map { YeFilterToken(kind: .type, value: $0, label: $0) }
        list += qualityOrder.map { YeFilterToken(kind: .quality, value: $0, label: $0) }
        return list
    }
}

/// Stato della ricerca generale, condiviso tra la scheda Ricerca e la TabView: con la barra di
/// sistema di iOS 26/27 il campo sta nella barra delle schede, quindi `.searchable` va sulla
/// TabView e la pagina dei risultati legge testo, categoria e filtri da qui.
@MainActor @Observable
final class YeSearchModel {
    static let shared = YeSearchModel()
    var text = ""
    var filter = YeSearchFilter()
    var category: SearchView.SearchCategory = .all
    /// I filtri di Ye Player valgono per i brani: solo in Tutto e Brani, come i chip di prima.
    var tokensApply: Bool { category == .all || category == .songs }
}

/// Campo di ricerca di sistema con categorie (ambiti) e filtri (gettoni). `active` = false lascia
/// la vista com'è: il campo va messo in un solo punto (TabView oppure pagina).
struct YeSearchField: ViewModifier {
    var active: Bool
    var prompt: String
    /// Sulla TabView: la ricerca si attiva selezionando la scheda Ricerca (come in Musica).
    var activatesOnSearchTab = false
    @Bindable private var search = YeSearchModel.shared

    func body(content: Content) -> some View {
        if active {
            content
                .searchable(
                    text: $search.text,
                    // Si scrive solo se i gettoni cambiano davvero: SwiftUI rimanda indietro gli stessi
                    // gettoni a ogni aggiornamento, e con @Observable ogni scrittura ridisegna (era un
                    // ciclo infinito che bloccava l'app).
                    tokens: Binding(get: { search.filter.tokens }, set: { new in
                        var updated = search.filter
                        updated.set(tokens: new)
                        if updated != search.filter { search.filter = updated }
                    }),
                    // Niente suggerimenti: a campo vuoto coprirebbero le ricerche recenti e la pagina
                    // Sfoglia. I filtri si scelgono dal menu Filtri (YeSearchFilterMenu) e qui
                    // compaiono come gettoni, che si tolgono con il tasto cancella.
                    suggestedTokens: .constant([]),
                    prompt: Text(prompt)
                ) { token in
                    if let symbol = token.symbol {
                        Label(token.label, systemImage: symbol)
                    } else {
                        Text(token.label)
                    }
                }
                .searchScopes($search.category, activation: .onSearchPresentation) {
                    ForEach(SearchView.SearchCategory.allCases, id: \.self) { category in
                        Text(category.localizedString).tag(category)
                    }
                }
                .modifier(YeTabSearchActivation(enabled: activatesOnSearchTab))
        } else {
            content
        }
    }
}

/// Menu di sistema per i filtri di Ye Player (sopra i risultati, dove prima c'erano i chip):
/// spunte di iOS, gruppi separati. I filtri scelti diventano gettoni nel campo di ricerca.
struct YeSearchFilterMenu: View {
    @Binding var filter: YeSearchFilter

    var body: some View {
        Menu {
            toggle(.init(kind: .downloaded, value: "downloaded", label: String(localized: "Scaricati"), symbol: "arrow.down.circle"))
            Section(String(localized: "Sezioni")) {
                ForEach(YeSearchFilter.allTokens().filter { $0.kind == .section }) { toggle($0) }
            }
            Section(String(localized: "Tipo")) {
                ForEach(YeSearchFilter.allTokens().filter { $0.kind == .type }) { toggle($0) }
            }
            Section(String(localized: "Qualità")) {
                ForEach(YeSearchFilter.allTokens().filter { $0.kind == .quality }) { toggle($0) }
            }
            if filter.isActive {
                Divider()
                Button(String(localized: "Togli i filtri"), systemImage: "xmark.circle", role: .destructive) {
                    filter = YeSearchFilter()
                }
            }
        } label: {
            let count = filter.tokens.count
            Label(count > 0 ? String(localized: "Filtri (\(count))") : String(localized: "Filtri"),
                  systemImage: count > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .menuActionDismissBehavior(.disabled)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }

    private func toggle(_ token: YeFilterToken) -> some View {
        Toggle(isOn: Binding(
            get: { filter.contains(token) },
            set: { on in
                var tokens = filter.tokens.filter { $0.id != token.id }
                if on { tokens.append(token) }
                filter.set(tokens: tokens)
            }
        )) {
            if let symbol = token.symbol { Label(token.label, systemImage: symbol) } else { Text(token.label) }
        }
    }
}

/// `tabViewSearchActivation(.searchTabSelection)`: la scheda con ruolo ricerca diventa il campo
/// nella barra delle schede quando la si seleziona (documentazione Apple, TabView + searchable).
struct YeTabSearchActivation: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled, #available(iOS 26.0, *) {
            content.tabViewSearchActivation(.searchTabSelection)
        } else {
            content
        }
    }
}

/// Tipo, qualità e sezioni di ogni file del tracker, letti dalle sezioni caricate. I brani in
/// libreria non hanno questi dati: si ricostruiscono qui e si aggiornano quando si carica una sezione.
@MainActor
enum YeTrackTagIndex {
    struct Tag {
        var type: String?
        var quality: String?
        var sections: Set<String>
    }

    private static var cache: [String: Tag] = [:]
    private static var builtFor: Set<String> = []

    /// Legge `TrackerModel.loads`, quindi una vista che la usa si aggiorna quando arrivano le sezioni.
    static func tags() -> [String: Tag] {
        var ready: [(String, [YeEra], YeTab)] = []
        for (key, load) in TrackerModel.shared.loads {
            if case .ready(let eras, let tab) = load { ready.append((key, eras, tab)) }
        }
        let keys = Set(ready.map(\.0))
        guard keys != builtFor else { return cache }
        var index: [String: Tag] = [:]
        for (key, eras, tab) in ready {
            let label = yeSection(for: key).label
            for era in eras {
                for track in era.allTracks {
                    for file in track.audioFiles(tab.fileMap) {
                        var tag = index[file.id] ?? Tag(type: track.availableLength ?? track.releaseType, quality: track.quality, sections: [])
                        tag.sections.insert(label)
                        index[file.id] = tag
                    }
                }
            }
        }
        cache = index
        builtFor = keys
        return index
    }

    /// Carica (dalla copia salvata, se c'è) tutte le sezioni con brani, per avere tutti i dati.
    static func loadAllSections() {
        for section in yeSections where section.kind == .tracks {
            TrackerModel.shared.load(section.key)
        }
    }

    /// true finché qualche sezione con brani si sta ancora caricando.
    static var isLoading: Bool {
        yeSections.contains { section in
            guard section.kind == .tracks, let load = TrackerModel.shared.loads[section.key] else { return false }
            if case .loading = load { return true }
            return false
        }
    }
}

/// Le due file di filtri, come su Android: Scaricati e sezioni, poi tipo e qualità.
/// `showSections: false` dove la sezione è già quella della pagina (dentro un'era del tracker).
struct YeSearchFilterChips: View {
    @Binding var filter: YeSearchFilter
    var showSections = true
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.s) {
            ShelfScrollView {
                HStack(spacing: Design.Spacing.s) {
                    chip(title: String(localized: "Scaricati"), systemImage: "arrow.down.circle", isOn: filter.downloaded) {
                        filter.downloaded.toggle()
                    }
                    if showSections {
                        ForEach(yeSections.filter { $0.kind == .tracks }, id: \.key) { section in
                            chip(title: "\(section.emoji) \(section.label)", systemImage: nil, isOn: filter.sections.contains(section.label)) {
                                filter.sections.formSymmetricDifference([section.label])
                            }
                        }
                    }
                    if !showSections {
                        typeAndQualityChips
                    }
                }
                .pagePadding()
            }
            .clipsShelfSides()
            if showSections {
                ShelfScrollView {
                    HStack(spacing: Design.Spacing.s) { typeAndQualityChips }
                        .pagePadding()
                }
                .clipsShelfSides()
            }
            if showSections && filter.needsTrackerData && YeTrackTagIndex.isLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Carico le sezioni del tracker…").font(.caption).foregroundStyle(.secondary)
                }
                .pagePadding()
            }
        }
        .onChange(of: filter.needsTrackerData) { _, needs in
            // Dentro un'era tipo e qualità sono già nei brani mostrati: niente da caricare.
            if needs, showSections { YeTrackTagIndex.loadAllSections() }
        }
    }

    @ViewBuilder
    private var typeAndQualityChips: some View {
        ForEach(YeSearchFilter.typeOrder, id: \.self) { type in
            chip(title: type, systemImage: nil, isOn: filter.types.contains(type)) {
                filter.types.formSymmetricDifference([type])
            }
        }
        ForEach(YeSearchFilter.qualityOrder, id: \.self) { quality in
            chip(title: quality, systemImage: nil, isOn: filter.qualities.contains(quality)) {
                filter.qualities.formSymmetricDifference([quality])
            }
        }
    }

    private func chip(title: String, systemImage: String?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { action() }
        } label: {
            HStack(spacing: 5) {
                if isOn { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                else if let systemImage { Image(systemName: systemImage).font(.caption.weight(.semibold)) }
                Text(title)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .padding(.horizontal, Design.Spacing.m)
            .frame(minHeight: 30)
            .background(isOn ? theme.accent : SurfaceColor.control, in: Capsule())
            .overlay(Capsule().strokeBorder(Color(.separator).opacity(isOn ? 0 : 0.5), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
