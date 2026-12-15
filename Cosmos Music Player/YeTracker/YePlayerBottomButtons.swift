import SwiftUI

extension YePrefs {
    /// Ordine dei pulsanti in basso nel player, separati da virgola.
    static let playerBottomOrder = "ye.player.bottomOrder"
    static let playerShowBookmark = "ye.player.show.bookmark"
    static let playerShowSpeed = "ye.player.show.speed"
}

/// I pulsanti sotto i controlli del player: quali e in che ordine lo sceglie l'utente.
enum YePlayerBottomButton: String, CaseIterable, Identifiable {
    case lyrics, timer, speed, output, download, playlist, bookmark, source, info, queue

    var id: String { rawValue }

    /// Nell'ordine scelto; quelli nuovi in fondo.
    static func ordered(_ raw: String) -> [YePlayerBottomButton] {
        guard !raw.isEmpty else { return allCases }
        let saved = raw.split(separator: ",").compactMap { YePlayerBottomButton(rawValue: String($0)) }
        return saved + allCases.filter { !saved.contains($0) }
    }

    var title: LocalizedStringKey {
        switch self {
        case .lyrics: "Testi"
        case .timer: "Timer di spegnimento"
        case .speed: "Velocità"
        case .output: "AirPlay e uscita audio"
        case .download: "Scarica"
        case .playlist: "Aggiungi a playlist"
        case .bookmark: "Segnalibri"
        case .source: "Apri originale"
        case .info: "Informazioni sulla versione"
        case .queue: "Prossimi brani"
        }
    }

    var symbol: String {
        switch self {
        case .lyrics: "quote.bubble"
        case .timer: "moon.zzz"
        case .speed: "gauge.with.dots.needle.67percent"
        case .output: "airplayaudio"
        case .download: "arrow.down.circle"
        case .playlist: "plus"
        case .bookmark: "bookmark"
        case .source: "arrow.up.right.square"
        case .info: "info.circle"
        case .queue: "list.bullet"
        }
    }

    /// Chiave e valore iniziale; testi e timer stanno nelle impostazioni storiche di Cosmos.
    private var stored: (key: String, initial: Bool)? {
        switch self {
        case .lyrics, .timer: nil
        case .speed: (YePrefs.playerShowSpeed, false)
        case .output: (YePrefs.playerShowAirPlay, true)
        case .download: (YePrefs.playerShowDownload, false)
        case .playlist: (YePrefs.playerShowPlaylist, true)
        case .bookmark: (YePrefs.playerShowBookmark, false)
        case .source: (YePrefs.playerShowSource, false)
        case .info: (YePrefs.playerShowInfo, true)
        case .queue: (YePrefs.playerShowQueue, true)
        }
    }

    var isShown: Bool {
        get {
            if let stored { return YePrefs.bool(stored.key, default: stored.initial) }
            let settings = DeleteSettings.load()
            return self == .lyrics ? settings.showLyricsButton : settings.showSleepTimerButton
        }
        nonmutating set {
            if let stored { UserDefaults.standard.set(newValue, forKey: stored.key); return }
            var settings = DeleteSettings.load()
            if self == .lyrics { settings.showLyricsButton = newValue } else { settings.showSleepTimerButton = newValue }
            settings.save()
        }
    }
}

/// Come l'editor delle sezioni: il cerchio mostra o nasconde, la maniglia riordina.
struct YePlayerBottomButtonsPage: View {
    @AppStorage(YePrefs.playerBottomOrder) private var order = ""
    @State private var shown = Set(YePlayerBottomButton.allCases.filter(\.isShown))

    var body: some View {
        List {
            Section {
                ForEach(YePlayerBottomButton.ordered(order)) { button in
                    let isShown = shown.contains(button)
                    Button {
                        withAnimation(.snappy) { if isShown { shown.remove(button) } else { shown.insert(button) } }
                        button.isShown = !isShown
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .contentTransition(.symbolEffect(.replace))
                            Image(systemName: button.symbol).frame(width: 26).foregroundStyle(.secondary)
                            Text(button.title).foregroundStyle(isShown ? .primary : .secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isShown ? .isSelected : [])
                }
                .onMove { from, to in
                    var list = YePlayerBottomButton.ordered(order)
                    list.move(fromOffsets: from, toOffset: to)
                    order = list.map(\.rawValue).joined(separator: ",")
                }
            } footer: {
                Text("Trascina le maniglie per cambiare l'ordine. Con più di sei pulsanti la riga diventa stretta.")
            }
            if !order.isEmpty {
                Section { Button("Ordine iniziale") { withAnimation { order = "" } } }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Pulsanti in basso")
        .navigationBarTitleDisplayMode(.inline)
    }
}
