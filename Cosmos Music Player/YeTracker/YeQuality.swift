import SwiftUI
import AVFoundation

/// Qualità del file in riproduzione, letta dal file stesso (i brani del tracker non la hanno nel database).
struct YeAudioQuality: Equatable, Sendable {
    var format: String
    var kbps: Int?
    var sampleRate: Double?
    var bitDepth: Int?

    /// Testo del badge con le sole parti scelte nelle impostazioni.
    func text(format showFormat: Bool, kbps showKbps: Bool, rate showRate: Bool, depth showDepth: Bool) -> String? {
        var parts: [String] = []
        if showFormat, !format.isEmpty { parts.append(format) }
        if showDepth, let bitDepth, bitDepth > 0 { parts.append("\(bitDepth) bit") }
        if showRate, let sampleRate, sampleRate > 0 {
            let khz = sampleRate / 1000
            parts.append(khz.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz))
        }
        if showKbps, let kbps, kbps > 0 { parts.append("\(kbps) kbps") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Legge formato, bitrate, frequenza e bit dal file (aspetta che il download per la riproduzione finisca).
    static func load(for track: Track) async -> YeAudioQuality? {
        let url = DatabaseManager.localFileURL(forStoredPath: track.path)
        for _ in 0..<60 {
            if FileManager.default.fileExists(atPath: url.path) { break }
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return nil }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var quality = YeAudioQuality(format: url.pathExtension.uppercased())
        if let bitDepth = track.bitDepth, bitDepth > 0 { quality.bitDepth = bitDepth }
        if let rate = track.sampleRate, rate > 0 { quality.sampleRate = Double(rate) }
        let asset = AVURLAsset(url: url)
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first {
            if let rate = try? await audio.load(.estimatedDataRate), rate > 0 { quality.kbps = Int((rate / 1000).rounded()) }
            if let descriptions = try? await audio.load(.formatDescriptions), let first = descriptions.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee {
                if asbd.mSampleRate > 0 { quality.sampleRate = asbd.mSampleRate }
                if asbd.mBitsPerChannel > 0 { quality.bitDepth = Int(asbd.mBitsPerChannel) }
            }
        }
        if quality.kbps == nil, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           let seconds = try? await asset.load(.duration).seconds, seconds > 0 {
            quality.kbps = Int((Double(size) * 8 / seconds / 1000).rounded())
        }
        return quality
    }
}

/// Il badge della qualità (sotto la copertina del player).
struct YeQualityBadge: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.white.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .contentTransition(.numericText())
            .accessibilityLabel(Text("Qualità: \(text)"))
    }
}
