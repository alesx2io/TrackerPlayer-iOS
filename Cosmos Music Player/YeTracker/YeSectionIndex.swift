import Foundation

/// Un brano in un elenco del tracker, con un'identità che non dipende dalla posizione: filtrando o
/// aggiornando l'elenco ogni riga tiene il suo stato.
struct YeTrackEntry: Identifiable, Sendable {
    let id: String
    let track: YeTrack

    /// Identità dal primo link (o dal titolo); i doppioni nello stesso elenco prendono un numero.
    static func make(_ tracks: [YeTrack], prefix: String) -> [YeTrackEntry] {
        var seen: [String: Int] = [:]
        return tracks.map { track in
            let key = prefix + "|" + (track.links?.first ?? track.name.raw ?? track.title)
            let n = seen[key, default: 0]
            seen[key] = n + 1
            return YeTrackEntry(id: n == 0 ? key : "\(key)#\(n)", track: track)
        }
    }
}

/// I brani di una sezione pronti per la vista Elenco e per la ricerca. Si calcola una volta per
/// sezione, fuori dal main: prima era dentro `body`, a ogni ridisegno e a ogni lettera digitata
/// (Unreleased ha più di 10.000 brani).
struct YeSectionIndex: Sendable {
    struct Group: Identifiable, Sendable {
        let era: YeEra
        let entries: [YeTrackEntry]
        var id: String { era.id }
    }

    struct Result: Identifiable, Sendable {
        let entry: YeTrackEntry
        let era: YeEra
        var id: String { entry.id }
    }

    /// Cambia a ogni ricalcolo: la ricerca riparte quando la sezione si aggiorna.
    let version = UUID()
    let tab: YeTab
    let groups: [Group]
    let trackCount: Int
    let playableCount: Int
    /// Titolo e nome del file originale in minuscolo, nell'ordine di `groups`.
    private let searchText: [[String]]

    init(eras: [YeEra], tab: YeTab) {
        self.tab = tab
        let files = tab.fileMap
        var playable = 0
        groups = eras.map { era in
            playable += era.allTracks.count { !$0.audioFiles(files).isEmpty }
            return Group(era: era, entries: YeTrackEntry.make(era.allTracks, prefix: era.id))
        }
        trackCount = groups.reduce(0) { $0 + $1.entries.count }
        playableCount = playable
        searchText = groups.map { $0.entries.map {
            (($0.track.name.raw ?? "") + "\n" + ($0.track.ogFilename ?? "")).lowercased()
        } }
    }

    /// Tutti i brani con la loro era, per mettere in coda la sezione.
    var pairs: [(YeTrack, YeEra)] { groups.flatMap { group in group.entries.map { ($0.track, group.era) } } }

    func search(_ query: String) -> [Result] {
        let q = query.lowercased()
        var results: [Result] = []
        for (group, texts) in zip(groups, searchText) {
            for (entry, text) in zip(group.entries, texts) where text.contains(q) {
                results.append(Result(entry: entry, era: group.era))
            }
        }
        return results
    }
}

/// I file di ogni brano, ricavati dai link una volta sola (c'è una regex per file). Le righe li
/// chiedono a ogni ridisegno. Si svuota quando una sezione si aggiorna.
@MainActor
final class YeMediaCache {
    static let shared = YeMediaCache()
    private var cache: [[String]: [YeMediaFile]] = [:]

    func files(of track: YeTrack, tab: YeTab) -> [YeMediaFile] {
        let links = track.allLinks
        guard !links.isEmpty else { return [] }
        if let files = cache[links] { return files }
        let files = track.mediaFiles(tab.fileMap)
        cache[links] = files
        return files
    }

    func clear() { cache.removeAll(keepingCapacity: true) }
}
