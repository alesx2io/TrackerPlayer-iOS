import Foundation
@preconcurrency import GRDB

/// Trasforma i brani del tracker in brani della libreria di Cosmos (ere = album, sezioni = genere),
/// così player, coda, preferiti, playlist, CarPlay e schermata di blocco funzionano come per i file locali.
enum YeTrackerLibrary {
    static let mainArtist = "Kanye West"

    struct Item: Sendable {
        var track: YeTrack
        var era: YeEra
        var file: YeMediaFile
        var section: String
    }

    /// Identificativo stabile: lo stesso file imgur.gg è sempre lo stesso brano.
    static func stableId(for file: YeMediaFile) -> String { "yetracker:\(file.id)" }

    /// Inserisce o aggiorna i brani nel database e li restituisce nell'ordine dato.
    ///
    /// Una sola transazione per tutta la coda, e nessuna attesa di rete per le copertine: si usa
    /// quella già in cache; se manca si aspetta solo quella dell'era del brano toccato
    /// ([startIndex]), le altre si scaricano dopo, in background, e si aggiornano i brani.
    static func tracks(for items: [Item], startIndex: Int = 0) async throws -> [Track] {
        guard !items.isEmpty else { return [] }
        await YeTrackerStore.shared.register(items.map(\.file))

        // Copertine delle ere (una per era).
        // Se l'era della sezione non ha copertina (Best Of, Recent...) si usa quella dell'era vera.
        let repo = YeTrackerRepository.shared
        let startEra = items.indices.contains(startIndex)
            ? (items[startIndex].track.era ?? items[startIndex].era.name) : nil
        var covers: [String: String] = [:]
        var missing: [String: String] = [:]   // era -> URL remoto da scaricare dopo
        for era in Set(items.map { $0.track.era ?? $0.era.name }) {
            var source = items.first { ($0.track.era ?? $0.era.name) == era }?.era.coverArt
            if source == nil {
                source = await repo.era(named: era)?.coverArt
                if source == nil, (try? await repo.tab("main")) != nil {
                    source = await repo.era(named: era)?.coverArt
                }
            }
            if let local = YeTrackerStore.cachedCover(for: source) {
                covers[era] = local.path
            } else if era == startEra {
                if let local = await YeTrackerStore.shared.cover(for: source) { covers[era] = local.path }
            } else if let source {
                missing[era] = source
            }
        }

        let db = DatabaseManager.shared
        let artist = try db.upsertArtist(name: mainArtist)
        var albums: [String: Album] = [:]
        var ids: [String] = []
        var rows: [Track] = []
        var idsByEra: [String: [String]] = [:]
        for item in items {
            let eraName = item.track.era ?? item.era.name
            let album: Album
            if let cached = albums[eraName] {
                album = cached
            } else {
                album = try db.upsertAlbum(title: eraName, artistId: artist.id, year: item.track.year, albumArtist: mainArtist)
                albums[eraName] = album
            }
            let track = Track(
                id: nil,
                stableId: stableId(for: item.file),
                albumId: album.id,
                artistId: artist.id,
                title: item.track.title,
                trackNo: nil,
                discNo: nil,
                durationMs: item.track.durationMs,
                sampleRate: nil,
                bitDepth: nil,
                channels: nil,
                path: YeTrackerStore.localURL(for: item.file).path,
                fileSize: item.file.size,
                replaygainTrackGain: nil,
                replaygainAlbumGain: nil,
                replaygainTrackPeak: nil,
                replaygainAlbumPeak: nil,
                genre: item.section,
                year: item.track.year,
                artworkPath: covers[eraName]
            )
            rows.append(track)
            ids.append(track.stableId)
            idsByEra[eraName, default: []].append(track.stableId)
        }
        try db.upsertTracks(rows)
        // Titolo, artista, album e anno corretti a mano vincono su quelli del sito.
        YeTrackEdits.apply(to: rows)
        let saved: [Track] = try db.read { db in
            try Track.filter(ids.contains(Column("stable_id"))).fetchAll(db)
        }
        let byId = Dictionary(saved.map { ($0.stableId, $0) }, uniquingKeysWith: { a, _ in a })

        // Copertine mancanti: dopo, senza ritardare la riproduzione.
        if !missing.isEmpty {
            let pending = missing.compactMap { era, source in idsByEra[era].map { (source, $0) } }
            Task.detached(priority: .utility) {
                for (source, stableIds) in pending {
                    guard let local = await YeTrackerStore.shared.cover(for: source) else { continue }
                    let path = local.path
                    _ = try? DatabaseManager.shared.write { db in
                        try Track.filter(stableIds.contains(Column("stable_id")))
                            .updateAll(db, Column("artwork_path").set(to: path))
                    }
                    // Il player tiene la sua copia dei brani in coda: gli si dice della copertina
                    // nuova (e si dimentica un eventuale "senza copertina" già memorizzato).
                    let changes = Dictionary(stableIds.map { ($0, Optional(path)) }, uniquingKeysWith: { a, _ in a })
                    await ArtworkManager.shared.adoptFolderArtwork(changes)
                }
            }
        }
        return ids.compactMap { byId[$0] }
    }
}
