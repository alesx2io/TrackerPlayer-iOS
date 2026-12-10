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
    static func tracks(for items: [Item]) async throws -> [Track] {
        guard !items.isEmpty else { return [] }
        await YeTrackerStore.shared.register(items.map(\.file))

        // Copertine delle ere (una per era).
        var covers: [String: String] = [:]
        // Se l'era della sezione non ha copertina (Best Of, Recent...) si usa quella dell'era vera.
        let repo = YeTrackerRepository.shared
        for era in Set(items.map { $0.track.era ?? $0.era.name }) {
            var source = items.first { ($0.track.era ?? $0.era.name) == era }?.era.coverArt
            if source == nil {
                source = await repo.era(named: era)?.coverArt
                if source == nil, (try? await repo.tab("main")) != nil {
                    source = await repo.era(named: era)?.coverArt
                }
            }
            if let local = await YeTrackerStore.shared.cover(for: source) { covers[era] = local.path }
        }

        let db = DatabaseManager.shared
        let artist = try db.upsertArtist(name: mainArtist)
        var albums: [String: Album] = [:]
        var ids: [String] = []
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
            try db.upsertTrack(track)
            ids.append(track.stableId)
        }
        let saved: [Track] = try db.read { db in
            try Track.filter(ids.contains(Column("stable_id"))).fetchAll(db)
        }
        let byId = Dictionary(saved.map { ($0.stableId, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byId[$0] }
    }
}
