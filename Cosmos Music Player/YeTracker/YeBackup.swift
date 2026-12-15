import SwiftUI
import UniformTypeIdentifiers

/// Un backup di Ye Player: impostazioni, playlist, brani piaciuti, segnalibri e storico.
/// Niente musica (si riscarica dal tracker) e niente accessi: quello di Discord va rifatto.
struct YeBackup: Codable, Sendable {
    struct Song: Codable, Sendable {
        var id: String
        var title: String
        var url: String?
        var fileName: String
        var era: String?
        var section: String?
        var durationMs: Int?
        var year: Int?
    }
    struct List: Codable, Sendable { var title: String; var songs: [String] }

    var app = "Ye Player iOS"
    var version = 1
    var created = Date()
    /// Le impostazioni, come property list.
    var settings: Data?
    var songs: [Song] = []
    var playlists: [List] = []
    var favorites: [String] = []
    var bookmarks: [YeBookmark] = []
    /// I file dello storico così come stanno sul telefono.
    var history: [String: Data] = [:]

    private static let historyFiles = ["listening-log.json", "listening-lifetime.json", ListeningStats.fileURL?.lastPathComponent].compactMap { $0 }
    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }

    /// Solo le impostazioni dell'app. Fuori: accesso a Discord, coda in corso e dati di servizio.
    @MainActor private static func isSetting(_ key: String) -> Bool {
        if key == "DeleteSettings" || key == "ye.discord.style" { return true }
        if key.hasPrefix("ye.discord") || key.hasPrefix("ye.updates") { return false }
        let others = [VolumeLevellingMode.storageKey, HaloStyle.storageKey, HaloStyle.motionKey, HaloStyle.miniKey, HaloStyle.formKey,
                PlayerBackgroundStyle.storageKey, PlayerEngine.resumeOnCarPlayConnectKey]
        return key.hasPrefix("ye.") || key.hasPrefix("cosmos.halo") || key.hasPrefix("cosmos.player") || others.contains(key)
    }

    @MainActor
    static func make() async throws -> YeBackup {
        let db = DatabaseManager.shared
        var backup = YeBackup()
        let settings = UserDefaults.standard.dictionaryRepresentation().filter { isSetting($0.key) }
        backup.settings = try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
        backup.favorites = try db.getFavorites()
        for playlist in try db.getAllPlaylists() where playlist.folderPath == nil {
            guard let id = playlist.id else { continue }
            backup.playlists.append(List(title: playlist.title, songs: try db.getPlaylistItems(playlistId: id).sorted { $0.position < $1.position }.map(\.trackStableId)))
        }
        backup.bookmarks = YeBookmarkStore.shared.all
        for name in historyFiles { backup.history[name] = try? Data(contentsOf: support.appendingPathComponent(name)) }
        // I dati per ricreare i brani del tracker su un telefono nuovo.
        let wanted = Set(backup.favorites + backup.playlists.flatMap(\.songs) + backup.bookmarks.map(\.trackId)).filter { $0.hasPrefix("yetracker:") }
        let tracks = try db.getTracksByStableIds(Array(wanted))
        let albums = try db.read { try Album.fetchAll($0) }.reduce(into: [Int64: String]()) { if let id = $1.id { $0[id] = $1.title } }
        for track in tracks {
            let id = String(track.stableId.dropFirst("yetracker:".count))
            backup.songs.append(Song(
                id: id, title: track.title, url: await YeTrackerStore.shared.remoteURL(for: id)?.absoluteString,
                fileName: URL(fileURLWithPath: track.path).lastPathComponent, era: track.albumId.flatMap { albums[$0] },
                section: track.genre, durationMs: track.durationMs, year: track.year
            ))
        }
        return backup
    }

    struct Outcome { var songs = 0, playlists = 0, favorites = 0, bookmarks = 0 }

    /// Ripristina unendo: quello che c'è già sul telefono resta. Impostazioni e storico si sostituiscono.
    @MainActor
    func restore() async throws -> Outcome {
        guard version <= 1 else { throw YeBackupError.newerVersion }
        let db = DatabaseManager.shared
        var outcome = Outcome()

        // 1. Brani del tracker che mancano: servono i dati minimi e l'indirizzo del file.
        let known = Set(try db.getTracksByStableIds(songs.map { "yetracker:\($0.id)" }).map(\.stableId))
        let missing = songs.filter { !known.contains("yetracker:\($0.id)") }
        let items = missing.compactMap { song -> YeTrackerLibrary.Item? in
            // Solo indirizzi del tracker: il file di backup potrebbe essere stato modificato.
            guard song.id.allSatisfy({ $0.isLetter || $0.isNumber }), let url = song.url.flatMap(URL.init(string:)), url.scheme == "https",
                  let host = url.host(), host == "imgur.gg" || host.hasSuffix(".imgur.gg") || host.hasSuffix(".yetracker.cc") else { return nil }
            var track = YeTrack(name: YeTrackName(raw: song.title, title: song.title))
            track.era = song.era
            if let ms = song.durationMs { track.trackLength = "\(ms / 60_000):\(String(format: "%02d", ms / 1000 % 60))" }
            let file = YeMediaFile(id: song.id, url: url, fileName: YeOffline.safeName(song.fileName), mime: "", size: 0, kind: .audio)
            return .init(track: track, era: YeEra(name: song.era ?? "Ye Player"), file: file, section: song.section ?? "Tracker")
        }
        outcome.songs = try await YeTrackerLibrary.tracks(for: items).count
        let present = Set(try db.getTracksByStableIds(Array(Set(favorites + playlists.flatMap(\.songs)))).map(\.stableId))

        // 2. Piaciuti e playlist.
        let already = Set(try db.getFavorites())
        let newFavorites = favorites.filter { present.contains($0) && !already.contains($0) }
        try db.addToFavorites(trackStableIds: newFavorites)
        outcome.favorites = newFavorites.count
        for list in playlists {
            let target = try db.playlist(matchingTitle: list.title) ?? db.createPlaylist(title: list.title)
            guard let id = target.id else { continue }
            for song in list.songs where present.contains(song) { try db.addToPlaylist(playlistId: id, trackStableId: song) }
            outcome.playlists += 1
        }

        // 3. Segnalibri, storico, impostazioni.
        let before = YeBookmarkStore.shared.all.count
        YeBookmarkStore.shared.merge(bookmarks)
        outcome.bookmarks = YeBookmarkStore.shared.all.count - before
        ListeningLog.shared.yeReplaceFiles {
            for (name, data) in history where Self.historyFiles.contains(name) {
                try? data.write(to: Self.support.appendingPathComponent(name), options: .atomic)
            }
        }
        if let settings, let values = try PropertyListSerialization.propertyList(from: settings, format: nil) as? [String: Any] {
            for (key, value) in values where Self.isSetting(key) { UserDefaults.standard.set(value, forKey: key) }
            // Il motore tiene in memoria la velocità, e i dati corretti a mano vanno riscritti nella libreria.
            YePlayback.reloadSpeed()
            YeTrackEdits.apply(to: try db.getTracksByStableIds(Array(YeTrackEdits.all.keys)))
        }
        NotificationCenter.default.post(name: NSNotification.Name("LibraryNeedsRefresh"), object: nil)
        NotificationCenter.default.post(name: NSNotification.Name("BackgroundColorChanged"), object: nil)
        NotificationCenter.default.post(name: .cosmosSettingsDidChange, object: nil)
        return outcome
    }
}

enum YeBackupError: LocalizedError {
    case newerVersion
    var errorDescription: String? { String(localized: "Il backup viene da una versione più nuova di Ye Player. Aggiorna l'app e riprova.") }
}

struct YeBackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct YeBackupPage: View {
    @State private var document: YeBackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: YeBackup?
    @State private var message: String?
    @State private var working = false

    var body: some View {
        Form {
            Section {
                Button { Task { await create() } } label: { Label("Crea un backup", systemImage: "square.and.arrow.up") }
            } footer: {
                Text("Salva in un file le impostazioni, le playlist, i brani piaciuti, i segnalibri e lo storico degli ascolti. Non contiene la musica né l'accesso a Discord.")
            }
            Section {
                Button { importing = true } label: { Label("Ripristina da un file", systemImage: "square.and.arrow.down") }
            } footer: {
                Text("Playlist, piaciuti e segnalibri si aggiungono a quelli che hai. Le impostazioni e lo storico vengono sostituiti.")
            }
        }
        .disabled(working)
        .overlay { if working { ProgressView().controlSize(.large) } }
        .navigationTitle("Backup e ripristino")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "Ye Player \(Date.now.formatted(.iso8601.year().month().day()))") { result in
            if case .success = result { message = String(localized: "Backup salvato.") }
            if case .failure(let error) = result { message = error.localizedDescription }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                pending = try JSONDecoder().decode(YeBackup.self, from: Data(contentsOf: url))
            } catch is DecodingError {
                message = String(localized: "Questo file non è un backup di Ye Player.")
            } catch {
                message = error.localizedDescription
            }
        }
        .confirmationDialog("Ripristinare il backup?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { backup in
            Button("Ripristina") { Task { await restore(backup) } }
        } message: { backup in
            Text("Del \(backup.created.formatted(date: .long, time: .shortened)): \(backup.playlists.count) playlist, \(backup.favorites.count) piaciuti, \(backup.bookmarks.count) segnalibri. Le impostazioni e lo storico attuali vengono sostituiti.")
        }
        .alert("Backup e ripristino", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: { Text(message ?? "") }
    }

    private func create() async {
        working = true
        defer { working = false }
        do {
            document = YeBackupDocument(data: try JSONEncoder().encode(await YeBackup.make()))
            exporting = true
        } catch { message = error.localizedDescription }
    }

    private func restore(_ backup: YeBackup) async {
        working = true
        defer { working = false }
        do {
            let done = try await backup.restore()
            message = String(localized: "Ripristinati \(done.playlists) playlist, \(done.favorites) piaciuti, \(done.bookmarks) segnalibri e \(done.songs) brani.")
        } catch { message = error.localizedDescription }
    }
}
