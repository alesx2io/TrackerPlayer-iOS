import Charts
import SwiftUI

// MARK: - Playlist automatiche

/// Playlist che si riempiono da sole, con le stesse regole di Android.
enum YeAutoPlaylist: String, CaseIterable, Identifiable {
    case topPlayed, recentlyPlayed, forgotten, newGems

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .topPlayed: "Più ascoltati"
        case .recentlyPlayed: "Ascoltati di recente"
        case .forgotten: "Preferiti dimenticati"
        case .newGems: "Nuove gemme"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .topPlayed: "I brani che ascolti di più"
        case .recentlyPlayed: "Gli ultimi brani che hai ascoltato"
        case .forgotten: "Brani piaciuti che non senti da un mese"
        case .newGems: "Aggiunti da poco e ascoltati poco"
        }
    }

    var symbol: String {
        switch self {
        case .topPlayed: "flame.fill"
        case .recentlyPlayed: "clock.arrow.circlepath"
        case .forgotten: "heart.slash.fill"
        case .newGems: "sparkles"
        }
    }

    private static let limit = 100

    @MainActor
    func tracks() -> [Track] {
        let log = ListeningLog.shared
        let db = DatabaseManager.shared
        var plays: [String: Int] = log.lifetime.mapValues(\.plays)
        var last: [String: Date] = log.lifetime.compactMapValues(\.lastPlayed)
        for event in log.events where !event.isSkip {
            plays[event.id, default: 0] += 1
            last[event.id] = max(last[event.id] ?? .distantPast, event.at)
        }
        let ids: [String]
        switch self {
        case .topPlayed:
            ids = plays.filter { $0.value > 0 }.sorted { ($0.value, last[$0.key] ?? .distantPast) > ($1.value, last[$1.key] ?? .distantPast) }.map(\.key)
        case .recentlyPlayed:
            ids = last.sorted { $0.value > $1.value }.map(\.key)
        case .forgotten:
            let month = Date().addingTimeInterval(-30 * 86_400)
            ids = ((try? db.getFavorites()) ?? []).filter { (last[$0] ?? .distantPast) < month }
                .sorted { (last[$0] ?? .distantPast) < (last[$1] ?? .distantPast) }
        case .newGems:
            let all = (try? db.getTracksPaginated(limit: 100_000, offset: 0)) ?? []
            return Array(all.filter { (plays[$0.stableId] ?? 0) <= 2 }.sorted { ($0.id ?? 0) > ($1.id ?? 0) }.prefix(Self.limit))
        }
        return (try? db.getTracksByStableIdsPreservingOrder(Array(ids.prefix(Self.limit)))) ?? []
    }
}

struct YeAutoPlaylistPage: View {
    var playlist: YeAutoPlaylist
    @State private var tracks: [Track] = []
    @State private var artists: [String: String] = [:]
    @State private var loaded = false

    var body: some View {
        List {
            if !tracks.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button { start(tracks, at: 0) } label: { Label("Riproduci", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        Button { start(tracks.shuffled(), at: 0) } label: { Label("Casuale", systemImage: "shuffle").frame(maxWidth: .infinity) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } footer: {
                    Text(playlist.detail)
                }
            }
            ForEach(Array(tracks.enumerated()), id: \.element.stableId) { index, track in
                LiveTrackRow(track: track, artistName: artists[track.stableId], contextIdentity: "auto-\(playlist.rawValue)-\(tracks.count)") {
                    start(tracks, at: index)
                }
                .songListRow(track)
            }
        }
        .listStyle(.plain)
        .overlay {
            if loaded && tracks.isEmpty {
                ContentUnavailableView("Ancora vuota", systemImage: playlist.symbol, description: Text("Si riempie da sola mentre ascolti."))
            }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            tracks = playlist.tracks()
            artists = (try? DatabaseManager.shared.getArtistDisplayNames(
                forTrackStableIds: tracks.map(\.stableId),
                fallbackArtistIdsByStableId: tracks.reduce(into: [:]) { if let id = $1.artistId { $0[$1.stableId] = id } }
            )) ?? [:]
            loaded = true
        }
    }

    private func start(_ list: [Track], at index: Int) {
        ListeningLog.shared.tagQueue("auto:\(playlist.rawValue)", tracks: list)
        Task { await PlayerEngine.shared.playTrack(at: index, in: list) }
    }
}

// MARK: - Statistiche

/// I numeri di un periodo, ricavati da `ListeningStats` (che li raccoglie già per i mix).
struct YeStatsSummary {
    struct Row: Identifiable { var id: String; var title: String; var detail: String?; var plays: Int; var seconds: Double }
    struct Bar: Identifiable { var id: String; var label: String; var minutes: Double }

    var seconds = 0.0
    var plays = 0
    var songs: [Row] = []
    var albums: [Row] = []
    var sections: [Row] = []
    var bars: [Bar] = []
    var bestDay: (date: Date, seconds: Double)?
    var songCount = 0

    var isEmpty: Bool { plays == 0 && seconds < 60 }

    /// [prefix]: "2026-12" un mese, "2026" un anno, "" sempre.
    @MainActor
    init(prefix: String, store: ListeningStats.Store) {
        var counts: [String: (plays: Int, seconds: Double)] = [:]
        for (month, data) in store.months where month.hasPrefix(prefix) || prefix.hasPrefix(month) {
            for (id, count) in data.songs {
                counts[id, default: (0, 0)].plays += count.plays
                counts[id, default: (0, 0)].seconds += count.seconds
            }
        }
        func rows(_ key: (ListeningStats.SongInfo) -> String?) -> [Row] {
            var out: [String: Row] = [:]
            for (id, count) in counts where count.plays > 0 {
                guard let info = store.songs[id], let name = key(info), !name.isEmpty else { continue }
                var row = out[name] ?? Row(id: name, title: name, plays: 0, seconds: 0)
                row.plays += count.plays
                row.seconds += count.seconds
                out[name] = row
            }
            return Self.sorted(Array(out.values))
        }
        plays = counts.values.reduce(0) { $0 + $1.plays }
        seconds = counts.values.reduce(0) { $0 + $1.seconds }
        songCount = counts.values.filter { $0.plays > 0 }.count
        songs = Self.sorted(counts.compactMap { id, count in
            guard count.plays > 0, let info = store.songs[id] else { return nil }
            return Row(id: id, title: info.title, detail: info.artist, plays: count.plays, seconds: count.seconds)
        })
        albums = rows(\.album)
        sections = rows(\.genre)

        let days = store.days.filter { $0.key.hasPrefix(prefix) }
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        if let best = days.max(by: { $0.value.seconds < $1.value.seconds }), best.value.seconds > 0, let date = parser.date(from: best.key) {
            bestDay = (date, best.value.seconds)
        }
        // Un mese si vede giorno per giorno, il resto mese per mese.
        let byDay = prefix.count == 7
        let grouped = Dictionary(grouping: days) { byDay ? $0.key : String($0.key.prefix(7)) }
        bars = grouped.keys.sorted().map { key in
            let date = parser.date(from: byDay ? key : key + "-01") ?? .now
            let label = byDay ? date.formatted(.dateTime.day()) : date.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
            return Bar(id: key, label: label, minutes: (grouped[key] ?? []).reduce(0) { $0 + $1.value.seconds } / 60)
        }
    }

    private static func sorted(_ rows: [Row]) -> [Row] { rows.sorted { ($0.plays, $0.seconds, $1.title) > ($1.plays, $1.seconds, $0.title) } }

    static func time(_ seconds: Double) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 3600 ? [.hours, .minutes] : [.minutes]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
    }
}

struct YeStatsPage: View {
    enum Period: String, CaseIterable, Identifiable { case month, year, all; var id: String { rawValue } }
    @State private var period = Period.month

    private var prefix: String {
        switch period {
        case .month: ListeningStats.monthKey(.now)
        case .year: String(ListeningStats.monthKey(.now).prefix(4))
        case .all: ""
        }
    }

    var body: some View {
        let summary = ListeningStats.shared.current.map { YeStatsSummary(prefix: prefix, store: $0) }
        List {
            Section {
                Picker("Periodo", selection: $period) {
                    Text("Mese").tag(Period.month)
                    Text("Anno").tag(Period.year)
                    Text("Sempre").tag(Period.all)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if let summary, !summary.isEmpty {
                Section {
                    LabeledContent("Tempo di ascolto", value: YeStatsSummary.time(summary.seconds))
                    LabeledContent("Ascolti", value: "\(summary.plays)")
                    LabeledContent("Brani diversi", value: "\(summary.songCount)")
                    if let best = summary.bestDay {
                        LabeledContent("Giorno più intenso", value: "\(best.date.formatted(date: .abbreviated, time: .omitted)) · \(YeStatsSummary.time(best.seconds))")
                    }
                }
                if summary.bars.count > 1 {
                    Section("Minuti ascoltati") {
                        Chart(summary.bars) { bar in
                            BarMark(x: .value("Periodo", bar.id), y: .value("Minuti", bar.minutes))
                                .foregroundStyle(.tint)
                                .cornerRadius(3)
                                .accessibilityLabel(bar.label)
                                .accessibilityValue("\(Int(bar.minutes)) min")
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 6)) { value in
                                AxisValueLabel { if let key = value.as(String.self) { Text(summary.bars.first { $0.id == key }?.label ?? "") } }
                            }
                        }
                        .frame(height: 160)
                        .padding(.vertical, 6)
                    }
                }
                top("Brani", summary.songs)
                top("Album ed ere", summary.albums)
                top("Sezioni", summary.sections)
            }
        }
        .overlay {
            if summary?.isEmpty ?? true {
                ContentUnavailableView("Ancora niente", systemImage: "chart.bar", description: Text("Ascolta qualche brano: i numeri compaiono qui. Restano solo sul tuo iPhone."))
            }
        }
        .navigationTitle("Statistiche")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func top(_ title: LocalizedStringKey, _ rows: [YeStatsSummary.Row]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(Array(rows.prefix(10).enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 12) {
                        Text("\(index + 1)").font(.body.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit().frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title).lineLimit(1)
                            if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 8)
                        Text("\(row.plays) ascolti").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Riepilogo dell'anno

struct YeRecapPage: View {
    @State private var year = ""
    @State private var image: Image?

    private var years: [String] {
        let keys = ListeningStats.shared.current?.months.keys.map { String($0.prefix(4)) } ?? []
        return Set(keys).sorted(by: >)
    }

    private var summary: YeStatsSummary? {
        guard !year.isEmpty, let store = ListeningStats.shared.current else { return nil }
        return YeStatsSummary(prefix: year, store: store)
    }

    var body: some View {
        ScrollView {
            if let summary, !summary.isEmpty {
                YeRecapCard(year: year, summary: summary, accent: ThemeStore.shared.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(20)
            }
        }
        .overlay {
            if summary?.isEmpty ?? true {
                ContentUnavailableView("Ancora niente", systemImage: "calendar", description: Text("Il riepilogo si riempie con quello che ascolti durante l'anno."))
            }
        }
        .navigationTitle("Riepilogo dell'anno")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if years.count > 1 {
                    Menu {
                        Picker("Anno", selection: $year) { ForEach(years, id: \.self) { Text(verbatim: $0).tag($0) } }
                    } label: { Text(verbatim: year) }
                }
                if let image {
                    ShareLink(item: image, preview: SharePreview(Text("Riepilogo dell'anno"), image: image))
                }
            }
        }
        .onAppear { if year.isEmpty { year = years.first ?? "" } }
        .task(id: year) {
            guard let summary, !summary.isEmpty else { image = nil; return }
            let renderer = ImageRenderer(content: YeRecapCard(year: year, summary: summary, accent: ThemeStore.shared.accent).frame(width: 390))
            renderer.scale = 3
            image = renderer.uiImage.map(Image.init(uiImage:))
        }
    }
}

private struct YeRecapCard: View {
    var year: String
    var summary: YeStatsSummary
    var accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Il tuo \(year)").font(.largeTitle.bold())
                Text("su Ye Player").font(.headline).opacity(0.8)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Int(summary.seconds / 60))").font(.system(size: 64, weight: .heavy, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                Text("minuti ascoltati").font(.title3.weight(.semibold)).opacity(0.85)
            }
            HStack(spacing: 24) {
                number(summary.plays, "ascolti")
                number(summary.songCount, "brani diversi")
            }
            list("I tuoi brani", summary.songs)
            list("Le tue ere", summary.albums)
            if let best = summary.bestDay {
                Text("Il giorno più intenso: \(best.date.formatted(.dateTime.day().month(.wide))), \(YeStatsSummary.time(best.seconds)).").font(.subheadline).opacity(0.85)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background {
            // Il velo scuro tiene il testo bianco leggibile anche con un colore d'accento chiaro.
            LinearGradient(colors: [accent, accent.mix(with: .black, by: 0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(Color.black.opacity(0.35))
        }
    }

    private func number(_ value: Int, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.title.bold()).monospacedDigit()
            Text(label).font(.subheadline).opacity(0.85)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func list(_ title: LocalizedStringKey, _ rows: [YeStatsSummary.Row]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline).opacity(0.85)
                ForEach(Array(rows.prefix(5).enumerated()), id: \.element.id) { index, row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.title3.bold()).opacity(0.6).frame(width: 20, alignment: .leading)
                        Text(row.title).font(.title3.weight(.semibold)).lineLimit(1)
                    }
                }
            }
        }
    }
}

// MARK: - Pagina "I tuoi ascolti"

/// Dalla Libreria: playlist automatiche, segnalibri, statistiche e riepilogo.
struct YeListeningPage: View {
    var body: some View {
        List {
            Section("Playlist automatiche") {
                ForEach(YeAutoPlaylist.allCases) { playlist in
                    NavigationLink { YeAutoPlaylistPage(playlist: playlist) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(playlist.title)
                                Text(playlist.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: playlist.symbol) }
                    }
                }
            }
            Section {
                NavigationLink { YeBookmarksPage() } label: { Label("Segnalibri", systemImage: "bookmark.fill") }
                NavigationLink { YeStatsPage() } label: { Label("Statistiche", systemImage: "chart.bar.fill") }
                NavigationLink { YeRecapPage() } label: { Label("Riepilogo dell'anno", systemImage: "calendar") }
            }
        }
        .navigationTitle("I tuoi ascolti")
        .navigationBarTitleDisplayMode(.inline)
    }
}
