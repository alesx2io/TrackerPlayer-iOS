import UIKit
import WidgetKit

/// Ye Player: esegue nell'app i comandi dei pulsanti dei widget (vedi YeWidgetControls.swift).
@MainActor
enum YeWidgetCommands {
    static func register() {
        YeWidgetControlHandler.perform = { action in await run(action) }
    }

    /// Appena questo metodo finisce iOS ridisegna il widget toccato: i dati nuovi devono essere già
    /// scritti, ma non si aspetta il caricamento dell'audio (un brano del tracker può doversi scaricare).
    static func run(_ action: YeWidgetAction) async {
        let engine = PlayerEngine.shared
        if engine.currentTrack == nil { _ = await CosmosSiriActions.currentTrackRestoringSession() }
        switch action {
        case .toggle:
            if engine.isPlaying { engine.pause() } else { engine.play() }
            await Task.yield()
        case .next, .previous:
            let before = engine.currentTrack?.stableId
            // L'app resta attiva finché il brano nuovo non è partito, anche dopo la risposta al widget.
            let background = UIApplication.shared.beginBackgroundTask(withName: "widget skip")
            var finished = false
            Task {
                if action == .next { await engine.nextTrack(autoplay: true) } else { await engine.previousTrack(autoplay: true) }
                finished = true
                engine.updateWidgetData()
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
            for _ in 0..<40 where !finished && engine.currentTrack?.stableId == before {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await engine.updateWidgetDataAndWait()
    }
}

/// Ridisegna solo i widget "In riproduzione", non anche quelli delle playlist.
enum YeWidgetReload {
    static func nowPlaying() {
        for kind in ["PlayerWidget", "PlayerCoverWidget"] { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
}
