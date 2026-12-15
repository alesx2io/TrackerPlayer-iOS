import AVFoundation
import Combine
import SwiftUI
import UIKit

extension YePrefs {
    /// Velocità di riproduzione (1 = normale).
    static let playbackSpeed = "ye.playback.speed"
    /// Durata della dissolvenza tra i brani in secondi; 0 = spenta.
    static let crossfade = "ye.playback.crossfade"
    /// Lo schermo non si spegne mentre suona la musica.
    static let keepScreenOn = "ye.playback.keepScreenOn"
    /// I download partono solo con il Wi-Fi.
    static let downloadsWifiOnly = "ye.downloads.wifiOnly"
}

/// Le regolazioni della riproduzione che il motore legge: velocità, dissolvenza, schermo acceso.
@MainActor
enum YePlayback {
    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    private(set) static var speed = savedSpeed

    private static var savedSpeed: Float {
        let saved = UserDefaults.standard.float(forKey: YePrefs.playbackSpeed)
        return saved == 0 ? 1 : min(max(saved, 0.5), 2)
    }

    /// Dopo un ripristino: le impostazioni sono cambiate senza passare da `setSpeed`.
    static func reloadSpeed() {
        guard savedSpeed != speed else { return }
        speed = savedSpeed
        PlayerEngine.shared.yeSpeedDidChange()
    }

    static func setSpeed(_ value: Float) {
        let value = min(max(value, 0.5), 2)
        guard value != speed else { return }
        speed = value
        UserDefaults.standard.set(value, forKey: YePrefs.playbackSpeed)
        PlayerEngine.shared.yeSpeedDidChange()
    }

    /// "1×", "1,25×": con la virgola o il punto secondo la lingua.
    static func title(_ speed: Float) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }

    private static var playingObserver: AnyCancellable?
    private static var defaultsObserver: AnyCancellable?

    /// All'avvio: schermo acceso e dissolvenza seguono la riproduzione e le impostazioni.
    static func start() {
        guard playingObserver == nil else { return }
        // Lo stile "Onda" della barra non c'è più (è tipico di Android): chi l'aveva torna a quello iniziale.
        if UserDefaults.standard.string(forKey: YePrefs.playerProgressStyle) == "wave" {
            UserDefaults.standard.removeObject(forKey: YePrefs.playerProgressStyle)
        }
        playingObserver = PlayerEngine.shared.$isPlaying.removeDuplicates()
            .receive(on: DispatchQueue.main).sink { _ in MainActor.assumeIsolated { refresh() } }
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main).sink { _ in MainActor.assumeIsolated { refresh() } }
    }

    private static func refresh() {
        let awake = PlayerEngine.shared.isPlaying && UserDefaults.standard.bool(forKey: YePrefs.keepScreenOn)
        if UIApplication.shared.isIdleTimerDisabled != awake { UIApplication.shared.isIdleTimerDisabled = awake }
        YeCrossfade.shared.refresh()
    }
}

// MARK: - Dissolvenza tra i brani

/// La dissolvenza: a pochi secondi dalla fine la coda del brano passa a un secondo motore, che la
/// abbassa piano, mentre il motore principale carica il brano dopo e lo alza.
///
/// Così il motore principale (Centro di Controllo, Bluetooth, CarPlay) resta com'è. Funziona con i
/// brani salvati sul telefono nei formati di AVAudioFile (MP3, M4A, FLAC, WAV, AIFF); negli altri casi
/// si passa al brano dopo come sempre.
@MainActor
final class YeCrossfade {
    static let shared = YeCrossfade()

    private var monitor: Task<Void, Never>?
    private var fading: Task<Void, Never>?
    private var tail: Tail?
    /// Il brano già sfumato: non si riparte due volte sullo stesso.
    private var handledTrack: String?

    private init() {}

    var seconds: Double { UserDefaults.standard.double(forKey: YePrefs.crossfade) }

    /// true se il passaggio dal brano attuale sarà una dissolvenza: il motore non prepara quello
    /// senza pause, che suonerebbe due volte l'inizio del brano dopo.
    func willHandle(_ track: Track?) -> Bool {
        guard seconds > 0, !SleepTimer.shared.stopsAtEndOfTrack, let track else { return false }
        return Self.localFile(of: track) != nil
    }

    private static func localFile(of track: Track) -> URL? {
        let url = DatabaseManager.localFileURL(forStoredPath: track.path)
        guard ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff"].contains(url.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Controlla la posizione solo mentre serve: dissolvenza accesa e musica in riproduzione.
    func refresh() {
        let needed = seconds > 0 && PlayerEngine.shared.isPlaying
        if needed, monitor == nil {
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    self?.check()
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        } else if !needed, seconds == 0 || PlayerEngine.shared.playbackState != .loading {
            monitor?.cancel()
            monitor = nil
        }
    }

    private func check() {
        let engine = PlayerEngine.shared
        guard fading == nil, engine.isPlaying, engine.playbackState == .playing, let track = engine.currentTrack else { return }
        let position = engine.yeLiveTime
        // Si è tornati indietro nello stesso brano: alla fine si sfuma di nuovo.
        if handledTrack == track.stableId, engine.duration - position > seconds * 2 { handledTrack = nil }
        // I brani corti non passano per metà del tempo a sfumare.
        let length = min(seconds, engine.duration / 4)
        let remaining = (engine.duration - position) / Double(YePlayback.speed)
        guard handledTrack != track.stableId, length > 0.5, remaining > 0.3, remaining <= length,
              engine.yeCanCrossfade, willHandle(track), let url = Self.localFile(of: track) else { return }
        handledTrack = track.stableId
        start(url: url, from: position, length: remaining)
    }

    private func start(url: URL, from position: TimeInterval, length: TimeInterval) {
        guard let tail = Tail(url: url, from: position, speed: YePlayback.speed, level: PlayerEngine.shared.yeLevellingGain) else { return }
        self.tail = tail
        fading = Task { [weak self] in
            let engine = PlayerEngine.shared
            let outgoing = engine.currentTrack?.stableId
            YeTestMute.fade.withLock { $0 = 0 }
            engine.yeApplyFade()
            await engine.yeCrossfadeAdvance()
            let incoming = engine.currentTrack?.stableId
            let started = ContinuousClock.now
            var ok = true
            while ok {
                let elapsed = started.duration(to: .now)
                let t = min(1, (Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18) / length)
                // A potenza costante: a metà strada il volume percepito non cala.
                tail.setVolume(Float(cos(t * .pi / 2)))
                YeTestMute.fade.withLock { $0 = Float(sin(t * .pi / 2)) }
                engine.yeApplyFade()
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(30))
                // Pausa, stop o cambio di brano durante la dissolvenza: la coda del vecchio tace subito.
                ok = !Task.isCancelled && engine.currentTrack?.stableId == incoming
                    && (engine.isPlaying || engine.playbackState == .loading)
            }
            tail.stop()
            YeTestMute.fade.withLock { $0 = 1 }
            engine.yeApplyFade()
            print("🔀 Dissolvenza \(ok ? "finita" : "interrotta"): \(outgoing ?? "-") → \(incoming ?? "-")")
            self?.tail = nil
            self?.fading = nil
        }
    }

    /// La coda del brano che finisce, su un motore suo.
    private final class Tail {
        private let engine = AVAudioEngine()
        private let player = AVAudioPlayerNode()
        private let level: Float

        @MainActor init?(url: URL, from position: TimeInterval, speed: Float, level: Float) {
            self.level = level
            guard let file = try? AVAudioFile(forReading: url) else { return nil }
            let format = file.processingFormat
            let start = AVAudioFramePosition(position * format.sampleRate)
            guard start >= 0, file.length - start > 0 else { return nil }
            let pitch = AVAudioUnitTimePitch()
            pitch.rate = speed
            pitch.bypass = speed == 1
            let equalizer = EQManager.shared.yeEqualizerCopy()
            do {
                try ObjCExceptionCatcher.tryCatch({ [engine, player] in
                    engine.attach(player)
                    engine.attach(pitch)
                    var last: AVAudioNode = player
                    if let eq = equalizer {
                        engine.attach(eq)
                        engine.connect(last, to: eq, format: format)
                        last = eq
                    }
                    engine.connect(last, to: pitch, format: format)
                    engine.connect(pitch, to: engine.mainMixerNode, format: format)
                })
                engine.mainMixerNode.outputVolume = YeTestMute.isMuted ? 0 : level
                player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil)
                try engine.start()
                try ObjCExceptionCatcher.tryCatch({ [player] in player.play() })
            } catch {
                print("⚠️ Dissolvenza non riuscita: \(error.localizedDescription)")
                return nil
            }
        }

        func setVolume(_ value: Float) {
            engine.mainMixerNode.outputVolume = YeTestMute.isMuted ? 0 : value * level
        }

        func stop() {
            player.stop()
            engine.stop()
        }
    }
}

// MARK: - Impostazioni

/// Le voci di Ye Player nella pagina Riproduzione.
struct YePlaybackSettingsSection: View {
    @AppStorage(YePrefs.crossfade) private var crossfade = 0.0
    @AppStorage(YePrefs.keepScreenOn) private var keepScreenOn = false
    @State private var speed = YePlayback.speed

    var body: some View {
        Section {
            Picker(selection: $speed) {
                ForEach(YePlayback.speeds, id: \.self) { Text(verbatim: YePlayback.title($0)).tag($0) }
            } label: {
                Label("Velocità di riproduzione", systemImage: "gauge.with.dots.needle.67percent")
            }
            .onChange(of: speed) { _, value in YePlayback.setSpeed(value) }
            Toggle(isOn: Binding(get: { crossfade > 0 }, set: { on in
                withAnimation { crossfade = on ? 5 : 0 }
                PlayerEngine.shared.queueDidChange()
            })) {
                Label("Dissolvenza tra i brani", systemImage: "arrow.trianglehead.merge")
            }
            if crossfade > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Durata")
                        Spacer()
                        Text("\(Int(crossfade)) s").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $crossfade, in: 1...12, step: 1)
                        .accessibilityLabel("Durata")
                        .accessibilityValue("\(Int(crossfade)) s")
                }
            }
            Toggle(isOn: $keepScreenOn) { Label("Schermo sempre acceso", systemImage: "sun.max") }
        } footer: {
            Text("La dissolvenza vale per i brani già salvati sul telefono. Lo schermo resta acceso solo mentre suona la musica.")
        }
    }
}
