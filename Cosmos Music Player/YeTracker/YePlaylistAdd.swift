import SwiftUI

// Ye Player: link al file originale sul tracker e aggiunta dei brani del tracker alle playlist
// (dalle righe del tracker, dai download e dal player), come nella versione Android.

extension YeMediaFile {
    /// La pagina del file sul tracker (imgur.gg/f/<id>), da aprire in Safari o condividere.
    var originalLink: URL { URL(string: "https://imgur.gg/f/\(id)")! }
}

enum YeOriginalLink {
    /// La pagina del file originale di un brano del tracker; nil per gli altri brani.
    static func url(stableId: String?) -> URL? {
        guard let stableId, stableId.hasPrefix("yetracker:") else { return nil }
        let id = String(stableId.dropFirst("yetracker:".count))
        return id.isEmpty ? nil : URL(string: "https://imgur.gg/f/\(id)")
    }
}

/// Il selettore delle playlist di Cosmos per uno o più brani (identificati dallo stable id).
struct YeAddToPlaylistSheet: View {
    let stableIds: [String]
    var onComplete: () -> Void = {}

    var body: some View {
        BulkPlaylistSelectionView(trackIds: stableIds, onComplete: onComplete)
            .environmentObject(AppCoordinator.shared)
    }
}

/// Richiesta di aggiunta a playlist (per `.sheet(item:)`).
struct YePlaylistRequest: Identifiable {
    let id = UUID()
    let stableIds: [String]
}

extension YeTrackerLibrary {
    /// Mette in libreria il brano (se non c'è ancora) e restituisce il suo stable id,
    /// così si può aggiungere a una playlist anche senza averlo mai ascoltato.
    static func stableIdForPlaylist(track: YeTrack, era: YeEra, file: YeMediaFile, section: String) async -> String? {
        let item = Item(track: track, era: era, file: file, section: section)
        return (try? await tracks(for: [item]))?.first?.stableId
    }
}
