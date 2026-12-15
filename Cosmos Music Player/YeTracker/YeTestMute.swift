import Foundation
import os

/// Solo per le prove nel simulatore: `-yeTestMute 1` all'avvio azzera il volume dell'app, così i test
/// di riproduzione non si sentono dalle casse del Mac. Nelle build Release non fa niente.
enum YeTestMute {
    nonisolated static let isMuted: Bool = {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "yeTestMute")
        #else
        return false
        #endif
    }()

    /// Moltiplica il volume del motore: muto nei test, e la rampa della dissolvenza (vedi YeCrossfade).
    nonisolated static var factor: Float { isMuted ? 0 : fade.withLock { $0 } }

    nonisolated static let fade = OSAllocatedUnfairLock<Float>(initialState: 1)
}
