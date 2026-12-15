import AppIntents
import Foundation

// Ye Player: i comandi dei widget (precedente, play/pausa, successivo).
//
// Il file è compilato sia nell'app sia nel widget. Sono `AudioPlaybackIntent`, quindi iOS li esegue
// nel processo dell'app (avviandola in background se è chiusa) e non nel widget: il widget li usa
// solo per i pulsanti, l'app registra all'avvio chi li esegue davvero.

enum YeWidgetAction: String, Sendable {
    case toggle, next, previous, shuffleAll, lastPlaylist
}

@MainActor
enum YeWidgetControlHandler {
    /// Impostato dall'app all'avvio; nel processo del widget resta nil.
    static var perform: ((YeWidgetAction) async -> Void)?
}

struct YeWidgetPlayPauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Riproduci o metti in pausa"
    static let isDiscoverable = false
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await YeWidgetControlHandler.perform?(.toggle)
        return .result()
    }
}

struct YeWidgetNextIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Brano successivo"
    static let isDiscoverable = false
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await YeWidgetControlHandler.perform?(.next)
        return .result()
    }
}

/// Centro di Controllo: tutta la libreria in ordine casuale (come il riquadro di Android).
struct YeControlShuffleAllIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Libreria in casuale"
    static let isDiscoverable = false
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await YeWidgetControlHandler.perform?(.shuffleAll)
        return .result()
    }
}

/// Centro di Controllo: riprende l'ultima playlist ascoltata.
struct YeControlLastPlaylistIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Ultima playlist"
    static let isDiscoverable = false
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await YeWidgetControlHandler.perform?(.lastPlaylist)
        return .result()
    }
}

struct YeWidgetPreviousIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Brano precedente"
    static let isDiscoverable = false
    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await YeWidgetControlHandler.perform?(.previous)
        return .result()
    }
}
