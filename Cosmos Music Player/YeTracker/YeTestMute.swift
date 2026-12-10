import Foundation

/// Solo per le prove nel simulatore: `-yeTestMute 1` all'avvio azzera il volume dell'app, così i test
/// di riproduzione non si sentono dalle casse del Mac. Nelle build Release non fa niente.
enum YeTestMute {
    nonisolated static let factor: Float = {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "yeTestMute") ? 0 : 1
        #else
        return 1
        #endif
    }()
}
