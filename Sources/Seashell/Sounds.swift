import AppKit
import Foundation

/// Seashell's few soft sounds, when "Play sounds" is on in Settings (on at
/// first), and never while macOS's "Play user interface sound effects" is
/// off. Seashell's own are made here from sine waves and noise. With the
/// notes cat on, they're the cat's: five short recordings in
/// Resources/CatSounds, CC0 from Freesound (DESIGN.md says whose).
@MainActor
enum Sounds {
    /// The raw value names the cat's recording.
    enum Sound: String, CaseIterable {
        /// Something landed on a shelf: a short rising "plip", or a short meow.
        case landed
        /// Moved to the Trash: a paper rustle, or a kitten's meow.
        case trashed
        /// A to-do ticked, with others still open: one soft bell, or a long meow.
        case ticked
        /// A note's last open to-do ticked: three rising notes, or a kitten's meow.
        case allDone
        /// A new note: two kalimba plucks, or a small meow.
        case newNote
    }

    /// Whose sounds: Seashell's own, or the cat's.
    enum Voice {
        case shell, cat
    }

    private struct Made: Hashable {
        let sound: Sound
        let voice: Voice
    }

    private static var made: [Made: NSSound] = [:]

    /// The cat's while the notes cat is on (Settings ▸ Notes).
    static var voice: Voice { AppSettings.shared.showsNotesCat ? .cat : .shell }

    static func play(_ sound: Sound) {
        guard AppSettings.shared.playsSounds, systemSoundsOn else { return }
        let key = Made(sound: sound, voice: voice)
        guard let player = made[key] ?? make(sound, voice) else { return }
        made[key] = player
        player.stop()
        player.play()
    }

    /// System Settings ▸ Sound ▸ "Play user interface sound effects": on unless turned off.
    private static var systemSoundsOn: Bool {
        (UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int ?? 1) != 0
    }

    /// The cat's recording, or Seashell's own if it isn't in the app (a build
    /// run straight from SwiftPM has no Resources).
    private static func make(_ sound: Sound, _ voice: Voice) -> NSSound? {
        let recording = voice == .cat
            ? Bundle.main.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "CatSounds")
                .flatMap { NSSound(contentsOf: $0, byReference: true) }
            : nil
        let player = recording ?? NSSound(data: wav(samples(for: sound)))
        player?.volume = 0.5
        return player
    }

    // MARK: Seashell's own

    private static let rate = 44_100.0

    private static func samples(for sound: Sound) -> [Double] {
        switch sound {
        case .landed: plip()
        case .trashed: rustle()
        case .ticked: ting()
        case .allDone: chime()
        case .newNote: pluck()
        }
    }

    /// A drop of water: a sine gliding up from 700 to 1,150 Hz, gone in 0.12 s.
    private static func plip() -> [Double] {
        let count = Int(rate * 0.12)
        var phase = 0.0
        return (0..<count).map { i in
            let t = Double(i) / rate
            let frequency = 700 + 450 * (1 - exp(-t / 0.025))
            phase += 2 * .pi * frequency / rate
            let envelope = min(1, t / 0.003) * exp(-t / 0.032)
            return 0.55 * envelope * (sin(phase) + 0.15 * sin(2 * phase))
        }
    }

    /// Paper: a few soft bursts of noise, filtered to a hiss, over 0.3 s.
    private static func rustle() -> [Double] {
        let count = Int(rate * 0.3)
        var seed: UInt64 = 0x5EA5_4E11
        var low = 0.0, slow = 0.0
        let grains: [(start: Double, level: Double)] = [(0, 1), (0.045, 0.6), (0.1, 0.85), (0.17, 0.5), (0.22, 0.3)]
        return (0..<count).map { i in
            let t = Double(i) / rate
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = Double(Int64(bitPattern: seed) >> 11) / Double(1 << 52)
            low += 0.35 * (noise - low)  // softens the top
            slow += 0.03 * (low - slow)  // and takes out the rumble
            let envelope = grains.reduce(0) { sum, grain in
                let since = t - grain.start
                return since < 0 ? sum : sum + grain.level * min(1, since / 0.004) * exp(-since / 0.03)
            }
            return 0.75 * envelope * (low - slow)
        }
    }

    /// One small bell, the chime's first note (C), 0.5 s.
    private static func ting() -> [Double] {
        (0..<Int(rate * 0.5)).map { i in bell(1046.5, Double(i) / rate) }
    }

    /// Three small bells, C, E and G, 90 ms apart.
    private static func chime() -> [Double] {
        let count = Int(rate * 0.75)
        let notes: [(start: Double, frequency: Double)] = [(0, 1046.5), (0.09, 1318.5), (0.18, 1568)]
        return (0..<count).map { i in
            let t = Double(i) / rate
            return notes.reduce(0) { sum, note in
                t < note.start ? sum : sum + bell(note.frequency, t - note.start)
            }
        }
    }

    /// A small bell at `frequency`, `since` seconds after it's struck.
    private static func bell(_ frequency: Double, _ since: Double) -> Double {
        let attack = min(1, since / 0.004)
        let ring = sin(2 * .pi * frequency * since) * exp(-since / 0.22)
            + 0.3 * sin(2 * .pi * 2 * frequency * since) * exp(-since / 0.1)
            + 0.12 * sin(2 * .pi * 3 * frequency * since) * exp(-since / 0.05)
        return 0.22 * attack * ring
    }

    /// Two kalimba plucks, A and the E above, 80 ms apart, over 0.45 s.
    private static func pluck() -> [Double] {
        let count = Int(rate * 0.45)
        let notes: [(start: Double, frequency: Double, level: Double)] = [(0, 880, 0.8), (0.08, 1318.5, 1)]
        return (0..<count).map { i in
            let t = Double(i) / rate
            return notes.reduce(0.0) { (sum: Double, note) -> Double in
                let since = t - note.start
                guard since >= 0 else { return sum }
                // A tine: a round tone that rings, and a bright overtone that's gone at once.
                let tine = sin(2 * .pi * note.frequency * since) * exp(-since / 0.14)
                    + 0.18 * sin(2 * .pi * 2 * note.frequency * since) * exp(-since / 0.04)
                    + 0.1 * sin(2 * .pi * 5.9 * note.frequency * since) * exp(-since / 0.008)
                return sum + 0.26 * note.level * min(1, since / 0.003) * tine
            }
        }
    }

    // MARK: The sea, in the shell

    private static var sea: NSSound?
    private static var seaFade: Task<Void, Never>?

    /// Holding the shell to your ear: the sea, swelling in over a second, on
    /// and on until `listen(false)`, when it ebbs away. Seashell's own, with
    /// the cat on too, and only while sounds play at all.
    static func listen(_ on: Bool) {
        seaFade?.cancel()
        if on {
            guard AppSettings.shared.playsSounds, systemSoundsOn else { return }
            if sea == nil {
                sea = NSSound(data: wav(surf()))
                sea?.loops = true
            }
            guard let sea, !sea.isPlaying else { return fade(to: 0.6, over: 1) }
            sea.volume = 0
            sea.play()
        }
        fade(to: on ? 0.6 : 0, over: on ? 1 : 0.8)
    }

    private static func fade(to volume: Float, over seconds: Double) {
        guard let sea, sea.isPlaying else { return }
        let from = sea.volume
        seaFade = Task {
            let steps = 30
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                guard !Task.isCancelled else { return }
                sea.volume = from + (volume - from) * Float(step) / Float(steps)
            }
            if volume == 0 { sea.stop() }
        }
    }

    /// Surf, 8 s that loop: a low wash all the time, and two waves that swell
    /// for a second and a half, break brighter and run back out, the second
    /// smaller. Noise, filtered: the low part rumbles, the high part hisses
    /// as a wave breaks.
    private static func surf() -> [Double] {
        let length = Int(rate * 8), overlap = Int(rate * 0.5)
        var seed: UInt64 = 0x0CEA_5EA5
        var low = 0.0, high = 0.0
        let waves: [(start: Double, strength: Double)] = [(0.2, 1), (4.4, 0.7)]
        var raw = (0..<(length + overlap)).map { i -> Double in
            let t = Double(i % length) / rate
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = Double(Int64(bitPattern: seed) >> 11) / Double(1 << 52)
            low += 0.05 * (noise - low)
            high += 0.4 * (noise - high)
            let swell = waves.reduce(0.0) { sum, wave in
                var since = t - wave.start
                if since < 0 { since += 8 }
                let rising = since < 1.6 ? pow(since / 1.6, 2) : exp(-(since - 1.6) / 1.1)
                return sum + wave.strength * rising
            }
            return 0.5 * low * (0.35 + swell) + 0.22 * (high - low) * swell * swell
        }
        // The end fades into the start, so the loop has no seam.
        for i in 0..<overlap {
            let w = Double(i) / Double(overlap)
            raw[i] = raw[i] * w + raw[length + i] * (1 - w)
        }
        raw.removeLast(overlap)
        let peak = raw.reduce(0) { max($0, abs($1)) }
        return peak > 0 ? raw.map { $0 / peak * 0.7 } : raw
    }

    /// 16-bit mono PCM in a WAV file's wrapping, for NSSound.
    private static func wav(_ samples: [Double]) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * Double(Int16.max))) }
        return data
    }
}
