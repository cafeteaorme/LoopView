import AppKit
import Foundation

// MARK: - Studio Sound Effect Types

public enum StudioSoundEffect: String, CaseIterable, Sendable {
    case canvasRemove
    case canvasAdd
    case canvasClear
    case approve
    case maybe
    case reject
    case undo
    case snap
    case trash
}

// MARK: - Zero-Dependency Procedural Studio Audio Engine

/// Synthesizes warm, short, studio-acoustic 44.1kHz 16-bit mono PCM WAV audio in memory
/// with per-effect cooldown and live volume/toggle binding to `SettingsStore`.
@MainActor
public final class SoundEffectService: NSObject, NSSoundDelegate {
    public static let shared = SoundEffectService()

    public let cooldownInterval: TimeInterval = 0.045

    private let cacheLock = NSLock()
    private nonisolated(unsafe) var wavCache: [StudioSoundEffect: Data] = [:]
    private var lastPlayedAt: [StudioSoundEffect: CFAbsoluteTime] = [:]
    private var activeSounds: [NSSound] = []

    public override init() {
        super.init()
    }

    // MARK: - Playback

    public func play(_ effect: StudioSoundEffect, forcePreview: Bool = false) {
        let settings = SettingsStore.shared.settings
        if !forcePreview {
            guard settings.enableSoundEffects, settings.soundEffectsVolume > 0.01 else {
                return
            }
            let now = CFAbsoluteTimeGetCurrent()
            if let last = lastPlayedAt[effect], (now - last) < cooldownInterval {
                return
            }
            lastPlayedAt[effect] = now
        }

        let data = wavData(for: effect)
        guard let sound = NSSound(data: data) else { return }
        let effectiveVolume = forcePreview ? max(settings.soundEffectsVolume, 0.35) : settings.soundEffectsVolume
        sound.volume = Float(min(max(effectiveVolume, 0.0), 1.0))
        sound.delegate = self

        if activeSounds.count >= 12 {
            activeSounds.removeFirst()
        }
        activeSounds.append(sound)
        sound.play()
    }

    public nonisolated func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        Task { @MainActor [weak self] in
            self?.activeSounds.removeAll { $0 === sound }
        }
    }

    // MARK: - In-Memory 44.1kHz 16-Bit Mono PCM WAV Synthesis

    public nonisolated func wavData(for effect: StudioSoundEffect) -> Data {
        cacheLock.lock()
        if let cached = wavCache[effect] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let synthesized = Self.synthesizeWAV(for: effect)

        cacheLock.lock()
        wavCache[effect] = synthesized
        cacheLock.unlock()
        return synthesized
    }

    private nonisolated static func synthesizeWAV(for effect: StudioSoundEffect) -> Data {
        let sampleRate = 44_100
        let samples: [Double]

        switch effect {
        case .canvasRemove:
            // Soft downward glide + gentle filtered air flick (~95ms)
            samples = renderSamples(duration: 0.095, sampleRate: sampleRate) { t, dur, noise in
                let p = t / dur
                let freq = 500.0 * pow(0.46, p)
                let env = adsr(t: t, attack: 0.004, decay: dur - 0.004, peak: 0.42)
                let body = sin(2.0 * .pi * freq * t) * 0.78 + sin(2.0 * .pi * freq * 2.0 * t) * 0.14
                let air = noise * adsr(t: t, attack: 0.003, decay: 0.045, peak: 0.12)
                return (body * env) + air
            }

        case .canvasAdd:
            // Warm tactile magnetic drop pop (~85ms)
            samples = renderSamples(duration: 0.085, sampleRate: sampleRate) { t, dur, _ in
                let p = t / dur
                let freq = 290.0 * pow(1.85, min(p * 1.4, 1.0))
                let env = adsr(t: t, attack: 0.003, decay: dur - 0.003, peak: 0.44)
                let tone = sin(2.0 * .pi * freq * t) * 0.82 + sin(2.0 * .pi * freq * 1.5 * t) * 0.18
                return tone * env
            }

        case .canvasClear:
            // Smooth two-step brushed desk sweep (~160ms)
            samples = renderSamples(duration: 0.160, sampleRate: sampleRate) { t, dur, noise in
                let note1 = sin(2.0 * .pi * 460.0 * t) * adsr(t: t, attack: 0.005, decay: 0.075, peak: 0.30)
                let t2 = max(t - 0.045, 0)
                let note2 = t >= 0.045
                    ? sin(2.0 * .pi * 310.0 * t2) * adsr(t: t2, attack: 0.006, decay: 0.105, peak: 0.32)
                    : 0
                let sweep = noise * adsr(t: t, attack: 0.012, decay: dur - 0.012, peak: 0.14)
                return note1 + note2 + sweep
            }

        case .approve:
            // Uplifting studio two-note acoustic chime (C6 -> E6, ~140ms)
            samples = renderSamples(duration: 0.140, sampleRate: sampleRate) { t, _, _ in
                let n1 = (sin(2.0 * .pi * 1046.5 * t) * 0.8 + sin(2.0 * .pi * 2093.0 * t) * 0.15)
                    * adsr(t: t, attack: 0.004, decay: 0.085, peak: 0.34)
                let t2 = t - 0.036
                let n2 = t2 >= 0
                    ? (sin(2.0 * .pi * 1318.5 * t2) * 0.8 + sin(2.0 * .pi * 2637.0 * t2) * 0.12)
                        * adsr(t: t2, attack: 0.004, decay: 0.100, peak: 0.36)
                    : 0
                return n1 + n2
            }

        case .maybe:
            // Neutral balanced studio wood/marimba pluck (~105ms)
            samples = renderSamples(duration: 0.105, sampleRate: sampleRate) { t, dur, _ in
                let env = adsr(t: t, attack: 0.003, decay: dur - 0.003, peak: 0.38)
                let tone = sin(2.0 * .pi * 660.0 * t) * 0.78 + sin(2.0 * .pi * 990.0 * t) * 0.22
                return tone * env
            }

        case .reject:
            // Gentle damped low-wood step down (~115ms)
            samples = renderSamples(duration: 0.115, sampleRate: sampleRate) { t, _, _ in
                let n1 = sin(2.0 * .pi * 340.0 * t) * adsr(t: t, attack: 0.004, decay: 0.055, peak: 0.36)
                let t2 = t - 0.038
                let n2 = t2 >= 0
                    ? sin(2.0 * .pi * 245.0 * t2) * adsr(t: t2, attack: 0.004, decay: 0.072, peak: 0.38)
                    : 0
                return n1 + n2
            }

        case .undo:
            // Soft rising return interval (G4 -> C5, ~115ms)
            samples = renderSamples(duration: 0.115, sampleRate: sampleRate) { t, _, _ in
                let n1 = triangleMix(freq: 392.0, t: t) * adsr(t: t, attack: 0.004, decay: 0.055, peak: 0.32)
                let t2 = t - 0.032
                let n2 = t2 >= 0
                    ? triangleMix(freq: 523.25, t: t2) * adsr(t: t2, attack: 0.004, decay: 0.078, peak: 0.36)
                    : 0
                return n1 + n2
            }

        case .snap:
            // Delicate precision mechanical micro-tick (~32ms)
            samples = renderSamples(duration: 0.032, sampleRate: sampleRate) { t, dur, _ in
                let p = t / dur
                let freq = 1750.0 * pow(0.55, p)
                let env = adsr(t: t, attack: 0.001, decay: dur - 0.001, peak: 0.30)
                return sin(2.0 * .pi * freq * t) * env
            }

        case .trash:
            // Soft filtered paper crumple + gentle low body (~155ms)
            samples = renderSamples(duration: 0.155, sampleRate: sampleRate) { t, _, noise in
                let rustle1 = noise * adsr(t: t, attack: 0.006, decay: 0.065, peak: 0.24)
                let t2 = t - 0.048
                let rustle2 = t2 >= 0 ? noise * adsr(t: t2, attack: 0.008, decay: 0.095, peak: 0.22) : 0
                let body = sin(2.0 * .pi * 175.0 * t) * adsr(t: t, attack: 0.005, decay: 0.090, peak: 0.22)
                return rustle1 + rustle2 + body
            }
        }

        return encodePCM16MonoWAV(samples: samples, sampleRate: sampleRate)
    }

    private nonisolated static func renderSamples(
        duration: Double,
        sampleRate: Int,
        generator: (_ t: Double, _ duration: Double, _ filteredNoise: Double) -> Double
    ) -> [Double] {
        let count = max(Int((duration * Double(sampleRate)).rounded()), 1)
        var output = [Double](repeating: 0, count: count)
        var rngState: UInt64 = 0x5DEECE66D
        var lowPassNoise: Double = 0

        for i in 0..<count {
            // Deterministic LCG noise passed through gentle 1-pole low-pass filter
            rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
            let rawUnit = (Double(Int64(bitPattern: rngState >> 33)) / Double(Int32.max))
            lowPassNoise = lowPassNoise * 0.84 + rawUnit * 0.16

            let t = Double(i) / Double(sampleRate)
            var sample = generator(t, duration, lowPassNoise)

            // Smooth 3ms fade-out tail to prevent any end-of-buffer click
            let remaining = duration - t
            if remaining < 0.003 {
                sample *= max(remaining / 0.003, 0)
            }
            output[i] = max(-0.95, min(0.95, sample))
        }
        return output
    }

    private nonisolated static func adsr(t: Double, attack: Double, decay: Double, peak: Double) -> Double {
        if t < 0 { return 0 }
        if t < attack {
            return peak * (t / max(attack, 0.0001))
        }
        let dt = t - attack
        guard decay > 0 else { return 0 }
        let ratio = dt / decay
        if ratio >= 1.0 { return 0 }
        // Exponentially curved natural acoustic decay
        return peak * pow(1.0 - ratio, 2.2)
    }

    private nonisolated static func triangleMix(freq: Double, t: Double) -> Double {
        let s = sin(2.0 * .pi * freq * t)
        let tri = (2.0 / .pi) * asin(s)
        return s * 0.72 + tri * 0.28
    }

    private nonisolated static func encodePCM16MonoWAV(samples: [Double], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample) / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataByteCount = UInt32(samples.count * Int(blockAlign))
        let riffChunkSize = 36 + dataByteCount

        var data = Data(capacity: 44 + Int(dataByteCount))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLE(&data, riffChunkSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLE(&data, UInt32(16))                        // Subchunk1Size (PCM)
        appendLE(&data, UInt16(1))                         // AudioFormat = 1 (PCM)
        appendLE(&data, numChannels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLE(&data, dataByteCount)

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16Sample = Int16((clamped * 32767.0).rounded())
            appendLE(&data, int16Sample)
        }
        return data
    }

    private nonisolated static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
