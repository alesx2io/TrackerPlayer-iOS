import Observation
import SwiftUI

/// Un punto di un brano a cui tornare.
struct YeBookmark: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var trackId: String
    var trackTitle: String
    var artist: String?
    /// Nome dato dall'utente; vuoto = si mostra solo il tempo.
    var title = ""
    var seconds: Double
    var created = Date()

    var time: String { DurationFormatter.string(milliseconds: Int(seconds * 1000)) ?? "0:00" }
}

/// I segnalibri, in un file JSON accanto agli altri dati del tracker.
@MainActor
@Observable
final class YeBookmarkStore {
    static let shared = YeBookmarkStore()

    private(set) var all: [YeBookmark] = []

    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("bookmarks.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([YeBookmark].self, from: data) { all = saved }
    }

    func of(_ trackId: String) -> [YeBookmark] { all.filter { $0.trackId == trackId }.sorted { $0.seconds < $1.seconds } }

    /// I brani con segnalibri, dal più recente.
    var byTrack: [(id: String, title: String, items: [YeBookmark])] {
        Dictionary(grouping: all, by: \.trackId)
            .map { (id: $0.key, title: $0.value.first?.trackTitle ?? "", items: $0.value.sorted { $0.seconds < $1.seconds }) }
            .sorted { ($0.items.map(\.created).max() ?? .distantPast) > ($1.items.map(\.created).max() ?? .distantPast) }
    }

    /// Segna il punto in cui si è adesso. Lo stesso secondo non si segna due volte.
    @discardableResult
    func addCurrent() -> YeBookmark? {
        let engine = PlayerEngine.shared
        guard let track = engine.currentTrack else { return nil }
        let seconds = engine.yeLiveTime
        if let same = of(track.stableId).first(where: { abs($0.seconds - seconds) < 1 }) { return same }
        let artist = try? DatabaseManager.shared.getArtistDisplayName(forTrackStableId: track.stableId, fallbackArtistId: track.artistId)
        let bookmark = YeBookmark(trackId: track.stableId, trackTitle: track.title, artist: artist, seconds: seconds)
        all.append(bookmark)
        save()
        return bookmark
    }

    func rename(_ id: UUID, to title: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        save()
    }

    /// Dal backup: si aggiungono quelli che non ci sono già.
    func merge(_ bookmarks: [YeBookmark]) {
        let known = Set(all.map(\.id))
        all += bookmarks.filter { !known.contains($0.id) }
        save()
    }

    /// Riproduce il brano dal punto segnato.
    func play(_ bookmark: YeBookmark) {
        Task {
            let engine = PlayerEngine.shared
            if engine.currentTrack?.stableId != bookmark.trackId {
                guard let track = try? DatabaseManager.shared.getTrack(byStableId: bookmark.trackId) else { return }
                await engine.playTrack(track, queue: [track])
                guard engine.currentTrack?.stableId == bookmark.trackId else { return }
            }
            _ = await engine.seek(to: bookmark.seconds)
            if !engine.isPlaying { engine.play() }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// Una riga: tempo e nome. Tocco = si ascolta da lì.
private struct YeBookmarkRow: View {
    var bookmark: YeBookmark
    var onRename: () -> Void

    var body: some View {
        Button { YeBookmarkStore.shared.play(bookmark) } label: {
            HStack(spacing: 12) {
                Image(systemName: "bookmark.fill").foregroundStyle(.tint).accessibilityHidden(true)
                Text(bookmark.title.isEmpty ? String(localized: "Segnalibro") : bookmark.title).foregroundStyle(.primary).lineLimit(2)
                Spacer(minLength: 8)
                Text(bookmark.time).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { YeBookmarkStore.shared.remove(bookmark.id) } label: { Label("Elimina", systemImage: "trash") }
            Button(action: onRename) { Label("Rinomina", systemImage: "pencil") }.tint(.accentColor)
        }
        .contextMenu {
            Button(action: onRename) { Label("Rinomina", systemImage: "pencil") }
            Button(role: .destructive) { YeBookmarkStore.shared.remove(bookmark.id) } label: { Label("Elimina", systemImage: "trash") }
        }
    }
}

private struct YeBookmarkRename: ViewModifier {
    @Binding var bookmark: YeBookmark?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("Nome del segnalibro", isPresented: Binding(get: { bookmark != nil }, set: { if !$0 { bookmark = nil } })) {
                TextField("Nome", text: $name)
                Button("Salva") { if let bookmark { YeBookmarkStore.shared.rename(bookmark.id, to: name) } }
                Button("Annulla", role: .cancel) {}
            }
            .onChange(of: bookmark) { _, value in name = value?.title ?? "" }
    }
}

/// I segnalibri del brano in riproduzione, dal pulsante del player.
struct YeBookmarkSheet: View {
    var track: Track
    @State private var store = YeBookmarkStore.shared
    @State private var renaming: YeBookmark?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { withAnimation { _ = store.addCurrent() } } label: {
                        Label("Segna questo punto", systemImage: "bookmark")
                    }
                    .sensoryFeedback(.success, trigger: store.all.count)
                }
                let items = store.of(track.stableId)
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in YeBookmarkRow(bookmark: item) { renaming = item } }
                    }
                }
            }
            .navigationTitle("Segnalibri")
            .navigationBarTitleDisplayMode(.inline)
        }
        .modifier(YeBookmarkRename(bookmark: $renaming))
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Tutti i segnalibri, divisi per brano.
struct YeBookmarksPage: View {
    @State private var store = YeBookmarkStore.shared
    @State private var renaming: YeBookmark?

    var body: some View {
        List {
            ForEach(store.byTrack, id: \.id) { group in
                Section(group.title) {
                    ForEach(group.items) { item in YeBookmarkRow(bookmark: item) { renaming = item } }
                }
            }
        }
        .overlay {
            if store.all.isEmpty {
                ContentUnavailableView("Nessun segnalibro", systemImage: "bookmark", description: Text("Nel player tocca il pulsante Segnalibri per segnare un punto del brano."))
            }
        }
        .modifier(YeBookmarkRename(bookmark: $renaming))
        .navigationTitle("Segnalibri")
        .navigationBarTitleDisplayMode(.inline)
    }
}
