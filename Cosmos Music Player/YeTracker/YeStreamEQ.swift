import AVFoundation
import MediaToolbox
import os

/// L'equalizzatore per i brani in streaming. AVPlayer non passa per AVAudioEngine, quindi i suoi
/// campioni si filtrano qui, con le stesse bande del motore principale (filtri a campana).
nonisolated final class YeStreamEQ: @unchecked Sendable {
    struct Band: Sendable { var frequency: Double; var gain: Double; var bandwidth: Double }

    private static let maxBands = 31
    private static let maxChannels = 8

    private struct Settings: Sendable {
        var bands: [Band] = []
        var gain = 0.0
        var enabled = false
        var sampleRate = 44_100.0
        /// Cinque coefficienti per banda, già divisi per a0.
        var coefficients: [Float] = []
        var version = 0
    }
    private let settings = OSAllocatedUnfairLock(initialState: Settings())

    // Usati solo dal thread audio: memoria fissa, niente allocazioni mentre suona.
    private let active = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * 5)
    private let memory = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * maxChannels * 2)
    private var activeBands = 0
    private var activeGain: Float = 1
    private var activeVersion = -1
    private var isFloat = true
    private var channelsPerBuffer = 1

    init() {
        active.initialize(repeating: 0, count: Self.maxBands * 5)
        memory.initialize(repeating: 0, count: Self.maxBands * Self.maxChannels * 2)
    }

    deinit {
        active.deallocate()
        memory.deallocate()
    }

    func update(bands: [Band], gain: Double, enabled: Bool) {
        settings.withLock {
            $0.bands = Array(bands.filter { $0.gain != 0 }.prefix(Self.maxBands))
            $0.gain = gain
            $0.enabled = enabled
            Self.rebuild(&$0)
        }
    }

    private static func rebuild(_ s: inout Settings) {
        s.coefficients = s.bands.flatMap { band -> [Float] in
            // Oltre metà della frequenza di campionamento il filtro non esiste: banda neutra.
            guard band.frequency < s.sampleRate * 0.49 else { return [1, 0, 0, 0, 0] }
            let a = pow(10, band.gain / 40)
            let w = 2 * Double.pi * band.frequency / s.sampleRate
            let alpha = sin(w) * sinh(log(2) / 2 * min(max(band.bandwidth, 0.05), 5) * w / sin(w))
            let a0 = 1 + alpha / a
            return [(1 + alpha * a) / a0, -2 * cos(w) / a0, (1 - alpha * a) / a0, -2 * cos(w) / a0, (1 - alpha / a) / a0].map(Float.init)
        }
        s.version += 1
    }

    /// Il filtro da dare all'AVPlayerItem per la traccia audio del brano.
    func audioMix(for track: AVAssetTrack) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<YeStreamEQ>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                Unmanaged<YeStreamEQ>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee)
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<YeStreamEQ>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let tap else {
            Unmanaged.passUnretained(self).release()
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    private func prepare(_ format: AudioStreamBasicDescription) {
        isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        channelsPerBuffer = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : Int(max(format.mChannelsPerFrame, 1))
        memory.update(repeating: 0, count: Self.maxBands * Self.maxChannels * 2)
        settings.withLock { $0.sampleRate = format.mSampleRate; Self.rebuild(&$0) }
    }

    private func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: CMItemCount) {
        guard isFloat else { return }
        // Se le impostazioni cambiano proprio ora si usano le vecchie per un giro: mai aspettare qui.
        settings.withLockIfAvailable { s in
            guard s.version != activeVersion else { return }
            activeVersion = s.version
            activeBands = s.enabled ? s.coefficients.count / 5 : 0
            activeGain = s.enabled ? Float(pow(10, s.gain / 20)) : 1
            for i in 0..<(activeBands * 5) { active[i] = s.coefficients[i] }
        }
        guard activeBands > 0 || activeGain != 1 else { return }
        var channel = 0
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(Int(frames), Int(buffer.mDataByteSize) / (4 * channelsPerBuffer))
            for offset in 0..<channelsPerBuffer where channel < Self.maxChannels {
                for band in 0..<activeBands {
                    let c = active + band * 5
                    let z = memory + (channel * Self.maxBands + band) * 2
                    var z1 = z[0], z2 = z[1]
                    for frame in 0..<count {
                        let i = frame * channelsPerBuffer + offset
                        let x = data[i]
                        let y = c[0] * x + z1
                        z1 = c[1] * x - c[3] * y + z2
                        z2 = c[2] * x - c[4] * y
                        data[i] = y
                    }
                    z[0] = z1; z[1] = z2
                }
                if activeGain != 1 {
                    for frame in 0..<count { data[frame * channelsPerBuffer + offset] *= activeGain }
                }
                channel += 1
            }
        }
    }
}
