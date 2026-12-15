import AppIntents
import SwiftUI
import WidgetKit

// I pulsanti per il Centro di Controllo, la schermata di blocco e il tasto Azione: gli stessi
// riquadri che su Android stanno nelle impostazioni rapide, più Riproduci/Pausa.

struct YePlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.yeplayer.control.playpause") {
            ControlWidgetButton(action: YeWidgetPlayPauseIntent()) {
                Label("Riproduci/Pausa", systemImage: "playpause.fill")
            }
        }
        .displayName("Riproduci/Pausa")
        .description("Riproduce o mette in pausa Ye Player.")
    }
}

struct YeShuffleAllControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.yeplayer.control.shuffle") {
            ControlWidgetButton(action: YeControlShuffleAllIntent()) {
                Label("Libreria in casuale", systemImage: "shuffle")
            }
        }
        .displayName("Libreria in casuale")
        .description("Ascolta tutta la libreria in ordine casuale.")
    }
}

struct YeLastPlaylistControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.yeplayer.control.lastplaylist") {
            ControlWidgetButton(action: YeControlLastPlaylistIntent()) {
                Label("Ultima playlist", systemImage: "music.note.list")
            }
        }
        .displayName("Ultima playlist")
        .description("Riprende l'ultima playlist ascoltata.")
    }
}
