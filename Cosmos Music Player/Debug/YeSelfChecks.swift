#if DEBUG
import Foundation
@preconcurrency import GRDB

/// Prove delle funzioni di Ye Player che non hanno bisogno dell'audio: `-yeSelfChecks 1` all'avvio.
/// Rimettono a posto la libreria del simulatore.
@MainActor
enum YeSelfChecks {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool) {
        if !ok { failures += 1 }
        print("🧪 \(ok ? "OK " : "NO ") \(name)")
    }

    private static func sampleTrack(_ id: String) async throws -> Track? {
        var track = YeTrack(name: YeTrackName(raw: "Brano di prova", title: "Brano di prova"))
        track.trackLength = "3:05"
        let file = YeMediaFile(id: id, url: URL(string: "https://i.imgur.gg/\(id)-prova.mp3")!, fileName: "prova.mp3", mime: "audio/mpeg", size: 0, kind: .audio)
        let item = YeTrackerLibrary.Item(track: track, era: YeEra(name: "Era di prova"), file: file, section: "Main")
        return try await YeTrackerLibrary.tracks(for: [item]).first
    }

    /// Un brano ascoltato solo in streaming non ha un file: la pulizia della libreria non deve toglierlo,
    /// altrimenti spariscono anche il "Mi piace" e il suo posto nelle playlist.
    private static func checkCleanup(_ db: DatabaseManager) async throws {
        guard let track = try await sampleTrack("yeSelfCheckB") else { check("brano di prova", false); return }
        try db.addToFavorites(trackStableId: track.stableId)
        // La pulizia toglie un brano solo se manca da almeno 15 minuti: si finge che manchi da un'ora.
        let key = "LibraryPendingTrackRemovals"
        let before = UserDefaults.standard.data(forKey: key)
        struct Pending: Codable { var path: String; var firstObservedAt: Date; var lastObservedAt: Date? }
        let hourAgo = Date().addingTimeInterval(-3600)
        UserDefaults.standard.set(try JSONEncoder().encode([track.stableId: Pending(path: track.path, firstObservedAt: hourAgo, lastObservedAt: hourAgo)]), forKey: key)
        await FileCleanupManager.shared.checkForOrphanedFiles()
        check("la pulizia tiene i brani in streaming", try db.getTrack(byStableId: track.stableId) != nil && db.isFavorite(trackStableId: track.stableId))
        UserDefaults.standard.set(before, forKey: key)
        try db.removeFromFavorites(trackStableId: track.stableId)
        try await db.deleteTrack(byStableId: track.stableId)
    }

    static func runIfAsked() async {
        guard UserDefaults.standard.bool(forKey: "yeSelfChecks") else { return }
        let db = DatabaseManager.shared
        do {
            try await checkCleanup(db)
            // Un brano inventato, se la libreria non ne ha: alla fine si toglie.
            let existing = try db.getTracksPaginated(limit: 1000, offset: 0).first { $0.stableId.hasPrefix("yetracker:") }
            let made = existing == nil ? try await sampleTrack("yeSelfCheckA") : nil
            guard let track = existing ?? made else { check("brano di prova", false); return }
            func album(_ t: Track?) -> String? { t?.albumId.flatMap { id in try? db.read { try Album.fetchOne($0, key: id) } }?.title }
            func fresh() -> Track? { try? db.getTrack(byStableId: track.stableId) }
            func artist() -> String? { try? db.getArtistDisplayName(forTrackStableId: track.stableId, fallbackArtistId: fresh()?.artistId) }

            // Modifica dei dati: resta anche quando il tracker riscrive il brano.
            let oldAlbum = album(track), oldArtist = artist()
            let edit = YeTrackEdit(title: "Prova titolo", artist: "Prova artista", album: "Prova album", year: 2001)
            try YeTrackEdits.write(edit, to: track)
            YeTrackEdits.all[track.stableId] = edit
            check("modifica dati", fresh()?.title == "Prova titolo" && artist() == "Prova artista" && album(fresh()) == "Prova album" && fresh()?.year == 2001)
            var rewritten = track; rewritten.id = nil
            try db.upsertTracks([rewritten])
            YeTrackEdits.apply(to: [rewritten])
            check("la modifica resta dopo la riscrittura", fresh()?.title == "Prova titolo" && album(fresh()) == "Prova album")
            YeTrackEdits.all[track.stableId] = nil
            let back = YeTrackEdit(title: track.title, artist: oldArtist, album: oldAlbum, year: track.year)
            try YeTrackEdits.write(back, to: track)
            check("ritorno ai dati di prima", fresh()?.title == track.title && artist() == oldArtist && album(fresh()) == oldAlbum)

            // Backup: si svuota e si ripristina.
            let wasFavorite = try db.isFavorite(trackStableId: track.stableId)
            try db.addToFavorites(trackStableId: track.stableId)
            let playlist = try db.createPlaylist(title: "Prova backup")
            try db.addToPlaylist(playlistId: playlist.id!, trackStableId: track.stableId)
            let mark = YeBookmark(trackId: track.stableId, trackTitle: track.title, title: "prova", seconds: 42)
            YeBookmarkStore.shared.merge([mark])
            UserDefaults.standard.set(0.5, forKey: "ye.selfcheck")
            let oldSpeed = YePlayback.speed
            YePlayback.setSpeed(1.25)
            YeTrackEdits.all[track.stableId] = edit
            let listens = ListeningLog.shared.events.count
            let data = try JSONEncoder().encode(await YeBackup.make())
            check("il backup non contiene l'accesso a Discord", !String(decoding: data, as: UTF8.self).contains("pkce"))
            try db.deletePlaylist(playlistId: playlist.id!)
            try db.removeFromFavorites(trackStableId: track.stableId)
            YeBookmarkStore.shared.remove(mark.id)
            UserDefaults.standard.removeObject(forKey: "ye.selfcheck")
            YePlayback.setSpeed(1)
            YeTrackEdits.all[track.stableId] = nil
            try await db.deleteTrack(byStableId: track.stableId)
            check("brano tolto", fresh() == nil)
            let outcome = try await JSONDecoder().decode(YeBackup.self, from: data).restore()
            print("🧪 ripristino: \(outcome), backup di \(data.count) byte")
            let restored = try db.playlist(matchingTitle: "Prova backup")
            check("velocità ripristinata nel motore", YePlayback.speed == 1.25)
            check("dati corretti a mano dopo il ripristino", fresh()?.title == "Prova titolo" && artist() == "Prova artista" && album(fresh()) == "Prova album")
            YePlayback.setSpeed(oldSpeed)
            YeTrackEdits.all[track.stableId] = nil
            if let now = fresh() { try YeTrackEdits.write(back, to: now) }
            check("brano ricreato con titolo, album e durata", fresh()?.title == track.title && album(fresh()) == oldAlbum && fresh()?.durationMs == track.durationMs)
            check("playlist", try restored?.id.map { try db.getPlaylistItems(playlistId: $0).map(\.trackStableId) } == [track.stableId])
            check("piaciuti", try db.isFavorite(trackStableId: track.stableId))
            check("segnalibri", YeBookmarkStore.shared.of(track.stableId).contains { $0.seconds == 42 && $0.title == "prova" })
            check("impostazioni", UserDefaults.standard.double(forKey: "ye.selfcheck") == 0.5)
            check("storico", ListeningLog.shared.events.count == listens)

            // Pulizia.
            if let id = restored?.id { try db.deletePlaylist(playlistId: id) }
            if !wasFavorite { try db.removeFromFavorites(trackStableId: track.stableId) }
            YeBookmarkStore.shared.remove(mark.id)
            UserDefaults.standard.removeObject(forKey: "ye.selfcheck")

            check("ordine dei pulsanti", YePlayerBottomButton.ordered("queue,lyrics").prefix(2) == [.queue, .lyrics] && YePlayerBottomButton.ordered("queue,lyrics").count == YePlayerBottomButton.allCases.count)
            for list in YeAutoPlaylist.allCases { print("🧪 \(list.rawValue): \(list.tracks().map(\.title).prefix(4))") }
            if made != nil { try await db.deleteTrack(byStableId: track.stableId) }
        } catch {
            check("errore: \(error)", false)
        }
        print("🧪 finito, \(failures) errori")
    }
}
#endif
